import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../features/music/domain/entities/track_info.dart';
import '../downloader/audio_stream_resolver.dart';

/// Multi-instance HiFi audio fallback resolver with per-instance circuit
/// breakers, EMA latency ranking, dynamic community registry refresh, and an
/// adaptive quality ladder (`LOW` 96 kbps AAC -> `HIGH` 320 kbps AAC ->
/// `LOSSLESS` FLAC).
class HiFiMultiInstanceAudioResolver
    implements
        AudioStreamResolver,
        ContinuationAwareAudioStreamResolver,
        NetworkResettableAudioStreamResolver {
  HiFiMultiInstanceAudioResolver({
    required this.preferLowBitrate,
    required this.preferHighQuality,
    List<String>? seedInstances,
    DateTime Function()? now,
    this.enableRemoteRegistryRefresh = false,
  }) : _now = now ?? DateTime.now {
    final seeds = seedInstances ?? defaultSeedInstances;
    for (final raw in seeds) {
      final normalized = _normalizeBaseUrl(raw);
      if (normalized != null) {
        _instances.putIfAbsent(normalized, () => _HiFiInstanceState(normalized));
      }
    }
  }

  /// Previously held 12 public Monochrome / qqdl community mirrors, all of
  /// which are now offline (NXDOMAIN / broken TLS / closed SPA). Kept empty
  /// so default setups fail-fast in 0 ms without wasting DNS/TLS timeouts;
  /// callers with custom private endpoints can inject them via [seedInstances].
  static const List<String> defaultSeedInstances = <String>[];

  static final Uri _remoteRegistryUri = Uri.https(
    'raw.githubusercontent.com',
    '/monochrome-music/monochrome/main/public/instances.json',
  );

  static const int _maxInstancesPerTrack = 3;
  static const Duration _normalRequestTimeout = Duration(milliseconds: 4200);
  static const Duration _slowRequestTimeout = Duration(milliseconds: 7500);
  static const Duration _registryRefreshInterval = Duration(hours: 6);
  static const Duration _baseCircuitCooldown = Duration(minutes: 3);
  static const Duration _maxCircuitCooldown = Duration(minutes: 15);
  static const Duration _cacheTtl = Duration(minutes: 12);

  Duration get _effectiveRequestTimeout =>
      preferLowBitrate() ? _slowRequestTimeout : _normalRequestTimeout;

  final bool Function() preferLowBitrate;
  final bool Function() preferHighQuality;
  final DateTime Function() _now;
  final bool enableRemoteRegistryRefresh;

  final Map<String, _HiFiInstanceState> _instances = {};
  final Map<String, _CachedHiFiResolution> _resolutionCache = {};
  DateTime? _lastRegistryRefreshAt;
  bool _registryRefreshing = false;
  HttpClient? _httpClient;
  bool _disposed = false;

  HttpClient _client() {
    return _httpClient ??= HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 6000)
      ..idleTimeout = const Duration(seconds: 20)
      ..userAgent = 'Mozilla/5.0 (Linux; Android 14) InutixAudio/2.6';
  }

  /// True when at least one HiFi backend endpoint has been configured.
  bool get hasConfiguredInstances => _instances.isNotEmpty;

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) =>
      resolveWhileCurrent(track);

  @override
  Future<AudioStreamResolution> resolveWhileCurrent(
    TrackInfo track, {
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    if (_disposed || !_stillActive(shouldContinue)) {
      throw const AudioStreamResolverException('Audio resolution cancelled.');
    }
    final title = track.title.trim();
    if (title.isEmpty) {
      throw const AudioStreamResolverException('Track title is empty.');
    }

    final lowMode = preferLowBitrate();
    final highMode = !lowMode && preferHighQuality();
    final qualityLadder = lowMode
        ? const <String>['LOW', 'HIGH']
        : highMode
        ? const <String>['LOSSLESS', 'HIGH', 'LOW']
        : const <String>['HIGH', 'LOW'];

    final cacheKey =
        '${_normalizeToken(title)}|${_normalizeToken(track.artist)}|${qualityLadder.first}';
    final cached = _resolutionCache[cacheKey];
    if (cached != null && _now().isBefore(cached.expiresAt)) {
      return cached.resolution;
    }

    _maybeRefreshRegistryInBackground();

    final healthy = _rankedHealthyInstances();
    if (healthy.isEmpty) {
      throw const AudioStreamResolverException(
        'No healthy adaptive HiFi instance available.',
      );
    }

    final query = _buildSearchQuery(track);
    Object? lastError;

    for (final instance in healthy.take(_maxInstancesPerTrack)) {
      if (_disposed || !_stillActive(shouldContinue)) {
        throw const AudioStreamResolverException('Audio resolution cancelled.');
      }
      final sw = Stopwatch()..start();
      try {
        final matchedId = await _searchTrackId(
          instance.baseUrl,
          query: query,
          targetTrack: track,
        );
        if (matchedId == null) {
          // Instance responded cleanly, just did not have a confident match.
          instance.recordSuccess(sw.elapsedMilliseconds);
          continue;
        }
        if (_disposed || !_stillActive(shouldContinue)) {
          throw const AudioStreamResolverException(
            'Audio resolution cancelled.',
          );
        }
        final resolution = await _resolveTrackStream(
          instance.baseUrl,
          trackId: matchedId,
          qualityLadder: qualityLadder,
          shouldContinue: shouldContinue,
        );
        if (resolution != null && resolution.isUsable) {
          instance.recordSuccess(sw.elapsedMilliseconds);
          _cacheResolution(cacheKey, resolution);
          return resolution;
        }
        instance.recordFailure(_now(), immediateTrip: false);
      } on _HiFiRateLimitedOrOfflineError catch (err) {
        lastError = err;
        instance.recordFailure(_now(), immediateTrip: true);
      } on Object catch (err) {
        lastError = err;
        instance.recordFailure(_now(), immediateTrip: false);
      }
    }

    throw AudioStreamResolverException(
      'Adaptive HiFi tier could not resolve a playable stream.',
      cause: lastError,
    );
  }

  List<_HiFiInstanceState> _rankedHealthyInstances() {
    final now = _now();
    final available = _instances.values
        .where((inst) => !inst.isCircuitOpen(now))
        .toList(growable: false);
    if (available.isNotEmpty) {
      available.sort((a, b) => a.emaLatencyMs.compareTo(b.emaLatencyMs));
      return available;
    }
    // Half-open recovery probe: pick the single instance whose cooldown is
    // closest to expiring so the pool can self-heal once connectivity returns.
    if (_instances.isEmpty) return const <_HiFiInstanceState>[];
    final sortedByExpiry = _instances.values.toList(growable: false)
      ..sort((a, b) {
        final aUntil = a.openUntil ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bUntil = b.openUntil ?? DateTime.fromMillisecondsSinceEpoch(0);
        return aUntil.compareTo(bUntil);
      });
    return sortedByExpiry.take(1).toList(growable: false);
  }

  void _maybeRefreshRegistryInBackground() {
    if (!enableRemoteRegistryRefresh || _disposed || _registryRefreshing) {
      return;
    }
    final now = _now();
    if (_lastRegistryRefreshAt != null &&
        now.difference(_lastRegistryRefreshAt!) < _registryRefreshInterval) {
      return;
    }
    _registryRefreshing = true;
    _lastRegistryRefreshAt = now;
    unawaited(_refreshRegistry());
  }

  Future<void> _refreshRegistry() async {
    try {
      final json = await _getJson(_remoteRegistryUri);
      if (json is! Map || _disposed) return;
      final urls = <String>[
        if (json['streaming'] is List)
          for (final item in (json['streaming'] as List))
            if (item is String) item else if (item is Map && item['url'] is String) item['url'] as String,
        if (json['api'] is List)
          for (final item in (json['api'] as List))
            if (item is String) item else if (item is Map && item['url'] is String) item['url'] as String,
      ];
      for (final raw in urls) {
        final normalized = _normalizeBaseUrl(raw);
        if (normalized != null) {
          _instances.putIfAbsent(
            normalized,
            () => _HiFiInstanceState(normalized),
          );
        }
      }
    } catch (_) {
      // Non-fatal: seed pool remains active.
    } finally {
      _registryRefreshing = false;
    }
  }

  Future<String?> _searchTrackId(
    String baseUrl, {
    required String query,
    required TrackInfo targetTrack,
  }) async {
    final uri = Uri.parse('$baseUrl/search/').replace(
      queryParameters: <String, String>{'s': query},
    );
    final payload = await _getJson(uri);
    if (payload is! Map) return null;
    final data = payload['data'] is Map ? payload['data'] as Map : payload;
    final dynamic rawItems =
        data['items'] ??
        (data['tracks'] is Map ? (data['tracks'] as Map)['items'] : null);
    if (rawItems is! List || rawItems.isEmpty) return null;

    final targetTitle = _normalizeToken(targetTrack.title);
    final targetArtist = _normalizeToken(targetTrack.artist);
    final targetDurationSec = targetTrack.duration?.inSeconds ?? 0;

    String? bestId;
    var bestScore = -1.0;

    for (final raw in rawItems.take(8)) {
      if (raw is! Map) continue;
      final id = raw['id']?.toString().trim();
      final title = raw['title']?.toString().trim() ?? '';
      if (id == null || id.isEmpty || title.isEmpty) continue;

      final durSec = (raw['duration'] as num?)?.toInt() ?? 0;
      if (durSec > 0 && durSec < 45) continue; // Reject short snippets
      if (targetDurationSec > 30 &&
          durSec > 0 &&
          (durSec - targetDurationSec).abs() > 14) {
        continue;
      }

      final artistNames = <String>[
        if (raw['artist'] is Map && (raw['artist'] as Map)['name'] != null)
          (raw['artist'] as Map)['name'].toString(),
        if (raw['artists'] is List)
          for (final a in (raw['artists'] as List))
            if (a is Map && a['name'] != null) a['name'].toString(),
      ].join(' ');

      final titleScore = _tokenOverlap(targetTitle, _normalizeToken(title));
      if (titleScore < 0.55) continue;
      final artistScore = targetArtist.isEmpty
          ? 0.5
          : _tokenOverlap(targetArtist, _normalizeToken(artistNames));
      if (targetArtist.isNotEmpty && artistScore < 0.35) continue;

      final durBonus = targetDurationSec > 0 && durSec > 0
          ? (1.0 - ((durSec - targetDurationSec).abs() / 15.0)).clamp(0.0, 1.0)
          : 0.5;
      final score = titleScore * 0.55 + artistScore * 0.35 + durBonus * 0.10;
      if (score > bestScore) {
        bestScore = score;
        bestId = id;
      }
    }
    return bestScore >= 0.55 ? bestId : null;
  }

  Future<AudioStreamResolution?> _resolveTrackStream(
    String baseUrl, {
    required String trackId,
    required List<String> qualityLadder,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    for (final quality in qualityLadder) {
      if (_disposed || !_stillActive(shouldContinue)) return null;
      final uri = Uri.parse('$baseUrl/track/').replace(
        queryParameters: <String, String>{'id': trackId, 'quality': quality},
      );
      final payload = await _getJson(uri);
      final parsed = parseHiFiTrackPayload(
        payload,
        trackId: trackId,
        requestedQuality: quality,
        now: _now(),
      );
      if (parsed != null && parsed.isUsable) {
        return parsed;
      }
    }
    return null;
  }

  Future<Object?> _getJson(Uri uri) async {
    final timeout = _effectiveRequestTimeout;
    final request = await _client().getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    if (response.statusCode == 429 ||
        response.statusCode == 403 ||
        response.statusCode >= 500) {
      await response.drain<void>();
      throw _HiFiRateLimitedOrOfflineError(
        'Instance returned HTTP ${response.statusCode}',
      );
    }
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return null;
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(timeout);
    if (body.trimLeft().startsWith('<')) {
      throw const _HiFiRateLimitedOrOfflineError(
        'Instance returned HTML challenge instead of JSON',
      );
    }
    return jsonDecode(body);
  }

  void _cacheResolution(String key, AudioStreamResolution resolution) {
    if (_resolutionCache.length >= 32) {
      _resolutionCache.remove(_resolutionCache.keys.first);
    }
    _resolutionCache[key] = _CachedHiFiResolution(
      resolution,
      _now().add(_cacheTtl),
    );
  }

  @visibleForTesting
  int get healthyInstanceCount =>
      _instances.values.where((i) => !i.isCircuitOpen(_now())).length;

  @visibleForTesting
  void recordTestFailure(String baseUrl, {bool immediateTrip = false}) {
    final normalized = _normalizeBaseUrl(baseUrl);
    if (normalized == null) return;
    _instances[normalized]?.recordFailure(_now(), immediateTrip: immediateTrip);
  }

  @override
  void resetNetworkState() {
    if (_disposed) return;
    _resolutionCache.clear();
    for (final instance in _instances.values) {
      instance.consecutiveFailures = 0;
      instance.tripCount = 0;
      instance.openUntil = null;
    }
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _resolutionCache.clear();
    _httpClient?.close(force: true);
    _httpClient = null;
  }
}

/// Pure, unit-testable parser for HiFi `/track/` JSON manifests
/// (`application/vnd.tidal.bts` Base64 JSON payloads -> direct HTTPS URL).
AudioStreamResolution? parseHiFiTrackPayload(
  Object? payload, {
  required String trackId,
  required String requestedQuality,
  DateTime? now,
}) {
  if (payload is! Map) return null;
  final data = payload['data'] is Map ? payload['data'] as Map : payload;
  final manifestB64 = data['manifest']?.toString().trim();
  final manifestMime = data['manifestMimeType']?.toString().trim() ?? '';
  if (manifestB64 == null || manifestB64.isEmpty) return null;
  if (manifestMime != 'application/vnd.tidal.bts') {
    // Skip MPEG-DASH XML manifests unless a direct BTS audio URL is offered.
    return null;
  }
  try {
    final decoded = utf8.decode(base64.decode(manifestB64));
    final manifestJson = jsonDecode(decoded);
    if (manifestJson is! Map) return null;
    final urls = manifestJson['urls'];
    if (urls is! List || urls.isEmpty) return null;
    final firstUrl = urls.first?.toString().trim() ?? '';
    final parsedUri = Uri.tryParse(firstUrl);
    if (parsedUri == null ||
        (parsedUri.scheme != 'https' && parsedUri.scheme != 'http')) {
      return null;
    }

    final mimeType =
        manifestJson['mimeType']?.toString().trim() ?? 'audio/mp4';
    final codecs = manifestJson['codecs']?.toString().trim() ?? '';
    final audioQuality =
        data['audioQuality']?.toString().trim().toUpperCase() ??
        requestedQuality.toUpperCase();
    final isFlac =
        mimeType.toLowerCase().contains('flac') ||
        codecs.toLowerCase().contains('flac') ||
        audioQuality.contains('LOSSLESS');
    final sampleRate = (data['sampleRate'] as num?)?.toInt();
    final bitDepth = (data['bitDepth'] as num?)?.toInt();
    final bitrate = isFlac
        ? ((sampleRate != null && sampleRate >= 96000) ? 2800000 : 950000)
        : (audioQuality == 'LOW' ? 96000 : 320000);

    return AudioStreamResolution(
      source: AudioStreamSource.hiFi,
      streamUrl: parsedUri.toString(),
      streamExtension: isFlac ? 'flac' : 'm4a',
      streamMimeType: mimeType,
      codec: isFlac ? 'flac' : (codecs.isNotEmpty ? codecs : 'aac'),
      bitrate: bitrate,
      sampleRate: sampleRate ?? 44100,
      channels: 2,
      formatId:
          'hifi:$trackId:$audioQuality${bitDepth != null ? ':${bitDepth}b' : ''}',
      httpHeaders: const {'User-Agent': 'Mozilla/5.0'},
      expiresAt: (now ?? DateTime.now()).add(const Duration(minutes: 25)),
    );
  } catch (_) {
    return null;
  }
}

class _HiFiInstanceState {
  _HiFiInstanceState(this.baseUrl);

  final String baseUrl;
  int consecutiveFailures = 0;
  int tripCount = 0;
  DateTime? openUntil;
  double emaLatencyMs = 650.0;

  bool isCircuitOpen(DateTime now) =>
      openUntil != null && now.isBefore(openUntil!);

  void recordSuccess(int elapsedMs) {
    consecutiveFailures = 0;
    tripCount = 0;
    openUntil = null;
    emaLatencyMs = emaLatencyMs * 0.65 + elapsedMs.clamp(50, 5000) * 0.35;
  }

  void recordFailure(DateTime now, {required bool immediateTrip}) {
    consecutiveFailures++;
    if (immediateTrip || consecutiveFailures >= 2) {
      tripCount = (tripCount + 1).clamp(1, 4);
      final multiplier = 1 << (tripCount - 1);
      final cooldown = Duration(
        minutes: (HiFiMultiInstanceAudioResolver._baseCircuitCooldown.inMinutes *
                multiplier)
            .clamp(
              HiFiMultiInstanceAudioResolver._baseCircuitCooldown.inMinutes,
              HiFiMultiInstanceAudioResolver._maxCircuitCooldown.inMinutes,
            ),
      );
      openUntil = now.add(cooldown);
    }
  }
}

class _CachedHiFiResolution {
  const _CachedHiFiResolution(this.resolution, this.expiresAt);
  final AudioStreamResolution resolution;
  final DateTime expiresAt;
}

class _HiFiRateLimitedOrOfflineError implements Exception {
  const _HiFiRateLimitedOrOfflineError(this.message);
  final String message;

  @override
  String toString() => message;
}

String? _normalizeBaseUrl(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
}

String _buildSearchQuery(TrackInfo track) {
  final cleanTitle = track.title
      .replaceAll(RegExp(r'\s*[\(\[][^)\]]*(official|video|lyric|audio|hd|4k)[^)\]]*[\)\]]', caseSensitive: false), '')
      .trim();
  final cleanArtist = track.artist.split(RegExp(r'[,&]|feat\.?|ft\.?', caseSensitive: false)).first.trim();
  return '$cleanTitle $cleanArtist'.trim();
}

String _normalizeToken(String input) {
  return input
      .toLowerCase()
      .replaceAll(RegExp(r'[áàäâ]'), 'a')
      .replaceAll(RegExp(r'[éèëê]'), 'e')
      .replaceAll(RegExp(r'[íìïî]'), 'i')
      .replaceAll(RegExp(r'[óòöô]'), 'o')
      .replaceAll(RegExp(r'[úùüû]'), 'u')
      .replaceAll('ñ', 'n')
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

double _tokenOverlap(String expected, String candidate) {
  final a = expected.split(' ').where((t) => t.length >= 2).toSet();
  final b = candidate.split(' ').where((t) => t.length >= 2).toSet();
  if (a.isEmpty || b.isEmpty) return 0.0;
  final matches = a.where(b.contains).length;
  return matches / a.length;
}

bool _stillActive(AudioResolverContinuationCallback? cb) {
  try {
    return cb?.call() ?? true;
  } catch (_) {
    return false;
  }
}

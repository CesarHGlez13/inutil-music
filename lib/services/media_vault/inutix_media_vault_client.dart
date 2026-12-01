import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/firebase/firebase_config.dart';
import '../visual_track_identity.dart';

/// Winning visual media kind returned by the Inutix Media Vault cascade.
enum MediaVaultVisualWinner { canvas, animated, cover }

/// Immutable media blob descriptor from `/v1/media/resolve`.
@immutable
class MediaVaultBlob {
  const MediaVaultBlob({
    required this.sha256,
    required this.mimeType,
    required this.bytes,
    required this.width,
    required this.height,
    required this.url,
    this.durationMs = 0,
    this.sourceKind = '',
  });

  final String sha256;
  final String mimeType;
  final int bytes;
  final int width;
  final int height;
  final Uri url;
  final int durationMs;
  final String sourceKind;

  static MediaVaultBlob? fromJson(
    Object? raw, {
    required Uri baseUri,
  }) {
    if (raw is! Map) return null;
    final rawUrl = (raw['url'] ?? '').toString().trim();
    if (rawUrl.isEmpty) return null;
    final resolvedUrl = rawUrl.startsWith('http://') || rawUrl.startsWith('https://')
        ? Uri.tryParse(rawUrl)
        : baseUri.resolve(rawUrl);
    if (resolvedUrl == null) return null;
    return MediaVaultBlob(
      sha256: (raw['sha256'] ?? '').toString().trim(),
      mimeType: (raw['mimeType'] ?? '').toString().trim(),
      bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
      width: (raw['width'] as num?)?.toInt() ?? 0,
      height: (raw['height'] as num?)?.toInt() ?? 0,
      url: resolvedUrl,
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      sourceKind: (raw['sourceKind'] ?? '').toString().trim(),
    );
  }
}

/// Resolution entry returned by `GET /v1/media/resolve` or `POST /v1/media/resolve-batch`.
@immutable
class MediaVaultVisualEntry {
  const MediaVaultVisualEntry({
    required this.found,
    required this.canonicalKey,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.videoId = '',
    this.durationMs = 0,
    this.winner = MediaVaultVisualWinner.cover,
    this.canvas,
    this.animated,
    this.cover512,
    this.cover1024,
  });

  final bool found;
  final String canonicalKey;
  final String title;
  final String artist;
  final String album;
  final String videoId;
  final int durationMs;
  final MediaVaultVisualWinner winner;
  final MediaVaultBlob? canvas;
  final MediaVaultBlob? animated;
  final MediaVaultBlob? cover512;
  final MediaVaultBlob? cover1024;

  Uri? get bestCoverUrl => cover1024?.url ?? cover512?.url;

  /// Picks the definitive video URL according to the user's selected mode.
  Uri? videoUrlForMode({required bool canvasMode, required bool animatedMode}) {
    if (canvasMode) {
      return canvas?.url ?? animated?.url;
    }
    if (animatedMode) {
      // Compatible with both separated (`animated`) and legacy single-blob
      // (`canvas` with `sourceKind` containing `apple_animated`) responses.
      if (animated != null) return animated!.url;
      if (canvas != null &&
          canvas!.sourceKind.toLowerCase().contains('apple')) {
        return canvas!.url;
      }
      return null;
    }
    return null;
  }

  static MediaVaultVisualEntry? fromJson(
    Object? raw, {
    required Uri baseUri,
  }) {
    if (raw is! Map) return null;
    final found = raw['found'] == true || raw['resolved'] == true;
    final key = (raw['canonicalKey'] ?? '').toString().trim();
    if (!found && key.isEmpty) {
      return MediaVaultVisualEntry(found: false, canonicalKey: key);
    }
    final canvasBlob = MediaVaultBlob.fromJson(raw['canvas'], baseUri: baseUri);
    final animatedBlob = MediaVaultBlob.fromJson(
      raw['animated'],
      baseUri: baseUri,
    );
    final cover512 = MediaVaultBlob.fromJson(raw['cover512'], baseUri: baseUri);
    final cover1024 = MediaVaultBlob.fromJson(
      raw['cover1024'],
      baseUri: baseUri,
    );
    final rawWinner = (raw['winner'] ?? '').toString().trim().toLowerCase();
    final MediaVaultVisualWinner winner;
    if (rawWinner == 'canvas' && canvasBlob != null) {
      winner = MediaVaultVisualWinner.canvas;
    } else if (rawWinner == 'animated' &&
        (animatedBlob != null || canvasBlob != null)) {
      winner = MediaVaultVisualWinner.animated;
    } else if (canvasBlob != null) {
      final isAppleLegacy =
          canvasBlob.sourceKind.toLowerCase().contains('apple') &&
          animatedBlob == null;
      winner = isAppleLegacy
          ? MediaVaultVisualWinner.animated
          : MediaVaultVisualWinner.canvas;
    } else if (animatedBlob != null) {
      winner = MediaVaultVisualWinner.animated;
    } else {
      winner = MediaVaultVisualWinner.cover;
    }

    return MediaVaultVisualEntry(
      found: found,
      canonicalKey: key,
      title: (raw['title'] ?? '').toString().trim(),
      artist: (raw['artist'] ?? '').toString().trim(),
      album: (raw['album'] ?? '').toString().trim(),
      videoId: (raw['videoId'] ?? '').toString().trim(),
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      winner: winner,
      canvas: canvasBlob,
      animated: animatedBlob,
      cover512: cover512,
      cover1024: cover1024,
    );
  }
}

/// Request item for `/v1/media/resolve-batch`.
@immutable
class MediaVaultTrackQuery {
  const MediaVaultTrackQuery({
    required this.title,
    required this.artist,
    this.album = '',
    this.videoId = '',
  });

  final String title;
  final String artist;
  final String album;
  final String videoId;

  String get canonicalKey => canonicalVisualTrackKey(title, artist);
}

/// Computes the canonical key shared byte-for-byte with
/// `inutix_media_vault/identity.py` (`HANDOFF_CONTRACT.md`).
String canonicalVisualTrackKey(String title, String artist) {
  final t = normalVisualText(withoutFeaturedTitle(cleanVisualTrackTitle(title)));
  final a = normalVisualText(primaryVisualArtist(artist));
  if (t.isEmpty || a.isEmpty) return '';
  return '$t|$a';
}

typedef VaultHttpGet =
    Future<({int statusCode, String body})?> Function(
      Uri uri,
      Map<String, String> headers,
      Duration timeout,
    );

typedef VaultHttpPost =
    Future<({int statusCode, String body})?> Function(
      Uri uri,
      Map<String, String> headers,
      String jsonBody,
      Duration timeout,
    );

/// Client for the private Inutix Media Vault (`HANDOFF_CONTRACT.md`).
///
/// Features:
///  - Aggressive `1.8 s` per-request timeout so blocked/slow relays never stall
///    playback transitions.
///  - 5-minute circuit breaker after 2 consecutive network/proxy/404/501 errors
///    so corporate Wi-Fi firewalls incur zero ongoing latency.
///  - Automatic failover from `api.inutix.com` to `backup.inutix.com`.
///  - In-memory TTL cache with synchronous `peekCached` for Frame-0 resolution.
class InutixMediaVaultClient {
  InutixMediaVaultClient({
    List<String>? baseUrls,
    String Function()? bearerTokenProvider,
    VaultHttpGet? httpGet,
    VaultHttpPost? httpPost,
    DateTime Function()? clock,
    this.requestTimeout = const Duration(milliseconds: 1800),
    this.circuitCooldown = const Duration(minutes: 5),
  }) : _baseUrls = baseUrls ?? _defaultBaseUrls(),
       _bearerTokenProvider = bearerTokenProvider ?? _defaultTokenProvider,
       _httpGet = httpGet ?? _defaultHttpGet,
       _httpPost = httpPost ?? _defaultHttpPost,
       _clock = clock ?? DateTime.now;

  static const int _maxCacheEntries = 300;
  static const Duration _hitTtl = Duration(minutes: 30);
  static const Duration _missTtl = Duration(minutes: 5);
  static const int _failuresToTripCircuit = 2;

  static HttpClient? _sharedHttpClient;

  static HttpClient _client() {
    return _sharedHttpClient ??= (HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1800)
      ..idleTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 4);
  }

  static List<String> _defaultBaseUrls() {
    final urls = <String>[];
    final cloud = FirebaseConfig.cloudRelayHost.trim();
    if (cloud.isNotEmpty) {
      urls.add(cloud.startsWith('http') ? cloud : 'https://$cloud');
    }
    final backup = FirebaseConfig.backupRelayHost.trim();
    if (backup.isNotEmpty) {
      final resolved = backup.startsWith('http') ? backup : 'https://$backup';
      if (!urls.contains(resolved)) urls.add(resolved);
    }
    return urls;
  }

  static String _defaultTokenProvider() {
    return FirebaseConfig.activeSessionTokenProvider?.call().trim() ?? '';
  }

  final List<String> _baseUrls;
  final String Function() _bearerTokenProvider;
  final VaultHttpGet _httpGet;
  final VaultHttpPost _httpPost;
  final DateTime Function() _clock;
  final Duration requestTimeout;
  final Duration circuitCooldown;

  final Map<String, ({MediaVaultVisualEntry? entry, DateTime expiresAt})>
  _cache = {};
  final Map<String, Future<MediaVaultVisualEntry?>> _inFlight = {};

  int _consecutiveFailures = 0;
  DateTime? _circuitOpenUntil;

  bool get isCircuitOpen {
    final until = _circuitOpenUntil;
    if (until == null) return false;
    if (_clock().isAfter(until)) {
      _circuitOpenUntil = null;
      _consecutiveFailures = 0;
      return false;
    }
    return true;
  }

  /// Resets the circuit breaker immediately (e.g., when switching Wi-Fi/cellular).
  void resetCircuitBreaker() {
    _consecutiveFailures = 0;
    _circuitOpenUntil = null;
  }

  /// Synchronous Frame-0 cache peek.
  ({bool known, MediaVaultVisualEntry? entry}) peekCached({
    required String title,
    required String artist,
  }) {
    final key = canonicalVisualTrackKey(title, artist);
    if (key.isEmpty) return (known: true, entry: null);
    final cached = _cache[key];
    if (cached == null) return (known: false, entry: null);
    if (cached.expiresAt.isAfter(_clock())) {
      return (known: true, entry: cached.entry);
    }
    _cache.remove(key);
    return (known: false, entry: null);
  }

  Map<String, String> _headers() {
    final token = _bearerTokenProvider().trim();
    return <String, String>{
      'Accept': 'application/json',
      'User-Agent': 'InutixMusic/2.6.4',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  /// Resolves a single track via `GET /v1/media/resolve`.
  Future<MediaVaultVisualEntry?> resolveVisual({
    required String title,
    required String artist,
    String videoId = '',
  }) async {
    final key = canonicalVisualTrackKey(title, artist);
    if (key.isEmpty || _baseUrls.isEmpty || isCircuitOpen) return null;

    final peek = peekCached(title: title, artist: artist);
    if (peek.known) return peek.entry;

    final pending = _inFlight[key];
    if (pending != null) return pending;

    final future = _fetchSingle(
      canonicalKey: key,
      title: title,
      artist: artist,
      videoId: videoId,
    );
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<MediaVaultVisualEntry?> _fetchSingle({
    required String canonicalKey,
    required String title,
    required String artist,
    required String videoId,
  }) async {
    final headers = _headers();
    if (!headers.containsKey('Authorization')) {
      return null;
    }

    var allInfraFailed = true;
    for (final baseStr in _baseUrls) {
      final base = Uri.tryParse(baseStr);
      if (base == null) continue;
      final uri = base.replace(
        path: '/v1/media/resolve',
        queryParameters: <String, String>{
          if (videoId.trim().isNotEmpty) 'videoId': videoId.trim(),
          'title': title.trim(),
          'artist': artist.trim(),
        },
      );
      final resp = await _httpGet(uri, headers, requestTimeout);
      if (resp == null) continue;

      if (resp.statusCode == 200) {
        _recordSuccess();
        final decoded = _tryDecodeJson(resp.body);
        final entry = MediaVaultVisualEntry.fromJson(decoded, baseUri: base);
        if (entry != null && entry.found) {
          _storeCache(canonicalKey, entry, _hitTtl);
          return entry;
        }
        _storeCache(canonicalKey, null, _missTtl);
        return null;
      }

      if (resp.statusCode == 404) {
        final decoded = _tryDecodeJson(resp.body);
        if (decoded is Map && decoded.containsKey('found')) {
          // Legitimate Vault miss (`{"found": false}`): Vault is healthy!
          _recordSuccess();
          _storeCache(canonicalKey, null, _missTtl);
          return null;
        }
        // Generic HTML/text 404 (endpoint not mounted yet or corporate proxy).
        continue;
      }

      if (resp.statusCode == 401) {
        // Auth expired/rejected: do not spam retries, trip cooldown briefly.
        allInfraFailed = true;
        break;
      }
    }

    if (allInfraFailed) {
      _recordInfraFailure();
    }
    return null;
  }

  /// Resolves up to 25 tracks in 1 HTTP call via `POST /v1/media/resolve-batch`.
  /// Falls back gracefully to an empty map if the server has not yet deployed
  /// the batch endpoint or is unreachable.
  Future<Map<String, MediaVaultVisualEntry>> resolveBatch(
    List<MediaVaultTrackQuery> queries, {
    String mode = 'canvas',
  }) async {
    if (queries.isEmpty || _baseUrls.isEmpty || isCircuitOpen) {
      return const <String, MediaVaultVisualEntry>{};
    }

    final results = <String, MediaVaultVisualEntry>{};
    final uncached = <MediaVaultTrackQuery>[];
    final seen = <String>{};

    for (final q in queries) {
      final key = q.canonicalKey;
      if (key.isEmpty || !seen.add(key)) continue;
      final peek = peekCached(title: q.title, artist: q.artist);
      if (peek.known) {
        if (peek.entry != null) results[key] = peek.entry!;
      } else {
        uncached.add(q);
        if (uncached.length >= 25) break;
      }
    }

    if (uncached.isEmpty) return results;

    final headers = <String, String>{
      ..._headers(),
      'Content-Type': 'application/json',
    };
    if (!headers.containsKey('Authorization')) return results;

    final body = jsonEncode(<String, dynamic>{
      'mode': mode,
      'tracks': uncached
          .map(
            (q) => <String, String>{
              'title': q.title,
              'artist': q.artist,
              if (q.album.isNotEmpty) 'album': q.album,
              if (q.videoId.isNotEmpty) 'videoId': q.videoId,
            },
          )
          .toList(growable: false),
    });

    for (final baseStr in _baseUrls) {
      final base = Uri.tryParse(baseStr);
      if (base == null) continue;
      final uri = base.replace(path: '/v1/media/resolve-batch');
      final resp = await _httpPost(uri, headers, body, requestTimeout);
      if (resp == null) continue;
      if (resp.statusCode == 200) {
        _recordSuccess();
        final decoded = _tryDecodeJson(resp.body);
        final items = decoded is Map ? decoded['items'] : null;
        if (items is List) {
          for (final raw in items) {
            final entry = MediaVaultVisualEntry.fromJson(raw, baseUri: base);
            if (entry == null || entry.canonicalKey.isEmpty) continue;
            if (entry.found) {
              _storeCache(entry.canonicalKey, entry, _hitTtl);
              results[entry.canonicalKey] = entry;
            } else {
              _storeCache(entry.canonicalKey, null, _missTtl);
            }
          }
        }
        return results;
      }
      // 404/501 means batch endpoint isn't deployed yet: do not trip main
      // resolve circuit if it's just an unimplemented route.
      if (resp.statusCode == 404 || resp.statusCode == 501) {
        return results;
      }
    }

    _recordInfraFailure();
    return results;
  }

  /// Fetches daily/weekly trending tracks already seeded in Hot SSD via
  /// `GET /v1/media/trends`. Returns empty list cleanly if unavailable.
  Future<List<MediaVaultVisualEntry>> fetchTrends({
    String window = 'daily',
    List<String> genres = const <String>[],
    int limit = 20,
  }) async {
    if (_baseUrls.isEmpty || isCircuitOpen) {
      return const <MediaVaultVisualEntry>[];
    }
    final headers = _headers();
    if (!headers.containsKey('Authorization')) {
      return const <MediaVaultVisualEntry>[];
    }
    final queryParams = <String, String>{
      'window': window,
      'limit': limit.clamp(1, 40).toString(),
      if (genres.isNotEmpty) 'genres': genres.join(','),
    };
    for (final baseStr in _baseUrls) {
      final base = Uri.tryParse(baseStr);
      if (base == null) continue;
      final uri = base.replace(
        path: '/v1/media/trends',
        queryParameters: queryParams,
      );
      final resp = await _httpGet(uri, headers, requestTimeout);
      if (resp == null) continue;
      if (resp.statusCode == 200) {
        _recordSuccess();
        final decoded = _tryDecodeJson(resp.body);
        final rawList = decoded is Map ? decoded['items'] : decoded;
        if (rawList is! List) return const <MediaVaultVisualEntry>[];
        final list = <MediaVaultVisualEntry>[];
        for (final raw in rawList) {
          final entry = MediaVaultVisualEntry.fromJson(raw, baseUri: base);
          if (entry != null && entry.found) {
            if (entry.canonicalKey.isNotEmpty) {
              _storeCache(entry.canonicalKey, entry, _hitTtl);
            }
            list.add(entry);
          }
        }
        return list;
      }
      if (resp.statusCode == 404 || resp.statusCode == 501) {
        return const <MediaVaultVisualEntry>[];
      }
    }
    return const <MediaVaultVisualEntry>[];
  }

  void _storeCache(
    String key,
    MediaVaultVisualEntry? entry,
    Duration ttl,
  ) {
    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = (entry: entry, expiresAt: _clock().add(ttl));
  }

  void _recordSuccess() {
    _consecutiveFailures = 0;
    _circuitOpenUntil = null;
  }

  void _recordInfraFailure() {
    _consecutiveFailures++;
    if (_consecutiveFailures >= _failuresToTripCircuit) {
      _circuitOpenUntil = _clock().add(circuitCooldown);
    }
  }

  static Object? _tryDecodeJson(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty ||
        (!trimmed.startsWith('{') && !trimmed.startsWith('['))) {
      return null;
    }
    try {
      return jsonDecode(trimmed);
    } catch (_) {
      return null;
    }
  }

  static Future<({int statusCode, String body})?> _defaultHttpGet(
    Uri uri,
    Map<String, String> headers,
    Duration timeout,
  ) async {
    try {
      final req = await _client().getUrl(uri).timeout(timeout);
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(timeout);
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      return (statusCode: resp.statusCode, body: body);
    } catch (_) {
      return null;
    }
  }

  static Future<({int statusCode, String body})?> _defaultHttpPost(
    Uri uri,
    Map<String, String> headers,
    String jsonBody,
    Duration timeout,
  ) async {
    try {
      final req = await _client().postUrl(uri).timeout(timeout);
      headers.forEach(req.headers.set);
      req.add(utf8.encode(jsonBody));
      final resp = await req.close().timeout(timeout);
      final body = await resp.transform(utf8.decoder).join().timeout(timeout);
      return (statusCode: resp.statusCode, body: body);
    } catch (_) {
      return null;
    }
  }
}

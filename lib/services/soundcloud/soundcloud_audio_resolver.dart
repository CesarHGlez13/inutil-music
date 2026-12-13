import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../features/music/domain/entities/track_info.dart';
import '../downloader/audio_stream_resolver.dart';

/// Multi-bitrate SoundCloud audio fallback resolver (`lq` ~64 kbps AAC/Opus
/// for weak mobile networks -> `sq` ~128-160 kbps progressive/HLS for normal
/// and Wi-Fi connections).
///
/// Strictly rejects 30-second snippets and DRM-encrypted HLS transcodings so
/// ExoPlayer / `just_audio` / `media_kit` always receive a clean playable stream.
class SoundCloudAudioResolver
    implements
        AudioStreamResolver,
        ContinuationAwareAudioStreamResolver,
        NetworkResettableAudioStreamResolver {
  SoundCloudAudioResolver({
    required this.preferLowBitrate,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const Duration _normalRequestTimeout = Duration(milliseconds: 5000);
  static const Duration _slowRequestTimeout = Duration(milliseconds: 7500);
  static const Duration _clientIdTtl = Duration(hours: 6);

  Duration get _requestTimeout =>
      preferLowBitrate() ? _slowRequestTimeout : _normalRequestTimeout;

  final bool Function() preferLowBitrate;
  final DateTime Function() _now;

  HttpClient? _httpClient;
  String? _clientId;
  DateTime? _clientIdFetchedAt;
  bool _disposed = false;

  HttpClient _client() {
    return _httpClient ??= HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 6000)
      ..idleTimeout = const Duration(seconds: 20)
      ..userAgent =
          'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';
  }

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) =>
      resolveWhileCurrent(track);

  @override
  Future<AudioStreamResolution> resolveWhileCurrent(
    TrackInfo track, {
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    if (_disposed || !_active(shouldContinue)) {
      throw const AudioStreamResolverException('Audio resolution cancelled.');
    }
    final title = track.title.trim();
    if (title.isEmpty) {
      throw const AudioStreamResolverException('Track title is empty.');
    }

    var clientId = await _ensureClientId(
      forceRefresh: false,
      shouldContinue: shouldContinue,
    );
    if (clientId == null || _disposed || !_active(shouldContinue)) {
      throw const AudioStreamResolverException(
        'Unable to initialize secondary catalog client.',
      );
    }

    var searchResult = await _searchAndSelect(
      track,
      clientId: clientId,
      shouldContinue: shouldContinue,
    );
    if (searchResult.authRejected) {
      clientId = await _ensureClientId(
        forceRefresh: true,
        shouldContinue: shouldContinue,
      );
      if (clientId != null && !_disposed && _active(shouldContinue)) {
        searchResult = await _searchAndSelect(
          track,
          clientId: clientId,
          shouldContinue: shouldContinue,
        );
      }
    }

    final resolved = searchResult.resolution;
    if (resolved == null || !resolved.isUsable) {
      throw const AudioStreamResolverException(
        'Secondary catalog did not return a playable full-length stream.',
      );
    }
    return resolved;
  }

  Future<String?> _ensureClientId({
    required bool forceRefresh,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    final now = _now();
    if (!forceRefresh &&
        _clientId != null &&
        _clientIdFetchedAt != null &&
        now.difference(_clientIdFetchedAt!) < _clientIdTtl) {
      return _clientId;
    }
    try {
      final html = await _getText(Uri.https('soundcloud.com', '/'));
      if (html == null || _disposed || !_active(shouldContinue)) return null;
      final scriptMatches = RegExp(
        r'https://a-v2\.sndcdn\.com/assets/[^"]+\.js',
      ).allMatches(html).map((m) => m.group(0)!).toList(growable: false);
      // On slow mobile networks probe only the last 2 asset bundles where the
      // public client_id lives instead of downloading 6 multi-MB JS bundles.
      final maxBundles = preferLowBitrate() ? 2 : 5;
      for (final scriptUrl in scriptMatches.reversed.take(maxBundles)) {
        if (_disposed || !_active(shouldContinue)) return null;
        final js = await _getText(Uri.parse(scriptUrl));
        if (js == null) continue;
        final match = RegExp(r'client_id:"([a-zA-Z0-9]{20,40})"').firstMatch(js);
        if (match != null) {
          _clientId = match.group(1);
          _clientIdFetchedAt = _now();
          return _clientId;
        }
      }
    } catch (_) {
      final stale = _httpClient;
      _httpClient = null;
      stale?.close(force: true);
      return null;
    }
    return null;
  }

  Future<({AudioStreamResolution? resolution, bool authRejected})>
  _searchAndSelect(
    TrackInfo track, {
    required String clientId,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    final cleanTitle = track.title
        .replaceAll(
          RegExp(
            r'\s*[\(\[][^)\]]*(official|video|lyric|audio|hd|4k)[^)\]]*[\)\]]',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final primaryArtist = track.artist
        .split(RegExp(r'[,&]|feat\.?|ft\.?', caseSensitive: false))
        .first
        .trim();
    final query = '$cleanTitle $primaryArtist'.trim();
    final searchUri = Uri.https('api-v2.soundcloud.com', '/search/tracks', {
      'q': query,
      'client_id': clientId,
      'limit': '8',
    });

    final response = await _getJsonWithStatus(searchUri);
    if (response.statusCode == 401 || response.statusCode == 403) {
      return (resolution: null, authRejected: true);
    }
    final data = response.json;
    if (data is! Map || data['collection'] is! List) {
      return (resolution: null, authRejected: false);
    }

    final targetTitle = _norm(cleanTitle);
    final targetArtist = _norm(primaryArtist);
    final targetDurSec = track.duration?.inSeconds ?? 0;
    final lowMode = preferLowBitrate();

    Map? bestTrack;
    Map? bestTranscoding;
    var bestScore = -1.0;

    for (final raw in (data['collection'] as List).take(8)) {
      if (raw is! Map) continue;
      final policy = (raw['policy']?.toString() ?? '').toUpperCase();
      if (policy == 'SNIPPET' || policy == 'BLOCK') continue;

      final durSec = ((raw['duration'] as num?)?.toInt() ?? 0) ~/ 1000;
      final fullDurSec = ((raw['full_duration'] as num?)?.toInt() ?? 0) ~/ 1000;
      if (durSec < 55) continue; // Reject 30s previews
      if (fullDurSec > 0 && durSec < fullDurSec - 15) continue;
      if (targetDurSec > 30 && (durSec - targetDurSec).abs() > 14) continue;

      final titleText = raw['title']?.toString() ?? '';
      final userText = raw['user'] is Map
          ? ((raw['user'] as Map)['username']?.toString() ?? '')
          : '';
      final combined = _norm('$titleText $userText');
      if (combined.contains('slowed') && !targetTitle.contains('slowed')) {
        continue;
      }
      if (combined.contains('remix') && !targetTitle.contains('remix')) {
        continue;
      }
      if (combined.contains('cover') && !targetTitle.contains('cover')) {
        continue;
      }

      final titleOverlap = _overlap(targetTitle, combined);
      if (titleOverlap < 0.60) continue;
      final artistOverlap = targetArtist.isEmpty
          ? 0.5
          : _overlap(targetArtist, combined);
      if (targetArtist.isNotEmpty && artistOverlap < 0.40) continue;

      final transcodings = raw['media'] is Map
          ? (raw['media'] as Map)['transcodings']
          : null;
      if (transcodings is! List || transcodings.isEmpty) continue;

      final chosenTrans = _pickTranscoding(transcodings, lowMode: lowMode);
      if (chosenTrans == null) continue;

      final durBonus = targetDurSec > 0
          ? (1.0 - ((durSec - targetDurSec).abs() / 15.0)).clamp(0.0, 1.0)
          : 0.5;
      final score = titleOverlap * 0.55 + artistOverlap * 0.35 + durBonus * 0.10;
      if (score > bestScore) {
        bestScore = score;
        bestTrack = raw;
        bestTranscoding = chosenTrans;
      }
    }

    if (bestTrack == null ||
        bestTranscoding == null ||
        !_active(shouldContinue)) {
      return (resolution: null, authRejected: false);
    }

    final transUrl = bestTranscoding['url']?.toString().trim();
    if (transUrl == null || transUrl.isEmpty) {
      return (resolution: null, authRejected: false);
    }
    final trackAuth = bestTrack['track_authorization']?.toString().trim();
    final resolveUri = Uri.parse(transUrl).replace(
      queryParameters: <String, String>{
        'client_id': clientId,
        if (trackAuth != null && trackAuth.isNotEmpty)
          'track_authorization': trackAuth,
      },
    );

    final streamResp = await _getJsonWithStatus(resolveUri);
    if (streamResp.statusCode == 401 || streamResp.statusCode == 403) {
      return (resolution: null, authRejected: true);
    }
    final streamMap = streamResp.json;
    final directUrl = streamMap is Map ? streamMap['url']?.toString().trim() : null;
    if (directUrl == null || !directUrl.startsWith('http')) {
      return (resolution: null, authRejected: false);
    }

    final fmt = bestTranscoding['format'] is Map
        ? bestTranscoding['format'] as Map
        : const {};
    final protocol = (fmt['protocol']?.toString() ?? '').toLowerCase();
    final mime = (fmt['mime_type']?.toString() ?? '').toLowerCase();
    final quality = (bestTranscoding['quality']?.toString() ?? '').toLowerCase();
    final isHls = protocol == 'hls';
    final isOpus = mime.contains('opus') || mime.contains('ogg');
    final isMp4 = mime.contains('mp4') || mime.contains('mp4a');
    final bitrate = quality == 'lq' ? 64000 : (isMp4 ? 160000 : 128000);

    return (
      resolution: AudioStreamResolution(
        source: AudioStreamSource.soundCloud,
        streamUrl: directUrl,
        streamExtension: isHls
            ? 'm3u8'
            : isMp4
            ? 'm4a'
            : isOpus
            ? 'ogg'
            : 'mp3',
        streamMimeType: isHls
            ? 'application/x-mpegURL'
            : isMp4
            ? 'audio/mp4'
            : 'audio/mpeg',
        codec: isOpus
            ? 'opus'
            : isMp4
            ? 'aac'
            : 'mp3',
        bitrate: bitrate,
        sampleRate: 44100,
        channels: 2,
        formatId: 'sc:${bestTrack['id']}:$protocol:$quality',
        httpHeaders: const {'User-Agent': 'Mozilla/5.0'},
        expiresAt: _now().add(const Duration(minutes: 20)),
      ),
      authRejected: false,
    );
  }

  Map? _pickTranscoding(List transcodings, {required bool lowMode}) {
    final usable = <Map>[];
    for (final item in transcodings) {
      if (item is! Map) continue;
      if (item['snipped'] == true) continue;
      final fmt = item['format'];
      if (fmt is! Map) continue;
      final protocol = (fmt['protocol']?.toString() ?? '').toLowerCase();
      // Reject DRM-encrypted HLS variants (cbc-encrypted-hls, ctr-encrypted-hls).
      if (protocol.contains('encrypted')) continue;
      if (protocol != 'progressive' && protocol != 'hls') continue;
      usable.add(item);
    }
    if (usable.isEmpty) return null;

    int rank(Map t) {
      final fmt = t['format'] as Map;
      final protocol = (fmt['protocol']?.toString() ?? '').toLowerCase();
      final mime = (fmt['mime_type']?.toString() ?? '').toLowerCase();
      final quality = (t['quality']?.toString() ?? '').toLowerCase();
      var score = 0;
      if (lowMode) {
        if (quality == 'lq') score += 50;
        if (mime.contains('opus')) score += 20;
        if (mime.contains('mp4a')) score += 15;
        if (protocol == 'progressive') score += 10;
      } else {
        if (quality == 'sq') score += 50;
        if (protocol == 'progressive') score += 25;
        if (mime.contains('mp4a')) score += 15;
        if (mime.contains('mpeg')) score += 10;
      }
      return score;
    }

    usable.sort((a, b) => rank(b).compareTo(rank(a)));
    return usable.first;
  }

  Future<String?> _getText(Uri uri) async {
    final req = await _client().getUrl(uri).timeout(_requestTimeout);
    final resp = await req.close().timeout(_requestTimeout);
    if (resp.statusCode != HttpStatus.ok) {
      await resp.drain<void>();
      return null;
    }
    return resp.transform(utf8.decoder).join().timeout(_requestTimeout);
  }

  Future<({int statusCode, Object? json})> _getJsonWithStatus(Uri uri) async {
    final req = await _client().getUrl(uri).timeout(_requestTimeout);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final resp = await req.close().timeout(_requestTimeout);
    if (resp.statusCode != HttpStatus.ok) {
      await resp.drain<void>();
      return (statusCode: resp.statusCode, json: null);
    }
    final body = await resp
        .transform(utf8.decoder)
        .join()
        .timeout(_requestTimeout);
    return (statusCode: resp.statusCode, json: jsonDecode(body));
  }

  @override
  void resetNetworkState() {
    if (_disposed) return;
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _httpClient?.close(force: true);
    _httpClient = null;
  }
}

String _norm(String input) {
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

double _overlap(String expected, String candidate) {
  final a = expected.split(' ').where((t) => t.length >= 2).toSet();
  final b = candidate.split(' ').where((t) => t.length >= 2).toSet();
  if (a.isEmpty || b.isEmpty) return 0.0;
  return a.where(b.contains).length / a.length;
}

bool _active(AudioResolverContinuationCallback? cb) {
  try {
    return cb?.call() ?? true;
  } catch (_) {
    return false;
  }
}

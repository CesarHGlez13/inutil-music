import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/platform/app_platform.dart';
import '../../core/utils/background_work.dart';
import '../player/playback_network_pressure.dart';
import '../player/visual_load_diagnostics.dart';
import '../visual_track_identity.dart';

typedef ArtworkJsonFetcher = Future<Map<String, dynamic>?> Function(Uri uri);
typedef ArtworkTextFetcher = Future<String?> Function(Uri uri);

class AppleAnimatedArtworkTrack {
  const AppleAnimatedArtworkTrack({
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.preferVertical,
  });

  final String title;
  final String artist;
  final String album;
  final Duration duration;
  final bool preferVertical;

  @override
  bool operator ==(Object other) =>
      other is AppleAnimatedArtworkTrack &&
      title == other.title &&
      artist == other.artist &&
      album == other.album &&
      duration == other.duration &&
      preferVertical == other.preferVertical;

  @override
  int get hashCode =>
      Object.hash(title, artist, album, duration, preferVertical);
}

/// Resolves Apple Music animated artwork without interrupting the still cover.
/// m8tec is tried first; boidu.dev is used when it cannot serve a playable MP4.
class AppleAnimatedArtworkResolver {
  // Adaptive Apple HLS video quality ladder:
  // - On normal/Wi-Fi networks: prefer crisp 1080p (up to 1440px for 3:4 tall
  //   Apple covers like 960x1280 / 1080x1440) and HIGHEST clean bitrate within
  //   the 6.5 Mbps ceiling so animated artwork is razor-sharp instead of blocky.
  // - On weak/slow networks (`preferLowBandwidth`): step down to 720p (<= 2.8
  //   Mbps) while still picking the cleanest bitrate within budget so audio is
  //   never starved.
  static const _maxVideoDimension = 1440;
  static const _hdTargetVideoDimension = 1080;
  static const _hdPreferredVideoBandwidth = 6500000;
  static const _lowBwTargetVideoDimension = 720;
  static const _lowBwPreferredVideoBandwidth = 2800000;
  static const _maxVideoBandwidth = 9000000;
  static const _maxArtworkCacheEntries = 500;
  static const _maxAlbumCacheEntries = 250;
  static const _maxCoverCacheEntries = 400;
  static const _positiveDiskTtl = Duration(days: 7);
  static const _negativeDiskTtl = Duration(hours: 12);
  // Bumped to v2 so previously cached low-bitrate 720p URLs refresh to HD.
  static const _diskCacheFileName = 'apple_visual_url_cache_v2.json';

  static HttpClient? _sharedHttpClient;

  /// Closes pooled keep-alive sockets after a live network transport change
  /// (`Wi-Fi <-> Mobile Data`) so animated artwork lookups recover immediately.
  static void resetSharedHttpClient() {
    final stale = _sharedHttpClient;
    _sharedHttpClient = null;
    stale?.close(force: true);
  }

  static HttpClient _httpClient() {
    final existing = _sharedHttpClient;
    if (existing != null) return existing;
    final created = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 6;
    _sharedHttpClient = created;
    return created;
  }

  AppleAnimatedArtworkResolver({
    ArtworkJsonFetcher? fetchJson,
    ArtworkTextFetcher? fetchText,
    bool? persistToDisk,
    Future<Directory> Function()? cacheDirectoryProvider,
    bool Function()? preferLowBandwidth,
  }) : _fetchJson = fetchJson ?? _requestJson,
       _fetchText = fetchText ?? _requestText,
       _persistToDisk =
           persistToDisk ??
           (!AppPlatform.isFlutterTest &&
               fetchJson == null &&
               fetchText == null),
       _cacheDirectoryProvider =
           cacheDirectoryProvider ?? getApplicationSupportDirectory,
       _preferLowBandwidth =
           preferLowBandwidth ??
           (() => PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals);

  final ArtworkJsonFetcher _fetchJson;
  final ArtworkTextFetcher _fetchText;
  final bool _persistToDisk;
  final Future<Directory> Function() _cacheDirectoryProvider;
  final bool Function() _preferLowBandwidth;
  final Map<String, _CachedArtwork> _cache = {};
  final Map<String, _CachedArtwork> _albumCache = {};
  final Map<String, Future<Uri?>> _inFlight = {};
  final Map<String, _CachedCover> _coverCache = {};
  final Map<String, Future<String?>> _coverInFlight = {};
  final Map<String, Uri> _playlistCache = {};

  Future<void>? _diskLoadFuture;
  bool _diskLoaded = false;
  Timer? _diskFlushTimer;

  Future<void> _ensureDiskLoaded() {
    if (!_persistToDisk || _diskLoaded) return Future.value();
    return _diskLoadFuture ??= _loadFromDisk();
  }

  /// Eagerly loads the persistent disk URL cache into memory at startup so
  /// Frame-0 playback checks resolve synchronously in < 0.1 ms.
  void warmupDiskCache() {
    if (_persistToDisk && !_diskLoaded) {
      unawaited(_ensureDiskLoaded());
    }
  }

  /// Synchronous Frame-0 peek into the already-loaded memory/disk cache.
  /// Returns `known: true` when either a valid URL or a confirmed negative miss
  /// is already cached for [track].
  ({bool known, Uri? url}) peekCached(AppleAnimatedArtworkTrack track) {
    if (track.title.trim().isEmpty || track.artist.trim().isEmpty) {
      return (known: true, url: null);
    }
    final now = DateTime.now();
    final baseKey = _canonicalTrackKey(track);
    final baseCached = _cache[baseKey];
    if (baseCached != null &&
        baseCached.url != null &&
        baseCached.expires.isAfter(now)) {
      return (known: true, url: baseCached.url);
    }
    final albumQualifiedKey = _canonicalTrackKeyWithAlbum(track);
    final exactCached = _cache[albumQualifiedKey];
    if (exactCached != null && exactCached.expires.isAfter(now)) {
      return (known: true, url: exactCached.url);
    }
    final albumKey = _albumCacheKey(track);
    if (albumKey != null) {
      final albumHit = _albumCache[albumKey];
      if (albumHit != null &&
          albumHit.url != null &&
          albumHit.expires.isAfter(now)) {
        return (known: true, url: albumHit.url);
      }
    }
    return (known: false, url: null);
  }

  /// Synchronous Frame-0 peek for 1200×1200 high-res cover upgrades.
  ({bool known, String? url}) peekCachedHighResCover(
    AppleAnimatedArtworkTrack track,
  ) {
    final title = cleanVisualTrackTitle(track.title);
    final artist = primaryVisualArtist(track.artist);
    if (title.isEmpty || artist.isEmpty) {
      return (known: true, url: null);
    }
    final key = '${normalVisualText(title)}|${normalVisualText(artist)}';
    final cached = _coverCache[key];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return (known: true, url: cached.url);
    }
    return (known: false, url: null);
  }

  Future<void> _loadFromDisk() async {
    try {
      final dir = await _cacheDirectoryProvider();
      final file = File('${dir.path}${Platform.pathSeparator}$_diskCacheFileName');
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final now = DateTime.now();

      void loadArtMap(Object? section, Map<String, _CachedArtwork> target) {
        if (section is! Map) return;
        for (final entry in section.entries) {
          final key = entry.key;
          final val = entry.value;
          if (key is! String || val is! Map) continue;
          final expMs = (val['e'] as num?)?.toInt();
          if (expMs == null) continue;
          final expires = DateTime.fromMillisecondsSinceEpoch(expMs);
          if (!expires.isAfter(now)) continue;
          final rawUrl = val['u'] as String?;
          final uri = rawUrl == null ? null : Uri.tryParse(rawUrl);
          if (rawUrl != null && uri == null) continue;
          target.putIfAbsent(key, () => _CachedArtwork(uri, expires));
        }
      }

      loadArtMap(decoded['artwork'], _cache);
      loadArtMap(decoded['album'], _albumCache);

      final coverSection = decoded['cover'];
      if (coverSection is Map) {
        for (final entry in coverSection.entries) {
          final key = entry.key;
          final val = entry.value;
          if (key is! String || val is! Map) continue;
          final expMs = (val['e'] as num?)?.toInt();
          if (expMs == null) continue;
          final expires = DateTime.fromMillisecondsSinceEpoch(expMs);
          if (!expires.isAfter(now)) continue;
          final rawUrl = val['u'] as String?;
          _coverCache.putIfAbsent(key, () => _CachedCover(rawUrl, expires));
        }
      }
    } catch (_) {
      // Corrupt or unreadable disk cache must never affect playback.
    } finally {
      _diskLoaded = true;
    }
  }

  void _scheduleDiskFlush() {
    if (!_persistToDisk) return;
    _diskFlushTimer?.cancel();
    _diskFlushTimer = Timer(const Duration(milliseconds: 1500), () {
      _diskFlushTimer = null;
      unawaited(_flushToDisk());
    });
  }

  Future<void> _flushToDisk() async {
    if (!_persistToDisk) return;
    try {
      final dir = await _cacheDirectoryProvider();
      await dir.create(recursive: true);
      final now = DateTime.now();
      final payload = <String, Object>{
        'artwork': <String, Object>{
          for (final e in _cache.entries)
            if (e.value.expires.isAfter(now))
              e.key: <String, Object?>{
                'u': e.value.url?.toString(),
                'e': e.value.expires.millisecondsSinceEpoch,
              },
        },
        'album': <String, Object>{
          for (final e in _albumCache.entries)
            if (e.value.url != null && e.value.expires.isAfter(now))
              e.key: <String, Object?>{
                'u': e.value.url!.toString(),
                'e': e.value.expires.millisecondsSinceEpoch,
              },
        },
        'cover': <String, Object>{
          for (final e in _coverCache.entries)
            if (e.value.expires.isAfter(now))
              e.key: <String, Object?>{
                'u': e.value.url,
                'e': e.value.expires.millisecondsSinceEpoch,
              },
        },
      };
      final target = File(
        '${dir.path}${Platform.pathSeparator}$_diskCacheFileName',
      );
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await tmp.rename(target.path);
    } catch (error) {
      if (kDebugMode) debugPrint('[apple_animated_artwork_resolver] ignored: $error');
    }
  }

  static String _canonicalTrackKey(AppleAnimatedArtworkTrack track) {
    final title = normalVisualText(cleanVisualTrackTitle(track.title));
    final artist = normalVisualText(primaryVisualArtist(track.artist));
    return '$title|$artist|${track.preferVertical ? "v" : "s"}';
  }

  static String _canonicalTrackKeyWithAlbum(AppleAnimatedArtworkTrack track) {
    final base = _canonicalTrackKey(track);
    final album = normalVisualText(track.album);
    return album.isEmpty ? base : '$base|al:$album';
  }

  /// Resolves an official 1200×1200 Apple Music / iTunes album cover URL so
  /// tracks that only have low-res YouTube video frames (e.g. 480×360
  /// `hqdefault.jpg`) display crisp full-screen editorial artwork.
  Future<String?> resolveHighResCover(AppleAnimatedArtworkTrack track) async {
    final title = cleanVisualTrackTitle(track.title);
    final artist = primaryVisualArtist(track.artist);
    if (title.isEmpty || artist.isEmpty) {
      return null;
    }
    await _ensureDiskLoaded();
    final key = '${normalVisualText(title)}|${normalVisualText(artist)}';
    final cached = _coverCache[key];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.url;
    }
    return _coverInFlight.putIfAbsent(key, () async {
      String? coverUrl;
      try {
        final data = await _fetchJson(
          Uri.https('itunes.apple.com', '/search', {
            'term': '$title $artist',
            'entity': 'song',
            'limit': '10',
          }),
        );
        final results = data?['results'];
        if (results is List) {
          for (final item in results) {
            if (item is! Map) continue;
            final name = item['trackName'];
            final performer = item['artistName'];
            final rawArt = item['artworkUrl100'] ?? item['artworkUrl60'];
            if (name is! String ||
                performer is! String ||
                rawArt is! String ||
                !sameVisualTitle(title, name) ||
                !sameVisualArtist(track.artist, performer)) {
              continue;
            }
            coverUrl = rawArt.replaceFirst(
              RegExp(r'/\d+x\d+[a-z]*\.(?:jpg|png|webp)$', caseSensitive: false),
              '/1200x1200bb.jpg',
            );
            break;
          }
        }
      } catch (_) {
        // Network failures must never affect playback.
      } finally {
        _coverInFlight.remove(key);
      }
      _coverCache[key] = _CachedCover(
        coverUrl,
        DateTime.now().add(
          coverUrl == null
              ? (_persistToDisk ? _negativeDiskTtl : const Duration(minutes: 5))
              : (_persistToDisk ? _positiveDiskTtl : const Duration(hours: 6)),
        ),
      );
      while (_coverCache.length > _maxCoverCacheEntries) {
        _coverCache.remove(_coverCache.keys.first);
      }
      _scheduleDiskFlush();
      return coverUrl;
    });
  }

  static String? _albumCacheKey(AppleAnimatedArtworkTrack track) {
    final album = track.album.trim();
    if (album.isEmpty ||
        RegExp(
          r'^(youtube music|unknown album|single)$',
          caseSensitive: false,
        ).hasMatch(album)) {
      return null;
    }
    final artist = normalVisualText(primaryVisualArtist(track.artist));
    final normalizedAlbum = normalVisualText(album);
    if (artist.isEmpty || normalizedAlbum.isEmpty) return null;
    return '$artist|$normalizedAlbum|${track.preferVertical ? "v" : "s"}';
  }

  Future<Uri?> resolve(AppleAnimatedArtworkTrack track) async {
    if (track.title.trim().isEmpty || track.artist.trim().isEmpty) {
      return null;
    }
    await _ensureDiskLoaded();
    final now = DateTime.now();
    final baseKey = _canonicalTrackKey(track);
    final albumQualifiedKey = _canonicalTrackKeyWithAlbum(track);

    // 1. Positive hit under canonical title|artist|orientation works regardless
    //    of duration or album metadata differences across callers.
    final baseCached = _cache[baseKey];
    if (baseCached != null &&
        baseCached.url != null &&
        baseCached.expires.isAfter(now)) {
      logVisualLoad(
        'apple lookup memory-cache hit',
        track: '${track.title}|${track.artist}',
      );
      return baseCached.url;
    }

    // 2. Exact track+album negative or positive cache hit.
    final exactCached = _cache[albumQualifiedKey];
    if (exactCached != null && exactCached.expires.isAfter(now)) {
      logVisualLoad(
        'apple lookup memory-cache hit',
        track: '${track.title}|${track.artist}',
      );
      return exactCached.url;
    }

    // 3. Album-level positive hit (different songs from the same animated album).
    final albumKey = _albumCacheKey(track);
    if (albumKey != null) {
      final albumHit = _albumCache[albumKey];
      if (albumHit != null &&
          albumHit.url != null &&
          albumHit.expires.isAfter(now)) {
        logVisualLoad(
          'apple lookup album-cache hit',
          track: '${track.title}|${track.artist}',
        );
        return albumHit.url;
      }
    }

    // 4. Deduplicate in-flight requests by canonical track key so Home shelf,
    //    Smart Cache, prewarmNext, and PlayerPanel share the exact same HTTP
    //    resolution even when duration or album metadata differs slightly.
    final existingInFlight = _inFlight[albumQualifiedKey] ?? _inFlight[baseKey];
    if (existingInFlight != null) {
      return existingInFlight;
    }

    late final Future<Uri?> future;
    future = () async {
      final timer = Stopwatch()..start();
      Uri? url;
      try {
        url = await _resolveUncached(track);
      } catch (_) {
        // Network, provider or playlist errors never affect audio playback.
      } finally {
        _inFlight.remove(albumQualifiedKey);
        if (identical(_inFlight[baseKey], future)) {
          _inFlight.remove(baseKey);
        }
      }
      final expires = DateTime.now().add(
        url == null
            ? (_persistToDisk ? _negativeDiskTtl : const Duration(minutes: 2))
            : (_persistToDisk ? _positiveDiskTtl : const Duration(hours: 3)),
      );
      _cache[albumQualifiedKey] = _CachedArtwork(url, expires);
      if (url != null) {
        _cache[baseKey] = _CachedArtwork(url, expires);
      }
      while (_cache.length > _maxArtworkCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      if (url != null && albumKey != null) {
        _albumCache[albumKey] = _CachedArtwork(url, expires);
        while (_albumCache.length > _maxAlbumCacheEntries) {
          _albumCache.remove(_albumCache.keys.first);
        }
      }
      _scheduleDiskFlush();
      logVisualLoad(
        url == null ? 'apple lookup unavailable' : 'apple lookup resolved',
        track: '${track.title}|${track.artist}',
        elapsedMs: timer.elapsedMilliseconds,
      );
      return url;
    }();
    _inFlight[albumQualifiedKey] = future;
    _inFlight.putIfAbsent(baseKey, () => future);
    return future;
  }

  Future<Uri?> _resolveUncached(AppleAnimatedArtworkTrack track) async {
    final artist = primaryVisualArtist(track.artist);
    final title = cleanVisualTrackTitle(track.title);
    final album = track.album.trim();
    final knownAlbum =
        album.isNotEmpty &&
        !RegExp(
          r'^(youtube music|unknown album|single)$',
          caseSensitive: false,
        ).hasMatch(album);
    if (knownAlbum) {
      try {
        final providerTimer = Stopwatch()..start();
        final data = await _fetchJson(
          Uri.https('artwork.m8tec.top', '/api/v1/artwork/search', {
            'artist': artist,
            'album': album,
            if (title.isNotEmpty) 'title': title,
          }),
        );
        logVisualLoad(
          'apple m8tec response',
          track: '${track.title}|${track.artist}',
          elapsedMs: providerTimer.elapsedMilliseconds,
        );
        if (data != null &&
            data['artist'] is String &&
            sameVisualArtist(track.artist, data['artist'] as String) &&
            data['album'] is String &&
            normalVisualText(album) ==
                normalVisualText(data['album'] as String)) {
          final hls =
              _appleUrl(
                track.preferVertical ? data['url_tall'] : data['url'],
                '.m3u8',
              ) ??
              _appleUrl(data['url'], '.m3u8');
          if (hls != null) {
            final mp4 = await _playlistMp4(hls);
            logVisualLoad(
              'apple m8tec playlist',
              track: '${track.title}|${track.artist}',
              elapsedMs: providerTimer.elapsedMilliseconds,
            );
            if (mp4 != null) return mp4;
          }
        }
      } catch (_) {
        logVisualLoad(
          'apple m8tec failed',
          track: '${track.title}|${track.artist}',
        );
        // Continue with the secondary source.
      }
    }

    final initialQuery = <String, String>{
      's': title,
      'a': artist,
      if (knownAlbum) 'al': album,
      if (track.duration > Duration.zero) 'd': '${track.duration.inSeconds}',
    };
    final queries = <Map<String, String>>[
      initialQuery,
      if (initialQuery.containsKey('d'))
        <String, String>{...initialQuery}..remove('d'),
    ];
    for (final query in queries) {
      final result = await _boiduMp4(
        query,
        title,
        track.artist,
        track.preferVertical,
      );
      if (result != null) return result;
    }

    // YouTube often supplies a video or single's album, or no album at all.
    // Consult Apple's song catalog after direct lookups miss even when boidu
    // found no song; otherwise a valid animated album can never be reached.
    // Keep this bounded to two verified editions.
    final catalogEditions = await _catalogEditions(track, title, artist);
    final candidateAltAlbums = catalogEditions.alternateAlbums
        .where((alt) => normalVisualText(alt) != normalVisualText(album))
        .toList(growable: false);
    if (candidateAltAlbums.isNotEmpty) {
      final altResults = await Future.wait<Uri?>(
        candidateAltAlbums.map(
          (alternativeAlbum) => _boiduMp4(
            {'s': title, 'a': artist, 'al': alternativeAlbum},
            title,
            track.artist,
            track.preferVertical,
          ),
        ),
      );
      for (final result in altResults) {
        if (result != null) return result;
      }
    }
    // If boidu missed, query m8tec's direct Apple Music URL endpoint using the
    // canonical `collectionViewUrl` returned by iTunes Search (handles accents
    // like GENESIS vs GÉNESIS and deluxe/regional titles reliably).
    if (catalogEditions.appleAlbumUrls.isNotEmpty) {
      final urlResults = await Future.wait<Uri?>(
        catalogEditions.appleAlbumUrls.map(
          (appleUrl) => _m8tecByUrl(
            appleUrl,
            track.title,
            track.artist,
            track.preferVertical,
          ),
        ),
      );
      for (final result in urlResults) {
        if (result != null) return result;
      }
    }
    // When YouTube passes a single/edition album name (e.g. `al=abcdefu`) that
    // matches a static-only edition on boidu and iTunes exposes no alternate
    // album, retry boidu without `al` so Apple's canonical animated edition
    // can still be resolved.
    if (knownAlbum && catalogEditions.alternateAlbums.isEmpty) {
      final result = await _boiduMp4(
        {'s': title, 'a': artist},
        title,
        track.artist,
        track.preferVertical,
      );
      if (result != null) return result;
    }
    return null;
  }

  Future<Uri?> _m8tecByUrl(
    String appleMusicUrl,
    String title,
    String artist,
    bool preferVertical,
  ) async {
    try {
      final providerTimer = Stopwatch()..start();
      final data = await _fetchJson(
        Uri.https('artwork.m8tec.top', '/api/v1/artwork/url', {
          'url': appleMusicUrl,
        }),
      );
      logVisualLoad(
        'apple m8tec url response',
        track: '$title|$artist',
        elapsedMs: providerTimer.elapsedMilliseconds,
      );
      if (data == null ||
          data['artist'] is! String ||
          !sameVisualArtist(artist, data['artist'] as String)) {
        return null;
      }
      final hls =
          _appleUrl(
            preferVertical ? data['url_tall'] : data['url'],
            '.m3u8',
          ) ??
          _appleUrl(data['url'], '.m3u8');
      if (hls == null) return null;
      return await _playlistMp4(hls);
    } catch (_) {
      return null;
    }
  }

  Future<Uri?> _boiduMp4(
    Map<String, String> query,
    String title,
    String artist,
    bool preferVertical,
  ) async {
    try {
      final providerTimer = Stopwatch()..start();
      final data = await _fetchJson(Uri.https('artwork.boidu.dev', '/', query));
      logVisualLoad(
        'apple boidu response',
        track: '$title|$artist',
        elapsedMs: providerTimer.elapsedMilliseconds,
      );
      if (data == null ||
          data['name'] is! String ||
          !sameVisualTitle(title, data['name'] as String) ||
          data['artist'] is! String ||
          !sameVisualArtist(artist, data['artist'] as String)) {
        return null;
      }
      final hls =
          _appleUrl(
            preferVertical ? data['animatedVertical'] : data['animated'],
            '.m3u8',
          ) ??
          _appleUrl(data['animated'], '.m3u8');
      if (hls != null) {
        final mp4 = await _playlistMp4(hls);
        logVisualLoad(
          'apple boidu playlist',
          track: '$title|$artist',
          elapsedMs: providerTimer.elapsedMilliseconds,
        );
        if (mp4 != null) return mp4;
      }
      return _boundedDirectMp4(
            preferVertical ? data['videoUrlVertical'] : data['videoUrl'],
          ) ??
          _boundedDirectMp4(data['videoUrl']);
    } catch (_) {
      logVisualLoad('apple boidu failed', track: '$title|$artist');
      return null;
    }
  }

  Future<({List<String> alternateAlbums, List<String> appleAlbumUrls})>
  _catalogEditions(
    AppleAnimatedArtworkTrack track,
    String title,
    String artist,
  ) async {
    try {
      final data = await _fetchJson(
        Uri.https('itunes.apple.com', '/search', {
          'term': '$title $artist',
          'entity': 'song',
          'limit': '25',
        }),
      );
      final results = data?['results'];
      if (results is! List) {
        return (alternateAlbums: const <String>[], appleAlbumUrls: const <String>[]);
      }
      final albums = <String>[];
      final appleUrls = <String>[];
      final originalAlbum = normalVisualText(track.album);
      for (final item in results) {
        if (item is! Map) continue;
        final name = item['trackName'];
        final performer = item['artistName'];
        final collection = item['collectionName'];
        if (name is! String ||
            performer is! String ||
            collection is! String ||
            !sameVisualTitle(title, name) ||
            !sameVisualArtist(track.artist, performer) ||
            RegExp(
              r'\b(?:remix|live|acoustic|instrumental|karaoke)\b',
              caseSensitive: false,
            ).hasMatch(collection)) {
          continue;
        }
        final durationMs = item['trackTimeMillis'];
        if (track.duration > Duration.zero &&
            durationMs is num &&
            (track.duration.inMilliseconds - durationMs).abs() > 60000) {
          continue;
        }
        final rawCollectionUrl = item['collectionViewUrl'];
        final parsedUrl = rawCollectionUrl is String
            ? Uri.tryParse(rawCollectionUrl)
            : null;
        if (parsedUrl != null &&
            parsedUrl.scheme == 'https' &&
            parsedUrl.host == 'music.apple.com' &&
            appleUrls.length < 2 &&
            !appleUrls.contains(rawCollectionUrl)) {
          appleUrls.add(rawCollectionUrl as String);
        }
        final normalizedAlbum = normalVisualText(collection);
        if (albums.length < 2 &&
            normalizedAlbum != originalAlbum &&
            !albums.any(
              (other) => normalVisualText(other) == normalizedAlbum,
            )) {
          albums.add(collection);
        }
        if (albums.length == 2 && appleUrls.length == 2) break;
      }
      return (alternateAlbums: albums, appleAlbumUrls: appleUrls);
    } catch (_) {
      return (alternateAlbums: const <String>[], appleAlbumUrls: const <String>[]);
    }
  }

  Future<Uri?> _playlistMp4(
    Uri master, [
    int depth = 0,
    int? selectedDimension,
  ]) async {
    if (depth > 2) return null;
    final lowBw = _preferLowBandwidth();
    final masterKey = '${lowBw ? "lo" : "hd"}|${master.toString()}';
    final cachedMp4 = _playlistCache[masterKey];
    if (cachedMp4 != null) return cachedMp4;
    final text = await _fetchText(master);
    if (text == null || !text.startsWith('#EXTM3U')) return null;
    final lines = text.split(RegExp(r'\r?\n'));
    // A media playlist points to a single fragmented MP4 through EXT-X-MAP.
    if (text.contains('#EXT-X-MAP:')) {
      if (selectedDimension == null && !_isBoundedVideoPath(master.path)) {
        return null;
      }
      final map = RegExp(r'#EXT-X-MAP:URI="([^"]+\.mp4)"').firstMatch(text);
      final resolved = map == null
          ? null
          : _appleUrl(master.resolve(map.group(1)!), '.mp4');
      if (resolved != null) {
        _playlistCache[masterKey] = resolved;
        if (_playlistCache.length > 200) {
          _playlistCache.remove(_playlistCache.keys.first);
        }
      }
      return resolved;
    }
    final variants = <(int, int, Uri)>[];
    for (var i = 0; i < lines.length - 1; i++) {
      final line = lines[i];
      if (!line.startsWith('#EXT-X-STREAM-INF:') ||
          !line.contains('CODECS="avc1.')) {
        continue;
      }
      final dimensions = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
      final width = int.tryParse(dimensions?.group(1) ?? '') ?? 0;
      final height = int.tryParse(dimensions?.group(2) ?? '') ?? 0;
      final longestSide = width > height ? width : height;
      final bandwidth =
          int.tryParse(
            RegExp(r'(?:^|[:,])BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ??
                '',
          ) ??
          0;
      final uri = _appleUrl(master.resolve(lines[i + 1].trim()), '.m3u8');
      if (uri != null &&
          width > 0 &&
          height > 0 &&
          longestSide <= _maxVideoDimension &&
          bandwidth > 0 &&
          bandwidth <= _maxVideoBandwidth) {
        variants.add((longestSide, bandwidth, uri));
      }
    }
    if (variants.isEmpty) return null;
    final targetDim = lowBw
        ? _lowBwTargetVideoDimension
        : _hdTargetVideoDimension;
    final preferredBw = lowBw
        ? _lowBwPreferredVideoBandwidth
        : _hdPreferredVideoBandwidth;
    final withinBudget = variants.where((v) => v.$2 <= preferredBw).toList();
    final pool = withinBudget.isNotEmpty ? withinBudget : variants;
    // Pick the sharpest variant closest to targetDim, preferring higher
    // resolution on tie and HIGHEST bitrate within budget (never the lowest
    // blocky compression tier).
    pool.sort((a, b) {
      final dimCmp = (a.$1 - targetDim).abs().compareTo(
        (b.$1 - targetDim).abs(),
      );
      if (dimCmp != 0) return dimCmp;
      final higherRes = b.$1.compareTo(a.$1);
      if (higherRes != 0) return higherRes;
      return b.$2.compareTo(a.$2);
    });
    final resolved = await _playlistMp4(
      pool.first.$3,
      depth + 1,
      pool.first.$1,
    );
    if (resolved != null) {
      _playlistCache[masterKey] = resolved;
      if (_playlistCache.length > 200) {
        _playlistCache.remove(_playlistCache.keys.first);
      }
    }
    return resolved;
  }

  static Uri? _boundedDirectMp4(Object? value) {
    final uri = _appleUrl(value, '.mp4');
    return uri != null && _isBoundedVideoPath(uri.path) ? uri : null;
  }

  static bool _isBoundedVideoPath(String path) {
    final dimensions = RegExp(r'_(\d+)x(\d+)(?:-|\.)').firstMatch(path);
    if (dimensions == null) return false;
    final width = int.tryParse(dimensions.group(1)!) ?? 0;
    final height = int.tryParse(dimensions.group(2)!) ?? 0;
    return width >= 240 &&
        height >= 240 &&
        width <= _maxVideoDimension &&
        height <= _maxVideoDimension;
  }

  static Uri? _appleUrl(Object? value, String extension) {
    final uri = value is Uri
        ? value
        : Uri.tryParse(value is String ? value : '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'mvod.itunes.apple.com' ||
        !uri.path.toLowerCase().endsWith(extension)) {
      return null;
    }
    return uri;
  }

  static Future<Map<String, dynamic>?> _requestJson(Uri uri) async {
    final text = await _requestText(uri);
    if (text == null) return null;
    return parseJsonInBackground(text, _jsonMap);
  }

  static Map<String, dynamic>? _jsonMap(Object? value) =>
      value is Map<String, dynamic> ? value : null;

  static Future<String?> _requestText(Uri uri) async {
    final client = _httpClient();
    HttpClientRequest? request;
    try {
      request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > 256 * 1024) {
        await response.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 5))) {
        bytes.addAll(chunk);
        if (bytes.length > 256 * 1024) return null;
      }
      return await decodeUtf8InBackground(bytes);
    } catch (_) {
      try {
        request?.abort();
      } catch (error) {
      if (kDebugMode) debugPrint('[apple_animated_artwork_resolver] ignored: $error');
    }
      return null;
    }
  }
}

class _CachedArtwork {
  const _CachedArtwork(this.url, this.expires);
  final Uri? url;
  final DateTime expires;
}

class _CachedCover {
  const _CachedCover(this.url, this.expires);
  final String? url;
  final DateTime expires;
}

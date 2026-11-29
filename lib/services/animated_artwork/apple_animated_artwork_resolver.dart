import 'dart:async';
import 'dart:io';

import '../../core/utils/background_work.dart';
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
  static const _maxVideoDimension = 1440;
  static const _targetVideoDimension = 1080;
  static const _maxVideoBandwidth = 6000000;

  AppleAnimatedArtworkResolver({
    ArtworkJsonFetcher? fetchJson,
    ArtworkTextFetcher? fetchText,
  }) : _fetchJson = fetchJson ?? _requestJson,
       _fetchText = fetchText ?? _requestText;

  final ArtworkJsonFetcher _fetchJson;
  final ArtworkTextFetcher _fetchText;
  final Map<AppleAnimatedArtworkTrack, _CachedArtwork> _cache = {};
  final Map<String, _CachedArtwork> _albumCache = {};
  final Map<AppleAnimatedArtworkTrack, Future<Uri?>> _inFlight = {};
  final Map<String, _CachedCover> _coverCache = {};
  final Map<String, Future<String?>> _coverInFlight = {};

  /// Resolves an official 1200×1200 Apple Music / iTunes album cover URL so
  /// tracks that only have low-res YouTube video frames (e.g. 480×360
  /// `hqdefault.jpg`) display crisp full-screen editorial artwork.
  Future<String?> resolveHighResCover(AppleAnimatedArtworkTrack track) {
    final title = cleanVisualTrackTitle(track.title);
    final artist = primaryVisualArtist(track.artist);
    if (title.isEmpty || artist.isEmpty) {
      return Future.value(null);
    }
    final key = '${normalVisualText(title)}|${normalVisualText(artist)}';
    final cached = _coverCache[key];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return Future.value(cached.url);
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
              ? const Duration(minutes: 5)
              : const Duration(hours: 6),
        ),
      );
      if (_coverCache.length > 120) _coverCache.remove(_coverCache.keys.first);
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

  Future<Uri?> resolve(AppleAnimatedArtworkTrack track) {
    if (track.title.trim().isEmpty || track.artist.trim().isEmpty) {
      return Future.value(null);
    }
    final cached = _cache[track];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      logVisualLoad(
        'apple lookup memory-cache hit',
        track: '${track.title}|${track.artist}',
      );
      return Future.value(cached.url);
    }
    final albumKey = _albumCacheKey(track);
    if (albumKey != null) {
      final albumHit = _albumCache[albumKey];
      if (albumHit != null &&
          albumHit.url != null &&
          albumHit.expires.isAfter(DateTime.now())) {
        logVisualLoad(
          'apple lookup album-cache hit',
          track: '${track.title}|${track.artist}',
        );
        return Future.value(albumHit.url);
      }
    }
    return _inFlight.putIfAbsent(track, () async {
      final timer = Stopwatch()..start();
      Uri? url;
      try {
        url = await _resolveUncached(track);
      } catch (_) {
        // Network, provider or playlist errors never affect audio playback.
      } finally {
        _inFlight.remove(track);
      }
      final expires = DateTime.now().add(
        url == null ? const Duration(minutes: 2) : const Duration(hours: 3),
      );
      _cache[track] = _CachedArtwork(url, expires);
      if (_cache.length > 100) _cache.remove(_cache.keys.first);
      if (url != null && albumKey != null) {
        _albumCache[albumKey] = _CachedArtwork(url, expires);
        if (_albumCache.length > 60) _albumCache.remove(_albumCache.keys.first);
      }
      logVisualLoad(
        url == null ? 'apple lookup unavailable' : 'apple lookup resolved',
        track: '${track.title}|${track.artist}',
        elapsedMs: timer.elapsedMilliseconds,
      );
      return url;
    });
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
    for (final alternativeAlbum in catalogEditions.alternateAlbums) {
      if (normalVisualText(alternativeAlbum) == normalVisualText(album)) {
        continue;
      }
      final result = await _boiduMp4(
        {'s': title, 'a': artist, 'al': alternativeAlbum},
        title,
        track.artist,
        track.preferVertical,
      );
      if (result != null) return result;
    }
    // If boidu missed, query m8tec's direct Apple Music URL endpoint using the
    // canonical `collectionViewUrl` returned by iTunes Search (handles accents
    // like GENESIS vs GÉNESIS and deluxe/regional titles reliably).
    for (final appleUrl in catalogEditions.appleAlbumUrls) {
      final result = await _m8tecByUrl(
        appleUrl,
        track.title,
        track.artist,
        track.preferVertical,
      );
      if (result != null) return result;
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
    final text = await _fetchText(master);
    if (text == null || !text.startsWith('#EXTM3U')) return null;
    final lines = text.split(RegExp(r'\r?\n'));
    // A media playlist points to a single fragmented MP4 through EXT-X-MAP.
    if (text.contains('#EXT-X-MAP:')) {
      if (selectedDimension == null && !_isBoundedVideoPath(master.path)) {
        return null;
      }
      final map = RegExp(r'#EXT-X-MAP:URI="([^"]+\.mp4)"').firstMatch(text);
      return map == null
          ? null
          : _appleUrl(master.resolve(map.group(1)!), '.mp4');
    }
    final variants = <(int, Uri)>[];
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
        variants.add((longestSide, uri));
      }
    }
    if (variants.isEmpty) return null;
    // Prefer a 720-ish H.264 stream without loading oversized artwork.
    variants.sort(
      (a, b) => (a.$1 - _targetVideoDimension).abs().compareTo(
        (b.$1 - _targetVideoDimension).abs(),
      ),
    );
    return _playlistMp4(variants.first.$2, depth + 1, variants.first.$1);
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
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > 256 * 1024) {
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 5))) {
        bytes.addAll(chunk);
        if (bytes.length > 256 * 1024) return null;
      }
      return await decodeUtf8InBackground(bytes);
    } finally {
      client.close(force: true);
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

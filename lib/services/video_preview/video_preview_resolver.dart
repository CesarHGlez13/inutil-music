import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../core/platform/app_platform.dart';
import '../visual_track_identity.dart';
import '../youtube_music/innertube_search_service.dart';
import '../youtube_music/playback/innertube_playback_service.dart';
import '../youtube_music/playback/innertube_video_id.dart';

typedef VideoPreviewJsonFetcher =
    Future<Map<String, dynamic>?> Function(Uri uri);

/// A short official music-video preview clip used for Spotify-style Canvas
/// backgrounds (Now Playing, Artist headers, Album headers) and the vertical
/// Video Preview Clips reel.
class VideoPreviewClip {
  const VideoPreviewClip({
    required this.videoUrl,
    required this.title,
    required this.artist,
    this.artworkUrl,
    this.genre,
    this.tags = const <String>[],
    this.duration,
    this.youtubeVideoId,
  });

  final Uri videoUrl;
  final String title;
  final String artist;
  final String? artworkUrl;
  final String? genre;
  final List<String> tags;
  final Duration? duration;

  /// Canonical 11-character YouTube video ID when resolved from YouTube
  /// InnerTube (used by `POST /v1/media/contribute` so the server never
  /// receives ephemeral signed `googlevideo.com` URLs).
  final String? youtubeVideoId;

  @override
  bool operator ==(Object other) =>
      other is VideoPreviewClip &&
      videoUrl == other.videoUrl &&
      title == other.title &&
      artist == other.artist;

  @override
  int get hashCode => Object.hash(videoUrl, title, artist);
}

class _CachedResult<T> {
  const _CachedResult(this.value, this.expiresAt);

  final T value;
  final DateTime expiresAt;
}

/// Resolves official music-video preview clips (H.264 `.m4v`/`.mp4`) via the
/// public iTunes Search catalog (`entity=musicVideo`).
///
/// Failures, timeouts, or offline states return `null` / empty lists so audio
/// playback and page rendering are never blocked.
class VideoPreviewResolver {
  VideoPreviewResolver({
    VideoPreviewJsonFetcher? fetchJson,
    DateTime Function()? clock,
    this.innerTubePlayback,
    this.catalog,
    bool? persistToDisk,
    Future<Directory> Function()? cacheDirectoryProvider,
  }) : _fetchJson = fetchJson ?? _requestJson,
       _clock = clock ?? DateTime.now,
       _persistToDisk =
           persistToDisk ?? (!AppPlatform.isFlutterTest && fetchJson == null),
       _cacheDirectoryProvider =
           cacheDirectoryProvider ?? getApplicationSupportDirectory;

  static const _cacheTtl = Duration(minutes: 20);
  static const _diskHitTtl = Duration(days: 7);
  static const _missTtl = Duration(minutes: 3);
  static const _maxCacheEntries = 200;
  static const _diskCacheFileName = 'video_preview_url_cache_v1.json';

  static HttpClient? _sharedHttpClient;

  static HttpClient _httpClient() {
    return _sharedHttpClient ??= (HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 4);
  }

  final VideoPreviewJsonFetcher _fetchJson;
  final DateTime Function() _clock;
  final InnerTubePlaybackService? innerTubePlayback;
  final InnerTubeSearchService? catalog;
  final bool _persistToDisk;
  final Future<Directory> Function() _cacheDirectoryProvider;
  final Map<String, _CachedResult<VideoPreviewClip?>> _trackCache = {};
  final Map<String, _CachedResult<List<VideoPreviewClip>>> _clipsCache = {};
  final Map<String, Future<VideoPreviewClip?>> _trackInFlight = {};
  final Map<String, Future<List<VideoPreviewClip>>> _clipsInFlight = {};

  Future<void>? _diskLoadFuture;
  bool _diskLoaded = false;
  Timer? _diskFlushTimer;

  Future<void> _ensureDiskLoaded() {
    if (!_persistToDisk || _diskLoaded) return Future.value();
    return _diskLoadFuture ??= _loadFromDisk();
  }

  /// Eagerly loads persisted iTunes preview URLs into memory at startup so
  /// Frame-0 Canvas resolution hits synchronously in < 0.1 ms.
  void warmupDiskCache() {
    if (_persistToDisk && !_diskLoaded) {
      unawaited(_ensureDiskLoaded());
    }
  }

  /// Synchronous Frame-0 peek into the loaded track preview cache.
  ({bool known, VideoPreviewClip? clip}) peekCachedForTrack({
    required String title,
    required String artist,
  }) {
    final cleanTitle = cleanVisualTrackTitle(title);
    final cleanArtist = primaryVisualArtist(artist);
    if (cleanTitle.isEmpty || cleanArtist.isEmpty) {
      return (known: true, clip: null);
    }
    final key =
        '${normalVisualText(cleanArtist)}|${normalVisualText(cleanTitle)}';
    final cached = _trackCache[key];
    if (cached != null && cached.expiresAt.isAfter(_clock())) {
      return (known: true, clip: cached.value);
    }
    return (known: false, clip: null);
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
      final now = _clock();
      for (final entry in decoded.entries) {
        final key = entry.key;
        final val = entry.value;
        if (key is! String || val is! Map) continue;
        final expMs = (val['e'] as num?)?.toInt();
        final urlStr = val['u'] as String?;
        final title = val['t'] as String?;
        final artist = val['a'] as String?;
        if (expMs == null || urlStr == null || title == null || artist == null) {
          continue;
        }
        final expires = DateTime.fromMillisecondsSinceEpoch(expMs);
        if (!expires.isAfter(now)) continue;
        final uri = Uri.tryParse(urlStr);
        if (uri == null || uri.scheme != 'https') continue;
        _trackCache.putIfAbsent(
          key,
          () => _CachedResult<VideoPreviewClip?>(
            VideoPreviewClip(
              videoUrl: uri,
              title: title,
              artist: artist,
              artworkUrl: val['art'] as String?,
              genre: val['g'] as String?,
            ),
            expires,
          ),
        );
      }
    } catch (_) {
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
      final now = _clock();
      final payload = <String, Object>{};
      for (final e in _trackCache.entries) {
        final clip = e.value.value;
        if (clip == null || !e.value.expiresAt.isAfter(now)) continue;
        // Only persist stable CDN URLs (iTunes/Apple). Never persist short-lived
        // signed YouTube googlevideo.com URLs across sessions.
        final host = clip.videoUrl.host.toLowerCase();
        if (!host.endsWith('apple.com')) continue;
        payload[e.key] = <String, Object?>{
          'u': clip.videoUrl.toString(),
          't': clip.title,
          'a': clip.artist,
          if (clip.artworkUrl != null) 'art': clip.artworkUrl,
          if (clip.genre != null) 'g': clip.genre,
          'e': e.value.expiresAt.millisecondsSinceEpoch,
        };
      }
      final target = File(
        '${dir.path}${Platform.pathSeparator}$_diskCacheFileName',
      );
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await tmp.rename(target.path);
    } catch (_) {}
  }

  /// Resolves the official music-video preview clip for a single song.
  ///
  /// Matches exact track title and artist first via iTunes. If no clip is found
  /// and the track has an associated YouTube video (or YouTube search is available),
  /// resolves the progressive MP4 format from InnerTube as a full video loop Canvas.
  Future<VideoPreviewClip?> resolveForTrack({
    required String title,
    required String artist,
    String? videoId,
  }) async {
    final cleanTitle = cleanVisualTrackTitle(title);
    final cleanArtist = primaryVisualArtist(artist);
    if (cleanTitle.isEmpty || cleanArtist.isEmpty) {
      return null;
    }
    await _ensureDiskLoaded();
    final key =
        '${normalVisualText(cleanArtist)}|${normalVisualText(cleanTitle)}';
    final now = _clock();
    final cached = _trackCache[key];
    if (cached != null && cached.expiresAt.isAfter(now)) {
      return cached.value;
    }
    return _trackInFlight.putIfAbsent(key, () async {
      VideoPreviewClip? resolved;
      try {
        final clips = await _searchMusicVideos(
          '$cleanArtist $cleanTitle',
          limit: 6,
        );
        // Exact title + artist match only. Tracks without a verified match fall
        // back to the full-bleed cinematic animated cover instead of showing a
        // wrong song's video.
        for (final clip in clips) {
          if (sameVisualTitle(cleanTitle, clip.title) &&
              sameVisualArtist(artist, clip.artist)) {
            resolved = clip;
            break;
          }
        }

        // Widen the search net with title-only query if combined search missed.
        if (resolved == null) {
          final byTitle = await _searchMusicVideos(cleanTitle, limit: 6);
          for (final clip in byTitle) {
            if (sameVisualTitle(cleanTitle, clip.title) &&
                sameVisualArtist(artist, clip.artist)) {
              resolved = clip;
              break;
            }
          }
        }

        // Single cached artist search covers both exact-title match AND
        // same-artist official video preview fallback (avoids duplicating the
        // exact same iTunes artist query twice in a row).
        if (resolved == null) {
          final artistClips = await resolveClipsForArtist(artistName: artist);
          for (final clip in artistClips) {
            if (sameVisualTitle(cleanTitle, clip.title) &&
                sameVisualArtist(artist, clip.artist)) {
              resolved = clip;
              break;
            }
          }
          if (resolved == null && artistClips.isNotEmpty) {
            resolved = artistClips.first;
          }
        }

        // Official YouTube Video Canvas loop fallback:
        // When iTunes has no clip, resolve an HD H.264 MP4 stream directly from
        // InnerTube (adaptive video-only 720p/480p or progressive MP4) across
        // verified official video search candidates AND the track's own videoId.
        final playback = innerTubePlayback;
        if (resolved == null && playback != null) {
          final candidateIds = <String>[];
          void addCandidate(String? rawId) {
            final trimmed = rawId?.trim() ?? '';
            if (trimmed.isEmpty) return;
            final extracted = InnerTubeVideoId.extract(trimmed)?.value ?? trimmed;
            if (extracted.isNotEmpty && !candidateIds.contains(extracted)) {
              candidateIds.add(extracted);
            }
          }

          final searchCatalog = catalog;
          if (searchCatalog != null) {
            final artistLower = normalVisualText(cleanArtist);
            final titleLower = normalVisualText(cleanTitle);

            Future<void> collectMatches(String query) async {
              try {
                final results = await searchCatalog.searchVideos(
                  query,
                  limit: 5,
                );
                if (results.isEmpty) return;
                // Prefer results whose artist AND title match, skipping static
                // Topic art-tracks when a real music video is available.
                for (final r in results) {
                  final artistMatch = r.artists.any((a) {
                    final norm = normalVisualText(a);
                    return norm.contains(artistLower) ||
                        artistLower.contains(norm);
                  });
                  final rTitleNorm = normalVisualText(r.title);
                  final titleMatch =
                      sameVisualTitle(cleanTitle, r.title) ||
                      rTitleNorm.contains(titleLower) ||
                      titleLower.contains(rTitleNorm);
                  if (artistMatch && titleMatch) {
                    addCandidate(r.videoId);
                  }
                }
                if (candidateIds.isEmpty) {
                  for (final r in results) {
                    final artistMatch = r.artists.any((a) {
                      final norm = normalVisualText(a);
                      return norm.contains(artistLower) ||
                          artistLower.contains(norm);
                    });
                    if (artistMatch) {
                      addCandidate(r.videoId);
                      break;
                    }
                  }
                }
              } catch (_) {
                // Catalog hiccup must never block resolving the track's videoId.
              }
            }

            await collectMatches('$cleanTitle $cleanArtist video oficial');
            if (candidateIds.isEmpty) {
              await collectMatches('$cleanTitle $cleanArtist');
            }
          }

          // Always include the playing track's own YouTube videoId as fallback
          // (e.g. youtube.com/watch?v=63UJL8AVkDU) so songs played directly
          // from YouTube official videos always generate a live video Canvas.
          addCandidate(videoId);

          for (final candidateId in candidateIds.take(3)) {
            try {
              InnerTubeResolvedAudio? ytResult;
              try {
                ytResult = await playback.resolveVideo(candidateId);
              } catch (_) {
                // Compatibility fallback for mocks/clients that override only
                // `resolve(..., requireAudioOnly: false)`.
                final fallback = await playback.resolve(
                  candidateId,
                  requireAudioOnly: false,
                );
                if (!fallback.format.isAudioOnly) {
                  ytResult = fallback;
                }
              }
              if (ytResult != null && !ytResult.format.isAudioOnly) {
                resolved = VideoPreviewClip(
                  videoUrl: ytResult.uri,
                  title: title,
                  artist: artist,
                  duration: ytResult.format.approxDuration,
                  tags: const ['#youtube', '#video canvas'],
                  youtubeVideoId: candidateId,
                );
                break;
              }
            } catch (_) {
              // Try next candidate video ID.
            }
          }
        }
      } catch (_) {
        resolved = null;
      } finally {
        _trackInFlight.remove(key);
      }
      final ttl = resolved == null
          ? _missTtl
          : (_persistToDisk &&
                    resolved.videoUrl.host.toLowerCase().endsWith('apple.com')
                ? _diskHitTtl
                : _cacheTtl);
      _putCache(_trackCache, key, resolved, ttl);
      if (resolved != null &&
          resolved.videoUrl.host.toLowerCase().endsWith('apple.com')) {
        _scheduleDiskFlush();
      }
      return resolved;
    });
  }

  /// Resolves a vertical reel of official music-video preview clips for an artist.
  Future<List<VideoPreviewClip>> resolveClipsForArtist({
    required String artistName,
    int maxClips = 6,
  }) {
    final cleanArtist = primaryVisualArtist(artistName);
    if (cleanArtist.isEmpty) {
      return Future.value(const <VideoPreviewClip>[]);
    }
    final key = 'artist|${normalVisualText(cleanArtist)}';
    final now = _clock();
    final cached = _clipsCache[key];
    if (cached != null && cached.expiresAt.isAfter(now)) {
      return Future.value(cached.value);
    }
    return _clipsInFlight.putIfAbsent(key, () async {
      var clips = const <VideoPreviewClip>[];
      try {
        final raw = await _searchMusicVideos(cleanArtist, limit: 12);
        final matched = <VideoPreviewClip>[];
        final seenTitles = <String>{};
        for (final clip in raw) {
          if (!sameVisualArtist(artistName, clip.artist)) continue;
          final titleKey = normalVisualText(clip.title);
          if (!seenTitles.add(titleKey)) continue;
          matched.add(clip);
          if (matched.length >= maxClips) break;
        }
        clips = List<VideoPreviewClip>.unmodifiable(matched);
      } catch (_) {
        clips = const <VideoPreviewClip>[];
      } finally {
        _clipsInFlight.remove(key);
      }
      _putCache(_clipsCache, key, clips, clips.isEmpty ? _missTtl : _cacheTtl);
      return clips;
    });
  }

  /// Resolves official music-video preview clips for an album or collection.
  Future<List<VideoPreviewClip>> resolveClipsForAlbum({
    required String albumTitle,
    required String artistName,
    int maxClips = 6,
  }) {
    final cleanAlbum = cleanVisualTrackTitle(albumTitle);
    final cleanArtist = primaryVisualArtist(artistName);
    if (cleanArtist.isEmpty && cleanAlbum.isEmpty) {
      return Future.value(const <VideoPreviewClip>[]);
    }
    final key =
        'album|${normalVisualText(cleanArtist)}|${normalVisualText(cleanAlbum)}';
    final now = _clock();
    final cached = _clipsCache[key];
    if (cached != null && cached.expiresAt.isAfter(now)) {
      return Future.value(cached.value);
    }
    return _clipsInFlight.putIfAbsent(key, () async {
      var clips = const <VideoPreviewClip>[];
      try {
        final query = cleanArtist.isEmpty
            ? cleanAlbum
            : (cleanAlbum.isEmpty ? cleanArtist : '$cleanArtist $cleanAlbum');
        final raw = await _searchMusicVideos(query, limit: 10);
        final matched = <VideoPreviewClip>[];
        final seenTitles = <String>{};
        for (final clip in raw) {
          if (cleanArtist.isNotEmpty &&
              !sameVisualArtist(artistName, clip.artist)) {
            continue;
          }
          final titleKey = normalVisualText(clip.title);
          if (!seenTitles.add(titleKey)) continue;
          matched.add(clip);
          if (matched.length >= maxClips) break;
        }
        if (matched.isEmpty && cleanArtist.isNotEmpty) {
          clips = await resolveClipsForArtist(
            artistName: artistName,
            maxClips: maxClips,
          );
        } else {
          clips = List<VideoPreviewClip>.unmodifiable(matched);
        }
      } catch (_) {
        clips = const <VideoPreviewClip>[];
      } finally {
        _clipsInFlight.remove(key);
      }
      _putCache(_clipsCache, key, clips, clips.isEmpty ? _missTtl : _cacheTtl);
      return clips;
    });
  }

  Future<List<VideoPreviewClip>> _searchMusicVideos(
    String term, {
    int limit = 8,
  }) async {
    final uri = Uri.https('itunes.apple.com', '/search', <String, String>{
      'term': term,
      'entity': 'musicVideo',
      'limit': '$limit',
    });
    final payload = await _fetchJson(uri);
    return parseItunesMusicVideoResults(payload);
  }

  void _putCache<T>(
    Map<String, _CachedResult<T>> cache,
    String key,
    T value,
    Duration ttl,
  ) {
    cache[key] = _CachedResult<T>(value, _clock().add(ttl));
    while (cache.length > _maxCacheEntries) {
      cache.remove(cache.keys.first);
    }
  }

  /// Pure parser exposed for unit testing.
  static List<VideoPreviewClip> parseItunesMusicVideoResults(
    Map<String, dynamic>? payload,
  ) {
    final results = payload?['results'];
    if (results is! List) return const <VideoPreviewClip>[];
    final clips = <VideoPreviewClip>[];
    final seenUrls = <String>{};
    for (final item in results) {
      if (item is! Map) continue;
      final rawUrl = item['previewUrl'];
      final rawTitle = item['trackName'];
      final rawArtist = item['artistName'];
      if (rawUrl is! String || rawTitle is! String || rawArtist is! String) {
        continue;
      }
      final uri = Uri.tryParse(rawUrl.trim());
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        continue;
      }
      if (!seenUrls.add(uri.toString())) continue;
      final artworkRaw = (item['artworkUrl100'] as String?)?.trim();
      final highResArtwork = artworkRaw != null && artworkRaw.isNotEmpty
          ? artworkRaw.replaceFirst('100x100bb', '600x600bb')
          : null;
      final genre = (item['primaryGenreName'] as String?)?.trim();
      final durationMs = item['trackTimeMillis'];
      final tags = buildTagsForGenre(genre);
      clips.add(
        VideoPreviewClip(
          videoUrl: uri,
          title: rawTitle.trim(),
          artist: rawArtist.trim(),
          artworkUrl: highResArtwork,
          genre: genre?.isNotEmpty == true ? genre : null,
          tags: tags,
          duration: durationMs is num && durationMs > 0
              ? Duration(milliseconds: durationMs.round())
              : null,
        ),
      );
    }
    return List<VideoPreviewClip>.unmodifiable(clips);
  }

  static List<String> buildTagsForGenre(String? genre) {
    final clean = genre?.trim();
    if (clean == null || clean.isEmpty) {
      return const <String>['#musicvideo', '#preview'];
    }
    final normalized = clean.toLowerCase();
    final primaryTag = '#${normalized.replaceAll(RegExp(r'\s+'), ' ')}';
    final extra = <String>[
      primaryTag,
      if (normalized.contains('mexican') || normalized.contains('ranchera'))
        '#regional mexicano'
      else if (normalized.contains('latin'))
        '#música latina'
      else if (normalized.contains('pop'))
        '#hits'
      else if (normalized.contains('hip-hop') || normalized.contains('rap'))
        '#urbano'
      else if (normalized.contains('rock'))
        '#live',
      '#video preview',
    ];
    return List<String>.unmodifiable(extra.toSet());
  }

  static Future<Map<String, dynamic>?> _requestJson(Uri uri) async {
    final client = _httpClient();
    HttpClientRequest? request;
    try {
      request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 5));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      try {
        request?.abort();
      } catch (_) {}
      return null;
    }
  }
}

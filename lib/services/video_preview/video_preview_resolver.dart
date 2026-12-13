import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
    this.headers = const <String, String>{},
    this.audioUrl,
    this.audioHeaders = const <String, String>{},
    this.isFullYouTubeVideo = false,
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

  /// HTTP headers (e.g. InnerTube client `User-Agent`) required by signed
  /// `googlevideo.com` streams so ExoPlayer never hits HTTP 403.
  final Map<String, String> headers;

  /// Companion audio stream from the EXACT same YouTube videoId (merged via
  /// Media3 `MergingMediaSource` in a single ExoPlayer for 0 ms lip-sync!).
  final Uri? audioUrl;

  /// HTTP headers for [audioUrl] when resolved from a different InnerTube profile.
  final Map<String, String> audioHeaders;

  /// True when [videoUrl] is a full-length YouTube music video (supports
  /// unified hardware video+audio playback).
  final bool isFullYouTubeVideo;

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
  // Bumped to v2 to invalidate any previously cached artist-fallback clips
  // where a different song's video was stored under an unmatched track key.
  static const _diskCacheFileName = 'video_preview_url_cache_v2.json';

  static HttpClient? _sharedHttpClient;

  /// Closes pooled keep-alive sockets after a live network transport change
  /// (`Wi-Fi <-> Mobile Data`) so video lookups never stall on a dead socket.
  static void resetSharedHttpClient() {
    final stale = _sharedHttpClient;
    _sharedHttpClient = null;
    stale?.close(force: true);
  }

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
    } catch (error) {
      if (kDebugMode) debugPrint('[video_preview_resolver] ignored: $error');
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
    } catch (error) {
      if (kDebugMode) debugPrint('[video_preview_resolver] ignored: $error');
    }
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

        // Single cached artist search to catch exact-title matches that the
        // combined/title queries missed. NEVER fall back to an unrelated song
        // by the same artist (`artistClips.first`), which would show a wrong
        // music video for the playing track.
        if (resolved == null) {
          final artistClips = await resolveClipsForArtist(artistName: artist);
          for (final clip in artistClips) {
            if (sameVisualTitle(cleanTitle, clip.title) &&
                sameVisualArtist(artist, clip.artist)) {
              resolved = clip;
              break;
            }
          }
        }

        // Official YouTube Video Canvas loop fallback:
        // When iTunes has no clip, resolve an HD H.264 MP4 stream directly from
        // InnerTube (adaptive video-only 720p/480p or progressive MP4) across
        // strictly verified official video search candidates AND the track's
        // own videoId.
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
            Future<void> collectMatches(String query) async {
              try {
                final results = await searchCatalog.searchVideos(
                  query,
                  limit: 6,
                );
                if (results.isEmpty) return;
                // Strictly require BOTH artist AND exact song title match
                // (rejecting medleys, covers, reactions, and unrelated songs).
                for (final r in results) {
                  if (_matchesYouTubeVideoArtist(artist, r.artists) &&
                      _matchesYouTubeVideoTitle(
                        requestedTitle: cleanTitle,
                        requestedArtist: artist,
                        youtubeTitle: r.title,
                      )) {
                    addCandidate(r.videoId);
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
                  headers: ytResult.headers,
                  isFullYouTubeVideo: true,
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

  final Map<String, _CachedResult<List<VideoPreviewClip>>> _ytVideosCache = {};
  final Map<String, Future<List<VideoPreviewClip>>> _ytVideosInFlight = {};

  /// Resolves the full-length official YouTube music video(s) for Wave's real
  /// `Canción | Video` switcher (YouTube-first, returning up to 3 playable
  /// candidates with their exact InnerTube HTTP headers so playback can
  /// synchronize timestamps with the audio engine and fail over cleanly).
  Future<List<VideoPreviewClip>> resolveOfficialYouTubeVideosForTrack({
    required String title,
    required String artist,
    String? videoId,
  }) async {
    final cleanTitle = cleanVisualTrackTitle(title);
    final cleanArtist = primaryVisualArtist(artist);
    if (cleanTitle.isEmpty) {
      return const <VideoPreviewClip>[];
    }
    final key =
        'ytvid|${normalVisualText(cleanArtist)}|${normalVisualText(cleanTitle)}|${(videoId ?? '').trim()}';
    final now = _clock();
    final cached = _ytVideosCache[key];
    if (cached != null && cached.expiresAt.isAfter(now)) {
      return cached.value;
    }
    return _ytVideosInFlight.putIfAbsent(key, () async {
      final results = <VideoPreviewClip>[];
      try {
        final playback = innerTubePlayback;
        final searchCatalog = catalog;

        // Score & collect YouTube video candidates prioritizing real Official
        // Music Videos over static Topic/Audio art tracks.
        final scored = <(String id, int score, String ytTitle, String? thumb)>[];
        final seenIds = <String>{};

        void consider(
          String? rawId,
          int score, {
          String ytTitle = '',
          String? thumb,
        }) {
          final trimmed = rawId?.trim() ?? '';
          if (trimmed.isEmpty) return;
          final extracted = InnerTubeVideoId.extract(trimmed)?.value ?? trimmed;
          if (extracted.isEmpty || !seenIds.add(extracted)) return;
          scored.add((extracted, score, ytTitle, thumb));
        }

        if (searchCatalog != null && playback != null) {
          Future<void> queryYouTube(String query) async {
            try {
              final hits = await searchCatalog.searchVideos(query, limit: 8);
              for (final hit in hits) {
                final titleMatch = _matchesYouTubeVideoTitle(
                  requestedTitle: cleanTitle,
                  requestedArtist: artist,
                  youtubeTitle: hit.title,
                );
                if (!titleMatch) continue;

                final artistInChannel = _matchesYouTubeVideoArtist(
                  artist,
                  hit.artists,
                );
                // Official music videos are very frequently hosted on record
                // label channels (Armada Music, Spinnin' Records, VEVO, Sony,
                // Fonovisa, etc.) where the artist appears in the video title
                // ("DIMMI & Zeeba - Found U (Official Music Video)").
                final artistInTitle = _titleMentionsArtist(
                  youtubeTitle: hit.title,
                  requestedArtist: artist,
                );
                if (cleanArtist.isNotEmpty &&
                    !artistInChannel &&
                    !artistInTitle) {
                  continue;
                }

                final lower = hit.title.toLowerCase();
                final chanLower = hit.artists.join(' ').toLowerCase();
                var score = 50;
                if (artistInChannel) score += 20;
                if (artistInTitle) score += 15;
                if (lower.contains('official music video') ||
                    lower.contains('video oficial') ||
                    lower.contains('official video') ||
                    lower.contains('music video')) {
                  score += 35;
                } else if (lower.contains('visualizer') ||
                    lower.contains('video')) {
                  score += 12;
                }
                if (lower.contains('official audio') ||
                    lower.contains('audio') ||
                    lower.contains('lyric') ||
                    lower.contains('letra')) {
                  score -= 25;
                }
                if (chanLower.contains(' - topic') ||
                    chanLower.endsWith('topic')) {
                  score -= 35;
                }
                consider(
                  hit.videoId,
                  score,
                  ytTitle: hit.title,
                  thumb: hit.thumbnailUrl,
                );
              }
            } catch (error) {
      if (kDebugMode) debugPrint('[video_preview_resolver] ignored: $error');
    }
          }

          final qBase = cleanArtist.isEmpty
              ? cleanTitle
              : '$cleanTitle $cleanArtist';
          await queryYouTube('$qBase official music video');
          if (scored.isEmpty) {
            await queryYouTube('$qBase video oficial');
          }
          if (scored.isEmpty) {
            await queryYouTube(qBase);
          }
        }

        scored.sort((a, b) => b.$2.compareTo(a.$2));

        // Always include the playing track's own YouTube videoId as final
        // YouTube candidate (useful when the user already played a YouTube
        // video directly).
        consider(videoId, 1, ytTitle: title);

        if (playback != null) {
          for (final cand in scored.take(4)) {
            if (results.length >= 3) break;
            try {
              InnerTubeResolvedAudio? ytResult;
              try {
                ytResult = await playback.resolveVideo(cand.$1);
              } catch (_) {
                final fallback = await playback.resolve(
                  cand.$1,
                  requireAudioOnly: false,
                );
                if (!fallback.format.isAudioOnly) {
                  ytResult = fallback;
                }
              }
              if (ytResult != null && !ytResult.format.isAudioOnly) {
                var selectedVideo = ytResult;
                // Resolve the matching audio track from the EXACT same YouTube
                // videoId whenever the video format is video-only adaptive H.264
                // so Media3 MergingMediaSource plays video + audio on one
                // hardware clock (0.0 ms drift, exact lip-sync!).
                Uri? pairedAudioUri;
                var pairedAudioHeaders = const <String, String>{};
                if (!selectedVideo.format.hasAudio) {
                  try {
                    final audioRes = await playback.resolve(
                      cand.$1,
                      requireAudioOnly: true,
                    );
                    pairedAudioUri = audioRes.uri;
                    pairedAudioHeaders = audioRes.headers;
                  } catch (_) {
                    // Fallback to muxed format if adaptive audio failed.
                    try {
                      final muxed = await playback.resolve(
                        cand.$1,
                        requireAudioOnly: false,
                      );
                      if (!muxed.format.isAudioOnly && muxed.format.hasAudio) {
                        selectedVideo = muxed;
                      }
                    } catch (error) {
      if (kDebugMode) debugPrint('[video_preview_resolver] ignored: $error');
    }
                  }
                }
                results.add(
                  VideoPreviewClip(
                    videoUrl: selectedVideo.uri,
                    title: cand.$3.isNotEmpty ? cand.$3 : title,
                    artist: artist,
                    artworkUrl: cand.$4,
                    duration: selectedVideo.format.approxDuration,
                    tags: const ['#youtube', '#official video'],
                    youtubeVideoId: cand.$1,
                    headers: selectedVideo.headers,
                    audioUrl: pairedAudioUri,
                    audioHeaders: pairedAudioHeaders,
                    isFullYouTubeVideo: true,
                  ),
                );
              }
            } catch (_) {
              // Move to next candidate.
            }
          }
        }

        // If YouTube returned zero video streams, fall back cleanly to our
        // iTunes official music video preview clip resolver.
        if (results.isEmpty && cleanArtist.isNotEmpty) {
          final fallbackClip = await resolveForTrack(
            title: title,
            artist: artist,
            videoId: videoId,
          );
          if (fallbackClip != null) {
            results.add(fallbackClip);
          }
        }
      } catch (error) {
      if (kDebugMode) debugPrint('[video_preview_resolver] ignored: $error');
    } finally {
        _ytVideosInFlight.remove(key);
      }

      final unmodifiable = List<VideoPreviewClip>.unmodifiable(results);
      _putCache(
        _ytVideosCache,
        key,
        unmodifiable,
        unmodifiable.isEmpty ? const Duration(seconds: 45) : _cacheTtl,
      );
      return unmodifiable;
    });
  }

  static bool _titleMentionsArtist({
    required String youtubeTitle,
    required String requestedArtist,
  }) {
    final normTitle = normalVisualText(youtubeTitle);
    if (normTitle.isEmpty) return false;
    for (final artistPart in visualArtists(requestedArtist)) {
      final normArtist = normalVisualText(artistPart);
      if (normArtist.length < 3) continue;
      if (RegExp(
        '(?:^|\\s)${RegExp.escape(normArtist)}(?:\$|\\s)',
      ).hasMatch(normTitle)) {
        return true;
      }
    }
    return false;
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

  /// Strict artist check for YouTube Music video results: matches exact visual
  /// artists or a whole-word prefix (e.g. "Julión Álvarez" vs
  /// "Julión Álvarez y su Norteño Banda") without allowing short-substring
  /// collisions.
  static bool _matchesYouTubeVideoArtist(
    String requestedArtist,
    List<String> resultArtists,
  ) {
    final reqNormalized = visualArtists(
      requestedArtist,
    ).map(normalVisualText).where((a) => a.isNotEmpty).toList(growable: false);
    if (reqNormalized.isEmpty || resultArtists.isEmpty) return false;
    final joinedCandidates = resultArtists.join(', ');
    if (sameVisualArtist(requestedArtist, joinedCandidates)) return true;

    for (final rawCandidate in resultArtists) {
      for (final candPart in visualArtists(rawCandidate)) {
        final cand = normalVisualText(
          candPart.replaceFirst(
            RegExp(r'\s+(?:official|oficial|vevo|music|tv)$', caseSensitive: false),
            '',
          ),
        );
        if (cand.isEmpty) continue;
        for (final req in reqNormalized) {
          if (cand == req) return true;
          final shorter = cand.length <= req.length ? cand : req;
          final longer = cand.length <= req.length ? req : cand;
          // Whole-word prefix match only when the shared artist stem is
          // meaningful (>= 6 chars and at least 2 words or >= 8 chars).
          final wordCount = shorter.split(' ').length;
          if (shorter.length >= 6 &&
              (wordCount >= 2 || shorter.length >= 8) &&
              longer.startsWith('$shorter ')) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static final RegExp _disallowedVideoVariantPattern = RegExp(
    r'\b(?:popurri|medley|mashup|mix|remix|cover|karaoke|instrumental|reaccion|reaction|tutorial|guitarra|acordeon|en vivo|live|acustico|acoustic|sped up|slowed|8d|nightcore)\b',
    caseSensitive: false,
  );

  /// Strict title check for YouTube video results: handles standard YouTube
  /// titles like `"Artist - Song (Video Oficial)"` while rejecting medleys,
  /// covers, live versions, and unrelated songs.
  static bool _matchesYouTubeVideoTitle({
    required String requestedTitle,
    required String requestedArtist,
    required String youtubeTitle,
  }) {
    final cleanReq = withoutFeaturedTitle(cleanVisualTrackTitle(requestedTitle));
    final normReq = normalVisualText(cleanReq);
    if (normReq.isEmpty) return false;

    final rawNorm = normalVisualText(youtubeTitle);
    if (rawNorm.isEmpty) return false;

    // Reject variant videos (medley, remix, live, cover, etc.) unless the
    // requested track title itself asks for that same variant.
    for (final match in _disallowedVideoVariantPattern.allMatches(rawNorm)) {
      final token = match.group(0)!;
      if (!RegExp('\\b$token\\b').hasMatch(normReq)) {
        return false;
      }
    }

    if (sameVisualTitle(cleanReq, youtubeTitle)) return true;

    // Strip leading/trailing `"<artist> - "` segments common on YouTube
    // official music videos (`"Julión Álvarez y su Norteño Banda - Lo Tienes Todo (Video Oficial)"`).
    final cleanedYt = withoutFeaturedTitle(cleanVisualTrackTitle(youtubeTitle));
    final segments = cleanedYt
        .split(RegExp(r'\s+[-–—|]\s+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (segments.length >= 2) {
      for (final seg in segments) {
        if (sameVisualTitle(cleanReq, seg)) {
          // Make sure at least one sibling segment is the artist (or a label)
          // rather than another song in a split medley ("Y Tú - Lo Tienes Todo").
          final otherSegments = segments.where((s) => !identical(s, seg));
          if (otherSegments.any(
            (other) => _matchesYouTubeVideoArtist(requestedArtist, [other]),
          )) {
            return true;
          }
        }
      }
    }
    return false;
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
      } catch (error) {
      if (kDebugMode) debugPrint('[video_preview_resolver] ignored: $error');
    }
      return null;
    }
  }
}

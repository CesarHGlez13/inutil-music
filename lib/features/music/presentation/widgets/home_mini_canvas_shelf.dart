import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../core/widgets/horizontal_shelf_scroll_behavior.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/player/fragmented_artwork_mp4.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/smart_cache/smart_cache_models.dart';
import '../../../../services/smart_cache/smart_cache_service.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/visual_track_identity.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/track_info.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/music_providers.dart';
import '../providers/playback_visual_cache_provider.dart';
import '../providers/smart_cache_provider.dart';
import '../providers/spotify_canvas_provider.dart';
import 'source_image.dart';
import 'spotify_canvas_video.dart';
import 'track_change_transition.dart';

enum _OfficialMiniCanvasKind { spotifyCanvas, appleAnimated }

class _MiniCanvasCandidate {
  const _MiniCanvasCandidate({
    required this.key,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.coverSource,
    this.coverFallbackSource,
    this.localTrack,
    this.remoteTrack,
  });

  final String key;
  final String title;
  final String artist;
  final String album;
  final Duration duration;
  final String? coverSource;
  final String? coverFallbackSource;
  final LocalTrack? localTrack;
  final TrackInfo? remoteTrack;
}

class _ResolvedMiniCanvas {
  const _ResolvedMiniCanvas({
    required this.candidate,
    required this.remoteUrl,
    required this.kind,
    this.localFileUri,
  });

  final _MiniCanvasCandidate candidate;
  final Uri remoteUrl;
  final _OfficialMiniCanvasKind kind;
  final Uri? localFileUri;

  _ResolvedMiniCanvas copyWith({Uri? localFileUri}) => _ResolvedMiniCanvas(
    candidate: candidate,
    remoteUrl: remoteUrl,
    kind: kind,
    localFileUri: localFileUri ?? this.localFileUri,
  );
}

class _CachedMiniCanvasLookup {
  const _CachedMiniCanvasLookup(this.url, this.kind, this.expiresAt);

  final Uri? url;
  final _OfficialMiniCanvasKind? kind;
  final DateTime expiresAt;
}

/// Spotify-style vertical Mini Canvas shelf for the Home feed.
///
/// Strictly displays ONLY tracks that genuinely have an official looping
/// visual asset (official Spotify Canvas or official Apple Music studio
/// animated artwork). Never falls back to YouTube videos or synthetic motion,
/// respects Smart Cache Wi-Fi / data saver policies, and plays at most one
/// hardware video decoder at a time (the currently focused card).
class HomeMiniCanvasShelf extends ConsumerStatefulWidget {
  const HomeMiniCanvasShelf({
    super.key,
    required this.historyTracks,
    required this.recommendations,
    required this.onOpenPlayer,
  });

  final List<LocalTrack> historyTracks;
  final List<HomeRecommendationSection> recommendations;
  final VoidCallback onOpenPlayer;

  @override
  ConsumerState<HomeMiniCanvasShelf> createState() =>
      _HomeMiniCanvasShelfState();
}

class _HomeMiniCanvasShelfState extends ConsumerState<HomeMiniCanvasShelf> {
  static const int _maxCandidatesToProbe = 10;
  static const int _maxShelfItems = 6;
  static const int _probeBatchSize = 2;
  static const int _maxVideoBytes = 14 * 1024 * 1024;
  static const Duration _startupProbeDelay = Duration(milliseconds: 1200);
  static const double _cardWidth = 152.0;
  static const double _cardHeight = 242.0;
  static const double _cardGap = 12.0;
  static const double _horizontalPadding = 6.0;

  // Session-level caches so navigating tabs or rebuilding Home is instant.
  // The AppleAnimatedArtworkResolver itself is shared via Riverpod
  // (`appleAnimatedArtworkResolverProvider`) with PlayerPanel and Smart Cache.
  static final Map<String, _CachedMiniCanvasLookup> _lookupCache = {};
  static final Map<String, Uri> _localFileCache = {};
  static final Set<String> _failedVideoDownloads = {};
  static HttpClient? _sharedDownloadClient;

  static HttpClient _downloadClient() {
    return _sharedDownloadClient ??= (HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 4);
  }

  final ScrollController _scrollController = ScrollController();
  final List<_ResolvedMiniCanvas> _items = [];
  String _candidateSignature = '';
  int _probeGeneration = 0;
  int _focusedIndex = 0;
  String? _preparingUrl;
  Timer? _probeDelayTimer;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleProbeIfNeeded();
    });
  }

  @override
  void didUpdateWidget(covariant HomeMiniCanvasShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleProbeIfNeeded();
  }

  @override
  void dispose() {
    _probeGeneration++;
    _probeDelayTimer?.cancel();
    _probeDelayTimer = null;
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_items.isEmpty || !_scrollController.hasClients) return;
    final stride = _cardWidth + _cardGap;
    final rawIndex = ((_scrollController.offset + stride * 0.35) / stride)
        .floor()
        .clamp(0, _items.length - 1);
    if (rawIndex != _focusedIndex) {
      setState(() => _focusedIndex = rawIndex);
      _ensureLocalVideoForIndex(rawIndex);
    }
  }

  List<_MiniCanvasCandidate> _collectCandidates() {
    final result = <_MiniCanvasCandidate>[];
    final seenTrackKeys = <String>{};

    bool addCandidate(_MiniCanvasCandidate candidate) {
      if (result.length >= _maxCandidatesToProbe) return false;
      if (candidate.key.isEmpty || !seenTrackKeys.add(candidate.key)) {
        return false;
      }
      result.add(candidate);
      return true;
    }

    String canonicalKey(String title, String artist) {
      final t = normalVisualText(
        withoutFeaturedTitle(cleanVisualTrackTitle(title)),
      );
      final a = normalVisualText(primaryVisualArtist(artist));
      if (t.isEmpty || a.isEmpty) return '';
      return '$t|$a';
    }

    // Gather remote track items from recommendations (skipping duplicates).
    final remoteTracks = <TrackInfo>[];
    for (final section in widget.recommendations) {
      for (final item in section.items) {
        if (item is HomeRecommendationTrackItem) {
          remoteTracks.add(item.track);
        }
      }
    }

    // Interleave recent history and recommended tracks so the shelf features
    // both familiar favorites and fresh official loops from Home.
    var hi = 0;
    var ri = 0;
    while (result.length < _maxCandidatesToProbe &&
        (hi < widget.historyTracks.length || ri < remoteTracks.length)) {
      if (hi < widget.historyTracks.length) {
        final track = widget.historyTracks[hi++];
        final rawCover = track.thumbnailPath?.trim().isNotEmpty == true
            ? track.thumbnailPath
            : (track.thumbnailUrl ?? track.catalogThumbnailUrl);
        final upgraded =
            highResolutionGoogleArtworkSource(rawCover) ?? rawCover;
        addCandidate(
          _MiniCanvasCandidate(
            key: canonicalKey(track.title, track.artist),
            title: track.title,
            artist: track.artist,
            album: track.album ?? '',
            duration: track.duration ?? Duration.zero,
            coverSource: upgraded,
            coverFallbackSource: track.thumbnailUrl ?? track.catalogThumbnailUrl,
            localTrack: track,
          ),
        );
      }
      if (ri < remoteTracks.length && result.length < _maxCandidatesToProbe) {
        final track = remoteTracks[ri++];
        final rawCover = track.thumbnailUrl ?? track.catalogThumbnailUrl;
        final upgraded =
            highResolutionGoogleArtworkSource(rawCover) ?? rawCover;
        addCandidate(
          _MiniCanvasCandidate(
            key: canonicalKey(track.title, track.artist),
            title: track.title,
            artist: track.artist,
            album: track.album ?? '',
            duration: track.duration ?? Duration.zero,
            coverSource: upgraded,
            coverFallbackSource: track.catalogThumbnailUrl ?? track.thumbnailUrl,
            remoteTrack: track,
          ),
        );
      }
    }

    return result;
  }

  void _scheduleProbeIfNeeded() {
    if (AppPlatform.isFlutterTest || !AppPlatform.supportsRemoteArtworkVideo) {
      return;
    }
    final candidates = _collectCandidates();
    if (candidates.isEmpty) return;
    final signature = candidates.map((c) => c.key).join(',');
    if (signature == _candidateSignature) return;
    _candidateSignature = signature;
    final gen = ++_probeGeneration;
    _probeDelayTimer?.cancel();
    // Defer network probing slightly after Home mounts so initial frame render,
    // scroll responsiveness, and any starting audio stream keep 100% priority.
    _probeDelayTimer = Timer(_startupProbeDelay, () {
      if (!mounted || gen != _probeGeneration) return;
      unawaited(_probeOfficialCanvas(candidates, gen));
    });
  }

  Future<void> _probeOfficialCanvas(
    List<_MiniCanvasCandidate> candidates,
    int gen,
  ) async {
    final smartCache = ref.read(inutixSmartCacheProvider);
    final spotifyResolver = ref.read(spotifyCanvasResolverProvider);
    final appleResolver = ref.read(appleAnimatedArtworkResolverProvider);
    // Audio-first priority: while audio is starting or its buffer headroom is
    // low (<5s), only already-cached Smart Cache mini-canvases resolve (0 bytes);
    // remote lookups wait until audio is comfortably buffered.
    var networkAllowsVideo = true;
    if (smartCache.config.enabled) {
      try {
        networkAllowsVideo = await smartCache
            .shouldDownloadPlaybackVideoOnCurrentNetwork();
      } catch (_) {}
    }
    if (!mounted || gen != _probeGeneration) return;

    final resolved = <_ResolvedMiniCanvas>[];
    final seenVideoUrls = <String>{};

    for (var i = 0; i < candidates.length; i += _probeBatchSize) {
      if (!mounted || gen != _probeGeneration) return;
      if (resolved.length >= _maxShelfItems) break;

      final allowRemoteLookup =
          networkAllowsVideo &&
          !PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
      final batch = candidates.sublist(
        i,
        (i + _probeBatchSize).clamp(0, candidates.length),
      );
      final batchResults = await Future.wait<_ResolvedMiniCanvas?>(
        batch.map(
          (candidate) => _resolveSingleOfficial(
            candidate,
            spotifyResolver: spotifyResolver,
            appleResolver: appleResolver,
            smartCache: smartCache,
            allowRemoteLookup: allowRemoteLookup,
          ),
        ),
      );
      if (!mounted || gen != _probeGeneration) return;

      var addedAny = false;
      for (final match in batchResults) {
        if (match == null) continue;
        final urlKey = match.remoteUrl.toString();
        if (!seenVideoUrls.add(urlKey)) continue;
        resolved.add(match);
        addedAny = true;
        if (resolved.length >= _maxShelfItems) break;
      }

      if (addedAny) {
        setState(() {
          _items
            ..clear()
            ..addAll(resolved);
          if (_focusedIndex >= _items.length) {
            _focusedIndex = 0;
          }
        });
        _ensureLocalVideoForIndex(_focusedIndex);
      }
    }
  }

  Future<_ResolvedMiniCanvas?> _resolveSingleOfficial(
    _MiniCanvasCandidate candidate, {
    required SpotifyCanvasResolver spotifyResolver,
    required AppleAnimatedArtworkResolver appleResolver,
    required InutixSmartCacheService smartCache,
    required bool allowRemoteLookup,
  }) async {
    final now = DateTime.now();
    final cachedLookup = _lookupCache[candidate.key];
    if (cachedLookup != null && cachedLookup.expiresAt.isAfter(now)) {
      final cachedUrl = cachedLookup.url;
      final cachedKind = cachedLookup.kind;
      if (cachedUrl == null || cachedKind == null) return null;
      final localUri = await _existingLocalFileUri(
        candidate.key,
        cachedUrl,
        smartCache,
      );
      if (localUri == null && !allowRemoteLookup) return null;
      return _ResolvedMiniCanvas(
        candidate: candidate,
        remoteUrl: cachedUrl,
        kind: cachedKind,
        localFileUri: localUri,
      );
    }

    // 1. Official Spotify Canvas (Smart Cache instant hit or Media Vault).
    try {
      final spotifyUri = await spotifyResolver.resolve(
        SpotifyCanvasTrack(
          candidate.title,
          candidate.artist,
          candidate.duration,
        ),
      );
      if (spotifyUri != null) {
        final isFile = spotifyUri.scheme == 'file';
        if (isFile || allowRemoteLookup) {
          _lookupCache[candidate.key] = _CachedMiniCanvasLookup(
            spotifyUri,
            _OfficialMiniCanvasKind.spotifyCanvas,
            now.add(const Duration(hours: 2)),
          );
          return _ResolvedMiniCanvas(
            candidate: candidate,
            remoteUrl: spotifyUri,
            kind: _OfficialMiniCanvasKind.spotifyCanvas,
            localFileUri: isFile ? spotifyUri : null,
          );
        }
      }
    } catch (_) {}

    // 2. Already-cached official animated cover in Smart Cache (0 bytes!).
    if (smartCache.config.enabled) {
      try {
        final cachedFile = await smartCache.lookupCachedCanvas(
          trackKey: candidate.key,
        );
        if (cachedFile != null &&
            await cachedFile.exists() &&
            await cachedFile.length() > 0) {
          final fileUri = Uri.file(cachedFile.path);
          _localFileCache[fileUri.toString()] = fileUri;
          _lookupCache[candidate.key] = _CachedMiniCanvasLookup(
            fileUri,
            _OfficialMiniCanvasKind.appleAnimated,
            now.add(const Duration(hours: 2)),
          );
          return _ResolvedMiniCanvas(
            candidate: candidate,
            remoteUrl: fileUri,
            kind: _OfficialMiniCanvasKind.appleAnimated,
            localFileUri: fileUri,
          );
        }
      } catch (_) {}
    }

    // 3. Official Apple Music vertical animated artwork (m8tec / boidu.dev).
    // Only queried when current network allows playback video downloads.
    if (!allowRemoteLookup) return null;
    try {
      final appleUri = await appleResolver.resolve(
        AppleAnimatedArtworkTrack(
          title: candidate.title,
          artist: candidate.artist,
          album: candidate.album,
          duration: candidate.duration,
          preferVertical: true,
        ),
      );
      if (appleUri != null) {
        final localUri = await _existingLocalFileUri(
          candidate.key,
          appleUri,
          smartCache,
        );
        _lookupCache[candidate.key] = _CachedMiniCanvasLookup(
          appleUri,
          _OfficialMiniCanvasKind.appleAnimated,
          now.add(const Duration(hours: 2)),
        );
        return _ResolvedMiniCanvas(
          candidate: candidate,
          remoteUrl: appleUri,
          kind: _OfficialMiniCanvasKind.appleAnimated,
          localFileUri: localUri,
        );
      }
    } catch (_) {}

    _lookupCache[candidate.key] = _CachedMiniCanvasLookup(
      null,
      null,
      now.add(const Duration(minutes: 20)),
    );
    return null;
  }

  Future<Uri?> _existingLocalFileUri(
    String trackKey,
    Uri remoteUrl,
    InutixSmartCacheService smartCache,
  ) async {
    if (remoteUrl.scheme == 'file') return remoteUrl;
    final urlKey = remoteUrl.toString();
    final memHit = _localFileCache[urlKey];
    if (memHit != null) {
      if (await File.fromUri(memHit).exists()) return memHit;
      _localFileCache.remove(urlKey);
    }
    if (smartCache.config.enabled) {
      try {
        final hit = await smartCache.lookupCachedCanvas(
          trackKey: trackKey,
          sourceUrl: remoteUrl,
        );
        if (hit != null && await hit.exists() && await hit.length() > 0) {
          if (remoteUrl.host == 'mvod.itunes.apple.com') {
            await repairFragmentedArtworkMp4(hit);
          }
          final uri = Uri.file(hit.path);
          _localFileCache[urlKey] = uri;
          return uri;
        }
      } catch (_) {}
    }
    return null;
  }

  void _ensureLocalVideoForIndex(int index) {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];
    if (item.localFileUri != null) return;
    final urlKey = item.remoteUrl.toString();
    if (_failedVideoDownloads.contains(urlKey) || _preparingUrl == urlKey) {
      return;
    }
    _preparingUrl = urlKey;
    unawaited(_downloadAndRepairMiniCanvas(item));
  }

  Future<void> _downloadAndRepairMiniCanvas(_ResolvedMiniCanvas item) async {
    final url = item.remoteUrl;
    final urlKey = url.toString();
    try {
      final smartCache = ref.read(inutixSmartCacheProvider);
      final existing = await _existingLocalFileUri(
        item.candidate.key,
        url,
        smartCache,
      );
      if (existing != null) {
        _attachLocalFile(urlKey, existing);
        return;
      }
      if (PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
        return;
      }
      if (smartCache.config.enabled) {
        final allowed = await smartCache
            .shouldDownloadPlaybackVideoOnCurrentNetwork();
        if (!allowed) return;
      }

      final bytes = await _downloadVideoBytes(url);
      if (bytes == null || bytes.isEmpty) {
        _failedVideoDownloads.add(urlKey);
        return;
      }

      final tmpDir = await getTemporaryDirectory();
      final cacheDir = Directory(
        '${tmpDir.path}${Platform.pathSeparator}inutil_mini_canvas_v1',
      );
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final file = File(
        '${cacheDir.path}${Platform.pathSeparator}mc_${urlKey.hashCode.toUnsigned(32)}.mp4',
      );
      await file.writeAsBytes(bytes, flush: true);
      if (url.host == 'mvod.itunes.apple.com') {
        await repairFragmentedArtworkMp4(file);
      }

      Uri readyUri = Uri.file(file.path);
      if (smartCache.config.enabled) {
        try {
          final repairedBytes = await file.readAsBytes();
          final persisted = await smartCache.persistPlaybackAsset(
            trackKey: item.candidate.key,
            trackLabel: '${item.candidate.artist} - ${item.candidate.title}',
            kind: SmartCacheAssetKind.recommendedCanvas,
            sourceUrl: urlKey,
            bytes: repairedBytes,
            extension: 'mp4',
            priority: SmartCachePriority.medium,
          );
          if (persisted != null && await persisted.exists()) {
            readyUri = Uri.file(persisted.path);
          }
        } catch (_) {}
      }

      _localFileCache[urlKey] = readyUri;
      _attachLocalFile(urlKey, readyUri);
    } catch (_) {
      _failedVideoDownloads.add(urlKey);
    } finally {
      if (_preparingUrl == urlKey) {
        _preparingUrl = null;
      }
    }
  }

  void _attachLocalFile(String urlKey, Uri localFileUri) {
    if (!mounted) return;
    var changed = false;
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].remoteUrl.toString() == urlKey &&
          _items[i].localFileUri != localFileUri) {
        _items[i] = _items[i].copyWith(localFileUri: localFileUri);
        changed = true;
      }
    }
    if (changed) {
      setState(() {});
    }
  }

  static Future<List<int>?> _downloadVideoBytes(Uri uri) async {
    final client = _downloadClient();
    HttpClientRequest? request;
    try {
      request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        return null;
      }
      final declared = response.contentLength;
      if (declared > _maxVideoBytes) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      var received = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        received += chunk.length;
        if (received > _maxVideoBytes) {
          request.abort();
          return null;
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      try {
        request?.abort();
      } catch (_) {}
      return null;
    }
  }

  void _playItem(_ResolvedMiniCanvas item) {
    HapticFeedback.selectionClick();
    final candidate = item.candidate;
    final localUri = item.localFileUri;
    if (localUri != null && localUri.scheme == 'file') {
      final file = File.fromUri(localUri);
      final trackId = candidate.localTrack?.id ?? candidate.remoteTrack?.id;
      final visualId = playbackVisualIdentity(
        trackId: trackId,
        sourceUrl: candidate.localTrack?.filePath,
        title: candidate.title,
        artist: candidate.artist,
        thumbnailUrl: candidate.coverSource,
      );
      ref
          .read(playbackVisualCacheProvider)
          .seedLocalVideo(
            trackKey: visualId,
            sourceUrl: item.remoteUrl,
            file: file,
          );
    }
    final notifier = ref.read(playerControllerProvider.notifier);
    if (candidate.localTrack != null) {
      final playFuture = notifier.playFromHistory(
        candidate.localTrack!,
        fallbackQueue: widget.historyTracks,
      );
      widget.onOpenPlayer();
      unawaited(playFuture);
      return;
    }
    final remote = candidate.remoteTrack;
    if (remote != null) {
      final playFuture = notifier.playRemote(
        remote,
        queueSourceId: 'home-mini-canvas:${remote.id}',
      );
      widget.onOpenPlayer();
      unawaited(playFuture);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.isFlutterTest ||
        !AppPlatform.supportsRemoteArtworkVideo ||
        _items.isEmpty) {
      return const SizedBox.shrink();
    }

    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final canPlayVideo = tickerEnabled && routeCurrent;
    final spanish =
        Localizations.maybeLocaleOf(context)?.languageCode != 'en';

    return Padding(
      key: const ValueKey('home-mini-canvas-shelf'),
      padding: const EdgeInsets.only(top: appTabFirstSectionTopGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: appTabTitleHorizontalPadding,
            ),
            child: AppSectionTitle(
              spanish ? 'En tu sintonía' : 'Tuned to you',
              key: const ValueKey('home-section-title-mini-canvas'),
            ),
          ),
          const SizedBox(height: appSectionTitleGap),
          SizedBox(
            height: _cardHeight,
            child: HorizontalShelfScroll(
              child: ListView.separated(
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: _horizontalPadding,
                ),
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(width: _cardGap),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final isFocused = index == _focusedIndex;
                  // Keep the single focused mini-canvas decoder mounted and
                  // paused via `isPlaying: canPlayVideo` instead of tearing it
                  // down on every mini-player <-> full-screen toggle (which
                  // otherwise ran synchronous ExoPlayer.release()/build() on
                  // the Android UI thread right during the transition).
                  final activeVideoUri = isFocused ? item.localFileUri : null;
                  return _HomeMiniCanvasCard(
                    key: ValueKey('home-mini-canvas-card-${item.candidate.key}'),
                    item: item,
                    width: _cardWidth,
                    height: _cardHeight,
                    isFocused: isFocused,
                    activeVideoUri: activeVideoUri,
                    isPlayingVideo: canPlayVideo,
                    onTap: () => _playItem(item),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeMiniCanvasCard extends StatelessWidget {
  const _HomeMiniCanvasCard({
    super.key,
    required this.item,
    required this.width,
    required this.height,
    required this.isFocused,
    required this.activeVideoUri,
    required this.isPlayingVideo,
    required this.onTap,
  });

  final _ResolvedMiniCanvas item;
  final double width;
  final double height;
  final bool isFocused;
  final Uri? activeVideoUri;
  final bool isPlayingVideo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final isDark = theme.brightness == Brightness.dark;
    final playButtonFill = isFocused
        ? visual.primaryAccent
        : Colors.white.withValues(alpha: 0.22);
    final playIconColor = isFocused
        ? (visual.primaryAccent.computeLuminance() > 0.36
              ? const Color(0xFF0A0A0A)
              : Colors.white)
        : Colors.white;

    return RepaintBoundary(
      child: SizedBox(
        width: width,
        height: height,
        child: Material(
          color: isDark
              ? visual.surfaceDark
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Crisp HD artwork base so every card looks sharp immediately
                // even while unfocused or decoding the first video frame.
                SourceImage(
                  source: item.candidate.coverSource,
                  fallbackSource: item.candidate.coverFallbackSource,
                  fit: BoxFit.cover,
                  cacheWidth: 420,
                  fallback: Container(
                    color: visual.surfaceElevatedDark,
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.music_note_rounded,
                      size: 32,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ),
                // Official looping video plays ONLY on the single focused card.
                if (activeVideoUri != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: SpotifyCanvasVideo(
                        key: ValueKey('mini-canvas-vid-$activeVideoUri'),
                        url: activeVideoUri!,
                        identity: 'mini|${item.candidate.key}',
                        isPlaying: isPlayingVideo,
                        portraitFitWidth: false,
                        revealDuration: const Duration(milliseconds: 280),
                      ),
                    ),
                  ),
                // Bottom editorial scrim for legibility.
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.46, 0.74, 1.0],
                        colors: [
                          Color(0x00000000),
                          Color(0x45000000),
                          Color(0xE0000000),
                        ],
                      ),
                    ),
                  ),
                ),
                // Subtle theme-respecting border (accented gently when active).
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isFocused
                              ? visual.primaryAccent.withValues(alpha: 0.42)
                              : Colors.white.withValues(alpha: 0.12),
                          width: isFocused ? 1.15 : 0.85,
                        ),
                      ),
                    ),
                  ),
                ),
                // Bottom track metadata + play badge.
                Positioned(
                  left: 11,
                  right: 11,
                  bottom: 11,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.candidate.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.0,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                                height: 1.15,
                                shadows: [
                                  Shadow(
                                    color: Color(0x88000000),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              item.candidate.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 11.2,
                                fontWeight: FontWeight.w500,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: playButtonFill,
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 18,
                          color: playIconColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

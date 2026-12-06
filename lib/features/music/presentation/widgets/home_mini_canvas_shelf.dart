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
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/media_vault/inutix_media_vault_client.dart';
import '../../../../services/player/fragmented_artwork_mp4.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/smart_cache/smart_cache_models.dart';
import '../../../../services/smart_cache/smart_cache_service.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/visual_track_identity.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/track_info.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/listening_room_providers.dart';
import '../providers/music_providers.dart';
import '../providers/playback_visual_cache_provider.dart';
import '../providers/player/related_radio_queue_extender.dart';
import '../providers/smart_cache_provider.dart';
import '../providers/spotify_canvas_provider.dart';
import '../providers/taste_profile_provider.dart';
import 'source_image.dart';
import 'spotify_canvas_video.dart';
import 'track_change_transition.dart';

enum _OfficialMiniCanvasKind { spotifyCanvas, appleAnimated }

@visibleForTesting
class HomeTunedCandidate {
  const HomeTunedCandidate({
    required this.key,
    required this.artistKey,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.coverSource,
    this.videoId = '',
    this.coverFallbackSource,
    this.localTrack,
    this.remoteTrack,
    this.isDiscovery = false,
  });

  final String key;
  final String artistKey;
  final String title;
  final String artist;
  final String album;
  final Duration duration;
  final String videoId;
  final String? coverSource;
  final String? coverFallbackSource;
  final LocalTrack? localTrack;
  final TrackInfo? remoteTrack;
  final bool isDiscovery;
}

/// Spotify/Apple-style candidate selection for "En tu sintonía":
/// - Balances exploration (recommended discovery tracks, ~60%) with
///   exploitation (familiar favorites from history, ~40%).
/// - Enforces intra-shelf artist diversity (max 1 track per primary artist in
///   the primary pass so a single artist never dominates the shelf).
/// - Avoids duplicating the currently playing track and the top items of
///   "Seguir escuchando" directly underneath when other candidates exist.
/// - Returns empty when fewer than [minItemsToShow] unique tracks exist so the
///   shelf never renders an awkward lone card next to empty black space.
@visibleForTesting
List<HomeTunedCandidate> selectTunedToYouCandidates({
  required List<LocalTrack> historyTracks,
  required List<HomeRecommendationSection> recommendations,
  String currentlyPlayingKey = '',
  int maxItems = 8,
  int minItemsToShow = 3,
}) {
  final continueListeningTopKeys = <String>{};
  final discoveryPool = <HomeTunedCandidate>[];
  final familiarPool = <HomeTunedCandidate>[];
  final seenInPools = <String>{};

  HomeTunedCandidate? fromRemote(TrackInfo track, {required bool isDiscovery}) {
    final key = canonicalVisualTrackKey(track.title, track.artist);
    final artistKey = normalVisualText(primaryVisualArtist(track.artist));
    if (key.isEmpty || artistKey.isEmpty) return null;
    final rawCover = track.thumbnailUrl ?? track.catalogThumbnailUrl;
    final upgraded = highResolutionGoogleArtworkSource(rawCover) ?? rawCover;
    return HomeTunedCandidate(
      key: key,
      artistKey: artistKey,
      title: track.title,
      artist: track.artist,
      album: track.album ?? '',
      duration: track.duration ?? Duration.zero,
      videoId: track.id,
      coverSource: upgraded,
      coverFallbackSource: track.catalogThumbnailUrl ?? track.thumbnailUrl,
      remoteTrack: track,
      isDiscovery: isDiscovery,
    );
  }

  HomeTunedCandidate? fromLocal(LocalTrack track) {
    final key = canonicalVisualTrackKey(track.title, track.artist);
    final artistKey = normalVisualText(primaryVisualArtist(track.artist));
    if (key.isEmpty || artistKey.isEmpty) return null;
    final rawCover = track.thumbnailPath?.trim().isNotEmpty == true
        ? track.thumbnailPath
        : (track.thumbnailUrl ?? track.catalogThumbnailUrl);
    final upgraded = highResolutionGoogleArtworkSource(rawCover) ?? rawCover;
    return HomeTunedCandidate(
      key: key,
      artistKey: artistKey,
      title: track.title,
      artist: track.artist,
      album: track.album ?? '',
      duration: track.duration ?? Duration.zero,
      videoId: track.id,
      coverSource: upgraded,
      coverFallbackSource: track.thumbnailUrl ?? track.catalogThumbnailUrl,
      localTrack: track,
      isDiscovery: false,
    );
  }

  // 1. Record the first 4 items of "Seguir escuchando" so "En tu sintonía"
  //    right above it does not repeat the exact same covers.
  for (final section in recommendations) {
    if (!section.isContinueListening) continue;
    var count = 0;
    for (final item in section.items) {
      if (item is! HomeRecommendationTrackItem) continue;
      final k = canonicalVisualTrackKey(item.track.title, item.track.artist);
      if (k.isNotEmpty) {
        if (count < 4) {
          continueListeningTopKeys.add(k);
        }
        count++;
        if (seenInPools.add(k)) {
          final cand = fromRemote(item.track, isDiscovery: false);
          if (cand != null) familiarPool.add(cand);
        }
      }
    }
  }

  // 2. Discovery / affinity pool from non-continueListening sections.
  for (final section in recommendations) {
    if (section.isContinueListening) continue;
    for (final item in section.items) {
      if (item is! HomeRecommendationTrackItem) continue;
      final cand = fromRemote(item.track, isDiscovery: true);
      if (cand != null && seenInPools.add(cand.key)) {
        discoveryPool.add(cand);
      }
    }
  }

  // 3. Familiar favorites from local listening history (newest first, skip the
  //    most recent 2 if we already have plenty of discovery tracks).
  for (final track in historyTracks) {
    final cand = fromLocal(track);
    if (cand != null && seenInPools.add(cand.key)) {
      familiarPool.add(cand);
    }
  }

  // Build interleaved ordering: ~60% discovery / 40% familiar (D, D, F, D, F...).
  final interleaved = <HomeTunedCandidate>[];
  var di = 0;
  var fi = 0;
  var slot = 0;
  while (di < discoveryPool.length || fi < familiarPool.length) {
    final preferDiscovery = (slot % 5) != 2 && (slot % 5) != 4;
    if (preferDiscovery && di < discoveryPool.length) {
      interleaved.add(discoveryPool[di++]);
    } else if (fi < familiarPool.length) {
      interleaved.add(familiarPool[fi++]);
    } else if (di < discoveryPool.length) {
      interleaved.add(discoveryPool[di++]);
    }
    slot++;
  }

  final selected = <HomeTunedCandidate>[];
  final selectedKeys = <String>{};
  final artistCounts = <String, int>{};

  void fillPass({
    required int maxPerArtist,
    required bool allowContinueListeningOverlap,
    required bool allowCurrentlyPlaying,
  }) {
    for (final cand in interleaved) {
      if (selected.length >= maxItems) return;
      if (selectedKeys.contains(cand.key)) continue;
      if (!allowCurrentlyPlaying &&
          currentlyPlayingKey.isNotEmpty &&
          cand.key == currentlyPlayingKey) {
        continue;
      }
      if (!allowContinueListeningOverlap &&
          continueListeningTopKeys.contains(cand.key)) {
        continue;
      }
      final currentArtistCount = artistCounts[cand.artistKey] ?? 0;
      if (currentArtistCount >= maxPerArtist) continue;
      selected.add(cand);
      selectedKeys.add(cand.key);
      artistCounts[cand.artistKey] = currentArtistCount + 1;
    }
  }

  // Pass 1 (ideal Spotify balance): 1 track per artist, no overlap with top of
  // "Seguir escuchando", and exclude the song already playing right now.
  fillPass(
    maxPerArtist: 1,
    allowContinueListeningOverlap: false,
    allowCurrentlyPlaying: false,
  );
  // Pass 2: allow overlap with "Seguir escuchando", still max 1 per artist.
  fillPass(
    maxPerArtist: 1,
    allowContinueListeningOverlap: true,
    allowCurrentlyPlaying: false,
  );
  // Pass 3: if catalog has few distinct artists, allow up to 2 per artist.
  fillPass(
    maxPerArtist: 2,
    allowContinueListeningOverlap: true,
    allowCurrentlyPlaying: false,
  );
  // Pass 4: last resort only if still below minItemsToShow, allow current track.
  if (selected.length < minItemsToShow) {
    fillPass(
      maxPerArtist: 2,
      allowContinueListeningOverlap: true,
      allowCurrentlyPlaying: true,
    );
  }

  if (selected.length < minItemsToShow) {
    return const <HomeTunedCandidate>[];
  }
  return List<HomeTunedCandidate>.unmodifiable(selected);
}

/// Builds the unified playback queue (mixed local + remote) for "En tu sintonía"
/// so tapping any card immediately enables Next, Previous, and Shuffle across
/// every card in the shelf before infinite related radio appends more songs.
@visibleForTesting
({
  RecommendationPlaybackItem selected,
  List<RecommendationPlaybackItem> queue,
})?
buildTunedToYouPlaybackQueue({
  required List<HomeTunedCandidate> candidates,
  required HomeTunedCandidate tapped,
}) {
  RecommendationPlaybackItem? toPlaybackItem(HomeTunedCandidate c) {
    final local = c.localTrack;
    final remote = c.remoteTrack;
    if (local == null && remote == null) return null;
    final track =
        remote ??
        TrackInfo(
          id: local!.sourceId?.trim().isNotEmpty == true
              ? local.sourceId!.trim()
              : (c.videoId.isNotEmpty ? c.videoId : local.id),
          title: local.title,
          artist: local.artist,
          url: local.sourceUrl?.trim().isNotEmpty == true
              ? local.sourceUrl!.trim()
              : (c.videoId.isNotEmpty
                    ? 'https://music.youtube.com/watch?v=${c.videoId}'
                    : ''),
          album: local.album,
          thumbnailUrl: c.coverSource ?? local.thumbnailUrl,
          duration: local.duration,
        );
    return RecommendationPlaybackItem(
      track: track,
      localTrack: local,
      logicalEntryId: 'tuned:${c.key}',
    );
  }

  final queue = <RecommendationPlaybackItem>[];
  RecommendationPlaybackItem? selected;
  for (final c in candidates) {
    final entry = toPlaybackItem(c);
    if (entry == null) continue;
    queue.add(entry);
    if (c.key == tapped.key && selected == null) {
      selected = entry;
    }
  }
  if (selected == null) {
    final fallback = toPlaybackItem(tapped);
    if (fallback == null) return null;
    selected = fallback;
    queue.insert(0, fallback);
  }
  return (selected: selected, queue: List<RecommendationPlaybackItem>.unmodifiable(queue));
}

class _ResolvedMiniCanvas {
  const _ResolvedMiniCanvas({
    required this.candidate,
    this.remoteUrl,
    this.kind,
    this.localFileUri,
  });

  final HomeTunedCandidate candidate;
  final Uri? remoteUrl;
  final _OfficialMiniCanvasKind? kind;
  final Uri? localFileUri;

  bool get hasOfficialVideo => remoteUrl != null;

  _ResolvedMiniCanvas copyWith({
    Uri? remoteUrl,
    _OfficialMiniCanvasKind? kind,
    Uri? localFileUri,
  }) => _ResolvedMiniCanvas(
    candidate: candidate,
    remoteUrl: remoteUrl ?? this.remoteUrl,
    kind: kind ?? this.kind,
    localFileUri: localFileUri ?? this.localFileUri,
  );
}

class _CachedMiniCanvasLookup {
  const _CachedMiniCanvasLookup(this.url, this.kind, this.expiresAt);

  final Uri? url;
  final _OfficialMiniCanvasKind? kind;
  final DateTime expiresAt;
}

/// Spotify/Apple-style "En tu sintonía" vertical highlight shelf for Home.
///
/// Always renders a full, artist-diverse shelf (3–8 crisp HD vertical cards)
/// immediately without leaving empty black space, then progressively upgrades
/// cards with official looping video assets (Inutix Media Vault -> Smart Cache
/// -> Apple Music Animated Artwork) while keeping at most one hardware video
/// decoder active on the currently focused card.
class HomeMiniCanvasShelf extends ConsumerStatefulWidget {
  const HomeMiniCanvasShelf({
    super.key,
    required this.historyTracks,
    required this.recommendations,
    required this.onOpenPlayer,
    this.currentlyPlayingKey = '',
  });

  final List<LocalTrack> historyTracks;
  final List<HomeRecommendationSection> recommendations;
  final VoidCallback onOpenPlayer;
  final String currentlyPlayingKey;

  @override
  ConsumerState<HomeMiniCanvasShelf> createState() =>
      _HomeMiniCanvasShelfState();
}

class _HomeMiniCanvasShelfState extends ConsumerState<HomeMiniCanvasShelf> {
  static final ValueNotifier<bool> _idleScrollMotion = ValueNotifier<bool>(
    false,
  );
  static const int _maxShelfItems = 8;
  static const int _minShelfItems = 3;
  static const int _probeBatchSize = 2;
  static const int _maxVideoBytes = 14 * 1024 * 1024;
  static const Duration _startupProbeDelay = Duration(milliseconds: 900);
  static const Duration _pressureRetryDelay = Duration(seconds: 4);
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
  Timer? _pressureRetryTimer;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _syncCandidatesAndScheduleProbe(isInit: true);
  }

  @override
  void didUpdateWidget(covariant HomeMiniCanvasShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCandidatesAndScheduleProbe(isInit: false);
  }

  @override
  void dispose() {
    _probeGeneration++;
    _probeDelayTimer?.cancel();
    _probeDelayTimer = null;
    _pressureRetryTimer?.cancel();
    _pressureRetryTimer = null;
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
      _ensureLocalVideoForBestCandidates();
    }
  }

  void _syncCandidatesAndScheduleProbe({required bool isInit}) {
    final candidates = selectTunedToYouCandidates(
      historyTracks: widget.historyTracks,
      recommendations: widget.recommendations,
      currentlyPlayingKey: widget.currentlyPlayingKey,
      maxItems: _maxShelfItems,
      minItemsToShow: _minShelfItems,
    );
    final signature = candidates.map((c) => c.key).join(',');
    if (signature == _candidateSignature) return;
    _candidateSignature = signature;

    final now = DateTime.now();
    final initialItems = candidates.map((cand) {
      final cached = _lookupCache[cand.key];
      if (cached != null &&
          cached.expiresAt.isAfter(now) &&
          cached.url != null &&
          cached.kind != null) {
        final localUri = cached.url!.scheme == 'file'
            ? cached.url
            : _localFileCache[cached.url.toString()];
        return _ResolvedMiniCanvas(
          candidate: cand,
          remoteUrl: cached.url,
          kind: cached.kind,
          localFileUri: localUri,
        );
      }
      return _ResolvedMiniCanvas(candidate: cand);
    }).toList(growable: false);

    if (isInit) {
      _items
        ..clear()
        ..addAll(initialItems);
      _focusedIndex = 0;
    } else if (mounted) {
      setState(() {
        _items
          ..clear()
          ..addAll(initialItems);
        if (_focusedIndex >= _items.length) {
          _focusedIndex = 0;
        }
      });
    }

    if (candidates.isEmpty ||
        AppPlatform.isFlutterTest ||
        !AppPlatform.supportsRemoteArtworkVideo) {
      return;
    }

    final gen = ++_probeGeneration;
    _probeDelayTimer?.cancel();
    _pressureRetryTimer?.cancel();
    // Defer network probing slightly after Home mounts so initial frame render,
    // scroll responsiveness, and any starting audio stream keep 100% priority.
    _probeDelayTimer = Timer(_startupProbeDelay, () {
      if (!mounted || gen != _probeGeneration) return;
      unawaited(_probeOfficialCanvas(candidates, gen, allowPressureRetry: true));
      unawaited(_prewarmTopVisibleStreams(candidates, gen));
    });
  }

  static final Set<String> _prewarmedHomeStreamIds = <String>{};

  /// Silently pre-resolves the InnerTube stream URLs of the top 2 visible
  /// remote cards in "En tu sintonía" when the player is idle so the user's
  /// very first tap on Home starts audio in < 350 ms (faster than Spotify).
  Future<void> _prewarmTopVisibleStreams(
    List<HomeTunedCandidate> candidates,
    int gen,
  ) async {
    if (!mounted || gen != _probeGeneration || AppPlatform.isFlutterTest) {
      return;
    }
    final playerSnap = ref.read(playerControllerProvider).asData?.value;
    final playerActive =
        playerSnap?.status == PlayerStatus.playing ||
        playerSnap?.status == PlayerStatus.loading;
    if (playerActive ||
        PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
      return;
    }

    final resolver = ref.read(remoteTrackResolverProvider);
    var warmed = 0;
    for (final c in candidates) {
      if (!mounted || gen != _probeGeneration || warmed >= 2) break;
      if (c.localTrack != null) continue;
      final remote = c.remoteTrack;
      if (remote == null || remote.url.trim().isEmpty) continue;
      final id = remote.id.trim().isNotEmpty ? remote.id.trim() : remote.url;
      if (!_prewarmedHomeStreamIds.add(id)) continue;
      warmed++;
      try {
        await resolver.resolve(remote);
      } catch (_) {
        _prewarmedHomeStreamIds.remove(id);
      }
    }
  }

  Future<void> _probeOfficialCanvas(
    List<HomeTunedCandidate> candidates,
    int gen, {
    required bool allowPressureRetry,
  }) async {
    final smartCache = ref.read(inutixSmartCacheProvider);
    final mediaVault = ref.read(inutixMediaVaultClientProvider);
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

    // 0. Batch-resolve all shelf tracks from the private Inutix Media Vault in
    //    ONE HTTP call (instant 0 ms no-op if unauthenticated or circuit open).
    Map<String, MediaVaultVisualEntry> vaultBatch = const {};
    if (networkAllowsVideo &&
        !PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
      try {
        vaultBatch = await mediaVault.resolveBatch(
          candidates
              .map(
                (c) => MediaVaultTrackQuery(
                  title: c.title,
                  artist: c.artist,
                  album: c.album,
                  videoId: c.videoId,
                ),
              )
              .toList(growable: false),
          mode: 'canvas',
        );
      } catch (_) {}
    }
    if (!mounted || gen != _probeGeneration) return;

    var deferredByAudioPressure = false;
    final seenVideoUrls = <String>{};

    for (var i = 0; i < candidates.length; i += _probeBatchSize) {
      if (!mounted || gen != _probeGeneration) return;

      final underPressure =
          PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
      if (underPressure) {
        deferredByAudioPressure = true;
      }
      final allowRemoteLookup = networkAllowsVideo && !underPressure;
      final batch = candidates.sublist(
        i,
        (i + _probeBatchSize).clamp(0, candidates.length),
      );
      final batchResults = await Future.wait<_ResolvedMiniCanvas?>(
        batch.map(
          (candidate) => _resolveSingleOfficial(
            candidate,
            vaultEntry: vaultBatch[candidate.key],
            spotifyResolver: spotifyResolver,
            appleResolver: appleResolver,
            smartCache: smartCache,
            allowRemoteLookup: allowRemoteLookup,
          ),
        ),
      );
      if (!mounted || gen != _probeGeneration) return;

      var updatedAny = false;
      for (final match in batchResults) {
        if (match == null || match.remoteUrl == null) continue;
        final urlKey = canonicalVisualAssetKey(match.remoteUrl.toString());
        if (!seenVideoUrls.add(urlKey)) continue;
        final idx = _items.indexWhere(
          (item) => item.candidate.key == match.candidate.key,
        );
        if (idx >= 0) {
          _items[idx] = match;
          updatedAny = true;
        }
      }

      if (updatedAny && mounted) {
        setState(() {});
        _ensureLocalVideoForBestCandidates();
      }
    }

    // If audio startup pressure skipped remote probes (e.g. song at 0:05),
    // schedule ONE gentle retry once the audio buffer stabilizes.
    if (deferredByAudioPressure && allowPressureRetry && networkAllowsVideo) {
      _pressureRetryTimer?.cancel();
      _pressureRetryTimer = Timer(_pressureRetryDelay, () {
        if (!mounted || gen != _probeGeneration) return;
        unawaited(
          _probeOfficialCanvas(candidates, gen, allowPressureRetry: false),
        );
      });
    }
  }

  Future<_ResolvedMiniCanvas?> _resolveSingleOfficial(
    HomeTunedCandidate candidate, {
    required MediaVaultVisualEntry? vaultEntry,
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

    // 0. Private Inutix Media Vault batch hit (Canvas or Apple Animated).
    if (vaultEntry != null && vaultEntry.found) {
      final vaultCanvas = vaultEntry.canvas?.url;
      final vaultAnimated = vaultEntry.videoUrlForMode(
        canvasMode: false,
        animatedMode: true,
      );
      final pickedUrl = vaultCanvas ?? vaultAnimated;
      if (pickedUrl != null) {
        final kind = vaultCanvas != null
            ? _OfficialMiniCanvasKind.spotifyCanvas
            : _OfficialMiniCanvasKind.appleAnimated;
        final localUri = await _existingLocalFileUri(
          candidate.key,
          pickedUrl,
          smartCache,
        );
        _lookupCache[candidate.key] = _CachedMiniCanvasLookup(
          pickedUrl,
          kind,
          now.add(const Duration(hours: 2)),
        );
        return _ResolvedMiniCanvas(
          candidate: candidate,
          remoteUrl: pickedUrl,
          kind: kind,
          localFileUri: localUri,
        );
      }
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

    // 3. Official Apple Music animated artwork (vertical 3:4 first, then
    //    square 1:1 fallback so covers still animate cleanly with BoxFit.cover).
    if (!allowRemoteLookup) return null;
    try {
      var appleUri = await appleResolver.resolve(
        AppleAnimatedArtworkTrack(
          title: candidate.title,
          artist: candidate.artist,
          album: candidate.album,
          duration: candidate.duration,
          preferVertical: true,
        ),
      );
      appleUri ??= await appleResolver.resolve(
        AppleAnimatedArtworkTrack(
          title: candidate.title,
          artist: candidate.artist,
          album: candidate.album,
          duration: candidate.duration,
          preferVertical: false,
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

  void _ensureLocalVideoForBestCandidates() {
    if (_items.isEmpty) return;
    final bestIdx = _selectActiveVideoIndex();
    if (bestIdx != null) {
      _ensureLocalVideoForIndex(bestIdx);
      return;
    }
    _ensureLocalVideoForIndex(_focusedIndex);
  }

  /// Picks the single best visible card to host the active hardware video
  /// decoder: prefers [_focusedIndex] if it has an official Canvas or Apple
  /// Animated Cover, otherwise falls back to the closest visible neighbor
  /// (`±1..2`) that resolved an official video so the shelf comes alive right
  /// away even if track 0 has no official video.
  int? _selectActiveVideoIndex() {
    if (_items.isEmpty) return null;
    bool hasVideo(int idx) =>
        idx >= 0 &&
        idx < _items.length &&
        (_items[idx].localFileUri != null || _items[idx].remoteUrl != null);

    if (hasVideo(_focusedIndex)) return _focusedIndex;
    for (var delta = 1; delta <= 2; delta++) {
      final right = _focusedIndex + delta;
      if (hasVideo(right)) return right;
      final left = _focusedIndex - delta;
      if (hasVideo(left)) return left;
    }
    return null;
  }

  Uri? _playableUriFor(_ResolvedMiniCanvas item) {
    if (item.localFileUri != null) return item.localFileUri;
    final remote = item.remoteUrl;
    if (remote == null) return null;
    // Fragmented Apple mvod MP4s need local moov repair before playback;
    // standard Spotify Canvas / Vault MP4s can stream immediately while caching.
    if (remote.host == 'mvod.itunes.apple.com') return null;
    return remote;
  }

  void _ensureLocalVideoForIndex(int index) {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];
    final remoteUrl = item.remoteUrl;
    if (remoteUrl == null || item.localFileUri != null) return;
    final urlKey = remoteUrl.toString();
    if (_failedVideoDownloads.contains(urlKey) || _preparingUrl == urlKey) {
      return;
    }
    _preparingUrl = urlKey;
    unawaited(_downloadAndRepairMiniCanvas(item, remoteUrl));
  }

  Future<void> _downloadAndRepairMiniCanvas(
    _ResolvedMiniCanvas item,
    Uri url,
  ) async {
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
      if (_items[i].remoteUrl?.toString() == urlKey &&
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
    final remoteUrl = item.remoteUrl;
    if (localUri != null && remoteUrl != null && localUri.scheme == 'file') {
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
            sourceUrl: remoteUrl,
            file: file,
          );
    }
    final notifier = ref.read(playerControllerProvider.notifier);
    final shelfCandidates = _items
        .map((entry) => entry.candidate)
        .toList(growable: false);
    final built = buildTunedToYouPlaybackQueue(
      candidates: shelfCandidates,
      tapped: candidate,
    );
    if (built == null) return;

    RecommendationQueueExtender? queueExtender;
    final service = ref.read(youtubeMusicSearchProvider);
    if (service is YouTubeMusicRelated) {
      String? seedVideoId = relatedRadioVideoId(built.selected);
      if (seedVideoId == null) {
        for (final entry in built.queue) {
          final found = relatedRadioVideoId(entry);
          if (found != null) {
            seedVideoId = found;
            break;
          }
        }
      }
      if (seedVideoId != null) {
        queueExtender = buildRelatedRadioQueueExtender(
          related: service as YouTubeMusicRelated,
          seedVideoId: seedVideoId,
          initialQueue: built.queue,
        );
      } else {
        queueExtender = buildMetadataRelatedRadioQueueExtender(
          search: service,
          related: service as YouTubeMusicRelated,
          selected: built.selected,
          initialQueue: built.queue,
        );
      }
    }

    final sourceKey = candidate.videoId.isNotEmpty
        ? candidate.videoId
        : (candidate.remoteTrack?.id ?? candidate.localTrack?.id ?? candidate.key);
    final playFuture = notifier.playRecommendation(
      built.selected,
      queue: built.queue,
      queueSourceId: 'home-mini-canvas:$sourceKey',
      queueExtender: queueExtender,
    );
    if (!ref.read(listeningRoomServiceProvider).isGuest) {
      widget.onOpenPlayer();
    }
    unawaited(playFuture);
  }

  @override
  Widget build(BuildContext context) {
    if (_items.length < _minShelfItems) {
      return const SizedBox.shrink();
    }

    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final scrollMotion = !AppPlatform.isFlutterTest && AppPlatform.isLinux
        ? LiquidGlassMotionScope.maybeOf(context)
        : null;
    final baseCanPlay = tickerEnabled && routeCurrent;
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
            child: Row(
              children: [
                Expanded(
                  child: AppSectionTitle(
                    spanish ? 'En tu sintonía' : 'Tuned to you',
                    key: const ValueKey('home-section-title-mini-canvas'),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  key: const ValueKey('home-tuned-radio-badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: appVisualThemeFor(
                      context,
                    ).primaryAccent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: appVisualThemeFor(
                        context,
                      ).primaryAccent.withValues(alpha: 0.28),
                      width: 0.85,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 12,
                        color: appVisualThemeFor(context).primaryAccent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        spanish ? 'Radio infinita' : 'Endless radio',
                        style: TextStyle(
                          color: appVisualThemeFor(context).primaryAccent,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: appSectionTitleGap),
          RepaintBoundary(
            child: SizedBox(
              height: _cardHeight,
              child: HorizontalShelfScroll(
                child: ValueListenableBuilder<bool>(
                  valueListenable: scrollMotion ?? _idleScrollMotion,
                  builder: (context, scrolling, _) {
                    final canPlayVideo = baseCanPlay && !scrolling;
                    return ListView.separated(
                      controller: _scrollController,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: _horizontalPadding,
                      ),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: _cardGap),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        final isFocused = index == _focusedIndex;
                        final activeVideoIdx = _selectActiveVideoIndex();
                        // Keep at most ONE hardware video decoder active on the
                        // focused card (or nearest visible card with official
                        // Canvas / Apple Animated Cover if focused has none).
                        final activeVideoUri = index == activeVideoIdx
                            ? _playableUriFor(item)
                            : null;
                        return _HomeMiniCanvasCard(
                          key: ValueKey(
                            'home-mini-canvas-card-${item.candidate.key}',
                          ),
                          item: item,
                          width: _cardWidth,
                          height: _cardHeight,
                          isFocused: isFocused,
                          activeVideoUri: activeVideoUri,
                          isPlayingVideo: canPlayVideo,
                          spanish: spanish,
                          onTap: () => _playItem(item),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeMiniCanvasCard extends StatefulWidget {
  const _HomeMiniCanvasCard({
    super.key,
    required this.item,
    required this.width,
    required this.height,
    required this.isFocused,
    required this.activeVideoUri,
    required this.isPlayingVideo,
    required this.spanish,
    required this.onTap,
  });

  final _ResolvedMiniCanvas item;
  final double width;
  final double height;
  final bool isFocused;
  final Uri? activeVideoUri;
  final bool isPlayingVideo;
  final bool spanish;
  final VoidCallback onTap;

  @override
  State<_HomeMiniCanvasCard> createState() => _HomeMiniCanvasCardState();
}

class _HomeMiniCanvasCardState extends State<_HomeMiniCanvasCard>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  late final AnimationController _kenBurnsController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 8500),
  );

  @override
  void initState() {
    super.initState();
    _syncKenBurns();
  }

  @override
  void didUpdateWidget(covariant _HomeMiniCanvasCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncKenBurns();
  }

  void _syncKenBurns() {
    final shouldAnimate =
        widget.isFocused &&
        widget.isPlayingVideo &&
        widget.activeVideoUri == null &&
        !AppPlatform.isFlutterTest;
    if (shouldAnimate) {
      if (!_kenBurnsController.isAnimating) {
        _kenBurnsController.repeat(reverse: true);
      }
    } else if (_kenBurnsController.isAnimating) {
      _kenBurnsController.stop();
    }
  }

  @override
  void dispose() {
    _kenBurnsController.dispose();
    super.dispose();
  }

  void _setPressed(bool next) {
    if (_pressed == next || !mounted) return;
    setState(() => _pressed = next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isFocused = widget.isFocused;
    final hasLiveVideo = widget.activeVideoUri != null;
    final isAppleAnimated =
        widget.item.kind == _OfficialMiniCanvasKind.appleAnimated;
    final playButtonFill = isFocused
        ? visual.primaryAccent
        : Colors.white.withValues(alpha: 0.22);
    final playIconColor = isFocused
        ? (visual.primaryAccent.computeLuminance() > 0.36
              ? const Color(0xFF0A0A0A)
              : Colors.white)
        : Colors.white;
    final topBadgeLabel = hasLiveVideo
        ? (isAppleAnimated
              ? (widget.spanish ? 'Animada' : 'Animated')
              : 'Canvas')
        : isFocused
        ? (widget.spanish ? 'Tu vibra' : 'Your vibe')
        : null;

    final coverArt = SourceImage(
      source: widget.item.candidate.coverSource,
      fallbackSource: widget.item.candidate.coverFallbackSource,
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
    );

    return RepaintBoundary(
      child: AnimatedScale(
        scale: _pressed ? 0.965 : 1.0,
        duration: const Duration(milliseconds: 130),
        curve: Curves.easeOutCubic,
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: isFocused && isDark
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.36),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: isDark
                ? visual.surfaceDark
                : theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: _setPressed,
              borderRadius: BorderRadius.circular(20),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Crisp HD artwork base with gentle Ken Burns motion on the
                  // focused card when no official Canvas/Animated loop exists.
                  if (isFocused &&
                      !hasLiveVideo &&
                      !disableAnimations &&
                      !AppPlatform.isFlutterTest)
                    AnimatedBuilder(
                      animation: _kenBurnsController,
                      child: coverArt,
                      builder: (context, child) {
                        final t = Curves.easeInOutSine.transform(
                          _kenBurnsController.value,
                        );
                        final scale = 1.0 + t * 0.075;
                        final dx = (t - 0.5) * 8.0;
                        final dy = (0.5 - t) * 5.0;
                        return Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..translateByDouble(dx, dy, 0.0, 1.0)
                            ..scaleByDouble(scale, scale, 1.0, 1.0),
                          child: child,
                        );
                      },
                    )
                  else
                    coverArt,
                  // Official looping video plays ONLY on the single focused card.
                  if (widget.activeVideoUri != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: SpotifyCanvasVideo(
                          key: ValueKey(
                            'mini-canvas-vid-${widget.activeVideoUri}',
                          ),
                          url: widget.activeVideoUri!,
                          identity: 'mini|${widget.item.candidate.key}',
                          isPlaying: widget.isPlayingVideo,
                          portraitFitWidth: false,
                          revealDuration: const Duration(milliseconds: 280),
                        ),
                      ),
                    ),
                  // Cinematic 4-stop editorial scrim for crisp contrast without
                  // darkening the upper half of the artwork/canvas.
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0.0, 0.36, 0.70, 1.0],
                          colors: [
                            Color(0x14000000),
                            Color(0x28000000),
                            Color(0x94000000),
                            Color(0xF2000000),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // Subtle top-left editorial badge on focused/Canvas card.
                  if (topBadgeLabel != null)
                    Positioned(
                      top: 10,
                      left: 10,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x6E000000),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.18),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 5.5,
                                height: 5.5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: visual.primaryAccent,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                topBadgeLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.8,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  // Specular theme-respecting border (accented gently when active).
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isFocused
                                ? visual.primaryAccent.withValues(alpha: 0.48)
                                : Colors.white.withValues(alpha: 0.13),
                            width: isFocused ? 1.2 : 0.85,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Bottom track metadata + play badge with generous edge padding
                  // so titles never clip against card corners.
                  Positioned(
                    left: 12,
                    right: 10,
                    bottom: 12,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.item.candidate.title,
                                maxLines: 2,
                                softWrap: true,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.6,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                  height: 1.16,
                                  shadows: [
                                    Shadow(
                                      color: Color(0xCC000000),
                                      blurRadius: 10,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                widget.item.candidate.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.84),
                                  fontSize: 11.0,
                                  fontWeight: FontWeight.w500,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          width: 31,
                          height: 31,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: playButtonFill,
                            border: isFocused
                                ? null
                                : Border.all(
                                    color: Colors.white.withValues(alpha: 0.28),
                                    width: 0.85,
                                  ),
                            boxShadow: isFocused
                                ? [
                                    BoxShadow(
                                      color: visual.primaryAccent.withValues(
                                        alpha: 0.36,
                                      ),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ]
                                : null,
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 19,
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
      ),
    );
  }
}

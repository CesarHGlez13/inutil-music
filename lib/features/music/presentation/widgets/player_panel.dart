import 'player_lyrics_icon.dart';
import 'player_controls_capsule.dart';
import 'player_shuffle_mode_sheet.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/theme/inutix_seasonal_theme.dart';
import '../../../../core/utils/cached_artwork_image_provider.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../core/utils/share_position_origin.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../services/downloader/audio_stream_resolver.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/media_vault/inutix_media_vault_client.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/player/local_audio_quality_service.dart';
import '../../../../services/player/unified_visual_resolver.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/visual_track_identity.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../../../../services/youtube_music/playback/innertube_video_id.dart';
import '../../../../services/sharing/moment_clip_models.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/lyrics_document.dart';
import '../../domain/entities/lyrics_lookup.dart';
import '../../domain/entities/track_info.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/echo_memory_providers.dart';
import '../providers/listening_room_providers.dart';
import '../providers/moment_clip_providers.dart';
import '../providers/music_providers.dart';
import '../providers/audio_source_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../providers/local_audio_quality_provider.dart';
import '../providers/playback_visual_cache_provider.dart';
import '../providers/spotify_canvas_provider.dart';
import '../providers/taste_profile_provider.dart';
import '../providers/video_preview_provider.dart';
import '../pages/artist_profile_page.dart';
import '../pages/remote_collection_detail_page.dart';
import 'animated_artwork_motion.dart';
import 'artwork_fade_gradients.dart';
import 'audio_routing_menus.dart';
import 'echo_memory_sheet.dart';
import 'favorite_star_badge.dart';
import 'inutil_audio_effects_sheet.dart';
import 'inutil_connect_sheet.dart';
import 'inutil_sleep_timer_sheet.dart';
import 'inutix_live_guide.dart';
import 'listening_room_sheet.dart';
import 'live_floating_reactions_overlay.dart';
import 'lyrics_page.dart';
import 'lyrics_page_route.dart';
import 'moment_share_sheet.dart';
import 'now_playing_equalizer.dart';
import 'playback_audio_quality.dart';
import 'playback_dark_theme.dart';
import 'player_visual_backdrop_engines.dart';
import 'playback_gradient_background.dart';
import 'playback_menu_bottom_sheet.dart';
import 'player_dismiss_region.dart';
import 'player_gestures_wrapper.dart';
import 'playlist_picker_dialog.dart';
import 'source_image.dart';
import 'spotify_canvas_video.dart';
import 'track_library_quick_sheet.dart';
import 'track_change_transition.dart';
import 'track_versions_sheet.dart';
import 'uniform_playback_slider_track_shape.dart';

export 'artwork_fade_gradients.dart';

part 'spotify_fullscreen_canvas_player.dart';
part 'player_queue_panel.dart';
part 'player_artwork_hero.dart';
part 'player_controls_menus.dart';

double _playerTopSafeInset(BuildContext context) =>
    AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
    ? MediaQuery.paddingOf(context).top
    : 0;

enum _RemoteArtworkKind { none, spotifyCanvas, appleAnimatedArtwork }

class _PlayerSurroundingTheme extends InheritedWidget {
  const _PlayerSurroundingTheme({
    required this.data,
    required this.remoteArtworkKind,
    required super.child,
  });

  final ThemeData data;
  final _RemoteArtworkKind remoteArtworkKind;

  static ThemeData? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_PlayerSurroundingTheme>()
      ?.data;

  static _RemoteArtworkKind artworkKindOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_PlayerSurroundingTheme>()
          ?.remoteArtworkKind ??
      _RemoteArtworkKind.none;

  @override
  bool updateShouldNotify(_PlayerSurroundingTheme oldWidget) =>
      data != oldWidget.data ||
      remoteArtworkKind != oldWidget.remoteArtworkKind;
}

double _expandedSpotifyCanvasOverscan(BuildContext context, double extent) {
  if (_PlayerSurroundingTheme.artworkKindOf(context) !=
      _RemoteArtworkKind.spotifyCanvas) {
    return 0;
  }
  final screen = MediaQuery.sizeOf(context);
  final mobile = AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);
  final landscapeTablet =
      screen.width > screen.height && screen.shortestSide >= 600;
  if (mobile && !landscapeTablet) return 0;
  // A bounded 3% bleed on each edge covers the still image's exposed border
  // on larger layouts. This changes one texture's bounds, without extra blur
  // or video decoding, and keeps phones' existing crop exactly as it is.
  return math.min(12.0, extent * 0.03);
}

/// Returns `true` when the fullscreen Canvas layout should already be mounted
/// on the opening frame: either the clip URL is resolved (still downloading) or
/// the remote Canvas / video-preview lookup is actively in flight. Keeping the
/// Canvas shell mounted during the network lookup prevents flashing the legacy
/// square-artwork layout for ~400-800 ms and then ghosting it over the Canvas
/// layout for another 850 ms.
@visibleForTesting
bool playerShouldHoldCanvasLayoutWhilePending({
  required bool hasResolvedVideoUrl,
  required bool canvasLookupLoading,
}) {
  return hasResolvedVideoUrl || canvasLookupLoading;
}

/// Duration for `player-canvas-mode-switcher` between standard and fullscreen
/// Canvas layouts.
///
/// Matches the backdrop stage's own morph budgets (`_blurMorphDuration` 380 ms,
/// `_directionalSlideDuration` 300 ms) so switching modes between a live session
/// settles as fast as the engine can commit a slot.
///
/// Suppresses the 380 ms crossfade when opening from a collapsed off-screen
/// player (`!wasVisualActive`), starting from idle (`!hadTrack`), or before any
/// real Canvas video has played (`!hadActiveCanvasVideo`), preventing the old
/// square-artwork controls from double-exposing on top of the Canvas controls.
@visibleForTesting
Duration playerCanvasModeSwitchDuration({
  required bool disableAnimations,
  required bool wasVisualActive,
  required bool hadTrack,
  required bool hadActiveCanvasVideo,
  required bool isEnteringCanvas,
}) {
  if (disableAnimations ||
      !wasVisualActive ||
      !hadTrack ||
      !hadActiveCanvasVideo) {
    return Duration.zero;
  }
  return isEnteringCanvas
      ? const Duration(milliseconds: 380)
      : const Duration(milliseconds: 300);
}

/// Returns true when the collapsed full-screen player should keep its live
/// visual session (decoded video decoder / HD cover) warm across a mini <->
/// full-screen toggle instead of tearing down and re-creating native ExoPlayer
/// + SurfaceProducer on every switch.
///
/// Only retains the session while the app is foregrounded, playback is active,
/// and both the track identity and visual engine kind are unchanged; real
/// backgrounding, track changes, or mode changes still tear down cleanly.
@visibleForTesting
bool shouldRetainCollapsedPlayerVisualSession({
  required bool visualActive,
  required bool appResumed,
  required PlayerStatus status,
  required String? retainedTrackKey,
  required String currentTrackKey,
  required PlayerVisualEngineKind? retainedEngineKind,
  required PlayerVisualEngineKind currentEngineKind,
}) {
  if (visualActive || !appResumed) return false;
  if (status == PlayerStatus.idle || status == PlayerStatus.failed) {
    return false;
  }
  return retainedTrackKey != null &&
      retainedTrackKey == currentTrackKey &&
      retainedEngineKind == currentEngineKind;
}

const _playerOverlayRouteName = '/inutix-player-overlay';

/// Pushes a full-screen [PlayerPanel] route on top of the current navigation
/// stack so pushed detail screens (artist profiles, albums, mixes, playlists,
/// browse categories) remain alive underneath and pressing Back returns the
/// user to the exact page and scroll position they left.
Future<void> openPlayerOverlayRoute(
  BuildContext context, {
  VoidCallback? onOpenSearch,
}) {
  final navigator = Navigator.of(context);
  var alreadyTopOverlay = false;
  navigator.popUntil((route) {
    alreadyTopOverlay = route.settings.name == _playerOverlayRouteName;
    return true;
  });
  if (alreadyTopOverlay) {
    return Future<void>.value();
  }
  return navigator.push<void>(
    PageRouteBuilder<void>(
      settings: const RouteSettings(name: _playerOverlayRouteName),
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (routeContext, animation, secondaryAnimation) =>
          _PlayerOverlayScreen(onOpenSearch: onOpenSearch),
      transitionsBuilder: (routeContext, animation, secondaryAnimation, child) {
        final disableAnimations = MediaQuery.disableAnimationsOf(routeContext);
        if (disableAnimations) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.08),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
    ),
  );
}

class _PlayerOverlayScreen extends ConsumerWidget {
  const _PlayerOverlayScreen({this.onOpenSearch});

  final VoidCallback? onOpenSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(
      settingsControllerProvider.select(
        (state) => (
          playerStyle: state.value?.playerStyle ?? defaultPlayerStyle,
          playerArtworkStyle:
              state.value?.playerArtworkStyle ?? defaultPlayerArtworkStyle,
          animatedArtworkEnabled:
              state.value?.animatedArtworkEnabled ??
              defaultAnimatedArtworkEnabled,
          spotifyCanvasEnabled: state.value?.spotifyCanvasEnabled ?? false,
          appleAnimatedArtworkEnabled:
              state.value?.appleAnimatedArtworkEnabled ?? false,
        ),
      ),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (PlayerPanel.closeActiveInlineLyricsDrawer()) {
          return;
        }
        final navigator = Navigator.of(context);
        if (navigator.canPop()) {
          navigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: PlayerPanel(
          active: true,
          transitioning: false,
          style: settings.playerStyle,
          artworkStyle: settings.playerArtworkStyle,
          animatedArtworkEnabled: settings.animatedArtworkEnabled,
          spotifyCanvasEnabled: settings.spotifyCanvasEnabled,
          appleAnimatedArtworkEnabled: settings.appleAnimatedArtworkEnabled,
          onOpenSearch: onOpenSearch,
          onCollapse: () {
            if (PlayerPanel.closeActiveInlineLyricsDrawer()) {
              return;
            }
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop();
            }
          },
        ),
      ),
    );
  }
}

class PlayerPanel extends ConsumerStatefulWidget {
  const PlayerPanel({
    this.active = true,
    this.transitioning = false,
    this.onOpenSearch,
    this.onCollapse,
    this.drawBackground = true,
    this.trackTransitionsEnabled = true,
    this.style = defaultPlayerStyle,
    this.artworkStyle = defaultPlayerArtworkStyle,
    this.animatedArtworkEnabled = defaultAnimatedArtworkEnabled,
    this.spotifyCanvasEnabled = false,
    this.appleAnimatedArtworkEnabled = false,
    super.key,
  });

  /// Closes the inline full-screen lyrics drawer if it is currently open and
  /// returns `true`. Returns `false` when no inline lyrics drawer is open.
  static bool closeActiveInlineLyricsDrawer() =>
      _SpotifyFullscreenCanvasPlayerState.closeActiveInlineLyricsDrawer();

  final VoidCallback? onOpenSearch;
  final bool active;
  final bool transitioning;
  final VoidCallback? onCollapse;
  final bool drawBackground;
  final bool trackTransitionsEnabled;
  final PlayerStyle style;
  final PlayerArtworkStyle artworkStyle;
  final bool animatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final bool appleAnimatedArtworkEnabled;

  @override
  ConsumerState<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends ConsumerState<PlayerPanel>
    with WidgetsBindingObserver {
  final GlobalKey<_SpotifyFullscreenCanvasPlayerState> _lyricsPlayerKey =
      GlobalKey<_SpotifyFullscreenCanvasPlayerState>();

  void _handleCollapseRequest() {
    final canvasState = _lyricsPlayerKey.currentState;
    if (canvasState != null && canvasState.isLyricsOpen) {
      canvasState.closeLyricsDrawer();
      return;
    }
    widget.onCollapse?.call();
  }

  bool _showPlaybackQueue = false;
  bool _initialQueueVisibilitySet = false;
  bool _desktopQueueAutoOpen = false;
  bool _artistNavigationBusy = false;
  bool _albumNavigationBusy = false;
  bool _appResumed = true;
  int? _lastQueueIndex;
  int _trackTransitionDirection = 1;
  String? _lastPrefetchedNextVisualKey;
  Timer? _nextVisualLookaheadTimer;
  final Map<String, _AlbumNavigationTarget> _albumNavigationTargets = {};
  final Set<String> _albumNavigationMisses = {};
  // Visual inputs from the last fully-active session, memoized so a mini <->
  // full switch keeps the engine key and warm ExoPlayer/cover intact instead
  // of tearing down and re-creating native decoders on every toggle.
  String? _liveVisualTrackKey;
  PlayerVisualEngineKind? _liveVisualEngineKind;
  String? _liveVisualCoverSource;
  String? _liveVisualCoverFallbackSource;
  Uri? _liveVisualVideoUrl;
  Uri? _liveVisualCanvasUrl;
  // Deterministic visual decision budget (900 ms normal / 450 ms slow net) +
  // per-track lock: prevents both 4-second stale covers on bad networks and
  // jarring late double-jumps (`cover -> animated -> canvas`).
  String? _visualDecisionTrackKey;
  PlayerVisualEngineKind? _visualDecisionEngine;
  bool _visualLockedToCover = false;
  Timer? _visualDecisionTimer;
  int _lastVisualForceReloadNonce = 0;
  String? _forcedVisualTrackKey;
  PlayerVisualEngineKind? _forcedVisualEngineKind;

  void _armVisualDecisionBudget({
    required String trackKey,
    required PlayerVisualEngineKind engineKind,
    required bool hasResolvedVideo,
    required bool lookupPending,
  }) {
    if (AppPlatform.isFlutterTest ||
        engineKind == PlayerVisualEngineKind.hdCover) {
      _visualDecisionTimer?.cancel();
      _visualDecisionTimer = null;
      _visualDecisionTrackKey = trackKey;
      _visualDecisionEngine = engineKind;
      _visualLockedToCover = false;
      return;
    }
    if (_visualDecisionTrackKey != trackKey ||
        _visualDecisionEngine != engineKind) {
      _visualDecisionTimer?.cancel();
      _visualDecisionTimer = null;
      _visualDecisionTrackKey = trackKey;
      _visualDecisionEngine = engineKind;
      _visualLockedToCover = false;
    }
    if (hasResolvedVideo) {
      _visualDecisionTimer?.cancel();
      _visualDecisionTimer = null;
      _visualLockedToCover = false;
      return;
    }
    if (!lookupPending || _visualLockedToCover) {
      _visualDecisionTimer?.cancel();
      _visualDecisionTimer = null;
      return;
    }
    if (_visualDecisionTimer != null) return;
    final budget = PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals
        ? const Duration(milliseconds: 900)
        : const Duration(milliseconds: 1800);
    _visualDecisionTimer = Timer(budget, () {
      _visualDecisionTimer = null;
      if (!mounted ||
          _visualDecisionTrackKey != trackKey ||
          _visualDecisionEngine != engineKind) {
        return;
      }
      setState(() {
        _visualLockedToCover = true;
      });
    });
  }

  void _clearRetainedVisualSession() {
    _liveVisualTrackKey = null;
    _liveVisualEngineKind = null;
    _liveVisualCoverSource = null;
    _liveVisualCoverFallbackSource = null;
    _liveVisualVideoUrl = null;
    _liveVisualCanvasUrl = null;
    _visualDecisionTimer?.cancel();
    _visualDecisionTimer = null;
    _visualDecisionTrackKey = null;
    _visualDecisionEngine = null;
    _visualLockedToCover = false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (!AppPlatform.isFlutterTest) {
      PlaybackNetworkPressure.instance.audioBufferLow.addListener(
        _onNetworkPressureChanged,
      );
      PlaybackNetworkPressure.instance.slowNetwork.addListener(
        _onNetworkPressureChanged,
      );
    }
  }

  void _onNetworkPressureChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed != _appResumed && mounted) {
      setState(() {
        _appResumed = resumed;
      });
    }
  }

  void _scheduleNextTrackVisualLookahead({
    required List<PlaybackQueueEntry> lookaheadEntries,
    required PlayerVisualEngineKind engineKind,
    required bool allowUncachedVideoLookup,
  }) {
    if (AppPlatform.isFlutterTest ||
        lookaheadEntries.isEmpty ||
        PlaybackNetworkPressure.instance.isMobileData) {
      return;
    }
    final key =
        '${lookaheadEntries.map((e) => e.id).join(',')}|${engineKind.name}';
    if (_lastPrefetchedNextVisualKey == key) return;
    _lastPrefetchedNextVisualKey = key;

    // Spotify-style audio-first lookahead: wait 2.5s after playback starts and
    // verify audio has healthy buffer headroom before pre-fetching visuals for
    // [N+1, N+2, N+3, N-1] so the current audio stream never competes for I/O.
    _nextVisualLookaheadTimer?.cancel();
    _nextVisualLookaheadTimer = Timer(
      const Duration(milliseconds: 2500),
      () {
        if (!mounted) return;
        final pressure = PlaybackNetworkPressure.instance;
        if (pressure.shouldDeferHeavyVisuals) {
          _lastPrefetchedNextVisualKey = null;
          return;
        }
        unawaited(
          _prefetchQueueWindowVisuals(
            entries: lookaheadEntries,
            engineKind: engineKind,
            allowUncachedVideoLookup: allowUncachedVideoLookup,
          ),
        );
      },
    );
  }

  Future<Uri?> _resolveWinningVisualUrlForEntry(
    PlaybackQueueEntry entry,
    PlayerVisualEngineKind engineKind,
  ) async {
    final mode = switch (engineKind) {
      PlayerVisualEngineKind.canvas => UnifiedVisualMode.canvas,
      PlayerVisualEngineKind.animatedCover => UnifiedVisualMode.animatedCover,
      PlayerVisualEngineKind.hdCover => UnifiedVisualMode.hdCover,
    };
    if (mode == UnifiedVisualMode.hdCover) return null;
    final decision = await ref
        .read(unifiedVisualResolverProvider)
        .resolve(
          title: entry.title,
          artist: entry.artist,
          album: entry.album ?? '',
          videoId: entry.id,
          mode: mode,
          preferVertical: true,
          enforceBudget: false,
        );
    return decision.videoUrl;
  }

  Future<void> _prefetchQueueWindowVisuals({
    required List<PlaybackQueueEntry> entries,
    required PlayerVisualEngineKind engineKind,
    required bool allowUncachedVideoLookup,
  }) async {
    if (entries.isEmpty) return;
    // Fully prepare N+1 first (cover + lyrics + video download/repair into
    // PlaybackVisualCache + Smart Cache sync index).
    await _prefetchNextTrackVisual(
      nextEntry: entries.first,
      engineKind: engineKind,
      allowUncachedVideoLookup: allowUncachedVideoLookup,
    );
    // Silently pre-resolve URL metadata & covers for N+2, N+3, and N-1 so
    // rapid skips or back-skips resolve synchronously on Frame 0.
    final appleResolver = ref.read(appleAnimatedArtworkResolverProvider);
    for (final extra in entries.skip(1)) {
      if (!mounted || PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
        return;
      }
      try {
        final rawThumb = extra.thumbnailUrl?.trim();
        String? targetCover =
            highResolutionGoogleArtworkSource(rawThumb) ?? rawThumb;
        if (rawThumb == null ||
            rawThumb.isEmpty ||
            youtubeVideoIdFromThumbnailSource(rawThumb) != null) {
          final upgraded = await appleResolver.resolveHighResCover(
            AppleAnimatedArtworkTrack(
              title: extra.title,
              artist: extra.artist,
              album: extra.album ?? '',
              duration: Duration.zero,
              preferVertical: false,
            ),
          );
          if (upgraded != null && upgraded.isNotEmpty) {
            targetCover = upgraded;
          }
        }
        if (mounted &&
            targetCover != null &&
            isNetworkImageSource(targetCover)) {
          final sized =
              sizedGoogleArtworkSource(targetCover, 1280) ?? targetCover;
          unawaited(
            precacheImage(
              ResizeImage(CachedArtworkImageProvider(sized), width: 1280),
              context,
            ).catchError((_) {}),
          );
        }
        if (allowUncachedVideoLookup && mounted) {
          final extraVideoUrl = await _resolveWinningVisualUrlForEntry(
            extra,
            engineKind,
          );
          // Spotify-style Wi-Fi-only lookahead harvest: silently download and
          // cache the exact next shuffled tracks (N+2 .. N+6) into SmartCache
          // while on Wi-Fi so rapid skips animate straight into live Canvas
          // with 0 ms delay — while strictly protecting mobile data plans.
          if (extraVideoUrl != null && mounted) {
            final visualCache = ref.read(playbackVisualCacheProvider);
            final smartCache = visualCache.smartCache;
            if (smartCache != null &&
                smartCache.config.enabled &&
                smartCache.isUnmeteredWifiNow &&
                !PlaybackNetworkPressure.instance.isAudioLoading &&
                !PlaybackNetworkPressure.instance.isSlowNetwork) {
              final extraIdentity = playbackVisualIdentity(
                trackId: extra.id,
                sourceUrl: null,
                title: extra.title,
                artist: extra.artist,
                thumbnailUrl: extra.thumbnailUrl?.trim(),
              );
              final extraCanonicalTitle = normalVisualText(
                withoutFeaturedTitle(cleanVisualTrackTitle(extra.title)),
              );
              final extraCanonicalArtist = normalVisualText(
                primaryVisualArtist(extra.artist),
              );
              final extraCanonicalKey =
                  extraCanonicalTitle.isNotEmpty &&
                      extraCanonicalArtist.isNotEmpty
                  ? '$extraCanonicalTitle|$extraCanonicalArtist'
                  : null;
              await visualCache.harvestVideoToSmartCache(
                trackKey: extraIdentity,
                canonicalTrackKey: extraCanonicalKey,
                videoUrl: extraVideoUrl,
              );
            }
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _prefetchNextTrackVisual({
    required PlaybackQueueEntry nextEntry,
    required PlayerVisualEngineKind engineKind,
    required bool allowUncachedVideoLookup,
  }) async {
    try {
      final rawThumb = nextEntry.thumbnailUrl?.trim();
      final resolver = ref.read(appleAnimatedArtworkResolverProvider);
      String? targetCover =
          highResolutionGoogleArtworkSource(rawThumb) ?? rawThumb;

      if (rawThumb == null ||
          rawThumb.isEmpty ||
          youtubeVideoIdFromThumbnailSource(rawThumb) != null) {
        final upgraded = await resolver.resolveHighResCover(
          AppleAnimatedArtworkTrack(
            title: nextEntry.title,
            artist: nextEntry.artist,
            album: nextEntry.album ?? '',
            duration: Duration.zero,
            preferVertical: false,
          ),
        );
        if (upgraded != null && upgraded.isNotEmpty) {
          targetCover = upgraded;
        }
      }

      if (mounted &&
          targetCover != null &&
          isNetworkImageSource(targetCover)) {
        final sized =
            sizedGoogleArtworkSource(targetCover, 1280) ?? targetCover;
        await precacheImage(
          ResizeImage(CachedArtworkImageProvider(sized), width: 1280),
          context,
        );
      }

      if (!mounted) return;
      final nextIdentity = playbackVisualIdentity(
        trackId: nextEntry.id,
        sourceUrl: null,
        title: nextEntry.title,
        artist: nextEntry.artist,
        thumbnailUrl: rawThumb,
      );

      // Pre-warm N+1 lyrics (lightweight text metadata) so lyrics open with
      // zero wait on track skip without spending significant cellular data.
      final nextTitle = nextEntry.title.trim();
      if (nextTitle.isNotEmpty) {
        final nextLookup = LyricsLookup(
          title: nextTitle,
          artist: nextEntry.artist.trim(),
          album: nextEntry.album?.trim(),
          sourceId: nextEntry.id,
        );
        if (nextLookup.isValid) {
          unawaited(
            ref
                .read(lyricsServiceProvider)
                .findLyrics(nextLookup)
                .catchError((_) => null),
          );
        }
      }

      final nextVideoUrl = allowUncachedVideoLookup
          ? await _resolveWinningVisualUrlForEntry(nextEntry, engineKind)
          : null;
      if (!mounted) return;
      // Download & repair (tfdt=0s) the next track's official Canvas / Apple
      // animated cover MP4 + HD cover into the dedicated N+1 prewarm slot.
      // Smart Cache enforces Wi-Fi / mobile-data limits before any video fetch.
      final nextCanonicalTitle = normalVisualText(
        withoutFeaturedTitle(cleanVisualTrackTitle(nextEntry.title)),
      );
      final nextCanonicalArtist = normalVisualText(
        primaryVisualArtist(nextEntry.artist),
      );
      final nextCanonicalKey =
          nextCanonicalTitle.isNotEmpty && nextCanonicalArtist.isNotEmpty
          ? '$nextCanonicalTitle|$nextCanonicalArtist'
          : null;
      ref
          .read(playbackVisualCacheProvider)
          .prewarmNext(
            trackKey: nextIdentity,
            canonicalTrackKey: nextCanonicalKey,
            coverSource: targetCover,
            videoUrl: allowUncachedVideoLookup ? nextVideoUrl : null,
          );
    } catch (_) {
      // Lookahead pre-warming is strictly best-effort and must never disturb
      // active playback.
    }
  }

  @override
  void dispose() {
    _nextVisualLookaheadTimer?.cancel();
    _nextVisualLookaheadTimer = null;
    _visualDecisionTimer?.cancel();
    _visualDecisionTimer = null;
    if (!AppPlatform.isFlutterTest) {
      PlaybackNetworkPressure.instance.audioBufferLow.removeListener(
        _onNetworkPressureChanged,
      );
      PlaybackNetworkPressure.instance.slowNetwork.removeListener(
        _onNetworkPressureChanged,
      );
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktopQueueAutoOpen =
        AppPlatform.isDesktop &&
        !AppPlatform.isMobileTargetPlatform(Theme.of(context).platform) &&
        (!widget.spotifyCanvasEnabled || AppPlatform.isFlutterTest);
    if (!_initialQueueVisibilitySet) {
      _initialQueueVisibilitySet = true;
      _showPlaybackQueue = widget.active && _desktopQueueAutoOpen;
    }
  }

  @override
  void didUpdateWidget(covariant PlayerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The full player is retained behind the browsing tabs. Open the queue
    // once per visit, not on playback updates or dependency changes, so the
    // user can still close it for the remainder of the current visit.
    if (!oldWidget.active && widget.active && _desktopQueueAutoOpen) {
      _showPlaybackQueue = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final visualCache = ref.watch(playbackVisualCacheProvider);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final visualActive = widget.active && tickerEnabled;
    final presentation = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot =
            player.value ?? const PlayerSnapshot(status: PlayerStatus.idle);
        final rawError = player.error ?? snapshot.errorMessage;
        return (
          status: snapshot.status,
          title: snapshot.title,
          artist: snapshot.artist,
          album: snapshot.album,
          trackId: snapshot.trackId,
          sourceUrl: snapshot.sourceUrl,
          thumbnailUrl: snapshot.thumbnailUrl,
          duration: snapshot.duration,
          volume: snapshot.volume,
          errorMessage: snapshot.errorMessage,
          isRemote: snapshot.isRemote,
          isExternal: snapshot.isExternal,
          shuffleEnabled: snapshot.shuffleEnabled,
          shuffleMode: snapshot.effectiveShuffleMode,
          repeatMode: snapshot.repeatMode,
          hasError:
              player.hasError ||
              snapshot.status == PlayerStatus.failed ||
              snapshot.errorMessage?.trim().isNotEmpty == true,
          errorText: rawError,
        );
      }),
    );
    final strings = ref.watch(appStringsProvider);
    final safeErrorText = presentation.errorText == null
        ? null
        : userFacingAudioStreamError(
            presentation.errorText!,
            spanish: strings.language != 'en',
          );
    final playerFont = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.playerFont ?? defaultPlayerFont,
      ),
    );
    final savedTrack = ref.watch(playbackLocalTrackProvider);
    final savedTrackId = savedTrack?.id;
    final currentTrackId = presentation.trackId;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) =>
            (currentTrackId != null && ids.contains(currentTrackId)) ||
            (savedTrackId != null && ids.contains(savedTrackId)),
      ),
    );
    final snapshot = PlayerSnapshot(
      status: presentation.status,
      title: presentation.title,
      artist: presentation.artist,
      album: presentation.album,
      trackId: presentation.trackId,
      sourceUrl: presentation.sourceUrl,
      thumbnailUrl: presentation.thumbnailUrl,
      duration: presentation.duration,
      volume: presentation.volume,
      errorMessage: presentation.errorMessage,
      isRemote: presentation.isRemote,
      isExternal: presentation.isExternal,
      shuffleEnabled: presentation.shuffleEnabled,
      shuffleMode: presentation.shuffleMode,
      repeatMode: presentation.repeatMode,
    );
    final artwork = ref.watch(playbackArtworkProvider);
    final rawArtworkSource = artwork.source;
    final artworkFallbackSource = artwork.fallback;
    final needsHighResCoverUpgrade =
        !AppPlatform.isFlutterTest &&
        visualActive &&
        snapshot.status != PlayerStatus.idle &&
        snapshot.status != PlayerStatus.failed &&
        (rawArtworkSource == null ||
            rawArtworkSource.trim().isEmpty ||
            youtubeVideoIdFromThumbnailSource(rawArtworkSource) != null);
    final appleResolver = ref.read(appleAnimatedArtworkResolverProvider);
    final highResCoverQuery = (
      title: snapshot.title ?? '',
      artist: snapshot.artist ?? '',
    );
    final highResCoverPeek = needsHighResCoverUpgrade
        ? appleResolver.peekCachedHighResCover(
            AppleAnimatedArtworkTrack(
              title: highResCoverQuery.title,
              artist: highResCoverQuery.artist,
              album: '',
              duration: Duration.zero,
              preferVertical: false,
            ),
          )
        : (known: true, url: null);
    final appleHighResCoverAsync =
        needsHighResCoverUpgrade && !highResCoverPeek.known
        ? ref.watch(appleHighResCoverUrlProvider(highResCoverQuery))
        : null;
    final appleHighResCoverUrl =
        highResCoverPeek.known
        ? highResCoverPeek.url
        : appleHighResCoverAsync?.value;
    final upgradedRawArtwork =
        highResolutionGoogleArtworkSource(rawArtworkSource) ?? rawArtworkSource;
    final artworkSource = appleHighResCoverUrl ?? upgradedRawArtwork;
    final effectiveArtworkFallback = appleHighResCoverUrl != null
        ? (upgradedRawArtwork ?? artworkFallbackSource)
        : artworkFallbackSource;
    final canvasTrack = SpotifyCanvasTrack(
      snapshot.title ?? '',
      snapshot.artist ?? '',
      snapshot.duration ?? Duration.zero,
    );
    final remoteArtworkAllowed =
        visualActive &&
        snapshot.status != PlayerStatus.idle &&
        snapshot.status != PlayerStatus.failed &&
        AppPlatform.supportsRemoteArtworkVideo;
    // Audio-first: while audio is still resolving/loading on production, or on
    // mobile data/slow links unless the user explicitly tapped "Cargar" for
    // this track, keep all synchronous disk/RAM cache hits instant on Frame 0
    // (0 bytes of data) and skip uncached remote Canvas/video network lookups
    // so 100% of cellular bandwidth stays dedicated to audio playback.
    final userForcedVisualHere =
        _forcedVisualTrackKey != null &&
        _forcedVisualTrackKey ==
            playbackVisualIdentity(
              trackId: snapshot.trackId,
              sourceUrl: snapshot.sourceUrl,
              title: snapshot.title,
              artist: snapshot.artist,
              thumbnailUrl: rawArtworkSource,
            );
    final deferUncachedVideoOnNetwork =
        !AppPlatform.isFlutterTest &&
        !userForcedVisualHere &&
        PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
    final allowUncachedVisualNetworkLookup =
        AppPlatform.isFlutterTest ||
        (snapshot.status != PlayerStatus.loading &&
            !deferUncachedVideoOnNetwork);
    // Priority 1a (Canvas mode): Official Spotify Canvas (synchronous peek in
    // production so local trackCanvas hits OR unconfigured Vault misses resolve
    // on Frame 0 with zero 400ms wait).
    final spotifyCanvasPeek =
        !AppPlatform.isFlutterTest &&
            widget.spotifyCanvasEnabled &&
            remoteArtworkAllowed
        ? ref.read(spotifyCanvasResolverProvider).peekCached(canvasTrack)
        : (known: false, uri: null);
    final spotifyCanvasAsync =
        widget.spotifyCanvasEnabled &&
            remoteArtworkAllowed &&
            !spotifyCanvasPeek.known &&
            allowUncachedVisualNetworkLookup
        ? ref.watch(spotifyCanvasUrlProvider(canvasTrack))
        : null;
    final spotifyCanvasUrl =
        spotifyCanvasPeek.known
        ? spotifyCanvasPeek.uri
        : spotifyCanvasAsync?.value;
    final spotifyCanvasPending =
        !spotifyCanvasPeek.known && (spotifyCanvasAsync?.isLoading ?? false);
    final viewportSize = MediaQuery.sizeOf(context);
    final appleArtworkQuery = (
      title: snapshot.title ?? '',
      artist: snapshot.artist ?? '',
      album: snapshot.album ?? '',
      preferVertical:
          viewportSize.height >= viewportSize.width ||
          (widget.artworkStyle == PlayerArtworkStyle.expanded &&
              widget.style != PlayerStyle.classicVinyl),
    );
    final appleArtworkTrack = AppleAnimatedArtworkTrack(
      title: appleArtworkQuery.title,
      artist: appleArtworkQuery.artist,
      album: appleArtworkQuery.album,
      duration: Duration.zero,
      preferVertical: appleArtworkQuery.preferVertical,
    );
    // Priority 1b (Canvas mode): Official Music Video Preview Canvas. Only runs
    // after Priority 1a returned null (instant on Frame 0 via sync peek!).
    final needsVideoPreviewCanvas =
        widget.spotifyCanvasEnabled &&
        !widget.appleAnimatedArtworkEnabled &&
        remoteArtworkAllowed &&
        spotifyCanvasUrl == null &&
        !spotifyCanvasPending;
    final videoPreviewPeek =
        !AppPlatform.isFlutterTest && needsVideoPreviewCanvas
        ? ref
              .read(videoPreviewResolverProvider)
              .peekCachedForTrack(
                title: snapshot.title ?? '',
                artist: snapshot.artist ?? '',
              )
        : (known: false, clip: null);
    final extractedVideoId =
        InnerTubeVideoId.extract(snapshot.trackId ?? '')?.value ??
        InnerTubeVideoId.extract(snapshot.sourceUrl ?? '')?.value ??
        snapshot.trackId;
    final fallbackVideoPreviewAsync =
        needsVideoPreviewCanvas &&
            !videoPreviewPeek.known &&
            allowUncachedVisualNetworkLookup
        ? ref.watch(
            trackVideoPreviewProvider((
              title: snapshot.title ?? '',
              artist: snapshot.artist ?? '',
              videoId: extractedVideoId,
            )),
          )
        : null;
    final fallbackVideoPreviewUrl =
        videoPreviewPeek.known
        ? videoPreviewPeek.clip?.videoUrl
        : fallbackVideoPreviewAsync?.value?.videoUrl;
    final videoPreviewPending =
        needsVideoPreviewCanvas &&
        !videoPreviewPeek.known &&
        (fallbackVideoPreviewAsync?.isLoading ?? false);

    // Priority 2: Official Apple Animated Artwork.
    // - In explicit Animated Cover mode (`appleAnimatedArtworkEnabled`): primary.
    // - In Canvas mode (`spotifyCanvasEnabled`, production only):
    //   1) If Canvas is not cached yet, immediately peek already-cached official
    //      Apple Animated Artwork on Frame 0 so playback starts alive in 0 ms.
    //   2) Remote Apple lookup still only runs after Priority 1a (Spotify Canvas)
    //      and Priority 1b (Video Preview) are confirmed null.
    final canvasHasCachedVideo =
        spotifyCanvasUrl != null || fallbackVideoPreviewUrl != null;
    final canvasConfirmedMissing =
        !AppPlatform.isFlutterTest &&
        widget.spotifyCanvasEnabled &&
        !widget.appleAnimatedArtworkEnabled &&
        remoteArtworkAllowed &&
        !canvasHasCachedVideo &&
        !spotifyCanvasPending &&
        !videoPreviewPending;
    final wantsAppleAnimatedPeek =
        !AppPlatform.isFlutterTest &&
        remoteArtworkAllowed &&
        ((widget.appleAnimatedArtworkEnabled && !widget.spotifyCanvasEnabled) ||
            (widget.spotifyCanvasEnabled && !canvasHasCachedVideo));
    final wantsAppleAnimatedArtwork =
        remoteArtworkAllowed &&
        ((widget.appleAnimatedArtworkEnabled && !widget.spotifyCanvasEnabled) ||
            canvasConfirmedMissing);
    final appleArtworkPeek = wantsAppleAnimatedPeek
        ? appleResolver.peekCached(appleArtworkTrack)
        : (known: false, url: null);
    final appleArtworkHasDirectHit =
        appleArtworkPeek.known && appleArtworkPeek.url != null;
    final appleArtworkAsync =
        wantsAppleAnimatedArtwork &&
            !appleArtworkHasDirectHit &&
            allowUncachedVisualNetworkLookup
        ? ref.watch(appleAnimatedArtworkUrlProvider(appleArtworkQuery))
        : null;
    final appleArtworkUrl =
        appleArtworkHasDirectHit
        ? appleArtworkPeek.url
        : appleArtworkAsync?.value;
    final appleArtworkPending =
        wantsAppleAnimatedArtwork &&
        !appleArtworkHasDirectHit &&
        (appleArtworkAsync?.isLoading ?? false);

    final resolvedCanvasUrl =
        widget.appleAnimatedArtworkEnabled &&
            !widget.spotifyCanvasEnabled &&
            remoteArtworkAllowed
        ? appleArtworkUrl
        : (spotifyCanvasUrl ?? fallbackVideoPreviewUrl ?? appleArtworkUrl);
    final primaryCanvasPending =
        resolvedCanvasUrl == null &&
        (spotifyCanvasPending || videoPreviewPending || appleArtworkPending);
    // Official Apple Music animated covers & Spotify Canvas are short seamless
    // loops starting at 0:00. Full YouTube official music videos (googlevideo)
    // often begin with 10-20s black/label intros, so jump straight into action
    // when the video duration is long enough.
    final isFullYouTubeVideoCanvas =
        resolvedCanvasUrl?.host.toLowerCase().contains('googlevideo.com') ??
        false;
    final videoStartOffset = isFullYouTubeVideoCanvas
        ? const Duration(seconds: 18)
        : Duration.zero;
    final videoDurationHint = snapshot.duration ?? Duration.zero;
    final visualIdentity = playbackVisualIdentity(
      trackId: snapshot.trackId,
      sourceUrl: snapshot.sourceUrl,
      title: snapshot.title,
      artist: snapshot.artist,
      thumbnailUrl: rawArtworkSource,
    );
    final canonicalTitle = normalVisualText(
      withoutFeaturedTitle(cleanVisualTrackTitle(snapshot.title ?? '')),
    );
    final canonicalArtist = normalVisualText(
      primaryVisualArtist(snapshot.artist ?? ''),
    );
    final canonicalTrackKey =
        canonicalTitle.isNotEmpty && canonicalArtist.isNotEmpty
        ? '$canonicalTitle|$canonicalArtist'
        : null;
    final visualTransitionStyle = ref.watch(
      settingsControllerProvider.select(
        (settings) =>
            settings.value?.playerVisualTransitionStyle ??
            PlayerVisualTransitionStyle.blurMorph,
      ),
    );
    final queueCurrentIndex = ref.watch(
      playbackQueueProvider.select((q) => q.currentIndex),
    );
    if (queueCurrentIndex >= 0) {
      final prevIdx = _lastQueueIndex;
      if (prevIdx != null && prevIdx != queueCurrentIndex) {
        _trackTransitionDirection = queueCurrentIndex > prevIdx ? 1 : -1;
      }
      _lastQueueIndex = queueCurrentIndex;
    }
    final visualEngineKind = widget.spotifyCanvasEnabled
        ? PlayerVisualEngineKind.canvas
        : widget.appleAnimatedArtworkEnabled
        ? PlayerVisualEngineKind.animatedCover
        : PlayerVisualEngineKind.hdCover;
    final sameRetainedSession =
        !AppPlatform.isFlutterTest &&
        _appResumed &&
        snapshot.status != PlayerStatus.idle &&
        snapshot.status != PlayerStatus.failed &&
        _liveVisualTrackKey == visualIdentity &&
        _liveVisualEngineKind == visualEngineKind;
    final keepWarmWhileCollapsed =
        !AppPlatform.isFlutterTest &&
        shouldRetainCollapsedPlayerVisualSession(
          visualActive: visualActive,
          appResumed: _appResumed,
          status: snapshot.status,
          retainedTrackKey: _liveVisualTrackKey,
          currentTrackKey: visualIdentity,
          retainedEngineKind: _liveVisualEngineKind,
          currentEngineKind: visualEngineKind,
        );
    final vaultClient = ref.read(inutixMediaVaultClientProvider);
    final vaultPeek =
        !AppPlatform.isFlutterTest &&
            remoteArtworkAllowed
        ? vaultClient.peekCached(
            title: snapshot.title ?? '',
            artist: snapshot.artist ?? '',
            album: snapshot.album ?? '',
          )
        : (known: false, entry: null);
    final vaultVideoUrl = vaultPeek.entry?.videoUrlForMode(
      canvasMode: visualEngineKind == PlayerVisualEngineKind.canvas,
      animatedMode: visualEngineKind == PlayerVisualEngineKind.animatedCover,
    );
    final vaultCoverUrl = vaultPeek.entry?.bestCoverUrl?.toString();
    // Collaborative Media Vault contribution:
    // First check Vault; ONLY when Vault confirmed a miss for `canvas`,
    // `animated`, or `cover1200` and this client successfully resolved an
    // official source, send ~300 bytes fire-and-forget to POST /v1/media/contribute
    // (deduplicated per session inside `InutixMediaVaultClient`).
    if (!AppPlatform.isFlutterTest &&
        visualActive &&
        snapshot.status == PlayerStatus.playing &&
        (!PlaybackNetworkPressure.instance.isMobileData ||
            snapshot.position >= const Duration(seconds: 4)) &&
        (snapshot.title ?? '').trim().isNotEmpty &&
        (snapshot.artist ?? '').trim().isNotEmpty) {
      final trackTitle = snapshot.title!.trim();
      final trackArtist = snapshot.artist!.trim();
      final trackAlbum = (snapshot.album ?? '').trim();
      if (!vaultPeek.known) {
        unawaited(
          vaultClient
              .resolveVisual(
                title: trackTitle,
                artist: trackArtist,
                album: trackAlbum,
                videoId: extractedVideoId ?? '',
              )
              .catchError((_) => null),
        );
      } else {
        final previewClip = videoPreviewPeek.known
            ? videoPreviewPeek.clip
            : fallbackVideoPreviewAsync?.value;
        final previewMatchesTrack =
            previewClip != null &&
            (previewClip.youtubeVideoId != null ||
                (sameVisualTitle(trackTitle, previewClip.title) &&
                    sameVisualArtist(trackArtist, previewClip.artist)));
        if (vaultPeek.entry?.canvas == null && previewMatchesTrack) {
          unawaited(
            vaultClient.contributeVisual(
              title: trackTitle,
              artist: trackArtist,
              album: trackAlbum,
              kind: MediaVaultContributeKind.canvas,
              youtubeVideoId: previewClip.youtubeVideoId,
              sourceUrl: previewClip.youtubeVideoId == null
                  ? previewClip.videoUrl
                  : null,
            ),
          );
        }
        if (vaultPeek.entry?.animated == null && appleArtworkUrl != null) {
          unawaited(
            vaultClient.contributeVisual(
              title: trackTitle,
              artist: trackArtist,
              album: trackAlbum,
              kind: MediaVaultContributeKind.animated,
              sourceUrl: appleArtworkUrl,
            ),
          );
        }
        if (vaultPeek.entry?.cover1200 == null &&
            artworkSource != null &&
            artworkSource.trim().isNotEmpty) {
          unawaited(
            vaultClient.contributeVisual(
              title: trackTitle,
              artist: trackArtist,
              album: trackAlbum,
              kind: MediaVaultContributeKind.cover,
              coverUrl: artworkSource,
            ),
          );
        }
      }
    }
    final forceReloadNonce = ref.watch(playerVisualForceReloadNonceProvider);
    if (forceReloadNonce != _lastVisualForceReloadNonce) {
      _lastVisualForceReloadNonce = forceReloadNonce;
      _forcedVisualTrackKey = visualIdentity;
      _forcedVisualEngineKind = visualEngineKind;
      _visualDecisionTimer?.cancel();
      _visualDecisionTimer = null;
      _visualLockedToCover = false;
      visualCache.clearVideoFailure(visualIdentity);
    } else if (_forcedVisualTrackKey != null &&
        (_forcedVisualTrackKey != visualIdentity ||
            _forcedVisualEngineKind != visualEngineKind)) {
      _forcedVisualTrackKey = null;
      _forcedVisualEngineKind = null;
    }
    final rawEffectiveVideoSourceUrl =
        visualEngineKind == PlayerVisualEngineKind.hdCover
        ? null
        : (vaultVideoUrl ?? resolvedCanvasUrl);
    final appleCoverStillResolving =
        !highResCoverPeek.known && (appleHighResCoverAsync?.isLoading ?? false);
    final rawVideoLookupPending =
        vaultVideoUrl == null && primaryCanvasPending;
    if (visualActive) {
      _armVisualDecisionBudget(
        trackKey: visualIdentity,
        engineKind: visualEngineKind,
        hasResolvedVideo: rawEffectiveVideoSourceUrl != null,
        lookupPending: rawVideoLookupPending,
      );
    }
    // Temporary budget expiration lets the crisp HD cover appear promptly
    // instead of holding the previous song's backdrop, while NEVER discarding
    // a real Canvas or Apple Animated Cover video once its URL resolves.
    final lockedToCover =
        !AppPlatform.isFlutterTest &&
        rawEffectiveVideoSourceUrl == null &&
        _visualLockedToCover &&
        _visualDecisionTrackKey == visualIdentity &&
        _visualDecisionEngine == visualEngineKind;
    final videoLookupPending = lockedToCover ? false : rawVideoLookupPending;
    final effectiveVideoSourceUrl =
        visualActive
        ? (rawEffectiveVideoSourceUrl ??
              (!lockedToCover && sameRetainedSession && videoLookupPending
                  ? _liveVisualVideoUrl
                  : null))
        : (keepWarmWhileCollapsed ? _liveVisualVideoUrl : null);
    final preferredArtworkSource = vaultCoverUrl ?? artworkSource;
    final preferredArtworkFallback = vaultCoverUrl != null
        ? (artworkSource ?? effectiveArtworkFallback)
        : effectiveArtworkFallback;
    final effectiveArtworkSource =
        visualActive
        ? (appleCoverStillResolving &&
                  vaultCoverUrl == null &&
                  sameRetainedSession &&
                  _liveVisualCoverSource != null
              ? _liveVisualCoverSource
              : preferredArtworkSource)
        : (keepWarmWhileCollapsed
              ? (_liveVisualCoverSource ?? preferredArtworkSource)
              : preferredArtworkSource);
    final resolvedArtworkFallback =
        keepWarmWhileCollapsed
        ? (_liveVisualCoverFallbackSource ?? preferredArtworkFallback)
        : preferredArtworkFallback;
    if (visualActive) {
      if (_liveVisualTrackKey != visualIdentity ||
          _liveVisualEngineKind != visualEngineKind) {
        _clearRetainedVisualSession();
        _liveVisualTrackKey = visualIdentity;
        _liveVisualEngineKind = visualEngineKind;
      }
      if (!appleCoverStillResolving || _liveVisualCoverSource == null) {
        _liveVisualCoverSource = effectiveArtworkSource;
        _liveVisualCoverFallbackSource = resolvedArtworkFallback;
      }
      if (effectiveVideoSourceUrl != null || !videoLookupPending) {
        _liveVisualVideoUrl = effectiveVideoSourceUrl;
      }
      final audioStillLoading =
          !AppPlatform.isFlutterTest &&
          snapshot.status == PlayerStatus.loading;
      // Synchronous Frame-0 disk + RAM lookup: already-cached videos ALWAYS
      // start immediately (0 bytes of network, even while audio is buffering!).
      final alreadyCachedVideo = visualCache.cachedVideoFileSync(
        visualIdentity,
        effectiveVideoSourceUrl,
        canonicalTrackKey: canonicalTrackKey,
      );
      final deferHeavyVisuals =
          !AppPlatform.isFlutterTest &&
          !userForcedVisualHere &&
          PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
      final audioBufferLow =
          !AppPlatform.isFlutterTest &&
          PlaybackNetworkPressure.instance.isAudioBufferLow;
      // Audio-first: while a song is still buffering/loading, building its
      // initial 5s audio buffer, on mobile data, or on a detected slow link,
      // never start a multi-MB uncached video download that would starve audio.
      // Already-cached videos still play instantly (0 bytes).
      final videoUrlForCache =
          (alreadyCachedVideo != null ||
              (!audioStillLoading && !audioBufferLow && !deferHeavyVisuals))
          ? effectiveVideoSourceUrl
          : null;
      visualCache.activate(
        trackKey: visualIdentity,
        // Avoid downloading a throwaway 16:9 YouTube thumbnail while Apple's
        // canonical 1200x1200 square album cover is still resolving.
        coverSource: appleCoverStillResolving ? null : effectiveArtworkSource,
        coverFallbackSource: resolvedArtworkFallback,
        videoUrl: videoUrlForCache,
        canonicalTrackKey: canonicalTrackKey,
        preserveExistingCover: appleCoverStillResolving,
        preserveExistingVideo:
            videoLookupPending || audioStillLoading || audioBufferLow,
      );
    } else if (!keepWarmWhileCollapsed) {
      // Genuine inactivity (app backgrounded, track changed while collapsed,
      // visual mode switched in Settings, or idle/failed): release the live
      // visual session and cancel pending transfers so power/data savings hold.
      _nextVisualLookaheadTimer?.cancel();
      _clearRetainedVisualSession();
      visualCache.deactivate();
    }
    final cachedCanvasUrl =
        (visualActive || keepWarmWhileCollapsed)
        ? visualCache.cachedVideoFileSync(
            visualIdentity,
            effectiveVideoSourceUrl,
            canonicalTrackKey: canonicalTrackKey,
          )
        : null;
    // En producción, si el clip aún se descarga o excede la cuota de caché en
    // disco (p. ej. previews HD de 18 MB), transmitir directo por URL solo si
    // la política de ahorro de datos / Wi-Fi de Smart Cache permite descargar
    // video en la red actual. Lo que ya está en caché siempre reproduce offline
    // con 0 bytes. Para portadas animadas de Apple Music (fMP4 HLS con
    // tfdt=10s), esperar la copia local reparada (`tfdt=0s`) para arrancar a
    // 30 fps reales sin congelarse 10s.
    final deferHeavyVisualsNow =
        !AppPlatform.isFlutterTest &&
        !userForcedVisualHere &&
        PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
    final audioLoadingNow =
        !AppPlatform.isFlutterTest && snapshot.status == PlayerStatus.loading;
    final audioBufferLowNow =
        !AppPlatform.isFlutterTest &&
        PlaybackNetworkPressure.instance.isAudioBufferLow;
    final networkAllowsVideo =
        visualCache.smartCache?.allowsUncachedPlaybackVideoOnCurrentNetwork ??
        true;
    final allowsUncachedVideoStream =
        !deferHeavyVisualsNow &&
        !audioLoadingNow &&
        !audioBufferLowNow &&
        networkAllowsVideo;
    // Look-ahead prefetch runs only once the active audio stream has built a
    // safe buffer (>=5s headroom) and is not loading/mobile/slow.
    final prefetchAllowsUncachedVideo =
        !audioLoadingNow &&
        !audioBufferLowNow &&
        !deferHeavyVisualsNow &&
        networkAllowsVideo;
    if (visualActive &&
        snapshot.status == PlayerStatus.playing &&
        !audioBufferLowNow) {
      final q = ref.read(playbackQueueProvider);
      final lookaheadEntries = <PlaybackQueueEntry>[];
      final seenLookahead = <int>{};
      if (q.currentIndex >= 0) {
        seenLookahead.add(q.currentIndex);
        final nextIndices = q.upcomingIndices.isNotEmpty
            ? q.upcomingIndices
            : <int>[
                for (var offset = 1; offset <= 6; offset++)
                  if (q.currentIndex + offset < q.entries.length)
                    q.currentIndex + offset,
              ];
        for (final idx in nextIndices) {
          if (idx >= 0 && idx < q.entries.length && seenLookahead.add(idx)) {
            lookaheadEntries.add(q.entries[idx]);
            if (lookaheadEntries.length >= 6) break;
          }
        }
        final prevIdx = q.previousIndex >= 0
            ? q.previousIndex
            : (q.currentIndex - 1);
        if (prevIdx >= 0 &&
            prevIdx < q.entries.length &&
            seenLookahead.add(prevIdx)) {
          lookaheadEntries.add(q.entries[prevIdx]);
        }
      }
      _scheduleNextTrackVisualLookahead(
        lookaheadEntries: lookaheadEntries,
        engineKind: visualEngineKind,
        allowUncachedVideoLookup: prefetchAllowsUncachedVideo,
      );
    }
    final requiresLocalMp4Repair =
        effectiveVideoSourceUrl?.host == 'mvod.itunes.apple.com';
    final isDownloadingCanvas =
        visualActive &&
        visualCache.isDownloadingVideo(visualIdentity, effectiveVideoSourceUrl);
    final isForcedVisualForTrack =
        _forcedVisualTrackKey == visualIdentity &&
        _forcedVisualEngineKind == visualEngineKind;
    // Cache-first fluid track transitions:
    // - If the track's Canvas / Animated Cover is ALREADY downloaded in local
    //   cache (`cachedCanvasUrl != null`), hand it to the stage on Frame 0 so
    //   the track-change transition animates straight into the live video.
    // - Otherwise, transition immediately to the crisp HD cover on Frame 0
    //   (zero 1.35s freeze on the outgoing song, zero jarring mid-song jump!)
    //   while PlaybackVisualCache + SmartCache silently cache the video in the
    //   background so returning to this song (or advancing to prewarmed N+1)
    //   plays the Canvas effortlessly on Frame 0.
    // - Only when the user explicitly taps "Cargar" (`isForcedVisualForTrack`)
    //   do we stream/load an uncached remote video immediately on demand.
    final rawCanvasUrl =
        cachedCanvasUrl ??
        (!AppPlatform.isFlutterTest &&
                visualActive &&
                isForcedVisualForTrack &&
                allowsUncachedVideoStream &&
                !requiresLocalMp4Repair
            ? effectiveVideoSourceUrl
            : null);
    final canvasUrl =
        keepWarmWhileCollapsed
        ? (_liveVisualCanvasUrl ?? cachedCanvasUrl)
        : (rawCanvasUrl ??
              (sameRetainedSession &&
                      isForcedVisualForTrack &&
                      (videoLookupPending || isDownloadingCanvas)
                  ? _liveVisualCanvasUrl
                  : null));
    if (visualActive) {
      if (canvasUrl != null || (!videoLookupPending && !isDownloadingCanvas)) {
        _liveVisualCanvasUrl = canvasUrl;
      }
    }
    final waitingForAudioToStartCanvas =
        visualActive &&
        isForcedVisualForTrack &&
        (audioLoadingNow || audioBufferLowNow) &&
        !deferHeavyVisualsNow &&
        networkAllowsVideo &&
        cachedCanvasUrl == null &&
        (effectiveVideoSourceUrl != null || !allowUncachedVisualNetworkLookup);
    // Never freeze track-change transitions waiting for uncached remote URLs:
    // commit what is already loaded on Frame 0 (cached Canvas or crisp cover),
    // and only hold pending state when the user explicitly tapped "Cargar".
    final isResolvingCanvas = AppPlatform.isFlutterTest
        ? (!keepWarmWhileCollapsed &&
              visualEngineKind != PlayerVisualEngineKind.hdCover &&
              canvasUrl == null &&
              (videoLookupPending || isDownloadingCanvas))
        : (isForcedVisualForTrack &&
              !keepWarmWhileCollapsed &&
              visualEngineKind != PlayerVisualEngineKind.hdCover &&
              canvasUrl == null &&
              (videoLookupPending ||
                  isDownloadingCanvas ||
                  waitingForAudioToStartCanvas));
    final isResolvingArtwork = AppPlatform.isFlutterTest
        ? (!keepWarmWhileCollapsed && appleCoverStillResolving)
        : false;
    final hasTrack =
        snapshot.title != null ||
        snapshot.artist != null ||
        presentation.hasError;
    final canOpenArtist =
        !snapshot.isExternal && snapshot.artist?.trim().isNotEmpty == true;
    final onOpenArtist = canOpenArtist
        ? () => unawaited(_openArtist(snapshot, savedTrackId))
        : null;
    final albumTrack = snapshot.isExternal
        ? null
        : _shareTrackForSnapshot(
            snapshot,
            ref,
            strings,
            savedTrackId: savedTrackId,
          );
    final canResolveAlbum =
        albumTrack != null &&
        (_hasYouTubeMusicCatalogMetadata(albumTrack) ||
            (albumTrack.title.trim().isNotEmpty &&
                albumTrack.artist.trim().isNotEmpty));
    final albumTitle = canResolveAlbum
        ? _preferredAlbumTitle(albumTrack.album, snapshot.album)
        : null;
    final albumNavigationKey = !canResolveAlbum
        ? null
        : _albumNavigationKey(albumTrack, albumTitle);
    final onOpenAlbum = albumNavigationKey == null
        ? null
        : () => unawaited(
            _openAlbumForTrack(
              key: albumNavigationKey,
              track: albumTrack!,
              albumTitle: albumTitle,
            ),
          );

    final panel = LayoutBuilder(
      builder: (context, outer) {
        final mobile = AppPlatform.isMobileTargetPlatform(
          Theme.of(context).platform,
        );
        final showSideQueue = AppPlatform.isDesktop && _showPlaybackQueue;
        final disableAnimations = MediaQuery.disableAnimationsOf(context);
        final queueTransitionDuration = disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 320);
        void toggleQueue() {
          if (mobile) {
            unawaited(_openMobilePlaybackQueue(context));
            return;
          }
          setState(() {
            _showPlaybackQueue = !_showPlaybackQueue;
          });
        }

        final surroundingTheme = Theme.of(context);
        // Always use the isolated dark playback palette so the player surface
        // matches the PlaybackArtworkBackdrop and LyricsPage on every platform,
        // including desktop where `mobile` is false and Spotify Canvas may be
        // disabled.
        final playerTheme = alwaysDarkPlaybackTheme(
          surroundingTheme,
          fontFamily: playerFont.fontFamily,
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              key: const ValueKey('desktop-player-surface'),
              child: _PlayerSurroundingTheme(
                data: surroundingTheme,
                remoteArtworkKind: widget.spotifyCanvasEnabled
                    ? _RemoteArtworkKind.spotifyCanvas
                    : widget.appleAnimatedArtworkEnabled
                    ? _RemoteArtworkKind.appleAnimatedArtwork
                    : _RemoteArtworkKind.none,
                child: Theme(
                  key: const ValueKey('player-playback-theme'),
                  data: playerTheme,
                  child: Builder(
                    builder: (context) {
                      final Widget activePlayerLayout = KeyedSubtree(
                              key: const ValueKey('player-mode-canvas'),
                              child: _SpotifyFullscreenCanvasPlayer(
                                key: _lyricsPlayerKey,
                                snapshot: snapshot,
                                artworkSource: effectiveArtworkSource,
                                artworkFallbackSource: resolvedArtworkFallback,
                                visualIdentity: visualIdentity,
                                trackTransitionsEnabled:
                                    widget.trackTransitionsEnabled,
                                transitioning: widget.transitioning,
                                animatedArtworkEnabled:
                                    widget.animatedArtworkEnabled,
                                spotifyCanvasEnabled:
                                    widget.spotifyCanvasEnabled,
                                appleAnimatedArtworkEnabled:
                                    widget.appleAnimatedArtworkEnabled,
                                visualEngineKind: visualEngineKind,
                                visualTransitionStyle: visualTransitionStyle,
                                trackTransitionDirection:
                                    _trackTransitionDirection,
                                forceReloadNonce: forceReloadNonce,
                                canvasUrl: canvasUrl,
                                canvasCanonicalKey: canonicalVisualAssetUriKey(
                                  effectiveVideoSourceUrl,
                                ),
                                isResolvingCanvas: isResolvingCanvas,
                                isResolvingArtwork: isResolvingArtwork,
                                videoStartOffset: videoStartOffset,
                                videoDurationHint: videoDurationHint,
                                hasTrack: hasTrack,
                                isFavorite: isFavorite,
                                savedTrackId: savedTrackId,
                                hasError: presentation.hasError,
                                errorText: safeErrorText,
                                queueVisible: showSideQueue,
                                onToggleQueue: toggleQueue,
                                onCollapse: _handleCollapseRequest,
                                onOpenLyrics: () {
                                  if (_lyricsPlayerKey.currentState != null) {
                                    _lyricsPlayerKey.currentState!.openLyricsDrawer();
                                  } else {
                                    _openLyrics();
                                  }
                                },
                                onOpenSearch: widget.onOpenSearch,
                                onOpenArtist: onOpenArtist,
                                onOpenAlbum: onOpenAlbum,
                                strings: strings,
                              ),
                            );

                      return PlayerGesturesWrapper(
                        onNextTrack: () => ref.read(playerControllerProvider.notifier).playNext(),
                        onPreviousTrack: () => ref.read(playerControllerProvider.notifier).playPrevious(),
                        onMinimize: _handleCollapseRequest,
                        onOpenLyrics: () {
                          if (_lyricsPlayerKey.currentState != null) {
                            _lyricsPlayerKey.currentState!.openLyricsDrawer();
                          } else {
                            _openLyrics();
                          }
                        },
                        onLyricsDragUpdate: (deltaDy) {
                          _lyricsPlayerKey.currentState?.handleLyricsDragUpdate(deltaDy);
                        },
                        onLyricsDragEnd: (velocityDy) {
                          _lyricsPlayerKey.currentState?.handleLyricsDragEnd(velocityDy);
                        },
                        isLyricsOpen: () =>
                            _lyricsPlayerKey.currentState?.isLyricsOpen ?? false,
                        onSeekRelative: (delta) {
                          final current = snapshot.position;
                          final duration = snapshot.duration;
                          final target = current + delta;
                          final clamped = target < Duration.zero
                              ? Duration.zero
                              : (duration != null && target > duration ? duration : target);
                          ref.read(playerControllerProvider.notifier).seek(clamped);
                        },
                        child: activePlayerLayout,
                      );
                    },
                  ),
                ),
              ),
            ),
            AnimatedSwitcher(
              key: const ValueKey('desktop-playback-queue-switcher'),
              duration: queueTransitionDuration,
              reverseDuration: queueTransitionDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.centerRight,
                children: <Widget>[...previousChildren, ?currentChild],
              ),
              transitionBuilder: (child, animation) => ClipRect(
                child: FadeTransition(
                  opacity: animation,
                  child: SizeTransition(
                    axis: Axis.horizontal,
                    alignment: Alignment.centerRight,
                    sizeFactor: animation,
                    child: child,
                  ),
                ),
              ),
              child: showSideQueue
                  ? SizedBox(
                      key: const ValueKey('desktop-playback-queue-rail'),
                      width: outer.maxWidth >= 1180 ? 400 : 352,
                      child: Consumer(
                        builder: (context, ref, _) => _PlaybackQueuePanel(
                          queue: ref.watch(playbackQueueProvider),
                          strings: strings,
                          standaloneRail: true,
                          onClose: () {
                            setState(() => _showPlaybackQueue = false);
                          },
                        ),
                      ),
                    )
                  : const SizedBox.shrink(
                      key: ValueKey('desktop-playback-queue-hidden'),
                    ),
            ),
          ],
        );
      },
    );
    return PlaybackArtworkCacheScope(
      revision: visualCache.revision,
      // This persistent view remains mounted behind the browsing tabs.
      // Outside the full player, block its network image providers as well as
      // its dedicated cover/video transfers.
      tracksSource: (visualActive || keepWarmWhileCollapsed)
          ? visualCache.tracksCover
          : (source) => true,
      localPathFor: visualCache.coverPathFor,
      allowNetworkPreviews: visualActive,
      useMiniArtworkPreview: visualActive || keepWarmWhileCollapsed,
      child: PlayerDismissRegion(
        active: widget.active,
        onDismiss: _handleCollapseRequest,
        child: panel,
      ),
    );
  }

  Future<void> _openMobilePlaybackQueue(BuildContext context) async {
    _hideKeyboard();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const _MobilePlaybackQueuePage()),
    );
    if (!mounted) {
      return;
    }

    // Persistent tabs can retain the search field's focus while the queue is
    // open. Clear it after the route is popped so Android does not reopen the
    // keyboard when returning to the player.
    _hideKeyboard();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _hideKeyboard();
      }
    });
  }

  Future<void> _openLyrics() async {
    _hideKeyboard();
    await Navigator.of(context).push<void>(buildLyricsPageRoute(context));
    if (mounted) {
      _hideKeyboard();
    }
  }

  Future<void> _openArtist(
    PlayerSnapshot snapshot,
    String? savedTrackId,
  ) async {
    if (_artistNavigationBusy) return;
    _artistNavigationBusy = true;
    try {
      final strings = ref.read(appStringsProvider);
      final target = await _resolveArtistNavigationTarget(
        snapshot,
        ref,
        strings,
        savedTrackId: savedTrackId,
      );
      if (!mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(strings.artistProfileLoadError)),
          );
        return;
      }
      final request = (
        artistBrowseId: target.browseId,
        artistName: target.name,
        artistThumbnailUrl: null,
      );
      unawaited(
        ref
            .read(artistProfileProvider(request).future)
            .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (artistContext) => ArtistProfilePage(
            artistBrowseId: target.browseId,
            artistName: target.name,
            seedVideoId: target.seedVideoId,
            onOpenPlayer: () => unawaited(
              openPlayerOverlayRoute(
                artistContext,
                onOpenSearch: widget.onOpenSearch,
              ),
            ),
          ),
        ),
      );
    } finally {
      _artistNavigationBusy = false;
    }
  }

  Future<void> _openAlbumForTrack({
    required String key,
    required TrackInfo track,
    required String? albumTitle,
  }) async {
    if (_albumNavigationBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    if (_albumNavigationMisses.contains(key)) {
      _showAlbumNavigationUnavailable(strings.albumNavigationUnavailable);
      return;
    }

    _albumNavigationBusy = true;
    try {
      final target =
          _albumNavigationTargets[key] ??
          await _resolveAlbumNavigationTarget(
            track: track,
            albumTitle: albumTitle,
            service: ref.read(youtubeMusicSearchProvider),
          );
      if (!mounted) return;
      if (target == null) {
        _albumNavigationMisses.add(key);
        _showAlbumNavigationUnavailable(strings.albumNavigationUnavailable);
        return;
      }
      _albumNavigationTargets[key] = target;
      _hideKeyboard();
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (albumContext) => RemoteCollectionDetailPage(
            title: target.title,
            subtitle: target.artist,
            artworkSource: target.thumbnailUrl,
            queueSourceId: 'player-album:${target.browseId}',
            tracksProvider: homeAlbumTracksProvider(target.browseId),
            emptyMessage: strings.albumWithoutSongs,
            errorMessage: strings.albumLoadError,
            fallbackIcon: Icons.album_rounded,
            preferCollectionArtworkForTracks: true,
            metadata: target.metadata,
            onOpenPlayer: () => unawaited(
              openPlayerOverlayRoute(
                albumContext,
                onOpenSearch: widget.onOpenSearch,
              ),
            ),
          ),
        ),
      );
    } on Object {
      if (mounted) {
        _showAlbumNavigationUnavailable(strings.albumNavigationUnavailable);
      }
    } finally {
      _albumNavigationBusy = false;
    }
  }

  void _showAlbumNavigationUnavailable(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _hideKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus(
      disposition: UnfocusDisposition.scope,
    );
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
  }
}

Rect _expandedArtworkHeroImageRect(double width, {double top = 0}) {
  final overscan = (width * 0.035).clamp(10.0, 18.0).toDouble();
  final extent = width + (overscan * 2);
  return Rect.fromLTWH(-overscan, top, extent, extent);
}


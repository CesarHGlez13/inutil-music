import 'player_lyrics_icon.dart';
import 'player_controls_capsule.dart';

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/utils/cached_artwork_image_provider.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../core/utils/share_position_origin.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../services/downloader/audio_stream_resolver.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/player/local_audio_quality_service.dart';
import '../../../../services/player/unified_visual_resolver.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/visual_track_identity.dart';
import '../../../../services/sharing/inutil_track_link.dart';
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
import 'generative_mesh_canvas.dart';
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
import 'wavy_playback_seek_bar.dart';

export 'artwork_fade_gradients.dart';

part 'spotify_fullscreen_canvas_player.dart';

double _playerMetadataFontSize(BuildContext context, double fontSize) {
  final size = MediaQuery.sizeOf(context);
  final narrow = ((430 - size.width) / 110).clamp(0.0, 1.0);
  final short = ((760 - size.height) / 192).clamp(0.0, 1.0);
  // Compact layouts already reclaim spacing and artwork area. Ease the text
  // down by at most 6% as well, while preserving the user's text scaler.
  return fontSize * (1 - 0.06 * math.max(narrow, short));
}

double _playerControlsHorizontalInset(bool landscape) => landscape ? 6 : 8;

/// Balance the visible progress line and utility row, accounting for the
/// slider's touch area and any time labels below it. Reuse the existing space
/// so compact players keep their artwork and controls within the viewport.
({double before, double after}) _playerTransportSpacing({
  required double before,
  required double after,
  required double timelineTail,
}) {
  final total = before + after;
  final balancedBefore = math.max(0.0, (total - timelineTail) / 2);
  return (before: balancedBefore, after: total - balancedBefore);
}

double _playerTopSafeInset(BuildContext context) =>
    AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
    ? MediaQuery.paddingOf(context).top
    : 0;

double _playerControlsCompactness(
  BoxConstraints constraints, {
  required bool mobileLandscape,
  required double systemBottomInset,
}) {
  final landscapePadding = constraints.maxWidth >= 760 ? 16.0 : 12.0;
  if (mobileLandscape &&
      (constraints.maxWidth - landscapePadding * 2 < 800 ||
          constraints.maxHeight < 430)) {
    return 1;
  }
  final height = ((760 - (constraints.maxHeight - systemBottomInset)) / 240)
      .clamp(0.0, 1.0);
  final width = ((430 - constraints.maxWidth) / 96).clamp(0.0, 1.0);
  return math.max(height, width);
}

({double buttonSize, double iconSize}) _playerUtilitySizes(
  BuildContext context,
) {
  final viewport = MediaQuery.sizeOf(context);
  final compactness = _playerControlsCompactness(
    BoxConstraints.tight(viewport),
    mobileLandscape:
        AppPlatform.isMobileTargetPlatform(Theme.of(context).platform) &&
        viewport.width > viewport.height,
    systemBottomInset: math.max(
      MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.paddingOf(context).bottom,
    ),
  );
  return (
    buttonSize: lerpDouble(52, 48, compactness)!,
    iconSize: lerpDouble(27, 24, compactness)!,
  );
}

double _playerTitleFontSize(BuildContext context, double compactness) {
  final desktop = AppPlatform.isDesktop &&
      !AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);
  // Desktop gets larger title (28px roomy → 24px at minimum) while mobile
  // keeps the original 24→21 range.
  final roomy = desktop ? 28.0 : 24.0;
  final compact = desktop ? 24.0 : 21.0;
  return _playerMetadataFontSize(context, lerpDouble(roomy, compact, compactness)!);
}

double _playerArtistFontSize(BuildContext context, double compactness) {
  final desktop = AppPlatform.isDesktop &&
      !AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);
  // Desktop gets larger artist (19px roomy → 17px at minimum).
  final roomy = desktop ? 19.0 : 18.0;
  final compact = desktop ? 17.0 : 16.0;
  return _playerMetadataFontSize(context, lerpDouble(roomy, compact, compactness)!);
}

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
  static const _mobileArtworkExtentCeiling = 400.0;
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
    if (hasResolvedVideo || !lookupPending || _visualLockedToCover) {
      _visualDecisionTimer?.cancel();
      _visualDecisionTimer = null;
      return;
    }
    if (_visualDecisionTimer != null) return;
    final budget = PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals
        ? const Duration(milliseconds: 450)
        : const Duration(milliseconds: 900);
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
    if (AppPlatform.isFlutterTest || lookaheadEntries.isEmpty) return;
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
          await _resolveWinningVisualUrlForEntry(extra, engineKind);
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
      ref
          .read(playbackVisualCacheProvider)
          .prewarmNext(
            trackKey: nextIdentity,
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
          repeatMode: snapshot.repeatMode,
          hasError:
              player.hasError ||
              snapshot.status == PlayerStatus.failed ||
              snapshot.errorMessage?.trim().isNotEmpty == true,
          errorText: rawError == null
              ? null
              : readableAudioStreamError(rawError),
        );
      }),
    );
    final strings = ref.watch(appStringsProvider);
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
    // Audio-first: while audio is still resolving/loading on production, keep
    // all synchronous disk/RAM cache hits instant on Frame 0, but defer
    // uncached remote Canvas/video URL network lookups until audio starts.
    final allowUncachedVisualNetworkLookup =
        AppPlatform.isFlutterTest || snapshot.status != PlayerStatus.loading;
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
    final fallbackVideoPreviewAsync =
        needsVideoPreviewCanvas &&
            !videoPreviewPeek.known &&
            allowUncachedVisualNetworkLookup
        ? ref.watch(
            trackVideoPreviewProvider((
              title: snapshot.title ?? '',
              artist: snapshot.artist ?? '',
              videoId: snapshot.trackId,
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
    final appleArtworkAsync =
        wantsAppleAnimatedArtwork &&
            !appleArtworkPeek.known &&
            allowUncachedVisualNetworkLookup
        ? ref.watch(appleAnimatedArtworkUrlProvider(appleArtworkQuery))
        : null;
    final appleArtworkUrl =
        appleArtworkPeek.known
        ? appleArtworkPeek.url
        : appleArtworkAsync?.value;
    final appleArtworkPending =
        wantsAppleAnimatedArtwork &&
        !appleArtworkPeek.known &&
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
    // Official Apple Music animated covers are seamless 5-10s loops starting at
    // frame 0; skipping 8s rejected almost every official motion loop on
    // Android (`Artwork clip is shorter than its intro`). Play from 0:00.
    const videoStartOffset = Duration.zero;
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
    final queueLookahead = ref.watch(
      playbackQueueProvider.select((q) {
        final window = <PlaybackQueueEntry>[];
        final seen = <int>{};
        if (q.currentIndex >= 0) {
          seen.add(q.currentIndex);
          final nextIndices = q.upcomingIndices.isNotEmpty
              ? q.upcomingIndices
              : <int>[
                  for (var offset = 1; offset <= 3; offset++)
                    if (q.currentIndex + offset < q.entries.length)
                      q.currentIndex + offset,
                ];
          for (final idx in nextIndices) {
            if (idx >= 0 && idx < q.entries.length && seen.add(idx)) {
              window.add(q.entries[idx]);
              if (window.length >= 3) break;
            }
          }
          final prevIdx = q.previousIndex >= 0
              ? q.previousIndex
              : (q.currentIndex - 1);
          if (prevIdx >= 0 &&
              prevIdx < q.entries.length &&
              seen.add(prevIdx)) {
            window.add(q.entries[prevIdx]);
          }
        }
        return (index: q.currentIndex, window: window);
      }),
    );
    if (queueLookahead.index >= 0) {
      final prevIdx = _lastQueueIndex;
      if (prevIdx != null && prevIdx != queueLookahead.index) {
        _trackTransitionDirection = queueLookahead.index > prevIdx ? 1 : -1;
      }
      _lastQueueIndex = queueLookahead.index;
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
    final vaultPeek =
        !AppPlatform.isFlutterTest &&
            remoteArtworkAllowed &&
            visualEngineKind != PlayerVisualEngineKind.hdCover
        ? ref
              .read(inutixMediaVaultClientProvider)
              .peekCached(
                title: snapshot.title ?? '',
                artist: snapshot.artist ?? '',
              )
        : (known: false, entry: null);
    final vaultVideoUrl = vaultPeek.entry?.videoUrlForMode(
      canvasMode: visualEngineKind == PlayerVisualEngineKind.canvas,
      animatedMode: visualEngineKind == PlayerVisualEngineKind.animatedCover,
    );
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
    final lockedToCover =
        !AppPlatform.isFlutterTest &&
        _visualLockedToCover &&
        _visualDecisionTrackKey == visualIdentity &&
        _visualDecisionEngine == visualEngineKind;
    final videoLookupPending = lockedToCover ? false : rawVideoLookupPending;
    final effectiveVideoSourceUrl =
        visualActive
        ? (lockedToCover
              ? null
              : (rawEffectiveVideoSourceUrl ??
                    (sameRetainedSession && videoLookupPending
                        ? _liveVisualVideoUrl
                        : null)))
        : (keepWarmWhileCollapsed ? _liveVisualVideoUrl : null);
    final effectiveArtworkSource =
        visualActive
        ? (appleCoverStillResolving &&
                  sameRetainedSession &&
                  _liveVisualCoverSource != null
              ? _liveVisualCoverSource
              : artworkSource)
        : (keepWarmWhileCollapsed
              ? (_liveVisualCoverSource ?? artworkSource)
              : artworkSource);
    final resolvedArtworkFallback =
        keepWarmWhileCollapsed
        ? (_liveVisualCoverFallbackSource ?? effectiveArtworkFallback)
        : effectiveArtworkFallback;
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
      final slowNetwork =
          !AppPlatform.isFlutterTest &&
          PlaybackNetworkPressure.instance.isSlowNetwork;
      final audioBufferLow =
          !AppPlatform.isFlutterTest &&
          PlaybackNetworkPressure.instance.isAudioBufferLow;
      // Audio-first: while a song is still buffering/loading, building its
      // initial 5s audio buffer, or on a detected slow link, never start a
      // multi-MB uncached video download that would starve audio.
      // Already-cached videos still play instantly (0 bytes).
      final videoUrlForCache =
          (alreadyCachedVideo != null ||
              (!audioStillLoading && !audioBufferLow && !slowNetwork))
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
    final slowNetworkActive =
        !AppPlatform.isFlutterTest &&
        PlaybackNetworkPressure.instance.isSlowNetwork;
    final audioLoadingNow =
        !AppPlatform.isFlutterTest && snapshot.status == PlayerStatus.loading;
    final audioBufferLowNow =
        !AppPlatform.isFlutterTest &&
        PlaybackNetworkPressure.instance.isAudioBufferLow;
    final networkAllowsVideo =
        visualCache.smartCache?.allowsUncachedPlaybackVideoOnCurrentNetwork ??
        true;
    final allowsUncachedVideoStream =
        !slowNetworkActive &&
        !audioLoadingNow &&
        !audioBufferLowNow &&
        networkAllowsVideo;
    // Look-ahead prefetch runs only once the active audio stream has built a
    // safe buffer (>=5s headroom) and is not loading/slow.
    final prefetchAllowsUncachedVideo =
        !audioLoadingNow &&
        !audioBufferLowNow &&
        !slowNetworkActive &&
        networkAllowsVideo;
    if (visualActive &&
        snapshot.status == PlayerStatus.playing &&
        !audioBufferLowNow) {
      _scheduleNextTrackVisualLookahead(
        lookaheadEntries: queueLookahead.window,
        engineKind: visualEngineKind,
        allowUncachedVideoLookup: prefetchAllowsUncachedVideo,
      );
    }
    final requiresLocalMp4Repair =
        effectiveVideoSourceUrl?.host == 'mvod.itunes.apple.com';
    final isDownloadingCanvas =
        visualActive &&
        visualCache.isDownloadingVideo(visualIdentity, effectiveVideoSourceUrl);
    final rawCanvasUrl =
        cachedCanvasUrl ??
        (!AppPlatform.isFlutterTest &&
                visualActive &&
                allowsUncachedVideoStream &&
                !requiresLocalMp4Repair
            ? effectiveVideoSourceUrl
            : null);
    final canvasUrl =
        keepWarmWhileCollapsed
        ? (_liveVisualCanvasUrl ?? cachedCanvasUrl)
        : (rawCanvasUrl ??
              (sameRetainedSession &&
                      (videoLookupPending || isDownloadingCanvas)
                  ? _liveVisualCanvasUrl
                  : null));
    if (visualActive) {
      if (canvasUrl != null || (!videoLookupPending && !isDownloadingCanvas)) {
        _liveVisualCanvasUrl = canvasUrl;
      }
    }
    // Critical Spotify-behavior guard: while audio is still buffering
    // (`audioLoadingNow`), an uncached Canvas URL has NOT failed — it is simply
    // waiting ~300-800 ms for audio first-start before streaming/downloading.
    // Keeping `isResolvingCanvas = true` prevents CanvasVisualEngine from
    // prematurely flashing the synthetic animated cover and then swapping to
    // the real Canvas moments later.
    final waitingForAudioToStartCanvas =
        visualActive &&
        (audioLoadingNow || audioBufferLowNow) &&
        !slowNetworkActive &&
        networkAllowsVideo &&
        cachedCanvasUrl == null &&
        (effectiveVideoSourceUrl != null || !allowUncachedVisualNetworkLookup);
    final isResolvingCanvas =
        !keepWarmWhileCollapsed &&
        visualEngineKind != PlayerVisualEngineKind.hdCover &&
        canvasUrl == null &&
        (videoLookupPending ||
            isDownloadingCanvas ||
            waitingForAudioToStartCanvas ||
            (!visualActive && effectiveVideoSourceUrl != null));
    final isResolvingArtwork =
        !keepWarmWhileCollapsed &&
        (appleCoverStillResolving ||
            (visualActive &&
                visualCache.isDownloadingCover(effectiveArtworkSource)));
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
    final hasYouTubeMusicMetadata =
        albumTrack != null && _hasYouTubeMusicCatalogMetadata(albumTrack);
    final albumTitle = hasYouTubeMusicMetadata
        ? _preferredAlbumTitle(albumTrack.album, snapshot.album)
        : null;
    final albumNavigationKey = !hasYouTubeMusicMetadata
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
                                canvasUrl: canvasUrl,
                                canvasCanonicalKey:
                                    effectiveVideoSourceUrl?.toString(),
                                isResolvingCanvas: isResolvingCanvas,
                                isResolvingArtwork: isResolvingArtwork,
                                videoStartOffset: videoStartOffset,
                                videoDurationHint: videoDurationHint,
                                hasTrack: hasTrack,
                                isFavorite: isFavorite,
                                savedTrackId: savedTrackId,
                                hasError: presentation.hasError,
                                errorText: presentation.errorText,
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

  double _artworkExtent(
    BoxConstraints constraints, {
    required bool stackedDesktop,
    required bool wide,
    required bool mobile,
    required double compactness,
    required double mobileFrameCompactness,
  }) {
    late final double regularExtent;
    if (stackedDesktop) {
      regularExtent = math
          .min(
            math.min(constraints.maxWidth, 520.0) - 16,
            constraints.maxHeight * 0.48,
          )
          .clamp(240.0, 420.0)
          .toDouble();
    } else if (wide) {
      regularExtent = math
          .min(constraints.maxWidth * 0.42, constraints.maxHeight * 0.74)
          .clamp(320.0, 520.0)
          .toDouble();
    } else {
      regularExtent = math
          .min(
            constraints.maxWidth - (mobile ? 8 : 16),
            // The single-line title frees a little vertical room. On compact
            // phones give a little of that recovered budget back to the cover
            // while the lower controls tighten their own gaps below.
            constraints.maxHeight *
                (mobile
                    ? lerpDouble(0.50, 0.52, mobileFrameCompactness)!
                    : 0.56),
          )
          .clamp(mobile ? 180.0 : 210.0, _mobileArtworkExtentCeiling)
          .toDouble();
    }

    final compactExtent = math
        .min(constraints.maxWidth * 0.31, constraints.maxHeight * 0.4)
        .clamp(170.0, 220.0)
        .toDouble();
    return lerpDouble(regularExtent, compactExtent, compactness)!;
  }
}

// Start the cover's transparent guard under the system bar so its visible
// upper blend meets the bar while the backdrop continues behind it.
double _expandedArtworkHeroTop({required double systemTopInset}) =>
    math.max(0.0, systemTopInset - 24);

Rect _expandedArtworkHeroImageRect(double width, {double top = 0}) {
  final overscan = (width * 0.035).clamp(10.0, 18.0).toDouble();
  final extent = width + (overscan * 2);
  return Rect.fromLTWH(-overscan, top, extent, extent);
}

double _expandedArtworkHeroHeight(
  BoxConstraints constraints, {
  required double top,
}) {
  final width = constraints.maxWidth;
  // Keep a short blurred fringe below the square cover. A longer tail repeats
  // too much of the image beneath the title and makes it look duplicated.
  final blurredTail = (width * 0.32).clamp(106.0, 138.0).toDouble();
  return math.min(
    width + blurredTail,
    math.max(0.0, constraints.maxHeight - top),
  );
}

class _AppleMusicTimeline extends ConsumerStatefulWidget {
  const _AppleMusicTimeline({
    required this.strings,
    this.compact = false,
    this.trackHeight = appleMusicSliderTrackHeight,
    this.sliderHeight,
    this.activeTrackColor,
    this.labelsAbove = false,
    this.showThumb = false,
    this.sliderKey = const ValueKey('apple-player-linear-seek'),
  });

  final AppStrings strings;
  final bool compact;
  final double trackHeight;
  final double? sliderHeight;
  final Color? activeTrackColor;
  final bool labelsAbove;
  final bool showThumb;
  final Key sliderKey;

  @override
  ConsumerState<_AppleMusicTimeline> createState() =>
      _AppleMusicTimelineState();
}

class _AppleMusicTimelineState extends ConsumerState<_AppleMusicTimeline> {
  double? _dragMilliseconds;

  @override
  Widget build(BuildContext context) {
    final timelineVisible = TickerMode.valuesOf(context).enabled;
    final timeline = ref.watch(
      playerControllerProvider.select((player) {
        // The full player stays mounted behind other tabs. Do not rebuild its
        // slider four times a second while the page is invisible.
        if (!timelineVisible) {
          return (position: Duration.zero, duration: null);
        }
        final snapshot = player.value;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration,
        );
      }),
    );
    final duration = timeline.duration ?? Duration.zero;
    final durationMilliseconds = math.max(0, duration.inMilliseconds);
    final positionMilliseconds = timeline.position.inMilliseconds.clamp(
      0,
      durationMilliseconds,
    );
    final shownMilliseconds = (_dragMilliseconds ?? positionMilliseconds)
        .clamp(0.0, durationMilliseconds.toDouble())
        .toDouble();
    final shownPosition = Duration(milliseconds: shownMilliseconds.round());
    final increasedPosition = Duration(
      milliseconds: math.min(
        durationMilliseconds,
        shownPosition.inMilliseconds + 10000,
      ),
    );
    final decreasedPosition = Duration(
      milliseconds: math.max(0, shownPosition.inMilliseconds - 10000),
    );
    final canSeek = durationMilliseconds > 0;
    final foreground = AppColors.playbackControlForegroundFor(context);
    final secondary = AppColors.playbackSecondaryControlForegroundFor(context);
    final activeTrackColor = widget.activeTrackColor;
    final labelStyle = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: secondary,
      fontWeight: FontWeight.w700,
    );
    final positionLabel = formatDuration(shownPosition);
    final durationLabel = formatDuration(duration);

    void seekTo(double milliseconds) {
      final next = Duration(
        milliseconds: milliseconds
            .clamp(0.0, durationMilliseconds.toDouble())
            .round(),
      );
      ref.read(playerControllerProvider.notifier).seek(next);
    }

    void seekBy(Duration delta) {
      seekTo((shownPosition + delta).inMilliseconds.toDouble());
    }

    final slider = Semantics(
      slider: true,
      enabled: canSeek,
      label: widget.strings.nowPlaying,
      value: '${formatDuration(shownPosition)} / ${formatDuration(duration)}',
      increasedValue: formatDuration(increasedPosition),
      decreasedValue: formatDuration(decreasedPosition),
      onIncrease: canSeek ? () => seekBy(const Duration(seconds: 10)) : null,
      onDecrease: canSeek ? () => seekBy(const Duration(seconds: -10)) : null,
      child: ExcludeSemantics(
        child: SizedBox(
          height: widget.sliderHeight ?? (widget.compact ? 16 : 24),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: widget.trackHeight,
              trackShape: const UniformPlaybackSliderTrackShape(),
              activeTrackColor:
                  activeTrackColor ?? foreground.withValues(alpha: 0.88),
              inactiveTrackColor: foreground.withValues(alpha: 0.28),
              disabledActiveTrackColor:
                  activeTrackColor?.withValues(alpha: 0.38) ??
                  foreground.withValues(alpha: 0.3),
              disabledInactiveTrackColor: foreground.withValues(alpha: 0.18),
              thumbShape: widget.showThumb
                  ? const RoundSliderThumbShape(
                      enabledThumbRadius: 3.5,
                      disabledThumbRadius: 3.5,
                      elevation: 0,
                      pressedElevation: 0,
                    )
                  : SliderComponentShape.noThumb,
              thumbColor: activeTrackColor ?? foreground,
              disabledThumbColor: foreground.withValues(alpha: 0.3),
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(
              key: widget.sliderKey,
              min: 0,
              max: math.max(1, durationMilliseconds).toDouble(),
              value: canSeek ? shownMilliseconds : 0.0,
              onChangeStart: canSeek
                  ? (value) => setState(() => _dragMilliseconds = value)
                  : null,
              onChanged: canSeek
                  ? (value) => setState(() => _dragMilliseconds = value)
                  : null,
              onChangeEnd: canSeek
                  ? (value) {
                      setState(() => _dragMilliseconds = null);
                      seekTo(value);
                    }
                  : null,
            ),
          ),
        ),
      ),
    );
    final labels = _PlaybackTimelineLabels(
      positionLabel: positionLabel,
      durationLabel: durationLabel,
      labelStyle: labelStyle,
      positionKey: const ValueKey('apple-player-position'),
      durationKey: const ValueKey('apple-player-duration'),
    );

    return Column(
      key: const ValueKey('apple-player-timeline'),
      children: [
        if (widget.labelsAbove) ...[labels, slider] else ...[slider, labels],
      ],
    );
  }
}

/// Opens the same queue used by the player while keeping the current page visible.
Future<void> showDesktopPlaybackQueue(
  BuildContext context,
) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: Colors.black38,
  transitionDuration: const Duration(milliseconds: 220),
  pageBuilder: (context, animation, secondaryAnimation) => Align(
    alignment: Alignment.centerRight,
    child: SizedBox(
      key: const ValueKey('desktop-global-playback-queue'),
      width: math.min(MediaQuery.sizeOf(context).width, 400),
      height: double.infinity,
      child: Material(
        color: Colors.transparent,
        child: Consumer(
          builder: (context, ref, _) => _PlaybackQueuePanel(
            queue: ref.watch(playbackQueueProvider),
            strings: ref.watch(appStringsProvider),
            standaloneRail: true,
            onClose: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    ),
  ),
  transitionBuilder: (context, animation, secondaryAnimation, child) =>
      SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
);

class _QueueHeaderSurface extends StatelessWidget {
  const _QueueHeaderSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      key: const ValueKey('queue-header-surface'),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: PlaybackMenuArtworkBackground(
                key: ValueKey('queue-header-artwork-background'),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _PlaybackQueuePanel extends ConsumerStatefulWidget {
  const _PlaybackQueuePanel({
    required this.queue,
    required this.strings,
    required this.onClose,
    this.standaloneRail = false,
  });

  final PlaybackQueueState queue;
  final AppStrings strings;
  final VoidCallback onClose;
  final bool standaloneRail;

  @override
  ConsumerState<_PlaybackQueuePanel> createState() =>
      _PlaybackQueuePanelState();
}

class _PlaybackQueuePanelState extends ConsumerState<_PlaybackQueuePanel> {
  static const double _estimatedQueueItemExtent = 77;
  final ScrollController _queueScrollController = ScrollController();
  final Map<String, GlobalKey> _queueEntryKeys = <String, GlobalKey>{};

  @override
  void dispose() {
    _queueScrollController.dispose();
    super.dispose();
  }

  GlobalKey _keyForEntry(int index, PlaybackQueueEntry entry) {
    final identity = '$index:${entry.id}';
    return _queueEntryKeys.putIfAbsent(identity, GlobalKey.new);
  }

  void _scrollToCurrentEntry() {
    final queue = widget.queue;
    final index = queue.currentIndex;
    if (index < 0 || index >= queue.entries.length) return;

    final entryKey = _keyForEntry(index, queue.entries[index]);
    Future<void> revealEntry() async {
      final targetContext = entryKey.currentContext;
      if (targetContext == null || !mounted) return;
      await Scrollable.ensureVisible(
        targetContext,
        alignment: 0.35,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeInOutCubic,
      );
    }

    if (entryKey.currentContext != null) {
      unawaited(revealEntry());
      return;
    }
    if (!_queueScrollController.hasClients) return;

    final position = _queueScrollController.position;
    final estimatedOffset = 10 + index * _estimatedQueueItemExtent;
    final targetOffset = estimatedOffset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    unawaited(
      _queueScrollController
          .animateTo(
            targetOffset,
            duration: const Duration(milliseconds: 360),
            curve: Curves.easeInOutCubic,
          )
          .then((_) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (entryKey.currentContext != null) {
                unawaited(revealEntry());
              }
            });
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final queue = widget.queue;
    final strings = widget.strings;
    final onClose = widget.onClose;
    final standaloneRail = widget.standaloneRail;
    final colors = Theme.of(context).colorScheme;
    final playback = ref.watch(
      playerControllerProvider.select(
        (player) => (
          status:
              player.value?.status ??
              const PlayerSnapshot(status: PlayerStatus.idle).status,
          title: player.value?.title,
          artist: player.value?.artist,
          thumbnailUrl: player.value?.thumbnailUrl,
          trackId: player.value?.trackId,
          sourceUrl: player.value?.sourceUrl,
          isRemote: player.value?.isRemote ?? false,
          isExternal: player.value?.isExternal ?? false,
          album: player.value?.album,
          duration: player.value?.duration,
        ),
      ),
    );
    final currentEntry =
        queue.currentIndex >= 0 && queue.currentIndex < queue.entries.length
        ? queue.entries[queue.currentIndex]
        : null;
    final currentTitle = currentEntry?.title ?? playback.title;
    final currentArtist = currentEntry?.artist ?? playback.artist;
    final currentThumbnail =
        currentEntry?.thumbnailUrl ?? playback.thumbnailUrl;
    final isPlaying = playback.status == PlayerStatus.playing;
    final hasCurrentTrack =
        currentEntry != null ||
        (playback.status != PlayerStatus.idle &&
            playback.status != PlayerStatus.failed &&
            currentTitle?.trim().isNotEmpty == true);
    final currentSnapshot = PlayerSnapshot(
      status: playback.status,
      trackId: playback.trackId,
      sourceUrl: playback.sourceUrl,
      title: playback.title,
      artist: playback.artist,
      album: playback.album,
      thumbnailUrl: playback.thumbnailUrl,
      duration: playback.duration,
      isRemote: playback.isRemote,
      isExternal: playback.isExternal,
    );
    final savedTrack = ref.watch(playbackLocalTrackProvider);
    final savedTrackId = savedTrack?.id;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) =>
            ids.contains(playback.trackId) ||
            (savedTrackId != null && ids.contains(savedTrackId)),
      ),
    );
    final canFavorite =
        hasCurrentTrack &&
        !playback.isExternal &&
        (playback.trackId?.trim().isNotEmpty == true ||
            playback.sourceUrl?.trim().isNotEmpty == true);
    final queueActionTextStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 13, fontWeight: FontWeight.w800);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.64),
            borderRadius: standaloneRail ? null : BorderRadius.circular(6),
            border: standaloneRail
                ? Border(left: BorderSide(color: colors.outlineVariant))
                : Border.all(color: colors.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _QueueHeaderSurface(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 10, 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          SizedBox.square(
                            dimension: 52,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                appArtworkRadius,
                              ),
                              child: ColoredBox(
                                color: colors.surfaceContainerHighest,
                                child: currentThumbnail == null
                                    ? Icon(
                                        Icons.music_note_rounded,
                                        size: 24,
                                        color: colors.onSurfaceVariant,
                                      )
                                    : SourceImage(
                                        source: currentThumbnail,
                                        fit: BoxFit.cover,
                                        cacheWidth: 256,
                                        fallback: Icon(
                                          Icons.music_note_rounded,
                                          size: 24,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                MarqueeText(
                                  currentTitle?.trim().isNotEmpty == true
                                      ? currentTitle!
                                      : strings.noPlayback,
                                  key: const ValueKey('queue-current-title'),
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w900,
                                        color: AppColors.contentHeadingFor(
                                          context,
                                        ),
                                      ),
                                ),
                                if (currentArtist?.trim().isNotEmpty ==
                                    true) ...[
                                  const SizedBox(height: 2),
                                  MarqueeText(
                                    currentArtist!,
                                    key: const ValueKey('queue-current-artist'),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          fontSize: 14,
                                          color: AppColors.contentSubtitleFor(
                                            context,
                                          ),
                                        ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          SizedBox.square(
                            dimension: 48,
                            child: IconButton(
                              key: const ValueKey('queue-favorite-toggle'),
                              tooltip: isFavorite
                                  ? strings.removeFromFavorites
                                  : strings.addToFavorites,
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                isFavorite
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 26,
                              ),
                              color: isFavorite
                                  ? colors.primary
                                  : AppColors.contentHeadingFor(context),
                              onPressed: !canFavorite
                                  ? null
                                  : () => unawaited(
                                      _toggleFavoriteForSnapshot(
                                        context: context,
                                        ref: ref,
                                        snapshot: currentSnapshot,
                                        isFavorite: isFavorite,
                                        savedTrackId: savedTrack?.id,
                                        strings: strings,
                                      ),
                                    ),
                            ),
                          ),
                          SizedBox.square(
                            dimension: 48,
                            child: IconButton(
                              key: const ValueKey('queue-close'),
                              tooltip: strings.close,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 48,
                                height: 48,
                              ),
                              icon: const Icon(Icons.close_rounded, size: 20),
                              onPressed: onClose,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              key: const ValueKey('queue-playback-toggle'),
                              onPressed: hasCurrentTrack
                                  ? () => unawaited(
                                      ref
                                          .read(
                                            playerControllerProvider.notifier,
                                          )
                                          .togglePlayPause(),
                                    )
                                  : null,
                              icon: Icon(
                                isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 19,
                              ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  isPlaying
                                      ? strings.pause
                                      : strings.playbackPaused,
                                  maxLines: 1,
                                ),
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                textStyle: queueActionTextStyle,
                                backgroundColor: colors.primary,
                                foregroundColor: colors.onPrimary,
                                disabledBackgroundColor: colors.primary
                                    .withValues(alpha: 0.35),
                                disabledForegroundColor: colors.onPrimary
                                    .withValues(alpha: 0.75),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('queue-view-in-list'),
                              onPressed:
                                  queue.currentIndex >= 0 &&
                                      queue.currentIndex < queue.entries.length
                                  ? _scrollToCurrentEntry
                                  : null,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                textStyle: queueActionTextStyle?.copyWith(
                                  fontSize: 12,
                                ),
                                backgroundColor: colors.primary,
                                foregroundColor: colors.onPrimary,
                                disabledBackgroundColor: colors.primary
                                    .withValues(alpha: 0.35),
                                disabledForegroundColor: colors.onPrimary
                                    .withValues(alpha: 0.75),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(strings.viewInList, maxLines: 1),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              key: const ValueKey('queue-play-next'),
                              onPressed: hasCurrentTrack
                                  ? () => unawaited(
                                      ref
                                          .read(
                                            playerControllerProvider.notifier,
                                          )
                                          .playNext(),
                                    )
                                  : null,
                              icon: const Icon(
                                Icons.skip_next_rounded,
                                size: 19,
                              ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(strings.next, maxLines: 1),
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                textStyle: queueActionTextStyle,
                                backgroundColor: colors.primary,
                                foregroundColor: colors.onPrimary,
                                disabledBackgroundColor: colors.primary
                                    .withValues(alpha: 0.35),
                                disabledForegroundColor: colors.onPrimary
                                    .withValues(alpha: 0.75),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Divider(
                key: const ValueKey('queue-list-divider'),
                height: 1,
                color: colors.onSurface.withValues(alpha: 0.1),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                child: Text(
                  strings.playbackQueueSummary(queue.entries.length),
                  key: const ValueKey('queue-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: AppColors.contentHeadingFor(context),
                  ),
                ),
              ),
              Expanded(
                child: queue.entries.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            strings.playbackQueueEmpty,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.contentSubtitleFor(context),
                            ),
                          ),
                        ),
                      )
                    : ReorderableListView.builder(
                        scrollController: _queueScrollController,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        itemCount: queue.entries.length,
                        itemBuilder: (context, index) {
                          final entry = queue.entries[index];
                          final isCurrent = index == queue.currentIndex;
                          return Padding(
                            key: ValueKey('playback-queue-$index-${entry.id}'),
                            padding: EdgeInsets.only(
                              bottom: index == queue.entries.length - 1 ? 0 : 4,
                            ),
                            child: ReorderableDelayedDragStartListener(
                              index: index,
                              child: KeyedSubtree(
                                key: _keyForEntry(index, entry),
                                child: _PlaybackQueueTile(
                                  entry: entry,
                                  isCurrent: isCurrent,
                                  isPlaying: isCurrent && isPlaying,
                                  onTap: isCurrent
                                      ? null
                                      : () {
                                          unawaited(
                                            ref
                                                .read(
                                                  playerControllerProvider
                                                      .notifier,
                                                )
                                                .playQueueIndex(index),
                                          );
                                        },
                                ),
                              ),
                            ),
                          );
                        },
                        onReorderItem: (oldIndex, newIndex) {
                          unawaited(
                            ref
                                .read(playerControllerProvider.notifier)
                                .reorderQueue(oldIndex, newIndex),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaybackQueueTile extends StatefulWidget {
  const _PlaybackQueueTile({
    required this.entry,
    required this.isCurrent,
    required this.isPlaying,
    required this.onTap,
  });

  final PlaybackQueueEntry entry;
  final bool isCurrent;
  final bool isPlaying;
  final VoidCallback? onTap;

  @override
  State<_PlaybackQueueTile> createState() => _PlaybackQueueTileState();
}

class _PlaybackQueueTileState extends State<_PlaybackQueueTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final isCurrent = widget.isCurrent;
    final isPlaying = widget.isPlaying;
    final colors = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Material(
          color: isCurrent || _hovered
              ? colors.onSurface.withValues(alpha: 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 52,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(appArtworkRadius),
                          child: ColoredBox(
                            color: const Color(0xFF202520),
                            child: entry.thumbnailUrl == null
                                ? const Icon(Icons.music_note_rounded, size: 22)
                                : SourceImage(
                                    source: entry.thumbnailUrl,
                                    fit: BoxFit.cover,
                                    cacheWidth: 256,
                                    fallback: const Icon(
                                      Icons.music_note_rounded,
                                      size: 22,
                                    ),
                                  ),
                          ),
                        ),
                        if (isCurrent || _hovered)
                          NowPlayingEqualizerOverlay(
                            key: ValueKey('queue-now-playing-${entry.id}'),
                            isPlaying: isPlaying,
                            width: 52,
                            height: 20,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: isCurrent
                                ? FontWeight.w900
                                : FontWeight.w700,
                            color: AppColors.contentTitleFor(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                fontSize: 13,
                                color: AppColors.contentSubtitleFor(context),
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

class _MobilePlaybackQueuePage extends ConsumerWidget {
  const _MobilePlaybackQueuePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playbackQueueProvider);
    final strings = ref.watch(appStringsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemStatusBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const PlayerPlaybackGradientBackground(),
            SafeArea(
              child: _PlaybackQueuePanel(
                queue: queue,
                strings: strings,
                standaloneRail: true,
                onClose: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpandedArtworkPlaceholder extends StatelessWidget {
  const _ExpandedArtworkPlaceholder({
    required this.maxExtent,
    required this.isFavorite,
  });

  final double maxExtent;
  final bool isFavorite;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      key: const ValueKey('player-large-artwork'),
      constraints: BoxConstraints(maxWidth: maxExtent, maxHeight: maxExtent),
      child: AspectRatio(
        aspectRatio: 1,
        child: _ArtworkAudioQualityOverlay(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (isFavorite)
                const Positioned(
                  top: 6,
                  right: 6,
                  child: FavoriteStarBadge(iconSize: 26),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpandedArtworkHero extends StatefulWidget {
  const _ExpandedArtworkHero({
    required this.url,
    required this.fallbackUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.trackTransitionsEnabled,
    required this.animatedArtworkEnabled,
    required this.canvasUrl,
    required this.autoFitInsetArtwork,
  });

  final String? url;
  final String? fallbackUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool trackTransitionsEnabled;
  final bool animatedArtworkEnabled;
  final Uri? canvasUrl;
  final bool autoFitInsetArtwork;

  @override
  State<_ExpandedArtworkHero> createState() => _ExpandedArtworkHeroState();
}

class _ExpandedArtworkHeroState extends State<_ExpandedArtworkHero> {
  String? _lastSource;
  late String _lastIdentity;
  int _transitionId = 0;

  @override
  void initState() {
    super.initState();
    _lastSource = _normalizedSource(widget.url);
    _lastIdentity = widget.identity;
  }

  @override
  void didUpdateWidget(covariant _ExpandedArtworkHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSource = _normalizedSource(widget.url);
    if (_lastSource != nextSource || _lastIdentity != widget.identity) {
      final shouldAnimate =
          _lastIdentity != 'idle' && widget.identity != 'idle';
      _lastSource = nextSource;
      _lastIdentity = widget.identity;
      if (shouldAnimate) {
        _transitionId += 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _normalizedSource(widget.url);
    if (source == null) {
      return const SizedBox.shrink();
    }
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 420);
    final artwork = SizedBox.expand(
      key: ValueKey(_transitionId),
      child: _ExpandedArtworkHeroSurface(
        source: source,
        fallbackSource: widget.fallbackUrl,
        videoStartOffset: widget.videoStartOffset,
        videoDurationHint: widget.videoDurationHint,
        identity: widget.identity,
        isPlaying: widget.isPlaying,
        animatedArtworkEnabled: widget.animatedArtworkEnabled,
        canvasUrl: widget.canvasUrl,
        autoFitInsetArtwork: widget.autoFitInsetArtwork,
        cacheSource: widget.url,
      ),
    );

    return IgnorePointer(
      key: const ValueKey('player-expanded-artwork-hero'),
      child: ExcludeSemantics(
        child: widget.trackTransitionsEnabled
            ? AnimatedSwitcher(
                key: const ValueKey('player-artwork-track-transition'),
                duration: transitionDuration,
                reverseDuration: transitionDuration,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.hardEdge,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: smoothTrackChangeTransitionBuilder,
                child: artwork,
              )
            : artwork,
      ),
    );
  }

  String? _normalizedSource(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    return canonicalYouTubeThumbnailSource(normalized);
  }
}

class _ExpandedArtworkHeroSurface extends StatelessWidget {
  const _ExpandedArtworkHeroSurface({
    required this.source,
    required this.fallbackSource,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.animatedArtworkEnabled,
    required this.canvasUrl,
    required this.autoFitInsetArtwork,
    required this.cacheSource,
  });

  final String source;
  final String? fallbackSource;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool animatedArtworkEnabled;
  final Uri? canvasUrl;
  final bool autoFitInsetArtwork;
  final String? cacheSource;

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      key: const ValueKey('player-artwork-surface'),
      child: RepaintBoundary(
        key: const ValueKey('player-expanded-artwork'),
        // The focused image retains its fade inside AnimatedArtworkMotion.
        // Only its transform changes while the shared backdrop stays static.
        child: Stack(
          fit: StackFit.expand,
          children: [
            _ExpandedArtworkHeroImagery(
              source: source,
              fallbackSource: fallbackSource,
              identity: identity,
              isPlaying: isPlaying,
              animatedArtworkEnabled: animatedArtworkEnabled,
            ),
            if (canvasUrl != null)
              ShaderMask(
                key: const ValueKey('player-expanded-artwork-video-fade'),
                blendMode: BlendMode.dstIn,
                shaderCallback:
                    expandedArtworkHeroEdgeFadeGradient.createShader,
                child: ClipRect(
                  clipper: const _ArtworkVideoEdgeClipper(),
                  child: SpotifyCanvasVideo(
                    key: ValueKey('canvas-$identity'),
                    url: canvasUrl!,
                    isPlaying: isPlaying,
                    identity: identity,
                    startOffset: videoStartOffset,
                    durationHint: videoDurationHint,
                    autoFitInsetArtwork: autoFitInsetArtwork,
                    coverPath: cacheSource == null
                        ? null
                        : PlaybackArtworkCacheScope.maybeOf(
                                context,
                              )?.localPathFor(cacheSource!) ??
                              imageFileFromSource(cacheSource!)?.path,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Keep fractional native texture edges inside the shader's mask rectangle.
/// The clipped row is already transparent, so framing and video size stay put.
class _ArtworkVideoEdgeClipper extends CustomClipper<Rect> {
  const _ArtworkVideoEdgeClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, math.max(0.0, size.height - 1));

  @override
  bool shouldReclip(_ArtworkVideoEdgeClipper oldClipper) => false;
}

class _ExpandedArtworkHeroImagery extends StatelessWidget {
  const _ExpandedArtworkHeroImagery({
    required this.source,
    required this.fallbackSource,
    required this.identity,
    required this.isPlaying,
    required this.animatedArtworkEnabled,
  });

  final String source;
  final String? fallbackSource;
  final String identity;
  final bool isPlaying;
  final bool animatedArtworkEnabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    Widget fallback() {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: AppColors.downloadGradientFor(context),
          ),
        ),
        child: Icon(
          Icons.music_note_rounded,
          size: 108,
          color: colors.onPrimaryContainer,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final imageRect = _expandedArtworkHeroImageRect(width);
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              top: 0,
              left: imageRect.left,
              right: imageRect.left,
              height: imageRect.height,
              child: ClipRect(
                child: AnimatedArtworkMotion(
                  enabled: false,
                  isPlaying: isPlaying,
                  identity: identity,
                  borderRadius: BorderRadius.zero,
                  depthEnabled: false,
                  // The motion widget retains this masked image as a layer.
                  // Its transparent lower edge reveals the existing full
                  // player backdrop without a second local blur or color veil.
                  child: ShaderMask(
                    key: const ValueKey('player-expanded-artwork-focus-fade'),
                    blendMode: BlendMode.dstIn,
                    shaderCallback:
                        expandedArtworkHeroFocusFadeGradient.createShader,
                    child: ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: SourceImage(
                        key: const ValueKey(
                          'player-expanded-artwork-focused-image',
                        ),
                        source: source,
                        fallbackSource: fallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 1080,
                        fallback: fallback(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LargeArtwork extends StatefulWidget {
  const _LargeArtwork({
    required this.url,
    required this.fallbackUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.trackTransitionsEnabled,
    required this.artworkStyle,
    required this.expandedTargetWidth,
    required this.fullBleedExpanded,
    required this.animatedArtworkEnabled,
    required this.canvasUrl,
    required this.maxExtent,
    required this.isFavorite,
    required this.shadowCompactness,
    required this.shadowHorizontalClearance,
    this.borderRadius = appArtworkRadius,
  });

  final String? url;
  final String? fallbackUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool trackTransitionsEnabled;
  final PlayerArtworkStyle artworkStyle;
  final double expandedTargetWidth;
  final bool fullBleedExpanded;
  final bool animatedArtworkEnabled;
  final Uri? canvasUrl;
  final double maxExtent;
  final bool isFavorite;
  final double shadowCompactness;
  final double shadowHorizontalClearance;
  final double borderRadius;

  @override
  State<_LargeArtwork> createState() => _LargeArtworkState();
}

class _LargeArtworkState extends State<_LargeArtwork> {
  String? _lastSource;
  late String _lastIdentity;
  int _transitionId = 0;

  @override
  void initState() {
    super.initState();
    _lastSource = _normalizedSource(widget.url);
    _lastIdentity = widget.identity;
  }

  @override
  void didUpdateWidget(covariant _LargeArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSource = _normalizedSource(widget.url);
    if (_lastSource != nextSource || _lastIdentity != widget.identity) {
      final shouldAnimate =
          _lastIdentity != 'idle' && widget.identity != 'idle';
      _lastSource = nextSource;
      _lastIdentity = widget.identity;
      if (shouldAnimate) {
        _transitionId += 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _normalizedSource(widget.url);
    final expanded =
        widget.artworkStyle == PlayerArtworkStyle.expanded && source != null;
    final borderRadius = expanded ? 0.0 : widget.borderRadius;
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 420);
    final artwork = SizedBox.expand(
      key: ValueKey(_transitionId),
      child: _PlayerArtworkSurface(
        url: source,
        fallbackUrl: widget.fallbackUrl,
        videoStartOffset: widget.videoStartOffset,
        videoDurationHint: widget.videoDurationHint,
        identity: widget.identity,
        isPlaying: widget.isPlaying,
        animatedArtworkEnabled: widget.animatedArtworkEnabled && source != null,
        artworkStyle: widget.artworkStyle,
        compactness: expanded ? 1.0 : widget.shadowCompactness,
        horizontalClearance: widget.shadowHorizontalClearance,
        borderRadius: borderRadius,
        canvasUrl: widget.canvasUrl,
      ),
    );
    final artworkStack = Stack(
      fit: StackFit.expand,
      clipBehavior: expanded ? Clip.none : Clip.hardEdge,
      children: [
        if (widget.trackTransitionsEnabled)
          AnimatedSwitcher(
            key: const ValueKey('player-artwork-track-transition'),
            duration: transitionDuration,
            reverseDuration: transitionDuration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: smoothTrackChangeTransitionBuilder,
            child: artwork,
          )
        else
          artwork,
        if (widget.isFavorite)
          const Positioned(
            top: 6,
            right: 6,
            child: FavoriteStarBadge(iconSize: 26),
          ),
      ],
    );
    return ConstrainedBox(
      key: const ValueKey('player-large-artwork'),
      constraints: BoxConstraints(
        maxWidth: widget.maxExtent,
        maxHeight: widget.maxExtent,
      ),
      child: AspectRatio(
        aspectRatio: 1,
        child: _ArtworkAudioQualityOverlay(
          child: expanded
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    final renderedExtent = constraints.biggest.shortestSide;
                    final requestedScale = renderedExtent <= 0
                        ? 1.0
                        : math.max(
                            1.0,
                            widget.expandedTargetWidth / renderedExtent,
                          );
                    final scale = widget.fullBleedExpanded
                        ? requestedScale
                        : math.min(requestedScale, 1.18);
                    return Transform.scale(
                      key: const ValueKey('player-artwork-presentation-scale'),
                      alignment: Alignment.topCenter,
                      scale: scale,
                      transformHitTests: false,
                      child: artworkStack,
                    );
                  },
                )
              : artworkStack,
        ),
      ),
    );
  }

  String? _normalizedSource(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    return canonicalYouTubeThumbnailSource(normalized);
  }
}

class _PlayerArtworkSurface extends StatelessWidget {
  const _PlayerArtworkSurface({
    required this.url,
    required this.fallbackUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.animatedArtworkEnabled,
    required this.artworkStyle,
    required this.compactness,
    required this.horizontalClearance,
    required this.borderRadius,
    required this.canvasUrl,
  });

  final String? url;
  final String? fallbackUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool animatedArtworkEnabled;
  final PlayerArtworkStyle artworkStyle;
  final double compactness;
  final double horizontalClearance;
  final double borderRadius;
  final Uri? canvasUrl;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = colors.brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final artworkExtent = constraints.biggest.shortestSide;
        // Flutter's BoxShadow blur radius is converted to sigma before paint.
        // Three sigmas cover the visible Gaussian tail closely enough that a
        // compact scroll viewport cannot reveal a hard lateral cut. Ease into
        // this safety profile quickly on short frames, while a roomy player
        // (compactness == 0) keeps its original shadow exactly.
        const blurRadiusToSigma = 0.57735;
        const safeSigmaCount = 3.0;
        final safeCompactBlur = math.max(
          0.0,
          (horizontalClearance - (safeSigmaCount * 0.5)) /
              (safeSigmaCount * blurRadiusToSigma),
        );
        final compactBlurRadius = math.min(
          artworkExtent * 0.035,
          safeCompactBlur,
        );
        final shadowCompactness = Curves.easeOutCubic.transform(
          compactness.clamp(0.0, 1.0),
        );
        final shadowAlpha = lerpDouble(
          isDark ? 0.67 : 0.2,
          isDark ? 0.3 : 0.1,
          shadowCompactness,
        )!;
        final shadow = BoxShadow(
          color: Colors.black.withValues(alpha: shadowAlpha),
          // Keep the roomy-player shadow unchanged while scaling its visual
          // footprint with both the cover and the available frame height.
          // On short phones the smaller, lighter halo stays softly inside the
          // available breathing room instead of reaching the metadata or the
          // viewport edge after the cover itself has been compacted.
          blurRadius: lerpDouble(42, compactBlurRadius, shadowCompactness)!,
          spreadRadius: lerpDouble(6, 0, shadowCompactness)!,
          offset: Offset(
            0,
            lerpDouble(18, artworkExtent * 0.018, shadowCompactness)!,
          ),
        );
        final expanded =
            artworkStyle == PlayerArtworkStyle.expanded && url != null;
        final canvasOverscan = expanded
            ? _expandedSpotifyCanvasOverscan(context, artworkExtent)
            : 0.0;
        return DecoratedBox(
          key: const ValueKey('player-artwork-surface'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            boxShadow: expanded ? const [] : [shadow],
          ),
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              AnimatedArtworkMotion(
                enabled: false,
                isPlaying: isPlaying,
                identity: identity,
                borderRadius: BorderRadius.circular(borderRadius),
                child: expanded
                    ? _ExpandedPlayerArtworkVisual(
                        source: url!,
                        fallbackSource: fallbackUrl,
                      )
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: AppColors.downloadGradientFor(context),
                              ),
                            ),
                            child: url == null
                                ? Icon(
                                    Icons.music_note_rounded,
                                    size: 108,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onPrimaryContainer,
                                  )
                                : ColoredBox(
                                    color: colors.surfaceContainerHighest,
                                    child: ProportionalArtwork(
                                      source: url,
                                      fallbackSource: fallbackUrl,
                                      fallback: Icon(
                                        Icons.music_note_rounded,
                                        size: 108,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onPrimaryContainer,
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
              ),
              if (canvasUrl != null)
                Positioned(
                  top: -canvasOverscan,
                  left: -canvasOverscan,
                  right: -canvasOverscan,
                  bottom: -canvasOverscan,
                  child: ClipRRect(
                    key: const ValueKey('player-canvas-viewport'),
                    borderRadius: BorderRadius.circular(borderRadius),
                    child: expanded
                        ? ShaderMask(
                            key: const ValueKey(
                              'player-bounded-artwork-video-fade',
                            ),
                            blendMode: BlendMode.dstIn,
                            shaderCallback:
                                expandedArtworkBoundedVideoFadeGradient
                                    .createShader,
                            child: ClipRect(
                              clipper: const _ArtworkVideoEdgeClipper(),
                              child: SpotifyCanvasVideo(
                                key: ValueKey('canvas-$identity'),
                                url: canvasUrl!,
                                isPlaying: isPlaying,
                                identity: identity,
                                startOffset: videoStartOffset,
                                durationHint: videoDurationHint,
                              ),
                            ),
                          )
                        : SpotifyCanvasVideo(
                            key: ValueKey('canvas-$identity'),
                            url: canvasUrl!,
                            isPlaying: isPlaying,
                            identity: identity,
                            startOffset: videoStartOffset,
                            durationHint: videoDurationHint,
                          ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ExpandedPlayerArtworkVisual extends StatelessWidget {
  const _ExpandedPlayerArtworkVisual({
    required this.source,
    required this.fallbackSource,
  });

  final String source;
  final String? fallbackSource;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fadeColor = playerPlaybackOverlayColors(context).last;

    Widget cover({required Key key}) {
      return ColoredBox(
        key: key,
        color: colors.surfaceContainerHighest,
        child: ProportionalArtwork(
          source: source,
          fallbackSource: fallbackSource,
          fallback: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: AppColors.downloadGradientFor(context),
              ),
            ),
            child: Icon(
              Icons.music_note_rounded,
              size: 108,
              color: colors.onPrimaryContainer,
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      key: const ValueKey('player-expanded-artwork'),
      child: ShaderMask(
        key: const ValueKey('player-expanded-artwork-edge-fade'),
        blendMode: BlendMode.dstIn,
        shaderCallback: expandedArtworkBoundedEdgeFadeGradient.createShader,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              key: const ValueKey('player-expanded-artwork-blur'),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Transform.scale(
                  scale: 1.16,
                  child: cover(
                    key: const ValueKey(
                      'player-expanded-artwork-blurred-image',
                    ),
                  ),
                ),
              ),
            ),
            ShaderMask(
              key: const ValueKey('player-expanded-artwork-focus-fade'),
              blendMode: BlendMode.dstIn,
              shaderCallback:
                  expandedArtworkBoundedFocusFadeGradient.createShader,
              child: cover(
                key: const ValueKey('player-expanded-artwork-focused-image'),
              ),
            ),
            DecoratedBox(
              key: const ValueKey('player-expanded-artwork-tone'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.transparent, fadeColor],
                  stops: expandedArtworkBoundedToneFadeStops,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerControls extends ConsumerWidget {
  const _PlayerControls({
    required this.snapshot,
    required this.trackTransitionsEnabled,
    required this.hasTrack,
    required this.isFavorite,
    required this.savedTrackId,
    required this.hasError,
    required this.errorText,
    required this.compact,
    required this.compactness,
    required this.metadataCompactness,
    required this.spacingCompactness,
    this.landscape = false,
    required this.maxWidth,
    required this.onOpenLyrics,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.onOpenSearch,
    required this.queueVisible,
    required this.onToggleQueue,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final bool trackTransitionsEnabled;
  final bool hasTrack;
  final bool isFavorite;
  final String? savedTrackId;
  final bool hasError;
  final String? errorText;
  final bool compact;
  final double compactness;
  final double metadataCompactness;
  final double spacingCompactness;
  final bool landscape;
  final double maxWidth;
  final VoidCallback onOpenLyrics;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final VoidCallback? onOpenSearch;
  final bool queueVisible;
  final VoidCallback onToggleQueue;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = snapshot.status == PlayerStatus.playing;
    final mobile = AppPlatform.isMobileTargetPlatform(
      Theme.of(context).platform,
    );
    final titleStyle = Theme.of(context).textTheme.titleLarge?.copyWith(
      fontSize: _playerTitleFontSize(context, metadataCompactness),
      fontWeight: FontWeight.w800,
      color: AppColors.playbackTitleFor(context),
    );
    final artistStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: _playerArtistFontSize(context, metadataCompactness),
      fontWeight: FontWeight.w600,
      color: AppColors.contentSubtitleFor(context),
    );
    final titleArtistGap = lerpDouble(6, 4, spacingCompactness)!;
    final transportSpacing = _playerTransportSpacing(
      before: mobile
          ? lerpDouble(18, 2, spacingCompactness)!
          : lerpDouble(compact ? 18 : 28, 12, compactness)!,
      after: landscape ? 0 : lerpDouble(10, 6, spacingCompactness)!,
      timelineTail: 24,
    );
    final visualIdentity = playbackVisualIdentity(
      trackId: snapshot.trackId,
      sourceUrl: snapshot.sourceUrl,
      title: snapshot.title,
      artist: snapshot.artist,
      thumbnailUrl: snapshot.thumbnailUrl,
    );

    Widget metadata() {
      if (landscape) {
        return SizedBox(
          width: double.infinity,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MarqueeText(
                      key: const ValueKey('player-track-title'),
                      snapshot.title ?? strings.noPlayback,
                      style: titleStyle,
                    ),
                    const SizedBox(height: 1),
                    InkWell(
                      key: const ValueKey('player-track-artist-action'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: onOpenArtist,
                      child: Text(
                        key: const ValueKey('player-track-artist'),
                        snapshot.artist ?? AppConstants.appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: artistStyle,
                      ),
                    ),
                  ],
                ),
              ),
              if (!snapshot.isExternal) ...[
                _PlayerFavoriteButton(
                  snapshot: snapshot,
                  isFavorite: isFavorite,
                  savedTrackId: savedTrackId,
                  strings: strings,
                ),
                _PlayerMenu(
                  snapshot: snapshot,
                  savedTrackId: savedTrackId,
                  isFavorite: isFavorite,
                  onOpenSearch: onOpenSearch,
                  onOpenArtist: onOpenArtist,
                  onOpenAlbum: onOpenAlbum,
                  strings: strings,
                ),
              ],
            ],
          ),
        );
      }
      return SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MarqueeText(
              key: const ValueKey('player-track-title'),
              snapshot.title ?? strings.noPlayback,
              style: titleStyle,
            ),
            SizedBox(
              key: const ValueKey('player-title-artist-gap'),
              height: titleArtistGap,
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: InkWell(
                    key: const ValueKey('player-track-artist-action'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: onOpenArtist,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(
                        key: const ValueKey('player-track-artist'),
                        snapshot.artist ?? AppConstants.appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: artistStyle,
                      ),
                    ),
                  ),
                ),
                if (!snapshot.isExternal) ...[
                  _PlayerFavoriteButton(
                    snapshot: snapshot,
                    isFavorite: isFavorite,
                    savedTrackId: savedTrackId,
                    strings: strings,
                  ),
                  _PlayerMenu(
                    snapshot: snapshot,
                    savedTrackId: savedTrackId,
                    isFavorite: isFavorite,
                    onOpenSearch: onOpenSearch,
                    onOpenArtist: onOpenArtist,
                    onOpenAlbum: onOpenAlbum,
                    strings: strings,
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    // The Android body is bottom-aligned so its playback actions stay close to
    // the system inset. Reserve one title line while the real text metrics are
    // measured; long titles now slide horizontally instead of wrapping.
    final stableMetadata = mobile && !landscape
        ? SizedBox(
            key: const ValueKey('player-stable-metadata'),
            width: double.infinity,
            child: Stack(
              alignment: Alignment.topLeft,
              children: [
                ExcludeSemantics(
                  child: Opacity(
                    opacity: 0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('A', maxLines: 1, style: titleStyle),
                        SizedBox(height: titleArtistGap),
                        Text('A', maxLines: 1, style: artistStyle),
                      ],
                    ),
                  ),
                ),
                metadata(),
              ],
            ),
          )
        : metadata();

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(
        key: const ValueKey('inutil-player-controls-inset'),
        padding: EdgeInsets.symmetric(
          horizontal: _playerControlsHorizontalInset(landscape),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrackChangeTransition(
              switcherKey: const ValueKey('player-metadata-track-transition'),
              identity: visualIdentity,
              enabled: trackTransitionsEnabled,
              alignment: Alignment.topLeft,
              child: stableMetadata,
            ),
            SizedBox(
              height: landscape
                  ? 0
                  : mobile
                  ? lerpDouble(22, 7, spacingCompactness)
                  : lerpDouble(compact ? 22 : 36, 14, compactness),
            ),
            _Timeline(
              spacingCompactness: spacingCompactness,
              landscape: landscape,
            ),
            SizedBox(height: transportSpacing.before),
            _PlaybackButtons(
              snapshot: snapshot,
              hasTrack: hasTrack,
              isPlaying: isPlaying,
              compact: compact,
              compactness: compactness,
              utilityGap: transportSpacing.after,
              landscape: landscape,
              onOpenLyrics: onOpenLyrics,
              queueVisible: queueVisible,
              onToggleQueue: onToggleQueue,
              strings: strings,
            ),
            if (hasError) ...[
              SizedBox(height: lerpDouble(18, 10, compactness)),
              PlayerErrorMessage(
                key: const ValueKey('player-error-message'),
                message: errorText ?? strings.playbackError,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact error surface used by the full player.
///
/// Keeping it separate also makes the three-line Android error contract easy
/// to verify without constructing the complete player and its animations.
class PlayerErrorMessage extends StatelessWidget {
  const PlayerErrorMessage({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Theme.of(context).colorScheme.error,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _PlayerFavoriteButton extends ConsumerWidget {
  const _PlayerFavoriteButton({
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.strings,
    this.appleStyle = false,
    this.compact = false,
  });

  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final AppStrings strings;
  final bool appleStyle;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasIdentity =
        (snapshot.trackId?.trim().isNotEmpty ?? false) ||
        (snapshot.sourceUrl?.trim().isNotEmpty ?? false);
    final activeColor = Theme.of(context).colorScheme.primary;
    final inactiveColor = AppColors.playbackSecondaryControlForegroundFor(
      context,
    );
    final appleIcon = PlayerActionSurface(
      key: const ValueKey('apple-player-favorite-surface'),
      child: SizedBox.square(
        dimension: compact ? 36 : 40,
        child: Center(
          child: Icon(
            isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          ),
        ),
      ),
    );
    final button = IconButton(
      key: const ValueKey('player-favorite-control'),
      tooltip: isFavorite
          ? strings.removeFromFavorites
          : strings.addToFavorites,
      color: isFavorite ? activeColor : inactiveColor,
      disabledColor: inactiveColor.withValues(alpha: 0.38),
      constraints: BoxConstraints.tightFor(
        width: compact ? 40 : 48,
        height: compact ? 40 : 48,
      ),
      padding: EdgeInsets.zero,
      iconSize: appleStyle ? (compact ? 20 : 22) : 30,
      icon: appleStyle
          ? appleIcon
          : Icon(
              isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
            ),
      onPressed: !snapshot.isExternal && hasIdentity
          ? () => unawaited(
              _toggleFavoriteForSnapshot(
                context: context,
                ref: ref,
                snapshot: snapshot,
                isFavorite: isFavorite,
                savedTrackId: savedTrackId,
                strings: strings,
              ),
            )
          : null,
    );
    if (!appleStyle) {
      return button;
    }
    return button;
  }
}

TrackInfo _shareTrackForSnapshot(
  PlayerSnapshot snapshot,
  WidgetRef ref,
  AppStrings strings, {
  required String? savedTrackId,
}) {
  final sourceUrl = snapshot.sourceUrl?.trim() ?? '';
  if (sourceUrl.isNotEmpty) {
    final canonical = ref
        .read(playerControllerProvider.notifier)
        .currentRemoteTrackFor(sourceUrl);
    if (canonical != null) {
      return canonical;
    }
  }

  final normalizedSavedTrackId = savedTrackId?.trim();
  if (normalizedSavedTrackId != null && normalizedSavedTrackId.isNotEmpty) {
    final localTracks =
        ref.read(libraryTracksProvider).value ?? const <LocalTrack>[];
    for (final localTrack in localTracks) {
      if (localTrack.id != normalizedSavedTrackId) {
        continue;
      }
      final sourceId = localTrack.sourceId?.trim();
      return TrackInfo(
        id: sourceId != null && sourceId.isNotEmpty ? sourceId : localTrack.id,
        title: localTrack.title,
        artist: localTrack.artist,
        url: localTrack.sourceUrl?.trim() ?? '',
        thumbnailUrl: localTrack.thumbnailUrl,
        catalogThumbnailUrl: localTrack.catalogThumbnailUrl,
        duration: localTrack.duration,
        album: localTrack.album,
        artists: localTrack.artists,
        artistBrowseIds: localTrack.artistBrowseIds,
        metadataSource: localTrack.metadataSource,
      );
    }
  }

  return TrackInfo(
    id: snapshot.trackId?.trim() ?? '',
    title: snapshot.title?.trim().isNotEmpty == true
        ? snapshot.title!.trim()
        : strings.noTitle,
    artist: snapshot.artist?.trim().isNotEmpty == true
        ? snapshot.artist!.trim()
        : strings.unknownArtist,
    url: sourceUrl,
    thumbnailUrl: snapshot.thumbnailUrl,
    duration: snapshot.duration,
    album: snapshot.album,
  );
}

typedef _ArtistNavigationTarget = ({
  String browseId,
  String name,
  String? seedVideoId,
});

Future<_ArtistNavigationTarget?> _resolveArtistNavigationTarget(
  PlayerSnapshot snapshot,
  WidgetRef ref,
  AppStrings strings, {
  required String? savedTrackId,
}) async {
  final track = _shareTrackForSnapshot(
    snapshot,
    ref,
    strings,
    savedTrackId: savedTrackId,
  );
  final structuredArtists = track.artists
      .map((artist) => artist.trim())
      .where((artist) => artist.isNotEmpty)
      .toList(growable: false);
  final fallbackArtist = track.artist.split(',').first.trim();
  var artistName = structuredArtists.isNotEmpty
      ? structuredArtists.first
      : fallbackArtist;
  if (artistName.isEmpty) return null;
  var browseId = track.artistBrowseIds.isEmpty
      ? null
      : track.artistBrowseIds.first?.trim();
  final link = const InutilTrackLinkCodec().tryFromTrack(track);
  final seedVideoId = link?.videoId;
  final service = ref.read(youtubeMusicSearchProvider);

  if ((browseId == null || browseId.isEmpty) &&
      seedVideoId != null &&
      service is YouTubeMusicTrackLookup) {
    try {
      final song = await (service as YouTubeMusicTrackLookup).getSong(
        seedVideoId,
      );
      if (song != null && song.artists.isNotEmpty) {
        artistName = song.artists.first.trim().isEmpty
            ? artistName
            : song.artists.first.trim();
        browseId = song.artistBrowseIds.isEmpty
            ? null
            : song.artistBrowseIds.first?.trim();
      }
    } on Object {
      // A catalog lookup is best effort; the exact-name search below can
      // still recover browse metadata for older local tracks.
    }
  }

  if (browseId == null || browseId.isEmpty) {
    try {
      final candidates = await service.searchSongs(artistName, limit: 5);
      for (final candidate in candidates) {
        for (var index = 0; index < candidate.artists.length; index += 1) {
          if (candidate.artists[index].trim().toLowerCase() !=
              artistName.toLowerCase()) {
            continue;
          }
          final candidateBrowseId = index < candidate.artistBrowseIds.length
              ? candidate.artistBrowseIds[index]?.trim()
              : null;
          if (candidateBrowseId != null && candidateBrowseId.isNotEmpty) {
            browseId = candidateBrowseId;
            break;
          }
        }
        if (browseId?.isNotEmpty == true) break;
      }
    } on Object {
      return null;
    }
  }

  if (browseId == null || browseId.isEmpty) return null;
  return (browseId: browseId, name: artistName, seedVideoId: seedVideoId);
}

typedef _AlbumNavigationTarget = ({
  String browseId,
  String title,
  String artist,
  String? thumbnailUrl,
  List<String> metadata,
});

bool _hasYouTubeMusicCatalogMetadata(TrackInfo track) {
  return track.metadataSource == TrackMetadataSource.youtubeMusic ||
      track.artistBrowseIds.any(
        (browseId) => browseId?.trim().isNotEmpty == true,
      );
}

String? _preferredAlbumTitle(String? trackAlbum, String? snapshotAlbum) {
  for (final candidate in <String?>[trackAlbum, snapshotAlbum]) {
    final normalized = candidate?.trim();
    if (normalized != null && normalized.isNotEmpty) {
      return normalized;
    }
  }
  return null;
}

String _albumNavigationKey(TrackInfo track, String? albumTitle) {
  final artistBrowseId = track.artistBrowseIds
      .whereType<String>()
      .map((value) => value.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final artistIdentity = artistBrowseId.isNotEmpty
      ? 'id:$artistBrowseId'
      : 'name:${_normalizeCatalogText(track.artists.isNotEmpty ? track.artists.first : track.artist.split(',').first)}';
  final normalizedAlbum = _normalizeCatalogText(albumTitle ?? '');
  final albumIdentity = normalizedAlbum.isNotEmpty
      ? 'album:$normalizedAlbum'
      : 'track:${track.id.trim().isNotEmpty ? track.id.trim() : track.url.trim()}';
  return '$albumIdentity\u0000$artistIdentity';
}

Future<String?> _resolveAlbumTitleForTrack({
  required TrackInfo track,
  required String? albumTitle,
  required YouTubeMusicSearch service,
}) async {
  final knownAlbum = albumTitle?.trim();
  if (knownAlbum != null && knownAlbum.isNotEmpty) {
    return knownAlbum;
  }

  final primaryArtist = track.artists
      .map((artist) => artist.trim())
      .firstWhere(
        (artist) => artist.isNotEmpty,
        orElse: () => track.artist.split(',').first.trim(),
      );
  final queryParts = <String>[track.title.trim(), primaryArtist]
    ..removeWhere((part) => part.isEmpty);
  if (queryParts.isEmpty) return null;

  final candidates = await service.searchSongs(queryParts.join(' '), limit: 10);
  InnerTubeSong? selected;
  final videoId = track.id.trim();
  if (videoId.isNotEmpty) {
    for (final candidate in candidates) {
      if (candidate.videoId == videoId) {
        selected = candidate;
        break;
      }
    }
  }

  if (selected == null) {
    final expectedTitle = _normalizeCatalogText(track.title);
    final expectedArtists = <String>{
      for (final artist in track.artists) _normalizeCatalogText(artist),
      for (final artist in track.artist.split(','))
        _normalizeCatalogText(artist),
    }..removeWhere((artist) => artist.isEmpty);
    final exactMatches = candidates
        .where((candidate) {
          if (_normalizeCatalogText(candidate.title) != expectedTitle) {
            return false;
          }
          return candidate.artists.any(
            (artist) => expectedArtists.contains(_normalizeCatalogText(artist)),
          );
        })
        .toList(growable: false);
    if (exactMatches.length == 1) {
      selected = exactMatches.single;
    }
  }

  final resolvedAlbum = selected?.album?.trim();
  return resolvedAlbum == null || resolvedAlbum.isEmpty ? null : resolvedAlbum;
}

Future<_AlbumNavigationTarget?> _resolveAlbumNavigationTarget({
  required TrackInfo track,
  required String? albumTitle,
  required YouTubeMusicSearch service,
}) async {
  final directBrowseId = track.albumBrowseId?.trim();
  final directTitle = albumTitle?.trim();
  if (directBrowseId != null &&
      directTitle != null &&
      directTitle.isNotEmpty &&
      _isValidAlbumBrowseId(directBrowseId)) {
    return (
      browseId: directBrowseId,
      title: directTitle,
      artist: track.artist.trim(),
      thumbnailUrl: track.catalogThumbnailUrl ?? track.thumbnailUrl,
      metadata: const <String>[],
    );
  }

  var resolvedAlbumTitle = directTitle;
  final videoId = const InutilTrackLinkCodec().tryFromTrack(track)?.videoId;
  if (videoId != null && service is YouTubeMusicRelated) {
    final page = await (service as YouTubeMusicRelated).getNext(
      videoId,
      radio: false,
      limit: 20,
    );
    InnerTubeSong? exactSong;
    for (final song in page.songs) {
      if (song.videoId == videoId) {
        exactSong = song;
        break;
      }
    }
    if (exactSong != null) {
      final browseId = exactSong.albumBrowseId?.trim();
      final title = exactSong.album?.trim();
      if (browseId != null &&
          title != null &&
          title.isNotEmpty &&
          _isValidAlbumBrowseId(browseId)) {
        return (
          browseId: browseId,
          title: title,
          artist: exactSong.artist.trim().isNotEmpty
              ? exactSong.artist.trim()
              : track.artist.trim(),
          thumbnailUrl:
              exactSong.thumbnailUrl ??
              track.catalogThumbnailUrl ??
              track.thumbnailUrl,
          metadata: const <String>[],
        );
      }
      if (resolvedAlbumTitle == null || resolvedAlbumTitle.isEmpty) {
        resolvedAlbumTitle = title;
      }
    }
  }

  resolvedAlbumTitle ??= await _resolveAlbumTitleForTrack(
    track: track,
    albumTitle: albumTitle,
    service: service,
  );
  if (resolvedAlbumTitle == null) {
    return null;
  }
  if (service is! YouTubeMusicCatalogSearch) {
    return null;
  }
  final expectedTitle = _normalizeCatalogText(resolvedAlbumTitle);
  if (expectedTitle.isEmpty) {
    return null;
  }
  final expectedArtists = <String>{
    for (final artist in track.artists) _normalizeCatalogText(artist),
    for (final artist in track.artist.split(',')) _normalizeCatalogText(artist),
  }..removeWhere((artist) => artist.isEmpty);
  final primaryArtist = track.artists
      .map((artist) => artist.trim())
      .firstWhere(
        (artist) => artist.isNotEmpty,
        orElse: () => track.artist.split(',').first.trim(),
      );
  final query = primaryArtist.isEmpty
      ? resolvedAlbumTitle
      : '$resolvedAlbumTitle $primaryArtist';
  final results = await (service as YouTubeMusicCatalogSearch).searchAlbums(
    query,
    limit: 10,
  );
  final exactTitleMatches = results
      .where((album) {
        return _isValidAlbumBrowseId(album.browseId) &&
            _normalizeCatalogText(album.title) == expectedTitle;
      })
      .toList(growable: false);
  if (exactTitleMatches.isEmpty) {
    return null;
  }

  InnerTubeAlbum? selected;
  for (final album in exactTitleMatches) {
    if (album.artists.any(
      (artist) => expectedArtists.contains(_normalizeCatalogText(artist)),
    )) {
      selected = album;
      break;
    }
  }
  selected ??= exactTitleMatches.length == 1 ? exactTitleMatches.single : null;
  if (selected == null) {
    return null;
  }

  final resolvedArtist = selected.artist.trim().isNotEmpty
      ? selected.artist.trim()
      : track.artist.trim();
  final metadata = <String>[
    ?selected.type?.trim(),
    ?selected.year?.trim(),
  ].where((value) => value.isNotEmpty).toList(growable: false);
  return (
    browseId: selected.browseId.trim(),
    title: selected.title.trim(),
    artist: resolvedArtist,
    thumbnailUrl: selected.thumbnailUrl ?? track.thumbnailUrl,
    metadata: List<String>.unmodifiable(metadata),
  );
}

bool _isValidAlbumBrowseId(String value) =>
    RegExp(r'^MPRE[A-Za-z0-9_-]{1,200}$').hasMatch(value.trim());

String _normalizeCatalogText(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'[\s\-–—_:·]+'), ' ').trim();

Future<void> _shareTrack({
  required BuildContext context,
  required WidgetRef ref,
  required TrackInfo track,
  required AppStrings strings,
}) async {
  final origin = sharePositionOriginForContext(context);

  try {
    await ref
        .read(trackShareServiceProvider)
        .shareTrack(
          track,
          message: strings.shareSongMessage(track.title, track.artist),
          title: strings.shareSongTitle,
          sharePositionOrigin: origin,
        );
  } catch (_) {
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(strings.shareFailed)));
  }
}

class _PlaybackButtons extends ConsumerWidget {
  const _PlaybackButtons({
    required this.snapshot,
    required this.hasTrack,
    required this.isPlaying,
    required this.compact,
    required this.compactness,
    required this.utilityGap,
    this.landscape = false,
    required this.onOpenLyrics,
    required this.queueVisible,
    required this.onToggleQueue,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final bool hasTrack;
  final bool isPlaying;
  final bool compact;
  final double compactness;
  final double utilityGap;
  final bool landscape;
  final VoidCallback onOpenLyrics;
  final bool queueVisible;
  final VoidCallback onToggleQueue;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeColor = Theme.of(context).colorScheme.primary;
    final controlColor = AppColors.playbackControlForegroundFor(context);
    final inactiveColor = AppColors.playbackSecondaryControlForegroundFor(
      context,
    );
    return LayoutBuilder(
      key: const ValueKey('player-playback-controls'),
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final mobile = AppPlatform.isMobileTargetPlatform(
          Theme.of(context).platform,
        );
        // Include the shared controls inset when choosing the compact row,
        // so 384/390 dp phones retain their evenly spaced transport controls.
        final mobileSizingWidth = math.min(
          width,
          math.max(0.0, MediaQuery.sizeOf(context).width - 40.0),
        );
        final sizingWidth = mobile ? mobileSizingWidth : width;
        final narrowSizing = sizingWidth < 360;
        final tightlyPacked = width < (mobile ? 340 : 360);
        final veryNarrow = sizingWidth < 300;
        final tightLandscape = landscape && width < 340;
        // Keep five 48 dp targets after adding the shared horizontal inset.
        // On narrow portrait phones, reclaim the extra transport growth
        // instead of letting FittedBox shrink every hit area below 48 dp.
        final compactPortraitTransport = mobile && !landscape && width < 280;
        final roomy = sizingWidth >= 420 || !compact;
        final regularSmallButtonSize = (sizingWidth * 0.105).clamp(
          48.0,
          compact ? 52.0 : 56.0,
        );
        final compactSmallButtonSize = (sizingWidth * 0.09).clamp(48.0, 50.0);
        final smallButtonSize = lerpDouble(
          regularSmallButtonSize,
          compactSmallButtonSize,
          compactness,
        )!;
        final regularSideButtonSize = (sizingWidth * 0.145).clamp(
          roomy ? 56.0 : 44.0,
          compact ? 62.0 : 72.0,
        );
        final compactSideButtonSize = (sizingWidth * 0.115).clamp(48.0, 54.0);
        final sideButtonSize = lerpDouble(
          regularSideButtonSize,
          compactSideButtonSize,
          compactness,
        )!;
        final regularPlaySize = (sizingWidth * 0.22).clamp(
          roomy ? 74.0 : 64.0,
          compact ? 88.0 : 104.0,
        );
        final compactPlaySize = (sizingWidth * 0.17).clamp(68.0, 78.0);
        final playSize = lerpDouble(
          regularPlaySize,
          compactPlaySize,
          compactness,
        )!;
        final secondarySideButtonSize = (sideButtonSize - 4.0).clamp(
          48.0,
          66.0,
        );
        final secondarySideIconSize = (secondarySideButtonSize * 0.72).clamp(
          28.0,
          50.0,
        );
        final secondaryControlSize = mobile && !veryNarrow
            ? narrowSizing
                  ? 50.0
                  : (secondarySideButtonSize + 2.0).clamp(50.0, 68.0)
            : narrowSizing
            ? smallButtonSize.clamp(48.0, 50.0)
            : secondarySideButtonSize;
        final secondaryControlIconSize = mobile && !veryNarrow
            ? narrowSizing
                  ? 34.0
                  : (secondarySideIconSize + 2.0).clamp(30.0, 52.0)
            : narrowSizing
            ? (secondaryControlSize * 0.68).clamp(28.0, 34.0)
            : secondarySideIconSize;
        final sideButtonGrowth = mobile && !veryNarrow ? 6.0 : 4.0;
        final largerSideButtonSize = tightLandscape || compactPortraitTransport
            ? 48.0
            : (sideButtonSize + sideButtonGrowth).clamp(52.0, 76.0);
        final largerSideIconSize = tightLandscape
            ? 38.0
            : (largerSideButtonSize * 0.84).clamp(38.0, 58.0);
        final enlargedPlaySize = tightLandscape
            ? 68.0
            : compactPortraitTransport
            ? 64.0
            : (playSize + 6.0).clamp(
                roomy ? 84.0 : 76.0,
                compact ? 94.0 : 116.0,
              );
        final enlargedPlayIconSize = tightLandscape
            ? (isPlaying ? 54.0 : 60.0)
            : mobile
            ? isPlaying
                  ? (enlargedPlaySize * 0.80).clamp(58.0, 76.0)
                  : (enlargedPlaySize * 0.92).clamp(68.0, 88.0)
            : isPlaying
            ? (enlargedPlaySize * 0.76).clamp(56.0, 88.0)
            : (enlargedPlaySize * 0.88).clamp(64.0, 104.0);
        final centerGap = tightLandscape
            ? 0.0
            : veryNarrow
            ? 2.0
            : tightlyPacked
            ? 6.0
            : (width * 0.04).clamp(12.0, 34.0);
        final edgeGap = tightLandscape
            ? 0.0
            : veryNarrow
            ? 0.0
            : tightlyPacked
            ? 6.0
            : (width * 0.025).clamp(10.0, 18.0);
        final shuffleButton = _ControlButton(
          key: const ValueKey('player-shuffle-control'),
          size: secondaryControlSize,
          tooltip: snapshot.shuffleEnabled
              ? strings.deactivateShuffle
              : strings.activateShuffle,
          iconSize: secondaryControlIconSize,
          color: snapshot.shuffleEnabled ? activeColor : inactiveColor,
          icon: Icons.shuffle_rounded,
          onPressed: hasTrack
              ? () =>
                    ref.read(playerControllerProvider.notifier).toggleShuffle()
              : null,
        );
        final repeatButton = _ControlButton(
          key: const ValueKey('player-repeat-control'),
          size: secondaryControlSize,
          tooltip: switch (snapshot.repeatMode) {
            PlaybackRepeatMode.off => strings.repeatQueue,
            PlaybackRepeatMode.all => strings.repeatOne,
            PlaybackRepeatMode.one => strings.disableRepeat,
          },
          iconSize: secondaryControlIconSize,
          color: snapshot.repeatMode == PlaybackRepeatMode.off
              ? inactiveColor
              : activeColor,
          icon: snapshot.repeatMode == PlaybackRepeatMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          onPressed: hasTrack
              ? () => ref
                    .read(playerControllerProvider.notifier)
                    .cycleRepeatMode()
              : null,
        );
        final previousButton = _ControlButton(
          key: const ValueKey('player-previous-control'),
          size: largerSideButtonSize,
          tooltip: strings.previous,
          iconSize: largerSideIconSize,
          color: controlColor,
          icon: Icons.skip_previous_rounded,
          onPressed: hasTrack
              ? () => ref.read(playerControllerProvider.notifier).playPrevious()
              : null,
        );
        final primaryButton = SizedBox(
          width: enlargedPlaySize,
          height: enlargedPlaySize,
          child: IconButton(
            key: const ValueKey('player-primary-control'),
            tooltip: isPlaying ? strings.pause : strings.play,
            style: IconButton.styleFrom(
              backgroundColor: Colors.transparent,
              disabledBackgroundColor: Colors.transparent,
            ),
            color: controlColor,
            disabledColor: controlColor.withValues(alpha: 0.38),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tight(Size.square(enlargedPlaySize)),
            iconSize: enlargedPlayIconSize,
            icon: Transform.translate(
              offset: isPlaying ? Offset.zero : Offset(mobile ? 1.25 : 1.5, 0),
              transformHitTests: false,
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
            ),
            onPressed: hasTrack
                ? () => ref
                      .read(playerControllerProvider.notifier)
                      .togglePlayPause()
                : null,
          ),
        );
        final nextButton = _ControlButton(
          key: const ValueKey('player-next-control'),
          size: largerSideButtonSize,
          tooltip: strings.next,
          iconSize: largerSideIconSize,
          color: controlColor,
          icon: Icons.skip_next_rounded,
          onPressed: hasTrack
              ? () => ref.read(playerControllerProvider.notifier).playNext()
              : null,
        );
        final centerButtons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            previousButton,
            SizedBox(width: centerGap),
            primaryButton,
            SizedBox(width: centerGap),
            nextButton,
          ],
        );
        final utilitySizes = _playerUtilitySizes(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    shuffleButton,
                    SizedBox(width: edgeGap),
                    centerButtons,
                    SizedBox(width: edgeGap),
                    repeatButton,
                  ],
                ),
              ),
            ),
            SizedBox(height: utilityGap),
            _PlayerUtilityControls(
              snapshot: snapshot,
              hasTrack: hasTrack,
              queueVisible: queueVisible,
              onToggleQueue: onToggleQueue,
              onOpenLyrics: onOpenLyrics,
              strings: strings,
              size: utilitySizes.buttonSize,
              iconSize: utilitySizes.iconSize,
              color: controlColor,
            ),
          ],
        );
      },
    );
  }
}

class _PlayerUtilityControls extends ConsumerWidget {
  const _PlayerUtilityControls({
    required this.snapshot,
    required this.hasTrack,
    required this.queueVisible,
    required this.onToggleQueue,
    required this.onOpenLyrics,
    required this.strings,
    required this.size,
    required this.iconSize,
    required this.color,
    this.showCapsule = true,
  });

  final PlayerSnapshot snapshot;
  final bool hasTrack;
  final bool queueVisible;
  final VoidCallback onToggleQueue;
  final VoidCallback onOpenLyrics;
  final AppStrings strings;
  final double size;
  final double iconSize;
  final Color color;
  final bool showCapsule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controls = LayoutBuilder(
      key: const ValueKey('player-utility-controls'),
      builder: (context, constraints) {
        final buttonSize = math.max(
          0.0,
          math.min(size, (constraints.maxWidth - 8) / 4),
        );
        final utilityIconSize = math.min(iconSize, buttonSize * 0.7);
        final mobile = AppPlatform.isMobileTargetPlatform(
          Theme.of(context).platform,
        );
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _ControlButton(
              key: const ValueKey('player-lyrics-control'),
              size: buttonSize,
              tooltip: strings.lyrics,
              iconSize: utilityIconSize,
              color: color,
              icon: Icons.format_quote_rounded,
              customIcon: const PlayerLyricsIcon(),
              onPressed: hasTrack ? onOpenLyrics : null,
            ),
            _VolumeButton(
              key: const ValueKey('player-volume-control'),
              snapshot: snapshot,
              size: buttonSize,
              tooltip: strings.volume,
              iconSize: utilityIconSize * appVolumeIconScale,
              color: color,
            ),
            _ControlButton(
              key: const ValueKey('player-audio-output-control'),
              size: buttonSize,
              tooltip: mobile ? strings.audioOutput : strings.playerAudioOutput,
              iconSize: utilityIconSize,
              color: color,
              icon: Icons.speaker_rounded,
              onPressed: () => unawaited(showAudioOutputPicker(context, ref)),
            ),
            _ControlButton(
              key: const ValueKey('player-queue-toggle'),
              size: buttonSize,
              tooltip: strings.playbackQueue,
              iconSize: utilityIconSize,
              color: queueVisible
                  ? Theme.of(context).colorScheme.primary
                  : color,
              icon: Icons.format_list_bulleted_rounded,
              onPressed: onToggleQueue,
            ),
          ],
        );
      },
    );
    return showCapsule
        ? PlayerControlsCapsule(
            key: const ValueKey('player-utility-capsule'),
            child: controls,
          )
        : controls;
  }
}

class _VolumeButton extends ConsumerStatefulWidget {
  const _VolumeButton({
    required this.snapshot,
    required this.size,
    required this.tooltip,
    required this.iconSize,
    required this.color,
    super.key,
  });

  final PlayerSnapshot snapshot;
  final double size;
  final String tooltip;
  final double iconSize;
  final Color color;

  @override
  ConsumerState<_VolumeButton> createState() => _VolumeButtonState();
}

class _VolumeButtonState extends ConsumerState<_VolumeButton> {
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _overlayController = OverlayPortalController();

  void _togglePopover() {
    _overlayController.toggle();
  }

  void _hidePopover() {
    if (_overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final surroundingTheme = _PlayerSurroundingTheme.maybeOf(context);
    return OverlayPortal(
      controller: _overlayController,
      overlayChildBuilder: (context) {
        final viewportWidth = MediaQuery.sizeOf(context).width;
        final popoverWidth = math.min(244.0, viewportWidth - 32);
        final target = this.context.findRenderObject();
        var horizontalOffset = -4.0;
        if (target is RenderBox && target.hasSize) {
          final targetRight = target
              .localToGlobal(Offset(target.size.width, 0))
              .dx;
          final left = (targetRight - popoverWidth - 4).clamp(
            16.0,
            viewportWidth - popoverWidth - 16,
          );
          horizontalOffset = left + popoverWidth - targetRight;
        }
        final popover = Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _hidePopover,
              ),
            ),
            CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.centerRight,
              followerAnchor: Alignment.centerRight,
              offset: Offset(horizontalOffset, 0),
              child: _VolumePopover(onClose: _hidePopover),
            ),
          ],
        );
        if (surroundingTheme == null) {
          return popover;
        }
        return Theme(data: surroundingTheme, child: popover);
      },
      child: CompositedTransformTarget(
        link: _layerLink,
        child: _ControlButton(
          size: widget.size,
          tooltip: widget.tooltip,
          iconSize: widget.iconSize,
          color: widget.color,
          icon: _volumeIcon(widget.snapshot.volume),
          onPressed: _togglePopover,
        ),
      ),
    );
  }
}

class _VolumePopover extends ConsumerWidget {
  const _VolumePopover({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final volume = ref.watch(
      playerControllerProvider.select(
        (player) => (player.value?.volume ?? 1).clamp(0.0, 1.0).toDouble(),
      ),
    );
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final liquidGlass = surfaceMode.isLiquidGlass;
    final menuBackground = AppColors.menuBackgroundFor(context);
    final menuForeground = AppColors.menuForegroundFor(context);
    final menuIcon = AppColors.menuIconFor(context);
    final menuBorder = AppColors.menuBorderFor(context);
    final menuInactiveSlider = AppColors.menuInactiveSliderFor(context);
    final accent = AppColors.downloadAccentFor(context);

    final popover = Container(
      key: const ValueKey('volume-popover'),
      width: math.min(244.0, MediaQuery.sizeOf(context).width - 32),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        gradient: liquidGlass
            ? null
            : AppColors.glassSurfaceGradientFor(
                context,
                baseColor: menuBackground,
                intensity: 0.82,
              ),
        borderRadius: BorderRadius.circular(14),
        border: liquidGlass ? null : Border.all(color: menuBorder),
      ),
      child: Semantics(
        key: const ValueKey('volume-popover-semantics'),
        container: true,
        onDismiss: onClose,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Icon(
                _volumeIcon(volume),
                color: menuIcon,
                size: 19 * appVolumeIconScale,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    activeTrackColor: accent,
                    inactiveTrackColor: menuInactiveSlider,
                    thumbColor: accent,
                    overlayColor: accent.withValues(alpha: 0.14),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 13,
                    ),
                  ),
                  child: Slider(
                    value: volume,
                    semanticFormatterCallback: (value) =>
                        '${strings.volume} ${(value * 100).round()}%',
                    onChanged: (value) => unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          .setVolume(value),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 38,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    key: const ValueKey('volume-popover-percentage'),
                    '${(volume * 100).round()}%',
                    maxLines: 1,
                    style: TextStyle(
                      color: menuForeground,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final roundedPopover = liquidGlass
        ? LiquidGlassSurface(
            key: const ValueKey('volume-popover-liquid-glass'),
            borderRadius: BorderRadius.circular(14),
            blurSigma: 8,
            intensity: 1,
            edgeTreatment: LiquidGlassEdgeTreatment.perimeter,
            child: popover,
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: surfaceMode.usesBackdrop
                ? BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: popover,
                  )
                : popover,
          );

    return DecoratedBox(
      key: const ValueKey('volume-popover-shadow'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        // LiquidGlassSurface paints its own shape-aware exterior shadow.
        // Preserve this legacy shadow only for the non-liquid treatments.
        boxShadow: liquidGlass
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: Theme.of(context).brightness == Brightness.dark
                        ? 0.38
                        : 0.2,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Material(color: Colors.transparent, child: roundedPopover),
    );
  }
}

IconData _volumeIcon(double volume) {
  if (volume <= 0.001) {
    return Icons.volume_off_rounded;
  }
  if (volume < 0.5) {
    return Icons.volume_down_rounded;
  }
  return Icons.volume_up_rounded;
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.size,
    required this.tooltip,
    required this.iconSize,
    required this.color,
    required this.icon,
    required this.onPressed,
    this.customIcon,
    super.key,
  });

  final double size;
  final String tooltip;
  final double iconSize;
  final Color color;
  final IconData icon;
  final VoidCallback? onPressed;
  final Widget? customIcon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tight(Size.square(size)),
        iconSize: iconSize,
        color: color,
        icon: customIcon ?? Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

class _PlayerMenu extends ConsumerWidget {
  const _PlayerMenu({
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.onOpenSearch,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.strings,
    this.appleStyle = false,
    this.compact = false,
  });

  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final AppStrings strings;
  final bool appleStyle;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackTheme = Theme.of(context);
    final playbackIconColor = AppColors.playbackControlForegroundFor(context);
    final sourceUrl = snapshot.sourceUrl;
    final downloadTask = ref.watch(
      downloadControllerProvider.select(
        (tasks) => sourceUrl == null ? null : tasks[sourceUrl],
      ),
    );
    final canCancelDownload = downloadTask?.isCancellable == true;
    final shareTrack = !snapshot.isExternal
        ? _shareTrackForSnapshot(
            snapshot,
            ref,
            strings,
            savedTrackId: savedTrackId,
          )
        : null;
    final shareService = ref.read(trackShareServiceProvider);
    final canShare = shareTrack != null && shareService.canShare(shareTrack);
    final canShareMoment =
        ref.watch(momentClipExportServiceProvider).isSupported &&
        snapshot.trackId != null;
    Widget buildButton(BuildContext actionContext) {
      final appleIcon = PlayerActionSurface(
        key: const ValueKey('apple-player-menu-surface'),
        child: SizedBox.square(
          dimension: compact ? 36 : 40,
          child: Center(
            child: Icon(Icons.more_horiz_rounded, size: compact ? 20 : 22),
          ),
        ),
      );
      return Theme(
        data: playbackTheme,
        child: IconButton(
          key: const ValueKey('player-menu-control'),
          tooltip: strings.moreOptions,
          padding: EdgeInsets.zero,
          style: appleStyle
              ? IconButton.styleFrom(
                  fixedSize: Size.square(compact ? 40 : 48),
                  padding: EdgeInsets.zero,
                )
              : null,
          color: playbackIconColor,
          icon: appleStyle
              ? appleIcon
              : const Icon(Icons.more_vert_rounded, size: 34),
          onPressed: snapshot.trackId == null
              ? null
              : () async {
                  final activeMemory = ref.read(activeTrackEchoMemoryProvider);
                  final currentVisualMode =
                      ref
                          .read(settingsControllerProvider)
                          .value
                          ?.visualBackdropMode ??
                      PlayerVisualBackdropMode.videoCanvas;
                  final value = await showPlaybackMenuBottomSheet<String>(
                    context: actionContext,
                    builder: (_) => _PlayerOptionsMenu(
                      strings: strings,
                      visualBackdropMode: currentVisualMode,
                      supportsRemoteVideo:
                          AppPlatform.supportsRemoteArtworkVideo ||
                          AppPlatform.isFlutterTest,
                      canShare: canShare,
                      canShareMoment: canShareMoment,
                      hasEchoMemory: activeMemory != null,
                      canFindVersions: (snapshot.title ?? '').trim().isNotEmpty,
                      canOpenArtist: onOpenArtist != null,
                      canOpenAlbum: onOpenAlbum != null,
                      canDownload:
                          snapshot.isRemote && snapshot.sourceUrl != null,
                      canCancelDownload: canCancelDownload,
                      isFavorite: isFavorite,
                    ),
                  );
                  // Keep the original player context: the menu has already closed
                  // before navigation, the playlist picker or the native share sheet.
                  if (value == null || !actionContext.mounted) return;
                  switch (value) {
                    case 'visual-mode:canvas':
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualBackdropMode(
                              PlayerVisualBackdropMode.videoCanvas,
                            ),
                      );
                      return;
                    case 'visual-mode:animated':
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualBackdropMode(
                              PlayerVisualBackdropMode.appleAnimatedArtwork,
                            ),
                      );
                      return;
                    case 'visual-mode:hd':
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualBackdropMode(
                              PlayerVisualBackdropMode.staticCover,
                            ),
                      );
                      return;
                    case 'share':
                      if (shareTrack != null) {
                        unawaited(
                          _shareTrack(
                            context: actionContext,
                            ref: ref,
                            track: shareTrack,
                            strings: strings,
                          ),
                        );
                      }
                      return;
                    case 'share-moment':
                      unawaited(
                        _openShareMomentFromPlayer(
                          context: actionContext,
                          ref: ref,
                          snapshot: snapshot,
                        ),
                      );
                      return;
                    case 'echo-memory':
                      const codec = InutilTrackLinkCodec();
                      final trackKey =
                          codec.extractVideoId(snapshot.sourceUrl ?? '') ??
                          codec.extractVideoId(snapshot.trackId ?? '') ??
                          snapshot.trackId ??
                          '';
                      unawaited(
                        EchoMemoryEditorSheet.show(
                          actionContext,
                          trackKey: trackKey,
                          trackTitle: snapshot.title ?? 'Canción',
                          trackArtist: snapshot.artist ?? 'Inutix Music',
                          trackThumbnailUrl: snapshot.thumbnailUrl,
                          existing: activeMemory,
                        ),
                      );
                      return;
                    case 'versions':
                      const codec = InutilTrackLinkCodec();
                      final currentVideoId =
                          codec.extractVideoId(snapshot.sourceUrl ?? '') ??
                          codec.extractVideoId(snapshot.trackId ?? '');
                      unawaited(
                        TrackVersionsSheet.show(
                          actionContext,
                          title: snapshot.title ?? '',
                          artist: snapshot.artist ?? '',
                          currentVideoId: currentVideoId,
                        ),
                      );
                      return;
                    case 'listening-room':
                      unawaited(ListeningRoomSheet.show(actionContext));
                      return;
                    case 'audio-output':
                      unawaited(showAudioOutputPicker(actionContext, ref));
                      return;
                    case 'sleep-timer':
                      unawaited(InutilSleepTimerSheet.show(actionContext));
                      return;
                    case 'audio-effects':
                      unawaited(InutilAudioEffectsSheet.show(actionContext));
                      return;
                    case 'cast':
                      unawaited(showCastDevicesMenu(actionContext));
                      return;
                    case 'download':
                      unawaited(_downloadCurrent(actionContext, ref));
                      return;
                    case 'playlist':
                      unawaited(_showPlaylistPicker(actionContext, ref));
                      return;
                    case 'favorite':
                      unawaited(
                        _toggleFavoriteForSnapshot(
                          context: actionContext,
                          ref: ref,
                          snapshot: snapshot,
                          isFavorite: isFavorite,
                          savedTrackId: savedTrackId,
                          strings: strings,
                        ),
                      );
                      return;
                    case 'artist':
                      onOpenArtist?.call();
                      return;
                    case 'album':
                      onOpenAlbum?.call();
                      return;
                  }
                },
        ),
      );
    }

    final surroundingTheme = _PlayerSurroundingTheme.maybeOf(context);
    final Widget menuButton = surroundingTheme == null
        ? buildButton(context)
        : Theme(
            data: surroundingTheme,
            child: Builder(builder: buildButton),
          );
    return InutixGuideAnchorTarget(
      id: InutixGuideAnchors.playerMenuId,
      child: menuButton,
    );
  }

  Future<void> _downloadCurrent(BuildContext context, WidgetRef ref) async {
    final sourceUrl = snapshot.sourceUrl;
    if (sourceUrl == null || sourceUrl.trim().isEmpty) {
      return;
    }

    final controller = ref.read(downloadControllerProvider.notifier);
    final cancelling =
        ref.read(downloadControllerProvider)[sourceUrl]?.isCancellable == true;
    try {
      if (cancelling) {
        await controller.cancelDownload(sourceUrl);
      } else {
        await controller.downloadAudio(_trackInfoFromSnapshot(sourceUrl, ref));
      }
    } catch (_) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(strings.downloadQueueFailed)));
      return;
    }
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            cancelling ? strings.downloadCancelled : strings.downloadQueued,
          ),
        ),
      );
  }

  Future<void> _showPlaylistPicker(BuildContext context, WidgetRef ref) async {
    final currentTrackId = snapshot.trackId;
    if (currentTrackId == null || currentTrackId.trim().isEmpty) {
      return;
    }

    final playlists = (await ref.read(
      playlistsControllerProvider.future,
    )).where((playlist) => !playlist.isFavorites).toList(growable: false);
    if (!context.mounted) {
      return;
    }
    if (playlists.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.createPlaylistFirst)));
      return;
    }

    final localTracks = await ref
        .read(libraryRepositoryProvider)
        .getLocalTracks();
    final catalogPlaylists = await ref.read(catalogPlaylistsProvider.future);
    if (!context.mounted) {
      return;
    }

    final playlistId = await showAppDialog<String>(
      context: context,
      builder: (context) {
        return PlaylistPickerDialog(
          title: strings.choosePlaylist,
          playlists: playlists,
          tracks: localTracks,
          catalogPlaylists: catalogPlaylists,
        );
      },
    );
    if (playlistId == null || !context.mounted) {
      return;
    }

    if (snapshot.isRemote) {
      final sourceUrl = snapshot.sourceUrl;
      if (sourceUrl == null || sourceUrl.trim().isEmpty) {
        return;
      }
      try {
        final added = await ref
            .read(playlistsControllerProvider.notifier)
            .addRemoteTrackToPlaylist(
              playlistId,
              _trackInfoFromSnapshot(sourceUrl, ref),
            );
        if (added == null) {
          return;
        }
      } catch (error) {
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(error.toString())));
        return;
      }
      if (!context.mounted) {
        return;
      }
    } else {
      await ref
          .read(playlistsControllerProvider.notifier)
          .addTrackToPlaylist(playlistId, currentTrackId);
    }
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(strings.songAddedToPlaylist)));
  }

  TrackInfo _trackInfoFromSnapshot(String sourceUrl, WidgetRef ref) {
    final canonical = ref
        .read(playerControllerProvider.notifier)
        .currentRemoteTrackFor(sourceUrl);
    if (canonical != null) {
      return canonical;
    }
    return TrackInfo(
      id: snapshot.trackId ?? sourceUrl,
      title: snapshot.title ?? strings.noTitle,
      artist: snapshot.artist ?? strings.unknownArtist,
      url: sourceUrl,
      thumbnailUrl: snapshot.thumbnailUrl,
      duration: snapshot.duration,
      album: snapshot.album,
    );
  }
}

class _PlayerOptionsMenu extends StatelessWidget {
  const _PlayerOptionsMenu({
    required this.strings,
    required this.visualBackdropMode,
    required this.supportsRemoteVideo,
    required this.canShare,
    required this.canShareMoment,
    this.hasEchoMemory = false,
    this.canFindVersions = false,
    required this.canOpenArtist,
    required this.canOpenAlbum,
    required this.canDownload,
    required this.canCancelDownload,
    required this.isFavorite,
  });

  final AppStrings strings;
  final PlayerVisualBackdropMode visualBackdropMode;
  final bool supportsRemoteVideo;
  final bool canShare;
  final bool canShareMoment;
  final bool hasEchoMemory;
  final bool canFindVersions;
  final bool canOpenArtist;
  final bool canOpenAlbum;
  final bool canDownload;
  final bool canCancelDownload;
  final bool isFavorite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = AppColors.menuForegroundFor(context);
    final iconColor = AppColors.menuIconFor(context);
    final isCanvasSelected =
        visualBackdropMode == PlayerVisualBackdropMode.videoCanvas;
    final isAnimatedSelected =
        visualBackdropMode == PlayerVisualBackdropMode.appleAnimatedArtwork;
    final isHdSelected = !isCanvasSelected && !isAnimatedSelected;

    Widget visualPill({
      required String key,
      required String value,
      required IconData icon,
      required String label,
      required bool selected,
      required bool enabled,
    }) {
      final bg = selected
          ? scheme.primary
          : foreground.withValues(alpha: 0.08);
      final fg = selected
          ? scheme.onPrimary
          : foreground.withValues(alpha: enabled ? 0.86 : 0.35);
      return Expanded(
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(key),
            onTap: enabled ? () => Navigator.of(context).pop(value) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget action({
      required String key,
      required String value,
      required IconData icon,
      required String label,
      bool enabled = true,
      Color? color,
    }) => ListTile(
      key: ValueKey(key),
      enabled: enabled,
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 24,
      horizontalTitleGap: 12,
      leading: Icon(
        icon,
        color: enabled ? color ?? iconColor : iconColor.withValues(alpha: .38),
      ),
      title: Text(
        label,
        style: TextStyle(
          color: enabled ? foreground : foreground.withValues(alpha: .38),
        ),
      ),
      onTap: enabled ? () => Navigator.of(context).pop(value) : null,
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('player-options-menu'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.moreOptions,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: foreground,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('player-options-close'),
                  tooltip: strings.close,
                  color: foreground,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              strings.playerMenuVisualModeTitle,
              style: theme.textTheme.labelMedium?.copyWith(
                color: foreground.withValues(alpha: 0.65),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              key: const ValueKey('player-menu-visual-mode-strip'),
              children: [
                visualPill(
                  key: 'player-menu-visual-canvas',
                  value: 'visual-mode:canvas',
                  icon: Icons.movie_filter_rounded,
                  label: strings.playerMenuModeCanvas,
                  selected: isCanvasSelected,
                  enabled: supportsRemoteVideo,
                ),
                const SizedBox(width: 8),
                visualPill(
                  key: 'player-menu-visual-animated',
                  value: 'visual-mode:animated',
                  icon: Icons.auto_awesome_rounded,
                  label: strings.playerMenuModeAnimated,
                  selected: isAnimatedSelected,
                  enabled: supportsRemoteVideo,
                ),
                const SizedBox(width: 8),
                visualPill(
                  key: 'player-menu-visual-hd',
                  value: 'visual-mode:hd',
                  icon: Icons.hd_rounded,
                  label: strings.playerMenuModeHdCover,
                  selected: isHdSelected,
                  enabled: true,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: foreground.withValues(alpha: 0.10)),
            const SizedBox(height: 6),
            if (AppPlatform.isMobileTargetPlatform(
              Theme.of(context).platform,
            )) ...[
              action(
                key: 'player-menu-cast',
                value: 'cast',
                icon: Icons.cast_rounded,
                label: strings.castTo,
              ),
            ],
            action(
              key: 'player-menu-sleep-timer',
              value: 'sleep-timer',
              icon: Icons.bedtime_outlined,
              label: 'Temporizador de sueño',
            ),
            action(
              key: 'player-menu-audio-effects',
              value: 'audio-effects',
              icon: Icons.graphic_eq_rounded,
              label: strings.equalizerAndAudio,
            ),
            action(
              key: 'player-menu-audio-output',
              value: 'audio-output',
              icon: Icons.speaker_rounded,
              label:
                  AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
                  ? strings.audioOutput
                  : strings.playerAudioOutput,
            ),
            action(
              key: 'player-menu-share',
              value: 'share',
              icon: Icons.share_rounded,
              label: strings.shareSong,
              enabled: canShare,
            ),
            if (canShareMoment)
              action(
                key: 'player-menu-share-moment',
                value: 'share-moment',
                icon: Icons.movie_creation_outlined,
                label: strings.shareMoment,
              ),
            action(
              key: 'player-menu-echo-memory',
              value: 'echo-memory',
              icon: hasEchoMemory
                  ? Icons.auto_stories_rounded
                  : Icons.auto_stories_outlined,
              label: hasEchoMemory
                  ? strings.choose(
                      'Echo Memory · Ver recuerdo',
                      'Echo Memory · View memory',
                    )
                  : strings.choose(
                      'Echo Memory · Guardar recuerdo',
                      'Echo Memory · Save memory',
                    ),
              color: hasEchoMemory
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
            if (canFindVersions)
              action(
                key: 'player-menu-versions',
                value: 'versions',
                icon: Icons.layers_rounded,
                label: strings.choose(
                  'Otras versiones (en vivo, acústica, remix)',
                  'Other versions (live, acoustic, remix)',
                ),
              ),
            action(
              key: 'player-menu-listening-room',
              value: 'listening-room',
              icon: Icons.groups_rounded,
              label: strings.choose(
                'Listening Rooms · Salas con amigos',
                'Listening Rooms · Listen with friends',
              ),
            ),
            if (canOpenArtist)
              action(
                key: 'player-menu-go-to-artist',
                value: 'artist',
                icon: Icons.person_search_rounded,
                label: strings.goToArtist,
              ),
            if (canOpenAlbum)
              action(
                key: 'player-menu-go-to-album',
                value: 'album',
                icon: Icons.album_rounded,
                label: strings.goToAlbum,
              ),
            if (canDownload)
              action(
                key: 'player-menu-download',
                value: 'download',
                icon: canCancelDownload
                    ? Icons.close_rounded
                    : Icons.download_rounded,
                label: canCancelDownload
                    ? strings.cancelDownload
                    : strings.download,
              ),
            action(
              key: 'player-menu-playlist',
              value: 'playlist',
              icon: Icons.playlist_add_rounded,
              label: strings.addToPlaylist,
            ),
            action(
              key: 'player-menu-favorite',
              value: 'favorite',
              icon: isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: isFavorite
                  ? strings.removeFromFavorites
                  : strings.addToFavorites,
              color: isFavorite ? Theme.of(context).colorScheme.primary : null,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _openShareMomentFromPlayer({
  required BuildContext context,
  required WidgetRef ref,
  required PlayerSnapshot snapshot,
  PlayerVisualEngineKind? visualEngineKind,
  Uri? videoUri,
  Duration videoStartOffset = Duration.zero,
  String? artworkSource,
  String? artworkFallbackSource,
  Color? accentColor,
}) async {
  final visualCache = ref.read(playbackVisualCacheProvider);
  final artwork = ref.read(playbackArtworkProvider);
  final resolvedArtwork = artworkSource ?? artwork.source ?? snapshot.thumbnailUrl;
  final visualIdentity =
      snapshot.trackId ??
      snapshot.sourceUrl ??
      '${snapshot.title ?? ''}|${snapshot.artist ?? ''}';
  // Share Moment previews and exports exactly what the player is showing right
  // now: Canvas keeps the official clip unchanged, Animación uses the official
  // Apple animated cover or animated HD cover motion, and Portada stays on the
  // crisp static cover with zero video substitution.
  final settings = ref.read(settingsControllerProvider).value;
  final resolvedEngineKind =
      visualEngineKind ??
      ((settings?.spotifyCanvasEnabled ?? false)
          ? PlayerVisualEngineKind.canvas
          : (settings?.appleAnimatedArtworkEnabled ?? false)
          ? PlayerVisualEngineKind.animatedCover
          : PlayerVisualEngineKind.hdCover);
  final momentVisualStyle = switch (resolvedEngineKind) {
    PlayerVisualEngineKind.canvas => MomentVisualStyle.canvas,
    PlayerVisualEngineKind.animatedCover => MomentVisualStyle.animatedCover,
    PlayerVisualEngineKind.hdCover => MomentVisualStyle.hdCover,
  };
  Uri? resolvedVideo =
      resolvedEngineKind == PlayerVisualEngineKind.hdCover ? null : videoUri;
  if (resolvedVideo == null) {
    if (resolvedEngineKind == PlayerVisualEngineKind.animatedCover) {
      final viewport = MediaQuery.sizeOf(context);
      final appleQuery = (
        title: snapshot.title ?? '',
        artist: snapshot.artist ?? '',
        album: snapshot.album ?? '',
        preferVertical: viewport.height >= viewport.width,
      );
      final appleUrl = ref.read(appleAnimatedArtworkUrlProvider(appleQuery)).value;
      resolvedVideo = appleUrl == null
          ? null
          : visualCache.videoFileFor(visualIdentity, appleUrl) ??
                (appleUrl.host == 'mvod.itunes.apple.com' ? null : appleUrl);
    } else if (resolvedEngineKind == PlayerVisualEngineKind.canvas) {
      final canvasTrack = SpotifyCanvasTrack(
        snapshot.title ?? '',
        snapshot.artist ?? '',
        snapshot.duration ?? Duration.zero,
      );
      final spotifyCanvasUrl = ref
          .read(spotifyCanvasUrlProvider(canvasTrack))
          .value;
      final fallbackVideoUrl = spotifyCanvasUrl == null
          ? ref
                .read(
                  trackVideoPreviewProvider((
                    title: snapshot.title ?? '',
                    artist: snapshot.artist ?? '',
                    videoId: snapshot.trackId,
                  )),
                )
                .value
                ?.videoUrl
          : null;
      final effective = spotifyCanvasUrl ?? fallbackVideoUrl;
      resolvedVideo =
          (effective != null
              ? visualCache.videoFileFor(visualIdentity, effective)
              : null) ??
          effective;
    }
  }

  await showMomentShareSheet(
    context: context,
    initialMode: MomentClipMode.player,
    visualStyle: momentVisualStyle,
    videoUri: resolvedVideo,
    videoStartOffset: videoStartOffset,
    artworkSource: resolvedArtwork,
    artworkFallbackSource: artworkFallbackSource ?? artwork.fallback,
    accentColor: accentColor ?? ref.read(playbackArtworkColorProvider),
  );
}

Future<void> _toggleFavoriteForSnapshot({
  required BuildContext context,
  required WidgetRef ref,
  required PlayerSnapshot snapshot,
  required bool isFavorite,
  required String? savedTrackId,
  required AppStrings strings,
}) async {
  var trackId = savedTrackId;
  final currentTrackId = snapshot.trackId?.trim();

  if (trackId == null && !snapshot.isRemote) {
    trackId = currentTrackId;
  }
  if (trackId == null && isFavorite && !snapshot.isRemote) {
    trackId = currentTrackId;
  }

  if (trackId == null || trackId.isEmpty) {
    final sourceUrl = snapshot.sourceUrl?.trim();
    if (sourceUrl == null || sourceUrl.isEmpty) {
      return;
    }

    try {
      final canonical = ref
          .read(playerControllerProvider.notifier)
          .currentRemoteTrackFor(sourceUrl);
      final remote =
          canonical ??
          TrackInfo(
            id: snapshot.trackId ?? sourceUrl,
            title: snapshot.title ?? strings.noTitle,
            artist: snapshot.artist ?? strings.unknownArtist,
            url: sourceUrl,
            thumbnailUrl: snapshot.thumbnailUrl,
            duration: snapshot.duration,
            album: snapshot.album,
          );
      // Remote tracks are added to Favorites first. Downloading is a
      // best-effort follow-up, so a network failure cannot lose the like.
      final isNowFavorite = await ref
          .read(playlistsControllerProvider.notifier)
          .toggleFavoriteRemote(remote);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              isNowFavorite
                  ? strings.addedToFavorites
                  : strings.removedFromFavorites,
            ),
          ),
        );
      return;
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.toString())));
      return;
    }
  }

  final isNowFavorite = await ref
      .read(playlistsControllerProvider.notifier)
      .toggleFavorite(trackId);
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          isNowFavorite
              ? strings.addedToFavorites
              : strings.removedFromFavorites,
        ),
      ),
    );
}

/// The quality pill follows each style's time row, above or below its slider.
/// Shared measurement keeps the clock labels aligned without shrinking them.
class _PlaybackTimelineLabels extends StatelessWidget {
  const _PlaybackTimelineLabels({
    required this.positionLabel,
    required this.durationLabel,
    required this.labelStyle,
    required this.positionKey,
    required this.durationKey,
  });

  final String positionLabel;
  final String durationLabel;
  final TextStyle? labelStyle;
  final Key positionKey;
  final Key durationKey;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final effectiveStyle = DefaultTextStyle.of(
        context,
      ).style.merge(labelStyle);
      double widthOf(String value) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: effectiveStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final sideWidth = math.max(
        widthOf(positionLabel),
        widthOf(durationLabel),
      );
      final position = Text(
        positionLabel,
        key: positionKey,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle,
      );
      final duration = Text(
        durationLabel,
        key: durationKey,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle,
      );
      final clocksFit = sideWidth * 2 + 8 <= constraints.maxWidth;
      final pillFits = sideWidth * 2 + 72 <= constraints.maxWidth;
      Widget side(Widget text, AlignmentGeometry alignment) => SizedBox(
        width: sideWidth,
        child: Align(alignment: alignment, child: text),
      );
      final clocks = clocksFit
          ? Row(
              key: const ValueKey('player-timeline-time-row'),
              children: [
                side(position, AlignmentDirectional.centerStart),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: pillFits
                        ? const Center(child: _PlaybackTimelineQuality())
                        : const SizedBox.shrink(),
                  ),
                ),
                side(duration, AlignmentDirectional.centerEnd),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: position,
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: duration,
                ),
              ],
            );
      if (pillFits) return clocks;
      // Large accessibility fonts can consume the entire clock row. Keep the
      // capsule in this label group instead of overflowing into its controls.
      return Column(children: [clocks, const _PlaybackTimelineQuality()]);
    },
  );
}

class _Timeline extends ConsumerWidget {
  const _Timeline({required this.spacingCompactness, this.landscape = false});

  final double spacingCompactness;
  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timelineVisible = TickerMode.valuesOf(context).enabled;
    final timeline = ref.watch(
      playerControllerProvider.select((player) {
        if (!timelineVisible) {
          return (position: Duration.zero, duration: null, isPlaying: false);
        }
        final snapshot = player.value;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration,
          isPlaying: snapshot?.status == PlayerStatus.playing,
        );
      }),
    );
    final position = timeline.position;
    final duration = timeline.duration;
    final artworkColor = timelineVisible
        ? ref.watch(playbackArtworkColorProvider)
        : null;
    final progressColor = playbackWaveColorFor(context, artworkColor);
    final positionLabel = formatDuration(position);
    final durationLabel = formatDuration(duration);
    final labelStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontWeight: FontWeight.w900,
        color: AppColors.contentSubtitleFor(context),
        height: landscape ? 1 : null,
      ),
    );
    return Column(
      key: const ValueKey('player-timeline'),
      children: [
        _PlaybackTimelineLabels(
          positionLabel: positionLabel,
          durationLabel: durationLabel,
          labelStyle: labelStyle,
          positionKey: const ValueKey('player-position'),
          durationKey: const ValueKey('player-duration'),
        ),
        // En el marco apaisado compacto (≤268 dp de alto) la columna de
        // controles medía 237 dp y el marco le daba 236:
        // `A RenderFlex overflowed by 1.00 pixels on the bottom`, medido en
        // `test/features/music/presentation/widgets/player_controls_favorites_test.dart`
        // («inutilMusic fits a compact landscape frame after system insets»,
        // marco 537×268 con inset inferior de 24). Estaba verde en el commit
        // base del fork `640348e` y se rompió en `9c38523`, cuando la píldora
        // `PlayerControlsCapsule` añadió `vertical: 2` de padding y un
        // `Border.all(width: 0.85)` a la fila de utilidades (+5.7 dp de alto
        // en la rama apaisada). Se recortan 2 dp del hueco entre las etiquetas
        // de tiempo y la barra —solo en apaisado, donde las etiquetas ya van
        // pegadas— para que la columna mida 235 y quepa con holgura. La barra
        // sigue midiendo 48 dp de objetivo táctil y en vertical el hueco
        // conserva intacta su curva `lerpDouble(6, 4, compactness)`.
        SizedBox(height: landscape ? 2 : lerpDouble(6, 4, spacingCompactness)),
        SizedBox(
          height: 48,
          child: WavyPlaybackSeekBar(
            position: position,
            duration: duration,
            isPlaying: timeline.isPlaying,
            waveColor: progressColor,
            colorAnimationKey: const ValueKey(
              'player-progress-color-animation',
            ),
            onSeek: (next) =>
                ref.read(playerControllerProvider.notifier).seek(next),
          ),
        ),
      ],
    );
  }
}

({TrackInfo track, Uri? preparedUri})? _audibleRemoteAudioFormat(
  PlayerSnapshot snapshot,
  PlayerController controller,
) {
  final sourceUrl = snapshot.sourceUrl?.trim();
  if (sourceUrl == null || sourceUrl.isEmpty) return null;
  final current = controller.currentRemoteTrackFor(sourceUrl);
  final prepared = controller.preparedAudioSourceFor(sourceUrl);
  final preparedTrack = prepared?.track;
  if (prepared != null &&
      prepared.uri.scheme == 'file' &&
      preparedTrack != null) {
    // A downloaded payload can differ from the current online rendition. Its
    // stored format describes the file actually opened by the player.
    return (track: preparedTrack, preparedUri: prepared.uri);
  }
  if (current?.streamUrl?.isNotEmpty == true &&
      preparedTrack?.streamUrl?.isNotEmpty == true &&
      current!.streamUrl != preparedTrack!.streamUrl &&
      (current.streamCodec != preparedTrack.streamCodec ||
          current.streamMimeType != preparedTrack.streamMimeType ||
          current.streamExtension != preparedTrack.streamExtension ||
          current.streamSampleRate != preparedTrack.streamSampleRate ||
          current.streamBitrate != preparedTrack.streamBitrate ||
          current.streamChannels != preparedTrack.streamChannels)) {
    // Native lookahead can replace an old resolved queue entry, while a
    // later recovery can refresh only the current entry. Neither URL alone
    // proves which conflicting format is audible: do not show stale facts.
    return null;
  }
  final track = current?.streamUrl?.isNotEmpty == true
      ? current
      : preparedTrack ?? current;
  if (track == null) return null;
  return (track: track, preparedUri: prepared?.uri);
}

String? _audioQualityForSnapshot(
  PlayerSnapshot? snapshot,
  PlayerController controller,
  AppStrings strings,
) {
  if (snapshot == null ||
      (snapshot.status != PlayerStatus.playing &&
          snapshot.status != PlayerStatus.paused &&
          snapshot.status != PlayerStatus.completed)) {
    return null;
  }
  final sourceUrl = snapshot.sourceUrl?.trim();

  if (snapshot.isRemote) {
    if (sourceUrl == null || sourceUrl.isEmpty) return null;
    final format = _audibleRemoteAudioFormat(snapshot, controller);
    if (format == null) return null;
    final track = format.track;
    return playbackAudioQualityLabel(
      codec: track.streamCodec,
      mimeType: track.streamMimeType,
      extension: track.streamExtension,
      bitrate: track.streamBitrate,
      sampleRate: track.streamSampleRate,
      channels: track.streamChannels,
      stereoLabel: strings.audioQualityStereo,
      monoLabel: strings.audioQualityMono,
      channelCountLabel: strings.audioQualityChannels,
      localSource: format.preparedUri?.scheme == 'file'
          ? format.preparedUri!.toFilePath()
          : null,
    );
  }
  final local = controller.currentLocalTrackFor(snapshot.trackId);
  final format = local?.audioFormat;
  return playbackAudioQualityLabel(
    codec: format?.codec,
    mimeType: format?.mimeType,
    bitrate: format?.bitrate,
    sampleRate: format?.sampleRate,
    channels: format?.channels,
    stereoLabel: strings.audioQualityStereo,
    monoLabel: strings.audioQualityMono,
    channelCountLabel: strings.audioQualityChannels,
    localSource: local?.filePath ?? sourceUrl,
  );
}

String? _localAudioQualitySource(
  PlayerSnapshot? snapshot,
  PlayerController controller,
) {
  if (snapshot == null ||
      snapshot.isRemote ||
      (snapshot.status != PlayerStatus.playing &&
          snapshot.status != PlayerStatus.paused &&
          snapshot.status != PlayerStatus.completed)) {
    return null;
  }
  final local = controller.currentLocalTrackFor(snapshot.trackId);
  // Owned downloads carry resolver facts in the library record. Reading tags
  // again on playback would duplicate that work; probing is only for legacy
  // records and external local files without known technical information.
  if (local?.audioFormat != null) return null;
  final source = local?.filePath ?? snapshot.sourceUrl;
  return source != null && isSupportedLocalAudioQualitySource(source)
      ? source
      : null;
}

class _PlaybackTimelineQuality extends ConsumerWidget {
  const _PlaybackTimelineQuality();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!TickerMode.valuesOf(context).enabled) return const SizedBox.shrink();
    final enabled = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.showAudioQuality ?? false,
      ),
    );
    final controller = ref.watch(playerControllerProvider.notifier);
    final audio = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        final active =
            snapshot != null &&
            (snapshot.status == PlayerStatus.playing ||
                snapshot.status == PlayerStatus.paused ||
                snapshot.status == PlayerStatus.completed);
        final track = enabled && snapshot != null && active && snapshot.isRemote
            ? _audibleRemoteAudioFormat(snapshot, controller)?.track
            : null;
        final localFormat =
            enabled && snapshot != null && active && !snapshot.isRemote
            ? controller.currentLocalTrackFor(snapshot.trackId)?.audioFormat
            : null;
        return (
          queueEntryId: snapshot?.queueEntryId,
          provider: switch (track?.streamSource) {
            'innerTube' || 'innerTubeFallback' => 'YouTube Music',
            'jioSaavn' => 'JioSaavn',
            _ => null,
          },
          tier: playbackAudioQualityTier(
            codec: track?.streamCodec ?? localFormat?.codec,
            mimeType: track?.streamMimeType ?? localFormat?.mimeType,
            bitrate: track?.streamBitrate ?? localFormat?.bitrate,
          ),
          localSource: enabled
              ? _localAudioQualitySource(snapshot, controller)
              : null,
        );
      }),
    );
    final upgrading = ref.watch(
      audioQualityUpgradeStateProvider.select(
        (upgrade) =>
            upgrade.active &&
            audio.queueEntryId != null &&
            upgrade.queueEntryId == audio.queueEntryId,
      ),
    );
    var tier = audio.tier;
    final localSource = audio.localSource;
    if (localSource != null) {
      // This source-keyed future is also used by the artwork overlay. Both
      // consumers share the same bounded probe and cached result.
      final quality = ref
          .watch(localPlaybackAudioQualityProvider(localSource))
          .value;
      if (quality != null) {
        tier = playbackAudioQualityTier(
          codec: quality.codec,
          mimeType: quality.mimeType,
          bitrate: quality.bitrate,
        );
      }
    }
    if (tier == null && !upgrading) return const SizedBox.shrink();
    final strings = ref.watch(appStringsProvider);
    final label = switch (tier) {
      PlaybackAudioQualityTier.low => strings.lowAudioQuality,
      PlaybackAudioQualityTier.standard => strings.standardAudioQuality,
      PlaybackAudioQualityTier.high => strings.highAudioQuality,
      null => null,
    };
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 10,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: AppColors.playbackSecondaryControlForegroundFor(context),
    );
    final primary = upgrading ? strings.improvingAudioQuality : label!;
    return PlayerControlsCapsule(
      key: const ValueKey('player-audio-quality-capsule'),
      child: Padding(
        key: const ValueKey('player-timeline-audio-quality'),
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: LayoutBuilder(
          builder: (context, constraints) {
            double widthOf(String text) {
              final painter = TextPainter(
                text: TextSpan(text: text, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              final width = painter.width;
              painter.dispose();
              return width;
            }

            final source = '\u00b7 ${audio.provider}';
            final showSource =
                !upgrading &&
                audio.provider != null &&
                widthOf(primary) + widthOf(source) + 26 <= constraints.maxWidth;
            final primaryText = Text(
              primary,
              key: ValueKey(
                upgrading
                    ? 'player-audio-quality-upgrading'
                    : 'player-audio-quality-tier',
              ),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            );
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.headphones_rounded,
                  key: const ValueKey('player-audio-quality-headphones'),
                  size: 14,
                  color: style?.color,
                ),
                const SizedBox(width: 4),
                Flexible(child: primaryText),
                if (showSource) ...[
                  const SizedBox(width: 8),
                  Text(
                    source,
                    key: const ValueKey('player-audio-quality-source'),
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ArtworkAudioQualityOverlay extends ConsumerWidget {
  const _ArtworkAudioQualityOverlay({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.showAudioQuality ?? false,
      ),
    );
    String? label;
    if (enabled && TickerMode.valuesOf(context).enabled) {
      final strings = ref.watch(appStringsProvider);
      final controller = ref.watch(playerControllerProvider.notifier);
      // Position updates must not rebuild the cover when its format is unchanged.
      final audio = ref.watch(
        playerControllerProvider.select(
          (player) => (
            label: _audioQualityForSnapshot(player.value, controller, strings),
            localSource: _localAudioQualitySource(player.value, controller),
          ),
        ),
      );
      label = audio.label;
      final localSource = audio.localSource;
      if (localSource != null) {
        final quality = ref
            .watch(localPlaybackAudioQualityProvider(localSource))
            .value;
        if (quality != null) {
          label = playbackAudioQualityLabel(
            codec: quality.codec,
            mimeType: quality.mimeType,
            sampleRate: quality.sampleRate,
            bitrate: quality.bitrate,
            channels: quality.channels,
            localSource: localSource,
            stereoLabel: strings.audioQualityStereo,
            monoLabel: strings.audioQualityMono,
            channelCountLabel: strings.audioQualityChannels,
          );
        }
      }
    }
    return Stack(
      key: const ValueKey('player-artwork-quality-slot'),
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        child,
        if (label != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Padding(
                key: const ValueKey('player-audio-quality-overlay'),
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 7),
                child: Text(
                  label,
                  key: const ValueKey('player-audio-quality'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? AppColors.playbackSecondaryControlForegroundFor(
                            context,
                          )
                        : alwaysDarkPlaybackTheme(
                            Theme.of(context),
                          ).colorScheme.onSurfaceVariant,
                    fontSize: 10,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    shadows: const [
                      Shadow(
                        color: Color(0xDD000000),
                        blurRadius: 2,
                        offset: Offset(0, 1),
                      ),
                      Shadow(color: Color(0x99000000), blurRadius: 4),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

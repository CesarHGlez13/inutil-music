import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../../../core/animation/frame_rate_ticker_provider.dart';
import '../../../../core/platform/app_platform.dart';
import '../providers/music_providers.dart';
import 'animated_artwork_motion.dart';
import 'generative_mesh_canvas.dart';
import 'source_image.dart';
import 'spotify_canvas_video.dart';

/// Identifies which dedicated visual engine owns the full-screen player backdrop.
enum PlayerVisualEngineKind {
  /// Looping Spotify Canvas / official music video preview engine.
  canvas,

  /// Official Apple Music / m8tec 30 FPS animated album artwork engine.
  animatedCover,

  /// Zero-video crisp 1280px HD cover art engine (maximum data savings).
  hdCover,
}

/// Immutable visual state passed into the active player visual backdrop engine.
@immutable
class PlayerVisualBackdropRequest {
  const PlayerVisualBackdropRequest({
    required this.engineKind,
    required this.trackIdentity,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.isResolvingArtwork,
    required this.videoUrl,
    this.videoCanonicalKey,
    required this.isResolvingVideo,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.isPlaying,
    required this.isLoadingAudio,
    required this.motionAllowed,
    required this.accentColor,
    required this.secondaryAccentColor,
    required this.transitionStyle,
    required this.trackTransitionsEnabled,
    required this.disableAnimations,
    this.transitionDirection = 1,
    this.forceReloadNonce = 0,
  });

  final PlayerVisualEngineKind engineKind;
  final String trackIdentity;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final bool isResolvingArtwork;
  final Uri? videoUrl;
  /// Stable identity for the underlying remote video (e.g. `https://...`) so
  /// upgrading `videoUrl` from HTTP to its completed local `file://` cache
  /// keeps the exact same `sceneKey` and `SpotifyCanvasVideo` instance instead
  /// of triggering a duplicate reload/crossfade.
  final String? videoCanonicalKey;
  final bool isResolvingVideo;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final bool isPlaying;
  final bool isLoadingAudio;
  final bool motionAllowed;
  final Color accentColor;
  final Color secondaryAccentColor;
  final PlayerVisualTransitionStyle transitionStyle;
  final bool trackTransitionsEnabled;
  final bool disableAnimations;

  /// `+1` when moving forward (Next), `-1` when moving backward (Previous).
  final int transitionDirection;

  /// Incremented when the user taps "Cargar" in the player visual menu to
  /// clear any temporary cover fallback and retry loading video artwork.
  final int forceReloadNonce;

  bool get isIdle => trackIdentity == 'idle';
}

/// Descriptor produced by each dedicated visual engine describing what scene
/// should be staged and when it is allowed to commit onto the live screen.
@visibleForTesting
@immutable
class VisualEngineScenePlan {
  const VisualEngineScenePlan({
    required this.sceneKey,
    required this.isPendingResolution,
    required this.requiresVideoReady,
    required this.videoUrl,
    this.videoCanonicalKey,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.animateStillArtwork,
    required this.depthEnabled,
    required this.motionScale,
    required this.zoomDuration,
    required this.panDuration,
    required this.depthDuration,
    required this.showAmbientAura,
  });

  final String sceneKey;
  final bool isPendingResolution;
  final bool requiresVideoReady;
  final Uri? videoUrl;
  final String? videoCanonicalKey;
  final String? artworkSource;
  final String? artworkFallbackSource;

  /// True ONLY when no official video loop exists and the engine should bring
  /// the HD cover to life with synthetic breathing/pan/3D-depth motion.
  /// Always `false` whenever an official Canvas or Apple Music animated cover
  /// video is active so synthetic motion never interferes with the video.
  final bool animateStillArtwork;
  final bool depthEnabled;
  final double motionScale;
  final Duration zoomDuration;
  final Duration panDuration;
  final Duration depthDuration;
  final bool showAmbientAura;
}

/// Dedicated Engine #1: Full-screen Spotify Canvas / music-video preview engine.
///
/// Never leaks an intermediate still cover while a Canvas URL or video frame 1
/// is still loading. If a track genuinely has no Canvas, commits directly to
/// its decoded HD cover with gentle cinematic motion in a single transition.
abstract final class CanvasVisualEngine {
  static VisualEngineScenePlan plan(PlayerVisualBackdropRequest request) {
    final videoUrl = request.videoUrl;
    if (videoUrl != null) {
      final canonical = request.videoCanonicalKey ?? videoUrl.toString();
      return VisualEngineScenePlan(
        sceneKey: 'canvas|video|$canonical',
        isPendingResolution: false,
        requiresVideoReady: request.isPlaying || request.isLoadingAudio,
        videoUrl: videoUrl,
        videoCanonicalKey: canonical,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 1.0,
        zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
        panDuration: AnimatedArtworkMotion.defaultPanDuration,
        depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
        showAmbientAura: false,
      );
    }
    if (request.isResolvingVideo) {
      return VisualEngineScenePlan(
        sceneKey: 'canvas|pending|${request.trackIdentity}',
        isPendingResolution: true,
        requiresVideoReady: false,
        videoUrl: null,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 2.15,
        zoomDuration: const Duration(seconds: 11),
        panDuration: const Duration(seconds: 13),
        depthDuration: const Duration(seconds: 15),
        showAmbientAura: true,
      );
    }
    // Confirmed no Canvas video for this track -> resolve single canonical HD
    // cover without double-swapping YouTube -> Apple or 256px -> 1280px.
    if (request.isResolvingArtwork) {
      return VisualEngineScenePlan(
        sceneKey: 'canvas|pending-art|${request.trackIdentity}',
        isPendingResolution: true,
        requiresVideoReady: false,
        videoUrl: null,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 2.15,
        zoomDuration: const Duration(seconds: 11),
        panDuration: const Duration(seconds: 13),
        depthDuration: const Duration(seconds: 15),
        showAmbientAura: true,
      );
    }
    return VisualEngineScenePlan(
      sceneKey:
          'canvas|hd|${request.trackIdentity}|${request.artworkSource ?? ''}',
      isPendingResolution: false,
      requiresVideoReady: false,
      videoUrl: null,
      artworkSource: request.artworkSource,
      artworkFallbackSource: request.artworkFallbackSource,
      // Never synthesize fake Ken Burns motion on static covers: only real
      // official Canvas / Apple Animated videos animate; otherwise stay crisp HD.
      animateStillArtwork: false,
      depthEnabled: false,
      motionScale: 1.0,
      zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
      panDuration: AnimatedArtworkMotion.defaultPanDuration,
      depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
      showAmbientAura: true,
    );
  }
}

/// Dedicated Engine #2: Official Apple Music / m8tec 30 FPS animated artwork.
///
/// Completely isolated from Spotify Canvas and YouTube video previews.
/// - When an official Apple animated cover exists (`videoUrl != null`), runs
///   100% pure 30 FPS video with `animateStillArtwork: false` (zero synthetic
///   motion interference) and keys strictly by `videoUrl` so consecutive tracks
///   from the same album keep uninterrupted motion without restarting.
/// - When an album/track has NO official animated cover (`videoUrl == null`),
///   automatically animates the high-resolution cover with smooth breathing
///   zoom, pan, and subtle 3D depth parallax + ambient aura so every song
///   stays visually alive.
abstract final class AnimatedCoverVisualEngine {
  static VisualEngineScenePlan plan(PlayerVisualBackdropRequest request) {
    final videoUrl = request.videoUrl;
    if (videoUrl != null) {
      final canonical = request.videoCanonicalKey ?? videoUrl.toString();
      return VisualEngineScenePlan(
        // Keyed strictly by canonical animated artwork URL so tracks from the
        // same album (and HTTP -> local cache upgrades) continue smoothly
        // without restarting or flashing.
        sceneKey: 'animated|video|$canonical',
        isPendingResolution: false,
        requiresVideoReady: request.isPlaying || request.isLoadingAudio,
        videoUrl: videoUrl,
        videoCanonicalKey: canonical,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        // Never run synthetic cover motion while an official animated cover
        // video is playing.
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 1.0,
        zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
        panDuration: AnimatedArtworkMotion.defaultPanDuration,
        depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
        showAmbientAura: false,
      );
    }
    if (request.isResolvingVideo) {
      return VisualEngineScenePlan(
        sceneKey: 'animated|pending|${request.trackIdentity}',
        isPendingResolution: true,
        requiresVideoReady: false,
        videoUrl: null,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 2.35,
        zoomDuration: const Duration(seconds: 10),
        panDuration: const Duration(seconds: 12),
        depthDuration: const Duration(seconds: 14),
        showAmbientAura: true,
      );
    }
    if (request.isResolvingArtwork) {
      return VisualEngineScenePlan(
        sceneKey: 'animated|pending-art|${request.trackIdentity}',
        isPendingResolution: true,
        requiresVideoReady: false,
        videoUrl: null,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 2.35,
        zoomDuration: const Duration(seconds: 10),
        panDuration: const Duration(seconds: 12),
        depthDuration: const Duration(seconds: 14),
        showAmbientAura: true,
      );
    }
    // No official Apple / API animated cover exists for this track -> render
    // the crisp decoded 1280px HD cover cleanly with zero synthetic motion.
    return VisualEngineScenePlan(
      sceneKey:
          'animated|hd|${request.trackIdentity}|${request.artworkSource ?? ''}',
      isPendingResolution: false,
      requiresVideoReady: false,
      videoUrl: null,
      artworkSource: request.artworkSource,
      artworkFallbackSource: request.artworkFallbackSource,
      animateStillArtwork: false,
      depthEnabled: false,
      motionScale: 1.0,
      zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
      panDuration: AnimatedArtworkMotion.defaultPanDuration,
      depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
      showAmbientAura: true,
    );
  }
}

/// Dedicated Engine #3: Zero-video crisp 1280px HD cover art engine.
///
/// Waits for a single canonical HD cover URL (never flashing a 16:9 YouTube
/// thumbnail before an Apple 1200px upgrade, nor a 256px preview before 1280px)
/// and commits directly once pixels are decoded in GPU memory.
abstract final class HdCoverVisualEngine {
  static VisualEngineScenePlan plan(PlayerVisualBackdropRequest request) {
    if (request.isResolvingArtwork) {
      return VisualEngineScenePlan(
        sceneKey: 'hd|pending|${request.trackIdentity}',
        isPendingResolution: true,
        requiresVideoReady: false,
        videoUrl: null,
        artworkSource: request.artworkSource,
        artworkFallbackSource: request.artworkFallbackSource,
        animateStillArtwork: false,
        depthEnabled: false,
        motionScale: 1.0,
        zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
        panDuration: AnimatedArtworkMotion.defaultPanDuration,
        depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
        showAmbientAura: false,
      );
    }
    return VisualEngineScenePlan(
      sceneKey: 'hd|art|${request.trackIdentity}|${request.artworkSource ?? ''}',
      isPendingResolution: false,
      requiresVideoReady: false,
      videoUrl: null,
      artworkSource: request.artworkSource,
      artworkFallbackSource: request.artworkFallbackSource,
      animateStillArtwork: false,
      depthEnabled: false,
      motionScale: 1.0,
      zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
      panDuration: AnimatedArtworkMotion.defaultPanDuration,
      depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
      showAmbientAura: false,
    );
  }
}

/// Dispatches [request] to its dedicated visual engine and hosts the
/// double-buffered, zero-black-veil transition stage:
///
/// - **Hold-Previous-Until-Ready**: keeps the outgoing visual completely live
///   on screen while the incoming scene resolves, downloads, and decodes frame
///   1 offscreen at `Opacity(0.0)` (no black veil ever).
/// - **In-place promotion**: every scene owns a permanent `slotId` key inside
///   the same `Stack`, so promoting a decoded staging scene NEVER unmounts or
///   restarts `SpotifyCanvasVideo` or `Image`.
/// - **Two selectable professional transitions** (configured in Settings):
///   - `PlayerVisualTransitionStyle.blurMorph`: Apple Music-style direct
///     cross-dissolve A → B (with gentle ambient soften only if the network
///     takes >180 ms).
///   - `PlayerVisualTransitionStyle.directionalSlide`: Spotify-style subtle
///     horizontal slide + crossfade A → B.
class PlayerVisualBackdropStage extends StatefulWidget {
  const PlayerVisualBackdropStage({
    super.key,
    required this.request,
  });

  final PlayerVisualBackdropRequest request;

  @override
  State<PlayerVisualBackdropStage> createState() =>
      _PlayerVisualBackdropStageState();
}

class _VisualBackdropSlot {
  _VisualBackdropSlot({
    required this.id,
    required this.sceneKey,
    required this.plan,
    required this.request,
    this.isReady = false,
  });

  final int id;
  final String sceneKey;
  VisualEngineScenePlan plan;
  PlayerVisualBackdropRequest request;
  bool isReady;
}

class _PlayerVisualBackdropStageState extends State<PlayerVisualBackdropStage>
    with TickerProviderStateMixin {
  static const _blurMorphDuration = Duration(milliseconds: 380);
  static const _directionalSlideDuration = Duration(milliseconds: 300);
  static const _spatialFlipDuration = Duration(milliseconds: 480);
  static const _cinematicZoomDuration = Duration(milliseconds: 440);
  static const _deckLiftDuration = Duration(milliseconds: 420);
  static const _prismSweepDuration = Duration(milliseconds: 520);
  static const _slowNetworkBlurDelay = Duration(milliseconds: 300);
  static const _slowNetworkBlurInDuration = Duration(milliseconds: 260);
  static const _slowNetworkBlurOutDuration = Duration(milliseconds: 220);
  static const _localVideoSafetyCommitTimeout = Duration(milliseconds: 520);
  static const _forcedReloadSafetyCommitTimeout = Duration(milliseconds: 3600);

  late final AnimationController _transitionController;
  late final AnimationController _waitBlurController;

  int _nextSlotId = 1;
  _VisualBackdropSlot? _activeSlot;
  _VisualBackdropSlot? _outgoingSlot;
  _VisualBackdropSlot? _stagingSlot;
  int _activeTransitionDirection = 1;
  PlayerVisualTransitionStyle _activeTransitionStyle =
      PlayerVisualTransitionStyle.blurMorph;

  /// Session Visual Lock: once a track commits its single visual for this
  /// playback session (either its cached Canvas / Apple Animated Cover OR its
  /// crisp HD cover on Frame 0), lock `(trackIdentity, engineKind)` so rapid
  /// track skips never suffer jarring mid-song cover -> video double-jumps.
  /// Returning to the track later (once background caching finished) OR tapping
  /// "Cargar" (`forceReloadNonce`) unlocks immediately.
  String? _lockedTrackIdentity;
  PlayerVisualEngineKind? _lockedEngineKind;
  int _lastForceReloadNonce = 0;
  bool _isForcedReloadActive = false;

  Timer? _waitBlurDelayTimer;
  Timer? _safetyCommitTimer;
  bool _pendingSafetyFallback = false;

  bool get _animationsAllowed =>
      !AppPlatform.isFlutterTest &&
      !widget.request.disableAnimations &&
      widget.request.trackTransitionsEnabled;

  VisualEngineScenePlan _planFor(PlayerVisualBackdropRequest request) {
    return switch (request.engineKind) {
      PlayerVisualEngineKind.canvas => CanvasVisualEngine.plan(request),
      PlayerVisualEngineKind.animatedCover =>
        AnimatedCoverVisualEngine.plan(request),
      PlayerVisualEngineKind.hdCover => HdCoverVisualEngine.plan(request),
    };
  }

  @override
  void initState() {
    super.initState();
    _transitionController = AnimationController(
      vsync: this,
      duration: _blurMorphDuration,
      value: 1.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    _transitionController.addStatusListener(_onTransitionStatus);

    _waitBlurController = AnimationController(
      vsync: this,
      duration: _slowNetworkBlurInDuration,
      value: 0.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );

    _applyRequest(widget.request, isInitial: true);
  }

  void _onTransitionStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoingSlot != null) {
      if (mounted) {
        setState(() {
          _outgoingSlot = null;
        });
      }
    }
  }

  void _cancelWaitTimers() {
    _waitBlurDelayTimer?.cancel();
    _waitBlurDelayTimer = null;
    _safetyCommitTimer?.cancel();
    _safetyCommitTimer = null;
  }

  void _startWaitFeedbackIfNeeded() {
    if (!_animationsAllowed || _activeSlot == null) return;
    if (widget.request.transitionStyle ==
            PlayerVisualTransitionStyle.blurMorph &&
        _waitBlurDelayTimer == null &&
        _waitBlurController.value < 0.01) {
      _waitBlurDelayTimer = Timer(_slowNetworkBlurDelay, () {
        if (!mounted) return;
        if (_stagingSlot != null || _pendingSafetyFallback) {
          _waitBlurController.animateTo(
            1.0,
            duration: _slowNetworkBlurInDuration,
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
    final timeout = _isForcedReloadActive
        ? _forcedReloadSafetyCommitTimeout
        : _localVideoSafetyCommitTimeout;
    _safetyCommitTimer ??= Timer(timeout, () {
      if (!mounted) return;
      _onSafetyTimeout();
    });
  }

  void _clearWaitFeedback() {
    _cancelWaitTimers();
    _pendingSafetyFallback = false;
    if (_waitBlurController.value > 0.0) {
      _waitBlurController.animateTo(
        0.0,
        duration: _slowNetworkBlurOutDuration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onSafetyTimeout() {
    _safetyCommitTimer = null;
    if (_stagingSlot != null) {
      _commitStagingSlot();
      return;
    }
    // Still pending remote URL resolution after safety timeout: show a clean
    // STATIC HD cover (Spotify behavior) without starting fake zoom/pan
    // animation that would jarringly jump when the real Canvas/video arrives.
    final req = widget.request;
    final fallbackPlan = VisualEngineScenePlan(
      sceneKey: 'fallback|${req.engineKind.name}|${req.trackIdentity}',
      isPendingResolution: false,
      requiresVideoReady: false,
      videoUrl: null,
      artworkSource: req.artworkSource,
      artworkFallbackSource: req.artworkFallbackSource,
      animateStillArtwork: false,
      depthEnabled: false,
      motionScale: 1.0,
      zoomDuration: AnimatedArtworkMotion.defaultZoomDuration,
      panDuration: AnimatedArtworkMotion.defaultPanDuration,
      depthDuration: AnimatedArtworkMotion.defaultDepthDuration,
      showAmbientAura: false,
    );
    _stagingSlot = _VisualBackdropSlot(
      id: _nextSlotId++,
      sceneKey: fallbackPlan.sceneKey,
      plan: fallbackPlan,
      request: req,
      isReady: true,
    );
    // Do NOT lock out the track on a temporary timeout fallback: if the real
    // Canvas or Apple Animated Cover video finishes downloading/repairing
    // shortly after, allow it to crossfade in cleanly over this HD cover.
    _commitStagingSlot();
  }

  void _applyRequest(
    PlayerVisualBackdropRequest request, {
    bool isInitial = false,
  }) {
    final plan = _planFor(request);

    if (request.isIdle) {
      _clearWaitFeedback();
      _stagingSlot = null;
      _outgoingSlot = null;
      _activeSlot = null;
      _lockedTrackIdentity = null;
      _lockedEngineKind = null;
      return;
    }

    // Unlock whenever the user switches to a different track, changes the
    // visual engine mode, or explicitly taps "Cargar" in the player menu.
    final forceReloadTriggered =
        request.forceReloadNonce != _lastForceReloadNonce;
    if (request.trackIdentity != _lockedTrackIdentity ||
        request.engineKind != _lockedEngineKind ||
        forceReloadTriggered) {
      if (forceReloadTriggered) {
        _lastForceReloadNonce = request.forceReloadNonce;
        _isForcedReloadActive = true;
      } else if (request.trackIdentity != _lockedTrackIdentity ||
          request.engineKind != _lockedEngineKind) {
        _isForcedReloadActive = false;
      }
      _lockedTrackIdentity = null;
      _lockedEngineKind = null;
    }

    // In tests or with animations disabled, commit the latest plan directly
    // without timers or offscreen staging so widget tests stay instant.
    if (!_animationsAllowed) {
      _clearWaitFeedback();
      _stagingSlot = null;
      _outgoingSlot = null;
      if (_activeSlot != null && _activeSlot!.sceneKey == plan.sceneKey) {
        _activeSlot!
          ..plan = plan
          ..request = request;
      } else {
        _activeSlot = _VisualBackdropSlot(
          id: _nextSlotId++,
          sceneKey: plan.sceneKey,
          plan: plan,
          request: request,
          isReady: true,
        );
      }
      _transitionController.value = 1.0;
      return;
    }

    // 0. Session Visual Lock: this track + mode already committed its single
    //    definitive visual for this playback. Ignore late resolution arrivals
    //    (e.g. a remote Canvas or Apple cover arriving 3-5 s into the song)
    //    and only refresh non-structural playback state (isPlaying/dimOpacity).
    if (_activeSlot != null &&
        _lockedTrackIdentity == request.trackIdentity &&
        _lockedEngineKind == request.engineKind) {
      _activeSlot!.request = request;
      _stagingSlot = null;
      _clearWaitFeedback();
      return;
    }

    // 1. Resolution still pending (e.g. Spotify Canvas / Apple m8tec / Apple
    //    high-res cover in flight): hold `_activeSlot` completely intact!
    if (plan.isPendingResolution) {
      if (_activeSlot != null) {
        if (_activeSlot!.request.trackIdentity == request.trackIdentity) {
          _activeSlot!.request = request;
        }
        _pendingSafetyFallback = true;
        _stagingSlot = null;
        _startWaitFeedbackIfNeeded();
      } else if (isInitial) {
        // Opening fresh player while first track is still resolving: wait up
        // to the safety timeout cleanly over the ambient mesh canvas.
        _pendingSafetyFallback = true;
        final timeout = _isForcedReloadActive
            ? _forcedReloadSafetyCommitTimeout
            : _localVideoSafetyCommitTimeout;
        _safetyCommitTimer ??= Timer(timeout, () {
          if (mounted) _onSafetyTimeout();
        });
      }
      return;
    }

    // 2. Same exact sceneKey as the currently active slot (e.g., same-album
    //    Apple animated cover across consecutive tracks, or playback/progress
    //    rebuild): update props in place with ZERO transition!
    if (_activeSlot != null && _activeSlot!.sceneKey == plan.sceneKey) {
      _activeSlot!
        ..plan = plan
        ..request = request;
      _stagingSlot = null;
      _clearWaitFeedback();
      return;
    }

    // 3. Same exact sceneKey already staging: refresh its props and keep
    //    waiting for its decoded callback.
    if (_stagingSlot != null && _stagingSlot!.sceneKey == plan.sceneKey) {
      _stagingSlot!
        ..plan = plan
        ..request = request;
      return;
    }

    // 4. New target scene! Stage it offscreen at Opacity(0.0) so it decodes
    //    its exact frame 1 / HD pixels before replacing `_activeSlot`.
    //    Release any still-fading outgoing decoder first so Android never runs
    //    3 concurrent hardware MediaCodec video decoders during rapid skips.
    if (_outgoingSlot != null &&
        !identical(_outgoingSlot, _activeSlot) &&
        !identical(_outgoingSlot, _stagingSlot)) {
      _outgoingSlot = null;
      _transitionController.value = 1.0;
    }
    // Static HD covers commit immediately on Frame 0 (`SourceImage` already
    // displays the cached preview with `gaplessPlayback: true` and sharpens
    // in-place without stalling track-change transitions). Only real videos
    // wait for frame 1 (~40-80ms for local cached files).
    final immediatelyReady = !plan.requiresVideoReady;
    final slot = _VisualBackdropSlot(
      id: _nextSlotId++,
      sceneKey: plan.sceneKey,
      plan: plan,
      request: request,
      isReady: immediatelyReady,
    );
    _stagingSlot = slot;
    _pendingSafetyFallback = false;

    if (immediatelyReady) {
      _commitStagingSlot();
    } else {
      _startWaitFeedbackIfNeeded();
    }
  }

  void _handleSlotReady(int slotId) {
    if (!mounted) return;
    final staging = _stagingSlot;
    if (staging == null || staging.id != slotId) return;
    staging.isReady = true;
    setState(() {
      _commitStagingSlot();
    });
  }

  void _commitStagingSlot() {
    final incoming = _stagingSlot;
    if (incoming == null) return;
    _stagingSlot = null;
    _clearWaitFeedback();

    final previous = _activeSlot;
    _activeSlot = incoming;

    // Lock EVERY non-pending committed visual (cached Canvas OR crisp HD cover)
    // for this playback session so rapid skips stay 100% fluid with a single
    // transition and zero abrupt mid-song pop-ins. Returning to this track
    // later (after background cache completes) or tapping "Cargar" unlocks.
    if (!incoming.plan.isPendingResolution) {
      _lockedTrackIdentity = incoming.request.trackIdentity;
      _lockedEngineKind = incoming.request.engineKind;
      if (incoming.plan.videoUrl != null) {
        _isForcedReloadActive = false;
      }
    }

    if (previous == null || !_animationsAllowed) {
      _outgoingSlot = null;
      _transitionController.value = 1.0;
      return;
    }

    _outgoingSlot = previous;
    final sameTrackVideoUpgrade =
        previous.request.trackIdentity == incoming.request.trackIdentity &&
        previous.plan.videoUrl == null &&
        incoming.plan.videoUrl != null;
    _activeTransitionStyle = sameTrackVideoUpgrade
        ? PlayerVisualTransitionStyle.blurMorph
        : incoming.request.transitionStyle;
    _activeTransitionDirection = incoming.request.transitionDirection >= 0
        ? 1
        : -1;
    final duration = switch (_activeTransitionStyle) {
      PlayerVisualTransitionStyle.directionalSlide => _directionalSlideDuration,
      PlayerVisualTransitionStyle.spatialFlip => _spatialFlipDuration,
      PlayerVisualTransitionStyle.cinematicZoom => _cinematicZoomDuration,
      PlayerVisualTransitionStyle.deckLift => _deckLiftDuration,
      PlayerVisualTransitionStyle.prismSweep => _prismSweepDuration,
      PlayerVisualTransitionStyle.blurMorph => _blurMorphDuration,
    };
    _transitionController.duration = duration;
    _transitionController.forward(from: 0.0);
  }

  @override
  void didUpdateWidget(covariant PlayerVisualBackdropStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _applyRequest(widget.request);
  }

  @override
  void dispose() {
    _cancelWaitTimers();
    _transitionController.removeStatusListener(_onTransitionStatus);
    _transitionController.dispose();
    _waitBlurController.dispose();
    super.dispose();
  }

  Widget _buildSlotScene(
    _VisualBackdropSlot slot, {
    required bool isStaging,
    required bool isOutgoing,
  }) {
    final plan = slot.plan;
    final req = slot.request;
    final hasVideo = plan.videoUrl != null;
    final hasArtwork = plan.artworkSource?.trim().isNotEmpty ?? false;
    final hasFallbackArtwork =
        (plan.artworkFallbackSource?.trim().isNotEmpty ?? false) &&
        plan.artworkFallbackSource != plan.artworkSource;

    final animateStill =
        plan.animateStillArtwork &&
        !hasVideo &&
        req.motionAllowed &&
        !isOutgoing;

    Widget buildArtworkSource({required BoxFit fit, required bool notify}) {
      return SourceImage(
        source: plan.artworkSource,
        fallbackSource: plan.artworkFallbackSource,
        fit: fit,
        cacheWidth: 1440,
        filterQuality: FilterQuality.high,
        onImageDecoded: notify && !plan.requiresVideoReady && isStaging
            ? (_) => _handleSlotReady(slot.id)
            : null,
        fallback: hasFallbackArtwork
            ? SourceImage(
                source: plan.artworkFallbackSource,
                fit: fit,
                cacheWidth: 1440,
                filterQuality: FilterQuality.high,
                onImageDecoded: notify && !plan.requiresVideoReady && isStaging
                    ? (_) => _handleSlotReady(slot.id)
                    : null,
                fallback: const SizedBox.shrink(),
              )
            : const SizedBox.shrink(),
      );
    }

    // Deep tinted obsidian base so the top-anchored full-screen hero melts
    // invisibly into the lower controls deck with zero ShaderMask / saveLayer.
    final ambientBottom = Color.alphaBlend(
      req.accentColor.withValues(alpha: 0.08),
      const Color(0xFF06070A),
    );

    final Widget rawArtworkLayer = hasArtwork
        ? (animateStill
              ? RepaintBoundary(
                  child: AnimatedArtworkMotion(
                    enabled: true,
                    isPlaying: req.isPlaying && !isOutgoing,
                    identity: req.trackIdentity,
                    borderRadius: BorderRadius.zero,
                    depthEnabled: !AppPlatform.isAndroid && plan.depthEnabled,
                    cinematicBackdrop: true,
                    motionScale: plan.motionScale,
                    zoomDuration: plan.zoomDuration,
                    panDuration: plan.panDuration,
                    depthDuration: plan.depthDuration,
                    child: buildArtworkSource(fit: BoxFit.cover, notify: true),
                  ),
                )
              : buildArtworkSource(fit: BoxFit.cover, notify: true))
        : const SizedBox.expand();

    return LayoutBuilder(
      builder: (context, constraints) {
        final vpW = constraints.maxWidth;
        final vpH = constraints.maxHeight;
        final isPortraitPhone =
            vpW.isFinite && vpH.isFinite && vpW > 0 && vpH > vpW * 1.12;

        Widget framedArtworkLayer = Positioned.fill(child: rawArtworkLayer);
        if (isPortraitPhone && hasArtwork) {
          final topInset = MediaQuery.paddingOf(context).top;
          final framing = computeFullscreenPlayerPortraitFraming(
            viewportWidth: vpW,
            viewportHeight: vpH,
            videoAspect: 1.0,
            topInset: topInset,
          );
          if (framing.height > 0) {
            final topFeather = (framing.height * 0.10).clamp(36.0, 62.0);
            final bottomFeather = (framing.height * 0.21).clamp(72.0, 136.0);
            framedArtworkLayer = Positioned(
              key: const ValueKey('player-backdrop-portrait-framed-cover'),
              top: framing.topOffset,
              left: 0,
              right: 0,
              height: framing.height,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    rawArtworkLayer,
                    if (framing.topOffset > 2)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: topFeather,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                ambientBottom,
                                ambientBottom.withValues(alpha: 0.40),
                                ambientBottom.withValues(alpha: 0.0),
                              ],
                              stops: const [0.0, 0.44, 1.0],
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      height: bottomFeather,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              ambientBottom.withValues(alpha: 0.0),
                              ambientBottom.withValues(alpha: 0.16),
                              ambientBottom.withValues(alpha: 0.62),
                              ambientBottom,
                            ],
                            stops: const [0.0, 0.44, 0.80, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            if (isPortraitPhone)
              Positioned.fill(child: ColoredBox(color: ambientBottom)),
            framedArtworkLayer,
            if (plan.showAmbientAura && hasArtwork && !hasVideo)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: _BackdropAmbientAura(
                      accentColor: req.accentColor,
                      enabled: req.motionAllowed && !isOutgoing,
                      isPlaying: req.isPlaying && !isOutgoing,
                    ),
                  ),
                ),
              ),
            if (hasVideo)
              Positioned.fill(
                child: IgnorePointer(
                  child: SpotifyCanvasVideo(
                    key: ValueKey(
                      'engine-video-${slot.id}-${plan.videoCanonicalKey ?? plan.videoUrl}',
                    ),
                    url: plan.videoUrl!,
                    isPlaying:
                        !isOutgoing && (req.isPlaying || req.isLoadingAudio),
                    identity: req.trackIdentity,
                    startOffset: req.videoStartOffset,
                    durationHint: req.videoDurationHint,
                    portraitFitWidth: isPortraitPhone,
                    fullscreenTopBleed: isPortraitPhone,
                    ambientBottomColor: ambientBottom,
                    // Reveal instantaneously inside the slot because the Stage
                    // handles the single unified A -> B transition once ready.
                    revealDuration: Duration.zero,
                    revealCurve: Curves.easeInOutCubic,
                    onReadyChanged: (ready) {
                      if (ready && isStaging && plan.requiresVideoReady) {
                        _handleSlotReady(slot.id);
                      }
                    },
                    onError: () {
                      // Decoder failed on this staging video: commit immediately
                      // so its crisp HD artwork underneath reveals without waiting
                      // for the 2.4s safety timeout.
                      if (isStaging && plan.requiresVideoReady) {
                        _handleSlotReady(slot.id);
                      }
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final req = widget.request;
    final outgoing = _outgoingSlot;
    final active = _activeSlot;
    final staging = _stagingSlot;

    // Build slot subtrees ONCE outside AnimatedBuilder so transition ticks
    // never rebuild SpotifyCanvasVideo / SourceImage 60x per second.
    final outgoingScene = outgoing != null
        ? _buildSlotScene(outgoing, isStaging: false, isOutgoing: true)
        : null;
    final activeScene = active != null
        ? _buildSlotScene(active, isStaging: false, isOutgoing: false)
        : null;
    final stagingScene = staging != null
        ? _buildSlotScene(staging, isStaging: true, isOutgoing: false)
        : null;

    // Pause hidden 60fps GenerativeMeshCanvas shader overdraw once an opaque
    // full-screen cover or video completely covers the viewport.
    final hasOpaqueActiveBackdrop =
        active != null &&
        active.isReady &&
        (active.plan.videoUrl != null ||
            (active.plan.artworkSource?.trim().isNotEmpty ?? false));

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final height =
            constraints.maxHeight.isFinite && constraints.maxHeight > 0
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;

        return Stack(
          key: const ValueKey('player-visual-backdrop-stage'),
          fit: StackFit.expand,
          children: [
            // Persistent ambient GPU color mesh base: active only when no
            // opaque full-screen cover/video covers it (0% hidden shader waste).
            Positioned.fill(
              child: hasOpaqueActiveBackdrop
                  ? const ColoredBox(color: Colors.black)
                  : GenerativeMeshCanvas(
                      primaryColor: req.accentColor,
                      secondaryColor: req.secondaryAccentColor,
                      isPlaying: req.isPlaying && !req.disableAnimations,
                    ),
            ),

            // Unified double-buffered stage: outgoing, active, and staging
            // slots live in the exact same Stack keyed by permanent `slot.id`
            // so promoting a staging slot NEVER remounts its video decoder.
            Positioned.fill(
              key: const ValueKey('player-canvas-viewport'),
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _transitionController,
                  _waitBlurController,
                ]),
                builder: (context, _) {
                  final rawT = _transitionController.value.clamp(0.0, 1.0);
                  final style = _activeTransitionStyle;
                  final t = switch (style) {
                    PlayerVisualTransitionStyle.directionalSlide ||
                    PlayerVisualTransitionStyle.deckLift =>
                      Curves.easeOutCubic.transform(rawT),
                    PlayerVisualTransitionStyle.spatialFlip ||
                    PlayerVisualTransitionStyle.cinematicZoom =>
                      Curves.easeInOutQuart.transform(rawT),
                    PlayerVisualTransitionStyle.prismSweep ||
                    PlayerVisualTransitionStyle.blurMorph =>
                      Curves.easeInOutCubic.transform(rawT),
                  };
                  final waitDim = _waitBlurController.value.clamp(0.0, 1.0);
                  final dir = _activeTransitionDirection.toDouble();

                  Matrix4 buildTransform({
                    double dx = 0.0,
                    double dy = 0.0,
                    double scale = 1.0,
                    double rotateY = 0.0,
                  }) {
                    final m = Matrix4.identity();
                    if (rotateY.abs() > 0.0001) {
                      m.setEntry(3, 2, 0.00115);
                    }
                    if (dx != 0.0 || dy != 0.0) {
                      m.translateByDouble(dx, dy, 0.0, 1.0);
                    }
                    if (rotateY.abs() > 0.0001) {
                      m.rotateY(rotateY);
                    }
                    if ((scale - 1.0).abs() > 0.0001) {
                      m.scaleByDouble(scale, scale, 1.0, 1.0);
                    }
                    return m;
                  }

                  Widget wrapSlot(
                    _VisualBackdropSlot slot,
                    Widget scene, {
                    required bool isStaging,
                    required bool isOutgoing,
                    required double opacity,
                    required Matrix4 transform,
                  }) {
                    // Keep constant widget-tree depth across staging -> active ->
                    // outgoing so promoting a staging slot NEVER unmounts its
                    // hardware video decoder.
                    return Positioned.fill(
                      key: ValueKey('backdrop-slot-${slot.id}'),
                      child: IgnorePointer(
                        ignoring: isStaging || isOutgoing,
                        child: Transform(
                          alignment: Alignment.center,
                          transform: transform,
                          child: Opacity(
                            opacity: opacity.clamp(0.0, 1.0),
                            child: scene,
                          ),
                        ),
                      ),
                    );
                  }

                  final slots = <Widget>[];
                  final animatingIn = outgoing != null && rawT < 1.0;

                  // 1. Outgoing slot (animating smoothly A -> B).
                  if (outgoing != null && outgoingScene != null && rawT < 1.0) {
                    final (double outOpacity, Matrix4 outTransform) =
                        switch (style) {
                          PlayerVisualTransitionStyle.blurMorph => (
                            1.0 - t,
                            buildTransform(scale: lerpDouble(1.0, 1.03, t)!),
                          ),
                          PlayerVisualTransitionStyle.directionalSlide => (
                            1.0 - t,
                            buildTransform(dx: -width * 0.14 * dir * t),
                          ),
                          PlayerVisualTransitionStyle.spatialFlip => (
                            (1.0 - t * 1.15).clamp(0.0, 1.0),
                            buildTransform(
                              dx: -width * 0.10 * dir * t,
                              scale: lerpDouble(1.0, 0.89, t)!,
                              rotateY: -0.42 * dir * t,
                            ),
                          ),
                          PlayerVisualTransitionStyle.cinematicZoom => (
                            (1.0 - t).clamp(0.0, 1.0),
                            buildTransform(scale: lerpDouble(1.0, 0.86, t)!),
                          ),
                          PlayerVisualTransitionStyle.deckLift => (
                            (1.0 - t).clamp(0.0, 1.0),
                            buildTransform(
                              dy: -height * 0.04 * t,
                              scale: lerpDouble(1.0, 0.91, t)!,
                            ),
                          ),
                          PlayerVisualTransitionStyle.prismSweep => (
                            (1.0 - t).clamp(0.0, 1.0),
                            buildTransform(
                              dx: -width * 0.06 * dir * t,
                              scale: lerpDouble(1.0, 1.04, t)!,
                            ),
                          ),
                        };
                    slots.add(
                      wrapSlot(
                        outgoing,
                        outgoingScene,
                        isStaging: false,
                        isOutgoing: true,
                        opacity: outOpacity,
                        transform: outTransform,
                      ),
                    );
                  }

                  // 2. Active committed slot.
                  if (active != null && activeScene != null) {
                    final (double inOpacity, Matrix4 inTransform) = !animatingIn
                        ? (1.0, Matrix4.identity())
                        : switch (style) {
                            PlayerVisualTransitionStyle.blurMorph => (
                              t,
                              buildTransform(
                                scale: lerpDouble(1.025, 1.0, t)!,
                              ),
                            ),
                            PlayerVisualTransitionStyle.directionalSlide => (
                              t,
                              buildTransform(
                                dx: width * 0.18 * dir * (1.0 - t),
                              ),
                            ),
                            PlayerVisualTransitionStyle.spatialFlip => (
                              ((t - 0.10) / 0.90).clamp(0.0, 1.0),
                              buildTransform(
                                dx: width * 0.12 * dir * (1.0 - t),
                                scale: lerpDouble(0.89, 1.0, t)!,
                                rotateY: 0.38 * dir * (1.0 - t),
                              ),
                            ),
                            PlayerVisualTransitionStyle.cinematicZoom => (
                              t,
                              buildTransform(
                                scale: lerpDouble(1.15, 1.0, t)!,
                              ),
                            ),
                            PlayerVisualTransitionStyle.deckLift => (
                              t,
                              buildTransform(
                                dy: height * 0.11 * (1.0 - t),
                                scale: lerpDouble(0.96, 1.0, t)!,
                              ),
                            ),
                            PlayerVisualTransitionStyle.prismSweep => (
                              t,
                              buildTransform(
                                dx: width * 0.06 * dir * (1.0 - t),
                                scale: lerpDouble(1.04, 1.0, t)!,
                              ),
                            ),
                          };
                    slots.add(
                      wrapSlot(
                        active,
                        activeScene,
                        isStaging: false,
                        isOutgoing: false,
                        opacity: inOpacity,
                        transform: inTransform,
                      ),
                    );
                  }

                  // Luminous optical prism sweep veil during prismSweep transition
                  if (animatingIn &&
                      style == PlayerVisualTransitionStyle.prismSweep) {
                    final beamIntensity = math.sin(rawT * math.pi);
                    final sweepPos = dir >= 0
                        ? lerpDouble(-0.35, 1.35, t)!
                        : lerpDouble(1.35, -0.35, t)!;
                    final beamW = width * 0.55;
                    final beamLeft = sweepPos * width - beamW * 0.5;
                    slots.add(
                      Positioned.fill(
                        key: const ValueKey('backdrop-prism-sweep-veil'),
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.transparent,
                                  req.accentColor.withValues(
                                    alpha: 0.24 * beamIntensity,
                                  ),
                                  Colors.white.withValues(
                                    alpha: 0.28 * beamIntensity,
                                  ),
                                  req.secondaryAccentColor.withValues(
                                    alpha: 0.18 * beamIntensity,
                                  ),
                                  Colors.transparent,
                                ],
                                stops: [
                                  ((beamLeft) / width).clamp(0.0, 1.0),
                                  ((beamLeft + beamW * 0.32) / width).clamp(
                                    0.0,
                                    1.0,
                                  ),
                                  ((beamLeft + beamW * 0.50) / width).clamp(
                                    0.0,
                                    1.0,
                                  ),
                                  ((beamLeft + beamW * 0.72) / width).clamp(
                                    0.0,
                                    1.0,
                                  ),
                                  ((beamLeft + beamW) / width).clamp(0.0, 1.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  // Lightweight dim veil during slow resolution (zero blur
                  // saveLayer on live hardware video textures!).
                  if (!animatingIn && waitDim > 0.02) {
                    slots.add(
                      Positioned.fill(
                        key: const ValueKey('backdrop-wait-dim'),
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Colors.black.withValues(
                              alpha: waitDim * 0.28,
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  // 3. Offscreen staging slot (decoding frame 1 / HD pixels at
                  //    opacity 0.0 with identical widget tree depth so
                  //    promoting it NEVER unmounts or restarts its decoder).
                  if (staging != null && stagingScene != null) {
                    slots.add(
                      wrapSlot(
                        staging,
                        stagingScene,
                        isStaging: true,
                        isOutgoing: false,
                        opacity: 0.0,
                        transform: Matrix4.identity(),
                      ),
                    );
                  }

                  return Stack(fit: StackFit.expand, children: slots);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Subtle ambient breathing halo behind HD still covers when no video loop is
/// active.
class _BackdropAmbientAura extends StatefulWidget {
  const _BackdropAmbientAura({
    required this.accentColor,
    required this.enabled,
    required this.isPlaying,
  });

  final Color accentColor;
  final bool enabled;
  final bool isPlaying;

  @override
  State<_BackdropAmbientAura> createState() => _BackdropAmbientAuraState();
}

class _BackdropAmbientAuraState extends State<_BackdropAmbientAura> {
  // Throttle the continuous breathing halo to ~60 fps: it otherwise rebuilds a
  // RadialGradient on every vsync of a high-refresh display.
  final _vsync = FrameRateTickerProvider();
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: _vsync,
      duration: const Duration(seconds: 6),
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
  }

  void _sync() {
    if (widget.enabled && widget.isPlaying && !AppPlatform.isFlutterTest) {
      if (!_controller.isAnimating) {
        _controller.repeat(reverse: true);
      }
    } else {
      _controller.stop();
    }
  }

  @override
  void didUpdateWidget(covariant _BackdropAmbientAura oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.isPlaying != widget.isPlaying) {
      _sync();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _vsync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final pulse = Curves.easeInOutSine.transform(_controller.value);
        final alpha = 0.08 + pulse * 0.12;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.18 + pulse * 0.06),
              radius: 0.92 + pulse * 0.10,
              colors: [
                widget.accentColor.withValues(alpha: alpha),
                Colors.transparent,
              ],
            ),
          ),
        );
      },
    );
  }
}

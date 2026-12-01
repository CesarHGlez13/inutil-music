import 'dart:async';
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
      animateStillArtwork: true,
      depthEnabled: true,
      motionScale: 2.15,
      zoomDuration: const Duration(seconds: 11),
      panDuration: const Duration(seconds: 13),
      depthDuration: const Duration(seconds: 15),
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
    // No official Apple animated cover exists for this track -> bring the
    // decoded 1280px cover to life with smooth breathing zoom + pan + 3D depth.
    return VisualEngineScenePlan(
      sceneKey:
          'animated|hd|${request.trackIdentity}|${request.artworkSource ?? ''}',
      isPendingResolution: false,
      requiresVideoReady: false,
      videoUrl: null,
      artworkSource: request.artworkSource,
      artworkFallbackSource: request.artworkFallbackSource,
      animateStillArtwork: true,
      depthEnabled: true,
      motionScale: 2.35,
      zoomDuration: const Duration(seconds: 8),
      panDuration: const Duration(seconds: 9),
      depthDuration: const Duration(seconds: 11),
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
  static const _slowNetworkBlurDelay = Duration(milliseconds: 300);
  static const _slowNetworkBlurInDuration = Duration(milliseconds: 260);
  static const _slowNetworkBlurOutDuration = Duration(milliseconds: 220);
  static const _safetyCommitTimeout = Duration(milliseconds: 1800);

  late final AnimationController _transitionController;
  late final AnimationController _waitBlurController;

  int _nextSlotId = 1;
  _VisualBackdropSlot? _activeSlot;
  _VisualBackdropSlot? _outgoingSlot;
  _VisualBackdropSlot? _stagingSlot;
  int _activeTransitionDirection = 1;
  PlayerVisualTransitionStyle _activeTransitionStyle =
      PlayerVisualTransitionStyle.blurMorph;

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
    _safetyCommitTimer ??= Timer(_safetyCommitTimeout, () {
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
      return;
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
        _safetyCommitTimer ??= Timer(_safetyCommitTimeout, () {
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
    final hasArtwork = (plan.artworkSource?.trim().isNotEmpty ?? false);
    final immediatelyReady = !plan.requiresVideoReady && !hasArtwork;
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

    if (previous == null || !_animationsAllowed) {
      _outgoingSlot = null;
      _transitionController.value = 1.0;
      return;
    }

    _outgoingSlot = previous;
    _activeTransitionStyle = incoming.request.transitionStyle;
    _activeTransitionDirection = incoming.request.transitionDirection >= 0
        ? 1
        : -1;
    final duration =
        _activeTransitionStyle == PlayerVisualTransitionStyle.directionalSlide
        ? _directionalSlideDuration
        : _blurMorphDuration;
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
        cacheWidth: 1280,
        filterQuality: FilterQuality.high,
        onImageDecoded: notify && !plan.requiresVideoReady && isStaging
            ? (_) => _handleSlotReady(slot.id)
            : null,
        fallback: hasFallbackArtwork
            ? SourceImage(
                source: plan.artworkFallbackSource,
                fit: fit,
                cacheWidth: 1280,
                filterQuality: FilterQuality.high,
                onImageDecoded: notify && !plan.requiresVideoReady && isStaging
                    ? (_) => _handleSlotReady(slot.id)
                    : null,
                fallback: const SizedBox.shrink(),
              )
            : const SizedBox.shrink(),
      );
    }

    final Widget artworkLayer = hasArtwork
        ? LayoutBuilder(
            builder: (context, constraints) {
              final vpW = constraints.maxWidth;
              final vpH = constraints.maxHeight;
              final isPortraitPhone =
                  vpW.isFinite && vpH.isFinite && vpW > 0 && vpH > vpW * 1.15;

              if (!isPortraitPhone) {
                return RepaintBoundary(
                  child: AnimatedArtworkMotion(
                    enabled: animateStill,
                    isPlaying: req.isPlaying && !isOutgoing,
                    identity: req.trackIdentity,
                    borderRadius: BorderRadius.zero,
                    depthEnabled: animateStill && plan.depthEnabled,
                    cinematicBackdrop: animateStill,
                    motionScale: plan.motionScale,
                    zoomDuration: plan.zoomDuration,
                    panDuration: plan.panDuration,
                    depthDuration: plan.depthDuration,
                    child: buildArtworkSource(fit: BoxFit.cover, notify: true),
                  ),
                );
              }

              // Portrait phone framing (Apple Music style):
              // 1) Soft blurred ambient cover fills 100% of the screen so the
              //    top bar and bottom controls inherit the real album colors.
              // 2) The sharp 1280px cover fits the exact screen width (square
              //    1:1 = vpW x vpW, zero horizontal over-zoom cropping!), sits
              //    comfortably below the status bar + player header, and
              //    feathers softly at its top and bottom edges into the ambient
              //    backdrop. Matches 1:1 animated video framing pixel-for-pixel
              //    so crossfades have zero vertical jump.
              final topInset = MediaQuery.paddingOf(context).top;
              final framing = computePortraitVisualFraming(
                viewportWidth: vpW,
                viewportHeight: vpH,
                topInset: topInset,
                videoAspect: 1.0,
              );
              final coverBoxHeight = framing.height;
              final topOffset = framing.topOffset;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 18,
                          sigmaY: 18,
                          tileMode: TileMode.mirror,
                        ),
                        child: ColorFiltered(
                          colorFilter: ColorFilter.mode(
                            Colors.black.withValues(alpha: 0.30),
                            BlendMode.darken,
                          ),
                          child: SourceImage(
                            source: plan.artworkSource,
                            fallbackSource: plan.artworkFallbackSource,
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                            filterQuality: FilterQuality.low,
                            fallback: const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: topOffset,
                    left: 0,
                    right: 0,
                    height: coverBoxHeight,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.075, 0.82, 1.0],
                      ).createShader(bounds),
                      child: ClipRect(
                        child: RepaintBoundary(
                          child: AnimatedArtworkMotion(
                            enabled: animateStill,
                            isPlaying: req.isPlaying && !isOutgoing,
                            identity: req.trackIdentity,
                            borderRadius: BorderRadius.zero,
                            depthEnabled:
                                !AppPlatform.isAndroid &&
                                animateStill &&
                                plan.depthEnabled,
                            cinematicBackdrop: animateStill,
                            motionScale: plan.motionScale,
                            zoomDuration: plan.zoomDuration,
                            panDuration: plan.panDuration,
                            depthDuration: plan.depthDuration,
                            child: buildArtworkSource(
                              fit: BoxFit.cover,
                              notify: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          )
        : const SizedBox.expand();

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: artworkLayer),
        if (plan.showAmbientAura && hasArtwork)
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
                portraitFitWidth: true,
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
  }

  @override
  Widget build(BuildContext context) {
    final req = widget.request;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;

        return Stack(
          key: const ValueKey('player-visual-backdrop-stage'),
          fit: StackFit.expand,
          children: [
            // Persistent ambient GPU color mesh base: never pure harsh black
            // even on the very first cold frame before the first track loads.
            Positioned.fill(
              child: GenerativeMeshCanvas(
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
                  final isSlide =
                      _activeTransitionStyle ==
                      PlayerVisualTransitionStyle.directionalSlide;
                  final t = isSlide
                      ? Curves.easeOutCubic.transform(rawT)
                      : Curves.easeInOutCubic.transform(rawT);
                  final waitBlurSigma =
                      _waitBlurController.value.clamp(0.0, 1.0) * 9.0;
                  final dir = _activeTransitionDirection.toDouble();

                  Widget wrapSlot(
                    _VisualBackdropSlot slot, {
                    required bool isStaging,
                    required bool isOutgoing,
                    required double opacity,
                    required double dx,
                    required double scale,
                    required double blurSigma,
                  }) {
                    final blurActive = blurSigma > 0.15;
                    return Positioned.fill(
                      key: ValueKey('backdrop-slot-${slot.id}'),
                      child: IgnorePointer(
                        ignoring: isStaging || isOutgoing,
                        child: Transform.translate(
                          offset: Offset(dx, 0),
                          child: Transform.scale(
                            scale: scale,
                            child: Opacity(
                              opacity: opacity.clamp(0.0, 1.0),
                              child: ImageFiltered(
                                enabled: blurActive,
                                imageFilter: ImageFilter.blur(
                                  sigmaX: blurActive ? blurSigma : 0.0,
                                  sigmaY: blurActive ? blurSigma : 0.0,
                                  tileMode: TileMode.mirror,
                                ),
                                child: _buildSlotScene(
                                  slot,
                                  isStaging: isStaging,
                                  isOutgoing: isOutgoing,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  final slots = <Widget>[];

                  // 1. Outgoing slot (fading / sliding out smoothly A -> B).
                  final outgoing = _outgoingSlot;
                  if (outgoing != null && rawT < 1.0) {
                    slots.add(
                      wrapSlot(
                        outgoing,
                        isStaging: false,
                        isOutgoing: true,
                        opacity: 1.0 - t,
                        dx: isSlide ? -width * 0.14 * dir * t : 0.0,
                        scale: isSlide ? 1.0 : lerpDouble(1.0, 1.03, t)!,
                        blurSigma: 0.0,
                      ),
                    );
                  }

                  // 2. Active committed slot (visible at 1.0, or animating in).
                  final active = _activeSlot;
                  if (active != null) {
                    final animatingIn = outgoing != null && rawT < 1.0;
                    slots.add(
                      wrapSlot(
                        active,
                        isStaging: false,
                        isOutgoing: false,
                        opacity: animatingIn ? t : 1.0,
                        dx: (animatingIn && isSlide)
                            ? width * 0.18 * dir * (1.0 - t)
                            : 0.0,
                        scale: (animatingIn && !isSlide)
                            ? lerpDouble(1.025, 1.0, t)!
                            : 1.0,
                        blurSigma: animatingIn ? 0.0 : waitBlurSigma,
                      ),
                    );
                  }

                  // 3. Offscreen staging slot (decoding frame 1 / HD pixels at
                  //    opacity 0.0 with identical widget tree depth so
                  //    promoting it NEVER unmounts or restarts its decoder).
                  final staging = _stagingSlot;
                  if (staging != null) {
                    slots.add(
                      wrapSlot(
                        staging,
                        isStaging: true,
                        isOutgoing: false,
                        opacity: 0.0,
                        dx: 0.0,
                        scale: 1.0,
                        blurSigma: 0.0,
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

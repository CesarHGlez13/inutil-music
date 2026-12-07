import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../../core/platform/app_platform.dart';
import 'package:flutter/rendering.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/player/visual_load_diagnostics.dart';
import 'artwork_inset_detector.dart';
import 'inutil_canvas_engine.dart';
import 'inutil_linux_canvas_engine.dart';

const animatedArtworkIntroOffset = Duration(seconds: 8);

/// Computes portrait phone framing (`topOffset`, `height`) for full-screen
/// Canvas videos, animated covers, landscape video previews, and still 1:1 HD
/// covers so artwork sits cleanly below the status bar + top player header
/// while leaving balanced breathing room above lyrics and controls.
({double topOffset, double height}) computePortraitVisualFraming({
  required double viewportWidth,
  required double viewportHeight,
  required double topInset,
  required double videoAspect,
}) {
  if (viewportWidth <= 0 || viewportHeight <= 0) {
    return (topOffset: 0.0, height: 0.0);
  }
  final safeTop = topInset.isFinite && topInset > 0 ? topInset : 0.0;
  final aspect = videoAspect.isFinite && videoAspect > 0 ? videoAspect : 1.0;

  // 1:1 square covers (still HD cover and Apple 1:1 animated artwork).
  if (aspect >= 0.90 && aspect <= 1.08) {
    final topOffset = (safeTop + 68.0).clamp(
      viewportHeight * 0.135,
      viewportHeight * 0.195,
    );
    final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight * 0.56);
    final height = (viewportWidth / aspect).clamp(0.0, maxH);
    return (topOffset: topOffset, height: height);
  }

  // 3:4 vertical Apple animated artwork.
  if (aspect >= 0.68 && aspect < 0.90) {
    final topOffset = (safeTop + 56.0).clamp(
      viewportHeight * 0.11,
      viewportHeight * 0.16,
    );
    final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight * 0.66);
    final height = (viewportWidth / aspect).clamp(0.0, maxH);
    return (topOffset: topOffset, height: height);
  }

  // 9:16 portrait Spotify Canvas.
  if (aspect < 0.68) {
    final topOffset = (safeTop + 38.0).clamp(
      viewportHeight * 0.08,
      viewportHeight * 0.125,
    );
    final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight);
    final height = (viewportWidth / aspect).clamp(0.0, maxH);
    return (topOffset: topOffset, height: height);
  }

  // Landscape music-video preview (e.g., 16:9) on portrait phone.
  final topOffset = (safeTop + 64.0).clamp(
    viewportHeight * 0.125,
    viewportHeight * 0.18,
  );
  final naturalHeight = viewportWidth / aspect;
  final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight * 0.44);
  final minH = math.min(maxH, viewportHeight * 0.34);
  final height = (naturalHeight * 1.48).clamp(minH, maxH);
  return (topOffset: topOffset, height: height);
}

/// Computes full-screen portrait framing for the immersive Now Playing player
/// starting cleanly right below the status bar (~46-54px, melting seamlessly
/// into pure OLED black with zero gray top bar) so covers, Apple animated art,
/// Spotify Canvas, and 16:9 video previews sit lower in the golden center
/// window without colliding with status bar icons or over-zooming.
({double topOffset, double height}) computeFullscreenPlayerPortraitFraming({
  required double viewportWidth,
  required double viewportHeight,
  required double videoAspect,
  double topInset = 0.0,
}) {
  if (viewportWidth <= 0 || viewportHeight <= 0) {
    return (topOffset: 0.0, height: 0.0);
  }
  final safeTop = topInset.isFinite && topInset > 0 ? topInset : 0.0;
  final aspect = videoAspect.isFinite && videoAspect > 0 ? videoAspect : 1.0;

  // 1:1 square covers (still HD cover and Apple 1:1 animated artwork):
  // reaches down behind lyrics, title, and seekbar (~78% down, matching 9:16
  // Canvas depth) while staying well below the old 2.20x full-height zoom.
  if (aspect >= 0.90 && aspect <= 1.08) {
    final topOffset = (safeTop + 10.0).clamp(
      viewportHeight * 0.045,
      viewportHeight * 0.075,
    );
    final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight * 0.78);
    final minH = math.min(maxH, viewportHeight * 0.72);
    final height = (viewportWidth * 1.56).clamp(minH, maxH);
    return (topOffset: topOffset, height: height);
  }

  // 3:4 vertical Apple animated artwork: flows down behind seekbar & Play
  // button (~84% down) with gentle ~1.28x zoom instead of ~1.65x.
  if (aspect >= 0.68 && aspect < 0.90) {
    final topOffset = (safeTop + 6.0).clamp(
      viewportHeight * 0.035,
      viewportHeight * 0.065,
    );
    final naturalH = viewportWidth / aspect;
    final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight * 0.85);
    final minH = math.min(maxH, viewportHeight * 0.76);
    final height = (naturalH * 1.28).clamp(minH, maxH);
    return (topOffset: topOffset, height: height);
  }

  // 9:16 portrait Spotify Canvas (reference Billie Eilish look): sleek status
  // clear (~34-42px) flowing down ~88-92% behind the Play button.
  if (aspect < 0.68) {
    final topOffset = (safeTop + 4.0).clamp(
      viewportHeight * 0.03,
      viewportHeight * 0.055,
    );
    final naturalH = viewportWidth / aspect;
    final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight);
    final minH = math.min(maxH, viewportHeight * 0.82);
    final height = (naturalH * 1.06).clamp(minH, maxH);
    return (topOffset: topOffset, height: height);
  }

  // 16:9 landscape music-video preview: reaches ~82% down (behind lyrics,
  // title, seekbar, and into Play button — matching 9:16 Canvas reach with no
  // aggressive dark wall above the title) while still cutting zoom vs 3.91x.
  final topOffset = (safeTop + 10.0).clamp(
    viewportHeight * 0.045,
    viewportHeight * 0.075,
  );
  final maxH = (viewportHeight - topOffset).clamp(0.0, viewportHeight * 0.80);
  final minH = math.min(maxH, viewportHeight * 0.75);
  final height = (viewportHeight * 0.77).clamp(minH, maxH);
  return (topOffset: topOffset, height: height);
}

@visibleForTesting
bool isRemoteArtworkVideoSizeAllowed(Size size) =>
    size.width > 0 &&
    size.height > 0 &&
    size.longestSide <= 1920 &&
    size.width * size.height <= 2200000;

@visibleForTesting
Duration effectiveArtworkVideoStartOffset(
  Duration requested,
  Duration videoDuration, {
  Duration? durationHint,
}) {
  // Short clips must retain enough material for a useful loop.
  if (requested <= Duration.zero) {
    return Duration.zero;
  }
  // Fragmented streams can report zero or one millisecond. Only use the
  // song-duration hint for those unknown timelines, not for a real short clip.
  final usableDuration = videoDuration > const Duration(milliseconds: 1)
      ? videoDuration
      : durationHint ?? videoDuration;
  if (usableDuration <= requested + const Duration(seconds: 2)) {
    return Duration.zero;
  }
  return requested;
}

@visibleForTesting
double effectivePortraitArtworkZoom(Size videoSize, double requestedZoom) {
  // A square fallback must not inherit the crop intended for an inset
  // portrait master. Leave full-bleed videos unchanged at the call site.
  if (requestedZoom <= 1 ||
      videoSize.isEmpty ||
      videoSize.width / videoSize.height >= 0.9) {
    return 1.0;
  }
  return requestedZoom;
}

/// Transparent until a decoded video frame exists. Keep the existing cover
/// underneath this widget so loading, offline and decoder errors are harmless.
class SpotifyCanvasVideo extends StatefulWidget {
  const SpotifyCanvasVideo({
    required this.url,
    required this.isPlaying,
    this.identity,
    this.startOffset = Duration.zero,
    this.durationHint = Duration.zero,
    this.autoFitInsetArtwork = false,
    this.portraitFitWidth = false,
    this.fullscreenTopBleed = false,
    this.ambientTopColor,
    this.ambientBottomColor,
    this.coverPath,
    this.revealDuration = const Duration(milliseconds: 250),
    this.revealCurve = Curves.easeInOutCubic,
    this.onReadyChanged,
    this.onError,
    super.key,
  });

  final Uri url;
  final bool isPlaying;
  final String? identity;
  final Duration startOffset;
  final Duration durationHint;
  final bool autoFitInsetArtwork;

  /// On tall portrait phones (`height > width`), fits portrait/square Canvas
  /// and Apple animated covers to a bounded aspect height without extreme
  /// vertical-cover over-zoom, blending the edges softly into the ambient
  /// backdrop without `ShaderMask` / `saveLayer` overhead.
  final bool portraitFitWidth;

  /// When true alongside [portraitFitWidth], anchors the media at `top = 0`
  /// (true full-screen behind the status bar & header) and paints an opaque
  /// ambient base underneath so a static cover behind this video can never
  /// poke out and create a split-screen artifact.
  final bool fullscreenTopBleed;
  final Color? ambientTopColor;
  final Color? ambientBottomColor;
  final String? coverPath;
  final Duration revealDuration;
  final Curve revealCurve;
  final ValueChanged<bool>? onReadyChanged;
  final VoidCallback? onError;

  @override
  State<SpotifyCanvasVideo> createState() => _SpotifyCanvasVideoState();
}

class _SpotifyCanvasVideoState extends State<SpotifyCanvasVideo>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _introFastForwardSpeed = 8.0;
  static const _loopFrameCrossfadeDuration = Duration(milliseconds: 400);
  static const _loopFrameHoldBeforeFade = Duration(milliseconds: 100);
  static const _loopFrameDecodeGuard = Duration(milliseconds: 120);
  static const _loopFrameMaxSide = 480.0;
  static const _insetProbeMaxSide = 192.0;
  static final LinkedHashMap<String, double> _insetZoomCache = LinkedHashMap();

  late final AnimationController _revealController;
  VideoPlayerController? _controller;
  InutilCanvasController? _canvasController;
  InutilLinuxCanvasController? _linuxCanvasController;
  final GlobalKey _videoFrameBoundaryKey = GlobalKey();
  ui.Image? _loopFrame;
  bool _loopFrameFadingOut = false;
  bool _loopFrameCaptureUnavailable = false;
  Timer? _loopFrameFadeTimer;
  Timer? _loopFrameReleaseTimer;
  bool _ready = false;
  bool _hasStartedPlaying = false;

  void _syncRevealAnimation() {
    if (widget.isPlaying) {
      _hasStartedPlaying = true;
    }
    final shouldReveal =
        _ready && (_hasStartedPlaying || AppPlatform.isFlutterTest);
    final target = shouldReveal ? (_insetFitResolved ? 1.0 : 0.02) : 0.0;
    final dur = _loopFrame != null && !_ready
        ? Duration.zero
        : _loopFrame != null
        ? _loopFrameCrossfadeDuration
        : widget.revealDuration;
    if (dur == Duration.zero || target == 0.0) {
      _revealController.value = target;
    } else {
      _revealController.animateTo(
        target,
        duration: dur,
        curve: _loopFrame != null
            ? Curves.easeInOutCubic
            : widget.revealCurve,
      );
    }
  }

  void _setReady(bool ready) {
    if (_ready == ready) return;
    if (mounted) {
      setState(() => _ready = ready);
      _syncRevealAnimation();
    } else {
      _ready = ready;
    }
    widget.onReadyChanged?.call(ready);
  }

  bool _active = true;
  bool _tickerEnabled = true;
  int _generation = 0;
  int _loopRestartToken = 0;
  Duration _effectiveStartOffset = Duration.zero;
  bool _restartingLoop = false;
  bool _recoveringLateCompletion = false;
  bool _loopRestartSeekIssued = false;
  bool _loopRestartPending = false;
  bool _loopHasAdvancedSinceRestart = false;
  bool _fastForwardingIntro = false;
  bool _insetFitAttempted = false;
  bool _insetFitResolved = true;
  double _insetZoom = 1;
  final Stopwatch _startupTimer = Stopwatch();

  @override
  void initState() {
    super.initState();
    _revealController = AnimationController(
      vsync: this,
      duration: widget.revealDuration,
      value: 0.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    WidgetsBinding.instance.addObserver(this);
    _active =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _resetInsetFit();
    unawaited(_open());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _synchronizePlayback();
  }

  @override
  void didUpdateWidget(covariant SpotifyCanvasVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    final upgradedSameTrackToCache =
        _ready &&
        oldWidget.identity != null &&
        oldWidget.identity == widget.identity &&
        oldWidget.startOffset == widget.startOffset &&
        ((oldWidget.url.scheme.startsWith('http') &&
                widget.url.scheme == 'file') ||
            (oldWidget.url.scheme == 'file' &&
                widget.url.scheme.startsWith('http')));
    if (!upgradedSameTrackToCache &&
        (oldWidget.url != widget.url ||
            oldWidget.startOffset != widget.startOffset)) {
      unawaited(_open());
    } else {
      if (upgradedSameTrackToCache && _ready) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _ready) {
            widget.onReadyChanged?.call(true);
          }
        });
      }
      if (oldWidget.coverPath != widget.coverPath ||
          oldWidget.autoFitInsetArtwork != widget.autoFitInsetArtwork) {
        _resetInsetFit(keepVisible: _ready);
        _queueInsetFitAnalysis();
      }
      if (oldWidget.isPlaying != widget.isPlaying) {
        if (widget.isPlaying) {
          _hasStartedPlaying = true;
          _syncRevealAnimation();
        }
        _synchronizePlayback();
      }
    }
  }

  String? get _insetCacheKey {
    if (!widget.autoFitInsetArtwork) return null;
    return '${widget.url}|${widget.coverPath}';
  }

  void _resetInsetFit({bool keepVisible = false}) {
    final key = _insetCacheKey;
    final cachedZoom = key == null ? null : _insetZoomCache[key];
    _insetZoom = cachedZoom ?? 1;
    _insetFitResolved = keepVisible || cachedZoom != null || key == null;
    _insetFitAttempted = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _synchronizePlayback();
  }

  Future<void> _open() async {
    final generation = ++_generation;
    _startupTimer
      ..reset()
      ..start();
    logVisualLoad(
      'video decoder opening',
      track: widget.identity ?? widget.url.toString(),
    );
    final previous = _controller;
    final previousCanvas = _canvasController;
    final previousLinuxCanvas = _linuxCanvasController;
    _controller = null;
    _canvasController = null;
    _linuxCanvasController = null;
    _hasStartedPlaying = widget.isPlaying;
    _setReady(false);
    _clearLoopFrame();
    _effectiveStartOffset = Duration.zero;
    _loopRestartToken++;
    _restartingLoop = false;
    _recoveringLateCompletion = false;
    _loopRestartSeekIssued = false;
    _loopRestartPending = false;
    _loopHasAdvancedSinceRestart = false;
    _fastForwardingIntro = false;
    _loopFrameCaptureUnavailable = false;
    _resetInsetFit();
    if (mounted) setState(() {});
    if (previous != null) unawaited(previous.dispose());
    if (previousLinuxCanvas != null) {
      await previousLinuxCanvas.dispose();
      if (!mounted || generation != _generation) return;
    }
    if (previousCanvas != null) {
      // Libera primero el decodificador hardware saliente para evitar competir
      // por ranuras MediaCodec al abrir el siguiente vídeo.
      await previousCanvas.dispose();
      if (!mounted || generation != _generation) return;
    }

    // Under degraded network or recent audio buffering stalls, yield bandwidth
    // and GPU decoding silently for uncached remote videos so the crisp static
    // cover stays rock-solid while audio takes 100% priority. Local cached
    // `file://` videos always open in 0 ms.
    final isRemoteVideo =
        widget.url.scheme == 'http' || widget.url.scheme == 'https';
    if (isRemoteVideo && PlaybackNetworkPressure.instance.preferLowBandwidth) {
      logVisualLoad(
        'remote canvas yielded silently under low-bandwidth pressure',
        track: widget.identity ?? widget.url.toString(),
      );
      _setReady(false);
      return;
    }

    if (InutilCanvasEngine.shouldUseNativeAndroidEngine(
      VideoPlayerPlatform.instance,
    )) {
      await _openNativeAndroidCanvas(generation);
      return;
    }

    if (InutilLinuxCanvasEngine.shouldUseNativeLinuxEngine(
      VideoPlayerPlatform.instance,
    )) {
      await _openNativeLinuxCanvas(generation);
      return;
    }

    VideoPlayerController? controller;
    try {
      // The player cache hands us only completed local media. Keeping the
      // decoder off the network also makes a track switch stop the old fetch.
      controller = widget.url.scheme == 'file'
          ? VideoPlayerController.file(
              File.fromUri(widget.url),
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            )
          : VideoPlayerController.networkUrl(
              widget.url,
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            );
      _controller = controller;
      await controller.initialize().timeout(const Duration(seconds: 9));
      if (!mounted || generation != _generation) {
        await controller.dispose();
        return;
      }
      if (!isRemoteArtworkVideoSizeAllowed(controller.value.size)) {
        throw const FormatException('Artwork video exceeds display budget');
      }
      logVisualLoad(
        'video decoder initialized',
        track: widget.identity ?? widget.url.toString(),
        elapsedMs: _startupTimer.elapsedMilliseconds,
      );
      await controller.setVolume(0);
      final startOffset = effectiveArtworkVideoStartOffset(
        widget.startOffset,
        controller.value.duration,
        durationHint: widget.durationHint,
      );
      if (widget.startOffset > Duration.zero && startOffset == Duration.zero) {
        // Do not expose a static intro when the clip cannot provide a useful
        // post-intro loop. The original album cover remains underneath.
        throw const FormatException('Artwork clip is shorter than its intro');
      }
      _effectiveStartOffset = startOffset;
      if (startOffset > Duration.zero &&
          controller.value.duration <=
              startOffset + const Duration(seconds: 2) &&
          widget.durationHint > startOffset + const Duration(seconds: 2)) {
        // Fragmented MP4 artwork can omit its total duration. Use the known
        // song duration as the controller's seek bound; the native decoder
        // still clamps to the clip's actual end.
        controller.value = controller.value.copyWith(
          duration: widget.durationHint,
        );
      }
      logVisualLoad(
        'video timeline requested=${widget.startOffset.inMilliseconds}ms effective=${startOffset.inMilliseconds}ms duration=${controller.value.duration.inMilliseconds}ms hint=${widget.durationHint.inMilliseconds}ms',
        track: widget.identity ?? widget.url.toString(),
      );
      await controller.setLooping(startOffset == Duration.zero);
      if (startOffset > Duration.zero) {
        // Start the muted decoder before seeking. Some platform players can
        // defer a seek issued while newly initialized and paused, then decode
        // from zero when play() is first called. The still cover hides those
        // priming frames until the video reaches the requested offset.
        if (_active && _tickerEnabled) {
          await controller.play();
        }
        await controller.seekTo(startOffset);
        if (!mounted || generation != _generation) {
          await controller.dispose();
          return;
        }
        logVisualLoad(
          'video intro seek requested',
          track: widget.identity ?? widget.url.toString(),
          elapsedMs: startOffset.inMilliseconds,
        );
      }
      controller.addListener(_onVideoChanged);
      // Prime the first frame, even for a paused song. The still cover stays
      // visible until position advances and the texture is ready to paint.
      _synchronizePlayback();
    } catch (_) {
      if (generation == _generation) {
        logVisualLoad(
          'video decoder failed',
          track: widget.identity ?? widget.url.toString(),
          elapsedMs: _startupTimer.elapsedMilliseconds,
        );
        _controller = null;
        if (mounted) {
          _setReady(false);
          widget.onError?.call();
        }
      }
      if (controller != null) unawaited(controller.dispose());
    }
  }

  Future<void> _openNativeAndroidCanvas(int generation) async {
    InutilCanvasController? canvas;
    try {
      canvas = await InutilCanvasEngine.create(
        uri: widget.url,
        startOffset: widget.startOffset,
        durationHint: widget.durationHint,
        playing: _active && _tickerEnabled && widget.isPlaying,
      );
      if (!mounted || generation != _generation) {
        await canvas.dispose();
        return;
      }
      _canvasController = canvas;
      canvas.onReady = () {
        if (!mounted || generation != _generation) return;
        logVisualLoad(
          'native video-only canvas ready',
          track: widget.identity ?? widget.url.toString(),
          elapsedMs: _startupTimer.elapsedMilliseconds,
        );
        _insetFitResolved = true;
        _setReady(true);
        _synchronizePlayback();
      };
      canvas.onSizeChanged = () {
        if (!mounted || generation != _generation) return;
        setState(() {});
      };
      canvas.onError = () {
        if (!mounted || generation != _generation) return;
        final failed = _canvasController;
        _canvasController = null;
        _setReady(false);
        widget.onError?.call();
        if (failed != null) unawaited(failed.dispose());
      };
      if (canvas.isReady) {
        canvas.onReady?.call();
      } else if (canvas.hasFailed) {
        canvas.onError?.call();
      }
    } catch (_) {
      if (generation == _generation) {
        _canvasController = null;
        if (mounted) {
          _setReady(false);
          widget.onError?.call();
        }
      }
      if (canvas != null) unawaited(canvas.dispose());
    }
  }

  Future<void> _openNativeLinuxCanvas(int generation) async {
    InutilLinuxCanvasController? linuxCanvas;
    try {
      linuxCanvas = await InutilLinuxCanvasEngine.create(
        uri: widget.url,
        startOffset: widget.startOffset,
        durationHint: widget.durationHint,
        playing: _active && _tickerEnabled && widget.isPlaying,
      );
      if (!mounted || generation != _generation) {
        await linuxCanvas.dispose();
        return;
      }
      _linuxCanvasController = linuxCanvas;
      linuxCanvas.onReady = () {
        if (!mounted || generation != _generation) return;
        logVisualLoad(
          'native linux libmpv canvas ready',
          track: widget.identity ?? widget.url.toString(),
          elapsedMs: _startupTimer.elapsedMilliseconds,
        );
        _insetFitResolved = true;
        _setReady(true);
        _synchronizePlayback();
      };
      linuxCanvas.onSizeChanged = () {
        if (!mounted || generation != _generation) return;
        setState(() {});
      };
      linuxCanvas.onError = () {
        if (!mounted || generation != _generation) return;
        final failed = _linuxCanvasController;
        _linuxCanvasController = null;
        _setReady(false);
        widget.onError?.call();
        if (failed != null) unawaited(failed.dispose());
      };
    } catch (_) {
      if (generation == _generation) {
        _linuxCanvasController = null;
        if (mounted) {
          _setReady(false);
          widget.onError?.call();
        }
      }
      if (linuxCanvas != null) unawaited(linuxCanvas.dispose());
    }
  }

  void _onVideoChanged() {
    final controller = _controller;
    if (!mounted || controller == null) return;
    if (controller.value.hasError) {
      _controller = null;
      _setReady(false);
      widget.onError?.call();
      unawaited(controller.dispose());
      return;
    }
    if (_effectiveStartOffset > Duration.zero && controller.value.isCompleted) {
      if (_restartingLoop) {
        // The video_player plugin also seeks to the end when it receives its
        // completion event. If that seek wins a race against our loop seek,
        // remember it and run the intro skip once the current restart settles.
        if (_loopRestartSeekIssued) {
          _loopRestartPending = true;
          if (_ready && _loopFrame != null) {
            _loopFrameFadeTimer?.cancel();
            _loopFrameReleaseTimer?.cancel();
            _setReady(false);
            setState(() {
              _loopFrameFadingOut = false;
            });
          }
        }
      } else if (_recoveringLateCompletion) {
        // Ignore duplicate completion notifications while recovering the
        // plugin's delayed end seek.
      } else if (!_loopHasAdvancedSinceRestart) {
        // video_player can publish its completion state before its own final
        // seek has settled. If the restarted clip has not shown a post-offset
        // frame yet, this is that stale event—not another artwork loop.
        unawaited(_recoverLateCompletion(controller, _generation));
      } else {
        unawaited(_restartArtworkLoop(controller, _generation));
      }
      return;
    }
    final position = controller.value.position;
    final firstRenderablePosition = _effectiveStartOffset > Duration.zero
        ? _effectiveStartOffset + _loopFrameDecodeGuard
        : _effectiveStartOffset;
    if (_effectiveStartOffset > Duration.zero &&
        position > firstRenderablePosition) {
      _loopHasAdvancedSinceRestart = true;
    }
    if (_fastForwardingIntro && position > firstRenderablePosition) {
      // Keep the same threshold as the reveal below. setPlaybackSpeed can
      // notify synchronously; stopping before the decode guard would switch
      // back to fast-forward in that listener and recurse between 1x and 8x.
      _fastForwardingIntro = false;
      _loopFrameCaptureUnavailable = false;
      unawaited(controller.setPlaybackSpeed(1).catchError((_) {}));
    }
    if (_loopFrameCaptureUnavailable &&
        controller.value.isPlaying &&
        position < _effectiveStartOffset &&
        !_fastForwardingIntro) {
      // If this renderer cannot snapshot its external video texture, keep the
      // moving surface visible and compress the hidden intro to avoid flashing
      // the still cover beneath it.
      _fastForwardingIntro = true;
      unawaited(
        controller.setPlaybackSpeed(_introFastForwardSpeed).catchError((_) {}),
      );
    }
    if (!_ready) {
      if (position > firstRenderablePosition) {
        logVisualLoad(
          'video first advancing frame',
          track: widget.identity ?? widget.url.toString(),
          elapsedMs: _startupTimer.elapsedMilliseconds,
        );
        _setReady(true);
        _queueInsetFitAnalysis();
        _scheduleLoopFrameRelease();
        _synchronizePlayback();
      } else if (_effectiveStartOffset > Duration.zero &&
          position < _effectiveStartOffset &&
          controller.value.isPlaying &&
          !_fastForwardingIntro) {
        // Fragmented MP4 artwork can be playable but not seekable. If the
        // native player starts at zero after the seek, advance the muted
        // decoder behind the still cover until it reaches the requested offset.
        _fastForwardingIntro = true;
        logVisualLoad(
          'video intro seek unavailable; fast-forwarding',
          track: widget.identity ?? widget.url.toString(),
        );
        unawaited(
          controller
              .setPlaybackSpeed(_introFastForwardSpeed)
              .catchError((_) {}),
        );
      }
    }
  }

  Future<void> _restartArtworkLoop(
    VideoPlayerController controller,
    int generation,
  ) async {
    if (_restartingLoop) {
      _loopRestartPending = true;
      return;
    }
    final restartToken = ++_loopRestartToken;
    _restartingLoop = true;
    _loopRestartSeekIssued = false;
    _loopRestartPending = false;
    _fastForwardingIntro = false;
    _loopHasAdvancedSinceRestart = false;
    try {
      // The plugin schedules its own pause and end-frame seek on completion.
      // Wait for that end seek before returning to the artwork's intro offset.
      // A bounded wait keeps unusual platform implementations from stalling.
      await controller.pause();
      if (!mounted ||
          generation != _generation ||
          !identical(_controller, controller)) {
        return;
      }
      final heldFrame = await _captureLoopFrame();
      if (!mounted ||
          generation != _generation ||
          !identical(_controller, controller)) {
        heldFrame?.dispose();
        return;
      }
      if (heldFrame != null) {
        _loopFrameFadeTimer?.cancel();
        _loopFrameReleaseTimer?.cancel();
        final previousFrame = _loopFrame;
        _setReady(false);
        setState(() {
          _loopFrame = heldFrame;
          _loopFrameFadingOut = false;
          _loopFrameCaptureUnavailable = false;
        });
        if (previousFrame != null) _disposeAfterFrame(previousFrame);
        logVisualLoad(
          'video loop frame held',
          track: widget.identity ?? widget.url.toString(),
        );
      } else {
        logVisualLoad(
          'video loop frame capture unavailable',
          track: widget.identity ?? widget.url.toString(),
        );
        _loopFrameCaptureUnavailable = true;
      }
      await controller.setPlaybackSpeed(1);
      final endSeekSettled = await _waitForCompletionEndSeek(controller);
      if (!endSeekSettled) {
        logVisualLoad(
          'video loop end seek did not settle before timeout',
          track: widget.identity ?? widget.url.toString(),
        );
      }
      if (!mounted ||
          generation != _generation ||
          !identical(_controller, controller)) {
        return;
      }
      _loopRestartSeekIssued = true;
      await controller.seekTo(_effectiveStartOffset);
      if (mounted &&
          generation == _generation &&
          identical(_controller, controller) &&
          restartToken == _loopRestartToken) {
        logVisualLoad(
          'video artwork loop restarted',
          track: widget.identity ?? widget.url.toString(),
        );
        _synchronizePlayback();
      }
    } catch (_) {
      // The still cover remains available if the decoder cannot seek.
    } finally {
      if (restartToken == _loopRestartToken) {
        final restartAgain =
            _loopRestartPending &&
            mounted &&
            generation == _generation &&
            identical(_controller, controller);
        _restartingLoop = false;
        _loopRestartSeekIssued = false;
        _loopRestartPending = false;
        if (restartAgain) {
          scheduleMicrotask(() {
            if (mounted &&
                generation == _generation &&
                identical(_controller, controller)) {
              unawaited(_recoverLateCompletion(controller, generation));
            }
          });
        }
      }
    }
  }

  Future<void> _recoverLateCompletion(
    VideoPlayerController controller,
    int generation,
  ) async {
    if (_recoveringLateCompletion || _restartingLoop) return;
    _recoveringLateCompletion = true;
    try {
      // Re-seek the same loop's intro without recapturing or briefly exposing
      // a new still frame. The plugin's completion pause was queued first.
      await controller.pause();
      if (!mounted ||
          generation != _generation ||
          !identical(_controller, controller)) {
        return;
      }
      await controller.seekTo(_effectiveStartOffset);
      if (!mounted ||
          generation != _generation ||
          !identical(_controller, controller)) {
        return;
      }
      _fastForwardingIntro = false;
      logVisualLoad(
        'video stale completion recovered without recapturing frame',
        track: widget.identity ?? widget.url.toString(),
      );
      _synchronizePlayback();
    } catch (_) {
      // Keep the held frame or live surface; the still cover is not revealed.
    } finally {
      _recoveringLateCompletion = false;
    }
  }

  void _queueInsetFitAnalysis() {
    final controller = _controller;
    final key = _insetCacheKey;
    if (!_ready || controller == null || key == null || _insetFitAttempted) {
      return;
    }
    if (controller.value.size.width / controller.value.size.height >= 0.9) {
      _insetFitResolved = true;
      return;
    }
    _insetFitAttempted = true;
    final generation = _generation;
    final coverPath = widget.coverPath;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation && key == _insetCacheKey) {
        unawaited(_resolveInsetFit(generation, key, coverPath));
      }
    });
  }

  Future<void> _resolveInsetFit(
    int generation,
    String cacheKey,
    String? coverPath,
  ) async {
    var frame = await _captureInsetProbeFrame();
    if (frame == null) {
      // Some texture renderers need one more presented frame before a
      // screenshot contains video. Do not retry continuously during playback.
      await Future<void>.delayed(const Duration(milliseconds: 90));
      frame = await _captureInsetProbeFrame();
    }
    final cover = frame == null || coverPath == null
        ? null
        : await _decodeCachedCover(coverPath);
    if (!mounted || generation != _generation || cacheKey != _insetCacheKey) {
      return;
    }
    final zoom = frame == null
        ? 1.0
        : detectArtworkInsetZoom(video: frame, cover: cover);
    if (frame != null) {
      _insetZoomCache.remove(cacheKey);
      _insetZoomCache[cacheKey] = zoom;
      while (_insetZoomCache.length > 24) {
        _insetZoomCache.remove(_insetZoomCache.keys.first);
      }
    }
    logVisualLoad(
      'video inset fit ${zoom.toStringAsFixed(2)}x',
      track: widget.identity ?? widget.url.toString(),
    );
    setState(() {
      _insetZoom = zoom;
      _insetFitResolved = true;
    });
  }

  Future<ArtworkInsetFrame?> _captureInsetProbeFrame() async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = _videoFrameBoundaryKey.currentContext
          ?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary ||
          renderObject.debugNeedsPaint ||
          renderObject.size.isEmpty) {
        return null;
      }
      final image = await renderObject.toImage(
        pixelRatio: math.min(
          1,
          _insetProbeMaxSide / renderObject.size.longestSide,
        ),
      );
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return null;
        final center =
            ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
        if (data.getUint8(center + 3) < 240) return null;
        var darkest = 255;
        var lightest = 0;
        for (var y = 1; y <= 5; y++) {
          for (var x = 1; x <= 5; x++) {
            final pixel =
                ((image.height * y ~/ 6) * image.width + image.width * x ~/ 6) *
                4;
            final brightness =
                (data.getUint8(pixel) +
                    data.getUint8(pixel + 1) +
                    data.getUint8(pixel + 2)) ~/
                3;
            darkest = math.min(darkest, brightness);
            lightest = math.max(lightest, brightness);
          }
        }
        if (lightest - darkest < 12) return null;
        return ArtworkInsetFrame(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          image.width,
          image.height,
        );
      } finally {
        image.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Future<ArtworkInsetFrame?> _decodeCachedCover(String path) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      // The visual cache has already downloaded this file. Decode only a
      // thumbnail for the one-time comparison; never start a second fetch.
      final file = File(path);
      if (await file.length() > 4 * 1024 * 1024) return null;
      final bytes = await file.readAsBytes();
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 96);
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return ArtworkInsetFrame(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        image.width,
        image.height,
      );
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  Future<ui.Image?> _captureLoopFrame() async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      final renderObject = _videoFrameBoundaryKey.currentContext
          ?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary ||
          renderObject.debugNeedsPaint ||
          renderObject.size.isEmpty) {
        return null;
      }
      final pixelRatio = math.min(
        1.0,
        _loopFrameMaxSide / renderObject.size.longestSide,
      );
      final image = await renderObject.toImage(pixelRatio: pixelRatio);
      final pixelData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (pixelData == null) {
        image.dispose();
        return null;
      }
      final centerPixel =
          ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
      final centerAlpha = pixelData.getUint8(centerPixel + 3);
      logVisualLoad(
        'video loop frame captured ${image.width}x${image.height} centerAlpha=$centerAlpha',
        track: widget.identity ?? widget.url.toString(),
      );
      if (centerAlpha < 240) {
        image.dispose();
        return null;
      }
      return image;
    } catch (_) {
      return null;
    }
  }

  void _scheduleLoopFrameRelease() {
    final frame = _loopFrame;
    if (frame == null) return;
    _loopFrameFadeTimer?.cancel();
    _loopFrameReleaseTimer?.cancel();
    _loopFrameFadingOut = false;
    _loopFrameFadeTimer = Timer(_loopFrameHoldBeforeFade, () {
      if (!identical(_loopFrame, frame) || !mounted || !_ready) return;
      setState(() => _loopFrameFadingOut = true);
      _loopFrameReleaseTimer = Timer(
        _loopFrameCrossfadeDuration + const Duration(milliseconds: 50),
        () {
          if (!identical(_loopFrame, frame)) return;
          if (!mounted) {
            _loopFrame = null;
            frame.dispose();
            return;
          }
          setState(() => _loopFrame = null);
          _disposeAfterFrame(frame);
        },
      );
    });
  }

  void _clearLoopFrame() {
    _loopFrameFadeTimer?.cancel();
    _loopFrameFadeTimer = null;
    _loopFrameReleaseTimer?.cancel();
    _loopFrameReleaseTimer = null;
    final frame = _loopFrame;
    _loopFrame = null;
    _loopFrameFadingOut = false;
    if (frame != null) _disposeAfterFrame(frame);
  }

  void _disposeAfterFrame(ui.Image frame) {
    WidgetsBinding.instance.addPostFrameCallback((_) => frame.dispose());
  }

  Future<bool> _waitForCompletionEndSeek(
    VideoPlayerController controller,
  ) async {
    bool reachedEnd() =>
        controller.value.isCompleted &&
        controller.value.position >= controller.value.duration;

    if (reachedEnd()) return true;
    final settled = Completer<void>();
    void observe() {
      if (!settled.isCompleted && reachedEnd()) settled.complete();
    }

    controller.addListener(observe);
    try {
      observe();
      await settled.future.timeout(const Duration(milliseconds: 250));
      return true;
    } on TimeoutException {
      return false;
    } finally {
      controller.removeListener(observe);
    }
  }

  void _synchronizePlayback() {
    final canvas = _canvasController;
    if (canvas != null) {
      unawaited(
        canvas.setPlaying(_active && _tickerEnabled && widget.isPlaying),
      );
      return;
    }
    final linuxCanvas = _linuxCanvasController;
    if (linuxCanvas != null) {
      unawaited(
        linuxCanvas.setPlaying(_active && _tickerEnabled && widget.isPlaying),
      );
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (_active && _tickerEnabled && (!_ready || widget.isPlaying)) {
      unawaited(controller.play().catchError((_) {}));
    } else {
      unawaited(controller.pause().catchError((_) {}));
    }
  }

  @override
  void dispose() {
    _generation++;
    _loopFrameFadeTimer?.cancel();
    _loopFrameReleaseTimer?.cancel();
    _loopFrame?.dispose();
    _loopFrame = null;
    _revealController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    final canvas = _canvasController;
    _canvasController = null;
    if (canvas != null) unawaited(canvas.dispose());
    final linuxCanvas = _linuxCanvasController;
    _linuxCanvasController = null;
    if (linuxCanvas != null) unawaited(linuxCanvas.dispose());
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canvas = _canvasController;
    final linuxCanvas = _linuxCanvasController;
    final controller = _controller;
    final size = canvas != null
        ? canvas.size
        : linuxCanvas != null
        ? linuxCanvas.size
        : (controller?.value.size ?? Size.zero);
    final hasSurface =
        canvas != null || linuxCanvas != null || controller != null;
    final zoom = effectivePortraitArtworkZoom(size, _insetZoom);
    final bool useNativeTextureDirectly =
        canvas != null || linuxCanvas != null;

    Widget wrapSurface({
      required Widget child,
      required BoxConstraints constraints,
      required double mediaAspect,
    }) {
      final vpW = constraints.maxWidth;
      final vpH = constraints.maxHeight;
      final shouldFramePortrait =
          widget.portraitFitWidth &&
          vpW.isFinite &&
          vpH.isFinite &&
          vpW > 0 &&
          vpH > vpW * 1.12;
      if (!shouldFramePortrait) {
        return ClipRect(child: SizedBox.expand(child: child));
      }

      final topInset = MediaQuery.paddingOf(context).top;
      final framing = widget.fullscreenTopBleed
          ? computeFullscreenPlayerPortraitFraming(
              viewportWidth: vpW,
              viewportHeight: vpH,
              videoAspect: mediaAspect,
              topInset: topInset,
            )
          : computePortraitVisualFraming(
              viewportWidth: vpW,
              viewportHeight: vpH,
              topInset: topInset,
              videoAspect: mediaAspect,
            );
      if (framing.height <= 0) {
        return ClipRect(child: SizedBox.expand(child: child));
      }

      final bottomEdgeColor =
          widget.ambientBottomColor ?? const Color(0xFF06070A);
      final topEdgeColor = widget.fullscreenTopBleed
          ? bottomEdgeColor
          : (widget.ambientTopColor ?? const Color(0xFF0A0B0F));
      final topFeather = widget.fullscreenTopBleed
          ? (framing.height * 0.10).clamp(36.0, 62.0)
          : (framing.height * 0.13).clamp(24.0, 56.0);
      final bottomFeather = widget.fullscreenTopBleed
          ? (framing.height * 0.21).clamp(72.0, 136.0)
          : (framing.height * 0.22).clamp(40.0, 96.0);

      // Zero-saveLayer edge feathering over native OES video textures: avoids
      // ShaderMask FBO copies while dissolving borders seamlessly into the
      // player's ambient backdrop. When fullscreenTopBleed is enabled, the
      // opaque bottomEdgeColor base ensures the static cover underneath never
      // peeks below a shorter video once revealed.
      return Stack(
        key: const ValueKey('spotify-canvas-portrait-framed'),
        fit: StackFit.expand,
        children: [
          if (widget.fullscreenTopBleed)
            Positioned.fill(child: ColoredBox(color: bottomEdgeColor)),
          Positioned(
            top: framing.topOffset,
            left: 0,
            right: 0,
            height: framing.height,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  child,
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
                              topEdgeColor,
                              topEdgeColor.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (framing.topOffset + framing.height < vpH - 2)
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
                              bottomEdgeColor.withValues(alpha: 0.0),
                              bottomEdgeColor.withValues(alpha: 0.16),
                              bottomEdgeColor.withValues(alpha: 0.62),
                              bottomEdgeColor,
                            ],
                            stops: const [0.0, 0.44, 0.80, 1.0],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final double videoAspect = size.width > 0 && size.height > 0
        ? size.width / size.height
        : 1.0;

    final Widget surfaceChild = !hasSurface || size.isEmpty
        ? const SizedBox.shrink()
        : LayoutBuilder(
            builder: (context, constraints) {
              final rawTexture = SizedBox(
                width: size.width,
                height: size.height,
                child: canvas != null
                    ? InutilCanvasTextureView(controller: canvas)
                    : linuxCanvas != null
                    ? InutilLinuxCanvasTextureView(controller: linuxCanvas)
                    : VideoPlayer(controller!),
              );

              final fitted = FittedBox(
                fit: BoxFit.cover,
                alignment: Alignment.center,
                child: rawTexture,
              );
              final framed = wrapSurface(
                child: fitted,
                constraints: constraints,
                mediaAspect: videoAspect,
              );
              return useNativeTextureDirectly
                  ? framed
                  : RepaintBoundary(
                      key: _videoFrameBoundaryKey,
                      child: framed,
                    );
            },
          );

    final frames = Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _revealController,
          builder: (context, child) {
            final v = _revealController.value;
            final visibleOpacity = (size.width > 0 && size.height > 0)
                ? v
                : 0.0;
            // Keep constant Opacity wrapper so revealing 0 -> 1 never remounts
            // the Texture widget; RenderOpacity(1.0) fast-paths with 0 saveLayer.
            return Opacity(opacity: visibleOpacity, child: child);
          },
          child: surfaceChild,
        ),
        if (_loopFrame case final frame?)
          AnimatedOpacity(
            duration: _loopFrameFadingOut
                ? _loopFrameCrossfadeDuration
                : Duration.zero,
            curve: Curves.easeInOutCubic,
            opacity: _loopFrameFadingOut ? 0 : 1,
            child: LayoutBuilder(
              builder: (context, constraints) => wrapSurface(
                child: RawImage(
                  image: frame,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                ),
                constraints: constraints,
                mediaAspect: videoAspect,
              ),
            ),
          ),
      ],
    );
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: zoom),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        child: frames,
        builder: (context, scale, child) => scale <= 1
            ? child!
            : ClipRect(
                child: Transform.scale(
                  scale: scale,
                  // Preserve the top of an inset square when magnifying it.
                  alignment: const Alignment(0, -0.2),
                  child: child,
                ),
              ),
      ),
    );
  }
}

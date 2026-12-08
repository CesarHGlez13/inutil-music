import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/animation/frame_rate_ticker_provider.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_ui.dart';

/// Clean, animated voice & humming search button designed to match Spotify /
/// Deezer editorial aesthetics without neon rainbow gradients.
///
/// Renders a crisp microphone flanked by living acoustic bars and a subtle
/// breathing ring in the active theme's accent color, using a single
/// lightweight [CustomPainter] inside a [RepaintBoundary].
class AnimatedVoiceSearchButton extends StatefulWidget {
  const AnimatedVoiceSearchButton({
    required this.onPressed,
    this.tooltip = 'Buscar por voz o tarareo',
    this.compact = false,
    this.accentColor,
    super.key,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final bool compact;
  final Color? accentColor;

  @override
  State<AnimatedVoiceSearchButton> createState() =>
      _AnimatedVoiceSearchButtonState();
}

class _AnimatedVoiceSearchButtonState extends State<AnimatedVoiceSearchButton>
    with WidgetsBindingObserver {
  // Keep decorative voice pulse throttled on desktop/Linux so idle laptops
  // do not wake the UI and raster threads 60 times per second.
  late final FrameRateTickerProvider _vsync = FrameRateTickerProvider(
    maxFramesPerSecond: !AppPlatform.isFlutterTest && Platform.isLinux ? 12 : 30,
  );
  late final AnimationController _controller;
  bool _tickerEnabled = true;
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appResumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _controller = AnimationController(
      vsync: _vsync,
      duration: const Duration(milliseconds: 2400),
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    _syncLoop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
    final nextEnabled = TickerMode.valuesOf(context).enabled;
    if (_tickerEnabled != nextEnabled) {
      _tickerEnabled = nextEnabled;
      _syncLoop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextResumed = state == AppLifecycleState.resumed;
    if (_appResumed != nextResumed) {
      _appResumed = nextResumed;
      _syncLoop();
    }
  }

  void _syncLoop() {
    if (AppPlatform.isFlutterTest) return;
    final shouldRun = _tickerEnabled && _appResumed;
    _vsync.enabled = shouldRun;
    if (shouldRun) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _vsync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final accent = widget.accentColor ?? visual.primaryAccent;
    final surface = isDark
        ? visual.chipDark
        : theme.colorScheme.surfaceContainerHighest;
    final fg = isDark ? Colors.white : theme.colorScheme.onSurface;
    final width = widget.compact ? 38.0 : 42.0;
    final height = widget.compact ? 36.0 : 38.0;

    return Tooltip(
      message: widget.tooltip,
      child: RepaintBoundary(
        child: SizedBox(
          width: width,
          height: height,
          child: Material(
            color: Colors.transparent,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: widget.onPressed,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _VoiceWaveButtonPainter(
                      progress: _controller.value,
                      surface: surface,
                      accent: accent,
                      foreground: fg,
                      isDark: isDark,
                    ),
                    child: Center(
                      child: Icon(
                        Icons.mic_none_rounded,
                        size: widget.compact ? 17 : 18,
                        color: fg,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VoiceWaveButtonPainter extends CustomPainter {
  const _VoiceWaveButtonPainter({
    required this.progress,
    required this.surface,
    required this.accent,
    required this.foreground,
    required this.isDark,
  });

  final double progress;
  final Color surface;
  final Color accent;
  final Color foreground;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final center = rect.center;
    final t = progress * 2 * math.pi;
    final pulse = 0.5 + 0.5 * math.sin(t);

    // 1. Clean elevated pill surface matching the active theme
    final bodyRRect = RRect.fromRectAndRadius(
      rect.deflate(1.5),
      Radius.circular(size.height / 2),
    );
    canvas.drawRRect(bodyRRect, Paint()..color = surface);

    // 2. Subtle breathing accent ring (restrained, single-hue editorial)
    final ringStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = accent.withValues(alpha: (0.28 + 0.34 * pulse).clamp(0.0, 1.0));
    canvas.drawRRect(bodyRRect, ringStroke);

    // 3. Soft expanding outer halo (subtle sonar so the user immediately notices it)
    final haloExpand = 0.5 + 1.6 * pulse;
    final haloRRect = RRect.fromRectAndRadius(
      rect.deflate(1.5 - haloExpand),
      Radius.circular((size.height / 2) + haloExpand),
    );
    canvas.drawRRect(
      haloRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = accent.withValues(alpha: ((1.0 - pulse) * 0.28).clamp(0.0, 0.3)),
    );

    // 4. Flanking miniature acoustic bars that breathe smoothly around the mic
    final barPaint = Paint()
      ..color = Color.lerp(foreground, accent, 0.65)!
          .withValues(alpha: isDark ? 0.90 : 0.85)
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;

    for (final side in const [-1.0, 1.0]) {
      final h1 = 4.5 + 3.5 * (0.5 + 0.5 * math.sin(t * 2.0 + (side > 0 ? 1.4 : 0.0)));
      final x1 = center.dx + side * 11.2;
      canvas.drawLine(
        Offset(x1, center.dy - h1 / 2),
        Offset(x1, center.dy + h1 / 2),
        barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VoiceWaveButtonPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      surface != oldDelegate.surface ||
      accent != oldDelegate.accent ||
      foreground != oldDelegate.foreground ||
      isDark != oldDelegate.isDark;
}

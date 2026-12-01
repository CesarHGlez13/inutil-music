import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../../core/animation/frame_rate_ticker_provider.dart';
import '../../../../core/theme/app_ui.dart';

/// Canvas generativo en GPU que renderiza una atmósfera de luz difusa
/// editorial derivada de la portada y del tema activo.
class GenerativeMeshCanvas extends StatefulWidget {
  const GenerativeMeshCanvas({
    super.key,
    this.primaryColor,
    this.secondaryColor,
    this.isPlaying = true,
  });

  final Color? primaryColor;
  final Color? secondaryColor;
  final bool isPlaying;

  @override
  State<GenerativeMeshCanvas> createState() => _GenerativeMeshCanvasState();
}

class _GenerativeMeshCanvasState extends State<GenerativeMeshCanvas> {
  // Throttle this decorative full-screen mesh to ~60 fps so high-refresh
  // (120/144 Hz) displays do not rebuild 5 shader gradients every vsync.
  final _vsync = FrameRateTickerProvider();
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: _vsync,
      duration: const Duration(seconds: 16),
    );

    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
  }

  @override
  void didUpdateWidget(covariant GenerativeMeshCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _controller.repeat();
      } else {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _vsync.dispose();
    super.dispose();
  }

  /// Mantiene los tonos derivados de la portada sobrios y legibles sobre el
  /// fondo del tema activo, sin inyectar colores neón artificiales.
  Color _resolveColor(Color? color, Color fallback) {
    if (color == null) return fallback;
    final luminance = color.computeLuminance();
    if (luminance < 0.06) {
      return Color.alphaBlend(fallback.withValues(alpha: 0.45), color);
    }
    if (luminance > 0.82) {
      return Color.alphaBlend(color.withValues(alpha: 0.48), fallback);
    }
    return color;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final bgColor = isDark ? visual.scaffoldDark : theme.colorScheme.surface;
    final primaryFallback = isDark
        ? Color.lerp(visual.surfaceElevatedDark, theme.colorScheme.primary, 0.16)!
        : Color.lerp(theme.colorScheme.surfaceContainerHighest, theme.colorScheme.primary, 0.14)!;
    final secondaryFallback = isDark
        ? visual.surfaceElevatedDark
        : theme.colorScheme.surfaceContainerHigh;

    final c1 = _resolveColor(widget.primaryColor, primaryFallback);
    final c2 = _resolveColor(widget.secondaryColor, secondaryFallback);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _GenerativeMeshPainter(
              progress: _controller.value,
              color1: c1,
              color2: c2,
              backgroundColor: bgColor,
            ),
            size: Size.infinite,
          );
        },
      ),
    );
  }
}

class _GenerativeMeshPainter extends CustomPainter {
  _GenerativeMeshPainter({
    required this.progress,
    required this.color1,
    required this.color2,
    required this.backgroundColor,
  });

  final double progress;
  final Color color1;
  final Color color2;
  final Color backgroundColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = backgroundColor,
    );

    final angle = progress * 2 * math.pi;

    // 4 nodos suaves con desplazamiento lento estilo atmósfera editorial
    final node1 = Offset(
      w * 0.25 + math.sin(angle) * (w * 0.16),
      h * 0.26 + math.cos(angle * 0.8) * (h * 0.12),
    );
    final node2 = Offset(
      w * 0.78 + math.cos(angle * 0.9) * (w * 0.14),
      h * 0.36 + math.sin(angle * 1.1) * (h * 0.12),
    );
    final node3 = Offset(
      w * 0.32 + math.sin(angle * 1.2) * (w * 0.14),
      h * 0.72 + math.cos(angle) * (h * 0.14),
    );
    final node4 = Offset(
      w * 0.72 + math.cos(angle * 0.7) * (w * 0.16),
      h * 0.76 + math.sin(angle * 0.85) * (h * 0.12),
    );

    final paint1 = Paint()
      ..shader = RadialGradient(
        colors: [
          color1.withValues(alpha: 0.28),
          color1.withValues(alpha: 0.10),
          Colors.transparent,
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(Rect.fromCircle(center: node1, radius: w * 0.68));

    final paint2 = Paint()
      ..shader = RadialGradient(
        colors: [
          color2.withValues(alpha: 0.24),
          color2.withValues(alpha: 0.08),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromCircle(center: node2, radius: w * 0.64));

    final paint3 = Paint()
      ..shader = RadialGradient(
        colors: [
          color2.withValues(alpha: 0.18),
          Colors.transparent,
        ],
        stops: const [0.0, 1.0],
      ).createShader(Rect.fromCircle(center: node3, radius: w * 0.60));

    final paint4 = Paint()
      ..shader = RadialGradient(
        colors: [
          color1.withValues(alpha: 0.20),
          Colors.transparent,
        ],
        stops: const [0.0, 1.0],
      ).createShader(Rect.fromCircle(center: node4, radius: w * 0.62));

    canvas.drawCircle(node1, w * 0.68, paint1);
    canvas.drawCircle(node2, w * 0.64, paint2);
    canvas.drawCircle(node3, w * 0.60, paint3);
    canvas.drawCircle(node4, w * 0.62, paint4);

    // Viñeta periférica limpia para máxima legibilidad de controles y letras
    final vignettePaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.transparent,
          backgroundColor.withValues(alpha: 0.50),
          backgroundColor.withValues(alpha: 0.90),
        ],
        stops: const [0.50, 0.84, 1.0],
      ).createShader(Offset.zero & size);

    canvas.drawRect(Offset.zero & size, vignettePaint);
  }

  @override
  bool shouldRepaint(covariant _GenerativeMeshPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color1 != color1 ||
        oldDelegate.color2 != color2 ||
        oldDelegate.backgroundColor != backgroundColor;
  }
}

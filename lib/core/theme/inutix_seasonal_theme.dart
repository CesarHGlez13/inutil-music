import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../animation/frame_rate_ticker_provider.dart';
import '../platform/app_platform.dart';

/// User-configurable seasonal atmospheric mode persisted in Settings.
enum SeasonalEffectMode {
  /// Automatically activates matching holiday atmospherics by calendar date.
  auto('auto'),

  /// Completely disables seasonal overlays everywhere.
  off('off'),

  /// Manual preview / always-on Christmas & Winter snowfall.
  christmas('christmas'),

  /// Manual preview / always-on New Year champagne stardust.
  newYear('new_year'),

  /// Manual preview / always-on Halloween & Día de Muertos cempasúchil petals.
  halloweenDiaMuertos('halloween_dia_muertos'),

  /// Manual preview / always-on Valentine rose-gold bokeh.
  valentine('valentine');

  const SeasonalEffectMode(this.code);
  final String code;

  static SeasonalEffectMode fromCode(String? code) => switch (code) {
    'off' => SeasonalEffectMode.off,
    'christmas' => SeasonalEffectMode.christmas,
    'new_year' => SeasonalEffectMode.newYear,
    'halloween_dia_muertos' => SeasonalEffectMode.halloweenDiaMuertos,
    'valentine' => SeasonalEffectMode.valentine,
    _ => SeasonalEffectMode.auto,
  };
}

/// Resolved seasonal event currently active on screen.
enum ActiveSeasonalTheme {
  none,
  christmas,
  newYear,
  halloweenDiaMuertos,
  valentine,
}

/// Resolves which seasonal atmospheric theme should be active for [mode] and
/// calendar date [now].
ActiveSeasonalTheme resolveActiveSeasonalTheme(
  SeasonalEffectMode mode, {
  DateTime? now,
}) {
  switch (mode) {
    case SeasonalEffectMode.off:
      return ActiveSeasonalTheme.none;
    case SeasonalEffectMode.christmas:
      return ActiveSeasonalTheme.christmas;
    case SeasonalEffectMode.newYear:
      return ActiveSeasonalTheme.newYear;
    case SeasonalEffectMode.halloweenDiaMuertos:
      return ActiveSeasonalTheme.halloweenDiaMuertos;
    case SeasonalEffectMode.valentine:
      return ActiveSeasonalTheme.valentine;
    case SeasonalEffectMode.auto:
      final date = now ?? DateTime.now();
      final m = date.month;
      final d = date.day;
      // New Year Eve & New Year (Dec 31 – Jan 2)
      if ((m == 12 && d >= 31) || (m == 1 && d <= 2)) {
        return ActiveSeasonalTheme.newYear;
      }
      // Christmas & Winter Season (Dec 1 – Jan 6)
      if (m == 12 || (m == 1 && d <= 6)) {
        return ActiveSeasonalTheme.christmas;
      }
      // Halloween & Día de Muertos (Oct 24 – Nov 3)
      if ((m == 10 && d >= 24) || (m == 11 && d <= 3)) {
        return ActiveSeasonalTheme.halloweenDiaMuertos;
      }
      // Valentine's (Feb 12 – Feb 15)
      if (m == 2 && d >= 12 && d <= 15) {
        return ActiveSeasonalTheme.valentine;
      }
      return ActiveSeasonalTheme.none;
  }
}

/// Surface placement preset governing particle density, scale, and fade zones.
enum SeasonalSurfaceVariant {
  /// Top ~215px ambient glow strip behind Home header & greeting.
  homeHeader,

  /// Full-screen serene background behind Login / Register card.
  authScreen,

  /// Ultra-subtle top-third atmosphere on Fullscreen Player (HD Cover only).
  playerTop,
}

/// Lightweight, 60fps continuous-phase vector seasonal overlay.
///
/// Uses an unbounded [Ticker] phase clock (zero loop reset seams), zero
/// `saveLayer` / `ShaderMask` FBO allocations, and automatically pauses when
/// offscreen, when system animations are disabled, or in Flutter widget tests.
class InutixSeasonalOverlay extends StatefulWidget {
  const InutixSeasonalOverlay({
    super.key,
    required this.theme,
    required this.variant,
    this.enabled = true,
  });

  final ActiveSeasonalTheme theme;
  final SeasonalSurfaceVariant variant;
  final bool enabled;

  @override
  State<InutixSeasonalOverlay> createState() => _InutixSeasonalOverlayState();
}

class _InutixSeasonalOverlayState extends State<InutixSeasonalOverlay> {
  final _vsync = FrameRateTickerProvider();
  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  double _elapsedSeconds = 2.4;

  bool get _shouldAnimate =>
      widget.enabled &&
      widget.theme != ActiveSeasonalTheme.none &&
      !AppPlatform.isFlutterTest;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppPlatform.isFlutterTest) {
      _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant InutixSeasonalOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.theme != widget.theme) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    final disableAnimations =
        mounted && MediaQuery.disableAnimationsOf(context);
    final tickerEnabled = mounted && TickerMode.valuesOf(context).enabled;
    final run = _shouldAnimate && !disableAnimations && tickerEnabled;
    if (run) {
      _ticker ??= _vsync.createTicker(_onTick);
      if (!_ticker!.isActive) {
        _lastTick = Duration.zero;
        _ticker!.start();
      }
    } else {
      _ticker?.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dt = (elapsed - _lastTick).inMicroseconds / 1000000.0;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.25) return;
    setState(() {
      _elapsedSeconds += dt;
    });
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _vsync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.theme == ActiveSeasonalTheme.none) {
      return const SizedBox.shrink();
    }
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) return const SizedBox.shrink();

    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SeasonalOverlayPainter(
            theme: widget.theme,
            variant: widget.variant,
            elapsedSeconds: _elapsedSeconds,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _SeasonalOverlayPainter extends CustomPainter {
  const _SeasonalOverlayPainter({
    required this.theme,
    required this.variant,
    required this.elapsedSeconds,
  });

  final ActiveSeasonalTheme theme;
  final SeasonalSurfaceVariant variant;
  final double elapsedSeconds;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final (int count, double opacityScale, bool topFrostRim) = switch (variant) {
      SeasonalSurfaceVariant.homeHeader => (26, 0.86, true),
      SeasonalSurfaceVariant.authScreen => (36, 0.92, true),
      SeasonalSurfaceVariant.playerTop => (16, 0.62, false),
    };
    paintSeasonalParticles(
      canvas: canvas,
      size: size,
      theme: theme,
      elapsedSeconds: elapsedSeconds,
      particleCount: count,
      opacityScale: opacityScale,
      drawTopFrostRim: topFrostRim,
      compactStrip: false,
    );
  }

  @override
  bool shouldRepaint(covariant _SeasonalOverlayPainter oldDelegate) =>
      oldDelegate.elapsedSeconds != elapsedSeconds ||
      oldDelegate.theme != theme ||
      oldDelegate.variant != variant;
}

/// Shared, zero-allocation-friendly continuous seasonal vector renderer used by
/// both [InutixSeasonalOverlay] (Home header, Auth screen, Player HD header)
/// and the Mini-Player background (`MiniPlayerEffectStyle.snowfall` + subtle
/// auto-seasonal shimmer).
void paintSeasonalParticles({
  required Canvas canvas,
  required Size size,
  required ActiveSeasonalTheme theme,
  required double elapsedSeconds,
  required int particleCount,
  double opacityScale = 1.0,
  bool drawTopFrostRim = true,
  bool compactStrip = false,
}) {
  if (theme == ActiveSeasonalTheme.none || size.isEmpty) return;

  switch (theme) {
    case ActiveSeasonalTheme.christmas:
      _paintChristmasSnow(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        drawTopFrostRim: drawTopFrostRim,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.newYear:
      _paintNewYearStardust(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.halloweenDiaMuertos:
      _paintDiaMuertosPetals(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.valentine:
      _paintValentineBokeh(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.none:
      break;
  }
}

void _paintChristmasSnow(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool drawTopFrostRim,
  required bool compactStrip,
}) {
  if (drawTopFrostRim) {
    final rimHeight = compactStrip ? size.height * 0.34 : 42.0;
    final rimRect = Rect.fromLTWH(0, 0, size.width, rimHeight);
    final rimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFFDDF4FF).withValues(alpha: 0.14 * opacityScale),
          const Color(0xFFAAD8FF).withValues(alpha: 0.04 * opacityScale),
          Colors.transparent,
        ],
      ).createShader(rimRect);
    canvas.drawRect(rimRect, rimPaint);
  }

  final fillPaint = Paint()..style = PaintingStyle.fill;
  final crystalPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0; // 0.0 back, 0.5 mid, 1.0 foreground
    final seedX = _hash(i * 37 + 11);
    final seedY = _hash(i * 53 + 29);
    final seedPhase = _hash(i * 71 + 7) * math.pi * 2.0;

    final speed = (compactStrip ? 0.16 : 0.065) * (0.55 + depth * 0.85);
    final yNorm = (seedY + t * speed) % 1.0;
    final swayAmp = (compactStrip ? 10.0 : 18.0) * (0.5 + depth * 0.6);
    final swayFreq = 0.45 + depth * 0.4;
    final x =
        ((seedX * size.width) +
            math.sin(t * swayFreq + seedPhase) * swayAmp +
            size.width) %
        size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.14).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / (compactStrip ? 0.22 : 0.30)).clamp(
      0.0,
      1.0,
    );
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final twinkle = 0.72 + 0.28 * math.sin(t * 1.4 + seedPhase * 1.7);
    final baseAlpha = (0.24 + depth * 0.44) * edgeFade * twinkle * opacityScale;
    final radius = (compactStrip ? 1.25 : 1.5) + depth * (compactStrip ? 1.85 : 2.6);

    // Soft outer halo (zero GPU blur cost)
    fillPaint.color = const Color(0xFFE6F6FF).withValues(alpha: baseAlpha * 0.30);
    canvas.drawCircle(Offset(x, y), radius * 2.1, fillPaint);

    // Foreground crystalline 6-spoke snowflake on larger flakes
    if (depth >= 0.9 && i % 2 == 0) {
      final rot = t * 0.35 + seedPhase;
      crystalPaint
        ..color = Colors.white.withValues(alpha: (baseAlpha * 0.92).clamp(0.0, 1.0))
        ..strokeWidth = compactStrip ? 0.75 : 0.95;
      final arm = radius * 1.35;
      for (var k = 0; k < 3; k++) {
        final angle = rot + k * (math.pi / 3.0);
        final dx = math.cos(angle) * arm;
        final dy = math.sin(angle) * arm;
        canvas.drawLine(Offset(x - dx, y - dy), Offset(x + dx, y + dy), crystalPaint);
      }
    } else {
      fillPaint.color = Colors.white.withValues(alpha: baseAlpha.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(x, y), radius, fillPaint);
    }
  }
}

void _paintNewYearStardust(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final fillPaint = Paint()..style = PaintingStyle.fill;
  final glintPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  const palette = <Color>[
    Color(0xFFFFE599), // Champagne gold
    Color(0xFFFFD166), // Warm gold
    Color(0xFFFFF6D6), // Soft ivory
    Color(0xFFE8C5FF), // Subtle festive lilac highlight
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 41 + 3);
    final seedY = _hash(i * 67 + 19);
    final seedPhase = _hash(i * 89 + 5) * math.pi * 2.0;

    final speed = (compactStrip ? 0.14 : 0.055) * (0.6 + depth * 0.8);
    // Rising champagne stardust
    final yNorm = 1.0 - ((seedY + t * speed) % 1.0);
    final sway = math.sin(t * (0.55 + depth * 0.35) + seedPhase) * 12.0;
    final x = ((seedX * size.width) + sway + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.18).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / 0.22).clamp(0.0, 1.0);
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final twinkle = 0.45 + 0.55 * (0.5 + 0.5 * math.sin(t * 2.6 + seedPhase));
    final alpha = (0.28 + depth * 0.46) * edgeFade * twinkle * opacityScale;
    final color = palette[i % palette.length];
    final r = (compactStrip ? 1.1 : 1.4) + depth * 2.0;

    fillPaint.color = color.withValues(alpha: alpha * 0.28);
    canvas.drawCircle(Offset(x, y), r * 2.4, fillPaint);

    if (depth >= 0.9 && i % 2 == 0) {
      final arm = r * 2.2 * twinkle;
      glintPaint
        ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0))
        ..strokeWidth = 0.9;
      canvas.drawLine(Offset(x - arm, y), Offset(x + arm, y), glintPaint);
      canvas.drawLine(Offset(x, y - arm), Offset(x, y + arm), glintPaint);
    } else {
      fillPaint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(x, y), r, fillPaint);
    }
  }
}

void _paintDiaMuertosPetals(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final paint = Paint()..style = PaintingStyle.fill;
  const petalColors = <Color>[
    Color(0xFFFF9F1C), // Cempasúchil gold
    Color(0xFFFFB703), // Bright marigold
    Color(0xFFFB5607), // Deep orange
    Color(0xFFA855F7), // Mystical violet glow
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 47 + 13);
    final seedY = _hash(i * 59 + 31);
    final seedPhase = _hash(i * 79 + 17) * math.pi * 2.0;
    final isCandleMote = i % 4 == 3;

    final speed = (compactStrip ? 0.13 : 0.052) * (0.55 + depth * 0.75);
    final yNorm = isCandleMote
        ? 1.0 - ((seedY + t * speed * 0.85) % 1.0)
        : (seedY + t * speed) % 1.0;
    final drift = math.sin(t * (0.65 + depth * 0.3) + seedPhase) *
        (compactStrip ? 14.0 : 24.0);
    final x = ((seedX * size.width) + drift + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.14).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / (compactStrip ? 0.22 : 0.28)).clamp(
      0.0,
      1.0,
    );
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final color = petalColors[i % petalColors.length];
    final alpha = (0.28 + depth * 0.42) * edgeFade * opacityScale;

    if (isCandleMote) {
      final glowR = (compactStrip ? 2.2 : 3.2) + depth * 2.6;
      final flicker = 0.65 + 0.35 * math.sin(t * 2.8 + seedPhase);
      paint.color = color.withValues(alpha: alpha * 0.26 * flicker);
      canvas.drawCircle(Offset(x, y), glowR * 2.2, paint);
      paint.color = color.withValues(alpha: alpha * 0.82 * flicker);
      canvas.drawCircle(Offset(x, y), glowR * 0.75, paint);
    } else {
      // Gently tumbling organic cempasúchil petal oval
      final rx = (compactStrip ? 2.6 : 3.6) + depth * 2.6;
      final ry = rx * (0.48 + 0.22 * math.sin(t * 1.6 + seedPhase));
      final angle = t * (0.7 + depth * 0.5) + seedPhase;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle);
      paint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2), paint);
      canvas.restore();
    }
  }
}

void _paintValentineBokeh(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final paint = Paint()..style = PaintingStyle.fill;
  const palette = <Color>[
    Color(0xFFFF6B9D), // Rose quartz
    Color(0xFFFF9EBB), // Soft blush
    Color(0xFFF43F5E), // Ruby bloom
    Color(0xFFFFD6E0), // Rose gold pearl
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 43 + 9);
    final seedY = _hash(i * 61 + 23);
    final seedPhase = _hash(i * 83 + 11) * math.pi * 2.0;

    final speed = (compactStrip ? 0.11 : 0.042) * (0.55 + depth * 0.7);
    final yNorm = 1.0 - ((seedY + t * speed) % 1.0);
    final sway = math.sin(t * 0.45 + seedPhase) * 14.0;
    final x = ((seedX * size.width) + sway + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.18).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / 0.24).clamp(0.0, 1.0);
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final pulse = 0.72 + 0.28 * math.sin(t * 1.2 + seedPhase);
    final alpha = (0.20 + depth * 0.30) * edgeFade * pulse * opacityScale;
    final color = palette[i % palette.length];
    final r = (compactStrip ? 2.4 : 3.8) + depth * (compactStrip ? 2.8 : 5.2);

    paint.color = color.withValues(alpha: alpha * 0.32);
    canvas.drawCircle(Offset(x, y), r * 2.1, paint);
    paint.color = color.withValues(alpha: alpha * 0.85);
    canvas.drawCircle(Offset(x, y), r * 0.82, paint);
  }
}

double _hash(int n) {
  final x = math.sin(n * 12.9898 + 78.233) * 43758.5453;
  return x - x.floorToDouble();
}

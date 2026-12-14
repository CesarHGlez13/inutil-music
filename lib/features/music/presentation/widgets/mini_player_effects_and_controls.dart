part of 'mini_player.dart';

class _MiniEqualizerBackground extends StatefulWidget {
  const _MiniEqualizerBackground({
    required this.isPlaying,
    required this.accentColor,
    required this.isDark,
    this.effectStyle = MiniPlayerEffectStyle.spectrum,
    this.seasonalTheme = ActiveSeasonalTheme.none,
    this.seasonalCountryCode,
  });

  final bool isPlaying;
  final Color accentColor;
  final bool isDark;
  final MiniPlayerEffectStyle effectStyle;
  final ActiveSeasonalTheme seasonalTheme;
  final String? seasonalCountryCode;

  @override
  State<_MiniEqualizerBackground> createState() =>
      _MiniEqualizerBackgroundState();
}

class _MiniEqualizerBackgroundState extends State<_MiniEqualizerBackground>
    with TickerProviderStateMixin {
  // Continuous unbounded phase clock throttled to ~60 fps so high-refresh
  // displays do not rebuild gradient shaders every vsync, and animations NEVER
  // wrap from 1.0 -> 0.0 or snap/reset mid-loop.
  final _vsync = FrameRateTickerProvider();
  final ValueNotifier<double> _elapsedSeconds = ValueNotifier<double>(0.0);
  late final Ticker _phaseTicker;
  Duration? _lastTickElapsed;
  late final AnimationController _energyController;

  AnimationBehavior get _behavior => AppPlatform.isFlutterTest
      ? AnimationBehavior.normal
      : AnimationBehavior.preserve;

  bool get _hasContinuousAmbient =>
      widget.effectStyle == MiniPlayerEffectStyle.snowfall ||
      (widget.effectStyle != MiniPlayerEffectStyle.minimal &&
          widget.seasonalTheme != ActiveSeasonalTheme.none);

  @override
  void initState() {
    super.initState();
    _phaseTicker = _vsync.createTicker(_onPhaseTick);
    _energyController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: widget.isPlaying ? 1.0 : 0.0,
      animationBehavior: _behavior,
    );
    if ((widget.isPlaying || _hasContinuousAmbient) &&
        !AppPlatform.isFlutterTest) {
      _startTicker();
    }
  }

  void _startTicker() {
    if (_phaseTicker.isActive) return;
    _lastTickElapsed = null;
    _phaseTicker.start();
  }

  void _stopTicker() {
    if (!_phaseTicker.isActive) return;
    _phaseTicker.stop();
    _lastTickElapsed = null;
  }

  void _onPhaseTick(Duration elapsed) {
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    if (prev == null) return;
    final dt = ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.0, 0.05);
    if (dt <= 0) return;
    // Advance smoothly without wrapping (periodic seam = impossible).
    _elapsedSeconds.value += dt;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
  }

  @override
  void didUpdateWidget(covariant _MiniEqualizerBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        if (!AppPlatform.isFlutterTest) {
          _startTicker();
        }
        _energyController.forward();
      } else {
        _energyController.reverse().whenComplete(() {
          if (mounted && !widget.isPlaying && !_hasContinuousAmbient) {
            _stopTicker();
          }
        });
      }
    } else if (_hasContinuousAmbient && !AppPlatform.isFlutterTest) {
      _startTicker();
    } else if (!widget.isPlaying && !_hasContinuousAmbient) {
      _stopTicker();
    }
  }

  @override
  void dispose() {
    _phaseTicker.dispose();
    _elapsedSeconds.dispose();
    _energyController.dispose();
    _vsync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.effectStyle == MiniPlayerEffectStyle.minimal) {
      return const SizedBox.shrink();
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([_elapsedSeconds, _energyController]),
        builder: (context, _) => CustomPaint(
          painter: _MiniEqualizerPainter(
            elapsedSeconds: _elapsedSeconds.value,
            energy: Curves.easeOutCubic.transform(_energyController.value),
            accentColor: widget.accentColor,
            isDark: widget.isDark,
            effectStyle: widget.effectStyle,
            seasonalTheme: widget.seasonalTheme,
            seasonalCountryCode: widget.seasonalCountryCode,
          ),
        ),
      ),
    );
  }
}

double appShapeStyleRadius(BuildContext context) {
  final style =
      Theme.of(context).extension<AppShapeTheme>()?.style ??
      AppShapeStyle.editorial;
  return switch (style) {
    AppShapeStyle.editorial => 10.0,
    AppShapeStyle.organic => 18.0,
    AppShapeStyle.studio => 6.0,
  };
}

class _MiniEqualizerPainter extends CustomPainter {
  _MiniEqualizerPainter({
    required this.elapsedSeconds,
    required this.energy,
    required this.accentColor,
    required this.isDark,
    required this.effectStyle,
    this.seasonalTheme = ActiveSeasonalTheme.none,
    this.seasonalCountryCode,
  });

  final double elapsedSeconds;
  final double energy;
  final Color accentColor;
  final bool isDark;
  final MiniPlayerEffectStyle effectStyle;
  final ActiveSeasonalTheme seasonalTheme;
  final String? seasonalCountryCode;

  static const int _barCount = 26;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    if (effectStyle == MiniPlayerEffectStyle.snowfall) {
      paintSeasonalParticles(
        canvas: canvas,
        size: size,
        theme: ActiveSeasonalTheme.christmas,
        elapsedSeconds: elapsedSeconds,
        particleCount: 22,
        opacityScale: (0.76 + 0.24 * energy) * (isDark ? 1.0 : 0.72),
        drawTopFrostRim: true,
        compactStrip: true,
      );
      return;
    }

    _paintBaseEffect(canvas, size);

    if (seasonalTheme != ActiveSeasonalTheme.none) {
      paintSeasonalParticles(
        canvas: canvas,
        size: size,
        theme: seasonalTheme,
        elapsedSeconds: elapsedSeconds,
        particleCount: 12,
        countryCode: seasonalCountryCode,
        opacityScale: (0.48 + 0.14 * energy) * (isDark ? 1.0 : 0.70),
        drawTopFrostRim: seasonalTheme == ActiveSeasonalTheme.christmas,
        compactStrip: true,
      );
    }
  }

  void _paintBaseEffect(Canvas canvas, Size size) {
    // Continuous unbounded radian clock (never resets, zero loop seam).
    final t = elapsedSeconds * 2.25;
    final softLight = Color.alphaBlend(
      Colors.white.withValues(alpha: isDark ? 0.45 : 0.25),
      accentColor,
    );

    if (effectStyle == MiniPlayerEffectStyle.aurora) {
      final orb1X = size.width * (0.30 + 0.20 * math.sin(t * 0.42));
      final orb1Y = size.height * (0.52 + 0.16 * math.cos(t * 0.31));
      final orb2X = size.width * (0.74 + 0.16 * math.cos(t * 0.35));
      final orb2Y = size.height * (0.38 + 0.18 * math.sin(t * 0.27));
      final orbRadius = size.width * 0.48;
      final alpha1 = ((isDark ? 0.25 : 0.15) * (0.55 + 0.45 * energy)).clamp(
        0.0,
        0.36,
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              softLight.withValues(alpha: alpha1),
              softLight.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(orb1X, orb1Y),
              radius: orbRadius,
            ),
          ),
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              accentColor.withValues(alpha: alpha1 * 0.78),
              accentColor.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(orb2X, orb2Y),
              radius: orbRadius * 0.88,
            ),
          ),
      );
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.pulseOrbs) {
      _paintVinylPulse(canvas, size, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.neonWave) {
      _paintAcousticWaves(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.liquidSilk) {
      _paintLiquidSilk(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.prismGlow) {
      _paintPrismGlow(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.starlight) {
      _paintStarlight(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.heartbeat) {
      _paintStudioTrace(canvas, size, t, softLight);
      return;
    }

    // Default: MiniPlayerEffectStyle.spectrum — ultra-light single-shader bars
    const barWidth = 2.6;
    const horizontalInset = 14.0;
    final usableWidth = math.max(1.0, size.width - horizontalInset * 2);
    final totalSpacing = usableWidth - (_barCount * barWidth);
    final gap = (totalSpacing / (_barCount - 1)).clamp(2.0, 18.0);

    // One shared vertical shader for all 26 bars (zero per-bar shader allocation)
    final barPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          softLight.withValues(
            alpha: (isDark ? 0.34 : 0.24) * (0.30 + 0.70 * energy),
          ),
          softLight.withValues(alpha: 0.04),
        ],
      ).createShader(Offset.zero & size);

    for (var i = 0; i < _barCount; i++) {
      final frac = i / (_barCount - 1);
      final x = horizontalInset + i * (barWidth + gap);
      final wave1 = 0.5 + 0.5 * math.sin(t * 2.15 + i * 0.44);
      final wave2 = 0.5 + 0.5 * math.cos(t * 1.47 - i * 0.31);
      final envelope = 0.28 + 0.72 * math.sin(frac * math.pi);
      final activeHeight = (0.12 + (0.42 * wave1 + 0.28 * wave2) * envelope)
          .clamp(0.08, 0.68);
      final restingHeight = 0.05 + 0.025 * math.sin(frac * math.pi * 2.0);
      final normalizedHeight = lerpDouble(restingHeight, activeHeight, energy)!;
      final barHeight = size.height * normalizedHeight;
      final y = size.height - barHeight - 3.5;

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barWidth, barHeight),
          const Radius.circular(barWidth / 2),
        ),
        barPaint,
      );
    }
  }

  void _paintAcousticWaves(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    const steps = 28;
    for (var layer = 0; layer < 2; layer++) {
      final path = Path();
      final fillPath = Path()..moveTo(0, size.height);
      final speed = layer == 0 ? 1.55 : -2.05;
      final freq = layer == 0 ? 2.6 : 3.8;
      final baseAmp = (layer == 0 ? 0.22 : 0.15) * (0.22 + 0.78 * energy);
      for (var s = 0; s <= steps; s++) {
        final frac = s / steps;
        final x = frac * size.width;
        final env = math.sin(frac * math.pi);
        final yOffset =
            math.sin(t * speed + frac * math.pi * freq + layer * 1.2) *
            baseAmp *
            env;
        final y = size.height * (0.68 + yOffset);
        if (s == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        fillPath.lineTo(x, y);
      }
      fillPath
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              softLight.withValues(
                alpha: (layer == 0 ? 0.16 : 0.12) * (0.3 + 0.7 * energy),
              ),
              Colors.transparent,
            ],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 1 ? 1.3 : 1.0
          ..color = softLight.withValues(
            alpha: (layer == 1 ? 0.38 : 0.24) * (0.3 + 0.7 * energy),
          ),
      );
    }
  }

  void _paintVinylPulse(
    Canvas canvas,
    Size size,
    Color softLight,
  ) {
    final artCenter = Offset(34.0, size.height / 2);
    for (var ring = 0; ring < 3; ring++) {
      final phase = (elapsedSeconds * 0.34 + ring / 3.0) % 1.0;
      final radius = 20.0 + Curves.easeOut.transform(phase) * 66.0;
      // Smooth bell-curve alpha so rings fade IN gently at origin and dissolve
      // smoothly at max radius with zero sudden pop-in or snap.
      final smoothEnvelope = math.sin(phase * math.pi);
      final alpha = (smoothEnvelope * 0.28 * (0.25 + 0.75 * energy)).clamp(
        0.0,
        0.32,
      );
      canvas.drawCircle(
        artCenter,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..color = softLight.withValues(alpha: alpha),
      );
    }
  }

  /// Luxury 3-layer iridescent liquid silk ribbons (Apple VisionOS style),
  /// strictly continuous via unbounded radian clock [t].
  void _paintLiquidSilk(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    final hsl = HSLColor.fromColor(accentColor);
    final warmShift = hsl
        .withHue((hsl.hue + 28.0) % 360.0)
        .withSaturation((hsl.saturation * 0.92).clamp(0.25, 0.95))
        .withLightness((hsl.lightness + 0.14).clamp(0.35, 0.85))
        .toColor();
    final coolShift = hsl
        .withHue((hsl.hue + 325.0) % 360.0)
        .withSaturation((hsl.saturation * 0.88).clamp(0.25, 0.95))
        .withLightness((hsl.lightness + 0.10).clamp(0.35, 0.82))
        .toColor();
    final ribbonColors = [accentColor, warmShift, coolShift];
    const steps = 32;
    final motion = 0.25 + 0.75 * energy;

    for (var layer = 0; layer < 3; layer++) {
      final topPath = Path();
      final fillPath = Path()..moveTo(0, size.height);
      final speed = layer == 0
          ? 0.62
          : (layer == 1 ? -0.48 : 0.36);
      final baseY = size.height * (0.50 + layer * 0.14);
      final amp = size.height * (0.22 - layer * 0.03) * motion;

      for (var s = 0; s <= steps; s++) {
        final u = s / steps;
        final x = u * size.width;
        final waveA = math.sin(u * math.pi * (1.8 + layer * 0.45) + t * speed + layer * 1.4);
        final waveB = math.cos(u * math.pi * (3.1 - layer * 0.35) - t * speed * 0.72);
        final y = baseY + (0.64 * waveA + 0.36 * waveB) * amp;
        if (s == 0) {
          topPath.moveTo(x, y);
        } else {
          topPath.lineTo(x, y);
        }
        fillPath.lineTo(x, y);
      }
      fillPath
        ..lineTo(size.width, size.height)
        ..close();

      final col = ribbonColors[layer];
      final fillAlpha = ((isDark ? 0.22 : 0.14) - layer * 0.03) * motion;
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              col.withValues(alpha: fillAlpha.clamp(0.04, 0.28)),
              col.withValues(alpha: 0.0),
            ],
          ).createShader(Offset.zero & size),
      );
      // Specular silk crest highlight
      canvas.drawPath(
        topPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 0 ? 1.5 : 1.0
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              softLight.withValues(
                alpha: ((layer == 0 ? 0.52 : 0.28) * motion).clamp(0.0, 0.60),
              ),
              col.withValues(alpha: (0.34 * motion).clamp(0.0, 0.45)),
              Colors.transparent,
            ],
            stops: const [0.0, 0.32, 0.68, 1.0],
          ).createShader(Offset.zero & size),
      );
    }
  }

  /// Luxury optical prism refraction sweeping smoothly across glass + top
  /// specular hairline shimmer (Apple Titanium / Dynamic Island feel).
  void _paintPrismGlow(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    final hsl = HSLColor.fromColor(accentColor);
    final prismA = hsl
        .withHue((hsl.hue + 42.0) % 360.0)
        .withLightness((hsl.lightness + 0.18).clamp(0.45, 0.88))
        .toColor();
    final prismB = hsl
        .withHue((hsl.hue + 312.0) % 360.0)
        .withLightness((hsl.lightness + 0.14).clamp(0.42, 0.85))
        .toColor();
    final motion = 0.30 + 0.70 * energy;

    // 3 overlapping continuous chromatic caustic pools
    final p1x = size.width * (0.24 + 0.28 * math.sin(t * 0.34));
    final p2x = size.width * (0.56 + 0.26 * math.cos(t * 0.27 + 0.8));
    final p3x = size.width * (0.80 + 0.22 * math.sin(t * 0.31 + 2.1));
    final r = size.width * 0.42;

    void drawPool(Offset center, Color color, double alpha, double radius) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: alpha.clamp(0.0, 0.34)),
              color.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    final baseAlpha = (isDark ? 0.22 : 0.14) * motion;
    drawPool(Offset(p1x, size.height * 0.28), prismA, baseAlpha, r);
    drawPool(Offset(p2x, size.height * 0.64), softLight, baseAlpha * 0.88, r * 0.9);
    drawPool(Offset(p3x, size.height * 0.36), prismB, baseAlpha * 0.92, r * 0.95);

    // Continuous diagonal glass shimmer sweeping endlessly left -> right
    final beamCenter = ((elapsedSeconds * 0.22) % 1.6) - 0.3;
    final bx = beamCenter * size.width;
    final beamW = size.width * 0.26;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: (isDark ? 0.11 : 0.16) * motion),
            softLight.withValues(alpha: (isDark ? 0.14 : 0.12) * motion),
            Colors.transparent,
          ],
          stops: const [0.0, 0.42, 0.58, 1.0],
        ).createShader(Rect.fromLTWH(bx - beamW * 0.5, 0, beamW, size.height)),
    );

    // Top-edge optical prism hairline glow
    final edgeX = size.width * (0.5 + 0.38 * math.sin(t * 0.44));
    canvas.drawLine(
      const Offset(10, 0.9),
      Offset(size.width - 10, 0.9),
      Paint()
        ..strokeWidth = 1.4
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.65 * motion),
            prismA.withValues(alpha: 0.40 * motion),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(edgeX, 0.9), radius: size.width * 0.32),
        ),
    );
  }

  /// Luxury OLED Starlight / Spatial Bokeh constellation with 2 depth planes
  /// drifting seamlessly without wrap jumps.
  void _paintStarlight(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    final motion = 0.28 + 0.72 * energy;

    // Subtle deep nebula glow underneath the particles
    final nebX = size.width * (0.50 + 0.24 * math.sin(t * 0.24));
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accentColor.withValues(alpha: (isDark ? 0.20 : 0.11) * motion),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(
            center: Offset(nebX, size.height * 0.50),
            radius: size.width * 0.52,
          ),
        ),
    );

    // 20 deterministic starlight particles in 2 parallax depth layers
    const count = 20;
    for (var i = 0; i < count; i++) {
      final farPlane = i.isEven;
      final speed = farPlane ? 0.032 : 0.058;
      final seedX = ((i * 37 + 13) % 100) / 100.0;
      final seedY = ((i * 53 + 29) % 86 + 7) / 100.0;
      final u = (seedX + elapsedSeconds * speed) % 1.0;
      // Smooth edge fade so particles enter and exit invisibly at left/right edges
      final edgeFade = math.sin(u * math.pi);
      final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * (1.2 + (i % 5) * 0.35) + i * 1.7));
      final alpha = (edgeFade * twinkle * (farPlane ? 0.55 : 0.85) * motion)
          .clamp(0.0, 0.92);
      if (alpha <= 0.01) continue;

      final x = u * size.width;
      final y = size.height * seedY + math.sin(t * 0.65 + i) * (farPlane ? 2.2 : 3.8);
      final radius = farPlane ? 1.15 : (1.55 + (i % 3) * 0.45);
      final col = i % 3 == 0 ? Colors.white : softLight;

      // Soft bokeh halo on foreground particles
      if (!farPlane) {
        canvas.drawCircle(
          Offset(x, y),
          radius * 3.4,
          Paint()..color = col.withValues(alpha: alpha * 0.20),
        );
      }
      canvas.drawCircle(
        Offset(x, y),
        radius,
        Paint()..color = col.withValues(alpha: alpha),
      );
    }
  }

  /// Hi-Fi Studio Monitor laser oscilloscope trace with luminous travelling
  /// pulse head and soft fading glow trail.
  void _paintStudioTrace(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    const steps = 48;
    final motion = 0.20 + 0.80 * energy;
    final headU = (elapsedSeconds * 0.42) % 1.0;
    final centerY = size.height * 0.54;
    final maxAmp = size.height * 0.32 * motion;

    final path = Path();
    Offset? headPoint;

    for (var s = 0; s <= steps; s++) {
      final u = s / steps;
      final x = u * size.width;
      // Organic dual-harmonic studio waveform with soft tapered edges
      final edgeEnv = math.sin(u * math.pi);
      final pulseDist = ((u - headU + 1.0) % 1.0);
      final headBoost = math.exp(-math.pow(math.min(pulseDist, 1.0 - pulseDist) * 7.5, 2));
      final wave =
          math.sin(u * math.pi * 6.0 - t * 2.4) * 0.55 +
          math.sin(u * math.pi * 11.0 + t * 3.3) * 0.28 +
          math.cos(u * math.pi * 3.0 - t * 1.1) * 0.17;
      final y = centerY + wave * maxAmp * edgeEnv * (0.45 + 0.75 * headBoost);
      if (s == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      if ((u - headU).abs() <= 1.0 / steps) {
        headPoint = Offset(x, y);
      }
    }

    // Soft outer luminous glow stroke
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = accentColor.withValues(alpha: (0.20 * motion).clamp(0.0, 0.28)),
    );

    // Crisp laser core stroke with gradient
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            softLight.withValues(alpha: (0.72 * motion).clamp(0.0, 0.82)),
            Colors.white.withValues(alpha: (0.88 * motion).clamp(0.0, 0.92)),
            accentColor.withValues(alpha: (0.65 * motion).clamp(0.0, 0.75)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.22, 0.50, 0.78, 1.0],
        ).createShader(Offset.zero & size),
    );

    // Glowing tracer bead gliding along the waveform
    if (headPoint != null && energy > 0.05) {
      final edgeFade = math.sin(headU * math.pi);
      canvas.drawCircle(
        headPoint,
        10.0,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: 0.75 * edgeFade * motion),
              softLight.withValues(alpha: 0.28 * edgeFade * motion),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: headPoint, radius: 10.0)),
      );
      canvas.drawCircle(
        headPoint,
        2.4,
        Paint()..color = Colors.white.withValues(alpha: 0.95 * edgeFade * motion),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniEqualizerPainter oldDelegate) =>
      elapsedSeconds != oldDelegate.elapsedSeconds ||
      energy != oldDelegate.energy ||
      accentColor != oldDelegate.accentColor ||
      isDark != oldDelegate.isDark ||
      effectStyle != oldDelegate.effectStyle ||
      seasonalTheme != oldDelegate.seasonalTheme ||
      seasonalCountryCode != oldDelegate.seasonalCountryCode;
}

class _MiniBlurBackground extends StatelessWidget {
  const _MiniBlurBackground({required this.url, required this.fallbackUrl});

  final String? url;
  final String? fallbackUrl;

  @override
  Widget build(BuildContext context) {
    final source = url?.trim();
    if (source == null || source.isEmpty) {
      return const _MiniFallbackBackground();
    }
    // This is a heavily blurred, narrow strip. A small cached bitmap with a
    // bounded blur inside its own RepaintBoundary keeps mid-range Android GPUs
    // smooth while scrolling Home/Library.
    return RepaintBoundary(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Transform.scale(
          scale: 1.24,
          child: SourceImage(
            source: source,
            fallbackSource: fallbackUrl,
            fit: BoxFit.cover,
            cacheWidth: 192,
            filterQuality: FilterQuality.low,
            fallback: const _MiniFallbackBackground(),
          ),
        ),
      ),
    );
  }
}

class _MiniAccentBackground extends StatelessWidget {
  const _MiniAccentBackground({required this.legacyDesktopKey});

  final bool legacyDesktopKey;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: legacyDesktopKey
          ? const ValueKey('mini-player-desktop-background')
          : const ValueKey('mini-player-accent-background'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: AppColors.desktopMiniPlayerGradientFor(context),
        ),
      ),
    );
  }
}

class _MiniGlassBackground extends StatelessWidget {
  const _MiniGlassBackground();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = AppColors.downloadAccentFor(context);
    final surface = theme.colorScheme.surface;
    final surfaceAlpha = isDark ? 0.36 : 0.42;

    Color glassColor(double accentAlpha) => Color.alphaBlend(
      accent.withValues(alpha: accentAlpha),
      surface.withValues(alpha: surfaceAlpha),
    );

    final blurSigma = !AppPlatform.isFlutterTest && AppPlatform.isLinux
        ? 9.0
        : 16.0;
    return ClipRect(
      child: BackdropFilter(
        key: const ValueKey('mini-player-glass-blur'),
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: DecoratedBox(
          key: const ValueKey('mini-player-glass-background'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                glassColor(isDark ? 0.04 : 0.028),
                glassColor(isDark ? 0.075 : 0.052),
                glassColor(isDark ? 0.035 : 0.024),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniProgress extends ConsumerStatefulWidget {
  const _MiniProgress({
    this.interactive = false,
    this.height = 3,
    this.rounded = false,
    this.textColor,
    this.accentColorOverride,
    super.key,
  });

  final bool interactive;
  final double height;
  final bool rounded;
  final Color? textColor;
  final Color? accentColorOverride;

  @override
  ConsumerState<_MiniProgress> createState() => _MiniProgressState();
}

class _MiniProgressState extends ConsumerState<_MiniProgress> {
  double? _dragProgress;

  @override
  Widget build(BuildContext context) {
    final timelineProvider = playerControllerProvider.select((player) {
      final snapshot = player.value;
      return (
        position: snapshot?.position ?? Duration.zero,
        duration: snapshot?.duration,
        isPlaying: snapshot?.status == PlayerStatus.playing,
      );
    });
    final timeline = TickerMode.valuesOf(context).enabled
        ? ref.watch(timelineProvider)
        : ref.read(timelineProvider);
    final progressColor =
        widget.accentColorOverride ?? AppColors.downloadAccentFor(context);
    final strings = ref.watch(appStringsProvider);
    final duration = timeline.duration;
    final position = timeline.position;
    final progress = duration == null || duration.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble();

    if (!widget.interactive) {
      final line = PlaybackProgressLine(
        value: progress,
        color: progressColor,
        animateProgress: timeline.isPlaying,
        height: widget.height,
        colorAnimationKey: const ValueKey('mini-progress-color-animation'),
        fillKey: const ValueKey('mini-progress-fill'),
        semanticsLabel: strings.choose(
          'Progreso de reproducción',
          'Playback progress',
        ),
      );
      return widget.rounded
          ? ClipRRect(
              borderRadius: BorderRadius.circular(widget.height / 2),
              child: line,
            )
          : line;
    }

    final totalMicroseconds = duration?.inMicroseconds ?? 0;
    final canSeek = totalMicroseconds > 0;
    final inactiveColor = AppColors.menuInactiveSliderFor(context);
    final displayedProgress = (_dragProgress ?? progress)
        .clamp(0.0, 1.0)
        .toDouble();
    final keyboardStep = canSeek
        ? (const Duration(seconds: 5).inMicroseconds / totalMicroseconds)
              .clamp(0.01, 0.1)
              .toDouble()
        : 0.05;
    final increasedProgress = (displayedProgress + keyboardStep)
        .clamp(0.0, 1.0)
        .toDouble();
    final decreasedProgress = (displayedProgress - keyboardStep)
        .clamp(0.0, 1.0)
        .toDouble();

    Duration positionFor(double value) => Duration(
      microseconds: (totalMicroseconds * value.clamp(0.0, 1.0)).round(),
    );

    void seekTo(double value) {
      if (!canSeek) {
        return;
      }
      final seek = ref
          .read(playerControllerProvider.notifier)
          .seek(positionFor(value));
      unawaited(
        seek.whenComplete(() {
          if (mounted) {
            setState(() => _dragProgress = null);
          }
        }),
      );
    }

    return SizedBox(
      height: 32,
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: _MiniTimeText(
              key: const ValueKey('mini-player-current-time'),
              duration: position,
              alignment: Alignment.centerRight,
              textAlign: TextAlign.right,
              color: widget.textColor,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              container: true,
              slider: true,
              enabled: canSeek,
              label: strings.choose(
                'Progreso de reproducción',
                'Playback progress',
              ),
              value: formatDuration(positionFor(displayedProgress)),
              increasedValue: formatDuration(positionFor(increasedProgress)),
              decreasedValue: formatDuration(positionFor(decreasedProgress)),
              onIncrease: canSeek && displayedProgress < 1
                  ? () => seekTo(increasedProgress)
                  : null,
              onDecrease: canSeek && displayedProgress > 0
                  ? () => seekTo(decreasedProgress)
                  : null,
              child: ExcludeSemantics(
                child: _MiniSliderControl(
                  key: const ValueKey('mini-player-progress-control'),
                  value: displayedProgress,
                  activeColor: progressColor,
                  inactiveColor: inactiveColor,
                  trackHeight: 3,
                  keyboardStep: keyboardStep,
                  onChanged: canSeek
                      ? (value) => setState(() => _dragProgress = value)
                      : null,
                  onChangeEnd: canSeek ? seekTo : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 48,
            child: _MiniTimeText(
              key: const ValueKey('mini-player-total-time'),
              duration: duration,
              alignment: Alignment.centerLeft,
              textAlign: TextAlign.left,
              color: widget.textColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTimeText extends StatelessWidget {
  const _MiniTimeText({
    required this.duration,
    required this.alignment,
    required this.textAlign,
    this.color,
    super.key,
  });

  final Duration? duration;
  final Alignment alignment;
  final TextAlign textAlign;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(
        formatDuration(duration),
        maxLines: 1,
        softWrap: false,
        textAlign: textAlign,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color ?? AppColors.contentSubtitleFor(context),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _MiniPositionText extends ConsumerWidget {
  const _MiniPositionText({this.color});

  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final positionProvider = playerControllerProvider.select(
      (player) => player.value?.position.inSeconds ?? 0,
    );
    // Retain the last view while the complete mini is offscreen, but do not
    // rebuild hidden text for every native playback-position notification.
    // TickerMode becoming active rebuilds this consumer with the latest time.
    final seconds = TickerMode.valuesOf(context).enabled
        ? ref.watch(positionProvider)
        : ref.read(positionProvider);
    return _MiniTimeText(
      duration: Duration(seconds: seconds),
      alignment: Alignment.centerRight,
      textAlign: TextAlign.right,
      color: color,
    );
  }
}

class _MiniFallbackBackground extends StatelessWidget {
  const _MiniFallbackBackground();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      key: const ValueKey('mini-player-neutral-background'),
      color: isDark ? const Color(0xFF0B0B0B) : const Color(0xFFF1F1F1),
    );
  }
}

class _MiniArtwork extends StatelessWidget {
  const _MiniArtwork({
    required this.url,
    required this.fallbackUrl,
    required this.size,
    required this.isFavorite,
    required this.circular,
    this.isPlaying = false,
    this.accentColor,
  });

  final String? url;
  final String? fallbackUrl;
  final double size;
  final bool isFavorite;
  final bool circular;
  final bool isPlaying;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final ringInset = circular ? 2.5 : 0.0;
    final haloColor = accentColor ?? AppColors.downloadAccentFor(context);

    return SizedBox(
      key: const ValueKey('mini-player-artwork'),
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (circular && isPlaying)
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: haloColor.withValues(alpha: 0.42),
                    blurRadius: 12,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
            ),
          if (circular)
            Padding(
              padding: EdgeInsets.all(ringInset),
              child: ClipOval(
                key: const ValueKey('mini-player-artwork-circle'),
                clipBehavior: Clip.antiAlias,
                child: _MiniArtworkImage(url: url, fallbackUrl: fallbackUrl),
              ),
            )
          else
            ClipRRect(
              key: const ValueKey('mini-player-artwork-rounded-rect'),
              borderRadius: BorderRadius.circular(
                appArtworkRadiusFor(context).clamp(4.0, 10.0),
              ),
              clipBehavior: Clip.antiAlias,
              child: _MiniArtworkImage(url: url, fallbackUrl: fallbackUrl),
            ),
          if (circular)
            Positioned.fill(
              // Position ticks only rebuild and paint this small ring. The
              // artwork underneath keeps its image stream and raster layer.
              child: RepaintBoundary(
                child: ExcludeSemantics(
                  child: _MiniArtworkProgressRing(colorOverride: accentColor),
                ),
              ),
            ),
          if (isFavorite)
            const Positioned(
              top: 3,
              right: 3,
              child: FavoriteStarBadge(iconSize: 11),
            ),
        ],
      ),
    );
  }
}

class _MiniArtworkProgressRing extends ConsumerWidget {
  const _MiniArtworkProgressRing({this.colorOverride});

  final Color? colorOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timelineProvider = playerControllerProvider.select((player) {
      final snapshot = player.value;
      return (
        progress: miniArtworkRingProgress(
          snapshot?.position ?? Duration.zero,
          snapshot?.duration,
        ),
        isPlaying: snapshot?.status == PlayerStatus.playing,
      );
    });
    final timeline = TickerMode.valuesOf(context).enabled
        ? ref.watch(timelineProvider)
        : ref.read(timelineProvider);
    return RepaintBoundary(
      child: DecorativeProgressTransition(
        key: const ValueKey('mini-player-artwork-progress-animation'),
        value: timeline.progress,
        animateProgress: timeline.isPlaying,
        duration: const Duration(milliseconds: 160),
        builder: (context, animatedProgress, _) => CircularProgressIndicator(
          key: const ValueKey('mini-player-artwork-progress-ring'),
          value: animatedProgress,
          strokeWidth: 2,
          strokeCap: StrokeCap.round,
          color: colorOverride ?? AppColors.downloadAccentFor(context),
          backgroundColor: AppColors.menuInactiveSliderFor(
            context,
          ).withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

class _MiniArtworkImage extends StatelessWidget {
  const _MiniArtworkImage({required this.url, required this.fallbackUrl});

  final String? url;
  final String? fallbackUrl;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: url == null
            ? Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF1B1B1B)
                  : const Color(0xFFE5E5E5)
            : Theme.of(context).colorScheme.primaryContainer,
      ),
      child: url == null
          ? const Icon(Icons.graphic_eq_rounded)
          : ProportionalArtwork(
              source: url,
              fallbackSource: fallbackUrl,
              cacheWidth: 256,
              filterQuality: FilterQuality.high,
              fallback: const Icon(Icons.graphic_eq_rounded),
            ),
    );
  }
}

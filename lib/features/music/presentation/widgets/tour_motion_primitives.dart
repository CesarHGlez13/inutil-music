import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/physics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Motion Apple-grade compartido por los tours (onboarding + live guide).
///
/// Física: springs con overshoot mínimo, stagger direccional, parallax
/// multicapa, tilt 3D táctil y press con retorno elástico.
/// Sin paquetes externos y sin `BackdropFilter` dentro de loops a 60/120 fps.
abstract final class TourMotion {
  static const Duration entrance = Duration(milliseconds: 420);
  static const Duration exit = Duration(milliseconds: 160);
  static const Duration morph = Duration(milliseconds: 520);
  static const Duration pressDown = Duration(milliseconds: 90);
  static const Duration pressUp = Duration(milliseconds: 240);

  static const Curve enterCurve = Curves.easeOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;

  /// Overshoot suave (≈ ζ 0.8): el spotlight "resbala" y se asienta.
  static const Curve springSettle = Curves.easeOutBack;
  static const Curve pressReturn = Curves.easeOutBack;

  /// Rubber-band para arrastres: `dy^0.72` — se siente físico, no lineal.
  static double rubberBand(double distance) =>
      math.pow(distance.abs(), 0.72).toDouble() * (distance < 0 ? -1 : 1);

  static double clamp01(double v) => v.clamp(0.0, 1.0);

  static bool reduceMotion(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;
}

/// Entrada escalonada: cada hijo entra con fade + slide 14px y delay
/// acumulativo (40 ms). Con `disableAnimations` degrada a fade 120 ms.
class TourStagger extends StatefulWidget {
  const TourStagger({
    super.key,
    required this.children,
    this.step = const Duration(milliseconds: 40),
  });

  final List<Widget> children;
  final Duration step;

  @override
  State<TourStagger> createState() => _TourStaggerState();
}

class _TourStaggerState extends State<TourStagger>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: TourMotion.entrance)
      ..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = TourMotion.reduceMotion(context);
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              _staggered(i, widget.children[i], reduced),
          ],
        );
      },
    );
  }

  Widget _staggered(int i, Widget child, bool reduced) {
    if (reduced) return child;
    final start =
        (i * widget.step.inMilliseconds) / TourMotion.entrance.inMilliseconds;
    if (start >= 1.0) return child;
    final end = (start + 0.55).clamp(0.0, 1.0);
    if (end - start <= 0) return child;
    final t = reduced
        ? _ctrl.value
        : Curves.easeOutCubic.transform(
            ((_ctrl.value - start) / (end - start)).clamp(0.0, 1.0),
          );
    return Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, reduced ? 0 : (1 - t) * 14),
        child: child,
      ),
    );
  }
}

/// Press físico: escala 0.96 en 90 ms y retorno elástico en 240 ms.
class TourPressable extends StatefulWidget {
  const TourPressable({super.key, required this.child});

  final Widget child;

  @override
  State<TourPressable> createState() => _TourPressableState();
}

class _TourPressableState extends State<TourPressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _down = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: TourMotion.pressUp,
      value: 1,
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _setDown(bool down) {
    if (_down == down) return;
    setState(() => _down = down);
    if (down) {
      _ctrl.duration = TourMotion.pressDown;
      _ctrl.reverse();
    } else {
      _ctrl.duration = TourMotion.pressUp;
      _ctrl.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _setDown(true),
      onPointerUp: (_) => _setDown(false),
      onPointerCancel: (_) => _setDown(false),
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, _) => Transform.scale(
          scale: 0.96 + 0.04 * Curves.easeOutBack.transform(_ctrl.value),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Tilt 3D táctil: rota ±0.06 rad según el punto de contacto y vuelve
/// con spring. Solo mientras se toca; sin animación continua.
class TourTilt extends StatefulWidget {
  const TourTilt({super.key, required this.child});

  final Widget child;

  @override
  State<TourTilt> createState() => _TourTiltState();
}

class _TourTiltState extends State<TourTilt> {
  Offset _tilt = Offset.zero; // (-1..1, -1..1)

  void _update(PointerEvent e, BoxConstraints c) {
    final w = c.maxWidth;
    final h = c.maxHeight;
    if (w <= 0 || h <= 0 || w.isInfinite || h.isInfinite) return;
    final nx = ((e.localPosition.dx / w) * 2 - 1).clamp(-1.0, 1.0);
    final ny = ((e.localPosition.dy / h) * 2 - 1).clamp(-1.0, 1.0);
    if (nx == _tilt.dx && ny == _tilt.dy) return;
    setState(() => _tilt = Offset(nx, ny));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Listener(
          onPointerDown: (e) => _update(e, constraints),
          onPointerMove: (e) => _update(e, constraints),
          onPointerUp: (_) => setState(() => _tilt = Offset.zero),
          onPointerCancel: (_) => setState(() => _tilt = Offset.zero),
          child: AnimatedContainer(
            duration: _tilt == Offset.zero
                ? TourMotion.pressUp
                : const Duration(milliseconds: 90),
            curve: TourMotion.pressReturn,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0012)
              ..rotateX(-_tilt.dy * 0.06)
              ..rotateY(_tilt.dx * 0.06),
            transformAlignment: Alignment.center,
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// Borde hairline especular: degradado diagonal blanco→acento→transparente
/// que da profundidad óptica sin blur en vivo.
class TourSpecularBorder extends StatelessWidget {
  const TourSpecularBorder({
    super.key,
    required this.child,
    required this.accent,
    this.radius = 22,
    this.padding = const EdgeInsets.all(1.1),
  });

  final Widget child;
  final Color accent;
  final double radius;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.38),
              accent.withValues(alpha: 0.32),
              Colors.white.withValues(alpha: 0.06),
              accent.withValues(alpha: 0.18),
            ],
            stops: const [0.0, 0.28, 0.62, 1.0],
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.55),
              blurRadius: 32,
              offset: const Offset(0, 16),
            ),
            BoxShadow(
              color: accent.withValues(alpha: 0.14),
              blurRadius: 24,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - 1),
          child: child,
        ),
      ),
    );
  }
}

/// Píldora de progreso continua acoplada a `PageController.page`:
/// la píldora líquida se estira 6→22 px siguiendo el arrastre 1:1,
/// sin saltos de `AnimatedContainer`.
class TourProgressPill extends StatelessWidget {
  const TourProgressPill({
    super.key,
    required this.controller,
    required this.total,
    required this.accent,
  });

  final PageController controller;
  final int total;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final page = controller.hasClients
            ? (controller.page ?? controller.initialPage.toDouble())
            : controller.initialPage.toDouble();
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [for (var i = 0; i < total; i++) _pill(i, page)],
        );
      },
    );
  }

  Widget _pill(int i, double page) {
    final dist = (page - i).abs();
    final fill = TourMotion.clamp01(1 - dist);
    final width = 6 + fill * 16;
    return Container(
      width: width,
      height: 7,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: Color.lerp(Colors.white.withValues(alpha: 0.2), accent, fill),
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Live Guide v2: fondo envolvente + física de spring real
// ---------------------------------------------------------------------------

/// Foto instantánea desacoplada de la reproducción actual (sin providers).
class TourMediaSnapshot {
  const TourMediaSnapshot({this.cover, this.title, this.artist});
  final ImageProvider? cover;
  final String? title;
  final String? artist;
}

/// Spring físico real (no curva): overshoot y asentamiento con velocidad.
void tourSpringTo(
  AnimationController controller,
  double to, {
  double mass = 1,
  double stiffness = 280,
  double damping = 24,
}) {
  controller.animateWith(
    SpringSimulation(
      SpringDescription(mass: mass, stiffness: stiffness, damping: damping),
      controller.value,
      to,
      0,
    ),
  );
}

/// Fondo envolvente: portada real desenfocada (o carbón cálido editorial),
/// waveform viva y grano determinista. Sin violeta/cian/dorado.
class TourMediaBackdrop extends StatefulWidget {
  const TourMediaBackdrop({super.key, this.media, required this.phase});
  final TourMediaSnapshot? media;
  final double phase;

  @override
  State<TourMediaBackdrop> createState() => _TourMediaBackdropState();
}

class _TourMediaBackdropState extends State<TourMediaBackdrop> {
  @override
  Widget build(BuildContext context) {
    final cover = widget.media?.cover;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (cover != null)
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
              child: Image(
                image: cover,
                fit: BoxFit.cover,
                color: const Color(0xFF141210).withValues(alpha: 0.55),
                colorBlendMode: BlendMode.multiply,
              ),
            )
          else
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Color(0xFF1F1B18),
                    Color(0xFF141210),
                    Color(0xFF0E0C0A),
                  ],
                ),
              ),
            ),
          // Viñeta cálida (sin color IA).
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.4),
                radius: 1.1,
                colors: <Color>[Color(0x00000000), Color(0xCC0E0C0A)],
              ),
            ),
          ),
          // Waveform viva, 18 barras, desacoplada del spotlight.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 120,
            child: CustomPaint(painter: _WaveformPainter(widget.phase)),
          ),
          // Grano determinista precalculado (sin aleatorio por frame).
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  Color(0x08F2ECE4),
                  Color(0x00000000),
                  Color(0x08F2ECE4),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.phase);
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFF2ECE4).withValues(alpha: 0.07);
    const bars = 18;
    final gap = size.width / bars;
    for (var i = 0; i < bars; i++) {
      final wave = 0.5 + 0.5 * math.sin(phase * math.pi * 3 + i * 0.85);
      final h = 14 + wave * 70;
      final x = i * gap + gap * 0.32;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, size.height - h, gap * 0.36, h),
          const Radius.circular(8),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) => old.phase != phase;
}

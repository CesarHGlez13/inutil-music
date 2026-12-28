import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../features/music/domain/entities/track_info.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../providers/music_providers.dart';

/// Tour inmersivo desde cero: pantalla completa, 3 momentos reales.
///
/// Sin tarjetas sobre la app, sin «Siguiente», sin pasos numerados.
/// Cada momento se completa haciendo la acción real: reproducir,
/// buscar o cambiar el tema. Al terminar los tres, la app aparece.
abstract final class TourSpring {
  static const snap = SpringDescription(mass: 1, stiffness: 280, damping: 28);
}

class ImmersiveTour extends ConsumerStatefulWidget {
  const ImmersiveTour({super.key});

  static const String prefsKey = 'immersive_tour_completed_v1';

  static Future<bool> shouldShow() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsKey) != true;
  }

  static Future<void> markCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, true);
  }

  static Future<void> show(BuildContext context, {bool force = false}) async {
    if (!force && !await shouldShow()) return;
    if (!context.mounted) return;
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 600),
        reverseTransitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, _, _) => const ImmersiveTour(),
        transitionsBuilder: (_, animation, _, child) {
          final spring = CurvedAnimation(
            parent: animation,
            curve: Curves.easeInOutCubicEmphasized,
          );
          return FadeTransition(
            opacity: spring,
            child: ScaleTransition(
              scale: Tween<double>(begin: 1.04, end: 1.0).animate(spring),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  ConsumerState<ImmersiveTour> createState() => _ImmersiveTourState();
}

class _ImmersiveTourState extends ConsumerState<ImmersiveTour>
    with TickerProviderStateMixin {
  int _moment = 0; // 0 escuchar, 1 buscar, 2 tema
  bool _done = false;
  late final AnimationController _ambient;
  late final AnimationController _momentCtrl;
  late final AnimationController _exitCtrl;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  List<dynamic> _results = const [];
  bool _searching = false;
  int _searchSeq = 0;
  Timer? _debounce;
  Offset _drag = Offset.zero;
  late final AnimationController _dragCtrl;
  late final AnimationController _skipCtrl;
  bool _playing = false;
  String? _searchError;
  AppAccent? _pickedAccent;

  static const _moments = <(String, String)>[
    ('Escucha', 'Toca play. Esto es Inutix Music.'),
    ('Encuentra', 'Escribe algo. La búsqueda es real.'),
    ('Hazlo tuyo', 'Elige un acento. La app cambia ahora.'),
  ];

  @override
  void initState() {
    super.initState();
    _ambient = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 9000),
    )..repeat();
    _momentCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    )..forward();
    _exitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _dragCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (mounted) setState(() => _drag = Offset(0, _dragCtrl.value));
      });
    _skipCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    Timer(const Duration(seconds: 4), () {
      if (mounted && !_done) _skipCtrl.forward();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _dragCtrl.dispose();
    _skipCtrl.dispose();
    _ambient.dispose();
    _momentCtrl.dispose();
    _exitCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _advance() {
    if (_done) return;
    HapticFeedback.mediumImpact();
    if (_moment >= 2) {
      _finish();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _moment++);
    _momentCtrl.animateWith(SpringSimulation(TourSpring.snap, 0.0, 1.0, 0.0));
    if (_moment == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  Future<void> _finish() async {
    if (_done) return;
    _done = true;
    HapticFeedback.mediumImpact();
    _momentCtrl.animateWith(SpringSimulation(TourSpring.snap, 0.0, 1.0, 0.0));
    await ImmersiveTour.markCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    await _exitCtrl.forward();
    if (mounted) Navigator.of(context).pop();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final query = value.trim();
      if (query.length < 2) {
        if (mounted) setState(() => _results = const []);
        return;
      }
      final seq = ++_searchSeq;
      if (mounted) setState(() => _searching = true);
      try {
        final results = await ref.read(searchTracksProvider).call(query);
        if (!mounted || seq != _searchSeq) return;
        setState(() {
          _results = results.take(6).toList();
          _searching = false;
        });
        if (_results.isEmpty) {
          setState(() => _searchError = 'Sin resultados');
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _searching = false;
            _searchError = 'Sin conexión';
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(playerControllerProvider).value;
    final accent =
        ref.watch(settingsControllerProvider.select((s) => s.value?.accent)) ??
        AppAccent.white;
    final accentColor = accent.seedColor;
    final hasCover = snapshot?.thumbnailUrl?.isNotEmpty ?? false;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: AnimatedBuilder(
        animation: _exitCtrl,
        builder: (context, _) {
          final exitT = Curves.easeInCubic.transform(_exitCtrl.value);
          return Opacity(
            opacity: 1 - exitT,
            child: Transform.scale(
              scale: 1 - exitT * 0.06,
              child: Stack(
                children: [
                  _Backdrop(
                    coverUrl: hasCover ? snapshot!.thumbnailUrl : null,
                    phase: _ambient.value,
                  ),
                  _ProgressHeader(
                    moment: _moment,
                    done: _done,
                    skipCtrl: _skipCtrl,
                    onSkip: _finish,
                  ),
                  SafeArea(
                    child: GestureDetector(
                      onVerticalDragUpdate: (d) {
                        setState(() {
                          _drag = Offset(0, math.max(0, _drag.dy + d.delta.dy));
                        });
                      },
                      onVerticalDragEnd: (d) {
                        final velocity = d.primaryVelocity ?? 0;
                        if (_drag.dy > 110 || velocity > 450) {
                          _finish();
                        } else {
                          HapticFeedback.selectionClick();
                          _dragCtrl.animateWith(
                            SpringSimulation(
                              TourSpring.snap,
                              _drag.dy,
                              0.0,
                              0.0,
                            ),
                          );
                        }
                      },
                      child: Transform.translate(
                        offset: _drag,
                        child: _Moment(
                          key: ValueKey('immersive-moment-$_moment'),
                          moment: _moment,
                          title: _moments[_moment].$1,
                          subtitle: _moments[_moment].$2,
                          animation: _momentCtrl,
                          snapshot: snapshot,
                          accentColor: accentColor,
                          searchCtrl: _searchCtrl,
                          searchFocus: _searchFocus,
                          results: _results,
                          searching: _searching,
                          onPlay: () async {
                            HapticFeedback.lightImpact();
                            await ref
                                .read(playerControllerProvider.notifier)
                                .togglePlayPause();
                            if (mounted) setState(() => _playing = true);
                            await Future<void>.delayed(
                              const Duration(milliseconds: 350),
                            );
                            if (mounted) _advance();
                          },
                          onSearchChanged: _onSearchChanged,
                          onAccent: (next) async {
                            HapticFeedback.selectionClick();
                            setState(() => _pickedAccent = next);
                            await ref
                                .read(settingsControllerProvider.notifier)
                                .setAccent(next);
                            await Future<void>.delayed(
                              const Duration(milliseconds: 450),
                            );
                            if (mounted) _advance();
                          },
                          onSkip: _finish,
                          done: _done,
                          playing: _playing,
                          searchError: _searchError,
                          pickedAccent: _pickedAccent,
                          onPickResult: (track, index) async {
                            HapticFeedback.mediumImpact();
                            await ref
                                .read(playerControllerProvider.notifier)
                                .playRemote(
                                  track,
                                  queue: _results.cast<TrackInfo>().toList(),
                                  initialQueueIndex: index,
                                );
                            if (mounted) setState(() => _playing = true);
                            await Future<void>.delayed(
                              const Duration(milliseconds: 350),
                            );
                            if (mounted) _advance();
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.coverUrl, required this.phase});
  final String? coverUrl;
  final double phase;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF0E0C0A)),
        if (coverUrl != null)
          Transform.scale(
            scale: 1.06 + math.sin(phase * math.pi * 2) * 0.03,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 42, sigmaY: 42),
              child: Image.network(
                coverUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.25),
                Colors.black.withValues(alpha: 0.05),
                Colors.black.withValues(alpha: 0.55),
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 120,
          child: _Waveform(phase: phase),
        ),
      ],
    );
  }
}

class _Waveform extends StatelessWidget {
  const _Waveform({required this.phase});
  final double phase;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: CustomPaint(painter: _WavePainter(phase)),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.phase);
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 18;
    final gap = size.width / bars;
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.35);
    for (var i = 0; i < bars; i++) {
      final wave = 0.5 + 0.5 * math.sin(phase * math.pi * 4 + i * 0.9);
      final h = 8 + wave * 40;
      final x = i * gap + gap * 0.3;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, (size.height - h) / 2, gap * 0.4, h),
          const Radius.circular(99),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.phase != phase;
}

class _Pill extends StatelessWidget {
  const _Pill(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: Colors.white70),
          const SizedBox(width: 7),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({
    required this.moment,
    required this.done,
    required this.skipCtrl,
    required this.onSkip,
  });

  final int moment;
  final bool done;
  final Animation<double> skipCtrl;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    const labels = ['Escucha', 'Encuentra', 'Hazlo tuyo'];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++) ...[
              if (i > 0)
                Expanded(
                  child: Container(
                    height: 2,
                    color: (done || i <= moment)
                        ? Colors.white.withValues(alpha: 0.9)
                        : Colors.white.withValues(alpha: 0.15),
                  ),
                ),
              Text(
                labels[i],
                style: TextStyle(
                  color: (done || i <= moment)
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.4),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (i < labels.length - 1) const SizedBox(width: 8),
            ],
            const Spacer(),
            AnimatedBuilder(
              animation: skipCtrl,
              builder: (context, _) => Opacity(
                opacity: skipCtrl.value,
                child: TextButton(
                  onPressed: skipCtrl.value > 0.5 && !done ? onSkip : null,
                  child: const Text(
                    'Saltar',
                    style: TextStyle(color: Colors.white70),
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

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});
  final double value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 180,
      child: LinearProgressIndicator(
        value: value,
        minHeight: 3,
        backgroundColor: Colors.white.withValues(alpha: 0.15),
        valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
      ),
    );
  }
}

class _DoneMoment extends StatelessWidget {
  const _DoneMoment({required this.enter, required this.phase});
  final double enter;
  final double phase;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Transform.scale(
        scale: 0.9 + enter * 0.1,
        child: Opacity(
          opacity: enter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_rounded, size: 96, color: Colors.white),
              const SizedBox(height: 20),
              const Text(
                'Listo. Esto es tuyo.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Bienvenido a Inutix Music',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 16,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Moment extends StatelessWidget {
  const _Moment({
    super.key,
    required this.moment,
    required this.title,
    required this.subtitle,
    required this.animation,
    required this.snapshot,
    required this.accentColor,
    required this.searchCtrl,
    required this.searchFocus,
    required this.results,
    required this.searching,
    required this.onPlay,
    required this.onSearchChanged,
    required this.onAccent,
    required this.onSkip,
    required this.playing,
    required this.searchError,
    required this.pickedAccent,
    required this.onPickResult,
    required this.done,
  });

  final int moment;
  final String title;
  final String subtitle;
  final Animation<double> animation;
  final dynamic snapshot;
  final Color accentColor;
  final TextEditingController searchCtrl;
  final FocusNode searchFocus;
  final List<dynamic> results;
  final bool searching;
  final VoidCallback onPlay;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<AppAccent> onAccent;
  final VoidCallback onSkip;
  final bool playing;
  final String? searchError;
  final AppAccent? pickedAccent;
  final void Function(dynamic track, int index) onPickResult;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    final rise = Tween<double>(begin: 28, end: 0).animate(fade);
    return FadeTransition(
      opacity: fade,
      child: AnimatedBuilder(
        animation: rise,
        builder: (context, child) =>
            Transform.translate(offset: Offset(0, rise.value), child: child),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 118),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 44,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.2,
                  height: 1.05,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 17,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 36),
              if (done)
                Center(
                  child: _DoneMoment(
                    enter: animation.value.clamp(0.0, 1.0),
                    phase: animation.value,
                  ),
                )
              else if (moment == 0)
                _ListenMoment(snapshot, accentColor, onPlay, playing)
              else if (moment == 1)
                _FindMoment(
                  searchCtrl,
                  searchFocus,
                  results,
                  searching,
                  onSearchChanged,
                  accentColor,
                  searchError,
                  onPickResult,
                )
              else
                _ThemeMoment(onAccent, accentColor, pickedAccent),
              const Spacer(),
              TextButton(
                onPressed: onSkip,
                child: Text(
                  'Omitir',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 15,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListenMoment extends StatelessWidget {
  const _ListenMoment(
    this.snapshot,
    this.accentColor,
    this.onPlay,
    this.playing,
  );
  final dynamic snapshot;
  final Color accentColor;
  final VoidCallback onPlay;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final title = snapshot?.title as String? ?? 'Tu música';
    final artist = snapshot?.artist as String? ?? 'Inutix Music';
    final cover = snapshot?.thumbnailUrl as String?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LiquidGlassSurface(
          borderRadius: const BorderRadius.all(Radius.circular(24)),
          blurSigma: 18,
          materialOpacity: 0.45,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                if (cover != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.network(
                      cover,
                      width: 76,
                      height: 76,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.music_note_rounded, size: 40),
                    ),
                  )
                else
                  Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.music_note_rounded, size: 38),
                  ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        if (((snapshot?.duration as Duration?)?.inSeconds ?? 0) > 0)
          _ProgressBar(
            value:
                ((snapshot?.position as Duration?)?.inMilliseconds ?? 0) /
                ((snapshot?.duration as Duration?)!.inMilliseconds),
          ),
        const SizedBox(height: 8),
        if (playing) const _Pill(Icons.graphic_eq_rounded, 'Sonando ahora'),
        const SizedBox(height: 28),
        GestureDetector(
          onTap: onPlay,
          child: Center(
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                color: accentColor,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: accentColor.withValues(alpha: 0.45),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: accentColor.computeLuminance() > 0.5
                    ? const Color(0xFF141210)
                    : Colors.white,
                size: 52,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FindMoment extends StatelessWidget {
  const _FindMoment(
    this.searchCtrl,
    this.searchFocus,
    this.results,
    this.searching,
    this.onSearchChanged,
    this.accentColor,
    this.searchError,
    this.onPickResult,
  );
  final TextEditingController searchCtrl;
  final FocusNode searchFocus;
  final List<dynamic> results;
  final bool searching;
  final ValueChanged<String> onSearchChanged;
  final Color accentColor;
  final String? searchError;
  final void Function(dynamic track, int index) onPickResult;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (results.isEmpty && searchError == null && !searching)
          const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: _Pill(Icons.search_rounded, 'Escribe al menos 2 letras'),
          ),
        if (searchError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _Pill(Icons.error_outline_rounded, searchError!),
          ),
        TextField(
          controller: searchCtrl,
          focusNode: searchFocus,
          onChanged: onSearchChanged,
          style: const TextStyle(color: Colors.white, fontSize: 20),
          decoration: InputDecoration(
            hintText: 'Prueba con «amor»…',
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.45)),
            prefixIcon: const Icon(Icons.search_rounded, color: Colors.white),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: BorderSide(color: accentColor.withValues(alpha: 0.6)),
            ),
          ),
        ),
        if (searching)
          const Padding(
            padding: EdgeInsets.only(top: 20),
            child: CircularProgressIndicator(),
          ),
        for (var i = 0; i < results.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: GestureDetector(
              onTap: () => onPickResult(results[i], i),
              child: Row(
                children: [
                  if (results[i].thumbnailUrl != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.network(
                        results[i].thumbnailUrl as String,
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.music_note_rounded),
                      ),
                    )
                  else
                    const Icon(Icons.music_note_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      results[i].title as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                  const Icon(
                    Icons.play_circle_outline_rounded,
                    color: Colors.white54,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ThemeMoment extends StatelessWidget {
  const _ThemeMoment(this.onAccent, this.current, this.picked);
  final ValueChanged<AppAccent> onAccent;
  final Color current;
  final AppAccent? picked;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 18,
      runSpacing: 18,
      children: [
        for (final accent in AppAccent.values)
          GestureDetector(
            onTap: () => onAccent(accent),
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: accent.seedColor,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: accent.seedColor == current ? 1 : 0.25,
                  ),
                  width: accent.seedColor == current ? 3 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.seedColor.withValues(alpha: 0.4),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Center(
                child: Icon(
                  accent == picked
                      ? Icons.check_rounded
                      : Icons.circle_outlined,
                  color: Colors.white,
                  size: 28,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

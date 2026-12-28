import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../providers/music_providers.dart';

/// Tour inmersivo desde cero: pantalla completa, 3 momentos reales.
///
/// Sin tarjetas sobre la app, sin «Siguiente», sin pasos numerados.
/// Cada momento se completa haciendo la acción real: reproducir,
/// buscar o cambiar el tema. Al terminar los tres, la app aparece.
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

  static Future<void> show(BuildContext context) async {
    if (!await shouldShow()) return;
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
  }

  @override
  void dispose() {
    _debounce?.cancel();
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
    setState(() => _moment++);
    _momentCtrl
      ..reset()
      ..forward();
    if (_moment == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  Future<void> _finish() async {
    if (_done) return;
    _done = true;
    await ImmersiveTour.markCompleted();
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
        if (_results.isNotEmpty) {
          HapticFeedback.selectionClick();
          _advance();
        }
      } catch (_) {
        if (mounted) setState(() => _searching = false);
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
                          setState(() => _drag = Offset.zero);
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
                            await ref
                                .read(playerControllerProvider.notifier)
                                .togglePlayPause();
                            _advance();
                          },
                          onSearchChanged: _onSearchChanged,
                          onAccent: (next) async {
                            await ref
                                .read(settingsControllerProvider.notifier)
                                .setAccent(next);
                            _advance();
                          },
                          onSkip: _finish,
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
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 42, sigmaY: 42),
            child: Image.network(
              coverUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        const ColoredBox(color: Color(0xFF0E0C0A)),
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
              const SizedBox(height: 28),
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
              if (moment == 0) _ListenMoment(snapshot, accentColor, onPlay),
              if (moment == 1)
                _FindMoment(
                  searchCtrl,
                  searchFocus,
                  results,
                  searching,
                  onSearchChanged,
                  accentColor,
                ),
              if (moment == 2) _ThemeMoment(onAccent, accentColor),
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
  const _ListenMoment(this.snapshot, this.accentColor, this.onPlay);
  final dynamic snapshot;
  final Color accentColor;
  final VoidCallback onPlay;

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
        const SizedBox(height: 28),
        GestureDetector(
          onTap: onPlay,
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
            child: const Icon(Icons.play_arrow_rounded, size: 52),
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
  );
  final TextEditingController searchCtrl;
  final FocusNode searchFocus;
  final List<dynamic> results;
  final bool searching;
  final ValueChanged<String> onSearchChanged;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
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
        for (final track in results)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                if (track.thumbnailUrl != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      track.thumbnailUrl as String,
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
                    track.title as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ThemeMoment extends StatelessWidget {
  const _ThemeMoment(this.onAccent, this.current);
  final ValueChanged<AppAccent> onAccent;
  final Color current;

  static const _picks = <AppAccent>[
    AppAccent.white,
    AppAccent.green,
    AppAccent.orange,
    AppAccent.red,
  ];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 18,
      runSpacing: 18,
      children: [
        for (final accent in _picks)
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
                child: Text(
                  accent.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

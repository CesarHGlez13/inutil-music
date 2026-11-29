import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/track_info.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../services/youtube_music/search/innertube_audio_search_service.dart';

/// Abre la hoja modal de reconocimiento acústico por voz, canto o tarareo.
Future<TrackInfo?> showHumSearchSheet(
  BuildContext context, {
  InnertubeAudioSearchService? audioService,
}) {
  return showModalBottomSheet<TrackInfo>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black87,
    builder: (ctx) => HumSearchSheet(
      audioService: audioService,
      onTrackSelected: (track) => Navigator.of(ctx).pop(track),
    ),
  );
}

/// Hoja interactiva con ondas neón para búsqueda por tarareo/canto/voz.
class HumSearchSheet extends ConsumerStatefulWidget {
  const HumSearchSheet({
    this.audioService,
    this.initialTracks,
    this.onTrackSelected,
    super.key,
  });

  final InnertubeAudioSearchService? audioService;
  final List<TrackInfo>? initialTracks;
  final ValueChanged<TrackInfo>? onTrackSelected;

  @override
  ConsumerState<HumSearchSheet> createState() => _HumSearchSheetState();
}

class _HumSearchSheetState extends ConsumerState<HumSearchSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;
  late final InnertubeAudioSearchService _service;
  StreamSubscription<double>? _ampSub;

  double _currentAmplitude = 0.4;
  bool _isListening = true;
  bool _isSearching = false;
  String? _errorMessage;
  List<TrackInfo> _results = [];
  Timer? _listeningWindowTimer;
  Timer? _countdownTimer;
  int _secondsLeft = 12;

  @override
  void initState() {
    super.initState();
    _service = widget.audioService ?? InnertubeAudioSearchService();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();

    if (widget.initialTracks != null && widget.initialTracks!.isNotEmpty) {
      _results = widget.initialTracks!;
      _isListening = false;
    } else {
      _startListeningCycle();
    }
  }

  void _startListeningCycle() {
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    _secondsLeft = 12;
    _ampSub?.cancel();
    _ampSub = _service.amplitudeStream.listen((amp) {
      if (mounted) {
        setState(() => _currentAmplitude = amp);
      }
    });
    _service.startListening();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsLeft > 1) {
        setState(() => _secondsLeft--);
      } else {
        timer.cancel();
      }
    });

    // Ventana automática de 12 segundos para terminar de escuchar e identificar
    _listeningWindowTimer = Timer(const Duration(seconds: 12), () {
      if (mounted && _isListening) {
        _finishListening();
      }
    });
  }

  Future<void> _finishListening() async {
    if (!_isListening) return;
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    setState(() {
      _isListening = false;
      _isSearching = true;
      _errorMessage = null;
    });
    _ampSub?.cancel();

    try {
      final found = await _service.stopListeningAndSearch();
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _results = found;
        if (found.isEmpty) {
          _errorMessage = 'No encontramos una coincidencia exacta. Intenta de nuevo cantando más claro.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _errorMessage = 'Ocurrió un error al procesar el audio.';
      });
    }
  }

  @override
  void dispose() {
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    _ampSub?.cancel();
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final sheetBg = isDark ? visual.surfaceDark : theme.colorScheme.surface;
    final accent = theme.colorScheme.primary;
    final onAccent = accent.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final fg = isDark ? Colors.white : theme.colorScheme.onSurface;
    final mutedFg = isDark
        ? Colors.white.withValues(alpha: 0.64)
        : theme.colorScheme.onSurfaceVariant;
    final chipRadius = appChipRadiusFor(context);
    final artRadius = appArtworkRadiusFor(context);

    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(
              color: (isDark ? Colors.white : Colors.black).withValues(
                alpha: 0.10,
              ),
              width: 1.0,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 22),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'Di, canta o tararea un fragmento de la canción',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: fg,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _isListening
                    ? 'Escuchando tu voz o melodía ($_secondsLeft s)...'
                    : _isSearching
                        ? 'Identificando canción...'
                        : _results.isNotEmpty
                            ? 'Coincidencias encontradas'
                            : 'Listo para escuchar',
                style: TextStyle(
                  color: mutedFg,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 24),
              if (_isListening || _isSearching)
                SizedBox(
                  key: const ValueKey('hum-waveform-visualizer'),
                  height: 112,
                  width: double.infinity,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: AnimatedBuilder(
                      animation: _waveController,
                      builder: (context, _) => CustomPaint(
                        painter: _NeonWaveformPainter(
                          progress: _waveController.value,
                          amplitude: _currentAmplitude,
                          primaryColor: accent,
                          secondaryColor: fg.withValues(alpha: 0.36),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_isListening) ...[
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _finishListening,
                  icon: Icon(Icons.search_rounded, color: onAccent),
                  label: Text(
                    'Buscar canción',
                    style: TextStyle(
                      color: onAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(chipRadius),
                    ),
                    elevation: 0,
                  ),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: mutedFg, fontSize: 13),
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      _results = [];
                      _isListening = true;
                      _errorMessage = null;
                    });
                    _startListeningCycle();
                  },
                  icon: Icon(Icons.refresh_rounded, color: accent),
                  label: Text(
                    'Intentar de nuevo',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: fg.withValues(alpha: 0.24)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(chipRadius),
                    ),
                  ),
                ),
              ],
              if (_results.isNotEmpty)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    itemCount: _results.length,
                    separatorBuilder: (context, index) => Divider(
                      color: fg.withValues(alpha: 0.08),
                      height: 1,
                    ),
                    itemBuilder: (context, index) {
                      final track = _results[index];
                      return Material(
                        color: Colors.transparent,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(artRadius),
                            child:
                                track.thumbnailUrl != null &&
                                    track.thumbnailUrl!.isNotEmpty
                                ? Image.network(
                                    track.thumbnailUrl!,
                                    width: 48,
                                    height: 48,
                                    fit: BoxFit.cover,
                                    errorBuilder:
                                        (context, error, stackTrace) =>
                                            Container(
                                              width: 48,
                                              height: 48,
                                              color: visual.surfaceElevatedDark,
                                              child: Icon(
                                                Icons.music_note_rounded,
                                                color: mutedFg,
                                              ),
                                            ),
                                  )
                                : Container(
                                    width: 48,
                                    height: 48,
                                    color: visual.surfaceElevatedDark,
                                    child: Icon(
                                      Icons.music_note_rounded,
                                      color: mutedFg,
                                    ),
                                  ),
                          ),
                          title: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: fg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: mutedFg, fontSize: 12),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              Icons.play_circle_fill_rounded,
                              color: accent,
                              size: 34,
                            ),
                            onPressed: () {
                              widget.onTrackSelected?.call(track);
                            },
                          ),
                          onTap: () {
                            widget.onTrackSelected?.call(track);
                          },
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

/// Visualizador acústico limpio y reactivo sincronizado con el tema activo.
class _NeonWaveformPainter extends CustomPainter {
  const _NeonWaveformPainter({
    required this.progress,
    required this.amplitude,
    required this.primaryColor,
    required this.secondaryColor,
  });

  final double progress;
  final double amplitude;
  final Color primaryColor;
  final Color secondaryColor;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    const barCount = 32;
    final barWidth = (size.width / (barCount * 2.1)).clamp(2.5, 4.5);
    final spacing = (size.width - (barCount * barWidth)) / (barCount - 1);

    for (var i = 0; i < barCount; i++) {
      final frac = i / (barCount - 1);
      final envelope = 0.25 + 0.75 * math.sin(frac * math.pi);
      final x = i * (barWidth + spacing);
      final phase = (progress * 2 * math.pi) + (i * 0.34);
      final wave = 0.5 + 0.5 * math.sin(phase);
      final dynamicHeight =
          (10.0 + (wave * amplitude * 76.0 * envelope)).clamp(
            6.0,
            size.height * 0.86,
          );

      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x + (barWidth / 2), midY),
          width: barWidth,
          height: dynamicHeight,
        ),
        Radius.circular(barWidth / 2),
      );

      final intensity = (0.35 + 0.65 * envelope * (0.4 + 0.6 * wave)).clamp(
        0.0,
        1.0,
      );
      final color = Color.lerp(secondaryColor, primaryColor, intensity)!;
      canvas.drawRRect(rect, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _NeonWaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.amplitude != amplitude ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor;
}

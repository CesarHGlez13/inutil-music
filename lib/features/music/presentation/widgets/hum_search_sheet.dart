import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../services/youtube_music/search/innertube_audio_search_service.dart';
import '../../domain/entities/track_info.dart';

enum AudioSearchMode {
  /// Captures real 16 kHz PCM audio and matches via acoustic fingerprinting
  /// (Shazam) — ideal when a song is playing nearby.
  music,

  /// Captures voice/sung lyrics via Android SpeechRecognizer and matches via
  /// `lrclib.net` lyrics search + InnerTube.
  voiceOrLyrics,
}

/// Abre la hoja modal de reconocimiento acústico (canción sonando, voz/letra o Google Hum).
Future<TrackInfo?> showHumSearchSheet(
  BuildContext context, {
  InnertubeAudioSearchService? audioService,
  AudioSearchMode initialMode = AudioSearchMode.music,
}) {
  return showModalBottomSheet<TrackInfo>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black87,
    builder: (ctx) => HumSearchSheet(
      audioService: audioService,
      initialMode: initialMode,
      onTrackSelected: (track) => Navigator.of(ctx).pop(track),
    ),
  );
}

/// Hoja interactiva con ondas reales del micrófono para:
/// - **Escuchar canción** (huella acústica Shazam real en 7 s, sin API keys),
/// - **Cantar o decir** (voz + búsqueda de fragmentos de letra en `lrclib.net`),
/// - **Tararear sin letra** (acceso directo a Google Hum-to-Search en Android).
class HumSearchSheet extends ConsumerStatefulWidget {
  const HumSearchSheet({
    this.audioService,
    this.initialTracks,
    this.initialMode = AudioSearchMode.music,
    this.onTrackSelected,
    super.key,
  });

  final InnertubeAudioSearchService? audioService;
  final List<TrackInfo>? initialTracks;
  final AudioSearchMode initialMode;
  final ValueChanged<TrackInfo>? onTrackSelected;

  @override
  ConsumerState<HumSearchSheet> createState() => _HumSearchSheetState();
}

class _HumSearchSheetState extends ConsumerState<HumSearchSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;
  late final InnertubeAudioSearchService _service;
  StreamSubscription<double>? _ampSub;

  late AudioSearchMode _mode;
  double _currentAmplitude = 0.25;
  bool _isListening = true;
  bool _isSearching = false;
  String? _errorMessage;
  String? _recognizedBanner;
  List<TrackInfo> _results = [];
  Timer? _listeningWindowTimer;
  Timer? _countdownTimer;
  int _secondsLeft = 7;
  int _elapsedSeconds = 0;

  int get _windowSeconds => _mode == AudioSearchMode.music ? 7 : 10;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _service = widget.audioService ?? InnertubeAudioSearchService();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();

    if (widget.initialTracks != null && widget.initialTracks!.isNotEmpty) {
      _results = widget.initialTracks!;
      _isListening = false;
    } else {
      unawaited(_startListeningCycle());
    }
  }

  Future<void> _switchMode(AudioSearchMode nextMode) async {
    if (_mode == nextMode && _isListening) return;
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    await _ampSub?.cancel();
    await _service.cancel();
    if (!mounted) return;
    setState(() {
      _mode = nextMode;
      _results = [];
      _errorMessage = null;
      _recognizedBanner = null;
      _isSearching = false;
      _isListening = true;
    });
    await _startListeningCycle();
  }

  Future<void> _startListeningCycle() async {
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    await _ampSub?.cancel();

    final window = _windowSeconds;
    if (mounted) {
      setState(() {
        _secondsLeft = window;
        _elapsedSeconds = 0;
        _isListening = true;
        _isSearching = false;
        _errorMessage = null;
        _recognizedBanner = null;
        _currentAmplitude = 0.22;
      });
    }

    bool started = false;
    String? startErr;
    try {
      if (_mode == AudioSearchMode.music) {
        started = await _service.startMusicListening();
      } else {
        started = await _service.startListening();
      }
    } on AudioSearchException catch (e) {
      startErr = e.message;
    } catch (_) {
      startErr = 'No se pudo iniciar el micrófono.';
    }

    if (!mounted) return;
    if (!started) {
      setState(() {
        _isListening = false;
        _isSearching = false;
        _errorMessage =
            startErr ??
            (_mode == AudioSearchMode.music
                ? 'No pudimos acceder al micrófono. Revisa el permiso de audio e intenta de nuevo.'
                : 'El reconocimiento de voz no está disponible en este momento. Prueba "Escuchar canción".');
      });
      return;
    }

    _ampSub = _service.amplitudeStream.listen((amp) {
      if (mounted && _isListening) {
        setState(() {
          _currentAmplitude = (_currentAmplitude * 0.45) + (amp * 0.55);
        });
      }
    });

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !_isListening) {
        timer.cancel();
        return;
      }
      setState(() {
        _elapsedSeconds++;
        if (_secondsLeft > 1) {
          _secondsLeft--;
        }
      });
    });

    _listeningWindowTimer = Timer(Duration(seconds: window), () {
      if (mounted && _isListening) {
        unawaited(_finishListening());
      }
    });
  }

  Future<void> _finishListening() async {
    if (!_isListening) return;
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    await _ampSub?.cancel();
    if (!mounted) return;
    setState(() {
      _isListening = false;
      _isSearching = true;
      _errorMessage = null;
    });

    try {
      if (_mode == AudioSearchMode.music) {
        final outcome = await _service.stopMusicListeningAndRecognize();
        if (!mounted) return;
        setState(() {
          _isSearching = false;
          _results = outcome.tracks;
          _recognizedBanner = outcome.recognizedLabel;
          if (outcome.tracks.isEmpty) {
            _errorMessage = outcome.recognizedLabel != null
                ? 'Identificamos "${outcome.recognizedLabel}", pero no pudimos abrirla en el catálogo.'
                : 'No detectamos una canción clara. Acerca el celular a la bocina o cambia a "Cantar o decir".';
          }
        });
      } else {
        final found = await _service.stopListeningAndSearch();
        if (!mounted) return;
        final heard = _service.lastRecognizedQuery;
        setState(() {
          _isSearching = false;
          _results = found;
          _recognizedBanner = (heard != null && heard.isNotEmpty)
              ? 'Escuchamos: "$heard"'
              : null;
          if (found.isEmpty) {
            _errorMessage = (heard != null && heard.isNotEmpty)
                ? 'Escuchamos "$heard", pero no hubo coincidencia exacta. Intenta cantar una frase del coro.'
                : 'No escuchamos palabras claras. Di el título, canta un fragmento de la letra o usa "Escuchar canción".';
          }
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _errorMessage = 'Ocurrió un error al procesar el audio.';
      });
    }
  }

  Future<void> _openGoogleHum() async {
    await _service.cancel();
    final ok = await _service.launchGoogleHumSearch();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _errorMessage =
            'Google Sound Search no está instalado en este dispositivo. Usa "Escuchar canción" o "Cantar o decir".';
      });
    }
  }

  @override
  void dispose() {
    _listeningWindowTimer?.cancel();
    _countdownTimer?.cancel();
    _ampSub?.cancel();
    unawaited(_service.cancel());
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

    final headline = _mode == AudioSearchMode.music
        ? 'Acerca el celular a la canción que suena'
        : 'Di el nombre o canta un pedazo de la letra';

    final statusLine = _isListening
        ? (_mode == AudioSearchMode.music
              ? 'Escuchando música real ($_secondsLeft s)...'
              : 'Escuchando tu voz o letra ($_secondsLeft s)...')
        : _isSearching
        ? (_mode == AudioSearchMode.music
              ? 'Analizando huella acústica...'
              : 'Buscando coincidencia por voz y letra...')
        : _results.isNotEmpty
        ? (_recognizedBanner ?? 'Coincidencias encontradas')
        : 'Listo para escuchar';

    final canFinishEarly =
        _mode == AudioSearchMode.voiceOrLyrics || _elapsedSeconds >= 3;

    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.86,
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
              const SizedBox(height: 16),
              // Mode switcher: Escuchar canción (Shazam) | Cantar o decir (Voz + Letra)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: fg.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(chipRadius),
                    border: Border.all(color: fg.withValues(alpha: 0.08)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ModeTabButton(
                          key: const ValueKey('audio-mode-music'),
                          label: 'Escuchar canción',
                          icon: Icons.graphic_eq_rounded,
                          selected: _mode == AudioSearchMode.music,
                          accent: accent,
                          onAccent: onAccent,
                          fg: fg,
                          radius: chipRadius - 2,
                          onTap: () => _switchMode(AudioSearchMode.music),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: _ModeTabButton(
                          key: const ValueKey('audio-mode-voice'),
                          label: 'Cantar o decir',
                          icon: Icons.mic_rounded,
                          selected: _mode == AudioSearchMode.voiceOrLyrics,
                          accent: accent,
                          onAccent: onAccent,
                          fg: fg,
                          radius: chipRadius - 2,
                          onTap: () =>
                              _switchMode(AudioSearchMode.voiceOrLyrics),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  headline,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: fg,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  statusLine,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: mutedFg,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (_isListening || _isSearching)
                SizedBox(
                  key: const ValueKey('hum-waveform-visualizer'),
                  height: 106,
                  width: double.infinity,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: AnimatedBuilder(
                      animation: _waveController,
                      builder: (context, _) => CustomPaint(
                        painter: _NeonWaveformPainter(
                          progress: _waveController.value,
                          amplitude: _isSearching ? 0.35 : _currentAmplitude,
                          primaryColor: accent,
                          secondaryColor: fg.withValues(alpha: 0.36),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_isListening) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: canFinishEarly ? _finishListening : null,
                  icon: Icon(Icons.search_rounded, color: onAccent),
                  label: Text(
                    _mode == AudioSearchMode.music
                        ? (canFinishEarly
                              ? 'Identificar ahora'
                              : 'Escuchando...')
                        : 'Buscar canción',
                    style: TextStyle(
                      color: onAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    disabledBackgroundColor: accent.withValues(alpha: 0.38),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 26,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(chipRadius),
                    ),
                    elevation: 0,
                  ),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: mutedFg, fontSize: 13, height: 1.35),
                  ),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      _results = [];
                      _errorMessage = null;
                    });
                    unawaited(_startListeningCycle());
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
              const SizedBox(height: 10),
              TextButton.icon(
                key: const ValueKey('audio-google-hum-button'),
                onPressed: _openGoogleHum,
                icon: Icon(Icons.music_note_rounded, size: 16, color: mutedFg),
                label: Text(
                  '¿Solo tarareas sin letra? Abrir Google Hum',
                  style: TextStyle(
                    color: mutedFg,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onAccent,
    required this.fg,
    required this.radius,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color accent;
  final Color onAccent;
  final Color fg;
  final double radius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = selected ? onAccent : fg.withValues(alpha: 0.72);
    return Material(
      color: selected ? accent : Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: textColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
    final phase = progress * 2 * math.pi;

    void drawWave({
      required Color color,
      required double strokeWidth,
      required double freq,
      required double speed,
      required double ampScale,
      required double phaseOffset,
    }) {
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      final path = Path();
      const steps = 64;
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = t * size.width;
        final envelope = math.sin(t * math.pi);
        final y =
            midY +
            math.sin((t * freq * math.pi * 2) + (phase * speed) + phaseOffset) *
                (size.height * 0.40 * amplitude * ampScale * envelope);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }

    drawWave(
      color: secondaryColor,
      strokeWidth: 2.0,
      freq: 2.2,
      speed: 1.0,
      ampScale: 0.72,
      phaseOffset: 0.9,
    );
    drawWave(
      color: primaryColor.withValues(alpha: 0.45),
      strokeWidth: 2.4,
      freq: 3.1,
      speed: -1.0,
      ampScale: 0.88,
      phaseOffset: 2.1,
    );
    drawWave(
      color: primaryColor,
      strokeWidth: 3.0,
      freq: 2.6,
      speed: 2.0,
      ampScale: 1.0,
      phaseOffset: 0.0,
    );
  }

  @override
  bool shouldRepaint(covariant _NeonWaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.amplitude != amplitude ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor;
}

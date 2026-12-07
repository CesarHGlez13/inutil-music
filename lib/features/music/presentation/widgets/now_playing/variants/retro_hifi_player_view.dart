import 'package:flutter/material.dart';

import '../../../../../../core/platform/app_platform.dart';
import '../../../../../../core/theme/theme_builder.dart';
import '../../source_image.dart';
import '../themed_now_playing_host.dart';

/// Retro Hi-Fi: a spinning vinyl record, amber glow, monospace metadata and
/// beveled hardware-style transport buttons. Nostalgic, tactile, rich.
class RetroHiFiPlayerView extends StatefulWidget {
  const RetroHiFiPlayerView({required this.data, super.key});

  final NowPlayingViewData data;

  @override
  State<RetroHiFiPlayerView> createState() => _RetroHiFiPlayerViewState();
}

class _RetroHiFiPlayerViewState extends State<RetroHiFiPlayerView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    // Gate the infinite ticker out of widget tests so pumpAndSettle() can
    // settle; on device the vinyl spins whenever audio is playing.
    if (widget.data.isPlaying && !AppPlatform.isFlutterTest) _spin.repeat();
  }

  @override
  void didUpdateWidget(covariant RetroHiFiPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data.isPlaying && !_spin.isAnimating && !AppPlatform.isFlutterTest) {
      _spin.repeat();
    } else if (!widget.data.isPlaying && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = structureTokensOf(context);
    final d = widget.data;
    final progress = _progress(d);
    final mono = t.monoFonts
        ? TextStyle(fontFamily: 'monospace')
        : const TextStyle();
    return ColoredBox(
      color: t.scaffold,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [t.scaffold, t.surface, t.scaffold],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const SizedBox(height: 8),
                if (d.onCollapse != null)
                  IconButton(
                    onPressed: d.onCollapse,
                    icon: Icon(Icons.keyboard_arrow_down_rounded, color: t.textSecondary),
                  ),
                const SizedBox(height: 8),
                // Spinning vinyl with grooves.
                RotationTransition(
                  turns: _spin,
                  child: Container(
                    width: 220,
                    height: 220,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        colors: [Color(0xFF1A1A1A), Color(0xFF0A0A0A), Color(0xFF1A1A1A)],
                        stops: [0.0, 0.7, 1.0],
                      ),
                      boxShadow: [
                        BoxShadow(color: t.accent.withValues(alpha: 0.25), blurRadius: 30),
                      ],
                    ),
                    child: ClipOval(
                      child: d.artworkUrl != null && d.artworkUrl!.isNotEmpty
                          ? SourceImage(
                              source: d.artworkUrl,
                              fallback: const SizedBox.shrink(),
                              fit: BoxFit.cover,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                // Beveled metal panel with the metadata.
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(t.cardRadius),
                    border: Border.all(color: t.accent.withValues(alpha: 0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'NOW PLAYING',
                        style: mono.copyWith(
                          color: t.accent,
                          fontSize: 10,
                          letterSpacing: 3,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        d.titleText,
                        style: mono.copyWith(
                          color: t.textPrimary,
                          fontSize: 18 * t.typographyScale,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        d.artistText,
                        style: mono.copyWith(color: t.textSecondary, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if ((d.snapshot.album ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          d.snapshot.album!,
                          style: mono.copyWith(color: t.textSecondary, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                _RetroProgress(
                  progress: progress,
                  duration: d.snapshot.duration ?? Duration.zero,
                  onSeek: d.onSeek,
                  accent: t.accent,
                  track: t.surface,
                ),
                const SizedBox(height: 16),
                // Hardware transport: beveled rectangular buttons.
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _HardwareButton(label: '◀◀', onTap: d.onPrevious, tokens: t),
                    _HardwareButton(
                      label: d.isPlaying ? '❚' : '▶',
                      onTap: d.onTogglePlayPause,
                      tokens: t,
                      primary: true,
                    ),
                    _HardwareButton(label: '▶▶', onTap: d.onNext, tokens: t),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HardwareButton extends StatelessWidget {
  const _HardwareButton({required this.label, required this.onTap, required this.tokens, this.primary = false});
  final String label;
  final VoidCallback onTap;
  final dynamic tokens;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final Color accent = tokens.accent as Color;
    final Color surface = tokens.surface as Color;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: primary ? 84 : 64,
        height: 48,
        decoration: BoxDecoration(
          color: primary ? accent : surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: primary
                ? [Colors.white.withValues(alpha: 0.25), Colors.transparent]
                : [Colors.white.withValues(alpha: 0.08), Colors.transparent],
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: primary ? tokens.scaffold as Color : tokens.textPrimary as Color,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

class _RetroProgress extends StatelessWidget {
  const _RetroProgress({required this.progress, required this.duration, required this.onSeek, required this.accent, required this.track});
  final double progress;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color accent;
  final Color track;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => onSeek(duration * (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0)),
        child: SizedBox(
          height: 16,
          child: Center(
            child: Container(
              height: 4,
              decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(2)),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: progress,
                child: Container(decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2))),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _progress(NowPlayingViewData data) {
  final d = data.snapshot.duration;
  if (d == null || d == Duration.zero) return 0;
  return (data.snapshot.position.inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0);
}

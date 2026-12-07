import 'package:flutter/material.dart';

import '../../../../../../core/theme/theme_builder.dart';
import '../../source_image.dart';
import '../themed_now_playing_host.dart';

/// iX CALM 2026: soft carbon, calm lavender, big rounded cover, one thin
/// progress line and soft controls. Deep immersion, zero noise.
class IxCalmPlayerView extends StatelessWidget {
  const IxCalmPlayerView({required this.data, super.key});

  final NowPlayingViewData data;

  @override
  Widget build(BuildContext context) {
    final t = structureTokensOf(context);
    final progress = _progress(data);
    return ColoredBox(
      color: t.scaffold,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              if (data.onCollapse != null)
                IconButton(
                  key: const ValueKey('ix-calm-collapse'),
                  onPressed: data.onCollapse,
                  icon: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: t.textSecondary,
                  ),
                ),
              const SizedBox(height: 12),
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(t.cardRadius),
                  child: _Cover(data: data, surface: t.surface),
                ),
              ),
              const SizedBox(height: 28),
              Text(
                data.titleText,
                style: TextStyle(
                  color: t.textPrimary,
                  fontSize: 26 * t.typographyScale,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              Text(
                data.artistText,
                style: TextStyle(color: t.textSecondary, fontSize: 15),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 24),
              _ThinProgress(
                progress: progress,
                duration: data.snapshot.duration ?? Duration.zero,
                onSeek: data.onSeek,
                accent: t.accent,
                track: t.surface,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  _CalmControl(
                    icon: Icons.skip_previous_rounded,
                    onTap: data.onPrevious,
                    color: t.textPrimary,
                  ),
                  const Spacer(),
                  GestureDetector(
                    key: const ValueKey('ix-calm-play'),
                    onTap: data.onTogglePlayPause,
                    child: Container(
                      width: t.controlSize,
                      height: t.controlSize,
                      decoration: BoxDecoration(
                        color: t.accent,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        data.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: t.scaffold,
                        size: 34,
                      ),
                    ),
                  ),
                  const Spacer(),
                  _CalmControl(
                    icon: Icons.skip_next_rounded,
                    onTap: data.onNext,
                    color: t.textPrimary,
                  ),
                ],
              ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalmControl extends StatelessWidget {
  const _CalmControl({
    required this.icon,
    required this.onTap,
    required this.color,
  });
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  @override
  Widget build(BuildContext context) =>
      GestureDetector(onTap: onTap, child: Icon(icon, size: 30, color: color));
}

class _Cover extends StatelessWidget {
  const _Cover({required this.data, required this.surface});
  final NowPlayingViewData data;
  final Color surface;
  @override
  Widget build(BuildContext context) {
    final url = data.artworkUrl;
    if (url == null || url.isEmpty) return ColoredBox(color: surface);
    return SourceImage(
      source: url,
      fallback: ColoredBox(color: surface),
      fit: BoxFit.cover,
    );
  }
}

double _progress(NowPlayingViewData data) {
  final d = data.snapshot.duration;
  if (d == null || d == Duration.zero) return 0;
  return (data.snapshot.position.inMilliseconds / d.inMilliseconds).clamp(
    0.0,
    1.0,
  );
}

/// One-pixel-style seekable progress line shared by calm variants.
class ThinProgress extends StatelessWidget {
  const ThinProgress({
    required this.progress,
    required this.duration,
    required this.onSeek,
    required this.accent,
    required this.track,
    this.height = 2,
    super.key,
  });
  final double progress;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color accent;
  final Color track;
  final double height;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final ratio = (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
          onSeek(duration * ratio);
        },
        child: SizedBox(
          height: height < 12 ? 12 : height,
          child: Center(
            child: Container(
              height: height,
              decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(height)),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: progress,
                child: Container(
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(height),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThinProgress extends StatelessWidget {
  const _ThinProgress({
    required this.progress,
    required this.duration,
    required this.onSeek,
    required this.accent,
    required this.track,
  });
  final double progress;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color accent;
  final Color track;
  @override
  Widget build(BuildContext context) => ThinProgress(
    progress: progress,
    duration: duration,
    onSeek: onSeek,
    accent: accent,
    track: track,
  );
}

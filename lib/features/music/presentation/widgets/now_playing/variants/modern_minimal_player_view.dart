import 'package:flutter/material.dart';

import '../../../../../../core/theme/theme_builder.dart';
import '../../source_image.dart';
import '../themed_now_playing_host.dart';

/// Minimal/modern: typographic focus, small-radius cover, hairline controls
/// and a dynamic cyan accent. High density of type, low density of chrome.
class ModernMinimalPlayerView extends StatelessWidget {
  const ModernMinimalPlayerView({required this.data, super.key});

  final NowPlayingViewData data;

  @override
  Widget build(BuildContext context) {
    final t = structureTokensOf(context);
    final progress = _progress(data);
    return ColoredBox(
      color: t.scaffold,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              if (data.onCollapse != null)
                IconButton(
                  onPressed: data.onCollapse,
                  icon: Icon(Icons.close_rounded, color: t.textSecondary),
                ),
              const Spacer(),
              ClipRRect(
                borderRadius: BorderRadius.circular(t.cardRadius),
                child: SizedBox(
                  width: 96,
                  height: 96,
                  child: _Cover(data: data, surface: t.surface),
                ),
              ),
              const SizedBox(height: 28),
              Text(
                data.titleText,
                style: TextStyle(
                  color: t.textPrimary,
                  fontSize: 40 * t.typographyScale,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                  letterSpacing: -1.5,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              Text(
                data.artistText.toUpperCase(),
                style: TextStyle(
                  color: t.accent,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                ),
              ),
              const SizedBox(height: 32),
              _HairlineProgress(
                progress: progress,
                duration: data.snapshot.duration ?? Duration.zero,
                onSeek: data.onSeek,
                accent: t.accent,
                track: t.surface,
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _TextControl(label: 'PREV', onTap: data.onPrevious, color: t.textPrimary),
                  _TextControl(label: data.isPlaying ? 'PAUSE' : 'PLAY', onTap: data.onTogglePlayPause, color: t.accent, big: true),
                  _TextControl(label: 'NEXT', onTap: data.onNext, color: t.textPrimary),
                ],
              ),
              const Spacer(),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextControl extends StatelessWidget {
  const _TextControl({required this.label, required this.onTap, required this.color, this.big = false});
  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool big;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: big ? 16 : 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 2,
        ),
      ),
    ),
  );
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
  return (data.snapshot.position.inMilliseconds / d.inMilliseconds).clamp(0.0, 1.0);
}

class _HairlineProgress extends StatelessWidget {
  const _HairlineProgress({required this.progress, required this.duration, required this.onSeek, required this.accent, required this.track});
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
              height: 1,
              color: track,
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: progress,
                child: Container(color: accent),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

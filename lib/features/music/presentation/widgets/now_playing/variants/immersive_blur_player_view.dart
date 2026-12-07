import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../../../../core/theme/theme_builder.dart';
import '../../source_image.dart';
import '../themed_now_playing_host.dart';

/// Immersive: the artwork itself becomes the background (full-bleed, heavy
/// blur + dark scrim) and clean white controls float centered on top.
class ImmersiveBlurPlayerView extends StatelessWidget {
  const ImmersiveBlurPlayerView({required this.data, super.key});

  final NowPlayingViewData data;

  @override
  Widget build(BuildContext context) {
    final t = structureTokensOf(context);
    final progress = _progress(data);
    final url = data.artworkUrl;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (url != null && url.isNotEmpty)
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 48, sigmaY: 48),
            child: SourceImage(
              source: url,
              fallback: ColoredBox(color: t.scaffold),
              fit: BoxFit.cover,
            ),
          )
        else
          ColoredBox(color: t.scaffold),
        ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              children: [
                const SizedBox(height: 8),
                if (data.onCollapse != null)
                  IconButton(
                    onPressed: data.onCollapse,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white),
                  ),
                const Spacer(),
                ClipOval(
                  child: SizedBox(
                    width: 120,
                    height: 120,
                    child: _Cover(data: data, surface: t.surface),
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  data.titleText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: t.textPrimary,
                    fontSize: 24 * t.typographyScale,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                Text(
                  data.artistText,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.textSecondary, fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 28),
                _ImmersiveProgress(
                  progress: progress,
                  duration: data.snapshot.duration ?? Duration.zero,
                  onSeek: data.onSeek,
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _RoundControl(icon: Icons.skip_previous_rounded, onTap: data.onPrevious),
                    const SizedBox(width: 36),
                    GestureDetector(
                      key: const ValueKey('immersive-play'),
                      onTap: data.onTogglePlayPause,
                      child: Container(
                        width: t.controlSize,
                        height: t.controlSize,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                        child: Icon(
                          data.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.black,
                          size: 40,
                        ),
                      ),
                    ),
                    const SizedBox(width: 36),
                    _RoundControl(icon: Icons.skip_next_rounded, onTap: data.onNext),
                  ],
                ),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundControl extends StatelessWidget {
  const _RoundControl({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Icon(icon, size: 34, color: Colors.white),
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

class _ImmersiveProgress extends StatelessWidget {
  const _ImmersiveProgress({required this.progress, required this.duration, required this.onSeek});
  final double progress;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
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
              height: 3,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(3)),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: progress,
                child: Container(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(3))),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

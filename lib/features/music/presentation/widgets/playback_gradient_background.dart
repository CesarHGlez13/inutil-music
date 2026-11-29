import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import 'app_background_photo.dart';
import 'reflected_artwork_image.dart';
import 'source_image.dart';
import 'track_change_transition.dart';

/// Neutral background used by the browsing tabs. Artwork belongs to the player
/// surface and should not tint navigation screens behind their content cards.
class BrowsingTabBackground extends ConsumerWidget {
  const BrowsingTabBackground({required this.showCustomPhoto, super.key});

  final bool showCustomPhoto;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photoPath = showCustomPhoto
        ? ref.watch(
            settingsControllerProvider.select(
              (settings) => settings.value?.appBackgroundPath,
            ),
          )
        : null;
    final colors = Theme.of(context).colorScheme;
    final isDark = colors.brightness == Brightness.dark;
    final visualTheme = appVisualThemeFor(context);
    if (photoPath != null) {
      return Stack(
        key: const ValueKey('browsing-tab-background-photo'),
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: isDark ? visualTheme.scaffoldDark : colors.surface,
          ),
          AppBackgroundPhoto(
            path: photoPath,
            scrim: isDark
                ? const Color(0x7A000000)
                : const Color(0xA6FFFFFF),
          ),
        ],
      );
    }
    if (isDark) {
      return ColoredBox(
        key: const ValueKey('browsing-tab-background-surface'),
        color: visualTheme.scaffoldDark,
      );
    }
    return DecoratedBox(
      key: const ValueKey('browsing-tab-background-surface'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surface, colors.surfaceContainerLowest],
        ),
      ),
      child: ColoredBox(color: AppColors.tabBackgroundOverlayFor(context)),
    );
  }
}

class PlayerPlaybackGradientBackground extends ConsumerWidget {
  const PlayerPlaybackGradientBackground({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artwork = ref.watch(playbackArtworkProvider);
    return PlaybackArtworkBackdrop(
      source: artwork.source,
      fallbackSource: artwork.fallback,
    );
  }
}

/// Shared artwork background for playback surfaces. Full-bleed covers use a
/// retained reflection with progressive blur; other surfaces use the same
/// photographic blur, with a small decode available to menus.
class PlaybackArtworkBackdrop extends StatelessWidget {
  const PlaybackArtworkBackdrop({
    required this.source,
    this.fallbackSource,
    this.cacheWidth = 1280,
    this.additionalScrimAlpha = 0,
    this.animateTrackChanges = true,
    this.reflectionArtworkRect,
    super.key,
  });

  final String? source;
  final String? fallbackSource;
  final int cacheWidth;
  final double additionalScrimAlpha;
  final bool animateTrackChanges;

  /// The foreground cover's unanimated square, in this backdrop's coordinates.
  /// Matching its crop lets the lower edge continue into a vertical reflection.
  final Rect? reflectionArtworkRect;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _AnimatedPlaybackArtwork(
            source: source,
            fallbackSource: fallbackSource,
            cacheWidth: cacheWidth,
            scale: 1.28,
            fallback: const _PlayerBackgroundFallback(),
            animateTrackChanges: animateTrackChanges,
            reflectionArtworkRect: reflectionArtworkRect,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: playerPlaybackOverlayGradient(
                context,
                reflected: reflectionArtworkRect != null,
              ),
            ),
          ),
          if (additionalScrimAlpha > 0)
            ColoredBox(
              color: Colors.black.withValues(alpha: additionalScrimAlpha),
            ),
        ],
      ),
    );
  }
}

/// Shared overlay for playback surfaces. Keep the artwork visible beneath the
/// controls; the foreground artwork handles its own transparent edge fade.
List<Color> playerPlaybackOverlayColors(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  if (isDark) {
    return AppPlatform.isDesktop
        ? const [
            Color(0xC0101712),
            Color(0xC8080D0A),
            Color(0xD0070B08),
            Color(0xD8080C09),
          ]
        : const [
            Color(0x78101712),
            Color(0x84080D0A),
            Color(0x90070B08),
            Color(0x9C080C09),
          ];
  }

  return AppPlatform.isDesktop
      ? const [
          Color(0xC8FFFFFF),
          Color(0xD8F5F8F6),
          Color(0xEAF5F8F6),
          Color(0xF4F5F8F6),
        ]
      : const [
          Color(0xAFFFFFFF),
          Color(0xC8F5F8F6),
          Color(0xE2F5F8F6),
          Color(0xEEF5F8F6),
        ];
}

LinearGradient playerPlaybackOverlayGradient(
  BuildContext context, {
  bool reflected = false,
}) {
  final colors = playerPlaybackOverlayColors(context);
  final opacity = Theme.of(context).brightness == Brightness.dark ? 0.82 : 0.94;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: reflected
        ? colors
              .map((color) => color.withValues(alpha: color.a * opacity))
              .toList(growable: false)
        : colors,
    stops: const [0, 0.38, 0.72, 1],
  );
}

/// Keeps each AnimatedSwitcher child unique even when a song is selected again
/// while the previous artwork transition is still running. Reusing the raw
/// thumbnail URL as the key can leave an outgoing and incoming child with the
/// same key, which triggers Flutter's duplicate-key assertion during rapid
/// playback changes.
class _AnimatedPlaybackArtwork extends StatefulWidget {
  const _AnimatedPlaybackArtwork({
    required this.source,
    required this.scale,
    required this.fallback,
    required this.fallbackSource,
    required this.cacheWidth,
    required this.animateTrackChanges,
    required this.reflectionArtworkRect,
  });

  final String? source;
  final String? fallbackSource;
  final int cacheWidth;
  final double scale;
  final Widget fallback;
  final bool animateTrackChanges;
  final Rect? reflectionArtworkRect;

  @override
  State<_AnimatedPlaybackArtwork> createState() =>
      _AnimatedPlaybackArtworkState();
}

class _AnimatedPlaybackArtworkState extends State<_AnimatedPlaybackArtwork> {
  String? _lastSource;
  int _transitionId = 0;

  @override
  void initState() {
    super.initState();
    _lastSource = widget.source;
  }

  @override
  void didUpdateWidget(covariant _AnimatedPlaybackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lastSource != widget.source) {
      _lastSource = widget.source;
      _transitionId += 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    Widget background = widget.fallback;
    if (source != null && source.isNotEmpty) {
      final hasSharpReflection = widget.reflectionArtworkRect != null;
      // Non-reflected surfaces sit under a radius-44 Gaussian blur, so decoding
      // above 256 px wastes texture memory and fragment fill rate with zero
      // visible sharpness gain.
      final effectiveCacheWidth = hasSharpReflection
          ? widget.cacheWidth
          : math.min(widget.cacheWidth, 256);
      final image = _PlaybackBackgroundImage(
        source: source,
        fallbackSource: widget.fallbackSource,
        cacheWidth: effectiveCacheWidth,
        fallback: widget.fallback,
        reflectionArtworkRect: widget.reflectionArtworkRect,
        filterQuality: hasSharpReflection
            ? FilterQuality.medium
            : FilterQuality.low,
      );
      background = ClipRect(
        child: hasSharpReflection
            ? image
            : ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 44, sigmaY: 44),
                child: Transform.scale(scale: widget.scale, child: image),
              ),
      );
    }
    final artwork = SizedBox.expand(
      // The id changes only when the source changes, but remains unique if
      // the same source is selected again before the previous animation
      // has completed.
      key: ValueKey(_transitionId),
      child: background,
    );
    if (!widget.animateTrackChanges) {
      return artwork;
    }

    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 520);
    return AnimatedSwitcher(
      key: const ValueKey('player-background-track-transition'),
      duration: duration,
      reverseDuration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: <Widget>[...previousChildren, ?currentChild],
      ),
      transitionBuilder: noDimmingFadeTransitionBuilder,
      child: artwork,
    );
  }
}

class _PlaybackBackgroundImage extends StatelessWidget {
  const _PlaybackBackgroundImage({
    required this.source,
    required this.fallback,
    required this.fallbackSource,
    required this.cacheWidth,
    required this.reflectionArtworkRect,
    this.filterQuality = FilterQuality.medium,
  });

  final String source;
  final String? fallbackSource;
  final int cacheWidth;
  final Widget fallback;
  final Rect? reflectionArtworkRect;
  final FilterQuality filterQuality;

  @override
  Widget build(BuildContext context) {
    final reflectionRect = reflectionArtworkRect;
    return SourceImage(
      source: source,
      fallbackSource: fallbackSource,
      cacheWidth: cacheWidth,
      filterQuality: filterQuality,
      fit: BoxFit.cover,
      fallback: fallback,
      imageBuilder: reflectionRect == null
          ? null
          : (context, image) => ProgressiveReflectedArtworkImage(
              image: image.image!,
              artworkRect: reflectionRect,
              filterQuality: image.filterQuality,
            ),
    );
  }
}

class _PlayerBackgroundFallback extends StatelessWidget {
  const _PlayerBackgroundFallback();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF111611), Color(0xFF070907), Color(0xFF030403)]
              : const [Color(0xFFE5F2E9), Color(0xFFF5F8F6), Colors.white],
        ),
      ),
    );
  }
}

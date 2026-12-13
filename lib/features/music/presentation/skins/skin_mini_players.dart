import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../widgets/inutil_connect_sheet.dart';
import 'apple_sf_icons.dart';
import 'skin_data_bridge.dart';

/// Faithful per-app Mini-Player wired directly to [playerControllerProvider].
class SkinnedMiniPlayer extends ConsumerWidget {
  const SkinnedMiniPlayer({
    required this.skin,
    required this.onTapOpenPlayer,
    this.artworkKey,
    this.compactApple = false,
    super.key,
  });

  final AppInterfaceTheme skin;
  final VoidCallback onTapOpenPlayer;

  /// Key attached to the Apple Music mini cover for the morph transition.
  final Key? artworkKey;

  /// Renders the compact iOS 26 scroll-collapsed mini-player capsule (no outer
  /// horizontal padding, single play/pause action) so it sits cleanly between
  /// the circular active-tab pill and the circular Search button.
  final bool compactApple;

  static double heightFor(AppInterfaceTheme skin) => switch (skin) {
    AppInterfaceTheme.appleMusic => 52,
    AppInterfaceTheme.tidal => 64,
    AppInterfaceTheme.youtubeMusic => 58,
    AppInterfaceTheme.original => 68,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = ref.watch(
      playerControllerProvider.select((async) {
        final s = async.asData?.value;
        if (s == null) return null;
        return (
          title: s.title?.trim() ?? '',
          artist: s.artist?.trim() ?? '',
          thumbnailUrl: s.thumbnailUrl,
          isPlaying: s.wantsToPlay,
        );
      }),
    );
    if (meta == null || meta.title.isEmpty) {
      return const SizedBox.shrink();
    }
    final artwork = ref.watch(playbackArtworkProvider);
    final coverSource = artwork.source ?? meta.thumbnailUrl;
    final coverAccent = coverSource != null && coverSource.trim().isNotEmpty
        ? ref.watch(artworkProgressColorProvider(coverSource)).asData?.value
        : null;
    final isPlaying = meta.isPlaying;
    final title = meta.title;
    final artist = meta.artist;
    final player = ref.read(playerControllerProvider.notifier);

    return switch (skin) {
      AppInterfaceTheme.appleMusic => _buildAppleMusic(
        context: context,
        coverSource: coverSource,
        fallback: artwork.fallback,
        title: title,
        artist: artist,
        isPlaying: isPlaying,
        artworkKey: artworkKey,
        compact: compactApple,
        onToggle: () {
          HapticFeedback.lightImpact();
          unawaited(player.togglePlayPause());
        },
        onNext: () {
          HapticFeedback.selectionClick();
          unawaited(player.playNext());
        },
      ),
      AppInterfaceTheme.tidal => _buildTidal(
        coverSource: coverSource,
        fallback: artwork.fallback,
        title: title,
        artist: artist,
        isPlaying: isPlaying,
        onToggle: () {
          HapticFeedback.lightImpact();
          unawaited(player.togglePlayPause());
        },
        onNext: () {
          HapticFeedback.selectionClick();
          unawaited(player.playNext());
        },
      ),
      AppInterfaceTheme.youtubeMusic => _buildYouTubeMusic(
        context: context,
        coverSource: coverSource,
        fallback: artwork.fallback,
        coverAccent: coverAccent,
        title: title,
        artist: artist,
        isPlaying: isPlaying,
        onToggle: () {
          HapticFeedback.lightImpact();
          unawaited(player.togglePlayPause());
        },
        onNext: () {
          HapticFeedback.selectionClick();
          unawaited(player.playNext());
        },
        onPrevious: () {
          HapticFeedback.selectionClick();
          unawaited(player.playPrevious());
        },
      ),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };
  }

  // Official Apple Music iOS 26 Liquid Glass floating mini-player capsule:
  // 2-line title + artist, crisp specular rim, tight iOS pause & fast-forward
  // controls. When [compact] is true it fits inside the scroll-collapsed row.
  Widget _buildAppleMusic({
    required BuildContext context,
    required String? coverSource,
    required String? fallback,
    required String title,
    required String artist,
    required bool isPlaying,
    required bool compact,
    required VoidCallback onToggle,
    required VoidCallback onNext,
    Key? artworkKey,
  }) {
    final palette = AppleMusicPalette.of(context);
    final height = compact ? 50.0 : heightFor(AppInterfaceTheme.appleMusic);
    final coverSize = compact ? 34.0 : 36.0;
    final capsule = GestureDetector(
      key: ValueKey(
        compact ? 'skin-mini-apple-music-compact' : 'skin-mini-apple-music',
      ),
      onTap: onTapOpenPlayer,
      child: AppleLiquidGlassSurface(
        height: height,
        borderRadius: 26,
        padding: EdgeInsets.fromLTRB(compact ? 8 : 10, 0, compact ? 10 : 14, 0),
        child: Row(
          children: [
            SkinArtwork(
              key: artworkKey,
              source: coverSource,
              fallbackSource: fallback,
              width: coverSize,
              height: coverSize,
              borderRadius: 7,
              cacheWidth: 160,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: compact ? 13 : 14,
                      fontWeight: FontWeight.w600,
                      height: 1.15,
                      letterSpacing: -0.22,
                    ),
                  ),
                  if (artist.isNotEmpty)
                    Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.onSurface.withValues(
                          alpha: palette.isDark ? 0.70 : 0.62,
                        ),
                        fontSize: compact ? 11.5 : 12.5,
                        fontWeight: FontWeight.w400,
                        height: 1.15,
                        letterSpacing: -0.1,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              child: SizedBox(
                width: 34,
                height: 36,
                child: Center(
                  child: isPlaying
                      ? ApplePauseFillIcon(
                          color: palette.onSurface,
                          size: compact ? 20 : 22,
                        )
                      : ApplePlayFillIcon(
                          color: palette.onSurface,
                          size: compact ? 20 : 22,
                        ),
                ),
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onNext,
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: AppleForwardFillIcon(
                      color: palette.onSurface,
                      height: 17,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (compact) {
      return capsule;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: capsule,
    );
  }

  // Exact match to yyan115/tidal-app (OpenTune):
  // Dark bordered card with subtle bottom progress hairline, white play + next.
  Widget _buildTidal({
    required String? coverSource,
    required String? fallback,
    required String title,
    required String artist,
    required bool isPlaying,
    required VoidCallback onToggle,
    required VoidCallback onNext,
  }) {
    return Padding(
      key: const ValueKey('skin-mini-tidal'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: GestureDetector(
        onTap: onTapOpenPlayer,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: heightFor(AppInterfaceTheme.tidal),
            decoration: BoxDecoration(
              color: const Color(0xFF131317),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF2A2A31)),
            ),
            child: Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        SkinArtwork(
                          source: coverSource,
                          fallbackSource: fallback,
                          width: 42,
                          height: 42,
                          borderRadius: 6,
                          cacheWidth: 160,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (artist.isNotEmpty)
                                Text(
                                  artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF8C8D96),
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: onToggle,
                          icon: Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                        IconButton(
                          onPressed: onNext,
                          icon: const Icon(
                            Icons.skip_next_rounded,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const _SkinMiniProgressLine(minHeight: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Official 2026 YouTube Music full-width artwork-tinted mini-player:
  // subtle dynamic tint from the active cover, horizontal swipe to skip track,
  // Cast + Play/Pause controls, and 2dp white bottom progress hairline.
  Widget _buildYouTubeMusic({
    required BuildContext context,
    required String? coverSource,
    required String? fallback,
    required Color? coverAccent,
    required String title,
    required String artist,
    required bool isPlaying,
    required VoidCallback onToggle,
    required VoidCallback onNext,
    required VoidCallback onPrevious,
  }) {
    final bgTint = coverAccent != null
        ? Color.lerp(const Color(0xFF1E1E1E), coverAccent, 0.16)!
        : const Color(0xFF1E1E1E);
    return GestureDetector(
      key: const ValueKey('skin-mini-youtube-music'),
      onTap: onTapOpenPlayer,
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v < -220) {
          onNext();
        } else if (v > 220) {
          onPrevious();
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        height: heightFor(AppInterfaceTheme.youtubeMusic),
        color: bgTint,
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    SkinArtwork(
                      source: coverSource,
                      fallbackSource: fallback,
                      width: 42,
                      height: 42,
                      borderRadius: 3,
                      cacheWidth: 160,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (artist.isNotEmpty)
                            Text(
                              artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFB3B3B3),
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        unawaited(InutilConnectSheet.show(context));
                      },
                      tooltip: skinStringsOf(
                        context,
                      ).choose('Dispositivos', 'Devices'),
                      icon: const Icon(
                        Icons.cast_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                    IconButton(
                      onPressed: onToggle,
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const _SkinMiniProgressLine(minHeight: 1.8),
          ],
        ),
      ),
    );
  }
}

/// Isolated progress hairline so position ticks repaint ONLY this 2px indicator
/// without rebuilding mini-player artwork, titles, or layout.
class _SkinMiniProgressLine extends ConsumerWidget {
  const _SkinMiniProgressLine({required this.minHeight});

  final double minHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(
      playerControllerProvider.select((async) {
        final s = async.asData?.value;
        final durMs = s?.duration?.inMilliseconds ?? 0;
        if (s == null || durMs <= 0) return 0.0;
        return (s.position.inMilliseconds / durMs).clamp(0.0, 1.0);
      }),
    );
    return LinearProgressIndicator(
      value: progress,
      minHeight: minHeight,
      backgroundColor: Colors.white12,
      valueColor: const AlwaysStoppedAnimation(Colors.white),
    );
  }
}

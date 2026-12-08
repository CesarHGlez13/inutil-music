import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../widgets/inutil_audio_effects_sheet.dart';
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
    AppInterfaceTheme.appleMusic => 56,
    AppInterfaceTheme.tidal => 64,
    AppInterfaceTheme.spotify => 58,
    AppInterfaceTheme.youtubeMusic => 58,
    AppInterfaceTheme.original => 68,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(playerControllerProvider).asData?.value;
    if (snapshot == null || (snapshot.title?.trim().isEmpty ?? true)) {
      return const SizedBox.shrink();
    }
    final artwork = ref.watch(playbackArtworkProvider);
    final coverSource = artwork.source ?? snapshot.thumbnailUrl;
    final coverAccent = coverSource != null && coverSource.trim().isNotEmpty
        ? ref.watch(artworkProgressColorProvider(coverSource)).asData?.value
        : null;
    final savedTrack = ref.watch(playbackLocalTrackProvider);
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) =>
            (snapshot.trackId != null && ids.contains(snapshot.trackId)) ||
            (savedTrack != null && ids.contains(savedTrack.id)),
      ),
    );
    final durationMs = snapshot.duration?.inMilliseconds ?? 0;
    final positionMs = snapshot.position.inMilliseconds;
    final progress = durationMs > 0
        ? (positionMs / durationMs).clamp(0.0, 1.0)
        : 0.0;
    final isPlaying = snapshot.wantsToPlay;
    final title = snapshot.title?.trim() ?? '';
    final artist = snapshot.artist?.trim() ?? '';
    final player = ref.read(playerControllerProvider.notifier);

    return switch (skin) {
      AppInterfaceTheme.appleMusic => _buildAppleMusic(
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
        progress: progress,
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
      AppInterfaceTheme.spotify => _buildSpotify(
        coverSource: coverSource,
        fallback: artwork.fallback,
        coverAccent: coverAccent,
        title: title,
        artist: artist,
        progress: progress,
        isPlaying: isPlaying,
        isFavorite: isFavorite,
        onToggleFavorite: () {
          HapticFeedback.selectionClick();
          unawaited(player.toggleCurrentFavorite());
        },
        onToggle: () {
          HapticFeedback.lightImpact();
          unawaited(player.togglePlayPause());
        },
      ),
      AppInterfaceTheme.youtubeMusic => _buildYouTubeMusic(
        context: context,
        coverSource: coverSource,
        fallback: artwork.fallback,
        title: title,
        artist: artist,
        progress: progress,
        isPlaying: isPlaying,
        onToggle: () {
          HapticFeedback.lightImpact();
          unawaited(player.togglePlayPause());
        },
      ),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };
  }

  // Official Apple Music iOS 26 Liquid Glass floating mini-player capsule:
  // 2-line title + artist, crisp specular rim, tight iOS pause & fast-forward
  // controls. When [compact] is true it fits inside the scroll-collapsed row.
  Widget _buildAppleMusic({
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
    final height = compact ? 52.0 : heightFor(AppInterfaceTheme.appleMusic);
    final coverSize = compact ? 36.0 : 40.0;
    final capsule = GestureDetector(
      key: ValueKey(
        compact ? 'skin-mini-apple-music-compact' : 'skin-mini-apple-music',
      ),
      onTap: onTapOpenPlayer,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            height: height,
            padding: EdgeInsets.fromLTRB(
              compact ? 8 : 10,
              0,
              compact ? 6 : 8,
              0,
            ),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF3A3A3E).withValues(alpha: 0.78),
                  const Color(0xFF242427).withValues(alpha: 0.85),
                ],
              ),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
                width: 0.85,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.38),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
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
                          color: Colors.white,
                          fontSize: compact ? 13.5 : 14.5,
                          fontWeight: FontWeight.w600,
                          height: 1.15,
                          letterSpacing: -0.15,
                        ),
                      ),
                      if (artist.isNotEmpty)
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.68),
                            fontSize: compact ? 11.5 : 12.5,
                            fontWeight: FontWeight.w400,
                            height: 1.15,
                            letterSpacing: -0.1,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onToggle,
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: compact ? 24 : 27,
                    ),
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 2),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onNext,
                    child: const SizedBox(
                      width: 36,
                      height: 36,
                      child: Icon(
                        Icons.fast_forward_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    if (compact) {
      return capsule;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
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
    required double progress,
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
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 2,
                  backgroundColor: Colors.white12,
                  valueColor: const AlwaysStoppedAnimation(Colors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Spotify color-tinted compact floating bar
  Widget _buildSpotify({
    required String? coverSource,
    required String? fallback,
    required Color? coverAccent,
    required String title,
    required String artist,
    required double progress,
    required bool isPlaying,
    required bool isFavorite,
    required VoidCallback onToggleFavorite,
    required VoidCallback onToggle,
  }) {
    final tint = Color.lerp(
      const Color(0xFF2A2A2A),
      coverAccent ?? const Color(0xFF1E3A2F),
      0.48,
    )!;
    return Padding(
      key: const ValueKey('skin-mini-spotify'),
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: GestureDetector(
        onTap: onTapOpenPlayer,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: heightFor(AppInterfaceTheme.spotify),
            color: tint,
            child: Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        SkinArtwork(
                          source: coverSource,
                          fallbackSource: fallback,
                          width: 42,
                          height: 42,
                          borderRadius: 5,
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
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (artist.isNotEmpty)
                                Text(
                                  artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFD0D0D0),
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: onToggleFavorite,
                          icon: Icon(
                            isFavorite
                                ? Icons.check_circle_rounded
                                : Icons.add_circle_outline_rounded,
                            color: isFavorite
                                ? const Color(0xFF1ED760)
                                : Colors.white70,
                            size: 22,
                          ),
                        ),
                        IconButton(
                          onPressed: onToggle,
                          icon: Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // YouTube Music full-width docked bar
  Widget _buildYouTubeMusic({
    required BuildContext context,
    required String? coverSource,
    required String? fallback,
    required String title,
    required String artist,
    required double progress,
    required bool isPlaying,
    required VoidCallback onToggle,
  }) {
    return GestureDetector(
      key: const ValueKey('skin-mini-youtube-music'),
      onTap: onTapOpenPlayer,
      child: Container(
        height: heightFor(AppInterfaceTheme.youtubeMusic),
        color: const Color(0xFF212121),
        child: Column(
          children: [
            LinearProgressIndicator(
              value: progress,
              minHeight: 2,
              backgroundColor: Colors.white12,
              valueColor: const AlwaysStoppedAnimation(Colors.white),
            ),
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
                      borderRadius: 4,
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
                                color: Color(0xFFAAAAAA),
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          unawaited(InutilAudioEffectsSheet.show(context)),
                      icon: const Icon(
                        Icons.equalizer_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    IconButton(
                      onPressed: onToggle,
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

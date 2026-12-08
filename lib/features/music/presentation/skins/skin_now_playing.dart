import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../widgets/inutil_audio_effects_sheet.dart';
import '../widgets/inutil_sleep_timer_sheet.dart';
import '../widgets/player_dismiss_region.dart';
import 'skin_data_bridge.dart';
import 'skin_now_playing_apple.dart';
import 'skin_now_playing_spotify.dart';

/// Full-screen Now Playing host for cloned app skins. Renders the faithful
/// per-app layout wired to the same [playerControllerProvider] state and
/// callbacks as the native Inutix player.
class SkinnedNowPlaying extends ConsumerWidget {
  const SkinnedNowPlaying({
    required this.skin,
    required this.onCollapse,
    super.key,
  });

  final AppInterfaceTheme skin;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(playerControllerProvider).asData?.value;
    final artwork = ref.watch(playbackArtworkProvider);
    final savedTrack = ref.watch(playbackLocalTrackProvider);
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) =>
            (snapshot?.trackId != null &&
                ids.contains(snapshot!.trackId)) ||
            (savedTrack != null && ids.contains(savedTrack.id)),
      ),
    );

    final controller = ref.read(playerControllerProvider.notifier);
    final actions = SkinnedPlayerActions(
      controller: controller,
      snapshot: snapshot,
      isFavorite: isFavorite,
      context: context,
      ref: ref,
    );

    final body = switch (skin) {
      AppInterfaceTheme.appleMusic => AppleMusicNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
      ),
      AppInterfaceTheme.tidal => TidalNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
      ),
      AppInterfaceTheme.spotify => SpotifyNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
      ),
      AppInterfaceTheme.youtubeMusic => YouTubeMusicNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
      ),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };

    return PlayerDismissRegion(
      active: true,
      onDismiss: onCollapse,
      child: ColoredBox(color: skin.canvasColor, child: body),
    );
  }
}

/// Shared playback actions exposed to every cloned Now Playing layout.
class SkinnedPlayerActions {
  SkinnedPlayerActions({
    required this.controller,
    required this.context,
    required this.ref,
    required this.snapshot,
    required this.isFavorite,
  });

  final PlayerController controller;
  final BuildContext context;
  final WidgetRef ref;
  final PlayerSnapshot? snapshot;
  final bool isFavorite;

  Future<void> togglePlayPause() => controller.togglePlayPause();
  Future<void> playNext() => controller.playNext();
  Future<void> playPrevious() => controller.playPrevious();
  Future<void> seek(Duration position) => controller.seek(position);
  Future<void> setVolume(double volume) => controller.setVolume(volume);
  void toggleShuffle() => controller.toggleShuffle();
  void cycleRepeat() => controller.cycleRepeatMode();
  Future<void> toggleFavorite() => controller.toggleCurrentFavorite();

  Future<void> openLyrics() => openSkinLyrics(context);

  Future<void> openQueue() =>
      showSkinQueueSheet(context, skin: appInterfaceThemeFor(context));

  Future<void> openEffects() => InutilAudioEffectsSheet.show(context);

  Future<void> openSleepTimer() => InutilSleepTimerSheet.show(context);
}

/// Reusable seek bar with monospace-capable timestamps.
class SkinnedSeekBar extends StatelessWidget {
  const SkinnedSeekBar({
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.activeColor,
    this.trackColor = const Color(0x33FFFFFF),
    this.showTimestamps = true,
    super.key,
  });

  final Duration position;
  final Duration? duration;
  final Future<void> Function(Duration) onSeek;
  final Color activeColor;
  final Color trackColor;
  final bool showTimestamps;

  @override
  Widget build(BuildContext context) {
    final total = duration ?? Duration.zero;
    final value = total.inMilliseconds > 0
        ? position.inMilliseconds.clamp(0, total.inMilliseconds) /
              total.inMilliseconds
        : 0.0;
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: activeColor,
            inactiveTrackColor: trackColor,
            thumbColor: activeColor,
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
          ),
          child: Slider(
            value: value.clamp(0.0, 1.0),
            onChangeStart: (_) {},
            onChanged: total.inMilliseconds > 0
                ? (fraction) {
                    unawaited(
                      onSeek(
                        Duration(
                          milliseconds:
                              (fraction * total.inMilliseconds).round(),
                        ),
                      ),
                    );
                  }
                : null,
            onChangeEnd: total.inMilliseconds > 0
                ? (fraction) {
                    unawaited(
                      onSeek(
                        Duration(
                          milliseconds:
                              (fraction * total.inMilliseconds).round(),
                        ),
                      ),
                    );
                  }
                : null,
          ),
        ),
        if (showTimestamps)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatSkinDuration(position),
                  style: TextStyle(
                    color: activeColor,
                    fontSize: 11,
                    fontFamily: 'SpaceMono',
                  ),
                ),
                Text(
                  formatSkinDuration(total),
                  style: TextStyle(
                    color: activeColor,
                    fontSize: 11,
                    fontFamily: 'SpaceMono',
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

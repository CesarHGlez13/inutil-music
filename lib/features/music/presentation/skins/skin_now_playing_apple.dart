import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';
import '../widgets/inutil_logo.dart';
import 'skin_data_bridge.dart';
import 'skin_now_playing.dart';

/// Apple Music full-screen player: blurred dynamic artwork backdrop, large
/// rounded cover, pill-shaped controls, and a bottom action row (lyrics,
/// queue, effects, timer) — faithful to Coffee-Expert/Apple-Music-New-UI.
class AppleMusicNowPlaying extends StatelessWidget {
  const AppleMusicNowPlaying({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallback,
    required this.actions,
    required this.visible,
    required this.onCollapse,
    this.artworkKey,
    this.morphAnimation,
    this.hideArtwork = false,
    super.key,
  });

  final PlayerSnapshot? snapshot;
  final String? artworkSource;
  final String? artworkFallback;
  final SkinnedPlayerActions actions;
  final bool visible;

  /// Collapses the full-screen player back to the mini-player.
  final VoidCallback onCollapse;

  /// Key attached to the large cover for the Apple Music morph transition.
  final Key? artworkKey;

  /// Drives the mini->full shared-element morph: title/seekbar/controls fade
  /// in with a staggered interval while the shell's proxy cover flies in.
  final Animation<double>? morphAnimation;

  /// Hides the real large cover while the morph overlay is in flight.
  final bool hideArtwork;

  @override
  Widget build(BuildContext context) {
    final snap = snapshot;
    final title = snap?.title?.trim().isNotEmpty == true
        ? snap!.title!.trim()
        : 'Nada sonando';
    final artist = snap?.artist?.trim().isNotEmpty == true
        ? snap!.artist!.trim()
        : 'Inutix Music';
    final position = snap?.position ?? Duration.zero;
    final isPlaying = snap?.wantsToPlay ?? false;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Blurred dynamic mesh backdrop derived from the artwork itself.
        Positioned.fill(
          child: SkinArtwork(
            source: artworkSource,
            fallbackSource: artworkFallback,
            borderRadius: 0,
            cacheWidth: 320,
          ),
        ),
        Positioned.fill(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 52, sigmaY: 52),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                // Official Apple Music legibility scrim: a light wash on top
                // that deepens to `player_motion_legibility_base` (#B3171717,
                // 70% black) behind the title/controls zone.
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x6B171717),
                    Color(0x6B171717),
                    Color(0xB3171717),
                  ],
                  stops: [0.0, 0.45, 1.0],
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: onCollapse,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                    const Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Sello discreto de Inutix Music en el header.
                          Opacity(opacity: 0.85, child: InutilLogo(size: 12)),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'ESTÁS ESCUCHANDO',
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Color(0xFFAEAEB2),
                                fontSize: 10.5,
                                letterSpacing: 1.6,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: actions.openOverflowMenu,
                      icon: const Icon(
                        Icons.more_horiz_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(36, 8, 36, 8),
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: Opacity(
                        // Hide the real cover while the shell's morph proxy
                        // flies in/out; never Offstage so layout stays stable.
                        opacity: hideArtwork ? 0 : 1,
                        child: GestureDetector(
                          onTap: actions.openArtworkStyleSheet,
                          child: SkinNowPlayingArtwork(
                            key: artworkKey,
                            snapshot: snap,
                            artworkSource: artworkSource,
                            artworkFallbackSource: artworkFallback,
                            visible: visible && !hideArtwork,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _morphStaggered(
                morphAnimation,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 26),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 21,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                GestureDetector(
                                  onTap: actions.openLyrics,
                                  child: Text(
                                    artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFFA243C),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: actions.toggleFavorite,
                            icon: Icon(
                              actions.isFavorite
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              color: actions.isFavorite
                                  ? const Color(0xFFFA243C)
                                  : Colors.white,
                              size: 26,
                            ),
                          ),
                        ],
                      ),
                      SkinnedSeekBar(
                        position: position,
                        duration: snap?.duration,
                        onSeek: actions.seek,
                        activeColor: Colors.white,
                        trackColor: Colors.white24,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            onPressed: actions.toggleShuffle,
                            iconSize: 22,
                            icon: Icon(
                              Icons.shuffle_rounded,
                              color: snap?.shuffleEnabled == true
                                  ? const Color(0xFFFA243C)
                                  : Colors.white70,
                            ),
                          ),
                          Row(
                            children: [
                              IconButton(
                                onPressed: actions.playPrevious,
                                iconSize: 40,
                                icon: const Icon(
                                  Icons.skip_previous_rounded,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 18),
                              Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: actions.togglePlayPause,
                                  child: SizedBox(
                                    width: 72,
                                    height: 72,
                                    child: Icon(
                                      isPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: Colors.black,
                                      size: 42,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 18),
                              IconButton(
                                onPressed: actions.playNext,
                                iconSize: 40,
                                icon: const Icon(
                                  Icons.skip_next_rounded,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            onPressed: actions.cycleRepeat,
                            iconSize: 22,
                            icon: Icon(
                              snap?.repeatMode == PlaybackRepeatMode.off
                                  ? Icons.repeat_rounded
                                  : Icons.repeat_on_rounded,
                              color: snap?.repeatMode != PlaybackRepeatMode.off
                                  ? const Color(0xFFFA243C)
                                  : Colors.white70,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _AppleAction(
                            icon: Icons.lyrics_rounded,
                            label: 'Letras',
                            onTap: actions.openLyrics,
                          ),
                          _AppleAction(
                            icon: Icons.timelapse_rounded,
                            label: 'Descanso',
                            onTap: actions.openSleepTimer,
                          ),
                          _AppleAction(
                            icon: Icons.equalizer_rounded,
                            label: 'Efectos',
                            onTap: actions.openEffects,
                          ),
                          _AppleAction(
                            icon: Icons.queue_music_rounded,
                            label: 'Cola',
                            onTap: actions.openQueue,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Fades [child] in/out with a staggered interval of the Apple Music morph
/// timeline (controls appear at 35%-90% of the shared-element flight, exactly
/// like the native player). Returns [child] untouched when no morph is active.
Widget _morphStaggered(Animation<double>? animation, Widget child) {
  if (animation == null) {
    return child;
  }
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final t = animation.value.clamp(0.0, 1.0);
      return Opacity(
        opacity: const Interval(0.35, 0.90).transform(t),
        child: child!,
      );
    },
    child: child,
  );
}

class _AppleAction extends StatelessWidget {
  const _AppleAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white70, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// TIDAL / OpenTune full-screen player: editorial serif title ABOVE the
/// square cover, golden FLAC badge, monospace timestamps, and the bottom
/// Lyrics | Timer | Download | Queue action strip — faithful to
/// yyan115/tidal-app.
class TidalNowPlaying extends ConsumerWidget {
  const TidalNowPlaying({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallback,
    required this.actions,
    required this.visible,
    required this.onCollapse,
    super.key,
  });

  final PlayerSnapshot? snapshot;
  final String? artworkSource;
  final String? artworkFallback;
  final SkinnedPlayerActions actions;
  final bool visible;

  /// Collapses the full-screen player back to the mini-player.
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = snapshot;
    final album = snap?.album?.trim().isNotEmpty == true
        ? snap!.album!.trim().toUpperCase()
        : 'DEL ÁLBUM';
    final title = snap?.title?.trim().isNotEmpty == true
        ? snap!.title!.trim()
        : 'Nada sonando';
    final artist = snap?.artist?.trim().isNotEmpty == true
        ? snap!.artist!.trim()
        : 'Inutix Music';
    final position = snap?.position ?? Duration.zero;
    final isPlaying = snap?.wantsToPlay ?? false;
    final upcoming = ref.watch(playbackQueueProvider).upcomingIndices.length;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Row(
              children: [
                IconButton(
                  onPressed: onCollapse,
                  icon: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: Color(0xFFD8D8DF),
                    size: 30,
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Sello discreto de Inutix Music en el header.
                          Opacity(opacity: 0.85, child: InutilLogo(size: 11)),
                          SizedBox(width: 5),
                          Text(
                            'REPRODUCIENDO DESDE',
                            style: TextStyle(
                              color: Color(0xFF8C8D96),
                              fontSize: 9.5,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        album,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: actions.toggleFavorite,
                  icon: Icon(
                    actions.isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: actions.isFavorite
                        ? const Color(0xFFE2BE74)
                        : const Color(0xFFD8D8DF),
                    size: 24,
                  ),
                ),
                IconButton(
                  onPressed: actions.openOverflowMenu,
                  icon: const Icon(
                    Icons.more_horiz_rounded,
                    color: Color(0xFFD8D8DF),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Clean grotesque title + artist ABOVE the cover (TIDAL oficial).
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 30,
                      fontWeight: FontWeight.w600,
                      height: 1.12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF8C8D96),
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 14),
                  AspectRatio(
                    aspectRatio: 1,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: actions.openArtworkStyleSheet,
                            child: SkinNowPlayingArtwork(
                              snapshot: snap,
                              artworkSource: artworkSource,
                              artworkFallbackSource: artworkFallback,
                              visible: visible,
                            ),
                          ),
                        ),
                        Positioned(
                          left: 12,
                          bottom: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.66),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: const Color(0x66E2BE74),
                              ),
                            ),
                            child: const Text(
                              'FLAC / 24 bit · 192 kHz',
                              style: TextStyle(
                                fontFamily: 'Space Mono',
                                color: Color(0xFFE2BE74),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SkinnedSeekBar(
                    position: position,
                    duration: snap?.duration,
                    onSeek: actions.seek,
                    activeColor: const Color(0xFFE2BE74),
                    trackColor: const Color(0x29FFFFFF),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        onPressed: actions.toggleShuffle,
                        icon: Icon(
                          Icons.shuffle_rounded,
                          size: 20,
                          color: snap?.shuffleEnabled == true
                              ? const Color(0xFFE2BE74)
                              : const Color(0xFF8C8D96),
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            onPressed: actions.playPrevious,
                            icon: const Icon(
                              Icons.skip_previous_rounded,
                              color: Color(0xFFFFFFFF),
                              size: 30,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Material(
                            color: const Color(0xFFFFFFFF),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: actions.togglePlayPause,
                              child: SizedBox(
                                width: 64,
                                height: 64,
                                child: Icon(
                                  isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: const Color(0xFF000000),
                                  size: 36,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          IconButton(
                            onPressed: actions.playNext,
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              color: Color(0xFFFFFFFF),
                              size: 30,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        onPressed: actions.cycleRepeat,
                        icon: Icon(
                          snap?.repeatMode == PlaybackRepeatMode.off
                              ? Icons.repeat_rounded
                              : Icons.repeat_on_rounded,
                          size: 20,
                          color: snap?.repeatMode != PlaybackRepeatMode.off
                              ? const Color(0xFFE2BE74)
                              : const Color(0xFF8C8D96),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // NEXT IN QUEUE strip (OpenTune).
                  GestureDetector(
                    onTap: actions.openQueue,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141418),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF26262C)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.queue_music_rounded,
                            color: Color(0xFF8C8D96),
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'SIGUIENTE EN LA COLA',
                              style: TextStyle(
                                color: Color(0xFF8C8D96),
                                fontSize: 10.5,
                                letterSpacing: 1.4,
                              ),
                            ),
                          ),
                          Text(
                            upcoming > 0 ? '$upcoming' : '—',
                            style: const TextStyle(
                              fontFamily: 'Space Mono',
                              color: Color(0xFF6DA6FF),
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: Color(0xFF8C8D96),
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Bottom action strip: Lyrics | Timer | Download | Queue (OpenTune).
          Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0xFF1D1D22))),
            ),
            child: Row(
              children: [
                _TidalStripAction(
                  icon: Icons.lyrics_rounded,
                  label: 'Letras',
                  onTap: actions.openLyrics,
                ),
                _TidalStripAction(
                  icon: Icons.bedtime_outlined,
                  label: 'Temporizador',
                  onTap: actions.openSleepTimer,
                ),
                _TidalStripAction(
                  icon: Icons.equalizer_rounded,
                  label: 'Efectos',
                  onTap: actions.openEffects,
                ),
                _TidalStripAction(
                  icon: Icons.playlist_play_rounded,
                  label: 'Cola',
                  onTap: actions.openQueue,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TidalStripAction extends StatelessWidget {
  const _TidalStripAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: const Color(0xFF8C8D96), size: 20),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF8C8D96), fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

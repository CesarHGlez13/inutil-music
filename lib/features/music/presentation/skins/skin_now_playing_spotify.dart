import 'package:flutter/material.dart';

import '../../../../services/player/player_service.dart';
import '../widgets/inutil_logo.dart';
import 'skin_now_playing.dart';

/// Spotify full-screen player: tinted dynamic canvas backdrop, large square
/// cover with soft shadow, white circular play button, and the classic
/// shuffle / heart / devices / queue action row.
class SpotifyNowPlaying extends StatelessWidget {
  const SpotifyNowPlaying({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallback,
    required this.actions,
    required this.visible,
    required this.onCollapse,
    this.backdropColor,
    super.key,
  });

  final PlayerSnapshot? snapshot;
  final String? artworkSource;
  final String? artworkFallback;
  final SkinnedPlayerActions actions;
  final bool visible;

  /// Collapses the full-screen player back to the mini-player.
  final VoidCallback onCollapse;

  /// Dominant artwork color used to tint the top of the dynamic backdrop,
  /// exactly like the real Spotify gradient extracted from the cover.
  final Color? backdropColor;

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
    final backdropTint = _spotifyBackdropTint(backdropColor);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            backdropTint,
            const Color(0xFF121212),
            const Color(0xFF121212),
          ],
          stops: const [0.0, 0.52, 1.0],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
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
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: actions.openAlbum,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Sello discreto de Inutix Music en el header.
                          const Opacity(opacity: 0.85, child: InutilLogo(size: 12)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (snap?.album ?? '').trim().isNotEmpty
                                      ? 'TOCANDO DEL ÁLBUM'
                                      : 'TOCANDO DESDE',
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFB3B3B3),
                                    fontSize: 10.5,
                                    letterSpacing: 1.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  (snap?.album ?? '').trim().isNotEmpty
                                      ? snap!.album!.trim().toUpperCase()
                                      : 'TU BIBLIOTECA',
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    letterSpacing: 0.6,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: actions.openOverflowMenu,
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.28),
                            blurRadius: 28,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: GestureDetector(
                        onTap: actions.openArtworkStyleSheet,
                        child: SkinNowPlayingArtwork(
                          snapshot: snap,
                          artworkSource: artworkSource,
                          artworkFallbackSource: artworkFallback,
                          visible: visible,
                          borderRadius: 8,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: actions.openAlbum,
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: actions.openArtist,
                              child: Text(
                                artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFFB3B3B3),
                                  fontSize: 15,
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
                              ? Icons.check_circle_rounded
                              : Icons.add_circle_outline_rounded,
                          color: actions.isFavorite
                              ? const Color(0xFF1ED760)
                              : Colors.white,
                          size: 28,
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        onPressed: actions.toggleShuffle,
                        icon: _SpotifyToggleIcon(
                          icon: Icons.shuffle_rounded,
                          active: snap?.shuffleEnabled == true,
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            onPressed: actions.playPrevious,
                            iconSize: 34,
                            icon: const Icon(
                              Icons.skip_previous_rounded,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Material(
                            color: Colors.white,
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
                                  color: Colors.black,
                                  size: 36,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          IconButton(
                            onPressed: actions.playNext,
                            iconSize: 34,
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        onPressed: actions.cycleRepeat,
                        icon: _SpotifyToggleIcon(
                          icon: snap?.repeatMode == PlaybackRepeatMode.off
                              ? Icons.repeat_rounded
                              : Icons.repeat_on_rounded,
                          active: snap?.repeatMode != PlaybackRepeatMode.off,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // Official Spotify bottom action row: effects + sleep on the
                  // left, share + queue on the right.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: actions.openEffects,
                            icon: const Icon(
                              Icons.graphic_eq_rounded,
                              color: Color(0xFFB3B3B3),
                              size: 22,
                            ),
                          ),
                          IconButton(
                            onPressed: actions.openSleepTimer,
                            icon: const Icon(
                              Icons.timelapse_rounded,
                              color: Color(0xFFB3B3B3),
                              size: 22,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          IconButton(
                            onPressed: actions.openShare,
                            icon: const Icon(
                              Icons.ios_share_rounded,
                              color: Color(0xFFB3B3B3),
                              size: 22,
                            ),
                          ),
                          IconButton(
                            onPressed: actions.openQueue,
                            icon: const Icon(
                              Icons.queue_music_rounded,
                              color: Color(0xFFB3B3B3),
                              size: 22,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Spotify signature: tinted lyrics card under the controls.
                  _SpotifyLyricsCard(
                    tint: backdropTint,
                    onTap: () => actions.openLyrics(),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Darkens the dominant artwork color into Spotify's tinted-backdrop top
/// stop; dark covers keep their own hue, missing artwork falls back to the
/// official neutral #282828.
Color _spotifyBackdropTint(Color? artworkColor) {
  if (artworkColor == null) {
    return const Color(0xFF282828);
  }
  if (artworkColor.computeLuminance() > 0.18) {
    // 0.62 keeps the header and lyrics-card text legible even on white or
    // yellow covers (a 0.35 lerp would leave a ~#ACACAC wash).
    return Color.lerp(artworkColor, const Color(0xFF121212), 0.62)!;
  }
  return artworkColor;
}

/// Shuffle/repeat toggle icon with the small green activity dot the real
/// Spotify draws under active modifiers.
class _SpotifyToggleIcon extends StatelessWidget {
  const _SpotifyToggleIcon({required this.icon, required this.active});

  final IconData icon;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 22,
          color: active ? const Color(0xFF1ED760) : const Color(0xFFB3B3B3),
        ),
        const SizedBox(height: 2),
        Container(
          width: 3,
          height: 3,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? const Color(0xFF1ED760) : Colors.transparent,
          ),
        ),
      ],
    );
  }
}

/// Tinted "Letras" card under the control deck, the Spotify signature entry
/// point to the lyrics view.
class _SpotifyLyricsCard extends StatelessWidget {
  const _SpotifyLyricsCard({required this.tint, required this.onTap});

  final Color tint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: Color.lerp(tint, const Color(0xFF1F1F1F), 0.55),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.lyrics_rounded, color: Colors.white, size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Letras',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFFB3B3B3),
                  size: 22,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// YouTube Music full-screen player: Song/Cover stage toggle, like/dislike
/// pill actions, and the A continuación / Letras / Similares bottom tabs.
class YouTubeMusicNowPlaying extends StatefulWidget {
  const YouTubeMusicNowPlaying({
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
  State<YouTubeMusicNowPlaying> createState() => _YouTubeMusicNowPlayingState();
}

class _YouTubeMusicNowPlayingState extends State<YouTubeMusicNowPlaying> {
  bool _coverStage = false;
  int _bottomTab = 0;

  @override
  Widget build(BuildContext context) {
    final snap = widget.snapshot;
    final title = snap?.title?.trim().isNotEmpty == true
        ? snap!.title!.trim()
        : 'Nada sonando';
    final artist = snap?.artist?.trim().isNotEmpty == true
        ? snap!.artist!.trim()
        : 'Inutix Music';
    final position = snap?.position ?? Duration.zero;
    final isPlaying = snap?.wantsToPlay ?? false;

    return ColoredBox(
      color: const Color(0xFF030303),
      child: SafeArea(
        child: Column(
          children: [
            // Song / Cover stage toggle (YTM signature).
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: widget.onCollapse,
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                  const Spacer(),
                  // Sello discreto de Inutix Music en el header.
                  const Opacity(opacity: 0.85, child: InutilLogo(size: 12)),
                  const SizedBox(width: 8),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      backgroundColor: const Color(0xFF212121),
                      selectedBackgroundColor: Colors.white,
                      selectedForegroundColor: Colors.black,
                      foregroundColor: Colors.white70,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    segments: const [
                      ButtonSegment<bool>(value: false, label: Text('Canción')),
                      ButtonSegment<bool>(value: true, label: Text('Portada')),
                    ],
                    selected: {_coverStage},
                    onSelectionChanged: (value) =>
                        setState(() => _coverStage = value.first),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                child: Center(
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 240),
                    scale: _coverStage ? 1.0 : 0.82,
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: GestureDetector(
                        onTap: widget.actions.openArtworkStyleSheet,
                        child: SkinNowPlayingArtwork(
                          snapshot: snap,
                          artworkSource: widget.artworkSource,
                          artworkFallbackSource: widget.artworkFallback,
                          visible: widget.visible,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.actions.openAlbum,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.actions.openArtist,
                    child: Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFAAAAAA),
                        fontSize: 14,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Like / Save / Share pill row (YTM real, sin placebos).
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _YtmPill(
                        icon: Icons.thumb_up_off_alt_rounded,
                        label: 'Me gusta',
                        onTap: widget.actions.toggleFavorite,
                        active: widget.actions.isFavorite,
                      ),
                      _YtmPill(
                        icon: Icons.playlist_add_rounded,
                        label: 'Guardar',
                        onTap: widget.actions.openSave,
                      ),
                      _YtmPill(
                        icon: Icons.ios_share_rounded,
                        label: 'Compartir',
                        onTap: widget.actions.openShare,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SkinnedSeekBar(
                    position: position,
                    duration: snap?.duration,
                    onSeek: widget.actions.seek,
                    activeColor: Colors.white,
                    trackColor: Colors.white24,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        onPressed: widget.actions.toggleShuffle,
                        icon: Icon(
                          Icons.shuffle_rounded,
                          size: 21,
                          color: snap?.shuffleEnabled == true
                              ? Colors.white
                              : const Color(0xFFAAAAAA),
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            onPressed: widget.actions.playPrevious,
                            icon: const Icon(
                              Icons.skip_previous_rounded,
                              color: Colors.white,
                              size: 32,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Material(
                            color: Colors.white,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: widget.actions.togglePlayPause,
                              child: SizedBox(
                                width: 66,
                                height: 66,
                                child: Icon(
                                  isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.black,
                                  size: 38,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          IconButton(
                            onPressed: widget.actions.playNext,
                            icon: const Icon(
                              Icons.skip_next_rounded,
                              color: Colors.white,
                              size: 32,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        onPressed: widget.actions.cycleRepeat,
                        icon: Icon(
                          snap?.repeatMode == PlaybackRepeatMode.off
                              ? Icons.repeat_rounded
                              : Icons.repeat_on_rounded,
                          size: 21,
                          color: snap?.repeatMode != PlaybackRepeatMode.off
                              ? Colors.white
                              : const Color(0xFFAAAAAA),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // A continuación / Letras / Similares bottom tabs (YTM).
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFF1D1D1D))),
              ),
              child: Row(
                children: [
                  _YtmBottomTab(
                    icon: Icons.playlist_play_rounded,
                    label: 'A continuación',
                    selected: _bottomTab == 0,
                    onTap: () {
                      setState(() => _bottomTab = 0);
                      widget.actions.openQueue();
                    },
                  ),
                  _YtmBottomTab(
                    icon: Icons.lyrics_rounded,
                    label: 'Letras',
                    selected: _bottomTab == 1,
                    onTap: () {
                      setState(() => _bottomTab = 1);
                      widget.actions.openLyrics();
                    },
                  ),
                  _YtmBottomTab(
                    icon: Icons.equalizer_rounded,
                    label: 'Efectos',
                    selected: _bottomTab == 2,
                    onTap: () {
                      setState(() => _bottomTab = 2);
                      widget.actions.openEffects();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _YtmPill extends StatelessWidget {
  const _YtmPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: active ? Colors.white : const Color(0xFFAAAAAA),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : const Color(0xFFAAAAAA),
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _YtmBottomTab extends StatelessWidget {
  const _YtmBottomTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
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
              Icon(
                icon,
                size: 20,
                color: selected ? Colors.white : const Color(0xFFAAAAAA),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? Colors.white : const Color(0xFFAAAAAA),
                  fontSize: 10,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

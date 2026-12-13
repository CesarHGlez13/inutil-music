import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';
import 'skin_data_bridge.dart';
import 'skin_now_playing.dart';

enum _WaveSheetTab { none, upNext, related }

/// Wave (2026 YouTube Music Mobile) full-screen Now Playing player:
/// - Dynamic artwork-tinted atmospheric gradient backdrop
/// - Minimalist 2026 `Canción | Video` pill switcher + Cast + overflow `⋮`
/// - Swipeable rounded square cover + left-aligned tappable Title (Album) & Artist
/// - Signature horizontal scrollable glass pill carousel (`[👍|👎]`, Letras,
///   Guardar, Compartir, Efectos, Temporizador)
/// - 2026 YouTube/YTM expandable scrubbar (thickens smoothly while dragging)
/// - Pure white 68dp circular Play/Pause transport row
/// - Real 2026 Dual-Pane / Split-View bottom sheet (`A CONTINUACIÓN` | `LETRAS` |
///   `SIMILARES`): dragging up or tapping opens the live interactive queue or
///   related recommendations right below the compact mini-header.
class YouTubeMusicNowPlaying extends ConsumerStatefulWidget {
  const YouTubeMusicNowPlaying({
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
  final VoidCallback onCollapse;
  final Color? backdropColor;

  @override
  ConsumerState<YouTubeMusicNowPlaying> createState() =>
      _YouTubeMusicNowPlayingState();
}

class _YouTubeMusicNowPlayingState
    extends ConsumerState<YouTubeMusicNowPlaying> {
  _WaveSheetTab _sheetTab = _WaveSheetTab.none;

  @override
  void didUpdateWidget(covariant YouTubeMusicNowPlaying oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible && !widget.visible && _sheetTab != _WaveSheetTab.none) {
      _sheetTab = _WaveSheetTab.none;
    }
  }

  void _openTab(_WaveSheetTab tab) {
    HapticFeedback.selectionClick();
    setState(() {
      _sheetTab = _sheetTab == tab ? _WaveSheetTab.none : tab;
    });
  }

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
    final settings = ref.watch(settingsControllerProvider).asData?.value;
    final videoMode =
        (settings?.spotifyCanvasEnabled ?? false) ||
        (settings?.appleAnimatedArtworkEnabled ?? false);

    final rawTint = widget.backdropColor ?? const Color(0xFF282828);
    final topColor = Color.lerp(const Color(0xFF141414), rawTint, 0.54)!;
    final midColor = Color.lerp(const Color(0xFF0A0A0A), rawTint, 0.28)!;
    final sheetColor = Color.lerp(const Color(0xFF1A1A1A), rawTint, 0.22)!;
    final isSplitOpen = _sheetTab != _WaveSheetTab.none;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topColor, midColor, const Color(0xFF070707)],
          stops: const [0.0, 0.54, 1.0],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (isSplitOpen) ...[
              // 2026 YTM Dual-Pane compact top mini-header (tap or swipe down to restore full cover)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _sheetTab = _WaveSheetTab.none),
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > 180) {
                    setState(() => _sheetTab = _WaveSheetTab.none);
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 12),
                  child: Row(
                    children: [
                      SkinArtwork(
                        source: widget.artworkSource,
                        fallbackSource: widget.artworkFallback,
                        width: 48,
                        height: 48,
                        borderRadius: 6,
                        cacheWidth: 160,
                      ),
                      const SizedBox(width: 12),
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
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFB3B3B3),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          unawaited(widget.actions.togglePlayPause());
                        },
                        icon: Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                      IconButton(
                        onPressed: () =>
                            setState(() => _sheetTab = _WaveSheetTab.none),
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: Colors.white70,
                          size: 28,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Expanded Dual-Pane Sheet (A CONTINUACIÓN / SIMILARES)
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: sheetColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    border: Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                  ),
                  child: Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragEnd: (details) {
                          if ((details.primaryVelocity ?? 0) > 180) {
                            setState(() => _sheetTab = _WaveSheetTab.none);
                          }
                        },
                        child: Column(
                          children: [
                            const SizedBox(height: 8),
                            Container(
                              width: 36,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.28),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            const SizedBox(height: 6),
                            _WaveBottomTabBar(
                              activeTab: _sheetTab,
                              onSelectUpNext: () => setState(
                                () => _sheetTab = _WaveSheetTab.upNext,
                              ),
                              onSelectLyrics: () {
                                HapticFeedback.selectionClick();
                                unawaited(widget.actions.openLyrics());
                              },
                              onSelectRelated: () => setState(
                                () => _sheetTab = _WaveSheetTab.related,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                      Expanded(
                        child: _sheetTab == _WaveSheetTab.upNext
                            ? _WaveUpNextPane(
                                actions: widget.actions,
                                snapshot: snap,
                              )
                            : _WaveRelatedPane(
                                onCollapse: () => setState(
                                  () => _sheetTab = _WaveSheetTab.none,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              // Top bar: Collapse [v] | Minimalist 2026 Canción/Video Pill | Cast + ⋮
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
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
                    _WaveSongVideoPill(
                      videoSelected: videoMode,
                      onSelectSong: () {
                        HapticFeedback.selectionClick();
                        final notifier = ref.read(
                          settingsControllerProvider.notifier,
                        );
                        unawaited(notifier.setSpotifyCanvasEnabled(false));
                        unawaited(notifier.setAppleAnimatedArtworkEnabled(false));
                      },
                      onSelectVideo: () {
                        HapticFeedback.selectionClick();
                        unawaited(
                          ref
                              .read(settingsControllerProvider.notifier)
                              .setSpotifyCanvasEnabled(true),
                        );
                      },
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        unawaited(widget.actions.openEffects());
                      },
                      icon: const Icon(
                        Icons.cast_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        unawaited(widget.actions.openOverflowMenu());
                      },
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        color: Colors.white,
                        size: 23,
                      ),
                    ),
                  ],
                ),
              ),

              // Swipeable centered rounded square artwork
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 10, 26, 10),
                  child: Center(
                    child: GestureDetector(
                      onTap: widget.actions.openArtworkStyleSheet,
                      onHorizontalDragEnd: (details) {
                        final v = details.primaryVelocity ?? 0;
                        if (v < -250) {
                          HapticFeedback.selectionClick();
                          unawaited(widget.actions.playNext());
                        } else if (v > 250) {
                          HapticFeedback.selectionClick();
                          unawaited(widget.actions.playPrevious());
                        }
                      },
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.42),
                                blurRadius: 30,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          child: SkinNowPlayingArtwork(
                            snapshot: snap,
                            artworkSource: widget.artworkSource,
                            artworkFallbackSource: widget.artworkFallback,
                            visible: widget.visible,
                            borderRadius: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Left-aligned bold Title (tap -> Album) & Artist (tap -> Artist)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => unawaited(widget.actions.openAlbum()),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => unawaited(widget.actions.openArtist()),
                      child: Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 15.5,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // Signature 2026 YTM Horizontal Scrollable Glass Pill Action Carousel
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    // Official YTM combined [👍 | 👎] split pill
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(999),
                            ),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(widget.actions.toggleFavorite());
                            },
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 12, 0),
                              child: Row(
                                children: [
                                  Icon(
                                    widget.actions.isFavorite
                                        ? Icons.thumb_up_rounded
                                        : Icons.thumb_up_outlined,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Me gusta',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 20,
                            color: Colors.white.withValues(alpha: 0.18),
                          ),
                          InkWell(
                            borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(999),
                            ),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(widget.actions.playNext());
                            },
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 12),
                              child: Icon(
                                Icons.thumb_down_outlined,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.lyrics_outlined,
                      label: 'Letras',
                      onTap: () => unawaited(widget.actions.openLyrics()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.playlist_add_rounded,
                      label: 'Guardar',
                      onTap: () => unawaited(widget.actions.openSave()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.ios_share_rounded,
                      label: 'Compartir',
                      onTap: () => unawaited(widget.actions.openShare()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.equalizer_rounded,
                      label: 'Efectos',
                      onTap: () => unawaited(widget.actions.openEffects()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.bedtime_outlined,
                      label: 'Temporizador',
                      onTap: () => unawaited(widget.actions.openSleepTimer()),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // 2026 YTM Expandable Scrubbar + Transport Controls
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    _WaveExpandableSeekBar(
                      position: position,
                      duration: snap?.duration,
                      onSeek: widget.actions.seek,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _WaveModifierButton(
                          icon: Icons.shuffle_rounded,
                          active: snap?.shuffleEnabled == true,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            widget.actions.toggleShuffle();
                          },
                        ),
                        Row(
                          children: [
                            IconButton(
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                unawaited(widget.actions.playPrevious());
                              },
                              icon: const Icon(
                                Icons.skip_previous_rounded,
                                color: Colors.white,
                                size: 36,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Material(
                              color: Colors.white,
                              shape: const CircleBorder(),
                              elevation: 4,
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  unawaited(widget.actions.togglePlayPause());
                                },
                                child: SizedBox(
                                  width: 68,
                                  height: 68,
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
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                unawaited(widget.actions.playNext());
                              },
                              icon: const Icon(
                                Icons.skip_next_rounded,
                                color: Colors.white,
                                size: 36,
                              ),
                            ),
                          ],
                        ),
                        _WaveModifierButton(
                          icon: snap?.repeatMode == PlaybackRepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          active: snap?.repeatMode != PlaybackRepeatMode.off,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            widget.actions.cycleRepeat();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Official 2026 YTM Draggable Bottom Sheet Bar: A CONTINUACIÓN | LETRAS | SIMILARES
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) < -180) {
                    _openTab(_WaveSheetTab.upNext);
                  }
                },
                child: Container(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 6,
                  ),
                  decoration: BoxDecoration(
                    color: sheetColor.withValues(alpha: 0.92),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(18),
                    ),
                    border: Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 8),
                      Container(
                        width: 34,
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.28),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                      const SizedBox(height: 4),
                      _WaveBottomTabBar(
                        activeTab: _WaveSheetTab.none,
                        onSelectUpNext: () => _openTab(_WaveSheetTab.upNext),
                        onSelectLyrics: () {
                          HapticFeedback.selectionClick();
                          unawaited(widget.actions.openLyrics());
                        },
                        onSelectRelated: () => _openTab(_WaveSheetTab.related),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── 2026 Wave Now Playing Sub-Widgets ────────────────────────────────────────

class _WaveSongVideoPill extends StatelessWidget {
  const _WaveSongVideoPill({
    required this.videoSelected,
    required this.onSelectSong,
    required this.onSelectVideo,
  });

  final bool videoSelected;
  final VoidCallback onSelectSong;
  final VoidCallback onSelectVideo;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            label: 'Canción',
            selected: !videoSelected,
            onTap: onSelectSong,
          ),
          _segment(
            label: 'Video',
            selected: videoSelected,
            onTap: onSelectVideo,
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? Colors.white.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white.withValues(alpha: 0.62),
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _WaveActionChip extends StatelessWidget {
  const _WaveActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 2026 YouTube / YouTube Music scrub bar that smoothly thickens on touch/drag.
class _WaveExpandableSeekBar extends StatefulWidget {
  const _WaveExpandableSeekBar({
    required this.position,
    required this.duration,
    required this.onSeek,
  });

  final Duration position;
  final Duration? duration;
  final Future<void> Function(Duration) onSeek;

  @override
  State<_WaveExpandableSeekBar> createState() => _WaveExpandableSeekBarState();
}

class _WaveExpandableSeekBarState extends State<_WaveExpandableSeekBar> {
  double? _dragFraction;

  @override
  Widget build(BuildContext context) {
    final total = widget.duration ?? Duration.zero;
    final hasDuration = total.inMilliseconds > 0;
    final liveFraction = hasDuration
        ? (widget.position.inMilliseconds.clamp(0, total.inMilliseconds) /
                  total.inMilliseconds)
              .clamp(0.0, 1.0)
        : 0.0;
    final dragging = _dragFraction != null;
    final shownFraction = _dragFraction ?? liveFraction;
    final shownPos = hasDuration
        ? Duration(milliseconds: (shownFraction * total.inMilliseconds).round())
        : widget.position;

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: dragging ? 7.0 : 3.2,
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
            thumbColor: Colors.white,
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: dragging ? 7.5 : 5.5,
            ),
          ),
          child: Slider(
            value: shownFraction,
            onChanged: hasDuration
                ? (v) => setState(() => _dragFraction = v)
                : null,
            onChangeEnd: hasDuration
                ? (v) {
                    setState(() => _dragFraction = null);
                    unawaited(
                      widget.onSeek(
                        Duration(
                          milliseconds: (v * total.inMilliseconds).round(),
                        ),
                      ),
                    );
                  }
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatSkinDuration(shownPos),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.68),
                  fontSize: 11.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                formatSkinDuration(total),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.68),
                  fontSize: 11.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WaveModifierButton extends StatelessWidget {
  const _WaveModifierButton({
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      icon: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 22,
            color: active ? Colors.white : Colors.white.withValues(alpha: 0.56),
          ),
          const SizedBox(height: 3),
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? Colors.white : Colors.transparent,
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveBottomTabBar extends StatelessWidget {
  const _WaveBottomTabBar({
    required this.activeTab,
    required this.onSelectUpNext,
    required this.onSelectLyrics,
    required this.onSelectRelated,
  });

  final _WaveSheetTab activeTab;
  final VoidCallback onSelectUpNext;
  final VoidCallback onSelectLyrics;
  final VoidCallback onSelectRelated;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _tab('A CONTINUACIÓN', activeTab == _WaveSheetTab.upNext, onSelectUpNext),
        _tab('LETRAS', false, onSelectLyrics),
        _tab('SIMILARES', activeTab == _WaveSheetTab.related, onSelectRelated),
      ],
    );
  }

  Widget _tab(String label, bool active, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: active ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: active
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.72),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// Live interactive "A CONTINUACIÓN" Dual-Pane queue tab.
class _WaveUpNextPane extends ConsumerWidget {
  const _WaveUpNextPane({required this.actions, required this.snapshot});

  final SkinnedPlayerActions actions;
  final PlayerSnapshot? snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueState = ref.watch(playbackQueueProvider);
    final queue = queueState.entries;
    final activeIndex = queueState.currentIndex;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Reproduciendo desde',
                      style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 12),
                    ),
                    Text(
                      'Tu cola de reproducción',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              _WaveActionChip(
                icon: Icons.shuffle_rounded,
                label: 'Aleatorio',
                onTap: () => actions.toggleShuffle(),
              ),
              const SizedBox(width: 8),
              _WaveActionChip(
                icon: Icons.repeat_rounded,
                label: 'Repetir',
                onTap: () => actions.cycleRepeat(),
              ),
            ],
          ),
        ),
        Expanded(
          child: queue.isEmpty
              ? const Center(
                  child: Text(
                    'No hay canciones en la cola',
                    style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 14),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 18,
                  ),
                  itemCount: queue.length,
                  itemBuilder: (context, index) {
                    final item = queue[index];
                    final isCurrent = index == activeIndex;
                    return InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        unawaited(
                          ref
                              .read(playerControllerProvider.notifier)
                              .playQueueIndex(index),
                        );
                      },
                      child: Container(
                        color: isCurrent
                            ? Colors.white.withValues(alpha: 0.10)
                            : Colors.transparent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            SkinArtwork(
                              source: item.thumbnailUrl,
                              width: 48,
                              height: 48,
                              borderRadius: 4,
                              cacheWidth: 140,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 14.5,
                                      fontWeight: isCurrent
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFAAAAAA),
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isCurrent)
                              const Icon(
                                Icons.graphic_eq_rounded,
                                color: Colors.white,
                                size: 20,
                              )
                            else
                              const Icon(
                                Icons.drag_handle_rounded,
                                color: Color(0xFF888888),
                                size: 20,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Live interactive "SIMILARES" Dual-Pane related tracks & artists tab.
class _WaveRelatedPane extends ConsumerWidget {
  const _WaveRelatedPane({required this.onCollapse});

  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = watchSkinHomeFeed(ref);
    final relatedSongs = feed.quickPickTracks.take(10).toList(growable: false);
    final relatedArtists = feed.artists.take(10).toList(growable: false);

    Future<void> activate(SkinMediaEntry entry) async {
      await activateSkinMediaEntry(
        context: context,
        ref: ref,
        entry: entry,
        libraryQueue: feed.libraryTracks,
        onOpenPlayer: onCollapse,
        onAddRemoteTracksToPlaylist: (_, _, {initialPlaylistName}) async {},
      );
    }

    return ListView(
      padding: EdgeInsets.only(
        top: 12,
        bottom: MediaQuery.paddingOf(context).bottom + 20,
      ),
      children: [
        if (relatedSongs.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Podría gustarte',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          for (final song in relatedSongs)
            InkWell(
              onTap: () => unawaited(activate(song)),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    SkinArtwork(
                      source: song.artworkUrl,
                      fallbackSource: song.fallbackArtworkUrl,
                      width: 48,
                      height: 48,
                      borderRadius: 4,
                      cacheWidth: 140,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            song.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFAAAAAA),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white70,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),
        ],
        if (relatedArtists.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 18, 16, 10),
            child: Text(
              'Artistas similares',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(
            height: 148,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: relatedArtists.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final artist = relatedArtists[index];
                return GestureDetector(
                  onTap: () => unawaited(activate(artist)),
                  child: SizedBox(
                    width: 104,
                    child: Column(
                      children: [
                        SkinArtwork(
                          source: artist.artworkUrl,
                          width: 104,
                          height: 104,
                          isCircle: true,
                          cacheWidth: 220,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          artist.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

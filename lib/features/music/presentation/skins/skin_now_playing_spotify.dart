import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../../../../services/player/player_service.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/video_preview/video_preview_resolver.dart';
import '../../../../services/youtube_music/playback/innertube_video_id.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/music_providers.dart';
import '../providers/spotify_canvas_provider.dart';
import '../providers/video_preview_provider.dart';
import '../widgets/inutil_canvas_engine.dart';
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
  bool _videoMode = false;
  int _seekRevision = 0;
  Duration _seekTarget = Duration.zero;

  Future<void> _seekAndSync(Duration target) async {
    if (mounted) {
      setState(() {
        _seekTarget = target;
        _seekRevision++;
      });
    }
    await widget.actions.seek(target);
  }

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

    // Official YTM Now Playing uses a deep, uniform artwork-tinted dark
    // surface from top to bottom (matching playstore_02.png), with a subtly
    // lighter tinted bottom sheet drawer and translucent tinted Play button.
    final rawTint = widget.backdropColor ?? const Color(0xFF3A2429);
    final baseTint = Color.lerp(const Color(0xFF171315), rawTint, 0.28)!;
    final bottomTint = Color.lerp(const Color(0xFF120F11), rawTint, 0.20)!;
    final playCircleColor = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.13),
      baseTint,
    );
    final sheetColor = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.085),
      baseTint,
    );
    final isSplitOpen = _sheetTab != _WaveSheetTab.none;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [baseTint, bottomTint],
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
                      videoSelected: _videoMode,
                      activeColor: playCircleColor,
                      onSelectSong: () {
                        if (!_videoMode) return;
                        HapticFeedback.selectionClick();
                        setState(() => _videoMode = false);
                      },
                      onSelectVideo: () {
                        if (_videoMode) return;
                        HapticFeedback.selectionClick();
                        setState(() => _videoMode = true);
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

              // Swipeable centered 1:1 cover (Canción) or real 16:9 music video (Video)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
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
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: _videoMode
                          ? _WaveVideoStage(
                              key: const ValueKey('wave-video-stage'),
                              snapshot: snap,
                              artworkSource: widget.artworkSource,
                              artworkFallback: widget.artworkFallback,
                              visible: widget.visible,
                              isPlaying: isPlaying,
                              seekRevision: _seekRevision,
                              seekTarget: _seekTarget,
                              onTogglePlayPause: widget.actions.togglePlayPause,
                              onSeek: _seekAndSync,
                              onSwitchToSong: () {
                                HapticFeedback.selectionClick();
                                setState(() => _videoMode = false);
                              },
                            )
                          : Padding(
                              key: const ValueKey('wave-song-artwork'),
                              padding: const EdgeInsets.fromLTRB(
                                26,
                                10,
                                26,
                                10,
                              ),
                              child: GestureDetector(
                                onTap: widget.actions.openArtworkStyleSheet,
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.36,
                                          ),
                                          blurRadius: 28,
                                          offset: const Offset(0, 12),
                                        ),
                                      ],
                                    ),
                                    child: SkinArtwork(
                                      source: widget.artworkSource,
                                      fallbackSource: widget.artworkFallback,
                                      borderRadius: 10,
                                      cacheWidth: 960,
                                    ),
                                  ),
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
                child: SizedBox(
                  width: double.infinity,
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
                            fontSize: 23,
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
              ),

              const SizedBox(height: 14),

              // Signature 2026 YTM Horizontal Scrollable Glass Pill Action Carousel
              SizedBox(
                height: 35,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    // Official YTM combined [👍 | 👎] split pill
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.11),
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
                              padding: const EdgeInsets.fromLTRB(13, 0, 11, 0),
                              child: Row(
                                children: [
                                  Icon(
                                    widget.actions.isFavorite
                                        ? Icons.thumb_up_rounded
                                        : Icons.thumb_up_outlined,
                                    color: Colors.white,
                                    size: 16.5,
                                  ),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Me gusta',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 18,
                            color: Colors.white.withValues(alpha: 0.16),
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
                              padding: EdgeInsets.symmetric(horizontal: 11),
                              child: Icon(
                                Icons.thumb_down_outlined,
                                color: Colors.white,
                                size: 16.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.lyrics_outlined,
                      label: 'Letra',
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
                      icon: Icons.reply_rounded,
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
                      onSeek: _seekAndSync,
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
                            const SizedBox(width: 14),
                            // Official YTM translucent artwork-tinted circular Play/Pause with white icon
                            Material(
                              color: playCircleColor,
                              shape: const CircleBorder(),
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
                                    color: Colors.white,
                                    size: 36,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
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

              // Official YTM Draggable Bottom Sheet Bar: A CONTINUACIÓN | LETRA | SIMILARES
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
                    color: sheetColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(18),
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
    required this.activeColor,
    required this.onSelectSong,
    required this.onSelectVideo,
  });

  final bool videoSelected;
  final Color activeColor;
  final VoidCallback onSelectSong;
  final VoidCallback onSelectVideo;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            key: const ValueKey('wave-mode-song'),
            label: 'Canción',
            selected: !videoSelected,
            onTap: onSelectSong,
          ),
          _segment(
            key: const ValueKey('wave-mode-video'),
            label: 'Video',
            selected: videoSelected,
            onTap: onSelectVideo,
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5.5),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white.withValues(alpha: 0.68),
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Real 16:9 widescreen music video stage for Wave's `Canción | Video` toggle.
/// Resolves YouTube official music videos FIRST (via [waveMusicVideosProvider])
/// with exact InnerTube HTTP headers, hardware video-only decoding (zero audio
/// interference), real timestamp synchronization (`position` + `seekTo`),
/// automatic candidate failover, tap controls (`-10s` / Play / `+10s`), and
/// landscape fullscreen mode — matching official YouTube Music behavior.
class _WaveVideoStage extends ConsumerStatefulWidget {
  const _WaveVideoStage({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallback,
    required this.visible,
    required this.isPlaying,
    required this.seekRevision,
    required this.seekTarget,
    required this.onTogglePlayPause,
    required this.onSeek,
    required this.onSwitchToSong,
    super.key,
  });

  final PlayerSnapshot? snapshot;
  final String? artworkSource;
  final String? artworkFallback;
  final bool visible;
  final bool isPlaying;
  final int seekRevision;
  final Duration seekTarget;
  final Future<void> Function() onTogglePlayPause;
  final Future<void> Function(Duration) onSeek;
  final VoidCallback onSwitchToSong;

  @override
  ConsumerState<_WaveVideoStage> createState() => _WaveVideoStageState();
}

class _WaveVideoStageState extends ConsumerState<_WaveVideoStage> {
  String _lastTrackKey = '';
  int _candidateIndex = 0;
  bool _decoderReady = false;
  bool _overlayVisible = false;
  Timer? _overlayTimer;

  @override
  void dispose() {
    _overlayTimer?.cancel();
    super.dispose();
  }

  void _toggleOverlay() {
    _overlayTimer?.cancel();
    setState(() => _overlayVisible = !_overlayVisible);
    if (_overlayVisible) {
      _overlayTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _overlayVisible = false);
      });
    }
  }

  void _keepOverlayAlive() {
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _overlayVisible = false);
    });
  }

  Future<void> _seekBy(Duration delta) async {
    _keepOverlayAlive();
    final snap = widget.snapshot;
    final current = snap?.position ?? Duration.zero;
    final total = snap?.duration;
    var next = current + delta;
    if (next < Duration.zero) next = Duration.zero;
    if (total != null && total > Duration.zero && next > total) {
      next = total;
    }
    HapticFeedback.selectionClick();
    await widget.onSeek(next);
  }

  Future<void> _openFullscreen(VideoPreviewClip clip) async {
    _overlayTimer?.cancel();
    if (mounted) setState(() => _overlayVisible = false);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _WaveFullscreenVideoPage(
          clip: clip,
          artworkSource: widget.artworkSource,
          artworkFallback: widget.artworkFallback,
          onTogglePlayPause: widget.onTogglePlayPause,
          onSeek: widget.onSeek,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.snapshot;
    final title = (snap?.title ?? '').trim();
    final artist = (snap?.artist ?? '').trim();
    final extractedVideoId =
        InnerTubeVideoId.extract(snap?.trackId ?? '')?.value ??
        InnerTubeVideoId.extract(snap?.sourceUrl ?? '')?.value ??
        snap?.trackId;
    final trackKey = '${extractedVideoId ?? ''}|$title|$artist';
    if (trackKey != _lastTrackKey) {
      _lastTrackKey = trackKey;
      _candidateIndex = 0;
      _decoderReady = false;
    }

    final candidates = <VideoPreviewClip>[];
    var loading = false;

    if (widget.visible && title.isNotEmpty) {
      final ytAsync = ref.watch(
        waveMusicVideosProvider((
          title: title,
          artist: artist,
          videoId: extractedVideoId,
        )),
      );
      final ytList = ytAsync.asData?.value;
      if (ytList != null && ytList.isNotEmpty) {
        candidates.addAll(ytList);
      } else if (ytAsync.isLoading) {
        loading = true;
      }

      if (candidates.isEmpty && !ytAsync.isLoading) {
        final appleAsync = ref.watch(
          appleAnimatedArtworkUrlProvider((
            title: title,
            artist: artist,
            album: snap?.album ?? '',
            preferVertical: false,
          )),
        );
        final appleUrl = appleAsync.asData?.value;
        if (appleUrl != null) {
          candidates.add(
            VideoPreviewClip(
              videoUrl: appleUrl,
              title: title,
              artist: artist,
            ),
          );
        } else if (appleAsync.isLoading) {
          loading = true;
        }
      }

      if (candidates.isEmpty && !loading) {
        final canvasAsync = ref.watch(
          spotifyCanvasUrlProvider(
            SpotifyCanvasTrack(
              title,
              artist,
              snap?.duration ?? Duration.zero,
            ),
          ),
        );
        final canvasUrl = canvasAsync.asData?.value;
        if (canvasUrl != null) {
          candidates.add(
            VideoPreviewClip(
              videoUrl: canvasUrl,
              title: title,
              artist: artist,
            ),
          );
        } else if (canvasAsync.isLoading) {
          loading = true;
        }
      }
    }

    final activeClip =
        candidates.isNotEmpty && _candidateIndex < candidates.length
        ? candidates[_candidateIndex]
        : null;
    final showSpinner =
        loading || (activeClip != null && !_decoderReady && widget.visible);
    final unavailable = !loading && activeClip == null;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: activeClip != null ? _toggleOverlay : null,
        child: Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Subtle blurred/dim cover backdrop only until the first video frame renders
              if (!_decoderReady)
                Opacity(
                  opacity: 0.34,
                  child: SkinArtwork(
                    source: widget.artworkSource,
                    fallbackSource: widget.artworkFallback,
                    borderRadius: 0,
                    cacheWidth: 720,
                  ),
                ),
              if (activeClip != null)
                _WaveSyncedVideoSurface(
                  key: ValueKey(
                    'wave-synced-${activeClip.youtubeVideoId ?? ''}-${activeClip.videoUrl}',
                  ),
                  clip: activeClip,
                  position: snap?.position ?? Duration.zero,
                  duration: snap?.duration ?? activeClip.duration ?? Duration.zero,
                  isPlaying: widget.isPlaying && widget.visible,
                  seekRevision: widget.seekRevision,
                  seekTarget: widget.seekTarget,
                  onReadyChanged: (ready) {
                    if (mounted && _decoderReady != ready) {
                      setState(() => _decoderReady = ready);
                    }
                  },
                  onError: () {
                    if (!mounted) return;
                    setState(() {
                      _decoderReady = false;
                      _candidateIndex++;
                    });
                  },
                ),
              if (showSpinner)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.66),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(width: 9),
                        Text(
                          'Cargando video...',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (unavailable)
                Center(
                  child: GestureDetector(
                    onTap: widget.onSwitchToSong,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.videocam_off_outlined,
                            color: Colors.white70,
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Sin video disponible · Volver a Canción',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              // Official YouTube Music tap-to-reveal video overlay controls
              if (activeClip != null && _decoderReady)
                IgnorePointer(
                  ignoring: !_overlayVisible,
                  child: AnimatedOpacity(
                    opacity: _overlayVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.42),
                      child: Stack(
                        children: [
                          Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  onPressed: () =>
                                      unawaited(_seekBy(const Duration(seconds: -10))),
                                  icon: const Icon(
                                    Icons.replay_10_rounded,
                                    color: Colors.white,
                                    size: 32,
                                  ),
                                ),
                                const SizedBox(width: 18),
                                Material(
                                  color: Colors.black.withValues(alpha: 0.52),
                                  shape: const CircleBorder(),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () {
                                      _keepOverlayAlive();
                                      HapticFeedback.lightImpact();
                                      unawaited(widget.onTogglePlayPause());
                                    },
                                    child: SizedBox(
                                      width: 54,
                                      height: 54,
                                      child: Icon(
                                        widget.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        color: Colors.white,
                                        size: 34,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 18),
                                IconButton(
                                  onPressed: () =>
                                      unawaited(_seekBy(const Duration(seconds: 10))),
                                  icon: const Icon(
                                    Icons.forward_10_rounded,
                                    color: Colors.white,
                                    size: 32,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            right: 6,
                            bottom: 4,
                            child: IconButton(
                              tooltip: 'Pantalla completa',
                              onPressed: () =>
                                  unawaited(_openFullscreen(activeClip)),
                              icon: const Icon(
                                Icons.fullscreen_rounded,
                                color: Colors.white,
                                size: 26,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hardware-accelerated video-only texture surface synced to the active audio
/// track (`startOffset`, `seekTo`, gentle drift correction, and HTTP headers).
/// Always displays the decoded frame as soon as ready (even while paused).
class _WaveSyncedVideoSurface extends StatefulWidget {
  const _WaveSyncedVideoSurface({
    required this.clip,
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.seekRevision,
    required this.seekTarget,
    required this.onReadyChanged,
    required this.onError,
    super.key,
  });

  final VideoPreviewClip clip;
  final Duration position;
  final Duration duration;
  final bool isPlaying;
  final int seekRevision;
  final Duration seekTarget;
  final ValueChanged<bool> onReadyChanged;
  final VoidCallback onError;

  @override
  State<_WaveSyncedVideoSurface> createState() =>
      _WaveSyncedVideoSurfaceState();
}

class _WaveSyncedVideoSurfaceState extends State<_WaveSyncedVideoSurface> {
  InutilCanvasController? _native;
  VideoPlayerController? _fallback;
  Timer? _syncTimer;
  bool _ready = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant _WaveSyncedVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clip.videoUrl != widget.clip.videoUrl) {
      unawaited(_open());
      return;
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      unawaited(_setPlaying(widget.isPlaying));
    }
    if (oldWidget.seekRevision != widget.seekRevision &&
        widget.clip.isFullYouTubeVideo) {
      unawaited(_seekTo(widget.seekTarget));
    }
  }

  Future<void> _setPlaying(bool playing) async {
    final native = _native;
    if (native != null && !native.isDisposed) {
      await native.setPlaying(playing);
      return;
    }
    final fb = _fallback;
    if (fb != null && fb.value.isInitialized) {
      if (playing) {
        await fb.play();
      } else {
        await fb.pause();
      }
    }
  }

  Future<void> _seekTo(Duration pos) async {
    final native = _native;
    if (native != null && !native.isDisposed) {
      await native.seekTo(pos);
      return;
    }
    final fb = _fallback;
    if (fb != null && fb.value.isInitialized) {
      await fb.seekTo(pos);
    }
  }

  void _startDriftSync() {
    _syncTimer?.cancel();
    if (!widget.clip.isFullYouTubeVideo) return;
    _syncTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) async {
      if (!mounted || !_ready || !widget.isPlaying) return;
      final audioPos = widget.position;
      if (audioPos <= Duration.zero) return;
      final native = _native;
      if (native != null && !native.isDisposed) {
        final videoPos = await native.getPosition();
        if (!mounted || native.isDisposed) return;
        final diffMs = (videoPos - audioPos).inMilliseconds.abs();
        if (diffMs > 1500) {
          await native.seekTo(audioPos);
        }
        return;
      }
      final fb = _fallback;
      if (fb != null && fb.value.isInitialized) {
        final diffMs = (fb.value.position - audioPos).inMilliseconds.abs();
        if (diffMs > 1500) {
          await fb.seekTo(audioPos);
        }
      }
    });
  }

  Future<void> _open() async {
    final gen = ++_generation;
    _syncTimer?.cancel();
    final prevNative = _native;
    final prevFallback = _fallback;
    _native = null;
    _fallback = null;
    if (_ready) {
      _ready = false;
      widget.onReadyChanged(false);
    }
    if (prevFallback != null) unawaited(prevFallback.dispose());
    if (prevNative != null) {
      await prevNative.dispose();
      if (!mounted || gen != _generation) return;
    }

    final initialOffset = widget.clip.isFullYouTubeVideo
        ? widget.position
        : Duration.zero;

    if (InutilCanvasEngine.shouldUseNativeAndroidEngine(
      VideoPlayerPlatform.instance,
    )) {
      try {
        final controller = await InutilCanvasEngine.create(
          uri: widget.clip.videoUrl,
          headers: widget.clip.headers,
          startOffset: initialOffset,
          durationHint: widget.duration,
          playing: widget.isPlaying,
          looping: !widget.clip.isFullYouTubeVideo,
          allowShortStartOffset: true,
        );
        if (!mounted || gen != _generation) {
          await controller.dispose();
          return;
        }
        _native = controller;
        controller.onReady = () {
          if (!mounted || gen != _generation) return;
          setState(() => _ready = true);
          widget.onReadyChanged(true);
          _startDriftSync();
        };
        controller.onSizeChanged = () {
          if (mounted && gen == _generation) setState(() {});
        };
        controller.onError = () {
          if (!mounted || gen != _generation) return;
          widget.onError();
        };
        if (controller.isReady) {
          setState(() => _ready = true);
          widget.onReadyChanged(true);
          _startDriftSync();
        } else if (controller.hasFailed) {
          widget.onError();
        }
      } catch (_) {
        if (mounted && gen == _generation) widget.onError();
      }
      return;
    }

    // Fallback VideoPlayerController for desktop/tests
    try {
      final fb = VideoPlayerController.networkUrl(
        widget.clip.videoUrl,
        httpHeaders: widget.clip.headers,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await fb.initialize();
      if (!mounted || gen != _generation) {
        await fb.dispose();
        return;
      }
      await fb.setVolume(0);
      await fb.setLooping(!widget.clip.isFullYouTubeVideo);
      if (initialOffset > Duration.zero) {
        await fb.seekTo(initialOffset);
      }
      if (widget.isPlaying) {
        await fb.play();
      }
      _fallback = fb;
      setState(() => _ready = true);
      widget.onReadyChanged(true);
      _startDriftSync();
    } catch (_) {
      if (mounted && gen == _generation) widget.onError();
    }
  }

  @override
  void dispose() {
    _generation++;
    _syncTimer?.cancel();
    final native = _native;
    final fb = _fallback;
    _native = null;
    _fallback = null;
    if (native != null) unawaited(native.dispose());
    if (fb != null) unawaited(fb.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final native = _native;
    if (native != null && _ready && native.size.width > 0 && native.size.height > 0) {
      final rot = native.rotationDegrees;
      final swapped = rot == 90 || rot == 270;
      final w = swapped ? native.size.height : native.size.width;
      final h = swapped ? native.size.width : native.size.height;
      return AnimatedOpacity(
        opacity: _ready ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 220),
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: w,
              height: h,
              child: Texture(textureId: native.textureId),
            ),
          ),
        ),
      );
    }
    final fb = _fallback;
    if (fb != null && _ready && fb.value.isInitialized) {
      return AnimatedOpacity(
        opacity: _ready ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 220),
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: fb.value.size.width,
            height: fb.value.size.height,
            child: VideoPlayer(fb),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Fullscreen landscape-capable video viewer opened from Wave's `⛶` button.
class _WaveFullscreenVideoPage extends ConsumerStatefulWidget {
  const _WaveFullscreenVideoPage({
    required this.clip,
    required this.artworkSource,
    required this.artworkFallback,
    required this.onTogglePlayPause,
    required this.onSeek,
  });

  final VideoPreviewClip clip;
  final String? artworkSource;
  final String? artworkFallback;
  final Future<void> Function() onTogglePlayPause;
  final Future<void> Function(Duration) onSeek;

  @override
  ConsumerState<_WaveFullscreenVideoPage> createState() =>
      _WaveFullscreenVideoPageState();
}

class _WaveFullscreenVideoPageState
    extends ConsumerState<_WaveFullscreenVideoPage> {
  bool _controlsVisible = true;
  Timer? _hideTimer;
  int _seekRevision = 0;
  Duration _seekTarget = Duration.zero;

  @override
  void initState() {
    super.initState();
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    _scheduleHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  Future<void> _seek(Duration pos) async {
    setState(() {
      _seekTarget = pos;
      _seekRevision++;
    });
    _scheduleHide();
    await widget.onSeek(pos);
  }

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(playerControllerProvider).asData?.value;
    final isPlaying = snap?.wantsToPlay ?? false;
    final position = snap?.position ?? Duration.zero;
    final duration = snap?.duration ?? widget.clip.duration ?? Duration.zero;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(() => _controlsVisible = !_controlsVisible);
          if (_controlsVisible) _scheduleHide();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            _WaveSyncedVideoSurface(
              clip: widget.clip,
              position: position,
              duration: duration,
              isPlaying: isPlaying,
              seekRevision: _seekRevision,
              seekTarget: _seekTarget,
              onReadyChanged: (_) {},
              onError: () {},
            ),
            IgnorePointer(
              ignoring: !_controlsVisible,
              child: AnimatedOpacity(
                opacity: _controlsVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: Container(
                  color: Colors.black.withValues(alpha: 0.45),
                  child: SafeArea(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      snap?.title ?? widget.clip.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      snap?.artist ?? widget.clip.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () => Navigator.of(context).pop(),
                                icon: const Icon(
                                  Icons.fullscreen_exit_rounded,
                                  color: Colors.white,
                                  size: 28,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: () {
                                final next = position - const Duration(seconds: 10);
                                unawaited(
                                  _seek(next < Duration.zero ? Duration.zero : next),
                                );
                              },
                              icon: const Icon(
                                Icons.replay_10_rounded,
                                color: Colors.white,
                                size: 38,
                              ),
                            ),
                            const SizedBox(width: 28),
                            Material(
                              color: Colors.white.withValues(alpha: 0.20),
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () {
                                  _scheduleHide();
                                  unawaited(widget.onTogglePlayPause());
                                },
                                child: SizedBox(
                                  width: 64,
                                  height: 64,
                                  child: Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 38,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 28),
                            IconButton(
                              onPressed: () {
                                var next = position + const Duration(seconds: 10);
                                if (duration > Duration.zero && next > duration) {
                                  next = duration;
                                }
                                unawaited(_seek(next));
                              },
                              icon: const Icon(
                                Icons.forward_10_rounded,
                                color: Colors.white,
                                size: 38,
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: _WaveExpandableSeekBar(
                            position: position,
                            duration: duration,
                            onSeek: _seek,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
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
      color: Colors.white.withValues(alpha: 0.11),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 16.5),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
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
            trackHeight: dragging ? 6.0 : 2.2,
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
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
        _tab('LETRA', false, onSelectLyrics),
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

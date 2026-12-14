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

enum _WaveSheetTab { none, upNext, lyrics, related }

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
  bool _videoMasteringAudio = false;
  bool _videoDesiredPlaying = true;
  Duration _videoPosition = Duration.zero;
  Duration _videoDuration = Duration.zero;
  Duration _initialVideoStartPos = Duration.zero;
  String _lastTrackId = '';
  int _seekRevision = 0;
  Duration _seekTarget = Duration.zero;

  void _enterVideoMode() {
    if (_videoMode) return;
    HapticFeedback.selectionClick();
    final snap = widget.snapshot;
    setState(() {
      _videoMode = true;
      _videoMasteringAudio = false;
      _videoDesiredPlaying = snap?.wantsToPlay ?? true;
      _initialVideoStartPos = snap?.position ?? Duration.zero;
      _videoPosition = _initialVideoStartPos;
      _videoDuration = snap?.duration ?? Duration.zero;
    });
  }

  void _exitVideoMode({bool handoffToAudio = true}) {
    if (!_videoMode && !_videoMasteringAudio) return;
    final wasMastering = _videoMasteringAudio;
    final wasPlaying = _videoDesiredPlaying;
    final lastPos = _videoPosition;
    final audioDur = widget.snapshot?.duration;
    setState(() {
      _videoMode = false;
      _videoMasteringAudio = false;
    });
    if (handoffToAudio && wasMastering && wasPlaying) {
      final target = audioDur != null && audioDur > Duration.zero && lastPos > audioDur
          ? Duration.zero
          : lastPos;
      unawaited(
        widget.actions.seek(target).then((_) => widget.actions.resumeAudio()),
      );
    }
  }

  void _handleCollapse() {
    if (_videoMode || _videoMasteringAudio) {
      _exitVideoMode(handoffToAudio: true);
    }
    widget.onCollapse();
  }

  Future<void> _togglePlayPause() async {
    HapticFeedback.lightImpact();
    if (_videoMode && _videoMasteringAudio) {
      setState(() => _videoDesiredPlaying = !_videoDesiredPlaying);
      return;
    }
    if (_videoMode) {
      setState(() => _videoDesiredPlaying = !(widget.snapshot?.wantsToPlay ?? false));
    }
    await widget.actions.togglePlayPause();
  }

  Future<void> _seekAndSync(Duration target) async {
    if (mounted) {
      setState(() {
        _seekTarget = target;
        _seekRevision++;
        if (_videoMode && _videoMasteringAudio) {
          _videoPosition = target;
        } else if (_videoMode) {
          _initialVideoStartPos = target;
        }
      });
    }
    if (_videoMode && _videoMasteringAudio) {
      // Video ExoPlayer is the single master clock for both video & audio.
      return;
    }
    await widget.actions.seek(target);
  }

  Future<void> _skipTrack(Future<void> Function() action) async {
    HapticFeedback.selectionClick();
    if (_videoMode) {
      setState(() {
        _videoMasteringAudio = false;
        _videoDesiredPlaying = true;
        _initialVideoStartPos = Duration.zero;
        _videoPosition = Duration.zero;
        _videoDuration = Duration.zero;
      });
    }
    await action();
  }

  @override
  void didUpdateWidget(covariant YouTubeMusicNowPlaying oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible && !widget.visible) {
      if (_sheetTab != _WaveSheetTab.none) {
        _sheetTab = _WaveSheetTab.none;
      }
      if (_videoMode || _videoMasteringAudio) {
        final wasMastering = _videoMasteringAudio;
        final wasPlaying = _videoDesiredPlaying;
        final lastPos = _videoPosition;
        final audioDur = widget.snapshot?.duration;
        _videoMode = false;
        _videoMasteringAudio = false;
        if (wasMastering && wasPlaying) {
          final target =
              audioDur != null && audioDur > Duration.zero && lastPos > audioDur
              ? Duration.zero
              : lastPos;
          unawaited(
            widget.actions.seek(target).then((_) => widget.actions.resumeAudio()),
          );
        }
      }
    }
    final newTrackId =
        '${widget.snapshot?.trackId ?? ''}|${widget.snapshot?.title ?? ''}';
    if (newTrackId != _lastTrackId) {
      _lastTrackId = newTrackId;
      if (_videoMode) {
        _videoMasteringAudio = false;
        _initialVideoStartPos = Duration.zero;
        _videoPosition = Duration.zero;
        _videoDuration = widget.snapshot?.duration ?? Duration.zero;
        _videoDesiredPlaying = true;
      }
    }
  }

  void _openTab(_WaveSheetTab tab) {
    HapticFeedback.selectionClick();
    if (_videoMode || _videoMasteringAudio) {
      _exitVideoMode(handoffToAudio: true);
    }
    setState(() {
      _sheetTab = _sheetTab == tab ? _WaveSheetTab.none : tab;
    });
  }

  @override
  Widget build(BuildContext context) {
    final snap = widget.snapshot;
    final title = snap?.title?.trim().isNotEmpty == true
        ? snap!.title!.trim()
        : skinStringsOf(context).choose('Nada sonando', 'Nothing playing');
    final artist = snap?.artist?.trim().isNotEmpty == true
        ? snap!.artist!.trim()
        : 'Inutix Music';
    final position = (_videoMode && _videoMasteringAudio)
        ? _videoPosition
        : (snap?.position ?? Duration.zero);
    final duration = (_videoMode && _videoMasteringAudio && _videoDuration > Duration.zero)
        ? _videoDuration
        : snap?.duration;
    final isPlaying = (_videoMode && _videoMasteringAudio)
        ? _videoDesiredPlaying
        : (snap?.wantsToPlay ?? false);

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
                              onSelectLyrics: () async {
                                HapticFeedback.selectionClick();
                                final previous = _sheetTab;
                                setState(
                                  () => _sheetTab = _WaveSheetTab.lyrics,
                                );
                                await widget.actions.openLyrics();
                                if (mounted &&
                                    _sheetTab == _WaveSheetTab.lyrics) {
                                  setState(() => _sheetTab = previous);
                                }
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
                      onPressed: _handleCollapse,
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
                        _exitVideoMode(handoffToAudio: true);
                      },
                      onSelectVideo: _enterVideoMode,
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
                      unawaited(_skipTrack(widget.actions.playNext));
                    } else if (v > 250) {
                      unawaited(_skipTrack(widget.actions.playPrevious));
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
                              initialPosition: _initialVideoStartPos,
                              currentPosition: position,
                              currentDuration: duration ?? Duration.zero,
                              seekRevision: _seekRevision,
                              seekTarget: _seekTarget,
                              onMasterAudioReady: (videoDur) {
                                // Video + its own YouTube audio are now locked
                                // on one ExoPlayer hardware clock -> pause the
                                // background audio engine for 0.0 ms drift!
                                unawaited(widget.actions.pauseAudio());
                                if (mounted) {
                                  setState(() {
                                    _videoMasteringAudio = true;
                                    if (videoDur > Duration.zero) {
                                      _videoDuration = videoDur;
                                    }
                                  });
                                }
                              },
                              onVideoPositionChanged: (pos, dur) {
                                if (!mounted || !_videoMasteringAudio) return;
                                setState(() {
                                  _videoPosition = pos;
                                  if (dur > Duration.zero) _videoDuration = dur;
                                });
                              },
                              onVideoEnded: () {
                                unawaited(_skipTrack(widget.actions.playNext));
                              },
                              onFullscreenSync: (pos, playing) {
                                if (!mounted) return;
                                setState(() {
                                  _initialVideoStartPos = pos;
                                  _videoPosition = pos;
                                  _videoDesiredPlaying = playing;
                                });
                              },
                              onTogglePlayPause: _togglePlayPause,
                              onSeek: _seekAndSync,
                              onSwitchToSong: () {
                                HapticFeedback.selectionClick();
                                _exitVideoMode(handoffToAudio: true);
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
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                          width: 0.7,
                        ),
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
                                        ? Icons.thumb_up_alt_rounded
                                        : Icons.thumb_up_alt_outlined,
                                    color: Colors.white.withValues(alpha: 0.94),
                                    size: 16.5,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    skinStringsOf(context).choose('Me gusta', 'Like'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -0.1,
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
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 11),
                              child: Icon(
                                Icons.thumb_down_alt_outlined,
                                color: Colors.white.withValues(alpha: 0.94),
                                size: 16.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.playlist_add_rounded,
                      iconSize: 17.5,
                      label: skinStringsOf(context).choose('Guardar', 'Save'),
                      onTap: () => unawaited(widget.actions.openSave()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.share_outlined,
                      label: skinStringsOf(context).choose('Compartir', 'Share'),
                      onTap: () => unawaited(widget.actions.openShare()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.equalizer_rounded,
                      label: skinStringsOf(context).choose('Efectos', 'Effects'),
                      onTap: () => unawaited(widget.actions.openEffects()),
                    ),
                    const SizedBox(width: 8),
                    _WaveActionChip(
                      icon: Icons.bedtime_outlined,
                      label: skinStringsOf(context).choose('Temporizador', 'Sleep Timer'),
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
                      duration: duration,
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
                                unawaited(_skipTrack(widget.actions.playPrevious));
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
                                onTap: () => unawaited(_togglePlayPause()),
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
                                unawaited(_skipTrack(widget.actions.playNext));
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
            key: ValueKey('wave-mode-song'),
            label: skinStringsOf(context).choose('Canción', 'Song'),
            selected: !videoSelected,
            onTap: onSelectSong,
          ),
          _segment(
            key: ValueKey('wave-mode-video'),
            label: skinStringsOf(context).choose('Video', 'Video'),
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
/// with BOTH the 720p H.264 video stream AND the matching audio stream from
/// the EXACT same YouTube videoId, merging them on a SINGLE Media3 ExoPlayer
/// (`MergingMediaSource`) so video & audio share one hardware clock (0.0 ms
/// lip-sync drift — video predominates just like official YouTube Music!).
class _WaveVideoStage extends ConsumerStatefulWidget {
  const _WaveVideoStage({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallback,
    required this.visible,
    required this.isPlaying,
    required this.initialPosition,
    required this.currentPosition,
    required this.currentDuration,
    required this.seekRevision,
    required this.seekTarget,
    required this.onMasterAudioReady,
    required this.onVideoPositionChanged,
    required this.onVideoEnded,
    required this.onFullscreenSync,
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
  final Duration initialPosition;
  final Duration currentPosition;
  final Duration currentDuration;
  final int seekRevision;
  final Duration seekTarget;
  final ValueChanged<Duration> onMasterAudioReady;
  final void Function(Duration position, Duration duration) onVideoPositionChanged;
  final VoidCallback onVideoEnded;
  final void Function(Duration position, bool playing) onFullscreenSync;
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
  bool _fullscreenOpen = false;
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
    final current = widget.currentPosition;
    final total = widget.currentDuration;
    var next = current + delta;
    if (next < Duration.zero) next = Duration.zero;
    if (total > Duration.zero && next > total) {
      next = total;
    }
    HapticFeedback.selectionClick();
    await widget.onSeek(next);
  }

  Future<void> _openFullscreen(VideoPreviewClip clip) async {
    _overlayTimer?.cancel();
    if (mounted) {
      setState(() {
        _overlayVisible = false;
        _fullscreenOpen = true;
      });
    }
    final result = await Navigator.of(context).push<({Duration position, bool playing})>(
      MaterialPageRoute<({Duration position, bool playing})>(
        fullscreenDialog: true,
        builder: (_) => _WaveFullscreenVideoPage(
          clip: clip,
          title: widget.snapshot?.title ?? clip.title,
          artist: widget.snapshot?.artist ?? clip.artist,
          startPosition: widget.currentPosition,
          initialDuration: widget.currentDuration,
          initialPlaying: widget.isPlaying,
          onVideoEnded: widget.onVideoEnded,
        ),
      ),
    );
    if (mounted) {
      if (result != null) {
        widget.onFullscreenSync(result.position, result.playing);
      }
      setState(() => _fullscreenOpen = false);
    }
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
        loading ||
        (activeClip != null && !_decoderReady && widget.visible && !_fullscreenOpen);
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
              // Subtle cover backdrop only until the first video frame renders
              if (!_decoderReady || _fullscreenOpen)
                Opacity(
                  opacity: 0.34,
                  child: SkinArtwork(
                    source: widget.artworkSource,
                    fallbackSource: widget.artworkFallback,
                    borderRadius: 0,
                    cacheWidth: 720,
                  ),
                ),
              if (activeClip != null && !_fullscreenOpen)
                _WaveUnifiedVideoSurface(
                  key: ValueKey(
                    'wave-unified-${activeClip.youtubeVideoId ?? ''}-${activeClip.videoUrl}',
                  ),
                  clip: activeClip,
                  startPosition: widget.initialPosition,
                  durationHint: widget.currentDuration > Duration.zero
                      ? widget.currentDuration
                      : (activeClip.duration ?? Duration.zero),
                  isPlaying: widget.isPlaying && widget.visible,
                  enableAudio: activeClip.isFullYouTubeVideo,
                  seekRevision: widget.seekRevision,
                  seekTarget: widget.seekTarget,
                  onReady: (dur) {
                    if (mounted && !_decoderReady) {
                      setState(() => _decoderReady = true);
                    }
                    if (activeClip.isFullYouTubeVideo) {
                      widget.onMasterAudioReady(dur);
                    }
                  },
                  onPositionChanged: widget.onVideoPositionChanged,
                  onEnded: () {
                    if (activeClip.isFullYouTubeVideo) {
                      widget.onVideoEnded();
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
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Text(
                          skinStringsOf(context).choose('Cargando video...', 'Loading video...'),
                          style: const TextStyle(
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
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.videocam_off_outlined,
                            color: Colors.white70,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            skinStringsOf(context).choose('Sin video disponible · Volver a Canción', 'Video unavailable · Back to Song'),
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
                ),
              // Official YouTube Music tap-to-reveal video overlay controls
              if (activeClip != null && _decoderReady && !_fullscreenOpen)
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

/// Unified single-ExoPlayer video+audio texture surface (`MergingMediaSource`
/// on Android Media3) so video & audio share ONE hardware clock (0.0 ms drift).
class _WaveUnifiedVideoSurface extends StatefulWidget {
  const _WaveUnifiedVideoSurface({
    required this.clip,
    required this.startPosition,
    required this.durationHint,
    required this.isPlaying,
    required this.enableAudio,
    required this.seekRevision,
    required this.seekTarget,
    required this.onReady,
    required this.onPositionChanged,
    required this.onEnded,
    required this.onError,
    super.key,
  });

  final VideoPreviewClip clip;
  final Duration startPosition;
  final Duration durationHint;
  final bool isPlaying;
  final bool enableAudio;
  final int seekRevision;
  final Duration seekTarget;
  final ValueChanged<Duration> onReady;
  final void Function(Duration position, Duration duration) onPositionChanged;
  final VoidCallback onEnded;
  final VoidCallback onError;

  @override
  State<_WaveUnifiedVideoSurface> createState() =>
      _WaveUnifiedVideoSurfaceState();
}

class _WaveUnifiedVideoSurfaceState extends State<_WaveUnifiedVideoSurface> {
  InutilCanvasController? _native;
  VideoPlayerController? _fallback;
  Timer? _posTimer;
  bool _ready = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant _WaveUnifiedVideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clip.videoUrl != widget.clip.videoUrl ||
        oldWidget.clip.audioUrl != widget.clip.audioUrl) {
      unawaited(_open());
      return;
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      unawaited(_setPlaying(widget.isPlaying));
    }
    if (oldWidget.seekRevision != widget.seekRevision) {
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

  void _startPositionTicker() {
    _posTimer?.cancel();
    if (!widget.enableAudio) return;
    _posTimer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (!mounted || !_ready) return;
      final native = _native;
      if (native != null && !native.isDisposed) {
        final pos = await native.getPosition();
        if (!mounted || native.isDisposed) return;
        widget.onPositionChanged(
          pos,
          native.duration > Duration.zero ? native.duration : widget.durationHint,
        );
        return;
      }
      final fb = _fallback;
      if (fb != null && fb.value.isInitialized) {
        widget.onPositionChanged(fb.value.position, fb.value.duration);
      }
    });
  }

  Future<void> _open() async {
    final gen = ++_generation;
    _posTimer?.cancel();
    final prevNative = _native;
    final prevFallback = _fallback;
    _native = null;
    _fallback = null;
    _ready = false;
    if (prevFallback != null) unawaited(prevFallback.dispose());
    if (prevNative != null) {
      try {
        await prevNative.dispose();
      } catch (_) {}
      if (!mounted || gen != _generation) return;
    }

    final initialOffset = widget.enableAudio ? widget.startPosition : Duration.zero;

    if (InutilCanvasEngine.shouldUseNativeAndroidEngine(
      VideoPlayerPlatform.instance,
    )) {
      try {
        final controller = await InutilCanvasEngine.create(
          uri: widget.clip.videoUrl,
          headers: widget.clip.headers,
          audioUri: widget.enableAudio ? widget.clip.audioUrl : null,
          audioHeaders: widget.enableAudio
              ? widget.clip.audioHeaders
              : const <String, String>{},
          enableAudio: widget.enableAudio,
          startOffset: initialOffset,
          durationHint: widget.durationHint,
          playing: widget.isPlaying,
          looping: !widget.enableAudio,
          allowShortStartOffset: true,
        );
        if (!mounted || gen != _generation) {
          await controller.dispose();
          return;
        }
        _native = controller;
        void markReady() {
          if (!mounted || gen != _generation) return;
          setState(() => _ready = true);
          final dur = controller.duration > Duration.zero
              ? controller.duration
              : widget.durationHint;
          widget.onReady(dur);
          _startPositionTicker();
        }
        controller.onReady = markReady;
        controller.onSizeChanged = () {
          if (mounted && gen == _generation) setState(() {});
        };
        controller.onEnded = () {
          if (mounted && gen == _generation) widget.onEnded();
        };
        controller.onError = () {
          if (!mounted || gen != _generation) return;
          widget.onError();
        };
        if (controller.isReady) {
          markReady();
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
      );
      await fb.initialize();
      if (!mounted || gen != _generation) {
        await fb.dispose();
        return;
      }
      await fb.setVolume(widget.enableAudio ? 1.0 : 0.0);
      await fb.setLooping(!widget.enableAudio);
      if (initialOffset > Duration.zero) {
        await fb.seekTo(initialOffset);
      }
      if (widget.isPlaying) {
        await fb.play();
      }
      _fallback = fb;
      setState(() => _ready = true);
      widget.onReady(fb.value.duration);
      _startPositionTicker();
    } catch (_) {
      if (mounted && gen == _generation) widget.onError();
    }
  }

  @override
  void dispose() {
    _generation++;
    _posTimer?.cancel();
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
    if (native != null &&
        _ready &&
        native.size.width > 0 &&
        native.size.height > 0) {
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

/// Fullscreen landscape-capable unified video+audio viewer opened from Wave's `⛶` button.
class _WaveFullscreenVideoPage extends StatefulWidget {
  const _WaveFullscreenVideoPage({
    required this.clip,
    required this.title,
    required this.artist,
    required this.startPosition,
    required this.initialDuration,
    required this.initialPlaying,
    required this.onVideoEnded,
  });

  final VideoPreviewClip clip;
  final String title;
  final String artist;
  final Duration startPosition;
  final Duration initialDuration;
  final bool initialPlaying;
  final VoidCallback onVideoEnded;

  @override
  State<_WaveFullscreenVideoPage> createState() =>
      _WaveFullscreenVideoPageState();
}

class _WaveFullscreenVideoPageState extends State<_WaveFullscreenVideoPage> {
  bool _controlsVisible = true;
  late bool _isPlaying = widget.initialPlaying;
  late Duration _position = widget.startPosition;
  late Duration _duration = widget.initialDuration;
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
      _position = pos;
      _seekTarget = pos;
      _seekRevision++;
    });
    _scheduleHide();
  }

  void _exitFullscreen() {
    Navigator.of(context).pop((position: _position, playing: _isPlaying));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitFullscreen();
      },
      child: Scaffold(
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
              _WaveUnifiedVideoSurface(
                clip: widget.clip,
                startPosition: widget.startPosition,
                durationHint: widget.initialDuration,
                isPlaying: _isPlaying,
                enableAudio: widget.clip.isFullYouTubeVideo,
                seekRevision: _seekRevision,
                seekTarget: _seekTarget,
                onReady: (dur) {
                  if (mounted && dur > Duration.zero) {
                    setState(() => _duration = dur);
                  }
                },
                onPositionChanged: (pos, dur) {
                  if (!mounted) return;
                  setState(() {
                    _position = pos;
                    if (dur > Duration.zero) _duration = dur;
                  });
                },
                onEnded: () {
                  _exitFullscreen();
                  widget.onVideoEnded();
                },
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        widget.artist,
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
                                  onPressed: _exitFullscreen,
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
                                  final next =
                                      _position - const Duration(seconds: 10);
                                  unawaited(
                                    _seek(
                                      next < Duration.zero
                                          ? Duration.zero
                                          : next,
                                    ),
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
                                    setState(() => _isPlaying = !_isPlaying);
                                  },
                                  child: SizedBox(
                                    width: 64,
                                    height: 64,
                                    child: Icon(
                                      _isPlaying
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
                                  var next =
                                      _position + const Duration(seconds: 10);
                                  if (_duration > Duration.zero &&
                                      next > _duration) {
                                    next = _duration;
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
                              position: _position,
                              duration: _duration,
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
      ),
    );
  }
}

class _WaveActionChip extends StatelessWidget {
  const _WaveActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconSize = 16.5,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 0.7,
        ),
      ),
      child: Material(
        color: Colors.transparent,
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
                Icon(
                  icon,
                  color: Colors.white.withValues(alpha: 0.94),
                  size: iconSize,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                ),
              ],
            ),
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
        _tab(skinStringsOf(context).choose('A CONTINUACIÓN', 'UP NEXT'), activeTab == _WaveSheetTab.upNext, onSelectUpNext),
        _tab(skinStringsOf(context).choose('LETRA', 'LYRICS'), activeTab == _WaveSheetTab.lyrics, onSelectLyrics),
        _tab(skinStringsOf(context).choose('SIMILARES', 'RELATED'), activeTab == _WaveSheetTab.related, onSelectRelated),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skinStringsOf(context).choose('Reproduciendo desde', 'Playing from'),
                      style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 12),
                    ),
                    Text(
                      skinStringsOf(context).choose('Tu cola de reproducción', 'Your playing queue'),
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
                label: skinStringsOf(context).choose('Aleatorio', 'Shuffle'),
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
              ? Center(
                  child: Text(
                    skinStringsOf(context).choose('No hay canciones en la cola', 'No songs in queue'),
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
          Padding(
            padding: EdgeInsets.fromLTRB(16, 18, 16, 10),
            child: Text(
              skinStringsOf(context).choose('Artistas similares', 'Similar artists'),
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

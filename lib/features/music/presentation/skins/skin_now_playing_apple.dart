import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/player/player_service.dart';
import '../../domain/entities/lyric_line.dart';
import '../../domain/entities/lyrics_document.dart';
import '../providers/music_providers.dart';
import '../widgets/inutil_logo.dart';
import 'apple_sf_icons.dart';
import 'skin_data_bridge.dart';
import 'skin_now_playing.dart';

/// Official Apple Music iOS 26 full-screen Now Playing view:
/// - Blurred dynamic artwork color backdrop
/// - Standard mode: large centered rounded artwork (scales smoothly on pause/play,
///   or full-bleed when Apple Animated Artwork / Spotify Canvas is enabled) with
///   title, artist, star, and `...` BELOW the artwork right above the seekbar
/// - Inline synced lyrics mode: tapping the bottom-left lyrics bubble smoothly
///   transitions the header to the compact 48×48 cover row with live synced
///   lyrics in the center (tap any line to seek)
/// - Authentic iOS 26 pill-track seekbar (`1:21` / `−2:06` in SF Pro tabular
///   figures), `<<` / `||` / `>>` flat transport, pill volume slider, and 3
///   bottom glyphs.
class AppleMusicNowPlaying extends ConsumerStatefulWidget {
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
  ConsumerState<AppleMusicNowPlaying> createState() =>
      _AppleMusicNowPlayingState();
}

enum _ApplePlayerPanel { artwork, lyrics, queue }

class _AppleMusicNowPlayingState extends ConsumerState<AppleMusicNowPlaying> {
  _ApplePlayerPanel _panel = _ApplePlayerPanel.artwork;

  bool get _lyricsMode => _panel == _ApplePlayerPanel.lyrics;
  bool get _queueMode => _panel == _ApplePlayerPanel.queue;

  @override
  void didUpdateWidget(covariant AppleMusicNowPlaying oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible &&
        oldWidget.visible &&
        _panel != _ApplePlayerPanel.artwork) {
      _panel = _ApplePlayerPanel.artwork;
    }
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
    final position = snap?.position ?? Duration.zero;
    final duration = snap?.duration ?? Duration.zero;
    final isPlaying = snap?.wantsToPlay ?? false;
    // Apple Music iOS 26 Now Playing uses immersive full-bleed edge-to-edge
    // artwork with a soft progressive bottom dissolve into the blurred frosted
    // atmospheric backdrop (matching official iOS 26 Cruel World reference).
    final usesFullBleedArt = _panel == _ApplePlayerPanel.artwork;
    final hasQueueModifier =
        (snap?.shuffleEnabled ?? false) ||
        (snap?.repeatMode != null &&
            snap!.repeatMode != PlaybackRepeatMode.off);
    final screenSize = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    // Lower the full-bleed cover cleanly below the status bar + drag grabber
    // (~topInset + 22dp) with balanced height (~1.12× viewport width) so covers
    // & 3:4 animated masters never sit too high or feel over-zoomed.
    final fullBleedTop = topInset + 22.0;
    final fullBleedHeight = (screenSize.width * 1.12).clamp(
      screenSize.height * 0.44,
      screenSize.height * 0.54,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Dynamic blurred artwork backdrop (authentic iOS 26 color bleed).
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 58, sigmaY: 58),
              child: Transform.scale(
                scale: 1.30,
                child: SkinArtwork(
                  source: widget.artworkSource,
                  fallbackSource: widget.artworkFallback,
                  borderRadius: 0,
                  cacheWidth: 320,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: _lyricsMode ? 0.42 : 0.14),
                    Colors.black.withValues(alpha: _lyricsMode ? 0.48 : 0.24),
                    Colors.black.withValues(alpha: _lyricsMode ? 0.66 : 0.44),
                  ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
            ),
          ),
          // 2. Full-bleed edge-to-edge iOS 26 artwork with progressive bottom
          //    feathering seamlessly melting into the blurred backdrop behind
          //    the title & controls (matches official Apple Music iOS 26).
          if (usesFullBleedArt)
            Positioned(
              top: fullBleedTop,
              left: 0,
              right: 0,
              height: fullBleedHeight,
              child: Opacity(
                opacity: widget.hideArtwork ? 0 : 1,
                child: GestureDetector(
                  onTap: widget.actions.openArtworkStyleSheet,
                  child: ShaderMask(
                    shaderCallback: (rect) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.white,
                        Colors.white,
                        Color(0xB3FFFFFF),
                        Colors.transparent,
                      ],
                      stops: [0.0, 0.06, 0.72, 0.89, 1.0],
                    ).createShader(rect),
                    blendMode: BlendMode.dstIn,
                    child: ClipRect(
                      child: SkinNowPlayingArtwork(
                        key: widget.artworkKey,
                        snapshot: snap,
                        artworkSource: widget.artworkSource,
                        artworkFallbackSource: widget.artworkFallback,
                        visible: widget.visible && !widget.hideArtwork,
                        borderRadius: 0,
                        preferVertical: true,
                        autoFitInsetArtwork: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        // 2b. Subtle top status-bar scrim so white clock/signal icons stay
        // crisp even over bright full-bleed covers.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 112,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.42),
                    Colors.black.withValues(alpha: 0.14),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
            ),
          ),
        ),
        // 3. Foreground chrome & controls.
        SafeArea(
          child: Column(
            children: [
              // Native iOS drag grabber pill.
              _CollapseDragDetector(
                onCollapse: widget.onCollapse,
                child: GestureDetector(
                  onTap: widget.onCollapse,
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox(
                    height: 28,
                    child: Center(
                      child: Container(
                        width: 38,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.36),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_lyricsMode || _queueMode) ...[
                // Compact top row (48×48 cover + title/artist + ★ + •••) shared
                // by both Lyrics and inline Up Next Queue modes. Wrapped in
                // _CollapseDragDetector so swiping down anywhere on the header
                // collapses the player cleanly.
                _CollapseDragDetector(
                  onCollapse: widget.onCollapse,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 6, 16, 10),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () => setState(
                            () => _panel = _ApplePlayerPanel.artwork,
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.32),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: SkinArtwork(
                              source: widget.artworkSource,
                              fallbackSource: widget.artworkFallback,
                              width: 48,
                              height: 48,
                              borderRadius: 8,
                              cacheWidth: 160,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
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
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.25,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 1),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => unawaited(widget.actions.openArtist()),
                                child: Text(
                                  artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.68),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _ApplePlayerActionGlyph(
                          icon: widget.actions.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          color: widget.actions.isFavorite
                              ? const Color(0xFFFA243C)
                              : Colors.white,
                          onTap: widget.actions.toggleFavorite,
                        ),
                        const SizedBox(width: 6),
                        _ApplePlayerActionGlyph(
                          key: const ValueKey('apple-player-add-to-playlist-compact'),
                          icon: Icons.playlist_add_rounded,
                          color: Colors.white,
                          onTap: widget.actions.openSave,
                        ),
                        const SizedBox(width: 6),
                        _ApplePlayerActionGlyph(
                          icon: Icons.more_horiz_rounded,
                          color: Colors.white,
                          onTap: widget.actions.openOverflowMenu,
                        ),
                      ],
                    ),
                  ),
                ),
                // Live synced lyrics OR inline Up Next queue stage.
                Expanded(
                  child: _lyricsMode
                      ? _AppleInlineLyricsStage(
                          position: position,
                          onSeek: widget.actions.seek,
                          onCollapse: widget.onCollapse,
                        )
                      : _AppleInlineQueueStage(
                          shuffleEnabled: snap?.shuffleEnabled ?? false,
                          repeatMode:
                              snap?.repeatMode ?? PlaybackRepeatMode.off,
                          onToggleShuffle: widget.actions.toggleShuffle,
                          onCycleRepeat: widget.actions.cycleRepeat,
                          onOpenEffects: widget.actions.openEffects,
                          onCollapse: widget.onCollapse,
                        ),
                ),
              ] else ...[
                // Standard Now Playing stage: either centered rounded square
                // cover (with Apple's pause/play scale spring) or transparent
                // spacer over the full-bleed animated cover above.
                Expanded(
                  child: _CollapseDragDetector(
                    onCollapse: widget.onCollapse,
                    child: usesFullBleedArt
                        ? const SizedBox.expand()
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              child: AnimatedScale(
                                scale: isPlaying ? 1.0 : 0.90,
                                duration: const Duration(milliseconds: 380),
                                curve: Curves.easeOutBack,
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: Opacity(
                                    opacity: widget.hideArtwork ? 0 : 1,
                                    child: Container(
                                      key: widget.artworkKey,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: isPlaying ? 0.48 : 0.30,
                                            ),
                                            blurRadius: isPlaying ? 40 : 24,
                                            offset: const Offset(0, 18),
                                          ),
                                        ],
                                      ),
                                      child: GestureDetector(
                                        onTap: widget
                                            .actions
                                            .openArtworkStyleSheet,
                                        child: SkinNowPlayingArtwork(
                                          snapshot: snap,
                                          artworkSource: widget.artworkSource,
                                          artworkFallbackSource:
                                              widget.artworkFallback,
                                          visible:
                                              widget.visible &&
                                              !widget.hideArtwork,
                                          borderRadius: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
                // Title + Artist + ★ + ••• directly BELOW the artwork.
                _morphStaggered(
                  widget.morphAnimation,
                  Padding(
                    padding: const EdgeInsets.fromLTRB(26, 4, 22, 14),
                    child: Row(
                      children: [
                        Expanded(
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
                                    fontSize: 21,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.35,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => unawaited(widget.actions.openArtist()),
                                child: Text(
                                  artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    fontSize: 18,
                                    fontWeight: FontWeight.w400,
                                    letterSpacing: -0.2,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _ApplePlayerActionGlyph(
                          icon: widget.actions.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          color: widget.actions.isFavorite
                              ? const Color(0xFFFA243C)
                              : Colors.white,
                          onTap: widget.actions.toggleFavorite,
                        ),
                        const SizedBox(width: 8),
                        _ApplePlayerActionGlyph(
                          key: const ValueKey('apple-player-add-to-playlist'),
                          icon: Icons.playlist_add_rounded,
                          color: Colors.white,
                          onTap: widget.actions.openSave,
                        ),
                        const SizedBox(width: 8),
                        _ApplePlayerActionGlyph(
                          icon: Icons.more_horiz_rounded,
                          color: Colors.white,
                          onTap: widget.actions.openOverflowMenu,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              // Shared bottom control deck (seekbar, transport, volume, 3 glyphs).
              _morphStaggered(
                widget.morphAnimation,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 26),
                  child: Column(
                    children: [
                      _AppleSeekBar(
                        position: position,
                        duration: duration,
                        isLossless: widget.actions.isVerifiedLossless,
                        qualityLabel: widget.actions.appleQualityLabel,
                        onSeek: widget.actions.seek,
                      ),
                      const SizedBox(height: 22),
                      // Authentic Apple Music SF Symbol transport controls.
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _AppleTransportButton(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(widget.actions.playPrevious());
                            },
                            child: const AppleBackwardFillIcon(
                              color: Colors.white,
                              height: 25,
                            ),
                          ),
                          _AppleTransportButton(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              unawaited(widget.actions.togglePlayPause());
                            },
                            child: isPlaying
                                ? const ApplePauseFillIcon(
                                    color: Colors.white,
                                    size: 46,
                                  )
                                : const ApplePlayFillIcon(
                                    color: Colors.white,
                                    size: 46,
                                  ),
                          ),
                          _AppleTransportButton(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(widget.actions.playNext());
                            },
                            child: const AppleForwardFillIcon(
                              color: Colors.white,
                              height: 25,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      // Authentic iOS 26 pill volume slider.
                      _AppleVolumeRow(
                        volume: snap?.volume.clamp(0.0, 1.0) ?? 1.0,
                        onChanged: widget.actions.setVolume,
                      ),
                      const SizedBox(height: 16),
                      // Authentic 3-glyph bottom row: quote.bubble | airplayaudio | list.bullet.
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(widget.actions.openLyrics());
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _lyricsMode
                                    ? Colors.white.withValues(alpha: 0.88)
                                    : Colors.transparent,
                              ),
                              alignment: Alignment.center,
                              child: AppleQuoteBubbleIcon(
                                color: _lyricsMode
                                    ? const Color(0xFF1C1C1E)
                                    : Colors.white.withValues(alpha: 0.72),
                                size: 22,
                                filled: _lyricsMode,
                              ),
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(widget.actions.openEffects());
                            },
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: AppleAirPlayAudioIcon(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(
                                () => _panel = _queueMode
                                    ? _ApplePlayerPanel.artwork
                                    : _ApplePlayerPanel.queue,
                              );
                            },
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _queueMode
                                        ? Colors.white.withValues(alpha: 0.88)
                                        : Colors.transparent,
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    Icons.format_list_bulleted_rounded,
                                    color: _queueMode
                                        ? const Color(0xFF1C1C1E)
                                        : Colors.white.withValues(alpha: 0.72),
                                    size: 25,
                                  ),
                                ),
                                if (hasQueueModifier && !_queueMode)
                                  Positioned(
                                    right: 0,
                                    top: 0,
                                    child: Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.24,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        (snap?.shuffleEnabled ?? false)
                                            ? Icons.shuffle_rounded
                                            : Icons.repeat_rounded,
                                        size: 10,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      ),
    );
  }
}

class _ApplePlayerActionGlyph extends StatelessWidget {
  const _ApplePlayerActionGlyph({
    required this.icon,
    required this.color,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: Icon(icon, color: color.withValues(alpha: 0.92), size: 24),
        ),
      ),
    );
  }
}

class _AppleTransportButton extends StatefulWidget {
  const _AppleTransportButton({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  State<_AppleTransportButton> createState() => _AppleTransportButtonState();
}

class _AppleTransportButtonState extends State<_AppleTransportButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.86 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: SizedBox(
          width: 64,
          height: 58,
          child: Center(child: widget.child),
        ),
      ),
    );
  }
}

/// Official Apple Music iOS 26 pill-track seekbar with SF Pro tabular
/// timestamps (`elapsed` on left, `−remaining` on right) and smooth local
/// drag state.
class _AppleSeekBar extends StatefulWidget {
  const _AppleSeekBar({
    required this.position,
    required this.duration,
    required this.onSeek,
    this.isLossless = false,
    this.qualityLabel,
  });

  final Duration position;
  final Duration duration;
  final bool isLossless;
  final String? qualityLabel;
  final Future<void> Function(Duration) onSeek;

  @override
  State<_AppleSeekBar> createState() => _AppleSeekBarState();
}

class _AppleSeekBarState extends State<_AppleSeekBar> {
  double? _dragFraction;

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.duration.inMilliseconds;
    final hasDuration = totalMs > 0;
    final liveFraction = hasDuration
        ? (widget.position.inMilliseconds.clamp(0, totalMs) / totalMs).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final fraction = _dragFraction ?? liveFraction;
    final shownPos = hasDuration
        ? Duration(milliseconds: (fraction * totalMs).round())
        : widget.position;
    final remaining = hasDuration
        ? Duration(
            milliseconds: (totalMs - shownPos.inMilliseconds).clamp(0, totalMs),
          )
        : Duration.zero;
    final dragging = _dragFraction != null;

    return Column(
      children: [
        _ApplePillTrackSlider(
          value: fraction,
          enabled: hasDuration,
          onChangeStart: (v) => setState(() => _dragFraction = v),
          onChanged: (v) => setState(() => _dragFraction = v),
          onChangeEnd: (v) {
            setState(() => _dragFraction = null);
            if (hasDuration) {
              unawaited(
                widget.onSeek(Duration(milliseconds: (v * totalMs).round())),
              );
            }
          },
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatSkinDuration(shownPos),
              style: TextStyle(
                color: Colors.white.withValues(alpha: dragging ? 0.92 : 0.56),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (widget.isLossless)
              const AppleLosslessBadge(frameless: true)
            else if (widget.qualityLabel != null &&
                widget.qualityLabel!.isNotEmpty)
              Text(
                widget.qualityLabel!,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.48),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
            Text(
              hasDuration ? '−${formatSkinDuration(remaining)}' : '0:00',
              style: TextStyle(
                color: Colors.white.withValues(alpha: dragging ? 0.92 : 0.56),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AppleVolumeRow extends StatefulWidget {
  const _AppleVolumeRow({required this.volume, required this.onChanged});

  final double volume;
  final Future<void> Function(double) onChanged;

  @override
  State<_AppleVolumeRow> createState() => _AppleVolumeRowState();
}

class _AppleVolumeRowState extends State<_AppleVolumeRow> {
  double? _dragVolume;

  @override
  Widget build(BuildContext context) {
    final value = _dragVolume ?? widget.volume;
    return Row(
      children: [
        Icon(
          Icons.volume_mute_rounded,
          color: Colors.white.withValues(alpha: 0.62),
          size: 18,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ApplePillTrackSlider(
            value: value,
            enabled: true,
            onChangeStart: (v) => setState(() => _dragVolume = v),
            onChanged: (v) {
              setState(() => _dragVolume = v);
              unawaited(widget.onChanged(v));
            },
            onChangeEnd: (v) {
              setState(() => _dragVolume = null);
              unawaited(widget.onChanged(v));
            },
          ),
        ),
        const SizedBox(width: 10),
        Icon(
          Icons.volume_up_rounded,
          color: Colors.white.withValues(alpha: 0.62),
          size: 18,
        ),
      ],
    );
  }
}

/// Authentic iOS 26 pill-shaped track slider (no Material circle thumb; thick
/// rounded track that smoothly expands in height while dragging).
class _ApplePillTrackSlider extends StatefulWidget {
  const _ApplePillTrackSlider({
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
  });

  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<_ApplePillTrackSlider> createState() => _ApplePillTrackSliderState();
}

class _ApplePillTrackSliderState extends State<_ApplePillTrackSlider> {
  bool _dragging = false;
  double _lastDragValue = 0;

  double _fractionFor(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final clamped = widget.value.clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: widget.enabled
              ? (details) {
                  final v = _fractionFor(details.localPosition.dx, width);
                  _lastDragValue = v;
                  setState(() => _dragging = true);
                  widget.onChangeStart?.call(v);
                  widget.onChanged(v);
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (details) {
                  final v = _fractionFor(details.localPosition.dx, width);
                  _lastDragValue = v;
                  widget.onChanged(v);
                }
              : null,
          onHorizontalDragEnd: widget.enabled
              ? (_) {
                  setState(() => _dragging = false);
                  widget.onChangeEnd?.call(_lastDragValue);
                }
              : null,
          onHorizontalDragCancel: widget.enabled
              ? () {
                  setState(() => _dragging = false);
                  widget.onChangeEnd?.call(_lastDragValue);
                }
              : null,
          onTapDown: widget.enabled
              ? (details) {
                  final v = _fractionFor(details.localPosition.dx, width);
                  widget.onChanged(v);
                  widget.onChangeEnd?.call(v);
                }
              : null,
          child: SizedBox(
            height: 24,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                height: _dragging ? 11 : 7.5,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(99),
                ),
                clipBehavior: Clip.antiAlias,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: clamped,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(
                          alpha: _dragging ? 0.94 : 0.68,
                        ),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Official Apple Music iOS 26 inline synced lyrics viewport inside Now Playing.
class _AppleInlineLyricsStage extends ConsumerStatefulWidget {
  const _AppleInlineLyricsStage({
    required this.position,
    required this.onSeek,
    required this.onCollapse,
  });

  final Duration position;
  final Future<void> Function(Duration) onSeek;
  final VoidCallback onCollapse;

  @override
  ConsumerState<_AppleInlineLyricsStage> createState() =>
      _AppleInlineLyricsStageState();
}

class _AppleInlineLyricsStageState
    extends ConsumerState<_AppleInlineLyricsStage> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = <int, GlobalKey>{};
  int _lastActiveIndex = -1;
  Object? _lastLookupKey;
  double _topPullOverscroll = 0;
  bool _collapseTriggered = false;

  GlobalKey _keyForLine(int index) =>
      _lineKeys.putIfAbsent(index, GlobalKey.new);

  bool _handleLyricsScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      _topPullOverscroll = 0;
      _collapseTriggered = false;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null &&
        notification.metrics.pixels <= 0 &&
        (notification.dragDetails!.delta.dy) > 0) {
      _topPullOverscroll += notification.dragDetails!.delta.dy;
      if (!_collapseTriggered && _topPullOverscroll > 84) {
        _collapseTriggered = true;
        widget.onCollapse();
      }
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      _topPullOverscroll += -notification.overscroll;
      if (!_collapseTriggered && _topPullOverscroll > 84) {
        _collapseTriggered = true;
        widget.onCollapse();
      }
    } else if (notification is ScrollEndNotification) {
      _topPullOverscroll = 0;
      _collapseTriggered = false;
    }
    return false;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  int _findActiveIndex(List<LyricLine> lines, Duration effectivePos) {
    if (lines.isEmpty) return -1;
    var active = -1;
    for (var i = 0; i < lines.length; i++) {
      if (effectivePos >= lines[i].timestamp) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  void _scrollToIndex(int index) {
    if (index < 0) return;
    final ctx = _lineKeys[index]?.currentContext;
    if (ctx != null) {
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.26,
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeOutCubic,
        ),
      );
      return;
    }
    if (!_scrollController.hasClients) return;
    final target = (index * 92.0 - 80.0).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    unawaited(
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lookup = ref.watch(currentLyricsLookupProvider);
    if (lookup != _lastLookupKey) {
      _lastLookupKey = lookup;
      _lastActiveIndex = -1;
      _lineKeys.clear();
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
    final selected = ref.watch(selectedLyricsControllerProvider);
    final offset = ref.watch(lyricsOffsetControllerProvider);
    if (lookup == null) {
      return Center(
        child: Text(
          skinStringsOf(context).choose('Reproduce una canción para ver las letras', 'Play a song to view lyrics'),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.60),
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final effectivePos = widget.position + offset;
    final AsyncValue<LyricsDocument?> docAsync = selected != null
        ? AsyncValue.data(selected)
        : ref.watch(lyricsProvider(lookup));

    return NotificationListener<ScrollNotification>(
      onNotification: _handleLyricsScrollNotification,
      child: Stack(
        children: [
          docAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(
                color: Colors.white70,
                strokeWidth: 2.5,
              ),
            ),
            error: (_, _) => Center(
              child: Text(
                skinStringsOf(context).choose('No se pudieron cargar las letras', 'Could not load lyrics'),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            data: (doc) {
              if (doc == null || !doc.hasContent) {
                return Center(
                  child: Text(
                    skinStringsOf(context).choose('Sin letras disponibles', 'No lyrics available'),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.60),
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }
              if (doc.hasSyncedLyrics) {
                final lines = doc.lines;
                final rawActive = _findActiveIndex(lines, effectivePos);
                final activeIdx = rawActive < 0 ? 0 : rawActive;
                if (activeIdx != _lastActiveIndex) {
                  _lastActiveIndex = activeIdx;
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _scrollToIndex(activeIdx),
                  );
                }
                return ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.white,
                      Colors.white,
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.14, 0.84, 1.0],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(24, 44, 24, 110),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var index = 0; index < lines.length; index++)
                          Builder(
                            key: _keyForLine(index),
                            builder: (context) {
                              final line = lines[index];
                              final isActive = index == activeIdx;
                              final isPast = index < activeIdx;
                              final distance = (index - activeIdx).abs();
                              final blurSigma = (isActive || distance > 2)
                                  ? 0.0
                                  : (distance == 1 ? 0.9 : 1.5);
                              Widget lyricText = AnimatedOpacity(
                                duration: const Duration(milliseconds: 260),
                                opacity: isActive
                                    ? 1.0
                                    : (isPast ? 0.26 : 0.42),
                                child: AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOutCubic,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: isActive ? 31 : 26,
                                    fontWeight: FontWeight.w700,
                                    height: 1.16,
                                    letterSpacing: -0.6,
                                    shadows: isActive
                                        ? const [
                                            Shadow(
                                              color: Color(0x44000000),
                                              blurRadius: 16,
                                              offset: Offset(0, 4),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Text(line.text),
                                ),
                              );
                              if (blurSigma > 0) {
                                lyricText = ImageFiltered(
                                  imageFilter: ImageFilter.blur(
                                    sigmaX: blurSigma,
                                    sigmaY: blurSigma,
                                  ),
                                  child: lyricText,
                                );
                              }
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  unawaited(widget.onSeek(line.timestamp));
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  child: lyricText,
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                );
              }
              // Plain lyrics fallback.
              return ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.10, 0.86, 1.0],
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(26, 24, 26, 72),
                  child: Text(
                    doc.plainLyrics?.trim() ?? '',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.90),
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.38,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Official Apple Music iOS 26 inline "A continuación" (Up Next) Queue view
/// rendered directly inside Now Playing over the blurred artwork backdrop,
/// complete with Shuffle / Repeat / AutoMix glass capsule pills.
class _AppleInlineQueueStage extends ConsumerStatefulWidget {
  const _AppleInlineQueueStage({
    required this.shuffleEnabled,
    required this.repeatMode,
    required this.onToggleShuffle,
    required this.onCycleRepeat,
    required this.onOpenEffects,
    required this.onCollapse,
  });

  final bool shuffleEnabled;
  final PlaybackRepeatMode repeatMode;
  final VoidCallback onToggleShuffle;
  final VoidCallback onCycleRepeat;
  final Future<void> Function() onOpenEffects;
  final VoidCallback onCollapse;

  @override
  ConsumerState<_AppleInlineQueueStage> createState() =>
      _AppleInlineQueueStageState();
}

class _AppleInlineQueueStageState
    extends ConsumerState<_AppleInlineQueueStage> {
  double _topPullOverscroll = 0;
  bool _collapseTriggered = false;

  bool _handleQueueScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) {
      _topPullOverscroll = 0;
      _collapseTriggered = false;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null &&
        notification.metrics.pixels <= 0 &&
        notification.dragDetails!.delta.dy > 0) {
      _topPullOverscroll += notification.dragDetails!.delta.dy;
      if (!_collapseTriggered && _topPullOverscroll > 84) {
        _collapseTriggered = true;
        widget.onCollapse();
      }
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      _topPullOverscroll += -notification.overscroll;
      if (!_collapseTriggered && _topPullOverscroll > 84) {
        _collapseTriggered = true;
        widget.onCollapse();
      }
    } else if (notification is ScrollEndNotification) {
      _topPullOverscroll = 0;
      _collapseTriggered = false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(playbackQueueProvider);
    final entries = queue.entries;
    final currentIdx = queue.currentIndex;
    final repeatActive = widget.repeatMode != PlaybackRepeatMode.off;

    return NotificationListener<ScrollNotification>(
      onNotification: _handleQueueScroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 6, 22, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    skinStringsOf(context).choose('A continuación', 'Up Next'),
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                _AppleQueueModePill(
                  icon: Icons.shuffle_rounded,
                  active: widget.shuffleEnabled,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onToggleShuffle();
                  },
                ),
                const SizedBox(width: 8),
                _AppleQueueModePill(
                  icon: widget.repeatMode == PlaybackRepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  active: repeatActive,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onCycleRepeat();
                  },
                ),
                const SizedBox(width: 8),
                _AppleQueueModePill(
                  icon: Icons.all_inclusive_rounded,
                  active: false,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    unawaited(widget.onOpenEffects());
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Text(
                      skinStringsOf(context).choose('No hay canciones en la cola', 'No songs in queue'),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  )
                : ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.white, Colors.white, Colors.transparent],
                      stops: [0.0, 0.88, 1.0],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: ListView.separated(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(22, 2, 22, 24),
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        indent: 58,
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        final active = index == currentIdx;
                        return InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .playQueueIndex(index),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            child: Row(
                              children: [
                                SkinArtwork(
                                  source: entry.thumbnailUrl,
                                  width: 46,
                                  height: 46,
                                  borderRadius: 7,
                                  cacheWidth: 160,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: active
                                              ? const Color(0xFFFA243C)
                                              : Colors.white,
                                          fontSize: 15.5,
                                          fontWeight: active
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          letterSpacing: -0.15,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        entry.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.60,
                                          ),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (active)
                                  const Icon(
                                    Icons.graphic_eq_rounded,
                                    color: Color(0xFFFA243C),
                                    size: 19,
                                  )
                                else
                                  Icon(
                                    Icons.drag_handle_rounded,
                                    color: Colors.white.withValues(alpha: 0.36),
                                    size: 20,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _AppleQueueModePill extends StatelessWidget {
  const _AppleQueueModePill({
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 44,
        height: 30,
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.90)
              : Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: Colors.white.withValues(alpha: active ? 0.0 : 0.14),
            width: 0.6,
          ),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: 17,
          color: active ? const Color(0xFF1C1C1E) : Colors.white,
        ),
      ),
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

/// Accumulates vertical drag distance so a slow drag that stops before
/// release still collapses the compact player (velocity alone is ~0 there).
/// Collapsing fires immediately once the threshold is reached during the
/// drag itself (not only on release), so the gesture feels responsive and
/// the user can never get stuck if they stop mid-drag.
class _CollapseDragDetector extends StatefulWidget {
  const _CollapseDragDetector({required this.child, required this.onCollapse});

  final Widget child;
  final VoidCallback onCollapse;

  @override
  State<_CollapseDragDetector> createState() => _CollapseDragDetectorState();
}

class _CollapseDragDetectorState extends State<_CollapseDragDetector> {
  double _dragDy = 0;
  bool _fired = false;

  void _maybeCollapse() {
    if (_fired) return;
    if (_dragDy > 72) {
      _fired = true;
      widget.onCollapse();
    }
  }

  void _reset() {
    _dragDy = 0;
    _fired = false;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (details) {
        _dragDy += details.delta.dy;
        _maybeCollapse();
      },
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 180) {
          if (!_fired) widget.onCollapse();
        }
        _reset();
      },
      onVerticalDragCancel: _reset,
      child: widget.child,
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
        : skinStringsOf(context).choose('DEL ÁLBUM', 'FROM ALBUM');
    final title = snap?.title?.trim().isNotEmpty == true
        ? snap!.title!.trim()
        : skinStringsOf(context).choose('Nada sonando', 'Nothing playing');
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
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Sello discreto de Inutix Music en el header.
                          const Opacity(
                            opacity: 0.85,
                            child: InutilLogo(size: 11),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            skinStringsOf(context).choose('REPRODUCIENDO DESDE', 'PLAYING FROM'),
                            style: const TextStyle(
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
                        ? Colors.white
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
                  // Clean grotesque title + artist ABOVE the cover (Studio).
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(actions.openAlbum()),
                    child: Text(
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
                  ),
                  const SizedBox(height: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => unawaited(actions.openArtist()),
                    child: Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF8C8D96),
                        fontSize: 15,
                      ),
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
                                color: const Color(0x66FFFFFF),
                              ),
                            ),
                            child: Text(
                              actions.audioQualityBadge,
                              style: const TextStyle(
                                fontFamily: 'Space Mono',
                                color: Colors.white,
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
                    activeColor: Colors.white,
                    trackColor: const Color(0x29FFFFFF),
                    timestampFontFamily: 'Space Mono',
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
                              ? Colors.white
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
                              ? Colors.white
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
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              skinStringsOf(context).choose('SIGUIENTE EN LA COLA', 'UP NEXT IN QUEUE'),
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
                              color: Colors.white,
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
                  label: skinStringsOf(context).choose('Letras', 'Lyrics'),
                  onTap: actions.openLyrics,
                ),
                _TidalStripAction(
                  icon: Icons.bedtime_outlined,
                  label: skinStringsOf(context).choose('Temporizador', 'Sleep Timer'),
                  onTap: actions.openSleepTimer,
                ),
                _TidalStripAction(
                  icon: Icons.equalizer_rounded,
                  label: skinStringsOf(context).choose('Efectos', 'Effects'),
                  onTap: actions.openEffects,
                ),
                _TidalStripAction(
                  icon: Icons.playlist_play_rounded,
                  label: skinStringsOf(context).choose('Cola', 'Queue'),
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

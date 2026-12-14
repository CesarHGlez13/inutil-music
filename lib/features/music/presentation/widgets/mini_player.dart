import 'dart:async';
import 'player_lyrics_icon.dart';
import 'player_panel.dart' show showDesktopPlaybackQueue;
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../../../core/animation/frame_rate_ticker_provider.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutix_seasonal_theme.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../services/downloader/audio_stream_resolver.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/playback_artwork_provider.dart';
import '../providers/playback_visual_cache_provider.dart';
import 'favorite_star_badge.dart';
import 'inutil_connect_sheet.dart';
import 'decorative_progress_transition.dart';
import 'playback_progress_line.dart';
import 'source_image.dart';
import 'track_change_transition.dart';

part 'mini_player_appearance_sheet.dart';
part 'mini_player_effects_and_controls.dart';

typedef _EditorialMiniPalette = ({
  Color accentHighlight,
  Color surfaceStart,
  Color surfaceEnd,
  Color progressColor,
});

final Map<
  (int?, bool, int, int, int),
  _EditorialMiniPalette
> _editorialMiniPaletteCache = <(int?, bool, int, int, int), _EditorialMiniPalette>{};

/// Builds a restrained, neutral-respecting editorial surface palette from
/// the real dominant artwork color. Keeps saturation natural and never invents
/// artificial neon or AI-slop gradients. Memoized by color + theme key so
/// frequent mini-player rebuilds skip repeated HSL conversions.
_EditorialMiniPalette _editorialMiniPalette({
  required Color? rawAccent,
  required AppVisualTheme visualTheme,
}) {
  final cacheKey = (
    rawAccent?.toARGB32(),
    visualTheme.isNeutral,
    visualTheme.surfaceElevatedDark.toARGB32(),
    visualTheme.surfaceDark.toARGB32(),
    visualTheme.primaryAccent.toARGB32(),
  );
  final cached = _editorialMiniPaletteCache[cacheKey];
  if (cached != null) return cached;

  _EditorialMiniPalette result;
  if (rawAccent != null) {
    final hsl = HSLColor.fromColor(rawAccent);
    if (hsl.saturation >= 0.16 && hsl.lightness > 0.05 && hsl.lightness < 0.96) {
      final hue = hsl.hue;
      final sat = visualTheme.isNeutral
          ? hsl.saturation.clamp(0.20, 0.42)
          : hsl.saturation.clamp(0.32, 0.56);
      final start = HSLColor.fromAHSL(
        1.0,
        hue,
        sat,
        visualTheme.isNeutral ? 0.19 : 0.24,
      ).toColor();
      final end = HSLColor.fromAHSL(
        1.0,
        (hue + 5.0) % 360.0,
        (sat * 0.88).clamp(0.16, 0.50),
        visualTheme.isNeutral ? 0.13 : 0.17,
      ).toColor();
      final highlight = HSLColor.fromAHSL(
        1.0,
        hue,
        (sat + 0.08).clamp(0.28, 0.62),
        0.72,
      ).toColor();
      result = (
        accentHighlight: highlight,
        surfaceStart: start,
        surfaceEnd: end,
        progressColor: Colors.white,
      );
    } else {
      result = (
        accentHighlight: visualTheme.primaryAccent,
        surfaceStart: visualTheme.surfaceElevatedDark,
        surfaceEnd: visualTheme.surfaceDark,
        progressColor: Colors.white,
      );
    }
  } else {
    result = (
      accentHighlight: visualTheme.primaryAccent,
      surfaceStart: visualTheme.surfaceElevatedDark,
      surfaceEnd: visualTheme.surfaceDark,
      progressColor: Colors.white,
    );
  }
  if (_editorialMiniPaletteCache.length >= 24) {
    _editorialMiniPaletteCache.clear();
  }
  _editorialMiniPaletteCache[cacheKey] = result;
  return result;
}

@visibleForTesting
const miniPlayerSwipeSettleDuration = Duration(milliseconds: 190);

@visibleForTesting
const miniPlayerSwipeDistanceFraction = 0.18;

@visibleForTesting
const miniPlayerSwipeMinimumFlingVelocity = 700.0;

/// The artwork ring is only ~44 px wide: sub-second position changes cannot
/// be seen, but animating each 250 ms update keeps the raster thread busy.
/// Advance it once per second while leaving the full-player seek bars precise.
@visibleForTesting
double miniArtworkRingProgress(Duration position, Duration? duration) {
  final totalMilliseconds = duration?.inMilliseconds ?? 0;
  if (totalMilliseconds <= 0) return 0;
  final wholeSeconds = position.inSeconds.clamp(0, duration!.inSeconds);
  return (wholeSeconds * 1000 / totalMilliseconds).clamp(0.0, 1.0).toDouble();
}

/// Returns `true` only when [snapshot] represents an active or restored track
/// (or a visible playback error) that should display the mini-player.
///
/// Fresh installs (`PlayerStatus.idle`) and explicit stops (`PlayerStatus.stopped`)
/// return `false` so the mini-player remains hidden until the user plays a song
/// or a previously saved session is restored.
bool hasMiniPlayerPlayback(PlayerSnapshot? snapshot) {
  if (snapshot == null) return false;
  final hasTrackIdentity =
      snapshot.trackId?.trim().isNotEmpty == true ||
      snapshot.title?.trim().isNotEmpty == true;
  if (!hasTrackIdentity) {
    return snapshot.errorMessage?.trim().isNotEmpty == true;
  }
  if (snapshot.status == PlayerStatus.idle ||
      snapshot.status == PlayerStatus.stopped) {
    return false;
  }
  return true;
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({
    this.onOpenPlayer,
    this.onOpenLyrics,
    this.mode = MiniPlayerMode.standard,
    this.backgroundMode = MiniPlayerBackgroundMode.artwork,
    this.liquidGlassBackdropGroupKey,
    this.liquidGlassBackdropMotion,
    this.liquidGlassBackdropEnvelopeWidth,
    super.key,
  });

  final VoidCallback? onOpenPlayer;
  final VoidCallback? onOpenLyrics;
  final MiniPlayerMode mode;
  final MiniPlayerBackgroundMode backgroundMode;
  final BackdropKey? liquidGlassBackdropGroupKey;
  final ValueListenable<bool>? liquidGlassBackdropMotion;

  /// Stable horizontal filter extent while the visible capsule morphs.
  /// Unsupported renderers and other background modes keep their native clip.
  final double? liquidGlassBackdropEnvelopeWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presentation = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        final rawError = player.error ?? snapshot?.errorMessage;
        return (
          status: snapshot?.status,
          wantsToPlay: snapshot?.wantsToPlay ?? false,
          title: snapshot?.title,
          artist: snapshot?.artist,
          trackId: snapshot?.trackId,
          sourceUrl: snapshot?.sourceUrl,
          thumbnailUrl: snapshot?.thumbnailUrl,
          volume: snapshot?.volume ?? 1.0,
          shuffleEnabled: snapshot?.shuffleEnabled ?? false,
          repeatMode: snapshot?.repeatMode ?? PlaybackRepeatMode.off,
          hasError:
              player.hasError ||
              snapshot?.status == PlayerStatus.failed ||
              snapshot?.errorMessage?.trim().isNotEmpty == true,
          errorText: rawError,
        );
      }),
    );
    final strings = ref.watch(appStringsProvider);
    final safeErrorText = presentation.errorText == null
        ? null
        : userFacingAudioStreamError(
            presentation.errorText!,
            spanish: strings.language != 'en',
          );
    final artwork = ref.watch(playbackArtworkProvider);
    final artworkSource = artwork.source;
    final artworkFallbackSource = artwork.fallback;
    final artworkAccentColor = artworkSource?.trim().isNotEmpty == true
        ? ref.watch(artworkProgressColorProvider(artworkSource)).value
        : null;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) => ids.contains(presentation.trackId),
      ),
    );
    final theme = Theme.of(context);
    final visualTheme = appVisualThemeFor(context);
    final effectStyle = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.miniPlayerEffectStyle ??
            MiniPlayerEffectStyle.spectrum,
      ),
    );
    final editorialPalette = _editorialMiniPalette(
      rawAccent: artworkAccentColor,
      visualTheme: visualTheme,
    );
    final effectiveAccent = editorialPalette.accentHighlight;
    final compactMobile = AppPlatform.isMobileTargetPlatform(theme.platform);
    final usesDesktopLayout = AppPlatform.isDesktop && !compactMobile;
    final windowsLayout =
        usesDesktopLayout && MediaQuery.sizeOf(context).width >= 360;
    final horizontalPadding = compactMobile
        ? 12.0
        : windowsLayout
        ? 12.0
        : 20.0;
    final artworkSize = compactMobile
        ? 44.0
        : windowsLayout
        ? 64.0
        : 52.0;
    final isPlaying = presentation.status == PlayerStatus.playing;
    final showPauseIcon = presentation.wantsToPlay;
    final playControlSize = compactMobile ? 50.0 : 54.0;
    final playIconSize = compactMobile
        ? showPauseIcon
              ? 37.0
              : 45.0
        : windowsLayout
        ? showPauseIcon
              ? 41.0
              : 45.0
        : 35.0;
    final minimumHeight = miniPlayerHeightFor(context);
    final isDark = theme.brightness == Brightness.dark;
    final liquidLightTextColor = backgroundMode.isLiquidGlass && !isDark
        ? Colors.black
        : null;
    final capsule = mode == MiniPlayerMode.capsule;
    final capsuleMargin = _miniPlayerMarginFor(context, mode);
    final capsuleRadius = compactMobile
        ? 28.0
        : AppPlatform.isDesktop
        ? 40.0
        : 32.0;
    final hasTrack =
        presentation.trackId != null &&
        presentation.status != null &&
        presentation.status != PlayerStatus.idle &&
        presentation.status != PlayerStatus.stopped &&
        presentation.status != PlayerStatus.failed;
    final compactErrorText = compactMobile && presentation.hasError
        ? safeErrorText ?? strings.playbackError
        : null;
    final visualIdentity = playbackVisualIdentity(
      trackId: presentation.trackId,
      sourceUrl: presentation.sourceUrl,
      title: presentation.title,
      artist: presentation.artist,
      thumbnailUrl: artworkSource,
    );
    final visualCache = ref.watch(playbackVisualCacheProvider);
    final remoteSpeakerName = ref.watch(
      inutilPlaybackSyncProvider.select((sync) => sync.activeRemoteSpeakerName),
    );
    final metadata = TrackChangeTransition(
      key: const ValueKey('mini-player-metadata'),
      switcherKey: const ValueKey('mini-player-track-transition'),
      identity: visualIdentity,
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          _MiniArtwork(
            url: hasTrack ? artworkSource : null,
            fallbackUrl: artworkFallbackSource,
            size: artworkSize,
            isFavorite: isFavorite,
            circular: capsule,
            isPlaying: isPlaying,
            accentColor: effectiveAccent,
          ),
          SizedBox(
            width: compactMobile
                ? 8
                : windowsLayout
                ? 10
                : 12,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MarqueeText(
                  key: const ValueKey('mini-player-track-title-marquee'),
                  presentation.title ?? strings.noPlayback,
                  pause: const Duration(milliseconds: 1700),
                  travel: const Duration(milliseconds: 6200),
                  style: TextStyle(
                    fontSize: windowsLayout ? 16 : null,
                    fontWeight: windowsLayout
                        ? FontWeight.w900
                        : FontWeight.w800,
                    color:
                        liquidLightTextColor ??
                        AppColors.playbackTitleFor(context),
                    shadows: isDark
                        ? const [
                            Shadow(color: Color(0xAA000000), blurRadius: 8),
                          ]
                        : null,
                  ),
                ),
                const SizedBox(height: 3),
                if (compactErrorText == null && remoteSpeakerName != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.speaker_group_rounded,
                        size: 13,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          remoteSpeakerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: windowsLayout ? 12.5 : 12,
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    compactErrorText ??
                        presentation.artist ??
                        AppConstants.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: windowsLayout ? 13 : null,
                      color: compactErrorText == null
                          ? liquidLightTextColor ??
                                AppColors.contentSubtitleFor(context)
                          : theme.colorScheme.error,
                      shadows: compactErrorText == null && isDark
                          ? const [
                              Shadow(color: Color(0x99000000), blurRadius: 7),
                            ]
                          : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    final primaryControl = SizedBox.square(
      dimension: playControlSize,
      child: IconButton(
        key: const ValueKey('mini-player-primary-control'),
        tooltip: showPauseIcon ? strings.pause : strings.play,
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.playbackControlForegroundFor(context),
          disabledBackgroundColor: Colors.transparent,
          disabledForegroundColor: AppColors.playbackControlForegroundFor(
            context,
          ).withValues(alpha: 0.62),
          shape: const CircleBorder(),
        ),
        iconSize: playIconSize,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tight(Size.square(playControlSize)),
        icon: compactMobile
            ? Transform.translate(
                offset: !showPauseIcon ? const Offset(1.0, 0) : Offset.zero,
                child: Icon(
                  showPauseIcon
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  size: showPauseIcon ? 30 : 34,
                  color: liquidLightTextColor ?? Colors.white,
                ),
              )
            : Transform.translate(
                offset: windowsLayout && !showPauseIcon
                    ? const Offset(1, 0)
                    : Offset.zero,
                child: Icon(
                  showPauseIcon
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
        onPressed: () {
          if (compactMobile && !AppPlatform.isFlutterTest) {
            HapticFeedback.lightImpact();
          }
          ref.read(playerControllerProvider.notifier).togglePlayPause();
        },
      ),
    );
    final previousControl = _MiniTransportButton(
      key: const ValueKey('mini-player-previous-control'),
      tooltip: strings.previous,
      icon: Icons.skip_previous_rounded,
      dimension: 48,
      iconSize: compactMobile ? 28 : 30,
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).playPrevious(),
    );
    final nextControl = _MiniTransportButton(
      key: const ValueKey('mini-player-next-control'),
      tooltip: strings.next,
      icon: Icons.skip_next_rounded,
      dimension: 48,
      iconSize: compactMobile ? 28 : 30,
      onPressed: () => ref.read(playerControllerProvider.notifier).playNext(),
    );
    final desktopShuffle = _MiniTransportButton(
      key: const ValueKey('mini-player-shuffle-control'),
      tooltip: presentation.shuffleEnabled
          ? strings.deactivateShuffle
          : strings.activateShuffle,
      icon: Icons.shuffle_rounded,
      iconSize: 26,
      color: presentation.shuffleEnabled
          ? AppColors.downloadAccentFor(context)
          : null,
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).toggleShuffle(),
    );
    final desktopRepeat = _MiniTransportButton(
      key: const ValueKey('mini-player-repeat-control'),
      tooltip: switch (presentation.repeatMode) {
        PlaybackRepeatMode.off => strings.repeatQueue,
        PlaybackRepeatMode.all => strings.repeatOne,
        PlaybackRepeatMode.one => strings.disableRepeat,
      },
      icon: presentation.repeatMode == PlaybackRepeatMode.one
          ? Icons.repeat_one_rounded
          : Icons.repeat_rounded,
      iconSize: 26,
      color: presentation.repeatMode == PlaybackRepeatMode.off
          ? null
          : AppColors.downloadAccentFor(context),
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).cycleRepeatMode(),
    );
    final desktopVolume = _MiniVolumeControl(
      key: const ValueKey('mini-player-volume-control'),
      volume: presentation.volume,
      tooltip: strings.volume,
    );
    final desktopLyrics = _MiniTransportButton(
      key: const ValueKey('mini-player-lyrics-control'),
      tooltip: strings.lyrics,
      icon: Icons.lyrics_rounded,
      customIcon: const PlayerLyricsIcon(),
      onPressed: onOpenLyrics,
    );
    final desktopQueue = _MiniTransportButton(
      key: const ValueKey('mini-player-queue-control'),
      tooltip: strings.playbackQueue,
      icon: Icons.format_list_bulleted_rounded,
      onPressed: () => showDesktopPlaybackQueue(context),
    );
    final desktopConnect = _MiniTransportButton(
      key: const ValueKey('mini-player-connect-control'),
      tooltip: remoteSpeakerName != null
          ? 'Escuchando en $remoteSpeakerName'
          : 'Conectar a un dispositivo',
      icon: Icons.speaker_group_rounded,
      color: remoteSpeakerName != null
          ? Theme.of(context).colorScheme.primary
          : null,
      onPressed: () => InutilConnectSheet.show(context),
    );
    final swipeEnabled =
        compactMobile &&
        presentation.status != null &&
        presentation.status != PlayerStatus.idle &&
        presentation.status != PlayerStatus.stopped &&
        presentation.status != PlayerStatus.failed &&
        (presentation.trackId != null || presentation.sourceUrl != null);

    final miniCardRadius = compactMobile
        ? (appShapeStyleRadius(context))
        : 0.0;
    final miniPlayer = Container(
      key: const ValueKey('mini-player-container'),
      margin: capsule
          ? capsuleMargin
          : compactMobile
          ? const EdgeInsets.fromLTRB(8, 4, 8, 6)
          : EdgeInsets.zero,
      // LiquidGlassSurface already clips its complete child to the same
      // superellipse. Avoid a second anti-aliased clip around that layer.
      clipBehavior: backgroundMode.isLiquidGlass ? Clip.none : Clip.antiAlias,
      decoration: capsule
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(capsuleRadius),
              boxShadow: backgroundMode.isLiquidGlass
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.38 : 0.12,
                        ),
                        blurRadius: compactMobile ? 14 : 10,
                        offset: Offset(0, compactMobile ? 4 : 2),
                      ),
                    ],
            )
          : BoxDecoration(
              borderRadius: compactMobile
                  ? BorderRadius.circular(miniCardRadius)
                  : BorderRadius.zero,
              boxShadow: compactMobile && !backgroundMode.isLiquidGlass
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.32 : 0.10,
                        ),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
      foregroundDecoration: capsule && !backgroundMode.isLiquidGlass
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(capsuleRadius),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.22),
                width: 0.6,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            )
          : null,
      child: _MiniPlayerBackgroundFrame(
        backgroundMode: backgroundMode,
        borderRadius: capsule
            ? BorderRadius.circular(capsuleRadius)
            : compactMobile
            ? BorderRadius.circular(miniCardRadius)
            : BorderRadius.zero,
        backdropGroupKey: liquidGlassBackdropGroupKey,
        backdropMotion: liquidGlassBackdropMotion,
        backdropEnvelopeWidth: liquidGlassBackdropEnvelopeWidth == null
            ? null
            : liquidGlassBackdropEnvelopeWidth! - capsuleMargin.horizontal,
        child: Material(
          key: const ValueKey('mini-player-frame'),
          color: Colors.transparent,
          child: Stack(
            children: [
              if (backgroundMode == MiniPlayerBackgroundMode.accent &&
                  !compactMobile)
                Positioned.fill(
                  child: _MiniAccentBackground(
                    legacyDesktopKey: usesDesktopLayout,
                  ),
                )
              else if (backgroundMode == MiniPlayerBackgroundMode.artwork &&
                  !compactMobile)
                Positioned.fill(
                  key: const ValueKey('mini-player-artwork-background'),
                  child: TrackChangeTransition(
                    key: const ValueKey(
                      'mini-player-background-transition-state',
                    ),
                    switcherKey: const ValueKey(
                      'mini-player-background-track-transition',
                    ),
                    identity:
                        'mini-background:$visualIdentity\u0000${artworkSource ?? ''}'
                        '\u0000${artworkFallbackSource ?? ''}',
                    duration: const Duration(milliseconds: 520),
                    child: RepaintBoundary(
                      child: _MiniBlurBackground(
                        url: hasTrack ? artworkSource : null,
                        fallbackUrl: artworkFallbackSource,
                      ),
                    ),
                  ),
                ),
              if (backgroundMode == MiniPlayerBackgroundMode.transparent &&
                  !compactMobile)
                const Positioned.fill(child: _MiniGlassBackground()),
              // Keep Liquid Glass truly clean & neutral when the user selects
              // Liquid Glass, and tint solid/artwork modes with the restrained
              // editorial artwork surface color.
              if ((compactMobile && !backgroundMode.isLiquidGlass) ||
                  backgroundMode == MiniPlayerBackgroundMode.artwork)
                Positioned.fill(
                  child: AnimatedContainer(
                    key: const ValueKey('mini-player-background-overlay'),
                    duration: const Duration(milliseconds: 360),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: hasTrack
                            ? isDark
                                  ? [
                                      editorialPalette.surfaceStart.withValues(
                                        alpha: (!capsule && compactMobile)
                                            ? 0.99
                                            : backgroundMode.usesBackdrop
                                            ? 0.92
                                            : (compactMobile ? 0.98 : 0.92),
                                      ),
                                      editorialPalette.surfaceEnd.withValues(
                                        alpha: (!capsule && compactMobile)
                                            ? 0.99
                                            : backgroundMode.usesBackdrop
                                            ? 0.95
                                            : (compactMobile ? 0.98 : 0.95),
                                      ),
                                    ]
                                  : [
                                      Color.lerp(
                                        const Color(0xFFF5F6F8),
                                        effectiveAccent,
                                        0.16,
                                      )!.withValues(
                                        alpha: backgroundMode.usesBackdrop
                                            ? 0.80
                                            : 0.96,
                                      ),
                                      Color.lerp(
                                        const Color(0xFFECEFF3),
                                        effectiveAccent,
                                        0.22,
                                      )!.withValues(
                                        alpha: backgroundMode.usesBackdrop
                                            ? 0.84
                                            : 0.96,
                                      ),
                                    ]
                            : isDark
                            ? [
                                visualTheme.surfaceElevatedDark,
                                visualTheme.surfaceDark,
                              ]
                            : const [
                                Color(0xFFEFEFEF),
                                Color(0xFFE5E5E5),
                              ],
                      ),
                    ),
                  ),
                ),
              if (hasTrack)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _MiniEqualizerBackground(
                      isPlaying: isPlaying,
                      accentColor: effectiveAccent,
                      isDark: isDark,
                      effectStyle: effectStyle,
                      seasonalTheme: ref.watch(activeSeasonalThemeProvider),
                      seasonalCountryCode: ref.watch(
                        effectiveSeasonalCountryCodeProvider,
                      ),
                    ),
                  ),
                ),
              if (compactMobile)
                Positioned(
                  top: 0,
                  left: capsule ? 22 : 10,
                  right: capsule ? 22 : 10,
                  height: 1.0,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('mini-player-specular-top'),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.transparent,
                            Colors.white.withValues(
                              alpha: isDark ? 0.24 : 0.55,
                            ),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (capsule && compactMobile && hasTrack)
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 2,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: isDark
                            ? [
                                BoxShadow(
                                  color: effectiveAccent.withValues(
                                    alpha: 0.42,
                                  ),
                                  blurRadius: 6,
                                ),
                              ]
                            : null,
                      ),
                      child: _MiniProgress(
                        key: const ValueKey('mini-player-capsule-progress'),
                        height: 2.8,
                        rounded: true,
                        accentColorOverride: editorialPalette.progressColor,
                      ),
                    ),
                  ),
                ),
              if (!windowsLayout && !capsule)
                Positioned(
                  left: compactMobile ? 10 : 0,
                  right: compactMobile ? 10 : 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: isDark && compactMobile
                          ? [
                              BoxShadow(
                                color: effectiveAccent.withValues(alpha: 0.36),
                                blurRadius: 5,
                              ),
                            ]
                          : null,
                    ),
                    child: _MiniProgress(
                      key: const ValueKey('mini-player-progress'),
                      height: compactMobile ? 2.8 : 2.2,
                      rounded: true,
                      accentColorOverride: compactMobile
                          ? editorialPalette.progressColor
                          : null,
                    ),
                  ),
                ),
              _MiniPlayerSwipeRegion(
                enabled: swipeEnabled,
                animationsEnabled:
                    !(AppPlatform.isFlutterTest &&
                        MediaQuery.disableAnimationsOf(context)),
                nextSemanticsLabel: strings.next,
                previousSemanticsLabel: strings.previous,
                onNext: () => unawaited(
                  ref.read(playerControllerProvider.notifier).playNext(),
                ),
                onPrevious: () => unawaited(
                  ref.read(playerControllerProvider.notifier).playPrevious(),
                ),
                child: InkWell(
                  onTap: onOpenPlayer,
                  onLongPress: compactMobile
                      ? () {
                          HapticFeedback.mediumImpact();
                          unawaited(showInutixMiniPlayerStudioSheet(context));
                        }
                      : null,
                  splashFactory: backgroundMode.isLiquidGlass
                      ? NoSplash.splashFactory
                      : null,
                  overlayColor: backgroundMode.isLiquidGlass
                      ? const WidgetStatePropertyAll<Color>(Colors.transparent)
                      : null,
                  child: ConstrainedBox(
                    key: const ValueKey('mini-player-surface'),
                    constraints: BoxConstraints(minHeight: minimumHeight),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: horizontalPadding,
                        vertical: windowsLayout ? 1 : 4,
                      ),
                      child: windowsLayout
                          ? Column(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      Expanded(flex: 3, child: metadata),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        flex: 4,
                                        child: Center(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 6,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    desktopShuffle,
                                                    previousControl,
                                                    primaryControl,
                                                    nextControl,
                                                    desktopRepeat,
                                                  ],
                                                ),
                                                const SizedBox(height: 0),
                                                if (!capsule)
                                                  Align(
                                                    alignment: Alignment.center,
                                                    child: ConstrainedBox(
                                                      constraints:
                                                          const BoxConstraints(
                                                            maxWidth: 480,
                                                          ),
                                                      child: SizedBox(
                                                        width: double.infinity,
                                                        child: _MiniProgress(
                                                          interactive: true,
                                                          textColor:
                                                              liquidLightTextColor,
                                                          key: ValueKey(
                                                            'mini-player-progress',
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        flex: 3,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 8,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.end,
                                            children: [
                                              if (presentation.hasError)
                                                Flexible(
                                                  child: Text(
                                                    safeErrorText ??
                                                        strings.playbackError,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(
                                                      color: theme
                                                          .colorScheme
                                                          .error,
                                                    ),
                                                  ),
                                                ),
                                              if (presentation.hasError)
                                                const SizedBox(width: 12),
                                              desktopLyrics,
                                              const SizedBox(width: 4),
                                              desktopQueue,
                                              const SizedBox(width: 4),
                                              desktopConnect,
                                              const SizedBox(width: 4),
                                              Flexible(child: desktopVolume),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                if (compactMobile) {
                                  final showPosition =
                                      constraints.maxWidth >= 280;
                                  return Row(
                                    children: [
                                      Expanded(child: metadata),
                                      if (showPosition)
                                        SizedBox(
                                          width: 42,
                                          child: _MiniPositionText(
                                            color: liquidLightTextColor,
                                          ),
                                        ),
                                      primaryControl,
                                    ],
                                  );
                                }

                                return Row(
                                  children: [
                                    Expanded(child: metadata),
                                    if (presentation.hasError)
                                      Flexible(
                                        child: Text(
                                          safeErrorText ??
                                              strings.playbackError,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: theme.colorScheme.error,
                                          ),
                                        ),
                                      ),
                                    const SizedBox(width: 14),
                                    SizedBox(
                                      width: 54,
                                      child: _MiniPositionText(
                                        color: liquidLightTextColor,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    primaryControl,
                                  ],
                                );
                              },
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

    return PlaybackArtworkCacheScope(
      revision: visualCache.revision,
      // Reuse only files finished in the full player. Mini-player never starts
      // a full-size artwork or Canvas download of its own.
      tracksSource: (source) => visualCache.coverPathFor(source) != null,
      localPathFor: visualCache.coverPathFor,
      child: miniPlayer,
    );
  }
}

class _MiniPlayerSwipeRegion extends StatefulWidget {
  const _MiniPlayerSwipeRegion({
    required this.enabled,
    required this.animationsEnabled,
    required this.nextSemanticsLabel,
    required this.previousSemanticsLabel,
    required this.onNext,
    required this.onPrevious,
    required this.child,
  });

  final bool enabled;
  final bool animationsEnabled;
  final String nextSemanticsLabel;
  final String previousSemanticsLabel;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final Widget child;

  @override
  State<_MiniPlayerSwipeRegion> createState() => _MiniPlayerSwipeRegionState();
}

class _MiniPlayerSwipeRegionState extends State<_MiniPlayerSwipeRegion> {
  static const _minimumCommitDistance = 52.0;
  static const _maximumCommitDistance = 76.0;
  static const _minimumFlingDistance = 20.0;
  static const _dragResistance = 0.30;
  static const _maximumVisualOffset = 34.0;

  double _dragDistance = 0;
  double _visualOffset = 0;
  bool _dragging = false;
  bool _crossedThresholdHaptic = false;

  @override
  void didUpdateWidget(_MiniPlayerSwipeRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _dragDistance = 0;
      _visualOffset = 0;
      _dragging = false;
      _crossedThresholdHaptic = false;
    }
  }

  void _handleDragStart(DragStartDetails details) {
    setState(() {
      _dragDistance = 0;
      _visualOffset = 0;
      _dragging = true;
      _crossedThresholdHaptic = false;
    });
  }

  void _handleDragUpdate(DragUpdateDetails details, double width) {
    final delta = details.primaryDelta ?? 0;
    if (delta == 0) {
      return;
    }
    _dragDistance += delta;
    final commitDistance = math.min(
      _maximumCommitDistance,
      math.max(_minimumCommitDistance, width * miniPlayerSwipeDistanceFraction),
    );
    if (!_crossedThresholdHaptic && _dragDistance.abs() >= commitDistance) {
      _crossedThresholdHaptic = true;
      HapticFeedback.selectionClick();
    } else if (_crossedThresholdHaptic &&
        _dragDistance.abs() < commitDistance * 0.75) {
      _crossedThresholdHaptic = false;
    }
    if (!widget.animationsEnabled) {
      return;
    }
    final maximumOffset = math.min(_maximumVisualOffset, width * 0.1);
    final resistedOffset = _dragDistance * _dragResistance;
    setState(() {
      _visualOffset = resistedOffset
          .clamp(-maximumOffset, maximumOffset)
          .toDouble();
    });
  }

  void _handleDragEnd(DragEndDetails details, double width) {
    final velocity = details.primaryVelocity ?? 0;
    final commitDistance = math.min(
      _maximumCommitDistance,
      math.max(_minimumCommitDistance, width * miniPlayerSwipeDistanceFraction),
    );
    final crossedDistance = _dragDistance.abs() >= commitDistance;
    final isFling =
        _dragDistance.abs() >= _minimumFlingDistance &&
        velocity.abs() >= miniPlayerSwipeMinimumFlingVelocity &&
        velocity.sign == _dragDistance.sign;
    final direction = crossedDistance
        ? _dragDistance.sign
        : isFling
        ? velocity.sign
        : 0;

    _settle();
    if (direction < 0) {
      widget.onNext();
    } else if (direction > 0) {
      widget.onPrevious();
    }
  }

  void _settle() {
    setState(() {
      _dragDistance = 0;
      _visualOffset = 0;
      _dragging = false;
      _crossedThresholdHaptic = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final maxVisual = math.min(_maximumVisualOffset, width * 0.1);
        final swipeFraction = maxVisual > 0
            ? (_visualOffset.abs() / maxVisual).clamp(0.0, 1.0)
            : 0.0;
        final showingNextHint = _dragging && _visualOffset < -4;
        final showingPrevHint = _dragging && _visualOffset > 4;
        return Semantics(
          customSemanticsActions: {
            CustomSemanticsAction(label: widget.nextSemanticsLabel):
                widget.onNext,
            CustomSemanticsAction(label: widget.previousSemanticsLabel):
                widget.onPrevious,
          },
          child: GestureDetector(
            key: const ValueKey('mini-player-swipe-region'),
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: _handleDragStart,
            onHorizontalDragUpdate: (details) =>
                _handleDragUpdate(details, width),
            onHorizontalDragEnd: (details) => _handleDragEnd(details, width),
            onHorizontalDragCancel: _settle,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                AnimatedContainer(
                  key: const ValueKey('mini-player-swipe-motion'),
                  duration: _dragging || !widget.animationsEnabled
                      ? Duration.zero
                      : miniPlayerSwipeSettleDuration,
                  curve: Curves.easeOutCubic,
                  transform: Matrix4.translationValues(_visualOffset, 0, 0),
                  child: widget.child,
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: Align(
                      alignment: showingNextHint
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Opacity(
                          opacity: (showingNextHint || showingPrevHint)
                              ? (0.25 + swipeFraction * 0.75).clamp(0.0, 1.0)
                              : 0.0,
                          child: Transform.scale(
                            scale: 0.85 + swipeFraction * 0.25,
                            child: Icon(
                              showingNextHint
                                  ? Icons.skip_next_rounded
                                  : Icons.skip_previous_rounded,
                              size: 22,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MiniPlayerBackgroundFrame extends StatelessWidget {
  const _MiniPlayerBackgroundFrame({
    required this.backgroundMode,
    required this.borderRadius,
    required this.backdropGroupKey,
    required this.backdropMotion,
    this.backdropEnvelopeWidth,
    required this.child,
  });

  final MiniPlayerBackgroundMode backgroundMode;
  final BorderRadius borderRadius;
  final BackdropKey? backdropGroupKey;
  final ValueListenable<bool>? backdropMotion;
  final double? backdropEnvelopeWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!backgroundMode.isLiquidGlass) {
      return child;
    }
    Widget glass(bool moving, Widget child, {Rect? envelope}) =>
        LiquidGlassSurface(
          key: const ValueKey('mini-player-liquid-glass-background'),
          borderRadius: borderRadius,
          blurSigma: 8,
          intensity: LiquidGlassSurface.chromeIntensity,
          materialOpacity: LiquidGlassSurface.chromeOpacity,
          backdropGroupKey: backdropGroupKey,
          backdropMotion: moving,
          backdropEnvelope: envelope,
          shadowClipInsets: envelope == null
              ? null
              : _miniPlayerMarginFor(context, MiniPlayerMode.capsule),
          child: child,
        );
    Widget buildGlass({Rect? envelope}) {
      final motion = backdropMotion;
      if (motion == null) return glass(false, child, envelope: envelope);
      return ValueListenableBuilder<bool>(
        valueListenable: motion,
        builder: (context, moving, child) =>
            glass(moving, child!, envelope: envelope),
        child: child,
      );
    }

    final envelopeWidth = backdropEnvelopeWidth;
    if (envelopeWidth == null) return buildGlass();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.biggest.isFinite ||
            envelopeWidth < constraints.maxWidth) {
          return buildGlass();
        }
        return SizedBox.fromSize(
          size: constraints.biggest,
          child: buildGlass(
            envelope: Rect.fromLTWH(
              (constraints.maxWidth - envelopeWidth) / 2,
              0,
              envelopeWidth,
              constraints.maxHeight,
            ),
          ),
        );
      },
    );
  }
}

class _MiniTransportButton extends StatelessWidget {
  const _MiniTransportButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.dimension = 48,
    this.iconSize,
    this.color,
    this.customIcon,
    super.key,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final double dimension;
  final double? iconSize;
  final Color? color;
  final Widget? customIcon;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: dimension,
      child: IconButton(
        tooltip: tooltip,
        icon: customIcon ?? Icon(icon),
        color: color ?? AppColors.playbackControlForegroundFor(context),
        iconSize: iconSize,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: dimension,
          height: dimension,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

class _MiniVolumeControl extends ConsumerWidget {
  const _MiniVolumeControl({
    required this.volume,
    required this.tooltip,
    super.key,
  });

  final double volume;
  final String tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = AppColors.downloadAccentFor(context);
    final inactive = AppColors.menuInactiveSliderFor(context);
    final normalizedVolume = volume.clamp(0.0, 1.0).toDouble();
    final increasedVolume = (normalizedVolume + 0.05)
        .clamp(0.0, 1.0)
        .toDouble();
    final decreasedVolume = (normalizedVolume - 0.05)
        .clamp(0.0, 1.0)
        .toDouble();

    void setVolume(double value) =>
        unawaited(ref.read(playerControllerProvider.notifier).setVolume(value));

    String percentage(double value) => '${(value * 100).round()}%';

    return Semantics(
      container: true,
      slider: true,
      label: tooltip,
      value: percentage(normalizedVolume),
      increasedValue: percentage(increasedVolume),
      decreasedValue: percentage(decreasedVolume),
      onIncrease: normalizedVolume < 1
          ? () => setVolume(increasedVolume)
          : null,
      onDecrease: normalizedVolume > 0
          ? () => setVolume(decreasedVolume)
          : null,
      child: ExcludeSemantics(
        child: SizedBox(
          width: 152,
          height: 44,
          child: Row(
            children: [
              Icon(
                _miniVolumeIcon(normalizedVolume),
                size: 22 * appVolumeIconScale,
                color: AppColors.playbackControlForegroundFor(context),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _MiniSliderControl(
                  key: const ValueKey('mini-player-volume-slider'),
                  value: normalizedVolume,
                  activeColor: accent,
                  inactiveColor: inactive,
                  onChanged: setVolume,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniSliderControl extends StatefulWidget {
  const _MiniSliderControl({
    required this.value,
    required this.activeColor,
    required this.inactiveColor,
    required this.onChanged,
    this.onChangeEnd,
    this.trackHeight = 3,
    this.keyboardStep = 0.05,
    super.key,
  });

  final double value;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double trackHeight;
  final double keyboardStep;

  @override
  State<_MiniSliderControl> createState() => _MiniSliderControlState();
}

class _MiniSliderControlState extends State<_MiniSliderControl> {
  static const double _thumbDiameter = 14;

  double? _lastInteractionValue;

  @override
  Widget build(BuildContext context) {
    final normalizedValue = widget.value.clamp(0.0, 1.0).toDouble();
    final enabled = widget.onChanged != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final thumbRadius = _thumbDiameter / 2;
        final usableWidth = math.max(1.0, width - _thumbDiameter).toDouble();
        final thumbLeft = usableWidth * normalizedValue;
        final trackTop = (height - widget.trackHeight) / 2;
        final thumbTop = (height - _thumbDiameter) / 2;

        void updateFromPosition(double dx) {
          if (!enabled) {
            return;
          }
          final value = ((dx - thumbRadius) / usableWidth)
              .clamp(0.0, 1.0)
              .toDouble();
          _lastInteractionValue = value;
          widget.onChanged!(value);
        }

        void finishInteraction() {
          if (!enabled) {
            return;
          }
          final value = _lastInteractionValue ?? normalizedValue;
          _lastInteractionValue = null;
          widget.onChangeEnd?.call(value);
        }

        KeyEventResult handleKeyEvent(FocusNode node, KeyEvent event) {
          if (!enabled) {
            return KeyEventResult.ignored;
          }
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          double? nextValue;
          if (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowDown) {
            nextValue = (normalizedValue - widget.keyboardStep)
                .clamp(0.0, 1.0)
                .toDouble();
          } else if (key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.arrowUp) {
            nextValue = (normalizedValue + widget.keyboardStep)
                .clamp(0.0, 1.0)
                .toDouble();
          }
          if (nextValue != null) {
            widget.onChanged!(nextValue);
            widget.onChangeEnd?.call(nextValue);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }

        return Focus(
          canRequestFocus: enabled,
          onKeyEvent: handleKeyEvent,
          child: Builder(
            builder: (focusContext) => MouseRegion(
              cursor: enabled
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: enabled
                    ? (details) {
                        Focus.of(focusContext).requestFocus();
                        updateFromPosition(details.localPosition.dx);
                      }
                    : null,
                onTapUp: enabled ? (_) => finishInteraction() : null,
                onTapCancel: enabled
                    ? () => _lastInteractionValue = null
                    : null,
                onHorizontalDragStart: enabled
                    ? (details) {
                        Focus.of(focusContext).requestFocus();
                        updateFromPosition(details.localPosition.dx);
                      }
                    : null,
                onHorizontalDragUpdate: enabled
                    ? (details) => updateFromPosition(details.localPosition.dx)
                    : null,
                onHorizontalDragEnd: enabled
                    ? (_) => finishInteraction()
                    : null,
                onHorizontalDragCancel: enabled
                    ? () => _lastInteractionValue = null
                    : null,
                child: Stack(
                  children: [
                    Positioned(
                      left: thumbRadius,
                      right: thumbRadius,
                      top: trackTop,
                      height: widget.trackHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.inactiveColor,
                          borderRadius: BorderRadius.circular(
                            widget.trackHeight / 2,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: thumbRadius,
                      top: trackTop,
                      width: usableWidth * normalizedValue,
                      height: widget.trackHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.activeColor,
                          borderRadius: BorderRadius.circular(
                            widget.trackHeight / 2,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: thumbLeft,
                      top: thumbTop,
                      width: _thumbDiameter,
                      height: _thumbDiameter,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.activeColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

IconData _miniVolumeIcon(double volume) {
  if (volume <= 0) {
    return Icons.volume_off_rounded;
  }
  if (volume < 0.5) {
    return Icons.volume_down_rounded;
  }
  return Icons.volume_up_rounded;
}


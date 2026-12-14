import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/sharing/moment_clip_models.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/youtube_music/playback/innertube_video_id.dart';
import '../pages/artist_profile_page.dart';
import '../pages/remote_collection_detail_page.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../providers/spotify_canvas_provider.dart';
import '../providers/video_preview_provider.dart';
import '../widgets/inutil_audio_effects_sheet.dart';
import '../widgets/inutil_logo.dart';
import '../widgets/inutil_sleep_timer_sheet.dart';
import '../widgets/moment_share_sheet.dart';
import '../widgets/player_dismiss_region.dart';
import '../widgets/player_panel.dart';
import '../widgets/spotify_canvas_video.dart';
import '../widgets/track_library_quick_sheet.dart';
import 'skin_data_bridge.dart';
import 'skin_now_playing_apple.dart';
import 'skin_now_playing_wave.dart';

/// Full-screen Now Playing host for cloned app skins. Renders the faithful
/// per-app layout wired to the same [playerControllerProvider] state and
/// callbacks as the native Inutix player.
class SkinnedNowPlaying extends ConsumerWidget {
  const SkinnedNowPlaying({
    required this.skin,
    required this.onCollapse,
    required this.visible,
    this.artworkKey,
    this.morphAnimation,
    this.hideArtwork = false,
    super.key,
  });

  final AppInterfaceTheme skin;
  final VoidCallback onCollapse;

  /// Whether the player tab is on screen. Canvas/animated artwork pauses its
  /// video while hidden so an off-stage tab never keeps decoding frames.
  final bool visible;

  /// Optional key attached to the large cover so the shell can measure the
  /// morph target rect for the Apple Music shared-element transition.
  final Key? artworkKey;

  /// Drives the Apple Music mini->full shared-element morph. The real cover
  /// fades out while [hideArtwork] is true; a proxy overlay in the shell
  /// animates between the two measured rects.
  final Animation<double>? morphAnimation;

  /// Hides the real large cover (and pauses animated artwork) while the
  /// shell's morph overlay is in flight.
  final bool hideArtwork;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(playerControllerProvider).asData?.value;
    final artwork = ref.watch(playbackArtworkProvider);
    final savedTrack = ref.watch(playbackLocalTrackProvider);
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) =>
            (snapshot?.trackId != null && ids.contains(snapshot!.trackId)) ||
            (savedTrack != null && ids.contains(savedTrack.id)),
      ),
    );

    final controller = ref.read(playerControllerProvider.notifier);
    final artworkColor = ref.watch(playbackArtworkColorProvider);
    final actions = SkinnedPlayerActions(
      controller: controller,
      snapshot: snapshot,
      isFavorite: isFavorite,
      context: context,
      ref: ref,
      skin: skin,
      artworkSource: artwork.source,
      artworkFallbackSource: artwork.fallback,
    );

    final body = switch (skin) {
      AppInterfaceTheme.appleMusic => AppleMusicNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
        visible: visible,
        onCollapse: onCollapse,
        artworkKey: artworkKey,
        morphAnimation: morphAnimation,
        hideArtwork: hideArtwork,
      ),
      AppInterfaceTheme.tidal => TidalNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
        visible: visible,
        onCollapse: onCollapse,
      ),
      AppInterfaceTheme.youtubeMusic => YouTubeMusicNowPlaying(
        snapshot: snapshot,
        artworkSource: artwork.source,
        artworkFallback: artwork.fallback,
        actions: actions,
        visible: visible,
        onCollapse: onCollapse,
        backdropColor: artworkColor,
      ),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };

    return PlayerDismissRegion(
      active: visible,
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
    required this.skin,
    required this.artworkSource,
    required this.artworkFallbackSource,
  });

  final PlayerController controller;
  final BuildContext context;
  final WidgetRef ref;
  final PlayerSnapshot? snapshot;
  final bool isFavorite;
  final AppInterfaceTheme skin;
  final String? artworkSource;
  final String? artworkFallbackSource;

  /// Per-skin accent used by the native share/save sheets so the "nuestro"
  /// moment clip always carries the cloned app's identity.
  Color get accentColor => switch (skin) {
    AppInterfaceTheme.appleMusic => const Color(0xFFFA243C),
    AppInterfaceTheme.tidal => Colors.white,
    AppInterfaceTheme.youtubeMusic => const Color(0xFFFF0000),
    AppInterfaceTheme.original => const Color(0xFFFFFFFF),
  };

  /// Fallback visual style for the moment clip when the user has not picked
  /// Canvas/animated artwork in settings.
  MomentVisualStyle get _fallbackVisualStyle => switch (skin) {
    AppInterfaceTheme.appleMusic => MomentVisualStyle.hdCover,
    AppInterfaceTheme.tidal => MomentVisualStyle.hdCover,
    AppInterfaceTheme.youtubeMusic => MomentVisualStyle.hdCover,
    AppInterfaceTheme.original => MomentVisualStyle.hdCover,
  };

  Future<void> togglePlayPause() => controller.togglePlayPause();
  Future<void> pauseAudio() => controller.pause(notifyPeer: false);
  Future<void> resumeAudio() => controller.resume();
  Future<void> playNext() => controller.playNext();
  Future<void> playPrevious() => controller.playPrevious();
  Future<void> seek(Duration position) => controller.seek(position);
  Future<void> setVolume(double volume) => controller.setVolume(volume);
  void toggleShuffle() => controller.toggleShuffle();
  void cycleRepeat() => controller.cycleRepeatMode();
  Future<void> toggleFavorite() => controller.toggleCurrentFavorite();

  /// True ONLY when the active track is genuinely lossless (local lossless
  /// codec such as FLAC/ALAC/WAV or a verified Hi-Fi lossless mirror). Never
  /// returns true for standard YouTube Opus/AAC lossy streams.
  bool get isVerifiedLossless =>
      resolveSkinAudioQuality(controller: controller, snapshot: snapshot)
          .isLossless;

  /// Honest audio quality badge for Studio/Hi-Fi views (never claims FLAC or
  /// HI-FI when playing standard lossy YouTube Opus/AAC).
  String get audioQualityBadge =>
      resolveSkinAudioQuality(controller: controller, snapshot: snapshot)
          .studioBadge;

  /// Compact honest badge for Glass (Apple Music) seekbar center slot: null
  /// when lossless is shown via [AppleLosslessBadge], or a subtle honest codec
  /// tag when streaming lossy audio.
  String? get appleQualityLabel =>
      resolveSkinAudioQuality(controller: controller, snapshot: snapshot)
          .appleSubtitle;

  static bool _artistNavBusy = false;
  static bool _albumNavBusy = false;

  Future<void> openLyrics() => openSkinLyrics(context);

  /// Resolves the currently playing track's artist and opens [ArtistProfilePage]
  /// across every cloned interface (Glass, Studio, Wave).
  Future<void> openArtist() async {
    final snap = snapshot;
    if (snap == null ||
        snap.isExternal ||
        (snap.artist ?? '').trim().isEmpty ||
        _artistNavBusy) {
      return;
    }
    HapticFeedback.selectionClick();
    _artistNavBusy = true;
    try {
      final strings = ref.read(appStringsProvider);
      final target = await resolvePlayerArtistTarget(
        snap,
        ref,
        strings,
        savedTrackId: snap.trackId,
      );
      if (!context.mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(strings.artistProfileLoadError)),
          );
        return;
      }
      final request = (
        artistBrowseId: target.browseId,
        artistName: target.name,
        artistThumbnailUrl: null,
      );
      unawaited(
        ref
            .read(artistProfileProvider(request).future)
            .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
      _artistNavBusy = false;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (artistContext) => ArtistProfilePage(
            artistBrowseId: target.browseId,
            artistName: target.name,
            seedVideoId: target.seedVideoId,
            onOpenPlayer: () => Navigator.of(artistContext).pop(),
          ),
        ),
      );
    } finally {
      _artistNavBusy = false;
    }
  }

  /// Resolves the currently playing track's album and opens
  /// [RemoteCollectionDetailPage] across every cloned interface.
  Future<void> openAlbum() async {
    final snap = snapshot;
    if (snap == null ||
        snap.isExternal ||
        ((snap.title ?? '').trim().isEmpty &&
            (snap.album ?? '').trim().isEmpty) ||
        _albumNavBusy) {
      return;
    }
    HapticFeedback.selectionClick();
    _albumNavBusy = true;
    try {
      final strings = ref.read(appStringsProvider);
      final target = await resolvePlayerAlbumTarget(
        snap,
        ref,
        strings,
        savedTrackId: snap.trackId,
      );
      if (!context.mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(strings.albumNavigationUnavailable)),
          );
        return;
      }
      _albumNavBusy = false;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (albumContext) => RemoteCollectionDetailPage(
            title: target.title,
            subtitle: target.artist,
            artworkSource: target.thumbnailUrl,
            queueSourceId: 'skin-player-album:${target.browseId}',
            tracksProvider: homeAlbumTracksProvider(target.browseId),
            emptyMessage: strings.albumWithoutSongs,
            errorMessage: strings.albumLoadError,
            fallbackIcon: Icons.album_rounded,
            preferCollectionArtworkForTracks: true,
            metadata: target.metadata,
            onOpenPlayer: () => Navigator.of(albumContext).pop(),
          ),
        ),
      );
    } catch (_) {
      if (context.mounted) {
        final strings = ref.read(appStringsProvider);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(strings.albumNavigationUnavailable)),
          );
      }
    } finally {
      _albumNavBusy = false;
    }
  }

  Future<void> openQueue() =>
      showSkinQueueSheet(context, skin: appInterfaceThemeFor(context));

  Future<void> openEffects() => InutilAudioEffectsSheet.show(context);

  Future<void> openSleepTimer() => InutilSleepTimerSheet.show(context);

  /// Opens the native "Compartir momento" clip studio with the skin's accent
  /// and a visual style that respects the user's cover/canvas/animated choice.
  Future<void> openShare() async {
    final snap = snapshot;
    if (snap == null) return;
    final mode =
        ref.read(settingsControllerProvider).asData?.value.visualBackdropMode ??
        PlayerVisualBackdropMode.staticCover;
    final visualStyle = switch (mode) {
      PlayerVisualBackdropMode.videoCanvas => MomentVisualStyle.canvas,
      PlayerVisualBackdropMode.appleAnimatedArtwork ||
      PlayerVisualBackdropMode.subtleMotion => MomentVisualStyle.animatedCover,
      PlayerVisualBackdropMode.staticCover => _fallbackVisualStyle,
    };
    await showMomentShareSheet(
      context: context,
      initialMode: MomentClipMode.player,
      visualStyle: visualStyle,
      artworkSource: artworkSource,
      artworkFallbackSource: artworkFallbackSource,
      accentColor: accentColor,
    );
  }

  /// Opens the native library quick sheet (the real "Guardar" picker) so the
  /// cloned players never duplicate a placebo button.
  Future<void> openSave() async {
    final snap = snapshot;
    if (snap == null) return;
    await showTrackLibraryQuickSheet(
      context: context,
      ref: ref,
      snapshot: snap,
      savedTrackId: snap.trackId,
      artworkSource: artworkSource,
      artworkFallbackSource: artworkFallbackSource,
      accentColor: accentColor,
    );
  }

  /// Subtle per-skin overflow menu ("..." button) replacing the old direct
  /// jump to the equalizer.
  Future<void> openOverflowMenu() async {
    final hasArtist =
        snapshot != null &&
        !snapshot!.isExternal &&
        (snapshot!.artist ?? '').trim().isNotEmpty;
    final hasAlbumCandidate =
        snapshot != null &&
        !snapshot!.isExternal &&
        ((snapshot!.title ?? '').trim().isNotEmpty ||
            (snapshot!.album ?? '').trim().isNotEmpty);
    final s = skinStringsOf(context, ref);
    final entries = <(IconData, String, Future<void> Function())>[
      (Icons.playlist_add_rounded, s.choose('Añadir a una playlist', 'Add to playlist'), openSave),
      if (hasArtist) (Icons.person_rounded, s.choose('Ir al artista', 'Go to artist'), openArtist),
      if (hasAlbumCandidate) (Icons.album_rounded, s.choose('Ir al álbum', 'Go to album'), openAlbum),
      (Icons.ios_share_rounded, s.choose('Compartir momento', 'Share moment'), openShare),
      (Icons.wallpaper_rounded, s.choose('Estilo de portada', 'Artwork style'), openArtworkStyleSheet),
      (Icons.lyrics_rounded, s.choose('Letras', 'Lyrics'), openLyrics),
      (Icons.queue_music_rounded, s.choose('Cola', 'Queue'), openQueue),
      (Icons.equalizer_rounded, s.choose('Efectos y ecualizador', 'Effects & Equalizer'), openEffects),
      (Icons.timelapse_rounded, s.choose('Temporizador', 'Sleep Timer'), openSleepTimer),
      // The compact Apple player keeps only three bottom glyphs, so the
      // playback modifiers live here exactly like the native overflow.
      (Icons.shuffle_rounded, s.choose('Aleatorio', 'Shuffle'), () async => toggleShuffle()),
      (Icons.repeat_rounded, s.choose('Repetir', 'Repeat'), () async => cycleRepeat()),
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final isLight =
            skin == AppInterfaceTheme.appleMusic &&
            Theme.brightnessOf(sheetContext) == Brightness.light;
        final bg = isLight ? const Color(0xFFF7F7FA) : skin.surfaceColor;
        final fg = isLight ? const Color(0xFF111116) : skin.onSurfaceColor;
        final border = isLight
            ? Colors.black.withValues(alpha: 0.08)
            : skin.borderColor;
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (icon, label, run) in entries)
                    ListTile(
                      dense: true,
                      visualDensity: const VisualDensity(vertical: -1),
                      leading: Icon(icon, color: accentColor, size: 22),
                      title: Text(
                        label,
                        style: TextStyle(
                          color: fg,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(run());
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Bottom sheet with the three cover styles (Portada / Spotify Canvas /
  /// Apple animada) wired to the real settings setters.
  Future<void> openArtworkStyleSheet() async {
    final settings = ref.read(settingsControllerProvider).asData?.value;
    final canvasOn = settings?.spotifyCanvasEnabled ?? false;
    final animatedOn = settings?.appleAnimatedArtworkEnabled ?? false;
    final s = skinStringsOf(context, ref);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final isLight =
            skin == AppInterfaceTheme.appleMusic &&
            Theme.brightnessOf(sheetContext) == Brightness.light;
        final bg = isLight ? const Color(0xFFF7F7FA) : skin.surfaceColor;
        final fg = isLight ? const Color(0xFF111116) : skin.onSurfaceColor;
        final muted = isLight ? const Color(0xFF5C5C66) : skin.mutedTextColor;
        final border = isLight
            ? Colors.black.withValues(alpha: 0.08)
            : skin.borderColor;
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const InutilLogo(size: 16),
                    const SizedBox(width: 8),
                    Text(
                      s.choose('Portada del reproductor', 'Player artwork'),
                      style: TextStyle(
                        color: fg,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  s.choose(
                    'Elige cómo aparece el arte: portada fija, video en bucle o portada animada.',
                    'Choose how artwork appears: static cover, looping video, or animated cover.',
                  ),
                  style: TextStyle(
                    color: muted,
                    fontSize: 12,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 12),
                _ArtworkStyleOption(
                  icon: Icons.hd_rounded,
                  label: s.choose('Portada', 'Cover'),
                  description: s.choose(
                    'Imagen fija del álbum',
                    'Static album cover',
                  ),
                  selected: !canvasOn && !animatedOn,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    final notifier = ref.read(
                      settingsControllerProvider.notifier,
                    );
                    unawaited(notifier.setSpotifyCanvasEnabled(false));
                    unawaited(notifier.setAppleAnimatedArtworkEnabled(false));
                  },
                ),
                _ArtworkStyleOption(
                  icon: Icons.auto_awesome_motion_rounded,
                  label: s.choose('Video en bucle', 'Looping video'),
                  description: s.choose(
                    'Clip corto en bucle del tema',
                    'Short looping clip for this track',
                  ),
                  selected: canvasOn,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(
                      ref
                          .read(settingsControllerProvider.notifier)
                          .setSpotifyCanvasEnabled(true),
                    );
                  },
                ),
                _ArtworkStyleOption(
                  icon: Icons.auto_awesome_rounded,
                  label: s.choose('Portada animada', 'Animated cover'),
                  description: s.choose(
                    'Arte con movimiento dinámico',
                    'Dynamic motion artwork',
                  ),
                  selected: animatedOn,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(
                      ref
                          .read(settingsControllerProvider.notifier)
                          .setAppleAnimatedArtworkEnabled(true),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ArtworkStyleOption extends StatelessWidget {
  const _ArtworkStyleOption({
    required this.icon,
    required this.label,
    required this.description,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = selected ? scheme.primary : scheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: accent, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    description,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: accent,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders the Now Playing artwork honoring the user's cover choice:
/// Spotify Canvas video, Apple animated artwork, or the static cover. Falls
/// back to the static cover whenever the dynamic asset has not resolved yet.
class SkinNowPlayingArtwork extends ConsumerWidget {
  const SkinNowPlayingArtwork({
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.visible,
    this.borderRadius = 14,
    this.preferVertical = false,
    this.autoFitInsetArtwork = true,
    super.key,
  });

  final PlayerSnapshot? snapshot;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final bool visible;
  final double borderRadius;
  final bool preferVertical;
  final bool autoFitInsetArtwork;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = snapshot;
    final settings = ref.watch(settingsControllerProvider).asData?.value;
    final mode =
        settings?.visualBackdropMode ?? PlayerVisualBackdropMode.staticCover;
    final title = snap?.title?.trim() ?? '';
    final artist = snap?.artist?.trim() ?? '';
    final hasTrack = title.isNotEmpty || artist.isNotEmpty;
    final isPlaying = visible && (snap?.wantsToPlay ?? false);

    // Only resolve the dynamic asset while the player tab is on screen so an
    // Offstage shell never fires canvas/animated network lookups.
    Widget? dynamicMedia;
    if (visible &&
        hasTrack &&
        (mode == PlayerVisualBackdropMode.videoCanvas ||
            mode == PlayerVisualBackdropMode.appleAnimatedArtwork)) {
      Uri? url;
      if (mode == PlayerVisualBackdropMode.videoCanvas) {
        final spotifyAsync = ref.watch(
          spotifyCanvasUrlProvider(
            SpotifyCanvasTrack(
              title,
              artist,
              snap?.duration ?? Duration.zero,
            ),
          ),
        );
        url = spotifyAsync.value;
        if (url == null && !spotifyAsync.isLoading) {
          final extractedVideoId =
              InnerTubeVideoId.extract(snap?.trackId ?? '')?.value ??
              InnerTubeVideoId.extract(snap?.sourceUrl ?? '')?.value ??
              snap?.trackId;
          final previewAsync = ref.watch(
            trackVideoPreviewProvider((
              title: title,
              artist: artist,
              videoId: extractedVideoId,
            )),
          );
          url = previewAsync.value?.videoUrl;
          if (url == null && !previewAsync.isLoading) {
            url = ref
                .watch(
                  appleAnimatedArtworkUrlProvider((
                    title: title,
                    artist: artist,
                    album: snap?.album ?? '',
                    preferVertical: preferVertical,
                  )),
                )
                .value;
          }
        }
      } else {
        url = ref
            .watch(
              appleAnimatedArtworkUrlProvider((
                title: title,
                artist: artist,
                album: snap?.album ?? '',
                preferVertical: preferVertical,
              )),
            )
            .value;
      }
      if (url != null) {
        dynamicMedia = SpotifyCanvasVideo(
          url: url,
          isPlaying: isPlaying,
          coverPath: artworkSource,
          autoFitInsetArtwork: autoFitInsetArtwork,
        );
      }
    }

    // The static cover stays mounted underneath so the artwork never flashes
    // empty while the video bufferizes or falls back on error.
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          SkinArtwork(
            source: artworkSource,
            fallbackSource: artworkFallbackSource,
            borderRadius: 0,
            cacheWidth: 900,
          ),
          ?dynamicMedia,
        ],
      ),
    );
  }
}

/// Reusable seek bar with smooth local drag state (never hammers `onSeek` on
/// every frame) and configurable timestamp font.
class SkinnedSeekBar extends StatefulWidget {
  const SkinnedSeekBar({
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.activeColor,
    this.trackColor = const Color(0x33FFFFFF),
    this.showTimestamps = true,
    this.timestampFontFamily,
    super.key,
  });

  final Duration position;
  final Duration? duration;
  final Future<void> Function(Duration) onSeek;
  final Color activeColor;
  final Color trackColor;
  final bool showTimestamps;
  final String? timestampFontFamily;

  @override
  State<SkinnedSeekBar> createState() => _SkinnedSeekBarState();
}

class _SkinnedSeekBarState extends State<SkinnedSeekBar> {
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
    final shownFraction = _dragFraction ?? liveFraction;
    final shownPosition = hasDuration
        ? Duration(milliseconds: (shownFraction * total.inMilliseconds).round())
        : widget.position;

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            activeTrackColor: widget.activeColor,
            inactiveTrackColor: widget.trackColor,
            thumbColor: widget.activeColor,
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
          ),
          child: Slider(
            value: shownFraction,
            onChanged: hasDuration
                ? (fraction) => setState(() => _dragFraction = fraction)
                : null,
            onChangeEnd: hasDuration
                ? (fraction) {
                    setState(() => _dragFraction = null);
                    unawaited(
                      widget.onSeek(
                        Duration(
                          milliseconds: (fraction * total.inMilliseconds)
                              .round(),
                        ),
                      ),
                    );
                  }
                : null,
          ),
        ),
        if (widget.showTimestamps)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatSkinDuration(shownPosition),
                  style: TextStyle(
                    color: widget.activeColor.withValues(alpha: 0.72),
                    fontSize: 11,
                    fontFamily: widget.timestampFontFamily,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  formatSkinDuration(total),
                  style: TextStyle(
                    color: widget.activeColor.withValues(alpha: 0.72),
                    fontSize: 11,
                    fontFamily: widget.timestampFontFamily,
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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/firebase/listening_room_service.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../services/player/player_service.dart';
import '../../domain/entities/download_result.dart';
import '../../domain/entities/track_info.dart';
import 'gradient_progress_bar.dart';
import 'glass_popup_menu_button.dart';
import 'now_playing_equalizer.dart';
import 'playlist_picker_dialog.dart';
import 'playlist_artwork.dart';
import 'source_image.dart';
import 'track_play_button.dart';
import '../providers/listening_room_providers.dart';
import '../providers/music_providers.dart';
import '../providers/track_selection_controller.dart';

enum _TrackResultAction { addToRoomQueue, download, addToPlaylist }

class TrackResultTile extends ConsumerStatefulWidget {
  const TrackResultTile({
    required this.track,
    required this.onOpenPlayer,
    this.queue,
    this.queueSourceId,
    this.onPlayTrack,
    this.preferCatalogArtwork = true,
    this.selectionScope,
    this.surfaceOpacity = 1,
    super.key,
  });

  final TrackInfo track;
  final VoidCallback onOpenPlayer;
  final List<TrackInfo>? queue;
  final String? queueSourceId;
  final Future<void> Function(TrackInfo track)? onPlayTrack;
  final bool preferCatalogArtwork;
  final Object? selectionScope;

  /// Multiplies the shared card fill opacity for local presentation contexts.
  final double surfaceOpacity;

  @override
  ConsumerState<TrackResultTile> createState() => _TrackResultTileState();
}

class _TrackResultTileState extends ConsumerState<TrackResultTile> {
  bool _hovered = false;

  TrackInfo get track => widget.track;
  VoidCallback get onOpenPlayer => widget.onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final downloadState = ref.watch(
      downloadControllerProvider.select((tasks) => tasks[track.url]),
    );
    final strings = ref.watch(appStringsProvider);
    final scope = widget.selectionScope;
    final selection = scope == null
        ? null
        : ref.watch(trackSelectionProvider(scope));
    final selecting = selection?.active == true;
    final selected = selection?.contains(track) == true;
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          trackId: snapshot?.trackId,
          sourceUrl: snapshot?.sourceUrl,
          status: snapshot?.status,
        );
      }),
    );
    final matchesCurrent =
        playback.trackId == track.id || playback.sourceUrl == track.url;
    final isCurrent =
        matchesCurrent &&
        (playback.status == PlayerStatus.loading ||
            playback.status == PlayerStatus.playing ||
            playback.status == PlayerStatus.paused);
    final isPlaying = isCurrent && playback.status == PlayerStatus.playing;
    final isAppleSkin =
        appInterfaceThemeFor(context) == AppInterfaceTheme.appleMusic;
    final identity = track.id.trim().isNotEmpty ? track.id : track.url;
    final colors = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(14);
    final cardSurface = AppColors.cardSurfaceFor(context);
    final baseColor = cardSurface.withValues(
      alpha: cardSurface.a * widget.surfaceOpacity.clamp(0.0, 1.0).toDouble(),
    );
    final highlighted = selected || isCurrent || _hovered;
    final surfaceColor = selected
        ? Color.alphaBlend(colors.primary.withValues(alpha: 0.14), baseColor)
        : isCurrent
        ? colors.primary.withValues(alpha: 0.09)
        : _hovered
        ? colors.onSurface.withValues(alpha: 0.055)
        : Colors.transparent;
    final borderColor = selected
        ? colors.primary.withValues(alpha: 0.65)
        : isCurrent
        ? colors.primary.withValues(alpha: 0.35)
        : Colors.transparent;
    final artwork = preferredRemoteTrackArtworkSource(
      track,
      preferCatalogArtwork: widget.preferCatalogArtwork,
    );

    final tile = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        key: ValueKey(
          'track-result-surface-${track.id.isNotEmpty ? track.id : track.url}',
        ),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: borderRadius,
          border: highlighted ? Border.all(color: borderColor, width: 1) : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: borderRadius,
            onLongPress: selection == null || selection.busy
                ? null
                : () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    selection.select(track);
                  },
            onTap: selecting
                ? selection!.busy
                      ? null
                      : () => selection.toggle(track)
                : () => _play(ref, openPlayer: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Stack(
                    children: [
                      _Thumbnail(
                        url: artwork?.source,
                        fallbackUrl: artwork?.fallbackSource,
                      ),
                      if (isCurrent || _hovered)
                        NowPlayingEqualizerOverlay(
                          key: ValueKey('track-result-now-playing-$identity'),
                          isPlaying: isPlaying,
                          width: 46,
                          height: 18,
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MarqueeText(
                          track.title,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: isCurrent
                                    ? FontWeight.w800
                                    : FontWeight.w700,
                                color: isCurrent
                                    ? colors.primary
                                    : AppColors.contentTitleFor(context),
                              ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${track.artist} · ${formatDuration(track.duration)}',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: AppColors.contentSubtitleFor(context),
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (downloadState != null) ...[
                          const SizedBox(height: 5),
                          GradientProgressBar(
                            value: _visibleProgress(downloadState),
                            indeterminate: _isIndeterminate(downloadState),
                            height: 4,
                            colors: _progressColors(
                              context,
                              downloadState.status,
                            ),
                          ),
                          if (downloadState.errorMessage?.trim().isNotEmpty ==
                              true) ...[
                            const SizedBox(height: 4),
                            Text(
                              downloadState.errorMessage!.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (selecting)
                    Checkbox(
                      key: ValueKey('track-result-selection-$identity'),
                      value: selected,
                      onChanged: selection!.busy
                          ? null
                          : (_) => selection.toggle(track),
                    )
                  else ...[
                    if (!isAppleSkin)
                      TrackPlayButton(
                        key: ValueKey('track-result-play-$identity'),
                        tooltip: isPlaying ? strings.pause : strings.play,
                        isPlaying: isPlaying,
                        onPressed: () => _togglePlayback(ref),
                      ),
                    TrackResultActionMenu(
                      key: ValueKey('track-result-menu-$identity'),
                      track: track,
                      strings: strings,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final styledTile = isAppleSkin
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              tile,
              const Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 68,
                color: Color(0x18FFFFFF),
              ),
            ],
          )
        : tile;
    if (selecting ||
        !AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)) {
      return styledTile;
    }
    final canQueueToRoom = ref.watch(listeningRoomCanQueueProvider);
    final roomService = ref.read(listeningRoomServiceProvider);
    return Dismissible(
      key: ValueKey('track-swipe-queue-$identity'),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: 0.25},
      confirmDismiss: (_) async {
        HapticFeedback.mediumImpact();
        if (canQueueToRoom) {
          final ok = await roomService.addToQueue(
            ListeningRoomTrack.fromTrackInfo(track),
          );
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  duration: const Duration(seconds: 2),
                  behavior: SnackBarBehavior.floating,
                  content: Text(
                    ok
                        ? '«${track.title}» añadida a la cola de la sala'
                        : 'No se pudo añadir «${track.title}» a la sala',
                  ),
                ),
              );
          }
          return false;
        }
        unawaited(
          ref.read(playerControllerProvider.notifier).enqueueRemoteNext(track),
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                behavior: SnackBarBehavior.floating,
                content: Text('«${track.title}» añadida a la cola'),
              ),
            );
        }
        return false;
      },
      background: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            colors: [
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.24),
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.06),
            ],
          ),
        ),
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canQueueToRoom)
              Icon(
                Icons.groups_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              )
            else
              InutilIcon(
                InutilGlyph.queue,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
                filled: true,
              ),
            const SizedBox(width: 8),
            Text(
              canQueueToRoom ? 'A la sala' : 'A la cola',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
      child: styledTile,
    );
  }

  Future<void> _play(WidgetRef ref, {bool openPlayer = false}) async {
    final roomService = ref.read(listeningRoomServiceProvider);
    final isGuestInRoom = roomService.isInRoom && !roomService.isHost;
    final Future<void> playFuture;
    if (widget.onPlayTrack case final onPlayTrack?) {
      playFuture = onPlayTrack(track);
    } else {
      final queue = widget.queue ?? [track];
      playFuture = ref
          .read(playerControllerProvider.notifier)
          .playRemote(track, queue: queue, queueSourceId: widget.queueSourceId);
    }
    if (openPlayer && !isGuestInRoom) {
      onOpenPlayer();
    }
    await playFuture;
  }

  Future<void> _togglePlayback(WidgetRef ref) async {
    final snapshot = ref.read(playerControllerProvider).value;
    final isCurrent =
        snapshot?.trackId == track.id || snapshot?.sourceUrl == track.url;
    final player = ref.read(playerControllerProvider.notifier);
    if (isCurrent && snapshot?.status == PlayerStatus.playing) {
      await player.pause();
      return;
    }
    if (isCurrent && snapshot?.status == PlayerStatus.paused) {
      await player.resume();
      return;
    }
    await _play(ref);
  }

  List<Color> _progressColors(
    BuildContext context,
    DownloadProgressStatus status,
  ) {
    return switch (status) {
      DownloadProgressStatus.failed => [
        Theme.of(context).colorScheme.error,
        const Color(0xFFFFA2A2),
      ],
      DownloadProgressStatus.completed => AppColors.downloadGradientFor(
        context,
      ),
      _ => AppColors.downloadGradientFor(context),
    };
  }

  double _visibleProgress(DownloadTaskState state) {
    return switch (state.status) {
      DownloadProgressStatus.queued => 0,
      DownloadProgressStatus.running => (state.progress ?? 0).clamp(0, 0.98),
      DownloadProgressStatus.completed => 1,
      DownloadProgressStatus.failed => (state.progress ?? 0).clamp(0, 1),
    };
  }

  bool _isIndeterminate(DownloadTaskState state) {
    return state.status == DownloadProgressStatus.queued ||
        (state.status == DownloadProgressStatus.running &&
            state.progress == null);
  }
}

class TrackResultActionMenu extends ConsumerWidget {
  const TrackResultActionMenu({
    required this.track,
    required this.strings,
    super.key,
  });

  final TrackInfo track;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAppleSkin =
        appInterfaceThemeFor(context) == AppInterfaceTheme.appleMusic;
    final compactMobile = AppPlatform.isMobile;
    final buttonSize = compactMobile ? 48.0 : 52.0;
    final buttonWidth = compactMobile ? 36.0 : 40.0;
    final iconSize = isAppleSkin ? 22.0 : (compactMobile ? 32.0 : 24.0);
    final menuIconColor = isAppleSkin
        ? (Theme.brightnessOf(context) == Brightness.dark
                  ? Colors.white
                  : Colors.black)
              .withValues(alpha: 0.56)
        : AppColors.menuIconFor(context);
    final downloadTask = ref.watch(
      downloadControllerProvider.select((tasks) => tasks[track.url]),
    );
    final canCancelDownload = downloadTask?.isCancellable == true;
    final canQueueToRoom = ref.watch(listeningRoomCanQueueProvider);

    return SizedBox(
      width: buttonWidth,
      height: buttonSize,
      child: GlassPopupMenuButton<_TrackResultAction>(
        tooltip: strings.moreOptions,
        padding: EdgeInsets.zero,
        iconSize: iconSize,
        child: Center(
          child: Icon(
            isAppleSkin ? Icons.more_horiz_rounded : Icons.more_vert_rounded,
            size: iconSize,
            color: menuIconColor,
          ),
        ),
        onSelected: (action) {
          switch (action) {
            case _TrackResultAction.addToRoomQueue:
              unawaited(_addToRoomQueue(context, ref));
            case _TrackResultAction.download:
              _toggleDownload(ref);
            case _TrackResultAction.addToPlaylist:
              unawaited(_addToPlaylist(context, ref));
          }
        },
        itemBuilder: (context) => [
          if (canQueueToRoom)
            PopupMenuItem(
              value: _TrackResultAction.addToRoomQueue,
              child: Row(
                children: [
                  Icon(
                    Icons.groups_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      strings.language == 'en'
                          ? 'Add to room queue'
                          : 'Añadir a la cola de la sala',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          PopupMenuItem(
            value: _TrackResultAction.download,
            child: Row(
              children: [
                Icon(
                  canCancelDownload
                      ? Icons.close_rounded
                      : Icons.download_rounded,
                  color: menuIconColor,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    canCancelDownload
                        ? strings.cancelDownload
                        : strings.download,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuItem(
            value: _TrackResultAction.addToPlaylist,
            child: Row(
              children: [
                Icon(Icons.playlist_add_rounded, color: menuIconColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    strings.addToPlaylist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addToRoomQueue(BuildContext context, WidgetRef ref) async {
    final roomService = ref.read(listeningRoomServiceProvider);
    final ok = await roomService.addToQueue(
      ListeningRoomTrack.fromTrackInfo(track),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          content: Text(
            ok
                ? (strings.language == 'en'
                      ? '«${track.title}» added to room queue'
                      : '«${track.title}» añadida a la cola de la sala')
                : (strings.language == 'en'
                      ? 'Could not add to room queue'
                      : 'No se pudo añadir a la cola de la sala'),
          ),
        ),
      );
  }

  void _toggleDownload(WidgetRef ref) {
    final controller = ref.read(downloadControllerProvider.notifier);
    final task = ref.read(downloadControllerProvider)[track.url];
    if (task?.isCancellable == true) {
      unawaited(controller.cancelDownload(track.url));
      return;
    }
    unawaited(controller.downloadAudio(track));
  }

  Future<void> _addToPlaylist(BuildContext context, WidgetRef ref) async {
    final playlists = (await ref.read(
      playlistsControllerProvider.future,
    )).where((playlist) => !playlist.isFavorites).toList(growable: false);
    if (!context.mounted) {
      return;
    }
    if (playlists.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.createPlaylistFirst)));
      return;
    }

    final localTracks = await ref
        .read(libraryRepositoryProvider)
        .getLocalTracks();
    final catalogPlaylists = await ref.read(catalogPlaylistsProvider.future);
    if (!context.mounted) {
      return;
    }

    final playlistId = await showAppDialog<String>(
      context: context,
      builder: (context) {
        return PlaylistPickerDialog(
          title: strings.choosePlaylist,
          playlists: playlists,
          tracks: localTracks,
          catalogPlaylists: catalogPlaylists,
        );
      },
    );
    if (playlistId == null || !context.mounted) {
      return;
    }

    try {
      final added = await ref
          .read(playlistsControllerProvider.notifier)
          .addRemoteTrackToPlaylist(playlistId, track);
      if (added == null) {
        throw StateError(strings.homeCollectionLoadError);
      }
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(strings.songAddedToPlaylist)));
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url, this.fallbackUrl});

  final String? url;
  final String? fallbackUrl;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(appArtworkRadius),
      child: SizedBox(
        width: 56,
        height: 56,
        child: ProportionalArtwork(
          source: url,
          fallbackSource: fallbackUrl,
          cacheWidth: 256,
          fallback: const ColoredBox(
            color: Color(0xFF202520),
            child: Icon(Icons.music_note_rounded),
          ),
        ),
      ),
    );
  }
}

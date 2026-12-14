part of 'library_panel.dart';

class _CatalogDisplayItem {
  const _CatalogDisplayItem({required this.entry, this.playback});

  final PlaylistEntry entry;
  final CatalogPlaybackItem? playback;

  LocalTrack? get localTrack => playback?.localTrack;
  bool get isPlayable => playback != null;
  String get title => localTrack?.title ?? entry.track.title;
  String get artist {
    final localArtist = localTrack?.artist.trim();
    if (localArtist != null && localArtist.isNotEmpty) {
      return localArtist;
    }
    return entry.track.artists.join(', ');
  }

  String? get album => localTrack?.album ?? entry.track.album;
  Duration? get duration => localTrack?.duration ?? entry.track.duration;
  PlaylistArtworkSource? get trackArtworkSource =>
      preferredCatalogTrackArtworkSource(entry.track, localTrack: localTrack);
  String? get artworkSource => trackArtworkSource?.source;
  String? get artworkFallbackSource => trackArtworkSource?.fallbackSource;

  PlaylistArtworkSource? get playlistArtworkSource =>
      preferredCatalogPlaylistArtworkSource(
        entry.track,
        localTrack: localTrack,
      );

  bool matchesTrackId(String? trackId) {
    return trackId != null &&
        (trackId == playback?.localTrack?.id ||
            trackId == playback?.remoteTrack?.id);
  }
}

class _PlaylistDownloadProgress extends StatelessWidget {
  const _PlaylistDownloadProgress({required this.task, super.key});

  final DownloadTaskState task;

  @override
  Widget build(BuildContext context) {
    final progress = switch (task.status) {
      DownloadProgressStatus.queued => 0.0,
      DownloadProgressStatus.running => (task.progress ?? 0).clamp(0.0, 0.98),
      DownloadProgressStatus.completed => 1.0,
      DownloadProgressStatus.failed => (task.progress ?? 0).clamp(0.0, 1.0),
    };
    final indeterminate =
        task.status == DownloadProgressStatus.queued ||
        (task.status == DownloadProgressStatus.running &&
            task.progress == null);
    final percentage =
        task.status == DownloadProgressStatus.running && task.progress != null
        ? '${(task.progress! * 100).clamp(0, 100).round()}%'
        : null;
    final colors = task.status == DownloadProgressStatus.failed
        ? <Color>[Theme.of(context).colorScheme.error, const Color(0xFFFFA2A2)]
        : AppColors.downloadGradientFor(context);

    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Row(
        children: [
          Expanded(
            child: GradientProgressBar(
              value: progress,
              indeterminate: indeterminate,
              height: 4,
              colors: colors,
            ),
          ),
          if (percentage != null) ...[
            const SizedBox(width: 7),
            Text(
              percentage,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppColors.contentSubtitleFor(context),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final _catalogDisplayItemsProvider = Provider.autoDispose
    .family<
      List<_CatalogDisplayItem>,
      ({CatalogPlaylist playlist, List<LocalTrack> libraryTracks})
    >((ref, request) {
      return _catalogDisplayItems(request.playlist, request.libraryTracks);
    });

List<_CatalogDisplayItem> _catalogDisplayItems(
  CatalogPlaylist playlist,
  Iterable<LocalTrack> libraryTracks,
) {
  return List<_CatalogDisplayItem>.unmodifiable(
    catalogPlaylistResolvedEntries(playlist, libraryTracks).map(
      (resolved) => _CatalogDisplayItem(
        entry: resolved.entry,
        playback: resolved.playback,
      ),
    ),
  );
}

List<PlaylistArtworkSource> _catalogPlaylistThumbnailSources(
  String playlistId,
  List<_CatalogDisplayItem> items, {
  int? rotationSeed,
}) {
  return rotatingPlaylistArtworkSources(
    playlistId: playlistId,
    candidates: items.map((item) => item.playlistArtworkSource),
    rotationSeed: rotationSeed,
  );
}

Widget _trackMenuItem(BuildContext context, IconData icon, String label) {
  return Row(
    children: <Widget>[
      Icon(icon, color: AppColors.menuIconFor(context)),
      const SizedBox(width: 12),
      Expanded(
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ],
  );
}

Future<String?> _pickDestinationPlaylist(
  BuildContext context,
  WidgetRef ref, {
  String? excludePlaylistId,
}) async {
  final strings = ref.read(appStringsProvider);
  final playlists = (await ref.read(playlistsControllerProvider.future))
      .where(
        (playlist) => !playlist.isFavorites && playlist.id != excludePlaylistId,
      )
      .toList(growable: false);
  if (!context.mounted) return null;
  if (playlists.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(strings.createPlaylistFirst)));
    return null;
  }
  final tracks = await ref.read(libraryTracksProvider.future);
  final catalogs = await ref.read(catalogPlaylistsProvider.future);
  if (!context.mounted) return null;
  return showAppDialog<String>(
    context: context,
    builder: (_) => PlaylistPickerDialog(
      title: strings.choosePlaylist,
      playlists: playlists,
      tracks: tracks,
      catalogPlaylists: catalogs,
    ),
  );
}

TrackInfo? _remoteTrackInfoForLocal(LocalTrack track) {
  final sourceUrl = track.sourceUrl?.trim();
  final sourceId = track.sourceId?.trim();
  if ((sourceUrl == null || sourceUrl.isEmpty) &&
      (sourceId == null || sourceId.isEmpty)) {
    return null;
  }
  final id = sourceId == null || sourceId.isEmpty ? sourceUrl! : sourceId;
  final url = sourceUrl == null || sourceUrl.isEmpty
      ? Uri.https('www.youtube.com', '/watch', <String, String>{
          'v': id,
        }).toString()
      : sourceUrl;
  final artists = track.artists.isEmpty
      ? <String>[track.artist]
      : track.artists;
  return TrackInfo(
    id: id,
    title: track.title,
    artist: track.artist,
    artists: artists,
    artistBrowseIds: track.artistBrowseIds,
    album: track.album,
    duration: track.duration,
    thumbnailUrl: track.thumbnailUrl,
    catalogThumbnailUrl: track.catalogThumbnailUrl ?? track.thumbnailUrl,
    url: url,
    metadataSource: TrackMetadataSource.youtubeMusic,
  );
}

class _CatalogTrackListView extends ConsumerWidget {
  const _CatalogTrackListView({
    required this.artworkSources,
    required this.bottomContentPadding,
    required this.title,
    required this.subtitle,
    required this.items,
    required this.queueItems,
    required this.filterController,
    required this.filterVisible,
    required this.searchFocusNode,
    required this.onClearOrCloseSearch,
    required this.onSearchRequested,
    required this.onPlayAll,
    required this.onBack,
    required this.onOpenPlayer,
    required this.playlist,
    required this.onReorderEntries,
    required this.selectedEntryIds,
    required this.selectionBusy,
    required this.onSelectEntry,
    required this.onToggleEntry,
    required this.onClearSelection,
    required this.onAddSelected,
    required this.onDownloadSelected,
    required this.onRemoveSelected,
  });

  final double bottomContentPadding;
  final List<PlaylistArtworkSource> artworkSources;
  final String title;
  final String subtitle;
  final List<_CatalogDisplayItem> items;
  final List<_CatalogDisplayItem> queueItems;
  final TextEditingController filterController;
  final bool filterVisible;
  final FocusNode searchFocusNode;
  final VoidCallback onClearOrCloseSearch;
  final VoidCallback onSearchRequested;
  final VoidCallback onPlayAll;
  final VoidCallback onBack;
  final VoidCallback onOpenPlayer;
  final Playlist playlist;
  final Future<void> Function(List<String> orderedEntryIds) onReorderEntries;
  final Set<String> selectedEntryIds;
  final bool selectionBusy;
  final ValueChanged<String> onSelectEntry;
  final ValueChanged<String> onToggleEntry;
  final VoidCallback onClearSelection;
  final Future<void> Function(BuildContext) onAddSelected;
  final Future<void> Function(BuildContext) onDownloadSelected;
  final Future<void> Function(BuildContext) onRemoveSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final selectionActive = selectedEntryIds.isNotEmpty;
    final frame = ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('library-detail-header-surface'),
      pinnedFooterSurfaceKey: const ValueKey('library-filter-region-surface'),
      pinnedFooterHasOwnSurface: true,
      hidePinnedFooterOnScroll: false,
      scrollKey: const ValueKey('library-catalog-track-scroll'),
      header: selectionActive
          ? _TrackSelectionToolbar(
              key: const ValueKey('library-selection-toolbar'),
              count: selectedEntryIds.length,
              removesFromPlaylist: true,
              favorites: playlist.isFavorites,
              busy: selectionBusy,
              onClose: onClearSelection,
              onAddToPlaylist: () => onAddSelected(context),
              onDownload: () => onDownloadSelected(context),
              onDelete: () => onRemoveSelected(context),
            )
          : _DetailHeader(
              key: const ValueKey('library-detail-header'),
              title: title,
              subtitle: subtitle,
              onBack: onBack,
              trailing: _PlaylistMenu(
                playlist: playlist,
                onBack: onBack,
                onSearchRequested: onSearchRequested,
              ),
            ),
      pinnedFooter: _PlaylistSearchFooter(
        controller: filterController,
        hintText: strings.filterSongs,
        focusNode: searchFocusNode,
        visible: filterVisible,
        closeTooltip: strings.close,
        onClearOrClose: onClearOrCloseSearch,
      ),
      slivers: [
        SliverToBoxAdapter(
          child: _PlaylistArtworkHeader(
            playlist: playlist,
            title: title,
            subtitle: subtitle,
            sources: artworkSources,
            onPlayAll: queueItems.any((item) => item.isPlayable)
                ? onPlayAll
                : null,
          ),
        ),
        ...(items.isEmpty
            ? <Widget>[
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      strings.noSongsToShow,
                      style: TextStyle(
                        color: AppColors.contentSubtitleFor(context),
                      ),
                    ),
                  ),
                ),
              ]
            : <Widget>[
                SliverPadding(
                  padding: EdgeInsets.only(bottom: bottomContentPadding + 12),
                  sliver:
                      filterController.text.trim().isEmpty && !selectionActive
                      ? SliverReorderableList(
                          itemCount: items.length,
                          onReorderItem: (oldIndex, newIndex) async {
                            final reordered = items.toList();
                            final moved = reordered.removeAt(oldIndex);
                            reordered.insert(newIndex, moved);
                            try {
                              await onReorderEntries(
                                reordered
                                    .map((item) => item.entry.id)
                                    .toList(growable: false),
                              );
                            } catch (error) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text('$error')));
                            }
                          },
                          itemBuilder: (context, index) {
                            final item = items[index];
                            return Padding(
                              key: ValueKey(
                                'library-catalog-row-${item.entry.id}',
                              ),
                              padding: const EdgeInsets.fromLTRB(
                                6,
                                0,
                                6,
                                appTrackRowGap,
                              ),
                              child: _CatalogTrackTile(
                                key: ValueKey(
                                  'library-catalog-entry-${item.entry.id}',
                                ),
                                item: item,
                                queueItems: queueItems,
                                playlist: playlist,
                                onOpenPlayer: onOpenPlayer,
                                selectionActive: false,
                                selected: false,
                                onLongPress: () => onSelectEntry(item.entry.id),
                                reorderHandle: _LibraryReorderHandle(
                                  index: index,
                                ),
                              ),
                            );
                          },
                        )
                      : SliverList.builder(
                          itemCount: items.length,
                          itemBuilder: (context, index) => Padding(
                            padding: const EdgeInsets.fromLTRB(
                              6,
                              0,
                              6,
                              appTrackRowGap,
                            ),
                            child: _CatalogTrackTile(
                              key: ValueKey(
                                'library-catalog-entry-${items[index].entry.id}',
                              ),
                              item: items[index],
                              queueItems: queueItems,
                              playlist: playlist,
                              onOpenPlayer: onOpenPlayer,
                              selectionActive: selectionActive,
                              selected: selectedEntryIds.contains(
                                items[index].entry.id,
                              ),
                              onLongPress: () =>
                                  onSelectEntry(items[index].entry.id),
                              onSelectionTap: selectionActive
                                  ? () => onToggleEntry(items[index].entry.id)
                                  : null,
                            ),
                          ),
                        ),
                ),
              ]),
      ],
    );
    return _PlaylistDetailBackdrop(sources: artworkSources, child: frame);
  }
}

class _CatalogTrackTile extends ConsumerStatefulWidget {
  const _CatalogTrackTile({
    required this.item,
    required this.queueItems,
    required this.playlist,
    required this.onOpenPlayer,
    required this.selectionActive,
    required this.selected,
    required this.onLongPress,
    this.onSelectionTap,
    this.reorderHandle,
    super.key,
  });

  final _CatalogDisplayItem item;
  final List<_CatalogDisplayItem> queueItems;
  final Playlist playlist;
  final VoidCallback onOpenPlayer;
  final bool selectionActive;
  final bool selected;
  final VoidCallback onLongPress;
  final VoidCallback? onSelectionTap;
  final Widget? reorderHandle;

  @override
  ConsumerState<_CatalogTrackTile> createState() => _CatalogTrackTileState();
}

class _CatalogTrackTileState extends ConsumerState<_CatalogTrackTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final strings = ref.watch(appStringsProvider);
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (trackId: snapshot?.trackId, status: snapshot?.status);
      }),
    );
    final currentLogicalEntryId = ref.watch(currentQueueLogicalEntryIdProvider);
    final isCurrent = currentLogicalEntryId != null
        ? currentLogicalEntryId == widget.item.entry.id
        : widget.item.matchesTrackId(playback.trackId);
    final isPlaying = isCurrent && playback.status == PlayerStatus.playing;
    final localTrack = widget.item.localTrack;
    final remoteTrack = widget.item.playback?.remoteTrack;
    final remoteUrl = remoteTrack?.url;
    final downloadState = ref.watch(
      downloadControllerProvider.select(
        (tasks) => remoteUrl == null ? null : tasks[remoteUrl],
      ),
    );
    final canCancelDownload = downloadState?.isCancellable == true;
    final isDownloaded =
        localTrack != null &&
        ref
            .watch(localTrackAudioAvailabilityProvider(localTrack))
            .maybeWhen(data: (available) => available, orElse: () => true);
    final menuIconSize = AppPlatform.isMobile ? 32.0 : 28.0;
    final menuIconColor = AppColors.menuIconFor(context);
    final borderRadius = BorderRadius.circular(appCardRadius);
    final baseColor = appListCardSurface(context);
    final activeColor = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.13),
      baseColor,
    );
    final resolvedSurfaceColor = widget.selected || isCurrent
        ? activeColor
        : _hovered
        ? Color.alphaBlend(colors.onSurface.withValues(alpha: 0.075), baseColor)
        : baseColor;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AppCardGradientBorder(
        solidInLiquidGlass: true,
        emphasized: widget.selected || isCurrent || _hovered,
        width: widget.selected || isCurrent || _hovered ? 1.4 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: resolvedSurfaceColor,
            borderRadius: borderRadius,
            border: Border.all(
              color: widget.selected || isCurrent || _hovered
                  ? colors.primary
                  : appListCardBorder(context, solidInLiquidGlass: true),
              width: widget.selected || isCurrent || _hovered ? 1.4 : 1,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: ListTile(
              minTileHeight: _libraryArtworkRowMinHeight,
              minVerticalPadding: 7,
              contentPadding: _libraryOverviewContentPadding,
              horizontalTitleGap: 10,
              selected: widget.selectionActive ? widget.selected : false,
              shape: RoundedRectangleBorder(borderRadius: borderRadius),
              leading: Stack(
                children: <Widget>[
                  _LocalArtwork(
                    source: widget.item.artworkSource,
                    fallbackSource: widget.item.artworkFallbackSource,
                  ),
                  if (isDownloaded)
                    Positioned(
                      right: 1,
                      bottom: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.9),
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.download_done_rounded,
                            size: 14,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ),
                  if (isCurrent || _hovered)
                    NowPlayingEqualizerOverlay(isPlaying: isPlaying),
                ],
              ),
              title: MarqueeText(
                widget.item.title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w700,
                  color: isCurrent
                      ? colors.primary
                      : AppColors.contentTitleFor(context),
                ),
              ),
              subtitle: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PlaylistTrackSubtitle(
                    artist: widget.item.artist,
                    duration: formatDuration(widget.item.duration),
                    isDownloaded: isDownloaded,
                    streamOnlyLabel: strings.streamOnlySong,
                    cloudKey: ValueKey(
                      'library-catalog-cloud-${widget.item.entry.id}',
                    ),
                    textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppColors.contentSubtitleFor(context),
                    ),
                  ),
                  if (downloadState != null)
                    _PlaylistDownloadProgress(
                      key: ValueKey(
                        'library-catalog-download-${widget.item.entry.id}',
                      ),
                      task: downloadState,
                    ),
                ],
              ),
              trailing: widget.selectionActive
                  ? SizedBox(
                      width: 44,
                      child: Icon(
                        widget.selected
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        key: ValueKey(
                          'library-catalog-selection-${widget.item.entry.id}',
                        ),
                        color: widget.selected
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ?widget.reorderHandle,
                        TrackPlayButton(
                          key: ValueKey(
                            'library-catalog-play-${widget.item.entry.id}',
                          ),
                          tooltip: widget.item.isPlayable
                              ? isPlaying
                                    ? strings.pause
                                    : strings.play
                              : strings.choose(
                                  'Canción no disponible en YouTube Music',
                                  'Song unavailable on YouTube Music',
                                ),
                          isPlaying: isPlaying,
                          onPressed: widget.item.isPlayable
                              ? _togglePlayback
                              : null,
                        ),
                        SizedBox(
                          width: 36,
                          height: 44,
                          child: GlassPopupMenuButton<_TrackMenuAction>(
                            key: ValueKey(
                              'library-catalog-menu-${widget.item.entry.id}',
                            ),
                            tooltip: strings.moreOptions,
                            padding: EdgeInsets.zero,
                            iconSize: menuIconSize,
                            child: Center(
                              child: Icon(
                                Icons.more_vert_rounded,
                                size: menuIconSize,
                                color: menuIconColor,
                              ),
                            ),
                            onSelected: (action) =>
                                _handleAction(context, action),
                            itemBuilder: (context) {
                              final entries =
                                  <PopupMenuEntry<_TrackMenuAction>>[];
                              final roomService = ref.read(
                                listeningRoomServiceProvider,
                              );
                              if (roomService.canCurrentUserQueue &&
                                  widget.item.isPlayable) {
                                entries.add(
                                  PopupMenuItem<_TrackMenuAction>(
                                    value: _TrackMenuAction.addToRoomQueue,
                                    child: _trackMenuItem(
                                      context,
                                      Icons.groups_rounded,
                                      strings.language == 'en'
                                          ? 'Add to room queue'
                                          : 'Añadir a la cola de la sala',
                                    ),
                                  ),
                                );
                              }
                              final remote = widget.item.playback?.remoteTrack;
                              if (remote != null &&
                                  (!isDownloaded || canCancelDownload)) {
                                entries.add(
                                  PopupMenuItem<_TrackMenuAction>(
                                    value: _TrackMenuAction.download,
                                    child: _trackMenuItem(
                                      context,
                                      canCancelDownload
                                          ? Icons.close_rounded
                                          : Icons.download_rounded,
                                      canCancelDownload
                                          ? strings.cancelDownload
                                          : strings.download,
                                    ),
                                  ),
                                );
                              }
                              if (widget.item.isPlayable) {
                                entries.add(
                                  PopupMenuItem<_TrackMenuAction>(
                                    value: _TrackMenuAction.addToPlaylist,
                                    child: _trackMenuItem(
                                      context,
                                      Icons.playlist_add_rounded,
                                      strings.addToPlaylist,
                                    ),
                                  ),
                                );
                              }
                              entries.add(
                                PopupMenuItem<_TrackMenuAction>(
                                  value: _TrackMenuAction.removeFromPlaylist,
                                  child: _trackMenuItem(
                                    context,
                                    Icons.playlist_remove_rounded,
                                    widget.playlist.isFavorites
                                        ? strings.removeFromFavorites
                                        : strings.removeFromPlaylist,
                                  ),
                                ),
                              );
                              return entries;
                            },
                          ),
                        ),
                      ],
                    ),
              onTap:
                  widget.onSelectionTap ??
                  (widget.item.isPlayable ? _openOrPlay : null),
              onLongPress: widget.onLongPress,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _togglePlayback() async {
    if (!widget.item.isPlayable) return;
    final snapshot = ref.read(playerControllerProvider).value;
    final queue = ref.read(playbackQueueProvider);
    final player = ref.read(playerControllerProvider.notifier);
    if (_isCurrentOccurrence(snapshot?.trackId, queue)) {
      if (snapshot?.status == PlayerStatus.playing) {
        await player.pause();
        return;
      }
      if (snapshot?.status == PlayerStatus.paused) {
        await player.resume();
        return;
      }
    }
    await _play(player);
  }

  Future<void> _openOrPlay() async {
    if (!widget.item.isPlayable) return;
    final snapshot = ref.read(playerControllerProvider).value;
    final queue = ref.read(playbackQueueProvider);
    final alreadyLoaded =
        _isCurrentOccurrence(snapshot?.trackId, queue) &&
        (snapshot?.status == PlayerStatus.loading ||
            snapshot?.status == PlayerStatus.playing ||
            snapshot?.status == PlayerStatus.paused);
    if (alreadyLoaded) {
      widget.onOpenPlayer();
      return;
    }
    final player = ref.read(playerControllerProvider.notifier);
    final future = _play(player);
    widget.onOpenPlayer();
    await future;
  }

  Future<void> _play(PlayerController player) {
    final playback = widget.item.playback;
    if (playback == null) return Future<void>.value();
    return player.playCatalogPlaylist(
      playback,
      queue: widget.queueItems
          .map((item) => item.playback)
          .whereType<CatalogPlaybackItem>()
          .toList(growable: false),
      playlistId: widget.playlist.id,
    );
  }

  bool _isCurrentOccurrence(String? trackId, PlaybackQueueState queue) {
    if (!InutilPlaybackSyncService.instance.isCurrentDeviceActive) {
      return widget.item.matchesTrackId(trackId);
    }
    final currentLogicalEntryId =
        queue.currentIndex >= 0 && queue.currentIndex < queue.entries.length
        ? queue.entries[queue.currentIndex].logicalEntryId
        : null;
    return currentLogicalEntryId != null
        ? currentLogicalEntryId == widget.item.entry.id
        : widget.item.matchesTrackId(trackId);
  }

  Future<void> _handleAction(
    BuildContext context,
    _TrackMenuAction action,
  ) async {
    final controller = ref.read(playlistsControllerProvider.notifier);
    switch (action) {
      case _TrackMenuAction.addToRoomQueue:
        await _queueLibraryTrackToListeningRoom(
          context,
          ref,
          remote: widget.item.playback?.remoteTrack,
          local: widget.item.localTrack,
        );
      case _TrackMenuAction.download:
        final remote = widget.item.playback?.remoteTrack;
        if (remote == null) return;
        final downloads = ref.read(downloadControllerProvider);
        final downloadController = ref.read(
          downloadControllerProvider.notifier,
        );
        final cancelling = downloads[remote.url]?.isCancellable == true;
        if (cancelling) {
          await downloadController.cancelDownload(remote.url);
        } else {
          await downloadController.downloadAudio(remote);
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                cancelling
                    ? ref.read(appStringsProvider).downloadCancelled
                    : ref.read(appStringsProvider).downloadQueued,
              ),
            ),
          );
        }
      case _TrackMenuAction.addToPlaylist:
        final playlistId = await _pickDestinationPlaylist(
          context,
          ref,
          excludePlaylistId: widget.playlist.id,
        );
        if (playlistId == null || !context.mounted) return;
        final local = widget.item.localTrack;
        final remote = widget.item.playback?.remoteTrack;
        if (local != null) {
          await controller.addTrackToPlaylist(playlistId, local.id);
        } else if (remote != null) {
          await controller.addRemoteTrackToPlaylist(playlistId, remote);
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(ref.read(appStringsProvider).songAddedToPlaylist),
            ),
          );
        }
      case _TrackMenuAction.removeFromPlaylist:
        await controller.removeCatalogEntry(
          widget.playlist.id,
          widget.item.entry.id,
        );
      case _TrackMenuAction.renameTrack:
      case _TrackMenuAction.toggleFavorite:
      case _TrackMenuAction.deleteTrack:
        return;
    }
  }
}

class _TrackListView extends ConsumerWidget {
  const _TrackListView({
    required this.bottomContentPadding,
    required this.title,
    required this.subtitle,
    required this.tracks,
    required this.queueTracks,
    required this.filterController,
    this.filterVisible = true,
    this.searchFocusNode,
    this.onClearOrCloseSearch,
    this.onSearchRequested,
    this.onPlayAll,
    required this.onBack,
    required this.onOpenPlayer,
    required this.mode,
    required this.selectionEnabled,
    required this.selectionBusy,
    required this.selectedTrackIds,
    required this.onSelectTrack,
    required this.onToggleTrack,
    required this.onClearSelection,
    required this.onAddSelected,
    required this.onDeleteSelected,
    this.playlist,
    this.playlistId,
    this.onReorderTracks,
    this.artworkSources = const [],
  });

  final double bottomContentPadding;
  final List<PlaylistArtworkSource> artworkSources;
  final String title;
  final String subtitle;
  final List<LocalTrack> tracks;
  final List<LocalTrack> queueTracks;
  final TextEditingController filterController;
  final bool filterVisible;
  final FocusNode? searchFocusNode;
  final VoidCallback? onClearOrCloseSearch;
  final VoidCallback? onSearchRequested;
  final VoidCallback? onPlayAll;
  final VoidCallback onBack;
  final VoidCallback onOpenPlayer;
  final _TrackListMode mode;
  final bool selectionEnabled;
  final bool selectionBusy;
  final Set<String> selectedTrackIds;
  final ValueChanged<String> onSelectTrack;
  final ValueChanged<String> onToggleTrack;
  final VoidCallback onClearSelection;
  final Future<void> Function(BuildContext context) onAddSelected;
  final Future<void> Function(BuildContext context) onDeleteSelected;
  final Playlist? playlist;
  final String? playlistId;
  final Future<void> Function(List<String> orderedTrackIds)? onReorderTracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final selectionActive = selectionEnabled && selectedTrackIds.isNotEmpty;
    final canReorder =
        onReorderTracks != null &&
        filterController.text.trim().isEmpty &&
        !selectionActive;
    final frame = ScrolledUnderTabFrame(
      surfaceKey: ValueKey(
        selectionActive
            ? 'library-selection-toolbar-padding'
            : 'library-detail-header-surface',
      ),
      pinnedFooterSurfaceKey: const ValueKey('library-filter-region-surface'),
      pinnedFooterHasOwnSurface: true,
      hidePinnedFooterOnScroll: playlist == null,
      scrollKey: const ValueKey('library-track-scroll'),
      header: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: selectionActive
            ? _TrackSelectionToolbar(
                key: const ValueKey('library-selection-toolbar'),
                count: selectedTrackIds.length,
                removesFromPlaylist: mode == _TrackListMode.playlist,
                favorites: playlist?.isFavorites ?? false,
                busy: selectionBusy,
                onClose: onClearSelection,
                onAddToPlaylist: () => onAddSelected(context),
                onDelete: () => onDeleteSelected(context),
              )
            : _DetailHeader(
                key: const ValueKey('library-detail-header'),
                title: title,
                subtitle: subtitle,
                onBack: onBack,
                trailing: playlist == null
                    ? _DownloadedMetadataMenu(trackCount: queueTracks.length)
                    : _PlaylistMenu(
                        playlist: playlist!,
                        onBack: onBack,
                        onSearchRequested: onSearchRequested,
                      ),
              ),
      ),
      pinnedFooter: playlist == null
          ? _LibraryFilterSurface(
              controller: filterController,
              hintText: strings.filterSongs,
            )
          : _PlaylistSearchFooter(
              controller: filterController,
              hintText: strings.filterSongs,
              focusNode: searchFocusNode!,
              visible: filterVisible,
              closeTooltip: strings.close,
              onClearOrClose: onClearOrCloseSearch!,
            ),
      slivers: [
        if (playlist != null)
          SliverToBoxAdapter(
            child: _PlaylistArtworkHeader(
              playlist: playlist!,
              title: title,
              subtitle: subtitle,
              sources: artworkSources,
              onPlayAll: queueTracks.isNotEmpty ? onPlayAll : null,
            ),
          ),
        ...(tracks.isEmpty
            ? <Widget>[
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      strings.noSongsToShow,
                      style: TextStyle(
                        color: AppColors.contentSubtitleFor(context),
                      ),
                    ),
                  ),
                ),
              ]
            : <Widget>[
                SliverPadding(
                  padding: EdgeInsets.only(bottom: bottomContentPadding + 12),
                  sliver: canReorder
                      ? SliverReorderableList(
                          itemCount: tracks.length,
                          onReorderItem: (oldIndex, newIndex) async {
                            final reordered = tracks.toList();
                            final moved = reordered.removeAt(oldIndex);
                            reordered.insert(newIndex, moved);
                            try {
                              await onReorderTracks!(
                                reordered
                                    .map((track) => track.id)
                                    .toList(growable: false),
                              );
                            } catch (error) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text('$error')));
                            }
                          },
                          itemBuilder: (context, index) => _buildTrackRow(
                            context,
                            index,
                            selectionActive: selectionActive,
                            reorderHandle: _LibraryReorderHandle(index: index),
                          ),
                        )
                      : SliverList.builder(
                          itemCount: tracks.length,
                          itemBuilder: (context, index) => _buildTrackRow(
                            context,
                            index,
                            selectionActive: selectionActive,
                          ),
                        ),
                ),
              ]),
      ],
    );
    return playlist == null
        ? frame
        : _PlaylistDetailBackdrop(sources: artworkSources, child: frame);
  }

  Widget _buildTrackRow(
    BuildContext context,
    int index, {
    required bool selectionActive,
    Widget? reorderHandle,
  }) {
    final track = tracks[index];
    return Padding(
      key: ValueKey('library-track-row-${track.id}'),
      padding: const EdgeInsets.fromLTRB(6, 0, 6, appTrackRowGap),
      child: _LocalTrackTile(
        key: ValueKey('library-track-${track.id}'),
        track: track,
        mode: mode,
        playlistId: playlistId,
        queueTracks: queueTracks,
        onOpenPlayer: onOpenPlayer,
        selectionActive: selectionActive,
        selected: selectedTrackIds.contains(track.id),
        onLongPress: selectionEnabled ? () => onSelectTrack(track.id) : null,
        onSelectionTap: selectionActive ? () => onToggleTrack(track.id) : null,
        reorderHandle: reorderHandle,
      ),
    );
  }
}

class _TrackSelectionToolbar extends ConsumerWidget {
  const _TrackSelectionToolbar({
    required this.count,
    required this.removesFromPlaylist,
    required this.favorites,
    required this.busy,
    required this.onClose,
    required this.onAddToPlaylist,
    required this.onDelete,
    this.onDownload,
    super.key,
  });

  final int count;
  final bool removesFromPlaylist;
  final bool favorites;
  final bool busy;
  final VoidCallback onClose;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onDelete;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('library-selection-close'),
            tooltip: strings.close,
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              strings.selectedSongs(count),
              key: const ValueKey('library-selection-count'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppColors.contentHeadingFor(context),
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          GlassPopupMenuButton<_TrackSelectionAction>(
            key: const ValueKey('library-selection-menu'),
            tooltip: strings.moreOptions,
            enabled: !busy,
            icon: Icon(
              Icons.more_vert_rounded,
              color: AppColors.menuIconFor(context),
            ),
            onSelected: (action) {
              switch (action) {
                case _TrackSelectionAction.addToPlaylist:
                  onAddToPlaylist();
                case _TrackSelectionAction.download:
                  onDownload?.call();
                case _TrackSelectionAction.remove:
                  onDelete();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                key: const ValueKey('library-selection-add-to-playlist'),
                value: _TrackSelectionAction.addToPlaylist,
                child: _trackMenuItem(
                  context,
                  Icons.playlist_add_rounded,
                  strings.addToPlaylist,
                ),
              ),
              if (onDownload != null)
                PopupMenuItem(
                  key: const ValueKey('library-selection-download'),
                  value: _TrackSelectionAction.download,
                  child: _trackMenuItem(
                    context,
                    Icons.download_rounded,
                    strings.download,
                  ),
                ),
              PopupMenuItem(
                key: ValueKey(
                  removesFromPlaylist
                      ? 'library-selection-remove-from-playlist'
                      : 'library-selection-delete',
                ),
                value: _TrackSelectionAction.remove,
                child: _trackMenuItem(
                  context,
                  removesFromPlaylist
                      ? (favorites
                            ? Icons.favorite_border_rounded
                            : Icons.playlist_remove_rounded)
                      : Icons.delete_outline_rounded,
                  removesFromPlaylist
                      ? (favorites
                            ? strings.removeFromFavorites
                            : strings.removeFromPlaylist)
                      : strings.deleteSelectedSongs,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _TrackListMode { downloads, playlist }

class _DownloadedMetadataMenu extends ConsumerWidget {
  const _DownloadedMetadataMenu({required this.trackCount});

  final int trackCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(downloadMetadataRefreshControllerProvider);
    final progress = strings.downloadedMetadataProgress(
      state.processed,
      state.total,
    );
    return SizedBox.square(
      dimension: 48,
      child: GlassPopupMenuButton<_DownloadsMenuAction>(
        key: const ValueKey('downloads-metadata-menu'),
        tooltip: state.running ? progress : strings.moreOptions,
        enabled: !state.running && trackCount > 0,
        icon: state.running
            ? Semantics(
                liveRegion: true,
                label: progress,
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: state.total == 0
                        ? null
                        : state.processed / state.total,
                  ),
                ),
              )
            : const Icon(Icons.more_vert_rounded),
        onSelected: (_) => unawaited(_refresh(context, ref)),
        itemBuilder: (context) => [
          PopupMenuItem(
            key: const ValueKey('downloads-refresh-metadata'),
            value: _DownloadsMenuAction.refreshMetadata,
            child: _trackMenuItem(
              context,
              Icons.sync_rounded,
              strings.refreshDownloadedMetadata,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _refresh(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    final controller = ref.read(
      downloadMetadataRefreshControllerProvider.notifier,
    );
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(strings.downloadedMetadataProgress(0, trackCount)),
        ),
      );
    try {
      final result = await controller.refresh();
      if (!messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              strings.downloadedMetadataSummary(
                result.updated,
                result.skipped,
                result.failed,
              ),
            ),
          ),
        );
    } catch (_) {
      if (!messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(strings.downloadedMetadataFailed)),
        );
    }
  }
}

class _LibraryFilterSurface extends StatelessWidget {
  const _LibraryFilterSurface({
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.onClearOrClose,
    this.closeTooltip,
    super.key,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode? focusNode;
  final VoidCallback? onClearOrClose;
  final String? closeTooltip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
      child: AppSurfaceInput(
        key: const ValueKey('library-filter-surface'),
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          textAlignVertical: TextAlignVertical.center,
          decoration: InputDecoration(
            hintText: hintText,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: onClearOrClose == null
                ? null
                : IconButton(
                    key: const ValueKey('library-filter-clear-or-close'),
                    tooltip: closeTooltip,
                    onPressed: onClearOrClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
          ),
        ),
      ),
    );
  }
}

class _PlaylistSearchFooter extends StatelessWidget {
  const _PlaylistSearchFooter({
    required this.controller,
    required this.hintText,
    required this.focusNode,
    required this.visible,
    required this.closeTooltip,
    required this.onClearOrClose,
  });

  final TextEditingController controller;
  final String hintText;
  final FocusNode focusNode;
  final bool visible;
  final String closeTooltip;
  final VoidCallback onClearOrClose;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: duration,
          curve: Curves.easeOut,
          child: ClipRect(
            child: AnimatedSize(
              duration: duration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: visible
                  ? _LibraryFilterSurface(
                      key: const ValueKey('library-playlist-search-visible'),
                      controller: controller,
                      hintText: hintText,
                      focusNode: focusNode,
                      closeTooltip: closeTooltip,
                      onClearOrClose: onClearOrClose,
                    )
                  : const SizedBox.shrink(
                      key: ValueKey('library-playlist-search-hidden'),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryReorderHandle extends ConsumerWidget {
  const _LibraryReorderHandle({required this.index});

  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return Tooltip(
      message: strings.reorderSong,
      child: ReorderableDragStartListener(
        index: index,
        child: SizedBox(
          width: 30,
          height: 48,
          child: Center(
            child: Icon(
              Icons.drag_indicator_rounded,
              size: 20,
              color: AppColors.contentSubtitleFor(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailHeader extends StatelessWidget {
  const _DetailHeader({
    required this.title,
    required this.subtitle,
    required this.onBack,
    this.trailing,
    super.key,
  });

  final String title;
  final String subtitle;
  final VoidCallback onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _NeutralLibraryIconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: Icons.arrow_back_rounded,
          iconSize: 28,
          buttonSize: 48,
          onPressed: onBack,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: AppColors.contentHeadingFor(context),
                  height: 1,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.contentSubtitleFor(context),
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

class _NeutralLibraryIconButton extends StatelessWidget {
  const _NeutralLibraryIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.iconSize,
    this.buttonSize,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final double? iconSize;
  final double? buttonSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: iconSize),
      style: IconButton.styleFrom(
        foregroundColor: colors.onSurface,
        backgroundColor: colors.surfaceContainerHighest.withValues(alpha: 0.84),
        hoverColor: colors.onSurface.withValues(alpha: 0.1),
        focusColor: colors.onSurface.withValues(alpha: 0.12),
        highlightColor: colors.onSurface.withValues(alpha: 0.14),
        shape: CircleBorder(
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.8)),
        ),
        fixedSize: buttonSize == null ? null : Size.square(buttonSize!),
        tapTargetSize: buttonSize == null
            ? null
            : MaterialTapTargetSize.shrinkWrap,
      ),
      constraints: buttonSize == null
          ? null
          : BoxConstraints.tightFor(width: buttonSize, height: buttonSize),
      padding: buttonSize == null ? null : EdgeInsets.zero,
      onPressed: onPressed,
    );
  }
}


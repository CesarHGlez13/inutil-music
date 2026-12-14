part of 'library_panel.dart';

class _PlaylistMenu extends ConsumerWidget {
  const _PlaylistMenu({
    required this.playlist,
    required this.onBack,
    this.onSearchRequested,
  });

  final Playlist playlist;
  final VoidCallback onBack;
  final VoidCallback? onSearchRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final hasPendingDownloads = ref.watch(
      playlistHasPendingDownloadsProvider(playlist.id),
    );
    final preparingDownloads = ref.watch(
      playlistDownloadPreparationsProvider.select(
        (ids) => ids.contains(playlist.id),
      ),
    );
    final canCancelDownloads = hasPendingDownloads || preparingDownloads;
    final buttonSize = AppPlatform.isMobile ? 48.0 : 52.0;
    final buttonWidth = AppPlatform.isMobile ? 36.0 : 40.0;
    final iconSize = AppPlatform.isMobile ? 32.0 : 24.0;
    final menuIconColor = AppColors.menuIconFor(context);
    return SizedBox(
      width: buttonWidth,
      height: buttonSize,
      child: GlassPopupMenuButton<_PlaylistMenuAction>(
        tooltip: strings.moreOptions,
        padding: EdgeInsets.zero,
        iconSize: iconSize,
        child: Center(
          child: Icon(
            Icons.more_vert_rounded,
            size: iconSize,
            color: menuIconColor,
          ),
        ),
        onSelected: (action) => _handleAction(context, ref, action),
        itemBuilder: (context) => [
          if (onSearchRequested != null)
            PopupMenuItem(
              key: ValueKey('playlist-search-${playlist.id}'),
              value: _PlaylistMenuAction.searchSongs,
              child: _trackMenuItem(
                context,
                Icons.search_rounded,
                strings.searchPlaylistSongs,
              ),
            ),
          PopupMenuItem(
            key: ValueKey(
              canCancelDownloads
                  ? 'playlist-cancel-downloads-${playlist.id}'
                  : 'playlist-download-all-${playlist.id}',
            ),
            value: canCancelDownloads
                ? _PlaylistMenuAction.cancelDownloads
                : _PlaylistMenuAction.downloadAll,
            child: _trackMenuItem(
              context,
              canCancelDownloads ? Icons.close_rounded : Icons.download_rounded,
              canCancelDownloads
                  ? strings.cancelDownloads
                  : strings.downloadAll,
            ),
          ),
          PopupMenuItem(
            key: ValueKey('playlist-share-${playlist.id}'),
            value: _PlaylistMenuAction.sharePlaylist,
            child: Row(
              children: [
                Icon(Icons.share_rounded, color: menuIconColor),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    strings.sharePlaylist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (!playlist.isFavorites) ...[
            PopupMenuItem(
              value: _PlaylistMenuAction.renamePlaylist,
              child: Row(
                children: [
                  Icon(
                    Icons.drive_file_rename_outline_rounded,
                    color: menuIconColor,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      strings.renamePlaylist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: _PlaylistMenuAction.deletePlaylist,
              child: Row(
                children: [
                  Icon(Icons.delete_outline_rounded, color: menuIconColor),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      strings.deletePlaylist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    _PlaylistMenuAction action,
  ) async {
    switch (action) {
      case _PlaylistMenuAction.searchSongs:
        onSearchRequested?.call();
      case _PlaylistMenuAction.cancelDownloads:
        final strings = ref.read(appStringsProvider);
        try {
          await ref
              .read(downloadControllerProvider.notifier)
              .cancelPlaylistDownloads(playlist);
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(strings.downloadsCancelled)));
        } catch (error) {
          debugPrint('Could not cancel playlist downloads: $error');
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(strings.bulkDownloadCancelFailed)),
          );
        }
      case _PlaylistMenuAction.downloadAll:
        final strings = ref.read(appStringsProvider);
        try {
          final queued = await ref
              .read(downloadControllerProvider.notifier)
              .downloadPlaylist(playlist);
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                queued == 0
                    ? strings.noPendingPlaylistDownloads
                    : strings.songsQueuedForDownload(queued),
              ),
            ),
          );
        } catch (error) {
          debugPrint('Could not queue playlist downloads: $error');
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(strings.playlistDownloadFailed)),
          );
        }
      case _PlaylistMenuAction.sharePlaylist:
        await _sharePlaylist(context, ref);
      case _PlaylistMenuAction.renamePlaylist:
        await _renamePlaylist(context, ref);
      case _PlaylistMenuAction.deletePlaylist:
        await _deletePlaylist(context, ref);
    }
  }

  Future<void> _sharePlaylist(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    final isAuthenticated = ref
        .read(youtubeMusicAuthControllerProvider)
        .isAuthenticated;
    final format = isAuthenticated
        ? await showAppDialog<_PlaylistShareFormat>(
            context: context,
            builder: (dialogContext) => AppAlertDialog(
              key: const Key('playlist-share-format-dialog'),
              title: Text(strings.sharePlaylistTitle),
              scrollable: true,
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      key: const Key('playlist-share-csv'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.description_outlined),
                      title: Text(strings.sharePlaylistCsv),
                      subtitle: Text(strings.sharePlaylistCsvDescription),
                      onTap: () => Navigator.of(
                        dialogContext,
                      ).pop(_PlaylistShareFormat.csv),
                    ),
                    ListTile(
                      key: const Key('playlist-share-url'),
                      enabled: !playlist.isFavorites,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.link_rounded),
                      title: Text(strings.sharePlaylistYouTubeMusicUrl),
                      subtitle: Text(
                        playlist.isFavorites
                            ? strings.favoritesPlaylistUrlUnavailable
                            : strings.sharePlaylistUrlDescription,
                      ),
                      onTap: () => Navigator.of(
                        dialogContext,
                      ).pop(_PlaylistShareFormat.youtubeMusicUrl),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  key: const Key('playlist-share-format-cancel'),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(strings.cancel),
                ),
              ],
            ),
          )
        : _PlaylistShareFormat.csv;
    if (!context.mounted || format == null) return;
    switch (format) {
      case _PlaylistShareFormat.csv:
        await _sharePlaylistCsv(context, ref);
      case _PlaylistShareFormat.youtubeMusicUrl:
        await _sharePlaylistUrl(context, ref);
    }
  }

  Future<void> _sharePlaylistCsv(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    try {
      final snapshot = await ref
          .read(libraryOperationCoordinatorProvider)
          .runWithGate(() async {
            final catalog = await ref.read(
              catalogPlaylistProvider(playlist.id).future,
            );
            if (catalog == null) {
              throw StateError('The playlist is no longer available.');
            }
            final tracks = await ref.read(libraryTracksProvider.future);
            return (catalog: catalog, tracks: tracks);
          });
      if (!context.mounted) return;
      await ref
          .read(playlistCsvShareServiceProvider)
          .sharePlaylist(
            playlist: snapshot.catalog,
            localTracks: snapshot.tracks,
            title: strings.sharePlaylistTitle,
            subject: snapshot.catalog.playlist.name,
            sharePositionOrigin: sharePositionOriginForContext(context),
          );
    } catch (error) {
      debugPrint('Could not share playlist CSV: $error');
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.playlistShareFailed)));
    }
  }

  Future<void> _sharePlaylistUrl(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    if (!ref.read(youtubeMusicAuthControllerProvider).isAuthenticated ||
        playlist.isFavorites) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.playlistShareUrlUnavailable)),
      );
      return;
    }
    late final Map<String, YouTubeMusicShareablePlaylistBinding> bindings;
    try {
      bindings = await ref.read(
        youtubeMusicShareablePlaylistBindingDetailsProvider.future,
      );
    } catch (error) {
      debugPrint('Could not read synchronized playlist binding: $error');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.playlistShareUrlUnavailable)),
      );
      return;
    }
    final binding = bindings[playlist.id];
    final service = ref.read(youtubeMusicPlaylistShareServiceProvider);
    if (binding == null ||
        !service.canShare(
          remotePlaylistId: binding.remotePlaylistId,
          playlistName: playlist.name,
        )) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.playlistShareUrlUnavailable)),
      );
      return;
    }

    var visibilityChanged = false;
    if (!binding.isDirectlyShareable) {
      if (!context.mounted) return;
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => AppAlertDialog(
          title: Text(strings.sharePlaylistTitle),
          content: Text(strings.sharePrivatePlaylistExplanation),
          actions: [
            TextButton(
              key: const Key('playlist-share-private-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton.icon(
              key: const Key('playlist-share-make-unlisted'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.link_rounded),
              label: Text(strings.makeUnlistedAndShare),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final preparationError = await showAppDialog<Object>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _PlaylistSharePreparationDialog(
          message: strings.preparingPlaylistShare,
          operation: () =>
              ref.read(youtubeMusicMakePlaylistUnlistedForSharingProvider)(
                localPlaylistId: playlist.id,
                expectedRemotePlaylistId: binding.remotePlaylistId,
              ),
        ),
      );
      if (preparationError != null) {
        debugPrint(
          'Could not make synchronized playlist unlisted: $preparationError',
        );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.playlistVisibilityChangeFailed)),
        );
        return;
      }
      visibilityChanged = true;
    }

    try {
      if (!context.mounted) return;
      await service.sharePlaylist(
        remotePlaylistId: binding.remotePlaylistId,
        playlistName: playlist.name,
        message: strings.sharePlaylistMessage(playlist.name),
        title: strings.sharePlaylistTitle,
        subject: strings.sharePlaylistTitle,
        // Recalculate after any visibility dialog/network wait so iPad never
        // receives a stale popover anchor after a rotation or layout change.
        sharePositionOrigin: sharePositionOriginForContext(context),
      );
    } catch (error) {
      debugPrint('Could not share synchronized playlist: $error');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            visibilityChanged
                ? strings.playlistShareFailedAfterVisibilityChange
                : strings.playlistShareFailed,
          ),
        ),
      );
    }
  }

  Future<void> _renamePlaylist(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    final rawName = await showAppDialog<String>(
      context: context,
      builder: (_) => _NameDialog(
        title: strings.renamePlaylist,
        initialValue: playlist.name,
        hint: strings.name,
        cancelLabel: strings.cancel,
        confirmLabel: strings.rename,
      ),
    );
    final name = rawName?.trim();
    if (name == null || name.isEmpty || name == playlist.name) {
      return;
    }

    await ref
        .read(playlistsControllerProvider.notifier)
        .renamePlaylist(playlist.id, name);
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ref.read(appStringsProvider).playlistRenamed)),
    );
  }

  Future<void> _deletePlaylist(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    final controller = ref.read(playlistsControllerProvider.notifier);
    final options = await controller.playlistDeleteOptions(playlist.id);
    if (!context.mounted) return;
    final scope = await showAppDialog<PlaylistDeleteScope>(
      context: context,
      builder: (dialogContext) {
        final linked = options.isYouTubeMusicLinked;
        final canDeleteRemote = options.canDeleteFromYouTubeMusic;
        return AppAlertDialog(
          title: Text(strings.deletePlaylist),
          content: Text(
            linked
                ? canDeleteRemote
                      ? strings.confirmDeleteSyncedPlaylist
                      : strings.confirmDeleteReadOnlySyncedPlaylist
                : strings.confirmDeletePlaylist,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(strings.cancel),
            ),
            if (linked)
              TextButton(
                key: const Key('playlist-delete-local-only'),
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop(PlaylistDeleteScope.localOnly),
                child: Text(strings.removePlaylistFromInutil),
              )
            else
              FilledButton.icon(
                icon: const Icon(Icons.delete_outline_rounded),
                label: Text(strings.delete),
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop(PlaylistDeleteScope.localOnly),
              ),
            if (canDeleteRemote)
              FilledButton.icon(
                key: const Key('playlist-delete-youtube-too'),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                  foregroundColor: Theme.of(dialogContext).colorScheme.onError,
                ),
                icon: const Icon(Icons.delete_forever_outlined),
                label: Text(strings.deletePlaylistFromYouTubeMusic),
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop(PlaylistDeleteScope.youtubeMusicToo),
              ),
          ],
        );
      },
    );
    if (scope == null) {
      return;
    }

    await controller.deletePlaylist(playlist.id, scope: scope);
    if (!context.mounted) {
      return;
    }
    onBack();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          scope == PlaylistDeleteScope.youtubeMusicToo
              ? ref
                    .read(appStringsProvider)
                    .youtubeMusicPlaylistDeletionScheduled
              : ref.read(appStringsProvider).playlistDeleted,
        ),
      ),
    );
  }
}

class _PlaylistSharePreparationDialog extends StatefulWidget {
  const _PlaylistSharePreparationDialog({
    required this.message,
    required this.operation,
  });

  final String message;
  final Future<void> Function() operation;

  @override
  State<_PlaylistSharePreparationDialog> createState() =>
      _PlaylistSharePreparationDialogState();
}

class _PlaylistSharePreparationDialogState
    extends State<_PlaylistSharePreparationDialog> {
  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    Object? error;
    try {
      await widget.operation();
    } catch (caughtError) {
      error = caughtError;
    }
    if (!mounted) return;
    Navigator.of(context).pop<Object>(error);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AppAlertDialog(
        key: const Key('playlist-share-preparing'),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 16),
            Flexible(child: Text(widget.message)),
          ],
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initialValue,
    required this.hint,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final String initialValue;
  final String hint;
  final String cancelLabel;
  final String confirmLabel;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: _closeWithName,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.check_rounded),
          label: Text(widget.confirmLabel),
          onPressed: () => _closeWithName(_controller.text),
        ),
      ],
    );
  }

  void _closeWithName(String value) {
    Navigator.of(context).pop(value.trim());
  }
}

class _PanelLoading extends StatelessWidget {
  const _PanelLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(child: CircularProgressIndicator());
  }
}

class _PanelError extends StatelessWidget {
  const _PanelError({
    required this.error,
    required this.onBack,
    required this.title,
  });

  final Object error;
  final VoidCallback onBack;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DetailHeader(title: title, subtitle: 'Error', onBack: onBack),
        Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            error.toString(),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return AppSectionTitle(text);
  }
}

class _PlaylistList extends StatelessWidget {
  const _PlaylistList({
    required this.artworkRotationSeed,
    required this.playlists,
    required this.libraryTracks,
    required this.catalogPlaylists,
    required this.strings,
    required this.onOpenPlaylist,
    this.gridView = false,
  });

  final List<Playlist> playlists;
  final int artworkRotationSeed;
  final List<LocalTrack> libraryTracks;
  final Map<String, CatalogPlaylist> catalogPlaylists;
  final AppStrings strings;
  final bool gridView;
  final ValueChanged<String> onOpenPlaylist;

  @override
  Widget build(BuildContext context) {
    if (playlists.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            strings.noLocalPlaylists,
            style: TextStyle(color: AppColors.contentSubtitleFor(context)),
          ),
        ),
      );
    }

    final tracksById = {for (final track in libraryTracks) track.id: track};

    if (gridView) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 14,
            crossAxisSpacing: 12,
            childAspectRatio: 0.78,
          ),
          itemCount: playlists.length,
          itemBuilder: (context, index) {
            final playlist = playlists[index];
            return RepaintBoundary(
              child: _PlaylistSummaryRow(
                playlist: playlist,
                catalog: catalogPlaylists[playlist.id],
                libraryTracks: libraryTracks,
                tracksById: tracksById,
                artworkRotationSeed: artworkRotationSeed,
                strings: strings,
                gridView: true,
                onTap: () => onOpenPlaylist(playlist.id),
              ),
            );
          },
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverList.builder(
        itemCount: playlists.length,
        itemBuilder: (context, index) {
          final playlist = playlists[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: RepaintBoundary(
              child: _PlaylistSummaryRow(
                playlist: playlist,
                catalog: catalogPlaylists[playlist.id],
                libraryTracks: libraryTracks,
                tracksById: tracksById,
                artworkRotationSeed: artworkRotationSeed,
                strings: strings,
                gridView: false,
                onTap: () => onOpenPlaylist(playlist.id),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlaylistSummaryRow extends ConsumerWidget {
  const _PlaylistSummaryRow({
    required this.playlist,
    required this.catalog,
    required this.libraryTracks,
    required this.tracksById,
    required this.artworkRotationSeed,
    required this.strings,
    required this.onTap,
    this.gridView = false,
  });

  final Playlist playlist;
  final CatalogPlaylist? catalog;
  final List<LocalTrack> libraryTracks;
  final Map<String, LocalTrack> tracksById;
  final int artworkRotationSeed;
  final AppStrings strings;
  final bool gridView;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlistTracks = playlist.trackIds
        .map((id) => tracksById[id])
        .whereType<LocalTrack>()
        .toList(growable: false);
    final currentCatalog = catalog;
    final catalogItems = currentCatalog == null
        ? const <_CatalogDisplayItem>[]
        : ref.watch(
            _catalogDisplayItemsProvider((
              playlist: currentCatalog,
              libraryTracks: libraryTracks,
            )),
          );
    final itemCount = currentCatalog == null
        ? playlistTracks.length
        : catalogItems.length;
    final duration = currentCatalog == null
        ? sumKnownDurations(playlistTracks.map((track) => track.duration))
        : sumKnownDurations(catalogItems.map((item) => item.duration));
    final thumbnailSources = playlistArtworkSourcesFor(
      ref,
      playlist,
      () =>
          catalogItems.isEmpty && playlistTracks.isNotEmpty ||
              currentCatalog == null
          ? _playlistThumbnailSources(
              playlist,
              tracksById,
              rotationSeed: artworkRotationSeed,
            )
          : _catalogPlaylistThumbnailSources(
              playlist.id,
              catalogItems,
              rotationSeed: artworkRotationSeed,
            ),
    );
    if (gridView) {
      return _PlaylistGridCard(
        key: ValueKey('library-playlist-${playlist.id}'),
        playlist: playlist,
        thumbnailSources: thumbnailSources,
        subtitle: strings.songCountWithDuration(itemCount, duration),
        strings: strings,
        onTap: onTap,
      );
    }
    return _PlaylistRow(
      key: ValueKey('library-playlist-${playlist.id}'),
      playlist: playlist,
      thumbnailSources: thumbnailSources,
      subtitle: strings.songCountWithDuration(itemCount, duration),
      strings: strings,
      onTap: onTap,
    );
  }
}

class _PlaylistGridCard extends StatelessWidget {
  const _PlaylistGridCard({
    required this.playlist,
    required this.thumbnailSources,
    required this.subtitle,
    required this.strings,
    required this.onTap,
    super.key,
  });

  final Playlist playlist;
  final List<PlaylistArtworkSource> thumbnailSources;
  final String subtitle;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final title = playlist.isFavorites ? strings.favorites : playlist.name;

    return Material(
      color: isDark
          ? Colors.white.withValues(alpha: 0.045)
          : theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.28),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final side = constraints.biggest.shortestSide;
                    return Center(
                      child: PlaylistArtworkEditor(
                        playlist: playlist,
                        child: Stack(
                          children: [
                            if (thumbnailSources.isEmpty)
                              Container(
                                width: side,
                                height: side,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      visual.primaryAccent.withValues(
                                        alpha: 0.72,
                                      ),
                                      visual.surfaceElevatedDark,
                                    ],
                                  ),
                                ),
                                child: Icon(
                                  playlist.isFavorites
                                      ? Icons.favorite_rounded
                                      : Icons.queue_music_rounded,
                                  size: 36,
                                  color: Colors.white,
                                ),
                              )
                            else
                              PlaylistArtworkMosaic(
                                key: ValueKey(
                                  'library-playlist-artwork-${playlist.id}',
                                ),
                                sources: thumbnailSources,
                                size: side,
                                borderRadius: 14,
                              ),
                            if (playlist.isFavorites)
                              const Positioned(
                                top: 6,
                                right: 6,
                                child: FavoriteStarBadge(iconSize: 16),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11.2,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({
    required this.playlist,
    required this.thumbnailSources,
    required this.subtitle,
    required this.strings,
    required this.onTap,
    super.key,
  });

  final Playlist playlist;
  final List<PlaylistArtworkSource> thumbnailSources;
  final String subtitle;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final title = playlist.isFavorites ? strings.favorites : playlist.name;

    return Material(
      color: isDark
          ? Colors.white.withValues(alpha: 0.05)
          : theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.28),
            width: 0.8,
          ),
        ),
        child: ListTile(
          minTileHeight: _libraryArtworkRowMinHeight,
          minVerticalPadding: 7,
          contentPadding: _libraryOverviewContentPadding,
          horizontalTitleGap: 14,
          leading: PlaylistArtworkEditor(
            playlist: playlist,
            child: thumbnailSources.isEmpty
                ? _FolderIcon(
                    icon: playlist.isFavorites
                        ? Icons.favorite_rounded
                        : Icons.queue_music_rounded,
                  )
                : Stack(
                    children: [
                      PlaylistArtworkMosaic(
                        key: ValueKey(
                          'library-playlist-artwork-${playlist.id}',
                        ),
                        sources: thumbnailSources,
                        size: _libraryOverviewArtworkSize,
                        borderRadius: 14,
                      ),
                      if (playlist.isFavorites)
                        const Positioned(
                          top: 2,
                          right: 2,
                          child: FavoriteStarBadge(iconSize: 15),
                        ),
                    ],
                  ),
          ),
          title: Row(
            children: [
              if (playlist.isFavorites) ...[
                Icon(
                  Icons.push_pin_rounded,
                  size: 13,
                  color: visual.primaryAccent,
                ),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: MarqueeText(
                  title,
                  style: appListCardTitleStyle(
                    context,
                  ).copyWith(fontSize: 15.2),
                ),
              ),
            ],
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: appListCardSubtitleStyle(context).copyWith(fontSize: 12.2),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

List<PlaylistArtworkSource> _playlistThumbnailSources(
  Playlist playlist,
  Map<String, LocalTrack> tracksById, {
  int? rotationSeed,
}) {
  final sources = playlist.trackIds
      .map((id) => tracksById[id])
      .whereType<LocalTrack>()
      .map(preferredLocalPlaylistArtworkSource);
  return rotatingPlaylistArtworkSources(
    playlistId: playlist.id,
    candidates: sources,
    rotationSeed: rotationSeed,
  );
}

/// The photo stays in the scrollable header; the list only inherits its tone.
class _PlaylistDetailBackdrop extends StatelessWidget {
  const _PlaylistDetailBackdrop({required this.sources, required this.child});

  final List<PlaylistArtworkSource> sources;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: ArtworkColorPageBackground(
            artworkSource: sources.firstOrNull?.source,
            keyPrefix: 'library-playlist',
          ),
        ),
        child,
      ],
    );
  }
}

class _PlaylistArtworkHeader extends ConsumerWidget {
  const _PlaylistArtworkHeader({
    required this.playlist,
    required this.title,
    required this.subtitle,
    required this.sources,
    this.onPlayAll,
  });

  final Playlist playlist;
  final String title;
  final String subtitle;
  final List<PlaylistArtworkSource> sources;
  final VoidCallback? onPlayAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700;
        final artworkSize = wide
            ? 180.0
            : (constraints.maxWidth * 0.44).clamp(120.0, 200.0).toDouble();
        // Foreground and blur reuse the same four bounded cache entries.
        final decodeWidth =
            ((sources.length > 1 ? artworkSize / 2 : artworkSize) *
                    MediaQuery.devicePixelRatioOf(context))
                .ceil()
                .clamp(1, 1280);
        final artwork = PlaylistArtworkEditor(
          playlist: playlist,
          child: PlaylistArtworkMosaic(
            key: ValueKey('library-playlist-hero-${playlist.id}'),
            sources: sources,
            size: artworkSize,
            borderRadius: 16,
            cacheWidth: decodeWidth,
          ),
        );
        final description = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: wide
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: wide ? TextAlign.start : TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: AppColors.contentTitleFor(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: wide ? TextAlign.start : TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.contentSubtitleFor(context),
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: FilledButton.icon(
                key: ValueKey('library-play-all-${playlist.id}'),
                onPressed: onPlayAll,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(strings.play),
              ),
            ),
          ],
        );
        return RepaintBoundary(
          child: Stack(
            children: [
              Positioned.fill(
                child: ArtworkGradientHeaderBackground(
                  artworkSource: sources.firstOrNull?.source,
                  cacheWidth: decodeWidth,
                  keyPrefix: 'library-playlist',
                  backgroundArtwork: FittedBox(
                    fit: BoxFit.cover,
                    child: PlaylistArtworkMosaic(
                      sources: sources,
                      size: artworkSize,
                      borderRadius: 0,
                      cacheWidth: decodeWidth,
                    ),
                  ),
                ),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(20, 16, 20, wide ? 28 : 24),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              artwork,
                              const SizedBox(width: 28),
                              Expanded(child: description),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              artwork,
                              const SizedBox(height: 16),
                              description,
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FolderShell extends StatefulWidget {
  const _FolderShell({required this.child});

  final Widget child;

  @override
  State<_FolderShell> createState() => _FolderShellState();
}

class _FolderShellState extends State<_FolderShell> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(appCardRadius),
      side: BorderSide(
        color: _hovered
            ? colors.primary
            : appListCardBorder(context, solidInLiquidGlass: true),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AppCardGradientBorder(
        solidInLiquidGlass: true,
        emphasized: _hovered,
        width: _hovered ? 1.4 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: ShapeDecoration(
            color: appListCardSurface(context),
            shape: shape,
          ),
          child: Material(
            color: Colors.transparent,
            elevation: 0,
            shadowColor: const Color(0x14000000),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(appCardRadius),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _FolderIcon extends StatelessWidget {
  const _FolderIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).extension<AppAccentTheme>();
    final gradientColors = accent == null
        ? const [Color(0xFF18C75A), Color(0xFF0B8F43), Color(0xFF076B35)]
        : [accent.seed, accent.dark, accent.dark.withValues(alpha: 0.78)];
    return Container(
      width: _libraryOverviewArtworkSize,
      height: _libraryOverviewArtworkSize,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradientColors,
        ),
        borderRadius: BorderRadius.circular(appListCardIconRadius),
      ),
      child: Icon(icon, color: Theme.of(context).colorScheme.onPrimary),
    );
  }
}

class _LocalTrackTile extends ConsumerStatefulWidget {
  const _LocalTrackTile({
    required this.track,
    required this.mode,
    required this.onOpenPlayer,
    required this.queueTracks,
    required this.selectionActive,
    required this.selected,
    required this.onLongPress,
    required this.onSelectionTap,
    this.reorderHandle,
    this.playlistId,
    super.key,
  });

  final LocalTrack track;
  final _TrackListMode mode;
  final VoidCallback onOpenPlayer;
  final List<LocalTrack> queueTracks;
  final bool selectionActive;
  final bool selected;
  final VoidCallback? onLongPress;
  final VoidCallback? onSelectionTap;
  final Widget? reorderHandle;
  final String? playlistId;

  @override
  ConsumerState<_LocalTrackTile> createState() => _LocalTrackTileState();
}

class _LocalTrackTileState extends ConsumerState<_LocalTrackTile> {
  bool _hovered = false;

  LocalTrack get track => widget.track;
  _TrackListMode get mode => widget.mode;
  VoidCallback get onOpenPlayer => widget.onOpenPlayer;
  List<LocalTrack> get queueTracks => widget.queueTracks;
  String? get playlistId => widget.playlistId;
  bool get selectionActive => widget.selectionActive;
  bool get selected => widget.selected;

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select((ids) => ids.contains(track.id)),
    );
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (trackId: snapshot?.trackId, status: snapshot?.status);
      }),
    );
    final isCurrent =
        playback.trackId == track.id &&
        (playback.status == PlayerStatus.loading ||
            playback.status == PlayerStatus.playing ||
            playback.status == PlayerStatus.paused);
    final isPlaying = isCurrent && playback.status == PlayerStatus.playing;
    final colors = Theme.of(context).colorScheme;
    final artwork = preferredLocalTrackArtworkSource(track);
    final menuButtonSize = AppPlatform.isMobile ? 48.0 : 52.0;
    final menuButtonWidth = AppPlatform.isMobile ? 36.0 : 40.0;
    final menuIconSize = AppPlatform.isMobile ? 32.0 : 28.0;
    final menuItemIconColor = AppColors.menuIconFor(context);
    final localAudioAvailable = ref
        .watch(localTrackAudioAvailabilityProvider(track))
        .maybeWhen(data: (available) => available, orElse: () => true);
    final remoteTrack = mode == _TrackListMode.playlist
        ? _remoteTrackInfoForLocal(track)
        : null;
    final remoteUrl = remoteTrack?.url;
    final downloadState = ref.watch(
      downloadControllerProvider.select(
        (tasks) => remoteUrl == null ? null : tasks[remoteUrl],
      ),
    );
    final canCancelDownload = downloadState?.isCancellable == true;
    final borderRadius = BorderRadius.circular(appCardRadius);
    final baseColor = AppColors.cardSurfaceFor(context);
    final resolvedSurfaceColor = selected
        ? Color.alphaBlend(colors.primary.withValues(alpha: 0.14), baseColor)
        : isCurrent
        ? Color.alphaBlend(colors.onSurface.withValues(alpha: 0.075), baseColor)
        : baseColor;
    final borderColor = selected
        ? colors.primary
        : isCurrent
        ? colors.primary
        : _hovered
        ? colors.primary
        : AppColors.cardBorderFor(context, solidInLiquidGlass: true);
    return Semantics(
      selected: selectionActive ? selected : null,
      container: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AppCardGradientBorder(
          solidInLiquidGlass: true,
          emphasized: selected || isCurrent || _hovered,
          width: selected || _hovered ? 1.4 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: resolvedSurfaceColor,
              borderRadius: borderRadius,
              border: Border.all(
                color: borderColor,
                width: selected || _hovered ? 1.4 : 1,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: ListTile(
                dense: false,
                minTileHeight: 70,
                minVerticalPadding: 7,
                contentPadding: const EdgeInsets.only(left: 12, right: 4),
                horizontalTitleGap: 10,
                shape: RoundedRectangleBorder(borderRadius: borderRadius),
                tileColor: Colors.transparent,
                leading: Stack(
                  children: [
                    _LocalArtwork(
                      key: ValueKey('library-track-artwork-${track.id}'),
                      source: artwork?.source,
                      fallbackSource: artwork?.fallbackSource,
                    ),
                    if (isFavorite)
                      const Positioned(
                        top: 1,
                        right: 1,
                        child: FavoriteStarBadge(iconSize: 15),
                      ),
                    if (isCurrent || _hovered)
                      NowPlayingEqualizerOverlay(
                        key: ValueKey('now-playing-${track.id}'),
                        isPlaying: isPlaying,
                      ),
                  ],
                ),
                title: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w700,
                    color: AppColors.contentTitleFor(context),
                  ),
                ),
                subtitle: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PlaylistTrackSubtitle(
                      artist: track.artist,
                      duration: formatDuration(track.duration),
                      isDownloaded:
                          mode != _TrackListMode.playlist ||
                          localAudioAvailable,
                      streamOnlyLabel: strings.streamOnlySong,
                      cloudKey: ValueKey('library-legacy-cloud-${track.id}'),
                      textStyle: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(
                            color: AppColors.contentSubtitleFor(context),
                          ),
                    ),
                    if (downloadState != null)
                      _PlaylistDownloadProgress(
                        key: ValueKey('library-legacy-download-${track.id}'),
                        task: downloadState,
                      ),
                  ],
                ),
                trailing: selectionActive
                    ? SizedBox.square(
                        dimension: 48,
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 160),
                            child: Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              key: ValueKey(
                                selected
                                    ? 'selection-check-${track.id}'
                                    : 'selection-empty-${track.id}',
                              ),
                              color: selected
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                              size: 28,
                            ),
                          ),
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ?widget.reorderHandle,
                          TrackPlayButton(
                            key: ValueKey('library-track-play-${track.id}'),
                            tooltip: isPlaying ? strings.pause : strings.play,
                            isPlaying: isPlaying,
                            onPressed: () => _togglePlayback(ref),
                          ),
                          SizedBox(
                            width: menuButtonWidth,
                            height: menuButtonSize,
                            child: GlassPopupMenuButton<_TrackMenuAction>(
                              key: ValueKey('library-track-menu-${track.id}'),
                              tooltip: strings.moreOptions,
                              padding: EdgeInsets.zero,
                              splashRadius: menuButtonSize / 2,
                              iconSize: menuIconSize,
                              child: Center(
                                child: Icon(
                                  Icons.more_vert_rounded,
                                  size: menuIconSize,
                                  color: menuItemIconColor,
                                ),
                              ),
                              onSelected: (action) =>
                                  _handleAction(context, ref, action),
                              itemBuilder: (context) => switch (mode) {
                                _TrackListMode.downloads => [
                                  PopupMenuItem(
                                    value: _TrackMenuAction.renameTrack,
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons
                                              .drive_file_rename_outline_rounded,
                                          color: menuItemIconColor,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(strings.rename),
                                      ],
                                    ),
                                  ),
                                  if (ref
                                      .read(listeningRoomServiceProvider)
                                      .canCurrentUserQueue)
                                    PopupMenuItem(
                                      value: _TrackMenuAction.addToRoomQueue,
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.groups_rounded,
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                          ),
                                          const SizedBox(width: 12),
                                          Text(
                                            strings.language == 'en'
                                                ? 'Add to room queue'
                                                : 'Añadir a la cola de la sala',
                                          ),
                                        ],
                                      ),
                                    ),
                                  PopupMenuItem(
                                    value: _TrackMenuAction.addToPlaylist,
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.playlist_add_rounded,
                                          color: menuItemIconColor,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(strings.addToPlaylist),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: _TrackMenuAction.toggleFavorite,
                                    child: Row(
                                      children: [
                                        Icon(
                                          isFavorite
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                          color: isFavorite
                                              ? Theme.of(
                                                  context,
                                                ).colorScheme.primary
                                              : menuItemIconColor,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          isFavorite
                                              ? strings.removeFromFavorites
                                              : strings.addToFavorites,
                                        ),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: _TrackMenuAction.deleteTrack,
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.delete_outline_rounded,
                                          color: menuItemIconColor,
                                        ),
                                        const SizedBox(width: 12),
                                        Text(strings.deleteSong),
                                      ],
                                    ),
                                  ),
                                ],
                                _TrackListMode.playlist => [
                                  if (remoteTrack != null)
                                    PopupMenuItem(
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
                                  if (ref
                                      .read(listeningRoomServiceProvider)
                                      .canCurrentUserQueue)
                                    PopupMenuItem(
                                      value: _TrackMenuAction.addToRoomQueue,
                                      child: _trackMenuItem(
                                        context,
                                        Icons.groups_rounded,
                                        strings.language == 'en'
                                            ? 'Add to room queue'
                                            : 'Añadir a la cola de la sala',
                                      ),
                                    ),
                                  PopupMenuItem(
                                    value: _TrackMenuAction.addToPlaylist,
                                    child: _trackMenuItem(
                                      context,
                                      Icons.playlist_add_rounded,
                                      strings.addToPlaylist,
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: _TrackMenuAction.renameTrack,
                                    child: _trackMenuItem(
                                      context,
                                      Icons.drive_file_rename_outline_rounded,
                                      strings.rename,
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: _TrackMenuAction.toggleFavorite,
                                    child: _trackMenuItem(
                                      context,
                                      isFavorite
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      isFavorite
                                          ? strings.removeFromFavorites
                                          : strings.addToFavorites,
                                    ),
                                  ),
                                  if (playlistId != Playlist.favoritesId)
                                    PopupMenuItem(
                                      value:
                                          _TrackMenuAction.removeFromPlaylist,
                                      child: _trackMenuItem(
                                        context,
                                        Icons.playlist_remove_rounded,
                                        strings.removeFromPlaylist,
                                      ),
                                    ),
                                ],
                              },
                            ),
                          ),
                        ],
                      ),
                onLongPress: widget.onLongPress,
                onTap: widget.onSelectionTap ?? () => _openOrPlay(ref),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _togglePlayback(WidgetRef ref) async {
    final snapshot = ref.read(playerControllerProvider).value;
    final player = ref.read(playerControllerProvider.notifier);
    if (snapshot?.trackId == track.id) {
      if (snapshot?.status == PlayerStatus.playing) {
        await player.pause();
        return;
      }
      if (snapshot?.status == PlayerStatus.paused) {
        await player.resume();
        return;
      }
    }

    final queueSourceId = switch (mode) {
      _TrackListMode.downloads =>
        PlayerController.downloadedLibraryQueueSourceId,
      _TrackListMode.playlist =>
        playlistId == null
            ? null
            : PlayerController.playlistQueueSourceId(playlistId!),
    };
    await player.playLocal(
      track,
      queue: queueTracks,
      useNativeQueue: mode == _TrackListMode.downloads || queueSourceId == null,
      queueSourceId: queueSourceId,
    );
  }

  Future<void> _openOrPlay(WidgetRef ref) async {
    final snapshot = ref.read(playerControllerProvider).value;
    final alreadyLoaded =
        snapshot?.trackId == track.id &&
        (snapshot?.status == PlayerStatus.loading ||
            snapshot?.status == PlayerStatus.playing ||
            snapshot?.status == PlayerStatus.paused);
    if (alreadyLoaded) {
      onOpenPlayer();
      return;
    }

    final queueSourceId = switch (mode) {
      _TrackListMode.downloads =>
        PlayerController.downloadedLibraryQueueSourceId,
      _TrackListMode.playlist =>
        playlistId == null
            ? null
            : PlayerController.playlistQueueSourceId(playlistId!),
    };
    final playFuture = ref
        .read(playerControllerProvider.notifier)
        .playLocal(
          track,
          queue: queueTracks,
          useNativeQueue:
              mode == _TrackListMode.downloads || queueSourceId == null,
          queueSourceId: queueSourceId,
        );
    onOpenPlayer();
    await playFuture;
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    _TrackMenuAction action,
  ) async {
    switch (action) {
      case _TrackMenuAction.addToRoomQueue:
        await _queueLibraryTrackToListeningRoom(
          context,
          ref,
          remote: _remoteTrackInfoForLocal(track),
          local: track,
        );
      case _TrackMenuAction.download:
        final remote = _remoteTrackInfoForLocal(track);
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
      case _TrackMenuAction.renameTrack:
        await _renameTrack(context, ref);
      case _TrackMenuAction.addToPlaylist:
        await _addToPlaylist(context, ref);
      case _TrackMenuAction.toggleFavorite:
        final isNowFavorite = await ref
            .read(playlistsControllerProvider.notifier)
            .toggleFavorite(track.id);
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                isNowFavorite
                    ? ref.read(appStringsProvider).addedToFavorites
                    : ref.read(appStringsProvider).removedFromFavorites,
              ),
            ),
          );
      case _TrackMenuAction.deleteTrack:
        await _deleteTrack(context, ref);
      case _TrackMenuAction.removeFromPlaylist:
        final id = playlistId;
        if (id == null) {
          return;
        }
        await ref
            .read(playlistsControllerProvider.notifier)
            .removeTrackFromPlaylist(id, track.id);
    }
  }

  Future<void> _renameTrack(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    final rawName = await showAppDialog<String>(
      context: context,
      builder: (_) => _NameDialog(
        title: strings.renameSong,
        initialValue: track.title,
        hint: strings.name,
        cancelLabel: strings.cancel,
        confirmLabel: strings.rename,
      ),
    );
    final name = rawName?.trim();
    if (name == null || name.isEmpty || name == track.title) {
      return;
    }

    await ref
        .read(libraryRepositoryProvider)
        .saveLocalTrack(track.copyWith(title: name));
    ref
      ..invalidate(libraryTracksProvider)
      ..invalidate(historyProvider);

    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ref.read(appStringsProvider).songRenamed)),
    );
  }

  Future<void> _addToPlaylist(BuildContext context, WidgetRef ref) async {
    final playlistId = await _pickDestinationPlaylist(
      context,
      ref,
      excludePlaylistId: this.playlistId,
    );
    if (playlistId == null || !context.mounted) {
      return;
    }

    await ref
        .read(playlistsControllerProvider.notifier)
        .addTrackToPlaylist(playlistId, track.id);
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ref.read(appStringsProvider).songAddedToPlaylist)),
    );
  }

  Future<void> _deleteTrack(BuildContext context, WidgetRef ref) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) {
        return AppAlertDialog(
          title: Text(ref.read(appStringsProvider).deleteSong),
          content: Text(track.title),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(ref.read(appStringsProvider).cancel),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(ref.read(appStringsProvider).delete),
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }

    await _deleteLibraryTracks(ref, [track]);

    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ref.read(appStringsProvider).songDeleted)),
    );
  }
}

Future<int> _deleteLibraryTracks(
  WidgetRef ref,
  Iterable<LocalTrack> requestedTracks,
) async {
  final requestedIds = requestedTracks.map((track) => track.id).toSet();
  if (requestedIds.isEmpty) {
    return 0;
  }

  final repository = ref.read(libraryRepositoryProvider);
  final currentTracks = await repository.getLocalTracks();
  final targets = currentTracks
      .where((track) => requestedIds.contains(track.id))
      .toList(growable: false);
  if (targets.isEmpty) {
    return 0;
  }

  // The repository implementation performs this ID + file-path guarded delete
  // and playlist pruning in one database transaction. Reusing the same
  // primitive as reconciliation also protects against a stale UI selection.
  final deletedIds = await repository.purgeMissingLocalTracks(targets);
  if (deletedIds.isEmpty) {
    return 0;
  }

  final deletedTracks = targets
      .where((track) => deletedIds.contains(track.id))
      .toList(growable: false);
  await ref
      .read(playerControllerProvider.notifier)
      .removeDeletedLocalTracks(deletedIds);
  await ref.read(playlistsControllerProvider.notifier).reloadFromRepository();
  ref
    ..invalidate(libraryTracksProvider)
    ..invalidate(historyProvider);

  // Re-read after the transaction and queue replacement so a concurrently
  // restored/downloaded record sharing a legacy path keeps its file.
  final survivors = await repository.getLocalTracks();
  final survivorPaths = survivors
      .expand((track) => [track.filePath, track.thumbnailPath])
      .map(_normalizedLocalPath)
      .whereType<String>()
      .toSet();
  final filesToDelete = <String, String>{};
  for (final target in deletedTracks) {
    for (final path in [target.filePath, target.thumbnailPath]) {
      final normalized = _normalizedLocalPath(path);
      if (normalized != null && !survivorPaths.contains(normalized)) {
        filesToDelete.putIfAbsent(normalized, () => path!);
      }
    }
  }
  // Let the list release FileImage listeners before unlinking thumbnails. This
  // matters on Windows tests and keeps the same code safe if desktop selection
  // is enabled later; Android itself permits unlinking open files.
  await WidgetsBinding.instance.endOfFrame;
  for (final path in filesToDelete.values) {
    await _deleteFileBestEffort(path);
  }
  return deletedIds.length;
}

String? _normalizedLocalPath(String? path) {
  final trimmed = path?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return null;
  }
  try {
    final normalized = p.normalize(p.absolute(trimmed));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  } on FileSystemException {
    return Platform.isWindows ? trimmed.toLowerCase() : trimmed;
  }
}

Future<void> _deleteFileBestEffort(String path) async {
  final file = File(path);
  await FileImage(file).evict();
  await ResizeImage(FileImage(file), width: 256).evict();
  await ResizeImage(FileImage(file), width: 640).evict();
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      if (!await file.exists()) {
        return;
      }
      await file.delete();
      return;
    } on FileSystemException {
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }
  }
}

class _LocalArtwork extends StatelessWidget {
  const _LocalArtwork({required this.source, this.fallbackSource, super.key});

  final String? source;
  final String? fallbackSource;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(appArtworkRadius),
      child: SizedBox(
        width: 56,
        height: 56,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          child: ProportionalArtwork(
            source: source,
            fallbackSource: fallbackSource,
            cacheWidth: 256,
            fallback: Icon(
              Icons.audiotrack_rounded,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingRow extends StatelessWidget {
  const _LoadingRow();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 18),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

class _ErrorRow extends StatelessWidget {
  const _ErrorRow({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        error.toString(),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    );
  }
}

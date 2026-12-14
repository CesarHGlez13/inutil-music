part of 'library_panel.dart';

enum _LibraryFilterTab { all, playlists, downloads, live }

class _LibraryRootView extends StatefulWidget {
  const _LibraryRootView({
    required this.artworkRotationSeed,
    required this.bottomContentPadding,
    required this.tracks,
    required this.playlists,
    required this.catalogPlaylists,
    required this.subscribedArtists,
    required this.supportsTikTokLive,
    required this.strings,
    required this.onOpenDownloads,
    required this.onOpenLive,
    required this.onOpenPlaylist,
    required this.onCreatePlaylist,
    required this.onOpenArtist,
  });

  final double bottomContentPadding;
  final int artworkRotationSeed;
  final AsyncValue<List<LocalTrack>> tracks;
  final AsyncValue<List<Playlist>> playlists;
  final AsyncValue<List<CatalogPlaylist>> catalogPlaylists;
  final AsyncValue<List<RemoteSubscribedArtist>> subscribedArtists;
  final bool supportsTikTokLive;
  final AppStrings strings;
  final VoidCallback onOpenDownloads;
  final VoidCallback onOpenLive;
  final ValueChanged<String> onOpenPlaylist;
  final VoidCallback onCreatePlaylist;
  final ValueChanged<RemoteSubscribedArtist> onOpenArtist;

  @override
  State<_LibraryRootView> createState() => _LibraryRootViewState();
}

class _LibraryRootViewState extends State<_LibraryRootView> {
  _LibraryFilterTab _filter = _LibraryFilterTab.all;
  bool _gridView = false;

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    final spanish = strings.language != 'en';
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final accent = visual.primaryAccent;
    final localTracks = widget.tracks.value ?? const <LocalTrack>[];
    final catalogsById = <String, CatalogPlaylist>{
      for (final catalog
          in widget.catalogPlaylists.value ?? const <CatalogPlaylist>[])
        catalog.playlist.id: catalog,
    };
    final followedArtists =
        widget.subscribedArtists.value ?? const <RemoteSubscribedArtist>[];
    final playlistItems = widget.playlists.value ?? const <Playlist>[];

    final showQuickTiles =
        _filter == _LibraryFilterTab.all ||
        _filter == _LibraryFilterTab.downloads ||
        (_filter == _LibraryFilterTab.live && widget.supportsTikTokLive);
    final showDownloadsTile =
        _filter == _LibraryFilterTab.all ||
        _filter == _LibraryFilterTab.downloads;
    final showLiveTile =
        widget.supportsTikTokLive &&
        (_filter == _LibraryFilterTab.all || _filter == _LibraryFilterTab.live);
    final showPlaylists =
        _filter == _LibraryFilterTab.all ||
        _filter == _LibraryFilterTab.playlists;
    final showArtists =
        followedArtists.isNotEmpty && _filter == _LibraryFilterTab.all;

    final filterTabs = <(_LibraryFilterTab, String)>[
      (_LibraryFilterTab.all, spanish ? 'Todo' : 'All'),
      (_LibraryFilterTab.playlists, spanish ? 'Playlists' : 'Playlists'),
      (_LibraryFilterTab.downloads, spanish ? 'Descargadas' : 'Downloads'),
      if (widget.supportsTikTokLive) (_LibraryFilterTab.live, 'LIVE'),
    ];

    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('library-tab-header-surface'),
      header: Row(
        children: [
          Expanded(
            child: Text(
              key: const ValueKey('library-tab-title'),
              strings.library,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: appTabTitleStyle(context),
            ),
          ),
          _NeutralLibraryIconButton(
            key: const ValueKey('library-view-mode-toggle'),
            tooltip: _gridView
                ? (spanish ? 'Vista lista' : 'List view')
                : (spanish ? 'Vista cuadrícula' : 'Grid view'),
            icon: _gridView
                ? Icons.view_agenda_outlined
                : Icons.grid_view_rounded,
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _gridView = !_gridView);
            },
          ),
          const SizedBox(width: 8),
          _NeutralLibraryIconButton(
            key: const ValueKey('library-create-playlist-button'),
            tooltip: strings.newPlaylist,
            icon: Icons.add_rounded,
            onPressed: widget.onCreatePlaylist,
          ),
        ],
      ),
      scrollKey: const ValueKey('library-root-scroll'),
      scrollCacheExtent: const ScrollCacheExtent.pixels(800),
      slivers: [
        // Quick filter pills row (Todo / Playlists / Descargadas / LIVE)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 16),
            child: SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: appTabTitleHorizontalPadding,
                ),
                itemCount: filterTabs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final (tab, label) = filterTabs[index];
                  final selected = _filter == tab;
                  return Material(
                    key: ValueKey('library-filter-${tab.name}'),
                    color: selected
                        ? accent
                        : (isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : theme.colorScheme.surfaceContainerHighest),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _filter = tab);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 7,
                        ),
                        child: Center(
                          child: Text(
                            label,
                            style: TextStyle(
                              color: selected
                                  ? (accent.computeLuminance() > 0.42
                                        ? const Color(0xFF0A0A0A)
                                        : Colors.white)
                                  : theme.colorScheme.onSurface.withValues(
                                      alpha: 0.88,
                                    ),
                              fontSize: 12.5,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        // Bento quick-access cards (Descargadas + LIVE side-by-side)
        if (showQuickTiles)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showDownloadsTile)
                    Expanded(
                      child: widget.tracks.when(
                        data: (items) => _LibraryBentoCard(
                          key: const ValueKey('library-downloads-entry'),
                          icon: Icons.download_done_rounded,
                          accent: accent,
                          title: strings.downloadedSongs,
                          subtitle: strings.songCountWithDuration(
                            items.length,
                            sumKnownDurations(
                              items.map((track) => track.duration),
                            ),
                          ),
                          badge: spanish ? 'Sin conexión' : 'Offline',
                          compact: showLiveTile,
                          onTap: widget.onOpenDownloads,
                        ),
                        loading: () => const _LoadingRow(),
                        error: (error, _) => _ErrorRow(error: error),
                      ),
                    ),
                  if (showDownloadsTile && showLiveTile)
                    const SizedBox(width: 10),
                  if (showLiveTile)
                    Expanded(
                      child: _LibraryLiveEntry(
                        strings: strings,
                        compact: showDownloadsTile,
                        onOpenLive: widget.onOpenLive,
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (showPlaylists) ...[
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(child: _SectionTitle(strings.playlists)),
                        if (playlistItems.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${playlistItems.length}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Consumer(
                    builder: (context, ref, _) {
                      final showLabel = MediaQuery.sizeOf(context).width >= 390;
                      final colors = theme.colorScheme;
                      final button = OutlinedButton.icon(
                        key: const ValueKey('library-import-spotify-button'),
                        onPressed: () =>
                            showInutilSpotifyImportDialog(context, ref),
                        icon: Icon(
                          Icons.queue_music_rounded,
                          size: 16,
                          color: accent,
                        ),
                        label: showLabel
                            ? Text(
                                spanish ? 'Importar' : 'Import',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            : const SizedBox.shrink(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.onSurface,
                          backgroundColor: isDark
                              ? Colors.white.withValues(alpha: 0.07)
                              : colors.surfaceContainerHighest.withValues(
                                  alpha: 0.84,
                                ),
                          side: BorderSide(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : colors.outlineVariant.withValues(alpha: 0.5),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          minimumSize: const Size(0, 34),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      );
                      return showLabel
                          ? button
                          : Tooltip(message: 'Importar Spotify', child: button);
                    },
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
          widget.playlists.when(
            data: (items) => _PlaylistList(
              artworkRotationSeed: widget.artworkRotationSeed,
              playlists: items,
              libraryTracks: localTracks,
              catalogPlaylists: catalogsById,
              strings: strings,
              gridView: _gridView,
              onOpenPlaylist: widget.onOpenPlaylist,
            ),
            loading: () => const SliverToBoxAdapter(child: _LoadingRow()),
            error: (error, _) =>
                SliverToBoxAdapter(child: _ErrorRow(error: error)),
          ),
        ],
        if (showArtists) ...[
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
          SliverToBoxAdapter(
            child: LibrarySubscribedArtistsShelf(
              title: strings.choose('Artistas', 'Artists'),
              artists: followedArtists,
              onOpenArtist: widget.onOpenArtist,
            ),
          ),
        ],
        SliverToBoxAdapter(
          child: SizedBox(
            key: const ValueKey('library-scroll-bottom-reserve'),
            height: widget.bottomContentPadding + 36,
          ),
        ),
      ],
    );
  }
}

class _LibraryBentoCard extends StatelessWidget {
  const _LibraryBentoCard({
    super.key,
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.isLive = false,
    this.compact = false,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final String? badge;
  final bool isLive;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = appListCardSurface(context);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      decoration: ShapeDecoration(
        color: cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDark
                ? (isLive && badge == null
                      ? Colors.white.withValues(alpha: 0.09)
                      : accent.withValues(alpha: 0.22))
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.32),
            width: 0.9,
          ),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: EdgeInsets.all(compact ? 13 : 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: compact ? 36 : 40,
                      height: compact ? 36 : 40,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            accent.withValues(alpha: 0.92),
                            accent.withValues(alpha: 0.52),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        icon,
                        size: compact ? 18 : 20,
                        color: accent.computeLuminance() > 0.42
                            ? const Color(0xFF0A0A0A)
                            : Colors.white,
                      ),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isLive) ...[
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Flexible(
                                  child: Text(
                                    badge!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 9.8,
                                      fontWeight: FontWeight.w800,
                                      color: isDark ? Colors.white : accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.25,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurfaceVariant,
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

class _LibraryLiveEntry extends ConsumerWidget {
  const _LibraryLiveEntry({
    required this.strings,
    required this.onOpenLive,
    this.compact = false,
  });

  final AppStrings strings;
  final VoidCallback onOpenLive;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liveQueue = ref.watch(
      tiktokLiveControllerProvider.select(_selectLibraryLiveQueue),
    );
    return liveQueue.when(
      data: (items) {
        final readyCount = items.where((item) => item.isReady).length;
        final pendingCount = items.where((item) => item.isPending).length;
        final subtitle = compact
            ? (items.isEmpty
                  ? strings.choose('Sin pedidos activos', 'No active requests')
                  : strings.choose(
                      '$readyCount listos · $pendingCount en cola',
                      '$readyCount ready · $pendingCount queued',
                    ))
            : strings.liveQueueSummary(items.length, readyCount, pendingCount);
        return _LibraryBentoCard(
          key: const ValueKey('library-live-entry'),
          icon: Icons.sensors_rounded,
          accent: items.isEmpty
              ? const Color(0xFFD94A67)
              : const Color(0xFFFF4D6D),
          title: strings.liveQueue,
          subtitle: subtitle,
          badge: items.isNotEmpty ? '${items.length}' : null,
          isLive: true,
          compact: compact,
          onTap: onOpenLive,
        );
      },
      loading: () => const _LoadingRow(),
      error: (error, _) => _ErrorRow(error: error),
    );
  }
}

AsyncValue<List<LiveQueueItem>> _selectLibraryLiveQueue(
  AsyncValue<TikTokLiveState> state,
) => state.whenData((value) => value.liveQueue);

class _LibraryLiveRoute extends ConsumerWidget {
  const _LibraryLiveRoute({
    required this.bottomContentPadding,
    required this.supported,
    required this.strings,
    required this.onBack,
    required this.onOpenPlayer,
  });

  final double bottomContentPadding;
  final bool supported;
  final AppStrings strings;
  final VoidCallback onBack;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!supported) {
      return _PanelError(
        title: strings.library,
        error: strings.playlistMissing,
        onBack: onBack,
      );
    }
    final liveQueue = ref.watch(
      tiktokLiveControllerProvider.select(_selectLibraryLiveQueue),
    );
    return liveQueue.when(
      data: (items) => _LiveQueueView(
        bottomContentPadding: bottomContentPadding,
        items: items,
        strings: strings,
        onBack: onBack,
        onOpenPlayer: onOpenPlayer,
      ),
      loading: () => const _PanelLoading(key: ValueKey('live-load')),
      error: (error, _) => _PanelError(
        error: error,
        onBack: onBack,
        title: strings.liveQueueTitle,
      ),
    );
  }
}

class _LiveQueueView extends ConsumerWidget {
  const _LiveQueueView({
    required this.bottomContentPadding,
    required this.items,
    required this.strings,
    required this.onBack,
    required this.onOpenPlayer,
  });

  final double bottomContentPadding;
  final List<LiveQueueItem> items;
  final AppStrings strings;
  final VoidCallback onBack;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('library-detail-header-surface'),
      scrollKey: const ValueKey('library-live-queue-scroll'),
      header: _DetailHeader(
        key: const ValueKey('library-detail-header'),
        title: strings.liveQueueTitle,
        subtitle: strings.liveQueueSummary(
          items.length,
          items.where((item) => item.isReady).length,
          items.where((item) => item.isPending).length,
        ),
        onBack: onBack,
        trailing: items.isEmpty
            ? null
            : IconButton.filledTonal(
                tooltip: strings.clearLiveQueue,
                icon: const Icon(Icons.playlist_remove_rounded),
                onPressed: () async {
                  await ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .clearLiveQueue();
                },
              ),
      ),
      slivers: items.isEmpty
          ? <Widget>[
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    strings.liveQueueEmpty,
                    style: TextStyle(
                      color: AppColors.contentSubtitleFor(context),
                    ),
                  ),
                ),
              ),
            ]
          : <Widget>[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  0,
                  14,
                  0,
                  bottomContentPadding + 12,
                ),
                sliver: SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(
                        6,
                        0,
                        6,
                        appTrackRowGap,
                      ),
                      child: _LiveQueueTile(
                        item: items[index],
                        onOpenPlayer: onOpenPlayer,
                      ),
                    );
                  },
                ),
              ),
            ],
    );
  }
}

class _LiveQueueTile extends ConsumerWidget {
  const _LiveQueueTile({required this.item, required this.onOpenPlayer});

  final LiveQueueItem item;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final activeTrack = ref.watch(
      playerControllerProvider.select(
        (player) => (
          trackId: player.value?.trackId,
          sourceUrl: player.value?.sourceUrl,
        ),
      ),
    );
    final isCurrent = _matchesActiveTrack(
      trackId: activeTrack.trackId,
      sourceUrl: activeTrack.sourceUrl,
    );
    final statusColor = _statusColor(context, isCurrent: isCurrent);
    final playButtonSize = AppPlatform.isMobile ? 48.0 : 52.0;
    final playIconSize = AppPlatform.isMobile ? 30.0 : 26.0;
    final subtitleStyle = appListCardSubtitleStyle(context);

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: isCurrent
          ? BorderSide(color: Theme.of(context).colorScheme.primary)
          : BorderSide(
              color: AppColors.cardBorderFor(context, solidInLiquidGlass: true),
            ),
    );
    return AppCardGradientBorder(
      radius: 8,
      solidInLiquidGlass: true,
      emphasized: isCurrent,
      child: Material(
        key: ValueKey('library-live-track-${item.id}'),
        color: AppColors.cardSurfaceFor(context),
        clipBehavior: Clip.antiAlias,
        shape: shape,
        child: ListTile(
          dense: false,
          minTileHeight: 86,
          contentPadding: const EdgeInsets.only(left: 12, right: 4),
          horizontalTitleGap: 10,
          shape: shape,
          tileColor: Colors.transparent,
          leading: _LocalArtwork(source: _thumbnailSource),
          title: MarqueeText(
            item.displayTitle,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: AppColors.contentTitleFor(context),
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      '${strings.requestedBy}: ${item.requestedBy}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subtitleStyle,
                    ),
                  ),
                  if (item.requestedByModerator) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.shield_rounded,
                      size: 15,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      strings.moderator,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ],
              ),
              Text(
                _statusText(strings, isCurrent: isCurrent),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtitleStyle.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item.isReady)
                IconButton.filledTonal(
                  tooltip: strings.play,
                  icon: const Icon(Icons.play_arrow_rounded),
                  iconSize: playIconSize,
                  padding: EdgeInsets.zero,
                  style: AppPlatform.isMobile
                      ? IconButton.styleFrom(
                          fixedSize: Size.square(playButtonSize),
                          minimumSize: Size.square(playButtonSize),
                          maximumSize: Size.square(playButtonSize),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        )
                      : null,
                  constraints: BoxConstraints.tight(
                    Size.square(playButtonSize),
                  ),
                  onPressed: () async {
                    onOpenPlayer();
                    await ref
                        .read(tiktokLiveControllerProvider.notifier)
                        .playLiveQueueItem(item.id);
                  },
                )
              else
                _LiveQueueStatusIcon(item: item, color: statusColor),
              IconButton(
                key: ValueKey('library-live-remove-${item.id}'),
                tooltip: strings.removeFromQueue,
                color: AppColors.contentSubtitleFor(context),
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () async {
                  await ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .removeLiveQueueItem(item.id);
                },
              ),
            ],
          ),
          onTap: item.isReady
              ? () async {
                  onOpenPlayer();
                  await ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .playLiveQueueItem(item.id);
                }
              : null,
        ),
      ),
    );
  }

  String? get _thumbnailSource {
    final localTrack = item.localTrack;
    if (localTrack != null) {
      return localTrack.thumbnailPath ?? localTrack.thumbnailUrl;
    }
    return item.remoteTrack?.thumbnailUrl;
  }

  Color _statusColor(BuildContext context, {required bool isCurrent}) {
    if (isCurrent) {
      return Theme.of(context).colorScheme.primary;
    }
    return switch (item.status) {
      LiveQueueItemStatus.ready => Theme.of(context).colorScheme.primary,
      LiveQueueItemStatus.failed => Theme.of(context).colorScheme.error,
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
  }

  String _statusText(AppStrings strings, {required bool isCurrent}) {
    if (isCurrent) {
      return strings.nowPlaying;
    }
    return switch (item.status) {
      LiveQueueItemStatus.resolving => item.message ?? strings.search,
      LiveQueueItemStatus.downloading => item.message ?? strings.downloading,
      LiveQueueItemStatus.ready =>
        item.localTrack == null
            ? strings.readyForRemotePlayback
            : item.reusedExisting
            ? strings.reusedDownload
            : strings.completed,
      LiveQueueItemStatus.failed => item.message ?? strings.error,
    };
  }

  bool _matchesActiveTrack({String? trackId, String? sourceUrl}) {
    final localTrack = item.localTrack;
    if (localTrack != null && localTrack.id == trackId) {
      return true;
    }
    final remoteTrack = item.remoteTrack;
    if (remoteTrack == null) {
      return false;
    }
    final remoteId = remoteTrack.id.trim();
    if (remoteId.isNotEmpty && remoteId == trackId) {
      return true;
    }
    final activeSource = sourceUrl?.trim();
    return activeSource != null &&
        activeSource.isNotEmpty &&
        (activeSource == remoteTrack.url ||
            activeSource == remoteTrack.streamUrl);
  }
}

class _LiveQueueStatusIcon extends StatelessWidget {
  const _LiveQueueStatusIcon({required this.item, required this.color});

  final LiveQueueItem item;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = switch (item.status) {
      LiveQueueItemStatus.resolving => Icons.manage_search_rounded,
      LiveQueueItemStatus.downloading => Icons.downloading_rounded,
      LiveQueueItemStatus.ready => Icons.check_circle_rounded,
      LiveQueueItemStatus.failed => Icons.error_rounded,
    };
    final spinning = item.status == LiveQueueItemStatus.downloading;
    return SizedBox(
      width: 52,
      height: 52,
      child: Center(
        child: spinning
            ? SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            : Icon(icon, color: color, size: 28),
      ),
    );
  }
}


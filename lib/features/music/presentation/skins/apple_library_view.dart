import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../../../../services/youtube_music/account/youtube_music_account_models.dart';
import '../../domain/entities/catalog_playlist.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/playlist.dart';
import '../providers/music_providers.dart';
import '../widgets/mini_player.dart';
import '../widgets/playlist_artwork.dart';
import '../widgets/playlist_artwork_mosaic.dart';
import 'apple_sf_icons.dart';
import 'skin_data_bridge.dart';

/// Official Apple Music iOS 26 Library root screen:
/// - Large "Biblioteca" title + Liquid Glass `(add | more)` pill + profile ring
/// - 3-column pinned playlists quick grid
/// - Clean Apple Music category list (`Playlists`, `Artistas`, `Álbumes`,
///   `Canciones`, `Descargado`) with crimson `#FA243C` glyphs & right chevrons
/// - "Agregado recientemente" 2-column square artwork grid (no card chrome).
class AppleLibraryRootView extends ConsumerWidget {
  const AppleLibraryRootView({
    required this.bottomContentPadding,
    required this.tracks,
    required this.playlists,
    required this.catalogPlaylists,
    required this.subscribedArtists,
    required this.supportsTikTokLive,
    required this.onOpenDownloads,
    required this.onOpenLive,
    required this.onOpenPlaylist,
    required this.onCreatePlaylist,
    required this.onOpenArtist,
    required this.onOpenPlayer,
    this.onOpenSettings,
    super.key,
  });

  final double bottomContentPadding;
  final AsyncValue<List<LocalTrack>> tracks;
  final AsyncValue<List<Playlist>> playlists;
  final AsyncValue<List<CatalogPlaylist>> catalogPlaylists;
  final AsyncValue<List<RemoteSubscribedArtist>> subscribedArtists;
  final bool supportsTikTokLive;
  final VoidCallback onOpenDownloads;
  final VoidCallback onOpenLive;
  final ValueChanged<String> onOpenPlaylist;
  final VoidCallback onCreatePlaylist;
  final ValueChanged<RemoteSubscribedArtist> onOpenArtist;
  final VoidCallback onOpenPlayer;
  final VoidCallback? onOpenSettings;

  List<PlaylistArtworkSource> _sourcesForPlaylist(
    WidgetRef ref,
    Playlist playlist,
    Map<String, LocalTrack> tracksById,
    Map<String, CatalogPlaylist> catalogsById,
  ) {
    return playlistArtworkSourcesFor(ref, playlist, () {
      final result = <PlaylistArtworkSource>[];
      final seen = <String>{};
      final catalog = catalogsById[playlist.id];
      if (catalog != null) {
        for (final entry in catalog.entries) {
          final thumb = entry.track.thumbnailUrl?.trim();
          if (thumb != null && thumb.isNotEmpty && seen.add(thumb)) {
            result.add(PlaylistArtworkSource(source: thumb));
            if (result.length == 4) return result;
          }
        }
      }
      for (final trackId in playlist.trackIds) {
        final track = tracksById[trackId];
        final source = track?.thumbnailPath?.trim().isNotEmpty == true
            ? track!.thumbnailPath!.trim()
            : track?.thumbnailUrl?.trim();
        if (source != null && source.isNotEmpty && seen.add(source)) {
          result.add(
            PlaylistArtworkSource(
              source: source,
              fallbackSource: track?.thumbnailUrl,
            ),
          );
          if (result.length == 4) return result;
        }
      }
      return result;
    });
  }

  void _showArtistsSheet(
    BuildContext context,
    List<RemoteSubscribedArtist> artists,
  ) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _AppleLibrarySubPage<RemoteSubscribedArtist>(
          title: skinStringsOf(context).choose('Artistas', 'Artists'),
          searchHint: skinStringsOf(context).choose('Buscar en artistas', 'Search artists'),
          emptyMessage: skinStringsOf(context).choose('Aún no sigues artistas', 'You don\'t follow any artists yet'),
          items: artists,
          filterMatcher: (artist, query) =>
              artist.name.toLowerCase().contains(query),
          rowBuilder: (ctx, artist, _) => _AppleSubPageRow(
            leading: SkinArtwork(
              source: artist.thumbnailUrl,
              width: 48,
              height: 48,
              isCircle: true,
              cacheWidth: 160,
            ),
            title: artist.name,
            onTap: () {
              Navigator.of(ctx).pop();
              onOpenArtist(artist);
            },
          ),
        ),
      ),
    );
  }

  void _showPlaylistsSheet(
    BuildContext context,
    WidgetRef ref,
    List<Playlist> allPlaylists,
    Map<String, LocalTrack> tracksById,
    Map<String, CatalogPlaylist> catalogsById,
  ) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _AppleLibrarySubPage<Playlist>(
          title: 'Playlists',
          searchHint: skinStringsOf(context).choose('Buscar en playlists', 'Search playlists'),
          emptyMessage: 'Todavía no tienes playlists',
          items: allPlaylists,
          trailingActionIcon: Icons.add_rounded,
          onTrailingAction: () {
            Navigator.of(context).pop();
            onCreatePlaylist();
          },
          filterMatcher: (pl, query) => pl.name.toLowerCase().contains(query),
          rowBuilder: (ctx, pl, index) {
            final sources = _sourcesForPlaylist(
              ref,
              pl,
              tracksById,
              catalogsById,
            );
            final count =
                catalogsById[pl.id]?.entries.length ?? pl.trackIds.length;
            final isStarred =
                index == 0 || pl.name.toLowerCase().contains('favorit');
            return _AppleSubPageRow(
              starred: isStarred,
              leading: PlaylistArtworkMosaic(
                sources: sources,
                size: 56,
                borderRadius: 9,
              ),
              title: pl.name,
              subtitle: '$count canciones',
              onTap: () {
                Navigator.of(ctx).pop();
                onOpenPlaylist(pl.id);
              },
            );
          },
        ),
      ),
    );
  }

  void _showAlbumsSheet(
    BuildContext context,
    WidgetRef ref,
    List<LocalTrack> localTracks,
  ) {
    final grouped = <String, List<LocalTrack>>{};
    for (final track in localTracks) {
      final rawAlbum = track.album?.trim() ?? '';
      final key = rawAlbum.isEmpty ? 'Sencillos' : rawAlbum;
      grouped.putIfAbsent(key, () => <LocalTrack>[]).add(track);
    }
    final albums = grouped.entries.toList(growable: false);

    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            _AppleLibrarySubPage<MapEntry<String, List<LocalTrack>>>(
              title: skinStringsOf(context).choose('Álbumes', 'Albums'),
              searchHint: skinStringsOf(context).choose('Buscar en álbumes', 'Search albums'),
              emptyMessage: skinStringsOf(context).choose('Aún no tienes álbumes guardados', 'You don\'t have saved albums yet'),
              items: albums,
              filterMatcher: (entry, query) =>
                  entry.key.toLowerCase().contains(query) ||
                  entry.value.first.artist.toLowerCase().contains(query),
              rowBuilder: (ctx, entry, _) {
                final first = entry.value.first;
                final cover = first.thumbnailPath?.trim().isNotEmpty == true
                    ? first.thumbnailPath
                    : first.thumbnailUrl;
                return _AppleSubPageRow(
                  leading: SkinArtwork(
                    source: cover,
                    fallbackSource: first.thumbnailUrl,
                    width: 56,
                    height: 56,
                    borderRadius: 9,
                    cacheWidth: 160,
                  ),
                  title: entry.key,
                  subtitle: '${first.artist} · ${entry.value.length} canciones',
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          .playLocal(first, queue: entry.value),
                    );
                    onOpenPlayer();
                  },
                );
              },
            ),
      ),
    );
  }

  void _showMoreSheet(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.isDark
          ? const Color(0xFF1C1C1E)
          : const Color(0xFFFFFFFF),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: palette.onSurface.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(
                Icons.playlist_add_rounded,
                color: Color(0xFFFA243C),
              ),
              title: Text(
                'Nueva playlist',
                style: TextStyle(color: palette.onSurface, fontSize: 16),
              ),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                onCreatePlaylist();
              },
            ),
            if (supportsTikTokLive)
              ListTile(
                leading: const Icon(
                  Icons.podcasts_rounded,
                  color: Color(0xFFFA243C),
                ),
                title: Text(
                  'Pedidos LIVE',
                  style: TextStyle(color: palette.onSurface, fontSize: 16),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  onOpenLive();
                },
              ),
            if (onOpenSettings != null)
              ListTile(
                leading: Icon(
                  Icons.settings_outlined,
                  color: Color(0xFFFA243C),
                ),
                title: Text(
                  skinStringsOf(context).choose('Ajustes', 'Settings'),
                  style: TextStyle(color: palette.onSurface, fontSize: 16),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  onOpenSettings!();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localTracks = tracks.asData?.value ?? const <LocalTrack>[];
    final allPlaylists = playlists.asData?.value ?? const <Playlist>[];
    final allCatalogs =
        catalogPlaylists.asData?.value ?? const <CatalogPlaylist>[];
    final artists =
        subscribedArtists.asData?.value ?? const <RemoteSubscribedArtist>[];
    final tracksById = <String, LocalTrack>{
      for (final t in localTracks) t.id: t,
    };
    final catalogsById = <String, CatalogPlaylist>{
      for (final c in allCatalogs) c.playlist.id: c,
    };
    final pinnedPlaylists = allPlaylists.take(6).toList(growable: false);
    final recentTracks = localTracks.take(10).toList(growable: false);
    final userInitial = watchSkinUserInitial(ref);
    final palette = AppleMusicPalette.of(context);

    return ColoredBox(
      color: palette.canvas,
      child: CustomScrollView(
        key: const ValueKey('apple-library-root'),
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          // Top header: Large "Biblioteca" + Liquid Glass action pill + avatar.
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        skinStringsOf(context).choose('Biblioteca', 'Library'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.onSurface,
                          fontSize: 34,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.6,
                        ),
                      ),
                    ),
                    // iOS 26 floating Liquid Glass pill `(playlist_add | •••)`
                    AppleLiquidGlassSurface(
                      height: 36,
                      borderRadius: 18,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onCreatePlaylist();
                            },
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.playlist_add_rounded,
                                color: palette.onSurface,
                                size: 21,
                              ),
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _showMoreSheet(context);
                            },
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.more_horiz_rounded,
                                color: palette.onSurface,
                                size: 21,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onOpenSettings != null) ...[
                      const SizedBox(width: 10),
                      AppleProfileAvatarButton(
                        initial: userInitial,
                        onTap: onOpenSettings!,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          // 3-column pinned playlists shelf (matching official iOS 26 capture).
          if (pinnedPlaylists.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.78,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final pl = pinnedPlaylists[index];
                  final sources = _sourcesForPlaylist(
                    ref,
                    pl,
                    tracksById,
                    catalogsById,
                  );
                  return GestureDetector(
                    onTap: () => onOpenPlaylist(pl.id),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final side = constraints.biggest.shortestSide;
                              return Center(
                                child: PlaylistArtworkMosaic(
                                  sources: sources,
                                  size: side,
                                  borderRadius: 10,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          pl.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.onSurface,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ],
                    ),
                  );
                }, childCount: pinnedPlaylists.length),
              ),
            ),
          // Official Apple Music Library category rows.
          SliverToBoxAdapter(
            child: Column(
              children: [
                _AppleLibraryRow(
                  leading: ApplePlaylistsIcon(
                    color: palette.libraryRowIcon,
                    size: 24,
                  ),
                  label: 'Playlists',
                  onTap: () => _showPlaylistsSheet(
                    context,
                    ref,
                    allPlaylists,
                    tracksById,
                    catalogsById,
                  ),
                ),
                _AppleLibraryRow(
                  leading: AppleMicIcon(
                    color: palette.libraryRowIcon,
                    size: 24,
                  ),
                  label: skinStringsOf(context).choose('Artistas', 'Artists'),
                  onTap: () => _showArtistsSheet(context, artists),
                ),
                _AppleLibraryRow(
                  leading: AppleAlbumsIcon(
                    color: palette.libraryRowIcon,
                    size: 24,
                  ),
                  label: skinStringsOf(context).choose('Álbumes', 'Albums'),
                  onTap: () => _showAlbumsSheet(context, ref, localTracks),
                ),
                _AppleLibraryRow(
                  icon: Icons.music_note_rounded,
                  label: skinStringsOf(context).choose('Canciones', 'Songs'),
                  onTap: onOpenDownloads,
                ),
                _AppleLibraryRow(
                  leading: AppleDownloadedIcon(
                    color: palette.libraryRowIcon,
                    size: 24,
                  ),
                  label: 'Descargado',
                  showDivider: false,
                  onTap: onOpenDownloads,
                ),
              ],
            ),
          ),
          // "Agregado recientemente" 2-column square artwork grid.
          if (allPlaylists.isNotEmpty || recentTracks.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 26, 20, 12),
                child: Text(
                  skinStringsOf(context).choose('Agregado recientemente', 'Recently Added'),
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.76,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  if (index < allPlaylists.length) {
                    final pl = allPlaylists[index];
                    final sources = _sourcesForPlaylist(
                      ref,
                      pl,
                      tracksById,
                      catalogsById,
                    );
                    final count =
                        catalogsById[pl.id]?.entries.length ??
                        pl.trackIds.length;
                    return GestureDetector(
                      onTap: () => onOpenPlaylist(pl.id),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: LayoutBuilder(
                              builder: (context, constraints) =>
                                  PlaylistArtworkMosaic(
                                    sources: sources,
                                    size: constraints.maxWidth,
                                    borderRadius: 10,
                                  ),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            pl.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.onSurface,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              letterSpacing: -0.15,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '$count canciones',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.secondaryText,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final track = recentTracks[index - allPlaylists.length];
                  return GestureDetector(
                    onTap: () {
                      unawaited(
                        ref
                            .read(playerControllerProvider.notifier)
                            .playLocal(track, queue: localTracks),
                      );
                      onOpenPlayer();
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: 1,
                          child: SkinArtwork(
                            source:
                                track.thumbnailPath?.trim().isNotEmpty == true
                                ? track.thumbnailPath
                                : track.thumbnailUrl,
                            fallbackSource: track.thumbnailUrl,
                            borderRadius: 10,
                            cacheWidth: 420,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.onSurface,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                            letterSpacing: -0.15,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.secondaryText,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  );
                }, childCount: allPlaylists.length + recentTracks.length),
              ),
            ),
          ],
          SliverToBoxAdapter(
            child: SizedBox(height: bottomContentPadding + 28),
          ),
        ],
      ),
    );
  }
}

class _AppleLibraryRow extends StatelessWidget {
  const _AppleLibraryRow({
    required this.label,
    required this.onTap,
    this.icon,
    this.leading,
    this.showDivider = true,
  });

  final IconData? icon;
  final Widget? leading;
  final String label;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
            child: Row(
              children: [
                leading ?? Icon(icon, color: palette.libraryRowIcon, size: 24),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: 18.5,
                      fontWeight: FontWeight.w400,
                      letterSpacing: -0.25,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.chevron,
                  size: 22,
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            indent: 58,
            endIndent: 0,
            color: palette.divider,
          ),
      ],
    );
  }
}

/// Native Apple Music iOS 26 full-screen Library subpage (`Playlists`,
/// `Artistas`, `Álbumes`) matching the official iOS 26 Playlists layout:
/// - Floating Liquid Glass `[<]` back button & optional `[+]` / `[•••]` button
/// - Large bold header title
/// - Rounded inline search bar (`Buscar en ...`) with instant live filtering
/// - Persistent Apple Music Liquid Glass MiniPlayer & 5-tab dock with 1-swipe
///   scroll collapse.
class _AppleLibrarySubPage<T> extends ConsumerStatefulWidget {
  const _AppleLibrarySubPage({
    required this.title,
    required this.searchHint,
    required this.emptyMessage,
    required this.items,
    required this.filterMatcher,
    required this.rowBuilder,
    this.trailingActionIcon,
    this.onTrailingAction,
  });

  final String title;
  final String searchHint;
  final String emptyMessage;
  final List<T> items;
  final bool Function(T item, String normalizedQuery) filterMatcher;
  final Widget Function(BuildContext context, T item, int index) rowBuilder;
  final IconData? trailingActionIcon;
  final VoidCallback? onTrailingAction;

  @override
  ConsumerState<_AppleLibrarySubPage<T>> createState() =>
      _AppleLibrarySubPageState<T>();
}

class _AppleLibrarySubPageState<T>
    extends ConsumerState<_AppleLibrarySubPage<T>> {
  final TextEditingController _searchController = TextEditingController();
  final AppleDockScrollTracker _dockScroll = AppleDockScrollTracker();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    _dockScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasActivePlayback = ref.watch(
      playerControllerProvider.select(
        (player) => hasMiniPlayerPlayback(player.value),
      ),
    );
    final bottomReserve = skinnedDetailBottomPadding(
      skin: AppInterfaceTheme.appleMusic,
      hasActivePlayback: hasActivePlayback,
      systemBottomInset: MediaQuery.viewPaddingOf(context).bottom,
    );
    final trimmed = _query.trim().toLowerCase();
    final filtered = trimmed.isEmpty
        ? widget.items
        : widget.items
              .where((item) => widget.filterMatcher(item, trimmed))
              .toList(growable: false);

    final palette = AppleMusicPalette.of(context);
    return NotificationListener<ScrollNotification>(
      onNotification: _dockScroll.handleNotification,
      child: Scaffold(
        backgroundColor: palette.canvas,
        extendBody: true,
        body: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          Navigator.of(context).maybePop();
                        },
                        child: AppleLiquidGlassSurface(
                          width: 40,
                          height: 40,
                          isCircle: true,
                          child: Icon(
                            Icons.chevron_left_rounded,
                            color: palette.onSurface,
                            size: 26,
                          ),
                        ),
                      ),
                      if (widget.trailingActionIcon != null &&
                          widget.onTrailingAction != null)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            widget.onTrailingAction!();
                          },
                          child: AppleLiquidGlassSurface(
                            width: 40,
                            height: 40,
                            isCircle: true,
                            child: Icon(
                              widget.trailingActionIcon,
                              color: palette.onSurface,
                              size: 22,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      height: 40,
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search_rounded,
                            color: palette.secondaryText,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _searchController,
                              onChanged: (v) => setState(() => _query = v),
                              style: TextStyle(
                                color: palette.onSurface,
                                fontSize: 15.5,
                              ),
                              cursorColor: const Color(0xFFFA243C),
                              decoration: InputDecoration(
                                hintText: widget.searchHint,
                                hintStyle: TextStyle(
                                  color: palette.secondaryText,
                                  fontSize: 15.5,
                                ),
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                isCollapsed: true,
                              ),
                            ),
                          ),
                          if (_query.isNotEmpty)
                            GestureDetector(
                              onTap: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                              child: Icon(
                                Icons.cancel_rounded,
                                color: palette.secondaryText,
                                size: 18,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomReserve),
                    child: Text(
                      trimmed.isEmpty
                          ? widget.emptyMessage
                          : 'Sin resultados para «$_query»',
                      style: TextStyle(
                        color: palette.secondaryText,
                        fontSize: 15.5,
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverList.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  indent: 88,
                  color: palette.divider,
                ),
                itemBuilder: (ctx, i) => widget.rowBuilder(ctx, filtered[i], i),
              ),
            SliverToBoxAdapter(child: SizedBox(height: bottomReserve + 24)),
          ],
        ),
        bottomNavigationBar: skinnedDetailBottomChrome(
          ref: ref,
          context: context,
          skin: AppInterfaceTheme.appleMusic,
          hasActivePlayback: hasActivePlayback,
          collapsedListenable: _dockScroll.collapsed,
          onExpandDock: _dockScroll.expand,
        ),
      ),
    );
  }
}

class _AppleSubPageRow extends StatelessWidget {
  const _AppleSubPageRow({
    required this.leading,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.starred = false,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool starred;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 18, 9),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              child: starred
                  ? const Icon(
                      Icons.star_rounded,
                      color: Color(0xFFFA243C),
                      size: 11,
                    )
                  : null,
            ),
            const SizedBox(width: 4),
            leading,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.2,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.secondaryText,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: palette.chevron,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

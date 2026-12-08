import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../../../../services/youtube_music/account/youtube_music_account_models.dart';
import '../../domain/entities/catalog_playlist.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/playlist.dart';
import '../providers/music_providers.dart';
import '../widgets/playlist_artwork.dart';
import '../widgets/playlist_artwork_mosaic.dart';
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
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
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
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Artistas',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (artists.isEmpty)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  'Aún no sigues artistas',
                  style: TextStyle(color: Color(0xFF8E8E93), fontSize: 15),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: artists.length,
                  separatorBuilder: (_, _) => const Divider(
                    height: 1,
                    indent: 72,
                    color: Color(0x1FFFFFFF),
                  ),
                  itemBuilder: (ctx, i) {
                    final artist = artists[i];
                    return ListTile(
                      leading: SkinArtwork(
                        source: artist.thumbnailUrl,
                        width: 44,
                        height: 44,
                        isCircle: true,
                        cacheWidth: 160,
                      ),
                      title: Text(
                        artist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        color: Color(0xFF636366),
                      ),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        onOpenArtist(artist);
                      },
                    );
                  },
                ),
              ),
          ],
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
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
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
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Playlists',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(sheetCtx).pop();
                      onCreatePlaylist();
                    },
                    icon: const Icon(
                      Icons.add_rounded,
                      color: Color(0xFFFA243C),
                      size: 20,
                    ),
                    label: const Text(
                      'Nueva',
                      style: TextStyle(
                        color: Color(0xFFFA243C),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (allPlaylists.isEmpty)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  'Todavía no tienes playlists',
                  style: TextStyle(color: Color(0xFF8E8E93), fontSize: 15),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: allPlaylists.length,
                  separatorBuilder: (_, _) => const Divider(
                    height: 1,
                    indent: 76,
                    color: Color(0x1FFFFFFF),
                  ),
                  itemBuilder: (ctx, i) {
                    final pl = allPlaylists[i];
                    final sources = _sourcesForPlaylist(
                      ref,
                      pl,
                      tracksById,
                      catalogsById,
                    );
                    final count =
                        catalogsById[pl.id]?.entries.length ??
                        pl.trackIds.length;
                    return ListTile(
                      leading: PlaylistArtworkMosaic(
                        sources: sources,
                        size: 48,
                        borderRadius: 8,
                      ),
                      title: Text(
                        pl.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        '$count canciones',
                        style: const TextStyle(
                          color: Color(0xFF8E8E93),
                          fontSize: 13,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        color: Color(0xFF636366),
                      ),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        onOpenPlaylist(pl.id);
                      },
                    );
                  },
                ),
              ),
          ],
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

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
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
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Álbumes',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (albums.isEmpty)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  'Aún no tienes álbumes guardados',
                  style: TextStyle(color: Color(0xFF8E8E93), fontSize: 15),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: albums.length,
                  separatorBuilder: (_, _) => const Divider(
                    height: 1,
                    indent: 76,
                    color: Color(0x1FFFFFFF),
                  ),
                  itemBuilder: (ctx, i) {
                    final entry = albums[i];
                    final first = entry.value.first;
                    final cover = first.thumbnailPath?.trim().isNotEmpty == true
                        ? first.thumbnailPath
                        : first.thumbnailUrl;
                    return ListTile(
                      leading: SkinArtwork(
                        source: cover,
                        fallbackSource: first.thumbnailUrl,
                        width: 48,
                        height: 48,
                        borderRadius: 8,
                        cacheWidth: 160,
                      ),
                      title: Text(
                        entry.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        '${first.artist} · ${entry.value.length} canciones',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF8E8E93),
                          fontSize: 13,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        color: Color(0xFF636366),
                      ),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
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
          ],
        ),
      ),
    );
  }

  void _showMoreSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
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
                color: Colors.white24,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(
                Icons.playlist_add_rounded,
                color: Color(0xFFFA243C),
              ),
              title: const Text(
                'Nueva playlist',
                style: TextStyle(color: Colors.white, fontSize: 16),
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
                title: const Text(
                  'Pedidos LIVE',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  onOpenLive();
                },
              ),
            if (onOpenSettings != null)
              ListTile(
                leading: const Icon(
                  Icons.settings_outlined,
                  color: Color(0xFFFA243C),
                ),
                title: const Text(
                  'Ajustes',
                  style: TextStyle(color: Colors.white, fontSize: 16),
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

    return ColoredBox(
      color: AppInterfaceTheme.appleMusic.canvasColor,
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
                    const Expanded(
                      child: Text(
                        'Biblioteca',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                        ),
                      ),
                    ),
                    // iOS 26 floating Liquid Glass pill `(playlist_add | •••)`
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  onCreatePlaylist();
                                },
                                child: const SizedBox(
                                  width: 34,
                                  height: 34,
                                  child: Icon(
                                    Icons.playlist_add_rounded,
                                    color: Colors.white,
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
                                child: const SizedBox(
                                  width: 34,
                                  height: 34,
                                  child: Icon(
                                    Icons.more_horiz_rounded,
                                    color: Colors.white,
                                    size: 21,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (onOpenSettings != null) ...[
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: onOpenSettings,
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: SweepGradient(
                              colors: [
                                ...AppInterfaceTheme.appleMusic.heroGradient,
                                AppInterfaceTheme.appleMusic.heroGradient.first,
                              ],
                            ),
                          ),
                          padding: const EdgeInsets.all(2),
                          child: const CircleAvatar(
                            backgroundColor: Color(0xFF1C1C1E),
                            child: Icon(
                              Icons.person_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                        ),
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
                          style: const TextStyle(
                            color: Colors.white,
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
                  icon: Icons.queue_music_rounded,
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
                  icon: Icons.mic_external_on_rounded,
                  label: 'Artistas',
                  onTap: () => _showArtistsSheet(context, artists),
                ),
                _AppleLibraryRow(
                  icon: Icons.album_outlined,
                  label: 'Álbumes',
                  onTap: () => _showAlbumsSheet(context, ref, localTracks),
                ),
                _AppleLibraryRow(
                  icon: Icons.music_note_rounded,
                  label: 'Canciones',
                  onTap: onOpenDownloads,
                ),
                _AppleLibraryRow(
                  icon: Icons.arrow_circle_down_rounded,
                  label: 'Descargado',
                  showDivider: false,
                  onTap: onOpenDownloads,
                ),
              ],
            ),
          ),
          // "Agregado recientemente" 2-column square artwork grid.
          if (allPlaylists.isNotEmpty || recentTracks.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 26, 20, 12),
                child: Text(
                  'Agregado recientemente',
                  style: TextStyle(
                    color: Colors.white,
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
                            style: const TextStyle(
                              color: Colors.white,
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
                            style: const TextStyle(
                              color: Color(0xFF8E8E93),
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
                          style: const TextStyle(
                            color: Colors.white,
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
                          style: const TextStyle(
                            color: Color(0xFF8E8E93),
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
    required this.icon,
    required this.label,
    required this.onTap,
    this.showDivider = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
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
                Icon(icon, color: const Color(0xFFFA243C), size: 24),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18.5,
                      fontWeight: FontWeight.w400,
                      letterSpacing: -0.25,
                    ),
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF636366),
                  size: 22,
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          const Divider(
            height: 1,
            indent: 58,
            endIndent: 0,
            color: Color(0x1FFFFFFF),
          ),
      ],
    );
  }
}

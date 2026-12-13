import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../pages/remote_collection_detail_page.dart';
import '../providers/music_providers.dart';
import 'apple_sf_icons.dart';
import 'skin_data_bridge.dart';

/// Renders the active cloned music-app Home screen connected to Inutix Music's
/// real recommendations, history, releases, and playback controllers.
class SkinnedHomeView extends ConsumerWidget {
  const SkinnedHomeView({
    required this.skin,
    required this.bottomContentPadding,
    required this.onOpenPlayer,
    required this.onOpenSearch,
    required this.onOpenLibrary,
    required this.onOpenSettings,
    required this.onAddRemoteTracksToPlaylist,
    this.appleNewTab = false,
    super.key,
  });

  final AppInterfaceTheme skin;
  final double bottomContentPadding;
  final bool appleNewTab;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenSettings;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = watchSkinHomeFeed(ref);

    Future<void> handleRefresh() async {
      await ref.read(homeRecommendationsProvider.notifier).refresh();
    }

    Future<void> handleActivate(SkinMediaEntry entry) {
      return activateSkinMediaEntry(
        context: context,
        ref: ref,
        entry: entry,
        libraryQueue: data.libraryTracks,
        onOpenPlayer: onOpenPlayer,
        onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
      );
    }

    return switch (skin) {
      AppInterfaceTheme.appleMusic =>
        appleNewTab
            ? _AppleMusicNewView(
                data: data,
                bottomPadding: bottomContentPadding,
                onRefresh: handleRefresh,
                onActivate: handleActivate,
                onOpenSettings: onOpenSettings,
              )
            : _AppleMusicHomeView(
                data: data,
                bottomPadding: bottomContentPadding,
                onRefresh: handleRefresh,
                onActivate: handleActivate,
                onOpenSettings: onOpenSettings,
              ),
      AppInterfaceTheme.tidal => _TidalHomeView(
        data: data,
        bottomPadding: bottomContentPadding,
        onRefresh: handleRefresh,
        onActivate: handleActivate,
        onOpenPlayer: onOpenPlayer,
        onOpenLibrary: onOpenLibrary,
        onOpenSettings: onOpenSettings,
      ),
      AppInterfaceTheme.spotify => _SpotifyHomeView(
        data: data,
        bottomPadding: bottomContentPadding,
        onRefresh: handleRefresh,
        onActivate: handleActivate,
        onOpenSettings: onOpenSettings,
      ),
      AppInterfaceTheme.youtubeMusic => _YouTubeMusicHomeView(
        data: data,
        bottomPadding: bottomContentPadding,
        onRefresh: handleRefresh,
        onActivate: handleActivate,
        onOpenSearch: onOpenSearch,
        onOpenSettings: onOpenSettings,
      ),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 1. APPLE MUSIC HOME (Coffee-Expert/Apple-Music-New-UI + iOS Apple Music)
// ═════════════════════════════════════════════════════════════════════════════

class _AppleMusicHomeView extends StatelessWidget {
  const _AppleMusicHomeView({
    required this.data,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onActivate,
    required this.onOpenSettings,
  });

  final SkinHomeFeedData data;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final topPicks = data.heroItems.isNotEmpty
        ? data.heroItems.take(8).toList(growable: false)
        : data.quickPickTracks.take(8).toList(growable: false);
    final spatialItems = data.quickPickTracks.length > 3
        ? data.quickPickTracks.skip(2).take(10).toList(growable: false)
        : data.quickPickTracks;
    final recentItems = data.recentTracks.isNotEmpty
        ? data.recentTracks
        : data.quickPickTracks.reversed.take(8).toList(growable: false);
    final collectionItems = data.collections.isNotEmpty
        ? data.collections
        : data.releases;

    final palette = AppleMusicPalette.of(context);
    return ColoredBox(
      color: palette.canvas,
      child: RefreshIndicator(
        color: palette.accent,
        backgroundColor: palette.surface,
        onRefresh: onRefresh,
        child: CustomScrollView(
          key: const ValueKey('skin-home-apple-music'),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Inicio',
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
                      AppleProfileAvatarButton(
                        initial: data.userInitial,
                        onTap: onOpenSettings,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (data.isLoading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: CircularProgressIndicator(color: Color(0xFFFA243C)),
                  ),
                ),
              ),
            if (topPicks.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                  child: Text(
                    'Selección para ti',
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.45,
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 368,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    itemCount: topPicks.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final entry = topPicks[index];
                      return _AppleEditorialTallCard(
                        entry: entry,
                        onTap: () => unawaited(onActivate(entry)),
                      );
                    },
                  ),
                ),
              ),
            ],
            if (recentItems.isNotEmpty)
              SliverToBoxAdapter(
                child: _AppleSquareShelf(
                  title: 'Escuchado recientemente',
                  entries: recentItems,
                  onActivate: onActivate,
                ),
              ),
            if (data.quickPickTracks.length >= 4)
              SliverToBoxAdapter(
                child: _AppleTrackColumnShelf(
                  title: 'Para tu sesión de hoy',
                  entries: data.quickPickTracks.take(12).toList(growable: false),
                  onActivate: onActivate,
                ),
              ),
            if (data.artists.isNotEmpty)
              SliverToBoxAdapter(
                child: _AppleArtistsShelf(
                  title: 'Tus artistas',
                  entries: data.artists.take(12).toList(growable: false),
                  onActivate: onActivate,
                ),
              ),
            for (final shelf in data.dynamicShelves.take(4))
              SliverToBoxAdapter(
                child: _AppleSquareShelf(
                  title: shelf.title,
                  entries: shelf.entries,
                  onActivate: onActivate,
                ),
              ),
            if (spatialItems.isNotEmpty && data.dynamicShelves.isEmpty)
              SliverToBoxAdapter(
                child: _AppleSquareShelf(
                  title: 'Audio Espacial',
                  entries: spatialItems,
                  onActivate: onActivate,
                ),
              ),
            if (collectionItems.isNotEmpty && data.dynamicShelves.length < 2)
              SliverToBoxAdapter(
                child: _AppleSquareShelf(
                  title: 'Te recomendamos',
                  entries: collectionItems,
                  onActivate: onActivate,
                ),
              ),
            if (data.releases.isNotEmpty)
              SliverToBoxAdapter(
                child: _AppleSquareShelf(
                  title: 'Nuevos lanzamientos',
                  entries: data.releases,
                  onActivate: onActivate,
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: bottomPadding + 28)),
          ],
        ),
      ),
    );
  }
}

class _AppleArtistsShelf extends StatelessWidget {
  const _AppleArtistsShelf({
    required this.title,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.secondaryText,
                  size: 22,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 142,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return GestureDetector(
                  onTap: () => unawaited(onActivate(entry)),
                  child: SizedBox(
                    width: 102,
                    child: Column(
                      children: [
                        SkinArtwork(
                          source: entry.artworkUrl,
                          fallbackSource: entry.fallbackArtworkUrl,
                          width: 100,
                          height: 100,
                          isCircle: true,
                          cacheWidth: 260,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.onSurface,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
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
      ),
    );
  }
}

class _AppleTrackColumnShelf extends StatelessWidget {
  const _AppleTrackColumnShelf({
    required this.title,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.secondaryText,
                  size: 22,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 256,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: (entries.length / 4).ceil(),
              separatorBuilder: (_, _) => const SizedBox(width: 16),
              itemBuilder: (context, colIndex) {
                final start = colIndex * 4;
                final end = (start + 4).clamp(0, entries.length);
                final col = entries.sublist(start, end);
                return SizedBox(
                  width: 312,
                  child: Column(
                    children: [
                      for (var i = 0; i < col.length; i++) ...[
                        InkWell(
                          onTap: () => unawaited(onActivate(col[i])),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                SkinArtwork(
                                  source: col[i].artworkUrl,
                                  fallbackSource: col[i].fallbackArtworkUrl,
                                  width: 48,
                                  height: 48,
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
                                        col[i].title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.onSurface,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          letterSpacing: -0.15,
                                        ),
                                      ),
                                      if (col[i].subtitle.isNotEmpty)
                                        Text(
                                          col[i].subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.secondaryText,
                                            fontSize: 13,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.more_horiz_rounded,
                                  color: palette.secondaryText,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (i < col.length - 1)
                          Divider(
                            height: 1,
                            indent: 60,
                            color: palette.divider,
                          ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AppleEditorialTallCard extends StatelessWidget {
  const _AppleEditorialTallCard({required this.entry, required this.onTap});

  final SkinMediaEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 262,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.36),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            fit: StackFit.expand,
            children: [
              SkinArtwork(
                source: entry.artworkUrl,
                fallbackSource: entry.fallbackArtworkUrl,
                borderRadius: 0,
                cacheWidth: 560,
              ),
              // Subtle top vignette so the discrete Inutix mark stays legible
              // even over bright covers.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 60,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.42),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.48),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                      width: 0.6,
                    ),
                  ),
                  child: const InutixBrandMark(
                    logoSize: 12,
                    textColor: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    opacity: 0.94,
                  ),
                ),
              ),
              // Soft seamless editorial fade (no hard dark rectangular box).
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 164,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.34),
                        Colors.black.withValues(alpha: 0.86),
                      ],
                      stops: const [0.0, 0.42, 1.0],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 16,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        height: 1.15,
                      ),
                    ),
                    if (entry.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        entry.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppleSquareShelf extends StatelessWidget {
  const _AppleSquareShelf({
    required this.title,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.secondaryText,
                  size: 22,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 214,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return GestureDetector(
                  onTap: () => unawaited(onActivate(entry)),
                  child: SizedBox(
                    width: 158,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkinArtwork(
                          source: entry.artworkUrl,
                          fallbackSource: entry.fallbackArtworkUrl,
                          width: 158,
                          height: 158,
                          borderRadius: 11,
                        ),
                        const SizedBox(height: 7),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.onSurface,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.secondaryText,
                            fontSize: 12.5,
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
      ),
    );
  }
}

/// Official Apple Music iOS 26 "Nuevo" tab: wide featured editorial cards,
/// horizontal spotlight shelf, and stacked "Mejores canciones nuevas" rows.
class _AppleMusicNewView extends StatelessWidget {
  const _AppleMusicNewView({
    required this.data,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onActivate,
    required this.onOpenSettings,
  });

  final SkinHomeFeedData data;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final featured = <SkinMediaEntry>[
      ...data.releases.take(6),
      ...data.heroItems.take(4),
    ];
    final spotlight = data.collections.isNotEmpty
        ? data.collections
        : data.heroItems;
    final songs = data.quickPickTracks.isNotEmpty
        ? data.quickPickTracks.take(12).toList(growable: false)
        : data.recentTracks.take(12).toList(growable: false);

    final palette = AppleMusicPalette.of(context);
    return ColoredBox(
      color: palette.canvas,
      child: RefreshIndicator(
        color: palette.accent,
        backgroundColor: palette.surface,
        onRefresh: onRefresh,
        child: CustomScrollView(
          key: const ValueKey('skin-home-apple-new'),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Nuevo',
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
                      AppleProfileAvatarButton(
                        initial: data.userInitial,
                        onTap: onOpenSettings,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 1. Official Apple Music iOS 26 panoramic 16:10 editorial hero cards.
            if (featured.isNotEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 300,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    itemCount: featured.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final entry = featured[index];
                      final rawEyebrow = (entry.eyebrow ?? '').trim();
                      final eyebrow =
                          rawEyebrow.isEmpty ||
                              RegExp(r'^\d{4}$').hasMatch(rawEyebrow)
                          ? const [
                              'NUEVO LANZAMIENTO',
                              'DESTACADO',
                              'ACTUALIZADO',
                              'ESENCIAL',
                            ][index % 4]
                          : rawEyebrow.toUpperCase();
                      return GestureDetector(
                        onTap: () => unawaited(onActivate(entry)),
                        child: SizedBox(
                          width: 332,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                eyebrow,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.secondaryText,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.45,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                entry.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.onSurface,
                                  fontSize: 20.5,
                                  fontWeight: FontWeight.w400,
                                  letterSpacing: -0.3,
                                  height: 1.16,
                                ),
                              ),
                              if (entry.subtitle.isNotEmpty) ...[
                                const SizedBox(height: 1),
                                Text(
                                  entry.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: palette.secondaryText,
                                    fontSize: 14.5,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Expanded(
                                child: SizedBox(
                                  width: 332,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(13),
                                    child: SkinArtwork(
                                      source: entry.artworkUrl,
                                      fallbackSource: entry.fallbackArtworkUrl,
                                      width: 332,
                                      height: 204,
                                      borderRadius: 0,
                                      cacheWidth: 720,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            // 2. Official Apple Music iOS 26 wide 16:9 spotlight cards shelf.
            if (spotlight.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 26),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Text(
                              'Destacados',
                              style: TextStyle(
                                color: palette.onSurface,
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: palette.secondaryText,
                              size: 22,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 176,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: spotlight.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 14),
                          itemBuilder: (context, index) {
                            final entry = spotlight[index];
                            return GestureDetector(
                              onTap: () => unawaited(onActivate(entry)),
                              child: SizedBox(
                                width: 216,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SkinArtwork(
                                      source: entry.artworkUrl,
                                      fallbackSource: entry.fallbackArtworkUrl,
                                      width: 216,
                                      height: 124,
                                      borderRadius: 11,
                                      cacheWidth: 480,
                                    ),
                                    const SizedBox(height: 7),
                                    Text(
                                      entry.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.onSurface,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (entry.subtitle.isNotEmpty) ...[
                                      const SizedBox(height: 1),
                                      Text(
                                        entry.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.secondaryText,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            // 3. Official Apple Music iOS 26 "Mejores canciones nuevas >" in
            //    horizontal 4-row paged column grid.
            if (songs.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Text(
                              'Mejores canciones nuevas',
                              style: TextStyle(
                                color: palette.onSurface,
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: palette.secondaryText,
                              size: 22,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 256,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: (songs.length / 4).ceil(),
                          separatorBuilder: (_, _) => const SizedBox(width: 16),
                          itemBuilder: (context, colIndex) {
                            final start = colIndex * 4;
                            final end = (start + 4).clamp(0, songs.length);
                            final columnSongs = songs.sublist(start, end);
                            return SizedBox(
                              width: 316,
                              child: Column(
                                children: [
                                  for (
                                    var i = 0;
                                    i < columnSongs.length;
                                    i++
                                  ) ...[
                                    InkWell(
                                      onTap: () =>
                                          unawaited(onActivate(columnSongs[i])),
                                      borderRadius: BorderRadius.circular(8),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 6,
                                        ),
                                        child: Row(
                                          children: [
                                            SkinArtwork(
                                              source: columnSongs[i].artworkUrl,
                                              fallbackSource: columnSongs[i]
                                                  .fallbackArtworkUrl,
                                              width: 48,
                                              height: 48,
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
                                                    columnSongs[i].title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: palette.onSurface,
                                                      fontSize: 15.5,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      letterSpacing: -0.15,
                                                    ),
                                                  ),
                                                  if (columnSongs[i]
                                                      .subtitle
                                                      .isNotEmpty)
                                                    Text(
                                                      columnSongs[i].subtitle,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: palette
                                                            .secondaryText,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            Icon(
                                              Icons.more_horiz_rounded,
                                              color: palette.secondaryText,
                                              size: 20,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (i < columnSongs.length - 1)
                                      Divider(
                                        height: 1,
                                        indent: 60,
                                        color: palette.divider,
                                      ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: bottomPadding + 28)),
          ],
        ),
      ),
    );
  }
}

/// Official Apple Music iOS 26 "Radio" tab: live stations, mixes, and quick
/// access to the device's local music folders when desired.
class AppleMusicRadioView extends ConsumerStatefulWidget {
  const AppleMusicRadioView({
    required this.bottomContentPadding,
    required this.onOpenPlayer,
    required this.onOpenSettings,
    required this.onAddRemoteTracksToPlaylist,
    required this.localFallbackBuilder,
    super.key,
  });

  final double bottomContentPadding;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenSettings;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;
  final WidgetBuilder localFallbackBuilder;

  @override
  ConsumerState<AppleMusicRadioView> createState() =>
      _AppleMusicRadioViewState();
}

class _AppleMusicRadioViewState extends ConsumerState<AppleMusicRadioView> {
  bool _showLocalFiles = false;

  @override
  Widget build(BuildContext context) {
    if (_showLocalFiles) {
      return Stack(
        children: [
          widget.localFallbackBuilder(context),
          Positioned(
            top: MediaQuery.viewPaddingOf(context).top + 10,
            right: 16,
            child: GestureDetector(
              onTap: () => setState(() => _showLocalFiles = false),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFA243C),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sensors_rounded, color: Colors.white, size: 16),
                    SizedBox(width: 5),
                    Text(
                      'Radio',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final data = watchSkinHomeFeed(ref);
    Future<void> handleActivate(SkinMediaEntry entry) {
      return activateSkinMediaEntry(
        context: context,
        ref: ref,
        entry: entry,
        libraryQueue: data.libraryTracks,
        onOpenPlayer: widget.onOpenPlayer,
        onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
      );
    }

    final stations = <SkinMediaEntry>[
      ...data.collections.take(6),
      ...data.heroItems.take(6),
    ];
    final mixes = data.quickPickTracks.take(10).toList(growable: false);

    final palette = AppleMusicPalette.of(context);
    return ColoredBox(
      color: palette.canvas,
      child: CustomScrollView(
        key: const ValueKey('skin-apple-radio'),
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Radio',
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
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _showLocalFiles = true);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          color: palette.isDark
                              ? Colors.white.withValues(alpha: 0.12)
                              : const Color(0xFFF2F2F7),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: palette.isDark
                                ? Colors.white.withValues(alpha: 0.16)
                                : Colors.black.withValues(alpha: 0.08),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              color: palette.onSurface,
                              size: 16,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Local',
                              style: TextStyle(
                                color: palette.onSurface,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    AppleProfileAvatarButton(
                      initial: data.userInitial,
                      onTap: widget.onOpenSettings,
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Featured live radio station cards.
          if (stations.isNotEmpty)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 248,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: stations.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final entry = stations[index];
                    return GestureDetector(
                      onTap: () => unawaited(handleActivate(entry)),
                      child: SizedBox(
                        width: 296,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              SkinArtwork(
                                source: entry.artworkUrl,
                                fallbackSource: entry.fallbackArtworkUrl,
                                borderRadius: 0,
                                cacheWidth: 640,
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.black.withValues(alpha: 0.20),
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.82),
                                    ],
                                    stops: const [0.0, 0.4, 1.0],
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 12,
                                left: 12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFA243C),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.sensors_rounded,
                                        color: Colors.white,
                                        size: 13,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'ESTACIÓN',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 14,
                                right: 14,
                                bottom: 14,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 19,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                    if (entry.subtitle.isNotEmpty)
                                      Text(
                                        entry.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.78,
                                          ),
                                          fontSize: 13.5,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (mixes.isNotEmpty)
            SliverToBoxAdapter(
              child: _AppleSquareShelf(
                title: 'Estaciones para ti',
                entries: mixes,
                onActivate: handleActivate,
              ),
            ),
          if (data.recentTracks.isNotEmpty)
            SliverToBoxAdapter(
              child: _AppleSquareShelf(
                title: 'Reproducido recientemente',
                entries: data.recentTracks,
                onActivate: handleActivate,
              ),
            ),
          SliverToBoxAdapter(
            child: SizedBox(height: widget.bottomContentPadding + 28),
          ),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 2. TIDAL / OPENTUNE HOME (yyan115/tidal-app)
// ═════════════════════════════════════════════════════════════════════════════

class _TidalHomeView extends ConsumerWidget {
  const _TidalHomeView({
    required this.data,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onActivate,
    required this.onOpenPlayer,
    required this.onOpenLibrary,
    required this.onOpenSettings,
  });

  final SkinHomeFeedData data;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hero = data.continueListeningHero;
    final snap = data.snapshot;
    final isPlaying = snap?.wantsToPlay ?? false;
    final durationMs = snap?.duration?.inMilliseconds ?? 0;
    final positionMs = snap?.position.inMilliseconds ?? 0;
    final progress = durationMs > 0
        ? (positionMs / durationMs).clamp(0.0, 1.0)
        : 0.35;
    final savedAlbums = data.collections.isNotEmpty
        ? data.collections
        : data.releases.isNotEmpty
        ? data.releases
        : data.quickPickTracks.skip(1).take(10).toList(growable: false);
    final hifiTracks = data.quickPickTracks.take(12).toList(growable: false);

    return ColoredBox(
      color: AppInterfaceTheme.tidal.canvasColor,
      child: RefreshIndicator(
        color: AppInterfaceTheme.tidal.secondaryAccent,
        backgroundColor: AppInterfaceTheme.tidal.surfaceColor,
        onRefresh: onRefresh,
        child: CustomScrollView(
          key: const ValueKey('skin-home-tidal'),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Minimal OpenTune / TIDAL brand row + settings gear
                      Row(
                        children: [
                          // Marca Inutix Music (como el tema original).
                          const InutixBrandMark(
                            logoSize: 20,
                            textColor: Colors.white,
                            wordmark: 'Inutix Music',
                          ),
                          const Spacer(),
                          AppleProfileAvatarButton(
                            initial: data.userInitial,
                            size: 34,
                            onTap: onOpenSettings,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Inicio',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'CONTINUAR ESCUCHANDO',
                        style: TextStyle(
                          color: Color(0xFF8C8D96),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.8,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (hero != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: () {
                          if (snap != null &&
                              (snap.title?.trim().isNotEmpty ?? false)) {
                            onOpenPlayer();
                          } else {
                            unawaited(onActivate(hero));
                          }
                        },
                        child: AspectRatio(
                          aspectRatio: 16 / 10.5,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                SkinArtwork(
                                  source: hero.artworkUrl,
                                  fallbackSource: hero.fallbackArtworkUrl,
                                  borderRadius: 0,
                                  cacheWidth: 680,
                                ),
                                Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(alpha: 0.25),
                                        Colors.transparent,
                                        Colors.black.withValues(alpha: 0.65),
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 12,
                                  left: 12,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.72,
                                      ),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: const Color(0x40FFFFFF),
                                      ),
                                    ),
                                    child: const Text(
                                      'FLAC · 24 bit · 192 kHz',
                                      style: TextStyle(
                                        fontFamily: 'Space Mono',
                                        color: Color(0xFFE9E2D0),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: 16,
                                  right: 16,
                                  bottom: 12,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(99),
                                    child: LinearProgressIndicator(
                                      value: progress,
                                      minHeight: 2.5,
                                      backgroundColor: Colors.white24,
                                      valueColor: const AlwaysStoppedAnimation(
                                        Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => unawaited(onActivate(hero)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    hero.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.3,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    hero.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF8C8D96),
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Material(
                            color: const Color(0xFFF3F3F5),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () {
                                if (snap != null &&
                                    (snap.title?.trim().isNotEmpty ?? false)) {
                                  unawaited(
                                    ref
                                        .read(playerControllerProvider.notifier)
                                        .togglePlayPause(),
                                  );
                                } else {
                                  unawaited(onActivate(hero));
                                }
                              },
                              child: SizedBox(
                                width: 54,
                                height: 54,
                                child: Icon(
                                  isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: const Color(0xFF000000),
                                  size: 30,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (savedAlbums.isNotEmpty)
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: 'Álbumes y mixes',
                  actionLabel: 'Ver todo →',
                  onAction: onOpenLibrary,
                  entries: savedAlbums,
                  onActivate: onActivate,
                ),
              ),
            if (hifiTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: 'Master Hi-Fi para ti',
                  actionLabel: null,
                  onAction: null,
                  entries: hifiTracks,
                  onActivate: onActivate,
                ),
              ),
            if (data.recentTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: 'Historial reciente',
                  actionLabel: null,
                  onAction: null,
                  entries: data.recentTracks,
                  onActivate: onActivate,
                ),
              ),
            if (data.artists.isNotEmpty)
              SliverToBoxAdapter(
                child: _SpotifyArtistsShelf(
                  title: 'Tus artistas',
                  entries: data.artists.take(12).toList(growable: false),
                  onActivate: onActivate,
                ),
              ),
            for (final shelf in data.dynamicShelves.take(3))
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: shelf.title,
                  actionLabel: null,
                  onAction: null,
                  entries: shelf.entries,
                  onActivate: onActivate,
                ),
              ),
            if (data.releases.isNotEmpty)
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: 'Nuevos lanzamientos',
                  actionLabel: null,
                  onAction: null,
                  entries: data.releases,
                  onActivate: onActivate,
                ),
              ),
            SliverToBoxAdapter(child: SizedBox(height: bottomPadding + 28)),
          ],
        ),
      ),
    );
  }
}

class _TidalShelf extends StatelessWidget {
  const _TidalShelf({
    required this.title,
    required this.actionLabel,
    required this.onAction,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                if (actionLabel != null && onAction != null)
                  GestureDetector(
                    onTap: onAction,
                    child: Text(
                      actionLabel!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 208,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return GestureDetector(
                  onTap: () => unawaited(onActivate(entry)),
                  child: SizedBox(
                    width: 154,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF24242A)),
                          ),
                          child: SkinArtwork(
                            source: entry.artworkUrl,
                            fallbackSource: entry.fallbackArtworkUrl,
                            width: 154,
                            height: 154,
                            borderRadius: 11,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF8C8D96),
                            fontSize: 12,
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
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 3. SPOTIFY HOME (ChunhThanhDe/spotify-with-flutter + Spotify Mobile)
// ═════════════════════════════════════════════════════════════════════════════

enum _SpotifyHomeFilter { all, music, discover, local }

class _SpotifyHomeView extends StatefulWidget {
  const _SpotifyHomeView({
    required this.data,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onActivate,
    required this.onOpenSettings,
  });

  final SkinHomeFeedData data;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final VoidCallback onOpenSettings;

  @override
  State<_SpotifyHomeView> createState() => _SpotifyHomeViewState();
}

class _SpotifyHomeViewState extends State<_SpotifyHomeView> {
  _SpotifyHomeFilter _filter = _SpotifyHomeFilter.all;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final quickGridPool = <SkinMediaEntry>[
      ...data.recentTracks.take(4),
      ...data.collections.take(4),
      ...data.quickPickTracks.take(6),
    ];
    final seenQuick = <String>{};
    final quickGrid = <SkinMediaEntry>[
      for (final item in quickGridPool)
        if (seenQuick.add(item.id)) item,
    ].take(6).toList(growable: false);

    final localEntries = <SkinMediaEntry>[
      for (final t in data.libraryTracks.take(14))
        SkinMediaEntry(
          id: 'sp-loc:${t.id}',
          title: t.title,
          subtitle: t.artist,
          artworkUrl: t.thumbnailPath ?? t.thumbnailUrl,
          fallbackArtworkUrl: t.thumbnailUrl,
          localTrack: t,
        ),
    ];

    final madeForYou = data.collections.isNotEmpty
        ? data.collections
        : data.quickPickTracks.take(10).toList(growable: false);

    return ColoredBox(
      color: AppInterfaceTheme.spotify.canvasColor,
      child: RefreshIndicator(
        color: AppInterfaceTheme.spotify.primaryAccent,
        backgroundColor: AppInterfaceTheme.spotify.chromeColor,
        onRefresh: widget.onRefresh,
        child: CustomScrollView(
          key: const ValueKey('skin-home-spotify'),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        AppleProfileAvatarButton(
                          initial: data.userInitial,
                          size: 34,
                          borderColor: const Color(0xFF1ED760),
                          onTap: widget.onOpenSettings,
                        ),
                        const SizedBox(width: 10),
                        // Marca sutil de Inutix Music en el tema clonado.
                        const InutixBrandMark(
                          logoSize: 16,
                          textColor: Colors.white,
                          opacity: 0.9,
                        ),
                        const SizedBox(width: 10),
                        for (final item in const [
                          (_SpotifyHomeFilter.all, 'Todo'),
                          (_SpotifyHomeFilter.music, 'Música'),
                          (_SpotifyHomeFilter.discover, 'Descubrir'),
                          (_SpotifyHomeFilter.local, 'Local'),
                        ]) ...[
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _filter = item.$1);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: _filter == item.$1
                                      ? const Color(0xFF1ED760)
                                      : const Color(0xFF282828),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  item.$2,
                                  style: TextStyle(
                                    color: _filter == item.$1
                                        ? Colors.black
                                        : Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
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
            ),
            // Signature 2-column compact quick-access grid
            if (quickGrid.isNotEmpty && _filter != _SpotifyHomeFilter.local)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final entry = quickGrid[index];
                    return GestureDetector(
                      onTap: () => unawaited(widget.onActivate(entry)),
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF282828),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Row(
                          children: [
                            SkinArtwork(
                              source: entry.artworkUrl,
                              fallbackSource: entry.fallbackArtworkUrl,
                              width: 56,
                              height: 56,
                              borderRadius: 0,
                              cacheWidth: 200,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text(
                                  entry.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }, childCount: quickGrid.length),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    mainAxisExtent: 56,
                  ),
                ),
              ),
            if (_filter == _SpotifyHomeFilter.local && localEntries.isNotEmpty)
              SliverToBoxAdapter(
                child: _SpotifySquareShelf(
                  title: 'En tu dispositivo',
                  entries: localEntries,
                  cardSize: 148,
                  onActivate: widget.onActivate,
                ),
              ),
            if (_filter != _SpotifyHomeFilter.local && madeForYou.isNotEmpty)
              SliverToBoxAdapter(
                child: _SpotifySquareShelf(
                  title: 'Hecho para ${data.userName}',
                  entries: madeForYou,
                  cardSize: 152,
                  showGreenTag: true,
                  onActivate: widget.onActivate,
                ),
              ),
            if (_filter != _SpotifyHomeFilter.discover &&
                data.recentTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: _SpotifySquareShelf(
                  title: 'Escuchado recientemente',
                  entries: data.recentTracks,
                  cardSize: 124,
                  onActivate: widget.onActivate,
                ),
              ),
            if (data.artists.isNotEmpty && _filter != _SpotifyHomeFilter.local)
              SliverToBoxAdapter(
                child: _SpotifyArtistsShelf(
                  title: 'Tus artistas favoritos',
                  entries: data.artists,
                  onActivate: widget.onActivate,
                ),
              ),
            if (data.quickPickTracks.isNotEmpty &&
                _filter != _SpotifyHomeFilter.local)
              SliverToBoxAdapter(
                child: _SpotifySquareShelf(
                  title: 'Recomendaciones de hoy',
                  entries: data.quickPickTracks,
                  cardSize: 148,
                  onActivate: widget.onActivate,
                ),
              ),
            if (data.releases.isNotEmpty && _filter != _SpotifyHomeFilter.local)
              SliverToBoxAdapter(
                child: _SpotifySquareShelf(
                  title: 'Novedades para ti',
                  entries: data.releases,
                  cardSize: 148,
                  onActivate: widget.onActivate,
                ),
              ),
            if (_filter != _SpotifyHomeFilter.local)
              for (final shelf in data.dynamicShelves.take(3))
                SliverToBoxAdapter(
                  child: _SpotifySquareShelf(
                    title: shelf.title,
                    entries: shelf.entries,
                    cardSize: 148,
                    onActivate: widget.onActivate,
                  ),
                ),
            SliverToBoxAdapter(
              child: SizedBox(height: widget.bottomPadding + 28),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotifySquareShelf extends StatelessWidget {
  const _SpotifySquareShelf({
    required this.title,
    required this.entries,
    required this.cardSize,
    required this.onActivate,
    this.showGreenTag = false,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final double cardSize;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final bool showGreenTag;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: cardSize + 52,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return GestureDetector(
                  onTap: () => unawaited(onActivate(entry)),
                  child: SizedBox(
                    width: cardSize,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Stack(
                          children: [
                            SkinArtwork(
                              source: entry.artworkUrl,
                              fallbackSource: entry.fallbackArtworkUrl,
                              width: cardSize,
                              height: cardSize,
                              borderRadius: 6,
                            ),
                            if (showGreenTag)
                              Positioned(
                                left: 0,
                                bottom: 10,
                                child: Container(
                                  width: 4,
                                  height: 22,
                                  color: const Color(0xFF1ED760),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFB3B3B3),
                            fontSize: 12,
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
      ),
    );
  }
}

class _SpotifyArtistsShelf extends StatelessWidget {
  const _SpotifyArtistsShelf({
    required this.title,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 170,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return GestureDetector(
                  onTap: () => unawaited(onActivate(entry)),
                  child: SizedBox(
                    width: 128,
                    child: Column(
                      children: [
                        SkinArtwork(
                          source: entry.artworkUrl,
                          width: 128,
                          height: 128,
                          isCircle: true,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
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
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// 4. YOUTUBE MUSIC HOME (Akinsola1/YouTube_music_clone + YTM Mobile)
// ═════════════════════════════════════════════════════════════════════════════

class _YouTubeMusicHomeView extends StatefulWidget {
  const _YouTubeMusicHomeView({
    required this.data,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onActivate,
    required this.onOpenSearch,
    required this.onOpenSettings,
  });

  final SkinHomeFeedData data;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSettings;

  @override
  State<_YouTubeMusicHomeView> createState() => _YouTubeMusicHomeViewState();
}

class _YouTubeMusicHomeViewState extends State<_YouTubeMusicHomeView> {
  static const _moods = [
    'Energía',
    'Entrenamiento',
    'Relax',
    'Concentración',
    'Viaje',
  ];
  int? _selectedMood;
  late final PageController _quickPicksController = PageController(
    viewportFraction: 0.90,
  );

  @override
  void dispose() {
    _quickPicksController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final glowColor = data.activeCoverAccent ?? const Color(0xFF4A192C);

    final baseQuickPicks = data.quickPickTracks.isNotEmpty
        ? data.quickPickTracks
        : data.recentTracks;
    final quickPicks = _selectedMood == null || baseQuickPicks.length < 4
        ? baseQuickPicks
        : [
            ...baseQuickPicks.skip((_selectedMood! * 3) % baseQuickPicks.length),
            ...baseQuickPicks.take((_selectedMood! * 3) % baseQuickPicks.length),
          ];
    final pageCount = (quickPicks.length / 4).ceil().clamp(0, 5);
    final speedDial = <SkinMediaEntry>[
      ...data.recentTracks.take(5),
      ...data.quickPickTracks.take(9),
    ];
    final seenDial = <String>{};
    final dialGrid = <SkinMediaEntry>[
      for (final e in speedDial)
        if (seenDial.add(e.id)) e,
    ].take(9).toList(growable: false);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppInterfaceTheme.youtubeMusic.canvasColor,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: const Alignment(0, -0.35),
          colors: [
            glowColor.withValues(alpha: 0.42),
            AppInterfaceTheme.youtubeMusic.canvasColor,
          ],
        ),
      ),
      child: RefreshIndicator(
        color: Colors.white,
        backgroundColor: const Color(0xFF212121),
        onRefresh: widget.onRefresh,
        child: CustomScrollView(
          key: const ValueKey('skin-home-youtube-music'),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // YTM top app bar
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                      child: Row(
                        children: [
                          // Marca sutil de Inutix Music en el tema clonado.
                          const InutixBrandMark(
                            logoSize: 22,
                            textColor: Colors.white,
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'Wave',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: widget.onOpenSearch,
                            icon: const Icon(
                              Icons.search_rounded,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: AppleProfileAvatarButton(
                              initial: data.userInitial,
                              size: 32,
                              onTap: widget.onOpenSettings,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // YTM translucent mood filter pills
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        scrollDirection: Axis.horizontal,
                        itemCount: _moods.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final selected = _selectedMood == index;
                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _selectedMood = selected ? null : index;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: selected
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              child: Text(
                                _moods[index],
                                style: TextStyle(
                                  color: selected ? Colors.black : Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Signature 4-row horizontal PageView "Selecciones rápidas"
            if (pageCount > 0) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 22, 16, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'EMPIEZA UNA RADIO CON UNA CANCIÓN',
                              style: TextStyle(
                                color: Color(0xFFAAAAAA),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.6,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Selecciones rápidas',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          if (quickPicks.isNotEmpty) {
                            unawaited(widget.onActivate(quickPicks.first));
                          }
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white24),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          minimumSize: const Size(0, 30),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Reproducir todo',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 268,
                  child: PageView.builder(
                    controller: _quickPicksController,
                    padEnds: false,
                    itemCount: pageCount,
                    itemBuilder: (context, pageIndex) {
                      final start = pageIndex * 4;
                      final slice = quickPicks
                          .skip(start)
                          .take(4)
                          .toList(growable: false);
                      return Padding(
                        padding: EdgeInsets.only(
                          left: pageIndex == 0 ? 16 : 6,
                          right: 8,
                        ),
                        child: Column(
                          children: [
                            for (final entry in slice)
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () =>
                                    unawaited(widget.onActivate(entry)),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      SkinArtwork(
                                        source: entry.artworkUrl,
                                        fallbackSource:
                                            entry.fallbackArtworkUrl,
                                        width: 52,
                                        height: 52,
                                        borderRadius: 4,
                                        cacheWidth: 180,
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
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              entry.subtitle,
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
                                        Icons.more_vert_rounded,
                                        color: Color(0xFFAAAAAA),
                                        size: 20,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
            // Signature 3x3 "Marcado rápido" (Speed Dial)
            if (dialGrid.length >= 3) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.userName.toUpperCase(),
                        style: const TextStyle(
                          color: Color(0xFFAAAAAA),
                          fontSize: 11,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Marcado rápido',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final entry = dialGrid[index];
                    return GestureDetector(
                      onTap: () => unawaited(widget.onActivate(entry)),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            SkinArtwork(
                              source: entry.artworkUrl,
                              fallbackSource: entry.fallbackArtworkUrl,
                              borderRadius: 0,
                              cacheWidth: 280,
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.78),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              left: 7,
                              right: 7,
                              bottom: 6,
                              child: Text(
                                entry.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  height: 1.15,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }, childCount: dialGrid.length),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1,
                  ),
                ),
              ),
            ],
            if (data.collections.isNotEmpty)
              SliverToBoxAdapter(
                child: _YtmHorizontalShelf(
                  title: 'Mixes para ti',
                  entries: data.collections,
                  onActivate: widget.onActivate,
                ),
              ),
            if (data.recentTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: _YtmHorizontalShelf(
                  title: 'Escuchar de nuevo',
                  entries: data.recentTracks,
                  onActivate: widget.onActivate,
                ),
              ),
            if (data.artists.isNotEmpty)
              SliverToBoxAdapter(
                child: _SpotifyArtistsShelf(
                  title: 'Tus artistas',
                  entries: data.artists.take(12).toList(growable: false),
                  onActivate: widget.onActivate,
                ),
              ),
            for (final shelf in data.dynamicShelves.take(3))
              SliverToBoxAdapter(
                child: _YtmHorizontalShelf(
                  title: shelf.title,
                  entries: shelf.entries,
                  onActivate: widget.onActivate,
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: widget.bottomPadding + 28),
            ),
          ],
        ),
      ),
    );
  }
}

class _YtmHorizontalShelf extends StatelessWidget {
  const _YtmHorizontalShelf({
    required this.title,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 21,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 202,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return GestureDetector(
                  onTap: () => unawaited(onActivate(entry)),
                  child: SizedBox(
                    width: 148,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkinArtwork(
                          source: entry.artworkUrl,
                          fallbackSource: entry.fallbackArtworkUrl,
                          width: 148,
                          height: 148,
                          borderRadius: 6,
                        ),
                        const SizedBox(height: 7),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFAAAAAA),
                            fontSize: 12,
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
      ),
    );
  }
}

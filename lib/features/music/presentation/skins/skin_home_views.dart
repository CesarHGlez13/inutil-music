import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../pages/remote_collection_detail_page.dart';
import '../providers/music_providers.dart';
import '../widgets/free_hires_flac_shelf.dart';
import 'apple_sf_icons.dart';
import 'skin_data_bridge.dart';
import 'wave_views.dart';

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
      AppInterfaceTheme.youtubeMusic => WaveHomeView(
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
                          skinStringsOf(context).choose('Inicio', 'Home'),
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
                    skinStringsOf(context).choose('Selección para ti', 'Top Picks for You'),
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
                  title: skinStringsOf(context).choose('Escuchado recientemente', 'Recently Played'),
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
                  title: skinStringsOf(context).choose('Tus artistas', 'Your Artists'),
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
                  title: skinStringsOf(context).choose('Nuevos lanzamientos', 'New Releases'),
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
                          skinStringsOf(context).choose('Nuevo', 'New'),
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
                          ? [
                              skinStringsOf(context).choose('NUEVO LANZAMIENTO', 'NEW RELEASE'),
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
                              skinStringsOf(context).choose('Mejores canciones nuevas', 'Top New Songs'),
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
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sensors_rounded, color: Colors.white, size: 16),
                    SizedBox(width: 5),
                    Text(
                      skinStringsOf(context).choose('Radio', 'Radio'),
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
                        skinStringsOf(context).choose('Radio', 'Radio'),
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
          SliverToBoxAdapter(
            child: FreeHiResFlacRadioShelf(
              onOpenPlayer: widget.onOpenPlayer,
              isLight: !palette.isDark,
              accentColor: const Color(0xFF0A84FF),
            ),
          ),
          if (mixes.isNotEmpty)
            SliverToBoxAdapter(
              child: _AppleSquareShelf(
                title: skinStringsOf(context).choose('Estaciones para ti', 'Stations for You'),
                entries: mixes,
                onActivate: handleActivate,
              ),
            ),
          if (data.recentTracks.isNotEmpty)
            SliverToBoxAdapter(
              child: _AppleSquareShelf(
                title: skinStringsOf(context).choose('Reproducido recientemente', 'Recently Played'),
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
    final qualityBadge = resolveSkinAudioQuality(
      controller: ref.read(playerControllerProvider.notifier),
      snapshot: snap,
    ).studioBadge;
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
                      SizedBox(height: 8),
                      Text(
                        skinStringsOf(context).choose('Inicio', 'Home'),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                        ),
                      ),
                      SizedBox(height: 20),
                      Text(
                        skinStringsOf(context).choose('CONTINUAR ESCUCHANDO', 'CONTINUE LISTENING'),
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
                                // Atmospheric blurred backdrop eliminates ugly
                                // pillarbox bars for any 1:1 or 4:3 album cover.
                                Positioned.fill(
                                  child: ImageFiltered(
                                    imageFilter: ImageFilter.blur(
                                      sigmaX: 22,
                                      sigmaY: 22,
                                    ),
                                    child: Transform.scale(
                                      scale: 1.18,
                                      child: SkinArtwork(
                                        source: hero.artworkUrl,
                                        fallbackSource: hero.fallbackArtworkUrl,
                                        borderRadius: 0,
                                        cacheWidth: 160,
                                      ),
                                    ),
                                  ),
                                ),
                                Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(alpha: 0.42),
                                        Colors.black.withValues(alpha: 0.28),
                                        Colors.black.withValues(alpha: 0.72),
                                      ],
                                    ),
                                  ),
                                ),
                                Center(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      18,
                                      16,
                                      24,
                                    ),
                                    child: AspectRatio(
                                      aspectRatio: 1,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.55,
                                              ),
                                              blurRadius: 24,
                                              offset: const Offset(0, 10),
                                            ),
                                          ],
                                        ),
                                        child: SkinArtwork(
                                          source: hero.artworkUrl,
                                          fallbackSource:
                                              hero.fallbackArtworkUrl,
                                          borderRadius: 10,
                                          cacheWidth: 680,
                                        ),
                                      ),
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
                                    child: Text(
                                      qualityBadge,
                                      style: const TextStyle(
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
                  title: skinStringsOf(context).choose('Álbumes y mixes', 'Albums & Mixes'),
                  actionLabel: skinStringsOf(context).choose('Ver todo →', 'See all →'),
                  onAction: onOpenLibrary,
                  entries: savedAlbums,
                  onActivate: onActivate,
                ),
              ),
            SliverToBoxAdapter(
              child: FreeHiResFlacRadioShelf(
                onOpenPlayer: onOpenPlayer,
                isLight: false,
                accentColor: const Color(0xFF00D1B2),
              ),
            ),
            if (hifiTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: skinStringsOf(context).choose('Selección Studio para ti', 'Studio Picks for You'),
                  actionLabel: null,
                  onAction: null,
                  entries: hifiTracks,
                  onActivate: onActivate,
                ),
              ),
            if (data.recentTracks.isNotEmpty)
              SliverToBoxAdapter(
                child: _TidalShelf(
                  title: skinStringsOf(context).choose('Historial reciente', 'Recent History'),
                  actionLabel: null,
                  onAction: null,
                  entries: data.recentTracks,
                  onActivate: onActivate,
                ),
              ),
            if (data.artists.isNotEmpty)
              SliverToBoxAdapter(
                child: _SkinCircularArtistsShelf(
                  title: skinStringsOf(context).choose('Tus artistas', 'Your Artists'),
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
                  title: skinStringsOf(context).choose('Nuevos lanzamientos', 'New Releases'),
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


class _SkinCircularArtistsShelf extends StatelessWidget {
  const _SkinCircularArtistsShelf({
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

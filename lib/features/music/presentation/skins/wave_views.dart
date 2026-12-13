import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/youtube_music/account/youtube_music_account_models.dart';
import '../../domain/entities/catalog_playlist.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/playlist.dart';
import '../pages/remote_collection_detail_page.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../widgets/inutil_connect_sheet.dart';
import '../widgets/playlist_artwork.dart';
import '../widgets/playlist_artwork_mosaic.dart';
import 'apple_sf_icons.dart';
import 'skin_data_bridge.dart';

// ═════════════════════════════════════════════════════════════════════════════
// WAVE (2026 YouTube Music Mobile) — HOME, EXPLORE & LIBRARY
// ═════════════════════════════════════════════════════════════════════════════

/// Shared top app bar for Wave Home & Explore:
/// `[iX] Inutix Music` on the left, Cast/Effects + Search + real Profile Avatar on right.
class _WaveTopBar extends StatelessWidget {
  const _WaveTopBar({
    required this.title,
    required this.userInitial,
    required this.onOpenSearch,
    required this.onOpenSettings,
    this.showBrandMark = true,
  });

  final String title;
  final String userInitial;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSettings;
  final bool showBrandMark;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(
        children: [
          if (showBrandMark) ...[
            const InutixBrandMark(
              logoSize: 22,
              textColor: Colors.white,
              wordmark: '',
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 21,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ),
          IconButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              unawaited(InutilConnectSheet.show(context));
            },
            tooltip: skinStringsOf(context).choose('Dispositivos', 'Devices'),
            icon: const Icon(
              Icons.cast_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
          IconButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              onOpenSearch();
            },
            tooltip: skinStringsOf(context).choose('Buscar', 'Search'),
            icon: const Icon(
              Icons.search_rounded,
              color: Colors.white,
              size: 25,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 4),
            child: AppleProfileAvatarButton(
              initial: userInitial,
              size: 32,
              onTap: onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }
}

/// 1. WAVE HOME (2026 YouTube Music Mobile)
/// - Dynamic atmospheric top glow tinted from the active cover or mood pill
/// - Frosted translucent mood filter pills
/// - Signature 3×3 Speed Dial ("Marcado rápido") horizontal PageView with dots
/// - 4-row horizontal "Selecciones rápidas" with "Reproducir todo" pill
/// - 2-row "Volver a escuchar" compact square grid
/// - Circular "Tus artistas", dynamic personalized shelves & new releases
class WaveHomeView extends ConsumerStatefulWidget {
  const WaveHomeView({
    required this.data,
    required this.bottomPadding,
    required this.onRefresh,
    required this.onActivate,
    required this.onOpenSearch,
    required this.onOpenSettings,
    super.key,
  });

  final SkinHomeFeedData data;
  final double bottomPadding;
  final Future<void> Function() onRefresh;
  final Future<void> Function(SkinMediaEntry) onActivate;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSettings;

  @override
  ConsumerState<WaveHomeView> createState() => _WaveHomeViewState();
}

class _WaveHomeViewState extends ConsumerState<WaveHomeView> {
  static List<(String, Color)> _localizedMoods(BuildContext context) {
    final s = skinStringsOf(context);
    return <(String, Color)>[
      (s.choose('Energía', 'Energize'), const Color(0xFF7B2D26)),
      (s.choose('Entrenamiento', 'Workout'), const Color(0xFF8B4513)),
      (s.choose('Relax', 'Relax'), const Color(0xFF1A4B5C)),
      (s.choose('Concentración', 'Focus'), const Color(0xFF283A63)),
      (s.choose('Para sentirte bien', 'Feel good'), const Color(0xFF5A3B7A)),
      (s.choose('Fiesta', 'Party'), const Color(0xFF7A1F5C)),
      (s.choose('Viaje', 'Commute'), const Color(0xFF1E5645)),
    ];
  }

  int? _selectedMood;
  int _speedDialPage = 0;
  late final PageController _quickPicksController;
  late final PageController _speedDialController;

  @override
  void initState() {
    super.initState();
    _quickPicksController = PageController(viewportFraction: 0.90);
    _speedDialController = PageController(viewportFraction: 0.94);
  }

  @override
  void dispose() {
    _quickPicksController.dispose();
    _speedDialController.dispose();
    super.dispose();
  }

  List<SkinMediaEntry> _rotateByMood(List<SkinMediaEntry> source) {
    if (_selectedMood == null || source.length <= 4) return source;
    final shift = ((_selectedMood! + 1) * 3) % source.length;
    return <SkinMediaEntry>[
      ...source.skip(shift),
      ...source.take(shift),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final coverAccent = ref.watch(playbackArtworkColorProvider);
    final moods = _localizedMoods(context);
    final rawGlow = _selectedMood != null
        ? moods[_selectedMood!].$2
        : (coverAccent ?? const Color(0xFF1D343B));
    final topGlow = Color.lerp(const Color(0xFF0A0A0A), rawGlow, 0.34)!;

    // Speed Dial (Marcado rápido): up to 27 items across 3 pages of 3×3 tiles.
    final speedDialPool = <SkinMediaEntry>[];
    final seenSpeedIds = <String>{};
    for (final entry in <SkinMediaEntry>[
      ...data.recentTracks,
      ...data.quickPickTracks,
      ...data.collections,
      ...data.releases,
    ]) {
      if (seenSpeedIds.add(entry.id)) {
        speedDialPool.add(entry);
        if (speedDialPool.length >= 27) break;
      }
    }
    final speedDial = _rotateByMood(speedDialPool);
    final speedPageCount = (speedDial.length / 9).ceil().clamp(0, 3);

    // Quick picks: 4-row horizontal pages.
    final rawQuickPicks = data.quickPickTracks.isNotEmpty
        ? data.quickPickTracks
        : data.recentTracks;
    final quickPicks = _rotateByMood(rawQuickPicks);
    final quickPageCount = (quickPicks.length / 4).ceil().clamp(0, 5);

    // Listen again: 2-row compact horizontal square carousel.
    final listenAgain = data.recentTracks.length >= 4
        ? data.recentTracks.take(12).toList(growable: false)
        : <SkinMediaEntry>[
            ...data.recentTracks,
            ...data.releases,
            ...data.collections,
          ].take(12).toList(growable: false);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            topGlow,
            Color.lerp(const Color(0xFF030303), topGlow, 0.22)!,
            const Color(0xFF030303),
            const Color(0xFF030303),
          ],
          stops: const [0.0, 0.18, 0.34, 1.0],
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
                    _WaveTopBar(
                      title: 'Inutix Music',
                      userInitial: data.userInitial,
                      onOpenSearch: widget.onOpenSearch,
                      onOpenSettings: widget.onOpenSettings,
                    ),
                    // 2026 YTM glassy translucent mood filter pills
                    SizedBox(
                      height: 34,
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: moods.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final selected = _selectedMood == index;
                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _selectedMood = selected ? null : index;
                                _speedDialPage = 0;
                              });
                              if (_speedDialController.hasClients) {
                                _speedDialController.animateToPage(
                                  0,
                                  duration: const Duration(milliseconds: 240),
                                  curve: Curves.easeOutCubic,
                                );
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 13,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  width: 0.8,
                                  color: selected
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.14),
                                ),
                              ),
                              child: Text(
                                moods[index].$1,
                                style: TextStyle(
                                  color: selected ? Colors.black : Colors.white,
                                  fontSize: 13,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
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

            // 1. Official 2026 YTM Speed Dial ("Marcado rápido") 3×3 paginated grid
            if (speedPageCount > 0) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
                  child: Row(
                    children: [
                      AppleProfileAvatarButton(
                        initial: data.userInitial,
                        size: 32,
                        onTap: widget.onOpenSettings,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              data.userName.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFAAAAAA),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.8,
                              ),
                            ),
                            SizedBox(height: 1),
                            Text(
                              skinStringsOf(context).choose('Marcado rápido', 'Speed dial'),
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
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final pageW = (constraints.maxWidth * 0.94) - 16;
                    final tileSize = ((pageW - 16) / 3).clamp(92.0, 140.0);
                    final gridHeight = tileSize * 3 + 16;
                    return Column(
                      children: [
                        SizedBox(
                          height: gridHeight,
                          child: PageView.builder(
                            controller: _speedDialController,
                            padEnds: false,
                            onPageChanged: (page) =>
                                setState(() => _speedDialPage = page),
                            itemCount: speedPageCount,
                            itemBuilder: (context, pageIndex) {
                              final slice = speedDial
                                  .skip(pageIndex * 9)
                                  .take(9)
                                  .toList(growable: false);
                              return Padding(
                                padding: EdgeInsets.only(
                                  left: pageIndex == 0 ? 16 : 6,
                                  right: 10,
                                ),
                                child: GridView.builder(
                                  physics: const NeverScrollableScrollPhysics(),
                                  padding: EdgeInsets.zero,
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 3,
                                        mainAxisSpacing: 8,
                                        crossAxisSpacing: 8,
                                        childAspectRatio: 1,
                                      ),
                                  itemCount: slice.length,
                                  itemBuilder: (context, index) {
                                    final entry = slice[index];
                                    return GestureDetector(
                                      onTap: () =>
                                          unawaited(widget.onActivate(entry)),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            SkinArtwork(
                                              source: entry.artworkUrl,
                                              fallbackSource:
                                                  entry.fallbackArtworkUrl,
                                              borderRadius: 0,
                                              cacheWidth: 280,
                                            ),
                                            const DecoratedBox(
                                              decoration: BoxDecoration(
                                                gradient: LinearGradient(
                                                  begin: Alignment.topCenter,
                                                  end: Alignment.bottomCenter,
                                                  colors: [
                                                    Colors.transparent,
                                                    Color(0x55000000),
                                                    Color(0xEA000000),
                                                  ],
                                                  stops: [0.34, 0.62, 1.0],
                                                ),
                                              ),
                                            ),
                                            Positioned(
                                              left: 7,
                                              right: 7,
                                              bottom: 6,
                                              child: Text(
                                                entry.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  shadows: [
                                                    Shadow(
                                                      color: Colors.black54,
                                                      blurRadius: 4,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                        ),
                        if (speedPageCount > 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (var i = 0; i < speedPageCount; i++)
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 3.5,
                                    ),
                                    width: i == _speedDialPage ? 7 : 5.5,
                                    height: i == _speedDialPage ? 7 : 5.5,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: i == _speedDialPage
                                          ? Colors.white
                                          : Colors.white.withValues(
                                              alpha: 0.30,
                                            ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],

            // 2. Signature 4-row horizontal "Selecciones rápidas"
            if (quickPageCount > 0) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 26, 16, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              skinStringsOf(context).choose('EMPIEZA UNA RADIO CON UNA CANCIÓN', 'START RADIO FROM A SONG'),
                              style: TextStyle(
                                color: Color(0xFFAAAAAA),
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.7,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              skinStringsOf(context).choose('Selecciones rápidas', 'Quick picks'),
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
                      GestureDetector(
                        onTap: () =>
                            unawaited(widget.onActivate(quickPicks.first)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.28),
                            ),
                          ),
                          child: Text(
                            skinStringsOf(context).choose('Reproducir todo', 'Play all'),
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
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
                    itemCount: quickPageCount,
                    itemBuilder: (context, pageIndex) {
                      final slice = quickPicks
                          .skip(pageIndex * 4)
                          .take(4)
                          .toList(growable: false);
                      return Padding(
                        padding: EdgeInsets.only(
                          left: pageIndex == 0 ? 16 : 6,
                          right: 10,
                        ),
                        child: Column(
                          children: [
                            for (final entry in slice)
                              _WaveTrackRow(
                                entry: entry,
                                onTap: () => unawaited(widget.onActivate(entry)),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],

            // 3. Signature 2-row "Volver a escuchar" compact square grid
            if (listenAgain.length >= 4)
              SliverToBoxAdapter(
                child: _WaveTwoRowGridShelf(
                  title: skinStringsOf(context).choose('Volver a escuchar', 'Listen again'),
                  entries: listenAgain,
                  onActivate: widget.onActivate,
                ),
              ),

            // 4. Circular Artists shelf
            if (data.artists.isNotEmpty)
              SliverToBoxAdapter(
                child: _WaveArtistsShelf(
                  title: skinStringsOf(context).choose('Tus artistas', 'Your Artists'),
                  entries: data.artists.take(12).toList(growable: false),
                  onActivate: widget.onActivate,
                ),
              ),

            // 5. Dynamic personalized shelves from real recommendations
            for (final shelf in data.dynamicShelves.take(4))
              SliverToBoxAdapter(
                child: _WaveSquareShelf(
                  title: shelf.title,
                  entries: shelf.entries,
                  onActivate: widget.onActivate,
                ),
              ),

            // 6. New releases
            if (data.releases.isNotEmpty)
              SliverToBoxAdapter(
                child: _WaveSquareShelf(
                  title: skinStringsOf(context).choose('Nuevos lanzamientos', 'New Releases'),
                  entries: data.releases,
                  onActivate: widget.onActivate,
                ),
              ),

            SliverToBoxAdapter(
              child: SizedBox(height: widget.bottomPadding + 24),
            ),
          ],
        ),
      ),
    );
  }
}

/// 2. WAVE EXPLORE VIEW (Official YouTube Music "Explorar" tab)
/// - 3 top quick-action cards (Nuevos lanzamientos, Éxitos, Estados de ánimo)
/// - Nuevos álbumes y sencillos horizontal shelf
/// - Canciones en tendencia (numbered 4-row chart columns)
/// - Estados de ánimo y géneros (2-row signature colored left-bar dark tiles)
class WaveExploreView extends ConsumerWidget {
  const WaveExploreView({
    required this.bottomContentPadding,
    required this.onOpenPlayer,
    required this.onOpenSearch,
    required this.onOpenSettings,
    required this.onAddRemoteTracksToPlaylist,
    super.key,
  });

  final double bottomContentPadding;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSettings;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  static List<(String, Color)> _localizedMoodGenres(BuildContext context) {
    final s = skinStringsOf(context);
    return <(String, Color)>[
      (s.choose('Regional Mexicano', 'Regional Mexican'), const Color(0xFFFF4D4F)),
      (s.choose('Reguetón', 'Reggaeton'), const Color(0xFFFFA940)),
      ('Pop', const Color(0xFF40A9FF)),
      (s.choose('Electrónica', 'Electronic'), const Color(0xFF9254DE)),
      ('Rock', const Color(0xFFE53935)),
      ('Hip-Hop', const Color(0xFFFFC53D)),
      ('Chill', const Color(0xFF36CFC9)),
      (s.choose('Entrenamiento', 'Workout'), const Color(0xFF73D13D)),
      (s.choose('Romántica', 'Romance'), const Color(0xFFF759AB)),
      ('Banda', const Color(0xFFFA8C16)),
      ('Indie', const Color(0xFF597EF7)),
      (s.choose('Clásica', 'Classical'), const Color(0xFF8C8C8C)),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = watchSkinHomeFeed(ref);
    Future<void> activate(SkinMediaEntry entry) => activateSkinMediaEntry(
      context: context,
      ref: ref,
      entry: entry,
      libraryQueue: data.libraryTracks,
      onOpenPlayer: onOpenPlayer,
      onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
    );

    final releases = data.releases.isNotEmpty
        ? data.releases
        : data.collections;
    final trending = data.quickPickTracks.isNotEmpty
        ? data.quickPickTracks.take(16).toList(growable: false)
        : data.recentTracks.take(16).toList(growable: false);
    final trendingPages = (trending.length / 4).ceil().clamp(0, 4);

    return ColoredBox(
      color: const Color(0xFF030303),
      child: RefreshIndicator(
        color: Colors.white,
        backgroundColor: const Color(0xFF212121),
        onRefresh: () => ref.read(homeRecommendationsProvider.notifier).refresh(),
        child: CustomScrollView(
          key: const ValueKey('skin-wave-explore'),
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
                    _WaveTopBar(
                      title: skinStringsOf(context).choose('Explorar', 'Explore'),
                      userInitial: data.userInitial,
                      onOpenSearch: onOpenSearch,
                      onOpenSettings: onOpenSettings,
                      showBrandMark: false,
                    ),
                    // 3 Official YTM Explore top category cards
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: _WaveExploreQuickCard(
                              icon: Icons.new_releases_outlined,
                              label: 'Nuevos\nlanzamientos',
                              onTap: releases.isNotEmpty
                                  ? () => unawaited(activate(releases.first))
                                  : onOpenSearch,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _WaveExploreQuickCard(
                              icon: Icons.trending_up_rounded,
                              label: 'Éxitos\ndel momento',
                              onTap: trending.isNotEmpty
                                  ? () => unawaited(activate(trending.first))
                                  : onOpenSearch,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _WaveExploreQuickCard(
                              icon: Icons.sentiment_satisfied_outlined,
                              label: 'Ánimos\ny géneros',
                              onTap: onOpenSearch,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 1. Nuevos álbumes y sencillos
            if (releases.isNotEmpty)
              SliverToBoxAdapter(
                child: _WaveSquareShelf(
                  title: skinStringsOf(context).choose('Nuevos álbumes y sencillos', 'New albums & singles'),
                  entries: releases,
                  onActivate: activate,
                ),
              ),

            // 2. Estados de ánimo y géneros (signature YTM colored-left-bar tiles)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'Estados de ánimo y géneros',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 112,
                      child: GridView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        physics: const BouncingScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                              childAspectRatio: 0.31,
                            ),
                        itemCount: _localizedMoodGenres(context).length,
                        itemBuilder: (context, index) {
                          final (label, stripe) =
                              _localizedMoodGenres(context)[index];
                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onOpenSearch();
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                color: const Color(0xFF1F1F1F),
                                child: Row(
                                  children: [
                                    Container(width: 6, color: stripe),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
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

            // 3. Canciones en tendencia (numbered 4-row YTM chart columns)
            if (trendingPages > 0) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 26, 16, 12),
                  child: Text(
                    skinStringsOf(context).choose('Canciones en tendencia', 'Trending songs'),
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 268,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    physics: const BouncingScrollPhysics(),
                    itemCount: trendingPages,
                    itemBuilder: (context, pageIndex) {
                      final colWidth =
                          (MediaQuery.sizeOf(context).width - 48).clamp(
                            260.0,
                            360.0,
                          );
                      final slice = trending
                          .skip(pageIndex * 4)
                          .take(4)
                          .toList(growable: false);
                      return SizedBox(
                        width: colWidth,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Column(
                            children: [
                              for (var i = 0; i < slice.length; i++)
                                _WaveTrackRow(
                                  entry: slice[i],
                                  rank: pageIndex * 4 + i + 1,
                                  onTap: () => unawaited(activate(slice[i])),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],

            // 4. Collections / Featured Mixes
            if (data.collections.isNotEmpty)
              SliverToBoxAdapter(
                child: _WaveSquareShelf(
                  title: 'Mixes y colecciones destacadas',
                  entries: data.collections,
                  onActivate: activate,
                ),
              ),

            SliverToBoxAdapter(
              child: SizedBox(height: bottomContentPadding + 24),
            ),
          ],
        ),
      ),
    );
  }
}

/// 3. WAVE LIBRARY ROOT VIEW (Official 2026 YouTube Music "Biblioteca" tab)
enum _WaveLibraryFilter { all, playlists, tracks, artists, downloads }

class WaveLibraryRootView extends ConsumerStatefulWidget {
  const WaveLibraryRootView({
    required this.bottomContentPadding,
    required this.tracks,
    required this.playlists,
    required this.catalogPlaylists,
    required this.subscribedArtists,
    required this.onOpenDownloads,
    required this.onOpenPlaylist,
    required this.onCreatePlaylist,
    required this.onOpenArtist,
    required this.onOpenPlayer,
    this.onOpenSearch,
    this.onOpenSettings,
    super.key,
  });

  final double bottomContentPadding;
  final AsyncValue<List<LocalTrack>> tracks;
  final AsyncValue<List<Playlist>> playlists;
  final AsyncValue<List<CatalogPlaylist>> catalogPlaylists;
  final AsyncValue<List<RemoteSubscribedArtist>> subscribedArtists;
  final VoidCallback onOpenDownloads;
  final ValueChanged<String> onOpenPlaylist;
  final VoidCallback onCreatePlaylist;
  final ValueChanged<RemoteSubscribedArtist> onOpenArtist;
  final VoidCallback onOpenPlayer;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenSettings;

  @override
  ConsumerState<WaveLibraryRootView> createState() =>
      _WaveLibraryRootViewState();
}

class _WaveLibraryRootViewState extends ConsumerState<WaveLibraryRootView> {
  _WaveLibraryFilter _filter = _WaveLibraryFilter.all;
  bool _gridMode = false;

  List<PlaylistArtworkSource> _sourcesForPlaylist(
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

  @override
  Widget build(BuildContext context) {
    final userInitial = watchSkinUserInitial(ref);
    final trackList = widget.tracks.asData?.value ?? const <LocalTrack>[];
    final playlistList = widget.playlists.asData?.value ?? const <Playlist>[];
    final catalogList =
        widget.catalogPlaylists.asData?.value ?? const <CatalogPlaylist>[];
    final artistsList =
        widget.subscribedArtists.asData?.value ??
        const <RemoteSubscribedArtist>[];
    final tracksById = <String, LocalTrack>{
      for (final t in trackList) t.id: t,
    };
    final catalogsById = <String, CatalogPlaylist>{
      for (final c in catalogList) c.playlist.id: c,
    };

    final showPlaylists =
        _filter == _WaveLibraryFilter.all ||
        _filter == _WaveLibraryFilter.playlists;
    final showArtists =
        _filter == _WaveLibraryFilter.all ||
        _filter == _WaveLibraryFilter.artists;
    final showDownloadsCard =
        _filter == _WaveLibraryFilter.all ||
        _filter == _WaveLibraryFilter.downloads;
    final showTracks = _filter == _WaveLibraryFilter.tracks;

    return ColoredBox(
      color: const Color(0xFF030303),
      child: Stack(
        children: [
          CustomScrollView(
            key: const ValueKey('wave-library-root'),
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
                        child: Row(
                          children: [
                            Text(
                              skinStringsOf(context).choose('Biblioteca', 'Library'),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const Spacer(),
                            if (widget.onOpenSearch != null)
                              IconButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  widget.onOpenSearch!();
                                },
                                tooltip: skinStringsOf(context).choose('Buscar', 'Search'),
                                icon: const Icon(
                                  Icons.search_rounded,
                                  color: Colors.white,
                                  size: 25,
                                ),
                              ),
                            if (widget.onOpenSettings != null)
                              Padding(
                                padding: const EdgeInsets.only(left: 2, right: 4),
                                child: AppleProfileAvatarButton(
                                  initial: userInitial,
                                  size: 32,
                                  onTap: widget.onOpenSettings!,
                                ),
                              ),
                          ],
                        ),
                      ),
                      // YTM horizontal filter pills
                      SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          physics: BouncingScrollPhysics(),
                          children: [
                            for (final item in [
                              (_WaveLibraryFilter.playlists, 'Playlists'),
                              (_WaveLibraryFilter.tracks, skinStringsOf(context).choose('Canciones', 'Songs')),
                              (_WaveLibraryFilter.artists, skinStringsOf(context).choose('Artistas', 'Artists')),
                              (_WaveLibraryFilter.downloads, 'Descargas'),
                            ]) ...[
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() {
                                      _filter = _filter == item.$1
                                          ? _WaveLibraryFilter.all
                                          : item.$1;
                                    });
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _filter == item.$1
                                          ? Colors.white
                                          : Colors.white.withValues(alpha: 0.11),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: _filter == item.$1
                                            ? Colors.white
                                            : Colors.white.withValues(
                                                alpha: 0.14,
                                              ),
                                      ),
                                    ),
                                    child: Text(
                                      item.$2,
                                      style: TextStyle(
                                        color: _filter == item.$1
                                            ? Colors.black
                                            : Colors.white,
                                        fontSize: 13.5,
                                        fontWeight: _filter == item.$1
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Sort + List/Grid toggle row
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                        child: Row(
                          children: [
                            Text(
                              skinStringsOf(context).choose('Actividad reciente', 'Recent activity'),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: Colors.white70,
                              size: 18,
                            ),
                            const Spacer(),
                            IconButton(
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setState(() => _gridMode = !_gridMode);
                              },
                              icon: Icon(
                                _gridMode
                                    ? Icons.view_list_rounded
                                    : Icons.grid_view_rounded,
                                color: Colors.white70,
                                size: 22,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Downloads entry row
              if (showDownloadsCard)
                SliverToBoxAdapter(
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onOpenDownloads();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1F1F1F),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Icon(
                              Icons.download_done_rounded,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                          SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  skinStringsOf(context).choose('Canciones descargadas', 'Downloaded songs'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sin conexión · ${trackList.length == 1 ? '1 canción' : '${trackList.length} canciones'}',
                                  style: const TextStyle(
                                    color: Color(0xFFAAAAAA),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: Color(0xFFAAAAAA),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Playlists (list or 2-column grid)
              if (showPlaylists && playlistList.isNotEmpty)
                _gridMode
                    ? SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        sliver: SliverGrid(
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 14,
                                crossAxisSpacing: 14,
                                childAspectRatio: 0.78,
                              ),
                          delegate: SliverChildBuilderDelegate((context, i) {
                            final pl = playlistList[i];
                            final sources = _sourcesForPlaylist(
                              pl,
                              tracksById,
                              catalogsById,
                            );
                            final count =
                                catalogsById[pl.id]?.entries.length ??
                                pl.trackIds.length;
                            return GestureDetector(
                              onTap: () => widget.onOpenPlaylist(pl.id),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: LayoutBuilder(
                                      builder: (context, box) =>
                                          PlaylistArtworkMosaic(
                                            sources: sources,
                                            size: box.maxWidth,
                                            borderRadius: 6,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    pl.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    'Playlist · ${count == 1 ? '1 canción' : '$count canciones'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFAAAAAA),
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }, childCount: playlistList.length),
                        ),
                      )
                    : SliverList.builder(
                        itemCount: playlistList.length,
                        itemBuilder: (context, i) {
                          final pl = playlistList[i];
                          final sources = _sourcesForPlaylist(
                            pl,
                            tracksById,
                            catalogsById,
                          );
                          final count =
                              catalogsById[pl.id]?.entries.length ??
                              pl.trackIds.length;
                          return InkWell(
                            onTap: () => widget.onOpenPlaylist(pl.id),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  PlaylistArtworkMosaic(
                                    sources: sources,
                                    size: 56,
                                    borderRadius: 4,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          pl.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Playlist · ${count == 1 ? '1 canción' : '$count canciones'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFFAAAAAA),
                                            fontSize: 13,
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
                          );
                        },
                      ),

              // Artists (circular rows, exact YTM style)
              if (showArtists && artistsList.isNotEmpty)
                SliverList.builder(
                  itemCount: artistsList.length,
                  itemBuilder: (context, i) {
                    final artist = artistsList[i];
                    return InkWell(
                      onTap: () => widget.onOpenArtist(artist),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            SkinArtwork(
                              source: artist.thumbnailUrl,
                              width: 56,
                              height: 56,
                              isCircle: true,
                              cacheWidth: 160,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    artist.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    skinStringsOf(context).choose('Artista', 'Artist'),
                                    style: TextStyle(
                                      color: Color(0xFFAAAAAA),
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: Color(0xFFAAAAAA),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

              // Songs filter view
              if (showTracks && trackList.isNotEmpty)
                SliverList.builder(
                  itemCount: trackList.length.clamp(0, 60),
                  itemBuilder: (context, i) {
                    final track = trackList[i];
                    return InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        unawaited(
                          ref
                              .read(playerControllerProvider.notifier)
                              .playLocal(
                                track,
                                queue: trackList,
                                queueSourceId: 'wave-library-songs',
                              ),
                        );
                        widget.onOpenPlayer();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            SkinArtwork(
                              source: track.thumbnailPath ?? track.thumbnailUrl,
                              fallbackSource: track.thumbnailUrl,
                              width: 50,
                              height: 50,
                              borderRadius: 4,
                              cacheWidth: 160,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    track.title,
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
                                    track.artist,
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
                    );
                  },
                ),

              SliverToBoxAdapter(
                child: SizedBox(height: widget.bottomContentPadding + 84),
              ),
            ],
          ),

          // Official YTM floating white pill "+ Nueva" FAB above the mini-player
          Positioned(
            right: 16,
            bottom: widget.bottomContentPadding + 12,
            child: Material(
              color: Colors.white,
              elevation: 6,
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onCreatePlaylist();
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, color: Colors.black, size: 22),
                      SizedBox(width: 6),
                      Text(
                        'Nueva',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared Wave Shelf Components ─────────────────────────────────────────────

class _WaveTrackRow extends StatelessWidget {
  const _WaveTrackRow({
    required this.entry,
    required this.onTap,
    this.rank,
  });

  final SkinMediaEntry entry;
  final VoidCallback onTap;
  final int? rank;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SkinArtwork(
              source: entry.artworkUrl,
              fallbackSource: entry.fallbackArtworkUrl,
              width: 50,
              height: 50,
              borderRadius: 4,
              cacheWidth: 160,
            ),
            if (rank != null) ...[
              const SizedBox(width: 12),
              SizedBox(
                width: 24,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ] else
              const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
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
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.more_vert_rounded,
              color: Color(0xFFAAAAAA),
              size: 19,
            ),
          ],
        ),
      ),
    );
  }
}

class _WaveTwoRowGridShelf extends StatelessWidget {
  const _WaveTwoRowGridShelf({
    required this.title,
    required this.entries,
    required this.onActivate,
  });

  final String title;
  final List<SkinMediaEntry> entries;
  final Future<void> Function(SkinMediaEntry) onActivate;

  @override
  Widget build(BuildContext context) {
    final columnCount = (entries.length / 2).ceil();
    return Padding(
      padding: const EdgeInsets.only(top: 26),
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
                letterSpacing: -0.4,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 288,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              physics: const BouncingScrollPhysics(),
              itemCount: columnCount,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, colIndex) {
                final top = entries[colIndex * 2];
                final bottomIndex = colIndex * 2 + 1;
                final bottom = bottomIndex < entries.length
                    ? entries[bottomIndex]
                    : null;
                return SizedBox(
                  width: 112,
                  child: Column(
                    children: [
                      _WaveCompactCard(
                        entry: top,
                        onTap: () => unawaited(onActivate(top)),
                      ),
                      const SizedBox(height: 12),
                      if (bottom != null)
                        _WaveCompactCard(
                          entry: bottom,
                          onTap: () => unawaited(onActivate(bottom)),
                        ),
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

class _WaveCompactCard extends StatelessWidget {
  const _WaveCompactCard({required this.entry, required this.onTap});

  final SkinMediaEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkinArtwork(
            source: entry.artworkUrl,
            fallbackSource: entry.fallbackArtworkUrl,
            width: 112,
            height: 112,
            borderRadius: 6,
            cacheWidth: 260,
          ),
          const SizedBox(height: 6),
          Text(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveSquareShelf extends StatelessWidget {
  const _WaveSquareShelf({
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
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                if (entries.isNotEmpty)
                  GestureDetector(
                    onTap: () => unawaited(onActivate(entries.first)),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                        ),
                      ),
                      child: Text(
                        skinStringsOf(context).choose('Más', 'More'),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 204,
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
                    width: 146,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkinArtwork(
                          source: entry.artworkUrl,
                          fallbackSource: entry.fallbackArtworkUrl,
                          width: 146,
                          height: 146,
                          borderRadius: 6,
                          cacheWidth: 320,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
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

class _WaveArtistsShelf extends StatelessWidget {
  const _WaveArtistsShelf({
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
      padding: const EdgeInsets.only(top: 26),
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
                letterSpacing: -0.4,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 168,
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
                    width: 124,
                    child: Column(
                      children: [
                        SkinArtwork(
                          source: entry.artworkUrl,
                          width: 124,
                          height: 124,
                          isCircle: true,
                          cacheWidth: 280,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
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

class _WaveExploreQuickCard extends StatelessWidget {
  const _WaveExploreQuickCard({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1A1A1A),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(height: 10),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.18,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

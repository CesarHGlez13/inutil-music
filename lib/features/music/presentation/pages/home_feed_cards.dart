part of 'home_page.dart';

class _HomeQuickAccessGrid extends StatelessWidget {
  const _HomeQuickAccessGrid({
    required this.tracks,
    required this.onTrackSelected,
  });

  final List<LocalTrack> tracks;
  final ValueChanged<LocalTrack> onTrackSelected;

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final columns = MediaQuery.sizeOf(context).width >= 700 ? 3 : 2;
    final rowCount = (tracks.length / columns).ceil();
    final titleStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w700,
      height: 1.18,
      color: colors.onSurface,
    );

    final visual = appVisualThemeFor(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tileRadius = appArtworkRadiusFor(context).clamp(4.0, 12.0);
    Widget buildTile(LocalTrack track) {
      return RepaintBoundary(
        child: SizedBox(
          height: 56,
          child: Material(
            color: isDark
                ? visual.surfaceElevatedDark
                : colors.onSurface.withValues(alpha: 0.065),
            borderRadius: BorderRadius.circular(tileRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onTrackSelected(track),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 56,
                    child: SourceImage(
                      source: track.thumbnailPath,
                      fallbackSource: track.thumbnailUrl,
                      fit: BoxFit.cover,
                      cacheWidth: 160,
                      fallback: const _HomeImageFallback(
                        icon: Icons.music_note_rounded,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      key: const ValueKey('home-quick-access-grid'),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < rowCount; row++) ...[
            if (row > 0) const SizedBox(height: 8),
            Row(
              children: [
                for (var col = 0; col < columns; col++) ...[
                  if (col > 0) const SizedBox(width: 8),
                  Expanded(
                    child: (row * columns + col) < tracks.length
                        ? buildTile(tracks[row * columns + col])
                        : const SizedBox(height: 56),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _HomeRemoteRecommendationSection extends ConsumerWidget {
  const _HomeRemoteRecommendationSection({
    required this.section,
    required this.localTrackIndex,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final HomeRecommendationSection section;
  final LocalTrackIndex localTrackIndex;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expandedCards = MediaQuery.sizeOf(context).width >= 700;
    final strings = ref.watch(appStringsProvider);
    final artistOnly = section.items.every(
      (item) => item is HomeRecommendationArtistItem,
    );
    final cardWidth = artistOnly
        ? (expandedCards ? 156.0 : 132.0)
        : (expandedCards ? 196.0 : 164.0);
    return _HomeSection(
      key: ValueKey('home-recommendations-section-${section.title}'),
      title: section.title,
      child: SizedBox(
        key: ValueKey('home-recommendations-shelf-${section.title}'),
        height: _homeShelfHeight(
          context,
          cardWidth: cardWidth,
          minimumHeight: artistOnly
              ? (expandedCards ? 196 : 172)
              : (expandedCards ? 238 : 208),
        ),
        child: HorizontalShelfScroll(
          child: ListView.separated(
            // Keep several cards ready for a fling without mounting nearly an
            // entire twelve-item shelf on a narrow phone.
            scrollCacheExtent: expandedCards
                ? const ScrollCacheExtent.pixels(760)
                : const ScrollCacheExtent.pixels(480),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            scrollDirection: Axis.horizontal,
            itemCount: section.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final item = section.items[index];
              return switch (item) {
                HomeRecommendationTrackItem() => _trackCard(
                  item,
                  ref,
                  width: cardWidth,
                ),
                HomeRecommendationCollectionItem(:final collection) =>
                  _RecommendedCollectionCard(
                    collection: collection,
                    strings: strings,
                    width: cardWidth,
                    onOpenPlayer: onOpenPlayer,
                    onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
                  ),
                HomeRecommendationArtistItem(:final artist) =>
                  _RecommendedArtistCard(
                    artist: artist,
                    width: cardWidth,
                    onTap: () {
                      final request = (
                        artistBrowseId: artist.browseId,
                        artistName: artist.name,
                        artistThumbnailUrl: artist.thumbnailUrl,
                      );
                      // Start the browse request before the route transition;
                      // the short-lived provider cache lets the destination
                      // attach to the same in-flight operation.
                      unawaited(
                        ref
                            .read(artistProfileProvider(request).future)
                            .then<void>(
                              (_) {},
                              onError: (Object _, StackTrace _) {},
                            ),
                      );
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ArtistProfilePage(
                            artistBrowseId: artist.browseId,
                            artistName: artist.name,
                            artistThumbnailUrl: artist.thumbnailUrl,
                            seedVideoId: artist.seedVideoId,
                            onOpenPlayer: onOpenPlayer,
                          ),
                        ),
                      );
                    },
                  ),
              };
            },
          ),
        ),
      ),
    );
  }

  Widget _trackCard(
    HomeRecommendationTrackItem item,
    WidgetRef ref, {
    required double width,
  }) {
    // Resolve the local entry once per mounted card. The cover, fallback and
    // tap handler all refer to the same library snapshot.
    final localTrack = _localTrackForRecommendation(item);
    return _RecommendedTrackCard(
      track: item.track,
      localArtworkSource: _firstHomeArtworkSource([localTrack?.thumbnailPath]),
      fallbackArtworkSource: _fallbackArtworkSourceForRecommendation(
        item,
        localTrack,
      ),
      width: width,
      onTap: _trackTap(item, ref, localTrack: localTrack),
    );
  }

  VoidCallback? _trackTap(
    HomeRecommendationTrackItem selected,
    WidgetRef ref, {
    required LocalTrack? localTrack,
  }) {
    if (section.personalizedKind != null) {
      final selectedPlayback = RecommendationPlaybackItem(
        track: selected.track,
        localTrack: localTrack,
      );
      final sourceId =
          section.queueSourceId ??
          'personalized-home:${section.personalizedKind!.name}';
      return () {
        // Scrolling only needs artwork and a callback. Constructing this
        // complete queue per visible card repeatedly scanned every shelf item
        // and the local library even when no song was selected.
        final recommendationQueue = section.items
            .whereType<HomeRecommendationTrackItem>()
            .map(
              (item) => RecommendationPlaybackItem(
                track: item.track,
                localTrack: _localTrackForRecommendation(item),
              ),
            )
            .toList(growable: false);
        final player = ref.read(playerControllerProvider.notifier);
        RecommendationQueueExtender? queueExtender;
        final service = ref.read(youtubeMusicSearchProvider);
        final seedVideoId = _radioSeedVideoId(
          selectedPlayback,
          recommendationQueue,
        );
        if (service is YouTubeMusicRelated && seedVideoId != null) {
          queueExtender = buildRelatedRadioQueueExtender(
            related: service as YouTubeMusicRelated,
            seedVideoId: seedVideoId,
            initialQueue: recommendationQueue,
          );
        } else if (service is YouTubeMusicRelated &&
            section.isContinueListening) {
          queueExtender = buildMetadataRelatedRadioQueueExtender(
            search: service,
            related: service as YouTubeMusicRelated,
            selected: selectedPlayback,
            initialQueue: recommendationQueue,
          );
        }
        final playFuture = player.playRecommendation(
          selectedPlayback,
          queue: recommendationQueue,
          queueSourceId: sourceId,
          queueExtender: queueExtender,
        );
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      };
    }
    if (localTrack != null) {
      return () {
        final localQueue = section.items
            .whereType<HomeRecommendationTrackItem>()
            .map(_localTrackForRecommendation)
            .whereType<LocalTrack>()
            .toList(growable: false);
        final playFuture = ref
            .read(playerControllerProvider.notifier)
            .playLocal(
              localTrack,
              queue: localQueue,
              useNativeQueue: false,
              queueSourceId: section.queueSourceId,
            );
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      };
    }
    if (selected.track.url.trim().isEmpty) {
      return null;
    }
    return () {
      final remoteQueue = section.items
          .whereType<HomeRecommendationTrackItem>()
          .map((item) => item.track)
          .where((track) => track.url.trim().isNotEmpty)
          .toList(growable: false);
      final playFuture = ref
          .read(playerControllerProvider.notifier)
          .playRemote(
            selected.track,
            queue: remoteQueue,
            queueSourceId: section.queueSourceId,
          );
      if (!ref.read(listeningRoomServiceProvider).isGuest) {
        onOpenPlayer();
      }
      unawaited(playFuture);
    };
  }

  String? _radioSeedVideoId(
    RecommendationPlaybackItem selected,
    List<RecommendationPlaybackItem> queue,
  ) {
    final selectedSeed = relatedRadioVideoId(selected);
    if (selectedSeed != null || !section.isContinueListening) {
      return selectedSeed;
    }

    // Continue can mix imported local files and catalog songs. An imported
    // selection must not disable radio for the entire queue. Use the nearest
    // linked song, preferring the next one at the same distance, while the
    // selected local file remains the item that actually starts playback.
    final selectedIndex = queue.indexWhere(
      (item) => item.track.id == selected.track.id,
    );
    if (selectedIndex < 0) return null;
    for (var distance = 1; distance < queue.length; distance++) {
      for (final index in [
        selectedIndex + distance,
        selectedIndex - distance,
      ]) {
        if (index < 0 || index >= queue.length) continue;
        final seed = relatedRadioVideoId(queue[index]);
        if (seed != null) return seed;
      }
    }
    return null;
  }

  LocalTrack? _localTrackForRecommendation(HomeRecommendationTrackItem item) {
    return localTrackIndex.firstMatching(
      localId: item.localTrackId,
      sourceId: item.track.id,
    );
  }

  String? _fallbackArtworkSourceForRecommendation(
    HomeRecommendationTrackItem item,
    LocalTrack? localTrack,
  ) {
    return _firstHomeArtworkSource([
      localTrack?.thumbnailUrl,
      localTrack?.catalogThumbnailUrl,
      item.track.thumbnailUrl,
      item.track.catalogThumbnailUrl,
    ]);
  }
}

bool _isHomeMixSection(HomeRecommendationSection section, AppStrings strings) {
  if (section.personalizedKind == PersonalizedSectionKind.mixes) {
    return true;
  }
  final normalizedTitle = section.title.trim().toLowerCase();
  final yourMixesTitles = <String>{
    strings.yourMixes.trim().toLowerCase(),
    'tus mixes',
    'your mixes',
  };
  return yourMixesTitles.contains(normalizedTitle) &&
      section.items.isNotEmpty &&
      section.items.every(
        (item) =>
            item is HomeRecommendationCollectionItem && item.collection.isMix,
      );
}

class _HomeRecentSection extends StatelessWidget {
  const _HomeRecentSection({
    required this.history,
    required this.strings,
    required this.onTrackSelected,
  });

  final AsyncValue<List<LocalTrack>> history;
  final AppStrings strings;
  final void Function(LocalTrack track, List<LocalTrack> queue) onTrackSelected;

  @override
  Widget build(BuildContext context) {
    final expandedCards = MediaQuery.sizeOf(context).width >= 700;
    final cardWidth = expandedCards ? 196.0 : 164.0;
    return _HomeSection(
      title: strings.recentlyPlayed,
      child: history.when(
        data: (items) {
          final tracks = items.take(10).toList(growable: false);
          if (tracks.isEmpty) {
            return _HomeEmptyText(strings.noRecentSongs);
          }
          return SizedBox(
            key: const ValueKey('home-recent-shelf'),
            height: _homeShelfHeight(
              context,
              cardWidth: cardWidth,
              minimumHeight: expandedCards ? 238 : 208,
            ),
            child: HorizontalShelfScroll(
              child: ListView.separated(
                scrollCacheExtent: expandedCards
                    ? const ScrollCacheExtent.pixels(760)
                    : const ScrollCacheExtent.pixels(480),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                scrollDirection: Axis.horizontal,
                itemCount: tracks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final track = tracks[index];
                  return _RecentTrackCard(
                    track: track,
                    width: cardWidth,
                    onTap: () => onTrackSelected(track, tracks),
                  );
                },
              ),
            ),
          );
        },
        loading: () => const _HomeLoadingShelf(),
        error: (error, _) => _HomeEmptyText(error.toString()),
      ),
    );
  }
}

class _HomeSection extends StatelessWidget {
  const _HomeSection({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: appTabFirstSectionTopGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: appTabTitleHorizontalPadding,
            ),
            child: AppSectionTitle(
              title,
              key: ValueKey('home-section-title-$title'),
            ),
          ),
          const SizedBox(height: appSectionTitleGap),
          child,
        ],
      ),
    );
  }
}

class _HomeFeaturedHeroCard extends ConsumerWidget {
  const _HomeFeaturedHeroCard({
    required this.historyTracks,
    required this.firstSection,
    required this.onOpenPlayer,
  });

  final List<LocalTrack> historyTracks;
  final HomeRecommendationSection firstSection;
  final VoidCallback onOpenPlayer;

  /// Maps the real dominant color extracted from the cover art into a
  /// restrained, neutral-friendly dark card surface. Never invents bright
  /// AI neon colors.
  Color _editorialCardSurface(Color? extracted, AppVisualTheme visual) {
    if (extracted != null) {
      final hsl = HSLColor.fromColor(extracted);
      if (hsl.saturation >= 0.14 &&
          hsl.lightness > 0.05 &&
          hsl.lightness < 0.96) {
        final maxSat = visual.isNeutral ? 0.24 : 0.36;
        final minSat = visual.isNeutral ? 0.12 : 0.20;
        return HSLColor.fromAHSL(
          1.0,
          hsl.hue,
          hsl.saturation.clamp(minSat, maxSat),
          visual.isNeutral ? 0.16 : 0.21,
        ).toColor();
      }
    }
    return visual.surfaceElevatedDark;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visual = appVisualThemeFor(context);
    final heroRadius = appHeroRadiusFor(context);
    final artRadius = appArtworkRadiusFor(context);
    TrackInfo? featuredRemote;
    LocalTrack? featuredLocal;
    for (final item in firstSection.items) {
      if (item is HomeRecommendationTrackItem) {
        featuredRemote = item.track;
        break;
      }
    }
    if (featuredRemote == null && historyTracks.isNotEmpty) {
      featuredLocal = historyTracks.first;
    }
    final title =
        featuredRemote?.title ?? featuredLocal?.title ?? 'Radio Personalizada';
    final artist =
        featuredRemote?.artist ?? featuredLocal?.artist ?? 'Tus Artistas';
    final coverSource =
        featuredRemote?.thumbnailUrl ??
        featuredRemote?.catalogThumbnailUrl ??
        featuredLocal?.thumbnailPath ??
        featuredLocal?.thumbnailUrl;

    final extractedCoverColor = coverSource?.trim().isNotEmpty == true
        ? ref.watch(artworkProgressColorProvider(coverSource)).value
        : null;
    final cardSurface = _editorialCardSurface(extractedCoverColor, visual);
    final cardSurfaceDeep = Color.lerp(cardSurface, Colors.black, 0.16)!;

    final otherArtists = <String>{artist};
    for (final item in firstSection.items) {
      if (item is HomeRecommendationTrackItem &&
          item.track.artist.trim().isNotEmpty) {
        otherArtists.add(item.track.artist.trim());
        if (otherArtists.length >= 4) break;
      }
    }
    for (final h in historyTracks) {
      if (h.artist.trim().isNotEmpty) {
        otherArtists.add(h.artist.trim());
        if (otherArtists.length >= 4) break;
      }
    }
    final lineup = otherArtists.join(', ');

    void playFeatured() {
      HapticFeedback.lightImpact();
      if (featuredRemote != null) {
        final remoteQueue = firstSection.items
            .whereType<HomeRecommendationTrackItem>()
            .map((e) => e.track)
            .where((t) => t.url.trim().isNotEmpty)
            .toList(growable: false);
        final playFuture = ref
            .read(playerControllerProvider.notifier)
            .playRemote(
              featuredRemote,
              queue: remoteQueue.isEmpty ? [featuredRemote] : remoteQueue,
              queueSourceId: 'featured-hero:${featuredRemote.id}',
            );
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      } else if (featuredLocal != null) {
        final playFuture = ref
            .read(playerControllerProvider.notifier)
            .playFromHistory(featuredLocal, fallbackQueue: historyTracks);
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 20, 6, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              'Similares a $artist',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(heroRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: playFeatured,
              borderRadius: BorderRadius.circular(heroRadius),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(heroRadius),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [cardSurface, cardSurfaceDeep],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(artRadius),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.30),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(artRadius),
                            child: SourceImage(
                              source: coverSource,
                              fit: BoxFit.cover,
                              cacheWidth: 256,
                              fallback: const _HomeImageFallback(
                                icon: Icons.radio_rounded,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Radio de $artist',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                AppConstants.appName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.68),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.56),
                                  fontSize: 12.2,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Mix continuo • $lineup',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.80),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: 1.32,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.graphic_eq_rounded,
                                color: Colors.white.withValues(alpha: 0.84),
                                size: 15,
                              ),
                              const SizedBox(width: 7),
                              Text(
                                'Reproducir mix',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.90),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Container(
                          width: 42,
                          height: 42,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.black,
                            size: 27,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecommendedTrackCard extends StatelessWidget {
  const _RecommendedTrackCard({
    required this.track,
    required this.width,
    required this.onTap,
    this.localArtworkSource,
    this.fallbackArtworkSource,
  });

  final TrackInfo track;
  final String? localArtworkSource;
  final String? fallbackArtworkSource;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final track = this.track;
    final remoteArtworkSource =
        fallbackArtworkSource ??
        _firstHomeArtworkSource([
          track.thumbnailUrl,
          track.catalogThumbnailUrl,
        ]);
    // Editorial & Studio styles let the album art shine directly on the canvas
    // just like Spotify / Deezer; Organic adds a subtle neutral card lift.
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    return RepaintBoundary(
      child: SizedBox(
        key: ValueKey('home-recommendation-${track.id}'),
        width: width,
        child: Material(
          color: cardColor,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(cardRadius),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.all(
                shapeStyle == AppShapeStyle.organic ? 8 : 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HomeArtwork(
                    source: localArtworkSource ?? remoteArtworkSource,
                    fallbackSource: localArtworkSource == null
                        ? null
                        : remoteArtworkSource,
                    surfaceKey: ValueKey(
                      'home-recommendation-artwork-${track.id}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  MarqueeText(
                    track.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artist,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark
                          ? const Color(0xFFA7A7B3)
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecommendedArtistCard extends ConsumerWidget {
  const _RecommendedArtistCard({
    required this.artist,
    required this.width,
    required this.onTap,
  });

  final HomeRecommendationArtist artist;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final artworkExtent = width - 16;
    final suppliedThumbnail = artist.thumbnailUrl?.trim();
    final profileRequest = (
      artistBrowseId: artist.browseId,
      artistName: artist.name,
      artistThumbnailUrl: suppliedThumbnail == null || suppliedThumbnail.isEmpty
          ? null
          : suppliedThumbnail,
    );
    // A few fallback artists can arrive after Home's bounded enrichment
    // window. Resolve only visible missing portraits now; this same provider
    // response is reused if the user opens the artist profile.
    final progressiveThumbnail =
        suppliedThumbnail == null || suppliedThumbnail.isEmpty
        ? ref
              .watch(artistProfileProvider(profileRequest))
              .value
              ?.artist
              .thumbnailUrl
        : suppliedThumbnail;
    return RepaintBoundary(
      child: SizedBox(
        key: ValueKey('home-artist-${artist.browseId}'),
        width: width,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(appCardRadius),
          child: Semantics(
            button: true,
            label: artist.name,
            child: InkWell(
              key: ValueKey('home-artist-open-${artist.browseId}'),
              borderRadius: BorderRadius.circular(appCardRadius),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Column(
                  children: [
                    ClipOval(
                      key: ValueKey('home-artist-artwork-${artist.browseId}'),
                      child: SizedBox.square(
                        dimension: artworkExtent,
                        child: SourceImage(
                          source: progressiveThumbnail,
                          cacheWidth: 256,
                          fallback: ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.person_rounded,
                              size: artworkExtent * 0.42,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      artist.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomePersonalizedReleasesSection extends StatelessWidget {
  const _HomePersonalizedReleasesSection({
    required this.feed,
    required this.isLoading,
    required this.gridMode,
    required this.strings,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
    this.onSeeAll,
  });

  final PersonalizedReleasesFeed feed;
  final bool isLoading;
  final bool gridMode;
  final AppStrings strings;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final spanish = strings.language != 'en';
    final expandedCards = MediaQuery.sizeOf(context).width >= 700;
    final cardWidth = expandedCards ? 196.0 : 164.0;
    final title = spanish ? 'Estrenos para ti' : 'New releases for you';
    final tasteHint = feed.seedArtists.isEmpty
        ? null
        : (spanish
              ? 'Según tus gustos: ${feed.seedArtists.take(3).join(', ')}'
              : 'Based on your taste: ${feed.seedArtists.take(3).join(', ')}');

    if (gridMode && isLoading && feed.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(
                dimension: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(height: 14),
              Text(
                spanish
                    ? 'Buscando estrenos de tus artistas favoritos...'
                    : 'Finding new releases from your favorite artists...',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (feed.isEmpty) {
      if (!gridMode) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.new_releases_outlined,
                size: 42,
                color: colors.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 12),
              Text(
                spanish
                    ? 'Aún no hay estrenos para mostrar'
                    : 'No releases to show yet',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                spanish
                    ? 'Escucha algunas canciones o activa las recomendaciones en Algoritmo y aquí verás lo nuevo de tus artistas.'
                    : 'Play a few tracks or enable recommendations in Algorithm to see fresh drops from your artists.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (gridMode) {
      final columns = MediaQuery.sizeOf(context).width >= 820
          ? 4
          : (MediaQuery.sizeOf(context).width >= 560 ? 3 : 2);
      return Padding(
        key: const ValueKey('home-personalized-releases-grid'),
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
              child: Text(title, style: appSectionTitleStyle(context)),
            ),
            if (tasteHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                child: Text(
                  tasteHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 2),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 10,
                mainAxisSpacing: 14,
                childAspectRatio: 0.72,
              ),
              itemCount: feed.releases.length,
              itemBuilder: (context, index) => _PersonalizedReleaseCard(
                release: feed.releases[index],
                strings: strings,
                onOpenPlayer: onOpenPlayer,
                onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      key: const ValueKey('home-personalized-releases-section'),
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 6, 2),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: appSectionTitleStyle(context)),
                      if (tasteHint != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          tasteHint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onSeeAll != null && feed.releases.length > 3)
                  TextButton(
                    onPressed: onSeeAll,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      spanish ? 'Ver todos' : 'See all',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            key: const ValueKey('home-personalized-releases-shelf'),
            height: _homeShelfHeight(
              context,
              cardWidth: cardWidth,
              minimumHeight: expandedCards ? 242 : 214,
            ),
            child: HorizontalShelfScroll(
              child: ListView.separated(
                scrollCacheExtent: expandedCards
                    ? const ScrollCacheExtent.pixels(760)
                    : const ScrollCacheExtent.pixels(480),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                scrollDirection: Axis.horizontal,
                itemCount: feed.releases.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) => _PersonalizedReleaseCard(
                  release: feed.releases[index],
                  strings: strings,
                  width: cardWidth,
                  onOpenPlayer: onOpenPlayer,
                  onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonalizedReleaseCard extends StatelessWidget {
  const _PersonalizedReleaseCard({
    required this.release,
    required this.strings,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
    this.width,
  });

  final PersonalizedReleaseItem release;
  final AppStrings strings;
  final double? width;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    final spanish = strings.language != 'en';
    final badgeBg = release.isBrandNew
        ? visual.primaryAccent
        : Colors.black.withValues(alpha: 0.72);
    final badgeFg = release.isBrandNew
        ? (visual.primaryAccent.computeLuminance() > 0.36
              ? const Color(0xFF0A0A0A)
              : Colors.white)
        : Colors.white.withValues(alpha: 0.92);
    final badgeLabel = release.isBrandNew
        ? (spanish ? 'NUEVO' : 'NEW')
        : (release.year ?? release.localizedTypeLabel(spanish: spanish));
    final subtitle = release.subtitleLabel(spanish: spanish);

    final content = Material(
      color: cardColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      child: InkWell(
        key: ValueKey('home-release-open-${release.browseId}'),
        borderRadius: BorderRadius.circular(cardRadius),
        onTap: () {
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => RemoteCollectionDetailPage(
                title: release.title,
                subtitle: release.artistName,
                artworkSource: release.thumbnailUrl,
                metadata: [
                  release.localizedTypeLabel(spanish: spanish),
                  if (release.year != null && release.year!.isNotEmpty)
                    release.year!,
                ],
                queueSourceId: 'home-release:${release.browseId}',
                tracksProvider: homeAlbumTracksProvider(release.browseId),
                preferCollectionArtworkForTracks: true,
                emptyMessage: strings.homeCollectionEmpty,
                errorMessage: strings.homeCollectionLoadError,
                onOpenPlayer: onOpenPlayer,
                onAddToPlaylist: onAddRemoteTracksToPlaylist,
              ),
            ),
          );
        },
        child: Padding(
          padding: EdgeInsets.all(shapeStyle == AppShapeStyle.organic ? 8 : 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  _HomeArtwork(
                    source: release.thumbnailUrl,
                    surfaceKey: ValueKey(
                      'home-release-artwork-${release.browseId}',
                    ),
                  ),
                  if (badgeLabel.isNotEmpty)
                    Positioned(
                      left: 7,
                      top: 7,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          badgeLabel,
                          style: TextStyle(
                            color: badgeFg,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              MarqueeText(
                release.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );

    if (width != null) {
      return RepaintBoundary(
        child: SizedBox(
          key: ValueKey('home-release-${release.browseId}'),
          width: width,
          child: content,
        ),
      );
    }
    return RepaintBoundary(
      key: ValueKey('home-release-${release.browseId}'),
      child: content,
    );
  }
}

class _RecommendedCollectionCard extends StatelessWidget {
  const _RecommendedCollectionCard({
    required this.collection,
    required this.strings,
    required this.width,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final HomeRecommendationCollection collection;
  final AppStrings strings;
  final double width;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context) {
    final collection = this.collection;
    final theme = Theme.of(context);
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    final rawSubtitle = collection.subtitle?.trim();
    final subtitle = rawSubtitle == null || rawSubtitle.isEmpty
        ? _collectionKindLabel(collection, strings)
        : rawSubtitle;
    return RepaintBoundary(
      child: SizedBox(
        key: ValueKey('home-collection-${collection.browseId}'),
        width: width,
        child: Material(
          color: cardColor,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: Semantics(
            button: true,
            label: strings.openCollection(collection.title),
            child: InkWell(
              key: ValueKey('home-collection-open-${collection.browseId}'),
              borderRadius: BorderRadius.circular(cardRadius),
              onTap: () => _openCollection(context, subtitle),
              child: Padding(
                padding: EdgeInsets.all(
                  shapeStyle == AppShapeStyle.organic ? 8 : 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        _HomeArtwork(
                          source: collection.thumbnailUrl,
                          surfaceKey: ValueKey(
                            'home-collection-artwork-${collection.browseId}',
                          ),
                        ),
                        Positioned(
                          right: 7,
                          bottom: 7,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.surface.withValues(alpha: 0.88),
                              shape: BoxShape.circle,
                            ),
                            child: const Padding(
                              padding: EdgeInsets.all(7),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    MarqueeText(
                      collection.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openCollection(BuildContext context, String subtitle) {
    final kind = _collectionKindLabel(collection, strings);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteCollectionDetailPage(
          title: collection.title,
          subtitle: subtitle,
          artworkSource: collection.thumbnailUrl,
          metadata: subtitle == kind ? const [] : [kind],
          queueSourceId: 'home-collection:${collection.browseId}',
          tracksProvider: collection.isAlbum
              ? homeAlbumTracksProvider(collection.browseId)
              : homeCollectionTracksProvider(collection.browseId),
          preferCollectionArtworkForTracks: collection.isAlbum,
          emptyMessage: strings.homeCollectionEmpty,
          errorMessage: strings.homeCollectionLoadError,
          onOpenPlayer: onOpenPlayer,
          onAddToPlaylist: onAddRemoteTracksToPlaylist,
        ),
      ),
    );
  }

  String _collectionKindLabel(
    HomeRecommendationCollection collection,
    AppStrings strings,
  ) {
    return switch (collection.kind) {
      HomeRecommendationCollectionKind.mix => strings.mix,
      HomeRecommendationCollectionKind.playlist => strings.playlist,
      HomeRecommendationCollectionKind.album => strings.album,
    };
  }
}

class _RecentTrackCard extends ConsumerWidget {
  const _RecentTrackCard({
    required this.track,
    required this.width,
    required this.onTap,
  });

  final LocalTrack track;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select((ids) => ids.contains(track.id)),
    );
    return RepaintBoundary(
      child: SizedBox(
        key: const ValueKey('home-recent-card'),
        width: width,
        child: Material(
          color: cardColor,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(cardRadius),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.all(
                shapeStyle == AppShapeStyle.organic ? 8 : 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      _HomeArtwork(
                        source: track.thumbnailPath ?? track.thumbnailUrl,
                        surfaceKey: ValueKey('home-recent-artwork-${track.id}'),
                      ),
                      if (isFavorite)
                        const Positioned(
                          top: 2,
                          right: 2,
                          child: FavoriteStarBadge(iconSize: 18),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  MarqueeText(
                    track.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artist,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeArtwork extends StatelessWidget {
  const _HomeArtwork({
    required this.source,
    required this.surfaceKey,
    this.fallbackSource,
  });

  final String? source;
  final String? fallbackSource;
  final Key surfaceKey;

  @override
  Widget build(BuildContext context) {
    return _HomeArtworkFrame(
      surfaceKey: surfaceKey,
      child: ProportionalArtwork(
        source: source,
        fallbackSource: fallbackSource,
        cacheWidth: 320,
        fallback: const _HomeImageFallback(icon: Icons.music_note_rounded),
      ),
    );
  }
}

class _HomeArtworkFrame extends StatelessWidget {
  const _HomeArtworkFrame({required this.surfaceKey, required this.child});

  final Key surfaceKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      key: surfaceKey,
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(appArtworkRadiusFor(context)),
        child: child,
      ),
    );
  }
}

class _HomeImageFallback extends StatelessWidget {
  const _HomeImageFallback({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(
        icon,
        size: 28,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _HomeEmptyText extends StatelessWidget {
  const _HomeEmptyText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _HomeLoadingShelf extends StatelessWidget {
  const _HomeLoadingShelf();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 110,
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

String? _firstHomeArtworkSource(Iterable<String?> candidates) {
  for (final candidate in candidates) {
    final normalized = candidate?.trim();
    if (normalized != null && normalized.isNotEmpty) {
      return normalized;
    }
  }
  return null;
}

double _homeShelfHeight(
  BuildContext context, {
  required double cardWidth,
  required double minimumHeight,
}) {
  final theme = Theme.of(context);
  final textHeight =
      _singleLineTextHeight(
        context,
        theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800),
      ) +
      _singleLineTextHeight(context, theme.textTheme.bodySmall);
  final artworkExtent = cardWidth - 16;
  final requiredHeight = 16 + artworkExtent + 8 + 2 + textHeight;
  // Leave a little breathing room for Flutter's actual font metrics and
  // accessibility scaling. Fredoka's line box can be a few pixels taller than
  // TextPainter's measured glyph height, which otherwise clips the last row.
  return math.max(minimumHeight, requiredHeight.ceilToDouble() + 8);
}

double _singleLineTextHeight(BuildContext context, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: 'Ag', style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

class _HomeOfflineReadyBanner extends StatelessWidget {
  const _HomeOfflineReadyBanner({
    required this.trackCount,
    required this.strings,
    required this.onPlayOffline,
  });

  final int trackCount;
  final AppStrings strings;
  final VoidCallback onPlayOffline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final spanish = strings.language != 'en';

    return Container(
      key: const ValueKey('home-offline-ready-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            const Color(0xFF1565C0).withValues(alpha: 0.34),
            visual.primaryAccent.withValues(alpha: 0.14),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFF64B5F6).withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.offline_pin_rounded,
              color: Color(0xFF90CAF9),
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  spanish ? 'Listo sin conexión' : 'Ready offline',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  spanish
                      ? '$trackCount canciones guardadas para sonar al instante'
                      : '$trackCount saved tracks ready to play instantly',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            key: const ValueKey('home-offline-quick-play'),
            onPressed: onPlayOffline,
            icon: const Icon(Icons.shuffle_rounded, size: 17),
            label: Text(spanish ? 'Sonar' : 'Play'),
          ),
        ],
      ),
    );
  }
}

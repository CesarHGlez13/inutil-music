part of 'home_page.dart';

enum _HomeFeedFilter { all, releases, recent, collections, artists }

class _HomeView extends ConsumerStatefulWidget {
  const _HomeView({
    required this.bottomContentPadding,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final double bottomContentPadding;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  ConsumerState<_HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends ConsumerState<_HomeView> {
  _HomeFeedFilter _filter = _HomeFeedFilter.all;

  String? _resolveUserName() {
    final firebaseProfile = ref.watch(
      inutilAuthProvider.select((auth) {
        final user = auth.currentUser ?? InutilAuthService.instance.currentUser;
        return (
          displayName: user?.displayName.trim(),
          email: user?.email.trim(),
        );
      }),
    );
    final display = firebaseProfile.displayName;
    if (display != null && display.isNotEmpty) return display;
    final ytName = ref.watch(
      youtubeMusicAuthControllerProvider.select(
        (state) => state.profile?.displayName.trim(),
      ),
    );
    if (ytName != null && ytName.isNotEmpty) return ytName;
    final email = firebaseProfile.email;
    if (email != null && email.contains('@')) {
      final prefix = email
          .split('@')
          .first
          .replaceAll(RegExp(r'[0-9._-]+'), ' ')
          .trim();
      if (prefix.isNotEmpty) {
        return prefix[0].toUpperCase() + prefix.substring(1);
      }
    }
    return null;
  }

  Future<void> _openVoiceAndHumSearch() async {
    final track = await showHumSearchSheet(context);
    if (!mounted || track == null) return;
    final playFuture = ref
        .read(playerControllerProvider.notifier)
        .playRemote(
          track,
          queueSourceId: 'voice-search:${track.id}',
        );
    if (!ref.read(listeningRoomServiceProvider).isGuest) {
      widget.onOpenPlayer();
    }
    await playFuture;
  }

  List<HomeRecommendationSection> _applyFilter(
    List<HomeRecommendationSection> sections,
  ) {
    List<HomeRecommendationSection> projectItems(
      bool Function(HomeRecommendationItem item) predicate,
    ) {
      final out = <HomeRecommendationSection>[];
      for (final section in sections) {
        final kept = section.items.where(predicate).toList(growable: false);
        if (kept.isEmpty) continue;
        out.add(
          HomeRecommendationSection.items(
            title: section.title,
            queueSourceId: section.queueSourceId,
            personalizedKind: section.personalizedKind,
            items: kept,
          ),
        );
      }
      return out;
    }

    return switch (_filter) {
      _HomeFeedFilter.all => sections,
      _HomeFeedFilter.releases => const <HomeRecommendationSection>[],
      _HomeFeedFilter.recent =>
        sections.where((s) => s.isContinueListening).toList(growable: false),
      _HomeFeedFilter.collections => projectItems(
        (item) => item is HomeRecommendationCollectionItem,
      ),
      _HomeFeedFilter.artists => projectItems(
        (item) => item is HomeRecommendationArtistItem,
      ),
    };
  }

  Widget _headerActionPill({
    Key? key,
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    return SizedBox.square(
      dimension: 35,
      child: Material(
        color: isDark
            ? visual.chipDark
            : theme.colorScheme.onSurface.withValues(alpha: 0.065),
        shape: const CircleBorder(),
        child: IconButton(
          key: key,
          tooltip: tooltip,
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          iconSize: 18,
          icon: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compactViewport = MediaQuery.sizeOf(context).width < 700;
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visualTheme = appVisualThemeFor(context);
    final history = ref.watch(historyProvider);
    final historyTracks = history.value ?? const <LocalTrack>[];
    final hasHistory = historyTracks.isNotEmpty;
    final recommendationsState = ref.watch(homeRecommendationsProvider);
    final personalizedReleasesState = ref.watch(personalizedReleasesProvider);
    final personalizedReleasesFeed =
        personalizedReleasesState.asData?.value ?? PersonalizedReleasesFeed.empty;
    final showReleasesInAll =
        _filter == _HomeFeedFilter.all && personalizedReleasesFeed.isNotEmpty;
    final showReleasesOnly = _filter == _HomeFeedFilter.releases;
    final tasteSections =
        ref.watch(tasteSeededHomeSectionsProvider).value ??
        const <HomeRecommendationSection>[];
    final baseRecommendations =
        (recommendationsState.value ?? const <HomeRecommendationSection>[])
            .where((section) => !_isHomeMixSection(section, strings))
            .toList(growable: false);
    final recommendations = tasteSections.isEmpty
        ? baseRecommendations
        : <HomeRecommendationSection>[
            ...tasteSections,
            ...baseRecommendations,
          ];
    final filteredRecommendations = _applyFilter(recommendations);
    final currentlyPlayingKey = ref.watch(
      playerControllerProvider.select((state) {
        final snap = state.value;
        final title = snap?.title?.trim() ?? '';
        final artist = snap?.artist?.trim() ?? '';
        if (title.isEmpty || artist.isEmpty) return '';
        return canonicalVisualTrackKey(title, artist);
      }),
    );
    final hasPersonalizedContinue = recommendations.any(
      (section) => section.isContinueListening,
    );
    final quickGridTracks = _dedupeQuickAccessTracks(
      historyTracks,
      columns: compactViewport ? 2 : 3,
      maxItems: 6,
    );
    final showQuickGrid =
        quickGridTracks.length >= 2 &&
        (_filter == _HomeFeedFilter.all || _filter == _HomeFeedFilter.recent);
    final showLegacyHistory =
        hasHistory &&
        !hasPersonalizedContinue &&
        (_filter == _HomeFeedFilter.all || _filter == _HomeFeedFilter.recent);
    final showEmptyFilteredState =
        !recommendationsState.isLoading &&
        _filter != _HomeFeedFilter.all &&
        _filter != _HomeFeedFilter.releases &&
        filteredRecommendations.isEmpty &&
        !showQuickGrid &&
        !showLegacyHistory;
    final localTrackIndex = ref.watch(localTrackIndexProvider);
    final libraryTracks =
        ref.watch(
          libraryTracksProvider.select((library) => library.asData?.value),
        ) ??
        const <LocalTrack>[];
    final showOfflineReadyBanner =
        !recommendationsState.isLoading &&
        recommendations.isEmpty &&
        libraryTracks.length >= 3 &&
        _filter == _HomeFeedFilter.all;
    final showLivingMixes =
        (_filter == _HomeFeedFilter.all ||
            _filter == _HomeFeedFilter.collections) &&
        (historyTracks.isNotEmpty ||
            libraryTracks.isNotEmpty ||
            recommendations.isNotEmpty);
    final userName = _resolveUserName();
    final firstName = userName?.trim().split(RegExp(r'\s+')).first;
    final now = DateTime.now();
    final greetingBase = strings.homeGreeting(hour: now.hour);
    final seasonalMode = ref.watch(
      settingsControllerProvider.select(
        (s) => s.value?.seasonalEffectMode ?? SeasonalEffectMode.auto,
      ),
    );
    final seasonalCountryCode = ref.watch(effectiveSeasonalCountryCodeProvider);
    final seasonalGreeting = seasonalMode == SeasonalEffectMode.off
        ? null
        : resolveSeasonalGreeting(
            now: now,
            countryCode: seasonalCountryCode,
            spanish: !strings.isEnglish,
            firstName: firstName,
          );
    final homeGreetingText =
        seasonalGreeting ??
        ((firstName != null && firstName.isNotEmpty)
            ? '$greetingBase, $firstName'
            : greetingBase);
    final userInitial = (userName != null && userName.trim().isNotEmpty)
        ? userName.trim()[0].toUpperCase()
        : 'I';
    final effectiveBrandAccent = visualTheme.primaryAccent;
    final activeCoverUrl = ref.watch(
      playerControllerProvider.select((player) => player.value?.thumbnailUrl),
    );
    final ambientCoverColor =
        activeCoverUrl != null && activeCoverUrl.trim().isNotEmpty
        ? ref.watch(artworkProgressColorProvider(activeCoverUrl)).value
        : null;
    final ambientGlowColor = ambientCoverColor ?? effectiveBrandAccent;
    final activeSeasonalTheme = ref.watch(activeSeasonalThemeProvider);

    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 220,
          child: IgnorePointer(
            child: AnimatedContainer(
              key: const ValueKey('home-ambient-top-glow'),
              duration: const Duration(milliseconds: 550),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.45, -1.15),
                  radius: 1.35,
                  colors: [
                    ambientGlowColor.withValues(alpha: isDark ? 0.14 : 0.07),
                    ambientGlowColor.withValues(alpha: isDark ? 0.04 : 0.02),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        RefreshIndicator(
          onRefresh: () => Future.wait<void>([
            ref.read(homeRecommendationsProvider.notifier).refresh(),
            ref
                .read(personalizedReleasesProvider.notifier)
                .refresh(forceNetwork: true),
          ]),
          child: ScrolledUnderTabFrame(
            surfaceKey: const ValueKey('home-tab-header-surface'),
            header: Row(
              children: [
                GestureDetector(
                  onTap: () => InutilAccountDialog.show(context),
                  child: UserProfileAvatar(
                    key: const ValueKey('home-header-user-avatar'),
                    size: 36,
                    initial: userInitial,
                    accentColor: effectiveBrandAccent,
                  ),
                ),
            const SizedBox(width: 10),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        key: const ValueKey('home-tab-title'),
                        'Inutix',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: appTabTitleStyle(context).copyWith(
                          fontSize: 21.5,
                          letterSpacing: -0.55,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6.5,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white : colors.onSurface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'MUSIC',
                      style: TextStyle(
                        color: isDark ? Colors.black : colors.surface,
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.45,
                        height: 1.0,
                      ),
                    ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            KeyedSubtree(
              key: InutixGuideAnchors.voiceSearchButton,
              child: AnimatedVoiceSearchButton(
                key: const ValueKey('home-voice-search-button'),
                tooltip: strings.choose(
                  'Escuchar canción o buscar por voz',
                  'Identify song or voice search',
                ),
                compact: true,
                accentColor: effectiveBrandAccent,
                onPressed: _openVoiceAndHumSearch,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.055)
                    : colors.onSurface.withValues(alpha: 0.045),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.09)
                      : colors.outlineVariant.withValues(alpha: 0.35),
                  width: 0.75,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KeyedSubtree(
                    key: InutixGuideAnchors.connectButton,
                    child: _headerActionPill(
                      tooltip: 'Dispositivos',
                      onPressed: () => InutilConnectSheet.show(context),
                      child: InutilIcon(
                        InutilGlyph.devices,
                        size: 16.5,
                        color: colors.onSurface.withValues(alpha: 0.90),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  const _HomeToolsHubButton(),
                  const SizedBox(width: 2),
                  KeyedSubtree(
                    key: InutixGuideAnchors.accountButton,
                    child: _headerActionPill(
                      key: const ValueKey('home-themes-studio-button'),
                      tooltip: strings.choose(
                        'Temas, formas y efectos',
                        'Themes, shapes & effects',
                      ),
                      onPressed: () => showInutixMiniPlayerStudioSheet(context),
                      child: Icon(
                        Icons.palette_outlined,
                        size: 16.5,
                        color: colors.onSurface.withValues(alpha: 0.90),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        // A compact viewport only needs a few shelves ahead. Retaining almost
        // another full screen of offstage artwork multiplies image/row work
        // while music is playing and the user scrolls through recommendations.
        scrollCacheExtent: compactViewport
            ? const ScrollCacheExtent.pixels(600)
            : const ScrollCacheExtent.pixels(900),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                appTabTitleHorizontalPadding,
                4,
                appTabTitleHorizontalPadding,
                10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      key: const ValueKey('home-greeting-title'),
                      homeGreetingText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: appTabTitleStyle(context).copyWith(
                        fontSize: 23.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.55,
                        height: 1.14,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _headerActionPill(
                    key: const ValueKey('home-greeting-refresh-button'),
                    tooltip: strings.refreshHomeRecommendations,
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      unawaited(
                        Future.wait<void>([
                          ref
                              .read(homeRecommendationsProvider.notifier)
                              .refresh(),
                          ref
                              .read(personalizedReleasesProvider.notifier)
                              .refresh(forceNetwork: true),
                        ]),
                      );
                    },
                    child: Icon(
                      Icons.refresh_rounded,
                      size: 18,
                      color: colors.onSurface.withValues(alpha: 0.84),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
              child: _HomeFilterPills(
                selected: _filter,
                strings: strings,
                onSelected: (next) {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = next);
                },
              ),
            ),
          ),
          if (showOfflineReadyBanner)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  appTabTitleHorizontalPadding,
                  0,
                  appTabTitleHorizontalPadding,
                  14,
                ),
                child: _HomeOfflineReadyBanner(
                  trackCount: libraryTracks.length,
                  strings: strings,
                  onPlayOffline: () {
                    HapticFeedback.selectionClick();
                    final playable = libraryTracks
                        .where((t) => t.filePath.trim().isNotEmpty)
                        .toList(growable: false);
                    if (playable.isEmpty) return;
                    final player = ref.read(playerControllerProvider.notifier);
                    player.setShuffleEnabled(true);
                    final start =
                        playable[math.Random().nextInt(playable.length)];
                    final playFuture = player.playLocal(
                      start,
                      queue: playable,
                      useNativeQueue: false,
                      queueSourceId: 'living-mix:offline',
                    );
                    if (!ref.read(listeningRoomServiceProvider).isGuest) {
                      widget.onOpenPlayer();
                    }
                    unawaited(playFuture);
                  },
                ),
              ),
            ),
          if (showQuickGrid)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _HomeQuickAccessGrid(
                  tracks: quickGridTracks,
                  onTrackSelected: (track) {
                    final playFuture = ref
                        .read(playerControllerProvider.notifier)
                        .playFromHistory(track, fallbackQueue: historyTracks);
                    if (!ref.read(listeningRoomServiceProvider).isGuest) {
                      widget.onOpenPlayer();
                    }
                    unawaited(playFuture);
                  },
                ),
              ),
            ),
          if (_filter == _HomeFeedFilter.all &&
              !AppPlatform.isFlutterTest &&
              (historyTracks.isNotEmpty || recommendations.isNotEmpty))
            SliverToBoxAdapter(
              child: HomeMiniCanvasShelf(
                historyTracks: historyTracks,
                recommendations: recommendations,
                currentlyPlayingKey: currentlyPlayingKey,
                onOpenPlayer: widget.onOpenPlayer,
              ),
            ),
          if (_filter == _HomeFeedFilter.all && !AppPlatform.isFlutterTest)
            const SliverToBoxAdapter(
              child: _HomeSocialHubStrip(),
            ),
          if (showLivingMixes)
            SliverToBoxAdapter(
              child: HomeLivingMixesShelf(
                historyTracks: historyTracks,
                libraryTracks: libraryTracks,
                recommendations: recommendations,
                onOpenPlayer: widget.onOpenPlayer,
              ),
            ),
          if (_filter == _HomeFeedFilter.all && !AppPlatform.isFlutterTest)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FreeHiResFlacRadioShelf(
                  onOpenPlayer: widget.onOpenPlayer,
                  isLight: !isDark,
                  accentColor: effectiveBrandAccent,
                ),
              ),
            ),
          if (showLegacyHistory && !showQuickGrid)
            SliverToBoxAdapter(
              child: _HomeRecentSection(
                history: history,
                strings: strings,
                onTrackSelected: (track, queue) {
                  final playFuture = ref
                      .read(playerControllerProvider.notifier)
                      .playFromHistory(track, fallbackQueue: queue);
                  if (!ref.read(listeningRoomServiceProvider).isGuest) {
                    widget.onOpenPlayer();
                  }
                  unawaited(playFuture);
                },
              ),
            ),
          if (showReleasesOnly)
            SliverToBoxAdapter(
              child: _HomePersonalizedReleasesSection(
                feed: personalizedReleasesFeed,
                isLoading: personalizedReleasesState.isLoading,
                gridMode: true,
                strings: strings,
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          if (showReleasesInAll && filteredRecommendations.isEmpty)
            SliverToBoxAdapter(
              child: _HomePersonalizedReleasesSection(
                feed: personalizedReleasesFeed,
                isLoading: false,
                gridMode: false,
                strings: strings,
                onSeeAll: () {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = _HomeFeedFilter.releases);
                },
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          if (recommendationsState.isLoading &&
              recommendations.isEmpty &&
              !showReleasesOnly)
            SliverToBoxAdapter(
              child: HomeLoadingContent(
                key: const ValueKey('home-loading-content'),
                label: strings.loadingHomeRecommendations,
              ),
            ),
          for (var sectionIndex = 0;
              sectionIndex < filteredRecommendations.length;
              sectionIndex++) ...[
            SliverToBoxAdapter(
              child: _HomeRemoteRecommendationSection(
                section: filteredRecommendations[sectionIndex],
                localTrackIndex: localTrackIndex,
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
            if (sectionIndex == 0 && showReleasesInAll)
              SliverToBoxAdapter(
                child: _HomePersonalizedReleasesSection(
                  feed: personalizedReleasesFeed,
                  isLoading: false,
                  gridMode: false,
                  strings: strings,
                  onSeeAll: () {
                    HapticFeedback.selectionClick();
                    setState(() => _filter = _HomeFeedFilter.releases);
                  },
                  onOpenPlayer: widget.onOpenPlayer,
                  onAddRemoteTracksToPlaylist:
                      widget.onAddRemoteTracksToPlaylist,
                ),
              ),
            if (_filter == _HomeFeedFilter.all &&
                sectionIndex == 0 &&
                !AppPlatform.isFlutterTest &&
                (historyTracks.isNotEmpty ||
                    filteredRecommendations[0].items.isNotEmpty))
              SliverToBoxAdapter(
                child: _HomeFeaturedHeroCard(
                  historyTracks: historyTracks,
                  firstSection: filteredRecommendations[0],
                  onOpenPlayer: widget.onOpenPlayer,
                ),
              ),
          ],
          if (showEmptyFilteredState)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 28,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.library_music_outlined,
                        size: 36,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.72),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        strings.choose(
                          'Aún no hay elementos en esta sección',
                          'Nothing in this section yet',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        strings.choose(
                          'Escucha un par de canciones más para llenar esta vista personalizada.',
                          'Listen to a few more tracks to populate this personalized view.',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.tonal(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setState(() => _filter = _HomeFeedFilter.all);
                        },
                        child: Text(strings.choose('Ver todo', 'Show all')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: SizedBox(
              key: const ValueKey('home-scroll-bottom-reserve'),
              height: math.max(96, widget.bottomContentPadding + 20),
            ),
          ),
        ],
      ),
        ),
        if (activeSeasonalTheme != ActiveSeasonalTheme.none)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 175,
            child: InutixSeasonalOverlay(
              key: const ValueKey('home-seasonal-header-overlay'),
              theme: activeSeasonalTheme,
              variant: SeasonalSurfaceVariant.homeHeader,
              countryCode: seasonalCountryCode,
            ),
          ),
      ],
    );
  }
}

/// Deduplicates local listening history by canonical `title|artist` identity
/// and trims to symmetrical rows (e.g. 2, 4, or 6 on 2-column mobile) just
/// like Spotify's top Quick Picks shortcut grid.
List<LocalTrack> _dedupeQuickAccessTracks(
  List<LocalTrack> historyTracks, {
  required int columns,
  int maxItems = 6,
}) {
  final unique = <LocalTrack>[];
  final seen = <String>{};
  for (final track in historyTracks) {
    final key = canonicalVisualTrackKey(track.title, track.artist);
    final dedupeKey = key.isNotEmpty ? key : track.id.trim();
    if (dedupeKey.isEmpty || !seen.add(dedupeKey)) continue;
    unique.add(track);
    if (unique.length >= maxItems) break;
  }
  if (unique.length < columns) return const <LocalTrack>[];
  final completeRowsCount = (unique.length ~/ columns) * columns;
  return unique.take(completeRowsCount).toList(growable: false);
}

class _HomeFilterPills extends StatelessWidget {
  const _HomeFilterPills({
    required this.selected,
    required this.strings,
    required this.onSelected,
  });

  final _HomeFeedFilter selected;
  final AppStrings strings;
  final ValueChanged<_HomeFeedFilter> onSelected;

  List<(_HomeFeedFilter, String)> _items() => <(_HomeFeedFilter, String)>[
    (_HomeFeedFilter.all, strings.choose('Todo', 'All')),
    (_HomeFeedFilter.releases, strings.choose('Estrenos', 'Releases')),
    (_HomeFeedFilter.recent, strings.choose('Recientes', 'Recent')),
    (
      _HomeFeedFilter.collections,
      strings.choose('Álbumes y Mixes', 'Albums & Mixes'),
    ),
    (_HomeFeedFilter.artists, strings.choose('Artistas', 'Artists')),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final chipRadius = appChipRadiusFor(context);
    final activePillColor = visual.primaryAccent;
    final activeTextColor = activePillColor.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final inactiveFill = isDark
        ? visual.chipDark
        : theme.colorScheme.surfaceContainerHighest;
    final inactiveText = isDark
        ? const Color(0xFFF2F2F5)
        : theme.colorScheme.onSurface;
    final items = _items();
    return SizedBox(
      height: 35,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (filter, label) = items[index];
          final active = filter == selected;
          return GestureDetector(
            key: ValueKey('home-filter-pill-${filter.name}'),
            onTap: () => onSelected(filter),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? activePillColor : inactiveFill,
                borderRadius: BorderRadius.circular(chipRadius),
                border: Border.all(
                  color: active
                      ? activePillColor
                      : isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.36,
                        ),
                  width: 0.85,
                ),
                boxShadow: active && isDark
                    ? [
                        BoxShadow(
                          color: activePillColor.withValues(alpha: 0.24),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13.0,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  letterSpacing: -0.1,
                  color: active ? activeTextColor : inactiveText,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Compact 1-tap header button replacing the former second chip row on Home
/// so music starts higher on screen (Spotify/Apple Music hierarchy) while
/// keeping Time Machine, Echo Memory, Algorithm Control, Listening Rooms, and
/// 1-tap Spotify playlist import immediately accessible.
class _HomeToolsHubButton extends ConsumerWidget {
  const _HomeToolsHubButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final algorithmControl = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.algorithmControl,
      ),
    );
    final activeRoomCode =
        ref.watch(
          listeningRoomStateProvider.select((s) => s.asData?.value?.code),
        ) ??
        ref.read(listeningRoomServiceProvider).room?.code;
    final isNoAlgorithm = algorithmControl?.algorithmDisabled == true;
    final hasActiveBadge = activeRoomCode != null || isNoAlgorithm;

    return KeyedSubtree(
      key: InutixGuideAnchors.timeMachineChip,
      child: SizedBox.square(
        dimension: 35,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: hasActiveBadge
                  ? visual.primaryAccent.withValues(alpha: 0.16)
                  : (isDark
                        ? visual.chipDark
                        : colors.onSurface.withValues(alpha: 0.065)),
              shape: const CircleBorder(),
              child: IconButton(
                key: const ValueKey('home-tools-hub-button'),
                tooltip: strings.choose(
                  'Explorar herramientas e importar',
                  'Tools & Spotify import',
                ),
                onPressed: () => _HomeToolsHubSheet.show(context, ref),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(
                  Icons.auto_awesome_mosaic_outlined,
                  color: hasActiveBadge
                      ? visual.primaryAccent
                      : colors.onSurface.withValues(alpha: 0.90),
                ),
              ),
            ),
            if (hasActiveBadge)
              Positioned(
                top: 2,
                right: 2,
                child: IgnorePointer(
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: visual.primaryAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HomeToolsHubSheet extends ConsumerWidget {
  const _HomeToolsHubSheet({required this.hostRef});

  final WidgetRef hostRef;

  static Future<void> show(BuildContext context, WidgetRef ref) {
    HapticFeedback.selectionClick();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _HomeToolsHubSheet(hostRef: ref),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';
    final algorithmControl = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.algorithmControl,
      ),
    );
    final activeRoomCode =
        ref.watch(
          listeningRoomStateProvider.select((s) => s.asData?.value?.code),
        ) ??
        ref.read(listeningRoomServiceProvider).room?.code;
    final isNoAlgorithm = algorithmControl?.algorithmDisabled == true;

    Widget tile({
      required String keyName,
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      bool highlighted = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: highlighted
              ? visual.primaryAccent.withValues(alpha: 0.14)
              : (isDark
                    ? visual.surfaceElevatedDark
                    : colors.surfaceContainerHighest.withValues(alpha: 0.65)),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(keyName),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: highlighted
                          ? visual.primaryAccent.withValues(alpha: 0.22)
                          : colors.onSurface.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      icon,
                      size: 20,
                      color: highlighted
                          ? visual.primaryAccent
                          : colors.onSurface,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? visual.surfaceDark : colors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurface.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                spanish ? 'Tu universo Inutix' : 'Your Inutix hub',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              tile(
                keyName: 'home-hub-spotify-import',
                icon: Icons.download_for_offline_rounded,
                title: spanish
                    ? 'Importar playlist de Spotify'
                    : 'Import Spotify playlist',
                subtitle: spanish
                    ? 'Pega el enlace público de una playlist o álbum y tráelo en segundos'
                    : 'Paste a public playlist or album link and import in seconds',
                highlighted: true,
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(showInutilSpotifyImportDialog(parentCtx, hostRef));
                },
              ),
              tile(
                keyName: 'home-tool-time-machine',
                icon: Icons.history_toggle_off_rounded,
                title: spanish ? 'Máquina del Tiempo' : 'Time Machine',
                subtitle: spanish
                    ? 'Revive lo que escuchabas en otras fechas y momentos'
                    : 'Revisit what you played on past dates',
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(TimeMachineSheet.show(parentCtx));
                },
              ),
              tile(
                keyName: 'home-tool-echo-memory',
                icon: Icons.auto_stories_rounded,
                title: 'Echo Memory',
                subtitle: spanish
                    ? 'Tus notas y recuerdos guardados en cada canción'
                    : 'Your personal notes and memories saved on tracks',
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(EchoMemoriesGallerySheet.show(parentCtx));
                },
              ),
              tile(
                keyName: 'home-tool-algorithm',
                icon: Icons.tune_rounded,
                title: isNoAlgorithm
                    ? (spanish ? 'Sin algoritmo (activo)' : 'No algorithm (on)')
                    : (spanish ? 'Control del algoritmo' : 'Algorithm control'),
                subtitle: spanish
                    ? 'Ajusta cuánto descubres o apaga recomendaciones'
                    : 'Tune discovery or switch off recommendations',
                highlighted: isNoAlgorithm,
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(AlgorithmControlSettingsView.showSheet(parentCtx));
                },
              ),
              tile(
                keyName: 'home-tool-listening-rooms',
                icon: Icons.groups_rounded,
                title: activeRoomCode != null
                    ? '${spanish ? 'Sala en vivo' : 'Live room'} · $activeRoomCode'
                    : (spanish ? 'Salas en vivo' : 'Listening Rooms'),
                subtitle: spanish
                    ? 'Escucha música sincronizada con amigos en tiempo real'
                    : 'Listen together with friends in real time',
                highlighted: activeRoomCode != null,
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(ListeningRoomSheet.show(parentCtx));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dedicated visual showcase for Inutix Music's social & memory differentiators
/// (Salas en vivo, Echo Memory, Máquina del Tiempo) — cleanly separated from
/// the top feed filters so each feature has its own clear home.
class _HomeSocialHubStrip extends ConsumerWidget {
  const _HomeSocialHubStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';
    final activeRoomCode =
        ref.watch(
          listeningRoomStateProvider.select((s) => s.asData?.value?.code),
        ) ??
        ref.read(listeningRoomServiceProvider).room?.code;

    final cards = <({
      String key,
      IconData icon,
      String title,
      String subtitle,
      Color accent,
      bool highlighted,
      VoidCallback onTap,
    })>[
      (
        key: 'home-social-rooms',
        icon: Icons.groups_rounded,
        title: activeRoomCode != null
            ? '${spanish ? 'Sala' : 'Room'} · $activeRoomCode'
            : (spanish ? 'Salas en vivo' : 'Listening Rooms'),
        subtitle: activeRoomCode != null
            ? (spanish ? 'Conectado ahora' : 'Live now')
            : (spanish ? 'Escucha en grupo' : 'Listen together'),
        accent: visual.primaryAccent,
        highlighted: activeRoomCode != null,
        onTap: () => unawaited(ListeningRoomSheet.show(context)),
      ),
      (
        key: 'home-social-echo-memory',
        icon: Icons.auto_stories_rounded,
        title: 'Echo Memory',
        subtitle: spanish ? 'Notas en tus temas' : 'Song memories',
        accent: const Color(0xFFE07A5F),
        highlighted: false,
        onTap: () => unawaited(EchoMemoriesGallerySheet.show(context)),
      ),
      (
        key: 'home-social-time-machine',
        icon: Icons.history_toggle_off_rounded,
        title: spanish ? 'Máquina del Tiempo' : 'Time Machine',
        subtitle: spanish ? 'Revive otras fechas' : 'Revisit past dates',
        accent: const Color(0xFF64B5F6),
        highlighted: false,
        onTap: () => unawaited(TimeMachineSheet.show(context)),
      ),
    ];

    return Padding(
      key: const ValueKey('home-social-hub-strip'),
      padding: const EdgeInsets.fromLTRB(0, 18, 0, 22),
      child: SizedBox(
        height: 76,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(
            horizontal: appTabTitleHorizontalPadding,
          ),
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, index) {
            final item = cards[index];
            final fill = isDark
                ? Color.alphaBlend(
                    item.accent.withValues(
                      alpha: item.highlighted ? 0.24 : 0.12,
                    ),
                    visual.surfaceDark,
                  )
                : theme.colorScheme.surfaceContainerLow;
            return Material(
              key: ValueKey(item.key),
              color: fill,
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: item.onTap,
                child: Container(
                  width: 198,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: item.highlighted
                          ? item.accent.withValues(alpha: 0.65)
                          : (isDark
                                ? Colors.white.withValues(alpha: 0.09)
                                : theme.colorScheme.outlineVariant.withValues(
                                    alpha: 0.35,
                                  )),
                      width: item.highlighted ? 1.2 : 0.85,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: item.accent.withValues(alpha: 0.20),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(item.icon, size: 19, color: item.accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.subtitle,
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
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.65,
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
    );
  }
}


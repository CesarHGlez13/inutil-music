import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/firebase/listening_room_service.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../core/widgets/horizontal_shelf_scroll_behavior.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../domain/entities/search_result.dart';
import '../../domain/entities/track_info.dart';
import '../providers/listening_room_providers.dart';
import '../providers/music_providers.dart';
import '../providers/track_selection_controller.dart';
import '../providers/player/related_radio_queue_extender.dart';
import '../widgets/search_input.dart';
import '../widgets/hum_search_sheet.dart';
import '../widgets/scrolled_under_tab_frame.dart';
import '../widgets/now_playing_equalizer.dart';
import '../widgets/source_image.dart';
import '../widgets/track_result_tile.dart';
import '../widgets/track_selection_toolbar.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../skins/apple_sf_icons.dart';
import '../skins/skin_data_bridge.dart';
import 'artist_profile_page.dart';
import 'remote_collection_detail_page.dart';
import 'search_browse_category_page.dart';

class SearchView extends ConsumerStatefulWidget {
  const SearchView({
    required this.onOpenPlayer,
    this.onAddToPlaylist,
    this.onBrowseCategorySelected,
    this.onOpenSettings,
    this.active = true,
    this.bottomContentPadding = 0,
    super.key,
  });

  static const _headingTransitionDuration = Duration(milliseconds: 220);

  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist? onAddToPlaylist;

  /// Overrides the default category-detail navigation when supplied.
  final ValueChanged<SearchBrowseCategory>? onBrowseCategorySelected;

  /// Opens the settings tab; wired by the skinned shell so the Apple-style
  /// avatar on the search heading keeps Ajustes reachable (the clone's tab
  /// bar has no settings tab).
  final VoidCallback? onOpenSettings;
  final bool active;
  final double bottomContentPadding;

  @override
  ConsumerState<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends ConsumerState<SearchView> {
  static const _suggestionDebounce = Duration(milliseconds: 300);
  static const _suggestionCacheCapacity = 24;

  bool _focusInputAfterClear = false;
  bool _searchInputFocused = false;
  String _draftQuery = '';
  int _selectedSuggestionIndex = 0;
  List<String> _suggestions = const <String>[];
  final Map<String, List<String>> _suggestionCache = <String, List<String>>{};
  Timer? _suggestionTimer;
  int _suggestionGeneration = 0;
  String? _browseCatalogLanguageCode;
  SearchBrowseCatalog? _retainedBrowseCatalog;

  @override
  void didUpdateWidget(covariant SearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _cancelPendingSuggestions();
      _searchInputFocused = false;
      _suggestions = const <String>[];
      _selectedSuggestionIndex = 0;
    }
  }

  @override
  void dispose() {
    _cancelPendingSuggestions();
    super.dispose();
  }

  void _cancelPendingSuggestions() {
    _suggestionTimer?.cancel();
    _suggestionTimer = null;
    _suggestionGeneration++;
  }

  void _handleInputFocusChanged(bool hasFocus, String text) {
    if (hasFocus) {
      _searchInputFocused = true;
      _handleDraftChanged(text);
      return;
    }
    _cancelPendingSuggestions();
    if (mounted) {
      setState(() {
        _searchInputFocused = false;
        _suggestions = const <String>[];
        _selectedSuggestionIndex = 0;
      });
    }
  }

  void _handleDraftChanged(String text) {
    _cancelPendingSuggestions();
    final query = text.trim();
    final cacheKey = query.toLowerCase();
    final cached = _suggestionCache[cacheKey];
    setState(() {
      _draftQuery = text;
      _suggestions = cached ?? const <String>[];
      _selectedSuggestionIndex = 0;
    });
    if (!widget.active ||
        !_searchInputFocused ||
        query.isEmpty ||
        cached != null) {
      return;
    }

    final generation = _suggestionGeneration;
    _suggestionTimer = Timer(_suggestionDebounce, () {
      unawaited(_loadSuggestions(query, cacheKey, generation));
    });
  }

  Future<void> _loadSuggestions(
    String query,
    String cacheKey,
    int generation,
  ) async {
    final suggestionsService = ref.read(youtubeMusicSearchSuggestionsProvider);
    if (suggestionsService == null) {
      return;
    }
    try {
      final suggestions = await suggestionsService.getSearchSuggestions(query);
      if (!mounted ||
          !widget.active ||
          !_searchInputFocused ||
          generation != _suggestionGeneration ||
          _draftQuery.trim().toLowerCase() != cacheKey) {
        return;
      }
      _suggestionCache.remove(cacheKey);
      _suggestionCache[cacheKey] = suggestions;
      while (_suggestionCache.length > _suggestionCacheCapacity) {
        _suggestionCache.remove(_suggestionCache.keys.first);
      }
      setState(() {
        _suggestions = suggestions;
        _selectedSuggestionIndex = 0;
      });
    } on Object {
      // The typed query remains selectable when suggestions are unavailable.
    }
  }

  void _submitSearch(String query) {
    _cancelPendingSuggestions();
    setState(() {
      _searchInputFocused = false;
      _draftQuery = query;
      _suggestions = const <String>[];
      _selectedSuggestionIndex = 0;
    });
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(ref.read(searchControllerProvider.notifier).submit(query));
  }

  void _clearSearch() {
    _cancelPendingSuggestions();
    setState(() {
      _focusInputAfterClear = true;
      _draftQuery = '';
      _suggestions = const <String>[];
      _selectedSuggestionIndex = 0;
    });
    ref.read(searchControllerProvider.notifier).clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focusInputAfterClear) {
        setState(() => _focusInputAfterClear = false);
      }
    });
  }

  Future<void> _playTrack(TrackInfo track) {
    final player = ref.read(playerControllerProvider.notifier);
    final service = ref.read(youtubeMusicSearchProvider);
    final link = const InutilTrackLinkCodec().tryFromTrack(track);
    if (service is! YouTubeMusicRelated || link == null) {
      return player.playRemote(track, queue: [track]);
    }
    final selected = RecommendationPlaybackItem(track: track);
    return player.playRecommendation(
      selected,
      queue: [selected],
      queueSourceId: 'search-radio:${link.videoId}',
      queueExtender: buildRelatedRadioQueueExtender(
        related: service as YouTubeMusicRelated,
        seedVideoId: link.videoId,
        initialQueue: [selected],
      ),
    );
  }

  Future<void> _handleHumSearch() async {
    final track = await showHumSearchSheet(context);
    if (track != null && mounted) {
      await _playTrack(track);
      widget.onOpenPlayer();
    }
  }

  void _selectBrowseCategory(SearchBrowseCategory category) {
    FocusManager.instance.primaryFocus?.unfocus();
    final callback = widget.onBrowseCategorySelected;
    if (callback != null) {
      callback(category);
      return;
    }

    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SearchBrowseCategoryPage(
          category: category,
          onOpenPlayer: widget.onOpenPlayer,
          onAddToPlaylist: widget.onAddToPlaylist,
        ),
      ),
    );
  }

  List<String> _visibleSuggestionsForDraft() {
    final query = _draftQuery.trim();
    if (query.isEmpty) return const <String>[];
    final visible = <String>[query];
    final seen = <String>{query.toLowerCase()};
    for (final suggestion in _suggestions) {
      final normalized = suggestion.trim();
      if (normalized.isEmpty || !seen.add(normalized.toLowerCase())) continue;
      visible.add(normalized);
      if (visible.length == 8) break;
    }
    return visible;
  }

  KeyEventResult _handleSuggestionKeyEvent(FocusNode node, KeyEvent event) {
    if (!_searchInputFocused || _draftQuery.trim().isEmpty) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final visible = _visibleSuggestionsForDraft();
    if (visible.isEmpty) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() {
        _selectedSuggestionIndex = (_selectedSuggestionIndex + 1).clamp(
          0,
          visible.length - 1,
        );
      });
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _selectedSuggestionIndex = (_selectedSuggestionIndex - 1).clamp(
          0,
          visible.length - 1,
        );
      });
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final index = _selectedSuggestionIndex.clamp(0, visible.length - 1);
      _submitSearch(visible[index]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(searchControllerProvider);
    final searchState = results.value ?? SearchState();
    final selection = ref.watch(
      trackSelectionProvider(searchTrackSelectionScope),
    );
    ref.listen(searchControllerProvider, (previous, next) {
      final before = previous?.value;
      final after = next.value;
      if (next.hasError ||
          before?.query != after?.query ||
          before?.selectedCategory != after?.selectedCategory) {
        selection.clear();
      } else if (after != null &&
          !after.isSelectedCategoryLoading &&
          after.hasSelectedPage) {
        selection.retainTracks(after.selectedTracks);
      }
    });
    final showSuggestions =
        !selection.active &&
        widget.active &&
        _searchInputFocused &&
        _draftQuery.trim().isNotEmpty;
    final visibleSuggestions = showSuggestions
        ? _visibleSuggestionsForDraft()
        : const <String>[];
    final strings = ref.watch(appStringsProvider);
    final languageCode = strings.appLanguage.code;
    if (_browseCatalogLanguageCode != languageCode) {
      _browseCatalogLanguageCode = languageCode;
      _retainedBrowseCatalog = null;
    }
    // Persistent tab slots remain mounted after their first visit. Avoid
    // starting discovery merely because an offstage Search widget exists;
    // the local cards are already enough until the tab is actually visible.
    final browseCatalog =
        widget.active && !searchState.hasQuery && !showSuggestions
        ? ref.watch(searchBrowseCatalogProvider)
        : null;
    final cachedBrowseCatalog =
        widget.active && !searchState.hasQuery && !showSuggestions
        ? ref.watch(searchBrowseCachedCatalogProvider)
        : null;
    // Losing the active subscription must not replace live cards with local
    // fallbacks during the outgoing fade. Keep their IDs, State and decoded
    // artwork until fresh data arrives; a locale change explicitly clears it.
    final freshBrowseCatalog = browseCatalog?.asData?.value;
    if (freshBrowseCatalog != null) {
      _retainedBrowseCatalog = freshBrowseCatalog;
    } else {
      _retainedBrowseCatalog ??= cachedBrowseCatalog?.asData?.value;
    }
    final activeBrowseCatalog = _retainedBrowseCatalog;
    final browseCategories =
        activeBrowseCatalog?.categories ??
        fallbackSearchBrowseCategories(strings);
    final isMobile = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    final showHeading = !isMobile || !searchState.hasQuery;
    final headingTransitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : SearchView._headingTransitionDuration;
    // Apple Music clone: with an empty query the native browse list is
    // replaced by the official colorful category grid, and the heading gains
    // the profile avatar that keeps Ajustes reachable. The heading itself
    // stays mounted under the clone (stable keys) so typing never recreates
    // the focused TextField.
    final interfaceSkin = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.interfaceTheme,
      ),
    );
    final appleSkin = interfaceSkin == AppInterfaceTheme.appleMusic;
    final waveSkin = interfaceSkin == AppInterfaceTheme.youtubeMusic;
    final appleGrid =
        appleSkin &&
        !searchState.hasQuery &&
        !showSuggestions &&
        !selection.active;
    final waveGrid =
        waveSkin &&
        !searchState.hasQuery &&
        !showSuggestions &&
        !selection.active;

    return ScrolledUnderTabFrame(
      surfaceKey: const ValueKey('search-tab-header-surface'),
      header: AnimatedSwitcher(
        key: const ValueKey('search-tab-heading-transition'),
        duration: headingTransitionDuration,
        reverseDuration: headingTransitionDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.centerLeft,
          children: <Widget>[...previousChildren, ?currentChild],
        ),
        child: selection.active
            ? TrackSelectionToolbar(
                key: const ValueKey('search-selection-header'),
                scope: searchTrackSelectionScope,
                tracks: searchState.selectedTracks,
                keyPrefix: 'search-selection',
              )
            : (showHeading && !waveSkin) || appleSkin
            ? Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        key: const ValueKey('search-tab-title'),
                        strings.searchTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: appleSkin
                            ? TextStyle(
                                color:
                                    Theme.brightnessOf(context) ==
                                        Brightness.dark
                                    ? Colors.white
                                    : const Color(0xFF000000),
                                fontSize: 34,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.6,
                              )
                            : Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                    ),
                    if (appleSkin && widget.onOpenSettings != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: AppleProfileAvatarButton(
                          initial: watchSkinUserInitial(ref),
                          size: 36,
                          onTap: () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            widget.onOpenSettings!();
                          },
                        ),
                      ),
                  ],
                ),
              )
            : SearchInput(
                key: const ValueKey('search-tab-search-input'),
                initialText: searchState.query,
                compact: true,
                requestFocusOnClear: false,
                autofocus: _focusInputAfterClear,
                hintText: strings.searchHint,
                tooltip: strings.search,
                clearTooltip: strings.clearSearch,
                onChanged: _handleDraftChanged,
                onFocusChanged: _handleInputFocusChanged,
                onKeyEvent: _handleSuggestionKeyEvent,
                onSubmitted: _submitSearch,
                onCleared: _clearSearch,
                onHumSearch: _handleHumSearch,
              ),
      ),
      scrollKey: const ValueKey('search-results-scroll'),
      scrollCacheExtent: const ScrollCacheExtent.pixels(800),
      slivers: [
        SliverToBoxAdapter(
          child: AnimatedPadding(
            key: const ValueKey('search-input-section-padding'),
            duration: headingTransitionDuration,
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.fromLTRB(
              0,
              showHeading ? appTabFirstSectionTopGap : 4,
              0,
              10,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (((showHeading && !waveSkin) || appleSkin) &&
                    !selection.active)
                  Padding(
                    key: const ValueKey('search-input-container'),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: SearchInput(
                      initialText: searchState.query,
                      autofocus: _focusInputAfterClear,
                      hintText: strings.searchHint,
                      tooltip: strings.search,
                      clearTooltip: strings.clearSearch,
                      onChanged: _handleDraftChanged,
                      onFocusChanged: _handleInputFocusChanged,
                      onKeyEvent: _handleSuggestionKeyEvent,
                      onSubmitted: _submitSearch,
                      onCleared: _clearSearch,
                      onHumSearch: _handleHumSearch,
                    ),
                  ),
                if (searchState.hasQuery &&
                    !showSuggestions &&
                    !selection.active) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: _SearchCategoryTabs(
                      categories: searchState.availableCategories,
                      selectedCategory: searchState.selectedCategory,
                      strings: strings,
                      onSelected: (category) => ref
                          .read(searchControllerProvider.notifier)
                          .selectCategory(category),
                    ),
                  ),
                ],
                if (searchState.fallbackOnly &&
                    !showSuggestions &&
                    !selection.active) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: _FallbackNotice(
                      message: searchState.primaryError == null
                          ? strings.searchInnerTubeVideoOnly
                          : strings.searchInnerTubeVideoFallback,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (!showSuggestions &&
            !searchState.hasQuery &&
            !results.hasError &&
            !appleGrid &&
            !waveGrid)
          SliverToBoxAdapter(
            child: Padding(
              key: const ValueKey('search-browse-heading'),
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
              child: Text(
                strings.searchBrowseAll,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: AppColors.contentTitleFor(context),
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        if (showSuggestions)
          _SearchSuggestionsSliver(
            visible: visibleSuggestions,
            selectedIndex: _selectedSuggestionIndex,
            onSelected: _submitSearch,
          )
        else if (appleGrid)
          _AppleBrowseGridSliver(
            categories: browseCategories,
            loadArtwork:
                widget.active &&
                activeBrowseCatalog?.usesLiveYouTubeMusicCategories == true,
            onSelected: _selectBrowseCategory,
          )
        else if (waveGrid)
          _WaveBrowseGridSliver(
            categories: browseCategories,
            onSelectedCategory: _selectBrowseCategory,
            onSelectedQuery: _submitSearch,
          )
        else
          _SearchResultsSliver(
            results: results,
            strings: strings,
            browseCategories: browseCategories,
            loadBrowseArtwork:
                widget.active &&
                activeBrowseCatalog?.usesLiveYouTubeMusicCategories == true,
            onBrowseCategorySelected: _selectBrowseCategory,
            onOpenPlayer: widget.onOpenPlayer,
            onAddToPlaylist: widget.onAddToPlaylist,
          ),
        SliverToBoxAdapter(
          child: SizedBox(
            key: const ValueKey('search-scroll-bottom-reserve'),
            height: widget.bottomContentPadding + 16,
          ),
        ),
      ],
    );
  }
}

class _SearchSuggestionsSliver extends StatelessWidget {
  const _SearchSuggestionsSliver({
    required this.visible,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> visible;
  final int selectedIndex;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        // A desktop pointer-down outside the field normally dismisses focus.
        // Keep suggestions in its tap region until the row's click completes.
        (context, index) => TextFieldTapRegion(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                key: ValueKey('search-suggestion-$index'),
                selected: index == selectedIndex,
                selectedTileColor: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: 0.14),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                leading: const Icon(Icons.search_rounded, size: 22),
                title: Text(
                  visible[index],
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: AppColors.contentTitleFor(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                trailing: const Icon(Icons.arrow_forward_rounded, size: 20),
                onTap: () => onSelected(visible[index]),
              ),
            ),
          ),
        ),
        childCount: visible.length,
      ),
    );
  }
}

class _SearchResultsSliver extends StatelessWidget {
  const _SearchResultsSliver({
    required this.results,
    required this.strings,
    required this.browseCategories,
    required this.loadBrowseArtwork,
    required this.onBrowseCategorySelected,
    required this.onOpenPlayer,
    required this.onAddToPlaylist,
  });

  final AsyncValue<SearchState> results;
  final AppStrings strings;
  final List<SearchBrowseCategory> browseCategories;
  final bool loadBrowseArtwork;
  final ValueChanged<SearchBrowseCategory> onBrowseCategorySelected;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist? onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    return results.when(
      data: (state) {
        if (!state.hasQuery) {
          return _SearchBrowseCategoriesSliver(
            categories: browseCategories,
            loadArtwork: loadBrowseArtwork,
            onSelected: onBrowseCategorySelected,
          );
        }
        return _SearchCategoryResultsSliver(
          state: state,
          strings: strings,
          onOpenPlayer: onOpenPlayer,
          onAddToPlaylist: onAddToPlaylist,
        );
      },
      loading: () => _SearchBrowseCategoriesSliver(
        categories: browseCategories,
        loadArtwork: loadBrowseArtwork,
        onSelected: onBrowseCategorySelected,
      ),
      error: (error, _) => SliverFillRemaining(
        hasScrollBody: false,
        child: _SearchEmptyState(
          icon: Icons.error_outline_rounded,
          title: strings.searchErrorTitle,
          subtitle: error.toString(),
        ),
      ),
    );
  }

  static IconData _emptyIcon(SearchCategory category) => switch (category) {
    SearchCategory.songs => Icons.music_note_rounded,
    SearchCategory.videos => Icons.smart_display_rounded,
    SearchCategory.albums => Icons.album_rounded,
    SearchCategory.artists => Icons.person_rounded,
  };

  static String _emptyMessage(AppStrings strings, SearchCategory category) =>
      switch (category) {
        SearchCategory.songs => strings.searchSongsEmpty,
        SearchCategory.videos => strings.searchVideosEmpty,
        SearchCategory.albums => strings.searchAlbumsEmpty,
        SearchCategory.artists => strings.searchArtistsEmpty,
      };
}

enum _SearchBrowsePattern { confetti, orbit, waves, equalizer, rays, mosaic }

enum _SearchBrowsePalette {
  pop(
    Color(0xFFD81B60),
    Color(0xFF6A1B9A),
    Color(0xFFFF80AB),
    _SearchBrowsePattern.confetti,
  ),
  party(
    Color(0xFFFF7A18),
    Color(0xFFB3264A),
    Color(0xFFFFD166),
    _SearchBrowsePattern.rays,
  ),
  tropical(
    Color(0xFF168B69),
    Color(0xFF07565F),
    Color(0xFFF7C948),
    _SearchBrowsePattern.waves,
  ),
  chill(
    Color(0xFF287BAE),
    Color(0xFF3949AB),
    Color(0xFF80DEEA),
    _SearchBrowsePattern.waves,
  ),
  romance(
    Color(0xFFEC407A),
    Color(0xFF7B1E48),
    Color(0xFFFFCDD2),
    _SearchBrowsePattern.orbit,
  ),
  electronic(
    Color(0xFF00ACC1),
    Color(0xFF512DA8),
    Color(0xFF84FFFF),
    _SearchBrowsePattern.equalizer,
  ),
  classical(
    Color(0xFFA86832),
    Color(0xFF51302A),
    Color(0xFFFFCC80),
    _SearchBrowsePattern.orbit,
  ),
  jazz(
    Color(0xFF536DFE),
    Color(0xFF1A237E),
    Color(0xFFFFD54F),
    _SearchBrowsePattern.confetti,
  ),
  rock(
    Color(0xFFD33F49),
    Color(0xFF3E1725),
    Color(0xFFFF8A80),
    _SearchBrowsePattern.rays,
  ),
  latin(
    Color(0xFFF4511E),
    Color(0xFFAD1457),
    Color(0xFFFFCC80),
    _SearchBrowsePattern.mosaic,
  ),
  street(
    Color(0xFF6750A4),
    Color(0xFF25233F),
    Color(0xFFB39DDB),
    _SearchBrowsePattern.equalizer,
  ),
  workout(
    Color(0xFF43A047),
    Color(0xFF00695C),
    Color(0xFFB2FF59),
    _SearchBrowsePattern.rays,
  ),
  focus(
    Color(0xFF546E7A),
    Color(0xFF263238),
    Color(0xFFB0BEC5),
    _SearchBrowsePattern.orbit,
  ),
  sleep(
    Color(0xFF5C6BC0),
    Color(0xFF20204A),
    Color(0xFF9FA8DA),
    _SearchBrowsePattern.orbit,
  ),
  travel(
    Color(0xFF00838F),
    Color(0xFF37474F),
    Color(0xFF80CBC4),
    _SearchBrowsePattern.waves,
  ),
  games(
    Color(0xFF7E57C2),
    Color(0xFF283593),
    Color(0xFF69F0AE),
    _SearchBrowsePattern.mosaic,
  ),
  family(
    Color(0xFFEC6F66),
    Color(0xFFF3A183),
    Color(0xFFFFF59D),
    _SearchBrowsePattern.confetti,
  ),
  rainy(
    Color(0xFF607D8B),
    Color(0xFF303F5B),
    Color(0xFF90CAF9),
    _SearchBrowsePattern.waves,
  ),
  happy(
    Color(0xFFF9A825),
    Color(0xFFEF6C00),
    Color(0xFFFFFF8D),
    _SearchBrowsePattern.confetti,
  ),
  nostalgia(
    Color(0xFF8D6E63),
    Color(0xFF4E342E),
    Color(0xFFFFAB91),
    _SearchBrowsePattern.orbit,
  ),
  nature(
    Color(0xFF43A047),
    Color(0xFF1B5E20),
    Color(0xFFA5D6A7),
    _SearchBrowsePattern.rays,
  ),
  world(
    Color(0xFF00897B),
    Color(0xFF01579B),
    Color(0xFF4DD0E1),
    _SearchBrowsePattern.orbit,
  ),
  neon(
    Color(0xFF8E24AA),
    Color(0xFF4527A0),
    Color(0xFFEA80FC),
    _SearchBrowsePattern.equalizer,
  ),
  ocean(
    Color(0xFF039BE5),
    Color(0xFF006064),
    Color(0xFF40C4FF),
    _SearchBrowsePattern.waves,
  );

  const _SearchBrowsePalette(
    this.startColor,
    this.endColor,
    this.highlightColor,
    this.pattern,
  );

  final Color startColor;
  final Color endColor;
  final Color highlightColor;
  final _SearchBrowsePattern pattern;
}

final class _SearchBrowseVisual {
  const _SearchBrowseVisual({
    required this.icon,
    required this.palette,
    required this.pattern,
  });

  final IconData icon;
  final _SearchBrowsePalette palette;
  final _SearchBrowsePattern pattern;

  Color get startColor => palette.startColor;
  Color get endColor => palette.endColor;
  Color get highlightColor => palette.highlightColor;

  static const _iconPool = <IconData>[
    Icons.music_note_rounded,
    Icons.celebration_rounded,
    Icons.wb_sunny_rounded,
    Icons.air_rounded,
    Icons.favorite_rounded,
    Icons.memory_rounded,
    Icons.piano_rounded,
    Icons.nightlife_rounded,
    Icons.electric_bolt_rounded,
    Icons.local_fire_department_rounded,
    Icons.mic_rounded,
    Icons.fitness_center_rounded,
    Icons.center_focus_strong_rounded,
    Icons.bedtime_rounded,
    Icons.directions_car_rounded,
    Icons.sports_esports_rounded,
    Icons.child_care_rounded,
    Icons.cloud_rounded,
    Icons.sentiment_very_satisfied_rounded,
    Icons.auto_awesome_rounded,
    Icons.history_rounded,
    Icons.landscape_rounded,
    Icons.restaurant_rounded,
    Icons.public_rounded,
    Icons.trending_up_rounded,
    Icons.headphones_rounded,
    Icons.album_rounded,
    Icons.queue_music_rounded,
    Icons.radio_rounded,
    Icons.library_music_rounded,
    Icons.music_video_rounded,
    Icons.audiotrack_rounded,
    Icons.graphic_eq_rounded,
    Icons.equalizer_rounded,
    Icons.speaker_rounded,
    Icons.explore_rounded,
    Icons.card_giftcard_rounded,
    Icons.directions_run_rounded,
  ];

  static List<_SearchBrowseVisual> forCategories(
    List<SearchBrowseCategory> categories,
  ) {
    final usedIconCodePoints = <int>{};
    return List<_SearchBrowseVisual>.generate(
      categories.length,
      (index) => forCategory(
        categories[index],
        position: index,
        usedIconCodePoints: usedIconCodePoints,
      ),
      growable: false,
    );
  }

  static _SearchBrowseVisual forCategory(
    SearchBrowseCategory category, {
    int position = 0,
    Set<int>? usedIconCodePoints,
  }) {
    final identity = _foldIdentity(
      '${category.id} ${category.title}'.toLowerCase(),
    );
    final palette = _paletteFor(identity);
    var icon = _iconFor(identity);
    if (usedIconCodePoints?.contains(icon.codePoint) ?? false) {
      final start = (_stableHash(identity) + position) % _iconPool.length;
      for (var offset = 0; offset < _iconPool.length; offset++) {
        final candidate = _iconPool[(start + offset) % _iconPool.length];
        if (!usedIconCodePoints!.contains(candidate.codePoint)) {
          icon = candidate;
          break;
        }
      }
    }
    usedIconCodePoints?.add(icon.codePoint);
    final patterns = _SearchBrowsePattern.values;
    final rotatedPattern =
        patterns[(palette.pattern.index + position) % patterns.length];
    return _SearchBrowseVisual(
      icon: icon,
      palette: palette,
      pattern: rotatedPattern,
    );
  }

  static IconData _iconFor(String identity) {
    if (_containsAny(identity, const [
      'navidad',
      'naviden',
      'christmas',
      'holiday',
    ])) {
      return Icons.card_giftcard_rounded;
    }
    if (_containsAny(identity, const ['party', 'fiesta', 'celebr'])) {
      return Icons.celebration_rounded;
    }
    if (_containsAny(identity, const ['reggae', 'island', 'caribbean'])) {
      return Icons.wb_sunny_rounded;
    }
    if (_containsAny(identity, const [
      'chill',
      'relax',
      'relaj',
      'ambient',
      'spa',
    ])) {
      return Icons.air_rounded;
    }
    if (_containsAny(identity, const ['love', 'amor', 'romance', 'romant'])) {
      return Icons.favorite_rounded;
    }
    if (_containsAny(identity, const ['electr', 'edm', 'techno', 'house'])) {
      return Icons.memory_rounded;
    }
    if (_containsAny(identity, const [
      'classic',
      'clasica',
      'piano',
      'orquest',
    ])) {
      return Icons.piano_rounded;
    }
    if (_containsAny(identity, const ['jazz', 'blues', 'soul'])) {
      return Icons.nightlife_rounded;
    }
    if (_containsAny(identity, const ['rock', 'metal', 'punk'])) {
      return Icons.electric_bolt_rounded;
    }
    if (_containsAny(identity, const ['latin', 'salsa', 'cumbia', 'bachata'])) {
      return Icons.local_fire_department_rounded;
    }
    if (_containsAny(identity, const ['hip', 'rap', 'r&b', 'urbano'])) {
      return Icons.mic_rounded;
    }
    if (_containsAny(identity, const [
      'workout',
      'fitness',
      'entrena',
      'gym',
      'exercise',
      'ejercicio',
      'deporte',
      'estado f',
      'running',
      'correr',
    ])) {
      return Icons.fitness_center_rounded;
    }
    if (_containsAny(identity, const ['energy', 'energia', 'energ', 'power'])) {
      return Icons.electric_bolt_rounded;
    }
    if (_containsAny(identity, const [
      'focus',
      'concentra',
      'study',
      'estudi',
    ])) {
      return Icons.center_focus_strong_rounded;
    }
    if (_containsAny(identity, const ['sleep', 'dormir', 'noche'])) {
      return Icons.bedtime_rounded;
    }
    if (_containsAny(identity, const [
      'commute',
      'driv',
      'viaje',
      'carretera',
      'road trip',
      'camino',
    ])) {
      return Icons.directions_car_rounded;
    }
    if (_containsAny(identity, const ['gaming', 'game', 'juego'])) {
      return Icons.sports_esports_rounded;
    }
    if (_containsAny(identity, const ['kid', 'family', 'nin', 'famil'])) {
      return Icons.child_care_rounded;
    }
    if (_containsAny(identity, const ['sad', 'triste', 'melancol', 'rain'])) {
      return Icons.cloud_rounded;
    }
    if (_containsAny(identity, const [
      'happy',
      'feel good',
      'feliz',
      'alegre',
      'sentirse bien',
      'buen an',
    ])) {
      return Icons.sentiment_very_satisfied_rounded;
    }
    if (_containsAny(identity, const [
      'decade',
      'retro',
      'oldies',
      'recuerdo',
    ])) {
      return Icons.history_rounded;
    }
    if (_containsAny(identity, const ['country', 'folk', 'campirano'])) {
      return Icons.landscape_rounded;
    }
    if (_containsAny(identity, const ['cook', 'comida', 'cocina'])) {
      return Icons.restaurant_rounded;
    }
    if (_containsAny(identity, const ['world', 'mundo', 'global'])) {
      return Icons.public_rounded;
    }
    if (_containsAny(identity, const ['pop', 'chart', 'hit', 'xito', 'top'])) {
      return Icons.music_note_rounded;
    }
    return _iconPool[_stableHash(identity) % _iconPool.length];
  }

  static _SearchBrowsePalette _paletteFor(String identity) {
    if (_containsAny(identity, const [
      'navidad',
      'naviden',
      'christmas',
      'holiday',
    ])) {
      return _SearchBrowsePalette.happy;
    }
    if (_containsAny(identity, const ['party', 'fiesta', 'celebr'])) {
      return _SearchBrowsePalette.party;
    }
    if (_containsAny(identity, const ['reggae', 'island', 'caribbean'])) {
      return _SearchBrowsePalette.tropical;
    }
    if (_containsAny(identity, const [
      'chill',
      'relax',
      'relaj',
      'ambient',
      'spa',
    ])) {
      return _SearchBrowsePalette.chill;
    }
    if (_containsAny(identity, const ['love', 'amor', 'romance', 'romant'])) {
      return _SearchBrowsePalette.romance;
    }
    if (_containsAny(identity, const ['electr', 'edm', 'techno', 'house'])) {
      return _SearchBrowsePalette.electronic;
    }
    if (_containsAny(identity, const [
      'classic',
      'clasica',
      'piano',
      'orquest',
    ])) {
      return _SearchBrowsePalette.classical;
    }
    if (_containsAny(identity, const ['jazz', 'blues', 'soul'])) {
      return _SearchBrowsePalette.jazz;
    }
    if (_containsAny(identity, const ['rock', 'metal', 'punk'])) {
      return _SearchBrowsePalette.rock;
    }
    if (_containsAny(identity, const ['latin', 'salsa', 'cumbia', 'bachata'])) {
      return _SearchBrowsePalette.latin;
    }
    if (_containsAny(identity, const ['hip', 'rap', 'r&b', 'urbano'])) {
      return _SearchBrowsePalette.street;
    }
    if (_containsAny(identity, const [
      'workout',
      'fitness',
      'entrena',
      'gym',
      'exercise',
      'ejercicio',
      'deporte',
      'estado f',
      'running',
      'correr',
    ])) {
      return _SearchBrowsePalette.workout;
    }
    if (_containsAny(identity, const ['energy', 'energia', 'energ', 'power'])) {
      return _SearchBrowsePalette.neon;
    }
    if (_containsAny(identity, const [
      'focus',
      'concentra',
      'study',
      'estudi',
    ])) {
      return _SearchBrowsePalette.focus;
    }
    if (_containsAny(identity, const ['sleep', 'dormir', 'noche'])) {
      return _SearchBrowsePalette.sleep;
    }
    if (_containsAny(identity, const [
      'commute',
      'driv',
      'viaje',
      'carretera',
      'road trip',
      'camino',
    ])) {
      return _SearchBrowsePalette.travel;
    }
    if (_containsAny(identity, const ['gaming', 'game', 'juego'])) {
      return _SearchBrowsePalette.games;
    }
    if (_containsAny(identity, const ['kid', 'family', 'nin', 'famil'])) {
      return _SearchBrowsePalette.family;
    }
    if (_containsAny(identity, const ['sad', 'triste', 'melancol', 'rain'])) {
      return _SearchBrowsePalette.rainy;
    }
    if (_containsAny(identity, const [
      'happy',
      'feel good',
      'feliz',
      'alegre',
      'sentirse bien',
      'buen an',
    ])) {
      return _SearchBrowsePalette.happy;
    }
    if (_containsAny(identity, const [
      'decade',
      'retro',
      'oldies',
      'recuerdo',
    ])) {
      return _SearchBrowsePalette.nostalgia;
    }
    if (_containsAny(identity, const ['country', 'folk', 'campirano'])) {
      return _SearchBrowsePalette.nature;
    }
    if (_containsAny(identity, const ['world', 'mundo', 'global'])) {
      return _SearchBrowsePalette.world;
    }
    if (_containsAny(identity, const ['pop', 'chart', 'hit', 'xito', 'top'])) {
      return _SearchBrowsePalette.pop;
    }
    return _SearchBrowsePalette.values[_stableHash(identity) %
        _SearchBrowsePalette.values.length];
  }

  static int _stableHash(String value) {
    var hash = 0;
    for (final rune in value.runes) {
      hash = 0x1fffffff & (hash * 31 + rune);
    }
    return hash;
  }

  static String _foldIdentity(String value) => value
      .replaceAll('\u00e1', 'a')
      .replaceAll('\u00e0', 'a')
      .replaceAll('\u00e4', 'a')
      .replaceAll('\u00e9', 'e')
      .replaceAll('\u00e8', 'e')
      .replaceAll('\u00eb', 'e')
      .replaceAll('\u00ed', 'i')
      .replaceAll('\u00ec', 'i')
      .replaceAll('\u00ef', 'i')
      .replaceAll('\u00f3', 'o')
      .replaceAll('\u00f2', 'o')
      .replaceAll('\u00f6', 'o')
      .replaceAll('\u00fa', 'u')
      .replaceAll('\u00f9', 'u')
      .replaceAll('\u00fc', 'u')
      .replaceAll('\u00f1', 'n');

  static bool _containsAny(String value, List<String> candidates) =>
      candidates.any(value.contains);
}

class _SearchBrowseCategoriesSliver extends StatelessWidget {
  const _SearchBrowseCategoriesSliver({
    required this.categories,
    required this.loadArtwork,
    required this.onSelected,
  });

  final List<SearchBrowseCategory> categories;
  final bool loadArtwork;
  final ValueChanged<SearchBrowseCategory> onSelected;

  static bool _isOffSeasonCategory(
    SearchBrowseCategory category,
    DateTime now,
  ) {
    final lower = '${category.id} ${category.title}'.toLowerCase();
    if ((lower.contains('hanukkah') ||
            lower.contains('navidad') ||
            lower.contains('christmas') ||
            lower.contains('villancic')) &&
        now.month != DateTime.december) {
      return true;
    }
    if (lower.contains('halloween') && now.month != DateTime.october) {
      return true;
    }
    if ((lower.contains('valentine') || lower.contains('san valent')) &&
        now.month != DateTime.february) {
      return true;
    }
    return false;
  }

  static bool _isSeasonalCategory(SearchBrowseCategory category) {
    final lower = '${category.id} ${category.title}'.toLowerCase();
    return lower.contains('hanukkah') ||
        lower.contains('navidad') ||
        lower.contains('christmas') ||
        lower.contains('holiday') ||
        lower.contains('festiv') ||
        lower.contains('halloween') ||
        lower.contains('valentine') ||
        lower.contains('san valent');
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final filtered = categories
        .where((c) => !_isOffSeasonCategory(c, now))
        .toList(growable: false);
    final effectiveCategories = filtered.isEmpty ? categories : filtered;
    // Keep everyday moods (Workout, Focus, Party, Pop, Chill) ahead of
    // seasonal tiles so Explorar stays useful year-round.
    final orderedCategories = <SearchBrowseCategory>[
      ...effectiveCategories.where((c) => !_isSeasonalCategory(c)),
      ...effectiveCategories.where(_isSeasonalCategory),
    ];
    final textScaler = MediaQuery.textScalerOf(context);
    final cardExtent = (textScaler.scale(20) * 2 + 28)
        .clamp(96.0, 220.0)
        .toDouble();
    final visuals = _SearchBrowseVisual.forCategories(orderedCategories);

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 18),
      sliver: SliverGrid(
        key: const ValueKey('search-browse-grid'),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisExtent: cardExtent,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final category = orderedCategories[index];
          return _SearchBrowseCategoryCard(
            key: ValueKey('search-browse-card-${category.id}'),
            category: category,
            loadArtwork: loadArtwork,
            visual: visuals[index],
            onTap: () => onSelected(category),
          );
        }, childCount: orderedCategories.length),
      ),
    );
  }
}

class _SearchBrowseCategoryCard extends ConsumerStatefulWidget {
  const _SearchBrowseCategoryCard({
    required this.category,
    required this.loadArtwork,
    required this.visual,
    required this.onTap,
    super.key,
  });

  final SearchBrowseCategory category;
  final bool loadArtwork;
  final _SearchBrowseVisual visual;
  final VoidCallback onTap;

  @override
  ConsumerState<_SearchBrowseCategoryCard> createState() =>
      _SearchBrowseCategoryCardState();
}

class _SearchBrowseCategoryCardState
    extends ConsumerState<_SearchBrowseCategoryCard> {
  ScrollPosition? _scrollPosition;
  bool _visible = false;
  bool _visibilityCheckPending = false;
  bool _cacheLookupStarted = false;
  String? _artwork;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _scrollPosition) {
      _scrollPosition?.removeListener(_checkVisibilityAfterLayout);
      _scrollPosition = position;
      position?.addListener(_checkVisibilityAfterLayout);
    }
    _checkVisibilityAfterLayout();
  }

  @override
  void didUpdateWidget(covariant _SearchBrowseCategoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category) {
      _artwork = null;
      _cacheLookupStarted = false;
    }
    _checkVisibilityAfterLayout();
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_checkVisibilityAfterLayout);
    super.dispose();
  }

  void _checkVisibilityAfterLayout() {
    if (_visibilityCheckPending) return;
    _visibilityCheckPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckPending = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final bounds = MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
      final visible = bounds.overlaps(Offset.zero & MediaQuery.sizeOf(context));
      if (_visible != visible) setState(() => _visible = visible);
    });
  }

  void _scheduleCachedArtworkRestore() {
    if (_cacheLookupStarted) return;
    _cacheLookupStarted = true;
    final categoryId = widget.category.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_restoreCachedArtwork(categoryId));
    });
  }

  Future<void> _restoreCachedArtwork(String categoryId) async {
    final cached = await ref
        .read(searchBrowseCategoryArtworkCacheProvider)
        .read(categoryId);
    if (!mounted || cached == null || _artwork != null) return;
    setState(() => _artwork = cached);
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final visual = widget.visual;
    final canLoad =
        widget.loadArtwork &&
        category.target != null &&
        _visible &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    if (canLoad) {
      _artwork =
          ref
              .watch(searchBrowseCategoryArtworkProvider(category))
              .asData
              ?.value ??
          _artwork;
      if (_artwork == null) _scheduleCachedArtworkRestore();
    }
    final showPlaceholderIcon =
        _artwork == null && MediaQuery.textScalerOf(context).scale(20) <= 30;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visualTheme = appVisualThemeFor(context);
    final baseSurface = isDark
        ? visualTheme.surfaceDark
        : colors.surfaceContainerLow;
    final borderColor = colors.outlineVariant.withValues(
      alpha: isDark ? 0.24 : 0.42,
    );
    final titleColor = isDark ? Colors.white : colors.onSurface;
    const radius = BorderRadius.all(Radius.circular(18));

    final tintedStart =
        Color.lerp(baseSurface, visual.startColor, isDark ? 0.56 : 0.24) ??
        visual.startColor;
    final tintedEnd =
        Color.lerp(baseSurface, visual.endColor, isDark ? 0.34 : 0.14) ??
        baseSurface;
    final cardBorder =
        Color.lerp(borderColor, visual.startColor, isDark ? 0.42 : 0.35) ??
        borderColor;

    return Semantics(
      button: true,
      label: category.title,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Ink(
          key: ValueKey('search-browse-surface-${category.id}'),
          decoration: BoxDecoration(
            color: tintedStart,
            borderRadius: radius,
            border: Border.all(color: cardBorder, width: 1),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tintedStart, tintedEnd],
            ),
          ),
          child: InkWell(
            key: ValueKey('search-browse-action-${category.id}'),
            borderRadius: radius,
            onTap: widget.onTap,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (_artwork != null) ...[
                  Positioned.fill(
                    child: IgnorePointer(
                      child: SourceImage(
                        key: ValueKey('search-browse-cover-${category.id}'),
                        source: _artwork,
                        opacity: isDark ? 0.46 : 0.34,
                        cacheWidth: 384,
                        fallback: const SizedBox.shrink(),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            colors: [
                              tintedStart.withValues(
                                alpha: isDark ? 0.92 : 0.90,
                              ),
                              tintedStart.withValues(
                                alpha: isDark ? 0.70 : 0.66,
                              ),
                              tintedEnd.withValues(
                                alpha: isDark ? 0.32 : 0.24,
                              ),
                            ],
                            stops: const [0.0, 0.56, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: ValueKey('search-browse-pattern-${category.id}'),
                      painter: _SearchBrowsePatternPainter(
                        pattern: visual.pattern,
                        color: isDark
                            ? visual.startColor.withValues(alpha: 0.45)
                            : visual.startColor.withValues(alpha: 0.48),
                      ),
                    ),
                  ),
                ),
                if (showPlaceholderIcon)
                  PositionedDirectional(
                    end: 10,
                    bottom: 10,
                    child: Transform.rotate(
                      angle: -0.10,
                      child: Container(
                        key: ValueKey('search-browse-art-${category.id}'),
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : colors.surfaceContainerHighest,
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.14)
                                : borderColor,
                          ),
                        ),
                        child: Icon(
                          visual.icon,
                          key: ValueKey('search-browse-icon-${category.id}'),
                          size: 24,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.88)
                              : colors.onSurface.withValues(alpha: 0.84),
                        ),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: Padding(
                    key: ValueKey('search-browse-title-padding-${category.id}'),
                    padding: EdgeInsetsDirectional.fromSTEB(
                      14,
                      14,
                      showPlaceholderIcon ? 58 : 14,
                      14,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.topStart,
                      child: Text(
                        key: ValueKey('search-browse-title-${category.id}'),
                        category.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: titleColor,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          height: 1.12,
                          shadows: isDark
                              ? const [
                                  Shadow(
                                    color: Color(0xB8000000),
                                    blurRadius: 10,
                                    offset: Offset(0, 1),
                                  ),
                                ]
                              : null,
                        ),
                      ),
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
}

final class _SearchBrowsePatternPainter extends CustomPainter {
  const _SearchBrowsePatternPainter({
    required this.pattern,
    required this.color,
  });

  final _SearchBrowsePattern pattern;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final fill = Paint()
      ..color = color.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill;

    switch (pattern) {
      case _SearchBrowsePattern.confetti:
        final marks = <Offset>[
          Offset(size.width * 0.55, size.height * 0.19),
          Offset(size.width * 0.72, size.height * 0.30),
          Offset(size.width * 0.88, size.height * 0.15),
          Offset(size.width * 0.63, size.height * 0.53),
          Offset(size.width * 0.83, size.height * 0.63),
        ];
        for (var index = 0; index < marks.length; index++) {
          final mark = marks[index];
          if (index.isEven) {
            canvas.drawCircle(mark, index == 0 ? 4.2 : 2.8, fill);
          } else {
            canvas.drawLine(
              mark - const Offset(3, 5),
              mark + const Offset(3, 5),
              stroke,
            );
          }
        }
        break;
      case _SearchBrowsePattern.orbit:
        final center = Offset(size.width * 0.88, size.height * 0.76);
        canvas.drawCircle(center, size.shortestSide * 0.33, stroke);
        canvas.drawCircle(center, size.shortestSide * 0.48, stroke);
        canvas.drawCircle(
          center.translate(-size.shortestSide * 0.29, -4),
          3.6,
          fill,
        );
        break;
      case _SearchBrowsePattern.waves:
        for (var row = 0; row < 3; row++) {
          final y = size.height * (0.40 + row * 0.14);
          final path = Path()
            ..moveTo(size.width * 0.42, y)
            ..cubicTo(
              size.width * 0.57,
              y - 10,
              size.width * 0.67,
              y + 10,
              size.width * 0.82,
              y,
            )
            ..cubicTo(
              size.width * 0.90,
              y - 5,
              size.width * 0.96,
              y - 4,
              size.width,
              y,
            );
          canvas.drawPath(path, stroke);
        }
        break;
      case _SearchBrowsePattern.equalizer:
        const heights = <double>[0.18, 0.38, 0.25, 0.52, 0.31, 0.44];
        final barWidth = (size.width * 0.38 / heights.length)
            .clamp(3.0, 8.0)
            .toDouble();
        for (var index = 0; index < heights.length; index++) {
          final left = size.width * 0.58 + index * (barWidth + 4);
          final barHeight = size.height * heights[index];
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(left, size.height - barHeight, barWidth, barHeight),
              const Radius.circular(3),
            ),
            fill,
          );
        }
        break;
      case _SearchBrowsePattern.rays:
        final origin = Offset(size.width * 0.88, size.height * 0.82);
        final destinations = <Offset>[
          Offset(size.width * 0.45, 0),
          Offset(size.width * 0.64, 0),
          Offset(size.width * 0.83, 0),
          Offset(size.width, size.height * 0.08),
          Offset(size.width, size.height * 0.38),
        ];
        for (final destination in destinations) {
          canvas.drawLine(origin, destination, stroke);
        }
        canvas.drawCircle(origin, size.shortestSide * 0.23, fill);
        break;
      case _SearchBrowsePattern.mosaic:
        final tilePaint = Paint()
          ..color = color.withValues(alpha: 0.12)
          ..style = PaintingStyle.fill;
        canvas.save();
        canvas.translate(size.width * 0.67, size.height * 0.10);
        canvas.rotate(-0.22);
        for (var row = 0; row < 3; row++) {
          for (var column = 0; column < 3; column++) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(column * 22, row * 22, 16, 16),
                const Radius.circular(4),
              ),
              tilePaint,
            );
          }
        }
        canvas.restore();
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _SearchBrowsePatternPainter oldDelegate) =>
      pattern != oldDelegate.pattern || color != oldDelegate.color;
}

class _SearchCategoryResultsSliver extends StatefulWidget {
  const _SearchCategoryResultsSliver({
    required this.state,
    required this.strings,
    required this.onOpenPlayer,
    required this.onAddToPlaylist,
  });

  static const _transitionDuration = Duration(milliseconds: 240);

  final SearchState state;
  final AppStrings strings;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist? onAddToPlaylist;

  @override
  State<_SearchCategoryResultsSliver> createState() =>
      _SearchCategoryResultsSliverState();
}

class _SearchCategoryResultsSliverState
    extends State<_SearchCategoryResultsSliver> {
  int _direction = 1;

  @override
  void didUpdateWidget(covariant _SearchCategoryResultsSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.state.selectedCategory.index;
    final next = widget.state.selectedCategory.index;
    if (previous != next) {
      _direction = next > previous ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final selectedCategory = widget.state.selectedCategory;
    final selectedKey = ValueKey(
      'search-category-results-${selectedCategory.name}',
    );

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 18),
      sliver: SliverToBoxAdapter(
        child: AnimatedSwitcher(
          key: const ValueKey('search-results-switcher'),
          duration: disableAnimations
              ? Duration.zero
              : _SearchCategoryResultsSliver._transitionDuration,
          reverseDuration: disableAnimations
              ? Duration.zero
              : _SearchCategoryResultsSliver._transitionDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.topCenter,
            children: <Widget>[...previousChildren, ?currentChild],
          ),
          transitionBuilder: (child, animation) {
            final incoming = child.key == selectedKey;
            final horizontalOffset = incoming
                ? 0.045 * _direction
                : -0.03 * _direction;
            return ClipRect(
              child: FadeTransition(
                opacity: Tween<double>(begin: 0.35, end: 1).animate(animation),
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(horizontalOffset, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
            );
          },
          // The key changes only with the selected category. Loading a page,
          // refreshing it, or updating its bounded results therefore does not
          // replay the tab transition or disturb the outer scroll position.
          child: KeyedSubtree(
            key: selectedKey,
            child: _SearchCategoryResultsBody(
              state: widget.state,
              strings: widget.strings,
              onOpenPlayer: widget.onOpenPlayer,
              onAddToPlaylist: widget.onAddToPlaylist,
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchCategoryResultsBody extends ConsumerWidget {
  const _SearchCategoryResultsBody({
    required this.state,
    required this.strings,
    required this.onOpenPlayer,
    required this.onAddToPlaylist,
  });

  final SearchState state;
  final AppStrings strings;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist? onAddToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.isSelectedCategoryLoading || !state.hasSelectedPage) {
      return SizedBox(
        height: _minimumBodyHeight(context),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final page = state.selectedPage!;
    if (page.isEmpty) {
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: _minimumBodyHeight(context)),
        child: _SearchEmptyState(
          icon: _SearchResultsSliver._emptyIcon(state.selectedCategory),
          title: _categoryLabel(strings, state.selectedCategory),
          subtitle: _SearchResultsSliver._emptyMessage(
            strings,
            state.selectedCategory,
          ),
        ),
      );
    }

    if (state.selectedCategory == SearchCategory.albums) {
      return Column(
        children: [
          for (var index = 0; index < page.albums.length; index++) ...[
            _AlbumResultTile(
              key: ValueKey('search-album-${page.albums[index].browseId}'),
              album: page.albums[index],
              strings: strings,
              onOpenPlayer: onOpenPlayer,
              onAddToPlaylist: onAddToPlaylist,
            ),
            if (index < page.albums.length - 1)
              const SizedBox(height: appTrackRowGap),
          ],
        ],
      );
    }

    if (state.selectedCategory == SearchCategory.artists) {
      return _ArtistResultsGrid(
        artists: page.artists,
        strings: strings,
        onOpenPlayer: onOpenPlayer,
      );
    }

    final tracks = page.tracks;
    final showTopResultHero =
        state.selectedCategory == SearchCategory.songs && tracks.isNotEmpty;
    final listStartIndex = showTopResultHero ? 1 : 0;

    // Search pages are deliberately bounded, so keeping their rows mounted
    // makes the cross-fade stable and avoids decoding thumbnails repeatedly.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTopResultHero) ...[
          _SearchTopResultHeroCard(
            key: ValueKey(
              'search-result-${tracks[0].id.isNotEmpty ? tracks[0].id : tracks[0].url}',
            ),
            track: tracks[0],
            strings: strings,
            selectionScope: searchTrackSelectionScope,
            onPlay: () {
              unawaited(_playSearchResult(ref, tracks[0]));
              onOpenPlayer();
            },
          ),
          if (tracks.length > 1) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                strings.choose('Más canciones', 'More songs'),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ],
        for (var index = listStartIndex; index < tracks.length; index++) ...[
          TrackResultTile(
            key: ValueKey(
              'search-result-${tracks[index].id.isNotEmpty ? tracks[index].id : tracks[index].url}',
            ),
            track: tracks[index],
            selectionScope: searchTrackSelectionScope,
            onPlayTrack: (track) => _playSearchResult(ref, track),
            preferCatalogArtwork:
                state.selectedCategory != SearchCategory.videos,
            onOpenPlayer: onOpenPlayer,
          ),
          if (index < tracks.length - 1) const SizedBox(height: appTrackRowGap),
        ],
      ],
    );
  }

  Future<void> _playSearchResult(WidgetRef ref, TrackInfo track) {
    final player = ref.read(playerControllerProvider.notifier);
    final service = ref.read(youtubeMusicSearchProvider);
    final link = const InutilTrackLinkCodec().tryFromTrack(track);
    if (service is! YouTubeMusicRelated || link == null) {
      // A provider without watch-next support must never fall back to the
      // unrelated list of search hits.
      return player.playRemote(track, queue: [track]);
    }
    final selected = RecommendationPlaybackItem(track: track);
    return player.playRecommendation(
      selected,
      queue: [selected],
      queueSourceId: 'search-radio:${link.videoId}',
      queueExtender: buildRelatedRadioQueueExtender(
        related: service as YouTubeMusicRelated,
        seedVideoId: link.videoId,
        initialQueue: [selected],
      ),
    );
  }

  double _minimumBodyHeight(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.48).clamp(220.0, 480.0);
}

class _SearchTopResultHeroCard extends ConsumerWidget {
  const _SearchTopResultHeroCard({
    super.key,
    required this.track,
    required this.strings,
    required this.onPlay,
    this.selectionScope,
  });

  final TrackInfo track;
  final AppStrings strings;
  final VoidCallback onPlay;
  final Object? selectionScope;

  Future<void> _addToRoomQueue(BuildContext context, WidgetRef ref) async {
    HapticFeedback.mediumImpact();
    final roomService = ref.read(listeningRoomServiceProvider);
    final ok = await roomService.addToQueue(
      ListeningRoomTrack.fromTrackInfo(track),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          content: Text(
            ok
                ? strings.choose(
                    '«${track.title}» añadida a la cola de la sala',
                    '«${track.title}» added to room queue',
                  )
                : strings.choose(
                    'No se pudo añadir «${track.title}» a la sala',
                    'Could not add «${track.title}» to room queue',
                  ),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final isAppleSkin =
        appInterfaceThemeFor(context) == AppInterfaceTheme.appleMusic;
    final activeTrackId = ref.watch(
      playerControllerProvider.select((p) => p.value?.trackId),
    );
    final canQueueToRoom = ref.watch(listeningRoomCanQueueProvider);
    final scope = selectionScope;
    final selection = scope == null
        ? null
        : ref.watch(trackSelectionProvider(scope));
    final selecting = selection?.active == true;
    final selected = selection?.contains(track) == true;
    final isCurrent =
        activeTrackId != null &&
        activeTrackId.isNotEmpty &&
        (activeTrackId == track.id || activeTrackId == track.url);
    final baseSurfaceColor = isAppleSkin
        ? (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7))
        : (isDark ? visual.surfaceDark : colors.surfaceContainerLow);
    final surfaceColor = selected
        ? Color.alphaBlend(
            colors.primary.withValues(alpha: 0.14),
            baseSurfaceColor,
          )
        : baseSurfaceColor;
    final borderColor = selected
        ? colors.primary.withValues(alpha: 0.65)
        : isAppleSkin
        ? (isDark ? Colors.white : Colors.black).withValues(
            alpha: isCurrent ? 0.28 : 0.08,
          )
        : (isCurrent
              ? visual.primaryAccent.withValues(alpha: 0.65)
              : colors.outlineVariant.withValues(alpha: isDark ? 0.28 : 0.45));
    final playBg = visual.primaryAccent;
    final playFg = playBg.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final durationText = track.duration != null
        ? formatDuration(track.duration!)
        : null;
    final subtitle = [
      track.artist.trim(),
      if (durationText != null && durationText.isNotEmpty) durationText,
    ].where((s) => s.isNotEmpty).join(' · ');
    final identity = track.id.trim().isNotEmpty ? track.id : track.url;
    final borderRadius = BorderRadius.circular(20);

    final card = Material(
      key: const ValueKey('search-top-result-card'),
      color: surfaceColor,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('track-result-surface-$identity'),
        onLongPress: selection == null || selection.busy
            ? null
            : () {
                FocusManager.instance.primaryFocus?.unfocus();
                selection.select(track);
              },
        onTap: selecting
            ? selection!.busy
                  ? null
                  : () => selection.toggle(track)
            : onPlay,
        borderRadius: borderRadius,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            children: [
              if (selecting) ...[
                Checkbox(
                  key: ValueKey('track-result-selection-$identity'),
                  value: selected,
                  onChanged: selection!.busy
                      ? null
                      : (_) => selection.toggle(track),
                ),
                const SizedBox(width: 4),
              ],
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox.square(
                  dimension: 74,
                  child: SourceImage(
                    source: track.catalogThumbnailUrl ?? track.thumbnailUrl,
                    fallbackSource: track.thumbnailUrl,
                    fit: BoxFit.cover,
                    cacheWidth: 256,
                    fallback: Container(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : colors.surfaceContainerHighest,
                      child: const Icon(Icons.music_note_rounded, size: 30),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      strings.choose('MEJOR RESULTADO', 'TOP RESULT'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: AppColors.contentTitleFor(context),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (canQueueToRoom) ...[
                Tooltip(
                  message: strings.choose(
                    'Añadir a la cola de la sala',
                    'Add to room queue',
                  ),
                  child: Material(
                    color: colors.primary.withValues(alpha: 0.16),
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey(
                        'search-top-result-room-queue-button',
                      ),
                      onTap: () => unawaited(_addToRoomQueue(context, ref)),
                      child: SizedBox.square(
                        dimension: 40,
                        child: Icon(
                          Icons.playlist_add_rounded,
                          color: colors.primary,
                          size: 22,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (!isAppleSkin)
                Material(
                  color: playBg,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onPlay,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: playFg,
                        size: 26,
                      ),
                    ),
                  ),
                ),
              TrackResultActionMenu(
                key: ValueKey('search-top-result-menu-$identity'),
                track: track,
                strings: strings,
              ),
            ],
          ),
        ),
      ),
    );

    if (!AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)) {
      return card;
    }

    return Dismissible(
      key: ValueKey('search-top-result-swipe-queue-$identity'),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: 0.25},
      confirmDismiss: (_) async {
        if (canQueueToRoom) {
          await _addToRoomQueue(context, ref);
          return false;
        }
        HapticFeedback.mediumImpact();
        unawaited(
          ref.read(playerControllerProvider.notifier).enqueueRemoteNext(track),
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                behavior: SnackBarBehavior.floating,
                content: Text(
                  strings.choose(
                    '«${track.title}» añadida a la cola',
                    '«${track.title}» added to queue',
                  ),
                ),
              ),
            );
        }
        return false;
      },
      background: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            colors: [
              colors.primary.withValues(alpha: 0.24),
              colors.primary.withValues(alpha: 0.06),
            ],
          ),
        ),
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canQueueToRoom)
              Icon(Icons.groups_rounded, size: 22, color: colors.primary)
            else
              InutilIcon(
                InutilGlyph.queue,
                size: 20,
                color: colors.primary,
                filled: true,
              ),
            const SizedBox(width: 8),
            Text(
              canQueueToRoom
                  ? strings.choose('A la sala', 'To room')
                  : strings.choose('A la cola', 'To queue'),
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
            ),
          ],
        ),
      ),
      child: card,
    );
  }
}

class _SearchCategoryTabs extends StatelessWidget {
  const _SearchCategoryTabs({
    required this.categories,
    required this.selectedCategory,
    required this.strings,
    required this.onSelected,
  });

  final List<SearchCategory> categories;
  final SearchCategory selectedCategory;
  final AppStrings strings;
  final ValueChanged<SearchCategory> onSelected;

  @override
  Widget build(BuildContext context) {
    return HorizontalShelfScroll(
      child: SingleChildScrollView(
        key: const ValueKey('search-category-horizontal-scroll'),
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < categories.length; index++) ...[
              if (index > 0) const SizedBox(width: 8),
              _SearchCategoryTab(
                category: categories[index],
                icon: _categoryIcon(categories[index]),
                label: _categoryLabel(strings, categories[index]),
                selected: categories[index] == selectedCategory,
                onSelected: onSelected,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SearchCategoryTab extends StatelessWidget {
  const _SearchCategoryTab({
    required this.category,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final SearchCategory category;
  final IconData icon;
  final String label;
  final bool selected;
  final ValueChanged<SearchCategory> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final interfaceSkin = appInterfaceThemeFor(context);
    final isAppleSkin = interfaceSkin == AppInterfaceTheme.appleMusic;
    final isWaveSkin = interfaceSkin == AppInterfaceTheme.youtubeMusic;
    final radius = BorderRadius.circular(999);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final motionDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 180);

    final activeBg = isAppleSkin
        ? const Color(0xFFFA243C)
        : isWaveSkin
        ? Colors.white
        : visual.primaryAccent;
    final activeFg = isAppleSkin
        ? Colors.white
        : isWaveSkin
        ? Colors.black
        : (activeBg.computeLuminance() > 0.36
              ? const Color(0xFF0A0A0A)
              : Colors.white);
    final inactiveBg = isAppleSkin
        ? (isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7))
        : isWaveSkin
        ? Colors.white.withValues(alpha: 0.11)
        : (isDark ? visual.chipDark : colors.surfaceContainerHighest);
    final inactiveFg = isDark ? const Color(0xFFF2F2F5) : colors.onSurface;
    final fg = selected ? activeFg : inactiveFg;

    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('search-category-${category.name}'),
          borderRadius: radius,
          onTap: selected ? null : () => onSelected(category),
          child: AnimatedContainer(
            key: ValueKey('search-category-surface-${category.name}'),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            duration: motionDuration,
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: selected ? activeBg : inactiveBg,
              borderRadius: radius,
              border: Border.all(
                color: selected
                    ? activeBg
                    : colors.outlineVariant.withValues(
                        alpha: isDark ? 0.26 : 0.42,
                      ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  key: ValueKey('search-category-icon-${category.name}'),
                  size: 16,
                  color: fg,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: fg,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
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

class _ArtistResultsGrid extends StatelessWidget {
  const _ArtistResultsGrid({
    required this.artists,
    required this.strings,
    required this.onOpenPlayer,
  });

  final List<SearchArtist> artists;
  final AppStrings strings;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 10.0;
        const targetCardWidth = 126.0;
        final availableWidth = constraints.maxWidth;
        final columnCount =
            ((availableWidth + spacing) / (targetCardWidth + spacing))
                .floor()
                .clamp(2, 8);
        final cardWidth =
            (availableWidth - spacing * (columnCount - 1)) / columnCount;

        return Wrap(
          key: const ValueKey('search-artist-results'),
          spacing: spacing,
          runSpacing: 12,
          children: [
            for (final artist in artists)
              _ArtistResultCard(
                key: ValueKey('search-artist-${artist.browseId}'),
                artist: artist,
                strings: strings,
                width: cardWidth,
                onOpenPlayer: onOpenPlayer,
              ),
          ],
        );
      },
    );
  }
}

class _ArtistResultCard extends ConsumerWidget {
  const _ArtistResultCard({
    required this.artist,
    required this.strings,
    required this.width,
    required this.onOpenPlayer,
    super.key,
  });

  final SearchArtist artist;
  final AppStrings strings;
  final double width;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final artworkExtent = (width - 16).clamp(76.0, 124.0);
    final radius = BorderRadius.circular(appCardRadius);

    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        label: '${strings.goToArtist}: ${artist.name}',
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            key: ValueKey('search-artist-open-${artist.browseId}'),
            borderRadius: radius,
            onTap: () => _openArtist(context, ref),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.cardBorderFor(context),
                      ),
                    ),
                    padding: const EdgeInsets.all(1),
                    child: ClipOval(
                      key: ValueKey('search-artist-artwork-${artist.browseId}'),
                      child: SizedBox.square(
                        dimension: artworkExtent,
                        child: SourceImage(
                          source: artist.thumbnailUrl,
                          cacheWidth: 384,
                          fallback: ColoredBox(
                            color: colors.surfaceContainerHighest,
                            child: Icon(
                              Icons.person_rounded,
                              size: artworkExtent * 0.42,
                              color: colors.onSurfaceVariant,
                            ),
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
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppColors.contentTitleFor(context),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openArtist(BuildContext context, WidgetRef ref) {
    final request = (
      artistBrowseId: artist.browseId,
      artistName: artist.name,
      artistThumbnailUrl: artist.thumbnailUrl,
    );
    unawaited(
      ref
          .read(artistProfileProvider(request).future)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ArtistProfilePage(
          artistBrowseId: artist.browseId,
          artistName: artist.name,
          artistThumbnailUrl: artist.thumbnailUrl,
          onOpenPlayer: onOpenPlayer,
        ),
      ),
    );
  }
}

class _FallbackNotice extends StatelessWidget {
  const _FallbackNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      key: const ValueKey('search-fallback-notice'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colors.onSecondaryContainer.withValues(alpha: 0.18),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 20,
            color: colors.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AlbumResultTile extends StatefulWidget {
  const _AlbumResultTile({
    required this.album,
    required this.strings,
    required this.onOpenPlayer,
    this.onAddToPlaylist,
    super.key,
  });

  final SearchAlbum album;
  final AppStrings strings;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist? onAddToPlaylist;

  @override
  State<_AlbumResultTile> createState() => _AlbumResultTileState();
}

class _AlbumResultTileState extends State<_AlbumResultTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(appCardRadius);
    final surface = _hovered
        ? Color.alphaBlend(
            colors.onSurface.withValues(alpha: 0.09),
            AppColors.cardSurfaceFor(context),
          )
        : AppColors.cardSurfaceFor(context);
    final details = [
      album.type?.trim(),
      album.year?.trim(),
    ].whereType<String>().where((value) => value.isNotEmpty).join(' • ');
    final artist = album.artist.trim().isEmpty
        ? widget.strings.unknownArtist
        : album.artist.trim();

    return Semantics(
      button: true,
      label: widget.strings.openAlbum(album.title),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AppCardGradientBorder(
          emphasized: _hovered,
          width: _hovered ? 1.4 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: surface,
              borderRadius: radius,
              border: Border.all(
                color: _hovered
                    ? colors.primary
                    : AppColors.cardBorderFor(context),
                width: _hovered ? 1.4 : 1,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('search-album-open-${album.browseId}'),
                borderRadius: radius,
                onTap: _openAlbum,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      HoverEqualizerArtwork(
                        width: 52,
                        height: 18,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(appArtworkRadius),
                          child: SizedBox.square(
                            dimension: 62,
                            child: ProportionalArtwork(
                              source: album.thumbnailUrl,
                              cacheWidth: 256,
                              fallback: const ColoredBox(
                                color: Color(0xFF202520),
                                child: Icon(Icons.album_rounded),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MarqueeText(
                              album.title,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    color: AppColors.contentTitleFor(context),
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              artist,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: AppColors.contentSubtitleFor(
                                      context,
                                    ),
                                  ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (details.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                details,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: AppColors.contentSubtitleFor(
                                        context,
                                      ),
                                    ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: colors.primary,
                        size: 30,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openAlbum() {
    final album = widget.album;
    final artist = album.artist.trim().isEmpty
        ? widget.strings.unknownArtist
        : album.artist.trim();
    final metadata = [album.type?.trim() ?? '', album.year?.trim() ?? ''];
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteCollectionDetailPage(
          title: album.title,
          subtitle: artist,
          artworkSource: album.thumbnailUrl,
          metadata: metadata,
          fallbackIcon: Icons.album_rounded,
          preferCollectionArtworkForTracks: true,
          queueSourceId: 'album:${album.browseId}',
          tracksProvider: searchAlbumTracksProvider(album.browseId),
          emptyMessage: widget.strings.albumWithoutSongs,
          errorMessage: widget.strings.albumLoadError,
          onOpenPlayer: widget.onOpenPlayer,
          onAddToPlaylist: widget.onAddToPlaylist,
        ),
      ),
    );
  }
}

String _categoryLabel(AppStrings strings, SearchCategory category) =>
    switch (category) {
      SearchCategory.songs => strings.searchSongs,
      SearchCategory.videos => strings.searchVideos,
      SearchCategory.albums => strings.searchAlbums,
      SearchCategory.artists => strings.searchArtists,
    };

IconData _categoryIcon(SearchCategory category) => switch (category) {
  SearchCategory.songs => Icons.music_note_rounded,
  SearchCategory.videos => Icons.smart_display_rounded,
  SearchCategory.albums => Icons.album_rounded,
  SearchCategory.artists => Icons.person_rounded,
};

class _SearchEmptyState extends StatelessWidget {
  const _SearchEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 46,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.contentTitleFor(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.contentSubtitleFor(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Official Apple Music iOS 26 search browse grid: two columns of vibrant
/// duotone photography cards with bold white bottom-left labels, matching the
/// official iOS 26 "Buscar" capture. Loads live category artwork when available
/// and tints it into a crisp duotone wash over the category's brand hue.
class _AppleBrowseGridSliver extends StatelessWidget {
  const _AppleBrowseGridSliver({
    required this.categories,
    required this.loadArtwork,
    required this.onSelected,
  });

  final List<SearchBrowseCategory> categories;
  final bool loadArtwork;
  final ValueChanged<SearchBrowseCategory> onSelected;

  static const List<Color> _palette = <Color>[
    Color(0xFFE0B400),
    Color(0xFFE84A7F),
    Color(0xFF5B84F0),
    Color(0xFFE07A18),
    Color(0xFF00B46B),
    Color(0xFFE05C36),
    Color(0xFF8B6AE8),
    Color(0xFF1E1E22),
  ];

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.66,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final category = categories[index];
          final base = _palette[index % _palette.length];
          return _AppleBrowseCategoryCard(
            key: ValueKey('apple-browse-card-${category.id}'),
            category: category,
            baseColor: base,
            loadArtwork: loadArtwork,
            onTap: () => onSelected(category),
          );
        }, childCount: categories.length),
      ),
    );
  }
}

class _AppleBrowseCategoryCard extends ConsumerStatefulWidget {
  const _AppleBrowseCategoryCard({
    required this.category,
    required this.baseColor,
    required this.loadArtwork,
    required this.onTap,
    super.key,
  });

  final SearchBrowseCategory category;
  final Color baseColor;
  final bool loadArtwork;
  final VoidCallback onTap;

  @override
  ConsumerState<_AppleBrowseCategoryCard> createState() =>
      _AppleBrowseCategoryCardState();
}

class _AppleBrowseCategoryCardState
    extends ConsumerState<_AppleBrowseCategoryCard> {
  String? _artwork;
  bool _cacheLookupStarted = false;

  void _restoreCacheOnce() {
    if (_cacheLookupStarted) return;
    _cacheLookupStarted = true;
    final id = widget.category.id;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final cached = await ref
          .read(searchBrowseCategoryArtworkCacheProvider)
          .read(id);
      if (!mounted || cached == null || _artwork != null) return;
      setState(() => _artwork = cached);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loadArtwork && widget.category.target != null) {
      _artwork =
          ref
              .watch(searchBrowseCategoryArtworkProvider(widget.category))
              .asData
              ?.value ??
          _artwork;
      if (_artwork == null) {
        _restoreCacheOnce();
      }
    }
    final base = widget.baseColor;
    final artwork = _artwork;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(base, Colors.white, 0.08)!,
                Color.lerp(base, Colors.black, 0.25)!,
              ],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Duotone tinted real photography matching official Apple Music
              // Search genre tiles (Hits, Pop, Hip-Hop, Rock, Latin, etc.).
              if (artwork != null && artwork.trim().isNotEmpty)
                ColorFiltered(
                  colorFilter: ColorFilter.mode(
                    base.withValues(alpha: 0.72),
                    BlendMode.color,
                  ),
                  child: Opacity(
                    opacity: 0.88,
                    child: SourceImage(
                      source: artwork,
                      fit: BoxFit.cover,
                      cacheWidth: 360,
                      fallback: const SizedBox.shrink(),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  height: 54,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.56),
                      ],
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: Text(
                    widget.category.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      height: 1.12,
                      shadows: [
                        Shadow(
                          color: Color(0x55000000),
                          blurRadius: 8,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Official YouTube Music Mobile Search idle state:
/// - Recent / quick search history rows (`🕒` + query + `↖`)
/// - Signature 2-column dark `#1F1F1F` category tiles with colored left stripe
class _WaveBrowseGridSliver extends ConsumerWidget {
  const _WaveBrowseGridSliver({
    required this.categories,
    required this.onSelectedCategory,
    required this.onSelectedQuery,
  });

  final List<SearchBrowseCategory> categories;
  final ValueChanged<SearchBrowseCategory> onSelectedCategory;
  final ValueChanged<String> onSelectedQuery;

  static const _stripeColors = <Color>[
    Color(0xFFFF4D4F),
    Color(0xFFFFA940),
    Color(0xFF40A9FF),
    Color(0xFF9254DE),
    Color(0xFF73D13D),
    Color(0xFFF759AB),
    Color(0xFF36CFC9),
    Color(0xFFFFC53D),
    Color(0xFF597EF7),
    Color(0xFFFA8C16),
    Color(0xFFE53935),
    Color(0xFF26A69A),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = watchSkinHomeFeed(ref);
    final quickQueries = <String>[];
    final seen = <String>{};
    for (final artist in feed.artists.take(3)) {
      final q = artist.title.trim();
      if (q.isNotEmpty && seen.add(q.toLowerCase())) {
        quickQueries.add(q);
      }
    }
    for (final track in feed.recentTracks.take(4)) {
      final q = track.title.trim();
      if (q.isNotEmpty && seen.add(q.toLowerCase()) && quickQueries.length < 5) {
        quickQueries.add(q);
      }
    }

    return SliverList(
      delegate: SliverChildListDelegate([
        if (quickQueries.isNotEmpty) ...[
          for (final query in quickQueries)
            InkWell(
              onTap: () => onSelectedQuery(query),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.history_rounded,
                      color: Color(0xFFAAAAAA),
                      size: 21,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        query,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Icon(
                      Icons.north_west_rounded,
                      color: Color(0xFFAAAAAA),
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
        ],
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Text(
            'Estados de ánimo y géneros',
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 52,
            ),
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final category = categories[index];
              final stripe = _stripeColors[index % _stripeColors.length];
              return Material(
                color: const Color(0xFF1F1F1F),
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('wave-browse-${category.id}'),
                  onTap: () => onSelectedCategory(category),
                  child: Row(
                    children: [
                      Container(width: 6, color: stripe),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          category.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

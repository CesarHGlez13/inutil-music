part of 'innertube_search_service.dart';

/// Parses the localized navigation buttons from the moods-and-genres root.
///
/// YouTube treats browse parameters as opaque protobuf values. This parser
/// deliberately validates their bounds but never decodes or synthesizes them.
class InnerTubeMoodsAndGenresParser {
  const InnerTubeMoodsAndGenresParser({
    this._textParser = const InnerTubeSearchParser(),
  });

  final InnerTubeSearchParser _textParser;

  List<InnerTubeMoodGenreSection> parse(
    Object? payload, {
    int maxSections = 12,
    int maxCategoriesPerSection = 50,
  }) {
    if (maxSections < 1 ||
        maxSections > InnerTubeSearchService.maxMoodGenreSections) {
      throw RangeError.range(
        maxSections,
        1,
        InnerTubeSearchService.maxMoodGenreSections,
        'maxSections',
      );
    }
    if (maxCategoriesPerSection < 1 ||
        maxCategoriesPerSection >
            InnerTubeSearchService.maxMoodGenreCategoriesPerSection) {
      throw RangeError.range(
        maxCategoriesPerSection,
        1,
        InnerTubeSearchService.maxMoodGenreCategoriesPerSection,
        'maxCategoriesPerSection',
      );
    }
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music moods and genres response must be a JSON object.',
      );
    }

    final sections = <InnerTubeMoodGenreSection>[];
    final seenTargets = <InnerTubeBrowseTarget>{};
    for (final renderer in _sectionRenderers(payload)) {
      final title = _sectionTitle(renderer);
      if (title == null) continue;

      final categories = <InnerTubeMoodGenreCategory>[];
      for (final content in <Object?>[
        renderer['contents'],
        renderer['items'],
      ]) {
        for (final button in _navigationButtonRenderers(content)) {
          final category = _parseCategory(button);
          if (category == null || !seenTargets.add(category.target)) continue;
          categories.add(category);
          if (categories.length == maxCategoriesPerSection) break;
        }
        if (categories.length == maxCategoriesPerSection) break;
      }
      if (categories.isEmpty) continue;
      sections.add(
        InnerTubeMoodGenreSection(title: title, categories: categories),
      );
      if (sections.length == maxSections) break;
    }
    return List<InnerTubeMoodGenreSection>.unmodifiable(sections);
  }

  Iterable<Map<dynamic, dynamic>> _sectionRenderers(Object? node) sync* {
    if (node is Map) {
      for (final key in const <String>[
        'musicCarouselShelfRenderer',
        'musicImmersiveCarouselShelfRenderer',
        'musicShelfRenderer',
        'musicGridRenderer',
        'gridRenderer',
      ]) {
        final renderer = node[key];
        if (renderer is Map) yield renderer;
      }
      for (final value in node.values) {
        yield* _sectionRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _sectionRenderers(value);
      }
    }
  }

  Iterable<Map<dynamic, dynamic>> _navigationButtonRenderers(
    Object? node,
  ) sync* {
    if (node is Map) {
      final renderer = node['musicNavigationButtonRenderer'];
      if (renderer is Map) yield renderer;
      for (final value in node.values) {
        yield* _navigationButtonRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _navigationButtonRenderers(value);
      }
    }
  }

  InnerTubeMoodGenreCategory? _parseCategory(Map<dynamic, dynamic> renderer) {
    final title =
        _textFromRenderer(renderer['buttonText']) ??
        _textFromRenderer(renderer['title']);
    if (title == null) return null;

    for (final endpoint in <Object?>[
      renderer['clickCommand'],
      renderer['navigationEndpoint'],
    ]) {
      if (endpoint is! Map) continue;
      final browse = endpoint['browseEndpoint'];
      if (browse is! Map) continue;
      final browseId = _boundedString(browse['browseId'], maximum: 256);
      final params = _boundedString(browse['params'], maximum: 8192);
      if (browseId == null ||
          params == null ||
          !InnerTubeSearchService._genericBrowseIdPattern.hasMatch(browseId)) {
        continue;
      }
      return InnerTubeMoodGenreCategory(
        title: title,
        target: InnerTubeBrowseTarget(browseId: browseId, params: params),
      );
    }
    return null;
  }

  String? _sectionTitle(Map<dynamic, dynamic> renderer) {
    final direct = _textFromRenderer(renderer['title']);
    if (direct != null) return direct;
    final header = renderer['header'];
    if (header is! Map) return null;
    final headerTitle = _textFromRenderer(header['title']);
    if (headerTitle != null) return headerTitle;
    for (final key in const <String>[
      'musicCarouselShelfBasicHeaderRenderer',
      'musicImmersiveCarouselShelfHeaderRenderer',
      'musicShelfBasicHeaderRenderer',
      'musicGridHeaderRenderer',
      'gridHeaderRenderer',
      'musicHeaderRenderer',
    ]) {
      final candidate = header[key];
      if (candidate is! Map) continue;
      final title = _textFromRenderer(candidate['title']);
      if (title != null) return title;
    }
    return null;
  }

  String? _textFromRenderer(Object? renderer) {
    if (renderer is String) {
      return _boundedString(renderer, maximum: 512);
    }
    if (renderer is! Map) return null;
    final simpleText = _boundedString(renderer['simpleText'], maximum: 512);
    if (simpleText != null) return simpleText;
    return _boundedString(
      _textParser._firstText(_textParser._runs(renderer)),
      maximum: 512,
    );
  }

  String? _boundedString(Object? value, {required int maximum}) {
    if (value is! String) return null;
    final normalized = value.trim();
    if (normalized.isEmpty ||
        normalized.length > maximum ||
        normalized.contains(RegExp(r'[\x00-\x1F\x7F]'))) {
      return null;
    }
    return normalized;
  }
}

/// Sendable, data-only parse jobs. Keeping these separate from the service
/// ensures an isolate never captures its HTTP client, retries or account state.
class _InnerTubeLimitedResponseParser<T> {
  const _InnerTubeLimitedResponseParser(this.parser, this.limit);
  final T Function(Object?, {required int limit}) parser;
  final int limit;

  T parse(Object? payload) => parser(payload, limit: limit);
}

class _InnerTubeMetadataResponseParser<T> {
  const _InnerTubeMetadataResponseParser(this.parser, this.videoId);
  final T Function(Object?, {required String expectedVideoId}) parser;
  final String videoId;

  T parse(Object? payload) => parser(payload, expectedVideoId: videoId);
}

class _InnerTubeSuggestionsResponseParser {
  const _InnerTubeSuggestionsResponseParser(this.limit);
  final int limit;

  List<String> parse(Object? payload) =>
      InnerTubeSearchService._parseSuggestions(payload, limit: limit);
}

class _InnerTubeArtistResponseParser {
  const _InnerTubeArtistResponseParser({
    required this.parser,
    required this.browseId,
    required this.fallbackName,
    required this.fallbackThumbnailUrl,
    required this.songLimit,
    required this.releaseLimit,
  });

  final InnerTubeArtistParser parser;
  final String browseId;
  final String? fallbackName;
  final String? fallbackThumbnailUrl;
  final int songLimit;
  final int releaseLimit;

  InnerTubeArtistProfile parse(Object? payload) => parser.parse(
    payload,
    artistBrowseId: browseId,
    fallbackName: fallbackName,
    fallbackThumbnailUrl: fallbackThumbnailUrl,
    songLimit: songLimit,
    releaseLimit: releaseLimit,
  );
}

class _InnerTubeHomeResponseParser {
  const _InnerTubeHomeResponseParser({
    required this.parser,
    required this.maxSections,
    required this.maxItemsPerSection,
    this.seenVideoIds = const {},
    this.seenBrowseIds = const {},
    this.seenArtistBrowseIds = const {},
    this.allowUntitledSections = false,
    this.sectionLimit = InnerTubeSearchService.maxHomeSections,
    this.validateContinuation = false,
  });

  final InnerTubeHomeParser parser;
  final int maxSections;
  final int maxItemsPerSection;
  final Set<String> seenVideoIds;
  final Set<String> seenBrowseIds;
  final Set<String> seenArtistBrowseIds;
  final bool allowUntitledSections;
  final int sectionLimit;
  final bool validateContinuation;

  _ParsedInnerTubeHomeResponse parse(Object? payload) {
    final videoIds = {...seenVideoIds};
    final browseIds = {...seenBrowseIds};
    final artistIds = {...seenArtistBrowseIds};
    final sections = parser._parse(
      payload,
      maxSections: maxSections,
      maxItemsPerSection: maxItemsPerSection,
      seenVideoIds: videoIds,
      seenBrowseIds: browseIds,
      seenArtistBrowseIds: artistIds,
      // Continuations may omit their heading; preserve the preceding shelf.
      untitledSectionTitle: allowUntitledSections ? '' : null,
      sectionLimit: sectionLimit,
    );
    return _ParsedInnerTubeHomeResponse(
      sections: sections,
      continuation: validateContinuation
          ? InnerTubeSearchService._validatedResponseContinuation(payload)
          : InnerTubeSearchService._homeContinuationToken(payload),
      seenVideoIds: videoIds,
      seenBrowseIds: browseIds,
      seenArtistBrowseIds: artistIds,
    );
  }
}

class _ParsedInnerTubeHomeResponse {
  const _ParsedInnerTubeHomeResponse({
    required this.sections,
    required this.continuation,
    required this.seenVideoIds,
    required this.seenBrowseIds,
    required this.seenArtistBrowseIds,
  });

  final List<InnerTubeHomeSection> sections;
  final String? continuation;
  final Set<String> seenVideoIds;
  final Set<String> seenBrowseIds;
  final Set<String> seenArtistBrowseIds;
}

class _InnerTubeMoodCatalogResponseParser {
  const _InnerTubeMoodCatalogResponseParser({
    required this.parser,
    required this.maxSections,
    required this.maxCategoriesPerSection,
  });

  final InnerTubeMoodsAndGenresParser parser;
  final int maxSections;
  final int maxCategoriesPerSection;

  List<InnerTubeMoodGenreSection> parse(Object? payload) => parser.parse(
    payload,
    maxSections: maxSections,
    maxCategoriesPerSection: maxCategoriesPerSection,
  );
}

class InnerTubeHomeParser {
  const InnerTubeHomeParser({this._songParser = const InnerTubeSearchParser()});

  final InnerTubeSearchParser _songParser;

  List<InnerTubeHomeSection> parse(
    Object? payload, {
    int maxSections = 2,
    int maxItemsPerSection = 8,
  }) {
    return _parse(
      payload,
      maxSections: maxSections,
      maxItemsPerSection: maxItemsPerSection,
      seenVideoIds: <String>{},
      seenBrowseIds: <String>{},
      seenArtistBrowseIds: <String>{},
    );
  }

  List<InnerTubeHomeSection> _parse(
    Object? payload, {
    required int maxSections,
    required int maxItemsPerSection,
    required Set<String> seenVideoIds,
    required Set<String> seenBrowseIds,
    required Set<String> seenArtistBrowseIds,
    String? untitledSectionTitle,
    int sectionLimit = InnerTubeSearchService.maxHomeSections,
  }) {
    if (maxSections < 1 || maxSections > sectionLimit) {
      throw RangeError.range(maxSections, 1, sectionLimit, 'maxSections');
    }
    if (maxItemsPerSection < 1 ||
        maxItemsPerSection > InnerTubeSearchService.maxResults) {
      throw RangeError.range(
        maxItemsPerSection,
        1,
        InnerTubeSearchService.maxResults,
        'maxItemsPerSection',
      );
    }
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music home response must be a JSON object.',
      );
    }

    final sections = <InnerTubeHomeSection>[];
    for (final shelf in _shelfRenderers(payload)) {
      final title = _shelfTitle(shelf) ?? untitledSectionTitle;
      if (title == null) {
        continue;
      }

      final items = <InnerTubeHomeItem>[];
      for (final candidate in <Map<dynamic, dynamic>>[
        ..._maps(shelf['contents']),
        ..._maps(shelf['items']),
      ]) {
        final responsive = candidate['musicResponsiveListItemRenderer'];
        final twoRow = candidate['musicTwoRowItemRenderer'];
        InnerTubeSong? song;
        if (responsive is Map) {
          song = _songParser._parseSong(responsive);
        } else if (twoRow is Map) {
          song = _songParser._parseTwoRowSong(twoRow);
        }
        if (song != null) {
          if (seenVideoIds.add(song.videoId)) {
            items.add(InnerTubeHomeSongItem(song));
          }
        } else if (twoRow is Map) {
          final artist = _parseArtist(twoRow);
          if (artist != null) {
            if (seenArtistBrowseIds.add(artist.browseId)) {
              items.add(InnerTubeHomeArtistItem(artist));
            }
          } else {
            final collection = _parseCollection(twoRow);
            if (collection != null && seenBrowseIds.add(collection.browseId)) {
              items.add(collection);
            }
          }
        }
        if (items.length == maxItemsPerSection) {
          break;
        }
      }
      if (items.isEmpty) {
        continue;
      }
      sections.add(InnerTubeHomeSection(title: title, items: items));
      if (sections.length == maxSections) {
        break;
      }
    }
    return List.unmodifiable(sections);
  }

  Iterable<Map<dynamic, dynamic>> _shelfRenderers(Object? node) sync* {
    if (node is Map) {
      for (final key in const <String>[
        'musicCarouselShelfRenderer',
        'musicShelfRenderer',
        'musicImmersiveCarouselShelfRenderer',
        'musicPlaylistShelfRenderer',
        'musicGridRenderer',
        'musicShelfContinuation',
        'musicPlaylistShelfContinuation',
        'musicGridContinuation',
      ]) {
        final renderer = node[key];
        if (renderer is Map) {
          yield renderer;
        }
      }
      for (final value in node.values) {
        yield* _shelfRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _shelfRenderers(value);
      }
    }
  }

  String? _shelfTitle(Map<dynamic, dynamic> shelf) {
    final direct = _textFromRenderer(shelf['title']);
    if (direct != null) {
      return direct;
    }
    final header = shelf['header'];
    if (header is! Map) {
      return null;
    }
    for (final key in const <String>[
      'musicCarouselShelfBasicHeaderRenderer',
      'musicImmersiveCarouselShelfHeaderRenderer',
      'musicShelfBasicHeaderRenderer',
      'musicGridHeaderRenderer',
      'gridHeaderRenderer',
    ]) {
      final renderer = header[key];
      if (renderer is Map) {
        final title = _textFromRenderer(renderer['title']);
        if (title != null) {
          return title;
        }
      }
    }
    return null;
  }

  InnerTubeArtist? _parseArtist(Map<dynamic, dynamic> renderer) {
    final titleRuns = _songParser
        ._runs(renderer['title'])
        .toList(growable: false);
    final name = _songParser._firstText(titleRuns);
    if (name == null) {
      return null;
    }
    final browseId =
        _directArtistBrowseId(renderer['navigationEndpoint']) ??
        _artistBrowseIdFromRuns(titleRuns);
    if (browseId == null) {
      return null;
    }
    return InnerTubeArtist(
      browseId: browseId,
      name: name,
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
    );
  }

  String? _artistBrowseIdFromRuns(Iterable<Map<dynamic, dynamic>> runs) {
    for (final run in runs) {
      final browseId = _directArtistBrowseId(run['navigationEndpoint']);
      if (browseId != null) {
        return browseId;
      }
    }
    return null;
  }

  String? _directArtistBrowseId(Object? endpoint) {
    if (endpoint is! Map) {
      return null;
    }
    final browse = endpoint['browseEndpoint'];
    if (browse is! Map) {
      return null;
    }
    final browseId = _songParser._text(browse['browseId']);
    if (browseId == null) {
      return null;
    }
    final configs = browse['browseEndpointContextSupportedConfigs'];
    final musicConfig = configs is Map
        ? configs['browseEndpointContextMusicConfig']
        : null;
    final pageType = musicConfig is Map
        ? _songParser._text(musicConfig['pageType'])
        : null;
    return pageType == 'MUSIC_PAGE_TYPE_ARTIST' ? browseId : null;
  }

  InnerTubeHomeCollection? _parseCollection(Map<dynamic, dynamic> renderer) {
    final title = _textFromRenderer(renderer['title']);
    if (title == null) {
      return null;
    }

    var browseId =
        _findCollectionBrowseId(renderer['navigationEndpoint']) ??
        _findCollectionBrowseId(renderer['title']);
    final playlistId =
        _findPlaylistId(renderer['thumbnailOverlay']) ??
        _findPlaylistId(renderer['overlay']) ??
        _findPlaylistId(renderer['navigationEndpoint']) ??
        _findPlaylistId(renderer['title']) ??
        _findPlaylistId(renderer['menu']);
    if (browseId == null && playlistId != null) {
      final derived = 'VL$playlistId';
      if (_collectionBrowseIdPattern.hasMatch(derived)) {
        browseId = derived;
      }
    }
    if (browseId == null) {
      return null;
    }

    final collectionIdentity = playlistId ?? browseId.substring(2);
    return InnerTubeHomeCollection(
      title: title,
      subtitle: _textFromRenderer(renderer['subtitle']),
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
      browseId: browseId,
      playlistId: playlistId,
      kind: collectionIdentity.startsWith('RD')
          ? InnerTubeHomeCollectionKind.mix
          : InnerTubeHomeCollectionKind.playlist,
    );
  }

  String? _findCollectionBrowseId(Object? node) {
    if (node is Map) {
      final browse = node['browseEndpoint'];
      if (browse is Map) {
        final browseId = _text(browse['browseId']);
        if (browseId != null && _collectionBrowseIdPattern.hasMatch(browseId)) {
          return browseId;
        }
      }
      for (final value in node.values) {
        final browseId = _findCollectionBrowseId(value);
        if (browseId != null) {
          return browseId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final browseId = _findCollectionBrowseId(value);
        if (browseId != null) {
          return browseId;
        }
      }
    }
    return null;
  }

  String? _findPlaylistId(Object? node) {
    if (node is Map) {
      for (final endpointName in const <String>[
        'watchPlaylistEndpoint',
        'watchEndpoint',
      ]) {
        final endpoint = node[endpointName];
        if (endpoint is Map) {
          final playlistId = _text(endpoint['playlistId']);
          if (playlistId != null && _playlistIdPattern.hasMatch(playlistId)) {
            return playlistId;
          }
        }
      }
      for (final value in node.values) {
        final playlistId = _findPlaylistId(value);
        if (playlistId != null) {
          return playlistId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final playlistId = _findPlaylistId(value);
        if (playlistId != null) {
          return playlistId;
        }
      }
    }
    return null;
  }

  Iterable<Map<dynamic, dynamic>> _maps(Object? value) sync* {
    if (value is! List) {
      return;
    }
    for (final item in value) {
      if (item is Map) {
        yield item;
      }
    }
  }

  String? _text(Object? value) {
    if (value == null) {
      return null;
    }
    final normalized = value.toString().trim();
    return normalized.isEmpty ? null : normalized;
  }

  static final RegExp _collectionBrowseIdPattern = RegExp(
    r'^VL[A-Za-z0-9_-]{1,200}$',
  );
  static final RegExp _playlistIdPattern = RegExp(r'^[A-Za-z0-9_-]{10,200}$');

  String? _textFromRenderer(Object? value) {
    if (value is String) {
      final normalized = value.trim();
      return normalized.isEmpty ? null : normalized;
    }
    if (value is! Map) {
      return null;
    }
    final simpleText = value['simpleText']?.toString().trim();
    if (simpleText != null && simpleText.isNotEmpty) {
      return simpleText;
    }
    final runs = value['runs'];
    if (runs is! List) {
      return null;
    }
    final pieces = <String>[];
    for (final run in runs) {
      if (run is! Map) {
        continue;
      }
      final text = run['text']?.toString().trim();
      if (text != null && text.isNotEmpty) {
        pieces.add(text);
      }
    }
    final joined = pieces.join().trim();
    return joined.isEmpty ? null : joined;
  }
}

class InnerTubeNextParser {
  const InnerTubeNextParser({this._songParser = const InnerTubeSearchParser()});

  final InnerTubeSearchParser _songParser;

  InnerTubeNextPage parse(
    Object? payload, {
    int limit = innerTubeDetailResultLimit,
  }) {
    if (limit < 1 || limit > InnerTubeSearchService.maxDetailResults) {
      throw RangeError.range(
        limit,
        1,
        InnerTubeSearchService.maxDetailResults,
        'limit',
      );
    }
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music next response must be a JSON object.',
      );
    }

    final panel = _findPlaylistPanel(payload);
    final songs = <InnerTubeSong>[];
    final seenVideoIds = <String>{};
    if (panel != null) {
      for (final renderer in _playlistPanelVideoRenderers(panel)) {
        final song = _parsePlaylistPanelSong(renderer);
        if (song == null || !seenVideoIds.add(song.videoId)) {
          continue;
        }
        songs.add(song);
        if (songs.length == limit) {
          break;
        }
      }
    }

    return InnerTubeNextPage(
      songs: songs,
      continuation: _findContinuation(panel ?? payload),
      relatedBrowseId: _findRelatedBrowseId(payload),
      automixPlaylistId: _findAutomixPlaylistId(payload),
    );
  }

  Map<dynamic, dynamic>? _findPlaylistPanel(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'playlistPanelRenderer',
        'playlistPanelContinuation',
      ]) {
        final panel = node[key];
        if (panel is Map) {
          return panel;
        }
      }
      for (final value in node.values) {
        final panel = _findPlaylistPanel(value);
        if (panel != null) {
          return panel;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final panel = _findPlaylistPanel(value);
        if (panel != null) {
          return panel;
        }
      }
    }
    return null;
  }

  Iterable<Map<dynamic, dynamic>> _playlistPanelVideoRenderers(
    Object? node,
  ) sync* {
    if (node is Map) {
      final renderer = node['playlistPanelVideoRenderer'];
      if (renderer is Map) {
        yield renderer;
      }
      for (final value in node.values) {
        yield* _playlistPanelVideoRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _playlistPanelVideoRenderers(value);
      }
    }
  }

  InnerTubeSong? _parsePlaylistPanelSong(Map<dynamic, dynamic> renderer) {
    final titleRuns = _songParser
        ._runs(renderer['title'])
        .toList(growable: false);
    final title = _songParser._firstText(titleRuns);
    final videoId =
        _songParser._text(renderer['videoId']) ??
        _songParser._watchVideoId(titleRuns) ??
        _songParser._findWatchVideoId(renderer['navigationEndpoint']);
    if (title == null || videoId == null) {
      return null;
    }

    final metadataRuns = <Map<dynamic, dynamic>>[
      ..._songParser._runs(renderer['longBylineText']),
      ..._songParser._runs(renderer['shortBylineText']),
      ..._songParser._runs(renderer['subtitle']),
    ];
    final artists = <String>[];
    final artistBrowseIds = <String?>[];
    String? album;
    String? albumBrowseId;
    Duration? duration = _songParser._parseDuration(
      _songParser._text(renderer['lengthText']) ?? '',
    );
    for (final run in metadataRuns) {
      final text = _songParser._text(run['text']);
      if (text == null) {
        continue;
      }
      final pageType = _songParser._browsePageType(run);
      if (pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
        final artist = _songParser._artistText(run['text']);
        if (artist != null) {
          final existingIndex = artists.indexOf(artist);
          final browseId = _songParser._browseId(run);
          if (existingIndex < 0) {
            artists.add(artist);
            artistBrowseIds.add(browseId);
          } else if (artistBrowseIds[existingIndex] == null) {
            artistBrowseIds[existingIndex] = browseId;
          }
        }
      } else if (pageType == 'MUSIC_PAGE_TYPE_ALBUM' && album == null) {
        album = text;
        albumBrowseId = _songParser._validatedAlbumBrowseId(run);
      }
      duration ??= _songParser._parseDuration(text);
    }
    if (artists.isEmpty) {
      for (final run in metadataRuns) {
        final text = _songParser._artistText(run['text']);
        if (text == null ||
            _songParser._isSeparator(text) ||
            _songParser._parseDuration(text) != null ||
            _songParser._browsePageType(run) == 'MUSIC_PAGE_TYPE_ALBUM') {
          continue;
        }
        artists.add(text);
        artistBrowseIds.add(null);
        break;
      }
    }

    return InnerTubeSong(
      videoId: videoId,
      title: title,
      artists: artists,
      artistBrowseIds: artistBrowseIds,
      album: album,
      albumBrowseId: albumBrowseId,
      duration: duration,
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
    );
  }

  static const int _maxRecursionDepth = 80;

  String? _findContinuation(Object? node, [int depth = 0]) {
    if (depth > _maxRecursionDepth) return null;
    if (node is Map) {
      for (final key in const <String>[
        'nextRadioContinuationData',
        'nextContinuationData',
        'reloadContinuationData',
        'continuationCommand',
      ]) {
        final data = node[key];
        if (data is! Map) {
          continue;
        }
        final continuation = _songParser._text(
          data['continuation'] ?? data['token'],
        );
        if (continuation != null) {
          return continuation;
        }
      }
      for (final value in node.values) {
        final continuation = _findContinuation(value, depth + 1);
        if (continuation != null) {
          return continuation;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final continuation = _findContinuation(value, depth + 1);
        if (continuation != null) {
          return continuation;
        }
      }
    }
    return null;
  }

  String? _findRelatedBrowseId(Object? node, [int depth = 0]) {
    if (depth > _maxRecursionDepth) return null;
    if (node is Map) {
      final browse = node['browseEndpoint'];
      if (browse is Map) {
        final browseId = _songParser._text(browse['browseId']);
        final configs = browse['browseEndpointContextSupportedConfigs'];
        final musicConfig = configs is Map
            ? configs['browseEndpointContextMusicConfig']
            : null;
        final pageType = musicConfig is Map
            ? _songParser._text(musicConfig['pageType'])
            : null;
        if (browseId != null &&
            (browseId.startsWith('MPTR') ||
                (pageType?.contains('RELATED') ?? false))) {
          return browseId;
        }
      }
      for (final value in node.values) {
        final browseId = _findRelatedBrowseId(value, depth + 1);
        if (browseId != null) {
          return browseId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final browseId = _findRelatedBrowseId(value, depth + 1);
        if (browseId != null) {
          return browseId;
        }
      }
    }
    return null;
  }

  String? _findAutomixPlaylistId(Object? node, [int depth = 0]) {
    if (depth > _maxRecursionDepth) return null;
    if (node is Map) {
      for (final key in const <String>[
        'automixPreviewVideoRenderer',
        'automixPlaylistVideoRenderer',
      ]) {
        final automix = node[key];
        final playlistId = _findPlaylistId(automix, depth + 1);
        if (playlistId != null) {
          return playlistId;
        }
      }
      for (final value in node.values) {
        final playlistId = _findAutomixPlaylistId(value, depth + 1);
        if (playlistId != null) {
          return playlistId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final playlistId = _findAutomixPlaylistId(value, depth + 1);
        if (playlistId != null) {
          return playlistId;
        }
      }
    }
    return null;
  }

  String? _findPlaylistId(Object? node, [int depth = 0]) {
    if (depth > _maxRecursionDepth) return null;
    if (node is Map) {
      for (final endpointName in const <String>[
        'watchPlaylistEndpoint',
        'watchEndpoint',
      ]) {
        final endpoint = node[endpointName];
        if (endpoint is Map) {
          final playlistId = _songParser._text(endpoint['playlistId']);
          if (playlistId != null && playlistId.startsWith('RD')) {
            return playlistId;
          }
        }
      }
      for (final value in node.values) {
        final playlistId = _findPlaylistId(value, depth + 1);
        if (playlistId != null) {
          return playlistId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final playlistId = _findPlaylistId(value, depth + 1);
        if (playlistId != null) {
          return playlistId;
        }
      }
    }
    return null;
  }
}

class InnerTubeRelatedParser {
  const InnerTubeRelatedParser({
    this._songParser = const InnerTubeSearchParser(),
    this._albumParser = const InnerTubeAlbumParser(),
    this._homeParser = const InnerTubeHomeParser(),
  });

  final InnerTubeSearchParser _songParser;
  final InnerTubeAlbumParser _albumParser;
  final InnerTubeHomeParser _homeParser;

  InnerTubeRelatedPage parse(Object? payload, {int limit = 20}) {
    if (limit < 1 || limit > InnerTubeSearchService.maxResults) {
      throw RangeError.range(
        limit,
        1,
        InnerTubeSearchService.maxResults,
        'limit',
      );
    }
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music related response must be a JSON object.',
      );
    }

    final songs = _songParser.parse(payload, limit: limit);
    final albums = _albumParser.parse(payload, limit: limit);
    final artists = <InnerTubeArtist>[];
    final seenArtistBrowseIds = <String>{};
    final collections = <InnerTubeHomeCollection>[];
    final seenCollectionBrowseIds = <String>{};
    for (final renderer in _twoRowRenderers(payload)) {
      final isSong = _songParser._parseTwoRowSong(renderer) != null;
      final isAlbum = _albumParser._parseTwoRowAlbum(renderer) != null;
      final artist = _parseArtist(renderer);
      if (artist != null && seenArtistBrowseIds.add(artist.browseId)) {
        artists.add(artist);
      }
      if (!isSong && !isAlbum && artist == null) {
        final collection = _homeParser._parseCollection(renderer);
        if (collection != null &&
            seenCollectionBrowseIds.add(collection.browseId)) {
          collections.add(collection);
        }
      }
    }

    return InnerTubeRelatedPage(
      songs: songs,
      albums: albums,
      artists: artists.take(limit).toList(growable: false),
      collections: collections.take(limit).toList(growable: false),
      continuation: _findContinuation(payload),
    );
  }

  Iterable<Map<dynamic, dynamic>> _twoRowRenderers(Object? node) sync* {
    if (node is Map) {
      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map) {
        yield twoRow;
      }
      for (final value in node.values) {
        yield* _twoRowRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _twoRowRenderers(value);
      }
    }
  }

  InnerTubeArtist? _parseArtist(Map<dynamic, dynamic> renderer) {
    final titleRuns = _songParser
        ._runs(renderer['title'])
        .toList(growable: false);
    final name = _songParser._firstText(titleRuns);
    if (name == null) {
      return null;
    }
    final browseId =
        _directArtistBrowseId(renderer['navigationEndpoint']) ??
        _artistBrowseIdFromRuns(titleRuns);
    if (browseId == null) {
      return null;
    }
    return InnerTubeArtist(
      browseId: browseId,
      name: name,
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
    );
  }

  String? _artistBrowseIdFromRuns(Iterable<Map<dynamic, dynamic>> runs) {
    for (final run in runs) {
      final browseId = _directArtistBrowseId(run['navigationEndpoint']);
      if (browseId != null) {
        return browseId;
      }
    }
    return null;
  }

  String? _directArtistBrowseId(Object? endpoint) {
    if (endpoint is! Map) {
      return null;
    }
    final browse = endpoint['browseEndpoint'];
    if (browse is! Map) {
      return null;
    }
    final browseId = _songParser._text(browse['browseId']);
    if (browseId == null) {
      return null;
    }
    final configs = browse['browseEndpointContextSupportedConfigs'];
    final musicConfig = configs is Map
        ? configs['browseEndpointContextMusicConfig']
        : null;
    final pageType = musicConfig is Map
        ? _songParser._text(musicConfig['pageType'])
        : null;
    return pageType == 'MUSIC_PAGE_TYPE_ARTIST' ? browseId : null;
  }

  String? _findContinuation(Object? node, [int depth = 0]) {
    if (depth > 80) return null;
    if (node is Map) {
      for (final key in const <String>[
        'nextRadioContinuationData',
        'nextContinuationData',
        'reloadContinuationData',
        'continuationCommand',
      ]) {
        final data = node[key];
        if (data is! Map) {
          continue;
        }
        final continuation = _songParser._text(
          data['continuation'] ?? data['token'],
        );
        if (continuation != null) {
          return continuation;
        }
      }
      for (final value in node.values) {
        final continuation = _findContinuation(value, depth + 1);
        if (continuation != null) {
          return continuation;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final continuation = _findContinuation(value, depth + 1);
        if (continuation != null) {
          return continuation;
        }
      }
    }
    return null;
  }
}

class InnerTubePlayerParser {
  const InnerTubePlayerParser();

  /// Extracts trusted duration metadata for an exact requested video ID.
  ///
  /// YouTube Music can mark anonymous WEB_REMIX player responses unplayable
  /// while still returning canonical `videoDetails`. This method deliberately
  /// ignores playability because callers use only the duration, never a stream
  /// URL or a playable-song decision.
  Duration? parseDuration(Object? payload, {required String expectedVideoId}) {
    if (payload is! Map) {
      return null;
    }
    final details = payload['videoDetails'];
    if (details is! Map || _text(details['videoId']) != expectedVideoId) {
      return null;
    }
    final microformat = payload['microformat'];
    if (microformat is Map) {
      final renderer = microformat['microformatDataRenderer'];
      if (renderer is Map) {
        final canonicalDetails = renderer['videoDetails'];
        if (canonicalDetails is Map) {
          final canonicalDuration = _duration(
            canonicalDetails['durationSeconds'],
          );
          if (canonicalDuration != null) {
            return canonicalDuration;
          }
        }
      }
    }
    return _duration(details['lengthSeconds']);
  }

  InnerTubeSong? parse(Object? payload, {required String expectedVideoId}) {
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music player response must be a JSON object.',
      );
    }

    final playability = payload['playabilityStatus'];
    if (playability is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music player response has no playability status.',
      );
    }
    final status = _text(playability['status']);
    if (status == null) {
      throw const InnerTubeFormatException(
        'YouTube Music player response has an invalid playability status.',
      );
    }
    if (status != 'OK') {
      return null;
    }

    final details = payload['videoDetails'];
    if (details is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music player response has no video details.',
      );
    }
    final returnedVideoId = _text(details['videoId']);
    if (returnedVideoId == null || returnedVideoId != expectedVideoId) {
      throw const InnerTubeFormatException(
        'YouTube Music player response has an unexpected video ID.',
      );
    }
    final title = _text(details['title']);
    if (title == null) {
      throw const InnerTubeFormatException(
        'YouTube Music player response has no track title.',
      );
    }
    if (!_isMusic(payload, details)) {
      return null;
    }

    final author = _text(details['author']);
    return InnerTubeSong(
      videoId: returnedVideoId,
      title: title,
      artists: author == null ? const [] : <String>[author],
      album: null,
      duration: _duration(details['lengthSeconds']),
      thumbnailUrl: _thumbnailUrl(details['thumbnail']),
    );
  }

  Duration? _duration(Object? value) {
    if (value == null) {
      return null;
    }
    final seconds = value is int
        ? value
        : int.tryParse(value.toString().trim());
    if (seconds == null || seconds <= 0) {
      return null;
    }
    return Duration(seconds: seconds);
  }

  bool _isMusic(Map<dynamic, dynamic> payload, Map<dynamic, dynamic> details) {
    final musicVideoType = _text(details['musicVideoType']);
    if (musicVideoType != null && _musicVideoTypes.contains(musicVideoType)) {
      return true;
    }

    final microformat = payload['microformat'];
    if (microformat is! Map) {
      return false;
    }
    final renderer = microformat['playerMicroformatRenderer'];
    if (renderer is! Map) {
      return false;
    }
    return _text(renderer['category'])?.toLowerCase() == 'music';
  }

  String? _thumbnailUrl(Object? value) {
    if (value is! Map) {
      return null;
    }
    final thumbnails = value['thumbnails'];
    if (thumbnails is! List) {
      return null;
    }

    String? selectedUrl;
    var selectedArea = -1;
    for (final candidate in thumbnails) {
      if (candidate is! Map) {
        continue;
      }
      var url = _text(candidate['url']);
      if (url == null) {
        continue;
      }
      if (url.startsWith('//')) {
        url = 'https:$url';
      }
      final width = _integer(candidate['width']) ?? 0;
      final height = _integer(candidate['height']) ?? 0;
      final area = width * height;
      if (area >= selectedArea) {
        selectedArea = area;
        selectedUrl = url;
      }
    }
    return selectedUrl;
  }

  String? _text(Object? value) {
    if (value == null) {
      return null;
    }
    final normalized = value.toString().trim();
    return normalized.isEmpty ? null : normalized;
  }

  int? _integer(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString() ?? '');
  }

  static const Set<String> _musicVideoTypes = <String>{
    'MUSIC_VIDEO_TYPE_ATV',
    'MUSIC_VIDEO_TYPE_OMV',
    'MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC',
  };
}

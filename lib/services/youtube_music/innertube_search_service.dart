import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../../core/utils/background_work.dart';
import 'innertube_exceptions.dart';
import 'innertube_models.dart';
import 'innertube_json_parser.dart';
import 'innertube_retry_policy.dart';
import 'innertube_transport.dart';

export 'innertube_exceptions.dart';
export 'innertube_models.dart';
export 'innertube_retry_policy.dart';
export 'innertube_transport.dart';

part 'innertube_search_parsers.dart';
part 'innertube_catalog_parsers.dart';
part 'innertube_feed_and_playback_parsers.dart';

/// Maximum number of songs resolved for an album, playlist, or generated mix.
///
/// Catalog searches deliberately keep their smaller 20-result limit; detail
/// pages opt into this separate bound so a large response is not truncated by
/// the discovery limit.
const int innerTubeDetailResultLimit = 100;

/// Optional persistence boundary for YouTube's anonymous visitor identifier.
///
/// Implementations belong to the application layer (for example backed by
/// SharedPreferences); this service deliberately remains storage-agnostic.
abstract interface class InnerTubeVisitorDataStore {
  Future<String?> read();

  Future<void> write(String visitorData);

  Future<void> clear();
}

abstract interface class YouTubeMusicSearch {
  Future<List<InnerTubeSong>> searchSongs(String query, {int limit = 20});
}

/// Text suggestions for a search that has not been submitted yet.
abstract interface class YouTubeMusicSearchSuggestions {
  Future<List<String>> getSearchSuggestions(String query, {int limit = 8});
}

abstract interface class YouTubeMusicCatalogSearch {
  Future<List<InnerTubeSong>> searchVideos(String query, {int limit = 20});

  Future<List<InnerTubeAlbum>> searchAlbums(String query, {int limit = 20});
}

/// Artist-only YouTube Music catalog search.
///
/// Kept separate from [YouTubeMusicCatalogSearch] so existing catalog adapters
/// that only support videos and albums remain source-compatible.
abstract interface class YouTubeMusicArtistSearch {
  Future<List<InnerTubeArtist>> searchArtists(String query, {int limit = 20});
}

abstract interface class YouTubeMusicTrackLookup {
  /// Returns the metadata for [videoId], or `null` when YouTube reports that
  /// the video is not currently playable music.
  Future<InnerTubeSong?> getSong(String videoId);
}

/// Resolves duration independently from playability or media classification.
///
/// Anonymous WEB_REMIX player responses can expose trustworthy canonical
/// duration metadata while reporting a song or music video as unplayable.
/// Keeping this contract separate preserves [YouTubeMusicTrackLookup]'s
/// playable-song semantics.
abstract interface class YouTubeMusicDurationLookup {
  Future<Duration?> getSongDuration(String videoId);
}

abstract interface class YouTubeMusicHome {
  Future<List<InnerTubeHomeSection>> getHome({
    int maxSections = 2,
    int maxItemsPerSection = 8,
  });
}

/// Discovers YouTube Music's localized moods and genres and follows one of its
/// opaque browse targets.
abstract interface class YouTubeMusicMoodsAndGenres {
  Future<List<InnerTubeMoodGenreSection>> getMoodsAndGenres({
    int maxSections = 12,
    int maxCategoriesPerSection = 50,
  });

  Future<InnerTubeMoodGenrePage> getMoodOrGenre(
    InnerTubeBrowseTarget target, {
    int maxSections = 6,
    int maxItemsPerSection = 20,
  });

  Future<InnerTubeMoodGenrePage> getMoodOrGenreContinuation(
    String continuation, {
    int maxSections = 6,
    int maxItemsPerSection = 20,
  });
}

abstract interface class YouTubeMusicCollectionLookup {
  Future<List<InnerTubeSong>> getCollectionSongs(
    String browseId, {
    int limit = innerTubeDetailResultLimit,
  });
}

/// Resolves a public playlist's header metadata and songs together.
///
/// Implementations should obtain both from the same initial browse response,
/// rather than issuing a second request only for the title or artwork.
abstract interface class YouTubeMusicCollectionDetailLookup {
  Future<InnerTubeCollectionDetail> getCollectionDetail(
    String browseId, {
    int limit = innerTubeDetailResultLimit,
  });
}

abstract interface class YouTubeMusicAlbumLookup {
  Future<List<InnerTubeSong>> getAlbumSongs(
    String browseId, {
    int limit = innerTubeDetailResultLimit,
  });
}

abstract interface class YouTubeMusicRelated {
  /// Resolves YouTube Music's watch-next queue for [videoId].
  ///
  /// When [radio] is true the service requests `RDAMVM<videoId>` and
  /// transparently falls back to a plain watch-next request when the generated
  /// radio is empty or contains only the seed.
  Future<InnerTubeNextPage> getNext(
    String videoId, {
    bool radio = false,
    int limit = innerTubeDetailResultLimit,
  });

  Future<InnerTubeNextPage> getNextContinuation(
    String continuation, {
    int limit = innerTubeDetailResultLimit,
  });

  /// Follows the browse endpoint advertised by [getNext].
  Future<InnerTubeRelatedPage> getRelated(String browseId, {int limit = 20});

  Future<InnerTubeRelatedPage> getRelatedContinuation(
    String continuation, {
    int limit = 20,
  });
}

abstract interface class YouTubeMusicArtistLookup {
  /// Returns albums and singles exposed on a YouTube Music artist page.
  Future<List<InnerTubeAlbum>> getArtistReleases(
    String artistBrowseId, {
    int limit = 20,
  });
}

abstract interface class YouTubeMusicArtistProfileLookup {
  Future<InnerTubeArtistProfile> getArtistProfile(
    String artistBrowseId, {
    String? fallbackName,
    String? fallbackThumbnailUrl,
    int songLimit = 20,
    int releaseLimit = 20,
  });
}

abstract interface class YouTubeMusicArtistSongsLookup {
  /// Follows the Songs shelf endpoint verbatim, including its opaque params.
  Future<InnerTubeArtistSongsDetail> getArtistSongs(
    InnerTubeBrowseTarget target, {
    int limit = 1000,
  });
}

abstract interface class YouTubeMusicArtistReleaseCatalogLookup {
  Future<InnerTubeArtistReleaseCatalog> getArtistReleaseCatalog(
    InnerTubeBrowseTarget target, {
    int limit = 1000,
  });
}

abstract interface class YouTubeMusicPlaylistQueueLookup {
  Future<InnerTubeNextPage> getPlaylistNext(
    String playlistId, {
    String? videoId,
    int limit = innerTubeDetailResultLimit,
  });
}

class InnerTubeSearchService
    implements
        YouTubeMusicSearch,
        YouTubeMusicSearchSuggestions,
        YouTubeMusicCatalogSearch,
        YouTubeMusicArtistSearch,
        YouTubeMusicTrackLookup,
        YouTubeMusicDurationLookup,
        YouTubeMusicHome,
        YouTubeMusicMoodsAndGenres,
        YouTubeMusicCollectionLookup,
        YouTubeMusicCollectionDetailLookup,
        YouTubeMusicAlbumLookup,
        YouTubeMusicRelated,
        YouTubeMusicArtistLookup,
        YouTubeMusicArtistProfileLookup,
        YouTubeMusicArtistSongsLookup,
        YouTubeMusicArtistReleaseCatalogLookup,
        YouTubeMusicPlaylistQueueLookup {
  factory InnerTubeSearchService({
    InnerTubeTransport? transport,
    InnerTubeVisitorDataStore? visitorDataStore,
    InnerTubeSearchParser parser = const InnerTubeSearchParser(),
    InnerTubeAlbumParser albumParser = const InnerTubeAlbumParser(),
    InnerTubeArtistSearchParser artistSearchParser =
        const InnerTubeArtistSearchParser(),
    InnerTubeHomeParser homeParser = const InnerTubeHomeParser(),
    InnerTubeMoodsAndGenresParser moodsAndGenresParser =
        const InnerTubeMoodsAndGenresParser(),
    InnerTubePlayerParser playerParser = const InnerTubePlayerParser(),
    InnerTubeNextParser nextParser = const InnerTubeNextParser(),
    InnerTubeRelatedParser relatedParser = const InnerTubeRelatedParser(),
    InnerTubeArtistParser artistParser = const InnerTubeArtistParser(),
    InnerTubeBootstrapParser bootstrapParser = const InnerTubeBootstrapParser(),
    Uri? endpoint,
    Uri? suggestionsEndpoint,
    Uri? browseEndpoint,
    Uri? playerEndpoint,
    Uri? nextEndpoint,
    Uri? bootstrapUri,
    String language = 'es-419',
    String region = 'NI',
    String userAgent = defaultUserAgent,
    Duration requestTimeout = const Duration(seconds: 10),
    InnerTubeRetryPolicy retryPolicy = const InnerTubeRetryPolicy(),
    InnerTubeRetryDelay retryDelay = defaultInnerTubeRetryDelay,
    InnerTubeRetryClock retryClock = defaultInnerTubeRetryClock,
  }) {
    final normalizedLanguage = language.trim();
    final normalizedRegion = region.trim().toUpperCase();
    final normalizedUserAgent = userAgent.trim();
    if (normalizedLanguage.isEmpty) {
      throw ArgumentError.value(language, 'language', 'Must not be empty.');
    }
    if (normalizedRegion.isEmpty) {
      throw ArgumentError.value(region, 'region', 'Must not be empty.');
    }
    if (normalizedUserAgent.isEmpty) {
      throw ArgumentError.value(userAgent, 'userAgent', 'Must not be empty.');
    }
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(
        requestTimeout,
        'requestTimeout',
        'Must be positive.',
      );
    }

    return InnerTubeSearchService._(
      transport:
          transport ?? IoInnerTubeTransport(connectionTimeout: requestTimeout),
      visitorDataStore: visitorDataStore,
      parser: parser,
      albumParser: albumParser,
      artistSearchParser: artistSearchParser,
      homeParser: homeParser,
      moodsAndGenresParser: moodsAndGenresParser,
      playerParser: playerParser,
      nextParser: nextParser,
      relatedParser: relatedParser,
      artistParser: artistParser,
      bootstrapParser: bootstrapParser,
      endpoint:
          endpoint ?? Uri.parse('https://music.youtube.com/youtubei/v1/search'),
      suggestionsEndpoint:
          suggestionsEndpoint ??
          Uri.parse(
            'https://music.youtube.com/youtubei/v1/music/get_search_suggestions',
          ),
      browseEndpoint:
          browseEndpoint ??
          Uri.parse('https://music.youtube.com/youtubei/v1/browse'),
      playerEndpoint:
          playerEndpoint ??
          Uri.parse('https://music.youtube.com/youtubei/v1/player'),
      nextEndpoint:
          nextEndpoint ??
          Uri.parse('https://music.youtube.com/youtubei/v1/next'),
      bootstrapUri: bootstrapUri ?? Uri.parse('https://music.youtube.com/'),
      language: normalizedLanguage,
      region: normalizedRegion,
      userAgent: normalizedUserAgent,
      requestTimeout: requestTimeout,
      retryPolicy: retryPolicy,
      retryDelay: retryDelay,
      retryClock: retryClock,
    );
  }

  InnerTubeSearchService._({
    required InnerTubeTransport transport,
    required InnerTubeVisitorDataStore? visitorDataStore,
    required InnerTubeSearchParser parser,
    required InnerTubeAlbumParser albumParser,
    required InnerTubeArtistSearchParser artistSearchParser,
    required InnerTubeHomeParser homeParser,
    required InnerTubeMoodsAndGenresParser moodsAndGenresParser,
    required InnerTubePlayerParser playerParser,
    required InnerTubeNextParser nextParser,
    required InnerTubeRelatedParser relatedParser,
    required InnerTubeArtistParser artistParser,
    required InnerTubeBootstrapParser bootstrapParser,
    required Uri endpoint,
    required Uri suggestionsEndpoint,
    required Uri browseEndpoint,
    required Uri playerEndpoint,
    required Uri nextEndpoint,
    required Uri bootstrapUri,
    required String language,
    required String region,
    required String userAgent,
    required Duration requestTimeout,
    required InnerTubeRetryPolicy retryPolicy,
    required InnerTubeRetryDelay retryDelay,
    required InnerTubeRetryClock retryClock,
  }) : this._initialized(
         transport,
         visitorDataStore,
         parser,
         albumParser,
         artistSearchParser,
         homeParser,
         moodsAndGenresParser,
         playerParser,
         nextParser,
         relatedParser,
         artistParser,
         bootstrapParser,
         endpoint,
         suggestionsEndpoint,
         browseEndpoint,
         playerEndpoint,
         nextEndpoint,
         bootstrapUri,
         language,
         region,
         userAgent,
         requestTimeout,
         retryPolicy,
         retryDelay,
         retryClock,
       );

  InnerTubeSearchService._initialized(
    this._transport,
    this._visitorDataStore,
    this._parser,
    this._albumParser,
    this._artistSearchParser,
    this._homeParser,
    this._moodsAndGenresParser,
    this._playerParser,
    this._nextParser,
    this._relatedParser,
    this._artistParser,
    this._bootstrapParser,
    this._endpoint,
    this._suggestionsEndpoint,
    this._browseEndpoint,
    this._playerEndpoint,
    this._nextEndpoint,
    this._bootstrapUri,
    this._language,
    this._region,
    this._userAgent,
    this._requestTimeout,
    this._retryPolicy,
    this._retryDelay,
    this._retryClock,
  );

  static const int maxResults = 20;
  static const int maxSuggestionResults = 20;
  static const Duration _suggestionTimeout = Duration(seconds: 2);
  static const Duration _suggestionRetryDelay = Duration(milliseconds: 150);
  static const int maxDetailResults = innerTubeDetailResultLimit;
  static const int maxHomeSections = 6;
  static const int maxMoodGenreSections = 12;
  static const int maxMoodGenreCategoriesPerSection = 50;
  static const int maxMoodGenrePageSections = 24;
  static const int _maxHomeContinuationRequests = 1;
  static const int maxDetailContinuationRequests = 4;
  static const int maxArtistSongs = 1000;
  static const int maxArtistSongsContinuationRequests = 20;
  static const int maxArtistReleases = 1000;
  static const int maxArtistReleaseContinuationRequests = 20;
  static const int _artistDurationLookupConcurrency = 3;
  static const int _durationCacheCapacity = 256;
  static const String songsFilter = 'EgWKAQIIAWoMEA4QChADEAQQCRAF';
  static const String videosFilter = 'EgWKAQIQAWoMEA4QChADEAQQCRAF';
  static const String albumsFilter = 'EgWKAQIYAWoMEA4QChADEAQQCRAF';
  static const String artistsFilter = 'EgWKAQIgAWoMEA4QChADEAQQCRAF';
  static const String moodsAndGenresBrowseId = 'FEmusic_moods_and_genres';
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/140.0.0.0 Safari/537.36';

  final InnerTubeTransport _transport;
  final InnerTubeVisitorDataStore? _visitorDataStore;
  final InnerTubeSearchParser _parser;
  final InnerTubeAlbumParser _albumParser;
  final InnerTubeArtistSearchParser _artistSearchParser;
  final InnerTubeHomeParser _homeParser;
  final InnerTubeMoodsAndGenresParser _moodsAndGenresParser;
  final InnerTubePlayerParser _playerParser;
  final InnerTubeNextParser _nextParser;
  final InnerTubeRelatedParser _relatedParser;
  final InnerTubeArtistParser _artistParser;
  final InnerTubeBootstrapParser _bootstrapParser;
  final Uri _endpoint;
  final Uri _suggestionsEndpoint;
  final Uri _browseEndpoint;
  final Uri _playerEndpoint;
  final Uri _nextEndpoint;
  final Uri _bootstrapUri;
  final String _language;
  final String _region;
  final String _userAgent;
  final Duration _requestTimeout;
  final InnerTubeRetryPolicy _retryPolicy;
  final InnerTubeRetryDelay _retryDelay;
  final InnerTubeRetryClock _retryClock;

  bool _disposed = false;
  Future<InnerTubeConfiguration>? _configurationFuture;
  Future<InnerTubeConfiguration>? _freshConfigurationFuture;
  final LinkedHashMap<String, Duration> _durationCache =
      LinkedHashMap<String, Duration>();
  final Map<String, Future<Duration?>> _durationLookupsInFlight =
      <String, Future<Duration?>>{};

  @override
  Future<List<InnerTubeSong>> searchSongs(
    String query, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    _validateResultLimit(limit);
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    final response = await _searchCatalog(normalizedQuery, filter: songsFilter);
    return _parseLimitedResponse(response, _parser.parse, limit);
  }

  @override
  Future<List<String>> getSearchSuggestions(
    String query, {
    int limit = 8,
  }) async {
    _ensureActive();
    if (limit < 1 || limit > maxSuggestionResults) {
      throw RangeError.range(limit, 1, maxSuggestionResults, 'limit');
    }
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const <String>[];
    }

    var configuration = await _configuration();
    var response = await _requestSuggestions(normalizedQuery, configuration);
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestSuggestions(normalizedQuery, configuration);
    }
    if (response.statusCode < HttpStatus.ok ||
        response.statusCode >= HttpStatus.multipleChoices) {
      throw InnerTubeHttpException(response.statusCode, response.body);
    }
    if (response.body.trim().isEmpty) {
      return const <String>[];
    }

    try {
      return await parseJsonInBackground(
        response.body,
        _InnerTubeSuggestionsResponseParser(limit).parse,
      );
    } on FormatException catch (error) {
      throw InnerTubeFormatException(
        'YouTube Music returned invalid suggestions JSON: ${error.message}',
      );
    }
  }

  static List<String> _parseSuggestions(Object? decoded, {required int limit}) {
    if (decoded is! Map) {
      return const <String>[];
    }
    final sections = decoded['contents'];
    if (sections is! List) {
      return const <String>[];
    }

    final suggestions = <String>[];
    final seen = <String>{};
    for (final section in sections) {
      if (section is! Map) continue;
      final sectionRenderer = section['searchSuggestionsSectionRenderer'];
      if (sectionRenderer is! Map) continue;
      final entries = sectionRenderer['contents'];
      if (entries is! List) continue;

      for (final entry in entries) {
        if (entry is! Map) continue;
        final renderer =
            entry['searchSuggestionRenderer'] ??
            entry['historySuggestionRenderer'];
        if (renderer is! Map) continue;
        final navigation = renderer['navigationEndpoint'];
        final searchEndpoint = navigation is Map
            ? navigation['searchEndpoint']
            : null;
        final rawQuery = searchEndpoint is Map ? searchEndpoint['query'] : null;
        if (rawQuery is! String) continue;
        final suggestion = rawQuery.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (suggestion.isEmpty || !seen.add(suggestion.toLowerCase())) {
          continue;
        }
        suggestions.add(suggestion);
        if (suggestions.length == limit) {
          return List<String>.unmodifiable(suggestions);
        }
      }
    }
    return List<String>.unmodifiable(suggestions);
  }

  @override
  Future<List<InnerTubeSong>> searchVideos(
    String query, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    _validateResultLimit(limit);
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    final response = await _searchCatalog(
      normalizedQuery,
      filter: videosFilter,
    );
    return _parseLimitedResponse(response, _parser.parse, limit);
  }

  @override
  Future<List<InnerTubeAlbum>> searchAlbums(
    String query, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    _validateResultLimit(limit);
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    final response = await _searchCatalog(
      normalizedQuery,
      filter: albumsFilter,
    );
    return _parseLimitedResponse(response, _albumParser.parse, limit);
  }

  @override
  Future<List<InnerTubeArtist>> searchArtists(
    String query, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    _validateResultLimit(limit);
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      return const [];
    }

    final response = await _searchCatalog(
      normalizedQuery,
      filter: artistsFilter,
    );
    return _parseLimitedResponse(response, _artistSearchParser.parse, limit);
  }

  Future<InnerTubeHttpResponse> _searchCatalog(
    String query, {
    required String filter,
  }) async {
    var configuration = await _configuration();
    var response = await _requestSearch(query, filter, configuration);
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestSearch(query, filter, configuration);
    }

    if (response.statusCode < HttpStatus.ok ||
        response.statusCode >= HttpStatus.multipleChoices) {
      throw InnerTubeHttpException(response.statusCode, response.body);
    }

    return response;
  }

  @override
  Future<List<InnerTubeHomeSection>> getHome({
    int maxSections = 2,
    int maxItemsPerSection = 8,
  }) async {
    _ensureActive();
    if (maxSections < 1 || maxSections > maxHomeSections) {
      throw RangeError.range(maxSections, 1, maxHomeSections, 'maxSections');
    }
    if (maxItemsPerSection < 1 || maxItemsPerSection > maxResults) {
      throw RangeError.range(
        maxItemsPerSection,
        1,
        maxResults,
        'maxItemsPerSection',
      );
    }

    var configuration = await _configuration();
    var response = await _requestBrowse(
      configuration,
      browseId: 'FEmusic_home',
    );
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestBrowse(configuration, browseId: 'FEmusic_home');
    }

    var page = await _parseHomeResponse(
      response,
      _InnerTubeHomeResponseParser(
        parser: _homeParser,
        maxSections: maxSections,
        maxItemsPerSection: maxItemsPerSection,
      ),
    );
    final sections = <InnerTubeHomeSection>[];
    sections.addAll(page.sections);

    final requestedContinuationTokens = <String>{};
    var continuationRequests = 0;
    var continuation = page.continuation;
    while (sections.length < maxSections &&
        continuation != null &&
        continuationRequests < _maxHomeContinuationRequests &&
        requestedContinuationTokens.add(continuation)) {
      continuationRequests += 1;
      try {
        response = await _requestBrowse(
          configuration,
          continuation: continuation,
        );
        if (_needsFreshConfiguration(response.statusCode)) {
          configuration = await _freshConfiguration();
          response = await _requestBrowse(
            configuration,
            continuation: continuation,
          );
        }

        page = await _parseHomeResponse(
          response,
          _InnerTubeHomeResponseParser(
            parser: _homeParser,
            maxSections: maxSections - sections.length,
            maxItemsPerSection: maxItemsPerSection,
            seenVideoIds: page.seenVideoIds,
            seenBrowseIds: page.seenBrowseIds,
            seenArtistBrowseIds: page.seenArtistBrowseIds,
          ),
        );
        sections.addAll(page.sections);
        continuation = page.continuation;
      } on InnerTubeException {
        if (sections.isEmpty) {
          rethrow;
        }
        break;
      }
    }
    return List.unmodifiable(sections);
  }

  @override
  Future<List<InnerTubeMoodGenreSection>> getMoodsAndGenres({
    int maxSections = maxMoodGenreSections,
    int maxCategoriesPerSection = maxMoodGenreCategoriesPerSection,
  }) async {
    _ensureActive();
    _validateMoodGenreCatalogLimits(
      maxSections: maxSections,
      maxCategoriesPerSection: maxCategoriesPerSection,
    );
    final response = await _loadBrowseResponse(
      browseId: moodsAndGenresBrowseId,
    );
    return parseInnerTubeJson(
      response.body,
      _InnerTubeMoodCatalogResponseParser(
        parser: _moodsAndGenresParser,
        maxSections: maxSections,
        maxCategoriesPerSection: maxCategoriesPerSection,
      ).parse,
    );
  }

  @override
  Future<InnerTubeMoodGenrePage> getMoodOrGenre(
    InnerTubeBrowseTarget target, {
    int maxSections = maxHomeSections,
    int maxItemsPerSection = maxResults,
  }) async {
    _ensureActive();
    _validateHomeLimits(
      maxSections: maxSections,
      maxItemsPerSection: maxItemsPerSection,
      sectionLimit: maxMoodGenrePageSections,
    );
    final normalizedTarget = _validateMoodGenreTarget(target);
    final response = await _loadBrowseResponse(
      browseId: normalizedTarget.browseId,
      params: normalizedTarget.params,
    );
    return _parseMoodGenreResponse(
      response,
      maxSections: maxSections,
      maxItemsPerSection: maxItemsPerSection,
    );
  }

  @override
  Future<InnerTubeMoodGenrePage> getMoodOrGenreContinuation(
    String continuation, {
    int maxSections = maxHomeSections,
    int maxItemsPerSection = maxResults,
  }) async {
    _ensureActive();
    _validateHomeLimits(
      maxSections: maxSections,
      maxItemsPerSection: maxItemsPerSection,
      sectionLimit: maxMoodGenrePageSections,
    );
    final normalizedContinuation = _validateContinuation(continuation);
    final response = await _loadBrowseResponse(
      continuation: normalizedContinuation,
    );
    return _parseMoodGenreResponse(
      response,
      maxSections: maxSections,
      maxItemsPerSection: maxItemsPerSection,
      allowUntitledSections: true,
    );
  }

  Future<InnerTubeHttpResponse> _loadBrowseResponse({
    String? browseId,
    String? params,
    String? continuation,
  }) async {
    var configuration = await _configuration();
    var response = await _requestBrowse(
      configuration,
      browseId: browseId,
      params: params,
      continuation: continuation,
    );
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestBrowse(
        configuration,
        browseId: browseId,
        params: params,
        continuation: continuation,
      );
    }
    _validateJsonResponse(response);
    return response;
  }

  Future<InnerTubeMoodGenrePage> _parseMoodGenreResponse(
    InnerTubeHttpResponse response, {
    required int maxSections,
    required int maxItemsPerSection,
    bool allowUntitledSections = false,
  }) async {
    final page = await _parseHomeResponse(
      response,
      _InnerTubeHomeResponseParser(
        parser: _homeParser,
        maxSections: maxSections,
        maxItemsPerSection: maxItemsPerSection,
        allowUntitledSections: allowUntitledSections,
        sectionLimit: maxMoodGenrePageSections,
        validateContinuation: true,
      ),
    );
    return InnerTubeMoodGenrePage(
      sections: page.sections,
      continuation: page.continuation,
    );
  }

  Future<_ParsedInnerTubeHomeResponse> _parseHomeResponse(
    InnerTubeHttpResponse response,
    _InnerTubeHomeResponseParser parser,
  ) {
    _validateJsonResponse(response);
    return parseInnerTubeJson(response.body, parser.parse);
  }

  static String? _validatedResponseContinuation(Object? payload) {
    final continuation = _homeContinuationToken(payload);
    if (continuation == null) return null;
    try {
      return _validateContinuation(continuation);
    } on ArgumentError {
      return null;
    }
  }

  void _validateJsonResponse(InnerTubeHttpResponse response) {
    if (response.statusCode < HttpStatus.ok ||
        response.statusCode >= HttpStatus.multipleChoices) {
      throw InnerTubeHttpException(response.statusCode, response.body);
    }
  }

  static String? _homeContinuationToken(Object? payload) {
    return _findContinuationToken(
          payload,
          containerNames: const <String>[
            'nextContinuationData',
            'reloadContinuationData',
          ],
        ) ??
        _findContinuationToken(
          payload,
          containerNames: const <String>['continuationCommand'],
        );
  }

  static String? _findContinuationToken(
    Object? node, {
    required List<String> containerNames,
  }) {
    if (node is Map) {
      for (final containerName in containerNames) {
        final container = node[containerName];
        if (container is! Map) {
          continue;
        }
        final token = _nonEmptyText(
          container['continuation'] ?? container['token'],
        );
        if (token != null) {
          return token;
        }
      }
      for (final value in node.values) {
        final token = _findContinuationToken(
          value,
          containerNames: containerNames,
        );
        if (token != null) {
          return token;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final token = _findContinuationToken(
          value,
          containerNames: containerNames,
        );
        if (token != null) {
          return token;
        }
      }
    }
    return null;
  }

  static String? _nonEmptyText(Object? value) {
    final normalized = value?.toString().trim();
    return normalized == null || normalized.isEmpty ? null : normalized;
  }

  @override
  Future<List<InnerTubeSong>> getCollectionSongs(
    String browseId, {
    int limit = maxDetailResults,
  }) async => (await getCollectionDetail(browseId, limit: limit)).songs;

  @override
  Future<InnerTubeCollectionDetail> getCollectionDetail(
    String browseId, {
    int limit = maxDetailResults,
  }) async {
    _ensureActive();
    final normalizedBrowseId = browseId.trim();
    if (!_collectionBrowseIdPattern.hasMatch(normalizedBrowseId)) {
      throw ArgumentError.value(
        browseId,
        'browseId',
        'Must be a YouTube Music playlist browse ID beginning with VL.',
      );
    }
    _validateDetailResultLimit(limit);
    final page = await _getDetailPage(
      browseId: normalizedBrowseId,
      limit: limit,
      isAlbum: false,
    );
    final header = page.header;
    return InnerTubeCollectionDetail(
      browseId: normalizedBrowseId,
      title: header.title,
      subtitle: header.subtitle,
      thumbnailUrl: header.thumbnailUrl,
      songs: page.songs,
    );
  }

  @override
  Future<List<InnerTubeSong>> getAlbumSongs(
    String browseId, {
    int limit = maxDetailResults,
  }) async {
    _ensureActive();
    final normalizedBrowseId = browseId.trim();
    if (!_albumBrowseIdPattern.hasMatch(normalizedBrowseId)) {
      throw ArgumentError.value(
        browseId,
        'browseId',
        'Must be a YouTube Music album browse ID beginning with MPRE.',
      );
    }
    _validateDetailResultLimit(limit);
    final page = await _getDetailPage(
      browseId: normalizedBrowseId,
      limit: limit,
      isAlbum: true,
    );
    return page.songs;
  }

  Future<_InnerTubeDetailPage> _getDetailPage({
    required String browseId,
    required int limit,
    required bool isAlbum,
  }) async {
    var configuration = await _configuration();
    var response = await _requestBrowse(configuration, browseId: browseId);
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestBrowse(configuration, browseId: browseId);
    }

    _validateJsonResponse(response);
    var page = await parseInnerTubeJson(
      response.body,
      _InnerTubeDetailResponseParser(
        songParser: _parser,
        albumParser: _albumParser,
        isAlbum: isAlbum,
        parseHeader: !isAlbum,
        limit: limit,
      ).parse,
    );
    final initialHeader = page.header;
    final songs = <InnerTubeSong>[];
    final seenVideoIds = <String>{};

    void addPage(_ParsedInnerTubeDetailResponse page) {
      for (final song in page.songs) {
        if (seenVideoIds.add(song.videoId)) {
          songs.add(song);
          if (songs.length == limit) break;
        }
      }
    }

    addPage(page);
    final requestedContinuationTokens = <String>{};
    var continuationRequests = 0;
    var continuation = page.continuation;
    while (songs.length < limit &&
        continuation != null &&
        continuationRequests < maxDetailContinuationRequests &&
        requestedContinuationTokens.add(continuation)) {
      continuationRequests += 1;
      try {
        response = await _requestBrowse(
          configuration,
          continuation: continuation,
        );
        if (_needsFreshConfiguration(response.statusCode)) {
          configuration = await _freshConfiguration();
          response = await _requestBrowse(
            configuration,
            continuation: continuation,
          );
        }
        _validateJsonResponse(response);
        page = await parseInnerTubeJson(
          response.body,
          _InnerTubeDetailResponseParser(
            songParser: _parser,
            albumParser: _albumParser,
            isAlbum: isAlbum,
            // Continuations can start with duplicates from earlier pages;
            // inspect their full bounded batch before merging unique songs.
            limit: maxDetailResults,
            fallbackAlbumTitle: page.albumTitle,
            fallbackAlbumArtists: page.albumArtists,
            fallbackAlbumArtistBrowseIds: page.albumArtistBrowseIds,
          ).parse,
        );
        addPage(page);
        continuation = page.continuation;
      } on InnerTubeException {
        if (songs.isEmpty) rethrow;
        break;
      }
    }
    return _InnerTubeDetailPage(
      header: initialHeader,
      songs: List.unmodifiable(songs),
    );
  }

  Future<T> _parseLimitedResponse<T>(
    InnerTubeHttpResponse response,
    T Function(Object?, {required int limit}) parser,
    int limit,
  ) {
    _validateJsonResponse(response);
    return parseInnerTubeJson(
      response.body,
      _InnerTubeLimitedResponseParser(parser, limit).parse,
    );
  }

  @override
  Future<InnerTubeSong?> getSong(String videoId) async {
    _ensureActive();
    final normalizedVideoId = _validateVideoId(videoId);
    final response = await _getPlayerResponse(normalizedVideoId);
    return parseInnerTubeJson(
      response.body,
      _InnerTubeMetadataResponseParser(
        _playerParser.parse,
        normalizedVideoId,
      ).parse,
    );
  }

  @override
  Future<Duration?> getSongDuration(String videoId) {
    _ensureActive();
    final normalizedVideoId = _validateVideoId(videoId);
    final cached = _durationCache.remove(normalizedVideoId);
    if (cached != null) {
      // Reinsertion keeps the bounded map in least-recently-used order.
      _durationCache[normalizedVideoId] = cached;
      return Future<Duration?>.value(cached);
    }

    final inFlight = _durationLookupsInFlight[normalizedVideoId];
    if (inFlight != null) return inFlight;

    late final Future<Duration?> request;
    request = _loadSongDuration(normalizedVideoId)
        .then((duration) {
          if (!_disposed && duration != null && duration > Duration.zero) {
            _rememberSongDuration(normalizedVideoId, duration);
          }
          return duration;
        })
        .whenComplete(() {
          if (identical(_durationLookupsInFlight[normalizedVideoId], request)) {
            _durationLookupsInFlight.remove(normalizedVideoId);
          }
        });
    _durationLookupsInFlight[normalizedVideoId] = request;
    return request;
  }

  Future<InnerTubeHttpResponse> _getPlayerResponse(
    String normalizedVideoId,
  ) async {
    var configuration = await _configuration();
    var response = await _requestPlayer(normalizedVideoId, configuration);
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestPlayer(normalizedVideoId, configuration);
    }

    if (response.statusCode < HttpStatus.ok ||
        response.statusCode >= HttpStatus.multipleChoices) {
      throw InnerTubeHttpException(response.statusCode, response.body);
    }

    return response;
  }

  Future<Duration?> _loadSongDuration(String normalizedVideoId) async {
    final response = await _getPlayerResponse(normalizedVideoId);
    return parseInnerTubeJson(
      response.body,
      _InnerTubeMetadataResponseParser(
        _playerParser.parseDuration,
        normalizedVideoId,
      ).parse,
    );
  }

  @override
  Future<InnerTubeNextPage> getNext(
    String videoId, {
    bool radio = false,
    int limit = maxDetailResults,
  }) async {
    _ensureActive();
    final normalizedVideoId = _validateVideoId(videoId);
    _validateDetailResultLimit(limit);

    final requestedPlaylistId = radio ? 'RDAMVM$normalizedVideoId' : null;
    final page = await _loadNextPage(
      videoId: normalizedVideoId,
      playlistId: requestedPlaylistId,
      limit: limit,
    );
    if (!radio || page.songs.length > 1) {
      return page;
    }

    return _loadNextPage(videoId: normalizedVideoId, limit: limit);
  }

  @override
  Future<InnerTubeNextPage> getPlaylistNext(
    String playlistId, {
    String? videoId,
    int limit = maxDetailResults,
  }) {
    _ensureActive();
    final normalizedPlaylistId = playlistId.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{10,200}$').hasMatch(normalizedPlaylistId)) {
      throw ArgumentError.value(
        playlistId,
        'playlistId',
        'Must be a valid YouTube Music playlist id.',
      );
    }
    final normalizedVideoId = videoId == null
        ? null
        : _validateVideoId(videoId);
    _validateDetailResultLimit(limit);
    return _loadNextPage(
      videoId: normalizedVideoId,
      playlistId: normalizedPlaylistId,
      limit: limit,
    );
  }

  @override
  Future<InnerTubeNextPage> getNextContinuation(
    String continuation, {
    int limit = maxDetailResults,
  }) async {
    _ensureActive();
    final normalizedContinuation = _validateContinuation(continuation);
    _validateDetailResultLimit(limit);
    return _loadNextPage(continuation: normalizedContinuation, limit: limit);
  }

  Future<InnerTubeNextPage> _loadNextPage({
    String? videoId,
    String? playlistId,
    String? continuation,
    required int limit,
  }) async {
    var configuration = await _configuration();
    var response = await _requestNext(
      configuration,
      videoId: videoId,
      playlistId: playlistId,
      continuation: continuation,
    );
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestNext(
        configuration,
        videoId: videoId,
        playlistId: playlistId,
        continuation: continuation,
      );
    }
    return _parseLimitedResponse(response, _nextParser.parse, limit);
  }

  @override
  Future<InnerTubeRelatedPage> getRelated(
    String browseId, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    final normalizedBrowseId = _validateRelatedBrowseId(browseId);
    _validateResultLimit(limit);
    return _loadRelatedPage(browseId: normalizedBrowseId, limit: limit);
  }

  @override
  Future<InnerTubeRelatedPage> getRelatedContinuation(
    String continuation, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    final normalizedContinuation = _validateContinuation(continuation);
    _validateResultLimit(limit);
    return _loadRelatedPage(continuation: normalizedContinuation, limit: limit);
  }

  Future<InnerTubeRelatedPage> _loadRelatedPage({
    String? browseId,
    String? continuation,
    required int limit,
  }) async {
    var configuration = await _configuration();
    var response = await _requestBrowse(
      configuration,
      browseId: browseId,
      continuation: continuation,
    );
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestBrowse(
        configuration,
        browseId: browseId,
        continuation: continuation,
      );
    }
    return _parseLimitedResponse(response, _relatedParser.parse, limit);
  }

  @override
  Future<List<InnerTubeAlbum>> getArtistReleases(
    String artistBrowseId, {
    int limit = maxResults,
  }) async {
    _ensureActive();
    final normalizedBrowseId = artistBrowseId.trim();
    if (!_artistBrowseIdPattern.hasMatch(normalizedBrowseId)) {
      throw ArgumentError.value(
        artistBrowseId,
        'artistBrowseId',
        'Must be a valid YouTube Music artist browse ID.',
      );
    }
    _validateResultLimit(limit);

    var configuration = await _configuration();
    var response = await _requestBrowse(
      configuration,
      browseId: normalizedBrowseId,
    );
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestBrowse(
        configuration,
        browseId: normalizedBrowseId,
      );
    }
    return _parseLimitedResponse(response, _albumParser.parse, limit);
  }

  @override
  Future<InnerTubeArtistProfile> getArtistProfile(
    String artistBrowseId, {
    String? fallbackName,
    String? fallbackThumbnailUrl,
    int songLimit = maxResults,
    int releaseLimit = maxResults,
  }) async {
    _ensureActive();
    final normalizedBrowseId = artistBrowseId.trim();
    if (!_artistBrowseIdPattern.hasMatch(normalizedBrowseId)) {
      throw ArgumentError.value(
        artistBrowseId,
        'artistBrowseId',
        'Must be a valid YouTube Music artist browse ID.',
      );
    }
    _validateResultLimit(songLimit);
    _validateResultLimit(releaseLimit);

    var configuration = await _configuration();
    var response = await _requestBrowse(
      configuration,
      browseId: normalizedBrowseId,
    );
    if (_needsFreshConfiguration(response.statusCode)) {
      configuration = await _freshConfiguration();
      response = await _requestBrowse(
        configuration,
        browseId: normalizedBrowseId,
      );
    }
    _validateJsonResponse(response);
    final profile = await parseInnerTubeJson(
      response.body,
      _InnerTubeArtistResponseParser(
        parser: _artistParser,
        browseId: normalizedBrowseId,
        fallbackName: fallbackName,
        fallbackThumbnailUrl: fallbackThumbnailUrl,
        songLimit: songLimit,
        releaseLimit: releaseLimit,
      ).parse,
    );
    return _enrichArtistSongDurations(profile);
  }

  @override
  Future<InnerTubeArtistSongsDetail> getArtistSongs(
    InnerTubeBrowseTarget target, {
    int limit = maxArtistSongs,
  }) async {
    _ensureActive();
    final browseId = target.browseId.trim();
    final params = target.params.trim();
    if (!_genericBrowseIdPattern.hasMatch(browseId)) {
      throw ArgumentError.value(target.browseId, 'target.browseId');
    }
    if (params.length > 8192 || _containsControlCharacter(params)) {
      throw ArgumentError.value(target.params, 'target.params');
    }
    if (limit < 1 || limit > maxArtistSongs) {
      throw RangeError.range(limit, 1, maxArtistSongs, 'limit');
    }
    var configuration = await _configuration();

    Future<_ParsedInnerTubeArtistSongsPage> requestPage({
      String? continuation,
    }) async {
      Future<InnerTubeHttpResponse> send() => _requestBrowse(
        configuration,
        browseId: continuation == null ? browseId : null,
        params: continuation == null && params.isNotEmpty ? params : null,
        continuation: continuation,
      );
      var response = await send();
      if (_needsFreshConfiguration(response.statusCode)) {
        configuration = await _freshConfiguration();
        response = await send();
      }
      _validateJsonResponse(response);
      return parseInnerTubeJson(
        response.body,
        _InnerTubeArtistSongsResponseParser(_parser).parse,
      );
    }

    var page = await requestPage();
    final advertisedCount = page.totalSongCount;
    final songs = <InnerTubeSong>[];
    final seenVideoIds = <String>{};
    var truncated = false;
    void addPage(_ParsedInnerTubeArtistSongsPage page) {
      truncated |= page.truncated;
      for (final song in page.songs) {
        if (!seenVideoIds.add(song.videoId)) continue;
        if (songs.length == limit) {
          truncated = true;
          break;
        }
        songs.add(song);
      }
    }

    addPage(page);
    var continuation = page.continuation;
    final requestedTokens = <String>{};
    while (songs.length < limit &&
        continuation != null &&
        requestedTokens.length < maxArtistSongsContinuationRequests &&
        requestedTokens.add(continuation)) {
      try {
        page = await requestPage(continuation: continuation);
        addPage(page);
        continuation = page.continuation;
      } on InnerTubeException {
        // Keep the playable prefix, explicitly marked as incomplete.
        break;
      }
    }
    final isComplete = continuation == null && !truncated;
    return InnerTubeArtistSongsDetail(
      songs: songs,
      isComplete: isComplete,
      totalSongCount: advertisedCount != null && advertisedCount >= songs.length
          ? advertisedCount
          : isComplete
          ? songs.length
          : null,
    );
  }

  @override
  Future<InnerTubeArtistReleaseCatalog> getArtistReleaseCatalog(
    InnerTubeBrowseTarget target, {
    int limit = maxArtistReleases,
  }) async {
    _ensureActive();
    final browseId = target.browseId.trim();
    final params = target.params.trim();
    if (!_genericBrowseIdPattern.hasMatch(browseId)) {
      throw ArgumentError.value(target.browseId, 'target.browseId');
    }
    if (params.length > 8192 || _containsControlCharacter(params)) {
      throw ArgumentError.value(target.params, 'target.params');
    }
    if (limit < 1 || limit > maxArtistReleases) {
      throw RangeError.range(limit, 1, maxArtistReleases, 'limit');
    }

    var page = await _loadArtistReleaseCatalogPage(
      browseId: browseId,
      params: params,
    );
    final releases = <InnerTubeAlbum>[];
    final seenBrowseIds = <String>{};
    var truncated = false;
    void addPage(List<InnerTubeAlbum> pageReleases) {
      for (final release in pageReleases) {
        if (!seenBrowseIds.add(release.browseId)) continue;
        if (releases.length == limit) {
          truncated = true;
          break;
        }
        releases.add(release);
      }
    }

    addPage(page.releases);
    var continuation = page.continuation;
    final requestedTokens = <String>{};
    while (releases.length < limit &&
        continuation != null &&
        requestedTokens.length < maxArtistReleaseContinuationRequests &&
        requestedTokens.add(continuation)) {
      try {
        page = await _loadArtistReleaseCatalogPage(continuation: continuation);
      } on InnerTubeException {
        // Keep the loaded catalog prefix and report it as incomplete.
        truncated = true;
        break;
      }
      addPage(page.releases);
      continuation = page.continuation;
    }
    if (continuation != null &&
        (releases.length == limit ||
            requestedTokens.length >= maxArtistReleaseContinuationRequests ||
            requestedTokens.contains(continuation))) {
      truncated = true;
    }
    return InnerTubeArtistReleaseCatalog(
      releases: releases,
      isComplete: !truncated,
    );
  }

  Future<_ParsedInnerTubeArtistReleasePage> _loadArtistReleaseCatalogPage({
    String? browseId,
    String? params,
    String? continuation,
  }) async {
    final response = await _loadBrowseResponse(
      browseId: browseId,
      params: params,
      continuation: continuation,
    );
    return parseInnerTubeJson(
      response.body,
      _InnerTubeArtistReleaseCatalogResponseParser(_albumParser).parse,
    );
  }

  /// Artist browse shelves commonly omit their duration column even though
  /// the player endpoint exposes an exact `lengthSeconds` for the same ID.
  /// Resolve only missing values, with a small worker pool, and retain every
  /// richer field parsed from the profile response.
  Future<InnerTubeArtistProfile> _enrichArtistSongDurations(
    InnerTubeArtistProfile profile,
  ) async {
    final songs = profile.popularSongs;
    final missingIndexes = <int>[
      for (var index = 0; index < songs.length; index++)
        if (songs[index].duration == null) index,
    ];
    if (missingIndexes.isEmpty) {
      return profile;
    }

    final enrichedSongs = List<InnerTubeSong>.of(songs);
    var cursor = 0;

    Future<void> resolveNext() async {
      while (cursor < missingIndexes.length) {
        final missingIndex = missingIndexes[cursor++];
        try {
          final duration = await getSongDuration(songs[missingIndex].videoId);
          if (duration != null) {
            enrichedSongs[missingIndex] = _copySongWithDuration(
              songs[missingIndex],
              duration,
            );
          }
        } catch (_) {
          // Duration enrichment is optional. A transient player-endpoint
          // failure must not prevent the artist profile itself from opening.
        }
      }
    }

    final workerCount = math.min(
      _artistDurationLookupConcurrency,
      missingIndexes.length,
    );
    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => resolveNext()),
    );

    return InnerTubeArtistProfile(
      artist: profile.artist,
      popularSongs: enrichedSongs,
      albums: profile.albums,
      singles: profile.singles,
      relatedArtists: profile.relatedArtists,
      description: profile.description,
      subscriberCount: profile.subscriberCount,
      monthlyListenerCount: profile.monthlyListenerCount,
      channelId: profile.channelId,
      playPlaylistId: profile.playPlaylistId,
      radioPlaylistId: profile.radioPlaylistId,
      radioSeedVideoId: profile.radioSeedVideoId,
      isSubscribed: profile.isSubscribed,
      songsBrowseTarget: profile.songsBrowseTarget,
      albumsBrowseTarget: profile.albumsBrowseTarget,
      singlesBrowseTarget: profile.singlesBrowseTarget,
    );
  }

  InnerTubeSong _copySongWithDuration(InnerTubeSong song, Duration duration) {
    return InnerTubeSong(
      videoId: song.videoId,
      title: song.title,
      artists: song.artists,
      artistBrowseIds: song.artistBrowseIds,
      album: song.album,
      albumBrowseId: song.albumBrowseId,
      duration: duration,
      thumbnailUrl: song.thumbnailUrl,
    );
  }

  String _validateVideoId(String videoId) {
    final normalizedVideoId = videoId.trim();
    if (!_videoIdPattern.hasMatch(normalizedVideoId)) {
      throw ArgumentError.value(
        videoId,
        'videoId',
        'Must be an 11-character YouTube video ID.',
      );
    }
    return normalizedVideoId;
  }

  static String _validateContinuation(String continuation) {
    final normalized = continuation.trim();
    if (normalized.isEmpty ||
        normalized.length > 4096 ||
        _containsControlCharacter(normalized)) {
      throw ArgumentError.value(
        continuation,
        'continuation',
        'Must be a bounded YouTube continuation token without control characters.',
      );
    }
    return normalized;
  }

  void _validateMoodGenreCatalogLimits({
    required int maxSections,
    required int maxCategoriesPerSection,
  }) {
    if (maxSections < 1 || maxSections > maxMoodGenreSections) {
      throw RangeError.range(
        maxSections,
        1,
        maxMoodGenreSections,
        'maxSections',
      );
    }
    if (maxCategoriesPerSection < 1 ||
        maxCategoriesPerSection > maxMoodGenreCategoriesPerSection) {
      throw RangeError.range(
        maxCategoriesPerSection,
        1,
        maxMoodGenreCategoriesPerSection,
        'maxCategoriesPerSection',
      );
    }
  }

  void _validateHomeLimits({
    required int maxSections,
    required int maxItemsPerSection,
    int sectionLimit = maxHomeSections,
  }) {
    if (maxSections < 1 || maxSections > sectionLimit) {
      throw RangeError.range(maxSections, 1, sectionLimit, 'maxSections');
    }
    if (maxItemsPerSection < 1 || maxItemsPerSection > maxResults) {
      throw RangeError.range(
        maxItemsPerSection,
        1,
        maxResults,
        'maxItemsPerSection',
      );
    }
  }

  InnerTubeBrowseTarget _validateMoodGenreTarget(InnerTubeBrowseTarget target) {
    final browseId = target.browseId.trim();
    if (!_genericBrowseIdPattern.hasMatch(browseId)) {
      throw ArgumentError.value(
        target.browseId,
        'target.browseId',
        'Must be a bounded YouTube Music browse ID.',
      );
    }
    final params = target.params.trim();
    if (params.isEmpty ||
        params.length > 8192 ||
        _containsControlCharacter(params)) {
      throw ArgumentError.value(
        target.params,
        'target.params',
        'Must be a bounded opaque browse parameter without control characters.',
      );
    }
    return InnerTubeBrowseTarget(browseId: browseId, params: params);
  }

  static bool _containsControlCharacter(String value) =>
      value.contains(RegExp(r'[\x00-\x1F\x7F]'));

  String _validateRelatedBrowseId(String browseId) {
    final normalized = browseId.trim();
    if (!_relatedBrowseIdPattern.hasMatch(normalized)) {
      throw ArgumentError.value(
        browseId,
        'browseId',
        'Must be a valid YouTube Music related browse ID.',
      );
    }
    return normalized;
  }

  Future<InnerTubeHttpResponse> _requestSearch(
    String query,
    String filter,
    InnerTubeConfiguration configuration,
  ) async {
    final uri = _endpoint.replace(
      queryParameters: <String, String>{
        ..._endpoint.queryParameters,
        'key': configuration.apiKey,
        'prettyPrint': 'false',
      },
    );
    final body = <String, Object>{
      'context': <String, Object>{
        'client': <String, Object>{
          'clientName': configuration.clientName,
          'clientVersion': configuration.clientVersion,
          'hl': _language,
          'gl': _region,
          'visitorData': configuration.visitorData,
        },
      },
      'query': query,
      'params': filter,
    };

    return _sendWithRetry(
      () => _transport.postJson(
        uri,
        headers: <String, String>{
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
          'Origin': 'https://music.youtube.com',
          HttpHeaders.refererHeader: 'https://music.youtube.com/',
          HttpHeaders.userAgentHeader: _userAgent,
          'X-YouTube-Client-Name': configuration.contextClientName,
          'X-YouTube-Client-Version': configuration.clientVersion,
          'X-Goog-Visitor-Id': configuration.visitorData,
        },
        body: body,
        timeout: _requestTimeout,
      ),
    );
  }

  Future<InnerTubeHttpResponse> _requestSuggestions(
    String query,
    InnerTubeConfiguration configuration,
  ) async {
    final uri = _suggestionsEndpoint.replace(
      queryParameters: <String, String>{
        ..._suggestionsEndpoint.queryParameters,
        'key': configuration.apiKey,
        'prettyPrint': 'false',
      },
    );
    final body = <String, Object>{
      'context': <String, Object>{
        'client': <String, Object>{
          'clientName': configuration.clientName,
          'clientVersion': configuration.clientVersion,
          'hl': _language,
          'gl': _region,
          'visitorData': configuration.visitorData,
        },
      },
      'input': query,
    };
    final timeout = _requestTimeout <= _suggestionTimeout
        ? _requestTimeout
        : _suggestionTimeout;

    // Suggestions are speculative and become obsolete as the user types.
    // Avoid the longer catalog retry/backoff budget for this endpoint.
    for (var attempt = 0; attempt < 2; attempt++) {
      _ensureActive();
      late final InnerTubeHttpResponse response;
      try {
        response = await _transport.postJson(
          uri,
          headers: <String, String>{
            HttpHeaders.acceptHeader: 'application/json',
            HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
            'Origin': 'https://music.youtube.com',
            HttpHeaders.refererHeader: 'https://music.youtube.com/',
            HttpHeaders.userAgentHeader: _userAgent,
            'X-YouTube-Client-Name': configuration.contextClientName,
            'X-YouTube-Client-Version': configuration.clientVersion,
            'X-Goog-Visitor-Id': configuration.visitorData,
          },
          body: body,
          timeout: timeout,
        );
      } on Object catch (error, stackTrace) {
        if (attempt == 0 && _isRetryableTransportError(error)) {
          await _retryDelay(_suggestionRetryDelay);
          continue;
        }
        Error.throwWithStackTrace(_translateRequestError(error), stackTrace);
      }
      if (attempt == 0 &&
          response.statusCode >= HttpStatus.internalServerError) {
        await _retryDelay(_suggestionRetryDelay);
        continue;
      }
      return response;
    }
    throw StateError('Suggestions retry loop ended without a result.');
  }

  Future<InnerTubeHttpResponse> _requestPlayer(
    String videoId,
    InnerTubeConfiguration configuration,
  ) async {
    final uri = _playerEndpoint.replace(
      queryParameters: <String, String>{
        ..._playerEndpoint.queryParameters,
        'key': configuration.apiKey,
        'prettyPrint': 'false',
      },
    );
    final body = <String, Object>{
      'context': <String, Object>{
        'client': <String, Object>{
          'clientName': configuration.clientName,
          'clientVersion': configuration.clientVersion,
          'hl': _language,
          'gl': _region,
          'visitorData': configuration.visitorData,
        },
      },
      'videoId': videoId,
    };

    return _sendWithRetry(
      () => _transport.postJson(
        uri,
        headers: <String, String>{
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
          'Origin': 'https://music.youtube.com',
          HttpHeaders.refererHeader: 'https://music.youtube.com/',
          HttpHeaders.userAgentHeader: _userAgent,
          'X-YouTube-Client-Name': configuration.contextClientName,
          'X-YouTube-Client-Version': configuration.clientVersion,
          'X-Goog-Visitor-Id': configuration.visitorData,
        },
        body: body,
        timeout: _requestTimeout,
      ),
    );
  }

  Future<InnerTubeHttpResponse> _requestNext(
    InnerTubeConfiguration configuration, {
    String? videoId,
    String? playlistId,
    String? continuation,
  }) async {
    final hasInitialEndpoint = videoId != null || playlistId != null;
    if (hasInitialEndpoint == (continuation != null)) {
      throw ArgumentError(
        'Provide either an initial video/playlist endpoint or a continuation.',
      );
    }
    final uri = _nextEndpoint.replace(
      queryParameters: <String, String>{
        ..._nextEndpoint.queryParameters,
        'key': configuration.apiKey,
        'prettyPrint': 'false',
      },
    );
    final body = <String, Object>{
      'context': <String, Object>{
        'client': <String, Object>{
          'clientName': configuration.clientName,
          'clientVersion': configuration.clientVersion,
          'hl': _language,
          'gl': _region,
          'visitorData': configuration.visitorData,
        },
      },
      'videoId': ?videoId,
      'playlistId': ?playlistId,
      'continuation': ?continuation,
      if (hasInitialEndpoint) 'isAudioOnly': true,
      if (videoId != null) 'params': 'wAEB',
    };

    return _sendWithRetry(
      () => _transport.postJson(
        uri,
        headers: <String, String>{
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
          'Origin': 'https://music.youtube.com',
          HttpHeaders.refererHeader: 'https://music.youtube.com/',
          HttpHeaders.userAgentHeader: _userAgent,
          'X-YouTube-Client-Name': configuration.contextClientName,
          'X-YouTube-Client-Version': configuration.clientVersion,
          'X-Goog-Visitor-Id': configuration.visitorData,
        },
        body: body,
        timeout: _requestTimeout,
      ),
    );
  }

  Future<InnerTubeHttpResponse> _requestBrowse(
    InnerTubeConfiguration configuration, {
    String? browseId,
    String? params,
    String? continuation,
  }) async {
    if ((browseId == null) == (continuation == null)) {
      throw ArgumentError(
        'Exactly one of browseId or continuation must be provided.',
      );
    }
    if (params != null && browseId == null) {
      throw ArgumentError('Browse params require an initial browse ID.');
    }
    final uri = _browseEndpoint.replace(
      queryParameters: <String, String>{
        ..._browseEndpoint.queryParameters,
        'key': configuration.apiKey,
        'prettyPrint': 'false',
      },
    );
    final body = <String, Object>{
      'context': <String, Object>{
        'client': <String, Object>{
          'clientName': configuration.clientName,
          'clientVersion': configuration.clientVersion,
          'hl': _language,
          'gl': _region,
          'visitorData': configuration.visitorData,
        },
      },
      'browseId': ?browseId,
      'params': ?params,
      'continuation': ?continuation,
    };

    return _sendWithRetry(
      () => _transport.postJson(
        uri,
        headers: <String, String>{
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.contentTypeHeader: 'application/json; charset=UTF-8',
          'Origin': 'https://music.youtube.com',
          HttpHeaders.refererHeader: 'https://music.youtube.com/',
          HttpHeaders.userAgentHeader: _userAgent,
          'X-YouTube-Client-Name': configuration.contextClientName,
          'X-YouTube-Client-Version': configuration.clientVersion,
          'X-Goog-Visitor-Id': configuration.visitorData,
        },
        body: body,
        timeout: _requestTimeout,
      ),
    );
  }

  bool _needsFreshConfiguration(int statusCode) {
    return statusCode == HttpStatus.badRequest ||
        statusCode == HttpStatus.unauthorized ||
        statusCode == HttpStatus.forbidden;
  }

  Future<InnerTubeHttpResponse> _sendWithRetry(
    Future<InnerTubeHttpResponse> Function() send,
  ) async {
    Object? lastError;
    StackTrace? lastStackTrace;
    for (var attempt = 1; attempt <= _retryPolicy.maxAttempts; attempt++) {
      _ensureActive();
      InnerTubeHttpResponse? response;
      try {
        response = await send();
      } on Object catch (error, stackTrace) {
        if (!_isRetryableTransportError(error)) {
          Error.throwWithStackTrace(_translateRequestError(error), stackTrace);
        }
        lastError = error;
        lastStackTrace = stackTrace;
      }

      if (response != null &&
          (!_retryPolicy.shouldRetryStatus(response.statusCode) ||
              attempt == _retryPolicy.maxAttempts)) {
        return response;
      }

      if (attempt == _retryPolicy.maxAttempts) {
        final error = lastError;
        if (error != null) {
          Error.throwWithStackTrace(
            _translateRequestError(error),
            lastStackTrace ?? StackTrace.current,
          );
        }
        return response!;
      }

      final delay = _retryPolicy.delayBeforeRetry(
        retryNumber: attempt,
        response: response,
        now: _retryClock(),
      );
      if (delay > Duration.zero) {
        await _retryDelay(delay);
      }
      _ensureActive();
    }
    throw StateError('InnerTube retry loop ended without a result.');
  }

  bool _isRetryableTransportError(Object error) {
    return error is TimeoutException ||
        error is SocketException ||
        error is HttpException ||
        error is InnerTubeTimeoutException ||
        error is InnerTubeTransportException;
  }

  Object _translateRequestError(Object error) {
    if (error is InnerTubeException) {
      return error;
    }
    if (error is TimeoutException) {
      return const InnerTubeTimeoutException();
    }
    if (error is SocketException || error is HttpException) {
      return InnerTubeTransportException(error);
    }
    if (error is FormatException) {
      return InnerTubeFormatException(error.message);
    }
    return error;
  }

  Future<InnerTubeConfiguration> _configuration() {
    return _configurationFuture ??= _guardConfigurationLoad(
      _loadConfiguration(preferPersistedVisitorData: true),
    );
  }

  Future<InnerTubeConfiguration> _freshConfiguration() {
    final existing = _freshConfigurationFuture;
    if (existing != null) {
      return existing;
    }
    final load = _guardConfigurationLoad(
      _loadConfiguration(preferPersistedVisitorData: false),
    );
    _configurationFuture = load;
    _freshConfigurationFuture = load;
    load.then<void>(
      (_) {
        if (identical(_freshConfigurationFuture, load)) {
          _freshConfigurationFuture = null;
        }
      },
      onError: (Object _, StackTrace _) {
        if (identical(_freshConfigurationFuture, load)) {
          _freshConfigurationFuture = null;
        }
      },
    );
    return load;
  }

  Future<InnerTubeConfiguration> _guardConfigurationLoad(
    Future<InnerTubeConfiguration> load,
  ) {
    late final Future<InnerTubeConfiguration> guarded;
    guarded = load.catchError((Object error) {
      if (identical(_configurationFuture, guarded)) {
        _configurationFuture = null;
      }
      throw error;
    });
    return guarded;
  }

  Future<InnerTubeConfiguration> _loadConfiguration({
    required bool preferPersistedVisitorData,
  }) async {
    final uri = _bootstrapUri.replace(
      queryParameters: <String, String>{
        ..._bootstrapUri.queryParameters,
        'hl': _language,
        'gl': _region,
      },
    );
    final response = await _sendWithRetry(
      () => _transport.get(
        uri,
        headers: <String, String>{
          HttpHeaders.acceptHeader: 'text/html,application/xhtml+xml',
          HttpHeaders.userAgentHeader: _userAgent,
        },
        timeout: _requestTimeout,
      ),
    );
    if (response.statusCode < HttpStatus.ok ||
        response.statusCode >= HttpStatus.multipleChoices) {
      throw InnerTubeHttpException(response.statusCode, response.body);
    }
    final bootstrapConfiguration = await transformInBackground(
      response.body,
      _bootstrapParser.parse,
      inputSize: response.body.length,
    );
    final store = _visitorDataStore;
    if (store == null) {
      return bootstrapConfiguration;
    }

    String? persistedVisitorData;
    if (preferPersistedVisitorData) {
      try {
        final stored = (await store.read())?.trim();
        if (stored != null && stored.isNotEmpty && stored.length <= 4096) {
          persistedVisitorData = stored;
        }
      } on Object {
        // Persistence is an optional optimization. A storage failure must not
        // make catalog requests unusable.
      }
    }

    final visitorData =
        persistedVisitorData ?? bootstrapConfiguration.visitorData;
    if (persistedVisitorData == null) {
      try {
        await store.write(visitorData);
      } on Object {
        // Continue with the fresh bootstrap identity when persistence fails.
      }
    }
    return InnerTubeConfiguration(
      apiKey: bootstrapConfiguration.apiKey,
      clientVersion: bootstrapConfiguration.clientVersion,
      visitorData: visitorData,
      clientName: bootstrapConfiguration.clientName,
      contextClientName: bootstrapConfiguration.contextClientName,
    );
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _durationCache.clear();
    _durationLookupsInFlight.clear();
    _transport.close();
  }

  void _rememberSongDuration(String videoId, Duration duration) {
    _durationCache.remove(videoId);
    _durationCache[videoId] = duration;
    while (_durationCache.length > _durationCacheCapacity) {
      _durationCache.remove(_durationCache.keys.first);
    }
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('The InnerTube search service is disposed.');
    }
  }

  void _validateResultLimit(int limit) {
    if (limit < 1 || limit > maxResults) {
      throw RangeError.range(limit, 1, maxResults, 'limit');
    }
  }

  void _validateDetailResultLimit(int limit) {
    if (limit < 1 || limit > maxDetailResults) {
      throw RangeError.range(limit, 1, maxDetailResults, 'limit');
    }
  }

  static final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static final RegExp _genericBrowseIdPattern = RegExp(
    r'^[A-Za-z0-9_-]{2,256}$',
  );
  static final RegExp _albumBrowseIdPattern = RegExp(
    r'^MPRE[A-Za-z0-9_-]{1,200}$',
  );
  static final RegExp _collectionBrowseIdPattern = RegExp(
    r'^VL[A-Za-z0-9_-]{1,200}$',
  );
  static final RegExp _relatedBrowseIdPattern = RegExp(
    r'^[A-Za-z0-9_-]{2,200}$',
  );
  static final RegExp _artistBrowseIdPattern = RegExp(
    r'^(?:UC|MPLA)[A-Za-z0-9_-]{2,200}$',
  );
}


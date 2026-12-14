part of 'innertube_search_service.dart';

class InnerTubeAlbumParser {
  const InnerTubeAlbumParser({
    this._songParser = const InnerTubeSearchParser(),
  });

  final InnerTubeSearchParser _songParser;

  List<InnerTubeAlbum> parse(Object? payload, {int limit = 20}) {
    _validateSearchLimit(limit);
    return _parseAlbums(payload, limit: limit);
  }

  /// Parses a bounded release-catalog page rather than a search result page.
  List<InnerTubeAlbum> parseCatalog(
    Object? payload, {
    int limit = InnerTubeSearchService.maxArtistReleases,
  }) {
    _validateArtistReleaseLimit(limit);
    return _parseAlbums(payload, limit: limit);
  }

  List<InnerTubeAlbum> _parseAlbums(Object? payload, {required int limit}) {
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music album search response must be a JSON object.',
      );
    }

    final albums = <InnerTubeAlbum>[];
    final seenBrowseIds = <String>{};
    for (final candidate in _albumItemRenderers(payload)) {
      final album = candidate.isTwoRow
          ? _parseTwoRowAlbum(candidate.renderer)
          : _parseResponsiveAlbum(candidate.renderer);
      if (album == null || !seenBrowseIds.add(album.browseId)) {
        continue;
      }
      albums.add(album);
      if (albums.length == limit) {
        break;
      }
    }
    return List.unmodifiable(albums);
  }

  List<InnerTubeSong> parseSongs(
    Object? payload, {
    int limit = innerTubeDetailResultLimit,
  }) => _parseSongPage(payload, limit: limit).songs;

  _InnerTubeAlbumSongPage _parseSongPage(
    Object? payload, {
    required int limit,
    String? fallbackAlbumTitle,
    List<String> fallbackAlbumArtists = const [],
    List<String?> fallbackAlbumArtistBrowseIds = const [],
  }) {
    _validateSongLimit(limit);
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music album response must be a JSON object.',
      );
    }

    final header = _findAlbumHeader(payload);
    final headerAlbumTitle = header == null
        ? null
        : _textFromRenderer(header['title']);
    final headerAlbumArtistMetadata = header == null
        ? const _InnerTubeArtists(names: [], browseIds: [])
        : _headerArtists(header);
    final albumTitle = headerAlbumTitle ?? fallbackAlbumTitle;
    final albumArtists = headerAlbumArtistMetadata.names.isEmpty
        ? fallbackAlbumArtists
        : headerAlbumArtistMetadata.names;
    final albumArtistBrowseIds = headerAlbumArtistMetadata.names.isEmpty
        ? _alignedArtistBrowseIds(
            fallbackAlbumArtists,
            fallbackAlbumArtistBrowseIds,
          )
        : headerAlbumArtistMetadata.browseIds;
    final trackShelf = _findAlbumTrackShelf(payload);
    final songs = _songParser.parseDetailSongs(
      trackShelf ?? payload,
      limit: limit,
    );
    return _InnerTubeAlbumSongPage(
      albumTitle: albumTitle,
      albumArtists: List.unmodifiable(albumArtists),
      albumArtistBrowseIds: List.unmodifiable(albumArtistBrowseIds),
      songs: List.unmodifiable(
        songs.map((song) {
          final artists = <String>[];
          final artistBrowseIds = <String?>[];
          for (var index = 0; index < song.artists.length; index += 1) {
            final artist = _songParser._artistText(song.artists[index]);
            if (artist == null) {
              continue;
            }
            artists.add(artist);
            artistBrowseIds.add(
              index < song.artistBrowseIds.length
                  ? song.artistBrowseIds[index]
                  : null,
            );
          }
          final resolvedArtists = artists.isEmpty ? albumArtists : artists;
          final resolvedArtistBrowseIds = artists.isEmpty
              ? albumArtistBrowseIds
              : artistBrowseIds;
          final songAlbum = song.album ?? albumTitle;
          return InnerTubeSong(
            videoId: song.videoId,
            title: song.title,
            artists: resolvedArtists,
            artistBrowseIds: resolvedArtistBrowseIds,
            album: songAlbum,
            duration: song.duration,
            thumbnailUrl: song.thumbnailUrl,
          );
        }),
      ),
    );
  }

  InnerTubeAlbum? _parseResponsiveAlbum(Map<dynamic, dynamic> renderer) {
    final columns = _songParser
        ._maps(renderer['flexColumns'])
        .toList(growable: false);
    final titleRuns = columns.isEmpty
        ? const <Map<dynamic, dynamic>>[]
        : _songParser._columnRuns(columns.first).toList(growable: false);
    final title = _songParser._firstText(titleRuns);
    final browseId =
        _findAlbumBrowseId(renderer['navigationEndpoint']) ??
        _findAlbumBrowseId(titleRuns);
    if (title == null || browseId == null) {
      return null;
    }

    final metadataRuns = <Map<dynamic, dynamic>>[];
    for (final column in columns.skip(1)) {
      metadataRuns.addAll(_songParser._columnRuns(column));
    }
    final metadata = _parseMetadata(metadataRuns);
    return InnerTubeAlbum(
      browseId: browseId,
      title: title,
      artists: metadata.artists,
      artistBrowseIds: metadata.artistBrowseIds,
      year: metadata.year,
      type: metadata.type,
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
      playlistId: _findPlaylistId(renderer),
    );
  }

  InnerTubeAlbum? _parseTwoRowAlbum(Map<dynamic, dynamic> renderer) {
    final title = _textFromRenderer(renderer['title']);
    final browseId =
        _findAlbumBrowseId(renderer['navigationEndpoint']) ??
        _findAlbumBrowseId(renderer['title']);
    if (title == null || browseId == null) {
      return null;
    }
    final metadata = _parseMetadata(_songParser._runs(renderer['subtitle']));
    return InnerTubeAlbum(
      browseId: browseId,
      title: title,
      artists: metadata.artists,
      artistBrowseIds: metadata.artistBrowseIds,
      year: metadata.year,
      type: metadata.type,
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
      playlistId: _findPlaylistId(renderer),
    );
  }

  _InnerTubeAlbumMetadata _parseMetadata(Iterable<Map<dynamic, dynamic>> runs) {
    final artists = <String>[];
    final artistBrowseIds = <String?>[];
    final untypedText = <String>[];
    String? year;
    for (final run in runs) {
      final text = _songParser._text(run['text']);
      if (text == null || _songParser._isSeparator(text)) {
        continue;
      }
      final pageType = _songParser._browsePageType(run);
      if (pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
        final artistText = _songParser._artistText(run['text']);
        if (artistText != null) {
          final existingIndex = artists.indexOf(artistText);
          final browseId = _songParser._browseId(run);
          if (existingIndex < 0) {
            artists.add(artistText);
            artistBrowseIds.add(browseId);
          } else if (artistBrowseIds[existingIndex] == null) {
            artistBrowseIds[existingIndex] = browseId;
          }
        }
      } else if (_yearPattern.hasMatch(text) && year == null) {
        year = text;
      } else if (pageType != 'MUSIC_PAGE_TYPE_ALBUM') {
        final genericText = _songParser._artistText(run['text']);
        if (genericText != null) {
          untypedText.add(genericText);
        }
      }
    }

    final type = untypedText.isEmpty ? null : untypedText.first;
    if (artists.isEmpty && untypedText.length > 1) {
      for (final candidate in untypedText.skip(1)) {
        if (!artists.contains(candidate)) {
          artists.add(candidate);
          artistBrowseIds.add(null);
        }
      }
    }
    return _InnerTubeAlbumMetadata(
      artists: List.unmodifiable(artists),
      artistBrowseIds: List.unmodifiable(artistBrowseIds),
      year: year,
      type: type,
    );
  }

  Iterable<_InnerTubeAlbumRenderer> _albumItemRenderers(Object? node) sync* {
    if (node is Map) {
      final responsive = node['musicResponsiveListItemRenderer'];
      if (responsive is Map) {
        yield _InnerTubeAlbumRenderer(responsive, isTwoRow: false);
      }
      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map) {
        yield _InnerTubeAlbumRenderer(twoRow, isTwoRow: true);
      }
      for (final value in node.values) {
        yield* _albumItemRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _albumItemRenderers(value);
      }
    }
  }

  String? _findAlbumBrowseId(Object? node) {
    if (node is Map) {
      final browse = node['browseEndpoint'];
      if (browse is Map) {
        final browseId = _songParser._text(browse['browseId']);
        if (browseId != null && _albumBrowseIdPattern.hasMatch(browseId)) {
          return browseId;
        }
      }
      for (final value in node.values) {
        final browseId = _findAlbumBrowseId(value);
        if (browseId != null) {
          return browseId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final browseId = _findAlbumBrowseId(value);
        if (browseId != null) {
          return browseId;
        }
      }
    }
    return null;
  }

  String? _findPlaylistId(Object? node) {
    String? preferred;
    String? fallback;

    void visit(Object? value) {
      if (preferred != null) {
        return;
      }
      if (value is Map) {
        for (final endpointName in const <String>[
          'watchEndpoint',
          'watchPlaylistEndpoint',
        ]) {
          final endpoint = value[endpointName];
          if (endpoint is! Map) {
            continue;
          }
          final playlistId = _songParser._text(endpoint['playlistId']);
          if (playlistId == null || !_playlistIdPattern.hasMatch(playlistId)) {
            continue;
          }
          if (playlistId.startsWith('OLAK5uy_')) {
            preferred = playlistId;
            return;
          }
          fallback ??= playlistId;
        }
        for (final nested in value.values) {
          visit(nested);
        }
      } else if (value is List) {
        for (final nested in value) {
          visit(nested);
        }
      }
    }

    visit(node);
    return preferred ?? fallback;
  }

  Map<dynamic, dynamic>? _findAlbumHeader(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'musicResponsiveHeaderRenderer',
        'musicDetailHeaderRenderer',
        'musicImmersiveHeaderRenderer',
      ]) {
        final renderer = node[key];
        if (renderer is Map) {
          return renderer;
        }
      }
      for (final value in node.values) {
        final header = _findAlbumHeader(value);
        if (header != null) {
          return header;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final header = _findAlbumHeader(value);
        if (header != null) {
          return header;
        }
      }
    }
    return null;
  }

  Map<dynamic, dynamic>? _findAlbumTrackShelf(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'musicShelfRenderer',
        'musicPlaylistShelfRenderer',
      ]) {
        final renderer = node[key];
        if (renderer is Map && _containsSongRow(renderer['contents'])) {
          return renderer;
        }
      }
      for (final value in node.values) {
        final shelf = _findAlbumTrackShelf(value);
        if (shelf != null) {
          return shelf;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final shelf = _findAlbumTrackShelf(value);
        if (shelf != null) {
          return shelf;
        }
      }
    }
    return null;
  }

  bool _containsSongRow(Object? contents) {
    if (contents is! List) {
      return false;
    }
    return contents.any(
      (item) =>
          item is Map &&
          (item['musicResponsiveListItemRenderer'] is Map ||
              item['musicTwoRowItemRenderer'] is Map),
    );
  }

  _InnerTubeArtists _headerArtists(Map<dynamic, dynamic> header) {
    final artists = <String>[];
    final artistBrowseIds = <String?>[];

    void visit(Object? node) {
      if (node is Map) {
        final text = _songParser._artistText(node['text']);
        if (text != null &&
            _songParser._browsePageType(node) == 'MUSIC_PAGE_TYPE_ARTIST') {
          final existingIndex = artists.indexOf(text);
          final browseId = _songParser._browseId(node);
          if (existingIndex < 0) {
            artists.add(text);
            artistBrowseIds.add(browseId);
          } else if (artistBrowseIds[existingIndex] == null) {
            artistBrowseIds[existingIndex] = browseId;
          }
        }
        for (final value in node.values) {
          visit(value);
        }
      } else if (node is List) {
        for (final value in node) {
          visit(value);
        }
      }
    }

    visit(header);
    if (artists.isNotEmpty) {
      return _InnerTubeArtists(
        names: List.unmodifiable(artists),
        browseIds: List.unmodifiable(artistBrowseIds),
      );
    }

    for (final key in const <String>[
      'straplineTextOne',
      'subtitle',
      'secondSubtitle',
    ]) {
      for (final run in _songParser._runs(header[key])) {
        final text = _songParser._artistText(run['text']);
        if (text == null ||
            _songParser._isSeparator(text) ||
            _yearPattern.hasMatch(text) ||
            _looksLikeAlbumType(text) ||
            _looksLikeAlbumSummary(text)) {
          continue;
        }
        artists.add(text);
        artistBrowseIds.add(null);
        return _InnerTubeArtists(
          names: List.unmodifiable(artists),
          browseIds: List.unmodifiable(artistBrowseIds),
        );
      }
    }
    return const _InnerTubeArtists(names: [], browseIds: []);
  }

  List<String?> _alignedArtistBrowseIds(
    List<String> artists,
    List<String?> browseIds,
  ) {
    if (artists.length == browseIds.length) {
      return browseIds;
    }
    return List<String?>.filled(artists.length, null);
  }

  String? _textFromRenderer(Object? renderer) {
    if (renderer is String) {
      final normalized = renderer.trim();
      return normalized.isEmpty ? null : normalized;
    }
    if (renderer is! Map) {
      return null;
    }
    final simpleText = _songParser._text(renderer['simpleText']);
    return simpleText ?? _songParser._firstText(_songParser._runs(renderer));
  }

  bool _looksLikeAlbumType(String value) {
    switch (value.trim().toLowerCase()) {
      case 'album':
      case 'álbum':
      case 'single':
      case 'sencillo':
      case 'ep':
        return true;
      default:
        return false;
    }
  }

  bool _looksLikeAlbumSummary(String value) {
    final normalized = value.toLowerCase();
    return _songParser._parseDuration(value) != null ||
        normalized.contains('canción') ||
        normalized.contains('cancion') ||
        normalized.contains('song') ||
        normalized.contains('pista') ||
        normalized.contains('track');
  }

  void _validateSearchLimit(int limit) {
    if (limit < 1 || limit > InnerTubeSearchService.maxResults) {
      throw RangeError.range(
        limit,
        1,
        InnerTubeSearchService.maxResults,
        'limit',
      );
    }
  }

  void _validateArtistReleaseLimit(int limit) {
    if (limit < 1 || limit > InnerTubeSearchService.maxArtistReleases) {
      throw RangeError.range(
        limit,
        1,
        InnerTubeSearchService.maxArtistReleases,
        'limit',
      );
    }
  }

  void _validateSongLimit(int limit) {
    if (limit < 1 || limit > InnerTubeSearchService.maxDetailResults) {
      throw RangeError.range(
        limit,
        1,
        InnerTubeSearchService.maxDetailResults,
        'limit',
      );
    }
  }

  static final RegExp _albumBrowseIdPattern = RegExp(
    r'^MPRE[A-Za-z0-9_-]{1,200}$',
  );
  static final RegExp _playlistIdPattern = RegExp(r'^[A-Za-z0-9_-]{10,200}$');
  static final RegExp _yearPattern = RegExp(r'^\d{4}$');
}

class _InnerTubeAlbumRenderer {
  const _InnerTubeAlbumRenderer(this.renderer, {required this.isTwoRow});

  final Map<dynamic, dynamic> renderer;
  final bool isTwoRow;
}

class _InnerTubeAlbumMetadata {
  const _InnerTubeAlbumMetadata({
    required this.artists,
    required this.artistBrowseIds,
    required this.year,
    required this.type,
  });

  final List<String> artists;
  final List<String?> artistBrowseIds;
  final String? year;
  final String? type;
}

class _InnerTubeAlbumSongPage {
  const _InnerTubeAlbumSongPage({
    required this.songs,
    required this.albumTitle,
    required this.albumArtists,
    required this.albumArtistBrowseIds,
  });

  final List<InnerTubeSong> songs;
  final String? albumTitle;
  final List<String> albumArtists;
  final List<String?> albumArtistBrowseIds;
}

class _InnerTubeArtists {
  const _InnerTubeArtists({required this.names, required this.browseIds});

  final List<String> names;
  final List<String?> browseIds;
}

class _InnerTubeSongRenderer {
  const _InnerTubeSongRenderer(this.renderer, {required this.isTwoRow});

  final Map<dynamic, dynamic> renderer;
  final bool isTwoRow;
}

class InnerTubeArtistParser {
  const InnerTubeArtistParser({
    this._songParser = const InnerTubeSearchParser(),
    this._albumParser = const InnerTubeAlbumParser(),
  });

  final InnerTubeSearchParser _songParser;
  final InnerTubeAlbumParser _albumParser;

  InnerTubeArtistProfile parse(
    Object? payload, {
    required String artistBrowseId,
    String? fallbackName,
    String? fallbackThumbnailUrl,
    int songLimit = 20,
    int releaseLimit = 20,
  }) {
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music artist response must be a JSON object.',
      );
    }
    if (songLimit < 1 || songLimit > InnerTubeSearchService.maxResults) {
      throw RangeError.range(
        songLimit,
        1,
        InnerTubeSearchService.maxResults,
        'songLimit',
      );
    }
    if (releaseLimit < 1 || releaseLimit > InnerTubeSearchService.maxResults) {
      throw RangeError.range(
        releaseLimit,
        1,
        InnerTubeSearchService.maxResults,
        'releaseLimit',
      );
    }

    final header = _findArtistHeader(payload);
    final resolvedName = _firstNonEmpty(<String?>[
      header == null ? null : _textFromRenderer(header['title']),
      fallbackName,
      artistBrowseId,
    ])!;
    final thumbnailUrl = _firstNonEmpty(<String?>[
      header == null ? null : _largestThumbnailUrl(header),
      fallbackThumbnailUrl,
    ]);
    final popularShelf = _findPopularSongsShelf(payload);
    final popularSongs = popularShelf == null
        ? const <InnerTubeSong>[]
        : _songParser.parseDetailSongs(popularShelf, limit: songLimit);

    final albums = <InnerTubeAlbum>[];
    final singles = <InnerTubeAlbum>[];
    InnerTubeBrowseTarget? albumsBrowseTarget;
    InnerTubeBrowseTarget? singlesBrowseTarget;
    var foundAlbumsShelf = false;
    var foundSinglesShelf = false;
    final seenBrowseIds = <String>{};
    final relatedArtists = <InnerTubeArtist>[];
    final seenRelatedArtistBrowseIds = <String>{artistBrowseId.trim()};
    for (final shelf in _carouselShelves(payload)) {
      if (relatedArtists.length < 12) {
        for (final artist in _artistsFromCarousel(shelf)) {
          final browseId = artist.browseId.trim();
          if (browseId.isEmpty || !seenRelatedArtistBrowseIds.add(browseId)) {
            continue;
          }
          relatedArtists.add(
            browseId == artist.browseId
                ? artist
                : InnerTubeArtist(
                    browseId: browseId,
                    name: artist.name,
                    thumbnailUrl: artist.thumbnailUrl,
                  ),
          );
          if (relatedArtists.length == 12) break;
        }
      }
      final title = _carouselShelfTitle(shelf).toLowerCase();
      final releases = _albumParser.parse(shelf, limit: releaseLimit);
      final isSinglesShelf =
          _isSinglesSection(title) ||
          (releases.isNotEmpty &&
              releases.every((release) => _isSingleType(release.type)));
      // A short discography may be fully present in its carousel and have no
      // "more" action. Do not substitute a later Videos/Playlists action (or a
      // different release shelf) when that category deliberately has no target.
      if (releases.isNotEmpty) {
        if (isSinglesShelf) {
          if (!foundSinglesShelf) {
            singlesBrowseTarget = _releaseBrowseTarget(shelf);
            foundSinglesShelf = true;
          }
        } else if (!foundAlbumsShelf) {
          albumsBrowseTarget = _releaseBrowseTarget(shelf);
          foundAlbumsShelf = true;
        }
      }
      for (final release in releases) {
        if (!seenBrowseIds.add(release.browseId)) continue;
        if (_isSinglesSection(title) || _isSingleType(release.type)) {
          if (singles.length < releaseLimit) singles.add(release);
        } else if (albums.length < releaseLimit) {
          albums.add(release);
        }
      }
    }

    // Some artist layouts omit carousel titles. Preserve those releases by
    // classifying their metadata after the explicitly titled shelves.
    for (final release in _albumParser.parse(payload, limit: releaseLimit)) {
      if (!seenBrowseIds.add(release.browseId)) continue;
      if (_isSingleType(release.type)) {
        if (singles.length < releaseLimit) singles.add(release);
      } else if (albums.length < releaseLimit) {
        albums.add(release);
      }
    }

    final subscription = _findSubscription(payload);
    final startRadio = _findStartRadio(payload);
    final playPlaylistId = header == null
        ? null
        : _findHeaderPlayPlaylistId(header);
    final channelId = _firstNonEmpty(<String?>[
      subscription?.channelId,
      artistBrowseId.startsWith('UC') ? artistBrowseId : null,
    ]);
    return InnerTubeArtistProfile(
      artist: InnerTubeArtist(
        browseId: artistBrowseId,
        name: resolvedName,
        thumbnailUrl: thumbnailUrl,
      ),
      description: _findDescription(payload),
      subscriberCount: _findSubscriberCount(header ?? payload),
      monthlyListenerCount: _findMonthlyListenerCount(header ?? payload),
      channelId: channelId,
      playPlaylistId: playPlaylistId,
      radioPlaylistId: startRadio?.playlistId ?? _findRadioPlaylistId(payload),
      radioSeedVideoId: startRadio?.videoId ?? _findRadioVideoId(payload),
      isSubscribed: subscription?.isSubscribed,
      songsBrowseTarget: popularShelf == null
          ? null
          : _songsBrowseTarget(popularShelf),
      albumsBrowseTarget: albumsBrowseTarget,
      singlesBrowseTarget: singlesBrowseTarget,
      popularSongs: popularSongs,
      albums: albums,
      singles: singles,
      relatedArtists: relatedArtists,
    );
  }

  Map<dynamic, dynamic>? _findArtistHeader(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'musicImmersiveHeaderRenderer',
        'musicVisualHeaderRenderer',
        'musicResponsiveHeaderRenderer',
      ]) {
        final renderer = node[key];
        if (renderer is Map) return renderer;
      }
      for (final value in node.values) {
        final result = _findArtistHeader(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findArtistHeader(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  InnerTubeBrowseTarget? _songsBrowseTarget(Map<dynamic, dynamic> shelf) {
    InnerTubeBrowseTarget? fromAction(Object? node) {
      if (node is Map) {
        final browse = node['browseEndpoint'];
        if (browse is Map) {
          final browseId = _songParser._text(browse['browseId']);
          final rawParams = browse['params'];
          final params = rawParams == null ? '' : rawParams.toString().trim();
          if (browseId != null &&
              InnerTubeSearchService._genericBrowseIdPattern.hasMatch(
                browseId,
              ) &&
              params.length <= 8192 &&
              !InnerTubeSearchService._containsControlCharacter(params)) {
            return InnerTubeBrowseTarget(browseId: browseId, params: params);
          }
        }
        for (final value in node.values) {
          final target = fromAction(value);
          if (target != null) return target;
        }
      } else if (node is List) {
        for (final value in node) {
          final target = fromAction(value);
          if (target != null) return target;
        }
      }
      return null;
    }

    for (final key in const [
      'bottomEndpoint',
      'moreContentButton',
      'footer',
      'title',
    ]) {
      final target = fromAction(shelf[key]);
      if (target != null) return target;
    }
    return null;
  }

  InnerTubeBrowseTarget? _releaseBrowseTarget(Map<dynamic, dynamic> shelf) {
    InnerTubeBrowseTarget? fromAction(Object? node) {
      if (node is Map) {
        final browse = node['browseEndpoint'];
        if (browse is Map) {
          final browseId = _songParser._text(browse['browseId']);
          final rawParams = browse['params'];
          final params = rawParams == null ? '' : rawParams.toString().trim();
          if (browseId != null &&
              InnerTubeSearchService._genericBrowseIdPattern.hasMatch(
                browseId,
              ) &&
              params.length <= 8192 &&
              !InnerTubeSearchService._containsControlCharacter(params)) {
            return InnerTubeBrowseTarget(browseId: browseId, params: params);
          }
        }
        for (final value in node.values) {
          final target = fromAction(value);
          if (target != null) return target;
        }
      } else if (node is List) {
        for (final value in node) {
          final target = fromAction(value);
          if (target != null) return target;
        }
      }
      return null;
    }

    for (final node in <Object?>[
      shelf['header'],
      shelf['moreContentButton'],
      shelf['bottomEndpoint'],
      shelf['footer'],
      shelf['title'],
    ]) {
      final target = fromAction(node);
      if (target != null) return target;
    }
    return null;
  }

  Map<dynamic, dynamic>? _findPopularSongsShelf(Object? node) {
    Map<dynamic, dynamic>? fallback;

    void visit(Object? value) {
      if (value is Map) {
        final renderer = value['musicShelfRenderer'];
        if (renderer is Map && _containsResponsiveSong(renderer['contents'])) {
          fallback ??= renderer;
          final title = _textFromRenderer(renderer['title']).toLowerCase();
          if (_isPopularSongsTitle(title)) {
            fallback = <dynamic, dynamic>{...renderer, '_preferred': true};
            return;
          }
        }
        if (fallback?['_preferred'] == true) return;
        for (final nested in value.values) {
          visit(nested);
          if (fallback?['_preferred'] == true) return;
        }
      } else if (value is List) {
        for (final nested in value) {
          visit(nested);
          if (fallback?['_preferred'] == true) return;
        }
      }
    }

    visit(node);
    if (fallback?['_preferred'] == true) {
      return Map<dynamic, dynamic>.of(fallback!)..remove('_preferred');
    }
    return fallback;
  }

  Iterable<Map<dynamic, dynamic>> _carouselShelves(Object? node) sync* {
    if (node is Map) {
      final renderer = node['musicCarouselShelfRenderer'];
      if (renderer is Map) yield renderer;
      for (final value in node.values) {
        yield* _carouselShelves(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _carouselShelves(value);
      }
    }
  }

  Iterable<InnerTubeArtist> _artistsFromCarousel(
    Map<dynamic, dynamic> shelf,
  ) sync* {
    final contents = shelf['contents'];
    if (contents is! List) return;
    for (final item in contents) {
      if (item is! Map) continue;
      final renderer = item['musicTwoRowItemRenderer'];
      if (renderer is! Map) continue;
      final artist = _parseArtistCard(renderer);
      if (artist != null) yield artist;
    }
  }

  InnerTubeArtist? _parseArtistCard(Map<dynamic, dynamic> renderer) {
    final titleRuns = _songParser
        ._runs(renderer['title'])
        .toList(growable: false);
    final name = _songParser._firstText(titleRuns);
    if (name == null) return null;
    final browseId =
        _directArtistBrowseId(renderer['navigationEndpoint']) ??
        _artistBrowseIdFromRuns(titleRuns);
    if (browseId == null) return null;
    return InnerTubeArtist(
      browseId: browseId,
      name: name,
      thumbnailUrl: _songParser._thumbnailUrl(renderer),
    );
  }

  String? _artistBrowseIdFromRuns(Iterable<Map<dynamic, dynamic>> runs) {
    for (final run in runs) {
      final browseId = _directArtistBrowseId(run['navigationEndpoint']);
      if (browseId != null) return browseId;
    }
    return null;
  }

  String? _directArtistBrowseId(Object? endpoint) {
    if (endpoint is! Map) return null;
    final browse = endpoint['browseEndpoint'];
    if (browse is! Map) return null;
    final browseId = _songParser._text(browse['browseId']);
    if (browseId == null) return null;
    final configs = browse['browseEndpointContextSupportedConfigs'];
    final musicConfig = configs is Map
        ? configs['browseEndpointContextMusicConfig']
        : null;
    final pageType = musicConfig is Map
        ? _songParser._text(musicConfig['pageType'])
        : null;
    return pageType == 'MUSIC_PAGE_TYPE_ARTIST' ? browseId : null;
  }

  String _carouselShelfTitle(Map<dynamic, dynamic> shelf) {
    final header = shelf['header'];
    if (header is! Map) return '';
    final basic = header['musicCarouselShelfBasicHeaderRenderer'];
    if (basic is Map) {
      final title = _textFromRenderer(basic['title']);
      if (title.isNotEmpty) return title;
    }
    final responsive = header['musicCarouselShelfHeaderRenderer'];
    if (responsive is Map) {
      final title = _textFromRenderer(responsive['title']);
      if (title.isNotEmpty) return title;
    }
    return _textFromRenderer(header['title']);
  }

  bool _containsResponsiveSong(Object? contents) {
    return contents is List &&
        contents.any(
          (item) =>
              item is Map && item['musicResponsiveListItemRenderer'] is Map,
        );
  }

  bool _isPopularSongsTitle(String title) {
    return title.contains('popular') ||
        title.contains('canciones') ||
        title == 'songs';
  }

  bool _isSinglesSection(String title) {
    return title.contains('single') ||
        title.contains('sencillo') ||
        title.contains('ep');
  }

  bool _isSingleType(String? type) {
    final normalized = type?.trim().toLowerCase() ?? '';
    return normalized == 'single' ||
        normalized == 'sencillo' ||
        normalized == 'ep';
  }

  String? _findDescription(Object? node) {
    if (node is Map) {
      final renderer = node['musicDescriptionShelfRenderer'];
      if (renderer is Map) {
        final description = _textFromRenderer(renderer['description']);
        if (description.isNotEmpty) return description;
      }
      for (final value in node.values) {
        final description = _findDescription(value);
        if (description != null) return description;
      }
    } else if (node is List) {
      for (final value in node) {
        final description = _findDescription(value);
        if (description != null) return description;
      }
    }
    return null;
  }

  String? _findSubscriberCount(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'longSubscriberCountText',
        'subscriberCountText',
        'subscriptionCountText',
      ]) {
        final text = _textFromRenderer(node[key]);
        if (text.isNotEmpty) return text;
      }
      for (final value in node.values) {
        final result = _findSubscriberCount(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findSubscriberCount(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _findMonthlyListenerCount(Object? node) {
    if (node is Map) {
      final text = _textFromRenderer(node['monthlyListenerCount']);
      if (text.isNotEmpty) return text;
      for (final value in node.values) {
        final result = _findMonthlyListenerCount(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findMonthlyListenerCount(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  _InnerTubeArtistSubscription? _findSubscription(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'subscribeButtonRenderer',
        'musicSubscribeButtonRenderer',
      ]) {
        final renderer = node[key];
        if (renderer is Map) {
          final channelId = _firstNonEmpty(<String?>[
            _songParser._text(renderer['channelId']),
            _findChannelId(renderer),
          ]);
          final subscribed = renderer['subscribed'];
          if (channelId != null || subscribed is bool) {
            return _InnerTubeArtistSubscription(
              channelId: channelId,
              isSubscribed: subscribed is bool ? subscribed : null,
            );
          }
        }
      }
      for (final value in node.values) {
        final result = _findSubscription(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findSubscription(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _findChannelId(Object? node) {
    if (node is Map) {
      final browse = node['browseEndpoint'];
      if (browse is Map) {
        final browseId = _songParser._text(browse['browseId']);
        if (browseId != null && browseId.startsWith('UC')) return browseId;
      }
      for (final value in node.values) {
        final result = _findChannelId(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findChannelId(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _findRadioPlaylistId(Object? node) {
    if (node is Map) {
      final label = _textFromRenderer(
        node['text'] ?? node['buttonText'] ?? node['accessibility'],
      ).toLowerCase();
      if (label.contains('radio')) {
        final playlistId = _findPlaylistId(node);
        if (playlistId != null) return playlistId;
      }
      for (final value in node.values) {
        final result = _findRadioPlaylistId(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findRadioPlaylistId(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _findHeaderPlayPlaylistId(Map<dynamic, dynamic> header) {
    for (final actionKey in const <String>['playButton', 'shufflePlayButton']) {
      final action = header[actionKey];
      if (action is! Map) continue;
      for (final rendererKey in const <String>[
        'buttonRenderer',
        'musicPlayButtonRenderer',
      ]) {
        final renderer = action[rendererKey];
        if (renderer is! Map) continue;
        final playlistId = _findPlaylistId(renderer);
        if (playlistId != null) return playlistId;
      }
    }
    return null;
  }

  _InnerTubeArtistRadio? _findStartRadio(Object? node) {
    if (node is Map) {
      final startRadioButton = node['startRadioButton'];
      if (startRadioButton is Map) {
        final playlistId = _findPlaylistId(startRadioButton);
        final videoId = _songParser._findWatchVideoId(startRadioButton);
        if (playlistId != null && videoId != null) {
          return _InnerTubeArtistRadio(
            playlistId: playlistId,
            videoId: videoId,
          );
        }
      }
      for (final value in node.values) {
        final result = _findStartRadio(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findStartRadio(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _findRadioVideoId(Object? node) {
    if (node is Map) {
      final label = _textFromRenderer(
        node['text'] ?? node['buttonText'] ?? node['accessibility'],
      ).toLowerCase();
      if (label.contains('radio')) {
        final videoId = _songParser._findWatchVideoId(node);
        if (videoId != null) return videoId;
      }
      for (final value in node.values) {
        final result = _findRadioVideoId(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findRadioVideoId(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _findPlaylistId(Object? node) {
    if (node is Map) {
      for (final key in const <String>[
        'watchEndpoint',
        'watchPlaylistEndpoint',
      ]) {
        final endpoint = node[key];
        if (endpoint is Map) {
          final playlistId = _songParser._text(endpoint['playlistId']);
          if (playlistId != null) return playlistId;
        }
      }
      for (final value in node.values) {
        final result = _findPlaylistId(value);
        if (result != null) return result;
      }
    } else if (node is List) {
      for (final value in node) {
        final result = _findPlaylistId(value);
        if (result != null) return result;
      }
    }
    return null;
  }

  String? _largestThumbnailUrl(Object? node) {
    String? selected;
    var selectedArea = -1;

    void visit(Object? value) {
      if (value is Map) {
        final thumbnails = value['thumbnails'];
        if (thumbnails is List) {
          for (final candidate in thumbnails) {
            if (candidate is! Map) continue;
            var url = _songParser._text(candidate['url']);
            if (url == null) continue;
            if (url.startsWith('//')) url = 'https:$url';
            final width = _songParser._integer(candidate['width']) ?? 0;
            final height = _songParser._integer(candidate['height']) ?? 0;
            final area = width * height;
            if (area >= selectedArea) {
              selected = url;
              selectedArea = area;
            }
          }
        }
        for (final nested in value.values) {
          visit(nested);
        }
      } else if (value is List) {
        for (final nested in value) {
          visit(nested);
        }
      }
    }

    visit(node);
    return selected;
  }

  String _textFromRenderer(Object? renderer) {
    return _songParser._text(renderer)?.trim() ?? '';
  }

  String? _firstNonEmpty(Iterable<String?> values) {
    for (final value in values) {
      final normalized = value?.trim();
      if (normalized != null && normalized.isNotEmpty) return normalized;
    }
    return null;
  }
}

class _InnerTubeArtistSubscription {
  const _InnerTubeArtistSubscription({
    required this.channelId,
    required this.isSubscribed,
  });

  final String? channelId;
  final bool? isSubscribed;
}

class _InnerTubeArtistRadio {
  const _InnerTubeArtistRadio({
    required this.playlistId,
    required this.videoId,
  });

  final String playlistId;
  final String videoId;
}


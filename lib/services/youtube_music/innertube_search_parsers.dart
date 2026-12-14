part of 'innertube_search_service.dart';

class InnerTubeConfiguration {
  const InnerTubeConfiguration({
    required this.apiKey,
    required this.clientVersion,
    required this.visitorData,
    this.clientName = 'WEB_REMIX',
    this.contextClientName = '67',
  });

  final String apiKey;
  final String clientVersion;
  final String visitorData;
  final String clientName;
  final String contextClientName;
}

class InnerTubeBootstrapParser {
  const InnerTubeBootstrapParser();

  InnerTubeConfiguration parse(String html) {
    final apiKey = _extract(html, 'INNERTUBE_API_KEY');
    final clientVersion = _extract(html, 'INNERTUBE_CLIENT_VERSION');
    final visitorData = _extract(html, 'VISITOR_DATA');
    if (apiKey == null || clientVersion == null || visitorData == null) {
      throw const InnerTubeFormatException(
        'YouTube Music bootstrap configuration is incomplete.',
      );
    }
    return InnerTubeConfiguration(
      apiKey: apiKey,
      clientVersion: clientVersion,
      visitorData: visitorData,
      clientName: _extract(html, 'INNERTUBE_CLIENT_NAME') ?? 'WEB_REMIX',
      contextClientName:
          _extractNumber(html, 'INNERTUBE_CONTEXT_CLIENT_NAME') ?? '67',
    );
  }

  String? _extract(String html, String key) {
    final expression = RegExp(
      '"${RegExp.escape(key)}"\\s*:\\s*"((?:\\\\.|[^"\\\\])*)"',
    );
    final match = expression.firstMatch(html);
    if (match == null) {
      return null;
    }
    try {
      final value = jsonDecode('"${match.group(1)}"');
      return value is String && value.trim().isNotEmpty ? value : null;
    } on FormatException {
      return null;
    }
  }

  String? _extractNumber(String html, String key) {
    final expression = RegExp('"${RegExp.escape(key)}"\\s*:\\s*(\\d+)');
    return expression.firstMatch(html)?.group(1);
  }
}

class InnerTubeSearchParser {
  const InnerTubeSearchParser();

  static final RegExp _durationPattern = RegExp(r'^\d+:\d{2}(?::\d{2})?$');

  List<InnerTubeSong> parse(Object? payload, {int limit = 20}) {
    _validateLimit(limit, maximum: InnerTubeSearchService.maxResults);
    return _parse(payload, limit: limit);
  }

  List<InnerTubeSong> parseDetailSongs(
    Object? payload, {
    int limit = innerTubeDetailResultLimit,
  }) {
    _validateLimit(limit, maximum: InnerTubeSearchService.maxDetailResults);
    return _parse(payload, limit: limit);
  }

  List<InnerTubeSong> _parse(Object? payload, {required int limit}) {
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music response must be a JSON object.',
      );
    }

    final results = <InnerTubeSong>[];
    final seenVideoIds = <String>{};
    for (final candidate in _songItemRenderers(payload)) {
      final song = candidate.isTwoRow
          ? _parseTwoRowSong(candidate.renderer)
          : _parseSong(candidate.renderer);
      if (song == null || !seenVideoIds.add(song.videoId)) {
        continue;
      }
      results.add(song);
      if (results.length == limit) {
        break;
      }
    }
    return List.unmodifiable(results);
  }

  void _validateLimit(int limit, {required int maximum}) {
    if (limit < 1 || limit > maximum) {
      throw RangeError.range(limit, 1, maximum, 'limit');
    }
  }

  InnerTubeSong? _parseSong(Map<dynamic, dynamic> renderer) {
    final columns = _maps(renderer['flexColumns']).toList(growable: false);
    final titleRuns = columns.isEmpty
        ? const <Map<dynamic, dynamic>>[]
        : _columnRuns(columns.first).toList(growable: false);
    final title = _firstText(titleRuns);
    final videoId =
        _text(
          renderer['playlistItemData'] is Map
              ? (renderer['playlistItemData'] as Map)['videoId']
              : null,
        ) ??
        _watchVideoId(titleRuns) ??
        _findWatchVideoId(renderer['overlay']);
    if (videoId == null || title == null) {
      return null;
    }

    final metadataRuns = <Map<dynamic, dynamic>>[];
    for (final column in columns.skip(1)) {
      metadataRuns.addAll(_columnRuns(column));
    }
    for (final column in _maps(renderer['fixedColumns'])) {
      metadataRuns.addAll(_columnRuns(column));
    }

    final artists = <String>[];
    final artistBrowseIds = <String?>[];
    String? album;
    String? albumBrowseId;
    Duration? duration = _durationFromRenderer(renderer);
    for (final run in metadataRuns) {
      final text = _text(run['text']);
      if (text == null) {
        continue;
      }
      final pageType = _browsePageType(run);
      if (pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
        final artistText = _artistText(run['text']);
        if (artistText != null) {
          final existingIndex = artists.indexOf(artistText);
          final browseId = _browseId(run);
          if (existingIndex < 0) {
            artists.add(artistText);
            artistBrowseIds.add(browseId);
          } else if (artistBrowseIds[existingIndex] == null) {
            artistBrowseIds[existingIndex] = browseId;
          }
        }
      } else if (pageType == 'MUSIC_PAGE_TYPE_ALBUM' && album == null) {
        album = text;
        albumBrowseId = _validatedAlbumBrowseId(run);
      }
      duration ??= _parseDuration(text);
    }

    if (artists.isEmpty && columns.length > 1) {
      for (final run in _columnRuns(columns[1])) {
        final text = _artistText(run['text']);
        if (text == null ||
            _isSeparator(text) ||
            _parseDuration(text) != null) {
          continue;
        }
        if (_browsePageType(run) == 'MUSIC_PAGE_TYPE_ALBUM') {
          break;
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
      thumbnailUrl: _thumbnailUrl(renderer),
    );
  }

  InnerTubeSong? _parseTwoRowSong(Map<dynamic, dynamic> renderer) {
    final titleRuns = _runs(renderer['title']).toList(growable: false);
    final title = _firstText(titleRuns);
    final videoId =
        _watchVideoId(titleRuns) ??
        _findWatchVideoId(renderer['navigationEndpoint']) ??
        _findWatchVideoId(renderer['overlay']);
    if (videoId == null || title == null) {
      return null;
    }

    final metadataRuns = _runs(renderer['subtitle']).toList(growable: false);
    final artists = <String>[];
    final artistBrowseIds = <String?>[];
    String? album;
    String? albumBrowseId;
    Duration? duration = _durationFromRenderer(renderer);
    for (final run in metadataRuns) {
      final text = _text(run['text']);
      if (text == null) {
        continue;
      }
      final pageType = _browsePageType(run);
      if (pageType == 'MUSIC_PAGE_TYPE_ARTIST') {
        final artistText = _artistText(run['text']);
        if (artistText != null) {
          final existingIndex = artists.indexOf(artistText);
          final browseId = _browseId(run);
          if (existingIndex < 0) {
            artists.add(artistText);
            artistBrowseIds.add(browseId);
          } else if (artistBrowseIds[existingIndex] == null) {
            artistBrowseIds[existingIndex] = browseId;
          }
        }
      } else if (pageType == 'MUSIC_PAGE_TYPE_ALBUM' && album == null) {
        album = text;
        albumBrowseId = _validatedAlbumBrowseId(run);
      }
      duration ??= _parseDuration(text);
    }

    if (artists.isEmpty) {
      for (final run in metadataRuns) {
        final text = _artistText(run['text']);
        if (text == null ||
            _isSeparator(text) ||
            _parseDuration(text) != null ||
            _browsePageType(run) == 'MUSIC_PAGE_TYPE_ALBUM') {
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
      thumbnailUrl: _thumbnailUrl(renderer),
    );
  }

  Iterable<_InnerTubeSongRenderer> _songItemRenderers(Object? node) sync* {
    if (node is Map) {
      final responsive = node['musicResponsiveListItemRenderer'];
      if (responsive is Map) {
        yield _InnerTubeSongRenderer(responsive, isTwoRow: false);
      }
      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map) {
        yield _InnerTubeSongRenderer(twoRow, isTwoRow: true);
      }
      for (final value in node.values) {
        yield* _songItemRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _songItemRenderers(value);
      }
    }
  }

  Iterable<Map<dynamic, dynamic>> _runs(Object? textRenderer) sync* {
    if (textRenderer is! Map) {
      return;
    }
    yield* _maps(textRenderer['runs']);
  }

  Iterable<Map<dynamic, dynamic>> _columnRuns(
    Map<dynamic, dynamic> column,
  ) sync* {
    final flex = column['musicResponsiveListItemFlexColumnRenderer'];
    final fixed = column['musicResponsiveListItemFixedColumnRenderer'];
    final renderer = flex is Map ? flex : (fixed is Map ? fixed : null);
    if (renderer is! Map) {
      return;
    }
    final text = renderer['text'];
    if (text is! Map) {
      return;
    }
    yield* _maps(text['runs']);
  }

  String? _firstText(Iterable<Map<dynamic, dynamic>> runs) {
    for (final run in runs) {
      final text = _text(run['text']);
      if (text != null) {
        return text;
      }
    }
    return null;
  }

  String? _watchVideoId(Iterable<Map<dynamic, dynamic>> runs) {
    for (final run in runs) {
      final endpoint = run['navigationEndpoint'];
      if (endpoint is! Map) {
        continue;
      }
      final watch = endpoint['watchEndpoint'];
      if (watch is Map) {
        final videoId = _text(watch['videoId']);
        if (videoId != null) {
          return videoId;
        }
      }
    }
    return null;
  }

  String? _findWatchVideoId(Object? node) {
    if (node is Map) {
      final watch = node['watchEndpoint'];
      if (watch is Map) {
        final videoId = _text(watch['videoId']);
        if (videoId != null) {
          return videoId;
        }
      }
      for (final value in node.values) {
        final videoId = _findWatchVideoId(value);
        if (videoId != null) {
          return videoId;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final videoId = _findWatchVideoId(value);
        if (videoId != null) {
          return videoId;
        }
      }
    }
    return null;
  }

  String? _browsePageType(Map<dynamic, dynamic> run) {
    final navigation = run['navigationEndpoint'];
    if (navigation is! Map) {
      return null;
    }
    final browse = navigation['browseEndpoint'];
    if (browse is! Map) {
      return null;
    }
    final configs = browse['browseEndpointContextSupportedConfigs'];
    if (configs is! Map) {
      return null;
    }
    final musicConfig = configs['browseEndpointContextMusicConfig'];
    if (musicConfig is! Map) {
      return null;
    }
    return _text(musicConfig['pageType']);
  }

  String? _browseId(Map<dynamic, dynamic> run) {
    final navigation = run['navigationEndpoint'];
    if (navigation is! Map) {
      return null;
    }
    final browse = navigation['browseEndpoint'];
    if (browse is! Map) {
      return null;
    }
    final browseId = _text(browse['browseId']);
    if (browseId == null || browseId.length > 256) {
      return null;
    }
    return browseId;
  }

  String? _validatedAlbumBrowseId(Map<dynamic, dynamic> run) {
    final browseId = _browseId(run);
    return browseId != null &&
            InnerTubeSearchService._albumBrowseIdPattern.hasMatch(browseId)
        ? browseId
        : null;
  }

  String? _thumbnailUrl(Map<dynamic, dynamic> renderer) {
    final thumbnail = renderer['thumbnail'] ?? renderer['thumbnailRenderer'];
    if (thumbnail is! Map) {
      return null;
    }
    final musicThumbnail = thumbnail['musicThumbnailRenderer'];
    final thumbnailData = musicThumbnail is Map
        ? musicThumbnail['thumbnail']
        : thumbnail;
    if (thumbnailData is! Map) {
      return null;
    }

    String? selectedUrl;
    var selectedArea = -1;
    for (final candidate in _maps(thumbnailData['thumbnails'])) {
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

  Duration? _parseDuration(String value) {
    final normalized = value.trim();
    if (!_durationPattern.hasMatch(normalized)) {
      return null;
    }
    final parts = normalized.split(':').map(int.parse).toList();
    if (parts.skip(1).any((part) => part >= 60)) {
      return null;
    }
    var seconds = 0;
    for (final part in parts) {
      seconds = (seconds * 60) + part;
    }
    return seconds <= 0 ? null : Duration(seconds: seconds);
  }

  /// Extracts duration metadata that is not part of the visible subtitle
  /// columns. Browse and mood shelves have used all of these structured forms
  /// over time, especially for compact/two-row cards.
  Duration? _durationFromRenderer(Map<dynamic, dynamic> renderer) {
    return _findStructuredDuration(renderer);
  }

  Duration? _findStructuredDuration(Object? node, [int depth = 0]) {
    if (depth > 8) return null;
    if (node is Map) {
      for (final entry in node.entries) {
        final key = entry.key.toString();
        final value = entry.value;
        if (key == 'lengthText' || key == 'durationText') {
          final duration = _parseDuration(_text(value) ?? '');
          if (duration != null) return duration;
        }
        if (key == 'lengthSeconds' || key == 'durationSeconds') {
          final seconds = _integer(value);
          if (seconds != null && seconds > 0) {
            return Duration(seconds: seconds);
          }
        }
      }
      for (final value in node.values) {
        final duration = _findStructuredDuration(value, depth + 1);
        if (duration != null) return duration;
      }
    } else if (node is List) {
      for (final value in node) {
        final duration = _findStructuredDuration(value, depth + 1);
        if (duration != null) return duration;
      }
    }
    return null;
  }

  bool _isSeparator(String value) {
    final normalized = value.trim();
    return normalized.isEmpty ||
        normalized == '\u2022' ||
        normalized == '\u00b7' ||
        normalized == '\u00e2\u20ac\u00a2';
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
    if (value is String || value is num || value is bool) {
      final normalized = value.toString().trim();
      return normalized.isEmpty ? null : normalized;
    }
    if (value is Map) {
      final simpleText = _text(value['simpleText']);
      if (simpleText != null) {
        return simpleText;
      }

      final nestedText = _text(value['text']);
      if (nestedText != null) {
        return nestedText;
      }

      final runs = value['runs'];
      if (runs is List) {
        final parts = <String>[];
        for (final run in runs) {
          if (run is Map) {
            final text = _text(run['text']);
            if (text != null) {
              parts.add(text);
            }
          }
        }
        final joined = parts.join();
        if (joined.trim().isNotEmpty) {
          return joined.trim();
        }
      }

      final accessibilityLabel = _text(
        (value['accessibilityData'] as Map?)?['label'],
      );
      if (accessibilityLabel != null) {
        return accessibilityLabel;
      }
    }
    return null;
  }

  String? _artistText(Object? value) {
    final text = _text(value);
    if (text == null) {
      return null;
    }
    final normalized = text.trim().toLowerCase();
    if (normalized == 'ir al artista' || normalized == 'go to artist') {
      return null;
    }
    if (normalized.contains('{runs:') ||
        normalized.contains('simpletext:') ||
        normalized.contains('navigationendpoint:')) {
      return null;
    }
    return text.trim();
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
}

final class _ParsedInnerTubeArtistSongsPage {
  const _ParsedInnerTubeArtistSongsPage({
    required this.songs,
    required this.continuation,
    required this.truncated,
    this.totalSongCount,
  });

  final List<InnerTubeSong> songs;
  final String? continuation;
  final bool truncated;
  final int? totalSongCount;
}

final class _ParsedInnerTubeArtistReleasePage {
  const _ParsedInnerTubeArtistReleasePage({
    required this.releases,
    required this.continuation,
  });

  final List<InnerTubeAlbum> releases;
  final String? continuation;
}

final class _InnerTubeArtistReleaseCatalogResponseParser {
  const _InnerTubeArtistReleaseCatalogResponseParser(this.albumParser);

  final InnerTubeAlbumParser albumParser;

  _ParsedInnerTubeArtistReleasePage parse(Object? payload) {
    if (payload is! Map) {
      throw const InnerTubeFormatException(
        'YouTube Music artist release response must be a JSON object.',
      );
    }
    return _ParsedInnerTubeArtistReleasePage(
      releases: albumParser.parseCatalog(
        payload,
        limit: InnerTubeSearchService.maxArtistReleases,
      ),
      continuation: _continuation(payload),
    );
  }

  String? _continuation(Object? node) {
    if (node is Map) {
      final item = node['continuationItemRenderer'];
      if (item is Map) {
        final endpoint = item['continuationEndpoint'];
        final command = endpoint is Map
            ? endpoint['continuationCommand']
            : null;
        final token = command is Map ? command['token']?.toString() : null;
        if (token != null) {
          try {
            return InnerTubeSearchService._validateContinuation(token);
          } on ArgumentError {
            // An invalid token is ignored; the catalog is reported as complete.
          }
        }
      }
      for (final value in node.values) {
        final continuation = _continuation(value);
        if (continuation != null) return continuation;
      }
    } else if (node is List) {
      for (final value in node) {
        final continuation = _continuation(value);
        if (continuation != null) return continuation;
      }
    }
    return InnerTubeSearchService._findContinuationToken(
      node,
      containerNames: const <String>['nextContinuationData'],
    );
  }
}

final class _InnerTubeArtistSongsResponseParser {
  const _InnerTubeArtistSongsResponseParser(this.songParser);

  final InnerTubeSearchParser songParser;

  _ParsedInnerTubeArtistSongsPage parse(Object? payload) {
    final shelf = _findSongShelf(payload);
    final songs = songParser._parse(
      shelf ?? payload,
      limit: InnerTubeSearchService.maxArtistSongs + 1,
    );
    return _ParsedInnerTubeArtistSongsPage(
      songs: songs.take(InnerTubeSearchService.maxArtistSongs).toList(),
      continuation: InnerTubeSearchService._homeContinuationToken(
        shelf ?? payload,
      ),
      truncated: songs.length > InnerTubeSearchService.maxArtistSongs,
      totalSongCount: _findTotalSongCount(payload),
    );
  }

  Map<dynamic, dynamic>? _findSongShelf(Object? node) {
    if (node is Map) {
      for (final key in const [
        'musicPlaylistShelfRenderer',
        'musicShelfRenderer',
        'musicPlaylistShelfContinuation',
        'musicShelfContinuation',
      ]) {
        final shelf = node[key];
        if (shelf is Map) return shelf;
      }
      for (final value in node.values) {
        final shelf = _findSongShelf(value);
        if (shelf != null) return shelf;
      }
    } else if (node is List) {
      for (final value in node) {
        final shelf = _findSongShelf(value);
        if (shelf != null) return shelf;
      }
    }
    return null;
  }

  int? _findTotalSongCount(Object? payload) {
    final header = _InnerTubeCollectionHeaderParser(
      songParser,
    )._findHeader(payload);
    if (header == null) return null;
    for (final key in const [
      'numSongs',
      'songCount',
      'numTracks',
      'trackCount',
    ]) {
      final count = int.tryParse(header[key]?.toString() ?? '');
      if (count != null && count >= 0 && count <= 1000000) return count;
    }
    final pattern = RegExp(
      r'(\d[\d\s.,\u00a0\u202f]*)\s*(?:songs?|canciones?|faixas?|músicas?|titres?|morceaux|곡|首|曲)(?:\b|$)',
      caseSensitive: false,
    );
    for (final key in const ['subtitle', 'secondSubtitle']) {
      final text = songParser._text(header[key]);
      if (text == null) continue;
      final match = pattern.firstMatch(text);
      if (match == null) continue;
      final count = int.tryParse(match[1]!.replaceAll(RegExp(r'\D'), ''));
      if (count != null && count <= 1000000) return count;
    }
    return null;
  }
}

final class _InnerTubeDetailPage {
  const _InnerTubeDetailPage({required this.header, required this.songs});

  final _InnerTubeCollectionHeader header;
  final List<InnerTubeSong> songs;
}

final class _ParsedInnerTubeDetailResponse {
  const _ParsedInnerTubeDetailResponse({
    required this.header,
    required this.songs,
    required this.continuation,
    this.albumTitle,
    this.albumArtists = const [],
    this.albumArtistBrowseIds = const [],
  });

  final _InnerTubeCollectionHeader header;
  final List<InnerTubeSong> songs;
  final String? continuation;
  final String? albumTitle;
  final List<String> albumArtists;
  final List<String?> albumArtistBrowseIds;
}

final class _InnerTubeDetailResponseParser {
  const _InnerTubeDetailResponseParser({
    required this.songParser,
    required this.albumParser,
    required this.isAlbum,
    required this.limit,
    this.parseHeader = false,
    this.fallbackAlbumTitle,
    this.fallbackAlbumArtists = const [],
    this.fallbackAlbumArtistBrowseIds = const [],
  });

  final InnerTubeSearchParser songParser;
  final InnerTubeAlbumParser albumParser;
  final bool isAlbum;
  final bool parseHeader;
  final int limit;
  final String? fallbackAlbumTitle;
  final List<String> fallbackAlbumArtists;
  final List<String?> fallbackAlbumArtistBrowseIds;

  _ParsedInnerTubeDetailResponse parse(Object? payload) {
    final album = isAlbum
        ? albumParser._parseSongPage(
            payload,
            limit: limit,
            fallbackAlbumTitle: fallbackAlbumTitle,
            fallbackAlbumArtists: fallbackAlbumArtists,
            fallbackAlbumArtistBrowseIds: fallbackAlbumArtistBrowseIds,
          )
        : null;
    return _ParsedInnerTubeDetailResponse(
      songs: album?.songs ?? songParser.parseDetailSongs(payload, limit: limit),
      header: parseHeader
          ? _InnerTubeCollectionHeaderParser(songParser).parse(payload)
          : const _InnerTubeCollectionHeader(),
      continuation: InnerTubeSearchService._homeContinuationToken(payload),
      albumTitle: album?.albumTitle,
      albumArtists: album?.albumArtists ?? const [],
      albumArtistBrowseIds: album?.albumArtistBrowseIds ?? const [],
    );
  }
}

final class _InnerTubeCollectionHeader {
  const _InnerTubeCollectionHeader({
    this.title,
    this.subtitle,
    this.thumbnailUrl,
  });

  final String? title;
  final String? subtitle;
  final String? thumbnailUrl;
}

/// Reads only the playlist header from a browse response.
///
/// Limiting the traversal to a recognized header renderer prevents a song or
/// recommendation nested later in the payload from becoming the collection's
/// title or artwork.
final class _InnerTubeCollectionHeaderParser {
  const _InnerTubeCollectionHeaderParser(this._songParser);

  final InnerTubeSearchParser _songParser;

  _InnerTubeCollectionHeader parse(Object? payload) {
    final header = _findHeader(payload);
    if (header == null) {
      return const _InnerTubeCollectionHeader();
    }
    final title = _firstText(header, const <String>['title', 'headline']);
    return _InnerTubeCollectionHeader(
      title: title,
      subtitle: _ownerOrSubtitle(header, title: title),
      thumbnailUrl: _largestThumbnailUrl(header),
    );
  }

  Map<dynamic, dynamic>? _findHeader(Object? node) {
    if (node is Map) {
      for (final rendererName in const <String>[
        'musicDetailHeaderRenderer',
        'musicEditablePlaylistDetailHeaderRenderer',
        'musicResponsiveHeaderRenderer',
        'musicImmersiveHeaderRenderer',
      ]) {
        final renderer = node[rendererName];
        if (renderer is Map) {
          return renderer;
        }
      }
      for (final value in node.values) {
        final header = _findHeader(value);
        if (header != null) {
          return header;
        }
      }
    } else if (node is List) {
      for (final value in node) {
        final header = _findHeader(value);
        if (header != null) {
          return header;
        }
      }
    }
    return null;
  }

  String? _firstText(Map<dynamic, dynamic> renderer, List<String> keys) {
    for (final key in keys) {
      final text = _songParser._text(renderer[key]);
      if (text != null) {
        return text;
      }
    }
    return null;
  }

  String? _ownerOrSubtitle(
    Map<dynamic, dynamic> header, {
    required String? title,
  }) {
    final directOwner = _firstText(header, const <String>[
      'owner',
      'straplineTextOne',
    ]);
    if (_isUsefulSubtitle(directOwner, title: title)) {
      return directOwner;
    }

    for (final key in const <String>[
      'subtitle',
      'straplineTextOne',
      'secondSubtitle',
    ]) {
      final owner = _linkedOwner(header[key]);
      if (_isUsefulSubtitle(owner, title: title)) {
        return owner;
      }
    }

    for (final key in const <String>[
      'subtitle',
      'secondSubtitle',
      'straplineTextOne',
    ]) {
      final subtitle = _songParser._text(header[key]);
      if (_isUsefulSubtitle(subtitle, title: title)) {
        return subtitle;
      }
    }
    return null;
  }

  String? _linkedOwner(Object? textRenderer) {
    if (textRenderer is! Map || textRenderer['runs'] is! List) {
      return null;
    }
    for (final run in textRenderer['runs'] as List) {
      if (run is! Map) {
        continue;
      }
      final navigation = run['navigationEndpoint'];
      final browse = navigation is Map ? navigation['browseEndpoint'] : null;
      final browseId = browse is Map
          ? _songParser._text(browse['browseId'])
          : null;
      if (browseId == null || !browseId.startsWith('UC')) {
        continue;
      }
      final owner = _songParser._text(run['text']);
      if (owner != null) {
        return owner;
      }
    }
    return null;
  }

  bool _isUsefulSubtitle(String? value, {required String? title}) {
    final normalized = value?.trim();
    return normalized != null &&
        normalized.isNotEmpty &&
        normalized != '\u2022' &&
        normalized != '\u00b7' &&
        normalized.toLowerCase() != title?.trim().toLowerCase();
  }

  String? _largestThumbnailUrl(Object? node) {
    String? selectedUrl;
    var selectedArea = -1;

    void visit(Object? value) {
      if (value is Map) {
        final thumbnails = value['thumbnails'];
        if (thumbnails is List) {
          for (final rawThumbnail in thumbnails) {
            if (rawThumbnail is! Map) {
              continue;
            }
            var url = _songParser._text(rawThumbnail['url']);
            if (url == null) {
              continue;
            }
            if (url.startsWith('//')) {
              url = 'https:$url';
            }
            final width = _songParser._integer(rawThumbnail['width']) ?? 0;
            final height = _songParser._integer(rawThumbnail['height']) ?? 0;
            final area = width * height;
            if (selectedUrl == null || area >= selectedArea) {
              selectedUrl = url;
              selectedArea = area;
            }
          }
        }
        for (final child in value.values) {
          visit(child);
        }
      } else if (value is List) {
        for (final child in value) {
          visit(child);
        }
      }
    }

    visit(node);
    return selectedUrl;
  }
}

/// Parses artist-only search responses without treating song credits as
/// standalone artist results.
class InnerTubeArtistSearchParser {
  const InnerTubeArtistSearchParser({
    this._searchParser = const InnerTubeSearchParser(),
  });

  final InnerTubeSearchParser _searchParser;

  List<InnerTubeArtist> parse(Object? payload, {int limit = 20}) {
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
        'YouTube Music artist search response must be a JSON object.',
      );
    }

    final artists = <InnerTubeArtist>[];
    final seenBrowseIds = <String>{};
    for (final candidate in _artistItemRenderers(payload)) {
      final artist = candidate.isTwoRow
          ? _parseTwoRowArtist(candidate.renderer)
          : _parseResponsiveArtist(candidate.renderer);
      if (artist == null || !seenBrowseIds.add(artist.browseId)) {
        continue;
      }
      artists.add(artist);
      if (artists.length == limit) break;
    }
    return List<InnerTubeArtist>.unmodifiable(artists);
  }

  InnerTubeArtist? _parseResponsiveArtist(Map<dynamic, dynamic> renderer) {
    final columns = _searchParser
        ._maps(renderer['flexColumns'])
        .toList(growable: false);
    final titleRuns = columns.isEmpty
        ? const <Map<dynamic, dynamic>>[]
        : _searchParser._columnRuns(columns.first).toList(growable: false);
    return _parseArtist(renderer, titleRuns);
  }

  InnerTubeArtist? _parseTwoRowArtist(Map<dynamic, dynamic> renderer) {
    return _parseArtist(
      renderer,
      _searchParser._runs(renderer['title']).toList(growable: false),
    );
  }

  InnerTubeArtist? _parseArtist(
    Map<dynamic, dynamic> renderer,
    List<Map<dynamic, dynamic>> titleRuns,
  ) {
    final name = _searchParser._artistText(_searchParser._firstText(titleRuns));
    if (name == null) return null;

    final browseId =
        _directArtistBrowseId(renderer['navigationEndpoint']) ??
        _artistBrowseIdFromRuns(titleRuns);
    if (browseId == null) return null;

    return InnerTubeArtist(
      browseId: browseId,
      name: name,
      thumbnailUrl: _searchParser._thumbnailUrl(renderer),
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
    final browseId = _searchParser._text(browse['browseId']);
    if (browseId == null ||
        !InnerTubeSearchService._artistBrowseIdPattern.hasMatch(browseId)) {
      return null;
    }

    final configs = browse['browseEndpointContextSupportedConfigs'];
    final musicConfig = configs is Map
        ? configs['browseEndpointContextMusicConfig']
        : null;
    final pageType = musicConfig is Map
        ? _searchParser._text(musicConfig['pageType'])
        : null;
    if (pageType != null && pageType != 'MUSIC_PAGE_TYPE_ARTIST') {
      return null;
    }
    return browseId;
  }

  Iterable<_InnerTubeSongRenderer> _artistItemRenderers(Object? node) sync* {
    if (node is Map) {
      final responsive = node['musicResponsiveListItemRenderer'];
      if (responsive is Map) {
        yield _InnerTubeSongRenderer(responsive, isTwoRow: false);
      }
      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map) {
        yield _InnerTubeSongRenderer(twoRow, isTwoRow: true);
      }
      for (final value in node.values) {
        yield* _artistItemRenderers(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _artistItemRenderers(value);
      }
    }
  }
}


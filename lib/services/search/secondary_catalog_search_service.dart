import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../features/music/domain/entities/track_info.dart';

/// Resilient secondary music catalog search backed by the official iTunes
/// Search API (global + Latin catalog, 600px HD artwork, exact duration, zero
/// bot-blocks), with an automatic JioSaavn metadata fallback.
///
/// Activated ONLY when primary catalog search is completely unreachable so
/// users can still search and play tracks seamlessly through the multi-tier
/// audio fallback engine.
class SecondaryCatalogSearchService {
  SecondaryCatalogSearchService({HttpClient? httpClient})
    : _ownedClient = httpClient == null,
      _httpClient = httpClient;

  static const Duration _timeout = Duration(milliseconds: 4500);

  final bool _ownedClient;
  HttpClient? _httpClient;
  bool _disposed = false;

  HttpClient _client() {
    return _httpClient ??= HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 3500)
      ..idleTimeout = const Duration(seconds: 20)
      ..userAgent = 'Mozilla/5.0 (Linux; Android 14) InutixCatalog/2.6';
  }

  Future<List<TrackInfo>> searchSongs(String query, {int limit = 18}) async {
    final normalized = query.trim();
    if (_disposed || normalized.isEmpty) return const <TrackInfo>[];

    final itunesResults = await _searchItunes(normalized, limit: limit);
    if (itunesResults.isNotEmpty) return itunesResults;

    return _searchJioSaavn(normalized, limit: limit);
  }

  Future<List<TrackInfo>> _searchItunes(String query, {int limit = 18}) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'media': 'music',
        'entity': 'song',
        'limit': '$limit',
      });
      final req = await _client().getUrl(uri).timeout(_timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(_timeout);
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return const <TrackInfo>[];
      }
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final decoded = jsonDecode(body);
      return parseItunesSearchTracks(decoded);
    } catch (_) {
      return const <TrackInfo>[];
    }
  }

  Future<List<TrackInfo>> _searchJioSaavn(
    String query, {
    int limit = 15,
  }) async {
    try {
      final uri = Uri.https('www.jiosaavn.com', '/api.php', {
        '_format': 'json',
        '_marker': '0',
        'api_version': '4',
        'ctx': 'android',
        '__call': 'search.getResults',
        'q': query,
        'p': '1',
        'n': '$limit',
      });
      final req = await _client().getUrl(uri).timeout(_timeout);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set('X-Forwarded-For', '49.36.0.1')
        ..set('X-Real-IP', '49.36.0.1');
      final resp = await req.close().timeout(_timeout);
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return const <TrackInfo>[];
      }
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['results'] is! List) {
        return const <TrackInfo>[];
      }
      final tracks = <TrackInfo>[];
      for (final row in (decoded['results'] as List).take(limit)) {
        if (row is! Map) continue;
        final id = row['id']?.toString().trim() ?? '';
        final title = _unescapeBasic(row['title']?.toString().trim() ?? '');
        if (id.isEmpty || title.isEmpty) continue;
        final more = row['more_info'] is Map
            ? row['more_info'] as Map
            : const {};
        final artistRaw =
            row['subtitle']?.toString().trim() ??
            more['music']?.toString().trim() ??
            '';
        final artist = _unescapeBasic(artistRaw.split(' - ').first.trim());
        final durSec = int.tryParse(more['duration']?.toString() ?? '') ?? 0;
        final image = (row['image']?.toString().trim() ?? '')
            .replaceAll('150x150', '500x500');
        final album = _unescapeBasic(more['album']?.toString().trim() ?? '');
        tracks.add(
          TrackInfo(
            id: 'cat_s_$id',
            title: title,
            artist: artist.isEmpty ? 'Desconocido' : artist,
            album: album.isEmpty ? null : album,
            duration: durSec > 0 ? Duration(seconds: durSec) : null,
            thumbnailUrl: image.startsWith('http') ? image : null,
            url: 'inutix://catalog/s/$id',
          ),
        );
      }
      return List<TrackInfo>.unmodifiable(tracks);
    } catch (_) {
      return const <TrackInfo>[];
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_ownedClient) {
      _httpClient?.close(force: true);
      _httpClient = null;
    }
  }
}

/// Pure, unit-testable parser for iTunes Search API JSON responses.
List<TrackInfo> parseItunesSearchTracks(Object? payload) {
  if (payload is! Map || payload['results'] is! List) {
    return const <TrackInfo>[];
  }
  final tracks = <TrackInfo>[];
  final seen = <String>{};
  for (final raw in payload['results'] as List) {
    if (raw is! Map) continue;
    final trackId = raw['trackId']?.toString().trim() ?? '';
    final title = raw['trackName']?.toString().trim() ?? '';
    final artist = raw['artistName']?.toString().trim() ?? '';
    if (trackId.isEmpty || title.isEmpty || artist.isEmpty) continue;
    final dedupeKey = '${title.toLowerCase()}|${artist.toLowerCase()}';
    if (!seen.add(dedupeKey)) continue;
    final millis = (raw['trackTimeMillis'] as num?)?.toInt() ?? 0;
    if (millis > 0 && millis < 35000) continue;
    final album = raw['collectionName']?.toString().trim();
    final art = (raw['artworkUrl100']?.toString().trim() ?? '').replaceFirst(
      '100x100bb',
      '600x600bb',
    );
    tracks.add(
      TrackInfo(
        id: 'cat_i_$trackId',
        title: title,
        artist: artist,
        album: album != null && album.isNotEmpty ? album : null,
        duration: millis > 0 ? Duration(milliseconds: millis) : null,
        thumbnailUrl: art.startsWith('http') ? art : null,
        url: 'inutix://catalog/i/$trackId',
      ),
    );
  }
  return List<TrackInfo>.unmodifiable(tracks);
}

String _unescapeBasic(String s) => s
    .replaceAll('&quot;', '"')
    .replaceAll('&amp;', '&')
    .replaceAll('&#039;', "'")
    .replaceAll('&apos;', "'");

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/constants/app_constants.dart';
import '../../features/music/domain/entities/track_info.dart';

/// A verified, free, legal lossless FLAC live radio channel.
class FreeHiResStation {
  const FreeHiResStation({
    required this.id,
    required this.channelId,
    required this.name,
    required this.tagline,
    required this.streamUrl,
    required this.accentHex,
    this.formatBadge = 'FLAC 16/44.1',
  });

  final String id;
  final int channelId;
  final String name;
  final String tagline;
  final String streamUrl;
  final int accentHex;
  final String formatBadge;
}

/// A search hit from Internet Archive's public lossless FLAC audio catalog.
class ArchiveFlacRelease {
  const ArchiveFlacRelease({
    required this.identifier,
    required this.title,
    required this.creator,
    this.downloads = 0,
  });

  final String identifier;
  final String title;
  final String creator;
  final int downloads;

  String get thumbnailUrl => 'https://archive.org/services/img/$identifier';
}

typedef HiResJsonFetcher = Future<Map<String, dynamic>?> Function(Uri uri);

/// Free, legal, keyless Hi-Res & Lossless FLAC discovery service backed by:
/// 1. Radio Paradise verified HTTPS Ogg-FLAC live mixes (16-bit / 44.1 kHz).
/// 2. Internet Archive (`archive.org`) public JSON API for 16-bit & 24-bit FLAC
///    recordings (Live Music Archive, netlabels, open-licensed releases).
class FreeHiResAudioService {
  FreeHiResAudioService({HiResJsonFetcher? jsonFetcher})
    : _jsonFetcher = jsonFetcher ?? _defaultJsonFetch;

  final HiResJsonFetcher _jsonFetcher;

  static const Duration _timeout = Duration(seconds: 7);

  static const List<FreeHiResStation> radioParadiseStations =
      <FreeHiResStation>[
        FreeHiResStation(
          id: 'rp-main-flac',
          channelId: 0,
          name: 'Radio Paradise · Main',
          tagline: 'Eclectic Mix · Lossless',
          streamUrl: 'https://stream.radioparadise.com/flac',
          accentHex: 0xFF00D1B2,
        ),
        FreeHiResStation(
          id: 'rp-mellow-flac',
          channelId: 1,
          name: 'Radio Paradise · Mellow',
          tagline: 'Chill & Acoustic · Lossless',
          streamUrl: 'https://stream.radioparadise.com/mellow-flac',
          accentHex: 0xFF3B82F6,
        ),
        FreeHiResStation(
          id: 'rp-rock-flac',
          channelId: 2,
          name: 'Radio Paradise · Rock',
          tagline: 'Classic & Indie Rock · Lossless',
          streamUrl: 'https://stream.radioparadise.com/rock-flac',
          accentHex: 0xFFEF4444,
        ),
        FreeHiResStation(
          id: 'rp-world-flac',
          channelId: 3,
          name: 'Radio Paradise · Global',
          tagline: 'World & Etc · Lossless',
          streamUrl: 'https://stream.radioparadise.com/world-flac',
          accentHex: 0xFFF59E0B,
        ),
        FreeHiResStation(
          id: 'rp-beyond-flac',
          channelId: 4,
          name: 'Radio Paradise · Beyond',
          tagline: 'Ambient & Electronic · Lossless',
          streamUrl: 'https://stream.radioparadise.com/beyond-flac',
          accentHex: 0xFF8B5CF6,
        ),
        FreeHiResStation(
          id: 'rp-serenity-flac',
          channelId: 5,
          name: 'Radio Paradise · Serenity',
          tagline: 'Pure Ambient · Lossless',
          streamUrl: 'https://stream.radioparadise.com/serenity-flac',
          accentHex: 0xFF14B8A6,
        ),
      ];

  Future<Map<String, String>?> fetchRadioParadiseNowPlaying(
    int channelId,
  ) async {
    final uri = Uri.https('api.radioparadise.com', '/api/now_playing', {
      'chan': '$channelId',
    });
    final data = await _jsonFetcher(uri);
    if (data == null) return null;
    final title = (data['title'] ?? '').toString().trim();
    final artist = (data['artist'] ?? '').toString().trim();
    final album = (data['album'] ?? '').toString().trim();
    final cover = (data['cover'] ?? '').toString().trim();
    return <String, String>{
      if (title.isNotEmpty) 'title': title,
      if (artist.isNotEmpty) 'artist': artist,
      if (album.isNotEmpty) 'album': album,
      if (cover.startsWith('https://')) 'cover': cover,
    };
  }

  TrackInfo buildStationTrack(
    FreeHiResStation station, {
    Map<String, String>? nowPlaying,
  }) {
    final liveTitle = nowPlaying?['title'];
    final liveArtist = nowPlaying?['artist'];
    final title = (liveTitle != null && liveTitle.isNotEmpty)
        ? liveTitle
        : station.name;
    final artist = (liveArtist != null && liveArtist.isNotEmpty)
        ? '$liveArtist · ${station.name}'
        : '${station.tagline} · ${station.formatBadge}';
    return TrackInfo(
      id: station.id,
      title: title,
      artist: artist,
      album: nowPlaying?['album'] ?? station.name,
      url: station.streamUrl,
      streamUrl: station.streamUrl,
      streamSource: 'hires_radio',
      streamExtension: 'flac',
      streamCodec: 'flac',
      streamMimeType: 'audio/flac',
      streamSampleRate: 44100,
      streamClientProfileKey: 'flac-16bit-44.1khz',
      thumbnailUrl: nowPlaying?['cover'],
    );
  }

  Future<List<ArchiveFlacRelease>> searchArchiveFlac(
    String query, {
    int limit = 14,
  }) async {
    final clean = query.trim().replaceAll(RegExp(r'["\\]'), ' ');
    final filter = clean.isEmpty
        ? 'format:("24bit Flac" OR "Flac") AND mediatype:audio'
        : '($clean) AND format:("24bit Flac" OR "Flac") AND mediatype:audio';
    final uri = Uri.https('archive.org', '/advancedsearch.php', {
      'q': filter,
      'fl[]': 'identifier,title,creator,downloads',
      'sort[]': 'downloads desc',
      'rows': '$limit',
      'output': 'json',
    });
    final json = await _jsonFetcher(uri);
    final response = json?['response'];
    if (response is! Map) return const [];
    final docs = response['docs'];
    if (docs is! List) return const [];
    final out = <ArchiveFlacRelease>[];
    for (final raw in docs) {
      if (raw is! Map) continue;
      final id = (raw['identifier'] ?? '').toString().trim();
      final title = _firstString(raw['title']);
      if (id.isEmpty || title.isEmpty) continue;
      final creator = _firstString(raw['creator']);
      final downloads = (raw['downloads'] as num?)?.toInt() ?? 0;
      out.add(
        ArchiveFlacRelease(
          identifier: id,
          title: title,
          creator: creator.isNotEmpty ? creator : 'Internet Archive',
          downloads: downloads,
        ),
      );
    }
    return out;
  }

  Future<List<TrackInfo>> loadArchiveFlacTracks(
    ArchiveFlacRelease release, {
    int maxTracks = 24,
  }) async {
    final uri = Uri.https('archive.org', '/metadata/${release.identifier}');
    final json = await _jsonFetcher(uri);
    final files = json?['files'];
    if (files is! List) return const [];

    final tracks = <TrackInfo>[];
    for (final raw in files) {
      if (raw is! Map) continue;
      final name = (raw['name'] ?? '').toString().trim();
      if (!name.toLowerCase().endsWith('.flac')) continue;
      final format = (raw['format'] ?? '').toString().trim();
      final is24Bit = format.toLowerCase().contains('24');
      final rawTitle = (raw['title'] ?? '').toString().trim();
      final title = rawTitle.isNotEmpty
          ? rawTitle
          : name
                .split('/')
                .last
                .replaceAll(RegExp(r'\.flac$', caseSensitive: false), '')
                .replaceAll('_', ' ');
      final creator = (raw['creator'] ?? raw['artist'] ?? '').toString().trim();
      final duration = _parseArchiveDuration(raw['length']);
      final encodedPath = name
          .split('/')
          .map(Uri.encodeComponent)
          .join('/');
      final streamUrl =
          'https://archive.org/download/${release.identifier}/$encodedPath';
      tracks.add(
        TrackInfo(
          id: 'archive:${release.identifier}:$name',
          title: title,
          artist: creator.isNotEmpty ? creator : release.creator,
          album: release.title,
          duration: duration,
          thumbnailUrl: release.thumbnailUrl,
          url: streamUrl,
          streamUrl: streamUrl,
          streamSource: 'archive_flac',
          streamExtension: 'flac',
          streamCodec: 'flac',
          streamMimeType: 'audio/flac',
          streamClientProfileKey: is24Bit
              ? 'archive-24bit-flac'
              : 'archive-16bit-flac',
        ),
      );
      if (tracks.length >= maxTracks) break;
    }
    return tracks;
  }

  static String _firstString(Object? value) {
    if (value is String) return value.trim();
    if (value is List && value.isNotEmpty) {
      return (value.first ?? '').toString().trim();
    }
    return '';
  }

  static Duration? _parseArchiveDuration(Object? raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final seconds = double.tryParse(text);
    if (seconds != null && seconds > 0) {
      return Duration(milliseconds: (seconds * 1000).round());
    }
    final parts = text.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]);
      final s = double.tryParse(parts[1]);
      if (m != null && s != null) {
        return Duration(milliseconds: ((m * 60 + s) * 1000).round());
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _defaultJsonFetch(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.getUrl(uri).timeout(_timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'InutixMusic/${AppConstants.appVersion}',
      );
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_timeout);
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

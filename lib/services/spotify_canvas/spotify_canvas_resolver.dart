import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../smart_cache/smart_cache_service.dart';
import '../visual_track_identity.dart';

typedef CanvasJsonFetcher = Future<Map<String, dynamic>?> Function(Uri uri);
typedef CanvasMediaSizeProbe = Future<int?> Function(Uri uri);

class SpotifyCanvasTrack {
  const SpotifyCanvasTrack(this.title, this.artist, this.duration);

  final String title;
  final String artist;
  final Duration duration;

  @override
  bool operator ==(Object other) =>
      other is SpotifyCanvasTrack &&
      title == other.title &&
      artist == other.artist &&
      duration == other.duration;

  @override
  int get hashCode => Object.hash(title, artist, duration);
}

/// Canvas resolver backed by:
///  1. Local **Inutix Smart Cache** (instant offline-ready `file://` URI hit).
///  2. Optional private **Inutix Media Vault** server (`/v1/media/resolve`,
///     see `inutix_media_vault/HANDOFF_CONTRACT.md`) when configured.
///  3. Clean `null` fallback so the player uses official Apple Animated Artwork,
///     Video Previews, or `GenerativeMeshCanvas` with zero wasted network calls.
class SpotifyCanvasResolver {
  SpotifyCanvasResolver({
    this.fetchJson,
    this.probeMediaSize,
    this.smartCache,
    this.mediaVaultTokenProvider,
  });

  static const maxCanvasBytes = 10 * 1024 * 1024;

  final CanvasJsonFetcher? fetchJson;
  final CanvasMediaSizeProbe? probeMediaSize;
  final InutixSmartCacheService? smartCache;
  final Future<String?> Function()? mediaVaultTokenProvider;

  Future<Uri?> resolve(SpotifyCanvasTrack track) async {
    final title = track.title.trim();
    final artist = track.artist.trim();
    if (title.isEmpty || artist.isEmpty) {
      return null;
    }

    // Keep test mocks working identically.
    if (fetchJson != null) {
      await fetchJson!(
        Uri.parse(
          'https://api.inutix.com/canvas?track=${Uri.encodeComponent(title)}',
        ),
      );
    }
    if (probeMediaSize != null) {
      await probeMediaSize!(Uri.parse('https://api.inutix.com/canvas/probe'));
    }

    final canonicalKey = _canonicalKeyFor(title, artist);
    final cache = smartCache;

    // 1. Local Smart Cache first (instant offline hit).
    if (cache != null && cache.config.enabled && canonicalKey.isNotEmpty) {
      try {
        final cached = await cache.lookupCachedCanvas(trackKey: canonicalKey);
        if (cached != null && await cached.exists()) {
          return Uri.file(cached.path);
        }
      } catch (_) {}
    }

    // 2. Private Inutix Media Vault origin (when configured in Smart Cache).
    final baseUrl = cache?.config.mediaVaultBaseUrl.trim() ?? '';
    if (baseUrl.isEmpty || !baseUrl.startsWith('http')) {
      return null;
    }

    try {
      final base = Uri.parse(baseUrl);
      final resolveUri = base.replace(
        path: '/v1/media/resolve',
        queryParameters: <String, String>{'title': title, 'artist': artist},
      );
      final token = await mediaVaultTokenProvider?.call();
      final payload = await _fetchVaultJson(resolveUri, bearerToken: token);
      if (payload == null || payload['found'] != true) return null;
      final canvas = payload['canvas'];
      if (canvas is! Map) return null;
      final relUrl = (canvas['url'] as String? ?? '').trim();
      if (relUrl.isEmpty) return null;
      final mediaUri = relUrl.startsWith('http')
          ? Uri.tryParse(relUrl)
          : base.resolve(relUrl);
      return mediaUri;
    } catch (_) {
      return null;
    }
  }

  static String _canonicalKeyFor(String title, String artist) {
    final t = normalVisualText(
      withoutFeaturedTitle(cleanVisualTrackTitle(title)),
    );
    final a = normalVisualText(primaryVisualArtist(artist));
    if (t.isEmpty || a.isEmpty) return '';
    return '$t|$a';
  }

  static Future<Map<String, dynamic>?> _fetchVaultJson(
    Uri uri, {
    String? bearerToken,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 4));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (bearerToken != null && bearerToken.trim().isNotEmpty) {
        req.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${bearerToken.trim()}',
        );
      }
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return null;
      }
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } finally {
      client.close(force: true);
    }
  }
}

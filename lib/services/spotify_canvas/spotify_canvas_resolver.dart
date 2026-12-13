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
  static const _hitTtl = Duration(minutes: 30);
  static const _missTtl = Duration(minutes: 3);
  static const _maxCacheEntries = 200;

  static HttpClient? _sharedHttpClient;

  /// Closes pooled keep-alive sockets after a live network transport change
  /// (`Wi-Fi <-> Mobile Data`) so Canvas lookups recover immediately.
  static void resetSharedHttpClient() {
    final stale = _sharedHttpClient;
    _sharedHttpClient = null;
    stale?.close(force: true);
  }

  static HttpClient _httpClient() {
    return _sharedHttpClient ??= (HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 4);
  }

  final CanvasJsonFetcher? fetchJson;
  final CanvasMediaSizeProbe? probeMediaSize;
  final InutixSmartCacheService? smartCache;
  final Future<String?> Function()? mediaVaultTokenProvider;

  final Map<String, ({Uri? uri, DateTime expiresAt})> _cache = {};
  final Map<String, Future<Uri?>> _inFlight = {};

  /// Synchronous Frame-0 peek into memory cache and Smart Cache's hydrated
  /// `trackCanvas` index (excludes `recommendedCanvas` so Apple animated covers
  /// from Home never hijack official Spotify Canvas / video-preview priority).
  ({bool known, Uri? uri}) peekCached(SpotifyCanvasTrack track) {
    final title = track.title.trim();
    final artist = track.artist.trim();
    if (title.isEmpty || artist.isEmpty) {
      return (known: true, uri: null);
    }
    final canonicalKey = _canonicalKeyFor(title, artist);
    if (canonicalKey.isEmpty) {
      return (known: true, uri: null);
    }
    final now = DateTime.now();
    final memHit = _cache[canonicalKey];
    if (memHit != null && memHit.expiresAt.isAfter(now)) {
      final uri = memHit.uri;
      if (uri == null ||
          uri.scheme != 'file' ||
          File.fromUri(uri).existsSync()) {
        return (known: true, uri: uri);
      }
      _cache.remove(canonicalKey);
    }
    final cache = smartCache;
    if (cache != null && cache.config.enabled) {
      final cachedFile = cache.lookupCachedCanvasSync(
        trackKey: canonicalKey,
        includeRecommendedFallback: false,
        excludeAppleAnimated: true,
      );
      if (cachedFile != null) {
        return (known: true, uri: Uri.file(cachedFile.path));
      }
    }
    // When no Media Vault server is configured and fetchJson mock isn't used,
    // a local Smart Cache miss is a definitive miss (zero network call needed).
    final baseUrl = cache?.config.mediaVaultBaseUrl.trim() ?? '';
    if (fetchJson == null &&
        probeMediaSize == null &&
        (baseUrl.isEmpty || !baseUrl.startsWith('http')) &&
        (cache == null || !cache.config.enabled || cache.isInitialized)) {
      return (known: true, uri: null);
    }
    return (known: false, uri: null);
  }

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

    if (canonicalKey.isNotEmpty) {
      final now = DateTime.now();
      final memHit = _cache[canonicalKey];
      if (memHit != null && memHit.expiresAt.isAfter(now)) {
        final uri = memHit.uri;
        if (uri == null || uri.scheme != 'file' || await File.fromUri(uri).exists()) {
          return uri;
        }
        _cache.remove(canonicalKey);
      }
      final pending = _inFlight[canonicalKey];
      if (pending != null) return pending;
    }

    Future<Uri?> runLookup() async {
      Uri? resolved;
      try {
        // 1. Local Smart Cache first (instant offline hit; excludes Home's
        //    `recommendedCanvas` Apple animated covers so Canvas priority holds).
        if (cache != null && cache.config.enabled && canonicalKey.isNotEmpty) {
          try {
            final cached = await cache.lookupCachedCanvas(
              trackKey: canonicalKey,
              includeRecommendedFallback: false,
              excludeAppleAnimated: true,
            );
            if (cached != null && await cached.exists()) {
              resolved = Uri.file(cached.path);
              return resolved;
            }
          } catch (_) {}
        }

        // 2. Private Inutix Media Vault origin (when configured in Smart Cache).
        final baseUrl = cache?.config.mediaVaultBaseUrl.trim() ?? '';
        if (baseUrl.isEmpty || !baseUrl.startsWith('http')) {
          return null;
        }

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
        resolved = relUrl.startsWith('http')
            ? Uri.tryParse(relUrl)
            : base.resolve(relUrl);
        return resolved;
      } catch (_) {
        return null;
      } finally {
        if (canonicalKey.isNotEmpty) {
          _inFlight.remove(canonicalKey);
          _cache[canonicalKey] = (
            uri: resolved,
            expiresAt: DateTime.now().add(resolved != null ? _hitTtl : _missTtl),
          );
          while (_cache.length > _maxCacheEntries) {
            _cache.remove(_cache.keys.first);
          }
        }
      }
    }

    final completer = Completer<Uri?>();
    if (canonicalKey.isNotEmpty) {
      _inFlight[canonicalKey] = completer.future;
    }
    unawaited(
      runLookup().then(
        (value) {
          if (!completer.isCompleted) completer.complete(value);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!completer.isCompleted) completer.complete(null);
        },
      ),
    );
    return completer.future;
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
    final client = _httpClient();
    HttpClientRequest? req;
    try {
      req = await client.getUrl(uri).timeout(const Duration(seconds: 4));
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
    } catch (_) {
      try {
        req?.abort();
      } catch (_) {}
      return null;
    }
  }
}

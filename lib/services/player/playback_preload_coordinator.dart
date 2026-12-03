import 'dart:async';
import 'dart:io';

import '../../features/music/domain/entities/track_info.dart';

/// Coordinador de precarga en segundo plano para reproducción de latencia mínima.
///
/// Anticipa las siguientes pistas (N+1 y N+2) en la cola de reproducción:
/// 1. Resuelve tempranamente sus enlaces de streaming en caché RAM antes de que
///    la canción actual termine (o cuando el usuario hace doble skip rápido).
/// 2. Evita desperdiciar datos móviles descargando bytes sin guardar cuando la
///    caché de disco (`remotePlaybackCacheProvider`) ya calienta el archivo real.
/// 3. Cuando la caché de disco está desactivada, realiza un calentamiento ligero
///    de conexión (con las cabeceras HTTP reales) en vez de provocar 403.
/// 4. Cancela de inmediato precargas obsoletas si la cola cambia y maneja fallos
///    de red de manera 100% silenciosa.
class PlaybackPreloadCoordinator {
  PlaybackPreloadCoordinator({
    this.httpClient,
  });

  final HttpClient? httpClient;
  int _currentGeneration = 0;
  String? _preloadedSignature;
  final Set<String> _preloadedTrackIds = <String>{};

  Future<void> schedulePreload({
    required TrackInfo? nextTrack,
    required Future<String?> Function(TrackInfo track) resolveStreamUrl,
    void Function(String trackId)? onPreloadComplete,
    bool warmNetworkConnection = false,
  }) => scheduleQueuePreload(
    upcomingTracks: nextTrack == null ? const <TrackInfo>[] : <TrackInfo>[nextTrack],
    resolveTrack: (track) async {
      final url = await resolveStreamUrl(track);
      return url == null ? null : track.copyWith(streamUrl: url);
    },
    onPreloadComplete: onPreloadComplete,
    warmNetworkConnection: warmNetworkConnection,
  );

  /// Resolves up to 2 upcoming tracks sequentially (N+1 first, then N+2) so
  /// both normal transitions and rapid double-skips start near-instantly.
  Future<void> scheduleQueuePreload({
    required List<TrackInfo> upcomingTracks,
    required Future<TrackInfo?> Function(TrackInfo track) resolveTrack,
    void Function(String trackId)? onPreloadComplete,
    bool warmNetworkConnection = false,
  }) async {
    final targets = upcomingTracks.take(2).toList(growable: false);
    if (targets.isEmpty) return;

    final signature = targets
        .map((t) => t.id.isNotEmpty ? t.id : t.url)
        .where((id) => id.isNotEmpty)
        .join('|');
    if (signature.isEmpty || _preloadedSignature == signature) return;

    final generation = ++_currentGeneration;
    _preloadedSignature = signature;

    for (var i = 0; i < targets.length; i++) {
      if (generation != _currentGeneration) return;
      final track = targets[i];
      final trackId = track.id.isNotEmpty ? track.id : track.url;
      if (trackId.isEmpty) continue;

      try {
        final resolved = await resolveTrack(track);
        if (resolved == null || generation != _currentGeneration) return;

        // Only do a tiny 64 KB header-aware connection warmup for N+1 when disk
        // caching is OFF (when disk cache is ON, remotePlaybackCacheProvider
        // already downloads and stores the real file without wasting data).
        if (i == 0 && warmNetworkConnection) {
          final streamUrl = resolved.streamUrl;
          final uri = streamUrl == null ? null : Uri.tryParse(streamUrl);
          if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
            await _warmConnection(
              uri,
              headers: resolved.httpHeaders,
              generation: generation,
            );
          }
        }

        if (generation == _currentGeneration) {
          _preloadedTrackIds.add(trackId);
          onPreloadComplete?.call(trackId);
        }
      } catch (_) {
        // Falla silenciosa garantizada ante intermitencias de red.
      }
    }
  }

  Future<void> _warmConnection(
    Uri uri, {
    required Map<String, String>? headers,
    required int generation,
  }) async {
    HttpClient? client = httpClient;
    final ownsClient = client == null;
    if (ownsClient) {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    }
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 4));
      headers?.forEach((key, value) {
        if (key.trim().isNotEmpty && value.trim().isNotEmpty) {
          request.headers.set(key, value);
        }
      });
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-65535');
      final response = await request.close().timeout(const Duration(seconds: 4));
      if (generation != _currentGeneration) {
        await response.drain<void>();
        return;
      }
      await response.drain<void>();
    } catch (_) {
      // Ignorar errores de socket o rango.
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  bool isPreloaded(String trackId) => _preloadedTrackIds.contains(trackId);

  void cancel() {
    _currentGeneration++;
    _preloadedSignature = null;
  }
}

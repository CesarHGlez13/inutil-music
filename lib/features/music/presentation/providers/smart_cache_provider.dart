import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/audio_sources/audio_network_monitor.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/smart_cache/smart_cache_device_state.dart';
import '../../../../services/smart_cache/smart_cache_models.dart';
import '../../../../services/smart_cache/smart_cache_predictive_engine.dart';
import '../../../../services/smart_cache/smart_cache_service.dart';
import '../../../../services/smart_cache/smart_cache_store.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import 'apple_animated_artwork_provider.dart';
import 'music_providers.dart';
import 'video_preview_provider.dart';

final inutixSmartCacheProvider =
    ChangeNotifierProvider<InutixSmartCacheService>((ref) {
      final db = ref.read(databaseServiceProvider);
      final networkMonitor = AudioNetworkMonitor();
      final store = SmartCacheStore();
      final appleResolver = ref.read(appleAnimatedArtworkResolverProvider);
      late final InutixSmartCacheService service;
      service = InutixSmartCacheService(
        store: store,
        deviceReader: SmartCacheDeviceStateReader(
          networkMonitor: networkMonitor,
        ),
        predictiveEngine: InutixPredictiveEngine(databaseService: db),
        canvasUrlLookup: (candidate) async {
          final settings = ref.read(settingsControllerProvider).value;
          final mode =
              settings?.visualBackdropMode ??
              PlayerVisualBackdropMode.videoCanvas;
          switch (mode) {
            case PlayerVisualBackdropMode.staticCover:
            case PlayerVisualBackdropMode.subtleMotion:
              // Normal HD cover mode: never prefetch video assets.
              return null;
            case PlayerVisualBackdropMode.appleAnimatedArtwork:
              return appleResolver.resolve(
                AppleAnimatedArtworkTrack(
                  title: candidate.title,
                  artist: candidate.artist,
                  album: candidate.album,
                  duration: Duration(milliseconds: candidate.durationMs),
                  preferVertical: true,
                ),
              );
            case PlayerVisualBackdropMode.videoCanvas:
              final resolver = SpotifyCanvasResolver(smartCache: service);
              final spotifyUri = await resolver.resolve(
                SpotifyCanvasTrack(
                  candidate.title,
                  candidate.artist,
                  Duration(milliseconds: candidate.durationMs),
                ),
              );
              if (spotifyUri != null) return spotifyUri;
              final preview = await ref
                  .read(videoPreviewResolverProvider)
                  .resolveForTrack(
                    title: candidate.title,
                    artist: candidate.artist,
                    videoId: candidate.videoId,
                  );
              // Persist stable official iTunes preview videos into Smart Cache;
              // skip short-lived signed YouTube streams for background cache.
              if (preview != null &&
                  preview.videoUrl.host.toLowerCase().endsWith('apple.com')) {
                return preview.videoUrl;
              }
              // Priority 2 (only if no official Canvas / video preview exists):
              // pre-cache official Apple animated artwork so fallback is instant.
              return appleResolver.resolve(
                AppleAnimatedArtworkTrack(
                  title: candidate.title,
                  artist: candidate.artist,
                  album: candidate.album,
                  duration: Duration(milliseconds: candidate.durationMs),
                  preferVertical: true,
                ),
              );
          }
        },
      );
      unawaited(service.initialize());

      // Silent startup auto-prefetch on unmetered Wi-Fi (delayed 15s so cold
      // start, Home mini-canvas shelf, and initial playback get 100% network
      // priority; skipped in widget/unit test harnesses).
      Timer? startupTimer;
      if (!AppPlatform.isFlutterTest) {
        startupTimer = Timer(const Duration(seconds: 15), () {
          unawaited(service.maybeRunBackgroundAutoPrefetch());
        });

        // Queue lookahead: whenever the active track changes, silently prefetch
        // the next 3 tracks in the queue (covers + Canvas/animated artwork) so
        // skips feel Spotify-instant with zero intermediate swaps.
        ref.listen<AsyncValue<PlayerSnapshot>>(playerControllerProvider, (
          prev,
          next,
        ) {
          final snap = next.value;
          final currentId = snap?.trackId?.trim() ?? '';
          final prevId = prev?.value?.trackId?.trim() ?? '';
          if (currentId.isEmpty || currentId == prevId) return;

          final exported = ref
              .read(playerControllerProvider.notifier)
              .exportCompactRemoteQueue();
          final items = exported.items;
          final idx = exported.index;
          if (items.isEmpty || idx < 0 || idx + 1 >= items.length) return;

          final upcoming = <PredictivePrefetchCandidate>[];
          for (var i = idx + 1; i < items.length && upcoming.length < 3; i++) {
            final raw = items[i];
            final id = (raw['id'] ?? raw['trackId'] ?? '').toString().trim();
            final title = (raw['title'] ?? '').toString().trim();
            final artist = (raw['artist'] ?? '').toString().trim();
            if (id.isEmpty || title.isEmpty) continue;
            final rawThumb = (raw['thumbnailUrl'] ?? '').toString().trim();
            final thumb = rawThumb.isEmpty
                ? ''
                : (highResolutionGoogleArtworkSource(rawThumb) ?? rawThumb);
            final durMs = raw['durationMs'] is int
                ? raw['durationMs'] as int
                : int.tryParse(raw['durationMs']?.toString() ?? '') ?? 0;
            upcoming.add(
              PredictivePrefetchCandidate(
                trackKey: id,
                title: title,
                artist: artist,
                album: (raw['album'] ?? '').toString().trim(),
                thumbnailUrl: thumb.isEmpty ? null : thumb,
                videoId: id,
                durationMs: durMs,
                affinityScore: 0.9,
                coverPriority: SmartCachePriority.veryHigh,
                canvasPriority: SmartCachePriority.high,
                reason: 'Siguiente en cola',
              ),
            );
          }
          if (upcoming.isNotEmpty) {
            unawaited(
              service.prefetchQueueLookahead(
                upcoming,
                anchorTrackKey: currentId,
                maxTracks: 3,
              ),
            );
          }
        });
      }

      ref.onDispose(() {
        startupTimer?.cancel();
        service.cancelPendingPrefetch();
        unawaited(networkMonitor.dispose());
        unawaited(store.close());
      });
      return service;
    });

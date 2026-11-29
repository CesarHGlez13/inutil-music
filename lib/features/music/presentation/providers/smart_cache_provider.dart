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
import 'music_providers.dart';

final inutixSmartCacheProvider =
    ChangeNotifierProvider<InutixSmartCacheService>((ref) {
      final db = ref.read(databaseServiceProvider);
      final networkMonitor = AudioNetworkMonitor();
      final store = SmartCacheStore();
      final appleResolver = AppleAnimatedArtworkResolver();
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
              return resolver.resolve(
                SpotifyCanvasTrack(
                  candidate.title,
                  candidate.artist,
                  Duration(milliseconds: candidate.durationMs),
                ),
              );
          }
        },
      );
      unawaited(service.initialize());

      // Silent startup auto-prefetch on unmetered Wi-Fi (delayed 5s so app cold
      // start stays instant; skipped in widget/unit test harnesses).
      Timer? startupTimer;
      if (!AppPlatform.isFlutterTest) {
        startupTimer = Timer(const Duration(seconds: 5), () {
          unawaited(service.maybeRunBackgroundAutoPrefetch());
        });

        // Queue lookahead: whenever the active track changes, silently prefetch
        // the next 2 tracks in the queue (covers + Canvas on unmetered Wi-Fi).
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
          for (var i = idx + 1; i < items.length && upcoming.length < 2; i++) {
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

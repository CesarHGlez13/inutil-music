import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/inutil_canvas_engine.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_visual_backdrop_engines.dart';
import 'package:inutil_music/services/animated_artwork/apple_animated_artwork_resolver.dart';
import 'package:inutil_music/services/player/playback_network_pressure.dart';
import 'package:inutil_music/services/player/playback_visual_cache.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_models.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_store.dart';
import 'package:inutil_music/services/spotify_canvas/spotify_canvas_resolver.dart';
import 'package:inutil_music/services/video_preview/video_preview_resolver.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppleAnimatedArtworkResolver canonical & persistent caching', () {
    test(
      'deduplicates lookups across different durations and shares positive cache across album variants',
      () async {
        var calls = 0;
        final resolver = AppleAnimatedArtworkResolver(
          fetchJson: (uri) async {
            calls++;
            if (uri.host == 'artwork.m8tec.top') {
              return {
                'artist': 'Kane Rodriguez',
                'album': 'El Comienzo',
                'url_tall': 'https://mvod.itunes.apple.com/master.m3u8',
              };
            }
            return null;
          },
          fetchText: (uri) async {
            if (uri.path == '/master.m3u8') {
              return '#EXTM3U\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=2100000,CODECS="avc1.64001f",RESOLUTION=720x960\n'
                  'media_720x960.m3u8\n';
            }
            return '#EXTM3U\n#EXT-X-MAP:URI="loop.mp4",BYTERANGE="100@0"\n';
          },
        );

        final first = await resolver.resolve(
          const AppleAnimatedArtworkTrack(
            title: 'Se Volvieron Locos',
            artist: 'Kane Rodriguez',
            album: 'El Comienzo',
            duration: Duration.zero,
            preferVertical: true,
          ),
        );
        // Same track when real audio duration arrives (0ms -> 176s): must be 0 extra calls!
        final second = await resolver.resolve(
          const AppleAnimatedArtworkTrack(
            title: 'Se Volvieron Locos',
            artist: 'Kane Rodriguez',
            album: 'El Comienzo',
            duration: Duration(seconds: 176),
            preferVertical: true,
          ),
        );
        // Same track from a caller without album metadata: must hit canonical positive cache!
        final third = await resolver.resolve(
          const AppleAnimatedArtworkTrack(
            title: 'Se Volvieron Locos (Official Video)',
            artist: 'Kane Rodriguez',
            album: '',
            duration: Duration(seconds: 176),
            preferVertical: true,
          ),
        );

        final expected = Uri.parse('https://mvod.itunes.apple.com/loop.mp4');
        expect(first, expected);
        expect(second, expected);
        expect(third, expected);
        expect(calls, 1);
      },
    );

    test(
      'persists resolved URLs and negative misses to disk across cold starts',
      () async {
        final dir = await Directory.systemTemp.createTemp('apple-url-cache-');
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        var firstCalls = 0;
        final resolverA = AppleAnimatedArtworkResolver(
          persistToDisk: true,
          cacheDirectoryProvider: () async => dir,
          fetchJson: (uri) async {
            firstCalls++;
            if (uri.host == 'artwork.m8tec.top') {
              return {
                'artist': 'Linkin Park',
                'album': 'Meteora',
                'url_tall': 'https://mvod.itunes.apple.com/m.m3u8',
              };
            }
            return null;
          },
          fetchText: (uri) async {
            if (uri.path == '/m.m3u8') {
              return '#EXTM3U\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.64001f",RESOLUTION=720x960\n'
                  'v_720x960.m3u8\n';
            }
            return '#EXTM3U\n#EXT-X-MAP:URI="meteora.mp4",BYTERANGE="100@0"\n';
          },
        );

        const track = AppleAnimatedArtworkTrack(
          title: 'Numb',
          artist: 'Linkin Park',
          album: 'Meteora',
          duration: Duration(seconds: 187),
          preferVertical: true,
        );
        expect(
          await resolverA.resolve(track),
          Uri.parse('https://mvod.itunes.apple.com/meteora.mp4'),
        );
        expect(firstCalls, 1);

        // Wait for the debounced atomic disk flush (1.5s).
        await Future<void>.delayed(const Duration(milliseconds: 1800));

        var secondCalls = 0;
        final resolverB = AppleAnimatedArtworkResolver(
          persistToDisk: true,
          cacheDirectoryProvider: () async => dir,
          fetchJson: (uri) async {
            secondCalls++;
            return null;
          },
          fetchText: (_) async => null,
        );
        expect(
          await resolverB.resolve(track),
          Uri.parse('https://mvod.itunes.apple.com/meteora.mp4'),
        );
        expect(secondCalls, 0);
      },
    );
  });

  group('VideoPreviewResolver deduplication', () {
    test(
      'queries iTunes artist music videos only once during track fallback',
      () async {
        final queriedTerms = <String>[];
        final resolver = VideoPreviewResolver(
          fetchJson: (uri) async {
            final term = uri.queryParameters['term'] ?? '';
            queriedTerms.add(term);
            if (term == 'Christian Nodal') {
              return {
                'results': [
                  {
                    'trackName': 'Adiós Amor',
                    'artistName': 'Christian Nodal',
                    'previewUrl': 'https://video-ssl.itunes.apple.com/adios.m4v',
                  },
                ],
              };
            }
            return {'results': []};
          },
        );

        final clip = await resolver.resolveForTrack(
          title: 'Canción Sin Video Individual',
          artist: 'Christian Nodal',
        );
        expect(
          clip,
          isNull,
          reason: 'Must never borrow a different song video from the same artist',
        );
        expect(
          queriedTerms.where((t) => t == 'Christian Nodal').length,
          1,
          reason: 'Must not query the exact same artist twice in a row',
        );
      },
    );
  });

  group('PlaybackVisualCache stability', () {
    test(
      'preserveExistingVideo and seedLocalVideo prevent reloads during transient loading',
      () async {
        final dir = await Directory.systemTemp.createTemp('visual-preserve-');
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });
        final localMp4 = await File('${dir.path}/seeded.mp4').writeAsBytes([1, 2, 3, 4]);
        final remoteUri = Uri.https('mvod.itunes.apple.com', '/loop.mp4');

        final cache = PlaybackVisualCache(
          directory: () async => dir,
          sharedArtworkLookup: (_) async => null,
        );
        addTearDown(cache.dispose);

        cache.seedLocalVideo(
          trackKey: 'id:track1',
          sourceUrl: remoteUri,
          file: localMp4,
        );
        expect(cache.videoFileFor('id:track1', remoteUri), Uri.file(localMp4.path));

        // Transient audio loading passes videoUrl: null with preserveExistingVideo: true
        // -> must NOT wipe the already-ready video file!
        cache.activate(
          trackKey: 'id:track1',
          coverSource: null,
          videoUrl: null,
          preserveExistingVideo: true,
        );
        expect(cache.videoFileFor('id:track1', remoteUri), Uri.file(localMp4.path));
      },
    );
  });

  group('PlayerVisualBackdropEngines zero-reload HTTP->file upgrade', () {
    test(
      'CanvasVisualEngine and AnimatedCoverVisualEngine keep identical sceneKey across HTTP->file upgrade',
      () {
        const canonical = 'https://video-ssl.itunes.apple.com/clip.m4v';
        PlayerVisualBackdropRequest makeReq(
          PlayerVisualEngineKind kind,
          Uri videoUrl,
        ) => PlayerVisualBackdropRequest(
          engineKind: kind,
          trackIdentity: 'id:123',
          artworkSource: 'https://example.com/cover.jpg',
          artworkFallbackSource: null,
          isResolvingArtwork: false,
          videoUrl: videoUrl,
          videoCanonicalKey: canonical,
          isResolvingVideo: false,
          videoStartOffset: Duration.zero,
          videoDurationHint: const Duration(minutes: 3),
          isPlaying: true,
          isLoadingAudio: false,
          motionAllowed: true,
          accentColor: Colors.blue,
          secondaryAccentColor: Colors.indigo,
          transitionStyle: PlayerVisualTransitionStyle.blurMorph,
          trackTransitionsEnabled: true,
          disableAnimations: false,
        );

        final canvasHttp = CanvasVisualEngine.plan(
          makeReq(PlayerVisualEngineKind.canvas, Uri.parse(canonical)),
        );
        final canvasLocal = CanvasVisualEngine.plan(
          makeReq(PlayerVisualEngineKind.canvas, Uri.file('/cache/clip.mp4')),
        );
        expect(canvasLocal.sceneKey, canvasHttp.sceneKey);

        final animHttp = AnimatedCoverVisualEngine.plan(
          makeReq(PlayerVisualEngineKind.animatedCover, Uri.parse(canonical)),
        );
        final animLocal = AnimatedCoverVisualEngine.plan(
          makeReq(
            PlayerVisualEngineKind.animatedCover,
            Uri.file('/cache/anim.mp4'),
          ),
        );
        expect(animLocal.sceneKey, animHttp.sceneKey);
      },
    );
  });

  group('InutilCanvasEngine early ready event capture', () {
    const methodChannel = MethodChannel('inutil_music/canvas_video');
    const eventChannel = EventChannel('inutil_music/canvas_video/events');

    tearDown(() {
      InutilCanvasEngine.debugOverrideSupported = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(eventChannel, null);
    });

    test('captures ready event emitted before native create() Future completes', () async {
      MockStreamHandlerEventSink? sink;
      final listened = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            eventChannel,
            MockStreamHandler.inline(
              onListen: (_, s) {
                sink = s;
                if (!listened.isCompleted) listened.complete();
              },
              onCancel: (_) => sink = null,
            ),
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            if (call.method == 'create') {
              await listened.future;
              // Simulate a fast local decoder emitting `ready` BEFORE
              // `create` returns playerId/textureId to Dart!
              sink?.success(<String, dynamic>{
                'playerId': 99,
                'event': 'ready',
                'width': 720.0,
                'height': 1280.0,
                'rotation': 0,
              });
              // Let the EventChannel message propagate before returning.
              await Future<void>.delayed(Duration.zero);
              return <String, dynamic>{'playerId': 99, 'textureId': 123};
            }
            return null;
          });

      final controller = await InutilCanvasEngine.create(
        uri: Uri.file('/cache/instant.mp4'),
        startOffset: Duration.zero,
        durationHint: const Duration(seconds: 10),
        playing: true,
      );
      addTearDown(controller.dispose);

      expect(controller.isReady, isTrue);
      expect(controller.size, const Size(720, 1280));
    });
  });

  group('Spotify-grade synchronous Frame-0 peek & Canvas-first isolation', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    test(
      'SmartCacheStore sync index hydrates on startup and never returns Apple animated cover as Spotify Canvas',
      () async {
        final dir = await Directory.systemTemp.createTemp('sc-sync-index-');
        addTearDown(() async {
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final store = SmartCacheStore(rootDirectoryProvider: () async => dir);
        await store.ensureReady();
        addTearDown(store.close);

        const appleUrl = 'https://mvod.itunes.apple.com/el_comienzo.mp4';
        await store.putBytes(
          cacheKey: 'track_canvas:apple_only',
          trackKey: 'se volvieron locos|kane rodriguez',
          trackLabel: 'Se Volvieron Locos',
          kind: SmartCacheAssetKind.trackCanvas,
          priority: SmartCachePriority.high,
          bytes: const [10, 20, 30, 40],
          sourceUrl: appleUrl,
          extension: 'mp4',
        );

        // Exact URL lookup finds the Apple animated file synchronously on Frame 0!
        expect(store.lookupBySourceUrlSync(appleUrl), isNotNull);
        // Spotify Canvas lookup with excludeAppleAnimated: true MUST ignore it
        // so Apple animated cover never hijacks Canvas priority!
        expect(
          store.lookupByTrackAndKindSync(
            'se volvieron locos|kane rodriguez',
            SmartCacheAssetKind.trackCanvas,
            excludeAppleAnimated: true,
          ),
          isNull,
        );
        expect(
          await store.lookupByTrackAndKind(
            'se volvieron locos|kane rodriguez',
            SmartCacheAssetKind.trackCanvas,
            excludeAppleAnimated: true,
          ),
          isNull,
        );

        // Now store an official Canvas video for the same track.
        const canvasUrl = 'https://video-ssl.itunes.apple.com/official_canvas.m4v';
        await store.putBytes(
          cacheKey: 'track_canvas:official',
          trackKey: 'se volvieron locos|kane rodriguez',
          trackLabel: 'Se Volvieron Locos',
          kind: SmartCacheAssetKind.trackCanvas,
          priority: SmartCachePriority.veryHigh,
          bytes: const [50, 60, 70, 80],
          sourceUrl: canvasUrl,
          extension: 'mp4',
        );
        expect(store.lookupBySourceUrlSync(canvasUrl), isNotNull);
        expect(
          store.lookupByTrackAndKindSync(
            'se volvieron locos|kane rodriguez',
            SmartCacheAssetKind.trackCanvas,
            excludeAppleAnimated: true,
          ),
          isNotNull,
        );
      },
    );

    test(
      'resolvers expose synchronous peekCached after resolution for 0ms Frame-0 hits',
      () async {
        final apple = AppleAnimatedArtworkResolver(
          fetchJson: (uri) async => uri.host == 'artwork.m8tec.top'
              ? {
                  'artist': 'Linkin Park',
                  'album': 'Meteora',
                  'url_tall': 'https://mvod.itunes.apple.com/m.m3u8',
                }
              : null,
          fetchText: (uri) async => uri.path == '/m.m3u8'
              ? '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.64001f",RESOLUTION=720x960\nv_720x960.m3u8\n'
              : '#EXTM3U\n#EXT-X-MAP:URI="ok.mp4",BYTERANGE="100@0"\n',
        );
        const track = AppleAnimatedArtworkTrack(
          title: 'Numb',
          artist: 'Linkin Park',
          album: 'Meteora',
          duration: Duration.zero,
          preferVertical: true,
        );
        expect(apple.peekCached(track).known, isFalse);
        await apple.resolve(track);
        final applePeek = apple.peekCached(track);
        expect(applePeek.known, isTrue);
        expect(applePeek.url, Uri.parse('https://mvod.itunes.apple.com/ok.mp4'));

        final preview = VideoPreviewResolver(
          fetchJson: (_) async => {
            'results': [
              {
                'trackName': 'Numb',
                'artistName': 'Linkin Park',
                'previewUrl': 'https://video-ssl.itunes.apple.com/numb.m4v',
              },
            ],
          },
        );
        expect(
          preview.peekCachedForTrack(title: 'Numb', artist: 'Linkin Park').known,
          isFalse,
        );
        await preview.resolveForTrack(title: 'Numb', artist: 'Linkin Park');
        final previewPeek = preview.peekCachedForTrack(
          title: 'Numb',
          artist: 'Linkin Park',
        );
        expect(previewPeek.known, isTrue);
        expect(
          previewPeek.clip?.videoUrl.toString(),
          'https://video-ssl.itunes.apple.com/numb.m4v',
        );

        // SpotifyCanvasResolver without Media Vault knows synchronously it's null.
        final spotify = SpotifyCanvasResolver();
        final spotifyPeek = spotify.peekCached(
          const SpotifyCanvasTrack('Numb', 'Linkin Park', Duration.zero),
        );
        expect(spotifyPeek.known, isTrue);
        expect(spotifyPeek.uri, isNull);
      },
    );

    test(
      'Audio-first bandwidth protection: audioBufferLow defers heavy visuals and Apple resolver picks lightweight 720p',
      () async {
        final pressure = PlaybackNetworkPressure.instance;
        pressure.resetForTesting();
        expect(pressure.shouldDeferHeavyVisuals, isFalse);

        pressure.setAudioBufferLow(true);
        expect(pressure.shouldDeferHeavyVisuals, isTrue);

        pressure.setAudioBufferLow(false);
        expect(pressure.shouldDeferHeavyVisuals, isFalse);

        final resolver = AppleAnimatedArtworkResolver(
          fetchJson: (uri) async {
            if (uri.host == 'artwork.m8tec.top') {
              return {
                'artist': 'José Madero',
                'album': 'Giallo',
                'url_tall': 'https://mvod.itunes.apple.com/master_bw.m3u8',
              };
            }
            return null;
          },
          fetchText: (uri) async {
            if (uri.path.endsWith('master_bw.m3u8')) {
              return '#EXTM3U\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=5600000,RESOLUTION=1080x1080,CODECS="avc1.640028"\n'
                  'heavy_1080.m3u8\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=2100000,RESOLUTION=720x720,CODECS="avc1.64001f"\n'
                  'light_720.m3u8\n';
            }
            if (uri.path.endsWith('light_720.m3u8')) {
              return '#EXTM3U\n#EXT-X-MAP:URI="light_720_init.mp4"\nlight_720_seg.mp4\n';
            }
            return '#EXTM3U\n#EXT-X-MAP:URI="heavy_1080_init.mp4"\nheavy_1080_seg.mp4\n';
          },
        );

        final resolved = await resolver.resolve(
          const AppleAnimatedArtworkTrack(
            title: "Gardenias '87",
            artist: 'José Madero',
            album: 'Giallo',
            duration: Duration(minutes: 4),
            preferVertical: true,
          ),
        );
        expect(resolved?.path, contains('light_720'));

        // RemotePrefetchPlanner retains recentPreviousTracks for instant back-skip.
        final tracks = List<TrackInfo>.generate(
          6,
          (i) => TrackInfo(
            id: 't$i',
            title: 'Track $i',
            artist: 'Artist $i',
            url: 'https://music.youtube.com/watch?v=trackid000$i',
          ),
        );
        final plan = RemotePrefetchPlanner.build(
          queue: tracks,
          currentIndex: 4,
          queueGeneration: 1,
          shuffleEnabled: true,
          shufflePlan: const [5],
          repeatMode: PlaybackRepeatMode.off,
          actualPreviousTrack: tracks[2],
          recentPreviousTracks: [tracks[2], tracks[0], tracks[1]],
          depth: 2,
        );
        expect(plan, isNotNull);
        expect(
          plan!.cacheWindow.map((t) => t.id),
          containsAll(<String>['t4', 't5', 't2', 't0', 't1']),
        );
      },
    );
  });
}

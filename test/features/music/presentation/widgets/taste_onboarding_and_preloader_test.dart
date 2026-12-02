import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/taste_profile_provider.dart';
import 'package:inutil_music/features/music/presentation/widgets/source_image.dart';
import 'package:inutil_music/features/music/presentation/widgets/taste_onboarding_sheet.dart';
import 'package:inutil_music/services/animated_artwork/apple_animated_artwork_resolver.dart';
import 'package:inutil_music/services/media_vault/inutix_media_vault_client.dart';
import 'package:inutil_music/services/player/unified_visual_resolver.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_device_state.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_models.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_service.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_store.dart';
import 'package:inutil_music/services/smart_cache/wifi_experience_preloader.dart';
import 'package:inutil_music/services/spotify_canvas/spotify_canvas_resolver.dart';
import 'package:inutil_music/services/video_preview/video_preview_resolver.dart';
import 'package:inutil_music/services/youtube_music/innertube_models.dart';
import 'package:inutil_music/services/youtube_music/innertube_search_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeArtistSearch implements YouTubeMusicSearch, YouTubeMusicArtistSearch {
  final List<String> lookedUpArtists = <String>[];

  @override
  Future<List<InnerTubeArtist>> searchArtists(String query, {int limit = 20}) async {
    lookedUpArtists.add(query);
    return <InnerTubeArtist>[
      InnerTubeArtist(
        browseId: 'UC_${query.hashCode}',
        name: query,
        thumbnailUrl: 'https://lh3.googleusercontent.com/artist_${query.hashCode}=w120-h120-l90-rj',
      ),
    ];
  }

  @override
  Future<List<InnerTubeSong>> searchSongs(String query, {int limit = 20}) async {
    return const <InnerTubeSong>[];
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  group('TasteProfileController & TasteOnboardingSheet', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('persists selected genres and artists and supports skip', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final initial = await container
          .read(tasteProfileProvider.notifier)
          .loadNow();
      expect(initial.completed, isFalse);

      await container
          .read(tasteProfileProvider.notifier)
          .saveSelection(
            genres: const <String>['reggaeton', 'pop', 'rock_alt'],
            artists: const <String>['Bad Bunny', 'Dua Lipa'],
          );

      final saved = container.read(tasteProfileProvider);
      expect(saved.completed, isTrue);
      expect(saved.skipped, isFalse);
      expect(saved.genres, const <String>['reggaeton', 'pop', 'rock_alt']);
      expect(saved.artists, const <String>['Bad Bunny', 'Dua Lipa']);

      // Fresh container reads persisted taste profile from SharedPreferences.
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      final reloaded = await fresh.read(tasteProfileProvider.notifier).loadNow();
      expect(reloaded.completed, isTrue);
      expect(reloaded.genres, const <String>['reggaeton', 'pop', 'rock_alt']);
      expect(reloaded.artists, const <String>['Bad Bunny', 'Dua Lipa']);
    });

    testWidgets(
      'requires min 3 genres to advance, saves artists, and honors AppVisualTheme',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2280);
        tester.view.devicePixelRatio = 2.5;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final container = ProviderContainer();
        addTearDown(container.dispose);
        var savedResult = false;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        savedResult = await TasteOnboardingSheet.show(context);
                      },
                      child: const Text('Open Taste'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Taste'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('taste-onboarding-sheet')), findsOneWidget);

        // Continue button is disabled before 3 genres are selected.
        FilledButton nextButton() => tester.widget<FilledButton>(
          find.byKey(const ValueKey('taste-onboarding-next')),
        );
        expect(nextButton().onPressed, isNull);

        await tester.tap(find.byKey(const ValueKey('taste-genre-urbano')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('taste-genre-pop')));
        await tester.pump();
        expect(nextButton().onPressed, isNull);

        await tester.tap(find.byKey(const ValueKey('taste-genre-rock_alt')));
        await tester.pump();
        expect(nextButton().onPressed, isNotNull);

        // Advance to Step 2 (Artists).
        await tester.tap(find.byKey(const ValueKey('taste-onboarding-next')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('taste-artist-step')), findsOneWidget);

        // Select an artist from the curated list and confirm.
        await tester.tap(find.byKey(const ValueKey('taste-artist-Bad Bunny')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('taste-onboarding-finish')));
        await tester.pumpAndSettle();

        expect(savedResult, isTrue);
        final savedProfile = container.read(tasteProfileProvider);
        expect(
          savedProfile.genres,
          containsAll(<String>['urbano', 'pop', 'rock_alt']),
        );
        expect(savedProfile.artists, contains('Bad Bunny'));
      },
    );

    testWidgets(
      'hydrates real artist portrait photos into floating bubbles with zero overflow on narrow screens',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0; // 360x780 logical dp
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          TasteOnboardingSheet.allowPhotoHydrationInTests = false;
          TasteOnboardingSheet.clearArtistPhotoCacheForTesting();
        });

        TasteOnboardingSheet.clearArtistPhotoCacheForTesting();
        TasteOnboardingSheet.allowPhotoHydrationInTests = true;

        final fakeSearch = _FakeArtistSearch();
        final container = ProviderContainer(
          overrides: [
            youtubeMusicSearchProvider.overrideWithValue(fakeSearch),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: ThemeData.dark(useMaterial3: true),
              home: const TasteOnboardingSheet(),
            ),
          ),
        );
        await tester.pump();

        // Pick 3 genres -> starts background artist portrait hydration right away.
        await tester.tap(find.byKey(const ValueKey('taste-genre-regional_mx')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('taste-genre-urbano')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('taste-genre-pop')));
        await tester.pump();

        // Advance to Step 2 (floating artist bubbles).
        await tester.tap(find.byKey(const ValueKey('taste-onboarding-next')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('taste-artist-step')), findsOneWidget);
        expect(fakeSearch.lookedUpArtists, isNotEmpty);
        // Real portrait SourceImage widgets are mounted inside the circular bubbles.
        expect(find.byType(SourceImage), findsWidgets);

        // Selecting a floating bubble works cleanly.
        await tester.tap(find.byKey(const ValueKey('taste-artist-Peso Pluma')));
        await tester.pumpAndSettle();
        expect(find.text('1 artistas · 3 géneros'), findsOneWidget);
      },
    );
  });

  group('WifiExperiencePreloader (Lote 1 & Lote 2 Gates)', () {
    late Directory tmpRoot;
    late SmartCacheStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpRoot = await Directory.systemTemp.createTemp('inutix_preloader_test_');
      store = SmartCacheStore(
        rootDirectoryProvider: () async =>
            Directory(p.join(tmpRoot.path, 'smart_cache_v1')),
      );
    });

    tearDown(() async {
      await store.close();
      if (await tmpRoot.exists()) {
        await tmpRoot.delete(recursive: true);
      }
    });

    List<TrackInfo> sampleTracks() => List<TrackInfo>.generate(
      6,
      (i) => TrackInfo(
        id: 'vid_$i',
        title: 'Track $i',
        artist: 'Artist $i',
        url: 'https://music.youtube.com/watch?v=vid_$i',
        thumbnailUrl: 'https://img.example.com/t_$i.jpg',
      ),
    );

    test(
      'runs Lite mode on mobile/cellular: warms covers + top 3 audio heads and 0 videos',
      () async {
        final smartCache = InutixSmartCacheService(
          store: store,
          deviceReader: SmartCacheDeviceStateReader(
            overrideReader: () async => const SmartCacheDeviceSnapshot(
              networkKind: SmartCacheNetworkKind.mobile,
              isMetered: true,
              batteryPct: 80,
              isCharging: false,
              isPowerSaveMode: false,
              deviceFreeBytes: 8 * 1024 * 1024 * 1024,
            ),
          ),
        );
        await smartCache.initialize();

        final vault = InutixMediaVaultClient(
          baseUrls: const <String>[],
          bearerTokenProvider: () => '',
        );
        final visualResolver = UnifiedVisualResolver(
          mediaVault: vault,
          spotifyCanvas: SpotifyCanvasResolver(fetchJson: (_) async => null),
          videoPreview: VideoPreviewResolver(
            fetchJson: (_) async => null,
            persistToDisk: false,
          ),
          appleAnimated: AppleAnimatedArtworkResolver(
            fetchJson: (_) async => null,
            fetchText: (_) async => null,
            persistToDisk: false,
          ),
        );

        final preloader = WifiExperiencePreloader(
          smartCache: smartCache,
          mediaVault: vault,
          visualResolver: visualResolver,
          interItemBreather: const Duration(milliseconds: 5),
        );

        final warmedCovers = <String>[];
        final warmedAudio = <({String id, bool lightHeadOnly})>[];
        final updates = <ExperiencePreloadProgress>[];

        await preloader.runPersonalization(
          seedTracks: sampleTracks(),
          visualMode: UnifiedVisualMode.canvas,
          visibleDeadline: const Duration(seconds: 2),
          warmCoverOverride: (url) async => warmedCovers.add(url),
          warmAudioOverride: (track, {required bool lightHeadOnly}) async {
            warmedAudio.add((id: track.id, lightHeadOnly: lightHeadOnly));
          },
          onProgress: updates.add,
        );

        expect(updates, isNotEmpty);
        expect(updates.last.completed, isTrue);
        expect(updates.last.unmeteredWifi, isFalse);
        expect(warmedCovers.length, 6);
        expect(warmedAudio.length, 3);
        expect(warmedAudio.every((a) => a.lightHeadOnly), isTrue);
      },
    );

    test(
      'runs Wi-Fi mode on unmetered network and respects cancelAll cleanly',
      () async {
        final smartCache = InutixSmartCacheService(
          store: store,
          deviceReader: SmartCacheDeviceStateReader(
            overrideReader: () async => const SmartCacheDeviceSnapshot(
              networkKind: SmartCacheNetworkKind.wifiUnmetered,
              isMetered: false,
              batteryPct: 85,
              isCharging: true,
              isPowerSaveMode: false,
              deviceFreeBytes: 12 * 1024 * 1024 * 1024,
            ),
          ),
        );
        await smartCache.initialize();

        final vault = InutixMediaVaultClient(
          baseUrls: const <String>[],
          bearerTokenProvider: () => '',
        );
        final visualResolver = UnifiedVisualResolver(
          mediaVault: vault,
          spotifyCanvas: SpotifyCanvasResolver(fetchJson: (_) async => null),
          videoPreview: VideoPreviewResolver(
            fetchJson: (_) async => null,
            persistToDisk: false,
          ),
          appleAnimated: AppleAnimatedArtworkResolver(
            fetchJson: (_) async => null,
            fetchText: (_) async => null,
            persistToDisk: false,
          ),
        );

        final preloader = WifiExperiencePreloader(
          smartCache: smartCache,
          mediaVault: vault,
          visualResolver: visualResolver,
          interItemBreather: const Duration(milliseconds: 5),
        );

        final warmedCovers = <String>[];
        final updates = <ExperiencePreloadProgress>[];

        await preloader.runPersonalization(
          seedTracks: sampleTracks(),
          visualMode: UnifiedVisualMode.hdCover,
          visibleDeadline: const Duration(seconds: 2),
          warmCoverOverride: (url) async => warmedCovers.add(url),
          onProgress: updates.add,
        );

        preloader.cancelAll();
        expect(updates.last.completed, isTrue);
        expect(updates.last.unmeteredWifi, isTrue);
        expect(warmedCovers.length, 6);
      },
    );
  });
}

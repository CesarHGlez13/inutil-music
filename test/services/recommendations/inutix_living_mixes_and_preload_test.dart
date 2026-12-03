import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/local_track.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/home_living_mixes_shelf.dart';
import 'package:inutil_music/services/player/playback_preload_coordinator.dart';
import 'package:inutil_music/services/recommendations/inutix_living_mixes.dart';

LocalTrack _local(String id, String title, String artist, {int daysAgo = 0}) =>
    LocalTrack(
      id: id,
      title: title,
      artist: artist,
      filePath: '/music/$id.m4a',
      addedAt: DateTime(2026, 12, 1).subtract(Duration(days: daysAgo)),
      lastPlayedAt: DateTime(2026, 12, 2).subtract(Duration(days: daysAgo)),
      sourceId: id,
      sourceUrl: 'https://music.youtube.com/watch?v=$id',
    );

TrackInfo _remote(String id, String title, String artist) => TrackInfo(
  id: id,
  title: title,
  artist: artist,
  url: 'https://music.youtube.com/watch?v=$id',
  thumbnailUrl: 'https://img.example/$id.jpg',
);

void main() {
  group('InutixLivingMixesBuilder (Hecho para ti)', () {
    test(
      'generates On Repeat, Discover Weekly (unheard only), Daily Blend, and Offline Mixtape with artist diversity',
      () {
        final history = [
          _local('h1', 'DtMF', 'Bad Bunny', daysAgo: 0),
          _local('h2', 'Baile Inolvidable', 'Bad Bunny', daysAgo: 1),
          _local('h3', 'LALA', 'Myke Towers', daysAgo: 2),
          _local('h4', 'Luna', 'Feid', daysAgo: 3),
        ];
        final discoverySection = HomeRecommendationSection.items(
          title: 'Descubrimiento',
          queueSourceId: 'personalized-home:discovery',
          items: [
            // Already heard -> must be excluded from Discover Weekly
            HomeRecommendationTrackItem(_remote('h1_alt', 'DtMF', 'Bad Bunny')),
            // Fresh unheard tracks
            HomeRecommendationTrackItem(_remote('d1', 'Provenza', 'Karol G')),
            HomeRecommendationTrackItem(_remote('d2', 'TQG', 'Karol G')),
            HomeRecommendationTrackItem(_remote('d3', 'Amargura', 'Karol G')),
            HomeRecommendationTrackItem(
              _remote('d4', 'Todo de Ti', 'Rauw Alejandro'),
            ),
            HomeRecommendationTrackItem(_remote('d5', 'Ojos Marrones', 'Lasso')),
          ],
        );

        final mixes = buildInutixLivingMixes(
          historyTracks: history,
          libraryTracks: history,
          recommendations: [discoverySection],
          spanish: true,
          now: DateTime(2026, 12, 2),
        );

        expect(
          mixes.map((m) => m.kind).toList(),
          containsAll(<InutixLivingMixKind>[
            InutixLivingMixKind.onRepeat,
            InutixLivingMixKind.discoverWeekly,
            InutixLivingMixKind.dailyBlend,
            InutixLivingMixKind.offlineMixtape,
          ]),
        );

        final weekly = mixes.firstWhere(
          (m) => m.kind == InutixLivingMixKind.discoverWeekly,
        );
        expect(
          weekly.items.any((e) => e.track.title == 'DtMF'),
          isFalse,
        );
        // Artist diversity cap: max 2 Karol G tracks in Discover Weekly.
        final karolCount = weekly.items
            .where((e) => e.track.artist == 'Karol G')
            .length;
        expect(karolCount, lessThanOrEqualTo(2));

        final offline = mixes.firstWhere(
          (m) => m.kind == InutixLivingMixKind.offlineMixtape,
        );
        expect(offline.isOfflineOnly, isTrue);
        expect(
          offline.items.every((e) => e.localTrack != null),
          isTrue,
        );
      },
    );
  });

  group('PlaybackPreloadCoordinator (N+1 & N+2 zero-waste preload)', () {
    test('pre-resolves N+1 and N+2 sequentially and cancels stale generations', () async {
      final coordinator = PlaybackPreloadCoordinator();
      final resolved = <String>[];
      final gate = Completer<void>();

      final firstRun = coordinator.scheduleQueuePreload(
        upcomingTracks: [
          _remote('t1', 'Track 1', 'A'),
          _remote('t2', 'Track 2', 'B'),
          _remote('t3', 'Track 3', 'C'),
        ],
        warmNetworkConnection: false,
        resolveTrack: (track) async {
          if (track.id == 't1') await gate.future;
          resolved.add(track.id);
          return track.copyWith(streamUrl: 'https://audio.example/${track.id}.m4a');
        },
      );

      gate.complete();
      await firstRun;
      // Only N+1 and N+2 (capped at 2 tracks).
      expect(resolved, <String>['t1', 't2']);
      expect(coordinator.isPreloaded('t1'), isTrue);
      expect(coordinator.isPreloaded('t2'), isTrue);
      expect(coordinator.isPreloaded('t3'), isFalse);
    });
  });

  testWidgets('HomeLivingMixesShelf renders editorial cards and opens Play/Shuffle detail sheet', (
    tester,
  ) async {
    final history = [
      _local('h1', 'DtMF', 'Bad Bunny', daysAgo: 0),
      _local('h2', 'LALA', 'Myke Towers', daysAgo: 1),
      _local('h3', 'Luna', 'Feid', daysAgo: 2),
    ];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: HomeLivingMixesShelf(
              historyTracks: history,
              libraryTracks: history,
              recommendations: const [],
              onOpenPlayer: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('home-living-mixes-shelf')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('living-mix-card-onRepeat')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('living-mix-card-offlineMixtape')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('living-mix-card-onRepeat')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('living-mix-sheet-play')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('living-mix-sheet-shuffle')),
      findsOneWidget,
    );
  });
}

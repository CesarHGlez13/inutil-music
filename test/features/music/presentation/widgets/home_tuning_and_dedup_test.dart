import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/local_track.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/home_mini_canvas_shelf.dart';
import 'package:inutil_music/services/media_vault/inutix_media_vault_client.dart';
import 'package:inutil_music/services/recommendations/recommendation_feed_models.dart';

TrackInfo _remote(String id, String title, String artist) => TrackInfo(
  id: id,
  title: title,
  artist: artist,
  url: 'https://youtube.com/watch?v=$id',
  duration: const Duration(minutes: 3),
);

LocalTrack _local(String id, String title, String artist) => LocalTrack(
  id: id,
  title: title,
  artist: artist,
  filePath: 'https://youtube.com/watch?v=$id',
  addedAt: DateTime(2026, 12, 1),
  duration: const Duration(minutes: 3),
);

void main() {
  group('selectTunedToYouCandidates (Spotify/Apple En tu sintonía logic)', () {
    test(
      'never returns a lone card (< 3 items) so no empty black gap appears',
      () {
        final candidates = selectTunedToYouCandidates(
          historyTracks: [_local('h1', "Gardenias '87", 'José Madero')],
          recommendations: const [],
          currentlyPlayingKey: canonicalVisualTrackKey(
            "Gardenias '87",
            'José Madero',
          ),
        );
        expect(candidates, isEmpty);
      },
    );

    test(
      'balances discovery & favorites, enforces 1-per-artist diversity, skips currently playing and top of Seguir escuchando',
      () {
        final continueSection = HomeRecommendationSection.items(
          title: 'Seguir escuchando',
          queueSourceId: 'personalized-home:continueListening',
          personalizedKind: PersonalizedSectionKind.continueListening,
          items: [
            HomeRecommendationTrackItem(_remote('c1', 'Aire', 'Jesse & Joy')),
            HomeRecommendationTrackItem(
              _remote('c2', 'Capaz', 'Alleh, Yorghaki'),
            ),
          ],
        );

        final discoverySection = HomeRecommendationSection.items(
          title: 'Descubrimiento',
          queueSourceId: 'personalized-home:discovery',
          personalizedKind: PersonalizedSectionKind.discovery,
          items: [
            HomeRecommendationTrackItem(
              _remote('d1', 'Sin Ampersand', 'José Madero'),
            ),
            HomeRecommendationTrackItem(
              _remote('d2', 'Plural Siendo Singular', 'José Madero'),
            ),
            HomeRecommendationTrackItem(_remote('d3', 'un x100to', 'Grupo Frontera')),
            HomeRecommendationTrackItem(_remote('d4', 'DtMF', 'Bad Bunny')),
            HomeRecommendationTrackItem(_remote('d5', 'Baile Inolvidable', 'Bad Bunny')),
            HomeRecommendationTrackItem(_remote('d6', 'La Bachata', 'Manuel Turizo')),
            HomeRecommendationTrackItem(_remote('d7', 'Ojos Marrones', 'Lasso')),
          ],
        );

        final history = [
          _local('h0', "Gardenias '87", 'José Madero'),
          _local('h1', 'Rosas', 'La Oreja de Van Gogh'),
          _local('h2', 'Rayando el Sol', 'Maná'),
          _local('h3', 'Labios Rotos', 'Zoé'),
        ];

        final selected = selectTunedToYouCandidates(
          historyTracks: history,
          recommendations: [continueSection, discoverySection],
          currentlyPlayingKey: canonicalVisualTrackKey(
            "Gardenias '87",
            'José Madero',
          ),
          maxItems: 8,
        );

        expect(selected.length, 8);

        // Currently playing song must not dominate the shelf when other tracks exist.
        expect(
          selected.any((c) => c.title == "Gardenias '87"),
          isFalse,
        );

        // Top items of "Seguir escuchando" right underneath are avoided.
        expect(selected.any((c) => c.title == 'Aire'), isFalse);
        expect(selected.any((c) => c.title == 'Capaz'), isFalse);

        // Strict intra-shelf diversity: every primary artist appears at most once.
        final artistKeys = selected.map((c) => c.artistKey).toList();
        expect(artistKeys.toSet().length, artistKeys.length);

        // Contains both discovery tracks and familiar favorites.
        expect(selected.any((c) => c.isDiscovery), isTrue);
        expect(selected.any((c) => !c.isDiscovery), isTrue);
      },
    );
  });

  group('combineHomeRecommendationSections (Global dedup & diversity)', () {
    test(
      'deduplicates same song across sections even with different YouTube videoIds and prevents back-to-back artist clustering',
      () {
        final continueSection = HomeRecommendationSection.items(
          title: 'Seguir escuchando',
          queueSourceId: 'personalized-home:continueListening',
          personalizedKind: PersonalizedSectionKind.continueListening,
          items: [
            HomeRecommendationTrackItem(
              _remote('vid_official', 'un x100to (Video Oficial)', 'Grupo Frontera'),
            ),
          ],
        );

        final discoverySection = HomeRecommendationSection.items(
          title: 'Descubrimiento',
          queueSourceId: 'personalized-home:discovery',
          personalizedKind: PersonalizedSectionKind.discovery,
          items: [
            // Same song as Seguir escuchando, different YouTube videoId!
            HomeRecommendationTrackItem(
              _remote('vid_topic', 'un x100to', 'Grupo Frontera - Topic'),
            ),
            // 3 consecutive songs by the same artist should be diversified.
            HomeRecommendationTrackItem(_remote('b1', 'DtMF', 'Bad Bunny')),
            HomeRecommendationTrackItem(_remote('b2', 'MONACO', 'Bad Bunny')),
            HomeRecommendationTrackItem(_remote('b3', 'Tití Me Preguntó', 'Bad Bunny')),
            HomeRecommendationTrackItem(_remote('m1', 'LALA', 'Myke Towers')),
            HomeRecommendationTrackItem(_remote('f1', 'Luna', 'Feid')),
            HomeRecommendationTrackItem(_remote('k1', 'Provenza', 'Karol G')),
            HomeRecommendationTrackItem(_remote('r1', 'Todo de Ti', 'Rauw Alejandro')),
          ],
        );

        final combined = combineHomeRecommendationSectionsForTest(
          [continueSection, discoverySection],
          const [],
        );

        expect(combined.length, 2);
        final discoveryItems = combined[1].items
            .whereType<HomeRecommendationTrackItem>()
            .map((i) => i.track)
            .toList();

        // Duplicate across sections with different videoId was removed.
        expect(
          discoveryItems.any((t) => t.title.toLowerCase().contains('x100to')),
          isFalse,
        );

        // No two consecutive tracks share the same primary artist.
        for (var i = 1; i < discoveryItems.length; i++) {
          expect(
            discoveryItems[i].artist,
            isNot(discoveryItems[i - 1].artist),
          );
        }

        // Bad Bunny capped at max 2 in a diverse shelf.
        final badBunnyCount = discoveryItems
            .where((t) => t.artist == 'Bad Bunny')
            .length;
        expect(badBunnyCount, lessThanOrEqualTo(2));
      },
    );
  });

  testWidgets('HomeMiniCanvasShelf renders full multi-card shelf immediately', (
    tester,
  ) async {
    final discoverySection = HomeRecommendationSection.items(
      title: 'Descubrimiento',
      queueSourceId: 'personalized-home:discovery',
      personalizedKind: PersonalizedSectionKind.discovery,
      items: [
        HomeRecommendationTrackItem(_remote('1', 'DtMF', 'Bad Bunny')),
        HomeRecommendationTrackItem(_remote('2', 'LALA', 'Myke Towers')),
        HomeRecommendationTrackItem(_remote('3', 'Luna', 'Feid')),
        HomeRecommendationTrackItem(_remote('4', 'Provenza', 'Karol G')),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: HomeMiniCanvasShelf(
              historyTracks: const [],
              recommendations: [discoverySection],
              onOpenPlayer: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('home-mini-canvas-shelf')), findsOneWidget);
    expect(find.text('DtMF'), findsOneWidget);
    expect(find.text('LALA'), findsOneWidget);
  });

  test(
    'buildTunedToYouPlaybackQueue builds full mixed local+remote queue for En tu sintonía',
    () {
      final history = [_local('h1', 'Gardenias 87', 'José Madero')];
      final discoverySection = HomeRecommendationSection.items(
        title: 'Descubrimiento',
        queueSourceId: 'personalized-home:discovery',
        personalizedKind: PersonalizedSectionKind.discovery,
        items: [
          HomeRecommendationTrackItem(_remote('r1', 'DtMF', 'Bad Bunny')),
          HomeRecommendationTrackItem(_remote('r2', 'LALA', 'Myke Towers')),
          HomeRecommendationTrackItem(_remote('r3', 'Luna', 'Feid')),
        ],
      );
      final candidates = selectTunedToYouCandidates(
        historyTracks: history,
        recommendations: [discoverySection],
      );
      expect(candidates.length, 4);

      final built = buildTunedToYouPlaybackQueue(
        candidates: candidates,
        tapped: candidates[1],
      );
      expect(built, isNotNull);
      expect(built!.queue.length, 4);
      expect(built.selected.track.title, candidates[1].title);
      expect(built.queue.any((item) => item.localTrack != null), isTrue);
      expect(built.queue.any((item) => item.localTrack == null), isTrue);
    },
  );
}

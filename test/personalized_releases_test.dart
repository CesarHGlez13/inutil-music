import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/services/recommendations/algorithm_control_settings.dart';
import 'package:inutil_music/services/recommendations/personalized_releases_service.dart';
import 'package:inutil_music/services/recommendations/recommendation_storage_models.dart';
import 'package:inutil_music/services/youtube_music/innertube_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeReleasesCatalog implements PersonalizedReleasesCatalog {
  _FakeReleasesCatalog({
    required this.browseIdsByName,
    required this.releasesByBrowseId,
  });

  final Map<String, String> browseIdsByName;
  final Map<String, List<InnerTubeAlbum>> releasesByBrowseId;
  int resolveCalls = 0;
  int releaseCalls = 0;

  @override
  Future<String?> resolveArtistBrowseId(String artistName) async {
    resolveCalls += 1;
    return browseIdsByName[artistName.toLowerCase()];
  }

  @override
  Future<List<InnerTubeAlbum>> getArtistReleases(
    String artistBrowseId, {
    int limit = 10,
  }) async {
    releaseCalls += 1;
    return (releasesByBrowseId[artistBrowseId] ?? const <InnerTubeAlbum>[])
        .take(limit)
        .toList(growable: false);
  }
}

RecommendationSeed _seed({
  required String id,
  required String title,
  required List<String> artists,
  List<String?> artistBrowseIds = const <String?>[],
  int playCount = 5,
  int completedCount = 4,
  int totalListenedMs = 600000,
  bool isFavorite = false,
}) {
  return RecommendationSeed(
    trackKey: 'yt:$id',
    trackId: id,
    videoId: id,
    title: title,
    artists: artists,
    artistBrowseIds: artistBrowseIds,
    playCount: playCount,
    completedCount: completedCount,
    totalListenedMs: totalListenedMs,
    lastPlayedAt: DateTime.utc(2026, 11, 20),
    source: PlaybackEventSource.streaming,
    isFavorite: isFavorite,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('extractTopArtists splits collaborations and boosts favorites', () {
    final top = [
      _seed(
        id: 't1',
        title: 'En To Lao',
        artists: const ['Haze, Jhayco'],
        playCount: 12,
      ),
      _seed(
        id: 't2',
        title: 'Favorita',
        artists: const ['Bad Bunny'],
        artistBrowseIds: const ['UC_BB'],
        playCount: 6,
        isFavorite: true,
      ),
    ];

    final extracted = PersonalizedReleasesAnalyzer.extractTopArtists(
      topSeeds: top,
      recentSeeds: const [],
      prioritizeFavorites: true,
      limit: 5,
    );

    expect(extracted.map((a) => a.name).toList(), containsAll(['Haze', 'Jhayco', 'Bad Bunny']));
    final bb = extracted.firstWhere((a) => a.name == 'Bad Bunny');
    expect(bb.browseId, 'UC_BB');
    expect(bb.isFavoriteOrSubscribed, isTrue);
    final haze = extracted.firstWhere((a) => a.name == 'Haze');
    final jhayco = extracted.firstWhere((a) => a.name == 'Jhayco');
    expect(haze.affinityScore, greaterThan(jhayco.affinityScore));
  });

  test('rankReleases prioritizes 2026 drops over old albums and caps per artist', () {
    const artistA = TasteArtistCandidate(
      name: 'Artist A',
      normalizedName: 'artist a',
      browseId: 'UC_A',
      affinityScore: 20,
      isFavoriteOrSubscribed: true,
    );
    const artistB = TasteArtistCandidate(
      name: 'Artist B',
      normalizedName: 'artist b',
      browseId: 'UC_B',
      affinityScore: 10,
    );

    final ranked = PersonalizedReleasesAnalyzer.rankReleases(
      pools: [
        (
          artist: artistA,
          releases: [
            InnerTubeAlbum(
              browseId: 'ALB_OLD',
              title: 'Classic 2018',
              artists: const ['Artist A'],
              year: '2018',
              type: 'Album',
            ),
            InnerTubeAlbum(
              browseId: 'SGL_A1',
              title: 'Drop A1',
              artists: const ['Artist A'],
              year: '2026',
              type: 'Single',
            ),
            InnerTubeAlbum(
              browseId: 'SGL_A2',
              title: 'Drop A2',
              artists: const ['Artist A'],
              year: '2026',
              type: 'Single',
            ),
            InnerTubeAlbum(
              browseId: 'SGL_A3',
              title: 'Drop A3 Capped',
              artists: const ['Artist A'],
              year: '2026',
              type: 'Single',
            ),
          ],
        ),
        (
          artist: artistB,
          releases: [
            InnerTubeAlbum(
              browseId: 'SGL_B1',
              title: 'Fresh B 2026',
              artists: const ['Artist B'],
              year: '2026',
              type: 'Single',
            ),
          ],
        ),
      ],
      heardNormalizedTitles: const {'drop a2'},
      now: DateTime.utc(2026, 11, 26),
      maxPerArtist: 2,
      limit: 10,
    );

    // 2026 unheard drops from A and B must rank above 2018 album.
    expect(ranked.first.browseId, 'SGL_A1');
    expect(ranked.first.isBrandNew, isTrue);
    expect(ranked[1].browseId, 'SGL_B1');
    // Artist A is capped at 2 items total.
    final artistACount = ranked.where((r) => r.artistName == 'Artist A').length;
    expect(artistACount, 2);
  });

  test('PersonalizedReleasesService resolves missing browseIds, caches, and respects algorithmDisabled', () async {
    final catalog = _FakeReleasesCatalog(
      browseIdsByName: const {'jhayco': 'UC_JHAYCO'},
      releasesByBrowseId: {
        'UC_JHAYCO': [
          InnerTubeAlbum(
            browseId: 'REL_1',
            title: 'Nuevo Sencillo 2026',
            artists: const ['Jhayco'],
            year: '2026',
            type: 'Single',
            thumbnailUrl: 'https://img.example/1.jpg',
          ),
        ],
      },
    );

    final service = PersonalizedReleasesService(
      catalog: catalog,
      nowProvider: () => DateTime.utc(2026, 11, 26, 12),
    );
    final seeds = [
      _seed(id: 'v1', title: 'En To Lao', artists: const ['Jhayco']),
    ];

    // Disabled algorithm returns empty without hitting network.
    final disabledFeed = await service.load(
      topSeeds: seeds,
      recentSeeds: seeds,
      algorithmControl: AlgorithmControlSettings.defaults.copyWith(
        algorithmDisabled: true,
      ),
    );
    expect(disabledFeed.isEmpty, isTrue);
    expect(catalog.resolveCalls, 0);

    // First load resolves browseId + fetches releases.
    final first = await service.load(
      topSeeds: seeds,
      recentSeeds: seeds,
      algorithmControl: AlgorithmControlSettings.defaults,
    );
    expect(first.releases.length, 1);
    expect(first.releases.first.title, 'Nuevo Sencillo 2026');
    expect(catalog.resolveCalls, 1);
    expect(catalog.releaseCalls, 1);

    // Second load serves straight from 6h SharedPreferences cache (0 extra calls).
    final second = await service.load(
      topSeeds: seeds,
      recentSeeds: seeds,
      algorithmControl: AlgorithmControlSettings.defaults,
    );
    expect(second.releases.length, 1);
    expect(catalog.resolveCalls, 1);
    expect(catalog.releaseCalls, 1);
  });
}

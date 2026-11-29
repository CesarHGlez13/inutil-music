import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../storage/local_database_service.dart';
import '../youtube_music/innertube_models.dart';
import '../youtube_music/innertube_search_service.dart';
import 'algorithm_control_settings.dart';
import 'recommendation_storage_models.dart';

/// A single album, EP, or single release tailored to the user's listening taste.
class PersonalizedReleaseItem {
  const PersonalizedReleaseItem({
    required this.browseId,
    required this.title,
    required this.artistName,
    required this.artists,
    this.artistBrowseId,
    this.year,
    this.yearInt,
    this.type,
    this.thumbnailUrl,
    this.playlistId,
    required this.score,
    required this.isBrandNew,
    required this.alreadyHeard,
  });

  final String browseId;
  final String title;
  final String artistName;
  final List<String> artists;
  final String? artistBrowseId;
  final String? year;
  final int? yearInt;
  final String? type;
  final String? thumbnailUrl;
  final String? playlistId;
  final double score;
  final bool isBrandNew;
  final bool alreadyHeard;

  String localizedTypeLabel({required bool spanish}) {
    final normalized = (type ?? '').trim().toLowerCase();
    if (normalized.contains('single') || normalized.contains('sencillo')) {
      return spanish ? 'Sencillo' : 'Single';
    }
    if (normalized == 'ep') {
      return 'EP';
    }
    if (normalized.contains('album') || normalized.contains('álbum')) {
      return spanish ? 'Álbum' : 'Album';
    }
    if (type != null && type!.trim().isNotEmpty) {
      return type!.trim();
    }
    return spanish ? 'Lanzamiento' : 'Release';
  }

  String subtitleLabel({required bool spanish}) {
    final parts = <String>[
      artistName,
      localizedTypeLabel(spanish: spanish),
      if (year != null && year!.trim().isNotEmpty) year!.trim(),
    ];
    return parts.join(' · ');
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'browseId': browseId,
    'title': title,
    'artistName': artistName,
    'artists': artists,
    'artistBrowseId': artistBrowseId,
    'year': year,
    'yearInt': yearInt,
    'type': type,
    'thumbnailUrl': thumbnailUrl,
    'playlistId': playlistId,
    'score': score,
    'isBrandNew': isBrandNew,
    'alreadyHeard': alreadyHeard,
  };

  static PersonalizedReleaseItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final browseId = (raw['browseId'] as String?)?.trim() ?? '';
    final title = (raw['title'] as String?)?.trim() ?? '';
    final artistName = (raw['artistName'] as String?)?.trim() ?? '';
    if (browseId.isEmpty || title.isEmpty) return null;
    final rawArtists = raw['artists'];
    final artists = rawArtists is List
        ? rawArtists
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : <String>[if (artistName.isNotEmpty) artistName];
    return PersonalizedReleaseItem(
      browseId: browseId,
      title: title,
      artistName: artistName.isEmpty
          ? (artists.isNotEmpty ? artists.first : 'Inutix Music')
          : artistName,
      artists: artists,
      artistBrowseId: (raw['artistBrowseId'] as String?)?.trim(),
      year: (raw['year'] as String?)?.trim(),
      yearInt: raw['yearInt'] is num ? (raw['yearInt'] as num).toInt() : null,
      type: (raw['type'] as String?)?.trim(),
      thumbnailUrl: (raw['thumbnailUrl'] as String?)?.trim(),
      playlistId: (raw['playlistId'] as String?)?.trim(),
      score: raw['score'] is num ? (raw['score'] as num).toDouble() : 0.0,
      isBrandNew: raw['isBrandNew'] == true,
      alreadyHeard: raw['alreadyHeard'] == true,
    );
  }
}

class PersonalizedReleasesFeed {
  const PersonalizedReleasesFeed({
    required this.generatedAt,
    required this.tasteSignature,
    required this.seedArtists,
    required this.releases,
  });

  static final empty = PersonalizedReleasesFeed(
    generatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    tasteSignature: '',
    seedArtists: const <String>[],
    releases: const <PersonalizedReleaseItem>[],
  );

  final DateTime generatedAt;
  final String tasteSignature;
  final List<String> seedArtists;
  final List<PersonalizedReleaseItem> releases;

  bool get isEmpty => releases.isEmpty;
  bool get isNotEmpty => releases.isNotEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'generatedAtMs': generatedAt.millisecondsSinceEpoch,
    'tasteSignature': tasteSignature,
    'seedArtists': seedArtists,
    'releases': releases.map((r) => r.toJson()).toList(growable: false),
  };

  static PersonalizedReleasesFeed? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ms = raw['generatedAtMs'];
    if (ms is! num) return null;
    final rawReleases = raw['releases'];
    if (rawReleases is! List) return null;
    final releases = rawReleases
        .map(PersonalizedReleaseItem.fromJson)
        .whereType<PersonalizedReleaseItem>()
        .toList(growable: false);
    final rawSeeds = raw['seedArtists'];
    final seedArtists = rawSeeds is List
        ? rawSeeds
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    return PersonalizedReleasesFeed(
      generatedAt: DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true),
      tasteSignature: (raw['tasteSignature'] as String?) ?? '',
      seedArtists: seedArtists,
      releases: releases,
    );
  }
}

class TasteArtistCandidate {
  const TasteArtistCandidate({
    required this.name,
    required this.normalizedName,
    this.browseId,
    required this.affinityScore,
    this.isFavoriteOrSubscribed = false,
  });

  final String name;
  final String normalizedName;
  final String? browseId;
  final double affinityScore;
  final bool isFavoriteOrSubscribed;
}

/// Pure, deterministic analyzer that derives the user's top taste artists and
/// ranks real releases by recency + personal affinity + diversity.
abstract final class PersonalizedReleasesAnalyzer {
  static final RegExp _yearRegex = RegExp(r'\b(19\d{2}|20\d{2})\b');
  static final RegExp _artistSplitRegex = RegExp(
    r'\s*(?:,|&|\bx\b|\bfeat\.?\b|\bft\.?\b|\bwith\b|\bcon\b|•|·)\s*',
    caseSensitive: false,
  );

  static String normalizeKey(String? value) {
    if (value == null) return '';
    return value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static int? parseYear(String? rawYear, {String? fallbackText}) {
    final fromYear = rawYear == null ? null : _yearRegex.firstMatch(rawYear);
    if (fromYear != null) {
      return int.tryParse(fromYear.group(1)!);
    }
    final fromFallback =
        fallbackText == null ? null : _yearRegex.firstMatch(fallbackText);
    if (fromFallback != null) {
      return int.tryParse(fromFallback.group(1)!);
    }
    return null;
  }

  static List<String> splitArtistNames(List<String> rawArtists) {
    final result = <String>[];
    final seen = <String>{};
    for (final entry in rawArtists) {
      final parts = entry.split(_artistSplitRegex);
      for (final part in parts) {
        final cleaned = part.trim();
        final norm = normalizeKey(cleaned);
        if (norm.length < 2 ||
            norm == 'unknown artist' ||
            norm == 'artista desconocido' ||
            norm == 'various artists' ||
            norm == 'inutix music') {
          continue;
        }
        if (seen.add(norm)) {
          result.add(cleaned);
        }
      }
    }
    return result;
  }

  /// Extracts ranked taste artists from recent plays, top all-time plays,
  /// favorites, and followed artists.
  static List<TasteArtistCandidate> extractTopArtists({
    required List<RecommendationSeed> topSeeds,
    required List<RecommendationSeed> recentSeeds,
    List<({String name, String? browseId})> subscribedArtists = const [],
    required bool prioritizeFavorites,
    int limit = 8,
  }) {
    final scores = <String, double>{};
    final displayNames = <String, String>{};
    final browseIds = <String, String>{};
    final favFlags = <String, bool>{};

    void accumulateSeed(RecommendationSeed seed, {required double weight}) {
      final isFav = seed.isFavorite == true || seed.isLiked == true;
      final favMultiplier = isFav ? (prioritizeFavorites ? 1.85 : 1.25) : 1.0;
      final playSignal = math.log(1 + math.max(1, seed.playCount)) * 2.2 +
          math.min(seed.completedCount, 12) * 0.45 +
          math.min(seed.totalListenedMs / 180000.0, 10.0) * 0.35;

      // Preserve browseIds when aligned with raw seed.artists.
      for (var i = 0; i < seed.artists.length; i++) {
        final rawName = seed.artists[i].trim();
        final rawBrowse =
            i < seed.artistBrowseIds.length ? seed.artistBrowseIds[i]?.trim() : null;
        if (rawBrowse != null && rawBrowse.isNotEmpty) {
          final norm = normalizeKey(rawName);
          if (norm.isNotEmpty) {
            browseIds.putIfAbsent(norm, () => rawBrowse);
          }
        }
      }

      final names = splitArtistNames(seed.artists);
      for (var i = 0; i < names.length; i++) {
        final name = names[i];
        final norm = normalizeKey(name);
        // Primary artist receives full weight; featured collaborators receive 55%.
        final roleFactor = i == 0 ? 1.0 : 0.55;
        final delta = playSignal * weight * favMultiplier * roleFactor;
        scores[norm] = (scores[norm] ?? 0.0) + delta;
        displayNames.putIfAbsent(norm, () => name);
        if (isFav) favFlags[norm] = true;
      }
    }

    for (var i = 0; i < recentSeeds.length; i++) {
      // Most recent listens carry strong freshness weight.
      final recencyWeight = 1.45 - (i / math.max(1, recentSeeds.length)) * 0.55;
      accumulateSeed(recentSeeds[i], weight: recencyWeight);
    }

    for (var i = 0; i < topSeeds.length; i++) {
      final topWeight = 1.25 - (i / math.max(1, topSeeds.length)) * 0.40;
      accumulateSeed(topSeeds[i], weight: topWeight);
    }

    for (final sub in subscribedArtists) {
      final cleaned = sub.name.trim();
      final norm = normalizeKey(cleaned);
      if (norm.length < 2) continue;
      displayNames.putIfAbsent(norm, () => cleaned);
      final bid = sub.browseId?.trim();
      if (bid != null && bid.isNotEmpty) {
        browseIds[norm] = bid;
      }
      favFlags[norm] = true;
      scores[norm] = (scores[norm] ?? 0.0) + (prioritizeFavorites ? 5.5 : 3.0);
    }

    final ranked = scores.entries
        .map(
          (entry) => TasteArtistCandidate(
            name: displayNames[entry.key] ?? entry.key,
            normalizedName: entry.key,
            browseId: browseIds[entry.key],
            affinityScore: entry.value,
            isFavoriteOrSubscribed: favFlags[entry.key] == true,
          ),
        )
        .toList(growable: false)
      ..sort((a, b) {
        final cmp = b.affinityScore.compareTo(a.affinityScore);
        if (cmp != 0) return cmp;
        return a.normalizedName.compareTo(b.normalizedName);
      });

    return ranked.take(limit).toList(growable: false);
  }

  /// Ranks artist releases with strong recency priority + personal artist
  /// affinity + artist diversity cap.
  static List<PersonalizedReleaseItem> rankReleases({
    required List<({TasteArtistCandidate artist, List<InnerTubeAlbum> releases})>
    pools,
    required Set<String> heardNormalizedTitles,
    required DateTime now,
    int maxPerArtist = 2,
    int limit = 16,
  }) {
    if (pools.isEmpty) return const <PersonalizedReleaseItem>[];

    final maxAffinity = pools.fold<double>(
      1.0,
      (best, p) => math.max(best, p.artist.affinityScore),
    );
    final currentYear = now.year;
    final candidates = <PersonalizedReleaseItem>[];

    for (final pool in pools) {
      final normalizedAffinity =
          (pool.artist.affinityScore / maxAffinity).clamp(0.0, 1.0);
      for (var idx = 0; idx < pool.releases.length; idx++) {
        final album = pool.releases[idx];
        final browseId = album.browseId.trim();
        final title = album.title.trim();
        if (browseId.isEmpty || title.isEmpty) continue;

        final yearInt = parseYear(album.year, fallbackText: album.type);
        final alreadyHeard = heardNormalizedTitles.contains(normalizeKey(title));

        // 1. Recency score (dominant factor so fresh drops always lead).
        double recencyScore;
        if (yearInt == null) {
          // Unknown year: trust YouTube Music's top-of-shelf ordering mildly.
          recencyScore = math.max(120.0, 260.0 - idx * 25.0);
        } else {
          final age = currentYear - yearInt;
          if (age <= 0) {
            recencyScore = 1000.0;
          } else if (age == 1) {
            recencyScore = 720.0;
          } else if (age == 2) {
            recencyScore = 440.0;
          } else {
            recencyScore = math.max(40.0, 260.0 - age * 28.0);
          }
        }

        // 2. Format & shelf order tie-breaker (recent singles/EPs pop first).
        final typeLower = (album.type ?? '').toLowerCase();
        final isFreshWindow = yearInt != null && yearInt >= currentYear - 1;
        final typeBonus = isFreshWindow
            ? ((typeLower.contains('single') || typeLower == 'ep') ? 45.0 : 32.0)
            : 0.0;
        final shelfPositionBonus = math.max(0.0, 24.0 - idx * 3.0);

        // 3. Personal artist affinity (0..180 points).
        final affinityPoints =
            normalizedAffinity * 165.0 +
            (pool.artist.isFavoriteOrSubscribed ? 22.0 : 0.0);

        // 4. Demote releases whose title is already heavily played, without
        // hiding them completely if the user has few artists.
        final heardPenalty = alreadyHeard ? -190.0 : 0.0;

        final score =
            recencyScore + typeBonus + shelfPositionBonus + affinityPoints + heardPenalty;

        final resolvedArtists = album.artists.isNotEmpty
            ? album.artists
            : <String>[pool.artist.name];
        final artistName = resolvedArtists.join(', ');
        final resolvedBrowseId = album.artistBrowseIds
                .whereType<String>()
                .map((id) => id.trim())
                .firstWhere((id) => id.isNotEmpty, orElse: () => '')
                .isNotEmpty
            ? album.artistBrowseIds
                .whereType<String>()
                .firstWhere((id) => id.trim().isNotEmpty)
            : pool.artist.browseId;

        candidates.add(
          PersonalizedReleaseItem(
            browseId: browseId,
            title: title,
            artistName: artistName,
            artists: resolvedArtists,
            artistBrowseId: resolvedBrowseId,
            year: album.year?.trim().isNotEmpty == true
                ? album.year!.trim()
                : yearInt?.toString(),
            yearInt: yearInt,
            type: album.type?.trim(),
            thumbnailUrl: album.thumbnailUrl,
            playlistId: album.playlistId,
            score: score,
            isBrandNew: yearInt != null && yearInt >= currentYear,
            alreadyHeard: alreadyHeard,
          ),
        );
      }
    }

    candidates.sort((a, b) {
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      return a.browseId.compareTo(b.browseId);
    });

    final seenBrowseIds = <String>{};
    final seenTitleArtist = <String>{};
    final artistCounts = <String, int>{};
    final firstPass = <PersonalizedReleaseItem>[];
    final overflowPass = <PersonalizedReleaseItem>[];

    for (final item in candidates) {
      if (!seenBrowseIds.add(item.browseId)) continue;
      final primaryArtist = normalizeKey(
        item.artists.isNotEmpty ? item.artists.first : item.artistName,
      );
      final titleArtistKey = '${normalizeKey(item.title)}|$primaryArtist';
      if (!seenTitleArtist.add(titleArtistKey)) continue;
      final count = artistCounts[primaryArtist] ?? 0;
      if (count >= maxPerArtist) continue;

      artistCounts[primaryArtist] = count + 1;
      if (count == 0) {
        firstPass.add(item);
      } else {
        overflowPass.add(item);
      }
    }

    // Surface each artist's top release first before showing second releases
    // from the same artist, keeping the shelf varied and scannable.
    final selected = <PersonalizedReleaseItem>[
      ...firstPass,
      ...overflowPass,
    ].take(limit).toList(growable: false);

    return List<PersonalizedReleaseItem>.unmodifiable(selected);
  }
}

/// Abstract network gateway for fetching artist browseIds and releases so
/// [PersonalizedReleasesService] is cleanly unit-testable.
abstract interface class PersonalizedReleasesCatalog {
  Future<String?> resolveArtistBrowseId(String artistName);
  Future<List<InnerTubeAlbum>> getArtistReleases(
    String artistBrowseId, {
    int limit = 10,
  });
}

class InnerTubePersonalizedReleasesCatalog
    implements PersonalizedReleasesCatalog {
  const InnerTubePersonalizedReleasesCatalog({
    required this.search,
    this.artistSearch,
    this.artists,
  });

  final YouTubeMusicSearch search;
  final YouTubeMusicArtistSearch? artistSearch;
  final YouTubeMusicArtistLookup? artists;

  @override
  Future<String?> resolveArtistBrowseId(String artistName) async {
    final trimmed = artistName.trim();
    if (trimmed.isEmpty) return null;
    final finder =
        artistSearch ??
        (search is YouTubeMusicArtistSearch
            ? search as YouTubeMusicArtistSearch
            : null);
    if (finder == null) return null;
    final results = await finder.searchArtists(trimmed, limit: 3);
    if (results.isEmpty) return null;
    final target = PersonalizedReleasesAnalyzer.normalizeKey(trimmed);
    for (final artist in results) {
      if (PersonalizedReleasesAnalyzer.normalizeKey(artist.name) == target &&
          artist.browseId.trim().isNotEmpty) {
        return artist.browseId.trim();
      }
    }
    final firstId = results.first.browseId.trim();
    return firstId.isEmpty ? null : firstId;
  }

  @override
  Future<List<InnerTubeAlbum>> getArtistReleases(
    String artistBrowseId, {
    int limit = 10,
  }) {
    final lookup =
        artists ??
        (search is YouTubeMusicArtistLookup
            ? search as YouTubeMusicArtistLookup
            : null);
    if (lookup == null) {
      return Future<List<InnerTubeAlbum>>.value(const <InnerTubeAlbum>[]);
    }
    return lookup.getArtistReleases(artistBrowseId, limit: limit);
  }
}

/// Coordinates local taste profiling, 6-hour cached feed persistence, and
/// concurrent YouTube Music release lookups.
class PersonalizedReleasesService {
  PersonalizedReleasesService({
    required this.catalog,
    Future<SharedPreferences> Function()? prefsLoader,
    DateTime Function()? nowProvider,
    this.cacheTtl = const Duration(hours: 6),
    this.artistBrowseCacheTtl = const Duration(days: 7),
  }) : _prefsLoader = prefsLoader ?? SharedPreferences.getInstance,
       _now = nowProvider ?? DateTime.now;

  static const String feedCachePrefsKey = 'inutix_personalized_releases_v1';
  static const String artistBrowseCachePrefsKey =
      'inutix_artist_browse_cache_v1';

  final PersonalizedReleasesCatalog catalog;
  final Future<SharedPreferences> Function() _prefsLoader;
  final DateTime Function() _now;
  final Duration cacheTtl;
  final Duration artistBrowseCacheTtl;

  Future<PersonalizedReleasesFeed> load({
    required List<RecommendationSeed> topSeeds,
    required List<RecommendationSeed> recentSeeds,
    List<({String name, String? browseId})> subscribedArtists = const [],
    required AlgorithmControlSettings algorithmControl,
    bool forceNetwork = false,
  }) async {
    if (algorithmControl.algorithmDisabled) {
      return PersonalizedReleasesFeed.empty;
    }

    final now = _now().toUtc();
    final tasteArtists = PersonalizedReleasesAnalyzer.extractTopArtists(
      topSeeds: topSeeds,
      recentSeeds: recentSeeds,
      subscribedArtists: subscribedArtists,
      prioritizeFavorites: algorithmControl.prioritizeFavorites,
      limit: 8,
    );
    if (tasteArtists.isEmpty) {
      return PersonalizedReleasesFeed.empty;
    }

    final signature = tasteArtists
        .take(5)
        .map((a) => a.normalizedName)
        .join('|');

    final cached = await _readCachedFeed();
    if (!forceNetwork &&
        cached != null &&
        cached.isNotEmpty &&
        cached.tasteSignature == signature &&
        now.difference(cached.generatedAt) < cacheTtl) {
      return cached;
    }

    final browseCache = await _readArtistBrowseCache(now);
    var browseCacheDirty = false;

    final resolvedArtists = <TasteArtistCandidate>[];
    for (final artist in tasteArtists) {
      var browseId = artist.browseId?.trim();
      if (browseId == null || browseId.isEmpty) {
        browseId = browseCache[artist.normalizedName];
      }
      if (browseId == null || browseId.isEmpty) {
        try {
          final lookedUp = await catalog.resolveArtistBrowseId(artist.name);
          if (lookedUp != null && lookedUp.isNotEmpty) {
            browseId = lookedUp;
            browseCache[artist.normalizedName] = lookedUp;
            browseCacheDirty = true;
          }
        } catch (_) {
          // Best-effort lookup; skip unreachable artist cleanly.
        }
      }
      if (browseId != null && browseId.isNotEmpty) {
        resolvedArtists.add(
          TasteArtistCandidate(
            name: artist.name,
            normalizedName: artist.normalizedName,
            browseId: browseId,
            affinityScore: artist.affinityScore,
            isFavoriteOrSubscribed: artist.isFavoriteOrSubscribed,
          ),
        );
      }
    }

    if (browseCacheDirty) {
      unawaited(_writeArtistBrowseCache(browseCache, now));
    }

    if (resolvedArtists.isEmpty) {
      return cached ?? PersonalizedReleasesFeed.empty;
    }

    // Fetch releases in bounded batches of 4 to keep startup lightweight.
    final pools =
        <({TasteArtistCandidate artist, List<InnerTubeAlbum> releases})>[];
    const batchSize = 4;
    for (var start = 0; start < resolvedArtists.length; start += batchSize) {
      final end = math.min(start + batchSize, resolvedArtists.length);
      final chunk = resolvedArtists.sublist(start, end);
      final batchResults = await Future.wait(
        chunk.map((artist) async {
          try {
            final releases = await catalog.getArtistReleases(
              artist.browseId!,
              limit: 10,
            );
            return (artist: artist, releases: releases);
          } catch (_) {
            return (artist: artist, releases: const <InnerTubeAlbum>[]);
          }
        }),
      );
      pools.addAll(batchResults.where((r) => r.releases.isNotEmpty));
    }

    if (pools.isEmpty) {
      return cached ?? PersonalizedReleasesFeed.empty;
    }

    final heardTitles = <String>{
      for (final s in [...recentSeeds, ...topSeeds]) ...[
        if (PersonalizedReleasesAnalyzer.normalizeKey(s.title).isNotEmpty)
          PersonalizedReleasesAnalyzer.normalizeKey(s.title),
        if (PersonalizedReleasesAnalyzer.normalizeKey(s.album).isNotEmpty)
          PersonalizedReleasesAnalyzer.normalizeKey(s.album),
      ],
    };

    final ranked = PersonalizedReleasesAnalyzer.rankReleases(
      pools: pools,
      heardNormalizedTitles: heardTitles,
      now: now,
      maxPerArtist: 2,
      limit: 16,
    );

    final feed = PersonalizedReleasesFeed(
      generatedAt: now,
      tasteSignature: signature,
      seedArtists: resolvedArtists.map((a) => a.name).toList(growable: false),
      releases: ranked,
    );
    if (feed.isNotEmpty) {
      unawaited(_writeCachedFeed(feed));
    }
    return feed;
  }

  /// Convenience helper for loading directly from [LocalDatabaseService].
  Future<PersonalizedReleasesFeed> loadFromDatabase({
    required LocalDatabaseService database,
    List<({String name, String? browseId})> subscribedArtists = const [],
    required AlgorithmControlSettings algorithmControl,
    bool forceNetwork = false,
  }) async {
    if (algorithmControl.algorithmDisabled) {
      return PersonalizedReleasesFeed.empty;
    }
    final results = await Future.wait<List<RecommendationSeed>>([
      database.getTopRecommendationSeeds(limit: 40, minListenedMs: 15000),
      database.getRecentRecommendationSeeds(limit: 30, minListenedMs: 15000),
    ]);
    return load(
      topSeeds: results[0],
      recentSeeds: results[1],
      subscribedArtists: subscribedArtists,
      algorithmControl: algorithmControl,
      forceNetwork: forceNetwork,
    );
  }

  Future<PersonalizedReleasesFeed?> _readCachedFeed() async {
    try {
      final prefs = await _prefsLoader();
      final raw = prefs.getString(feedCachePrefsKey);
      if (raw == null || raw.isEmpty) return null;
      return PersonalizedReleasesFeed.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCachedFeed(PersonalizedReleasesFeed feed) async {
    try {
      final prefs = await _prefsLoader();
      await prefs.setString(feedCachePrefsKey, jsonEncode(feed.toJson()));
    } catch (_) {}
  }

  Future<Map<String, String>> _readArtistBrowseCache(DateTime now) async {
    try {
      final prefs = await _prefsLoader();
      final raw = prefs.getString(artistBrowseCachePrefsKey);
      if (raw == null || raw.isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final savedAtMs = decoded['savedAtMs'];
      if (savedAtMs is num) {
        final savedAt = DateTime.fromMillisecondsSinceEpoch(
          savedAtMs.toInt(),
          isUtc: true,
        );
        if (now.difference(savedAt) > artistBrowseCacheTtl) {
          return <String, String>{};
        }
      }
      final entries = decoded['entries'];
      if (entries is! Map) return <String, String>{};
      return entries.map<String, String>(
        (k, v) => MapEntry(k.toString(), v.toString()),
      );
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> _writeArtistBrowseCache(
    Map<String, String> entries,
    DateTime now,
  ) async {
    try {
      final prefs = await _prefsLoader();
      // Keep bounded to 60 artists so SharedPreferences stays tiny.
      final bounded = Map<String, String>.fromEntries(entries.entries.take(60));
      await prefs.setString(
        artistBrowseCachePrefsKey,
        jsonEncode(<String, Object?>{
          'savedAtMs': now.millisecondsSinceEpoch,
          'entries': bounded,
        }),
      );
    } catch (_) {}
  }
}

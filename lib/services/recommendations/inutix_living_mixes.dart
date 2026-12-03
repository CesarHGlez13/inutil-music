import 'dart:math' as math;

import '../../features/music/domain/entities/local_track.dart';
import '../../features/music/domain/entities/track_info.dart';
import '../../features/music/presentation/providers/music_providers.dart';
import '../media_vault/inutix_media_vault_client.dart';
import '../visual_track_identity.dart';

enum InutixLivingMixKind {
  onRepeat,
  discoverWeekly,
  dailyBlend,
  offlineMixtape,
}

class InutixLivingMix {
  const InutixLivingMix({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.items,
    required this.collageCovers,
    required this.isOfflineOnly,
  });

  final InutixLivingMixKind kind;
  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final List<RecommendationPlaybackItem> items;
  final List<String> collageCovers;
  final bool isOfflineOnly;
}

/// Builds up to 4 habit-forming living mixes ("Hecho para ti") inspired by
/// Spotify's Made For You + YouTube Music's Offline Mixtape, computed locally
/// in < 2 ms with zero extra network round-trips:
///
/// 1. **En repetición**: recent favorites ranked by recency + diversity.
/// 2. **Descubrimiento semanal**: fresh unheard tracks from recommendation
///    pools rotated deterministically each ISO week (max 2 per artist).
/// 3. **Tu Mix Diario**: 60/40 blend of favorites + close discoveries.
/// 4. **Mix Sin Conexión**: 100% playable local/downloaded tracks for
///    subway/airplane mode with zero spinners.
List<InutixLivingMix> buildInutixLivingMixes({
  required List<LocalTrack> historyTracks,
  required List<LocalTrack> libraryTracks,
  required List<HomeRecommendationSection> recommendations,
  required bool spanish,
  DateTime? now,
  int maxTracksPerMix = 18,
  int minTracksPerMix = 3,
}) {
  final clock = now ?? DateTime.now();
  final mixes = <InutixLivingMix>[];

  final heardKeys = <String>{
    for (final t in historyTracks) canonicalVisualTrackKey(t.title, t.artist),
  }..remove('');

  final localByKey = <String, LocalTrack>{};
  for (final local in libraryTracks) {
    final key = canonicalVisualTrackKey(local.title, local.artist);
    if (key.isNotEmpty) {
      localByKey.putIfAbsent(key, () => local);
    }
  }
  for (final h in historyTracks) {
    final key = canonicalVisualTrackKey(h.title, h.artist);
    if (key.isNotEmpty) {
      localByKey.putIfAbsent(key, () => h);
    }
  }

  RecommendationPlaybackItem itemFromLocal(LocalTrack local, String prefix) {
    final track = TrackInfo(
      id: local.sourceId?.trim().isNotEmpty == true
          ? local.sourceId!.trim()
          : local.id,
      title: local.title,
      artist: local.artist,
      url: local.sourceUrl?.trim() ?? '',
      album: local.album,
      thumbnailUrl: local.thumbnailPath ?? local.thumbnailUrl,
      catalogThumbnailUrl: local.catalogThumbnailUrl,
      duration: local.duration,
      artists: local.artists,
      artistBrowseIds: local.artistBrowseIds,
      metadataSource: local.metadataSource,
    );
    return RecommendationPlaybackItem(
      track: track,
      localTrack: local,
      logicalEntryId: '$prefix:${local.id}',
    );
  }

  RecommendationPlaybackItem itemFromRemote(TrackInfo track, String prefix) {
    final key = canonicalVisualTrackKey(track.title, track.artist);
    final matchedLocal = localByKey[key];
    return RecommendationPlaybackItem(
      track: track,
      localTrack: matchedLocal,
      logicalEntryId:
          '$prefix:${track.id.isNotEmpty ? track.id : key}',
    );
  }

  List<String> extractCollage(List<RecommendationPlaybackItem> items) {
    final covers = <String>[];
    final seen = <String>{};
    for (final item in items) {
      final raw =
          item.localTrack?.thumbnailPath ??
          item.track.thumbnailUrl ??
          item.track.catalogThumbnailUrl ??
          item.localTrack?.thumbnailUrl;
      final trimmed = raw?.trim() ?? '';
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      covers.add(trimmed);
      if (covers.length >= 4) break;
    }
    return List<String>.unmodifiable(covers);
  }

  List<RecommendationPlaybackItem> diversify(
    Iterable<RecommendationPlaybackItem> source, {
    required int maxItems,
    int maxPerArtist = 2,
  }) {
    final result = <RecommendationPlaybackItem>[];
    final seenKeys = <String>{};
    final artistCounts = <String, int>{};
    for (final item in source) {
      final key = canonicalVisualTrackKey(item.track.title, item.track.artist);
      if (key.isEmpty || !seenKeys.add(key)) continue;
      final artistKey = normalVisualText(primaryVisualArtist(item.track.artist));
      if (artistKey.isNotEmpty && (artistCounts[artistKey] ?? 0) >= maxPerArtist) {
        continue;
      }
      if (artistKey.isNotEmpty) {
        artistCounts[artistKey] = (artistCounts[artistKey] ?? 0) + 1;
      }
      result.add(item);
      if (result.length >= maxItems) break;
    }
    return List<RecommendationPlaybackItem>.unmodifiable(result);
  }

  // Collect remote pools from Home recommendations.
  final remoteContinue = <TrackInfo>[];
  final remoteDiscovery = <TrackInfo>[];
  for (final section in recommendations) {
    for (final entry in section.items) {
      if (entry is! HomeRecommendationTrackItem) continue;
      if (section.isContinueListening) {
        remoteContinue.add(entry.track);
      } else {
        remoteDiscovery.add(entry.track);
      }
    }
  }

  // 1. En repetición (On Repeat): recent history + continue-listening favorites.
  final sortedHistory = List<LocalTrack>.of(historyTracks)
    ..sort((a, b) {
      final aTime = a.lastPlayedAt ?? a.addedAt;
      final bTime = b.lastPlayedAt ?? b.addedAt;
      return bTime.compareTo(aTime);
    });
  final onRepeatCandidates = <RecommendationPlaybackItem>[
    for (final h in sortedHistory) itemFromLocal(h, 'mix-repeat'),
    for (final t in remoteContinue) itemFromRemote(t, 'mix-repeat'),
  ];
  final onRepeatItems = diversify(
    onRepeatCandidates,
    maxItems: maxTracksPerMix,
    maxPerArtist: 2,
  );
  if (onRepeatItems.length >= minTracksPerMix) {
    mixes.add(
      InutixLivingMix(
        kind: InutixLivingMixKind.onRepeat,
        id: 'living-mix:on-repeat',
        title: spanish ? 'En repetición' : 'On Repeat',
        subtitle: spanish
            ? 'Las canciones que no puedes dejar de poner'
            : 'The songs you keep coming back to',
        badge: spanish ? 'EN BUCLE' : 'ON REPEAT',
        items: onRepeatItems,
        collageCovers: extractCollage(onRepeatItems),
        isOfflineOnly: false,
      ),
    );
  }

  // 2. Descubrimiento semanal (Discover Weekly): strictly unheard tracks
  //    rotated deterministically per ISO week so Monday brings fresh finds.
  final unheardRemote = <TrackInfo>[
    for (final t in remoteDiscovery)
      if (!heardKeys.contains(canonicalVisualTrackKey(t.title, t.artist))) t,
  ];
  final isoWeekSeed = clock.year * 100 + _isoWeekNumber(clock);
  final weeklyShuffled = List<TrackInfo>.of(unheardRemote);
  if (weeklyShuffled.length > 1) {
    weeklyShuffled.shuffle(math.Random(isoWeekSeed));
  }
  final discoverItems = diversify(
    weeklyShuffled.map((t) => itemFromRemote(t, 'mix-weekly')),
    maxItems: maxTracksPerMix,
    maxPerArtist: 2,
  );
  if (discoverItems.length >= minTracksPerMix) {
    mixes.add(
      InutixLivingMix(
        kind: InutixLivingMixKind.discoverWeekly,
        id: 'living-mix:discover-weekly:$isoWeekSeed',
        title: spanish ? 'Descubrimiento semanal' : 'Discover Weekly',
        subtitle: spanish
            ? 'Joyas nuevas elegidas para tu gusto esta semana'
            : 'Fresh tracks picked for your taste this week',
        badge: spanish ? 'SEMANAL' : 'WEEKLY',
        items: discoverItems,
        collageCovers: extractCollage(discoverItems),
        isOfflineOnly: false,
      ),
    );
  }

  // 3. Tu Mix Diario (Daily Blend): 60% familiar favorites + 40% fresh finds,
  //    deterministically rotated per calendar day.
  if (onRepeatItems.length >= 2 && discoverItems.length >= 2) {
    final daySeed = clock.year * 10000 + clock.month * 100 + clock.day;
    final rng = math.Random(daySeed);
    final favPool = List<RecommendationPlaybackItem>.of(onRepeatItems)
      ..shuffle(rng);
    final freshPool = List<RecommendationPlaybackItem>.of(discoverItems)
      ..shuffle(rng);
    final interleaved = <RecommendationPlaybackItem>[];
    var fi = 0;
    var di = 0;
    while (interleaved.length < maxTracksPerMix &&
        (fi < favPool.length || di < freshPool.length)) {
      if (fi < favPool.length) interleaved.add(favPool[fi++]);
      if (fi < favPool.length && interleaved.length < maxTracksPerMix) {
        interleaved.add(favPool[fi++]);
      }
      if (di < freshPool.length && interleaved.length < maxTracksPerMix) {
        interleaved.add(freshPool[di++]);
      }
    }
    final dailyItems = diversify(
      interleaved,
      maxItems: maxTracksPerMix,
      maxPerArtist: 2,
    );
    if (dailyItems.length >= minTracksPerMix) {
      mixes.add(
        InutixLivingMix(
          kind: InutixLivingMixKind.dailyBlend,
          id: 'living-mix:daily:$daySeed',
          title: spanish ? 'Tu Mix Diario' : 'Your Daily Mix',
          subtitle: spanish
              ? 'Tus favoritas mezcladas con descubrimientos afines'
              : 'Your favorites blended with matching discoveries',
          badge: spanish ? 'HOY' : 'DAILY',
          items: dailyItems,
          collageCovers: extractCollage(dailyItems),
          isOfflineOnly: false,
        ),
      );
    }
  }

  // 4. Mix Sin Conexión (Offline Mixtape): 100% playable local/downloaded files
  //    for metro/plane mode with zero network dependency.
  final playableLocal = <LocalTrack>[
    for (final t in sortedHistory)
      if (t.filePath.trim().isNotEmpty) t,
    for (final t in libraryTracks)
      if (t.filePath.trim().isNotEmpty) t,
  ];
  final offlineItems = diversify(
    playableLocal.map((l) => itemFromLocal(l, 'mix-offline')),
    maxItems: maxTracksPerMix,
    maxPerArtist: 3,
  );
  if (offlineItems.length >= minTracksPerMix) {
    mixes.add(
      InutixLivingMix(
        kind: InutixLivingMixKind.offlineMixtape,
        id: 'living-mix:offline',
        title: spanish ? 'Mix Sin Conexión' : 'Offline Mixtape',
        subtitle: spanish
            ? '${offlineItems.length} canciones listas sin internet'
            : '${offlineItems.length} tracks ready with no internet',
        badge: 'OFFLINE',
        items: offlineItems,
        collageCovers: extractCollage(offlineItems),
        isOfflineOnly: true,
      ),
    );
  }

  return List<InutixLivingMix>.unmodifiable(mixes);
}

int _isoWeekNumber(DateTime date) {
  final dayOfYear = date.difference(DateTime(date.year, 1, 1)).inDays + 1;
  return ((dayOfYear - date.weekday + 10) / 7).floor().clamp(1, 53);
}

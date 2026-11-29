import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../storage/local_database_service.dart';
import '../visual_track_identity.dart';
import 'smart_cache_models.dart';

/// 100% local, offline-capable predictive habit engine for Inutix Smart Cache.
///
/// Analyses local playback events, repeat counts, recency, favorites, and top
/// artists directly from [LocalDatabaseService] (no Firebase connection needed)
/// to rank the most likely next-played tracks and bound prefetching to real
/// listening habits.
class InutixPredictiveEngine {
  InutixPredictiveEngine({
    required this.databaseService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LocalDatabaseService databaseService;
  final DateTime Function() _clock;

  /// Scores local musical habits and returns up to [maxCandidates] ranked
  /// prefetch candidates, prioritizing recent & repeated tracks and favorite artists.
  Future<List<PredictivePrefetchCandidate>> predictCandidates({
    int maxCandidates = 40,
  }) async {
    try {
      final db = await databaseService.database;
      return await predictFromDatabase(
        db,
        now: _clock(),
        maxCandidates: maxCandidates,
      );
    } catch (_) {
      return const <PredictivePrefetchCandidate>[];
    }
  }

  /// Pure SQLite implementation testable directly against any database instance.
  static Future<List<PredictivePrefetchCandidate>> predictFromDatabase(
    Database db, {
    required DateTime now,
    int maxCandidates = 40,
  }) async {
    // Aggregate playback_events for the last 60 days
    final cutoffIso = now
        .subtract(const Duration(days: 60))
        .toUtc()
        .toIso8601String();
    final rows = await db.rawQuery(
      '''
      SELECT
        track_key,
        MAX(video_id) AS video_id,
        MAX(title) AS title,
        MAX(artists_json) AS artists_json,
        MAX(album) AS album,
        MAX(thumbnail_url) AS thumbnail_url,
        MAX(duration_ms) AS duration_ms,
        COUNT(*) AS play_count,
        SUM(completed) AS completed_count,
        MAX(COALESCE(is_favorite, 0)) AS is_favorite,
        MAX(COALESCE(is_liked, 0)) AS is_liked,
        MAX(played_at) AS last_played_at
      FROM playback_events
      WHERE played_at >= ?
      GROUP BY track_key
      ORDER BY last_played_at DESC
      LIMIT 250
      ''',
      <Object?>[cutoffIso],
    );

    if (rows.isEmpty) {
      return const <PredictivePrefetchCandidate>[];
    }

    // First pass: compute favorite-artist affinity map from play counts
    final artistPlays = <String, int>{};
    final parsedRows = <_HabitRow>[];
    for (final row in rows) {
      final title = (row['title'] as String? ?? '').trim();
      if (title.isEmpty) continue;
      final artist = _extractPrimaryArtist(row['artists_json'] as String?);
      final playCount = (row['play_count'] as num?)?.toInt() ?? 1;
      final artistKey = normalVisualText(primaryVisualArtist(artist));
      if (artistKey.isNotEmpty) {
        artistPlays[artistKey] = (artistPlays[artistKey] ?? 0) + playCount;
      }
      parsedRows.add(
        _HabitRow(
          trackKey: (row['track_key'] as String? ?? '').trim(),
          videoId: (row['video_id'] as String?)?.trim(),
          title: title,
          artist: artist,
          artistKey: artistKey,
          album: (row['album'] as String? ?? '').trim(),
          thumbnailUrl: (row['thumbnail_url'] as String?)?.trim(),
          durationMs: (row['duration_ms'] as num?)?.toInt() ?? 0,
          playCount: playCount,
          completedCount: (row['completed_count'] as num?)?.toInt() ?? 0,
          isFavorite:
              ((row['is_favorite'] as num?)?.toInt() ?? 0) == 1 ||
              ((row['is_liked'] as num?)?.toInt() ?? 0) == 1,
          lastPlayedAt:
              DateTime.tryParse(row['last_played_at'] as String? ?? '') ?? now,
        ),
      );
    }

    final maxArtistPlays = artistPlays.values.fold<int>(
      1,
      (prev, v) => v > prev ? v : prev,
    );

    final scored = <(double, PredictivePrefetchCandidate)>[];
    for (final item in parsedRows) {
      if (item.trackKey.isEmpty) continue;
      final ageHours =
          now.difference(item.lastPlayedAt).inMinutes.clamp(0, 60 * 24 * 60) /
          60.0;
      // Recency (0..1): decays smoothly across 7 days
      final recency = 1.0 / (1.0 + (ageHours / 48.0));
      // Frequency (0..1): saturates around 8 plays
      final frequency = (item.playCount / 8.0).clamp(0.0, 1.0);
      // Completion reliability (0..1)
      final completion =
          item.playCount > 0
              ? (item.completedCount / item.playCount).clamp(0.0, 1.0)
              : 0.5;
      // Artist affinity (0..1)
      final artistAffinity = item.artistKey.isEmpty
          ? 0.0
          : ((artistPlays[item.artistKey] ?? 0) / maxArtistPlays).clamp(
              0.0,
              1.0,
            );
      final favoriteBonus = item.isFavorite ? 0.20 : 0.0;

      final affinity = (recency * 0.36 +
              frequency * 0.28 +
              artistAffinity * 0.16 +
              completion * 0.10 +
              favoriteBonus)
          .clamp(0.0, 1.0);

      final isRecent = ageHours <= 72.0;
      final isRepeat = item.playCount >= 3 || item.isFavorite;
      final coverPriority = isRecent || isRepeat
          ? SmartCachePriority.veryHigh
          : SmartCachePriority.medium;
      final canvasPriority = isRecent && isRepeat
          ? SmartCachePriority.high
          : (isRecent || item.isFavorite
              ? SmartCachePriority.medium
              : SmartCachePriority.low);

      final reason = item.isFavorite
          ? 'Favorita habitual'
          : (item.playCount >= 3
              ? 'Reproducida ${item.playCount} veces'
              : (isRecent ? 'Escuchada recientemente' : 'Artista frecuente'));

      scored.add((
        affinity,
        PredictivePrefetchCandidate(
          trackKey: item.trackKey,
          title: item.title,
          artist: item.artist,
          album: item.album,
          thumbnailUrl: item.thumbnailUrl,
          videoId: item.videoId,
          durationMs: item.durationMs,
          affinityScore: affinity,
          coverPriority: coverPriority,
          canvasPriority: canvasPriority,
          reason: reason,
        ),
      ));
    }

    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return scored
        .take(maxCandidates)
        .map((pair) => pair.$2)
        .toList(growable: false);
  }

  static String _extractPrimaryArtist(String? artistsJson) {
    if (artistsJson == null || artistsJson.trim().isEmpty) return '';
    try {
      final decoded = jsonDecode(artistsJson);
      if (decoded is List && decoded.isNotEmpty) {
        final first = decoded.first;
        if (first is String) return first.trim();
        if (first is Map && first['name'] is String) {
          return (first['name'] as String).trim();
        }
      }
    } catch (_) {}
    return '';
  }
}

class _HabitRow {
  const _HabitRow({
    required this.trackKey,
    required this.videoId,
    required this.title,
    required this.artist,
    required this.artistKey,
    required this.album,
    required this.thumbnailUrl,
    required this.durationMs,
    required this.playCount,
    required this.completedCount,
    required this.isFavorite,
    required this.lastPlayedAt,
  });

  final String trackKey;
  final String? videoId;
  final String title;
  final String artist;
  final String artistKey;
  final String album;
  final String? thumbnailUrl;
  final int durationMs;
  final int playCount;
  final int completedCount;
  final bool isFavorite;
  final DateTime lastPlayedAt;
}

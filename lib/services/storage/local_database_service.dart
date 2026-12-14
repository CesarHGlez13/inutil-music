import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/background_work.dart';
import '../../features/music/data/models/local_track_model.dart';
import '../../features/music/data/models/playlist_model.dart';
import '../../features/music/domain/entities/catalog_playlist.dart';
import '../../features/music/domain/entities/catalog_track.dart';
import '../../features/music/domain/entities/local_track.dart';
import '../../features/music/domain/entities/playlist.dart';
import '../../features/music/domain/entities/playlist_entry.dart';
import '../../features/music/domain/repositories/catalog_playlist_repository.dart';
import '../memories/echo_memory.dart';
import '../recommendations/recommendation_storage_models.dart';
import '../sharing/inutil_track_link.dart';
import 'portable_sqlite_upsert.dart';

part 'local_database_schema_and_maintenance.dart';

class PlaybackEventRetentionPolicy {
  const PlaybackEventRetentionPolicy({
    this.maxAge = const Duration(days: 365),
    this.maxEvents = 20000,
    this.relatedCandidateMaxAge = const Duration(days: 7),
    this.pruneEveryWrites = 50,
  }) : assert(maxEvents == null || maxEvents >= 0),
       assert(pruneEveryWrites > 0);

  final Duration? maxAge;
  final int? maxEvents;
  final Duration? relatedCandidateMaxAge;
  final int pruneEveryWrites;
}

class PlaybackEventPruneResult {
  const PlaybackEventPruneResult({
    required this.removedByAge,
    required this.removedByCount,
    this.removedRelatedCandidates = 0,
  });

  final int removedByAge;
  final int removedByCount;
  final int removedRelatedCandidates;

  int get totalRemoved =>
      removedByAge + removedByCount + removedRelatedCandidates;
}

class LocalTrackMediaPathSnapshot {
  const LocalTrackMediaPathSnapshot({
    required this.id,
    required this.originalFilePath,
    required this.rewrittenFilePath,
    required this.originalThumbnailPath,
    required this.rewrittenThumbnailPath,
  });

  final String id;
  final String originalFilePath;
  final String rewrittenFilePath;
  final String? originalThumbnailPath;
  final String? rewrittenThumbnailPath;
}

class LocalTrackMediaRootRewrite {
  LocalTrackMediaRootRewrite(Iterable<LocalTrackMediaPathSnapshot> rows)
    : rows = List<LocalTrackMediaPathSnapshot>.unmodifiable(rows);

  final List<LocalTrackMediaPathSnapshot> rows;

  bool get isEmpty => rows.isEmpty;
}

class _DatabaseIndexDefinition {
  const _DatabaseIndexDefinition({
    required this.name,
    required this.table,
    required this.columns,
    required this.descending,
  });

  final String name;
  final String table;
  final List<String> columns;
  final List<bool> descending;
}

const _requiredDatabaseIndexes = <_DatabaseIndexDefinition>[
  _DatabaseIndexDefinition(
    name: 'idx_local_tracks_added_at',
    table: 'local_tracks',
    columns: <String>['added_at'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_local_tracks_last_played_at',
    table: 'local_tracks',
    columns: <String>['last_played_at'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_local_tracks_source_url',
    table: 'local_tracks',
    columns: <String>['source_url'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_local_tracks_source_id',
    table: 'local_tracks',
    columns: <String>['source_id'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_local_tracks_catalog_key',
    table: 'local_tracks',
    columns: <String>['catalog_key'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_library_track_order_position',
    table: 'library_track_order',
    columns: <String>['position'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playlists_updated_at',
    table: 'playlists',
    columns: <String>['updated_at'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playback_events_track_played_session',
    table: 'playback_events',
    columns: <String>['track_key', 'played_at', 'session_id'],
    descending: <bool>[false, true, true],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playback_events_played_session',
    table: 'playback_events',
    columns: <String>['played_at', 'session_id'],
    descending: <bool>[true, true],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_related_candidates_seed_fetched_rank',
    table: 'related_track_candidates',
    columns: <String>['seed_key', 'fetched_at', 'rank'],
    descending: <bool>[false, false, false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_related_candidates_fetched_at',
    table: 'related_track_candidates',
    columns: <String>['fetched_at'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_recommendation_feed_expires_at',
    table: 'recommendation_feed_cache',
    columns: <String>['expires_at'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_catalog_tracks_provider_id',
    table: 'catalog_tracks',
    columns: <String>['provider', 'provider_id'],
    descending: <bool>[false, false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playlist_items_playlist_position',
    table: 'playlist_items',
    columns: <String>['playlist_id', 'position', 'item_id'],
    descending: <bool>[false, false, false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playlist_items_catalog_key',
    table: 'playlist_items',
    columns: <String>['catalog_key'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_ytm_playlist_bindings_remote',
    table: 'ytm_playlist_bindings',
    columns: <String>['account_key', 'remote_playlist_id'],
    descending: <bool>[false, false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playlist_sync_intents_due',
    table: 'playlist_sync_intents',
    columns: <String>['status', 'next_attempt_at'],
    descending: <bool>[false, false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_playlist_sync_conflicts_open',
    table: 'playlist_sync_conflicts',
    columns: <String>['account_key', 'playlist_id', 'resolved_at'],
    descending: <bool>[false, false, false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_echo_memories_track_key',
    table: 'echo_memories',
    columns: <String>['track_key'],
    descending: <bool>[false],
  ),
  _DatabaseIndexDefinition(
    name: 'idx_echo_memories_updated_at',
    table: 'echo_memories',
    columns: <String>['updated_at'],
    descending: <bool>[true],
  ),
];

class LocalDatabaseService {
  LocalDatabaseService({
    this.playbackEventRetentionPolicy = const PlaybackEventRetentionPolicy(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final PlaybackEventRetentionPolicy playbackEventRetentionPolicy;
  final DateTime Function() _clock;
  Database? _database;
  Future<Database>? _databaseFuture;
  Future<PlaybackEventPruneResult>? _automaticPruneFuture;
  int _newEventsSinceAutomaticPrune = 0;
  bool _hasRunAutomaticPrune = false;
  int _recommendationGeneration = 0;
  bool _disposed = false;

  /// In-memory epoch used to reject recommendation refreshes that started
  /// before the user cleared personalization data.
  int get recommendationGeneration => _recommendationGeneration;

  /// Invalidates recommendation work that captured the current database
  /// contents before an external replacement such as backup restore.
  void advanceRecommendationGeneration() {
    _recommendationGeneration += 1;
  }

  Future<Database> get database async {
    if (_disposed) {
      throw StateError('LocalDatabaseService has been disposed.');
    }
    final current = _database;
    if (current != null) {
      return current;
    }
    final pending = _databaseFuture;
    if (pending != null) {
      return pending;
    }

    final opening = _open();
    _databaseFuture = opening;
    try {
      final opened = await opening;
      _database = opened;
      return opened;
    } finally {
      if (identical(_databaseFuture, opening)) {
        _databaseFuture = null;
      }
    }
  }

  Future<void> initialize() async {
    await database;
  }

  Future<T> withDatabase<T>(Future<T> Function(Database) operation) async {
    final db = await database;
    return operation(db);
  }

  Future<String> databasePath() async {
    final supportDirectory = await getApplicationSupportDirectory();
    await supportDirectory.create(recursive: true);
    return p.join(supportDirectory.path, AppConstants.databaseName);
  }

  /// Validates an extracted backup without migrating or mutating it.
  ///
  /// Restore uses this before touching the active library so a truncated,
  /// corrupt, or newer unsupported database can never replace user data.
  Future<void> validateBackupDatabase(String path) async {
    final file = File(path);
    if (!await file.exists() || await file.length() == 0) {
      throw const FormatException(
        'El respaldo no contiene una base de datos válida.',
      );
    }

    _configureDatabaseFactory();
    Database? candidate;
    try {
      candidate = await openDatabase(
        file.path,
        readOnly: true,
        singleInstance: false,
      );

      final integrityRows = await candidate.rawQuery('PRAGMA integrity_check');
      final integrityValues = integrityRows
          .expand((row) => row.values)
          .map((value) => value?.toString().trim().toLowerCase())
          .whereType<String>()
          .toList(growable: false);
      if (integrityValues.isEmpty ||
          integrityValues.any((value) => value != 'ok')) {
        throw const FormatException(
          'La base de datos del respaldo esta corrupta.',
        );
      }

      final versionRows = await candidate.rawQuery('PRAGMA user_version');
      final rawVersion = versionRows.isEmpty
          ? null
          : versionRows.first['user_version'];
      final version = rawVersion is num
          ? rawVersion.toInt()
          : int.tryParse('$rawVersion');
      if (version == null ||
          version <= 0 ||
          version > AppConstants.databaseVersion) {
        throw const FormatException(
          'La versión de la base de datos del respaldo no es compatible.',
        );
      }

      final tableRows = await candidate.rawQuery(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'table' AND name IN (?, ?)",
        const ['local_tracks', 'playlists'],
      );
      final tables = tableRows
          .map((row) => row['name']?.toString())
          .whereType<String>()
          .toSet();
      if (!tables.containsAll(const {'local_tracks', 'playlists'})) {
        throw const FormatException(
          'La base de datos del respaldo no contiene la biblioteca requerida.',
        );
      }
      await _validateSchemaForVersion(candidate, version);
    } on FormatException {
      rethrow;
    } catch (error) {
      throw FormatException(
        'No se pudo validar la base de datos del respaldo.',
        error,
      );
    } finally {
      await candidate?.close();
    }
  }

  /// Keeps restored playlist identities, but discards the old synchronization
  /// history. A backup is a local snapshot, not a fresh request to replay an
  /// earlier remote removal, deletion, or partially completed mutation.
  /// The next sync therefore unions current local and remote membership.
  Future<void> rebasePlaylistSyncAfterRestore() async {
    final db = await database;
    await db.transaction((transaction) async {
      await transaction.delete('ytm_playlist_base_items');
      await transaction.delete('playlist_sync_intents');
      await transaction.delete('playlist_sync_conflicts');
      await transaction.update('ytm_playlist_bindings', <String, Object?>{
        'base_title': null,
        'base_snapshot_hash': null,
        'remote_revision': null,
        'local_revision_at_base': 0,
        'last_synced_at': null,
        'last_remote_seen_at': null,
        'remote_delete_requested_at': null,
        'updated_at': _clock().toIso8601String(),
      });
      // Occurrence tokens may have been recycled since the backup. Video IDs,
      // local UUIDs, downloaded files, and playlist membership remain intact.
      await transaction.update('playlist_items', <String, Object?>{
        'remote_set_video_id': null,
      });
    });
  }

  Future<void> close() async {
    var current = _database;
    final opening = _databaseFuture;
    if (current == null && opening != null) {
      try {
        current = await opening;
      } catch (_) {
        // There is no open database to close when opening failed.
      }
    }
    if (current == null) {
      return;
    }
    await current.close();
    _database = null;
    _databaseFuture = null;
  }

  /// Permanently closes this service at application/provider shutdown.
  ///
  /// [close] intentionally remains reopenable because backup restore uses it
  /// while replacing the active database. A disposed provider, however, must
  /// never be reopened by a late asynchronous continuation.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await close();
  }

  Future<List<LocalTrack>> getLocalTracks() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT local_tracks.*
      FROM local_tracks
      LEFT JOIN library_track_order
        ON library_track_order.track_id = local_tracks.id
      ORDER BY
        CASE WHEN library_track_order.position IS NULL THEN 1 ELSE 0 END,
        library_track_order.position ASC,
        local_tracks.added_at DESC,
        local_tracks.id ASC
    ''');
    return rows.map(LocalTrackModel.fromMap).toList(growable: false);
  }

  /// Identities needed to exclude library tracks from recommendations. Avoid
  /// sorting the library or decoding artwork, artists and every track model.
  Future<Set<String>> getLocalTrackIdentityKeys() async {
    final db = await database;
    final rows = await db.query(
      'local_tracks',
      columns: const <String>['id', 'source_id'],
    );
    final keys = <String>{};
    for (final row in rows) {
      for (final column in const <String>['id', 'source_id']) {
        final key = row[column]?.toString().trim();
        if (key != null && key.isNotEmpty) keys.add(key);
      }
    }
    return Set<String>.unmodifiable(keys);
  }

  /// Persists the complete visible library order. Unordered/new downloads are
  /// left at the end until the user explicitly reorders the list again.
  Future<void> reorderLocalTracks(List<String> orderedTrackIds) async {
    final db = await database;
    await db.transaction((transaction) async {
      final rows = await transaction.query(
        'local_tracks',
        columns: const <String>['id'],
      );
      final existingIds = rows
          .map((row) => row['id']?.toString())
          .whereType<String>()
          .toSet();
      final requestedIds = orderedTrackIds.toSet();
      if (requestedIds.length != orderedTrackIds.length ||
          requestedIds.length != existingIds.length ||
          !requestedIds.containsAll(existingIds)) {
        throw ArgumentError.value(
          orderedTrackIds,
          'orderedTrackIds',
          'Must contain every local track exactly once.',
        );
      }

      await transaction.delete('library_track_order');
      final batch = transaction.batch();
      for (var position = 0; position < orderedTrackIds.length; position++) {
        batch.insert('library_track_order', <String, Object?>{
          'track_id': orderedTrackIds[position],
          'position': position,
        });
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> saveLocalTrack(LocalTrack track) async {
    if (track.isExternal) {
      throw ArgumentError.value(
        track.id,
        'track',
        'External device audio is transient and cannot be persisted in the '
            'Inutix Music library.',
      );
    }
    final db = await database;
    await db.transaction(
      (transaction) => _upsertWithoutDelete(
        transaction,
        table: 'local_tracks',
        primaryKey: 'id',
        values: LocalTrackModel.fromEntity(track).toMap(),
      ),
    );
  }

  Future<void> rewriteLocalTrackMediaRoot({
    required String mediaRoot,
    String? oldMediaRoot,
  }) async {
    await rewriteLocalTrackMediaRootWithSnapshot(
      mediaRoot: mediaRoot,
      oldMediaRoot: oldMediaRoot,
    );
  }

  /// Rewrites paths atomically and returns the exact rows changed.
  ///
  /// Directory migration uses the returned snapshot for rollback. This avoids
  /// a broad reverse rewrite that could modify tracks which already belonged
  /// to the destination before the operation began.
  Future<LocalTrackMediaRootRewrite> rewriteLocalTrackMediaRootWithSnapshot({
    required String mediaRoot,
    String? oldMediaRoot,
    String? canonicalOldMediaRoot,
  }) async {
    final db = await database;
    final audioRoot = p.join(mediaRoot, 'audio');
    final thumbnailsRoot = p.join(mediaRoot, 'thumbnails');
    final oldAudioRoots = oldMediaRoot == null
        ? null
        : _uniquePathRoots(<String>[
            p.join(oldMediaRoot, 'audio'),
            if (canonicalOldMediaRoot != null)
              p.join(canonicalOldMediaRoot, 'audio'),
          ]);
    final oldThumbnailRoots = oldMediaRoot == null
        ? null
        : _uniquePathRoots(<String>[
            p.join(oldMediaRoot, 'thumbnails'),
            if (canonicalOldMediaRoot != null)
              p.join(canonicalOldMediaRoot, 'thumbnails'),
          ]);

    return db.transaction((transaction) async {
      final rows = await transaction.query('local_tracks');
      final batch = transaction.batch();
      final changedRows = <LocalTrackMediaPathSnapshot>[];
      for (final row in rows) {
        final id = row['id']! as String;
        final filePath = row['file_path']! as String;
        final thumbnailPath = row['thumbnail_path'] as String?;
        final nextFilePath = _rewriteMediaPath(
          path: filePath,
          targetRoot: audioRoot,
          oldRoots: oldAudioRoots,
        );
        final nextThumbnailPath = thumbnailPath == null
            ? null
            : _rewriteMediaPath(
                path: thumbnailPath,
                targetRoot: thumbnailsRoot,
                oldRoots: oldThumbnailRoots,
              );

        if (nextFilePath == filePath && nextThumbnailPath == thumbnailPath) {
          continue;
        }

        changedRows.add(
          LocalTrackMediaPathSnapshot(
            id: id,
            originalFilePath: filePath,
            rewrittenFilePath: nextFilePath,
            originalThumbnailPath: thumbnailPath,
            rewrittenThumbnailPath: nextThumbnailPath,
          ),
        );

        batch.update(
          'local_tracks',
          {'file_path': nextFilePath, 'thumbnail_path': nextThumbnailPath},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
      await batch.commit(noResult: true);
      return LocalTrackMediaRootRewrite(changedRows);
    });
  }

  Future<void> restoreLocalTrackMediaPaths(
    LocalTrackMediaRootRewrite rewrite,
  ) async {
    if (rewrite.isEmpty) {
      return;
    }
    final db = await database;
    await db.transaction((transaction) async {
      for (final row in rewrite.rows) {
        final rewrittenThumbnail = row.rewrittenThumbnailPath;
        final restored = await transaction.update(
          'local_tracks',
          <String, Object?>{
            'file_path': row.originalFilePath,
            'thumbnail_path': row.originalThumbnailPath,
          },
          where: rewrittenThumbnail == null
              ? 'id = ? AND file_path = ? AND thumbnail_path IS NULL'
              : 'id = ? AND file_path = ? AND thumbnail_path = ?',
          whereArgs: rewrittenThumbnail == null
              ? <Object?>[row.id, row.rewrittenFilePath]
              : <Object?>[row.id, row.rewrittenFilePath, rewrittenThumbnail],
        );
        if (restored != 1) {
          throw StateError(
            'No se pudo restaurar la ruta de medios de ${row.id}.',
          );
        }
      }
    });
  }

  Future<void> deleteLocalTrack(String trackId) async {
    final db = await database;
    await db.delete('local_tracks', where: 'id = ?', whereArgs: [trackId]);
  }

  Future<Set<String>> purgeMissingLocalTracks(List<LocalTrack> tracks) async {
    final candidates = <String, String>{};
    for (final track in tracks) {
      final id = track.id.trim();
      final filePath = track.filePath.trim();
      if (id.isNotEmpty && filePath.isNotEmpty) {
        candidates[id] = filePath;
      }
    }
    if (candidates.isEmpty) {
      return const <String>{};
    }

    final db = await database;
    return db.transaction((transaction) async {
      final removedIds = <String>{};
      for (final candidate in candidates.entries) {
        final removed = await transaction.delete(
          'local_tracks',
          where: 'id = ? AND file_path = ?',
          whereArgs: [candidate.key, candidate.value],
        );
        if (removed > 0) {
          removedIds.add(candidate.key);
        }
      }
      if (removedIds.isEmpty) {
        return const <String>{};
      }

      // Download removal must never erase catalog playlist membership. A
      // surviving catalog entry simply falls back to streaming next time.
      final placeholders = List.filled(removedIds.length, '?').join(', ');
      await transaction.rawUpdate(
        'UPDATE playlist_items SET local_track_id = NULL '
        'WHERE local_track_id IN ($placeholders)',
        removedIds.toList(growable: false),
      );

      final playlistRows = await transaction.query('playlists');
      final batch = transaction.batch();
      for (final row in playlistRows) {
        final playlist = PlaylistModel.fromMap(row);
        final remainingTrackIds = playlist.trackIds
            .where((id) => !removedIds.contains(id))
            .toList(growable: false);
        if (remainingTrackIds.length == playlist.trackIds.length) {
          continue;
        }

        final encodedTrackIds = PlaylistModel.fromEntity(
          playlist.copyWith(trackIds: remainingTrackIds),
        ).toMap()['track_ids'];
        batch.update(
          'playlists',
          {'track_ids': encodedTrackIds},
          where: 'id = ?',
          whereArgs: [playlist.id],
        );
      }
      await batch.commit(noResult: true);
      return Set<String>.unmodifiable(removedIds);
    });
  }

  Future<void> markPlayed(
    String trackId,
    DateTime playedAt, {
    String? playlistId,
  }) async {
    final db = await database;
    await db.update(
      'local_tracks',
      {
        'last_played_at': playedAt.toIso8601String(),
        'last_played_playlist_id': playlistId,
      },
      where: 'id = ?',
      whereArgs: [trackId],
    );
  }

  Future<List<LocalTrack>> getHistory() async {
    final db = await database;
    final rows = await db.query(
      'local_tracks',
      where: 'last_played_at IS NOT NULL',
      orderBy: 'last_played_at DESC',
      limit: 50,
    );
    return rows.map(LocalTrackModel.fromMap).toList(growable: false);
  }

  /// Inserts or updates one player session without counting it twice.
  ///
  /// The player can persist the same [PlaybackEvent.sessionId] when it crosses
  /// the listening threshold and again when playback completes. The greatest
  /// listened duration and completion state win, while newer metadata enriches
  /// the existing row.
  Future<void> recordPlaybackEvent(PlaybackEvent event) async {
    final sessionId = _requiredText(event.sessionId, 'sessionId');
    final trackId = _requiredText(event.trackId, 'trackId');
    final title = _requiredText(event.title, 'title');
    final videoId = _optionalText(event.videoId);
    if (event.listenedMs < 0) {
      throw ArgumentError.value(
        event.listenedMs,
        'listenedMs',
        'Must not be negative.',
      );
    }
    final durationMs = event.durationMs;
    if (durationMs != null && durationMs < 0) {
      throw ArgumentError.value(
        durationMs,
        'durationMs',
        'Must not be negative.',
      );
    }

    final trackKey = recommendationTrackKey(videoId: videoId, trackId: trackId);
    final values = <String, Object?>{
      'session_id': sessionId,
      'track_key': trackKey,
      'track_id': trackId,
      'video_id': videoId,
      'title': title,
      'artists_json': jsonEncode(_normalizedStrings(event.artists)),
      'artist_browse_ids_json': jsonEncode(
        _normalizedArtistBrowseIds(event.artistBrowseIds),
      ),
      'album': _optionalText(event.album),
      'thumbnail_url': _optionalText(event.thumbnailUrl),
      'duration_ms': durationMs,
      'source': event.source.name,
      'started_at': event.startedAt.toUtc().toIso8601String(),
      'played_at': event.playedAt.toUtc().toIso8601String(),
      'listened_ms': event.listenedMs,
      'completed': event.completed ? 1 : 0,
      'is_favorite': _nullableBoolToInt(event.isFavorite),
      'is_liked': _nullableBoolToInt(event.isLiked),
    };

    final db = await database;
    final inserted = await db.transaction((transaction) async {
      final wasInserted = await portableSqliteUpsert(
        transaction,
        table: 'playback_events',
        keyValues: <String, Object?>{'session_id': sessionId},
        insertValues: values,
        updateValues: (current) {
          final startedAt = values['started_at']!.toString();
          final currentStartedAt = current['started_at']!.toString();
          final playedAt = values['played_at']!.toString();
          final currentPlayedAt = current['played_at']!.toString();
          return <String, Object?>{
            'track_key': videoId ?? current['video_id']?.toString() ?? trackKey,
            'track_id': trackId,
            'video_id': videoId ?? current['video_id'],
            'title': title,
            'artists_json': values['artists_json'],
            'artist_browse_ids_json': values['artist_browse_ids_json'],
            'album': values['album'] ?? current['album'],
            'thumbnail_url':
                values['thumbnail_url'] ?? current['thumbnail_url'],
            'duration_ms': values['duration_ms'] ?? current['duration_ms'],
            'source': values['source'],
            'started_at': currentStartedAt.compareTo(startedAt) <= 0
                ? currentStartedAt
                : startedAt,
            'played_at': currentPlayedAt.compareTo(playedAt) >= 0
                ? currentPlayedAt
                : playedAt,
            'listened_ms': _int(current['listened_ms']) > event.listenedMs
                ? _int(current['listened_ms'])
                : event.listenedMs,
            'completed': _int(current['completed']) > (event.completed ? 1 : 0)
                ? _int(current['completed'])
                : (event.completed ? 1 : 0),
            'is_favorite': values['is_favorite'] ?? current['is_favorite'],
            'is_liked': values['is_liked'] ?? current['is_liked'],
          };
        },
      );
      if (wasInserted) {
        // Advance inside the same serialized database transaction as the new
        // event. A recommendation refresh that started from the previous
        // history revision can no longer overwrite the feed after this play.
        _recommendationGeneration += 1;
      }
      return wasInserted;
    });
    await _prunePlaybackEventsIfDue(inserted: inserted);
  }

  Future<List<RecommendationSeed>> getTopRecommendationSeeds({
    int limit = 20,
    DateTime? since,
    int minListenedMs = 30000,
  }) async {
    return _recommendationSeeds(
      since: since,
      minListenedMs: minListenedMs,
      limit: limit,
      order: _RecommendationSeedOrder.top,
    );
  }

  Future<List<RecommendationSeed>> getRecentRecommendationSeeds({
    int limit = 20,
    DateTime? since,
    int minListenedMs = 30000,
  }) async {
    return _recommendationSeeds(
      since: since,
      minListenedMs: minListenedMs,
      limit: limit,
      order: _RecommendationSeedOrder.recent,
    );
  }

  /// Applies the configured age/count budget only to recommendation events.
  /// Downloaded tracks, favorites and user playlists live in separate tables
  /// and are intentionally not part of either delete statement.
  Future<PlaybackEventPruneResult> prunePlaybackEvents({
    PlaybackEventRetentionPolicy? policy,
    DateTime? now,
  }) async {
    final effectivePolicy = policy ?? playbackEventRetentionPolicy;
    _validateRetentionPolicy(effectivePolicy);
    final effectiveNow = (now ?? _clock()).toUtc();
    final db = await database;
    return db.transaction((transaction) async {
      var removedByAge = 0;
      final maxAge = effectivePolicy.maxAge;
      if (maxAge != null) {
        final cutoff = effectiveNow.subtract(maxAge).toIso8601String();
        removedByAge = await transaction.delete(
          'playback_events',
          where: 'played_at < ?',
          whereArgs: <Object?>[cutoff],
        );
      }

      var removedByCount = 0;
      final maxEvents = effectivePolicy.maxEvents;
      if (maxEvents != null) {
        removedByCount = await transaction.rawDelete(
          '''
          DELETE FROM playback_events
          WHERE session_id IN (
            SELECT session_id
            FROM playback_events
            ORDER BY played_at DESC, session_id DESC
            LIMIT -1 OFFSET ?
          )
          ''',
          <Object?>[maxEvents],
        );
      }

      var removedRelatedCandidates = 0;
      final relatedMaxAge = effectivePolicy.relatedCandidateMaxAge;
      if (relatedMaxAge != null) {
        removedRelatedCandidates += await transaction.delete(
          'related_track_candidates',
          where: 'fetched_at < ?',
          whereArgs: <Object?>[
            effectiveNow.subtract(relatedMaxAge).toIso8601String(),
          ],
        );
      }
      removedRelatedCandidates += await transaction.rawDelete('''
        DELETE FROM related_track_candidates
        WHERE NOT EXISTS (
          SELECT 1
          FROM playback_events
          WHERE playback_events.track_key = related_track_candidates.seed_key
        )
      ''');
      final result = PlaybackEventPruneResult(
        removedByAge: removedByAge,
        removedByCount: removedByCount,
        removedRelatedCandidates: removedRelatedCandidates,
      );
      final historyRows = await transaction.rawQuery(
        'SELECT EXISTS(SELECT 1 FROM playback_events LIMIT 1) AS has_history',
      );
      final hasHistory =
          (_nullableInt(historyRows.single['has_history']) ?? 0) != 0;
      final removedFeeds = hasHistory
          ? 0
          : await transaction.delete('recommendation_feed_cache');

      // Advance the epoch before the transaction releases SQLite's write
      // lock. A cache writer queued behind this prune must observe the new
      // generation and cannot republish a feed built from deleted history.
      if (result.totalRemoved > 0 || removedFeeds > 0) {
        _recommendationGeneration += 1;
      }
      return result;
    });
  }

  /// Replaces the cached snapshot for [seedKey] atomically.
  Future<bool> upsertRelatedCandidates({
    required String seedKey,
    required List<RelatedTrackCandidate> candidates,
    DateTime? fetchedAt,
    int? expectedGeneration,
  }) async {
    final normalizedSeedKey = _requiredText(seedKey, 'seedKey');
    final normalizedFetchedAt = (fetchedAt ?? DateTime.now())
        .toUtc()
        .toIso8601String();
    final uniqueCandidates = <String, RelatedTrackCandidate>{};
    for (final candidate in candidates) {
      if (candidate.rank < 0) {
        throw ArgumentError.value(
          candidate.rank,
          'candidate.rank',
          'Must not be negative.',
        );
      }
      if (candidate.durationMs != null && candidate.durationMs! < 0) {
        throw ArgumentError.value(
          candidate.durationMs,
          'candidate.durationMs',
          'Must not be negative.',
        );
      }
      _requiredText(candidate.trackId, 'candidate.trackId');
      _requiredText(candidate.title, 'candidate.title');
      final current = uniqueCandidates[candidate.trackKey];
      if (current == null || candidate.rank < current.rank) {
        uniqueCandidates[candidate.trackKey] = candidate;
      }
    }

    final db = await database;
    return db.transaction((transaction) async {
      if (expectedGeneration != null &&
          _recommendationGeneration != expectedGeneration) {
        return false;
      }
      await transaction.delete(
        'related_track_candidates',
        where: 'seed_key = ?',
        whereArgs: <Object?>[normalizedSeedKey],
      );
      final batch = transaction.batch();
      for (final candidate in uniqueCandidates.values) {
        batch.insert('related_track_candidates', <String, Object?>{
          'seed_key': normalizedSeedKey,
          'candidate_key': candidate.trackKey,
          'track_id': candidate.trackId.trim(),
          'video_id': _optionalText(candidate.videoId),
          'title': candidate.title.trim(),
          'artists_json': jsonEncode(_normalizedStrings(candidate.artists)),
          'artist_browse_ids_json': jsonEncode(
            _normalizedArtistBrowseIds(candidate.artistBrowseIds),
          ),
          'album': _optionalText(candidate.album),
          'thumbnail_url': _optionalText(candidate.thumbnailUrl),
          'duration_ms': candidate.durationMs,
          'rank': candidate.rank,
          'fetched_at': normalizedFetchedAt,
        });
      }
      await batch.commit(noResult: true);
      return true;
    });
  }

  Future<List<RelatedTrackCandidate>> getRelatedCandidates(
    String seedKey, {
    Duration ttl = const Duration(days: 7),
    DateTime? now,
  }) async {
    final normalizedSeedKey = _requiredText(seedKey, 'seedKey');
    if (ttl.isNegative) {
      throw ArgumentError.value(ttl, 'ttl', 'Must not be negative.');
    }
    final cutoff = (now ?? DateTime.now()).toUtc().subtract(ttl);
    final db = await database;
    final rows = await db.query(
      'related_track_candidates',
      where: 'seed_key = ? AND fetched_at > ?',
      whereArgs: <Object?>[normalizedSeedKey, cutoff.toIso8601String()],
      orderBy: 'rank ASC, candidate_key ASC',
    );
    return List<RelatedTrackCandidate>.unmodifiable(
      rows.map(_relatedCandidateFromRow),
    );
  }

  Future<bool> saveRecommendationFeed(
    RecommendationFeedCache feed, {
    int? expectedGeneration,
  }) async {
    final feedKey = _requiredText(feed.feedKey, 'feedKey');
    final generatedAt = feed.generatedAt.toUtc();
    final expiresAt = feed.expiresAt.toUtc();
    if (expiresAt.isBefore(generatedAt)) {
      throw ArgumentError.value(
        feed.expiresAt,
        'expiresAt',
        'Must not precede generatedAt.',
      );
    }

    // Encoding here validates that the payload is composed only of durable
    // JSON values before the previous cache entry is replaced.
    final payloadJson = await _encodeRecommendationPayload(feed.payload);
    final db = await database;
    return db.transaction((transaction) async {
      if (expectedGeneration != null &&
          _recommendationGeneration != expectedGeneration) {
        return false;
      }
      await transaction.insert('recommendation_feed_cache', <String, Object?>{
        'feed_key': feedKey,
        'payload_json': payloadJson,
        'generated_at': generatedAt.toIso8601String(),
        'expires_at': expiresAt.toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return true;
    });
  }

  /// Loads the last feed even if expired so startup can render stale content
  /// while a background refresh runs. Call [RecommendationFeedCache.isExpiredAt]
  /// to decide whether to refresh it.
  Future<RecommendationFeedCache?> loadRecommendationFeed(
    String feedKey,
  ) async {
    final normalizedFeedKey = _requiredText(feedKey, 'feedKey');
    final db = await database;
    final rows = await db.query(
      'recommendation_feed_cache',
      where: 'feed_key = ?',
      whereArgs: <Object?>[normalizedFeedKey],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.single;
    try {
      final decoded = await parseJsonInBackground(
        row['payload_json']! as String,
        _recommendationPayload,
      );
      if (decoded == null) return null;
      return RecommendationFeedCache(
        feedKey: row['feed_key']! as String,
        payload: decoded,
        generatedAt: DateTime.parse(row['generated_at']! as String),
        expiresAt: DateTime.parse(row['expires_at']! as String),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Removes one cached recommendation feed only if its history epoch is
  /// still current.
  Future<bool> deleteRecommendationFeed(
    String feedKey, {
    int? expectedGeneration,
  }) async {
    final normalizedFeedKey = _requiredText(feedKey, 'feedKey');
    final db = await database;
    return db.transaction((transaction) async {
      if (expectedGeneration != null &&
          _recommendationGeneration != expectedGeneration) {
        return false;
      }
      await transaction.delete(
        'recommendation_feed_cache',
        where: 'feed_key = ?',
        whereArgs: <Object?>[normalizedFeedKey],
      );
      return true;
    });
  }

  /// Returns all cached recommendation feeds for user cloud backup.
  Future<List<Map<String, dynamic>>> getAllRecommendationFeeds() async {
    final db = await database;
    final rows = await db.query('recommendation_feed_cache');
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  /// Restores cached recommendation feeds from cloud backup.
  Future<void> restoreRecommendationFeeds(
    List<Map<String, dynamic>> feeds,
  ) async {
    if (feeds.isEmpty) return;
    final db = await database;
    await db.transaction((transaction) async {
      for (final feed in feeds) {
        final feedKey = feed['feed_key']?.toString();
        final payloadJson = feed['payload_json']?.toString();
        final generatedAt = feed['generated_at']?.toString();
        final expiresAt = feed['expires_at']?.toString();
        if (feedKey != null &&
            payloadJson != null &&
            generatedAt != null &&
            expiresAt != null) {
          await transaction.insert(
            'recommendation_feed_cache',
            <String, Object?>{
              'feed_key': feedKey,
              'payload_json': payloadJson,
              'generated_at': generatedAt,
              'expires_at': expiresAt,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    });
  }

  /// Restores playback events into the database in a batch transaction.
  Future<int> restorePlaybackEvents(List<PlaybackEvent> events) async {
    if (events.isEmpty) return 0;
    final db = await database;
    var restored = 0;
    await db.transaction((transaction) async {
      for (final event in events) {
        final sessionId = event.sessionId.trim();
        final trackId = event.trackId.trim();
        final title = event.title.trim();
        if (sessionId.isEmpty || trackId.isEmpty || title.isEmpty) continue;
        final trackKey = event.trackKey.trim().isEmpty ? trackId : event.trackKey.trim();
        final artistsJson = jsonEncode(event.artists);
        final browseJson = jsonEncode(event.artistBrowseIds);

        await transaction.insert(
          'playback_events',
          <String, Object?>{
            'session_id': sessionId,
            'track_key': event.videoId ?? trackKey,
            'track_id': trackId,
            'video_id': event.videoId,
            'title': title,
            'artists_json': artistsJson,
            'artist_browse_ids_json': browseJson,
            'album': event.album,
            'thumbnail_url': event.thumbnailUrl,
            'duration_ms': event.durationMs,
            'source': event.source.name,
            'started_at': event.startedAt.toIso8601String(),
            'played_at': event.playedAt.toIso8601String(),
            'listened_ms': event.listenedMs,
            'completed': event.completed ? 1 : 0,
            'is_favorite': event.isFavorite == true
                ? 1
                : (event.isFavorite == false ? 0 : null),
            'is_liked': event.isLiked == true
                ? 1
                : (event.isLiked == false ? 0 : null),
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        restored++;
      }
    });
    return restored;
  }

  /// Clears personalization data without touching downloads or playlists.
  Future<void> clearRecommendationHistory() async {
    // Advance before the first await so every in-flight network refresh sees
    // the new epoch before it can publish a late cache write.
    advanceRecommendationGeneration();
    final db = await database;
    await db.transaction((transaction) async {
      await transaction.delete('playback_events');
      await transaction.delete('related_track_candidates');
      await transaction.delete('recommendation_feed_cache');
      await transaction.update('local_tracks', <String, Object?>{
        'last_played_at': null,
        'last_played_playlist_id': null,
      });
    });
  }

  Future<List<Playlist>> getCatalogPlaylists({
    bool includeDeleted = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'playlists',
      where: includeDeleted ? null : 'deleted_at IS NULL',
      orderBy: 'updated_at DESC',
    );
    return rows.map(PlaylistModel.fromMap).toList(growable: false);
  }

  Future<CatalogPlaylist?> getCatalogPlaylist(
    String playlistId, {
    bool includeDeletedEntries = false,
  }) async {
    final db = await database;
    final playlistRows = await db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[playlistId],
      limit: 1,
    );
    if (playlistRows.isEmpty) {
      return null;
    }
    final entryRows = await db.rawQuery(
      '''
        SELECT pi.*, ct.*
        FROM playlist_items AS pi
        INNER JOIN catalog_tracks AS ct
          ON ct.track_key = pi.catalog_key
        WHERE pi.playlist_id = ?
          ${includeDeletedEntries ? '' : 'AND pi.deleted_at IS NULL'}
        ORDER BY pi.position ASC, pi.item_id ASC
      ''',
      <Object?>[playlistId],
    );
    return CatalogPlaylist(
      playlist: PlaylistModel.fromMap(playlistRows.single),
      entries: entryRows.map(_playlistEntryFromRow),
    );
  }

  Future<PlaylistEntry?> getCatalogPlaylistEntry(
    String entryId, {
    bool includeDeleted = false,
  }) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
        SELECT pi.*, ct.*
        FROM playlist_items AS pi
        INNER JOIN catalog_tracks AS ct
          ON ct.track_key = pi.catalog_key
        WHERE pi.item_id = ?
          ${includeDeleted ? '' : 'AND pi.deleted_at IS NULL'}
        LIMIT 1
      ''',
      <Object?>[entryId],
    );
    return rows.isEmpty ? null : _playlistEntryFromRow(rows.single);
  }

  /// Resolves metadata without network access. Supplying [catalogKey] is the
  /// most precise route; [videoId] and [localTrackId] are convenience bridges
  /// for the existing player and download library.
  Future<CatalogTrack?> resolveCatalogTrack({
    String? catalogKey,
    String? videoId,
    String? localTrackId,
  }) async {
    final normalizedKey = _optionalText(catalogKey);
    final normalizedVideoId = _optionalText(videoId);
    final normalizedLocalId = _optionalText(localTrackId);
    if (normalizedKey == null &&
        normalizedVideoId == null &&
        normalizedLocalId == null) {
      throw ArgumentError('At least one catalog identity is required.');
    }
    final db = await database;
    final rows = normalizedKey != null
        ? await db.query(
            'catalog_tracks',
            where: 'track_key = ?',
            whereArgs: <Object?>[normalizedKey],
            limit: 1,
          )
        : normalizedVideoId != null
        ? await db.query(
            'catalog_tracks',
            where: "provider = 'youtube' AND provider_id = ?",
            whereArgs: <Object?>[normalizedVideoId],
            limit: 1,
          )
        : await db.rawQuery(
            '''
              SELECT ct.*
              FROM local_tracks AS lt
              INNER JOIN catalog_tracks AS ct
                ON ct.track_key = lt.catalog_key
              WHERE lt.id = ?
              LIMIT 1
            ''',
            <Object?>[normalizedLocalId],
          );
    return rows.isEmpty ? null : _catalogTrackFromRow(rows.single);
  }

  /// Links an existing download to every occurrence of the same YouTube video
  /// without changing playlist membership or order. Returns the number of
  /// occurrences whose local-first resolution changed.
  Future<int> linkCatalogDownload({
    required String videoId,
    required String localTrackId,
    DateTime? now,
  }) async {
    final normalizedVideoId = _requiredText(videoId, 'videoId');
    if (_canonicalYouTubeVideoId(normalizedVideoId) == null) {
      throw ArgumentError.value(
        videoId,
        'videoId',
        'Invalid YouTube video ID.',
      );
    }
    final normalizedLocalId = _requiredText(localTrackId, 'localTrackId');
    final timestamp = now ?? _clock();
    final db = await database;
    return db.transaction((transaction) async {
      final localRows = await transaction.query(
        'local_tracks',
        where: 'id = ?',
        whereArgs: <Object?>[normalizedLocalId],
        limit: 1,
      );
      if (localRows.isEmpty) {
        throw StateError('Local track $normalizedLocalId does not exist.');
      }
      final local = localRows.single;
      final durationSeconds = _nullableInt(local['duration_seconds']);
      final track = CatalogTrack.youtube(
        videoId: normalizedVideoId,
        title: local['title']?.toString() ?? '',
        artists: _decodeStringList(local['artists_json']),
        artistBrowseIds: _decodeNullableStringList(
          local['artist_browse_ids_json'],
        ),
        album: local['album']?.toString(),
        duration: durationSeconds == null
            ? null
            : Duration(seconds: durationSeconds),
        thumbnailUrl:
            local['catalog_thumbnail_url']?.toString() ??
            local['thumbnail_url']?.toString(),
        sourceUrl: local['source_url']?.toString(),
      );
      await _upsertCatalogTrack(transaction, track, timestamp);
      await transaction.update(
        'local_tracks',
        <String, Object?>{
          'catalog_key': track.key,
          'source_id': normalizedVideoId,
        },
        where: 'id = ?',
        whereArgs: <Object?>[normalizedLocalId],
      );
      final changedRows = await transaction.rawQuery(
        '''
          SELECT item_id, playlist_id
          FROM playlist_items
          WHERE deleted_at IS NULL AND (
            (
              (remote_video_id = ? OR catalog_key = ?)
              AND (local_track_id IS NULL OR local_track_id <> ?)
            ) OR (
              local_track_id = ? AND catalog_key <> ?
            )
          )
        ''',
        <Object?>[
          normalizedVideoId,
          track.key,
          normalizedLocalId,
          normalizedLocalId,
          track.key,
        ],
      );
      if (changedRows.isEmpty) {
        return 0;
      }
      await transaction.update(
        'playlist_items',
        <String, Object?>{
          'local_track_id': null,
          'updated_at': timestamp.toIso8601String(),
        },
        where: 'local_track_id = ? AND catalog_key <> ?',
        whereArgs: <Object?>[normalizedLocalId, track.key],
      );
      await transaction.update(
        'playlist_items',
        <String, Object?>{
          'catalog_key': track.key,
          'remote_video_id': normalizedVideoId,
          'local_track_id': normalizedLocalId,
          'updated_at': timestamp.toIso8601String(),
        },
        where:
            'deleted_at IS NULL AND '
            '(remote_video_id = ? OR catalog_key = ?)',
        whereArgs: <Object?>[normalizedVideoId, track.key],
      );
      final affectedPlaylistIds = changedRows
          .map((row) => row['playlist_id']!.toString())
          .toSet();
      for (final playlistId in affectedPlaylistIds) {
        final playlist = await _requireCatalogPlaylistRow(
          transaction,
          playlistId,
        );
        await _touchCatalogPlaylist(
          transaction,
          playlistId: playlistId,
          localRevision: _int(playlist['local_revision']) + 1,
          reason: 'download_linked',
          now: timestamp,
        );
      }
      return changedRows.length;
    });
  }

  Future<Playlist> createCatalogPlaylist({
    required String id,
    required String name,
    required DateTime now,
  }) async {
    final db = await database;
    final normalizedId = _requiredText(id, 'id');
    final normalizedName = _requiredText(name, 'name');
    final playlist = Playlist(
      id: normalizedId,
      name: normalizedName,
      trackIds: const <String>[],
      createdAt: now,
      updatedAt: now,
      localRevision: 1,
    );
    await db.insert('playlists', <String, Object?>{
      ...PlaylistModel.fromEntity(playlist).toMap(),
      'entries_migrated': 1,
    }, conflictAlgorithm: ConflictAlgorithm.abort);
    return playlist;
  }

  Future<Playlist> renameCatalogPlaylist({
    required String playlistId,
    required String name,
    required DateTime now,
  }) async {
    final db = await database;
    return db.transaction((transaction) async {
      final current = await _requireCatalogPlaylistRow(transaction, playlistId);
      final nextRevision = _int(current['local_revision']) + 1;
      await transaction.update(
        'playlists',
        <String, Object?>{
          'name': _requiredText(name, 'name'),
          'updated_at': now.toIso8601String(),
          'local_revision': nextRevision,
        },
        where: 'id = ?',
        whereArgs: <Object?>[playlistId],
      );
      await _coalescePlaylistSyncIntents(
        transaction,
        playlistId: playlistId,
        localRevision: nextRevision,
        reason: 'local_rename',
        now: now,
      );
      final updated = <String, Object?>{
        ...current,
        'name': _requiredText(name, 'name'),
        'updated_at': now.toIso8601String(),
        'local_revision': nextRevision,
      };
      return PlaylistModel.fromMap(updated);
    });
  }

  Future<PlaylistEntry> appendCatalogEntry({
    required String playlistId,
    required String entryId,
    required CatalogTrack track,
    required DateTime now,
    String? localTrackId,
    PlaylistEntryOrigin origin = PlaylistEntryOrigin.local,
  }) async {
    final db = await database;
    return db.transaction((transaction) async {
      final playlist = await _requireCatalogPlaylistRow(
        transaction,
        playlistId,
      );
      await _upsertCatalogTrack(transaction, track, now);
      final positionRows = await transaction.rawQuery(
        'SELECT COALESCE(MAX(position), -1) + 1 AS next_position '
        'FROM playlist_items WHERE playlist_id = ? AND deleted_at IS NULL',
        <Object?>[playlistId],
      );
      final position = _int(positionRows.single['next_position']);
      final normalizedLocalId = _optionalText(localTrackId);
      if (normalizedLocalId != null) {
        await transaction.update(
          'local_tracks',
          <String, Object?>{'catalog_key': track.key},
          where: 'id = ?',
          whereArgs: <Object?>[normalizedLocalId],
        );
      }
      final entry = PlaylistEntry(
        id: _requiredText(entryId, 'entryId'),
        playlistId: playlistId,
        track: track,
        localTrackId: normalizedLocalId,
        position: position,
        origin: origin,
        createdAt: now,
        updatedAt: now,
      );
      await transaction.insert(
        'playlist_items',
        _playlistEntryToMap(entry),
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      final nextRevision = _int(playlist['local_revision']) + 1;
      await _touchCatalogPlaylist(
        transaction,
        playlistId: playlistId,
        localRevision: nextRevision,
        reason: 'local_append',
        now: now,
      );
      return entry;
    });
  }

  Future<void> replaceCatalogEntries({
    required String playlistId,
    required List<PlaylistEntry> entries,
    required DateTime now,
    int? expectedRevision,
  }) async {
    final db = await database;
    await db.transaction((transaction) async {
      final playlist = await _requireCatalogPlaylistRow(
        transaction,
        playlistId,
      );
      final actualRevision = _int(playlist['local_revision']);
      if (expectedRevision != null && actualRevision != expectedRevision) {
        throw PlaylistRevisionConflict(
          playlistId: playlistId,
          expected: expectedRevision,
          actual: actualRevision,
        );
      }
      final incomingIds = <String>{};
      for (var position = 0; position < entries.length; position++) {
        final entry = entries[position];
        if (entry.playlistId != playlistId) {
          throw ArgumentError.value(
            entry.playlistId,
            'entries[$position].playlistId',
            'Must match playlistId.',
          );
        }
        if (!incomingIds.add(entry.id)) {
          throw ArgumentError.value(
            entry.id,
            'entries[$position].id',
            'Occurrence IDs must be unique.',
          );
        }
        await _upsertCatalogTrack(transaction, entry.track, now);
        final normalized = entry.copyWith(
          position: position,
          updatedAt: now,
          deletedAt: null,
        );
        await _upsertWithoutDelete(
          transaction,
          table: 'playlist_items',
          primaryKey: 'item_id',
          values: _playlistEntryToMap(normalized),
        );
      }
      final activeRows = await transaction.query(
        'playlist_items',
        columns: const <String>['item_id'],
        where: 'playlist_id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[playlistId],
      );
      for (final row in activeRows) {
        final itemId = row['item_id']!.toString();
        if (!incomingIds.contains(itemId)) {
          await transaction.update(
            'playlist_items',
            <String, Object?>{
              'deleted_at': now.toIso8601String(),
              'updated_at': now.toIso8601String(),
            },
            where: 'item_id = ?',
            whereArgs: <Object?>[itemId],
          );
        }
      }
      await _touchCatalogPlaylist(
        transaction,
        playlistId: playlistId,
        localRevision: actualRevision + 1,
        reason: 'local_replace',
        now: now,
      );
    });
  }

  Future<void> tombstoneCatalogEntry({
    required String playlistId,
    required String entryId,
    required DateTime now,
  }) async {
    final db = await database;
    await db.transaction((transaction) async {
      final playlist = await _requireCatalogPlaylistRow(
        transaction,
        playlistId,
      );
      final changed = await transaction.update(
        'playlist_items',
        <String, Object?>{
          'deleted_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        },
        where: 'playlist_id = ? AND item_id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[playlistId, entryId],
      );
      if (changed == 0) {
        return;
      }
      await _touchCatalogPlaylist(
        transaction,
        playlistId: playlistId,
        localRevision: _int(playlist['local_revision']) + 1,
        reason: 'local_delete_item',
        now: now,
      );
    });
  }

  Future<void> tombstoneCatalogPlaylist({
    required String playlistId,
    required DateTime now,
    bool deleteRemote = false,
    String? remoteAccountKey,
  }) async {
    final normalizedRemoteAccountKey = remoteAccountKey?.trim();
    if (deleteRemote &&
        (normalizedRemoteAccountKey == null ||
            normalizedRemoteAccountKey.isEmpty)) {
      throw ArgumentError.value(
        remoteAccountKey,
        'remoteAccountKey',
        'The active account is required for remote deletion.',
      );
    }
    final db = await database;
    await db.transaction((transaction) async {
      final playlist = await _requireCatalogPlaylistRow(
        transaction,
        playlistId,
      );
      var revision = _int(playlist['local_revision']);
      if (playlist['deleted_at'] == null) {
        revision += 1;
        await transaction.update(
          'playlists',
          <String, Object?>{
            'deleted_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
            'local_revision': revision,
          },
          where: 'id = ?',
          whereArgs: <Object?>[playlistId],
        );
      } else if (!deleteRemote) {
        // A repeated local-only action must never cancel an explicit remote
        // deletion that was already persisted by a previous confirmation.
        return;
      }
      if (deleteRemote) {
        final changedBinding = await transaction.update(
          'ytm_playlist_bindings',
          <String, Object?>{
            'remote_delete_requested_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
          },
          where:
              'playlist_id = ? AND account_key = ? AND '
              'remote_playlist_id IS NOT NULL AND is_editable = 1',
          whereArgs: <Object?>[playlistId, normalizedRemoteAccountKey],
        );
        if (changedBinding != 1) {
          throw StateError(
            'The active account cannot delete this remote playlist.',
          );
        }
        await _coalescePlaylistSyncIntents(
          transaction,
          playlistId: playlistId,
          localRevision: revision,
          reason: 'local_delete_playlist_remote',
          now: now,
          accountKey: normalizedRemoteAccountKey,
        );
      } else {
        // Local-only deletion keeps the binding as an import tombstone. Clear
        // ordinary pending work, but never discard a frozen partial write.
        await transaction.delete(
          'playlist_sync_intents',
          where: "playlist_id = ? AND status NOT IN ('ambiguous', 'conflict')",
          whereArgs: <Object?>[playlistId],
        );
      }
    });
  }

  Future<List<Playlist>> getPlaylists() async {
    final db = await database;
    final rows = await db.query('playlists', orderBy: 'updated_at DESC');
    return rows.map(PlaylistModel.fromMap).toList(growable: false);
  }

  Future<void> savePlaylist(Playlist playlist) async {
    final artworkFileName = playlist.customArtworkFileName;
    if (artworkFileName != null &&
        !Playlist.isValidCustomArtworkFileName(artworkFileName)) {
      throw ArgumentError.value(artworkFileName, 'customArtworkFileName');
    }
    final db = await database;
    final values = PlaylistModel.fromEntity(playlist).toMap();
    await db.transaction(
      (transaction) => portableSqliteUpsert(
        transaction,
        table: 'playlists',
        keyValues: <String, Object?>{'id': values['id']},
        insertValues: values,
        updateValues: (current) {
          final requestedRevision = _int(values['local_revision']);
          final currentRevision = _int(current['local_revision']);
          return <String, Object?>{
            'name': values['name'],
            'track_ids': values['track_ids'],
            'updated_at': values['updated_at'],
            'local_revision': requestedRevision > currentRevision
                ? requestedRevision
                : currentRevision + 1,
            'deleted_at': values['deleted_at'],
            'custom_artwork_file_name': values['custom_artwork_file_name'],
          };
        },
      ),
    );
  }

  /// Artwork is local presentation, so changing it must not reorder playlists,
  /// restart queues or invalidate in-flight remote synchronization revisions.
  Future<Playlist?> setPlaylistArtworkFileName(
    String playlistId,
    String? fileName,
  ) async {
    if (fileName != null && !Playlist.isValidCustomArtworkFileName(fileName)) {
      throw ArgumentError.value(fileName, 'fileName');
    }
    final db = await database;
    return db.transaction((transaction) async {
      final changed = await transaction.update(
        'playlists',
        <String, Object?>{'custom_artwork_file_name': fileName},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[playlistId],
      );
      if (changed == 0) return null;
      final rows = await transaction.query(
        'playlists',
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: <Object?>[playlistId],
        limit: 1,
      );
      return PlaylistModel.fromMap(rows.single);
    });
  }

  Future<void> deletePlaylist(String playlistId) async {
    final db = await database;
    await db.transaction((transaction) async {
      await transaction.update(
        'local_tracks',
        {'last_played_playlist_id': null},
        where: 'last_played_playlist_id = ?',
        whereArgs: [playlistId],
      );
      await transaction.delete(
        'playlists',
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    });
  }

  Future<List<RecommendationSeed>> _recommendationSeeds({
    required DateTime? since,
    required int minListenedMs,
    required int limit,
    required _RecommendationSeedOrder order,
  }) async {
    if (limit <= 0) {
      throw ArgumentError.value(limit, 'limit', 'Must be greater than zero.');
    }
    if (minListenedMs < 0) {
      throw ArgumentError.value(
        minListenedMs,
        'minListenedMs',
        'Must not be negative.',
      );
    }
    final where = <String>['(listened_ms >= ? OR completed = 1)'];
    final arguments = <Object?>[minListenedMs];
    if (since != null) {
      where.add('played_at >= ?');
      arguments.add(since.toUtc().toIso8601String());
    }
    arguments.add(limit);

    final orderBy = switch (order) {
      _RecommendationSeedOrder.top =>
        '''
        preference_signal DESC,
        total_listened_ms DESC,
        completed_count DESC,
        play_count DESC,
        last_played_at DESC,
        track_key ASC
      ''',
      _RecommendationSeedOrder.recent =>
        '''
        last_played_at DESC,
        track_key ASC
      ''',
    };

    final db = await database;
    final rows = await db.rawQuery('''
      WITH filtered AS (
        SELECT *
        FROM playback_events
        WHERE ${where.join(' AND ')}
      ),
      aggregated AS (
        SELECT
          events.track_key AS track_key,
          COUNT(*) AS play_count,
          COALESCE(SUM(events.listened_ms), 0) AS total_listened_ms,
          COALESCE(SUM(events.completed), 0) AS completed_count,
          MAX(events.played_at) AS last_played_at,
          (
            SELECT state.is_favorite
            FROM filtered AS state
            WHERE state.track_key = events.track_key
              AND state.is_favorite IS NOT NULL
            ORDER BY state.played_at DESC, state.session_id DESC
            LIMIT 1
          ) AS seed_is_favorite,
          (
            SELECT state.is_liked
            FROM filtered AS state
            WHERE state.track_key = events.track_key
              AND state.is_liked IS NOT NULL
            ORDER BY state.played_at DESC, state.session_id DESC
            LIMIT 1
          ) AS seed_is_liked
        FROM filtered AS events
        GROUP BY events.track_key
      ),
      ranked AS (
        SELECT
          aggregated.*,
          (CASE WHEN seed_is_favorite = 1 THEN 1 ELSE 0 END) +
          (CASE WHEN seed_is_liked = 1 THEN 1 ELSE 0 END)
            AS preference_signal
        FROM aggregated
      ),
      selected AS (
        SELECT *
        FROM ranked
        ORDER BY $orderBy
        LIMIT ?
      )
      SELECT
        latest.track_key AS track_key,
        latest.track_id AS track_id,
        latest.video_id AS video_id,
        latest.title AS title,
        latest.artists_json AS artists_json,
        latest.artist_browse_ids_json AS artist_browse_ids_json,
        latest.album AS album,
        latest.thumbnail_url AS thumbnail_url,
        latest.duration_ms AS duration_ms,
        latest.source AS source,
        selected.play_count AS play_count,
        selected.total_listened_ms AS total_listened_ms,
        selected.completed_count AS completed_count,
        selected.last_played_at AS last_played_at,
        selected.seed_is_favorite AS seed_is_favorite,
        selected.seed_is_liked AS seed_is_liked,
        selected.preference_signal AS preference_signal
      FROM selected
      JOIN filtered AS latest
        ON latest.session_id = (
          SELECT candidate.session_id
          FROM filtered AS candidate
          WHERE candidate.track_key = selected.track_key
          ORDER BY candidate.played_at DESC, candidate.session_id DESC
          LIMIT 1
        )
      ORDER BY $orderBy
    ''', arguments);
    return List<RecommendationSeed>.unmodifiable(
      rows.map(_recommendationSeedFromAggregatedRow),
    );
  }

  Future<void> _prunePlaybackEventsIfDue({required bool inserted}) async {
    if (!inserted) {
      return;
    }
    _newEventsSinceAutomaticPrune += 1;
    final shouldPrune =
        !_hasRunAutomaticPrune ||
        _newEventsSinceAutomaticPrune >=
            playbackEventRetentionPolicy.pruneEveryWrites;
    if (!shouldPrune) {
      return;
    }

    final existing = _automaticPruneFuture;
    if (existing != null) {
      await existing;
      return;
    }
    _hasRunAutomaticPrune = true;
    _newEventsSinceAutomaticPrune = 0;
    final pruning = prunePlaybackEvents();
    _automaticPruneFuture = pruning;
    try {
      await pruning;
    } catch (_) {
      _hasRunAutomaticPrune = false;
      rethrow;
    } finally {
      if (identical(_automaticPruneFuture, pruning)) {
        _automaticPruneFuture = null;
      }
    }
  }

  Future<Map<String, Object?>> _requireCatalogPlaylistRow(
    DatabaseExecutor db,
    String playlistId,
  ) async {
    final rows = await db.query(
      'playlists',
      where: 'id = ?',
      whereArgs: <Object?>[playlistId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Playlist $playlistId does not exist.');
    }
    return rows.single;
  }

  Future<void> _touchCatalogPlaylist(
    Transaction db, {
    required String playlistId,
    required int localRevision,
    required String reason,
    required DateTime now,
  }) async {
    final activeRows = await db.query(
      'playlist_items',
      columns: const <String>['local_track_id'],
      where: 'playlist_id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[playlistId],
      orderBy: 'position ASC, item_id ASC',
    );
    final legacyTrackIds = activeRows
        .map((row) => row['local_track_id']?.toString())
        .whereType<String>()
        .toList(growable: false);
    await db.update(
      'playlists',
      <String, Object?>{
        'track_ids': jsonEncode(legacyTrackIds),
        'updated_at': now.toIso8601String(),
        'local_revision': localRevision,
        'entries_migrated': 1,
      },
      where: 'id = ?',
      whereArgs: <Object?>[playlistId],
    );
    await _coalescePlaylistSyncIntents(
      db,
      playlistId: playlistId,
      localRevision: localRevision,
      reason: reason,
      now: now,
    );
  }

  Future<void> _coalescePlaylistSyncIntents(
    Transaction db, {
    required String playlistId,
    required int localRevision,
    required String reason,
    required DateTime now,
    String? accountKey,
  }) async {
    final bindings = await db.query(
      'ytm_playlist_bindings',
      columns: const <String>['account_key'],
      where: accountKey == null
          ? 'playlist_id = ?'
          : 'playlist_id = ? AND account_key = ?',
      whereArgs: <Object?>[playlistId, ?accountKey],
    );
    final timestamp = now.toIso8601String();
    for (final binding in bindings) {
      final bindingAccountKey = binding['account_key'];
      final insertValues = <String, Object?>{
        'account_key': bindingAccountKey,
        'playlist_id': playlistId,
        'requested_local_revision': localRevision,
        'reason': reason,
        'status': 'pending',
        'attempt_count': 0,
        'created_at': timestamp,
        'updated_at': timestamp,
      };
      await portableSqliteUpsert(
        db,
        table: 'playlist_sync_intents',
        keyValues: <String, Object?>{
          'account_key': bindingAccountKey,
          'playlist_id': playlistId,
        },
        insertValues: insertValues,
        updateValues: (current) {
          final status = current['status']?.toString();
          final isFrozen = status == 'ambiguous' || status == 'conflict';
          if (isFrozen) {
            return const <String, Object?>{};
          }
          return <String, Object?>{
            'requested_local_revision': localRevision,
            'reason': reason,
            'status': 'pending',
            'desired_snapshot_json': null,
            'desired_snapshot_hash': null,
            'mutation_token': null,
            'attempt_count': 0,
            'next_attempt_at': null,
            'last_error': null,
            'updated_at': timestamp,
          };
        },
      );
    }
  }

  Future<void> _upsertCatalogTrack(
    Transaction db,
    CatalogTrack track,
    DateTime now,
  ) async {
    final values = <String, Object?>{
      'track_key': track.key,
      'provider': track.provider.name,
      'provider_id': track.providerId,
      'title': track.title,
      'artists_json': jsonEncode(track.artists),
      'artist_browse_ids_json': jsonEncode(track.artistBrowseIds),
      'album': track.album,
      'duration_ms': track.duration?.inMilliseconds,
      'thumbnail_url': track.thumbnailUrl,
      'source_url': track.sourceUrl,
      'metadata_source': track.provider.name,
      'metadata_updated_at': now.toIso8601String(),
    };
    await portableSqliteUpsert(
      db,
      table: 'catalog_tracks',
      keyValues: <String, Object?>{'track_key': track.key},
      insertValues: values,
      updateValues: (current) => <String, Object?>{
        'title': values['title'],
        'artists_json': values['artists_json'],
        'artist_browse_ids_json': values['artist_browse_ids_json'],
        'album': values['album'] ?? current['album'],
        'duration_ms': values['duration_ms'] ?? current['duration_ms'],
        'thumbnail_url': values['thumbnail_url'] ?? current['thumbnail_url'],
        'source_url': values['source_url'] ?? current['source_url'],
        'metadata_source': values['metadata_source'],
        'metadata_updated_at': values['metadata_updated_at'],
      },
    );
  }

  Future<List<EchoMemory>> getEchoMemories() async {
    final db = await database;
    final rows = await db.query(
      'echo_memories',
      orderBy: 'memory_date DESC, updated_at DESC',
    );
    return List<EchoMemory>.unmodifiable(rows.map(EchoMemory.fromDbMap));
  }

  Future<void> upsertEchoMemory(EchoMemory memory) async {
    final db = await database;
    await db.insert(
      'echo_memories',
      memory.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteEchoMemory(String id) async {
    final db = await database;
    await db.delete('echo_memories', where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// Returns chronological playback history rows used by Máquina del Tiempo.
  Future<List<PlaybackEvent>> getPlaybackEventsForTimeMachine({
    int limit = 10000,
  }) async {
    final db = await database;
    final rows = await db.query(
      'playback_events',
      orderBy: 'played_at DESC, session_id DESC',
      limit: limit,
    );
    return List<PlaybackEvent>.unmodifiable(
      rows.map((row) {
        final artistsRaw = row['artists_json']?.toString() ?? '[]';
        final browseIdsRaw = row['artist_browse_ids_json']?.toString() ?? '[]';
        List<String> artists = const <String>[];
        List<String?> browseIds = const <String?>[];
        try {
          final parsed = jsonDecode(artistsRaw);
          if (parsed is List) {
            artists = parsed
                .map((e) => e?.toString().trim() ?? '')
                .where((e) => e.isNotEmpty)
                .toList(growable: false);
          }
        } catch (error) {
      if (kDebugMode) debugPrint('[local_database_service] ignored: $error');
    }
        try {
          final parsed = jsonDecode(browseIdsRaw);
          if (parsed is List) {
            browseIds = parsed
                .map((e) => e?.toString())
                .toList(growable: false);
          }
        } catch (error) {
      if (kDebugMode) debugPrint('[local_database_service] ignored: $error');
    }
        final sourceName = row['source']?.toString() ?? '';
        final source = PlaybackEventSource.values.firstWhere(
          (candidate) => candidate.name == sourceName,
          orElse: () => PlaybackEventSource.unknown,
        );
        final now = DateTime.now().toUtc();
        return PlaybackEvent(
          sessionId: row['session_id']?.toString() ?? '',
          trackId: row['track_id']?.toString() ?? '',
          videoId: row['video_id']?.toString(),
          title: row['title']?.toString() ?? '',
          artists: artists,
          artistBrowseIds: browseIds,
          album: row['album']?.toString(),
          thumbnailUrl: row['thumbnail_url']?.toString(),
          durationMs: (row['duration_ms'] as num?)?.toInt(),
          source: source,
          startedAt:
              DateTime.tryParse(row['started_at']?.toString() ?? '') ?? now,
          playedAt:
              DateTime.tryParse(row['played_at']?.toString() ?? '') ?? now,
          listenedMs: (row['listened_ms'] as num?)?.toInt() ?? 0,
          completed: (row['completed'] as num?)?.toInt() == 1,
          isFavorite: row['is_favorite'] == null
              ? null
              : (row['is_favorite'] as num?)?.toInt() == 1,
          isLiked: row['is_liked'] == null
              ? null
              : (row['is_liked'] as num?)?.toInt() == 1,
        );
      }),
    );
  }

}

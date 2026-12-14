part of 'local_database_service.dart';

extension _LocalDatabaseSchemaAndMaintenance on LocalDatabaseService {
  Future<Database> _open() async {
    _configureDatabaseFactory();

    final dbPath = await databasePath();

    return openDatabase(
      dbPath,
      version: AppConstants.databaseVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE local_tracks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            file_path TEXT NOT NULL,
            source_url TEXT,
            thumbnail_url TEXT,
            catalog_thumbnail_url TEXT,
            thumbnail_path TEXT,
            duration_seconds INTEGER,
            album TEXT,
            artists_json TEXT NOT NULL DEFAULT '[]',
            artist_browse_ids_json TEXT NOT NULL DEFAULT '[]',
            metadata_source TEXT NOT NULL DEFAULT 'youtube',
            source_id TEXT,
            catalog_key TEXT,
            added_at TEXT NOT NULL,
            last_played_at TEXT,
            last_played_playlist_id TEXT,
            audio_format_json TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE playlists (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            track_ids TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            local_revision INTEGER NOT NULL DEFAULT 0,
            deleted_at TEXT,
            custom_artwork_file_name TEXT,
            entries_migrated INTEGER NOT NULL DEFAULT 1
          )
        ''');
        await _createRecommendationTables(db);
        await _createPlaylistSyncTables(db);
        await _createLibraryTrackOrderTable(db);
        await _createEchoMemoriesTable(db);
        await _createIndexes(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'thumbnail_path',
            definition: 'TEXT',
          );
        }
        if (oldVersion < 4) {
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'last_played_playlist_id',
            definition: 'TEXT',
          );
        }
        if (oldVersion < 5) {
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'album',
            definition: 'TEXT',
          );
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'artists_json',
            definition: "TEXT NOT NULL DEFAULT '[]'",
          );
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'metadata_source',
            definition: "TEXT NOT NULL DEFAULT 'youtube'",
          );
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'source_id',
            definition: 'TEXT',
          );
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'catalog_thumbnail_url',
            definition: 'TEXT',
          );
          await _backfillLocalTrackSourceIds(db);
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_local_tracks_source_id '
            'ON local_tracks(source_id)',
          );
        }
        if (oldVersion < 6) {
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'artist_browse_ids_json',
            definition: "TEXT NOT NULL DEFAULT '[]'",
          );
          await _createRecommendationTables(db);
        }
        // All required columns/tables exist at this point. Version 7 replaces
        // the previous two-column playback indexes with deterministic indexes
        // that also cover the session tie-break used by retention and seeds.
        if (oldVersion < 7) {
          await db.execute(
            'DROP INDEX IF EXISTS idx_playback_events_track_key_played_at',
          );
          await db.execute(
            'DROP INDEX IF EXISTS idx_playback_events_played_at',
          );
        }
        if (oldVersion < 8) {
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'catalog_key',
            definition: 'TEXT',
          );
          await _addColumnIfMissing(
            db,
            table: 'playlists',
            column: 'local_revision',
            definition: 'INTEGER NOT NULL DEFAULT 0',
          );
          await _addColumnIfMissing(
            db,
            table: 'playlists',
            column: 'deleted_at',
            definition: 'TEXT',
          );
          await _addColumnIfMissing(
            db,
            table: 'playlists',
            column: 'entries_migrated',
            definition: 'INTEGER NOT NULL DEFAULT 0',
          );
          await _createPlaylistSyncTables(db);
          await _backfillCatalogPlaylistData(db);
          await _createIndexes(db);
        }
        if (oldVersion < 9) {
          await _createLibraryTrackOrderTable(db);
        }
        if (oldVersion < 10) {
          await _addColumnIfMissing(
            db,
            table: 'playlists',
            column: 'custom_artwork_file_name',
            definition: 'TEXT',
          );
        }
        if (oldVersion < 11) {
          await _addColumnIfMissing(
            db,
            table: 'local_tracks',
            column: 'audio_format_json',
            definition: 'TEXT',
          );
        }
        if (oldVersion < 12) {
          await _createEchoMemoriesTable(db);
          await _createIndexes(db);
        }
      },
      onOpen: _repairAndValidateCurrentSchema,
    );
  }

  void _configureDatabaseFactory() {
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }

  Future<void> _repairAndValidateCurrentSchema(Database db) async {
    final tables = await _tableNames(db);
    if (!tables.containsAll(const <String>{'local_tracks', 'playlists'})) {
      throw const FormatException(
        'La base de datos activa no contiene la biblioteca requerida.',
      );
    }

    final localColumns = await _tableColumns(db, 'local_tracks');
    const additiveColumns = <String, String>{
      'thumbnail_path': 'TEXT',
      'last_played_playlist_id': 'TEXT',
      'album': 'TEXT',
      'artists_json': "TEXT NOT NULL DEFAULT '[]'",
      'metadata_source': "TEXT NOT NULL DEFAULT 'youtube'",
      'source_id': 'TEXT',
      'catalog_thumbnail_url': 'TEXT',
      'artist_browse_ids_json': "TEXT NOT NULL DEFAULT '[]'",
      'catalog_key': 'TEXT',
      'audio_format_json': 'TEXT',
    };
    for (final column in additiveColumns.entries) {
      if (localColumns.add(column.key)) {
        await db.execute(
          'ALTER TABLE local_tracks ADD COLUMN ${column.key} ${column.value}',
        );
      }
    }

    await _backfillLocalTrackSourceIds(db);

    final playlistColumns = await _tableColumns(db, 'playlists');
    const additivePlaylistColumns = <String, String>{
      'local_revision': 'INTEGER NOT NULL DEFAULT 0',
      'deleted_at': 'TEXT',
      'entries_migrated': 'INTEGER NOT NULL DEFAULT 0',
      'custom_artwork_file_name': 'TEXT',
    };
    for (final column in additivePlaylistColumns.entries) {
      if (playlistColumns.add(column.key)) {
        await db.execute(
          'ALTER TABLE playlists ADD COLUMN ${column.key} ${column.value}',
        );
      }
    }

    await _createRecommendationTables(db);
    await _createPlaylistSyncTables(db);
    final syncConflictColumns = await _tableColumns(
      db,
      'playlist_sync_conflicts',
    );
    if (syncConflictColumns.add('message')) {
      await db.execute(
        'ALTER TABLE playlist_sync_conflicts ADD COLUMN message TEXT',
      );
    }
    final playlistItemColumns = await _tableColumns(db, 'playlist_items');
    for (final column in const <String>{
      'remote_video_id',
      'remote_set_video_id',
    }) {
      if (playlistItemColumns.add(column)) {
        await db.execute('ALTER TABLE playlist_items ADD COLUMN $column TEXT');
      }
    }
    await _backfillCatalogPlaylistData(db);
    await _createLibraryTrackOrderTable(db);
    await _createEchoMemoriesTable(db);
    await _migrateLegacyFavoritesId(db);
    await _validateSchemaForVersion(db, AppConstants.databaseVersion);
    await _repairIndexes(db);
  }

  Future<void> _migrateLegacyFavoritesId(Database db) async {
    const targetId = Playlist.favoritesId;
    final legacyRows = await db.rawQuery(
      "SELECT id FROM playlists WHERE id != ? AND id LIKE '%:favorites'",
      <Object?>[targetId],
    );
    if (legacyRows.isEmpty) return;

    final fkRows = await db.rawQuery('PRAGMA foreign_keys');
    final fkWasOn =
        fkRows.isNotEmpty && (fkRows.first.values.first as num?)?.toInt() == 1;
    if (fkWasOn) {
      await db.execute('PRAGMA foreign_keys = OFF');
    }
    try {
      await db.transaction((txn) async {
        final hasTarget = (await txn.rawQuery(
          'SELECT 1 FROM playlists WHERE id = ? LIMIT 1',
          <Object?>[targetId],
        )).isNotEmpty;
        for (final row in legacyRows) {
          final oldId = row['id'] as String?;
          if (oldId == null || oldId.isEmpty || oldId == targetId) continue;
          if (!hasTarget) {
            await txn.execute(
              'UPDATE playlists SET id = ? WHERE id = ?',
              <Object?>[targetId, oldId],
            );
          } else {
            await txn.execute('DELETE FROM playlists WHERE id = ?', <Object?>[
              oldId,
            ]);
          }
          await txn.execute(
            'UPDATE playlist_items SET playlist_id = ? WHERE playlist_id = ?',
            <Object?>[targetId, oldId],
          );
          await txn.execute(
            'UPDATE OR IGNORE ytm_playlist_bindings SET playlist_id = ? WHERE playlist_id = ?',
            <Object?>[targetId, oldId],
          );
          await txn.execute(
            'DELETE FROM ytm_playlist_bindings WHERE playlist_id = ?',
            <Object?>[oldId],
          );
          await txn.execute(
            'UPDATE OR IGNORE ytm_playlist_base_items SET playlist_id = ? WHERE playlist_id = ?',
            <Object?>[targetId, oldId],
          );
          await txn.execute(
            'DELETE FROM ytm_playlist_base_items WHERE playlist_id = ?',
            <Object?>[oldId],
          );
          await txn.execute(
            'UPDATE OR IGNORE playlist_sync_intents SET playlist_id = ? WHERE playlist_id = ?',
            <Object?>[targetId, oldId],
          );
          await txn.execute(
            'DELETE FROM playlist_sync_intents WHERE playlist_id = ?',
            <Object?>[oldId],
          );
          await txn.execute(
            'UPDATE playlist_sync_conflicts SET playlist_id = ? WHERE playlist_id = ?',
            <Object?>[targetId, oldId],
          );
          await txn.execute(
            'UPDATE local_tracks SET last_played_playlist_id = ? WHERE last_played_playlist_id = ?',
            <Object?>[targetId, oldId],
          );
        }
      });
    } finally {
      if (fkWasOn) {
        await db.execute('PRAGMA foreign_keys = ON');
      }
    }
  }

  Future<void> _validateSchemaForVersion(
    DatabaseExecutor db,
    int version,
  ) async {
    final tables = await _tableNames(db);
    if (!tables.containsAll(const <String>{'local_tracks', 'playlists'})) {
      throw const FormatException(
        'La base de datos no contiene las tablas de biblioteca requeridas.',
      );
    }
    if (version >= 9 && !tables.contains('library_track_order')) {
      throw const FormatException(
        'La base de datos no contiene el orden de la biblioteca requerido.',
      );
    }

    final requiredLocalColumns = <String>{
      'id',
      'title',
      'artist',
      'file_path',
      'source_url',
      'thumbnail_url',
      'duration_seconds',
      'added_at',
      'last_played_at',
      if (version >= 2) 'thumbnail_path',
      if (version >= 4) 'last_played_playlist_id',
      if (version >= 5) ...<String>{
        'album',
        'artists_json',
        'metadata_source',
        'source_id',
        'catalog_thumbnail_url',
      },
      if (version >= 6) 'artist_browse_ids_json',
      if (version >= 8) 'catalog_key',
      if (version >= 11) 'audio_format_json',
    };
    await _requireTableColumns(
      db,
      table: 'local_tracks',
      requiredColumns: requiredLocalColumns,
    );
    await _requirePrimaryKey(db, table: 'local_tracks', columns: const ['id']);
    await _requireTableColumns(
      db,
      table: 'playlists',
      requiredColumns: <String>{
        'id',
        'name',
        'track_ids',
        'created_at',
        'updated_at',
        if (version >= 8) ...<String>{
          'local_revision',
          'deleted_at',
          'entries_migrated',
        },
        if (version >= 10) 'custom_artwork_file_name',
      },
    );
    await _requirePrimaryKey(db, table: 'playlists', columns: const ['id']);

    if (version < 6) {
      return;
    }
    const recommendationColumns = <String, Set<String>>{
      'playback_events': <String>{
        'session_id',
        'track_key',
        'track_id',
        'video_id',
        'title',
        'artists_json',
        'artist_browse_ids_json',
        'album',
        'thumbnail_url',
        'duration_ms',
        'source',
        'started_at',
        'played_at',
        'listened_ms',
        'completed',
        'is_favorite',
        'is_liked',
      },
      'related_track_candidates': <String>{
        'seed_key',
        'candidate_key',
        'track_id',
        'video_id',
        'title',
        'artists_json',
        'artist_browse_ids_json',
        'album',
        'thumbnail_url',
        'duration_ms',
        'rank',
        'fetched_at',
      },
      'recommendation_feed_cache': <String>{
        'feed_key',
        'payload_json',
        'generated_at',
        'expires_at',
      },
    };
    for (final entry in recommendationColumns.entries) {
      if (!tables.contains(entry.key)) {
        throw FormatException(
          'La base de datos no contiene la tabla ${entry.key}.',
        );
      }
      await _requireTableColumns(
        db,
        table: entry.key,
        requiredColumns: entry.value,
      );
    }
    await _requirePrimaryKey(
      db,
      table: 'playback_events',
      columns: const ['session_id'],
    );
    await _requirePrimaryKey(
      db,
      table: 'related_track_candidates',
      columns: const ['seed_key', 'candidate_key'],
    );
    await _requirePrimaryKey(
      db,
      table: 'recommendation_feed_cache',
      columns: const ['feed_key'],
    );

    if (version < 8) {
      return;
    }
    const syncColumns = <String, Set<String>>{
      'catalog_tracks': <String>{
        'track_key',
        'provider',
        'provider_id',
        'title',
        'artists_json',
        'artist_browse_ids_json',
        'album',
        'duration_ms',
        'thumbnail_url',
        'source_url',
        'metadata_source',
        'metadata_updated_at',
      },
      'playlist_items': <String>{
        'item_id',
        'playlist_id',
        'catalog_key',
        'local_track_id',
        'remote_video_id',
        'remote_set_video_id',
        'position',
        'origin',
        'created_at',
        'updated_at',
        'deleted_at',
      },
      'ytm_playlist_bindings': <String>{
        'account_key',
        'playlist_id',
        'remote_playlist_id',
        'remote_browse_id',
        'sync_mode',
        'is_editable',
        'privacy',
        'base_title',
        'base_snapshot_hash',
        'remote_revision',
        'local_revision_at_base',
        'last_synced_at',
        'last_remote_seen_at',
        'remote_delete_requested_at',
        'created_at',
        'updated_at',
      },
      'ytm_playlist_base_items': <String>{
        'account_key',
        'playlist_id',
        'ordinal',
        'local_item_id',
        'video_id',
        'set_video_id',
      },
      'playlist_sync_intents': <String>{
        'account_key',
        'playlist_id',
        'requested_local_revision',
        'reason',
        'status',
        'desired_snapshot_json',
        'desired_snapshot_hash',
        'mutation_token',
        'attempt_count',
        'next_attempt_at',
        'last_error',
        'created_at',
        'updated_at',
      },
      'playlist_sync_conflicts': <String>{
        'conflict_id',
        'account_key',
        'playlist_id',
        'kind',
        'base_snapshot_json',
        'local_snapshot_json',
        'remote_snapshot_json',
        'detected_at',
        'resolved_at',
        'resolution',
      },
    };
    for (final entry in syncColumns.entries) {
      if (!tables.contains(entry.key)) {
        throw FormatException(
          'La base de datos no contiene la tabla ${entry.key}.',
        );
      }
      await _requireTableColumns(
        db,
        table: entry.key,
        requiredColumns: entry.value,
      );
    }
    await _requirePrimaryKey(
      db,
      table: 'catalog_tracks',
      columns: const <String>['track_key'],
    );
    await _requirePrimaryKey(
      db,
      table: 'playlist_items',
      columns: const <String>['item_id'],
    );
    await _requirePrimaryKey(
      db,
      table: 'ytm_playlist_bindings',
      columns: const <String>['account_key', 'playlist_id'],
    );
    await _requirePrimaryKey(
      db,
      table: 'ytm_playlist_base_items',
      columns: const <String>['account_key', 'playlist_id', 'ordinal'],
    );
    await _requirePrimaryKey(
      db,
      table: 'playlist_sync_intents',
      columns: const <String>['account_key', 'playlist_id'],
    );
    await _requirePrimaryKey(
      db,
      table: 'playlist_sync_conflicts',
      columns: const <String>['conflict_id'],
    );
    if (version >= 12) {
      if (!tables.contains('echo_memories')) {
        throw const FormatException(
          'La base de datos no contiene la tabla echo_memories.',
        );
      }
      await _requireTableColumns(
        db,
        table: 'echo_memories',
        requiredColumns: const <String>{
          'id',
          'track_key',
          'title_artist_key',
          'track_title',
          'track_artist',
          'track_thumbnail_url',
          'note',
          'memory_date',
          'photo_file_name',
          'show_on_playback',
          'created_at',
          'updated_at',
        },
      );
      await _requirePrimaryKey(
        db,
        table: 'echo_memories',
        columns: const <String>['id'],
      );
    }
  }

  Future<Set<String>> _tableNames(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
  }

  Future<Set<String>> _tableColumns(DatabaseExecutor db, String table) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();
  }

  Future<void> _addColumnIfMissing(
    DatabaseExecutor db, {
    required String table,
    required String column,
    required String definition,
  }) async {
    final columns = await _tableColumns(db, table);
    if (columns.contains(column)) {
      return;
    }
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  Future<void> _requireTableColumns(
    DatabaseExecutor db, {
    required String table,
    required Set<String> requiredColumns,
  }) async {
    final columns = await _tableColumns(db, table);
    final missing = requiredColumns.difference(columns);
    if (missing.isNotEmpty) {
      throw FormatException(
        'La tabla $table no contiene las columnas requeridas: '
        '${missing.join(', ')}.',
      );
    }
  }

  Future<void> _requirePrimaryKey(
    DatabaseExecutor db, {
    required String table,
    required List<String> columns,
  }) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    final actual = <int, String>{};
    for (final row in rows) {
      final position = _nullableInt(row['pk']) ?? 0;
      final name = row['name']?.toString();
      if (position > 0 && name != null) {
        actual[position] = name;
      }
    }
    final ordered = <String>[];
    for (var position = 1; position <= actual.length; position++) {
      final name = actual[position];
      if (name != null) {
        ordered.add(name);
      }
    }
    if (!_sameOrderedValues(ordered, columns)) {
      throw FormatException(
        'La tabla $table no tiene la clave primaria requerida.',
      );
    }
  }

  Future<void> _backfillLocalTrackSourceIds(DatabaseExecutor db) async {
    final rows = await db.query(
      'local_tracks',
      columns: const <String>['id', 'source_url'],
      where:
          "(source_id IS NULL OR TRIM(source_id) = '') "
          'AND source_url IS NOT NULL',
    );
    if (rows.isEmpty) {
      return;
    }

    const codec = InutilTrackLinkCodec();
    final batch = db.batch();
    var updates = 0;
    for (final row in rows) {
      final sourceUrl = row['source_url']?.toString();
      if (sourceUrl == null) {
        continue;
      }
      final videoId = codec.extractVideoId(sourceUrl);
      if (videoId == null) {
        continue;
      }
      batch.update(
        'local_tracks',
        <String, Object?>{'source_id': videoId},
        where: "id = ? AND (source_id IS NULL OR TRIM(source_id) = '')",
        whereArgs: <Object?>[row['id']],
      );
      updates += 1;
    }
    if (updates > 0) {
      await batch.commit(noResult: true);
    }
  }

  Future<void> _createPlaylistSyncTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS catalog_tracks (
        track_key TEXT PRIMARY KEY,
        provider TEXT NOT NULL,
        provider_id TEXT NOT NULL,
        title TEXT NOT NULL,
        artists_json TEXT NOT NULL DEFAULT '[]',
        artist_browse_ids_json TEXT NOT NULL DEFAULT '[]',
        album TEXT,
        duration_ms INTEGER,
        thumbnail_url TEXT,
        source_url TEXT,
        metadata_source TEXT NOT NULL DEFAULT 'local',
        metadata_updated_at TEXT NOT NULL,
        UNIQUE (provider, provider_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_items (
        item_id TEXT PRIMARY KEY,
        playlist_id TEXT NOT NULL,
        catalog_key TEXT NOT NULL,
        local_track_id TEXT,
        remote_video_id TEXT,
        remote_set_video_id TEXT,
        position INTEGER NOT NULL CHECK (position >= 0),
        origin TEXT NOT NULL DEFAULT 'local',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE,
        FOREIGN KEY (catalog_key) REFERENCES catalog_tracks(track_key),
        FOREIGN KEY (local_track_id) REFERENCES local_tracks(id)
          ON DELETE SET NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ytm_playlist_bindings (
        account_key TEXT NOT NULL,
        playlist_id TEXT NOT NULL,
        remote_playlist_id TEXT,
        remote_browse_id TEXT,
        sync_mode TEXT NOT NULL DEFAULT 'manual',
        is_editable INTEGER NOT NULL DEFAULT 1 CHECK (is_editable IN (0, 1)),
        privacy TEXT,
        base_title TEXT,
        base_snapshot_hash TEXT,
        remote_revision TEXT,
        local_revision_at_base INTEGER NOT NULL DEFAULT 0,
        last_synced_at TEXT,
        last_remote_seen_at TEXT,
        remote_delete_requested_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (account_key, playlist_id),
        UNIQUE (account_key, remote_playlist_id),
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ytm_playlist_base_items (
        account_key TEXT NOT NULL,
        playlist_id TEXT NOT NULL,
        ordinal INTEGER NOT NULL CHECK (ordinal >= 0),
        local_item_id TEXT,
        video_id TEXT,
        set_video_id TEXT,
        PRIMARY KEY (account_key, playlist_id, ordinal),
        FOREIGN KEY (account_key, playlist_id)
          REFERENCES ytm_playlist_bindings(account_key, playlist_id)
          ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_sync_intents (
        account_key TEXT NOT NULL,
        playlist_id TEXT NOT NULL,
        requested_local_revision INTEGER NOT NULL,
        reason TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        desired_snapshot_json TEXT,
        desired_snapshot_hash TEXT,
        mutation_token TEXT,
        attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
        next_attempt_at TEXT,
        last_error TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (account_key, playlist_id),
        FOREIGN KEY (account_key, playlist_id)
          REFERENCES ytm_playlist_bindings(account_key, playlist_id)
          ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_sync_conflicts (
        conflict_id TEXT PRIMARY KEY,
        account_key TEXT NOT NULL,
        playlist_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        message TEXT,
        base_snapshot_json TEXT,
        local_snapshot_json TEXT NOT NULL,
        remote_snapshot_json TEXT,
        detected_at TEXT NOT NULL,
        resolved_at TEXT,
        resolution TEXT,
        FOREIGN KEY (account_key, playlist_id)
          REFERENCES ytm_playlist_bindings(account_key, playlist_id)
          ON DELETE CASCADE
      )
    ''');
  }

  Future<void> _createLibraryTrackOrderTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS library_track_order (
        track_id TEXT PRIMARY KEY,
        position INTEGER NOT NULL CHECK (position >= 0),
        FOREIGN KEY (track_id) REFERENCES local_tracks(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_library_track_order_position '
      'ON library_track_order(position)',
    );
  }

  /// Converts the legacy JSON memberships exactly once. Item identifiers are
  /// deterministic so an interrupted repair can safely be run again.
  Future<void> _backfillCatalogPlaylistData(DatabaseExecutor db) async {
    final localRows = await db.query('local_tracks');
    final catalogKeyByLocalId = <String, String>{};
    for (final row in localRows) {
      final localId = row['id']?.toString();
      if (localId == null || localId.isEmpty) {
        continue;
      }
      final videoId = _canonicalYouTubeVideoId(row['source_id']);
      final provider = videoId == null ? 'local' : 'youtube';
      final providerId = videoId ?? localId;
      final catalogKey = '$provider:$providerId';
      catalogKeyByLocalId[localId] = catalogKey;
      await db.rawInsert(
        '''
          INSERT INTO catalog_tracks (
            track_key, provider, provider_id, title, artists_json,
            artist_browse_ids_json, album, duration_ms, thumbnail_url,
            source_url, metadata_source, metadata_updated_at
          )
          SELECT ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?
          WHERE NOT EXISTS (
            SELECT 1 FROM catalog_tracks WHERE track_key = ?
          )
        ''',
        <Object?>[
          catalogKey,
          provider,
          providerId,
          row['title']?.toString() ?? '',
          row['artists_json']?.toString() ?? '[]',
          row['artist_browse_ids_json']?.toString() ?? '[]',
          row['album'],
          _nullableInt(row['duration_seconds']) == null
              ? null
              : _nullableInt(row['duration_seconds'])! * 1000,
          row['catalog_thumbnail_url'] ?? row['thumbnail_url'],
          row['source_url'],
          row['metadata_source']?.toString() ?? 'local',
          row['added_at']?.toString() ?? DateTime.now().toIso8601String(),
          catalogKey,
        ],
      );
      await db.update(
        'local_tracks',
        <String, Object?>{'catalog_key': catalogKey},
        where: 'id = ? AND (catalog_key IS NULL OR catalog_key <> ?)',
        whereArgs: <Object?>[localId, catalogKey],
      );
    }

    final playlistRows = await db.query(
      'playlists',
      where: 'entries_migrated = 0',
    );
    for (final playlistRow in playlistRows) {
      final playlistId = playlistRow['id']?.toString();
      if (playlistId == null || playlistId.isEmpty) {
        continue;
      }
      final trackIds = _decodeLegacyPlaylistTrackIds(playlistRow['track_ids']);
      final createdAt =
          playlistRow['created_at']?.toString() ??
          DateTime.now().toIso8601String();
      final updatedAt = playlistRow['updated_at']?.toString() ?? createdAt;
      for (var position = 0; position < trackIds.length; position++) {
        final localId = trackIds[position];
        var catalogKey = catalogKeyByLocalId[localId];
        if (catalogKey == null) {
          final encodedId = base64Url.encode(utf8.encode(localId));
          catalogKey = 'legacy:$encodedId';
          await db.rawInsert(
            '''
              INSERT INTO catalog_tracks (
                track_key, provider, provider_id, title, artists_json,
                artist_browse_ids_json, metadata_source, metadata_updated_at
              )
              SELECT ?, 'legacy', ?, ?, '[]', '[]', 'legacy', ?
              WHERE NOT EXISTS (
                SELECT 1 FROM catalog_tracks WHERE track_key = ?
              )
            ''',
            <Object?>[catalogKey, localId, localId, updatedAt, catalogKey],
          );
        }
        final encodedPlaylistId = base64Url.encode(utf8.encode(playlistId));
        final itemId = 'legacy:$encodedPlaylistId:$position';
        await db.rawInsert(
          '''
            INSERT INTO playlist_items (
              item_id, playlist_id, catalog_key, local_track_id,
              remote_video_id, position, origin, created_at, updated_at
            )
            SELECT ?, ?, ?, ?, ?, ?, 'legacy', ?, ?
            WHERE NOT EXISTS (
              SELECT 1 FROM playlist_items WHERE item_id = ?
            )
          ''',
          <Object?>[
            itemId,
            playlistId,
            catalogKey,
            catalogKeyByLocalId.containsKey(localId) ? localId : null,
            catalogKey.startsWith('youtube:')
                ? catalogKey.substring('youtube:'.length)
                : null,
            position,
            createdAt,
            updatedAt,
            itemId,
          ],
        );
      }
      await db.update(
        'playlists',
        <String, Object?>{'entries_migrated': 1},
        where: 'id = ?',
        whereArgs: <Object?>[playlistId],
      );
    }
  }

  Future<void> _createRecommendationTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playback_events (
        session_id TEXT PRIMARY KEY,
        track_key TEXT NOT NULL,
        track_id TEXT NOT NULL,
        video_id TEXT,
        title TEXT NOT NULL,
        artists_json TEXT NOT NULL DEFAULT '[]',
        artist_browse_ids_json TEXT NOT NULL DEFAULT '[]',
        album TEXT,
        thumbnail_url TEXT,
        duration_ms INTEGER,
        source TEXT NOT NULL,
        started_at TEXT NOT NULL,
        played_at TEXT NOT NULL,
        listened_ms INTEGER NOT NULL DEFAULT 0 CHECK (listened_ms >= 0),
        completed INTEGER NOT NULL DEFAULT 0 CHECK (completed IN (0, 1)),
        is_favorite INTEGER CHECK (is_favorite IN (0, 1)),
        is_liked INTEGER CHECK (is_liked IN (0, 1))
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS related_track_candidates (
        seed_key TEXT NOT NULL,
        candidate_key TEXT NOT NULL,
        track_id TEXT NOT NULL,
        video_id TEXT,
        title TEXT NOT NULL,
        artists_json TEXT NOT NULL DEFAULT '[]',
        artist_browse_ids_json TEXT NOT NULL DEFAULT '[]',
        album TEXT,
        thumbnail_url TEXT,
        duration_ms INTEGER,
        rank INTEGER NOT NULL CHECK (rank >= 0),
        fetched_at TEXT NOT NULL,
        PRIMARY KEY (seed_key, candidate_key)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recommendation_feed_cache (
        feed_key TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        generated_at TEXT NOT NULL,
        expires_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_tracks_added_at '
      'ON local_tracks(added_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_tracks_last_played_at '
      'ON local_tracks(last_played_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_tracks_source_url '
      'ON local_tracks(source_url)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_tracks_source_id '
      'ON local_tracks(source_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_tracks_catalog_key '
      'ON local_tracks(catalog_key)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlists_updated_at '
      'ON playlists(updated_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS '
      'idx_playback_events_track_played_session '
      'ON playback_events(track_key, played_at DESC, session_id DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playback_events_played_session '
      'ON playback_events(played_at DESC, session_id DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_related_candidates_seed_fetched_rank '
      'ON related_track_candidates(seed_key, fetched_at, rank)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_related_candidates_fetched_at '
      'ON related_track_candidates(fetched_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recommendation_feed_expires_at '
      'ON recommendation_feed_cache(expires_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_catalog_tracks_provider_id '
      'ON catalog_tracks(provider, provider_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_items_playlist_position '
      'ON playlist_items(playlist_id, position, item_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_items_catalog_key '
      'ON playlist_items(catalog_key)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ytm_playlist_bindings_remote '
      'ON ytm_playlist_bindings(account_key, remote_playlist_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_sync_intents_due '
      'ON playlist_sync_intents(status, next_attempt_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_playlist_sync_conflicts_open '
      'ON playlist_sync_conflicts(account_key, playlist_id, resolved_at)',
    );
  }

  Future<void> _createEchoMemoriesTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS echo_memories (
        id TEXT PRIMARY KEY,
        track_key TEXT NOT NULL,
        title_artist_key TEXT NOT NULL,
        track_title TEXT NOT NULL,
        track_artist TEXT NOT NULL,
        track_thumbnail_url TEXT,
        note TEXT NOT NULL,
        memory_date TEXT NOT NULL,
        photo_file_name TEXT,
        show_on_playback INTEGER NOT NULL DEFAULT 1 CHECK (show_on_playback IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_echo_memories_track_key '
      'ON echo_memories(track_key)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_echo_memories_updated_at '
      'ON echo_memories(updated_at DESC)',
    );
  }


  Future<void> _repairIndexes(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      "SELECT name, tbl_name FROM sqlite_master WHERE type = 'index'",
    );
    final existing = <String, String?>{
      for (final row in rows)
        if (row['name'] case final String name)
          name: row['tbl_name']?.toString(),
    };
    for (final definition in _requiredDatabaseIndexes) {
      if (!existing.containsKey(definition.name)) {
        continue;
      }
      final existingTable = existing[definition.name];
      final indexRows = await db.rawQuery(
        'PRAGMA index_xinfo(${definition.name})',
      );
      final keyRows =
          indexRows
              .where((row) => (_nullableInt(row['key']) ?? 1) == 1)
              .toList(growable: false)
            ..sort(
              (left, right) => (_nullableInt(left['seqno']) ?? 0).compareTo(
                _nullableInt(right['seqno']) ?? 0,
              ),
            );
      final columns = keyRows
          .map((row) => row['name']?.toString())
          .whereType<String>()
          .toList(growable: false);
      final descending = keyRows
          .map((row) => (_nullableInt(row['desc']) ?? 0) == 1)
          .toList(growable: false);
      if (existingTable == definition.table &&
          _sameOrderedValues(columns, definition.columns) &&
          _sameOrderedValues(descending, definition.descending)) {
        continue;
      }
      await db.execute('DROP INDEX ${definition.name}');
    }
    await db.execute(
      'DROP INDEX IF EXISTS idx_playback_events_track_key_played_at',
    );
    await db.execute('DROP INDEX IF EXISTS idx_playback_events_played_at');
    await _createIndexes(db);
    await _createEchoMemoriesTable(db);
  }

  bool _sameOrderedValues<T>(List<T> left, List<T> right) {
    if (left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }
    return true;
  }

  String _rewriteMediaPath({
    required String path,
    required String targetRoot,
    List<String>? oldRoots,
  }) {
    String? relative;
    if (oldRoots == null) {
      relative = p.basename(path);
    } else {
      for (final oldRoot in oldRoots) {
        relative = _relativeIfInside(path: path, root: oldRoot);
        if (relative != null) {
          break;
        }
      }
    }
    if (relative == null || relative.isEmpty) {
      return path;
    }
    return p.join(targetRoot, relative);
  }

  String? _relativeIfInside({required String path, required String root}) {
    final normalizedPath = p.normalize(File(path).absolute.path);
    final normalizedRoot = p.normalize(Directory(root).absolute.path);
    final pathKey = _pathComparisonKey(normalizedPath);
    final rootKey = _pathComparisonKey(normalizedRoot);
    if (pathKey == rootKey) {
      return p.basename(normalizedPath);
    }
    final prefix = rootKey.endsWith(p.separator)
        ? rootKey
        : '$rootKey${p.separator}';
    if (!pathKey.startsWith(prefix)) {
      return null;
    }
    return p.relative(normalizedPath, from: normalizedRoot);
  }

  List<String> _uniquePathRoots(Iterable<String> roots) {
    final result = <String>[];
    final seen = <String>{};
    for (final root in roots) {
      final normalized = p.normalize(Directory(root).absolute.path);
      if (seen.add(_pathComparisonKey(normalized))) {
        result.add(normalized);
      }
    }
    return result;
  }

  String _pathComparisonKey(String path) {
    final normalized = p.normalize(path);
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }
}

CatalogTrack _catalogTrackFromRow(Map<String, Object?> row) {
  final providerName = row['provider']?.toString();
  final provider = CatalogProvider.values.firstWhere(
    (candidate) => candidate.name == providerName,
    orElse: () => CatalogProvider.legacy,
  );
  final durationMs = _nullableInt(row['duration_ms']);
  return CatalogTrack(
    key: row['track_key']!.toString(),
    provider: provider,
    providerId: row['provider_id']!.toString(),
    title: row['title']!.toString(),
    artists: _decodeStringList(row['artists_json']),
    artistBrowseIds: _decodeNullableStringList(row['artist_browse_ids_json']),
    album: row['album']?.toString(),
    duration: durationMs == null ? null : Duration(milliseconds: durationMs),
    thumbnailUrl: row['thumbnail_url']?.toString(),
    sourceUrl: row['source_url']?.toString(),
  );
}

PlaylistEntry _playlistEntryFromRow(Map<String, Object?> row) {
  final originName = row['origin']?.toString();
  final origin = PlaylistEntryOrigin.values.firstWhere(
    (candidate) => candidate.name == originName,
    orElse: () => PlaylistEntryOrigin.legacy,
  );
  return PlaylistEntry(
    id: row['item_id']!.toString(),
    playlistId: row['playlist_id']!.toString(),
    track: _catalogTrackFromRow(row),
    localTrackId: row['local_track_id']?.toString(),
    remoteVideoId: row['remote_video_id']?.toString(),
    setVideoId: row['remote_set_video_id']?.toString(),
    position: _int(row['position']),
    origin: origin,
    createdAt: DateTime.parse(row['created_at']!.toString()),
    updatedAt: DateTime.parse(row['updated_at']!.toString()),
    deletedAt: row['deleted_at'] == null
        ? null
        : DateTime.tryParse(row['deleted_at'].toString()),
  );
}

Map<String, Object?> _playlistEntryToMap(PlaylistEntry entry) {
  return <String, Object?>{
    'item_id': entry.id,
    'playlist_id': entry.playlistId,
    'catalog_key': entry.track.key,
    'local_track_id': entry.localTrackId,
    'remote_video_id': entry.remoteVideoId ?? entry.track.youtubeVideoId,
    'remote_set_video_id': entry.setVideoId,
    'position': entry.position,
    'origin': entry.origin.name,
    'created_at': entry.createdAt.toIso8601String(),
    'updated_at': entry.updatedAt.toIso8601String(),
    'deleted_at': entry.deletedAt?.toIso8601String(),
  };
}

enum _RecommendationSeedOrder { top, recent }

RecommendationSeed _recommendationSeedFromAggregatedRow(
  Map<String, Object?> row,
) {
  return RecommendationSeed(
    trackKey: row['track_key']! as String,
    trackId: row['track_id']! as String,
    videoId: row['video_id'] as String?,
    title: row['title']! as String,
    artists: _decodeStringList(row['artists_json']),
    artistBrowseIds: _decodeNullableStringList(row['artist_browse_ids_json']),
    album: row['album'] as String?,
    thumbnailUrl: row['thumbnail_url'] as String?,
    durationMs: _nullableInt(row['duration_ms']),
    source: _playbackSource(row['source']),
    playCount: _int(row['play_count']),
    totalListenedMs: _int(row['total_listened_ms']),
    completedCount: _int(row['completed_count']),
    lastPlayedAt: DateTime.parse(row['last_played_at']! as String),
    isFavorite: _nullableBool(row['seed_is_favorite']),
    isLiked: _nullableBool(row['seed_is_liked']),
  );
}

RelatedTrackCandidate _relatedCandidateFromRow(Map<String, Object?> row) {
  return RelatedTrackCandidate(
    trackId: row['track_id']! as String,
    videoId: row['video_id'] as String?,
    title: row['title']! as String,
    artists: _decodeStringList(row['artists_json']),
    artistBrowseIds: _decodeNullableStringList(row['artist_browse_ids_json']),
    album: row['album'] as String?,
    thumbnailUrl: row['thumbnail_url'] as String?,
    durationMs: _nullableInt(row['duration_ms']),
    rank: _int(row['rank']),
    fetchedAt: DateTime.parse(row['fetched_at']! as String),
  );
}

void _validateRetentionPolicy(PlaybackEventRetentionPolicy policy) {
  if (policy.maxAge?.isNegative ?? false) {
    throw ArgumentError.value(policy.maxAge, 'policy.maxAge');
  }
  if (policy.relatedCandidateMaxAge?.isNegative ?? false) {
    throw ArgumentError.value(
      policy.relatedCandidateMaxAge,
      'policy.relatedCandidateMaxAge',
    );
  }
  if ((policy.maxEvents ?? 0) < 0) {
    throw ArgumentError.value(policy.maxEvents, 'policy.maxEvents');
  }
  if (policy.pruneEveryWrites <= 0) {
    throw ArgumentError.value(
      policy.pruneEveryWrites,
      'policy.pruneEveryWrites',
    );
  }
}

String _requiredText(String value, String parameterName) {
  final normalized = value.trim();
  if (normalized.isEmpty) {
    throw ArgumentError.value(value, parameterName, 'Must not be empty.');
  }
  return normalized;
}

String? _optionalText(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

List<String> _normalizedStrings(Iterable<String> values) {
  final normalized = <String>[];
  final seen = <String>{};
  for (final value in values) {
    final item = value.trim();
    if (item.isNotEmpty && seen.add(item)) {
      normalized.add(item);
    }
  }
  return normalized;
}

List<String?> _normalizedArtistBrowseIds(Iterable<String?> values) {
  return values
      .map((value) {
        final normalized = value?.trim();
        return normalized == null || normalized.isEmpty ? null : normalized;
      })
      .toList(growable: false);
}

List<String> _decodeStringList(Object? value) {
  try {
    final decoded = value is String ? jsonDecode(value) : value;
    if (decoded is List) {
      return List<String>.unmodifiable(
        _normalizedStrings(decoded.whereType<Object>().map((item) => '$item')),
      );
    }
  } catch (_) {
    // Corrupt optional metadata must not make the entire history unusable.
  }
  return const <String>[];
}

List<String?> _decodeNullableStringList(Object? value) {
  try {
    final decoded = value is String ? jsonDecode(value) : value;
    if (decoded is List) {
      return List<String?>.unmodifiable(
        _normalizedArtistBrowseIds(decoded.map((item) => item?.toString())),
      );
    }
  } catch (_) {
    // Corrupt optional metadata must not make the entire history unusable.
  }
  return const <String?>[];
}

PlaybackEventSource _playbackSource(Object? value) {
  final name = value?.toString();
  return PlaybackEventSource.values.firstWhere(
    (source) => source.name == name,
    orElse: () => PlaybackEventSource.unknown,
  );
}

int _int(Object? value) {
  if (value is num) {
    return value.toInt();
  }
  return int.parse('$value');
}

int? _nullableInt(Object? value) => value == null ? null : _int(value);

String? _canonicalYouTubeVideoId(Object? value) {
  final candidate = value?.toString().trim();
  return candidate != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(candidate)
      ? candidate
      : null;
}

List<String> _decodeLegacyPlaylistTrackIds(Object? value) {
  try {
    final decoded = value is String ? jsonDecode(value) : value;
    if (decoded is List) {
      return List<String>.unmodifiable(
        decoded
            .map((item) => item?.toString().trim())
            .whereType<String>()
            .where((item) => item.isNotEmpty),
      );
    }
  } catch (_) {
    // A malformed legacy membership cannot be recovered safely.
  }
  return const <String>[];
}

Future<void> _upsertWithoutDelete(
  Transaction db, {
  required String table,
  required String primaryKey,
  required Map<String, Object?> values,
}) async {
  await portableSqliteUpsert(
    db,
    table: table,
    keyValues: <String, Object?>{primaryKey: values[primaryKey]},
    insertValues: values,
    updateValues: (_) => <String, Object?>{
      for (final entry in values.entries)
        if (entry.key != primaryKey) entry.key: entry.value,
    },
  );
}

// Feeds contain whole shelves; encoding them is infrequent but can be large.
// Keep database handles and generation checks in the original isolate.
Future<String> _encodeRecommendationPayload(Map<String, Object?> payload) =>
    runBackgroundWork(() => jsonEncode(payload));

Map<String, Object?>? _recommendationPayload(Object? decoded) => decoded is Map
    ? decoded.map((key, value) => MapEntry(key.toString(), value))
    : null;

int? _nullableBoolToInt(bool? value) {
  return value == null ? null : (value ? 1 : 0);
}

bool? _nullableBool(Object? value) {
  return value == null ? null : _int(value) != 0;
}

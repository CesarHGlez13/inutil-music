import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../media_vault/inutix_media_vault_client.dart';
import 'smart_cache_models.dart';

/// Persistent SQLite index + isolated file directory for automatic Inutix Smart Cache.
///
/// Architectural guarantee:
///   - All automatic cache files live exclusively under `<support>/inutix_smart_cache_v1/`.
///   - User-initiated permanent offline downloads live in separate library paths and
///     are NEVER indexed, evicted, or deleted by this store.
class SmartCacheStore {
  SmartCacheStore({
    Future<Directory> Function()? rootDirectoryProvider,
    DateTime Function()? clock,
  }) : _rootDirectoryProvider = rootDirectoryProvider ?? _defaultRootDirectory,
       _clock = clock ?? DateTime.now;

  static const int _dbVersion = 1;
  static const int _maxHistoryRows = 120;

  final Future<Directory> Function() _rootDirectoryProvider;
  final DateTime Function() _clock;

  Database? _db;
  Directory? _rootDir;
  Future<void>? _initFuture;

  // Synchronous in-memory index hydrated once at startup and updated atomically
  // on writes/evictions so Frame-0 playback checks resolve local cached files
  // in < 0.1 ms without waiting for SQLite or flashing an intermediate cover.
  final Map<String, String> _urlToAbsPath = {};
  final Map<String, ({String absPath, String sourceUrl})> _trackKindToEntry = {};
  final Map<String, ({String sourceUrl, String trackKindKey})> _cacheKeyIndex = {};

  static String _trackKindKey(String trackKey, String kindDbValue) =>
      '$trackKey|$kindDbValue';

  void _indexRow({
    required String cacheKey,
    required String trackKey,
    required String kindDbValue,
    required String sourceUrl,
    required String absPath,
  }) {
    final tkKey = _trackKindKey(trackKey, kindDbValue);
    _cacheKeyIndex[cacheKey] = (sourceUrl: sourceUrl, trackKindKey: tkKey);
    if (sourceUrl.isNotEmpty) {
      _urlToAbsPath[sourceUrl] = absPath;
      final canonical = canonicalVisualAssetKey(sourceUrl);
      if (canonical.isNotEmpty && canonical != sourceUrl) {
        _urlToAbsPath[canonical] = absPath;
      }
    }
    if (trackKey.isNotEmpty) {
      _trackKindToEntry[tkKey] = (absPath: absPath, sourceUrl: sourceUrl);
    }
  }

  void _unindexCacheKey(String cacheKey) {
    final meta = _cacheKeyIndex.remove(cacheKey);
    if (meta == null) return;
    _urlToAbsPath.remove(meta.sourceUrl);
    final canonical = canonicalVisualAssetKey(meta.sourceUrl);
    if (canonical.isNotEmpty && canonical != meta.sourceUrl) {
      _urlToAbsPath.remove(canonical);
    }
    _trackKindToEntry.remove(meta.trackKindKey);
  }

  Future<void> _hydrateMemoryIndex() async {
    final db = _db;
    if (db == null) return;
    final rows = await db.query(
      'smart_cache_entries',
      columns: const <String>[
        'cache_key',
        'track_key',
        'kind',
        'rel_path',
        'source_url',
      ],
      orderBy: 'last_accessed_ms ASC',
    );
    _urlToAbsPath.clear();
    _trackKindToEntry.clear();
    _cacheKeyIndex.clear();
    for (final row in rows) {
      final cacheKey = row['cache_key'] as String? ?? '';
      final trackKey = row['track_key'] as String? ?? '';
      final kind = row['kind'] as String? ?? '';
      final relPath = row['rel_path'] as String? ?? '';
      final sourceUrl = row['source_url'] as String? ?? '';
      final file = _resolveSafeFile(relPath);
      if (cacheKey.isEmpty || file == null) continue;
      _indexRow(
        cacheKey: cacheKey,
        trackKey: trackKey,
        kindDbValue: kind,
        sourceUrl: sourceUrl,
        absPath: file.path,
      );
    }
  }

  /// Synchronous Frame-0 lookup by exact or signature-normalized source URL.
  /// Returns `null` if the store is not yet hydrated or the file is absent.
  File? lookupBySourceUrlSync(String sourceUrl) {
    final canonical = canonicalVisualAssetKey(sourceUrl);
    final absPath =
        _urlToAbsPath[sourceUrl] ??
        (canonical != sourceUrl ? _urlToAbsPath[canonical] : null);
    if (absPath == null) return null;
    final file = File(absPath);
    if (!file.existsSync()) {
      _urlToAbsPath.remove(sourceUrl);
      if (canonical != sourceUrl) _urlToAbsPath.remove(canonical);
      return null;
    }
    return file;
  }

  /// Synchronous Frame-0 lookup by `(trackKey, kind)`.
  File? lookupByTrackAndKindSync(
    String trackKey,
    SmartCacheAssetKind kind, {
    bool excludeAppleAnimated = false,
  }) {
    final key = _trackKindKey(trackKey, kind.dbValue);
    final entry = _trackKindToEntry[key];
    if (entry == null) return null;
    if (excludeAppleAnimated &&
        (entry.sourceUrl.contains('mvod.itunes.apple.com') ||
            entry.sourceUrl.contains('/v1/media/blob/animated/'))) {
      return null;
    }
    final file = File(entry.absPath);
    if (!file.existsSync()) {
      _trackKindToEntry.remove(key);
      return null;
    }
    return file;
  }

  static Future<Directory> _defaultRootDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'inutix_smart_cache_v1'));
  }

  Future<void> ensureReady() {
    return _initFuture ??= _init();
  }

  Future<void> _init() async {
    final root = await _rootDirectoryProvider();
    await root.create(recursive: true);
    await Directory(p.join(root.path, 'covers')).create(recursive: true);
    await Directory(p.join(root.path, 'canvas')).create(recursive: true);
    await Directory(p.join(root.path, 'tmp')).create(recursive: true);
    _rootDir = root;

    final dbPath = p.join(root.path, 'smart_cache.db');
    _db = await openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE smart_cache_entries (
            cache_key TEXT PRIMARY KEY,
            track_key TEXT NOT NULL,
            track_label TEXT NOT NULL,
            kind TEXT NOT NULL,
            priority INTEGER NOT NULL,
            rel_path TEXT NOT NULL,
            bytes INTEGER NOT NULL,
            sha256 TEXT NOT NULL,
            source_url TEXT NOT NULL,
            affinity_score REAL NOT NULL DEFAULT 0.5,
            hit_count INTEGER NOT NULL DEFAULT 0,
            last_accessed_ms INTEGER NOT NULL,
            created_ms INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_sc_track_kind ON smart_cache_entries(track_key, kind)',
        );
        await db.execute(
          'CREATE INDEX idx_sc_source_url ON smart_cache_entries(source_url)',
        );
        await db.execute('''
          CREATE TABLE smart_cache_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            track_label TEXT NOT NULL,
            kind TEXT NOT NULL,
            status TEXT NOT NULL,
            bytes INTEGER NOT NULL DEFAULT 0,
            reason TEXT NOT NULL DEFAULT '',
            created_ms INTEGER NOT NULL
          )
        ''');
      },
    );
    await _hydrateMemoryIndex();
  }

  Directory get rootDir => _rootDir!;

  Future<File?> lookupByCacheKey(String cacheKey) async {
    await ensureReady();
    final db = _db!;
    final rows = await db.query(
      'smart_cache_entries',
      where: 'cache_key = ?',
      whereArgs: <Object?>[cacheKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _verifyAndTouch(rows.first);
  }

  Future<File?> lookupBySourceUrl(String sourceUrl) async {
    await ensureReady();
    final db = _db!;
    var rows = await db.query(
      'smart_cache_entries',
      where: 'source_url = ?',
      whereArgs: <Object?>[sourceUrl],
      orderBy: 'last_accessed_ms DESC',
      limit: 1,
    );
    if (rows.isEmpty) {
      final canonical = canonicalVisualAssetKey(sourceUrl);
      if (canonical.startsWith('inutix-vault-blob/')) {
        // Match immutable Media Vault blob regardless of host or `?exp=&sig=`.
        final suffix = canonical.substring('inutix-vault-blob/'.length);
        rows = await db.query(
          'smart_cache_entries',
          where: 'source_url LIKE ?',
          whereArgs: <Object?>['%/v1/media/blob/$suffix%'],
          orderBy: 'last_accessed_ms DESC',
          limit: 1,
        );
      }
    }
    if (rows.isEmpty) return null;
    return _verifyAndTouch(rows.first);
  }

  Future<File?> lookupByTrackAndKind(
    String trackKey,
    SmartCacheAssetKind kind, {
    bool excludeAppleAnimated = false,
  }) async {
    await ensureReady();
    final db = _db!;
    final rows = await db.query(
      'smart_cache_entries',
      where: excludeAppleAnimated
          ? 'track_key = ? AND kind = ? AND source_url NOT LIKE ? AND source_url NOT LIKE ?'
          : 'track_key = ? AND kind = ?',
      whereArgs: excludeAppleAnimated
          ? <Object?>[
              trackKey,
              kind.dbValue,
              '%mvod.itunes.apple.com%',
              '%/v1/media/blob/animated/%',
            ]
          : <Object?>[trackKey, kind.dbValue],
      orderBy: 'last_accessed_ms DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _verifyAndTouch(rows.first);
  }

  Future<File?> _verifyAndTouch(Map<String, Object?> row) async {
    final relPath = row['rel_path'] as String? ?? '';
    final file = _resolveSafeFile(relPath);
    if (file == null || !await file.exists() || await file.length() == 0) {
      final deadKey = row['cache_key'] as String?;
      if (deadKey != null) _unindexCacheKey(deadKey);
      await _db!.delete(
        'smart_cache_entries',
        where: 'cache_key = ?',
        whereArgs: <Object?>[row['cache_key']],
      );
      return null;
    }
    final nowMs = _clock().millisecondsSinceEpoch;
    final currentHits = (row['hit_count'] as num?)?.toInt() ?? 0;
    await _db!.update(
      'smart_cache_entries',
      <String, Object?>{
        'hit_count': currentHits + 1,
        'last_accessed_ms': nowMs,
      },
      where: 'cache_key = ?',
      whereArgs: <Object?>[row['cache_key']],
    );
    return file;
  }

  /// Atomically stores bytes inside the isolated Smart Cache directory,
  /// deduplicating by sha256 content hash, and updates SQLite metadata.
  Future<SmartCacheEntry> putBytes({
    required String cacheKey,
    required String trackKey,
    required String trackLabel,
    required SmartCacheAssetKind kind,
    required SmartCachePriority priority,
    required List<int> bytes,
    required String sourceUrl,
    required String extension,
    double affinityScore = 0.5,
  }) async {
    await ensureReady();
    if (bytes.isEmpty) {
      throw ArgumentError('Cannot cache empty payload for $cacheKey');
    }

    final digest = sha256.convert(bytes).toString();
    final cleanExt = extension.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase();
    final ext = cleanExt.isEmpty ? (kind.isVideo ? 'mp4' : 'img') : cleanExt;
    final folder = kind.isVideo ? 'canvas' : 'covers';
    final relPath = p.join(folder, '$digest.$ext');
    final target = _resolveSafeFile(relPath);
    if (target == null) {
      throw StateError('Unsafe Smart Cache path: $relPath');
    }

    if (!await target.exists() || await target.length() != bytes.length) {
      final tmpFile = File(
        p.join(
          _rootDir!.path,
          'tmp',
          '${digest.substring(0, 12)}_${_clock().microsecondsSinceEpoch}.tmp',
        ),
      );
      await tmpFile.writeAsBytes(bytes, flush: true);
      await tmpFile.rename(target.path);
    }

    final nowMs = _clock().millisecondsSinceEpoch;
    final db = _db!;
    final existing = await db.query(
      'smart_cache_entries',
      where: 'cache_key = ?',
      whereArgs: <Object?>[cacheKey],
      limit: 1,
    );
    final oldRel = existing.isNotEmpty
        ? existing.first['rel_path'] as String?
        : null;
    final hitCount = existing.isNotEmpty
        ? ((existing.first['hit_count'] as num?)?.toInt() ?? 0) + 1
        : 1;

    await db.insert(
      'smart_cache_entries',
      <String, Object?>{
        'cache_key': cacheKey,
        'track_key': trackKey,
        'track_label': trackLabel,
        'kind': kind.dbValue,
        'priority': priority.weight,
        'rel_path': relPath,
        'bytes': bytes.length,
        'sha256': digest,
        'source_url': sourceUrl,
        'affinity_score': affinityScore.clamp(0.0, 1.0),
        'hit_count': hitCount,
        'last_accessed_ms': nowMs,
        'created_ms': existing.isNotEmpty
            ? ((existing.first['created_ms'] as num?)?.toInt() ?? nowMs)
            : nowMs,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    if (oldRel != null && oldRel != relPath) {
      await _deleteFileIfUnreferenced(oldRel);
    }

    _indexRow(
      cacheKey: cacheKey,
      trackKey: trackKey,
      kindDbValue: kind.dbValue,
      sourceUrl: sourceUrl,
      absPath: target.path,
    );

    return SmartCacheEntry(
      cacheKey: cacheKey,
      trackKey: trackKey,
      trackLabel: trackLabel,
      kind: kind,
      priority: priority,
      relPath: relPath,
      bytes: bytes.length,
      sha256: digest,
      sourceUrl: sourceUrl,
      affinityScore: affinityScore.clamp(0.0, 1.0),
      hitCount: hitCount,
      lastAccessedMs: nowMs,
      createdMs: nowMs,
    );
  }

  /// Weighted LRU eviction combining recency, replay frequency, musical
  /// preference affinity, resource priority, and byte size.
  /// Returns the number of entries evicted.
  Future<int> enforceMaxBytes(int maxBytes) async {
    await ensureReady();
    if (maxBytes <= 0) return 0;

    final entries = await listEntries();
    var totalBytes = _uniqueDiskBytes(entries);
    if (totalBytes <= maxBytes) return 0;

    final nowMs = _clock().millisecondsSinceEpoch;
    final ranked = List<SmartCacheEntry>.of(entries)
      ..sort(
        (a, b) => a
            .retentionScore(nowMs: nowMs)
            .compareTo(b.retentionScore(nowMs: nowMs)),
      );

    var evicted = 0;
    final db = _db!;
    for (final victim in ranked) {
      if (totalBytes <= maxBytes) break;
      _unindexCacheKey(victim.cacheKey);
      await db.delete(
        'smart_cache_entries',
        where: 'cache_key = ?',
        whereArgs: <Object?>[victim.cacheKey],
      );
      final removedBytes = await _deleteFileIfUnreferenced(victim.relPath);
      totalBytes = (totalBytes - removedBytes).clamp(0, 1 << 62);
      evicted++;
    }

    if (evicted > 0) {
      await logHistory(
        trackLabel: 'Limpieza automática ($evicted elementos)',
        kind: SmartCacheAssetKind.trackCanvas,
        status: 'evicted',
        bytes: 0,
        reason: 'Límite de caché alcanzado',
      );
    }
    return evicted;
  }

  Future<void> deleteEntry(String cacheKey) async {
    await ensureReady();
    final db = _db!;
    final rows = await db.query(
      'smart_cache_entries',
      where: 'cache_key = ?',
      whereArgs: <Object?>[cacheKey],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final relPath = rows.first['rel_path'] as String?;
    _unindexCacheKey(cacheKey);
    await db.delete(
      'smart_cache_entries',
      where: 'cache_key = ?',
      whereArgs: <Object?>[cacheKey],
    );
    if (relPath != null) {
      await _deleteFileIfUnreferenced(relPath);
    }
  }

  /// Clears ONLY automatic Smart Cache files and index rows.
  /// Permanent offline downloads are in a separate location and are untouched.
  Future<void> clearAllAutomaticCache() async {
    await ensureReady();
    _urlToAbsPath.clear();
    _trackKindToEntry.clear();
    _cacheKeyIndex.clear();
    final db = _db!;
    await db.delete('smart_cache_entries');
    for (final sub in const <String>['covers', 'canvas', 'tmp']) {
      final dir = Directory(p.join(_rootDir!.path, sub));
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
    await logHistory(
      trackLabel: 'Caché automática vaciada',
      kind: SmartCacheAssetKind.trackCover,
      status: 'evicted',
      bytes: 0,
      reason: 'Limpieza manual del usuario (descargas offline intactas)',
    );
  }

  Future<List<SmartCacheEntry>> listEntries({int limit = 200}) async {
    await ensureReady();
    final rows = await _db!.query(
      'smart_cache_entries',
      orderBy: 'priority DESC, last_accessed_ms DESC',
      limit: limit,
    );
    return rows.map(_mapEntry).toList(growable: false);
  }

  Future<SmartCacheStats> computeStats({
    required int maxBytes,
    required int deviceFreeBytes,
    required int pendingCount,
    required int mobileBytesUsedToday,
    required DateTime? lastSyncAt,
  }) async {
    await ensureReady();
    final entries = await listEntries(limit: 10000);
    var coverCount = 0;
    var canvasCount = 0;
    for (final entry in entries) {
      if (entry.kind.isVideo) {
        canvasCount++;
      } else {
        coverCount++;
      }
    }
    return SmartCacheStats(
      usedBytes: _uniqueDiskBytes(entries),
      maxBytes: maxBytes,
      deviceFreeBytes: deviceFreeBytes,
      coverCount: coverCount,
      canvasCount: canvasCount,
      pendingCount: pendingCount,
      mobileBytesUsedToday: mobileBytesUsedToday,
      lastSyncAt: lastSyncAt,
    );
  }

  Future<void> logHistory({
    required String trackLabel,
    required SmartCacheAssetKind kind,
    required String status,
    required int bytes,
    required String reason,
  }) async {
    await ensureReady();
    final db = _db!;
    await db.insert('smart_cache_history', <String, Object?>{
      'track_label': trackLabel,
      'kind': kind.dbValue,
      'status': status,
      'bytes': bytes,
      'reason': reason,
      'created_ms': _clock().millisecondsSinceEpoch,
    });
    // Trim history table to bounded size
    await db.execute(
      '''
      DELETE FROM smart_cache_history
      WHERE id NOT IN (
        SELECT id FROM smart_cache_history ORDER BY id DESC LIMIT ?
      )
      ''',
      <Object?>[_maxHistoryRows],
    );
  }

  Future<List<SmartCacheHistoryItem>> listHistory({int limit = 50}) async {
    await ensureReady();
    final rows = await _db!.query(
      'smart_cache_history',
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows
        .map(
          (row) => SmartCacheHistoryItem(
            id: (row['id'] as num).toInt(),
            trackLabel: row['track_label'] as String? ?? '',
            kind: SmartCacheAssetKind.fromDb(row['kind'] as String? ?? ''),
            status: row['status'] as String? ?? '',
            bytes: (row['bytes'] as num?)?.toInt() ?? 0,
            reason: row['reason'] as String? ?? '',
            createdMs: (row['created_ms'] as num?)?.toInt() ?? 0,
          ),
        )
        .toList(growable: false);
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    _initFuture = null;
    if (db != null) {
      await db.close();
    }
  }

  int _uniqueDiskBytes(List<SmartCacheEntry> entries) {
    final seen = <String, int>{};
    for (final e in entries) {
      seen.putIfAbsent(e.relPath, () => e.bytes);
    }
    var sum = 0;
    for (final b in seen.values) {
      sum += b;
    }
    return sum;
  }

  File? _resolveSafeFile(String relPath) {
    final root = _rootDir;
    if (root == null || relPath.trim().isEmpty) return null;
    final canonicalRoot = p.normalize(root.absolute.path);
    final resolved = p.normalize(p.join(canonicalRoot, relPath));
    if (!p.isWithin(canonicalRoot, resolved)) {
      return null;
    }
    return File(resolved);
  }

  Future<int> _deleteFileIfUnreferenced(String relPath) async {
    final db = _db!;
    final refs = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM smart_cache_entries WHERE rel_path = ?',
        <Object?>[relPath],
      ),
    );
    if ((refs ?? 0) > 0) return 0;
    final file = _resolveSafeFile(relPath);
    if (file == null || !await file.exists()) return 0;
    final len = await file.length();
    try {
      await file.delete();
    } catch (_) {}
    return len;
  }

  SmartCacheEntry _mapEntry(Map<String, Object?> row) {
    return SmartCacheEntry(
      cacheKey: row['cache_key'] as String? ?? '',
      trackKey: row['track_key'] as String? ?? '',
      trackLabel: row['track_label'] as String? ?? '',
      kind: SmartCacheAssetKind.fromDb(row['kind'] as String? ?? ''),
      priority: SmartCachePriority.fromWeight(
        (row['priority'] as num?)?.toInt() ?? SmartCachePriority.medium.weight,
      ),
      relPath: row['rel_path'] as String? ?? '',
      bytes: (row['bytes'] as num?)?.toInt() ?? 0,
      sha256: row['sha256'] as String? ?? '',
      sourceUrl: row['source_url'] as String? ?? '',
      affinityScore: (row['affinity_score'] as num?)?.toDouble() ?? 0.5,
      hitCount: (row['hit_count'] as num?)?.toInt() ?? 0,
      lastAccessedMs: (row['last_accessed_ms'] as num?)?.toInt() ?? 0,
      createdMs: (row['created_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

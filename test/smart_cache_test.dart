import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:inutil_music/services/smart_cache/smart_cache_device_state.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_models.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_predictive_engine.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_service.dart';
import 'package:inutil_music/services/smart_cache/smart_cache_store.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('InutixSmartCacheStore', () {
    late Directory tmpRoot;
    late Directory offlineDir;
    late SmartCacheStore store;

    setUp(() async {
      tmpRoot = await Directory.systemTemp.createTemp('inutix_sc_test_');
      offlineDir = Directory(p.join(tmpRoot.path, 'permanent_offline'));
      await offlineDir.create(recursive: true);
      store = SmartCacheStore(
        rootDirectoryProvider: () async =>
            Directory(p.join(tmpRoot.path, 'smart_cache_v1')),
      );
      await store.ensureReady();
    });

    tearDown(() async {
      await store.close();
      if (await tmpRoot.exists()) {
        await tmpRoot.delete(recursive: true);
      }
    });

    test('weighted LRU evicts low-priority Canvas before high-affinity covers', () async {
      // High-priority recent cover (10 KB)
      await store.putBytes(
        cacheKey: 'cover:fav',
        trackKey: 'track-fav',
        trackLabel: 'Fav Artist - Fav Song',
        kind: SmartCacheAssetKind.trackCover,
        priority: SmartCachePriority.veryHigh,
        bytes: List<int>.filled(10 * 1024, 7),
        sourceUrl: 'https://cdn.example.com/fav.webp',
        extension: 'webp',
        affinityScore: 0.95,
      );

      // Low-priority recommended Canvas (80 KB)
      await store.putBytes(
        cacheKey: 'canvas:rec',
        trackKey: 'track-rec',
        trackLabel: 'Random - Recommendation',
        kind: SmartCacheAssetKind.recommendedCanvas,
        priority: SmartCachePriority.low,
        bytes: List<int>.filled(80 * 1024, 3),
        sourceUrl: 'https://cdn.example.com/rec.mp4',
        extension: 'mp4',
        affinityScore: 0.1,
      );

      // Enforce 40 KB cap -> low-priority 80 KB Canvas evicted, high-priority cover kept
      final evicted = await store.enforceMaxBytes(40 * 1024);
      expect(evicted, 1);
      expect(await store.lookupByCacheKey('cover:fav'), isNotNull);
      expect(await store.lookupByCacheKey('canvas:rec'), isNull);
    });

    test('clearing automatic cache NEVER touches permanent offline downloads', () async {
      final permanentSong = File(p.join(offlineDir.path, 'my_offline_song.m4a'));
      await permanentSong.writeAsBytes(List<int>.filled(2048, 42));

      await store.putBytes(
        cacheKey: 'cover:auto',
        trackKey: 'track-auto',
        trackLabel: 'Auto Cached',
        kind: SmartCacheAssetKind.trackCover,
        priority: SmartCachePriority.veryHigh,
        bytes: List<int>.filled(4096, 1),
        sourceUrl: 'https://cdn.example.com/auto.jpg',
        extension: 'jpg',
      );

      await store.clearAllAutomaticCache();
      expect(await store.lookupByCacheKey('cover:auto'), isNull);
      expect(await permanentSong.exists(), isTrue);
      expect(await permanentSong.length(), 2048);
    });
  });

  group('InutixSmartCacheService connectivity & deduplication', () {
    late Directory tmpRoot;
    late SmartCacheStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tmpRoot = await Directory.systemTemp.createTemp('inutix_sc_svc_');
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

    test('connectivity rules guard mobile, metered Wi-Fi, and low battery', () async {
      final service = InutixSmartCacheService(
        store: store,
        deviceReader: SmartCacheDeviceStateReader(
          overrideReader: () async => SmartCacheDeviceSnapshot.fallback,
        ),
      );
      await service.initialize();

      const unmeteredWifi = SmartCacheDeviceSnapshot(
        networkKind: SmartCacheNetworkKind.wifiUnmetered,
        isMetered: false,
        batteryPct: 80,
        isCharging: false,
        isPowerSaveMode: false,
        deviceFreeBytes: 10 * 1024 * 1024 * 1024,
      );
      const meteredWifi = SmartCacheDeviceSnapshot(
        networkKind: SmartCacheNetworkKind.wifiMetered,
        isMetered: true,
        batteryPct: 80,
        isCharging: false,
        isPowerSaveMode: false,
        deviceFreeBytes: 10 * 1024 * 1024 * 1024,
      );
      const mobile = SmartCacheDeviceSnapshot(
        networkKind: SmartCacheNetworkKind.mobile,
        isMetered: true,
        batteryPct: 80,
        isCharging: false,
        isPowerSaveMode: false,
        deviceFreeBytes: 10 * 1024 * 1024 * 1024,
      );
      const lowBattery = SmartCacheDeviceSnapshot(
        networkKind: SmartCacheNetworkKind.wifiUnmetered,
        isMetered: false,
        batteryPct: 12,
        isCharging: false,
        isPowerSaveMode: false,
        deviceFreeBytes: 10 * 1024 * 1024 * 1024,
      );

      // Unmetered Wi-Fi allows both covers and Canvas
      expect(
        service
            .evaluatePrefetchPermission(
              kind: SmartCacheAssetKind.trackCanvas,
              device: unmeteredWifi,
            )
            .allowed,
        isTrue,
      );

      // Metered Wi-Fi allows covers but blocks Canvas
      expect(
        service
            .evaluatePrefetchPermission(
              kind: SmartCacheAssetKind.trackCover,
              device: meteredWifi,
            )
            .allowed,
        isTrue,
      );
      expect(
        service
            .evaluatePrefetchPermission(
              kind: SmartCacheAssetKind.trackCanvas,
              device: meteredWifi,
            )
            .allowed,
        isFalse,
      );

      // Default mobile policy (essentialOnly) blocks prefetch
      expect(
        service
            .evaluatePrefetchPermission(
              kind: SmartCacheAssetKind.trackCanvas,
              device: mobile,
            )
            .allowed,
        isFalse,
      );

      // Low battery pauses all prefetch
      expect(
        service
            .evaluatePrefetchPermission(
              kind: SmartCacheAssetKind.trackCover,
              device: lowBattery,
            )
            .allowed,
        isFalse,
      );
    });

    test('predictive engine ranks repeated favorite recent tracks first offline', () async {
      final db = await openDatabase(
        inMemoryDatabasePath,
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE playback_events (
              session_id TEXT PRIMARY KEY,
              track_key TEXT NOT NULL,
              track_id TEXT NOT NULL,
              video_id TEXT,
              title TEXT NOT NULL,
              artists_json TEXT NOT NULL DEFAULT '[]',
              album TEXT,
              thumbnail_url TEXT,
              duration_ms INTEGER,
              source TEXT NOT NULL,
              started_at TEXT NOT NULL,
              played_at TEXT NOT NULL,
              listened_ms INTEGER NOT NULL DEFAULT 0,
              completed INTEGER NOT NULL DEFAULT 0,
              is_favorite INTEGER,
              is_liked INTEGER
            )
          ''');
        },
      );
      final now = DateTime.utc(2026, 11, 26, 19, 0);
      // 4 recent plays of favorite song A
      for (var i = 0; i < 4; i++) {
        await db.insert('playback_events', <String, Object?>{
          'session_id': 'fav-$i',
          'track_key': 'vid-fav',
          'track_id': 'vid-fav',
          'video_id': 'vid-fav',
          'title': 'COQUETA',
          'artists_json': '["Fuerza Regida"]',
          'album': 'MALA MÍA',
          'thumbnail_url': 'https://cdn.example.com/coqueta.jpg',
          'duration_ms': 180000,
          'source': 'ytm',
          'started_at': now.subtract(Duration(hours: i + 1)).toIso8601String(),
          'played_at': now.subtract(Duration(hours: i + 1)).toIso8601String(),
          'listened_ms': 175000,
          'completed': 1,
          'is_favorite': 1,
          'is_liked': 1,
        });
      }
      // 1 old skipped play of song B
      await db.insert('playback_events', <String, Object?>{
        'session_id': 'old-1',
        'track_key': 'vid-old',
        'track_id': 'vid-old',
        'video_id': 'vid-old',
        'title': 'Old Random Track',
        'artists_json': '["Other Artist"]',
        'album': 'Other',
        'thumbnail_url': 'https://cdn.example.com/old.jpg',
        'duration_ms': 200000,
        'source': 'ytm',
        'started_at': now.subtract(const Duration(days: 30)).toIso8601String(),
        'played_at': now.subtract(const Duration(days: 30)).toIso8601String(),
        'listened_ms': 20000,
        'completed': 0,
        'is_favorite': 0,
        'is_liked': 0,
      });

      final ranked = await InutixPredictiveEngine.predictFromDatabase(
        db,
        now: now,
      );
      await db.close();

      expect(ranked.length, 2);
      expect(ranked.first.trackKey, 'vid-fav');
      expect(ranked.first.coverPriority, SmartCachePriority.veryHigh);
      expect(ranked.first.canvasPriority, SmartCachePriority.high);
      expect(ranked.first.affinityScore, greaterThan(ranked.last.affinityScore));
    });

    test('queue lookahead prefetches next 2 tracks and deduplicates anchor', () async {
      final downloadedUrls = <String>[];
      const wifi = SmartCacheDeviceSnapshot(
        networkKind: SmartCacheNetworkKind.wifiUnmetered,
        isMetered: false,
        batteryPct: 90,
        isCharging: false,
        isPowerSaveMode: false,
        deviceFreeBytes: 20 * 1024 * 1024 * 1024,
      );
      final service = InutixSmartCacheService(
        store: store,
        deviceReader: SmartCacheDeviceStateReader(
          overrideReader: () async => wifi,
        ),
        downloader: (uri, {required maxBytes}) async {
          downloadedUrls.add(uri.toString());
          return List<int>.filled(2048, 9);
        },
      );
      await service.initialize();

      const upcoming = <PredictivePrefetchCandidate>[
        PredictivePrefetchCandidate(
          trackKey: 'next-1',
          title: 'Song 1',
          artist: 'Artist 1',
          album: 'Album 1',
          thumbnailUrl: 'https://cdn.example.com/1.webp',
          videoId: 'next-1',
          durationMs: 180000,
          affinityScore: 0.9,
          coverPriority: SmartCachePriority.veryHigh,
          canvasPriority: SmartCachePriority.high,
          reason: 'Siguiente en cola',
        ),
        PredictivePrefetchCandidate(
          trackKey: 'next-2',
          title: 'Song 2',
          artist: 'Artist 2',
          album: 'Album 2',
          thumbnailUrl: 'https://cdn.example.com/2.webp',
          videoId: 'next-2',
          durationMs: 190000,
          affinityScore: 0.9,
          coverPriority: SmartCachePriority.veryHigh,
          canvasPriority: SmartCachePriority.high,
          reason: 'Siguiente en cola',
        ),
        PredictivePrefetchCandidate(
          trackKey: 'next-3',
          title: 'Song 3',
          artist: 'Artist 3',
          album: 'Album 3',
          thumbnailUrl: 'https://cdn.example.com/3.webp',
          videoId: 'next-3',
          durationMs: 200000,
          affinityScore: 0.9,
          coverPriority: SmartCachePriority.veryHigh,
          canvasPriority: SmartCachePriority.high,
          reason: 'Siguiente en cola',
        ),
      ];

      await service.prefetchQueueLookahead(upcoming, anchorTrackKey: 'cur-0');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // Same anchor must be a no-op
      await service.prefetchQueueLookahead(upcoming, anchorTrackKey: 'cur-0');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(downloadedUrls.length, 2);
      expect(downloadedUrls, contains('https://cdn.example.com/1.webp'));
      expect(downloadedUrls, contains('https://cdn.example.com/2.webp'));
      expect(
        await service.lookupCachedCover('https://cdn.example.com/1.webp'),
        isNotNull,
      );
    });

    test('onCloudBackupRestored reloads persisted Smart Cache config', () async {
      final service = InutixSmartCacheService(
        store: store,
        deviceReader: SmartCacheDeviceStateReader(
          overrideReader: () async => const SmartCacheDeviceSnapshot(
            networkKind: SmartCacheNetworkKind.mobile,
            isMetered: true,
            batteryPct: 80,
            isCharging: false,
            isPowerSaveMode: false,
            deviceFreeBytes: 10 * 1024 * 1024 * 1024,
          ),
        ),
      );
      await service.initialize();
      expect(service.config.maxCacheBytes, SmartCacheConfig.defaultMaxCacheBytes);

      // Simulate cloud backup restoring a 2 GB + coversOnly config into SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'inutix_smart_cache_config_v1',
        const SmartCacheConfig(
          maxCacheBytes: 2 * SmartCacheConfig.gb,
          mobilePolicy: SmartCacheMobilePolicy.coversOnly,
          mobileDailyLimitMb: 100,
        ).encode(),
      );

      await service.onCloudBackupRestored();
      expect(service.config.maxCacheBytes, 2 * SmartCacheConfig.gb);
      expect(service.config.mobilePolicy, SmartCacheMobilePolicy.coversOnly);
      expect(service.config.mobileDailyLimitMb, 100);
    });

    test('persistPlaybackAsset records mobile bytes and enforces Canvas policy on cellular', () async {
      const mobile = SmartCacheDeviceSnapshot(
        networkKind: SmartCacheNetworkKind.mobile,
        isMetered: true,
        batteryPct: 80,
        isCharging: true,
        isPowerSaveMode: false,
        deviceFreeBytes: 10 * 1024 * 1024 * 1024,
      );
      final service = InutixSmartCacheService(
        store: store,
        deviceReader: SmartCacheDeviceStateReader(
          overrideReader: () async => mobile,
        ),
      );
      await service.initialize();

      // Default essentialOnly blocks new Canvas downloads on mobile data
      expect(await service.shouldDownloadPlaybackVideoOnCurrentNetwork(), isFalse);

      // Persisting a cover downloaded during playback on mobile increments daily counter
      await service.persistPlaybackAsset(
        trackKey: 'track-mobile-1',
        trackLabel: 'Track Mobile 1',
        kind: SmartCacheAssetKind.trackCover,
        sourceUrl: 'https://cdn.example.com/mobile1.jpg',
        bytes: List<int>.filled(4096, 3),
        extension: 'jpg',
      );
      expect(service.stats.mobileBytesUsedToday, 4096);

      // Switching to allowAll permits Canvas while under daily cap, and blocks once cap reached
      await service.updateConfig(
        service.config.copyWith(
          mobilePolicy: SmartCacheMobilePolicy.allowAll,
          mobileDailyLimitMb: 1,
        ),
      );
      expect(await service.shouldDownloadPlaybackVideoOnCurrentNetwork(), isTrue);

      await service.persistPlaybackAsset(
        trackKey: 'track-mobile-2',
        trackLabel: 'Track Mobile 2',
        kind: SmartCacheAssetKind.trackCanvas,
        sourceUrl: 'https://cdn.example.com/mobile2.mp4',
        bytes: List<int>.filled(1024 * 1024, 5),
        extension: 'mp4',
      );
      expect(service.stats.mobileBytesUsedToday, greaterThanOrEqualTo(1024 * 1024));
      expect(await service.shouldDownloadPlaybackVideoOnCurrentNetwork(), isFalse);
    });
  });
}

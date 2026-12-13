import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../media_vault/inutix_media_vault_client.dart';
import '../player/fragmented_artwork_mp4.dart';
import '../player/playback_network_pressure.dart';
import 'smart_cache_device_state.dart';
import 'smart_cache_models.dart';
import 'smart_cache_predictive_engine.dart';
import 'smart_cache_store.dart';

typedef SmartCacheBytesDownloader =
    Future<List<int>?> Function(Uri uri, {required int maxBytes});
typedef SmartCacheCanvasUrlLookup =
    Future<Uri?> Function(PredictivePrefetchCandidate candidate);

/// Decision returned by [InutixSmartCacheService.evaluatePrefetchPermission].
@immutable
class SmartCachePrefetchDecision {
  const SmartCachePrefetchDecision.allow() : allowed = true, reason = '';
  const SmartCachePrefetchDecision.deny(this.reason) : allowed = false;

  final bool allowed;
  final String reason;
}

/// Unified controller for **Inutix Smart Cache**.
///
/// Responsibilities:
/// - Instant local-first lookup for covers & Canvas before hitting network.
/// - Deduplicates concurrent downloads (never fetches the same URL twice).
/// - Enforces connectivity & power rules (unmetered Wi-Fi, metered Wi-Fi,
///   mobile data policy + daily cap, low battery pause, expanded charging budget).
/// - Runs predictive habit-based prefetching and active queue lookahead without
///   blocking UI or touching permanent offline downloads.
/// - Enforces Weighted-LRU storage cap after writes.
class InutixSmartCacheService extends ChangeNotifier {
  InutixSmartCacheService({
    required SmartCacheStore store,
    required SmartCacheDeviceStateReader deviceReader,
    InutixPredictiveEngine? predictiveEngine,
    SmartCacheBytesDownloader? downloader,
    SmartCacheCanvasUrlLookup? canvasUrlLookup,
    Future<SharedPreferences> Function()? prefsProvider,
    DateTime Function()? clock,
  }) : this._internal(
         store,
         deviceReader,
         predictiveEngine,
         downloader ?? _defaultDownloader,
         canvasUrlLookup,
         prefsProvider ?? SharedPreferences.getInstance,
         clock ?? DateTime.now,
       );

  InutixSmartCacheService._internal(
    this._store,
    this._deviceReader,
    this._predictiveEngine,
    this._downloader,
    this._canvasUrlLookup,
    this._prefsProvider,
    this._clock,
  );

  static const String _configPrefsKey = 'inutix_smart_cache_config_v1';
  static const String _mobileDayPrefsKey = 'inutix_smart_cache_mobile_day_v1';
  static const String _mobileBytesPrefsKey =
      'inutix_smart_cache_mobile_bytes_v1';
  static const String _lastSyncPrefsKey = 'inutix_smart_cache_last_sync_ms_v1';

  static const int _maxCoverDownloadBytes = 4 * 1024 * 1024;
  static const int _maxCanvasDownloadBytes = 12 * 1024 * 1024;

  final SmartCacheStore _store;
  final SmartCacheDeviceStateReader _deviceReader;
  final InutixPredictiveEngine? _predictiveEngine;
  final SmartCacheBytesDownloader _downloader;
  final SmartCacheCanvasUrlLookup? _canvasUrlLookup;
  final Future<SharedPreferences> Function() _prefsProvider;
  final DateTime Function() _clock;

  SmartCacheConfig _config = const SmartCacheConfig();
  SmartCacheDeviceSnapshot _device = SmartCacheDeviceSnapshot.fallback;
  SmartCacheStats _stats = SmartCacheStats.empty;
  DateTime? _lastSyncAt;
  int _mobileBytesUsedToday = 0;
  String _mobileDayStamp = '';
  int _pendingCount = 0;
  bool _isSyncing = false;
  bool _initialized = false;
  bool _cancelRequested = false;
  String? _lastLookaheadAnchorKey;
  Future<void>? _initFuture;
  final Map<String, Future<File?>> _inFlight = <String, Future<File?>>{};

  SmartCacheConfig get config => _config;
  SmartCacheDeviceSnapshot get deviceSnapshot => _device;
  SmartCacheStats get stats => _stats;
  bool get isSyncing => _isSyncing;
  bool get isInitialized => _initialized;

  Future<void> initialize() {
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      final prefs = await _prefsProvider();
      _config = SmartCacheConfig.decode(prefs.getString(_configPrefsKey));
      _mobileDayStamp = prefs.getString(_mobileDayPrefsKey) ?? _todayStamp();
      _mobileBytesUsedToday =
          _mobileDayStamp == _todayStamp()
              ? (prefs.getInt(_mobileBytesPrefsKey) ?? 0)
              : 0;
      final lastSyncMs = prefs.getInt(_lastSyncPrefsKey);
      _lastSyncAt = lastSyncMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastSyncMs);
    } catch (_) {
      // Keep safe defaults in isolated test environments.
    }
    await _store.ensureReady();
    _initialized = true;
    await _refreshStatusInternal();
  }

  int get effectiveMaxCacheBytes =>
      _config.effectiveMaxBytes(_device.deviceFreeBytes);

  Future<void> updateConfig(SmartCacheConfig next) async {
    await initialize();
    final previousCap = effectiveMaxCacheBytes;
    _config = next;
    final nextCap = effectiveMaxCacheBytes;
    final capShrank = nextCap < previousCap;
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(_configPrefsKey, next.encode());
    } catch (error) {
      if (kDebugMode) debugPrint('[smart_cache_service] ignored: $error');
    }
    if (!next.enabled) {
      cancelPendingPrefetch();
    }
    if (capShrank) {
      await _store.enforceMaxBytes(nextCap);
    }
    await _refreshStatusInternal();
  }

  Future<void> refreshStatus() async {
    await initialize();
    await _refreshStatusInternal();
  }

  Future<void> _refreshStatusInternal() async {
    _device = await _deviceReader.read();
    _stats = await _store.computeStats(
      maxBytes: effectiveMaxCacheBytes,
      deviceFreeBytes: _device.deviceFreeBytes,
      pendingCount: _pendingCount,
      mobileBytesUsedToday: _mobileBytesUsedToday,
      lastSyncAt: _lastSyncAt,
    );
    notifyListeners();
  }

  void cancelPendingPrefetch() {
    _cancelRequested = true;
  }

  /// Stage 5 (Playback): instant local lookup before any network request.
  Future<File?> lookupCachedCover(String sourceUrl) async {
    if (!_config.enabled) return null;
    await initialize();
    return _store.lookupBySourceUrl(sourceUrl);
  }

  /// Synchronous Frame-0 lookup of a cached Canvas/Animated-Cover video file on
  /// disk using the hydrated in-memory index (0 ms, zero SQLite wait).
  ///
  /// When [sourceUrl] is provided, matches strictly by exact URL so a cached
  /// Apple animated cover never masquerades as a Spotify Canvas / video preview
  /// (or vice versa).
  File? lookupCachedCanvasSync({
    required String trackKey,
    Uri? sourceUrl,
    List<String> alternateTrackKeys = const <String>[],
    bool includeRecommendedFallback = true,
    bool excludeAppleAnimated = false,
  }) {
    if (!_config.enabled) return null;
    if (sourceUrl != null) {
      return _store.lookupBySourceUrlSync(sourceUrl.toString());
    }
    final keysToCheck = _expandTrackKeys(trackKey, alternateTrackKeys);
    for (final key in keysToCheck) {
      final primary = _store.lookupByTrackAndKindSync(
        key,
        SmartCacheAssetKind.trackCanvas,
        excludeAppleAnimated: excludeAppleAnimated,
      );
      if (primary != null) return primary;
      if (includeRecommendedFallback) {
        final recommended = _store.lookupByTrackAndKindSync(
          key,
          SmartCacheAssetKind.recommendedCanvas,
          excludeAppleAnimated: excludeAppleAnimated,
        );
        if (recommended != null) return recommended;
      }
    }
    return null;
  }

  static Set<String> _expandTrackKeys(
    String trackKey,
    List<String> alternateTrackKeys,
  ) {
    final keysToCheck = <String>{};
    void addVariants(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      keysToCheck.add(trimmed);
      if (trimmed.startsWith('id:')) {
        final bare = trimmed.substring(3).trim();
        if (bare.isNotEmpty) keysToCheck.add(bare);
      } else if (!trimmed.contains(':') && !trimmed.contains('|')) {
        keysToCheck.add('id:$trimmed');
      }
    }

    addVariants(trackKey);
    for (final alt in alternateTrackKeys) {
      addVariants(alt);
    }
    return keysToCheck;
  }

  Future<File?> lookupCachedCanvas({
    required String trackKey,
    Uri? sourceUrl,
    List<String> alternateTrackKeys = const <String>[],
    bool includeRecommendedFallback = true,
    bool excludeAppleAnimated = false,
  }) async {
    if (!_config.enabled) return null;
    await initialize();
    if (sourceUrl != null) {
      return _store.lookupBySourceUrl(sourceUrl.toString());
    }
    final keysToCheck = _expandTrackKeys(trackKey, alternateTrackKeys);
    for (final key in keysToCheck) {
      final primary = await _store.lookupByTrackAndKind(
        key,
        SmartCacheAssetKind.trackCanvas,
        excludeAppleAnimated: excludeAppleAnimated,
      );
      if (primary != null) return primary;
      if (includeRecommendedFallback) {
        final recommended = await _store.lookupByTrackAndKind(
          key,
          SmartCacheAssetKind.recommendedCanvas,
          excludeAppleAnimated: excludeAppleAnimated,
        );
        if (recommended != null) return recommended;
      }
    }
    return null;
  }

  /// Synchronous check for unmetered Wi-Fi (excludes cellular AND metered Wi-Fi
  /// hotspots so background Canvas harvesting never burns user data).
  bool get isUnmeteredWifiNow =>
      !_device.isOffline &&
      _device.networkKind == SmartCacheNetworkKind.wifiUnmetered;

  /// Refreshes device state and confirms the device is currently on unmetered
  /// Wi-Fi (suitable for multi-track Spotify-style shuffle Canvas harvesting).
  Future<bool> isOnUnmeteredWifi() async {
    if (!_config.enabled) return false;
    await initialize();
    final device = await _deviceReader.read();
    _device = device;
    return !device.isOffline &&
        device.networkKind == SmartCacheNetworkKind.wifiUnmetered;
  }

  /// Synchronous snapshot check mirroring
  /// [shouldDownloadPlaybackVideoOnCurrentNetwork] for UI streaming gates.
  /// Already-cached assets always play offline with 0 bytes regardless of this.
  bool get allowsUncachedPlaybackVideoOnCurrentNetwork {
    if (!_config.enabled) return true;
    if (_device.isOffline) return false;
    if (_device.networkKind == SmartCacheNetworkKind.wifiMetered) {
      return false;
    }
    if (!_device.isMobile) return true;
    if (_config.mobileDailyLimitMb > 0 &&
        _mobileBytesUsedToday >=
            _config.mobileDailyLimitMb * SmartCacheConfig.mb) {
      return false;
    }
    return _config.mobilePolicy == SmartCacheMobilePolicy.allowAll;
  }

  /// Checks whether active playback is allowed to download a NEW uncached
  /// Canvas/video over the current network according to Smart Cache mobile data
  /// policy and daily mobile cap. Already-cached videos always play offline
  /// with 0 bytes of data.
  Future<bool> shouldDownloadPlaybackVideoOnCurrentNetwork() async {
    if (!_config.enabled) return true;
    await initialize();
    final device = await _deviceReader.read();
    _device = device;
    if (device.isOffline) return false;
    if (device.networkKind == SmartCacheNetworkKind.wifiMetered) {
      return false;
    }
    if (!device.isMobile) return true;
    if (_config.mobileDailyLimitMb > 0 &&
        _mobileBytesUsedToday >=
            _config.mobileDailyLimitMb * SmartCacheConfig.mb) {
      return false;
    }
    return _config.mobilePolicy == SmartCacheMobilePolicy.allowAll;
  }

  /// Persists a cover or Canvas already fetched during active playback so
  /// future replays are instant and offline-ready, and accounts for mobile
  /// data consumption when downloaded over cellular / metered connections.
  Future<File?> persistPlaybackAsset({
    required String trackKey,
    required String trackLabel,
    required SmartCacheAssetKind kind,
    required String sourceUrl,
    required List<int> bytes,
    required String extension,
    SmartCachePriority priority = SmartCachePriority.veryHigh,
    double affinityScore = 0.75,
  }) async {
    if (!_config.enabled || bytes.isEmpty) return null;
    await initialize();
    final device = await _deviceReader.read();
    _device = device;
    if (device.isMobile ||
        device.networkKind == SmartCacheNetworkKind.wifiMetered) {
      await _recordMobileBytes(bytes.length);
    }
    final cacheKey = _cacheKeyFor(kind, trackKey, sourceUrl);
    final entry = await _store.putBytes(
      cacheKey: cacheKey,
      trackKey: trackKey,
      trackLabel: trackLabel,
      kind: kind,
      priority: priority,
      bytes: bytes,
      sourceUrl: sourceUrl,
      extension: extension,
      affinityScore: affinityScore,
    );
    await _store.enforceMaxBytes(effectiveMaxCacheBytes);
    await refreshStatus();
    return _store.lookupByCacheKey(entry.cacheKey);
  }

  /// Evaluates connectivity, battery, metered Wi-Fi, and mobile daily cap rules.
  SmartCachePrefetchDecision evaluatePrefetchPermission({
    required SmartCacheAssetKind kind,
    required SmartCacheDeviceSnapshot device,
  }) {
    if (!_config.enabled) {
      return const SmartCachePrefetchDecision.deny(
        'Almacenamiento inteligente desactivado',
      );
    }
    if (device.isOffline) {
      return const SmartCachePrefetchDecision.deny('Sin conexión a internet');
    }
    if (device.isPowerSaveMode || device.isLowBattery) {
      return const SmartCachePrefetchDecision.deny(
        'Pausado por batería baja o ahorro de energía',
      );
    }
    if (_config.preferWhileCharging && !device.isCharging) {
      return const SmartCachePrefetchDecision.deny(
        'Esperando conexión a cargador',
      );
    }
    if (kind.isImage && !_config.autoDownloadCovers) {
      return const SmartCachePrefetchDecision.deny(
        'Descarga automática de portadas desactivada',
      );
    }
    if (kind.isVideo && !_config.autoDownloadCanvas) {
      return const SmartCachePrefetchDecision.deny(
        'Descarga automática de Canvas desactivada',
      );
    }

    if (device.networkKind == SmartCacheNetworkKind.wifiUnmetered) {
      if (!_config.wifiPrefetchEnabled) {
        return const SmartCachePrefetchDecision.deny(
          'Precarga por Wi-Fi desactivada',
        );
      }
      return const SmartCachePrefetchDecision.allow();
    }

    if (device.networkKind == SmartCacheNetworkKind.wifiMetered) {
      if (!_config.wifiPrefetchEnabled) {
        return const SmartCachePrefetchDecision.deny(
          'Precarga por Wi-Fi desactivada',
        );
      }
      // Metered Wi-Fi (hotspot): allow lightweight covers, block heavy Canvas
      if (kind.isVideo) {
        return const SmartCachePrefetchDecision.deny(
          'Red Wi-Fi medida: precarga de Canvas bloqueada',
        );
      }
      return const SmartCachePrefetchDecision.allow();
    }

    if (device.isMobile) {
      if (_config.mobileDailyLimitMb > 0 &&
          _mobileBytesUsedToday >= _config.mobileDailyLimitMb * SmartCacheConfig.mb) {
        return const SmartCachePrefetchDecision.deny(
          'Límite diario de datos móviles alcanzado',
        );
      }
      switch (_config.mobilePolicy) {
        case SmartCacheMobilePolicy.essentialOnly:
          return const SmartCachePrefetchDecision.deny(
            'Datos móviles: solo recursos esenciales',
          );
        case SmartCacheMobilePolicy.coversOnly:
          if (kind.isVideo) {
            return const SmartCachePrefetchDecision.deny(
              'Datos móviles: precarga de Canvas desactivada',
            );
          }
          return const SmartCachePrefetchDecision.allow();
        case SmartCacheMobilePolicy.allowAll:
          if (kind == SmartCacheAssetKind.recommendedCanvas) {
            return const SmartCachePrefetchDecision.deny(
              'Datos móviles: videos recomendados desactivados',
            );
          }
          return const SmartCachePrefetchDecision.allow();
      }
    }

    return const SmartCachePrefetchDecision.deny('Tipo de red no verificado');
  }

  /// Runs a controlled, deduplicated predictive prefetch pass based on local
  /// listening habits. Safe to call manually from Settings or on app resume.
  Future<int> runPredictivePrefetch({int? maxItemsOverride}) async {
    await initialize();
    if (_isSyncing) return 0;

    final device = await _deviceReader.read();
    _device = device;
    if (!_config.enabled || device.isOffline || device.isLowBattery) {
      await refreshStatus();
      return 0;
    }

    final engine = _predictiveEngine;
    if (engine == null) {
      await refreshStatus();
      return 0;
    }

    _isSyncing = true;
    _cancelRequested = false;
    var downloaded = 0;

    try {
      // Expanded budget while charging on unmetered Wi-Fi; conservative otherwise
      final maxTracks =
          maxItemsOverride ??
          (device.isCharging &&
                  device.networkKind == SmartCacheNetworkKind.wifiUnmetered
              ? 35
              : (device.networkKind == SmartCacheNetworkKind.wifiUnmetered
                  ? 18
                  : 6));

      final candidates = await engine.predictCandidates(
        maxCandidates: maxTracks,
      );
      _pendingCount = candidates.length;
      notifyListeners();

      for (final candidate in candidates) {
        if (_cancelRequested) break;
        final liveDevice = await _deviceReader.read();
        _device = liveDevice;

        // 1. Cover prefetch
        final coverUrl = candidate.thumbnailUrl;
        if (coverUrl != null && coverUrl.startsWith('http')) {
          final decision = evaluatePrefetchPermission(
            kind: SmartCacheAssetKind.trackCover,
            device: liveDevice,
          );
          if (decision.allowed) {
            final ok = await _prefetchSingle(
              trackKey: candidate.trackKey,
              trackLabel: candidate.displayLabel,
              kind: SmartCacheAssetKind.trackCover,
              priority: candidate.coverPriority,
              uri: Uri.tryParse(coverUrl),
              affinityScore: candidate.affinityScore,
              device: liveDevice,
              maxBytes: _maxCoverDownloadBytes,
            );
            if (ok) downloaded++;
          }
        }

        // 2. Canvas prefetch (when resolver is wired and policy allows video)
        final canvasLookup = _canvasUrlLookup;
        if (!_cancelRequested && canvasLookup != null) {
          final decision = evaluatePrefetchPermission(
            kind: SmartCacheAssetKind.trackCanvas,
            device: liveDevice,
          );
          if (decision.allowed) {
            final canvasUri = await canvasLookup(candidate);
            if (canvasUri != null) {
              final ok = await _prefetchSingle(
                trackKey: candidate.trackKey,
                trackLabel: candidate.displayLabel,
                kind: SmartCacheAssetKind.trackCanvas,
                priority: candidate.canvasPriority,
                uri: canvasUri,
                affinityScore: candidate.affinityScore,
                device: liveDevice,
                maxBytes: _maxCanvasDownloadBytes,
              );
              if (ok) downloaded++;
            }
          }
        }

        _pendingCount = (_pendingCount - 1).clamp(0, 10000);
      }

      await _store.enforceMaxBytes(effectiveMaxCacheBytes);
      _lastSyncAt = _clock();
      try {
        final prefs = await _prefsProvider();
        await prefs.setInt(
          _lastSyncPrefsKey,
          _lastSyncAt!.millisecondsSinceEpoch,
        );
      } catch (error) {
      if (kDebugMode) debugPrint('[smart_cache_service] ignored: $error');
    }
    } finally {
      _pendingCount = 0;
      _isSyncing = false;
      await refreshStatus();
    }
    return downloaded;
  }

  /// Reloads Smart Cache config after a cloud backup restore and schedules a
  /// silent Wi-Fi warmup so a freshly reinstalled app prepares the user's
  /// restored favorites automatically.
  Future<void> onCloudBackupRestored() async {
    await initialize();
    try {
      final prefs = await _prefsProvider();
      _config = SmartCacheConfig.decode(prefs.getString(_configPrefsKey));
    } catch (error) {
      if (kDebugMode) debugPrint('[smart_cache_service] ignored: $error');
    }
    await _refreshStatusInternal();
    await maybeRunBackgroundAutoPrefetch(force: true);
  }

  /// Runs a silent predictive prefetch only when on unmetered Wi-Fi (respecting
  /// battery/charging preferences) and at most once per [minInterval].
  Future<int> maybeRunBackgroundAutoPrefetch({
    Duration minInterval = const Duration(hours: 6),
    bool force = false,
  }) async {
    await initialize();
    if (!_config.enabled || !_config.wifiPrefetchEnabled || _isSyncing) {
      return 0;
    }
    final last = _lastSyncAt;
    if (!force && last != null && _clock().difference(last) < minInterval) {
      return 0;
    }
    final device = await _deviceReader.read();
    _device = device;
    if (device.networkKind != SmartCacheNetworkKind.wifiUnmetered) {
      return 0;
    }
    if (device.isLowBattery || device.isPowerSaveMode) {
      return 0;
    }
    if (_config.preferWhileCharging && !device.isCharging) {
      return 0;
    }
    return runPredictivePrefetch();
  }

  /// Queue lookahead: prefetches covers first (Priority Medium-High), then
  /// Canvas sequentially one track at a time (Priority Low) on unmetered Wi-Fi.
  /// Always yields immediately whenever audio is loading, low on buffer
  /// headroom, or the network is slow so playback never stutters.
  Future<void> prefetchQueueLookahead(
    List<PredictivePrefetchCandidate> upcoming, {
    String? anchorTrackKey,
    int maxTracks = 2,
  }) async {
    if (!_config.enabled || upcoming.isEmpty) return;
    if (PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) return;
    if (anchorTrackKey != null &&
        anchorTrackKey.isNotEmpty &&
        anchorTrackKey == _lastLookaheadAnchorKey) {
      return;
    }
    _lastLookaheadAnchorKey = anchorTrackKey;
    await initialize();
    if (PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
      _lastLookaheadAnchorKey = null;
      return;
    }
    final device = await _deviceReader.read();
    _device = device;
    final batch = upcoming.take(maxTracks).toList(growable: false);

    // Phase 1 (Priority Medium-High): lightweight HD covers first, one by one.
    for (final item in batch) {
      if (PlaybackNetworkPressure.instance.isAudioLoading ||
          PlaybackNetworkPressure.instance.isSlowNetwork) {
        _lastLookaheadAnchorKey = null;
        return;
      }
      final url = item.thumbnailUrl;
      if (url != null && url.startsWith('http')) {
        final coverDecision = evaluatePrefetchPermission(
          kind: SmartCacheAssetKind.trackCover,
          device: device,
        );
        if (coverDecision.allowed) {
          await _prefetchSingle(
            trackKey: item.trackKey,
            trackLabel: item.displayLabel,
            kind: SmartCacheAssetKind.trackCover,
            priority: SmartCachePriority.veryHigh,
            uri: Uri.tryParse(url),
            affinityScore: 0.9,
            device: device,
            maxBytes: _maxCoverDownloadBytes,
          );
        }
      }
    }

    // Phase 2 (Priority Low): Canvas video loops strictly sequentially, only
    // while audio has healthy buffer headroom and link is unmetered Wi-Fi.
    final canvasLookup = _canvasUrlLookup;
    if (canvasLookup == null ||
        device.networkKind != SmartCacheNetworkKind.wifiUnmetered) {
      return;
    }
    for (final item in batch) {
      if (PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
        _lastLookaheadAnchorKey = null;
        return;
      }
      final canvasDecision = evaluatePrefetchPermission(
        kind: SmartCacheAssetKind.trackCanvas,
        device: device,
      );
      if (!canvasDecision.allowed) continue;
      try {
        final uri = await canvasLookup(item);
        if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
          continue;
        }
        if (PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals) {
          _lastLookaheadAnchorKey = null;
          return;
        }
        await _prefetchSingle(
          trackKey: item.trackKey,
          trackLabel: item.displayLabel,
          kind: SmartCacheAssetKind.trackCanvas,
          priority: SmartCachePriority.high,
          uri: uri,
          affinityScore: 0.9,
          device: device,
          maxBytes: _maxCanvasDownloadBytes,
        );
      } catch (error) {
      if (kDebugMode) debugPrint('[smart_cache_service] ignored: $error');
    }
    }
  }

  Future<bool> _prefetchSingle({
    required String trackKey,
    required String trackLabel,
    required SmartCacheAssetKind kind,
    required SmartCachePriority priority,
    required Uri? uri,
    required double affinityScore,
    required SmartCacheDeviceSnapshot device,
    required int maxBytes,
  }) async {
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return false;
    }
    final sourceUrl = uri.toString();
    final cacheKey = _cacheKeyFor(kind, trackKey, sourceUrl);

    // Already cached locally? Zero duplicate network download.
    final existing = await _store.lookupByCacheKey(cacheKey);
    if (existing != null) return false;

    // Already downloading right now? Share in-flight future (zero duplicate requests).
    final existingInFlight = _inFlight[cacheKey];
    if (existingInFlight != null) {
      await existingInFlight;
      return false;
    }

    var saved = false;
    final completer = Completer<File?>();
    _inFlight[cacheKey] = completer.future;
    unawaited(
      () async {
        File? resultFile;
        try {
          final bytes = await _downloader(uri, maxBytes: maxBytes);
          if (bytes == null || bytes.isEmpty) {
            await _store.logHistory(
              trackLabel: trackLabel,
              kind: kind,
              status: 'error',
              bytes: 0,
              reason: 'Respuesta vacía o excedió el límite',
            );
            return;
          }

          if (device.isMobile) {
            await _recordMobileBytes(bytes.length);
          }

          final ext = kind.isVideo ? 'mp4' : _guessImageExtension(uri.path);
          var bytesToPersist = bytes;
          if (kind.isVideo && uri.host == 'mvod.itunes.apple.com') {
            final repaired = repairedFragmentedArtworkMp4(
              Uint8List.fromList(bytes),
            );
            if (repaired != null) {
              bytesToPersist = repaired;
            }
          }
          final entry = await _store.putBytes(
            cacheKey: cacheKey,
            trackKey: trackKey,
            trackLabel: trackLabel,
            kind: kind,
            priority: priority,
            bytes: bytesToPersist,
            sourceUrl: sourceUrl,
            extension: ext,
            affinityScore: affinityScore,
          );
          await _store.logHistory(
            trackLabel: trackLabel,
            kind: kind,
            status: 'cached',
            bytes: entry.bytes,
            reason: device.networkKind.labelEs,
          );
          saved = true;
          resultFile = await _store.lookupByCacheKey(entry.cacheKey);
        } catch (_) {
          await _store.logHistory(
            trackLabel: trackLabel,
            kind: kind,
            status: 'error',
            bytes: 0,
            reason: 'Error de red durante precarga',
          );
        } finally {
          _inFlight.remove(cacheKey);
          if (!completer.isCompleted) {
            completer.complete(resultFile);
          }
        }
      }(),
    );

    await completer.future;
    return saved;
  }

  Future<List<SmartCacheEntry>> listStoredResources({int limit = 150}) async {
    await initialize();
    return _store.listEntries(limit: limit);
  }

  Future<List<SmartCacheHistoryItem>> listHistory({int limit = 60}) async {
    await initialize();
    return _store.listHistory(limit: limit);
  }

  Future<void> removeStoredResource(String cacheKey) async {
    await initialize();
    await _store.deleteEntry(cacheKey);
    await refreshStatus();
  }

  /// Deletes ONLY automatic Smart Cache files. Permanent offline downloads are
  /// stored in a separate directory and are NEVER modified.
  Future<void> clearAutomaticCache() async {
    await initialize();
    cancelPendingPrefetch();
    await _store.clearAllAutomaticCache();
    await refreshStatus();
  }

  Future<void> _recordMobileBytes(int deltaBytes) async {
    final today = _todayStamp();
    if (_mobileDayStamp != today) {
      _mobileDayStamp = today;
      _mobileBytesUsedToday = 0;
    }
    _mobileBytesUsedToday += deltaBytes;
    try {
      final prefs = await _prefsProvider();
      await prefs.setString(_mobileDayPrefsKey, _mobileDayStamp);
      await prefs.setInt(_mobileBytesPrefsKey, _mobileBytesUsedToday);
    } catch (error) {
      if (kDebugMode) debugPrint('[smart_cache_service] ignored: $error');
    }
  }

  String _todayStamp() {
    final now = _clock();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  static String _cacheKeyFor(
    SmartCacheAssetKind kind,
    String trackKey,
    String sourceUrl,
  ) {
    final stableUrl = canonicalVisualAssetKey(sourceUrl);
    final hash = sha256.convert('$trackKey|$stableUrl'.codeUnits).toString();
    return '${kind.dbValue}:$hash';
  }

  static String _guessImageExtension(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.webp')) return 'webp';
    if (lower.endsWith('.png')) return 'png';
    return 'jpg';
  }

  static HttpClient? _sharedDownloadClient;

  /// Closes pooled keep-alive sockets after a live network transport change
  /// (`Wi-Fi <-> Mobile Data`) so Smart Cache downloads never hang on dead sockets.
  static void resetSharedHttpClient() {
    final stale = _sharedDownloadClient;
    _sharedDownloadClient = null;
    stale?.close(force: true);
  }

  static HttpClient _downloadClient() {
    return _sharedDownloadClient ??= (HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 4);
  }

  static Future<List<int>?> _defaultDownloader(
    Uri uri, {
    required int maxBytes,
  }) async {
    final client = _downloadClient();
    HttpClientRequest? req;
    try {
      req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.userAgentHeader, 'InutixMusicSmartCache/1.0');
      final resp = await req.close().timeout(const Duration(seconds: 15));
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return null;
      }
      final contentLen = resp.contentLength;
      if (contentLen > 0 && contentLen > maxBytes) {
        await resp.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 20))) {
        if (builder.length + chunk.length > maxBytes) {
          req.abort();
          return null;
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      try {
        req?.abort();
      } catch (error) {
      if (kDebugMode) debugPrint('[smart_cache_service] ignored: $error');
    }
      return null;
    }
  }
}

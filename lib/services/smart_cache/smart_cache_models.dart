import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Resource categories managed exclusively by automatic Inutix Smart Cache.
/// Permanent user-initiated offline downloads live in a completely separate
/// directory and are NEVER touched by Smart Cache eviction or clearing.
enum SmartCacheAssetKind {
  trackCover('track_cover', 'Portada'),
  trackCanvas('track_canvas', 'Canvas'),
  artistCover('artist_cover', 'Artista'),
  playlistCover('playlist_cover', 'Playlist'),
  recommendedCanvas('recommended_canvas', 'Canvas recomendado');

  const SmartCacheAssetKind(this.dbValue, this.labelEs);

  final String dbValue;
  final String labelEs;

  bool get isVideo =>
      this == SmartCacheAssetKind.trackCanvas ||
      this == SmartCacheAssetKind.recommendedCanvas;

  bool get isImage => !isVideo;

  static SmartCacheAssetKind fromDb(String value) {
    for (final kind in values) {
      if (kind.dbValue == value) return kind;
    }
    return SmartCacheAssetKind.trackCover;
  }
}

/// Priority tiers aligned with the Inutix Smart Cache specification.
enum SmartCachePriority {
  veryHigh(4, 'Muy alta'),
  high(3, 'Alta'),
  medium(2, 'Media'),
  low(1, 'Baja');

  const SmartCachePriority(this.weight, this.labelEs);

  final int weight;
  final String labelEs;

  static SmartCachePriority fromWeight(int weight) {
    for (final p in values) {
      if (p.weight == weight) return p;
    }
    return SmartCachePriority.medium;
  }
}

/// Mobile data behavior for Smart Cache.
enum SmartCacheMobilePolicy {
  /// Default: never prefetch Canvas or recommendations on cellular; only use
  /// already-cached assets and download essential artwork during active play.
  essentialOnly('essential_only', 'Solo esenciales'),

  /// Allow cover artwork prefetch on cellular (within daily cap), block Canvas.
  coversOnly('covers_only', 'Solo portadas'),

  /// Allow both covers and Canvas on cellular (still respects daily cap).
  allowAll('allow_all', 'Permitir todo');

  const SmartCacheMobilePolicy(this.storageValue, this.labelEs);

  final String storageValue;
  final String labelEs;

  static SmartCacheMobilePolicy fromStorage(String? value) {
    for (final policy in values) {
      if (policy.storageValue == value) return policy;
    }
    return SmartCacheMobilePolicy.essentialOnly;
  }
}

/// Network transport & power snapshot used by Smart Cache guardrails.
enum SmartCacheNetworkKind {
  wifiUnmetered('Wi-Fi ilimitado'),
  wifiMetered('Wi-Fi medido'),
  mobile('Datos móviles'),
  offline('Sin conexión'),
  unknown('Red desconocida');

  const SmartCacheNetworkKind(this.labelEs);

  final String labelEs;
}

@immutable
class SmartCacheDeviceSnapshot {
  const SmartCacheDeviceSnapshot({
    required this.networkKind,
    required this.isMetered,
    required this.batteryPct,
    required this.isCharging,
    required this.isPowerSaveMode,
    required this.deviceFreeBytes,
  });

  static const fallback = SmartCacheDeviceSnapshot(
    networkKind: SmartCacheNetworkKind.unknown,
    isMetered: true,
    batteryPct: 100,
    isCharging: false,
    isPowerSaveMode: false,
    deviceFreeBytes: 0,
  );

  final SmartCacheNetworkKind networkKind;
  final bool isMetered;
  final int batteryPct;
  final bool isCharging;
  final bool isPowerSaveMode;
  final int deviceFreeBytes;

  bool get isLowBattery => !isCharging && batteryPct > 0 && batteryPct <= 20;
  bool get isOffline => networkKind == SmartCacheNetworkKind.offline;
  bool get isWifi =>
      networkKind == SmartCacheNetworkKind.wifiUnmetered ||
      networkKind == SmartCacheNetworkKind.wifiMetered;
  bool get isMobile => networkKind == SmartCacheNetworkKind.mobile;
}

/// Persisted user configuration for Inutix Smart Cache.
@immutable
class SmartCacheConfig {
  const SmartCacheConfig({
    this.enabled = true,
    this.wifiPrefetchEnabled = true,
    this.autoDownloadCovers = true,
    this.autoDownloadCanvas = true,
    this.preferWhileCharging = false,
    this.mobilePolicy = SmartCacheMobilePolicy.essentialOnly,
    this.mobileDailyLimitMb = 50,
    this.autoScaleCap = true,
    this.maxCacheBytes = defaultMaxCacheBytes,
    this.mediaVaultBaseUrl = '',
  });

  static const int mb = 1024 * 1024;
  static const int gb = 1024 * mb;

  static const int defaultMaxCacheBytes = 1536 * mb;
  static const int minCustomCacheBytes = 50 * mb;
  static const int maxAutoCacheBytes = 5 * gb;
  static const int maxCustomCacheBytes = 8 * gb;

  /// Dynamically picks an optimal Smart Cache storage cap (up to 5 GB) based
  /// on available free device storage while always preserving comfortable
  /// headroom on the device.
  static int recommendedCapBytesForFreeSpace(int deviceFreeBytes) {
    if (deviceFreeBytes <= 0) return defaultMaxCacheBytes;
    if (deviceFreeBytes < 4 * gb) return 500 * mb;
    if (deviceFreeBytes < 10 * gb) return 1 * gb;
    if (deviceFreeBytes < 20 * gb) return 2 * gb;
    if (deviceFreeBytes < 35 * gb) return 3 * gb;
    if (deviceFreeBytes < 50 * gb) return 4 * gb;
    return maxAutoCacheBytes;
  }

  static const List<int> presetCapBytes = <int>[
    500 * mb,
    1 * gb,
    2 * gb,
    3 * gb,
    4 * gb,
    5 * gb,
  ];

  static const List<int> mobileDailyCapPresetsMb = <int>[
    25,
    50,
    100,
    250,
    0, // 0 = sin límite explícito (sigue respetando mobilePolicy)
  ];

  final bool enabled;
  final bool wifiPrefetchEnabled;
  final bool autoDownloadCovers;
  final bool autoDownloadCanvas;
  final bool preferWhileCharging;
  final SmartCacheMobilePolicy mobilePolicy;
  final int mobileDailyLimitMb;
  final bool autoScaleCap;
  final int maxCacheBytes;

  /// Effective cap honoring [autoScaleCap] when enabled and [deviceFreeBytes]
  /// is reported by the host OS.
  int effectiveMaxBytes(int deviceFreeBytes) => autoScaleCap
      ? recommendedCapBytesForFreeSpace(deviceFreeBytes)
      : maxCacheBytes;

  /// Optional private Inutix Media Vault base URL (e.g. https://api.inutix.com)
  /// per HANDOFF_CONTRACT.md. Empty string means local Smart Cache + existing
  /// upstream resolvers only.
  final String mediaVaultBaseUrl;

  SmartCacheConfig copyWith({
    bool? enabled,
    bool? wifiPrefetchEnabled,
    bool? autoDownloadCovers,
    bool? autoDownloadCanvas,
    bool? preferWhileCharging,
    SmartCacheMobilePolicy? mobilePolicy,
    int? mobileDailyLimitMb,
    bool? autoScaleCap,
    int? maxCacheBytes,
    String? mediaVaultBaseUrl,
  }) {
    return SmartCacheConfig(
      enabled: enabled ?? this.enabled,
      wifiPrefetchEnabled: wifiPrefetchEnabled ?? this.wifiPrefetchEnabled,
      autoDownloadCovers: autoDownloadCovers ?? this.autoDownloadCovers,
      autoDownloadCanvas: autoDownloadCanvas ?? this.autoDownloadCanvas,
      preferWhileCharging: preferWhileCharging ?? this.preferWhileCharging,
      mobilePolicy: mobilePolicy ?? this.mobilePolicy,
      mobileDailyLimitMb: mobileDailyLimitMb ?? this.mobileDailyLimitMb,
      autoScaleCap: autoScaleCap ?? this.autoScaleCap,
      maxCacheBytes: maxCacheBytes ?? this.maxCacheBytes,
      mediaVaultBaseUrl: mediaVaultBaseUrl ?? this.mediaVaultBaseUrl,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'wifiPrefetchEnabled': wifiPrefetchEnabled,
    'autoDownloadCovers': autoDownloadCovers,
    'autoDownloadCanvas': autoDownloadCanvas,
    'preferWhileCharging': preferWhileCharging,
    'mobilePolicy': mobilePolicy.storageValue,
    'mobileDailyLimitMb': mobileDailyLimitMb,
    'autoScaleCap': autoScaleCap,
    'maxCacheBytes': maxCacheBytes,
    'mediaVaultBaseUrl': mediaVaultBaseUrl,
  };

  String encode() => jsonEncode(toJson());

  static SmartCacheConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SmartCacheConfig();
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final rawCap = (map['maxCacheBytes'] as num?)?.toInt();
      // Migrate legacy unmodified 500 MB default automatically to adaptive
      // device-aware scaling (up to 5 GB) unless the user picked a custom cap.
      final autoScale =
          map['autoScaleCap'] as bool? ??
          (rawCap == null || rawCap == 500 * mb);
      final cap = rawCap ?? defaultMaxCacheBytes;
      return SmartCacheConfig(
        enabled: map['enabled'] as bool? ?? true,
        wifiPrefetchEnabled: map['wifiPrefetchEnabled'] as bool? ?? true,
        autoDownloadCovers: map['autoDownloadCovers'] as bool? ?? true,
        autoDownloadCanvas: map['autoDownloadCanvas'] as bool? ?? true,
        preferWhileCharging: map['preferWhileCharging'] as bool? ?? false,
        mobilePolicy: SmartCacheMobilePolicy.fromStorage(
          map['mobilePolicy'] as String?,
        ),
        mobileDailyLimitMb: (map['mobileDailyLimitMb'] as num?)?.toInt() ?? 50,
        autoScaleCap: autoScale,
        maxCacheBytes: cap.clamp(minCustomCacheBytes, maxCustomCacheBytes),
        mediaVaultBaseUrl: (map['mediaVaultBaseUrl'] as String? ?? '').trim(),
      );
    } catch (_) {
      return const SmartCacheConfig();
    }
  }
}

@immutable
class SmartCacheEntry {
  const SmartCacheEntry({
    required this.cacheKey,
    required this.trackKey,
    required this.trackLabel,
    required this.kind,
    required this.priority,
    required this.relPath,
    required this.bytes,
    required this.sha256,
    required this.sourceUrl,
    required this.affinityScore,
    required this.hitCount,
    required this.lastAccessedMs,
    required this.createdMs,
  });

  final String cacheKey;
  final String trackKey;
  final String trackLabel;
  final SmartCacheAssetKind kind;
  final SmartCachePriority priority;
  final String relPath;
  final int bytes;
  final String sha256;
  final String sourceUrl;
  final double affinityScore;
  final int hitCount;
  final int lastAccessedMs;
  final int createdMs;

  /// Weighted retention score used during LRU eviction: higher score = kept
  /// longer; lowest score is evicted first when the cache cap is exceeded.
  double retentionScore({required int nowMs}) {
    final ageHours = ((nowMs - lastAccessedMs).clamp(0, 1 << 30)) / 3600000.0;
    // Exponential-like recency decay (0..30)
    final recency = 30.0 / (1.0 + (ageHours / 24.0));
    // Priority dominates so recent covers outlive unplayed recommended Canvas
    final priorityPart = priority.weight * 40.0;
    // Musical preference affinity (0..1 -> 0..35)
    final affinityPart = affinityScore.clamp(0.0, 1.0) * 35.0;
    // Replay frequency bonus (capped at 20)
    final freqPart = (hitCount * 3.0).clamp(0.0, 20.0);
    // Large files incur a mild penalty so 1 stale 2 MB video yields before 40 covers
    final sizePenalty = (bytes / (1024 * 1024)) * 4.5;
    return priorityPart + affinityPart + recency + freqPart - sizePenalty;
  }
}

@immutable
class SmartCacheHistoryItem {
  const SmartCacheHistoryItem({
    required this.id,
    required this.trackLabel,
    required this.kind,
    required this.status,
    required this.bytes,
    required this.reason,
    required this.createdMs,
  });

  final int id;
  final String trackLabel;
  final SmartCacheAssetKind kind;
  final String status; // cached | skipped | paused | error | evicted
  final int bytes;
  final String reason;
  final int createdMs;
}

@immutable
class SmartCacheStats {
  const SmartCacheStats({
    required this.usedBytes,
    required this.maxBytes,
    required this.deviceFreeBytes,
    required this.coverCount,
    required this.canvasCount,
    required this.pendingCount,
    required this.mobileBytesUsedToday,
    required this.lastSyncAt,
  });

  static const empty = SmartCacheStats(
    usedBytes: 0,
    maxBytes: SmartCacheConfig.defaultMaxCacheBytes,
    deviceFreeBytes: 0,
    coverCount: 0,
    canvasCount: 0,
    pendingCount: 0,
    mobileBytesUsedToday: 0,
    lastSyncAt: null,
  );

  final int usedBytes;
  final int maxBytes;
  final int deviceFreeBytes;
  final int coverCount;
  final int canvasCount;
  final int pendingCount;
  final int mobileBytesUsedToday;
  final DateTime? lastSyncAt;

  double get fillFraction =>
      maxBytes <= 0 ? 0.0 : (usedBytes / maxBytes).clamp(0.0, 1.0);
}

@immutable
class PredictivePrefetchCandidate {
  const PredictivePrefetchCandidate({
    required this.trackKey,
    required this.title,
    required this.artist,
    required this.album,
    required this.thumbnailUrl,
    required this.videoId,
    required this.durationMs,
    required this.affinityScore,
    required this.coverPriority,
    required this.canvasPriority,
    required this.reason,
  });

  final String trackKey;
  final String title;
  final String artist;
  final String album;
  final String? thumbnailUrl;
  final String? videoId;
  final int durationMs;
  final double affinityScore;
  final SmartCachePriority coverPriority;
  final SmartCachePriority canvasPriority;
  final String reason;

  String get displayLabel =>
      artist.trim().isEmpty ? title : '$artist — $title';
}

String formatSmartCacheBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../audio_sources/audio_network_monitor.dart';
import '../audio_sources/audio_source_policy.dart';
import 'smart_cache_models.dart';

typedef SmartCacheDeviceReader = Future<SmartCacheDeviceSnapshot> Function();

/// Cross-platform device state reader for Inutix Smart Cache.
///
/// On Android, queries native `inutil_music/smart_cache_device` MethodChannel
/// which inspects `ConnectivityManager.isActiveNetworkMetered`, `BatteryManager`,
/// `PowerManager.isPowerSaveMode`, and `StatFs` available bytes.
/// On Desktop/Web/Tests, safely falls back to [AudioNetworkMonitor].
class SmartCacheDeviceStateReader {
  SmartCacheDeviceStateReader({
    this.networkMonitor,
    this.overrideReader,
  });

  static const MethodChannel _channel = MethodChannel(
    'inutil_music/smart_cache_device',
  );

  final AudioNetworkMonitor? networkMonitor;
  final SmartCacheDeviceReader? overrideReader;

  Future<SmartCacheDeviceSnapshot> read() async {
    final override = overrideReader;
    if (override != null) {
      return override();
    }

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel
            .invokeMapMethod<String, dynamic>('getDeviceState')
            .timeout(const Duration(seconds: 2));
        if (raw != null) {
          return _parseAndroidMap(raw);
        }
      } catch (_) {
        // Fall through to cross-platform connectivity monitor.
      }
    }

    final monitor = networkMonitor;
    if (monitor != null) {
      final kind = await monitor.current();
      return _snapshotFromAudioKind(kind);
    }

    return const SmartCacheDeviceSnapshot(
      networkKind: SmartCacheNetworkKind.wifiUnmetered,
      isMetered: false,
      batteryPct: 100,
      isCharging: true,
      isPowerSaveMode: false,
      deviceFreeBytes: 0,
    );
  }

  SmartCacheDeviceSnapshot _parseAndroidMap(Map<String, dynamic> map) {
    final transport = (map['transport'] as String? ?? 'unknown').toLowerCase();
    final isMetered = map['isMetered'] as bool? ?? true;
    final batteryPct = (map['batteryPct'] as num?)?.toInt() ?? 100;
    final isCharging = map['isCharging'] as bool? ?? false;
    final isPowerSave = map['isPowerSaveMode'] as bool? ?? false;
    final freeBytes = (map['freeBytes'] as num?)?.toInt() ?? 0;

    final SmartCacheNetworkKind kind = switch (transport) {
      'offline' => SmartCacheNetworkKind.offline,
      'mobile' => SmartCacheNetworkKind.mobile,
      'wifi' || 'ethernet' =>
        isMetered
            ? SmartCacheNetworkKind.wifiMetered
            : SmartCacheNetworkKind.wifiUnmetered,
      _ => SmartCacheNetworkKind.unknown,
    };

    return SmartCacheDeviceSnapshot(
      networkKind: kind,
      isMetered: isMetered,
      batteryPct: batteryPct.clamp(0, 100),
      isCharging: isCharging,
      isPowerSaveMode: isPowerSave,
      deviceFreeBytes: freeBytes < 0 ? 0 : freeBytes,
    );
  }

  SmartCacheDeviceSnapshot _snapshotFromAudioKind(AudioNetworkKind kind) {
    final mapped = switch (kind) {
      AudioNetworkKind.wifi => SmartCacheNetworkKind.wifiUnmetered,
      AudioNetworkKind.mobile => SmartCacheNetworkKind.mobile,
      AudioNetworkKind.offline => SmartCacheNetworkKind.offline,
      AudioNetworkKind.unknown => SmartCacheNetworkKind.unknown,
    };
    return SmartCacheDeviceSnapshot(
      networkKind: mapped,
      isMetered:
          mapped == SmartCacheNetworkKind.mobile ||
          mapped == SmartCacheNetworkKind.unknown,
      batteryPct: 100,
      isCharging: !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS),
      isPowerSaveMode: false,
      deviceFreeBytes: 0,
    );
  }
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../services/audio_sources/audio_network_monitor.dart';
import '../../../../services/audio_sources/audio_source_policy.dart';
import '../../../../services/downloader/audio_stream_resolver.dart';
import '../../../../services/hifi/hifi_multi_instance_audio_resolver.dart';
import '../../../../services/jiosaavn/jiosaavn_audio_resolver.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../domain/entities/track_info.dart';
import 'music_providers.dart';

typedef AudioSourceUpgradeLookup =
    Future<AudioStreamResolution?> Function(
      TrackInfo track, {
      int? currentBitrate,
      bool Function()? shouldContinue,
    });

final audioSourceUsesSingleProfileProvider = Provider<bool>(
  (ref) => AppPlatform.isDesktop,
);

final audioSourcePolicyProvider = Provider<AudioSourcePolicy>((ref) {
  final settings = ref.watch(settingsControllerProvider).value;
  return AudioSourcePolicy(
    // Enable automatic superior-quality upgrades on fast Wi-Fi by default so
    // listeners get 320 kbps / Lossless FLAC transparently without tweaking
    // hidden toggles, while weak links automatically drop to <=54–76 kbps Opus.
    jioSaavnEnabled: settings?.jioSaavnEnabled ?? true,
    wifiAudioQuality: settings?.wifiAudioQuality ?? AudioQualityProfile.high,
    mobileAudioQuality:
        settings?.mobileAudioQuality ?? AudioQualityProfile.standard,
    useSingleProfile: ref.watch(audioSourceUsesSingleProfileProvider),
  );
});

final audioNetworkMonitorProvider = Provider<AudioNetworkMonitor>((ref) {
  final monitor = AudioNetworkMonitor();
  ref.onDispose(() => unawaited(monitor.dispose()));
  return monitor;
});

final jioSaavnAudioResolverProvider = Provider<JioSaavnAudioResolver>((ref) {
  final resolver = JioSaavnAudioResolver();
  ref.onDispose(() => unawaited(resolver.dispose()));
  return resolver;
});

final hiFiUpgradeAudioResolverProvider =
    Provider<HiFiMultiInstanceAudioResolver>((ref) {
      final resolver = HiFiMultiInstanceAudioResolver(
        preferLowBitrate: () =>
            PlaybackNetworkPressure.instance.preferLowBandwidth,
        preferHighQuality: () =>
            PlaybackNetworkPressure.instance.preferSuperiorQuality,
      );
      ref.onDispose(() => unawaited(resolver.dispose()));
      return resolver;
    });

final audioSourceUpgradeLookupProvider = Provider<AudioSourceUpgradeLookup>((
  ref,
) {
  final jio = ref.watch(jioSaavnAudioResolverProvider);
  if (AppPlatform.isFlutterTest) {
    return jio.findUpgrade;
  }
  final hifi = ref.watch(hiFiUpgradeAudioResolverProvider);
  return (
    TrackInfo track, {
    int? currentBitrate,
    bool Function()? shouldContinue,
  }) async {
    if (PlaybackNetworkPressure.instance.preferLowBandwidth) return null;
    // Try JioSaavn 320 kbps first, then HiFi Lossless/320k for fast Wi-Fi!
    final jioHit = await jio.findUpgrade(
      track,
      currentBitrate: currentBitrate,
      shouldContinue: shouldContinue,
    );
    if (jioHit != null && jioHit.isUsable) return jioHit;
    if (shouldContinue != null && !shouldContinue()) return null;
    if (!PlaybackNetworkPressure.instance.preferSuperiorQuality) return null;
    if (!hifi.hasConfiguredInstances) return null;
    try {
      final hifiHit = await hifi.resolveWhileCurrent(
        track,
        shouldContinue: shouldContinue,
      );
      if (hifiHit.isUsable &&
          (hifiHit.bitrate ?? 0) > (currentBitrate ?? 160000)) {
        return hifiHit;
      }
    } catch (_) {
      // Silent fallback to the primary stream — zero user disruption.
    }
    return null;
  };
});

/// Maximum wait budget to resolve High Quality audio (JioSaavn 320 kbps) in
/// parallel with YouTube BEFORE starting playback so the song begins directly
/// in 320 kbps with zero mid-song cuts. `null` disables upfront pre-resolution.
final audioQualityPreResolveTimeoutProvider = Provider<Duration?>(
  (ref) =>
      AppPlatform.isFlutterTest ? null : const Duration(milliseconds: 1400),
);

/// Whether an already-playing standard stream may hot-swap to a higher-bitrate
/// deck mid-song. Disabled in production to eliminate audible mid-song
/// micro-cuts; kept enabled in Flutter tests to preserve dual-deck coverage.
final audioQualityMidPlaybackSwapEnabledProvider = Provider<bool>(
  (ref) => AppPlatform.isFlutterTest,
);

class AudioQualityUpgradeState {
  const AudioQualityUpgradeState({this.queueEntryId, this.active = false});

  final String? queueEntryId;
  final bool active;
}

final audioQualityUpgradeStateProvider =
    NotifierProvider<AudioQualityUpgradeNotifier, AudioQualityUpgradeState>(
      AudioQualityUpgradeNotifier.new,
    );

class AudioQualityUpgradeNotifier extends Notifier<AudioQualityUpgradeState> {
  @override
  AudioQualityUpgradeState build() => const AudioQualityUpgradeState();

  void begin(String queueEntryId) {
    state = AudioQualityUpgradeState(queueEntryId: queueEntryId, active: true);
  }

  void finish(String queueEntryId) {
    if (state.queueEntryId == queueEntryId) {
      state = const AudioQualityUpgradeState();
    }
  }
}

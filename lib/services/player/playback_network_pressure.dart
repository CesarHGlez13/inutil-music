import 'package:flutter/foundation.dart';

/// Lightweight shared signal for audio-first bandwidth protection.
///
/// Tracks two real-time conditions:
///  1. [slowNetwork]: set by `InnerTubePlaybackService` when measured media
///     probe latency indicates a slow Wi-Fi or congested cellular link.
///  2. [audioLoading]: set while active playback is resolving/buffering so
///     multi-megabyte Canvas/video downloads and N+1 lookahead never starve
///     initial audio startup.
///
/// Already-cached local covers and videos always play offline in 0 ms
/// regardless of this signal.
class PlaybackNetworkPressure {
  PlaybackNetworkPressure._();

  static final PlaybackNetworkPressure instance = PlaybackNetworkPressure._();

  final ValueNotifier<bool> slowNetwork = ValueNotifier<bool>(false);
  final ValueNotifier<bool> audioLoading = ValueNotifier<bool>(false);

  bool get isSlowNetwork => slowNetwork.value;
  bool get isAudioLoading => audioLoading.value;

  /// True when uncached background video/Canvas downloads or heavy probes
  /// should yield bandwidth to keep audio smooth and startup fast.
  bool get shouldDeferHeavyVisuals => slowNetwork.value || audioLoading.value;

  void setSlowNetwork(bool value) {
    if (slowNetwork.value != value) {
      slowNetwork.value = value;
    }
  }

  void setAudioLoading(bool value) {
    if (audioLoading.value != value) {
      audioLoading.value = value;
    }
  }

  @visibleForTesting
  void resetForTesting() {
    slowNetwork.value = false;
    audioLoading.value = false;
  }
}

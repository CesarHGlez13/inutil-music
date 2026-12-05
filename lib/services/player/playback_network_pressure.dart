import 'package:flutter/foundation.dart';

/// Lightweight shared signal for audio-first bandwidth protection.
///
/// Tracks three real-time conditions:
///  1. [slowNetwork]: set by `InnerTubePlaybackService` when measured media
///     probe latency indicates a slow Wi-Fi or congested cellular link.
///  2. [audioLoading]: set while active playback is resolving/buffering so
///     multi-megabyte Canvas/video downloads and N+1 lookahead never starve
///     initial audio startup.
///  3. [audioBufferLow]: set while a remote audio stream is playing with less
///     than 5 seconds of buffered headroom ahead of the playhead, ensuring
///     audio keeps strict network priority over uncached video downloads.
///
/// Already-cached local covers and videos always play offline in 0 ms
/// regardless of this signal.
class PlaybackNetworkPressure {
  PlaybackNetworkPressure._();

  static final PlaybackNetworkPressure instance = PlaybackNetworkPressure._();

  final ValueNotifier<bool> slowNetwork = ValueNotifier<bool>(false);
  final ValueNotifier<bool> audioLoading = ValueNotifier<bool>(false);
  final ValueNotifier<bool> audioBufferLow = ValueNotifier<bool>(false);

  DateTime? _lowBandwidthHoldUntil;

  bool get isSlowNetwork => slowNetwork.value;
  bool get isAudioLoading => audioLoading.value;
  bool get isAudioBufferLow => audioBufferLow.value;

  /// True when recent probe latency OR real in-playback buffering stalls
  /// indicate the link cannot sustain heavy bitrates reliably.
  bool get preferLowBandwidth {
    final hold = _lowBandwidthHoldUntil;
    if (hold != null && DateTime.now().isBefore(hold)) {
      return true;
    }
    if (hold != null) {
      _lowBandwidthHoldUntil = null;
    }
    return slowNetwork.value;
  }

  /// True when uncached background video/Canvas downloads or heavy probes
  /// should yield bandwidth to keep audio smooth and startup fast.
  bool get shouldDeferHeavyVisuals =>
      preferLowBandwidth || audioLoading.value || audioBufferLow.value;

  /// Records a real buffering stall or repeated rebuffering during active
  /// playback so audio immediately drops to lightweight Opus bitrates and
  /// heavy visual downloads yield for [holdDuration].
  void reportPlaybackStall({
    Duration holdDuration = const Duration(minutes: 3),
  }) {
    final until = DateTime.now().add(holdDuration);
    if (_lowBandwidthHoldUntil == null ||
        until.isAfter(_lowBandwidthHoldUntil!)) {
      _lowBandwidthHoldUntil = until;
    }
    if (!slowNetwork.value) {
      slowNetwork.value = true;
    }
  }

  /// Clears a stall-induced low-bandwidth latch once sustained healthy
  /// playback has been observed.
  void reportHealthyPlayback() {
    _lowBandwidthHoldUntil = null;
  }

  void setSlowNetwork(bool value) {
    if (!value) {
      final hold = _lowBandwidthHoldUntil;
      if (hold != null && DateTime.now().isBefore(hold)) {
        // Keep low-bandwidth protection latched after real playback stalls
        // even if a tiny 2 KB metadata probe happens to return quickly.
        return;
      }
      _lowBandwidthHoldUntil = null;
    }
    if (slowNetwork.value != value) {
      slowNetwork.value = value;
    }
  }

  void setAudioLoading(bool value) {
    if (audioLoading.value != value) {
      audioLoading.value = value;
    }
  }

  void setAudioBufferLow(bool value) {
    if (audioBufferLow.value != value) {
      audioBufferLow.value = value;
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _lowBandwidthHoldUntil = null;
    slowNetwork.value = false;
    audioLoading.value = false;
    audioBufferLow.value = false;
  }
}

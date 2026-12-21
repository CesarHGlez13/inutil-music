import 'package:flutter/foundation.dart';

import '../audio_sources/audio_source_policy.dart';

/// Four-tier automatic adaptive bitrate ladder driven by live transport type,
/// probe RTT/throughput, and real in-playback buffering telemetry.
enum AdaptiveAudioTier {
  /// Critical / 1-bar cellular or congested weak Wi-Fi (~48–52 kbps Opus, ~6 KB/s).
  survival(54000),

  /// Weak cellular or slow Wi-Fi (~64–70 kbps Opus, ~8.5 KB/s).
  low(76000),

  /// Normal mobile data or moderate Wi-Fi (~128–160 kbps Opus/AAC).
  standard(160000),

  /// Fast Wi-Fi / high-throughput connection (uncapped: 256–320 kbps AAC / Lossless FLAC).
  superior(null);

  const AdaptiveAudioTier(this.maxBitrateBps);

  /// Upper bitrate cap passed to InnerTube format ranking (`null` = uncapped).
  final int? maxBitrateBps;
}

/// Shared real-time adaptive network intelligence for imperceptible, zero-stall
/// audio playback across weak cellular, weak Wi-Fi, fast Wi-Fi, and automatic
/// transport handoffs (`Wi-Fi <-> Mobile <-> Offline`).
///
/// Tracks:
///  1. [audioTier]: 4-level adaptive quality target (`survival` -> `superior`).
///  2. [slowNetwork]: true when recent latency/throughput or real buffering
///     stalls require lightweight bitrates and deferring non-essential traffic.
///  3. [audioLoading] & [audioBufferLow]: active audio startup / low-headroom
///     signals so disk cache warming and uncached Canvas downloads yield 100% of
///     the link to live audio playback.
class PlaybackNetworkPressure {
  PlaybackNetworkPressure._();

  static final PlaybackNetworkPressure instance = PlaybackNetworkPressure._();

  final ValueNotifier<bool> slowNetwork = ValueNotifier<bool>(false);
  final ValueNotifier<bool> audioLoading = ValueNotifier<bool>(false);
  final ValueNotifier<bool> audioBufferLow = ValueNotifier<bool>(false);
  final ValueNotifier<AdaptiveAudioTier> audioTier =
      ValueNotifier<AdaptiveAudioTier>(AdaptiveAudioTier.standard);

  AudioNetworkKind _transport = AudioNetworkKind.unknown;
  AudioNetworkKind _lastConnectedTransport = AudioNetworkKind.unknown;
  DateTime? _offlineSince;
  DateTime? _lastTransportChangeAt;
  DateTime? _lowBandwidthHoldUntil;
  final List<DateTime> _recentStallTimestamps = <DateTime>[];
  double? _latencyEmaMs;
  double? _throughputKBpsEma;

  AudioNetworkKind get currentTransport => _transport;
  bool get isMobileData => _transport == AudioNetworkKind.mobile;
  bool get isSlowNetwork => slowNetwork.value;
  bool get isAudioLoading => audioLoading.value;
  bool get isAudioBufferLow => audioBufferLow.value;
  AdaptiveAudioTier get currentTier => audioTier.value;

  /// True within 12 seconds of a Wi-Fi <-> Mobile <-> Offline handoff so
  /// ExoPlayer can recover dead sockets aggressively instead of waiting 9–18s.
  bool get isRecentTransportHandoff {
    final ts = _lastTransportChangeAt;
    return ts != null &&
        DateTime.now().difference(ts) < const Duration(seconds: 12);
  }

  /// True when recent probe latency/throughput OR real in-playback buffering
  /// stalls indicate the link cannot sustain heavy bitrates reliably.
  bool get preferLowBandwidth {
    final hold = _lowBandwidthHoldUntil;
    if (hold != null && DateTime.now().isBefore(hold)) {
      return true;
    }
    if (hold != null) {
      _lowBandwidthHoldUntil = null;
    }
    return slowNetwork.value ||
        audioTier.value == AdaptiveAudioTier.survival ||
        audioTier.value == AdaptiveAudioTier.low;
  }

  /// True when fast Wi-Fi (or proven high throughput without stalls) should
  /// deliver our highest available audio quality (320 kbps / Lossless FLAC).
  bool get preferSuperiorQuality =>
      !preferLowBandwidth && audioTier.value == AdaptiveAudioTier.superior;

  /// Effective bitrate cap for InnerTube stream selection (`null` = uncapped).
  int? get adaptiveBitrateCapBps {
    if (audioTier.value == AdaptiveAudioTier.survival) {
      return AdaptiveAudioTier.survival.maxBitrateBps;
    }
    if (preferLowBandwidth) {
      return AdaptiveAudioTier.low.maxBitrateBps;
    }
    return audioTier.value.maxBitrateBps;
  }

  /// True when uncached background video/Canvas downloads or heavy probes
  /// should yield bandwidth to keep audio smooth and startup fast.
  /// On cellular data we always prioritize the active audio stream over
  /// uncached multi-MB videos (already-cached videos still play in 0 bytes).
  bool get shouldDeferHeavyVisuals =>
      preferLowBandwidth ||
      audioLoading.value ||
      audioBufferLow.value ||
      isMobileData;

  /// True when background Smart Cache disk downloads must pause so 100% of
  /// constrained or cellular bandwidth goes to active ExoPlayer playback.
  bool get shouldDeferBackgroundCache =>
      audioLoading.value ||
      audioBufferLow.value ||
      preferLowBandwidth ||
      isMobileData;

  /// Reacts automatically to platform connectivity changes (`Wi-Fi <-> Mobile <-> Offline`).
  void recordTransportChange(AudioNetworkKind nextKind) {
    final previous = _transport;
    if (previous == nextKind) return;
    final now = DateTime.now();
    _transport = nextKind;
    _lastTransportChangeAt = now;
    // Reset stale RTT/throughput estimates from the old radio interface.
    _latencyEmaMs = null;
    _throughputKBpsEma = null;

    if (nextKind == AudioNetworkKind.offline) {
      _offlineSince = now;
      return;
    }

    final previousConnected = _lastConnectedTransport;
    final switchedRadio =
        previousConnected != AudioNetworkKind.unknown &&
        previousConnected != nextKind;
    final briefOfflineHandoff =
        previous == AudioNetworkKind.offline &&
        switchedRadio &&
        _offlineSince != null &&
        now.difference(_offlineSince!) < const Duration(seconds: 15);
    _lastConnectedTransport = nextKind;
    _offlineSince = null;

    if (previous == AudioNetworkKind.offline && !briefOfflineHandoff) {
      // Returning from a real offline period: clear expired latches; start in
      // `standard` on Wi-Fi (promotes to `superior` on the first fast probe)
      // or `low` on cellular so playback reconnects instantaneously.
      _lowBandwidthHoldUntil = null;
      _recentStallTimestamps.clear();
      if (nextKind == AudioNetworkKind.wifi) {
        _setTier(AdaptiveAudioTier.standard);
        _setSlowFlag(false);
      } else {
        _setTier(AdaptiveAudioTier.low);
        _setSlowFlag(true);
      }
      return;
    }

    if (nextKind == AudioNetworkKind.wifi) {
      // Mobile -> Wi-Fi (direct or via brief OS handoff): release cellular
      // holds immediately so fast Wi-Fi jumps straight to superior quality.
      _lowBandwidthHoldUntil = null;
      _recentStallTimestamps.clear();
      _setSlowFlag(false);
      _setTier(AdaptiveAudioTier.superior);
      return;
    }

    if (nextKind == AudioNetworkKind.mobile) {
      // Wi-Fi -> Mobile (direct or via brief OS handoff): clear any false
      // stall latch triggered by dying Wi-Fi sockets and start at `low`
      // (76 kbps) instead of `standard` (160 kbps). LTE uplink on Movistar MX
      // saturates at ~200 kbps; starting at 160 kbps leaves almost no headroom
      // for TLS handshakes, Firestore PATCHes and cover art requests, causing
      // bufferbloat and playback stalls on the first track. Promotion to
      // `standard` only happens after 3 consecutive healthy tracks.
      _lowBandwidthHoldUntil = null;
      _recentStallTimestamps.clear();
      _setSlowFlag(false);
      _setTier(AdaptiveAudioTier.low);
    }
  }

  /// Updates real-time link quality from media probe latency and optional
  /// observed download throughput (`bytesPerSecond`).
  void recordObservedProbe({
    required Duration latency,
    double? bytesPerSecond,
  }) {
    final ms = latency.inMilliseconds.toDouble().clamp(1.0, 20000.0);
    _latencyEmaMs = _latencyEmaMs == null
        ? ms
        : (_latencyEmaMs! * 0.60) + (ms * 0.40);

    if (bytesPerSecond != null && bytesPerSecond > 0) {
      final kbps = bytesPerSecond / 1024.0;
      _throughputKBpsEma = _throughputKBpsEma == null
          ? kbps
          : (_throughputKBpsEma! * 0.55) + (kbps * 0.45);
    }

    final emaMs = _latencyEmaMs!;
    final emaKBps = _throughputKBpsEma;
    final hasActiveHold =
        _lowBandwidthHoldUntil != null &&
        DateTime.now().isBefore(_lowBandwidthHoldUntil!);

    // Critical signal (both weak Wi-Fi and weak mobile data)
    if (emaMs >= 1800 || (emaKBps != null && emaKBps < 18.0)) {
      _setTier(AdaptiveAudioTier.survival);
      _setSlowFlag(true);
      return;
    }

    // Slow / mediocre signal (both weak Wi-Fi and congested cellular)
    if (emaMs >= 800 || (emaKBps != null && emaKBps < 55.0)) {
      if (audioTier.value != AdaptiveAudioTier.survival) {
        _setTier(AdaptiveAudioTier.low);
      }
      _setSlowFlag(true);
      return;
    }

    // Do not promote past low while a real playback stall hold is still active.
    if (hasActiveHold) {
      return;
    }

    // Fast Wi-Fi (or very fast verified link): unlock superior quality (320k / FLAC)
    final isFastWifi =
        (_transport == AudioNetworkKind.wifi ||
            _transport == AudioNetworkKind.unknown) &&
        emaMs <= 460 &&
        (emaKBps == null || emaKBps >= 180.0);
    if (isFastWifi) {
      _setSlowFlag(false);
      _setTier(AdaptiveAudioTier.superior);
      return;
    }

    // Proven fast cellular link: unlock standard quality (160 kbps) only when
    // both latency and measured throughput are healthy.
    if (_transport == AudioNetworkKind.mobile) {
      final isFastCellular =
          emaMs <= 350 && emaKBps != null && emaKBps >= 160.0;
      if (isFastCellular) {
        _setSlowFlag(false);
        _setTier(AdaptiveAudioTier.standard);
      }
      return;
    }

    // Healthy standard link (moderate Wi-Fi or unknown transport)
    if (emaMs <= 650 && (emaKBps == null || emaKBps >= 70.0)) {
      _setSlowFlag(false);
      _setTier(AdaptiveAudioTier.standard);
    }
  }

  /// Records a real buffering stall or repeated rebuffering during active
  /// playback so audio immediately steps down (`low` -> `survival` <=54 kbps
  /// Opus on repeated stalls) and background traffic yields for [holdDuration].
  void reportPlaybackStall({
    Duration holdDuration = const Duration(minutes: 2),
  }) {
    final now = DateTime.now();
    _recentStallTimestamps.removeWhere(
      (ts) => now.difference(ts) > const Duration(seconds: 60),
    );
    _recentStallTimestamps.add(now);

    final until = now.add(holdDuration);
    if (_lowBandwidthHoldUntil == null ||
        until.isAfter(_lowBandwidthHoldUntil!)) {
      _lowBandwidthHoldUntil = until;
    }

    // 2+ stalls within 60s -> Survival mode (<=54 kbps Opus, ~6 KB/s)
    if (_recentStallTimestamps.length >= 2) {
      _setTier(AdaptiveAudioTier.survival);
    } else if (audioTier.value != AdaptiveAudioTier.survival) {
      _setTier(AdaptiveAudioTier.low);
    }
    _setSlowFlag(true);
  }

  /// Clears a stall-induced low-bandwidth latch once sustained healthy
  /// playback has been observed, and steps quality back up gradually
  /// (`survival -> low -> standard -> superior` on fast Wi-Fi).
  void reportHealthyPlayback() {
    _lowBandwidthHoldUntil = null;
    _recentStallTimestamps.clear();
    switch (audioTier.value) {
      case AdaptiveAudioTier.survival:
        _setTier(AdaptiveAudioTier.low);
        _setSlowFlag(true);
      case AdaptiveAudioTier.low:
        _setTier(
          _transport == AudioNetworkKind.wifi
              ? AdaptiveAudioTier.superior
              : AdaptiveAudioTier.standard,
        );
        _setSlowFlag(false);
      case AdaptiveAudioTier.standard:
        if (_transport == AudioNetworkKind.wifi &&
            (_latencyEmaMs == null || _latencyEmaMs! <= 500)) {
          _setTier(AdaptiveAudioTier.superior);
        }
        _setSlowFlag(false);
      case AdaptiveAudioTier.superior:
        _setSlowFlag(false);
    }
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
      if (audioTier.value == AdaptiveAudioTier.survival ||
          audioTier.value == AdaptiveAudioTier.low) {
        _setTier(
          _transport == AudioNetworkKind.wifi
              ? AdaptiveAudioTier.superior
              : AdaptiveAudioTier.standard,
        );
      }
    } else if (audioTier.value == AdaptiveAudioTier.standard ||
        audioTier.value == AdaptiveAudioTier.superior) {
      _setTier(AdaptiveAudioTier.low);
    }
    _setSlowFlag(value);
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

  void _setSlowFlag(bool value) {
    if (slowNetwork.value != value) {
      slowNetwork.value = value;
    }
  }

  void _setTier(AdaptiveAudioTier tier) {
    if (audioTier.value != tier) {
      audioTier.value = tier;
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _transport = AudioNetworkKind.unknown;
    _lastConnectedTransport = AudioNetworkKind.unknown;
    _offlineSince = null;
    _lastTransportChangeAt = null;
    _lowBandwidthHoldUntil = null;
    _recentStallTimestamps.clear();
    _latencyEmaMs = null;
    _throughputKBpsEma = null;
    slowNetwork.value = false;
    audioLoading.value = false;
    audioBufferLow.value = false;
    audioTier.value = AdaptiveAudioTier.standard;
  }
}

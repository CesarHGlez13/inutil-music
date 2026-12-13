import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../features/music/domain/entities/track_info.dart';
import 'audio_stream_resolver.dart';

/// Chains one or more [AudioStreamResolver]s and surfaces the first usable
/// result.
///
/// Includes a per-tier circuit breaker so if a provider fails repeatedly
/// (e.g. carrier block or upstream outage), it is temporarily demoted to the
/// end of the chain (`3m -> 6m -> 10m` exponential backoff) and healthy tiers
/// serve subsequent tracks in `<500ms` with zero wasted timeout wait.
///
/// Transient device-network timeouts (`TimeoutException` / `SocketException`)
/// do NOT trip provider circuits — instead they signal [onSlowNetworkDetected]
/// so downstream resolvers switch immediately to low-bitrate streams.
class FallbackAudioResolver
    implements
        AudioStreamResolver,
        FallbackAwareAudioStreamResolver,
        NetworkResettableAudioStreamResolver {
  FallbackAudioResolver(
    this._resolvers, {
    DateTime Function()? now,
    this.tripThreshold = 3,
    this.baseCooldown = const Duration(minutes: 3),
    this.maxCooldown = const Duration(minutes: 10),
    this.isAuthorized,
    this.tryPrimaryInternalFallbackFirst = false,
    this.allowPrimaryRescueOnFallbackMiss = false,
    this.onSlowNetworkDetected,
  }) : _now = now ?? DateTime.now,
       _tierHealth = List<_TierCircuitState>.generate(
         _resolvers.length,
         (_) => _TierCircuitState(),
       );

  final List<AudioStreamResolver> _resolvers;
  final DateTime Function() _now;
  final int tripThreshold;
  final Duration baseCooldown;
  final Duration maxCooldown;
  final bool Function()? isAuthorized;
  final bool tryPrimaryInternalFallbackFirst;
  final bool allowPrimaryRescueOnFallbackMiss;
  final VoidCallback? onSlowNetworkDetected;
  final List<_TierCircuitState> _tierHealth;

  @visibleForTesting
  bool isTierCircuitOpen(int index) {
    if (index < 0 || index >= _tierHealth.length) return false;
    return _tierHealth[index].isOpen(_now());
  }

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) {
    return resolveWithMode(track);
  }

  @override
  Future<AudioStreamResolution> resolveWithMode(
    TrackInfo track, {
    AudioResolutionMode mode = AudioResolutionMode.primaryThenFallback,
    AudioResolverFailureCallback? onResolverFailure,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    if (isAuthorized != null && !isAuthorized!()) {
      throw const AudioStreamResolverException(
        'Session authorization required to stream audio.',
      );
    }
    if (_resolvers.isEmpty) {
      throw const AudioStreamResolverException(
        'No audio stream resolver is registered.',
      );
    }
    final startIndex = mode == AudioResolutionMode.fallbackOnly ? 1 : 0;
    if (startIndex >= _resolvers.length &&
        !(mode == AudioResolutionMode.fallbackOnly &&
            tryPrimaryInternalFallbackFirst &&
            _resolvers.first is FallbackAwareAudioStreamResolver)) {
      throw const AudioStreamResolverException(
        'No fallback audio stream resolver is registered.',
      );
    }

    Object? lastError;

    // When primary (InnerTube) itself supports internal fallback clients
    // (iOS, TV, Android VR, Web Safari excluding the failed profile), try its
    // internal fallback FIRST on `fallbackOnly` retries so full-catalog tracks
    // (like niche EDM) recover immediately in low-bitrate Opus before trying
    // external catalogs that may not host the recording.
    if (mode == AudioResolutionMode.fallbackOnly &&
        tryPrimaryInternalFallbackFirst &&
        _resolvers.first is FallbackAwareAudioStreamResolver &&
        !_tierHealth[0].isOpen(_now())) {
      _ensureActive(shouldContinue);
      try {
        final primaryFallback =
            await (_resolvers.first as FallbackAwareAudioStreamResolver)
                .resolveWithMode(
                  track,
                  mode: AudioResolutionMode.fallbackOnly,
                  onResolverFailure: onResolverFailure,
                  shouldContinue: shouldContinue,
                );
        _ensureActive(shouldContinue);
        if (primaryFallback.isUsable) {
          _tierHealth[0].recordSuccess();
          return primaryFallback.withSource(
            AudioStreamSource.innerTubeFallback,
          );
        }
      } catch (error) {
        if (shouldContinue != null && !shouldContinue()) {
          throw const AudioStreamResolverException(
            'Audio stream resolution was superseded.',
          );
        }
        lastError = error;
        if (_isTransientLocalNetworkError(error)) {
          onSlowNetworkDetected?.call();
        }
        onResolverFailure?.call(AudioStreamSource.innerTubeFallback, error);
      }
    }

    final now = _now();
    final healthyIndices = <int>[];
    final openIndices = <int>[];
    for (var i = startIndex; i < _resolvers.length; i++) {
      if (_tierHealth[i].isOpen(now)) {
        openIndices.add(i);
      } else {
        healthyIndices.add(i);
      }
    }
    // Try all healthy tiers first in priority order; keep tripped tiers as
    // last-resort half-open probes if every healthy tier misses the track.
    // In `fallbackOnly` mode, if every secondary tier misses (e.g. niche EDM
    // or weak mobile network), optionally try primary (tier 0) last so
    // adaptive low-bitrate Opus (<=76 kbps) can still rescue playback.
    final executionOrder = <int>[
      ...healthyIndices,
      ...openIndices,
      if (mode == AudioResolutionMode.fallbackOnly &&
          allowPrimaryRescueOnFallbackMiss &&
          startIndex > 0)
        0,
    ];

    for (var pos = 0; pos < executionOrder.length; pos++) {
      final index = executionOrder[pos];
      _ensureActive(shouldContinue);
      final resolver = _resolvers[index];
      try {
        final result = resolver is ContinuationAwareAudioStreamResolver
            ? await (resolver as ContinuationAwareAudioStreamResolver)
                  .resolveWhileCurrent(track, shouldContinue: shouldContinue)
            : await resolver.resolve(track);
        _ensureActive(shouldContinue);
        if (result.isUsable) {
          _tierHealth[index].recordSuccess();
          if (index > 0 &&
              result.source != AudioStreamSource.innerTube &&
              result.source != AudioStreamSource.innerTubeFallback) {
            return result;
          }
          return result.withSource(_sourceForIndex(index));
        }
        lastError = AudioStreamResolverException(
          'Resolver ${resolver.runtimeType} returned an empty stream.',
        );
        _tierHealth[index].recordFailure(
          _now(),
          threshold: tripThreshold,
          baseCooldown: baseCooldown,
          maxCooldown: maxCooldown,
        );
      } catch (error) {
        if (shouldContinue != null && !shouldContinue()) {
          throw const AudioStreamResolverException(
            'Audio stream resolution was superseded.',
          );
        }
        lastError = error;
        if (_isTransientLocalNetworkError(error)) {
          // Local weak-network timeouts must NOT penalize healthy upstream
          // providers in the circuit breaker; instead shift into low-bitrate.
          onSlowNetworkDetected?.call();
        } else {
          _tierHealth[index].recordFailure(
            _now(),
            threshold: tripThreshold,
            baseCooldown: baseCooldown,
            maxCooldown: maxCooldown,
          );
        }
      }
      if (pos + 1 < executionOrder.length) {
        onResolverFailure?.call(_sourceForIndex(index), lastError);
      }
    }
    throw AudioStreamResolverException(
      'All audio stream resolvers failed.',
      cause: lastError,
    );
  }

  static bool _isTransientLocalNetworkError(Object error) {
    if (error is TimeoutException ||
        error is SocketException ||
        error is HandshakeException) {
      return true;
    }
    if (error is AudioStreamResolverException && error.cause != null) {
      return _isTransientLocalNetworkError(error.cause!);
    }
    final text = error.toString().toLowerCase();
    return text.contains('timed out') ||
        text.contains('timeoutexception') ||
        text.contains('socketexception') ||
        text.contains('handshakeexception') ||
        text.contains('connection reset') ||
        text.contains('connection closed') ||
        text.contains('failed host lookup');
  }

  void _ensureActive(AudioResolverContinuationCallback? shouldContinue) {
    if (shouldContinue != null && !shouldContinue()) {
      throw const AudioStreamResolverException(
        'Audio stream resolution was superseded.',
      );
    }
  }

  AudioStreamSource _sourceForIndex(int index) {
    return index == 0
        ? AudioStreamSource.innerTube
        : AudioStreamSource.innerTubeFallback;
  }

  @override
  void resetNetworkState() {
    for (final health in _tierHealth) {
      health.recordSuccess();
    }
    for (final resolver in _resolvers) {
      if (resolver is NetworkResettableAudioStreamResolver) {
        (resolver as NetworkResettableAudioStreamResolver).resetNetworkState();
      }
    }
  }

  @override
  Future<void> dispose() async {
    for (final resolver in _resolvers) {
      try {
        await resolver.dispose();
      } catch (error, stackTrace) {
        debugPrint(
          'AudioStreamResolver ${resolver.runtimeType} failed to dispose: '
          '$error\n$stackTrace',
        );
      }
    }
  }
}

/// Helper that decides where to start the chain given the last known source.
///
/// Returning a list starting from the desired provider lets the caller keep
/// the rest of the chain intact.
List<AudioStreamResolver> startingFrom(
  AudioStreamSource source,
  List<AudioStreamResolver> resolvers,
) {
  if (source == AudioStreamSource.innerTube) {
    return resolvers;
  }
  return resolvers.skip(1).toList(growable: false);
}

/// Wraps a primary resolver and its fallbacks behind one application contract.
AudioStreamResolver withFallbacks({
  required AudioStreamResolver primary,
  required List<AudioStreamResolver> others,
}) {
  return FallbackAudioResolver([primary, ...others]);
}

class _TierCircuitState {
  int consecutiveFailures = 0;
  int tripCount = 0;
  DateTime? openUntil;

  bool isOpen(DateTime now) => openUntil != null && now.isBefore(openUntil!);

  void recordSuccess() {
    consecutiveFailures = 0;
    tripCount = 0;
    openUntil = null;
  }

  void recordFailure(
    DateTime now, {
    required int threshold,
    required Duration baseCooldown,
    required Duration maxCooldown,
  }) {
    consecutiveFailures++;
    if (consecutiveFailures >= threshold) {
      tripCount = (tripCount + 1).clamp(1, 3);
      final multiplier = 1 << (tripCount - 1);
      final minutes = (baseCooldown.inMinutes * multiplier).clamp(
        baseCooldown.inMinutes,
        maxCooldown.inMinutes,
      );
      openUntil = now.add(Duration(minutes: minutes));
    }
  }
}

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/errors/app_exception.dart' as app_errors;
import '../../core/utils/image_source.dart';
import '../../features/music/domain/entities/local_track.dart';
import '../../features/music/domain/entities/track_info.dart';
import 'crossfade_transition.dart';
import 'notification_artwork_service.dart';
import 'playback_network_pressure.dart';
import 'player_service.dart';

part 'just_audio_crossfade_and_diagnostics.dart';

/// Computes a Spotify/YouTube Music-style per-track volume normalization
/// multiplier from InnerTube's `loudnessDb` (dB relative to -14 LUFS).
///
/// Only attenuates loud tracks (`loudnessDb > 0.5`) down to a safe floor of
/// `0.42` (~-7.5 dB) so quiet live/acoustic tracks never clip digitally.
@visibleForTesting
double computeTrackLoudnessGain(double? loudnessDb) {
  if (loudnessDb == null || !loudnessDb.isFinite || loudnessDb <= 0.5) {
    return 1.0;
  }
  final linear = math.pow(10.0, -loudnessDb / 20.0).toDouble();
  return linear.clamp(0.42, 1.0);
}

typedef JustAudioOperationDeadline = Future<void> Function(Duration duration);
typedef JustAudioPlayerFactory = AudioPlayer Function();
typedef JustAudioRemoteDiagnosticProbe =
    Future<String?> Function(TrackInfo track);

enum _SkipSilenceWriteResult { applied, failed, timedOut }

final class _JustAudioDeckEffects {
  _JustAudioDeckEffects({
    required this.equalizer,
    required this.loudnessEnhancer,
  });

  final AndroidEqualizer equalizer;
  final AndroidLoudnessEnhancer loudnessEnhancer;
  AndroidEqualizerParameters? parameters;
  bool listeningParameters = false;
}

class JustAudioPlayerService
    with WidgetsBindingObserver
    implements
        PlayerService,
        NativeRemoteQueuePlayer,
        CrossfadeCapablePlayer,
        SkipSilenceCapablePlayer,
        PlaybackSpeedCapablePlayer,
        AudioEffectsCapablePlayer,
        AudioSourceUpgradePlayer {
  static const _crossfadeShutdownGrace = Duration(seconds: 2);
  static const _crossfadeRetirementGrace = Duration(milliseconds: 250);
  static const _backgroundPositionSnapshotInterval = Duration(seconds: 1);
  // just_audio reserves this code for an interrupted native load. Android
  // also publishes it on errorStream after updating the playlist index, so it
  // cannot be attributed to the replacement song as a playback failure.
  static const _interruptedLoadErrorCode = 10000000;
  // Fast initial start (500 ms) + resilient rebuffer recovery (1.5 s) paired
  // with a tight 8 s–16 s cushion. Avoids multi-megabyte bursts that trigger
  // LTE bufferbloat while keeping enough playback margin so single LTE jitter
  // spikes (100–300 ms) never trigger false micro-pauses or rebuffer loops.
  static const _androidAudioLoadConfiguration = AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 8),
      maxBufferDuration: Duration(seconds: 16),
      bufferForPlaybackDuration: Duration(milliseconds: 500),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1500),
      prioritizeTimeOverSizeThresholds: true,
      backBufferDuration: Duration(seconds: 5),
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(seconds: 60),
    ),
  );

  JustAudioPlayerService({
    NotificationArtworkService? notificationArtworkService,
    AudioPlayer? audioPlayer,
    AudioPlayer? crossfadeAudioPlayer,
    JustAudioPlayerFactory? crossfadePlayerFactory,
    bool? supportsSkipSilence,
    bool? supportsAudioEffects,
    Duration skipSilenceWriteTimeout = const Duration(seconds: 2),
    Duration operationTimeout = const Duration(seconds: 45),
    Duration bufferingStallTimeout = const Duration(seconds: 9),
    JustAudioOperationDeadline? operationDeadline,
    JustAudioRemoteDiagnosticProbe? remoteDiagnosticProbe,
  }) : _notificationArtworkService =
           notificationArtworkService ?? NotificationArtworkService.instance,
       _supportsAudioEffects = supportsAudioEffects ?? Platform.isAndroid,
       _player =
           audioPlayer ??
           _createManagedAudioPlayer(
             attachEffects: supportsAudioEffects ?? Platform.isAndroid,
           ),
       _injectedCrossfadePlayer = crossfadeAudioPlayer,
       _crossfadePlayerFactory =
           crossfadePlayerFactory ??
           (() => _createManagedAudioPlayer(
             attachEffects: supportsAudioEffects ?? Platform.isAndroid,
           )),
       _supportsSkipSilence = supportsSkipSilence ?? Platform.isAndroid,
       _skipSilenceWriteTimeout = skipSilenceWriteTimeout,
       _operationTimeout = operationTimeout,
       _bufferingStallTimeout = bufferingStallTimeout,
       // Public injection names are intentional; stored hooks stay private.
       // ignore: prefer_initializing_formals
       _remoteDiagnosticProbe = remoteDiagnosticProbe,
       // ignore: prefer_initializing_formals
       _operationDeadline = operationDeadline,
       assert(operationTimeout > Duration.zero),
       assert(skipSilenceWriteTimeout > Duration.zero),
       assert(bufferingStallTimeout > Duration.zero) {
    // main() starts this before the mobile UI is shown. Keep this best-effort
    // warmup for tests and alternate entry points that construct the service
    // directly; image generation itself is deferred to the system request.
    unawaited(_initializeNotificationArtworkSafely());
    WidgetsBinding.instance.addObserver(this);
    _ensureDeckEffectsAttached(_player);
    _attachPrimaryPlayer(_player);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android keeps the audio engine running while the display is off. Keep
    // the UI/notification timeline fresh, but avoid waking Riverpod and its
    // listeners for every fine-grained position sample in the background.
    final background =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    final wasBackground = _appInBackground;
    _appInBackground = background;
    if (wasBackground && !background && !_disposed) {
      _emit(_snapshot.copyWith(position: _player.position));
    }
  }

  void _attachPrimaryPlayer(AudioPlayer player) {
    _lastPrimaryPlaying = player.playing;
    // The stock position stream can publish five timeline snapshots per
    // second. These listeners follow the authoritative deck when crossfade
    // promotion swaps its role with the prepared deck.
    _primarySubscriptions.addAll([
      player
          .createPositionStream(
            minPeriod: const Duration(milliseconds: 250),
            maxPeriod: const Duration(milliseconds: 500),
          )
          .listen((position) {
            if (!identical(player, _player)) {
              return;
            }
            if (_crossfadeRamp != null && !_primaryStillRepresentsSnapshot) {
              return;
            }
            if (_shouldPublishPositionSnapshot(position)) {
              _emit(_snapshot.copyWith(position: position));
            }
            // The crossfade must still use every 250-500 ms source-clock
            // sample, including while the screen is off or silence is skipped.
            _maybePrepareDeferredCrossfade(positionOverride: position);
            _maybeStartCrossfade(positionOverride: position);
          }),
      player.durationStream.listen((duration) {
        if (!identical(player, _player)) {
          return;
        }
        if (_crossfadeRamp != null && !_primaryStillRepresentsSnapshot) {
          return;
        }
        final watch = _remoteStartupWatch;
        if (watch != null && duration != null && !_loggedRemoteDuration) {
          _loggedRemoteDuration = true;
          developer.log(
            'duration available after ${watch.elapsedMilliseconds}ms: $duration',
            name: 'InutilPlayback',
          );
        }
        if (_usableDuration(duration) == null &&
            _usableDuration(_snapshot.duration) != null) {
          return;
        }
        _emit(_snapshot.copyWith(duration: _usableDuration(duration)));
        _maybePrepareDeferredCrossfade();
        _maybeStartCrossfade();
      }),
      player.volumeStream.listen((volume) {
        if (!identical(player, _player) || _crossfadeRamp != null) {
          return;
        }
        final physical = volume.clamp(0, 1).toDouble();
        if ((physical - _effectivePrimaryVolume).abs() <= 0.001 ||
            (physical - _masterVolume).abs() <= 0.001) {
          _emit(_snapshot.copyWith(volume: _masterVolume));
        }
      }),
      player.playerStateStream.listen((state) {
        if (!identical(player, _player)) {
          return;
        }
        final wasPlaying = _lastPrimaryPlaying;
        _lastPrimaryPlaying = state.playing;
        if (_snapshot.status == PlayerStatus.failed) {
          // Failure recovery owns the next intent decision. In particular, a
          // technical stop used to interrupt a timed-out native load is not a
          // user/system pause and must not cancel the controller's retry.
          return;
        }
        if (state.playing && !_playbackExplicitlySuppressed) {
          if (!_playWhenReady) _playIntentRevision++;
          _playWhenReady = true;
        } else if (!state.playing &&
            state.processingState != ProcessingState.completed &&
            (wasPlaying || !_sourceLoadPending)) {
          // A native interruption is a real pause. An initially non-playing
          // loading event, however, is not evidence that the user paused.
          if (_playWhenReady) _playIntentRevision++;
          _playWhenReady = false;
        }
        final watch = _remoteStartupWatch;
        if (watch != null) {
          developer.log(
            'state ${state.processingState.name}, playing=${state.playing}, elapsed=${watch.elapsedMilliseconds}ms',
            name: 'InutilPlayback',
          );
          if (state.processingState == ProcessingState.ready && state.playing) {
            _remoteStartupWatch = null;
          }
        }
        final status = switch (state.processingState) {
          ProcessingState.loading || ProcessingState.buffering =>
            state.playing
                ? PlayerStatus.playing
                : (_playWhenReady ? PlayerStatus.loading : PlayerStatus.paused),
          ProcessingState.completed => PlayerStatus.completed,
          _ => state.playing ? PlayerStatus.playing : PlayerStatus.paused,
        };
        if (_crossfadeRamp != null &&
            state.processingState == ProcessingState.completed) {
          // Silence skipping can consume a long tail faster than the planned
          // gain ramp. Once the outgoing deck has no audio left, promote the
          // already-playing incoming deck instead of stretching a fade-in
          // across several seconds of silence.
          unawaited(_promotePreparedCrossfadeImmediately());
          return;
        }
        if (_crossfadeStartGeneration != null &&
            state.processingState == ProcessingState.completed) {
          return;
        }
        if (state.processingState == ProcessingState.completed) {
          final duration = _usableDuration(_snapshot.duration);
          final position = duration != null && player.position < duration
              ? duration
              : player.position;
          _maybeStartCrossfade(positionOverride: position);
          if (_crossfadeRamp != null || _crossfadeStartGeneration != null) {
            return;
          }
        }
        if (state.processingState == ProcessingState.buffering &&
            _playWhenReady &&
            !_sourceLoadPending &&
            _isActiveRemoteHttpPlayback) {
          _onRemoteBufferingStarted(player);
        } else if (state.processingState == ProcessingState.ready &&
            state.playing) {
          _onRemotePlaybackReady();
        } else if (state.processingState == ProcessingState.completed ||
            state.processingState == ProcessingState.idle ||
            !_playWhenReady) {
          _cancelBufferingStallWatchdog();
        }
        _emit(_snapshot.copyWith(status: status));
        _maybeStartCrossfade();
      }),
      player.errorStream.listen((error) {
        if (!identical(player, _player)) {
          return;
        }
        if (error.code == _interruptedLoadErrorCode) return;
        final sequenceTags = player.sequence
            .map((source) => source.tag)
            .toList(growable: false);
        final belongsToCurrentItem = justAudioErrorBelongsToSnapshot(
          error,
          sequenceTags: sequenceTags,
          currentIndex: player.currentIndex,
          snapshot: _snapshot,
        );
        final failedTrack =
            _remoteTrackForError(error, sequenceTags) ?? _activeRemoteTrack;
        final failedPlaybackGeneration = _playbackGeneration;
        if (_crossfadeRamp != null) {
          unawaited(
            _promotePreparedCrossfadeImmediately(
              onPromotionFailure: belongsToCurrentItem
                  ? () => _reportPlaybackFailure(
                      error,
                      failedPlaybackGeneration,
                      failedTrack,
                    )
                  : null,
            ),
          );
          return;
        }
        if (!belongsToCurrentItem) {
          developer.log(
            'ignored stale playback error for source index ${error.index}',
            name: 'InutilPlayback',
            error: error,
          );
          return;
        }
        unawaited(
          _reportPlaybackFailure(error, failedPlaybackGeneration, failedTrack),
        );
      }),
      player.sequenceStateStream.listen((state) {
        if (identical(player, _player)) {
          _handlePrimarySequenceState(state);
        }
      }),
    ]);
  }

  Future<void> _detachPrimaryPlayer() async {
    final subscriptions = List<StreamSubscription<dynamic>>.of(
      _primarySubscriptions,
    );
    _primarySubscriptions.clear();
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  }

  void _handlePrimarySequenceState(SequenceState state, {bool force = false}) {
    final tag = state.currentSource?.tag;
    if (tag is! MediaItem) {
      return;
    }
    final queueEntryId = tag.extras?['queueEntryId']?.toString();
    final isRemote = tag.extras?['isRemote'] == true;
    final sameLogicalItem = _isSameLogicalMediaItem(
      snapshot: _snapshot,
      tag: tag,
      queueEntryId: queueEntryId,
    );
    if (_sourceUpgradeActive && !sameLogicalItem) {
      // Native Next must win over an upgrade of the previous recording.
      // Treat this as cancellation, never as an accelerated track crossfade.
      _crossfadeGeneration++;
      unawaited(_resetCrossfadeState(restorePrimaryVolume: true));
    }
    if (!force && _crossfadeStartGeneration != null && !sameLogicalItem) {
      // The native primary queue won the race while crossfade startup was
      // waiting for a serialized AudioSink option write. Cancel the unopened
      // attempt and accept the primary's authoritative transition; starting
      // the standby now would replay the successor from zero on a second deck.
      _crossfadeGeneration++;
      _crossfadeStartGeneration = null;
      unawaited(_resetCrossfadeState(restorePrimaryVolume: true));
    } else if (!force && _crossfadeRamp != null && !sameLogicalItem) {
      // The primary playlist may reach its boundary a few milliseconds before
      // the volume ramp. Its native queue is now decoding the successor that
      // the standby deck already plays, so finish the role swap immediately
      // to prevent an audible duplicate/echo while keeping metadata atomic.
      unawaited(_promotePreparedCrossfadeImmediately());
      return;
    }
    if (isRemote && queueEntryId != null) {
      for (final source in _remoteQueueSources) {
        if (source.queueEntryId == queueEntryId) {
          _activeRemoteTrack = source.track;
          break;
        }
      }
      if (_snapshot.queueEntryId != queueEntryId) {
        _reportedFailureGeneration = null;
        _reportedFailureToken = null;
        _diagnosticGeneration = null;
        _diagnosticFuture = null;
      }
    }
    _emit(
      _snapshot.copyWith(
        title: tag.title,
        artist: tag.artist,
        album: tag.album,
        trackId: tag.id,
        queueEntryId: queueEntryId,
        sourceUrl: tag.extras?['sourceUrl']?.toString(),
        thumbnailUrl: displayArtworkSourceForMediaItem(tag),
        duration:
            _usableDuration(tag.duration) ??
            (sameLogicalItem ? _usableDuration(_snapshot.duration) : null),
        isRemote: isRemote,
        isExternal: tag.extras?['isExternal'] == true,
      ),
    );
  }

  void _reconcilePrimaryAfterCrossfadeAbort(
    AudioPlayer expectedPrimary, {
    int? expectedIndex,
    int? expectedPlaybackGeneration,
  }) {
    if (_disposed || !identical(expectedPrimary, _player)) {
      return;
    }
    if (expectedPlaybackGeneration != null &&
        (expectedPlaybackGeneration != _playbackGeneration ||
            expectedPrimary.currentIndex != expectedIndex)) {
      // An explicit load or a native playlist advance already established a
      // newer authoritative item; never overwrite it with the old terminal
      // event that was deferred during crossfade startup.
      return;
    }
    _handlePrimarySequenceState(expectedPrimary.sequenceState, force: true);
    final processingState = expectedPrimary.processingState;
    final status = switch (processingState) {
      ProcessingState.loading || ProcessingState.buffering =>
        expectedPrimary.playing
            ? PlayerStatus.playing
            : (_playWhenReady ? PlayerStatus.loading : PlayerStatus.paused),
      ProcessingState.completed => PlayerStatus.completed,
      _ => expectedPrimary.playing ? PlayerStatus.playing : PlayerStatus.paused,
    };
    final duration = _usableDuration(_snapshot.duration);
    final reportedPosition =
        processingState == ProcessingState.completed &&
            duration != null &&
            expectedPrimary.position < duration
        ? duration
        : expectedPrimary.position;
    _emit(_snapshot.copyWith(position: reportedPosition, status: status));
  }

  bool get _primaryStillRepresentsSnapshot {
    final tag = _player.sequenceState.currentSource?.tag;
    if (tag is! MediaItem) {
      return true;
    }
    return _isSameLogicalMediaItem(
      snapshot: _snapshot,
      tag: tag,
      queueEntryId: tag.extras?['queueEntryId']?.toString(),
    );
  }

  static final Expando<_JustAudioDeckEffects> _deckAudioEffects =
      Expando<_JustAudioDeckEffects>();

  static AudioPlayer _createManagedAudioPlayer({required bool attachEffects}) {
    final equalizer = attachEffects ? AndroidEqualizer() : null;
    final loudnessEnhancer = attachEffects ? AndroidLoudnessEnhancer() : null;
    final player = AudioPlayer(
      // Preserve the resolver's per-stream User-Agent. A player-wide value
      // overrides that header in just_audio and can invalidate signed YouTube
      // media URLs on Android.
      useProxyForRequestHeaders: false,
      androidApplyAudioAttributes: true,
      androidOffloadSchedulingEnabled: false,
      audioLoadConfiguration: _androidAudioLoadConfiguration,
      audioPipeline: attachEffects
          ? AudioPipeline(
              androidAudioEffects: [loudnessEnhancer!, equalizer!],
            )
          : null,
    );
    if (attachEffects && equalizer != null && loudnessEnhancer != null) {
      _deckAudioEffects[player] = _JustAudioDeckEffects(
        equalizer: equalizer,
        loudnessEnhancer: loudnessEnhancer,
      );
    }
    return player;
  }

  late AudioPlayer _player;
  final AudioPlayer? _injectedCrossfadePlayer;
  final JustAudioPlayerFactory _crossfadePlayerFactory;
  final bool _supportsSkipSilence;
  final bool _supportsAudioEffects;
  final Duration _skipSilenceWriteTimeout;
  AudioPlayer? _crossfadePlayer;
  bool _injectedCrossfadePlayerUsed = false;
  final NotificationArtworkService _notificationArtworkService;
  final Duration _operationTimeout;
  final Duration _bufferingStallTimeout;
  final JustAudioOperationDeadline? _operationDeadline;
  final JustAudioRemoteDiagnosticProbe? _remoteDiagnosticProbe;
  final _snapshotController = StreamController<PlayerSnapshot>.broadcast();

  final List<StreamSubscription<dynamic>> _primarySubscriptions = [];

  PlayerSnapshot _snapshot = const PlayerSnapshot(status: PlayerStatus.idle);
  double _masterVolume = 1;
  double _trackNormalizationGain = 1;
  int _playbackGeneration = 0;
  Timer? _bufferingStallTimer;
  int? _bufferingStallGeneration;
  Duration _bufferingStallStartPosition = Duration.zero;
  Duration _bufferingStallStartBuffered = Duration.zero;
  final List<DateTime> _recentRebufferTimestamps = [];
  DateTime? _healthyPlaybackSince;

  double get _effectivePrimaryVolume =>
      (_masterVolume * _trackNormalizationGain).clamp(0.0, 1.0);

  double _incomingCrossfadeGain(CrossfadePlaybackSource? source) {
    if (source is RemoteCrossfadePlaybackSource) {
      return computeTrackLoudnessGain(source.source.track.streamLoudnessDb);
    }
    return 1.0;
  }

  double _effectiveIncomingVolume(CrossfadePlaybackSource? source) =>
      (_masterVolume * _incomingCrossfadeGain(source)).clamp(0.0, 1.0);
  bool _playWhenReady = false;
  bool _playbackExplicitlySuppressed = false;
  bool _lastPrimaryPlaying = false;
  int _playIntentRevision = 0;
  int? _sourceLoadGeneration;

  bool get _sourceLoadPending => _sourceLoadGeneration == _playbackGeneration;

  void _beginPlaybackIntent(int generation) {
    _playIntentRevision++;
    _playWhenReady = true;
    _playbackExplicitlySuppressed = false;
    _sourceLoadGeneration = generation;
    _healthyPlaybackSince = null;
    _cancelBufferingStallWatchdog();
  }

  bool get _isActiveRemoteHttpPlayback {
    if (!_snapshot.isRemote) return false;
    final track = _activeRemoteTrack;
    if (track == null) return false;
    final raw = (track.streamUrl ?? '').trim().toLowerCase();
    if (raw.startsWith('file://') || raw.startsWith('content://')) {
      return false;
    }
    return true;
  }

  void _cancelBufferingStallWatchdog() {
    _bufferingStallTimer?.cancel();
    _bufferingStallTimer = null;
    _bufferingStallGeneration = null;
  }

  int _healthyMobileTracks = 0;
  String? _lastHealthyMobileTrackKey;

  void _onRemotePlaybackReady() {
    _cancelBufferingStallWatchdog();
    final now = DateTime.now();
    _healthyPlaybackSince ??= now;
    final pressure = PlaybackNetworkPressure.instance;
    if (now.difference(_healthyPlaybackSince!) >= const Duration(seconds: 25)) {
      _recentRebufferTimestamps.clear();
      _healthyPlaybackSince = now;
      if (pressure.isMobileData &&
          pressure.audioTier.value == AdaptiveAudioTier.low) {
        // Promote low (76 kbps) -> standard (160 kbps) on cellular only after
        // 3 distinct consecutive tracks sustain >=25 s of stall-free playback.
        final trackKey = _snapshot.queueEntryId ?? _snapshot.trackId;
        if (trackKey != null && trackKey != _lastHealthyMobileTrackKey) {
          _lastHealthyMobileTrackKey = trackKey;
          _healthyMobileTracks++;
          if (_healthyMobileTracks >= 3) {
            _healthyMobileTracks = 0;
            pressure.reportHealthyPlayback();
          }
        }
      } else {
        pressure.reportHealthyPlayback();
      }
    }
  }

  void _onRemoteBufferingStarted(AudioPlayer player) {
    final generation = _playbackGeneration;
    if (_bufferingStallTimer != null &&
        _bufferingStallGeneration == generation) {
      return;
    }
    _healthyPlaybackSince = null;
    _healthyMobileTracks = 0;
    _lastHealthyMobileTrackKey = null;
    final now = DateTime.now();
    _recentRebufferTimestamps.removeWhere(
      (ts) => now.difference(ts) > const Duration(seconds: 30),
    );
    _recentRebufferTimestamps.add(now);
    // On mobile data react immediately on the first rebuffer so audio steps
    // down to survival (<=54 kbps Opus) before the user hits repeated pauses.
    if (PlaybackNetworkPressure.instance.isMobileData ||
        _recentRebufferTimestamps.length >= 2) {
      PlaybackNetworkPressure.instance.reportPlaybackStall();
    }
    _armBufferingStallWatchdog(player, generation, allowOneSlowGrace: true);
  }

  void _armBufferingStallWatchdog(
    AudioPlayer player,
    int generation, {
    required bool allowOneSlowGrace,
  }) {
    _cancelBufferingStallWatchdog();
    _bufferingStallGeneration = generation;
    _bufferingStallStartPosition = player.position;
    _bufferingStallStartBuffered = player.bufferedPosition;
    // Recover dead sockets aggressively right after a Wi-Fi <-> Mobile handoff
    // (3.5s) or on an already weak link (5.0s) instead of sitting silent for 9s.
    final pressure = PlaybackNetworkPressure.instance;
    final effectiveTimeout = pressure.isRecentTransportHandoff
        ? (_bufferingStallTimeout < const Duration(milliseconds: 3500)
              ? _bufferingStallTimeout
              : const Duration(milliseconds: 3500))
        : (pressure.preferLowBandwidth
              ? (_bufferingStallTimeout < const Duration(seconds: 5)
                    ? _bufferingStallTimeout
                    : const Duration(seconds: 5))
              : _bufferingStallTimeout);
    _bufferingStallTimer = Timer(effectiveTimeout, () {
      _bufferingStallTimer = null;
      if (_disposed ||
          generation != _playbackGeneration ||
          !_playWhenReady ||
          _sourceLoadPending ||
          !identical(player, _player) ||
          player.processingState != ProcessingState.buffering) {
        return;
      }
      final posDelta = player.position - _bufferingStallStartPosition;
      final bufDelta = player.bufferedPosition - _bufferingStallStartBuffered;
      if (posDelta >= const Duration(milliseconds: 300)) {
        return;
      }
      PlaybackNetworkPressure.instance.reportPlaybackStall();
      // If the link is crawling slowly (<100 kbps) yet still pulling audio
      // bytes into the buffer, give it one extra grace window instead of
      // aborting a stream that is actively progressing.
      if (allowOneSlowGrace && bufDelta >= const Duration(milliseconds: 1500)) {
        _armBufferingStallWatchdog(
          player,
          generation,
          allowOneSlowGrace: false,
        );
        return;
      }
      developer.log(
        'buffering stall detected after ${effectiveTimeout.inMilliseconds}ms '
        '(pos=${player.position.inMilliseconds}ms, '
        'bufDelta=${bufDelta.inMilliseconds}ms); triggering adaptive reconnect',
        name: 'InutilPlayback',
      );
      unawaited(
        _reportPlaybackFailure(
          const app_errors.PlayerException(
            'Reproducción detenida por red lenta; reconectando con menor consumo.',
            code: 'buffering_stall',
          ),
          generation,
          _activeRemoteTrack,
        ),
      );
    });
  }

  void _finishSourceLoad(int generation) {
    if (_sourceLoadGeneration == generation) {
      _sourceLoadGeneration = null;
    }
  }

  Future<bool> _prepareForSourceLoad(int generation) async {
    try {
      await _invalidateCrossfadeForExplicitAction();
    } catch (_) {
      _finishSourceLoad(generation);
      rethrow;
    }
    if (generation != _playbackGeneration || _disposed) {
      _finishSourceLoad(generation);
      return false;
    }
    return true;
  }

  int? _reportedFailureGeneration;
  Object? _reportedFailureToken;
  int? _diagnosticGeneration;
  Future<String>? _diagnosticFuture;
  TrackInfo? _activeRemoteTrack;
  bool _shuffleEnabled = false;
  PlaybackRepeatMode _repeatMode = PlaybackRepeatMode.off;
  List<String> _localQueueIds = const [];
  List<LocalTrack> _localQueueTracks = const [];
  bool _nativeLocalQueueLoaded = false;
  List<RemotePlaybackSource> _remoteQueueSources = const [];
  bool _remoteHasSingleLogicalItem = false;
  Future<void> _remoteQueueMutationTail = Future<void>.value();
  _JustAudioOperationLease? _activeQueueOperation;
  int _remoteQueueRevision = 0;
  Stopwatch? _remoteStartupWatch;
  bool _loggedRemoteDuration = false;
  bool _crossfadeEnabled = false;
  bool _sourceUpgradeActive = false;
  Duration _crossfadeDuration = const Duration(seconds: 5);
  int _crossfadeGeneration = 0;
  CrossfadePlaybackSource? _preparedCrossfadeSource;
  CrossfadePlaybackSource? _deferredCrossfadeSource;
  _JustAudioCrossfadeLoadPlan? _preparedCrossfadePlan;
  Future<void>? _crossfadePreparation;
  CrossfadeRamp? _crossfadeRamp;
  bool _crossfadePromotionInProgress = false;
  Completer<void>? _crossfadePromotionCompletion;
  bool _disableCrossfadeAfterHandoff = false;
  bool _crossfadePaused = false;
  int? _crossfadeStartGeneration;
  bool _skipSilenceEnabled = false;
  bool _appliedSkipSilenceEnabled = false;
  bool _skipSilenceConfigurationPending = false;
  bool _skipSilenceDeckMismatch = false;
  final Set<AudioPlayer> _uncertainSkipSilencePlayers = <AudioPlayer>{};
  final Map<AudioPlayer, Object> _timedOutSkipSilenceWriteTokens =
      <AudioPlayer, Object>{};
  int _skipSilenceRevision = 0;
  Future<void> _skipSilenceWriteTail = Future<void>.value();
  double _playbackSpeed = defaultPlaybackSpeed;
  bool _playbackSpeedConfigured = false;
  EqualizerSettings _audioEffects = EqualizerSettings.defaults;
  bool _audioEffectsConfigured = false;
  int _audioEffectsRevision = 0;
  Future<void> _audioEffectsWriteTail = Future<void>.value();
  final Map<AudioPlayer, int> _crossfadePlayLeases = <AudioPlayer, int>{};
  int _nextCrossfadePlayLease = 0;
  double _crossfadePrimaryGain = 1;
  double _crossfadeIncomingGain = 0;
  Future<void> _crossfadeVolumeWriteTail = Future<void>.value();
  final Set<Future<void>> _crossfadeRetirements = <Future<void>>{};
  int _standbyRetirementGeneration = 0;
  Future<void> _seekTail = Future<void>.value();
  int _seekRevision = 0;
  StreamSubscription<PlayerException>? _crossfadeErrorSubscription;
  bool _disposed = false;
  bool _appInBackground = false;

  bool _shouldPublishPositionSnapshot(Duration position) {
    if (!_appInBackground) {
      return true;
    }
    final delta = position - _snapshot.position;
    // A seek, a new item or an accelerated silence jump is reported at once.
    return delta < Duration.zero ||
        delta >= _backgroundPositionSnapshotInterval;
  }

  Future<void> _initializeNotificationArtworkSafely() async {
    try {
      await _notificationArtworkService.initialize();
    } catch (error, stackTrace) {
      developer.log(
        'Optional notification artwork initialization failed',
        name: 'InutilPlayback',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Stream<PlayerSnapshot> get snapshotStream => _snapshotController.stream;

  @override
  PlayerSnapshot get currentSnapshot => _snapshot;

  @override
  bool get supportsLocalQueueReplacement => true;

  @override
  bool get crossfadeEnabled => _crossfadeEnabled;

  @override
  bool get supportsSkipSilence => _supportsSkipSilence;

  @override
  bool get skipSilenceEnabled => _skipSilenceEnabled;

  @override
  double get playbackSpeed => _playbackSpeed;

  @override
  bool get supportsAudioEffects => _supportsAudioEffects;

  @override
  EqualizerSettings get audioEffects => _audioEffects;

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    final normalized = clampPlaybackSpeed(speed);
    if ((_playbackSpeed - normalized).abs() < 0.001 && _playbackSpeedConfigured) {
      return;
    }
    _playbackSpeed = normalized;
    _playbackSpeedConfigured = true;
    if (_disposed) return;
    final active = _player;
    final standby = _crossfadePlayer;
    await Future.wait<void>([
      _applyPlaybackSpeedToPlayer(active, normalized),
      if (standby != null) _applyPlaybackSpeedToPlayer(standby, normalized),
    ]);
  }

  Future<void> _applyPlaybackSpeedToPlayer(
    AudioPlayer player,
    double speed,
  ) async {
    if ((player.speed - speed).abs() <= 0.001) {
      return;
    }
    try {
      await player.setSpeed(speed).timeout(_operationTimeout);
    } catch (error, stackTrace) {
      developer.log(
        'Failed to apply playback speed on just_audio deck',
        name: 'InutilPlayback',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> configureAudioEffects(EqualizerSettings settings) {
    _audioEffects = settings;
    _audioEffectsConfigured = true;
    final revision = ++_audioEffectsRevision;
    if (_disposed || !_supportsAudioEffects) {
      return Future<void>.value();
    }
    final previous = _audioEffectsWriteTail;
    final write = previous.catchError((_) {}).then<void>((_) async {
      if (_disposed || revision != _audioEffectsRevision) {
        return;
      }
      final targets = <AudioPlayer>{_player, ?_crossfadePlayer}.toList();
      await Future.wait<void>([
        for (final player in targets)
          _applyAudioEffectsToPlayer(player, settings, revision),
      ]);
    });
    _audioEffectsWriteTail = write.catchError((_) {});
    return write;
  }

  void _ensureDeckEffectsAttached(AudioPlayer player) {
    final effects = _deckAudioEffects[player];
    if (effects == null || effects.listeningParameters) {
      return;
    }
    effects.listeningParameters = true;
    effects.equalizer.parameters
        .then((params) async {
          effects.parameters = params;
          if (_disposed ||
              (!identical(player, _player) &&
                  !identical(player, _crossfadePlayer))) {
            return;
          }
          await _applyEqualizerBandsToParameters(params, _audioEffects);
        })
        .catchError((Object error, StackTrace stackTrace) {
          developer.log(
            'Could not resolve Android equalizer parameters',
            name: 'InutilPlayback',
            error: error,
            stackTrace: stackTrace,
          );
        });
  }

  Future<void> _applyEqualizerBandsToParameters(
    AndroidEqualizerParameters params,
    EqualizerSettings settings,
  ) async {
    final count = params.bands.length;
    for (var i = 0; i < count && i < settings.bandGainsDb.length; i++) {
      final target = settings.bandGainsDb[i]
          .clamp(params.minDecibels, params.maxDecibels)
          .toDouble();
      if ((params.bands[i].gain - target).abs() > 0.01) {
        await params.bands[i].setGain(target);
      }
    }
  }

  Future<void> _applyAudioEffectsToPlayer(
    AudioPlayer player,
    EqualizerSettings settings,
    int revision,
  ) async {
    final effects = _deckAudioEffects[player];
    if (effects == null) {
      return;
    }
    try {
      await effects.loudnessEnhancer.setTargetGain(settings.loudnessGainDb);
      if (_disposed || revision != _audioEffectsRevision) return;
      await effects.loudnessEnhancer.setEnabled(settings.loudnessEnabled);
      if (_disposed || revision != _audioEffectsRevision) return;
      await effects.equalizer.setEnabled(settings.enabled);
      if (_disposed || revision != _audioEffectsRevision) return;
      final params = effects.parameters;
      if (params != null) {
        await _applyEqualizerBandsToParameters(params, settings);
      }
    } catch (error, stackTrace) {
      developer.log(
        'Failed to apply Android audio effects on deck',
        name: 'InutilPlayback',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> configureSkipSilence({required bool enabled}) async {
    _skipSilenceEnabled = enabled;
    final revision = ++_skipSilenceRevision;
    if (_disposed || !_supportsSkipSilence) {
      return;
    }
    if (_crossfadeRamp != null ||
        _crossfadeStartGeneration != null ||
        _crossfadePromotionInProgress) {
      // Reconfiguring ExoPlayer's AudioSink while both decks are audible can
      // produce a discontinuity. Keep this transition untouched and apply the
      // newest value immediately after its atomic promotion or reset.
      _skipSilenceConfigurationPending = true;
      return;
    }
    _skipSilenceConfigurationPending = false;
    final synchronized = await _scheduleSkipSilenceApply(revision);
    if (!synchronized && revision == _skipSilenceRevision) {
      final hadMismatchedStandby = _skipSilenceDeckMismatch;
      await _discardUnsynchronizedCrossfadeDeck();
      if (!hadMismatchedStandby && revision == _skipSilenceRevision) {
        // With only the active deck there is nothing to quarantine. Perform
        // one forced, bounded resynchronization now instead of leaving the
        // preference pending until a future standby happens to be prepared.
        await _flushPendingSkipSilenceConfiguration();
      }
    } else if (synchronized &&
        revision == _skipSilenceRevision &&
        !_skipSilenceConfigurationPending) {
      // This write may have superseded a flush that an already-due crossfade
      // was waiting on. Wake that handoff even when the outgoing deck has
      // completed and can no longer publish another position event.
      _maybeStartCrossfade();
    }
  }

  Future<bool> _scheduleSkipSilenceApply(int revision) {
    final previous = _skipSilenceWriteTail;
    final write = previous.catchError((_) {}).then<bool>((_) async {
      if (_disposed ||
          !_supportsSkipSilence ||
          revision != _skipSilenceRevision) {
        return true;
      }
      if (_crossfadeRamp != null ||
          _crossfadeStartGeneration != null ||
          _crossfadePromotionInProgress) {
        _skipSilenceConfigurationPending = true;
        return true;
      }
      final enabled = _skipSilenceEnabled;
      final players = <AudioPlayer>{_player, ?_crossfadePlayer}.toList();
      final results = await Future.wait<_SkipSilenceWriteResult>([
        for (final player in players)
          _applySkipSilenceToPlayer(player, enabled, logFailure: false),
      ]);
      if (_disposed || revision != _skipSilenceRevision) {
        // A newer serialized write will converge every surviving deck. Never
        // let this obsolete result discard a standby prepared for that value.
        return true;
      }
      if (results.contains(_SkipSilenceWriteResult.timedOut)) {
        // The call may have reached ExoPlayer even though its channel response
        // was lost. Do not retry the same value (just_audio may short-circuit
        // it locally) and never let an uncertain standby become audible.
        if (players.length > 1) {
          _skipSilenceDeckMismatch = true;
        }
        _skipSilenceConfigurationPending = true;
        return false;
      }
      final failedPlayers = <AudioPlayer>[
        for (var index = 0; index < players.length; index++)
          if (results[index] == _SkipSilenceWriteResult.failed) players[index],
      ];
      if (failedPlayers.isNotEmpty) {
        // Player activation can briefly race the first platform-channel call.
        // Retry only the failed decks once; successful decks are left alone.
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (_disposed || revision != _skipSilenceRevision) {
          return true;
        }
        final retryResults = await Future.wait<_SkipSilenceWriteResult>([
          for (final player in failedPlayers)
            _applySkipSilenceToPlayer(player, enabled),
        ]);
        if (_disposed || revision != _skipSilenceRevision) {
          return true;
        }
        if (retryResults.any(
          (result) => result != _SkipSilenceWriteResult.applied,
        )) {
          if (players.length > 1) {
            // Never allow a mismatched standby to become audible.
            _skipSilenceDeckMismatch = true;
          }
          if (revision == _skipSilenceRevision) {
            _skipSilenceConfigurationPending = true;
          }
          return false;
        }
      }
      _appliedSkipSilenceEnabled = enabled;
      _skipSilenceDeckMismatch = false;
      if (revision == _skipSilenceRevision) {
        _skipSilenceConfigurationPending = false;
      }
      return true;
    });
    _skipSilenceWriteTail = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<_SkipSilenceWriteResult> _applySkipSilenceToPlayer(
    AudioPlayer player,
    bool enabled, {
    bool logFailure = true,
  }) async {
    if (_timedOutSkipSilenceWriteTokens.containsKey(player)) {
      // The original method-channel call is still alive. A second write could
      // appear to succeed and then be rolled back when that older Future
      // finally fails inside just_audio, so wait for its settlement callback.
      _uncertainSkipSilencePlayers.add(player);
      return _SkipSilenceWriteResult.timedOut;
    }
    final requiresForcedResynchronization = _uncertainSkipSilencePlayers
        .contains(player);

    Future<_SkipSilenceWriteResult> writeValue(bool value) async {
      final nativeWrite = player.setSkipSilenceEnabled(value);
      try {
        await nativeWrite.timeout(_skipSilenceWriteTimeout);
        return _SkipSilenceWriteResult.applied;
      } on TimeoutException catch (error, stackTrace) {
        _uncertainSkipSilencePlayers.add(player);
        _trackTimedOutSkipSilenceWrite(player, nativeWrite);
        developer.log(
          'skip silence configuration timed out',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
        return _SkipSilenceWriteResult.timedOut;
      } catch (error, stackTrace) {
        if (requiresForcedResynchronization) {
          _uncertainSkipSilencePlayers.add(player);
        }
        // This is an auxiliary audio processor. Its failure must never stop,
        // seek, reload or dismantle either crossfade deck.
        if (logFailure) {
          developer.log(
            'skip silence configuration failed after retry',
            name: 'InutilPlayback',
            error: error,
            stackTrace: stackTrace,
          );
        }
        return _SkipSilenceWriteResult.failed;
      }
    }

    // just_audio updates its local value before awaiting the Android method
    // channel. Once an ambiguous call has actually settled, toggle through the
    // opposite value so the desired write cannot be satisfied by that cache.
    if (requiresForcedResynchronization) {
      final reset = await writeValue(!enabled);
      if (reset != _SkipSilenceWriteResult.applied) {
        return reset;
      }
    }
    final result = await writeValue(enabled);
    if (result == _SkipSilenceWriteResult.applied) {
      _uncertainSkipSilencePlayers.remove(player);
    }
    return result;
  }

  void _trackTimedOutSkipSilenceWrite(
    AudioPlayer player,
    Future<void> nativeWrite,
  ) {
    final token = Object();
    _timedOutSkipSilenceWriteTokens[player] = token;
    unawaited(
      nativeWrite.then<void>(
        (_) => _handleTimedOutSkipSilenceWriteSettlement(player, token),
        onError: (Object _, StackTrace _) =>
            _handleTimedOutSkipSilenceWriteSettlement(player, token),
      ),
    );
  }

  void _handleTimedOutSkipSilenceWriteSettlement(
    AudioPlayer player,
    Object token,
  ) {
    if (!identical(_timedOutSkipSilenceWriteTokens[player], token)) {
      return;
    }
    _timedOutSkipSilenceWriteTokens.remove(player);
    if (_disposed ||
        (!identical(player, _player) && !identical(player, _crossfadePlayer))) {
      _uncertainSkipSilencePlayers.remove(player);
      return;
    }
    // Whether the old call eventually succeeded or rolled its optimistic
    // cache back, its ordering is now known and a forced latest-value write is
    // safe. Recover asynchronously without blocking stop/seek/UI operations.
    _skipSilenceConfigurationPending = true;
    unawaited(_recoverSkipSilenceAfterTimedOutWrite());
  }

  Future<void> _recoverSkipSilenceAfterTimedOutWrite() async {
    try {
      await _flushPendingSkipSilenceConfiguration();
    } catch (error, stackTrace) {
      if (!_disposed) {
        developer.log(
          'skip silence timeout recovery failed',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  bool get _hasUncertainSkipSilenceDecks {
    bool isUncertain(AudioPlayer player) =>
        _uncertainSkipSilencePlayers.contains(player) ||
        _timedOutSkipSilenceWriteTokens.containsKey(player);
    final standby = _crossfadePlayer;
    return isUncertain(_player) || (standby != null && isUncertain(standby));
  }

  Future<void> _discardUnsynchronizedCrossfadeDeck() async {
    if (_disposed || !_skipSilenceDeckMismatch || _crossfadePlayer == null) {
      return;
    }
    _crossfadeGeneration++;
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  Future<void> _flushPendingSkipSilenceConfiguration() async {
    if (!_skipSilenceConfigurationPending ||
        _disposed ||
        _crossfadeRamp != null ||
        _crossfadeStartGeneration != null ||
        _crossfadePromotionInProgress) {
      return;
    }
    _skipSilenceConfigurationPending = false;
    final revision = _skipSilenceRevision;
    final synchronized = await _scheduleSkipSilenceApply(revision);
    if (!synchronized && revision == _skipSilenceRevision) {
      await _discardUnsynchronizedCrossfadeDeck();
      return;
    }
    if (synchronized &&
        revision == _skipSilenceRevision &&
        !_skipSilenceConfigurationPending) {
      // A crossfade startup may have yielded specifically for this write.
      // Re-evaluate immediately; a completed outgoing deck will not emit
      // another position tick to wake the handoff up.
      _maybeStartCrossfade();
    }
  }

  @override
  Future<bool> upgradeRemoteSource(
    RemotePlaybackSource source, {
    bool Function()? shouldContinue,
  }) async {
    final before = _snapshot;
    final duration = before.duration;
    if (_disposed ||
        _sourceUpgradeActive ||
        _sourceLoadPending ||
        !before.isRemote ||
        before.status != PlayerStatus.playing ||
        before.sourceUrl != source.track.url ||
        before.trackId !=
            (source.track.id.isEmpty ? source.track.url : source.track.id) ||
        before.queueEntryId != source.queueEntryId ||
        duration == null ||
        duration - _player.position <=
            _crossfadeDuration + const Duration(seconds: 3) ||
        _crossfadeRamp != null ||
        _crossfadeStartGeneration != null ||
        _crossfadePreparation != null ||
        _preparedCrossfadeSource != null ||
        _crossfadePromotionInProgress ||
        !(shouldContinue?.call() ?? true)) {
      return false;
    }
    final sources = List<RemotePlaybackSource>.of(_remoteQueueSources);
    final index = sources.indexWhere(
      (entry) => entry.queueEntryId == source.queueEntryId,
    );
    if (index < 0 || index != _player.currentIndex) return false;
    sources[index] = source;
    final plan = _JustAudioCrossfadeLoadPlan(
      audioSources: sources.map(_remoteAudioSource).toList(growable: false),
      initialIndex: index,
      localTracks: const [],
      remoteSources: sources,
      remoteHasSingleLogicalItem: _remoteHasSingleLogicalItem,
      nativeLocalQueueLoaded: false,
      shuffleOrder: null,
    );
    final playbackGeneration = _playbackGeneration;
    final queueRevision = _remoteQueueRevision;
    final intentRevision = _playIntentRevision;
    final seekRevision = _seekRevision;
    final generation = ++_crossfadeGeneration;
    final outgoing = _player;
    final prepared = RemoteCrossfadePlaybackSource(source);
    var committed = false;
    _sourceUpgradeActive = true;
    bool isCurrent() =>
        !_disposed &&
        _sourceUpgradeActive &&
        generation == _crossfadeGeneration &&
        playbackGeneration == _playbackGeneration &&
        queueRevision == _remoteQueueRevision &&
        intentRevision == _playIntentRevision &&
        seekRevision == _seekRevision &&
        _playWhenReady &&
        _snapshot.status == PlayerStatus.playing &&
        _snapshot.queueEntryId == before.queueEntryId &&
        (shouldContinue?.call() ?? true);
    try {
      await _resetCrossfadeState(
        restorePrimaryVolume: true,
        preserveStandby: true,
        preserveSourceUpgrade: true,
      );
      if (!isCurrent()) return false;
      final preparation = _prepareCrossfadeSource(
        prepared,
        plan,
        generation,
        initialPosition: outgoing.position,
      );
      _crossfadePreparation = preparation;
      await preparation;
      if (identical(_crossfadePreparation, preparation)) {
        _crossfadePreparation = null;
      }
      final incoming = _crossfadePlayer;
      if (!isCurrent() ||
          incoming == null ||
          _preparedCrossfadeSource != prepared) {
        return false;
      }
      final detectedDuration = incoming.duration;
      if (detectedDuration != null &&
          (detectedDuration - duration).abs() > const Duration(seconds: 2)) {
        return false;
      }
      await incoming
          .seek(outgoing.position, index: index)
          .timeout(_operationTimeout);
      if (!isCurrent()) return false;
      if (incoming.processingState != ProcessingState.ready) {
        await incoming.playerStateStream
            .firstWhere(
              (state) => state.processingState == ProcessingState.ready,
            )
            .timeout(_operationTimeout);
      }
      if (!isCurrent()) return false;
      // The first seek may have waited for a decoder buffer. Align once more
      // inside that now-warm range, then start muted without pausing the source.
      await incoming
          .seek(outgoing.position, index: index)
          .timeout(_operationTimeout);
      if (!isCurrent()) return false;
      unawaited(_playCrossfadeIncoming(incoming, generation, prepared));
      if (!incoming.playing ||
          incoming.processingState != ProcessingState.ready) {
        await incoming.playerStateStream
            .firstWhere(
              (state) =>
                  state.playing &&
                  state.processingState == ProcessingState.ready,
            )
            .timeout(_operationTimeout);
      }
      if (!isCurrent()) return false;
      // Starting a prepared decoder can buffer after the last seek while the
      // original keeps advancing. Align again after that readiness boundary,
      // before either deck's gain changes, instead of exposing an old clock.
      if ((incoming.position - outgoing.position).abs() >
          const Duration(milliseconds: 50)) {
        await incoming
            .seek(outgoing.position, index: index)
            .timeout(_operationTimeout);
        if (!isCurrent()) return false;
        if (incoming.processingState != ProcessingState.ready) {
          await incoming.playerStateStream
              .firstWhere(
                (state) => state.processingState == ProcessingState.ready,
              )
              .timeout(_operationTimeout);
        }
      }
      if (!isCurrent() ||
          (incoming.position - outgoing.position).abs() >
              const Duration(milliseconds: 250)) {
        return false;
      }
      late final CrossfadeRamp ramp;
      // Both decks carry the same recording, so any real overlap phase-mixes
      // identical waveforms and produces destructive comb filtering (the
      // audible dip). Hand off within a single tick instead: the first tick
      // lands at full progress, muting the outgoing deck exactly when the
      // incoming one reaches full gain.
      ramp = CrossfadeRamp(
        duration: const Duration(milliseconds: 20),
        tickInterval: const Duration(milliseconds: 20),
        applyGains: (gains) async {
          if (!isCurrent() || !identical(_crossfadeRamp, ramp)) {
            ramp.cancel();
            return;
          }
          _crossfadePrimaryGain = gains.outgoing * gains.outgoing;
          _crossfadeIncomingGain = gains.incoming * gains.incoming;
          await _writeCrossfadeVolumes(
            outgoing: outgoing,
            incoming: incoming,
            outgoingVolume: _crossfadePrimaryGain * _effectivePrimaryVolume,
            incomingVolume:
                _crossfadeIncomingGain * _effectiveIncomingVolume(prepared),
          );
        },
      );
      _crossfadeRamp = ramp;
      if (!await ramp.start() || !isCurrent()) return false;
      await _promoteCrossfadePlayer(
        generation: generation,
        outgoing: outgoing,
        incoming: incoming,
        source: prepared,
      );
      committed = identical(_player, incoming);
      return committed;
    } catch (error, stackTrace) {
      if (!_disposed) {
        developer.log(
          'just_audio source upgrade kept the original source',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }
      return false;
    } finally {
      if (generation == _crossfadeGeneration) {
        _sourceUpgradeActive = false;
        if (!committed) {
          _crossfadeGeneration++;
          await _resetCrossfadeState(restorePrimaryVolume: true);
        }
      }
    }
  }

  Future<void> _cancelSourceUpgradeForAction() async {
    if (!_sourceUpgradeActive) return;
    _sourceUpgradeActive = false;
    _crossfadeGeneration++;
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  @override
  Future<void> configureCrossfade({
    required bool enabled,
    required Duration duration,
  }) async {
    if (duration <= Duration.zero) {
      throw ArgumentError.value(duration, 'duration', 'Must be positive.');
    }
    _crossfadeDuration = duration;
    final decision = crossfadeConfigurationDecision(
      currentEnabled: _crossfadeEnabled,
      overlapActive: _crossfadeRamp != null,
      requestedEnabled: enabled,
    );
    _crossfadeEnabled = decision.enabled;
    _disableCrossfadeAfterHandoff = decision.disableAfterHandoff;
    switch (decision.action) {
      case CrossfadeConfigurationAction.checkStart:
        _maybeStartCrossfade();
      case CrossfadeConfigurationAction.reset:
        _crossfadeGeneration++;
        await _resetCrossfadeState(restorePrimaryVolume: true);
      case CrossfadeConfigurationAction.none:
      case CrossfadeConfigurationAction.deferDisable:
        return;
    }
  }

  @override
  Future<void> prepareCrossfade(CrossfadePlaybackSource? source) async {
    if (_disposed || _sourceUpgradeActive) {
      return;
    }
    if (!_crossfadeEnabled || source == null) {
      _crossfadeGeneration++;
      await _resetCrossfadeState(restorePrimaryVolume: true);
      return;
    }
    if (_crossfadeRamp != null) {
      return;
    }

    final effectiveSource = _effectiveCrossfadeSource(source);
    // On cellular data, avoid spawning a second HTTP ExoPlayer standby deck
    // (and buffering 35s of audio + a second Opus decoder) at 0:00 of a song
    // while the user may still skip tracks. Defer until the final 30 seconds
    // of the current song so cellular skips stay fast and crossfade still
    // engages seamlessly when listening through.
    if (_shouldDeferRemoteCrossfade(effectiveSource)) {
      _deferredCrossfadeSource = effectiveSource;
      return;
    }
    _deferredCrossfadeSource = null;
    // Capture the physical successor before the first await. This preserves a
    // duplicate occurrence selected by just_audio's native shuffle order.
    final loadPlan = _crossfadeLoadPlan(effectiveSource);
    final existing = _preparedCrossfadeSource;
    final preparation = _crossfadePreparation;
    if (existing?.logicalKey == effectiveSource.logicalKey &&
        _preparedCrossfadePlan?.initialIndex == loadPlan.initialIndex) {
      if (preparation != null) {
        await preparation;
      }
      return;
    }
    final generation = ++_crossfadeGeneration;
    // Promotion schedules a delayed stop for the outgoing deck. Cancel that
    // retirement synchronously, before any awaited volume/reset work, when the
    // same deck is about to be reused for the next preparation.
    _standbyRetirementGeneration++;
    await _resetCrossfadeState(
      restorePrimaryVolume: true,
      preserveStandby: preparation == null,
    );
    if (!_isCrossfadeCurrent(generation)) {
      return;
    }
    final future = _prepareCrossfadeSource(
      effectiveSource,
      loadPlan,
      generation,
    );
    _crossfadePreparation = future;
    try {
      await future;
    } finally {
      if (identical(_crossfadePreparation, future)) {
        _crossfadePreparation = null;
      }
    }
  }

  CrossfadePlaybackSource _effectiveCrossfadeSource(
    CrossfadePlaybackSource requested,
  ) {
    if (_nativeLocalQueueLoaded && requested is LocalCrossfadePlaybackSource) {
      final nextIndex = _player.nextIndex;
      if (nextIndex != null &&
          nextIndex >= 0 &&
          nextIndex < _localQueueTracks.length) {
        // just_audio owns the effective shuffled order for a native local
        // playlist. Use that exact successor instead of a second random plan.
        return LocalCrossfadePlaybackSource(_localQueueTracks[nextIndex]);
      }
    }
    return requested;
  }

  @override
  Future<void> playRemote(TrackInfo track) async {
    final source = track.streamUrl;
    if (source == null || source.isEmpty) {
      throw const app_errors.PlayerException(
        'No hay una URL reproducible. Obtén la información del track primero.',
        code: 'missing_stream_url',
      );
    }
    final uri = Uri.tryParse(source);
    if (uri == null || !uri.hasScheme) {
      throw const app_errors.PlayerException(
        'La URL reproducible no es válida.',
        code: 'invalid_stream_url',
      );
    }
    await playRemoteSource(
      RemotePlaybackSource(
        track: track,
        uri: uri,
        queueEntryId: 'standalone:${track.id.isEmpty ? track.url : track.id}',
        httpHeaders: track.httpHeaders,
        isOnlyLogicalQueueItem: true,
      ),
    );
  }

  @override
  Future<void> playRemoteSource(RemotePlaybackSource source) async {
    final generation = ++_playbackGeneration;
    _beginPlaybackIntent(generation);
    _remoteQueueRevision++;
    _cancelActiveSourceLoad();
    if (!await _prepareForSourceLoad(generation)) {
      return;
    }
    final track = source.track;

    _activeRemoteTrack = track;
    _localQueueIds = const [];
    _localQueueTracks = const [];
    _nativeLocalQueueLoaded = false;
    _reportedFailureGeneration = null;
    _reportedFailureToken = null;
    _diagnosticGeneration = null;
    _diagnosticFuture = null;
    _emit(
      PlayerSnapshot(
        status: PlayerStatus.loading,
        title: track.title,
        artist: track.artist,
        album: track.album,
        trackId: track.id.isEmpty ? track.url : track.id,
        queueEntryId: source.queueEntryId,
        sourceUrl: track.url,
        thumbnailUrl: track.thumbnailUrl,
        duration: track.duration,
        volume: _masterVolume,
        isRemote: true,
      ),
    );
    _remoteStartupWatch = Stopwatch()..start();
    _loggedRemoteDuration = track.duration != null;
    developer.log(
      'playRemote start, hasDuration=${track.duration != null}, '
      'hasHeaders=${track.httpHeaders?.isNotEmpty == true}, '
      'format=${track.streamExtension ?? 'unknown'}',
      name: 'InutilPlayback',
    );
    await _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration) {
          return;
        }
        _localQueueIds = const [];
        _remoteQueueSources = [source];
        _remoteHasSingleLogicalItem = source.isOnlyLogicalQueueItem;
        try {
          final loadedDuration = await _player.setAudioSources(
            [_remoteAudioSource(source)],
            initialIndex: 0,
            initialPosition: Duration.zero,
            // Validate the signed URL before reporting that playback has
            // started. This turns HTTP/format failures into a catchable error
            // instead of a later, easily lost background event.
            preload: true,
          );
          if (generation == _playbackGeneration &&
              _usableDuration(loadedDuration) != null) {
            _emit(_snapshot.copyWith(duration: loadedDuration));
          }
        } catch (error) {
          if (generation == _playbackGeneration) {
            final baseMessage = _playerErrorMessage(error);
            final message = await _diagnosticMessage(error, generation, track);
            if (message != baseMessage) {
              throw app_errors.PlayerException(
                message,
                code: 'playback_source_error',
                details: error,
              );
            }
          }
          rethrow;
        }
        if (generation != _playbackGeneration) {
          return;
        }
        developer.log(
          'setAudioSources returned after ${_remoteStartupWatch?.elapsedMilliseconds ?? 0}ms',
          name: 'InutilPlayback',
        );
        await _applyPlaybackOptions();
        if (generation != _playbackGeneration) {
          return;
        }
        _trackNormalizationGain = computeTrackLoudnessGain(
          track.streamLoudnessDb,
        );
        await _player.setVolume(_effectivePrimaryVolume);
        if (generation != _playbackGeneration) {
          return;
        }
        _startPlayback(generation);
        developer.log(
          'play requested after ${_remoteStartupWatch?.elapsedMilliseconds ?? 0}ms',
          name: 'InutilPlayback',
        );
      },
      isSourceLoad: true,
      label: 'setAudioSources',
      onTimeout: () {
        _handleSourceLoadTimeout(generation);
      },
    ).whenComplete(() => _finishSourceLoad(generation));
  }

  @override
  Future<void> updateRemoteQueue(
    List<RemotePlaybackSource> upcoming, {
    bool finalize = true,
  }) {
    final generation = _playbackGeneration;
    final revision = ++_remoteQueueRevision;
    final desired = List<RemotePlaybackSource>.unmodifiable(upcoming);
    return _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration ||
            revision != _remoteQueueRevision ||
            _remoteQueueSources.isEmpty) {
          return;
        }
        await _reconcileRemoteQueue(
          desired,
          generation,
          revision,
          finalize: finalize,
        );
      },
      label: 'updateRemoteQueue',
      isCancellableBackground: true,
      onTimeout: () {
        if (generation == _playbackGeneration &&
            revision == _remoteQueueRevision) {
          _remoteQueueRevision++;
        }
      },
    );
  }

  Future<void> _reconcileRemoteQueue(
    List<RemotePlaybackSource> upcoming,
    int generation,
    int revision, {
    required bool finalize,
  }) async {
    var currentIndex = _player.currentIndex;
    if (currentIndex == null ||
        currentIndex < 0 ||
        currentIndex >= _remoteQueueSources.length) {
      return;
    }
    final currentEntryId = _remoteQueueSources[currentIndex].queueEntryId;

    bool isCurrent() {
      if (_disposed ||
          generation != _playbackGeneration ||
          revision != _remoteQueueRevision) {
        return false;
      }
      final index = _player.currentIndex;
      return index != null &&
          index >= 0 &&
          index < _remoteQueueSources.length &&
          _remoteQueueSources[index].queueEntryId == currentEntryId;
    }

    if (currentIndex > 1) {
      final removeCount = currentIndex - 1;
      await _player.removeAudioSourceRange(0, removeCount);
      if (!isCurrent()) {
        return;
      }
      _remoteQueueSources.removeRange(0, removeCount);
      currentIndex = 1;
    }

    for (var offset = 0; offset < upcoming.length; offset++) {
      if (!isCurrent()) {
        return;
      }
      final desired = upcoming[offset];
      final targetIndex = currentIndex + 1 + offset;
      if (targetIndex < _remoteQueueSources.length &&
          _remoteQueueSources[targetIndex].sourceKey == desired.sourceKey) {
        continue;
      }

      var existingIndex = -1;
      for (
        var index = targetIndex + 1;
        index < _remoteQueueSources.length;
        index++
      ) {
        if (_remoteQueueSources[index].sourceKey == desired.sourceKey) {
          existingIndex = index;
          break;
        }
      }
      if (existingIndex >= 0) {
        await _player.moveAudioSource(existingIndex, targetIndex);
        if (!isCurrent()) {
          return;
        }
        final moved = _remoteQueueSources.removeAt(existingIndex);
        _remoteQueueSources.insert(targetIndex, moved);
      } else {
        await _player.insertAudioSource(
          targetIndex,
          _remoteAudioSource(desired),
        );
        if (!isCurrent()) {
          return;
        }
        _remoteQueueSources.insert(targetIndex, desired);
      }
    }

    final desiredLength = currentIndex + 1 + upcoming.length;
    while (finalize && _remoteQueueSources.length > desiredLength) {
      if (!isCurrent()) {
        return;
      }
      final removeIndex = _remoteQueueSources.length - 1;
      await _player.removeAudioSourceAt(removeIndex);
      if (!isCurrent()) {
        return;
      }
      _remoteQueueSources.removeAt(removeIndex);
    }
  }

  Future<void> _enqueueQueueMutation(
    Future<void> Function() mutation, {
    bool isSourceLoad = false,
    bool isCancellableBackground = false,
    required String label,
    void Function()? onTimeout,
  }) {
    final operation = _remoteQueueMutationTail.then((_) async {
      if (_disposed) {
        return;
      }
      final lease = _JustAudioOperationLease(
        isSourceLoad: isSourceLoad,
        isCancellableBackground: isCancellableBackground,
      );
      _activeQueueOperation = lease;
      try {
        await _runWithDeadline(
          mutation,
          lease,
          label: label,
          onTimeout: onTimeout,
        );
      } finally {
        if (identical(_activeQueueOperation, lease)) {
          _activeQueueOperation = null;
        }
      }
    });
    _remoteQueueMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _runWithDeadline(
    Future<void> Function() operation,
    _JustAudioOperationLease lease, {
    required String label,
    void Function()? onTimeout,
  }) {
    final result = Completer<void>();
    Future<void>.sync(operation).then(
      (_) {
        if (!result.isCompleted) {
          result.complete();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!result.isCompleted) {
          result.completeError(error, stackTrace);
        }
      },
    );
    lease.cancelled.then((_) {
      if (!result.isCompleted) {
        result.complete();
      }
    });
    final isMobileOrSlow =
        PlaybackNetworkPressure.instance.isMobileData ||
        PlaybackNetworkPressure.instance.preferLowBandwidth;
    final sourceLoadCap = isMobileOrSlow
        ? const Duration(seconds: 9)
        : const Duration(seconds: 15);
    final effectiveTimeout = _operationDeadline == null
        ? (lease.isSourceLoad &&
                  label == 'setAudioSources' &&
                  _operationTimeout > sourceLoadCap
              ? sourceLoadCap
              : (label == 'updateRemoteQueue' &&
                        _operationTimeout > const Duration(seconds: 8)
                    ? const Duration(seconds: 8)
                    : _operationTimeout))
        : _operationTimeout;
    void completeTimeout() {
      if (result.isCompleted || lease.isCancelled) {
        return;
      }
      try {
        if (lease.isSourceLoad && label == 'setAudioSources') {
          PlaybackNetworkPressure.instance.reportPlaybackStall();
        }
        onTimeout?.call();
        result.completeError(
          TimeoutException(
            'just_audio $label exceeded $effectiveTimeout',
            effectiveTimeout,
          ),
        );
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    }

    Timer? timer;
    final injectedDeadline = _operationDeadline;
    if (injectedDeadline == null) {
      timer = Timer(effectiveTimeout, completeTimeout);
    } else {
      injectedDeadline(effectiveTimeout).then(
        (_) => completeTimeout(),
        onError: (Object error, StackTrace stackTrace) {
          if (!result.isCompleted) {
            result.completeError(error, stackTrace);
          }
        },
      );
    }
    return result.future.whenComplete(() => timer?.cancel());
  }

  Future<void> _runStandaloneWithDeadline(
    Future<void> Function() operation, {
    required String label,
  }) {
    return _runWithDeadline(
      operation,
      _JustAudioOperationLease(isSourceLoad: false),
      label: label,
    );
  }

  void _cancelActiveSourceLoad() {
    final operation = _activeQueueOperation;
    if (operation != null &&
        (operation.isSourceLoad || operation.isCancellableBackground)) {
      operation.cancel();
    }
  }

  void _cancelActiveQueueOperation() {
    _activeQueueOperation?.cancel();
  }

  void _handleSourceLoadTimeout(int generation) {
    if (_disposed || generation != _playbackGeneration) {
      return;
    }
    _playbackGeneration++;
    _remoteQueueRevision++;
    _crossfadeGeneration++;
    _standbyRetirementGeneration++;
    unawaited(_resetCrossfadeState(restorePrimaryVolume: true));
    // Establish failure ownership before stop's synchronous playing=false
    // notification. The controller may recover this source; treating this
    // teardown event as a user pause would cancel that bounded recovery.
    _emit(
      _snapshot.copyWith(
        status: PlayerStatus.failed,
        errorMessage: 'El reproductor tardó demasiado en abrir el audio.',
      ),
    );
    // stop() switches just_audio's platform activation synchronously. That
    // interrupts the still-alive native load before its Future can complete
    // and publish a source after this timeout.
    unawaited(
      _player.stop().catchError((Object error, StackTrace stackTrace) {
        developer.log(
          'failed to interrupt timed-out source load',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  @override
  Future<void> playLocal(LocalTrack track) async {
    final generation = ++_playbackGeneration;
    _beginPlaybackIntent(generation);
    _activeRemoteTrack = null;
    _remoteQueueRevision++;
    _cancelActiveSourceLoad();
    if (!await _prepareForSourceLoad(generation)) {
      return;
    }
    _localQueueIds = const [];
    _localQueueTracks = const [];
    _nativeLocalQueueLoaded = false;
    _emit(
      PlayerSnapshot(
        status: PlayerStatus.loading,
        title: track.title,
        artist: track.artist,
        album: track.album,
        trackId: track.id,
        sourceUrl: track.sourceUrl,
        thumbnailUrl: track.thumbnailPath ?? track.thumbnailUrl,
        duration: track.duration,
        volume: _masterVolume,
        isRemote: false,
        isExternal: track.isExternal,
      ),
    );
    await _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration) {
          return;
        }
        _remoteQueueSources = const [];
        _remoteHasSingleLogicalItem = false;
        await _player.setAudioSource(_localAudioSource(track));
        if (generation != _playbackGeneration) {
          return;
        }
        await _applyPlaybackOptions();
        if (generation != _playbackGeneration) {
          return;
        }
        _trackNormalizationGain = 1.0;
        await _player.setVolume(_effectivePrimaryVolume);
        if (generation != _playbackGeneration) {
          return;
        }
        _localQueueIds = [track.id];
        _localQueueTracks = [track];
        _nativeLocalQueueLoaded = false;
        _startPlayback(generation);
      },
      isSourceLoad: true,
      label: 'setAudioSource',
      onTimeout: () {
        _handleSourceLoadTimeout(generation);
      },
    ).whenComplete(() => _finishSourceLoad(generation));
  }

  @override
  Future<void> playLocalQueue(List<LocalTrack> tracks, int initialIndex) async {
    if (tracks.isEmpty) {
      return;
    }
    final generation = ++_playbackGeneration;
    _beginPlaybackIntent(generation);
    _activeRemoteTrack = null;
    _remoteQueueRevision++;
    _cancelActiveSourceLoad();
    if (!await _prepareForSourceLoad(generation)) {
      return;
    }
    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    final current = tracks[safeIndex];
    _emit(
      PlayerSnapshot(
        status: PlayerStatus.loading,
        title: current.title,
        artist: current.artist,
        album: current.album,
        trackId: current.id,
        sourceUrl: current.sourceUrl,
        thumbnailUrl: current.thumbnailPath ?? current.thumbnailUrl,
        duration: current.duration,
        volume: _masterVolume,
        isRemote: false,
        isExternal: current.isExternal,
      ),
    );
    final queueIds = tracks.map((track) => track.id).toList(growable: false);
    await _enqueueQueueMutation(
      () async {
        if (generation != _playbackGeneration) {
          return;
        }
        _remoteQueueSources = const [];
        _remoteHasSingleLogicalItem = false;
        if (_sameQueue(queueIds, _localQueueIds) &&
            _player.sequence.length == tracks.length) {
          await _player.seek(Duration.zero, index: safeIndex);
        } else {
          await _player.setAudioSources(
            tracks.map(_localAudioSource).toList(growable: false),
            initialIndex: safeIndex,
            initialPosition: Duration.zero,
          );
          _localQueueIds = queueIds;
        }
        _localQueueTracks = List<LocalTrack>.unmodifiable(tracks);
        _nativeLocalQueueLoaded = true;
        if (generation != _playbackGeneration) {
          return;
        }
        await _applyPlaybackOptions();
        if (generation != _playbackGeneration) {
          return;
        }
        _trackNormalizationGain = 1.0;
        await _player.setVolume(_effectivePrimaryVolume);
        if (generation != _playbackGeneration) {
          return;
        }
        _startPlayback(generation);
      },
      isSourceLoad: true,
      label: 'setAudioSources',
      onTimeout: () {
        _handleSourceLoadTimeout(generation);
      },
    ).whenComplete(() => _finishSourceLoad(generation));
  }

  @override
  Future<void> replaceLocalQueue(
    List<LocalTrack> tracks,
    int preferredIndex,
  ) async {
    await _invalidateCrossfadeForExplicitAction();
    final generation = _playbackGeneration;
    final revision = ++_remoteQueueRevision;
    final desired = List<LocalTrack>.unmodifiable(tracks);
    bool isCurrent() =>
        !_disposed &&
        generation == _playbackGeneration &&
        revision == _remoteQueueRevision &&
        _activeRemoteTrack == null;
    await _enqueueQueueMutation(
      () async {
        // Queue replacement shares the same native mutation lane as remote
        // playback and stop. A request that was superseded before it reached the
        // lane must never overwrite the newer source.
        if (!isCurrent()) {
          return;
        }

        if (desired.isEmpty) {
          await _player.stop();
          if (!isCurrent()) {
            return;
          }
          await _player.clearAudioSources();
          if (!isCurrent()) {
            return;
          }
          _localQueueIds = const [];
          _localQueueTracks = const [];
          _nativeLocalQueueLoaded = false;
          _emit(
            PlayerSnapshot(
              status: PlayerStatus.stopped,
              volume: _masterVolume,
              shuffleEnabled: _shuffleEnabled,
              repeatMode: _repeatMode,
            ),
          );
          return;
        }

        final nextIds = desired
            .map((track) => track.id)
            .toList(growable: false);
        if (_sameQueue(nextIds, _localQueueIds) &&
            _player.sequence.length == desired.length) {
          _localQueueTracks = desired;
          _nativeLocalQueueLoaded = true;
          return;
        }

        final currentTrackId = _snapshot.trackId;
        final currentPosition = _player.position;
        final canUpdateIncrementally =
            _localQueueIds.isNotEmpty &&
            _player.sequence.length == _localQueueIds.length;

        if (canUpdateIncrementally) {
          final workingIds = List<String>.of(_localQueueIds);
          for (var index = 0; index < nextIds.length; index++) {
            final desiredId = nextIds[index];
            if (index < workingIds.length && workingIds[index] == desiredId) {
              continue;
            }

            final existingIndex = workingIds.indexOf(desiredId, index + 1);
            if (existingIndex >= 0) {
              await _player.moveAudioSource(existingIndex, index);
              if (!isCurrent()) {
                return;
              }
              final moved = workingIds.removeAt(existingIndex);
              workingIds.insert(index, moved);
            } else {
              await _player.insertAudioSource(
                index,
                _localAudioSource(desired[index]),
              );
              if (!isCurrent()) {
                return;
              }
              workingIds.insert(index, desiredId);
            }
          }
          while (workingIds.length > nextIds.length) {
            await _player.removeAudioSourceAt(workingIds.length - 1);
            if (!isCurrent()) {
              return;
            }
            workingIds.removeLast();
          }
        } else {
          final retainedIndex = currentTrackId == null
              ? -1
              : nextIds.indexOf(currentTrackId);
          final safeIndex = retainedIndex >= 0
              ? retainedIndex
              : preferredIndex.clamp(0, desired.length - 1).toInt();
          await _player.setAudioSources(
            desired.map(_localAudioSource).toList(growable: false),
            initialIndex: safeIndex,
            initialPosition: retainedIndex >= 0
                ? currentPosition
                : Duration.zero,
          );
          if (!isCurrent()) {
            return;
          }
        }

        if (!isCurrent()) {
          return;
        }
        _localQueueIds = nextIds;
        _localQueueTracks = desired;
        _nativeLocalQueueLoaded = true;

        final retainedIndex = currentTrackId == null
            ? -1
            : nextIds.indexOf(currentTrackId);
        if (retainedIndex >= 0) {
          // just_audio preserves the current item and decoder clock while a
          // playlist is edited incrementally, and setAudioSources above
          // already receives the retained position. A second indexed seek
          // here would restart/rebuffer the song immediately after handoff.
          final activeIndex = _logicalPrimaryIndexForSnapshot(_snapshot);
          if (activeIndex != retainedIndex) {
            await _player.seek(currentPosition, index: retainedIndex);
          }
        } else {
          final safeIndex = preferredIndex.clamp(0, desired.length - 1).toInt();
          await _player.seek(Duration.zero, index: safeIndex);
        }
        if (!isCurrent()) {
          return;
        }
        await _applyPlaybackOptions();
        if (!isCurrent()) {
          return;
        }
        if (_playWhenReady && !_player.playing) {
          _startPlayback(generation);
        } else if (!_playWhenReady && _player.playing) {
          await _player.pause();
        }
      },
      label: 'replaceLocalQueue',
      onTimeout: () {
        if (isCurrent()) {
          _remoteQueueRevision++;
        }
      },
    );
  }

  @override
  Future<void> pause() async {
    final upgradeCancellation = _cancelSourceUpgradeForAction();
    final intentRevision = ++_playIntentRevision;
    final generation = _playbackGeneration;
    _playWhenReady = false;
    _playbackExplicitlySuppressed = true;
    _cancelBufferingStallWatchdog();
    _crossfadePaused = true;
    _crossfadeRamp?.pause();
    final incoming = _crossfadePlayer;
    await Future.wait<void>([
      upgradeCancellation,
      _player.pause(),
      if (_crossfadeRamp != null && incoming != null) incoming.pause(),
    ]);
    if (intentRevision == _playIntentRevision &&
        generation == _playbackGeneration) {
      _emit(_snapshot.copyWith(status: PlayerStatus.paused));
    }
  }

  @override
  Future<void> resume() async {
    if (!_sourceLoadPending &&
        _player.processingState == ProcessingState.idle &&
        _player.sequence.isEmpty) {
      // Do not claim `playing` on an idle deck with no audio source loaded;
      // surface `stopped` so PlayerController reloads the active queue track.
      _playWhenReady = false;
      _emit(_snapshot.copyWith(status: PlayerStatus.stopped));
      return;
    }
    _playIntentRevision++;
    _playWhenReady = true;
    _playbackExplicitlySuppressed = false;
    if (!_sourceLoadPending) {
      _startPlayback(_playbackGeneration);
    }
    final incoming = _crossfadePlayer;
    final source = _preparedCrossfadeSource;
    _crossfadePaused = false;
    if (_crossfadeRamp != null && incoming != null && source != null) {
      unawaited(_playCrossfadeIncoming(incoming, _crossfadeGeneration, source));
      _crossfadeRamp?.resume();
    }
    _emit(
      _snapshot.copyWith(
        status: _sourceLoadPending
            ? PlayerStatus.loading
            : PlayerStatus.playing,
      ),
    );
  }

  @override
  Future<void> togglePlayPause() {
    return _playWhenReady ? pause() : resume();
  }

  @override
  Future<void> stop() async {
    _playIntentRevision++;
    _playWhenReady = false;
    _playbackExplicitlySuppressed = true;
    _sourceLoadGeneration = null;
    _cancelBufferingStallWatchdog();
    final generation = ++_playbackGeneration;
    _activeRemoteTrack = null;
    _remoteQueueRevision++;
    _cancelActiveQueueOperation();
    await _invalidateCrossfadeForExplicitAction();
    await _enqueueQueueMutation(() async {
      if (generation != _playbackGeneration) {
        return;
      }
      _remoteQueueSources = const [];
      _remoteHasSingleLogicalItem = false;
      _localQueueTracks = const [];
      _nativeLocalQueueLoaded = false;
      await _player.stop();
      try {
        await _player.clearAudioSources();
      } catch (_) {
        // Fake/stub players in unit tests may not implement clearAudioSources
        // after stop; real Android/iOS decks drop the MediaSession queue here.
      }
      if (generation == _playbackGeneration) {
        // An already-dispatched incremental playlist command may finish after
        // stop on some backends. Forget the optimistic queue identity so the
        // next local request performs a full, authoritative replacement.
        _localQueueIds = const [];
        _emit(_snapshot.copyWith(status: PlayerStatus.stopped));
      }
    }, label: 'stop');
  }

  @override
  Future<void> seek(Duration position) {
    final upgradeCancellation = _cancelSourceUpgradeForAction();
    final generation = _playbackGeneration;
    final revision = ++_seekRevision;
    final target = position < Duration.zero ? Duration.zero : position;
    final logicalIndex = _logicalPrimaryIndexForSnapshot(_snapshot);
    final operation = _seekTail.then((_) async {
      await upgradeCancellation;
      return _performSeek(
        target,
        generation: generation,
        revision: revision,
        logicalIndex: logicalIndex,
      );
    });
    _seekTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _performSeek(
    Duration target, {
    required int generation,
    required int revision,
    required int? logicalIndex,
  }) async {
    if (_disposed ||
        generation != _playbackGeneration ||
        revision != _seekRevision) {
      return;
    }
    await _invalidateCrossfadeForExplicitAction();
    if (_disposed ||
        generation != _playbackGeneration ||
        revision != _seekRevision) {
      return;
    }
    final index = logicalIndex != null && logicalIndex < _player.sequence.length
        ? logicalIndex
        : null;
    if (index == null) {
      await _player.seek(target);
    } else {
      await _player.seek(target, index: index);
    }
    if (!_disposed &&
        generation == _playbackGeneration &&
        revision == _seekRevision) {
      // Publish the committed target before the controller stages a new
      // standby. Otherwise a stale near-end snapshot can immediately restart
      // the crossfade that this seek just cancelled.
      _emit(_snapshot.copyWith(position: target));
    }
  }

  int? _logicalPrimaryIndexForSnapshot(PlayerSnapshot snapshot) {
    final sequence = _player.sequence;
    for (var index = 0; index < sequence.length; index++) {
      final tag = sequence[index].tag;
      if (tag is MediaItem &&
          _isSameLogicalMediaItem(
            snapshot: snapshot,
            tag: tag,
            queueEntryId: tag.extras?['queueEntryId']?.toString(),
          )) {
        return index;
      }
    }
    return null;
  }

  @override
  Future<void> setVolume(double volume) async {
    final upgradeCancellation = _cancelSourceUpgradeForAction();
    final normalized = volume.clamp(0, 1).toDouble();
    _masterVolume = normalized;
    _emit(_snapshot.copyWith(volume: normalized));
    await upgradeCancellation;
    final outgoing = _player;
    final ramp = _crossfadeRamp;
    final incoming = _crossfadePlayer;
    if (ramp != null && incoming != null) {
      await _writeCrossfadeVolumes(
        outgoing: outgoing,
        incoming: incoming,
        outgoingVolume: _crossfadePrimaryGain * _effectivePrimaryVolume,
        incomingVolume:
            _crossfadeIncomingGain *
            _effectiveIncomingVolume(_preparedCrossfadeSource),
      );
      return;
    }
    await _player.setVolume(_effectivePrimaryVolume);
  }

  @override
  Future<void> setShuffleEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
    _emit(_snapshot.copyWith(shuffleEnabled: enabled));
    await _applyPlaybackOptionsAcrossDecks();
  }

  @override
  Future<void> setRepeatMode(PlaybackRepeatMode mode) async {
    _repeatMode = mode;
    _emit(_snapshot.copyWith(repeatMode: mode));
    await _applyPlaybackOptionsAcrossDecks();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _playIntentRevision++;
    _playWhenReady = false;
    _playbackExplicitlySuppressed = true;
    _sourceLoadGeneration = null;
    _cancelBufferingStallWatchdog();
    WidgetsBinding.instance.removeObserver(this);
    _playbackGeneration++;
    _remoteQueueRevision++;
    _crossfadeGeneration++;
    _standbyRetirementGeneration++;
    _crossfadeRamp?.cancel();
    _crossfadeRamp = null;
    await _awaitCrossfadeShutdownBarrier();
    _cancelActiveQueueOperation();
    final incoming = _crossfadePlayer;
    _crossfadePlayer = null;
    _uncertainSkipSilencePlayers.clear();
    _timedOutSkipSilenceWriteTokens.clear();
    _crossfadePlayLeases.clear();
    await _crossfadeErrorSubscription?.cancel();
    _crossfadeErrorSubscription = null;
    await _detachPrimaryPlayer();
    final retirements = List<Future<void>>.of(_crossfadeRetirements);
    try {
      await Future.wait<void>([
        _runStandaloneWithDeadline(_player.dispose, label: 'dispose'),
        if (incoming != null && !identical(incoming, _player))
          _runStandaloneWithDeadline(incoming.dispose, label: 'disposeStandby'),
        ...retirements,
      ]);
    } on TimeoutException {
      // A native load can wedge during teardown on a broken media stack. The
      // Dart service still has to release its streams and let shutdown finish.
    } finally {
      await _snapshotController.close();
    }
  }

}

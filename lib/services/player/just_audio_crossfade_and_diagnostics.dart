part of 'just_audio_player_service.dart';

extension _JustAudioCrossfadeAndDiagnostics on JustAudioPlayerService {
  Future<void> _prepareCrossfadeSource(
    CrossfadePlaybackSource source,
    _JustAudioCrossfadeLoadPlan plan,
    int generation, {
    Duration initialPosition = Duration.zero,
  }) async {
    _standbyRetirementGeneration++;
    final incoming = _crossfadePlayer ??= _newCrossfadePlayer();
    _crossfadeErrorSubscription = incoming.errorStream.listen((error) {
      if (_isCrossfadeCurrent(generation) &&
          identical(incoming, _crossfadePlayer)) {
        developer.log(
          'just_audio standby error',
          name: 'InutilPlayback',
          error: error,
        );
        unawaited(_abortCrossfadeGeneration(generation));
      }
    });
    try {
      // A promoted outgoing deck can still be advancing silently during the
      // short retirement grace. Pause it before replacing its source so a
      // reused standby never auto-starts the next song at volume zero.
      await incoming.pause();
      await incoming.setVolume(0);
      if (_supportsSkipSilence) {
        final synchronized = await _scheduleSkipSilenceApply(
          _skipSilenceRevision,
        );
        if (!synchronized) {
          throw StateError('Crossfade decks could not synchronize silence.');
        }
      }
      if (!_isCrossfadeCurrent(generation) ||
          !identical(incoming, _crossfadePlayer)) {
        return;
      }
      await incoming
          .setAudioSources(
            plan.audioSources,
            initialIndex: plan.initialIndex,
            initialPosition: initialPosition,
            preload: true,
            shuffleOrder: plan.shuffleOrder,
          )
          .timeout(_operationTimeout);
      if (!_isCrossfadeCurrent(generation) ||
          !identical(incoming, _crossfadePlayer)) {
        return;
      }
      // Publish the physical plan before the option writes. A concurrent
      // shuffle/repeat setter can then target both decks even while this
      // preparation is between its two native option calls.
      _preparedCrossfadePlan = plan;
      await _applyPlaybackOptionsTo(
        incoming,
        hasRemoteQueue: plan.remoteSources.isNotEmpty,
        remoteHasSingleLogicalItem: plan.remoteHasSingleLogicalItem,
      );
      if (!_isCrossfadeCurrent(generation) ||
          !identical(incoming, _crossfadePlayer)) {
        return;
      }
      _preparedCrossfadeSource = source;
      _maybeStartCrossfade();
    } catch (error, stackTrace) {
      if (_isCrossfadeCurrent(generation)) {
        developer.log(
          'just_audio crossfade preload failed',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
        _crossfadeGeneration++;
        await _resetCrossfadeState(restorePrimaryVolume: true);
      }
    }
  }

  AudioPlayer _newCrossfadePlayer() {
    final injected = _injectedCrossfadePlayer;
    late final AudioPlayer player;
    if (injected != null && !_injectedCrossfadePlayerUsed) {
      _injectedCrossfadePlayerUsed = true;
      player = injected;
    } else {
      player = _crossfadePlayerFactory();
    }
    _ensureDeckEffectsAttached(player);
    if (_audioEffectsConfigured && JustAudioPlayerService._deckAudioEffects[player] != null) {
      unawaited(
        _applyAudioEffectsToPlayer(
          player,
          _audioEffects,
          _audioEffectsRevision,
        ),
      );
    }
    return player;
  }

  _JustAudioCrossfadeLoadPlan _crossfadeLoadPlan(
    CrossfadePlaybackSource source,
  ) {
    switch (source) {
      case LocalCrossfadePlaybackSource(:final track):
        final tracks = _nativeLocalQueueLoaded
            ? List<LocalTrack>.of(_localQueueTracks)
            : <LocalTrack>[];
        final nativeNextIndex = _nativeLocalQueueLoaded
            ? _player.nextIndex
            : null;
        var targetIndex =
            nativeNextIndex != null &&
                nativeNextIndex >= 0 &&
                nativeNextIndex < tracks.length &&
                tracks[nativeNextIndex].id == track.id &&
                tracks[nativeNextIndex].filePath == track.filePath
            ? nativeNextIndex
            : tracks.indexWhere(
                (candidate) =>
                    candidate.id == track.id &&
                    candidate.filePath == track.filePath,
              );
        if (targetIndex < 0) {
          tracks.add(track);
          targetIndex = tracks.length - 1;
        }
        final activeShuffleIndices = _nativeLocalQueueLoaded
            ? List<int>.of(_player.shuffleIndices)
            : const <int>[];
        final hasCompleteShuffleOrder =
            activeShuffleIndices.length == tracks.length &&
            activeShuffleIndices.toSet().length == tracks.length &&
            activeShuffleIndices.every(
              (index) => index >= 0 && index < tracks.length,
            );
        return _JustAudioCrossfadeLoadPlan(
          audioSources: tracks.map(_localAudioSource).toList(growable: false),
          initialIndex: targetIndex,
          localTracks: tracks,
          remoteSources: const [],
          remoteHasSingleLogicalItem: false,
          nativeLocalQueueLoaded: _nativeLocalQueueLoaded,
          shuffleOrder: hasCompleteShuffleOrder
              ? _FixedShuffleOrder(activeShuffleIndices)
              : null,
        );
      case RemoteCrossfadePlaybackSource(:final source):
        final sources = List<RemotePlaybackSource>.of(_remoteQueueSources);
        var targetIndex = sources.indexWhere(
          (candidate) => candidate.sourceKey == source.sourceKey,
        );
        if (targetIndex < 0) {
          sources.add(source);
          targetIndex = sources.length - 1;
        }
        return _JustAudioCrossfadeLoadPlan(
          audioSources: sources.map(_remoteAudioSource).toList(growable: false),
          initialIndex: targetIndex,
          localTracks: const [],
          remoteSources: sources,
          remoteHasSingleLogicalItem: source.isOnlyLogicalQueueItem,
          nativeLocalQueueLoaded: false,
          shuffleOrder: null,
        );
    }
  }

  bool _isCrossfadeCurrent(int generation) =>
      !_disposed &&
      (_crossfadeEnabled || _sourceUpgradeActive) &&
      generation == _crossfadeGeneration;

  Future<void> _abortCrossfadeGeneration(int generation) async {
    if (!_isCrossfadeCurrent(generation)) {
      return;
    }
    _crossfadeGeneration++;
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  static const _deferredCrossfadeLeadWindow = Duration(seconds: 12);

  bool _shouldDeferRemoteCrossfade(CrossfadePlaybackSource source) {
    if (source is! RemoteCrossfadePlaybackSource) return false;
    final scheme = source.source.uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    if (!PlaybackNetworkPressure.instance.isMobileData) {
      return false;
    }
    // Do not spin up a second ExoPlayer while the primary is already loading,
    // low on buffer, or on a slow link: that doubles concurrent socket pressure.
    final pressure = PlaybackNetworkPressure.instance;
    if (pressure.isAudioLoading ||
        pressure.isAudioBufferLow ||
        pressure.isSlowNetwork) {
      return true;
    }
    final duration = _usableDuration(_snapshot.duration ?? _player.duration);
    final position = _player.position;
    if (duration == null) {
      return position < const Duration(seconds: 10);
    }
    final triggerLead = _crossfadeDuration + _deferredCrossfadeLeadWindow;
    return (duration - position) > triggerLead;
  }

  void _maybePrepareDeferredCrossfade({Duration? positionOverride}) {
    final deferred = _deferredCrossfadeSource;
    if (deferred == null ||
        _disposed ||
        !_crossfadeEnabled ||
        _sourceUpgradeActive ||
        _crossfadeRamp != null ||
        _crossfadePreparation != null) {
      return;
    }
    final duration = _usableDuration(_snapshot.duration ?? _player.duration);
    final position = positionOverride ?? _player.position;
    if (duration == null) {
      return;
    }
    final triggerLead = _crossfadeDuration + _deferredCrossfadeLeadWindow;
    if ((duration - position) > triggerLead) {
      return;
    }
    _deferredCrossfadeSource = null;
    unawaited(prepareCrossfade(deferred));
  }

  Future<void> _resetCrossfadeState({
    required bool restorePrimaryVolume,
    bool preserveStandby = false,
    bool preserveSourceUpgrade = false,
  }) async {
    if (!preserveSourceUpgrade) _sourceUpgradeActive = false;
    _deferredCrossfadeSource = null;
    _crossfadeRamp?.cancel();
    _crossfadeRamp = null;
    _crossfadeStartGeneration = null;
    _crossfadePrimaryGain = 1;
    _crossfadeIncomingGain = 0;
    if (_disableCrossfadeAfterHandoff) {
      // The user may disable crossfade after both decks became audible and
      // the incoming deck may then fail before promotion. Consume the pending
      // setting synchronously so a late reset cannot leave the service enabled
      // while Settings already says it is off.
      _disableCrossfadeAfterHandoff = false;
      _crossfadeEnabled = false;
    }
    _crossfadePaused = false;
    _preparedCrossfadeSource = null;
    _preparedCrossfadePlan = null;
    _crossfadePreparation = null;
    final incoming = _crossfadePlayer;
    if (!preserveStandby) {
      _standbyRetirementGeneration++;
      // Detach synchronously before the first await. Any setting change that
      // arrives while reset is cancelling subscriptions will then target only
      // the surviving primary deck, never a player about to be disposed.
      _crossfadePlayer = null;
      _skipSilenceDeckMismatch = false;
    }
    await _crossfadeErrorSubscription?.cancel();
    _crossfadeErrorSubscription = null;
    if (incoming != null && !preserveStandby) {
      // A setter already in flight may still reference the detached deck.
      // Let that in-flight native write finish before teardown.
      await _skipSilenceWriteTail;
      _uncertainSkipSilencePlayers.remove(incoming);
      _timedOutSkipSilenceWriteTokens.remove(incoming);
      _crossfadePlayLeases.remove(incoming);
      try {
        await incoming.stop().timeout(const Duration(milliseconds: 350));
      } catch (_) {
        // A stale standby must never block the logical player.
      }
      late final Future<void> disposal;
      disposal = () async {
        try {
          await incoming.dispose().timeout(const Duration(seconds: 2));
        } catch (_) {
          // Native teardown is best effort after an interrupted preload.
        } finally {
          _crossfadeRetirements.remove(disposal);
        }
      }();
      _crossfadeRetirements.add(disposal);
      unawaited(disposal);
    }
    if (restorePrimaryVolume && !_disposed) {
      try {
        // A ramp tick may already be queued when cancellation wins. Restore
        // through the same lane so this write is guaranteed to be last.
        await _writePrimaryCrossfadeVolume(_effectivePrimaryVolume);
      } catch (_) {
        // The next explicit load restores the logical master volume.
      }
    }
    await _flushPendingSkipSilenceConfiguration();
  }

  Future<void> _invalidateCrossfadeForExplicitAction() async {
    _crossfadeGeneration++;
    final promotion = _crossfadePromotionCompletion;
    if (promotion != null) {
      await promotion.future;
    }
    await _resetCrossfadeState(restorePrimaryVolume: true);
  }

  Future<void> _awaitCrossfadeShutdownBarrier() async {
    final promotion = _crossfadePromotionCompletion;
    final timeout = _operationTimeout < JustAudioPlayerService._crossfadeShutdownGrace
        ? _operationTimeout
        : JustAudioPlayerService._crossfadeShutdownGrace;
    try {
      await Future.wait<void>([
        if (promotion != null) promotion.future,
        _crossfadeVolumeWriteTail,
        _skipSilenceWriteTail,
      ]).timeout(timeout);
    } catch (_) {
      // AudioPlayer.dispose is the bounded fallback for an unresponsive native
      // command. Reaching it only after this grace period keeps the normal path
      // serialized without letting a wedged load block application shutdown.
    }
  }

  void _maybeStartCrossfade({Duration? positionOverride}) {
    if (_sourceUpgradeActive) return;
    if (_skipSilenceDeckMismatch ||
        _skipSilenceConfigurationPending ||
        _hasUncertainSkipSilenceDecks) {
      return;
    }
    final trackDuration = _usableDuration(_snapshot.duration);
    final outgoingCompleted =
        _player.processingState == ProcessingState.completed;
    final effectiveDuration = crossfadeStartDuration(
      enabled: _crossfadeEnabled,
      disposed: _disposed,
      overlapActive:
          _crossfadeRamp != null || _crossfadeStartGeneration != null,
      promotionInProgress: _crossfadePromotionInProgress,
      sourcePrepared: _preparedCrossfadeSource != null,
      standbyReady: _crossfadePlayer != null,
      playing: _snapshot.status == PlayerStatus.playing || outgoingCompleted,
      trackDuration: trackDuration,
      position:
          positionOverride ??
          (outgoingCompleted && trackDuration != null
              ? trackDuration
              : _snapshot.position),
      configuredDuration: _crossfadeDuration,
      allowLateStart:
          outgoingCompleted ||
          (_supportsSkipSilence && _appliedSkipSilenceEnabled),
    );
    if (effectiveDuration == null) return;
    final generation = _crossfadeGeneration;
    _crossfadeStartGeneration = generation;
    unawaited(_runCrossfade(generation, effectiveDuration));
  }

  Future<void> _runCrossfade(int generation, Duration duration) async {
    final startupPrimary = _player;
    final startupPrimaryIndex = startupPrimary.currentIndex;
    final startupPlaybackGeneration = _playbackGeneration;
    try {
      // A native AudioSink option write and the first volume ramp must never
      // start concurrently. Once this lane drains, the pending marker keeps
      // newer skip-silence writes deferred until promotion.
      await _skipSilenceWriteTail;
      final outgoing = _player;
      final incoming = _crossfadePlayer;
      final source = _preparedCrossfadeSource;
      if (incoming == null ||
          source == null ||
          !_isCrossfadeCurrent(generation) ||
          _crossfadeRamp != null ||
          _skipSilenceDeckMismatch ||
          _skipSilenceConfigurationPending ||
          _hasUncertainSkipSilenceDecks ||
          _crossfadeStartGeneration != generation) {
        return;
      }
      final trackDuration = _usableDuration(_snapshot.duration);
      final outgoingCompleted =
          outgoing.processingState == ProcessingState.completed;
      final currentPosition = outgoingCompleted && trackDuration != null
          ? trackDuration
          : outgoing.position;
      final currentRampDuration = crossfadeStartDuration(
        enabled: _crossfadeEnabled,
        disposed: _disposed,
        overlapActive: false,
        promotionInProgress: _crossfadePromotionInProgress,
        sourcePrepared: true,
        standbyReady: true,
        playing: _snapshot.status == PlayerStatus.playing || outgoingCompleted,
        trackDuration: trackDuration,
        position: currentPosition,
        configuredDuration: duration,
        allowLateStart:
            outgoingCompleted ||
            (_supportsSkipSilence && _appliedSkipSilenceEnabled),
      );
      if (currentRampDuration == null) {
        return;
      }
      late final CrossfadeRamp ramp;
      ramp = CrossfadeRamp(
        duration: currentRampDuration,
        applyGains: (gains) async {
          if (!_isCrossfadeCurrent(generation) ||
              !identical(_crossfadeRamp, ramp) ||
              !identical(_player, outgoing) ||
              !identical(_crossfadePlayer, incoming)) {
            return;
          }
          _crossfadePrimaryGain = gains.outgoing;
          _crossfadeIncomingGain = gains.incoming;
          await _writeCrossfadeVolumes(
            outgoing: outgoing,
            incoming: incoming,
            outgoingVolume: gains.outgoing * _effectivePrimaryVolume,
            incomingVolume: gains.incoming * _effectiveIncomingVolume(source),
          );
        },
      );
      _crossfadeRamp = ramp;
      _crossfadeStartGeneration = null;
      unawaited(_playCrossfadeIncoming(incoming, generation, source));
      final completion = ramp.start();
      if (_crossfadePaused ||
          (_snapshot.status != PlayerStatus.playing && !outgoingCompleted)) {
        ramp.pause();
        await incoming.pause();
      }
      final completed = await completion;
      if (!completed ||
          !_isCrossfadeCurrent(generation) ||
          !identical(_crossfadeRamp, ramp) ||
          !identical(_crossfadePlayer, incoming)) {
        return;
      }
      await _promoteCrossfadePlayer(
        generation: generation,
        outgoing: outgoing,
        incoming: incoming,
        source: source,
      );
    } catch (error, stackTrace) {
      if (_isCrossfadeCurrent(generation)) {
        developer.log(
          'just_audio crossfade failed',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
        _crossfadeGeneration++;
        await _resetCrossfadeState(restorePrimaryVolume: true);
        if (!_disposed) {
          // Promotion may already have moved the primary playlist before a
          // later native option/volume write failed. Reflect its authoritative
          // item so metadata can never remain on the outgoing song.
          _reconcilePrimaryAfterCrossfadeAbort(_player);
        }
      }
    } finally {
      final ownedPendingStart = _crossfadeStartGeneration == generation;
      if (ownedPendingStart) {
        _crossfadeStartGeneration = null;
      }
      if (ownedPendingStart) {
        await _flushPendingSkipSilenceConfiguration();
      }
      if (_crossfadeRamp == null &&
          _crossfadeStartGeneration == null &&
          !_crossfadePromotionInProgress &&
          startupPrimary.processingState == ProcessingState.completed) {
        _reconcilePrimaryAfterCrossfadeAbort(
          startupPrimary,
          expectedIndex: startupPrimaryIndex,
          expectedPlaybackGeneration: startupPlaybackGeneration,
        );
      }
    }
  }

  Future<void> _playCrossfadeIncoming(
    AudioPlayer incoming,
    int generation,
    CrossfadePlaybackSource source,
  ) async {
    final lease = ++_nextCrossfadePlayLease;
    _crossfadePlayLeases[incoming] = lease;
    final playbackGeneration = _playbackGeneration;
    final expectedSourceTag = incoming.sequenceState.currentSource?.tag;
    bool ownsSource() =>
        _crossfadePlayLeases[incoming] == lease &&
        expectedSourceTag != null &&
        identical(incoming.sequenceState.currentSource?.tag, expectedSourceTag);
    try {
      await incoming.play();
    } catch (error, stackTrace) {
      try {
        if (ownsSource() &&
            _isCrossfadeCurrent(generation) &&
            identical(incoming, _crossfadePlayer)) {
          developer.log(
            'just_audio standby play failed',
            name: 'InutilPlayback',
            error: error,
            stackTrace: stackTrace,
          );
          await _abortCrossfadeGeneration(generation);
        } else if (ownsSource() &&
            !_disposed &&
            playbackGeneration == _playbackGeneration &&
            identical(incoming, _player)) {
          // play() may fail after this physical deck has already been promoted.
          // Follow the deck across the role swap instead of dropping that late
          // failure merely because it is no longer named `_crossfadePlayer`.
          developer.log(
            'promoted crossfade deck failed to start',
            name: 'InutilPlayback',
            error: error,
            stackTrace: stackTrace,
          );
          await _reportPlaybackFailure(
            error,
            playbackGeneration,
            switch (source) {
              RemoteCrossfadePlaybackSource(:final source) => source.track,
              _ => null,
            },
            isStillCurrent: () =>
                ownsSource() &&
                playbackGeneration == _playbackGeneration &&
                identical(incoming, _player),
          );
        }
      } catch (recoveryError, recoveryStackTrace) {
        if (!_disposed) {
          developer.log(
            'crossfade play failure recovery failed',
            name: 'InutilPlayback',
            error: recoveryError,
            stackTrace: recoveryStackTrace,
          );
        }
      }
    } finally {
      if (_crossfadePlayLeases[incoming] == lease) {
        _crossfadePlayLeases.remove(incoming);
      }
    }
  }

  Future<void> _promotePreparedCrossfadeImmediately({
    Future<void> Function()? onPromotionFailure,
  }) async {
    final outgoing = _player;
    final incoming = _crossfadePlayer;
    final source = _preparedCrossfadeSource;
    final ramp = _crossfadeRamp;
    final generation = _crossfadeGeneration;
    if (incoming == null ||
        source == null ||
        ramp == null ||
        _crossfadePromotionInProgress) {
      return;
    }
    try {
      if (!_isCrossfadeCurrent(generation) ||
          !identical(outgoing, _player) ||
          !identical(incoming, _crossfadePlayer) ||
          !identical(ramp, _crossfadeRamp) ||
          _crossfadePromotionInProgress) {
        return;
      }
      ramp.cancel();
      await _promoteCrossfadePlayer(
        generation: generation,
        outgoing: outgoing,
        incoming: incoming,
        source: source,
      );
      if (!identical(incoming, _player) &&
          !_crossfadePromotionInProgress &&
          _isCrossfadeCurrent(generation) &&
          identical(outgoing, _player) &&
          identical(ramp, _crossfadeRamp)) {
        throw StateError('Immediate crossfade promotion did not complete.');
      }
    } catch (error, stackTrace) {
      if (!_disposed) {
        developer.log(
          'immediate crossfade promotion failed',
          name: 'InutilPlayback',
          error: error,
          stackTrace: stackTrace,
        );
      }
      try {
        if (_isCrossfadeCurrent(generation) &&
            identical(outgoing, _player) &&
            identical(incoming, _crossfadePlayer)) {
          _crossfadeGeneration++;
          await _resetCrossfadeState(restorePrimaryVolume: true);
          _reconcilePrimaryAfterCrossfadeAbort(outgoing);
          if (onPromotionFailure != null) {
            await onPromotionFailure();
          }
        }
      } catch (recoveryError, recoveryStackTrace) {
        if (!_disposed) {
          developer.log(
            'immediate crossfade recovery failed',
            name: 'InutilPlayback',
            error: recoveryError,
            stackTrace: recoveryStackTrace,
          );
        }
      }
    }
  }

  Future<void> _promoteCrossfadePlayer({
    required int generation,
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required CrossfadePlaybackSource source,
  }) async {
    if (_crossfadePromotionInProgress ||
        !_isCrossfadeCurrent(generation) ||
        !identical(outgoing, _player) ||
        !identical(incoming, _crossfadePlayer)) {
      return;
    }
    _crossfadePromotionInProgress = true;
    final promotionCompletion = Completer<void>();
    _crossfadePromotionCompletion = promotionCompletion;
    try {
      await _enqueueQueueMutation(() async {
        final plan = _preparedCrossfadePlan;
        if (!_isCrossfadeCurrent(generation) ||
            !identical(outgoing, _player) ||
            plan == null ||
            !identical(incoming, _crossfadePlayer)) {
          return;
        }
        // The prepared deck is already rendering the next source and owns its
        // exact decoder clock. Reassert terminal gains, then commit a pure role
        // swap: no seek, reload, or same-track settle is allowed at this seam.
        _crossfadePrimaryGain = 0;
        _crossfadeIncomingGain = 1;
        final promotedNormalizationGain = _incomingCrossfadeGain(source);
        await _writeCrossfadeVolumes(
          outgoing: outgoing,
          incoming: incoming,
          outgoingVolume: 0,
          incomingVolume:
              (_masterVolume * promotedNormalizationGain).clamp(0.0, 1.0),
        );
        if (!_isCrossfadeCurrent(generation) ||
            !identical(outgoing, _player) ||
            !identical(incoming, _crossfadePlayer)) {
          return;
        }
        var nextSnapshot = _sourceUpgradeActive
            ? _snapshot.copyWith(position: incoming.position)
            : _crossfadeSnapshot(
                source,
                position: incoming.position,
                detectedDuration: incoming.duration,
              );
        if (_crossfadePaused || _snapshot.status == PlayerStatus.paused) {
          nextSnapshot = nextSnapshot.copyWith(status: PlayerStatus.paused);
        }

        await _detachPrimaryPlayer();
        await _crossfadeErrorSubscription?.cancel();
        _crossfadeErrorSubscription = null;
        if (!_isCrossfadeCurrent(generation) ||
            !identical(outgoing, _player) ||
            !identical(incoming, _crossfadePlayer)) {
          if (!_disposed && identical(outgoing, _player)) {
            _attachPrimaryPlayer(outgoing);
          }
          return;
        }

        _player = incoming;
        _crossfadePlayer = outgoing;
        _trackNormalizationGain = promotedNormalizationGain;
        _adoptCrossfadeLoadPlan(plan, source);
        _crossfadeRamp = null;
        _preparedCrossfadeSource = null;
        _preparedCrossfadePlan = null;
        _crossfadePreparation = null;
        _crossfadePrimaryGain = 1;
        _crossfadeIncomingGain = 0;
        _snapshot = nextSnapshot;
        _attachPrimaryPlayer(incoming);
        _emit(nextSnapshot);
        if (_disableCrossfadeAfterHandoff) {
          _disableCrossfadeAfterHandoff = false;
          _crossfadeEnabled = false;
        }
        _scheduleCrossfadeRetirement(outgoing);
      }, label: 'crossfadePromotion');
    } finally {
      if (!promotionCompletion.isCompleted) {
        promotionCompletion.complete();
      }
      if (identical(_crossfadePromotionCompletion, promotionCompletion)) {
        _crossfadePromotionCompletion = null;
      }
      _crossfadePromotionInProgress = false;
      await _flushPendingSkipSilenceConfiguration();
    }
  }

  void _adoptCrossfadeLoadPlan(
    _JustAudioCrossfadeLoadPlan plan,
    CrossfadePlaybackSource source,
  ) {
    if (plan.remoteSources.isNotEmpty) {
      _localQueueIds = const [];
      _localQueueTracks = const [];
      _nativeLocalQueueLoaded = false;
      _remoteQueueSources = List<RemotePlaybackSource>.of(plan.remoteSources);
      _remoteHasSingleLogicalItem = plan.remoteHasSingleLogicalItem;
      _activeRemoteTrack = switch (source) {
        RemoteCrossfadePlaybackSource(:final source) => source.track,
        _ => null,
      };
      return;
    }
    _activeRemoteTrack = null;
    _remoteQueueSources = const [];
    _remoteHasSingleLogicalItem = false;
    _localQueueTracks = List<LocalTrack>.unmodifiable(plan.localTracks);
    _localQueueIds = plan.localTracks
        .map((track) => track.id)
        .toList(growable: false);
    _nativeLocalQueueLoaded = plan.nativeLocalQueueLoaded;
  }

  PlayerSnapshot _crossfadeSnapshot(
    CrossfadePlaybackSource source, {
    required Duration position,
    required Duration? detectedDuration,
  }) {
    return switch (source) {
      LocalCrossfadePlaybackSource(:final track) => PlayerSnapshot(
        status: PlayerStatus.playing,
        title: track.title,
        artist: track.artist,
        album: track.album,
        trackId: track.id,
        sourceUrl: track.sourceUrl,
        thumbnailUrl: track.thumbnailPath ?? track.thumbnailUrl,
        position: position,
        duration: _usableDuration(detectedDuration) ?? track.duration,
        volume: _masterVolume,
        isRemote: false,
        isExternal: track.isExternal,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
      ),
      RemoteCrossfadePlaybackSource(:final source) => PlayerSnapshot(
        status: PlayerStatus.playing,
        title: source.track.title,
        artist: source.track.artist,
        album: source.track.album,
        trackId: source.track.id.isEmpty ? source.track.url : source.track.id,
        queueEntryId: source.queueEntryId,
        sourceUrl: source.track.url,
        thumbnailUrl: source.track.thumbnailUrl,
        position: position,
        duration: _usableDuration(detectedDuration) ?? source.track.duration,
        volume: _masterVolume,
        isRemote: true,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
      ),
    };
  }

  Future<void> _writeCrossfadeVolumes({
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required double outgoingVolume,
    required double incomingVolume,
  }) {
    final write = _crossfadeVolumeWriteTail.then((_) async {
      if (_disposed) {
        return;
      }
      await Future.wait<void>([
        outgoing.setVolume(outgoingVolume.clamp(0, 1).toDouble()),
        incoming.setVolume(incomingVolume.clamp(0, 1).toDouble()),
      ]);
    });
    _crossfadeVolumeWriteTail = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<void> _writePrimaryCrossfadeVolume(double volume) {
    final primary = _player;
    final write = _crossfadeVolumeWriteTail.then((_) async {
      if (_disposed) {
        return;
      }
      if (identical(primary, _player)) {
        await primary.setVolume(volume.clamp(0, 1).toDouble());
      }
    });
    _crossfadeVolumeWriteTail = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<void> _retireCrossfadePlayer(
    AudioPlayer player,
    int retirementGeneration,
  ) async {
    bool canRetire() =>
        !_disposed &&
        retirementGeneration == _standbyRetirementGeneration &&
        identical(player, _crossfadePlayer) &&
        _preparedCrossfadeSource == null &&
        _crossfadePreparation == null;

    await Future<void>.delayed(JustAudioPlayerService._crossfadeRetirementGrace);
    if (!canRetire()) {
      return;
    }
    // Stop/reuse and AudioSink configuration share one lane. Otherwise a
    // preference change arriving exactly at the 250 ms retirement boundary
    // could address a deck while it is being stopped.
    final previous = _skipSilenceWriteTail;
    final retirement = previous.catchError((_) {}).then<void>((_) async {
      if (!canRetire()) {
        return;
      }
      try {
        await player.stop().timeout(const Duration(seconds: 2));
      } catch (_) {
        // Promotion is already complete; retirement cannot affect playback.
      }
      try {
        await player.setVolume(0).timeout(const Duration(seconds: 2));
      } catch (_) {
        // The next preparation will assert the muted standby gain again.
      }
    });
    _skipSilenceWriteTail = retirement.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await retirement;
  }

  void _scheduleCrossfadeRetirement(AudioPlayer player) {
    final retirementGeneration = ++_standbyRetirementGeneration;
    late final Future<void> retirement;
    retirement = _retireCrossfadePlayer(
      player,
      retirementGeneration,
    ).whenComplete(() => _crossfadeRetirements.remove(retirement));
    _crossfadeRetirements.add(retirement);
    unawaited(retirement);
  }


  AudioSource _localAudioSource(LocalTrack track) {
    final source = Uri.tryParse(track.filePath.trim());
    if (source != null &&
        (source.scheme == 'content' ||
            source.scheme == 'file' ||
            source.scheme == 'ipod-library')) {
      return AudioSource.uri(source, tag: _localMediaItem(track));
    }
    return AudioSource.file(track.filePath, tag: _localMediaItem(track));
  }

  AudioSource _remoteAudioSource(RemotePlaybackSource source) {
    return AudioSource.uri(
      _remoteSourceUri(source),
      headers: source.httpHeaders,
      tag: _remoteMediaItem(source),
    );
  }

  Uri _remoteSourceUri(RemotePlaybackSource playbackSource) {
    final source = playbackSource.uri;
    final track = playbackSource.track;
    if (source.scheme == 'file' || source.scheme == 'content') {
      return source;
    }
    if (source.fragment.isNotEmpty || _hasKnownAudioExtension(source.path)) {
      return source;
    }

    final extension = _remoteExtension(track);
    return extension == null ? source : source.replace(fragment: '.$extension');
  }

  String? _remoteExtension(TrackInfo track) {
    final direct = track.streamExtension?.trim().toLowerCase();
    if (direct != null && direct.isNotEmpty) {
      return direct.replaceFirst('.', '');
    }

    final mime = track.streamMimeType?.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'audio/mp4' => 'm4a',
      'audio/aac' => 'aac',
      'audio/mpeg' => 'mp3',
      'audio/webm' => 'webm',
      'audio/ogg' => 'ogg',
      'audio/opus' => 'opus',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/3gpp' || 'video/3gpp' => '3gp',
      'application/vnd.apple.mpegurl' ||
      'application/x-mpegurl' ||
      'audio/mpegurl' => 'm3u8',
      'audio/wav' || 'audio/x-wav' => 'wav',
      _ => null,
    };
  }

  bool _hasKnownAudioExtension(String path) {
    return RegExp(
      r'\.(?:m4a|mp4|aac|mp3|webm|weba|ogg|oga|opus|wav|flac|mka|3gp|m3u8)$',
      caseSensitive: false,
    ).hasMatch(path);
  }

  MediaItem _remoteMediaItem(RemotePlaybackSource source) {
    final track = source.track;
    final artworkSource = track.thumbnailUrl?.trim();
    return MediaItem(
      id: track.id.isEmpty ? track.url : track.id,
      album: track.album ?? 'Inutix Music',
      title: track.title,
      artist: track.artist,
      artUri: _notificationArtUri(artworkSource),
      duration: track.duration,
      extras: {
        'sourceUrl': track.url,
        'isRemote': true,
        'queueEntryId': source.queueEntryId,
        if (artworkSource != null && artworkSource.isNotEmpty)
          'displayArtwork': artworkSource,
      },
    );
  }

  MediaItem _localMediaItem(LocalTrack track) {
    final artworkSource = (track.thumbnailPath ?? track.thumbnailUrl)?.trim();
    return MediaItem(
      id: track.id,
      album: track.album ?? 'Inutix Music',
      title: track.title,
      artist: track.artist,
      artUri: _notificationArtUri(artworkSource),
      duration: track.duration,
      extras: {
        'sourceUrl': track.sourceUrl,
        'isRemote': false,
        'isExternal': track.isExternal,
        if (artworkSource != null && artworkSource.isNotEmpty)
          'displayArtwork': artworkSource,
      },
    );
  }

  Uri? _notificationArtUri(String? source) {
    return _notificationArtworkService.uriFor(source) ?? _artUri(source);
  }

  Uri? _artUri(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    final canonical = canonicalYouTubeThumbnailSource(normalized) ?? normalized;
    // If the loopback artwork transformer is still starting (or is
    // unavailable on a restricted device), hand the native session the same
    // sharp Google CDN rendition used by the player instead of a card-sized
    // thumbnail.
    final stable = highResolutionGoogleArtworkSource(canonical) ?? canonical;
    if (stable.startsWith('http://') || stable.startsWith('https://')) {
      return Uri.tryParse(stable);
    }
    if (stable.startsWith('file://')) {
      return Uri.tryParse(stable);
    }
    final file = File(stable);
    return file.existsSync() ? file.uri : null;
  }

  Future<void> _applyPlaybackOptions() async {
    await _applyPlaybackOptionsTo(
      _player,
      hasRemoteQueue: _remoteQueueSources.isNotEmpty,
      remoteHasSingleLogicalItem: _remoteHasSingleLogicalItem,
    );
  }

  Future<void> _applyPlaybackOptionsAcrossDecks() async {
    final active = _player;
    final standby = _crossfadePlayer;
    final plan = _preparedCrossfadePlan;
    await Future.wait<void>([
      _applyPlaybackOptionsTo(
        active,
        hasRemoteQueue: _remoteQueueSources.isNotEmpty,
        remoteHasSingleLogicalItem: _remoteHasSingleLogicalItem,
      ),
      if (standby != null && plan != null)
        _applyPlaybackOptionsTo(
          standby,
          hasRemoteQueue: plan.remoteSources.isNotEmpty,
          remoteHasSingleLogicalItem: plan.remoteHasSingleLogicalItem,
        ),
    ]);
    // A promotion cannot escape both synchronously captured deck references.
    // This fallback also covers an explicit load that replaced them while the
    // native option writes were in flight.
    final current = _player;
    if (!identical(current, active) && !identical(current, standby)) {
      await _applyPlaybackOptions();
    }
  }

  Future<void> _applyPlaybackOptionsTo(
    AudioPlayer player, {
    required bool hasRemoteQueue,
    required bool remoteHasSingleLogicalItem,
  }) async {
    await player.setShuffleModeEnabled(
      hasRemoteQueue ? false : _shuffleEnabled,
    );
    await player.setLoopMode(
      hasRemoteQueue
          ? (_repeatMode == PlaybackRepeatMode.one ||
                    (_repeatMode == PlaybackRepeatMode.all &&
                        remoteHasSingleLogicalItem)
                ? LoopMode.one
                : LoopMode.off)
          : _loopMode,
    );
    if (_playbackSpeedConfigured ||
        (_playbackSpeed - defaultPlaybackSpeed).abs() > 0.001) {
      await _applyPlaybackSpeedToPlayer(player, _playbackSpeed);
    }
  }

  void _startPlayback(int generation) {
    if (_disposed || generation != _playbackGeneration || !_playWhenReady) {
      return;
    }
    // just_audio's play Future completes when playback is paused, stopped, or
    // reaches the end. Awaiting it would keep playRemote/playLocal pending for
    // the entire song and could overwrite a later completed state. Playback
    // state and failures remain authoritative through the subscriptions above.
    unawaited(_playAndReportFailure(generation, _playIntentRevision));
  }

  Future<void> _playAndReportFailure(int generation, int intentRevision) async {
    try {
      await _player.play();
    } catch (error, stackTrace) {
      await _reportPlaybackFailure(
        error,
        generation,
        _activeRemoteTrack,
        isStillCurrent: () =>
            intentRevision == _playIntentRevision && _playWhenReady,
      );
      developer.log(
        'play request failed',
        name: 'InutilPlayback',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _reportPlaybackFailure(
    Object error,
    int generation,
    TrackInfo? track, {
    bool Function()? isStillCurrent,
  }) async {
    bool stillOwnsReport() {
      try {
        return isStillCurrent?.call() ?? true;
      } catch (_) {
        return false;
      }
    }

    if (generation != _playbackGeneration ||
        _reportedFailureGeneration == generation ||
        !stillOwnsReport()) {
      return;
    }
    final token = Object();
    _reportedFailureGeneration = generation;
    _reportedFailureToken = token;

    final message = await _diagnosticMessage(error, generation, track);
    if (generation != _playbackGeneration ||
        !stillOwnsReport() ||
        !identical(_reportedFailureToken, token)) {
      if (identical(_reportedFailureToken, token)) {
        _reportedFailureGeneration = null;
        _reportedFailureToken = null;
      }
      return;
    }
    developer.log(
      'playback failed: $message',
      name: 'InutilPlayback',
      error: error,
    );
    _emit(
      _snapshot.copyWith(status: PlayerStatus.failed, errorMessage: message),
    );
  }

  TrackInfo? _remoteTrackForError(
    PlayerException error,
    List<Object?> sequenceTags,
  ) {
    final index = error.index;
    if (index == null || index < 0 || index >= sequenceTags.length) {
      return null;
    }
    final tag = sequenceTags[index];
    if (tag is! MediaItem || tag.extras?['isRemote'] != true) {
      return null;
    }
    final queueEntryId = tag.extras?['queueEntryId']?.toString();
    final sourceUrl = tag.extras?['sourceUrl']?.toString();
    for (final source in _remoteQueueSources) {
      if ((queueEntryId != null && source.queueEntryId == queueEntryId) ||
          (sourceUrl != null && source.track.url == sourceUrl)) {
        return source.track;
      }
    }
    return null;
  }

  Future<String> _diagnosticMessage(
    Object error,
    int generation,
    TrackInfo? track,
  ) {
    final cachedGeneration = _diagnosticGeneration;
    final cachedFuture = _diagnosticFuture;
    if (cachedGeneration == generation && cachedFuture != null) {
      return cachedFuture;
    }

    final baseMessage = _playerErrorMessage(error);
    final future = _buildDiagnosticMessage(baseMessage, track);
    _diagnosticGeneration = generation;
    _diagnosticFuture = future;
    return future;
  }

  Future<String> _buildDiagnosticMessage(
    String baseMessage,
    TrackInfo? track,
  ) async {
    if (!_needsHttpDiagnostic(baseMessage) || track == null) {
      return baseMessage;
    }

    final injectedProbe = _remoteDiagnosticProbe;
    final detail = await (injectedProbe == null
        ? _probeRemoteSource(track)
        : injectedProbe(track));
    return detail == null ? baseMessage : '$baseMessage: $detail';
  }

  bool _needsHttpDiagnostic(String message) {
    final normalized = message.trim().toLowerCase();
    return normalized.isEmpty || normalized.contains('source error');
  }

  Future<String?> _probeRemoteSource(TrackInfo track) async {
    final source = track.streamUrl?.trim();
    final uri = source == null ? null : Uri.tryParse(source);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 4);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 6));
      request.followRedirects = true;
      request.maxRedirects = 3;
      track.httpHeaders?.forEach((key, value) {
        final normalized = key.toLowerCase();
        if (normalized == 'host' ||
            normalized == 'content-length' ||
            normalized == 'range') {
          return;
        }
        request.headers.set(key, value);
      });
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      final status = response.statusCode;
      final reason = response.reasonPhrase.trim();
      final statusText = reason.isEmpty
          ? 'HTTP $status'
          : 'HTTP $status ($reason)';

      // Read only the first response chunk. This is enough to recognize the
      // container while never downloading or retaining the audio stream.
      final firstChunk = await response.first;
      final signature = _mediaSignature(firstChunk);
      final signatureText = signature == null ? '' : '; detected $signature';

      if (status >= 400) {
        return statusText;
      }

      final contentType = response.headers.contentType?.mimeType;
      final typeText = contentType == null ? '' : '; content-type $contentType';
      final decoderName = Platform.isIOS ? 'AVPlayer' : 'ExoPlayer';
      return '$statusText$typeText$signatureText; '
          '$decoderName no pudo decodificar la respuesta';
    } on TimeoutException {
      return 'HTTP timeout';
    } on SocketException {
      return 'error de red';
    } on HttpException {
      return 'error HTTP';
    } catch (_) {
      return 'falló al verificar la URL';
    } finally {
      client.close(force: true);
    }
  }

  String? _mediaSignature(List<int> bytes) {
    if (bytes.length >= 8 &&
        String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp') {
      return 'MP4';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x1a &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xdf &&
        bytes[3] == 0xa3) {
      return 'WebM';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x49 &&
        bytes[1] == 0x44 &&
        bytes[2] == 0x33) {
      return 'MP3';
    }
    if (bytes.isNotEmpty && bytes.first == 0x3c) {
      return 'HTML';
    }
    return null;
  }

  String _playerErrorMessage(Object error) {
    if (error is PlayerException) {
      final message = error.message?.trim();
      if (message != null && message.isNotEmpty) {
        return message;
      }
      final playerName = Platform.isIOS ? 'AVPlayer' : 'ExoPlayer';
      return '$playerName error code ${error.code}';
    }
    final message = error.toString().trim();
    return message.isEmpty ? 'Error desconocido de reproducción.' : message;
  }

  LoopMode get _loopMode {
    return switch (_repeatMode) {
      PlaybackRepeatMode.one => LoopMode.one,
      PlaybackRepeatMode.all => LoopMode.all,
      PlaybackRepeatMode.off => LoopMode.off,
    };
  }

  void _emit(PlayerSnapshot snapshot) {
    if (_disposed) {
      return;
    }
    snapshot = snapshot.copyWith(playWhenReady: _playWhenReady);
    _snapshot = snapshot;
    PlaybackNetworkPressure.instance.setAudioLoading(
      snapshot.status == PlayerStatus.loading,
    );
    final isPlayingRemote =
        snapshot.status == PlayerStatus.playing && snapshot.isRemote;
    final dur = snapshot.duration;
    final nearEnd =
        dur != null &&
        dur > Duration.zero &&
        (dur - snapshot.position) <= const Duration(seconds: 6);
    final headroom = _player.bufferedPosition - snapshot.position;
    final bufferLow =
        isPlayingRemote && !nearEnd && headroom < const Duration(seconds: 5);
    PlaybackNetworkPressure.instance.setAudioBufferLow(bufferLow);
    if (!_snapshotController.isClosed) {
      _snapshotController.add(snapshot);
    }
  }

  bool _sameQueue(List<String> left, List<String> right) {
    if (left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }
    return true;
  }
}

Duration? _usableDuration(Duration? duration) {
  return duration != null && duration > Duration.zero ? duration : null;
}

bool _isSameLogicalMediaItem({
  required PlayerSnapshot snapshot,
  required MediaItem tag,
  required String? queueEntryId,
}) {
  final snapshotQueueEntryId = snapshot.queueEntryId?.trim();
  final normalizedQueueEntryId = queueEntryId?.trim();
  if (snapshotQueueEntryId != null && snapshotQueueEntryId.isNotEmpty) {
    return normalizedQueueEntryId != null &&
        normalizedQueueEntryId.isNotEmpty &&
        snapshotQueueEntryId == normalizedQueueEntryId;
  }

  final snapshotSourceUrl = snapshot.sourceUrl?.trim();
  final sourceUrl = tag.extras?['sourceUrl']?.toString().trim();
  if (snapshotSourceUrl != null && snapshotSourceUrl.isNotEmpty) {
    return sourceUrl != null &&
        sourceUrl.isNotEmpty &&
        snapshotSourceUrl == sourceUrl;
  }

  final snapshotTrackId = snapshot.trackId?.trim();
  final sourceTrackId = tag.id.trim();
  return snapshotTrackId != null &&
      snapshotTrackId.isNotEmpty &&
      sourceTrackId.isNotEmpty &&
      snapshotTrackId == sourceTrackId;
}

/// Returns whether a just_audio failure still belongs to the source represented
/// by [snapshot]. Errors for a removed or preloaded queue item must not fail the
/// current song.
bool justAudioErrorBelongsToSnapshot(
  PlayerException error, {
  required List<Object?> sequenceTags,
  required int? currentIndex,
  required PlayerSnapshot snapshot,
}) {
  final errorIndex = error.index;
  if (errorIndex == null) {
    // There is no source identity to distinguish a current failure from a
    // delayed event emitted by a replaced native source. Never relabel it as
    // the current song. Current load and play failures remain observable from
    // their generation-bound setAudioSources/play Futures.
    return false;
  }
  if (errorIndex < 0 || errorIndex >= sequenceTags.length) {
    return false;
  }

  final tag = sequenceTags[errorIndex];
  if (tag is! MediaItem) {
    return currentIndex == errorIndex;
  }

  final snapshotQueueEntryId = snapshot.queueEntryId?.trim();
  final sourceQueueEntryId = tag.extras?['queueEntryId']?.toString().trim();
  if (snapshotQueueEntryId != null &&
      snapshotQueueEntryId.isNotEmpty &&
      sourceQueueEntryId != null &&
      sourceQueueEntryId.isNotEmpty) {
    return snapshotQueueEntryId == sourceQueueEntryId;
  }

  final snapshotSourceUrl = snapshot.sourceUrl?.trim();
  final sourceUrl = tag.extras?['sourceUrl']?.toString().trim();
  if (snapshotSourceUrl != null &&
      snapshotSourceUrl.isNotEmpty &&
      sourceUrl != null &&
      sourceUrl.isNotEmpty) {
    return snapshotSourceUrl == sourceUrl;
  }

  final snapshotTrackId = snapshot.trackId?.trim();
  final sourceTrackId = tag.id.trim();
  if (snapshotTrackId != null &&
      snapshotTrackId.isNotEmpty &&
      sourceTrackId.isNotEmpty) {
    return snapshotTrackId == sourceTrackId;
  }
  return currentIndex == errorIndex;
}

class _JustAudioCrossfadeLoadPlan {
  const _JustAudioCrossfadeLoadPlan({
    required this.audioSources,
    required this.initialIndex,
    required this.localTracks,
    required this.remoteSources,
    required this.remoteHasSingleLogicalItem,
    required this.nativeLocalQueueLoaded,
    required this.shuffleOrder,
  });

  final List<AudioSource> audioSources;
  final int initialIndex;
  final List<LocalTrack> localTracks;
  final List<RemotePlaybackSource> remoteSources;
  final bool remoteHasSingleLogicalItem;
  final bool nativeLocalQueueLoaded;
  final ShuffleOrder? shuffleOrder;
}

class _FixedShuffleOrder extends ShuffleOrder {
  _FixedShuffleOrder(List<int> indices) : _template = List<int>.of(indices);

  final List<int> _template;

  @override
  final List<int> indices = [];

  @override
  void shuffle({int? initialIndex}) {
    // The active deck already chose this order. Keeping it byte-for-byte
    // stable ensures promotion continues after the prepared successor instead
    // of generating a second random plan or returning to an earlier item.
  }

  @override
  void insert(int index, int count) {
    if (indices.isEmpty && index == 0 && count == _template.length) {
      indices.addAll(_template);
      return;
    }
    for (var position = 0; position < indices.length; position++) {
      if (indices[position] >= index) {
        indices[position] += count;
      }
    }
    indices.addAll(List<int>.generate(count, (offset) => index + offset));
  }

  @override
  void removeRange(int start, int end) {
    final count = end - start;
    indices.removeWhere((index) => index >= start && index < end);
    for (var position = 0; position < indices.length; position++) {
      if (indices[position] >= end) {
        indices[position] -= count;
      }
    }
  }

  @override
  void clear() => indices.clear();
}

class _JustAudioOperationLease {
  _JustAudioOperationLease({
    required this.isSourceLoad,
    this.isCancellableBackground = false,
  });

  final bool isSourceLoad;
  final bool isCancellableBackground;
  final Completer<void> _cancellation = Completer<void>();
  bool _isCancelled = false;

  Future<void> get cancelled => _cancellation.future;
  bool get isCancelled => _isCancelled;

  void cancel() {
    if (!_cancellation.isCompleted) {
      _isCancelled = true;
      _cancellation.complete();
    }
  }
}

/// Keeps Flutter player surfaces on the original artwork while mobile system
/// controls use a square derivative in [MediaItem.artUri]. Old queue items
/// without the extra retain the legacy fallback.
String? displayArtworkSourceForMediaItem(MediaItem item) {
  final displaySource = item.extras?['displayArtwork']?.toString().trim();
  if (displaySource != null && displaySource.isNotEmpty) {
    return displaySource;
  }
  return item.artUri?.toString();
}

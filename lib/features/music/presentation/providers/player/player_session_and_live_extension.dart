part of '../music_providers.dart';

extension _PlayerSessionAndLiveExtension on PlayerController {
  Future<PlayerSnapshot?> _restoreSavedPlaybackSessionIfEmpty(
    PlayerSnapshot initialSnapshot,
  ) async {
    if (_disposed ||
        _queue.isNotEmpty ||
        initialSnapshot.status != PlayerStatus.idle ||
        !InutilPlaybackSyncService.instance.isCurrentDeviceActive) {
      return null;
    }
    final store = _ctrlRef.read(playbackResumeStoreProvider);
    final saved = await store.load(
      expectedAccountUid: InutilAuthService.instance.currentUser?.uid,
    );
    if (saved == null || _disposed || _queue.isNotEmpty) return null;

    final restoredItems = <_QueueItem>[
      for (final entry in saved.queue)
        if (entry.local != null && entry.remote != null)
          _QueueItem.hybrid(local: entry.local!, remote: entry.remote!)
        else if (entry.local != null)
          _QueueItem.local(entry.local!)
        else if (entry.remote != null)
          _QueueItem.remote(entry.remote!),
    ];
    if (restoredItems.isEmpty) return null;

    final safeIndex = saved.currentIndex.clamp(0, restoredItems.length - 1);
    final currentItem = restoredItems[safeIndex];
    final clampedPosition = saved.clampedPosition;

    _queue = List<_QueueItem>.unmodifiable(restoredItems);
    _queueIndex = safeIndex;
    _repeatMode = saved.repeatMode;
    _shuffleEnabled = saved.shuffleEnabled;
    _activePlaybackIsRemote = currentItem.local == null;
    _resumeNeedsReload = true;
    _resumePlaybackPosition = clampedPosition;
    _userPaused = true;
    _playWhenReady = false;
    _explicitlyStopped = false;
    _publishPlaybackQueue();

    final remote = currentItem.remote;
    final local = currentItem.local;
    final trackId = remote?.id ?? local?.id;
    final title = remote?.title ?? local?.title;
    final artist = remote?.artist ?? local?.artist;
    final album = remote?.album ?? local?.album;
    final thumbnailUrl =
        remote?.thumbnailUrl ?? local?.thumbnailPath ?? local?.thumbnailUrl;
    final sourceUrl = remote?.url ?? local?.sourceUrl ?? local?.filePath;
    final duration = saved.durationMs > 0
        ? Duration(milliseconds: saved.durationMs)
        : (remote?.duration ?? local?.duration);

    _lastPersistedTrackKey = trackId;
    _lastPersistedPositionMs = clampedPosition.inMilliseconds;
    _lastResumePersistAt = DateTime.now();

    final restoredDecorated = _decorateSnapshot(
      initialSnapshot.copyWith(
        status: PlayerStatus.paused,
        playWhenReady: false,
        trackId: trackId,
        title: title,
        artist: artist,
        album: album,
        thumbnailUrl: thumbnailUrl,
        sourceUrl: sourceUrl,
        isRemote: currentItem.local == null,
        position: clampedPosition,
        duration: duration,
        repeatMode: _repeatMode,
        shuffleEnabled: _shuffleEnabled,
      ),
    );
    _lastSnapshotForPersist = restoredDecorated;
    if (!AppPlatform.isFlutterTest && currentItem.local == null) {
      unawaited(
        _warmRestoredSessionInBackground(
          currentTrack: currentItem.remote,
          upcomingTracks: [
            for (
              var idx = safeIndex + 1;
              idx < restoredItems.length && idx <= safeIndex + 2;
              idx++
            )
              if (restoredItems[idx].remote != null) restoredItems[idx].remote!,
          ],
          requestId: _playRequestId,
        ),
      );
    }
    return restoredDecorated;
  }

  Future<void> _warmRestoredSessionInBackground({
    required TrackInfo? currentTrack,
    required List<TrackInfo> upcomingTracks,
    required int requestId,
  }) async {
    if (currentTrack == null || _disposed) return;
    final cache = _ctrlRef.read(remotePlaybackCacheProvider);
    final targets = <TrackInfo>[currentTrack, ...upcomingTracks];
    try {
      for (final track in targets) {
        if (_disposed || !_isCurrentPlayRequest(requestId)) return;
        if (await _libraryDownloadFor(track) != null) continue;
        if (cache.isEnabled && await cache.cachedFile(track) != null) {
          continue;
        }
        final resolved = await _resolveTrackWithPreResolvedHighQuality(
          track,
          resolveYoutube: () => _resolveRemoteTrack(
            track,
            shouldContinue: () =>
                !_disposed && _isCurrentPlayRequest(requestId),
          ),
          shouldContinue: () => !_disposed && _isCurrentPlayRequest(requestId),
          budgetOverride: const Duration(milliseconds: 3500),
        );
        if (_disposed || !_isCurrentPlayRequest(requestId)) return;
        if (cache.isEnabled) {
          await cache.warmResolved(resolved.playable);
        }
      }
    } catch (error) {
      debugPrint('[PlayerController] restored session warmup skipped: $error');
    }
  }

  SavedPlaybackSession? _buildSavedPlaybackSession(PlayerSnapshot? snapshot) {
    if (snapshot == null ||
        isLiveQueueActive ||
        _queue.isEmpty ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return null;
    }
    final trackKey = snapshot.trackId?.trim() ?? snapshot.title?.trim() ?? '';
    if (trackKey.isEmpty) return null;
    final effectivePosMs = (_resumeNeedsReload && _resumePlaybackPosition != null
            ? _resumePlaybackPosition!
            : snapshot.position)
        .inMilliseconds
        .clamp(0, 1 << 30);
    return SavedPlaybackSession(
      accountUid: InutilAuthService.instance.currentUser?.uid,
      queue: <SavedPlaybackQueueEntry>[
        for (final item in _queue)
          SavedPlaybackQueueEntry(remote: item.remote, local: item.local),
      ],
      currentIndex: _queueIndex,
      positionMs: effectivePosMs,
      durationMs: snapshot.duration?.inMilliseconds ?? 0,
      repeatMode: _repeatMode,
      shuffleEnabled: _shuffleEnabled,
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _maybePersistPlaybackSession(
    PlayerSnapshot snapshot, {
    bool force = false,
  }) {
    _lastSnapshotForPersist = snapshot;
    if (_disposed ||
        isLiveQueueActive ||
        _queue.isEmpty ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return;
    }
    if (!InutilPlaybackSyncService.instance.isCurrentDeviceActive) return;
    if (snapshot.status == PlayerStatus.idle ||
        snapshot.status == PlayerStatus.failed) {
      return;
    }
    final trackKey = snapshot.trackId?.trim() ?? snapshot.title?.trim() ?? '';
    if (trackKey.isEmpty) return;

    final effectivePosMs = (_resumeNeedsReload && _resumePlaybackPosition != null
            ? _resumePlaybackPosition!
            : snapshot.position)
        .inMilliseconds
        .clamp(0, 1 << 30);
    final now = DateTime.now();
    final trackChanged = trackKey != _lastPersistedTrackKey;
    final movedEnough = (effectivePosMs - _lastPersistedPositionMs).abs() >= 2000;
    final elapsedEnough =
        now.difference(_lastResumePersistAt) >= const Duration(seconds: 5);

    if (!force && !trackChanged && !(movedEnough && elapsedEnough)) {
      return;
    }

    _lastPersistedTrackKey = trackKey;
    _lastPersistedPositionMs = effectivePosMs;
    _lastResumePersistAt = now;

    final session = _buildSavedPlaybackSession(snapshot);
    if (session != null) {
      unawaited(_ctrlRef.read(playbackResumeStoreProvider).save(session));
    }
  }

  void _prepareQueueSourceTransition(String? sourceId) {
    final wasLive = isLiveQueueActive;
    final restoring = _liveQueueRestoration != null;
    if (sourceId != PlayerController.liveQueueSourceId && wasLive && !restoring) {
      final saved = _captureQueuePlayback();
      _interruptedLiveQueuePlayback = saved == null
          ? null
          : _InterruptedLiveQueuePlayback(
              items: saved.items,
              index: saved.index,
              position: saved.snapshot.position,
            );
    }
    _resumePlaybackPosition = null;
    _pendingLiveRestorePosition = null;
    final restoration = _liveQueueRestoration;
    if (restoration != null) {
      // An explicit selection must not wait behind an obsolete slow resolver.
      _liveQueueRestoration = null;
      if (!restoration.isCompleted) restoration.complete();
    }
    if (sourceId != PlayerController.liveQueueSourceId) {
      // Choosing a different queue explicitly supersedes the automatic return.
      final previousNormal = _suspendedLivePlayback;
      if (wasLive && previousNormal != null) {
        _shuffleEnabled = previousNormal.shuffleEnabled;
        _repeatMode = previousNormal.repeatMode;
      }
      _suspendedLivePlayback = null;
      return;
    }
    // An explicit LIVE selection wins over a saved cursor. Automatic re-entry
    // takes its own copy before starting this transition.
    _interruptedLiveQueuePlayback = null;
    if (!isLiveQueueActive) {
      _suspendedLivePlayback = _captureQueuePlayback(
        recommendations: _recommendationExtension.suspend(),
      );
    }
    // Requests are FIFO and finite even if the interrupted radio was shuffled
    // or repeating. Those preferences belong to the saved normal queue.
    _shuffleEnabled = false;
    _repeatMode = PlaybackRepeatMode.off;
  }

  _SuspendedLivePlayback? _captureQueuePlayback({
    RecommendationQueueExtensionSnapshot? recommendations,
  }) {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) return null;
    var snapshot =
        _ctrlState.value ?? _ctrlRef.read(playerServiceProvider).currentSnapshot;
    final native = _ctrlRef.read(playerServiceProvider).currentSnapshot;
    final remote = _playingRemoteTrack;
    final nativeMatches = remote != null
        ? _snapshotBelongsToTrack(native, remote) ||
              _isCachedRemoteSnapshot(native, remote)
        : _snapshotMatchesCurrentLocal(native);
    if (nativeMatches) snapshot = snapshot.copyWith(position: native.position);
    final pending = _pendingLiveRestorePosition;
    if (pending?.requestId == _playRequestId) {
      snapshot = snapshot.copyWith(position: pending!.position);
    } else if (_resumeNeedsReload && _resumePlaybackPosition != null) {
      snapshot = snapshot.copyWith(position: _resumePlaybackPosition);
    }
    return _SuspendedLivePlayback(
      items: List<_QueueItem>.unmodifiable(_queue),
      index: _queueIndex,
      snapshot: snapshot,
      useNativeLocalQueue: _useNativeLocalQueue,
      activePlaybackIsRemote: _activePlaybackIsRemote,
      localSourceId: _activeLocalQueueSourceId,
      remoteSourceId: _activeRemoteQueueSourceId,
      previousRemoteTrack: _previousRemoteTrackForCache,
      shuffleEnabled: _shuffleEnabled,
      repeatMode: _repeatMode,
      playedIndices: _shufflePlayedIndices,
      shufflePlan: _shufflePlan,
      recommendations: recommendations,
    );
  }

  Future<void> _restoreLivePosition(
    Future<void> operation,
    Duration position,
  ) async {
    final requestId = _playRequestId;
    _pendingLiveRestorePosition = (requestId: requestId, position: position);
    try {
      await operation;
      if (!_disposed &&
          _isCurrentPlayRequest(requestId) &&
          isLiveQueueActive &&
          !_userPaused &&
          _ctrlState.value?.status != PlayerStatus.failed &&
          position > Duration.zero) {
        await seek(position);
      }
    } finally {
      if (_pendingLiveRestorePosition?.requestId == requestId) {
        _pendingLiveRestorePosition = null;
      }
    }
  }

  Future<void> _finishLiveQueue() {
    final active = _liveQueueRestoration;
    if (active != null) return active.future;
    if (!isLiveQueueActive || _disposed) return Future<void>.value();
    final completion = Completer<void>();
    _liveQueueRestoration = completion;
    final suspended = _suspendedLivePlayback;
    _suspendedLivePlayback = null;
    _interruptedLiveQueuePlayback = null;
    final requestId = _playRequestId;
    final navigationGeneration = _queueNavigationGeneration;
    // Cleanup is synchronous. New requests may resolve while restoration is
    // loading, but TikTok waits for this barrier before publishing a new batch.
    for (final listener in _liveQueueCompletionListeners.toList()) {
      try {
        listener();
      } catch (error) {
        debugPrint(
          '[PlayerController] LIVE completion listener failed: $error',
        );
      }
    }
    unawaited(() async {
      try {
        if (_disposed ||
            !isLiveQueueActive ||
            requestId != _playRequestId ||
            navigationGeneration != _queueNavigationGeneration) {
          return;
        }
        await _restorePlaybackAfterLive(suspended);
      } catch (error, stackTrace) {
        if (!_disposed) {
          _ctrlRef
              .read(playerActionFailureProvider.notifier)
              .report(
                PlayerActionFailure(
                  action: 'restore_live_queue',
                  error: error,
                  stackTrace: stackTrace,
                ),
              );
        }
        debugPrint('[PlayerController] restoring normal queue failed: $error');
      } finally {
        if (identical(_liveQueueRestoration, completion)) {
          _liveQueueRestoration = null;
        }
        if (!completion.isCompleted) completion.complete();
      }
    }());
    return completion.future;
  }

  Future<void> _restorePlaybackAfterLive(_SuspendedLivePlayback? saved) async {
    _resetQueueNavigation();
    _playRequestId++;
    _pendingRemoteSnapshot = null;
    _changingLocalTrackRequestId = null;
    _remoteRetry.resetLoadAndFailureState();
    _remotePrefetch.invalidate();
    _invalidateCrossfadePreparations();
    _ctrlRef.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    _remoteQueueEntries.beginGeneration();
    if (saved == null) {
      _queue = const [];
      _queueIndex = -1;
      _activeLocalQueueSourceId = null;
      _activeRemoteQueueSourceId = null;
      _clearRecommendationQueueExtension();
      _publishPlaybackQueue();
      await stop();
      if (!_disposed && _explicitlyStopped && _queue.isEmpty) {
        _ctrlState = AsyncData(
          PlayerSnapshot(
            status: PlayerStatus.idle,
            playWhenReady: false,
            volume: _ctrlRef.read(playerServiceProvider).currentSnapshot.volume,
          ),
        );
      }
      return;
    }

    _queue = saved.items;
    _queueIndex = saved.index;
    _useNativeLocalQueue = saved.useNativeLocalQueue;
    _activePlaybackIsRemote = saved.activePlaybackIsRemote;
    _activeLocalQueueSourceId = saved.localSourceId;
    _activeRemoteQueueSourceId = saved.remoteSourceId;
    _previousRemoteTrackForCache = saved.previousRemoteTrack;
    _shuffleEnabled = saved.shuffleEnabled;
    _repeatMode = saved.repeatMode;
    _queueNavigation.restoreShuffleState(
      playedIndices: saved.playedIndices,
      plan: saved.shufflePlan,
    );
    _recommendationExtension.restore(saved.recommendations);
    _publishPlaybackQueue();

    final operation = _playQueueItem(
      _queue[_queueIndex],
      automaticTransition: true,
    );
    final restoreRequestId = _playRequestId;
    _pendingLiveRestorePosition = (
      requestId: restoreRequestId,
      position: saved.snapshot.position,
    );
    try {
      await operation;
      if (_disposed ||
          !_isCurrentPlayRequest(restoreRequestId) ||
          _queueIndex != saved.index ||
          _queueIndex < 0 ||
          _ctrlState.value?.status == PlayerStatus.failed) {
        return;
      }
      if (saved.snapshot.position > Duration.zero) {
        await seek(saved.snapshot.position);
      }
      if (!_disposed && _isCurrentPlayRequest(restoreRequestId)) {
        unawaited(_maybeExtendRecommendationQueue());
      }
    } finally {
      if (_pendingLiveRestorePosition?.requestId == restoreRequestId) {
        _pendingLiveRestorePosition = null;
      }
    }
  }

  void _preserveLiveResumePosition() {
    final pending = _pendingLiveRestorePosition;
    if (pending?.requestId == _playRequestId) {
      _resumePlaybackPosition = pending!.position;
      _pendingLiveRestorePosition = null;
    }
  }

  bool get _hasLivePlaybackContinuation =>
      isLiveQueueActive &&
      (_queueIndex + 1 < _queue.length || _suspendedLivePlayback != null);

  void _updateTerminalPlaybackIntent() {
    if (!_userPaused && !_explicitlyStopped && _hasLivePlaybackContinuation) {
      _playWhenReady = true;
      _awaitingPlayback = true;
      _watchPlaybackRecovery();
    } else {
      _releasePlaybackIntent();
    }
  }

  void _requestPlayback() {
    _cancelPlaybackRecoveryTimer();
    _lastPlayRequestAt = DateTime.now();
    _userPaused = false;
    _resumeNeedsReload = false;
    _resumePlaybackPosition = null;
    _playWhenReady = true;
    _awaitingPlayback = true;
    _nativeLoadIntentObserved = false;
    _watchPlaybackRecovery();
  }

  void _cancelPlaybackRecoveryTimer() {
    _playbackRecoveryTimer?.cancel();
    _playbackRecoveryTimer = null;
  }

  void _releasePlaybackIntent() {
    _playWhenReady = false;
    _awaitingPlayback = false;
    _cancelPlaybackRecoveryTimer();
  }

  void _watchPlaybackRecovery() {
    if (_disposed || !_playWhenReady || _playbackRecoveryTimer != null) {
      return;
    }
    final timeout = _ctrlRef.read(playbackRecoveryTimeoutProvider);
    if (timeout == null) return;
    _playbackRecoveryTimer = Timer(
      timeout,
      () => unawaited(_expirePlaybackRecovery()),
    );
  }

  Future<void> _expirePlaybackRecovery() async {
    _playbackRecoveryTimer = null;
    if (_disposed || !_playWhenReady) return;
    final current = _ctrlState.value;
    if (current == null) return;
    // Retire all pending continuations before stopping the native source. A
    // late resolver must not revive audio or reacquire a wake lock afterwards.
    _resetQueueNavigation();
    final requestId = ++_playRequestId;
    _explicitlyStopped = true;
    _resumeNeedsReload = true;
    _pendingRemoteSnapshot = null;
    _changingLocalTrackRequestId = null;
    _remoteRetry.resetLoadAndFailureState();
    _remotePrefetch.invalidate();
    _releasePlaybackIntent();
    final failed = current.copyWith(
      status: PlayerStatus.failed,
      playWhenReady: false,
      errorMessage:
          'No se pudo recuperar la reproducción. Toca reproducir para reintentar.',
    );
    _ctrlState = AsyncData(failed);
    debugPrint('[PlaybackContinuity] bounded recovery expired ($requestId)');
    try {
      await _ctrlRef.read(playerServiceProvider).stop();
    } catch (error) {
      debugPrint(
        '[PlaybackContinuity] stopping expired recovery failed: $error',
      );
    }
    if (!_disposed && _isCurrentPlayRequest(requestId) && _explicitlyStopped) {
      _ctrlState = AsyncData(failed);
    }
  }

  bool get _canContinueAfterCompletion {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) return false;
    if (isLiveQueueActive) {
      return _queueIndex + 1 < _queue.length || _suspendedLivePlayback != null;
    }
    return _repeatMode != PlaybackRepeatMode.off ||
        (_shuffleEnabled
            ? _shufflePlan.isNotEmpty ||
                  _shufflePlayedIndices.length < _queue.length
            : _queueIndex + 1 < _queue.length) ||
        _recommendationExtension.sourceId != null;
  }

  void _observeNativePlaybackIntent(PlayerSnapshot snapshot) {
    if (_userPaused || _explicitlyStopped) return;
    if (snapshot.status == PlayerStatus.playing) {
      if (snapshot.playWhenReady == false) {
        _releasePlaybackIntent();
        return;
      }
      _playWhenReady = true;
      _awaitingPlayback = false;
      _cancelPlaybackRecoveryTimer();
    } else if (snapshot.status == PlayerStatus.loading) {
      _nativeLoadIntentObserved |= snapshot.playWhenReady == true;
      if (_playWhenReady) {
        _awaitingPlayback = true;
        _watchPlaybackRecovery();
      }
    } else if (snapshot.status == PlayerStatus.paused) {
      if (snapshot.playWhenReady == true) {
        // Native ready-before-play is not a pause, even if a playing sample
        // for this source was delivered first. Honour the explicit intent.
        _nativeLoadIntentObserved = true;
        if (_playWhenReady) {
          _awaitingPlayback = true;
          _watchPlaybackRecovery();
        }
        return;
      }
      // Initial native ready/paused events during source replacement are not
      // user pauses. An explicit native intent change after loading starts is
      // an interruption; cancel controller recovery as well as native autoplay.
      final nativePause =
          _nativeLoadIntentObserved &&
          snapshot.playWhenReady == false &&
          _ctrlRef.read(playerServiceProvider).currentSnapshot.playWhenReady ==
              false;
      if (!_awaitingPlayback || nativePause) {
        if (_awaitingPlayback) _cancelPendingPlaybackForPause();
        _resetQueueNavigation();
        _remotePrefetch.invalidate();
        _releasePlaybackIntent();
      }
    } else if (snapshot.status == PlayerStatus.completed) {
      if (_playWhenReady && _canContinueAfterCompletion) {
        _awaitingPlayback = true;
        _watchPlaybackRecovery();
      } else {
        _releasePlaybackIntent();
      }
    }
  }

  void _cancelPendingPlaybackForPause() {
    _preserveLiveResumePosition();
    _resetQueueNavigation();
    _playRequestId++;
    _changingLocalTrackRequestId = null;
    _pendingRemoteSnapshot = null;
    _remoteRetry.resetLoadAndFailureState();
    _remotePrefetch.invalidate();
    _resumeNeedsReload = true;
  }

  bool _snapshotMatchesCurrentLocal(PlayerSnapshot snapshot) {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) return false;
    final local = _queue[_queueIndex].local;
    if (local == null) return false;
    return snapshot.trackId == local.id || snapshot.sourceUrl == local.filePath;
  }

  bool _maybeRecoverHybridLocalFailure(PlayerSnapshot snapshot) {
    if (!_playWhenReady ||
        _userPaused ||
        _explicitlyStopped ||
        snapshot.status != PlayerStatus.failed ||
        snapshot.isRemote ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return false;
    }
    final item = _queue[_queueIndex];
    if (item.local == null ||
        item.remote == null ||
        !_snapshotMatchesCurrentLocal(snapshot)) {
      return false;
    }
    final entryId = _hybridEntryId(item);
    if (_hybridLocalFallbackEntryId == entryId) {
      // Native option synchronization and stop() can repeat the same failed
      // snapshot. One logical occurrence owns at most one local→stream handoff.
      return true;
    }
    if (_activePlaybackIsRemote) {
      return false;
    }
    // A failed snapshot can arrive before playLocal's Future completes. That
    // Future owns the synchronous fallback. Remember the signal so a backend
    // that resolves its Future normally cannot make us lose the only failure.
    if (_changingLocalTrack) {
      _pendingHybridLocalFailureEntryId = entryId;
      return true;
    }
    _hybridLocalFallbackEntryId = entryId;
    _activePlaybackIsRemote = true;
    unawaited(_playRemoteTrack(item.remote!));
    return true;
  }

  String _hybridEntryId(_QueueItem item) {
    return item.logicalEntryId ??
        item.remoteQueueEntryId ??
        'local:${item.local!.id}';
  }

  bool _startPendingHybridLocalFallback(int requestId) {
    if (!_isCurrentPlayRequest(requestId) ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return false;
    }
    final item = _queue[_queueIndex];
    if (item.local == null || item.remote == null) {
      return false;
    }
    final entryId = _hybridEntryId(item);
    if (_pendingHybridLocalFailureEntryId != entryId) {
      return false;
    }
    _pendingHybridLocalFailureEntryId = null;
    _hybridLocalFallbackEntryId = entryId;
    _activePlaybackIsRemote = true;
    unawaited(_playRemoteTrack(item.remote!));
    return true;
  }

  void _scheduleCrossfadeConfiguration({
    required bool enabled,
    required Duration duration,
    required bool prepareWhenEnabled,
  }) {
    final previous = _crossfadeConfigurationTail;
    _crossfadeConfigurationTail = () async {
      await previous;
      if (_disposed) {
        return;
      }
      final service = _ctrlRef.read(playerServiceProvider);
      if (service is! CrossfadeCapablePlayer) {
        return;
      }
      final crossfadeService = service as CrossfadeCapablePlayer;
      await crossfadeService.configureCrossfade(
        enabled: enabled,
        duration: duration,
      );
      if (_disposed) {
        return;
      }
      if (!enabled) {
        await _scheduleCrossfadePreparation(null);
        return;
      }
      if (!prepareWhenEnabled) {
        return;
      }
      if (_playingRemoteTrack != null) {
        // Enabling in the middle of a track must not be defeated by a cache
        // signature produced while crossfade was disabled.
        _remotePrefetch.invalidate();
        // Preparation can involve network/cache I/O. Do not keep it in the
        // configuration lane or a quick off toggle would wait behind a slow
        // standby load before it can cancel that load.
        unawaited(_warmUpcomingRemoteTracks(_playRequestId));
      } else {
        unawaited(_stageLocalCrossfade());
      }
    }();
    _crossfadeConfigurationTail = _crossfadeConfigurationTail.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Crossfade configuration failed: $error\n$stackTrace');
      },
    );
  }

  void _scheduleSkipSilenceConfiguration(bool enabled) {
    final previous = _skipSilenceConfigurationTail;
    _skipSilenceConfigurationTail = () async {
      await previous;
      if (_disposed) {
        return;
      }
      final service = _ctrlRef.read(playerServiceProvider);
      if (service is! SkipSilenceCapablePlayer) {
        return;
      }
      final skipSilenceService = service as SkipSilenceCapablePlayer;
      if (!skipSilenceService.supportsSkipSilence) {
        return;
      }
      await skipSilenceService.configureSkipSilence(enabled: enabled);
    }();
    _skipSilenceConfigurationTail = _skipSilenceConfigurationTail.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Skip silence configuration failed: $error\n$stackTrace');
      },
    );
  }

  void _schedulePlaybackSpeedConfiguration(double speed) {
    final previous = _playbackSpeedConfigurationTail;
    _playbackSpeedConfigurationTail = () async {
      await previous;
      if (_disposed) return;
      final service = _ctrlRef.read(playerServiceProvider);
      if (service is! PlaybackSpeedCapablePlayer) return;
      await (service as PlaybackSpeedCapablePlayer).setPlaybackSpeed(speed);
    }();
    _playbackSpeedConfigurationTail = _playbackSpeedConfigurationTail
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('Playback speed configuration failed: $error\n$stackTrace');
          },
        );
  }

  void _scheduleAudioEffectsConfiguration(EqualizerSettings settings) {
    final previous = _audioEffectsConfigurationTail;
    _audioEffectsConfigurationTail = () async {
      await previous;
      if (_disposed) return;
      final service = _ctrlRef.read(playerServiceProvider);
      if (service is! AudioEffectsCapablePlayer) return;
      final effectsService = service as AudioEffectsCapablePlayer;
      if (!effectsService.supportsAudioEffects) return;
      await effectsService.configureAudioEffects(settings);
    }();
    _audioEffectsConfigurationTail = _audioEffectsConfigurationTail.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Audio effects configuration failed: $error\n$stackTrace');
      },
    );
  }
}

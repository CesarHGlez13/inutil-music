part of '../music_providers.dart';

extension _PlayerRemoteRecoveryExtension on PlayerController {
  bool _isRemoteRecoveryInFlight(int requestId, String? queueEntryId) {
    return _remoteRetry.isRecoveryInFlight(requestId, queueEntryId);
  }

  void _markRemoteRecoveryInFlight(int requestId, String? queueEntryId) {
    _remoteRetry.markRecoveryInFlight(requestId, queueEntryId);
  }

  void _clearRemoteRecoveryInFlight(int requestId, String? queueEntryId) {
    _remoteRetry.clearRecoveryInFlight(requestId, queueEntryId);
  }

  String _remoteRetryKey(TrackInfo track, int requestId, String? queueEntryId) {
    return _remoteRetry.retryKey(
      _remoteTrackIdentity(track),
      requestId,
      queueEntryId,
    );
  }

  bool _isRemoteRetryInFlight(
    TrackInfo track,
    int requestId,
    String? queueEntryId,
  ) {
    return _remoteRetry.isRetryInFlight(
      _remoteRetryKey(track, requestId, queueEntryId),
    );
  }

  bool _isDuplicateTerminalRemoteFailureSnapshot(PlayerSnapshot snapshot) {
    if (snapshot.status != PlayerStatus.failed ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return false;
    }
    final track = _queue[_queueIndex].remote;
    if (track == null || !_snapshotBelongsToTrack(snapshot, track)) {
      return false;
    }
    final queueEntryId = snapshot.queueEntryId ?? _currentRemoteQueueEntryId;
    return _remoteRetry.isTerminalFailure(
      _remoteRetryKey(track, _playRequestId, queueEntryId),
    );
  }

  bool _isRemoteFailureRecoveryInFlightSnapshot(PlayerSnapshot snapshot) {
    if (snapshot.status != PlayerStatus.failed ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return false;
    }
    final track = _queue[_queueIndex].remote;
    if (track == null || !_snapshotBelongsToTrack(snapshot, track)) {
      return false;
    }
    final queueEntryId = snapshot.queueEntryId ?? _currentRemoteQueueEntryId;
    return _isRemoteRecoveryInFlight(_playRequestId, queueEntryId) ||
        _isRemoteRetryInFlight(track, _playRequestId, queueEntryId);
  }

  void _markRemoteTerminalFailure(
    TrackInfo track,
    int requestId,
    String? queueEntryId,
  ) {
    _remoteRetry.markTerminalFailure(
      _remoteRetryKey(track, requestId, queueEntryId),
    );
  }

  bool _resolvedRemoteSourceWasReplaced(TrackInfo attemptedTrack) {
    return PlaybackIdentity.resolvedSourceWasReplaced(
      _playingRemoteTrack,
      attemptedTrack,
    );
  }

  int _beginRemoteLoadAttempt() {
    return _remoteRetry.beginLoadAttempt();
  }

  void _finishRemoteLoadAttempt(int attemptId) {
    _remoteRetry.finishLoadAttempt(attemptId);
  }

  void _markActiveRemoteLoadFailureHandled() {
    _remoteRetry.markActiveLoadFailureHandled();
  }

  bool _wasRemoteLoadFailureHandled(int attemptId) {
    return _remoteRetry.wasLoadFailureHandled(attemptId);
  }

  void _clearPendingRemoteSnapshot(int requestId) {
    if (_isCurrentPlayRequest(requestId)) {
      _pendingRemoteSnapshot = null;
      if (_remoteSelectionPauseRequestId == requestId) {
        _remoteSelectionPauseRequestId = null;
      }
      _remoteRetry.clearTerminalFailure();
      final hadFallbackNotice = _remoteRetry.noticeBelongsTo(requestId);
      _clearRemoteFallbackNotice(requestId);
      if (hadFallbackNotice) {
        // A successful fallback load is enough to retire the primary error.
        // Some backends report a ready/stopped snapshot until the user presses
        // Play, so waiting specifically for playing/paused would leave the
        // primary-client warning stuck on screen even though an alternate
        // InnerTube client already prepared a usable source.
        final serviceSnapshot = _ctrlRef
            .read(playerServiceProvider)
            .currentSnapshot
            .copyWith(errorMessage: null);
        _ctrlState = AsyncData(_decorateSnapshot(serviceSnapshot));
      }
    }
  }

  bool _maybeRecoverRemoteFailure(
    PlayerSnapshot snapshot, {
    bool failedCachedRemote = false,
  }) {
    if (_explicitlyStopped ||
        _userPaused ||
        !_playWhenReady ||
        _changingLocalTrack ||
        snapshot.status != PlayerStatus.failed ||
        snapshot.trackId == null ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return false;
    }

    final track = _queue[_queueIndex].remote;
    if (track == null || !_snapshotBelongsToTrack(snapshot, track)) {
      return false;
    }
    final requestId = _playRequestId;
    final expectedQueueEntryId =
        snapshot.queueEntryId ?? _currentRemoteQueueEntryId;
    if (_remoteRetry.isTerminalFailure(
      _remoteRetryKey(track, requestId, expectedQueueEntryId),
    )) {
      return true;
    }
    if (_isRemoteRecoveryInFlight(requestId, expectedQueueEntryId) ||
        _isRemoteRetryInFlight(track, requestId, expectedQueueEntryId)) {
      // The Future that started this backend load already owns the recovery.
      // Do not mark its active load as handled by the snapshot or its real
      // exception would be swallowed when it completes.
      return true;
    }

    final rejectedPrimary =
        !failedCachedRemote && _isPrimaryInnerTubeStream(track);
    final fallbackOnly = !failedCachedRemote && rejectedPrimary;
    if (!failedCachedRemote &&
        !rejectedPrimary &&
        !_shouldRefreshRemoteFailure(snapshot)) {
      _markActiveRemoteLoadFailureHandled();
      if (!_isRemoteCancellationMessage(snapshot.errorMessage)) {
        _markRemoteTerminalFailure(track, requestId, expectedQueueEntryId);
        _scheduleLiveAdvanceAfterTerminalRemoteFailure(
          track,
          requestId,
          expectedQueueEntryId,
        );
      }
      return false;
    }

    // From this point the snapshot path owns recovery. Keep that fact attached
    // to the backend load attempt until its Future settles, even if the shared
    // retry operation finishes first.
    _markActiveRemoteLoadFailureHandled();

    if (rejectedPrimary) {
      _showRemoteFallbackNotice(
        _streamSourceFor(track),
        snapshot.errorMessage ?? 'Error de reproducción.',
        track,
        requestId,
        expectedQueueEntryId,
      );
    }
    if (failedCachedRemote) {
      _remoteRetry.markInvalidatedCache(_remoteTrackIdentity(track));
      unawaited(_ctrlRef.read(remotePlaybackCacheProvider).evict(track));
    }
    if (!failedCachedRemote && !rejectedPrimary) {
      unawaited(
        _retryOrPublishTerminalRemoteFailure(
          track,
          requestId,
          resumePosition: snapshot.position,
          expectedQueueEntryId: expectedQueueEntryId,
          initialError: PlayerException(
            snapshot.errorMessage ?? 'Remote playback failed.',
            code: 'transient_remote_playback',
          ),
          initialStackTrace: StackTrace.current,
        ),
      );
    } else {
      _markRemoteRecoveryInFlight(requestId, expectedQueueEntryId);
      unawaited(
        _recoverRemoteFailure(
          track,
          requestId,
          resumePosition: snapshot.position,
          expectedQueueEntryId: expectedQueueEntryId,
          mode: fallbackOnly
              ? AudioResolutionMode.fallbackOnly
              : AudioResolutionMode.primaryThenFallback,
        ),
      );
    }
    return true;
  }

  bool _snapshotBelongsToTrack(PlayerSnapshot snapshot, TrackInfo track) {
    return PlaybackIdentity.snapshotBelongsToTrack(snapshot, track);
  }

  bool _cachedPlaybackActivated(
    PlayerSnapshot snapshot,
    TrackInfo track, [
    String? expectedQueueEntryId,
  ]) {
    final hasIdentity =
        snapshot.trackId?.trim().isNotEmpty == true ||
        snapshot.sourceUrl?.trim().isNotEmpty == true ||
        snapshot.queueEntryId?.trim().isNotEmpty == true;
    if (!hasIdentity) {
      return true;
    }
    if (!_snapshotBelongsToTrack(snapshot, track)) {
      return false;
    }
    final actualQueueEntryId = snapshot.queueEntryId?.trim();
    return expectedQueueEntryId == null ||
        actualQueueEntryId == null ||
        actualQueueEntryId.isEmpty ||
        actualQueueEntryId == expectedQueueEntryId;
  }

  bool _shouldRefreshRemoteFailure(PlayerSnapshot snapshot) {
    return _shouldRefreshRemoteErrorMessage(snapshot.errorMessage);
  }

  bool _shouldRefreshRemoteError(Object error) {
    return RemotePlaybackFailureClassifier.shouldRefresh(error);
  }

  bool _isRemoteCancellationError(Object error) {
    return RemotePlaybackFailureClassifier.isCancellation(error);
  }

  bool _isRemoteCancellationMessage(String? rawMessage) {
    return RemotePlaybackFailureClassifier.isCancellationMessage(rawMessage);
  }

  bool _shouldRecoverRemoteError(TrackInfo track, Object error) {
    return RemotePlaybackFailureClassifier.shouldRecover(track, error);
  }

  bool _isPrimaryInnerTubeStream(TrackInfo track) {
    return RemotePlaybackFailureClassifier.isPrimaryInnerTubeStream(track);
  }

  AudioStreamSource _streamSourceFor(TrackInfo track) {
    if (track.streamSource == AudioStreamSource.jioSaavn.name) {
      return AudioStreamSource.jioSaavn;
    }
    if (track.streamSource == AudioStreamSource.hiFi.name) {
      return AudioStreamSource.hiFi;
    }
    if (track.streamSource == AudioStreamSource.soundCloud.name) {
      return AudioStreamSource.soundCloud;
    }
    return track.streamSource == AudioStreamSource.innerTubeFallback.name
        ? AudioStreamSource.innerTubeFallback
        : AudioStreamSource.innerTube;
  }

  bool _isFallbackInnerTubeStream(TrackInfo track) {
    return RemotePlaybackFailureClassifier.isFallbackInnerTubeStream(track);
  }

  bool _shouldRefreshRemoteErrorMessage(String? rawMessage) {
    return RemotePlaybackFailureClassifier.shouldRefreshMessage(rawMessage);
  }

  bool _isNativeRemoteQueueSnapshot(PlayerSnapshot snapshot) {
    if (!snapshot.isRemote ||
        _ctrlRef.read(playerServiceProvider) is! NativeRemoteQueuePlayer) {
      return false;
    }
    final queueEntryId = snapshot.queueEntryId;
    if (queueEntryId == null || queueEntryId.isEmpty) {
      return false;
    }
    final pending = _pendingRemoteSnapshot;
    if (pending != null && pending.queueEntryId != queueEntryId) {
      final current = _playingRemoteTrack;
      final recoveryInFlight = _isRemoteRecoveryInFlight(
        _playRequestId,
        pending.queueEntryId,
      );
      final retryInFlight =
          current != null &&
          _isRemoteRetryInFlight(current, _playRequestId, pending.queueEntryId);
      if (!recoveryInFlight && !retryInFlight) {
        return false;
      }
    }
    if (_isCurrentRemoteQueueEntry(queueEntryId)) return true;
    for (var index = 0; index < _queue.length; index++) {
      if (_queue[index].remote != null &&
          _remoteQueueEntryId(index) == queueEntryId) {
        return true;
      }
    }
    return false;
  }

  bool _isCrossfadeRemoteQueueSnapshot(PlayerSnapshot snapshot) {
    final service = _ctrlRef.read(playerServiceProvider);
    if (!snapshot.isRemote ||
        snapshot.status != PlayerStatus.playing ||
        service is! CrossfadeCapablePlayer) {
      return false;
    }
    final queueEntryId = snapshot.queueEntryId;
    if (queueEntryId == null || queueEntryId.isEmpty) {
      return false;
    }
    final pending = _pendingRemoteSnapshot;
    if (pending != null && pending.queueEntryId != queueEntryId) {
      final current = _playingRemoteTrack;
      final recoveryInFlight = _isRemoteRecoveryInFlight(
        _playRequestId,
        pending.queueEntryId,
      );
      final retryInFlight =
          current != null &&
          _isRemoteRetryInFlight(current, _playRequestId, pending.queueEntryId);
      if (!recoveryInFlight && !retryInFlight) {
        return false;
      }
    }
    if (_isCurrentRemoteQueueEntry(queueEntryId)) return true;
    for (var index = 0; index < _queue.length; index++) {
      if (_queue[index].remote != null &&
          _remoteQueueEntryId(index) == queueEntryId) {
        return true;
      }
    }
    return false;
  }

  bool _isStaleRemoteSnapshot(PlayerSnapshot snapshot) {
    final current = _playingRemoteTrack;
    if (current == null) {
      return false;
    }
    if (_isCachedRemoteSnapshot(snapshot, current)) {
      return false;
    }
    final expectedTrackId = current.id.isEmpty ? current.url : current.id;
    final snapshotTrackId = snapshot.trackId?.trim();
    if (snapshotTrackId != null &&
        snapshotTrackId.isNotEmpty &&
        snapshotTrackId == expectedTrackId) {
      return false;
    }
    final sourceUrl = snapshot.sourceUrl?.trim();
    if (sourceUrl != null && sourceUrl.isNotEmpty) {
      return snapshot.isRemote && sourceUrl != current.url;
    }
    return snapshotTrackId != null &&
        snapshotTrackId.isNotEmpty &&
        snapshotTrackId != expectedTrackId;
  }

  Future<void> _recoverRemoteFailure(
    TrackInfo track,
    int requestId, {
    required Duration resumePosition,
    required String? expectedQueueEntryId,
    AudioResolutionMode mode = AudioResolutionMode.primaryThenFallback,
  }) async {
    if (!_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
      return;
    }
    _awaitingPlayback = true;
    _watchPlaybackRecovery();
    final pendingSnapshot = _remoteLoadingSnapshot(track);
    _pendingRemoteSnapshot = pendingSnapshot;
    _ctrlState = AsyncData(pendingSnapshot);
    try {
      if (mode == AudioResolutionMode.primaryThenFallback) {
        await _runCompleteRemotePlaybackRetryCycle(
          track,
          requestId,
          resumePosition: resumePosition,
          expectedQueueEntryId: expectedQueueEntryId,
        );
      } else {
        await _refreshAndReplayRemote(
          track,
          requestId,
          resumePosition: resumePosition,
          expectedQueueEntryId: expectedQueueEntryId,
          mode: mode,
        );
      }
    } catch (error, stackTrace) {
      await _retryOrPublishTerminalRemoteFailure(
        track,
        requestId,
        resumePosition: resumePosition,
        expectedQueueEntryId: expectedQueueEntryId,
        initialError: error,
        initialStackTrace: stackTrace,
      );
    } finally {
      _clearRemoteRecoveryInFlight(requestId, expectedQueueEntryId);
    }
  }

  Future<void> _refreshAndReplayRemote(
    TrackInfo track,
    int requestId, {
    Duration resumePosition = Duration.zero,
    required String? expectedQueueEntryId,
    AudioResolutionMode mode = AudioResolutionMode.primaryThenFallback,
    void Function(TrackInfo track)? onResolved,
  }) async {
    if (!_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
      return;
    }
    final refreshed = await _resolveRemoteTrack(
      track,
      forceRefresh: true,
      allowStaleStreamFallback: false,
      mode: mode,
      shouldContinue: () =>
          _isCurrentRemoteSelection(track, requestId, expectedQueueEntryId),
      onResolverFailure: (source, error) {
        _showRemoteFallbackNotice(
          source,
          error,
          track,
          requestId,
          expectedQueueEntryId,
        );
      },
    );
    if (!_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
      return;
    }

    onResolved?.call(refreshed);
    _replaceCurrentRemoteTrack(refreshed);
    _remotePrefetch.invalidate();
    final service = _ctrlRef.read(playerServiceProvider);
    final loadAttemptId = _beginRemoteLoadAttempt();
    try {
      if (service is NativeRemoteQueuePlayer) {
        await (service as NativeRemoteQueuePlayer).playRemoteSource(
          _networkRemotePlaybackSource(refreshed),
        );
      } else {
        await service.playRemote(refreshed);
      }
      if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
          !_isCurrentRemoteSelection(
            refreshed,
            requestId,
            expectedQueueEntryId,
          )) {
        return;
      }
      final loadedSnapshot = service.currentSnapshot;
      if (loadedSnapshot.status == PlayerStatus.failed &&
          _snapshotBelongsToTrack(loadedSnapshot, refreshed)) {
        throw PlayerException(
          loadedSnapshot.errorMessage ?? 'Remote playback failed.',
          code: 'transient_remote_playback',
        );
      }
    } catch (_) {
      if (_wasRemoteLoadFailureHandled(loadAttemptId)) {
        return;
      }
      rethrow;
    } finally {
      _finishRemoteLoadAttempt(loadAttemptId);
    }
    if (!_isCurrentRemoteSelection(
      refreshed,
      requestId,
      expectedQueueEntryId,
    )) {
      return;
    }
    unawaited(_warmUpcomingRemoteTracks(requestId));
    if (resumePosition > Duration.zero) {
      final duration = refreshed.duration;
      final safeResumePosition = duration != null && resumePosition >= duration
          ? Duration(
              microseconds: math.max(
                0,
                duration.inMicroseconds -
                    const Duration(seconds: 1).inMicroseconds,
              ),
            )
          : resumePosition;
      await service.seek(safeResumePosition);
    }
    _clearPendingRemoteSnapshot(requestId);
  }

  Future<void> _retryOrPublishTerminalRemoteFailure(
    TrackInfo track,
    int requestId, {
    Duration resumePosition = Duration.zero,
    required String? expectedQueueEntryId,
    required Object initialError,
    required StackTrace initialStackTrace,
  }) {
    final key = _remoteRetryKey(track, requestId, expectedQueueEntryId);
    return _remoteRetry.run(
      key: key,
      initialError: initialError,
      initialStackTrace: initialStackTrace,
      isCurrent: () =>
          _isCurrentRemoteSelection(track, requestId, expectedQueueEntryId),
      isCancellation: _isRemoteCancellationError,
      shouldRetry: _shouldRefreshRemoteError,
      delay: _ctrlRef.read(remotePlaybackRetryDelayProvider),
      onAttempt: (attempt, total) => _showRemoteRetryNotice(
        track,
        requestId,
        expectedQueueEntryId,
        attempt,
        total,
      ),
      runCycle: () => _runCompleteRemotePlaybackRetryCycle(
        track,
        requestId,
        resumePosition: resumePosition,
        expectedQueueEntryId: expectedQueueEntryId,
      ),
      onCancelled: () =>
          _clearCancelledRemoteRetryNotice(requestId, expectedQueueEntryId),
      onTerminal: (error, stackTrace) {
        if (!_isCurrentRemoteSelection(
          track,
          requestId,
          expectedQueueEntryId,
        )) {
          return;
        }
        _updateTerminalPlaybackIntent();
        _remotePrefetch.invalidate();
        final failedSnapshot = _remoteTerminalSnapshot(
          track,
          expectedQueueEntryId: expectedQueueEntryId,
          error: error,
        ).copyWith(playWhenReady: _playWhenReady);
        _clearRemoteFallbackNotice();
        _pendingRemoteSnapshot = null;
        _markRemoteTerminalFailure(track, requestId, expectedQueueEntryId);
        final errorState = AsyncError<PlayerSnapshot>(error, stackTrace);
        // Retain the last snapshot so LIVE can identify and skip the failed
        // logical item while the provider still exposes the terminal error.
        // ignore: invalid_use_of_internal_member
        _ctrlState = errorState.copyWithPrevious(AsyncData(failedSnapshot));
        _scheduleLiveAdvanceAfterTerminalRemoteFailure(
          track,
          requestId,
          expectedQueueEntryId,
        );
      },
      onStale: () =>
          _clearCancelledRemoteRetryNotice(requestId, expectedQueueEntryId),
    );
  }

  PlayerSnapshot _remoteTerminalSnapshot(
    TrackInfo attemptedTrack, {
    required String? expectedQueueEntryId,
    required Object error,
  }) {
    final track = _playingRemoteTrack ?? attemptedTrack;
    final serviceSnapshot = _ctrlRef.read(playerServiceProvider).currentSnapshot;
    final serviceBelongsToTrack =
        _snapshotBelongsToTrack(serviceSnapshot, track) ||
        _isCachedRemoteSnapshot(serviceSnapshot, track);
    final pending = _pendingRemoteSnapshot;
    final position = serviceBelongsToTrack
        ? serviceSnapshot.position
        : pending?.position ?? Duration.zero;
    final duration =
        track.duration ??
        (serviceBelongsToTrack ? serviceSnapshot.duration : pending?.duration);
    final message = readableAudioStreamError(error).trim();
    return PlayerSnapshot(
      status: PlayerStatus.failed,
      playWhenReady: false,
      title: track.title,
      artist: track.artist,
      album: track.album,
      trackId: track.id.isEmpty ? track.url : track.id,
      queueEntryId: expectedQueueEntryId ?? _currentRemoteQueueEntryId,
      sourceUrl: track.url,
      thumbnailUrl: _stableRemoteThumbnail(
        track,
        serviceBelongsToTrack
            ? serviceSnapshot.thumbnailUrl
            : pending?.thumbnailUrl,
      ),
      position: position,
      duration: duration,
      volume: serviceSnapshot.volume,
      errorMessage: message.isEmpty ? error.toString() : message,
      isRemote: true,
      shuffleEnabled: _shuffleEnabled,
      repeatMode: _repeatMode,
    );
  }

  Future<void> _runCompleteRemotePlaybackRetryCycle(
    TrackInfo track,
    int requestId, {
    required Duration resumePosition,
    required String? expectedQueueEntryId,
  }) async {
    TrackInfo? resolvedTrack;
    try {
      await _refreshAndReplayRemote(
        track,
        requestId,
        resumePosition: resumePosition,
        expectedQueueEntryId: expectedQueueEntryId,
        mode: AudioResolutionMode.primaryThenFallback,
        onResolved: (value) => resolvedTrack = value,
      );
      return;
    } catch (error, stackTrace) {
      if (!_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
        return;
      }
      final rejectedTrack = resolvedTrack;
      if (rejectedTrack == null ||
          !_isPrimaryInnerTubeStream(rejectedTrack) ||
          !_shouldRecoverRemoteError(rejectedTrack, error)) {
        Error.throwWithStackTrace(error, stackTrace);
      }

      _showRemoteFallbackNotice(
        _streamSourceFor(rejectedTrack),
        error,
        track,
        requestId,
        expectedQueueEntryId,
      );
      await _refreshAndReplayRemote(
        rejectedTrack,
        requestId,
        resumePosition: resumePosition,
        expectedQueueEntryId: expectedQueueEntryId,
        mode: AudioResolutionMode.fallbackOnly,
      );
    }
  }

  void _showRemoteRetryNotice(
    TrackInfo track,
    int requestId,
    String? expectedQueueEntryId,
    int attempt,
    int total,
  ) {
    if (!_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
      return;
    }
    final message =
        'Conexión inestable. Reintentando $attempt/'
        '$total…';
    _remoteRetry.setNotice(requestId, message);
    _awaitingPlayback = true;
    _watchPlaybackRecovery();
    final pending = _remoteLoadingSnapshot(track);
    _pendingRemoteSnapshot = pending;
    _ctrlState = AsyncData(pending);
  }

  void _clearCancelledRemoteRetryNotice(
    int requestId,
    String? expectedQueueEntryId,
  ) {
    final pending = _pendingRemoteSnapshot;
    if (pending?.queueEntryId != expectedQueueEntryId ||
        !_isCurrentPlayRequest(requestId)) {
      return;
    }
    _pendingRemoteSnapshot = null;
    _clearRemoteFallbackNotice(requestId);
    if (!_disposed) {
      _ctrlState = AsyncData(
        _decorateSnapshot(_ctrlRef.read(playerServiceProvider).currentSnapshot),
      );
    }
  }

  void _scheduleLiveAdvanceAfterTerminalRemoteFailure(
    TrackInfo track,
    int requestId,
    String? expectedQueueEntryId,
  ) {
    if (_activeRemoteQueueSourceId != PlayerController.liveQueueSourceId ||
        _liveTerminalAdvanceScheduledRequestId == requestId ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length ||
        !_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
      return;
    }
    final failedIndex = _queueIndex;
    final navigationGeneration = _queueNavigationGeneration;
    _liveTerminalAdvanceScheduledRequestId = requestId;

    unawaited(
      Future<void>(() async {
        if (_liveTerminalAdvanceScheduledRequestId != requestId ||
            navigationGeneration != _queueNavigationGeneration ||
            _activeRemoteQueueSourceId != PlayerController.liveQueueSourceId ||
            _queueIndex != failedIndex ||
            !_isCurrentRemoteSelection(
              track,
              requestId,
              expectedQueueEntryId,
            )) {
          return;
        }
        if (failedIndex + 1 >= _queue.length) {
          await _finishLiveQueue();
        } else {
          await playQueueIndex(failedIndex + 1);
        }
      }).catchError((Object error, StackTrace stackTrace) {
        debugPrint(
          '[PlayerController] LIVE queue could not advance after a terminal '
          'remote failure: $error\n$stackTrace',
        );
      }),
    );
  }

  bool _isCurrentRemoteSelection(
    TrackInfo track,
    int requestId,
    String? expectedQueueEntryId,
  ) {
    if (!_isCurrentPlayRequest(requestId) ||
        (expectedQueueEntryId != null &&
            _currentRemoteQueueEntryId != expectedQueueEntryId)) {
      return false;
    }
    final current = _playingRemoteTrack;
    return current != null &&
        (_remoteTrackIdentity(current) == _remoteTrackIdentity(track) ||
            _sameLogicalRemoteTrack(current, track));
  }

  void _replaceCurrentRemoteTrack(TrackInfo track) {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) {
      return;
    }
    final current = _queue[_queueIndex].remote;
    if (current == null ||
        (current.url != track.url &&
            !_sameLogicalRemoteTrack(current, track))) {
      return;
    }
    final next = List<_QueueItem>.of(_queue);
    next[_queueIndex] = next[_queueIndex].withRemoteTrack(
      _preserveCatalogMetadata(current, track),
    );
    _queue = List.unmodifiable(next);
    _publishPlaybackQueue();
  }

  TrackInfo _preserveCatalogMetadata(TrackInfo current, TrackInfo replacement) {
    if (!_sameLogicalRemoteTrack(current, replacement) ||
        current.metadataSource != TrackMetadataSource.youtubeMusic ||
        replacement.metadataSource == TrackMetadataSource.youtubeMusic) {
      return replacement;
    }
    return replacement.copyWith(
      title: current.title,
      artist: current.artist,
      thumbnailUrl: current.thumbnailUrl,
      catalogThumbnailUrl: current.catalogThumbnailUrl,
      duration: current.duration,
      album: current.album,
      albumBrowseId: current.albumBrowseId,
      viewCount: current.viewCount,
      artists: current.artists,
      artistBrowseIds: current.artistBrowseIds,
      metadataSource: current.metadataSource,
    );
  }

  Future<TrackInfo> _resolveRemoteTrack(
    TrackInfo track, {
    bool forceRefresh = false,
    bool allowStaleStreamFallback = true,
    bool checkLocalDownload = true,
    AudioResolutionMode mode = AudioResolutionMode.primaryThenFallback,
    AudioResolverFailureCallback? onResolverFailure,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    if (!forceRefresh &&
        checkLocalDownload &&
        _ctrlRef.read(playerServiceProvider) is AudioSourceUpgradePlayer) {
      final downloaded = await _usableDownloadedAudioTrack(track);
      if (downloaded != null) return downloaded;
    }
    if (track.streamUrl != null &&
        track.streamUrl!.startsWith('https://') &&
        (track.streamSource == 'hires_radio' ||
            track.streamSource == 'archive_flac')) {
      return track;
    }
    if (!forceRefresh &&
        !AppPlatform.isMobile &&
        track.streamUrl != null &&
        track.thumbnailUrl != null) {
      return track;
    }

    return _ctrlRef
        .read(remoteTrackResolverProvider)
        .resolve(
          track,
          forceRefresh: forceRefresh,
          allowStaleStreamFallback: allowStaleStreamFallback,
          mode: mode,
          onResolverFailure: onResolverFailure,
          shouldContinue: shouldContinue,
        );
  }

  Future<RemotePlaybackSource?> _cachedRemotePlaybackSource(
    TrackInfo track, {
    int? queueIndex,
  }) {
    return RemotePlaybackSourceFactory.cachedSource(
      track: track,
      cachedFile: _ctrlRef.read(remotePlaybackCacheProvider).cachedFile,
      queueEntryId: _remoteQueueEntryId(queueIndex ?? _queueIndex),
      isOnlyLogicalQueueItem: _queue.length == 1,
    );
  }

  RemotePlaybackSource _networkRemotePlaybackSource(
    TrackInfo track, {
    int? queueIndex,
  }) {
    return RemotePlaybackSourceFactory.network(
      track: track,
      queueEntryId: _remoteQueueEntryId(queueIndex ?? _queueIndex),
      isOnlyLogicalQueueItem: _queue.length == 1,
    );
  }

  String _remoteQueueEntryId(int index) {
    return _remoteQueueEntries.entryIdAt(_queue, index);
  }

  String? get _currentRemoteQueueEntryId {
    return _queueIndex < 0 ? null : _remoteQueueEntryId(_queueIndex);
  }

  bool _isCurrentRemoteQueueEntry(String queueEntryId) =>
      _queueIndex >= 0 &&
      _queueIndex < _queue.length &&
      _queue[_queueIndex].remote != null &&
      _remoteQueueEntryId(_queueIndex) == queueEntryId;

  Future<LocalTrack?> _cachedRemoteTrack(TrackInfo track) {
    return RemotePlaybackSourceFactory.cachedLocal(
      track: track,
      cachedFile: _ctrlRef.read(remotePlaybackCacheProvider).cachedFile,
    );
  }
}

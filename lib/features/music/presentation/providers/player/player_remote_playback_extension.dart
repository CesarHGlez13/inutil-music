part of '../music_providers.dart';

extension _PlayerRemotePlaybackExtension on PlayerController {
  Future<bool> _interceptListeningRoomGuestTrack({
    required String? queueSourceId,
    TrackInfo? remoteTrack,
    LocalTrack? localTrack,
  }) async {
    final roomService = _ctrlRef.read(listeningRoomServiceProvider);
    if (!roomService.isInRoom || roomService.isHost) {
      return false;
    }
    if (queueSourceId != null && queueSourceId.startsWith('listening-room:')) {
      return false;
    }
    final spanish = _ctrlRef.read(appStringsProvider).language != 'en';
    final roomTrack = remoteTrack != null
        ? ListeningRoomTrack.fromTrackInfo(remoteTrack)
        : (localTrack != null
              ? listeningRoomTrackFromLocalTrack(localTrack)
              : null);
    final outcome = await interceptListeningRoomGuestTrackSelection(
      service: roomService,
      queueSourceId: queueSourceId,
      track: roomTrack,
      spanish: spanish,
    );
    if (outcome.result ==
        ListeningRoomGuestInterceptResult.allowLocalPlayback) {
      return false;
    }
    if (outcome.message != null) {
      _ctrlRef
          .read(listeningRoomGuestNoticeProvider.notifier)
          .show(outcome.message!, isError: outcome.isError);
    }
    return true;
  }

  bool _ensurePlaybackAuthorized({required bool online}) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return true;
    }
    final auth = InutilAuthService.instance;
    final guard = InutixSecurityGuard.instance;
    final allowed =
        guard.verifyPlaybackAccess(online: online) &&
        (online ? auth.canStreamOnline : auth.canPlay);
    if (allowed) return true;
    final reason = guard.isAppTampered
        ? guard.tamperUserMessage
        : (auth.blockedReason.isNotEmpty
              ? auth.blockedReason
              : 'Licencia requerida para reproducir.');
    debugPrint('PlayerController: playback blocked ($reason)');
    unawaited(auth.refreshCurrentUserProfile());
    final current = _ctrlState.asData?.value;
    if (current != null) {
      _ctrlState = AsyncData(
        current.copyWith(
          status: PlayerStatus.failed,
          playWhenReady: false,
          errorMessage: reason,
        ),
      );
    }
    return false;
  }

  Future<void> _startRemoteQueue(
    TrackInfo track, {
    List<TrackInfo>? queue,
    String? queueSourceId,
    int? initialQueueIndex,
    bool allowAutoplayRadio = true,
    Duration? initialPosition,
  }) async {
    if (_needsListeningRoomGuestIntercept(queueSourceId) &&
        await _interceptListeningRoomGuestTrack(
          queueSourceId: queueSourceId,
          remoteTrack: track,
        )) {
      return;
    }
    if (!_ensurePlaybackAuthorized(online: true)) return;
    _prepareQueueSourceTransition(queueSourceId);
    _resetQueueNavigation();
    _clearRecommendationQueueExtension();
    final previousRemoteTrack = _playingRemoteTrack;
    _remotePrefetch.invalidate();
    _remoteQueueEntries.beginGeneration();
    _useNativeLocalQueue = true;
    _activeLocalQueueSourceId = null;
    final normalizedQueue = queue == null || queue.isEmpty
        ? <TrackInfo>[track]
        : List<TrackInfo>.of(queue);
    _queueIndex = normalizedQueue.indexWhere(
      (item) =>
          item.url == track.url || (track.id.isNotEmpty && item.id == track.id),
    );
    if (initialQueueIndex != null &&
        initialQueueIndex >= 0 &&
        initialQueueIndex < normalizedQueue.length &&
        _sameLogicalRemoteTrack(normalizedQueue[initialQueueIndex], track)) {
      _queueIndex = initialQueueIndex;
    }
    if (_queueIndex < 0) {
      normalizedQueue.insert(0, track);
      _queueIndex = 0;
    }
    _queue = List<_QueueItem>.unmodifiable(
      normalizedQueue.map(_remoteQueueEntries.newRemoteItem),
    );
    final activeTrack = _queue[_queueIndex].remote ?? track;
    final candidateSourceId = (queueSourceId?.trim().isNotEmpty ?? false)
        ? queueSourceId!.trim()
        : (allowAutoplayRadio && !isLiveQueueActive
              ? 'auto-radio:${activeTrack.id.isNotEmpty ? activeTrack.id : activeTrack.url}'
              : null);
    _previousRemoteTrackForCache = previousRemoteTrack;
    final configuredAutoRadio = _configureDefaultRemoteRadioExtension(
      sourceId: candidateSourceId,
      activeTrack: activeTrack,
      normalizedQueue: normalizedQueue,
      allowAutoplayRadio: allowAutoplayRadio,
    );
    _activeRemoteQueueSourceId = configuredAutoRadio
        ? candidateSourceId
        : queueSourceId;
    _resetShuffleHistory();
    _publishPlaybackQueue();

    // Spotify Connect: si este equipo actúa como mando remoto (o tiene activo
    // "Reproducir siempre en la PC" en móvil), enviamos la canción + cola
    // DIRECTAMENTE al altavoz remoto sin iniciar audio local (cero micro-audio
    // local y funciona aunque la PC estuviera pausada).
    final sync = InutilPlaybackSyncService.instance;
    final shouldSendDirectlyToRemote =
        !sync.isPlaybackRouteSuppressed &&
        (!sync.isCurrentDeviceActive ||
            (!InutilPlaybackSyncService.isDesktopHost &&
                sync.autoPlayOnPc &&
                sync.hasConnectTarget));
    if (shouldSendDirectlyToRemote) {
      final exported = exportCompactRemoteQueue();
      final routed = await sync.playTrackOnPeer(
        trackId: activeTrack.id,
        title: activeTrack.title,
        artist: activeTrack.artist,
        album: activeTrack.album,
        thumbnailUrl: activeTrack.thumbnailUrl,
        positionMs: initialPosition?.inMilliseconds ?? 0,
        durationMs: activeTrack.duration?.inMilliseconds ?? 0,
        queue: exported.items,
        queueIndex: exported.index,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode.name,
      );
      if (routed) {
        final current =
            _ctrlState.value ?? _ctrlRef.read(playerServiceProvider).currentSnapshot;
        _ctrlState = AsyncData(
          current.copyWith(
            trackId: activeTrack.id,
            title: activeTrack.title,
            artist: activeTrack.artist,
            album: activeTrack.album,
            thumbnailUrl: activeTrack.thumbnailUrl,
            sourceUrl: activeTrack.url,
            status: PlayerStatus.playing,
            playWhenReady: true,
            position: initialPosition ?? Duration.zero,
            duration: activeTrack.duration,
            isRemote: true,
          ),
        );
        return;
      }
    }

    await _playRemoteTrack(activeTrack, initialPosition: initialPosition);
    // For single-track entry points (Voice/Hum, Shared links, Singles, Echo
    // Memory, Track Versions, etc.), warm the related radio right away so Next
    // and Shuffle never hit a 1-song dead end. For multi-track albums/playlists,
    // wait until the user reaches the end (Spotify Autoplay / Apple Infinity).
    if (configuredAutoRadio && normalizedQueue.length <= 1) {
      unawaited(_maybeExtendRecommendationQueue());
    }
  }

  bool _configureDefaultRemoteRadioExtension({
    required String? sourceId,
    required TrackInfo activeTrack,
    required List<TrackInfo> normalizedQueue,
    required bool allowAutoplayRadio,
  }) {
    if (!allowAutoplayRadio ||
        sourceId == null ||
        sourceId.isEmpty ||
        isLiveQueueActive ||
        sourceId.startsWith('tiktok-live') ||
        sourceId.startsWith('listening-room:')) {
      return false;
    }
    final algorithmControl = _ctrlRef
        .read(settingsControllerProvider)
        .asData
        ?.value
        .algorithmControl;
    if (algorithmControl?.algorithmDisabled == true) {
      return false;
    }
    final service = _ctrlRef.read(youtubeMusicSearchProvider);
    if (service is! YouTubeMusicRelated) {
      return false;
    }
    // Keep unit tests deterministic: never make live network radio requests
    // using the default production InnerTubeSearchService during flutter test.
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        service is InnerTubeSearchService) {
      return false;
    }
    final initialItems = normalizedQueue
        .map((t) => RecommendationPlaybackItem(track: t))
        .toList(growable: false);
    final seedTrack = normalizedQueue.length <= 1
        ? activeTrack
        : normalizedQueue.last;
    final seedVideoId =
        relatedRadioVideoId(RecommendationPlaybackItem(track: seedTrack)) ??
        relatedRadioVideoId(RecommendationPlaybackItem(track: activeTrack));
    final extender = seedVideoId != null
        ? buildRelatedRadioQueueExtender(
            related: service as YouTubeMusicRelated,
            seedVideoId: seedVideoId,
            initialQueue: initialItems,
          )
        : buildMetadataRelatedRadioQueueExtender(
            search: service,
            related: service as YouTubeMusicRelated,
            selected: RecommendationPlaybackItem(track: activeTrack),
            initialQueue: initialItems,
          );
    _recommendationExtension.configure(
      sourceId: sourceId,
      extender: extender,
    );
    return true;
  }

  _QueueItem _newCatalogQueueItem(CatalogPlaybackItem item) {
    final queueItem = PlayerController._catalogQueueItem(item);
    final remote = queueItem.remote;
    if (remote == null) {
      return queueItem;
    }
    final assigned = _remoteQueueEntries.newRemoteItem(remote);
    return queueItem.withRemoteQueueEntryId(assigned.remoteQueueEntryId!);
  }

  void _clearRecommendationQueueExtension() {
    _recommendationExtension.clear();
  }

  Future<bool> _maybeExtendRecommendationQueue({bool atQueueEnd = false}) {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) {
      return Future<bool>.value(false);
    }
    final algorithmControl = _ctrlRef
        .read(settingsControllerProvider)
        .asData
        ?.value
        .algorithmControl;
    if (algorithmControl?.algorithmDisabled == true) {
      return Future<bool>.value(false);
    }
    final sourceId = _recommendationExtension.sourceId;
    final remaining = _shuffleEnabled
        ? _queue.length - _shufflePlayedIndices.length
        : _queue.length - _queueIndex - 1;
    return _recommendationExtension.maybeExtend(
      sourceIsActive:
          sourceId != null &&
          (_activeLocalQueueSourceId == sourceId ||
              _activeRemoteQueueSourceId == sourceId),
      atQueueEnd: atQueueEnd,
      remaining: remaining,
      threshold: PlayerController._recommendationQueueExtensionThreshold,
      currentLength: () => _queue.length,
      isDisposed: () => _disposed,
      synchronize: syncRecommendationQueueSource,
      onError: (error) {
        // Related radio is optional. Preserve the visible, playable shelf.
        debugPrint('Recommendation queue extension failed: $error');
      },
    );
  }

  Future<bool> _syncLogicalQueueSource(
    String sourceId,
    List<_QueueItem> candidates,
  ) async {
    if ((_activeLocalQueueSourceId != sourceId &&
            _activeRemoteQueueSourceId != sourceId) ||
        candidates.isEmpty ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return false;
    }

    final current = _queue[_queueIndex];
    final previouslyPlayed = [
      for (final index in _shufflePlayedIndices)
        if (index >= 0 && index < _queue.length) _queue[index],
    ];
    final previousPlan = [
      for (final index in _shufflePlan)
        if (index >= 0 && index < _queue.length) _queue[index],
    ];
    final nextQueue = _remoteQueueEntries
        .reconcile(candidates, previousQueue: _queue)
        .toList();
    var nextIndex = nextQueue.indexWhere(
      (candidate) => _sameQueueItem(candidate, current),
    );
    if (nextIndex < 0 && _logicalEntryId(current) == null) {
      final occurrence = _queue
          .take(_queueIndex + 1)
          .where((item) => _sameQueueRepresentation(item, current))
          .length;
      var candidateOccurrence = 0;
      for (var index = 0; index < nextQueue.length; index++) {
        if (!_sameQueueRepresentation(nextQueue[index], current)) {
          continue;
        }
        candidateOccurrence++;
        if (candidateOccurrence == occurrence) {
          nextIndex = index;
          break;
        }
      }
    }
    if (nextIndex < 0) {
      return false;
    }
    final currentRemote = current.remote;
    if (currentRemote != null && nextQueue[nextIndex].remote != null) {
      nextQueue[nextIndex] = nextQueue[nextIndex]
          .withRemoteQueueEntryId(
            current.remoteQueueEntryId ?? _remoteQueueEntryId(_queueIndex),
          )
          .withRemoteTrack(currentRemote);
    }

    if (_isAutoplayRadioSourceId(sourceId) && nextIndex + 1 < nextQueue.length) {
      final prefix = nextQueue.sublist(0, nextIndex + 1);
      final filteredUpcoming = _sessionSkipFeedback.filterUpcomingCandidates(
        nextQueue.sublist(nextIndex + 1),
        titleOf: (item) => item.remote?.title ?? item.local?.title ?? '',
        artistOf: (item) => item.remote?.artist ?? item.local?.artist ?? '',
      );
      nextQueue
        ..clear()
        ..addAll(prefix)
        ..addAll(filteredUpcoming);
    }

    _queue = List<_QueueItem>.unmodifiable(nextQueue);
    _queueIndex = nextIndex;
    _activeLocalQueueSourceId = sourceId;
    _activeRemoteQueueSourceId = sourceId;
    if (_shuffleEnabled) {
      final restoredPlayed = <int>{};
      for (final played in previouslyPlayed) {
        final index = nextQueue.indexWhere(
          (candidate) => _sameQueueItem(candidate, played),
        );
        if (index >= 0) {
          restoredPlayed.add(index);
        }
      }
      final restoredPlan = <int>[];
      for (final planned in previousPlan) {
        final index = nextQueue.indexWhere(
          (candidate) => _sameQueueItem(candidate, planned),
        );
        if (index >= 0 &&
            index != _queueIndex &&
            !restoredPlayed.contains(index) &&
            !restoredPlan.contains(index)) {
          restoredPlan.add(index);
        }
      }
      _queueNavigation.restoreShuffleState(
        playedIndices: restoredPlayed,
        plan: restoredPlan,
      );
      _markCurrentQueueIndexPlayed();
      _ensureShufflePlan();
    } else {
      _resetShuffleHistory();
    }
    _publishPlaybackQueue();
    if (_queue[_queueIndex].remote != null) {
      _remotePrefetch.invalidate();
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    } else {
      unawaited(_stageLocalCrossfade());
    }
    return true;
  }

  _QueueItem _newRecommendationQueueItem(RecommendationPlaybackItem item) {
    final queueItem = PlayerController._recommendationQueueItem(item);
    final remote = queueItem.remote;
    if (remote == null) {
      return queueItem;
    }
    final assigned = _remoteQueueEntries.newRemoteItem(remote);
    return queueItem.withRemoteQueueEntryId(assigned.remoteQueueEntryId!);
  }

  bool _sameRecommendationPlaybackItem(
    RecommendationPlaybackItem left,
    RecommendationPlaybackItem right,
  ) {
    final leftLocal = left.localTrack;
    final rightLocal = right.localTrack;
    final leftEntryId = left.logicalEntryId?.trim();
    final rightEntryId = right.logicalEntryId?.trim();
    if (leftEntryId != null || rightEntryId != null) {
      return leftEntryId != null && leftEntryId == rightEntryId;
    }
    if (leftLocal != null || rightLocal != null) {
      return leftLocal?.id == rightLocal?.id &&
          leftLocal != null &&
          rightLocal != null;
    }
    return _sameLogicalRemoteTrack(left.track, right.track);
  }

  String? _logicalEntryId(_QueueItem item) {
    final value = item.logicalEntryId?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  bool _sameQueueRepresentation(_QueueItem left, _QueueItem right) {
    final leftLocal = left.local;
    final rightLocal = right.local;
    if (leftLocal != null &&
        rightLocal != null &&
        leftLocal.id == rightLocal.id) {
      return true;
    }
    final leftRemote = left.remote;
    final rightRemote = right.remote;
    return leftRemote != null &&
        rightRemote != null &&
        _sameLogicalRemoteTrack(leftRemote, rightRemote);
  }

  bool _sameQueueItem(_QueueItem left, _QueueItem right) {
    final leftEntryId = _logicalEntryId(left);
    final rightEntryId = _logicalEntryId(right);
    if (leftEntryId != null || rightEntryId != null) {
      return leftEntryId != null && leftEntryId == rightEntryId;
    }
    return _sameQueueRepresentation(left, right);
  }

  Future<void> _playRemoteTrack(
    TrackInfo track, {
    bool automaticTransition = false,
    Duration? initialPosition,
  }) async {
    final effectiveInitialPosition =
        (initialPosition != null && initialPosition > Duration.zero)
        ? initialPosition
        : null;
    void armInitialOffset(PlayerService service) {
      if (service case final InitialPositionPlayer initialPlayer) {
        initialPlayer.armInitialPosition(effectiveInitialPosition);
      }
    }
    if (track.streamSource == AudioStreamSource.jioSaavn.name) {
      track = track.withoutAudioTransport();
      _replaceCurrentRemoteTrack(track);
    }
    final wasRemotePlayback = _activePlaybackIsRemote;
    _activePlaybackIsRemote = true;
    _explicitlyStopped = false;
    _remotePrefetch.invalidate();
    _invalidateCrossfadePreparations();
    final requestId = ++_playRequestId;
    _requestPlayback();
    _changingLocalTrackRequestId = null;
    _remoteRetry.resetForSelection();
    // Selección nueva del usuario: esa canción aún no se terminó en el altavoz,
    // así que vuelve a poder disparar el avance automático al acabar.
    _lastRemoteAdvanceTrackId = null;
    _liveTerminalAdvanceScheduledRequestId = null;
    _ctrlRef
        .read(remotePlaybackCacheProvider)
        .protectPlaybackWindow(_remoteCacheWindow());
    final pendingSnapshot = _remoteLoadingSnapshot(track);
    _pendingRemoteSnapshot = pendingSnapshot;
    _ctrlState = AsyncData(pendingSnapshot);
    final timingWatch = Stopwatch()..start();
    var pauseMs = 0;

    try {
      final service = _ctrlRef.read(playerServiceProvider);
      final previousSnapshot = service.currentSnapshot;
      final replacingRemoteSource =
          wasRemotePlayback ||
          previousSnapshot.isRemote ||
          previousSnapshot.trackId?.startsWith(PlayerController._remoteCacheTrackIdPrefix) ==
              true;
      if (!automaticTransition && replacingRemoteSource) {
        // The selected URL may take seconds to resolve. Silence the skipped
        // source now, including one that is already playing, rather than
        // letting it sound behind the next song's loading screen.
        // Keep `_remoteSelectionPauseRequestId` armed until the replacement
        // source activates (`_clearPendingRemoteSnapshot`, explicit `pause()`,
        // or a newer play request) so asynchronous `paused` callbacks from the
        // outgoing track never leak a paused/hybrid snapshot.
        _remoteSelectionPauseRequestId = requestId;
        await service.pause();
        pauseMs = timingWatch.elapsedMilliseconds;
        if (!_isCurrentPlayRequest(requestId)) return;
      }
      await _syncNativePlaybackOptions();
      if (!_isCurrentPlayRequest(requestId)) {
        return;
      }
      // Remote-to-remote transitions must not move audio_service through idle.
      // On Android that can stop the foreground service before Dart loads the
      // replacement source while the app is in the background.
      if (!automaticTransition && !replacingRemoteSource) {
        await service.stop();
        if (!_isCurrentPlayRequest(requestId)) {
          return;
        }
      }
      armInitialOffset(service);
      if (await _tryPlayLibraryDownload(track, requestId, pendingSnapshot)) {
        return;
      }
      if (!_isCurrentPlayRequest(requestId)) return;
      final NativeRemoteQueuePlayer? nativeRemoteService =
          service is NativeRemoteQueuePlayer
          ? service as NativeRemoteQueuePlayer
          : null;
      var cachedSourceFailed = false;
      bool invalidateCachedSource(TrackInfo failedTrack) {
        cachedSourceFailed = true;
        _remoteRetry.markInvalidatedCache(_remoteTrackIdentity(failedTrack));
        unawaited(_ctrlRef.read(remotePlaybackCacheProvider).evict(failedTrack));
        return _remoteRetry.recoveryQueueEntryId ==
            pendingSnapshot.queueEntryId;
      }

      if (nativeRemoteService != null) {
        final cachedSource = await _cachedRemotePlaybackSource(track);
        if (!_isCurrentPlayRequest(requestId)) {
          return;
        }
        if (cachedSource != null) {
          final loadAttemptId = _beginRemoteLoadAttempt();
          try {
            await nativeRemoteService.playRemoteSource(cachedSource);
            if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
                !_isCurrentRemoteSelection(
                  track,
                  requestId,
                  pendingSnapshot.queueEntryId,
                )) {
              return;
            }
            final loaded = service.currentSnapshot;
            if (!_cachedPlaybackActivated(
              loaded,
              cachedSource.track,
              cachedSource.queueEntryId,
            )) {
              throw const PlayerException(
                'La fuente almacenada no reemplazó la canción activa.',
                code: 'cached_source_not_active',
              );
            }
            _clearPendingRemoteSnapshot(requestId);
            _rememberPreparedAudioSource(cachedSource);
            unawaited(_warmUpcomingRemoteTracks(requestId));
            return;
          } catch (_) {
            if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
                !_isCurrentRemoteSelection(
                  track,
                  requestId,
                  pendingSnapshot.queueEntryId,
                )) {
              return;
            }
            if (invalidateCachedSource(track)) {
              return;
            }
          } finally {
            _finishRemoteLoadAttempt(loadAttemptId);
          }
        }
      }
      final cachedTrack = cachedSourceFailed || nativeRemoteService != null
          ? null
          : await _cachedRemoteTrack(track);
      if (!_isCurrentPlayRequest(requestId)) {
        return;
      }
      if (cachedTrack != null) {
        final loadAttemptId = _beginRemoteLoadAttempt();
        try {
          final service = _ctrlRef.read(playerServiceProvider);
          armInitialOffset(service);
          if (service is AudioSourceUpgradePlayer) {
            await service.playRemote(
              track.copyWith(
                streamUrl: File(cachedTrack.filePath).uri.toString(),
                streamExtension: p
                    .extension(cachedTrack.filePath)
                    .replaceFirst('.', ''),
              ),
            );
          } else {
            await service.playLocal(cachedTrack);
          }
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                track,
                requestId,
                pendingSnapshot.queueEntryId,
              )) {
            return;
          }
          // A cancelled/replaced just_audio mutation can complete normally
          // without changing its snapshot. Do not clear the pending remote
          // item in that case or the old song remains on screen until it ends.
          final loaded = service.currentSnapshot;
          if (!_cachedPlaybackActivated(loaded, track)) {
            throw const PlayerException(
              'La fuente almacenada no reemplazó la canción activa.',
              code: 'cached_source_not_active',
            );
          }
          _clearPendingRemoteSnapshot(requestId);
          _rememberPreparedAudioSource(
            RemotePlaybackSource(
              track: track,
              uri: File(cachedTrack.filePath).uri,
              queueEntryId:
                  pendingSnapshot.queueEntryId ??
                  _remoteQueueEntryId(_queueIndex),
            ),
          );
          unawaited(_warmUpcomingRemoteTracks(requestId));
          return;
        } catch (_) {
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                track,
                requestId,
                pendingSnapshot.queueEntryId,
              )) {
            return;
          }
          if (invalidateCachedSource(track)) {
            return;
          }
        } finally {
          _finishRemoteLoadAttempt(loadAttemptId);
        }
      }

      bool stillCurrentSelection() => _isCurrentRemoteSelection(
        track,
        requestId,
        pendingSnapshot.queueEntryId,
      );
      final resolveStartMs = timingWatch.elapsedMilliseconds;
      final resolution = await _resolveTrackWithPreResolvedHighQuality(
        track,
        resolveYoutube: () => _resolveRemoteTrack(
          track,
          checkLocalDownload: false,
          shouldContinue: stillCurrentSelection,
          onResolverFailure: (source, error) {
            _showRemoteFallbackNotice(
              source,
              error,
              track,
              requestId,
              pendingSnapshot.queueEntryId,
            );
          },
        ),
        shouldContinue: stillCurrentSelection,
      );
      final resolveMs = timingWatch.elapsedMilliseconds - resolveStartMs;
      var playableTrack = resolution.playable;
      var youtubeFallbackTrack = resolution.youtubeFallback;
      if (!_isCurrentPlayRequest(requestId)) {
        return;
      }
      final currentMetadata = _currentRemoteTrack;
      if (currentMetadata != null) {
        playableTrack = _preserveCatalogMetadata(
          currentMetadata,
          playableTrack,
        );
        youtubeFallbackTrack = _preserveCatalogMetadata(
          currentMetadata,
          youtubeFallbackTrack,
        );
      }
      _replaceCurrentRemoteTrack(playableTrack);

      if (nativeRemoteService != null) {
        final cachedSource = cachedSourceFailed
            ? null
            : await _cachedRemotePlaybackSource(playableTrack);
        if (!_isCurrentPlayRequest(requestId)) {
          return;
        }
        if (cachedSource != null) {
          final loadAttemptId = _beginRemoteLoadAttempt();
          try {
            await nativeRemoteService.playRemoteSource(cachedSource);
            if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
                !_isCurrentRemoteSelection(
                  playableTrack,
                  requestId,
                  pendingSnapshot.queueEntryId,
                )) {
              return;
            }
            final loaded = service.currentSnapshot;
            if (!_cachedPlaybackActivated(
              loaded,
              cachedSource.track,
              cachedSource.queueEntryId,
            )) {
              throw const PlayerException(
                'La fuente almacenada no reemplazó la canción activa.',
                code: 'cached_source_not_active',
              );
            }
            _clearPendingRemoteSnapshot(requestId);
            unawaited(_warmUpcomingRemoteTracks(requestId));
            return;
          } catch (_) {
            if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
                !_isCurrentRemoteSelection(
                  playableTrack,
                  requestId,
                  pendingSnapshot.queueEntryId,
                )) {
              return;
            }
            if (invalidateCachedSource(playableTrack)) {
              return;
            }
          } finally {
            _finishRemoteLoadAttempt(loadAttemptId);
          }
        }
        final loadAttemptId = _beginRemoteLoadAttempt();
        try {
          final loadStartMs = timingWatch.elapsedMilliseconds;
          final networkSource = _networkRemotePlaybackSource(playableTrack);
          await nativeRemoteService.playRemoteSource(networkSource);
          final loadMs = timingWatch.elapsedMilliseconds - loadStartMs;
          if (!AppPlatform.isFlutterTest) {
            debugPrint(
              '[PlayerTiming] "${playableTrack.title}" '
              'net=${PlaybackNetworkPressure.instance.currentTransport.name} '
              'tier=${PlaybackNetworkPressure.instance.currentTier.name} '
              'pause=${pauseMs}ms resolve=${resolveMs}ms load=${loadMs}ms '
              'total=${timingWatch.elapsedMilliseconds}ms '
              'src=${playableTrack.streamSource ?? "?"}/'
              '${playableTrack.streamClientProfileKey ?? "?"} '
              'kbps=${(playableTrack.streamBitrate ?? 0) ~/ 1000}',
            );
          }
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                playableTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              )) {
            return;
          }
          _rememberPreparedAudioSource(networkSource);
          _clearPendingRemoteSnapshot(requestId);
          final activeCache = _ctrlRef.read(remotePlaybackCacheProvider);
          if (!AppPlatform.isFlutterTest &&
              playableTrack.streamSource != 'hires_radio' &&
              activeCache.isEnabled &&
              !PlaybackNetworkPressure.instance.shouldDeferBackgroundCache) {
            unawaited(activeCache.warmResolved(playableTrack));
          }
          unawaited(_warmUpcomingRemoteTracks(requestId));
          return;
        } catch (error) {
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                playableTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              ) ||
              _isRemoteRecoveryInFlight(
                requestId,
                pendingSnapshot.queueEntryId,
              ) ||
              _isRemoteRetryInFlight(
                playableTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              ) ||
              _resolvedRemoteSourceWasReplaced(playableTrack)) {
            // The backend can report the same rejected primary source through
            // its snapshot stream and through this Future. The stream recovery
            // may already have finished by the time the original Future
            // completes, so keep the fallback result instead of replacing it
            // with this stale primary error.
            return;
          }
          if (playableTrack.streamSource == AudioStreamSource.jioSaavn.name &&
              !identical(playableTrack, youtubeFallbackTrack)) {
            _replaceCurrentRemoteTrack(youtubeFallbackTrack);
            final ytSource = _networkRemotePlaybackSource(youtubeFallbackTrack);
            await nativeRemoteService.playRemoteSource(ytSource);
            if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
                !_isCurrentRemoteSelection(
                  youtubeFallbackTrack,
                  requestId,
                  pendingSnapshot.queueEntryId,
                )) {
              return;
            }
            _rememberPreparedAudioSource(ytSource);
            _clearPendingRemoteSnapshot(requestId);
            unawaited(_warmUpcomingRemoteTracks(requestId));
            return;
          }
          debugPrint(
            '[PlayerController] nativeRemoteService.playRemoteSource failed '
            '(hasStreamUrl=${playableTrack.streamUrl != null && playableTrack.streamUrl!.isNotEmpty}): '
            '${readableAudioStreamError(error)}',
          );
          if (_isPrimaryInnerTubeStream(playableTrack) &&
              _shouldRecoverRemoteError(playableTrack, error)) {
            if (_isPrimaryInnerTubeStream(playableTrack)) {
              _showRemoteFallbackNotice(
                _streamSourceFor(playableTrack),
                error,
                playableTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              );
            }
            _markRemoteRecoveryInFlight(
              requestId,
              pendingSnapshot.queueEntryId,
            );
            try {
              await _refreshAndReplayRemote(
                playableTrack,
                requestId,
                expectedQueueEntryId: pendingSnapshot.queueEntryId,
                mode: AudioResolutionMode.fallbackOnly,
              );
            } finally {
              _clearRemoteRecoveryInFlight(
                requestId,
                pendingSnapshot.queueEntryId,
              );
            }
            return;
          }
          rethrow;
        } finally {
          _finishRemoteLoadAttempt(loadAttemptId);
        }
      }

      final cachedPlayableTrack = cachedSourceFailed
          ? null
          : await _cachedRemoteTrack(playableTrack);
      if (!_isCurrentPlayRequest(requestId)) {
        return;
      }
      if (cachedPlayableTrack != null) {
        final loadAttemptId = _beginRemoteLoadAttempt();
        try {
          final service = _ctrlRef.read(playerServiceProvider);
          armInitialOffset(service);
          if (service is AudioSourceUpgradePlayer) {
            await service.playRemote(
              playableTrack.copyWith(
                streamUrl: File(cachedPlayableTrack.filePath).uri.toString(),
                streamExtension: p
                    .extension(cachedPlayableTrack.filePath)
                    .replaceFirst('.', ''),
              ),
            );
          } else {
            await service.playLocal(cachedPlayableTrack);
          }
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                playableTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              )) {
            return;
          }
          final loaded = service.currentSnapshot;
          if (!_cachedPlaybackActivated(loaded, playableTrack)) {
            throw const PlayerException(
              'La fuente almacenada no reemplazó la canción activa.',
              code: 'cached_source_not_active',
            );
          }
          _clearPendingRemoteSnapshot(requestId);
          unawaited(_warmUpcomingRemoteTracks(requestId));
          return;
        } catch (_) {
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                playableTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              )) {
            return;
          }
          if (invalidateCachedSource(playableTrack)) {
            return;
          }
        } finally {
          _finishRemoteLoadAttempt(loadAttemptId);
        }
      }

      final loadAttemptId = _beginRemoteLoadAttempt();
      try {
        final service = _ctrlRef.read(playerServiceProvider);
        armInitialOffset(service);
        await service.playRemote(playableTrack);
        if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
            !_isCurrentRemoteSelection(
              playableTrack,
              requestId,
              pendingSnapshot.queueEntryId,
            )) {
          return;
        }
        _rememberPreparedAudioSource(
          _networkRemotePlaybackSource(playableTrack),
        );
        _clearPendingRemoteSnapshot(requestId);
        unawaited(_warmUpcomingRemoteTracks(requestId));
      } catch (error) {
        if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
            !_isCurrentRemoteSelection(
              playableTrack,
              requestId,
              pendingSnapshot.queueEntryId,
            ) ||
            _isRemoteRecoveryInFlight(
              requestId,
              pendingSnapshot.queueEntryId,
            ) ||
            _isRemoteRetryInFlight(
              playableTrack,
              requestId,
              pendingSnapshot.queueEntryId,
            ) ||
            _resolvedRemoteSourceWasReplaced(playableTrack)) {
          // See the native branch above: this can be a late duplicate of the
          // primary failure that already triggered and completed recovery.
          return;
        }
        if (playableTrack.streamSource == AudioStreamSource.jioSaavn.name &&
            !identical(playableTrack, youtubeFallbackTrack)) {
          _replaceCurrentRemoteTrack(youtubeFallbackTrack);
          final fallbackService = _ctrlRef.read(playerServiceProvider);
          armInitialOffset(fallbackService);
          await fallbackService.playRemote(youtubeFallbackTrack);
          if (_wasRemoteLoadFailureHandled(loadAttemptId) ||
              !_isCurrentRemoteSelection(
                youtubeFallbackTrack,
                requestId,
                pendingSnapshot.queueEntryId,
              )) {
            return;
          }
          _rememberPreparedAudioSource(
            _networkRemotePlaybackSource(youtubeFallbackTrack),
          );
          _clearPendingRemoteSnapshot(requestId);
          unawaited(_warmUpcomingRemoteTracks(requestId));
          return;
        }
        debugPrint(
          '[PlayerController] playerService.playRemote failed '
          '(hasStreamUrl=${playableTrack.streamUrl != null && playableTrack.streamUrl!.isNotEmpty}): '
          '${readableAudioStreamError(error)}',
        );
        if (_isPrimaryInnerTubeStream(playableTrack) &&
            _shouldRecoverRemoteError(playableTrack, error)) {
          if (_isPrimaryInnerTubeStream(playableTrack)) {
            _showRemoteFallbackNotice(
              _streamSourceFor(playableTrack),
              error,
              playableTrack,
              requestId,
              pendingSnapshot.queueEntryId,
            );
          }
          _markRemoteRecoveryInFlight(requestId, pendingSnapshot.queueEntryId);
          try {
            await _refreshAndReplayRemote(
              playableTrack,
              requestId,
              expectedQueueEntryId: pendingSnapshot.queueEntryId,
              mode: AudioResolutionMode.fallbackOnly,
            );
          } finally {
            _clearRemoteRecoveryInFlight(
              requestId,
              pendingSnapshot.queueEntryId,
            );
          }
          return;
        }
        rethrow;
      } finally {
        _finishRemoteLoadAttempt(loadAttemptId);
      }
    } catch (error, stackTrace) {
      await _retryOrPublishTerminalRemoteFailure(
        track,
        requestId,
        expectedQueueEntryId: pendingSnapshot.queueEntryId,
        initialError: error,
        initialStackTrace: stackTrace,
      );
    }
  }

  PlayerSnapshot _remoteLoadingSnapshot(TrackInfo track) {
    final current = _currentRemoteTrack;
    final presentationTrack = current == null
        ? track
        : _preserveCatalogMetadata(current, track);
    return PlayerSnapshot(
      status: PlayerStatus.loading,
      playWhenReady: _playWhenReady,
      title: presentationTrack.title,
      artist: presentationTrack.artist,
      album: presentationTrack.album,
      trackId: presentationTrack.id.isEmpty
          ? presentationTrack.url
          : presentationTrack.id,
      queueEntryId: _currentRemoteQueueEntryId,
      sourceUrl: presentationTrack.url,
      thumbnailUrl: _stableRemoteThumbnail(presentationTrack),
      duration: presentationTrack.duration,
      volume:
          _ctrlState.value?.volume ??
          _ctrlRef.read(playerServiceProvider).currentSnapshot.volume,
      isRemote: true,
      shuffleEnabled: _shuffleEnabled,
      repeatMode: _repeatMode,
    );
  }

  void _showRemoteFallbackNotice(
    AudioStreamSource source,
    Object error,
    TrackInfo track,
    int requestId,
    String? expectedQueueEntryId,
  ) {
    if (!_isCurrentRemoteSelection(track, requestId, expectedQueueEntryId)) {
      return;
    }
    final provider = switch (source) {
      AudioStreamSource.innerTube => 'primary_stream',
      AudioStreamSource.innerTubeFallback => 'secondary_stream',
      AudioStreamSource.jioSaavn => 'catalog_adaptive_stream',
      AudioStreamSource.hiFi => 'hifi_adaptive_tier',
      AudioStreamSource.soundCloud => 'community_adaptive_stream',
    };
    final detail = readableAudioStreamError(error);
    debugPrint(
      '[PlayerController] $provider failed at resolution stage '
      '(hasStreamUrl=${track.streamUrl != null && track.streamUrl!.isNotEmpty}): '
      '$detail',
    );
    const message = 'Cambiando a una fuente de audio alternativa...';
    _remoteRetry.setNotice(requestId, message);
    // This is a recovery step, not a failure of the selected song. Keep the
    // technical cause in diagnostics and show the normal loading _ctrlState.
    final pending = _remoteLoadingSnapshot(track);
    _pendingRemoteSnapshot = pending;
    _ctrlState = AsyncData(pending);
  }

  String? _fallbackNoticeFor(int requestId) {
    return _remoteRetry.noticeFor(requestId);
  }

  void _clearRemoteFallbackNotice([int? requestId]) {
    _remoteRetry.clearNotice(requestId);
  }

  bool _isCurrentPlayRequest(int requestId) => requestId == _playRequestId;
}

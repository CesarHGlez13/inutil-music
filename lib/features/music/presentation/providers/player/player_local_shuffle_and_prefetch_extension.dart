part of '../music_providers.dart';

extension _PlayerLocalShuffleAndPrefetchExtension on PlayerController {
  Future<_LocalPlaybackAttempt> _playLocalTrack(
    LocalTrack track, {
    bool publishFailure = true,
  }) async {
    _activePlaybackIsRemote = false;
    final requestId = ++_playRequestId;
    _changingLocalTrackRequestId = requestId;
    _pendingRemoteSnapshot = null;
    _remoteRetry.resetLoadAndFailureState();
    try {
      if (!track.isExternal && await _purgeLocalTrackIfMissing(track)) {
        return _LocalPlaybackAttempt.unavailable;
      }
      if (!_isCurrentPlayRequest(requestId)) {
        return _LocalPlaybackAttempt.cancelled;
      }

      _explicitlyStopped = false;
      _requestPlayback();
      final service = _ctrlRef.read(playerServiceProvider);
      await _syncNativePlaybackOptions();
      if (!_isCurrentPlayRequest(requestId)) {
        return _LocalPlaybackAttempt.cancelled;
      }
      final localQueue = _localQueue;
      if (_useNativeLocalQueue &&
          localQueue != null &&
          localQueue.isNotEmpty &&
          _queueIndex >= 0) {
        await service.playLocalQueue(localQueue, _queueIndex);
      } else {
        await service.playLocal(track);
      }
      if (!_isCurrentPlayRequest(requestId)) {
        return _LocalPlaybackAttempt.cancelled;
      }
      _changingLocalTrackRequestId = null;
      if (_startPendingHybridLocalFallback(requestId)) {
        return _LocalPlaybackAttempt.played;
      }
      if (_isCurrentPlayRequest(requestId)) {
        unawaited(_stageLocalCrossfade());
      }
      return _LocalPlaybackAttempt.played;
    } catch (error, stackTrace) {
      if (_isCurrentPlayRequest(requestId)) {
        _pendingHybridLocalFailureEntryId = null;
        if (publishFailure) {
          _updateTerminalPlaybackIntent();
          final failed = _ctrlRef
              .read(playerServiceProvider)
              .currentSnapshot
              .copyWith(
                status: PlayerStatus.failed,
                playWhenReady: _playWhenReady,
                trackId: track.id,
                title: track.title,
                artist: track.artist,
                album: track.album,
                sourceUrl: track.sourceUrl,
                isRemote: false,
                errorMessage: readableAudioStreamError(error),
              );
          // System media sessions also need the terminal snapshot. A bare
          // AsyncError has no value and would leave their last loading intent
          // active after the source has already failed.
          final errorState = AsyncError<PlayerSnapshot>(error, stackTrace);
          // ignore: invalid_use_of_internal_member
          _ctrlState = errorState.copyWithPrevious(AsyncData(failed));
        } else {
          debugPrint(
            '[PlayerController] local source failed; using its catalog '
            'fallback: $error',
          );
        }
        return _LocalPlaybackAttempt.unavailable;
      }
      return _LocalPlaybackAttempt.cancelled;
    } finally {
      if (_changingLocalTrackRequestId == requestId) {
        _changingLocalTrackRequestId = null;
      }
    }
  }

  Future<bool> _purgeLocalTrackIfMissing(LocalTrack track) async {
    try {
      final result = await _ctrlRef
          .read(localLibraryReconcilerProvider)
          .reconcile(tracks: [track]);
      if (!result.changed) {
        return false;
      }

      _removeLocalTracksFromQueue(result.removedTrackIds);
      _ctrlRef
        ..invalidate(libraryTracksProvider)
        ..invalidate(historyProvider)
        ..invalidate(playlistsControllerProvider);
      return result.removedTrackIds.contains(track.id);
    } catch (error) {
      // A transient filesystem/database error should not block a playable file.
      debugPrint('Local track availability check failed: $error');
      return false;
    }
  }

  void _removeLocalTracksFromQueue(Set<String> trackIds) {
    if (trackIds.isEmpty || _queue.isEmpty) {
      return;
    }

    final activeItem = _queueIndex >= 0 && _queueIndex < _queue.length
        ? _queue[_queueIndex]
        : null;
    final activeId = activeItem?.id;
    final activeEntryId = activeItem?.remoteQueueEntryId;
    final nextQueue = <_QueueItem>[];
    var changed = false;
    for (final item in _queue) {
      final local = item.local;
      if (local == null || !trackIds.contains(local.id)) {
        nextQueue.add(item);
      } else if (item.remote != null) {
        // A synchronized/catalog-backed entry survives removal of its local
        // file. Its next playback transparently falls back to streaming.
        var remote = item.remote!;
        if (Uri.tryParse(remote.streamUrl ?? '')?.scheme == 'file') {
          remote = remote.withoutAudioTransport();
        }
        nextQueue.add(item.withoutLocal().withRemoteTrack(remote));
        changed = true;
      } else {
        changed = true;
      }
    }
    if (!changed) {
      return;
    }

    _resetQueueNavigation();
    _queue = List.unmodifiable(nextQueue);
    _queueIndex = activeId == null
        ? -1
        : _queue.indexWhere(
            (item) => activeEntryId == null
                ? item.id == activeId
                : item.remoteQueueEntryId == activeEntryId,
          );
    if (_queue.isEmpty) {
      _useNativeLocalQueue = true;
      if (_activeLocalQueueSourceId != PlayerController.liveQueueSourceId) {
        _activeLocalQueueSourceId = null;
      }
    }
    _resetShuffleHistory();
    _publishPlaybackQueue();
  }

  void _resetQueueNavigation() {
    // Invalidate a Next that may be suspended while related radio is loading.
    // _playRequestId protects player I/O, while this generation also protects
    // the logical index before that obsolete operation starts new I/O.
    _queueNavigationGeneration++;
    _nextNavigationInFlight = null;
    _nextNavigationStartedAt = null;
    _completionToken = null;
    _hybridLocalFallbackEntryId = null;
    _pendingHybridLocalFailureEntryId = null;
  }

  /// Avance automático en modo mando a distancia.
  ///
  /// El altavoz remoto (la PC) recibe una sola canción por comando: su propia
  /// cola no tiene la siguiente, así que si nadie avanza, el silencio es
  /// definitivo. Aquí se lee el estado publicado por el par y, cuando reporta
  /// el final de su pista (pausado con la posición pegada a la duración), se
  /// elige la siguiente canción de esta cola y se le envía.
  void _maybeAdvanceForRemoteCompletion(PlaybackSyncSession remote) {
    if (_remoteAdvanceInFlight || _explicitlyStopped) return;
    if (_queue.isEmpty || _queueIndex < 0) return;
    if (remote.isPlaying || remote.durationMs <= 0) return;
    // Sólo se avanza si la pista que el altavoz terminó es la que el mando tiene
    // delante: así un estado retrasado (la canción anterior ya terminada) no
    // hace saltar dos pistas de golpe mientras la nueva está en camino.
    final current = _ctrlState.value;
    if (current == null || current.trackId != remote.trackId) return;
    // Margen de 2.5 s: los refrescos de posición llegan tarde y redondeados.
    if (remote.positionMs < remote.durationMs - 2500) return;
    if (_lastRemoteAdvanceTrackId == remote.trackId) return;
    _lastRemoteAdvanceTrackId = remote.trackId;
    _remoteAdvanceInFlight = true;
    unawaited(
      playNext(
        automatic: true,
        fromRemoteSpeaker: true,
      ).whenComplete(() => _remoteAdvanceInFlight = false),
    );
  }

  Future<void> _performPlayNext({
    required bool automatic,
    required int navigationGeneration,
  }) async {
    if (navigationGeneration != _queueNavigationGeneration) {
      return;
    }
    if (isLiveQueueActive) {
      if (_queue.isEmpty || _queueIndex + 1 >= _queue.length) {
        await _finishLiveQueue();
      } else {
        await playQueueIndex(_queueIndex + 1);
      }
      return;
    }
    if (automatic && _repeatMode == PlaybackRepeatMode.one && _queue.isNotEmpty) {
      await _playQueueItem(_queue[_queueIndex], automaticTransition: true);
      return;
    }

    // Listening Room host priority: if friends or the host queued songs in the
    // collaborative room queue, Next plays the #1 voted room track first while
    // preserving the underlying playlist right behind it.
    final roomService = _ctrlRef.read(listeningRoomServiceProvider);
    if (roomService.isHost &&
        (roomService.room?.sortedQueue.isNotEmpty ?? false)) {
      final popped = await roomService.popNextQueuedTrack();
      if (popped != null &&
          navigationGeneration == _queueNavigationGeneration) {
        await playInsertedNextRemote(popped.track.toTrackInfo());
        return;
      }
    }
    if (_queue.isEmpty) {
      return;
    }

    // Record real-time session skip / engagement signal so radio autoplay
    // adapts immediately to the user's current mood (Spotify-style loop).
    final currentSnap = _ctrlState.value;
    final currentTitle = currentSnap?.title?.trim() ?? '';
    final currentArtist = currentSnap?.artist?.trim() ?? '';
    if (currentSnap != null &&
        currentTitle.isNotEmpty &&
        currentArtist.isNotEmpty) {
      if (!automatic) {
        final quickSkipped = _sessionSkipFeedback.recordManualSkip(
          title: currentTitle,
          artist: currentArtist,
          position: currentSnap.position,
          duration: currentSnap.duration,
        );
        if (quickSkipped &&
            !_shuffleEnabled &&
            _isAutoplayRadioSourceId(_activeLocalQueueSourceId) &&
            _queueIndex >= 0 &&
            _queueIndex + 1 < _queue.length) {
          final prefix = _queue.sublist(0, _queueIndex + 1);
          final filteredUpcoming = _sessionSkipFeedback.filterUpcomingCandidates(
            _queue.sublist(_queueIndex + 1),
            titleOf: (item) => item.remote?.title ?? item.local?.title ?? '',
            artistOf: (item) => item.remote?.artist ?? item.local?.artist ?? '',
          );
          if (filteredUpcoming.length != _queue.length - prefix.length) {
            _queue = List<_QueueItem>.unmodifiable(<_QueueItem>[
              ...prefix,
              ...filteredUpcoming,
            ]);
          }
        }
        if (!quickSkipped &&
            currentSnap.position >= const Duration(seconds: 45)) {
          _sessionSkipFeedback.recordEngagedListen(
            title: currentTitle,
            artist: currentArtist,
          );
        }
      } else {
        _sessionSkipFeedback.recordEngagedListen(
          title: currentTitle,
          artist: currentArtist,
        );
      }
    }

    final waitsForRecommendationGrowth = _shuffleEnabled
        ? () {
            _ensureShufflePlan();
            return _shufflePlan.isEmpty;
          }()
        : _queueIndex >= _queue.length - 1;
    if (waitsForRecommendationGrowth) {
      await _maybeExtendRecommendationQueue(atQueueEnd: true);
      if (navigationGeneration != _queueNavigationGeneration ||
          _queue.isEmpty ||
          _queueIndex < 0 ||
          _queueIndex >= _queue.length) {
        return;
      }
    }

    if (navigationGeneration != _queueNavigationGeneration) {
      return;
    }
    final nextIndex = _nextQueueIndex(automatic: automatic);
    if (nextIndex < 0) {
      if (automatic) {
        _releasePlaybackIntent();
        final current = _ctrlState.value;
        if (current != null) {
          _ctrlState = AsyncData(current.copyWith(playWhenReady: false));
        }
      }
      return;
    }

    final previousRemoteTrack = _playingRemoteTrack;
    _queueIndex = nextIndex;
    if (_queue[_queueIndex].remote != null) {
      _previousRemoteTrackForCache = previousRemoteTrack;
    }
    _markCurrentQueueIndexPlayed();
    _publishPlaybackQueue();
    unawaited(_maybeExtendRecommendationQueue());
    // Release the next-navigation coalesce lock once the queue index has
    // advanced: rapid manual Next taps can now immediately supersede a remote
    // stream that is still resolving (via `_playRequestId`), just like
    // `playPrevious` / Spotify rapid skip.
    if (!automatic && navigationGeneration == _queueNavigationGeneration) {
      _nextNavigationInFlight = null;
      _nextNavigationStartedAt = null;
    }
    await _playQueueItem(_queue[_queueIndex], automaticTransition: automatic);
  }

  /// Moves tracks already heard in the recent listening history toward the back
  /// of the upcoming shuffle plan ("Menos repeticiones" Spotify behavior).
  void _applyAvoidRecentOrdering() {
    if (_queue.length <= 2 || _shufflePlan.length <= 1) return;
    final recent = _ctrlRef.read(historyProvider).value ?? const <LocalTrack>[];
    if (recent.isEmpty) return;
    final recentKeys = <String>{
      for (final t in recent.take(35)) ...[
        if (t.sourceId != null && t.sourceId!.trim().isNotEmpty)
          t.sourceId!.trim().toLowerCase(),
        '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
      ],
    };
    final fresh = <int>[];
    final repeated = <int>[];
    for (final idx in _shufflePlan) {
      if (idx < 0 || idx >= _queue.length) continue;
      final item = _queue[idx];
      final key =
          '${item.presentation.title.trim().toLowerCase()}|${item.presentation.artist.trim().toLowerCase()}';
      if (recentKeys.contains(item.id.toLowerCase()) ||
          recentKeys.contains(key)) {
        repeated.add(idx);
      } else {
        fresh.add(idx);
      }
    }
    if (fresh.isEmpty || repeated.isEmpty) return;
    _queueNavigation.restoreShuffleState(
      playedIndices: _shufflePlayedIndices,
      plan: <int>[...fresh, ...repeated],
    );
  }

  /// Spreads tracks by the same artist apart in the upcoming shuffle plan so
  /// the listener never gets clustered streaks of the same artist.
  void _applyDiscoveryShuffleOrdering() {
    if (_queue.length <= 2 || _shufflePlan.length <= 1) return;
    final remaining = List<int>.from(_shufflePlan);
    final spaced = <int>[];
    String lastArtist = _queueIndex >= 0 && _queueIndex < _queue.length
        ? (_queue[_queueIndex].presentation.artist).trim().toLowerCase()
        : '';

    while (remaining.isNotEmpty) {
      var pickedPos = remaining.indexWhere((idx) {
        if (idx < 0 || idx >= _queue.length) return false;
        final artist = _queue[idx].presentation.artist.trim().toLowerCase();
        return artist.isEmpty || artist != lastArtist;
      });
      if (pickedPos < 0) pickedPos = 0;
      final chosen = remaining.removeAt(pickedPos);
      spaced.add(chosen);
      if (chosen >= 0 && chosen < _queue.length) {
        lastArtist = _queue[chosen].presentation.artist.trim().toLowerCase();
      }
    }
    _queueNavigation.restoreShuffleState(
      playedIndices: _shufflePlayedIndices,
      plan: spaced,
    );
  }

  /// Fetches up to 6 curated related tracks matching the currently playing song
  /// and interleaves them every 2 tracks in the upcoming shuffle plan (Spotify
  /// Smart Shuffle).
  Future<int> _injectSmartShuffleRecommendations() async {
    if (_smartShuffleFetching ||
        _disposed ||
        isLiveQueueActive ||
        _queue.isEmpty ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return 0;
    }
    final searchService = _ctrlRef.read(youtubeMusicSearchProvider);
    if (searchService is! YouTubeMusicRelated) return 0;

    final current = _queue[_queueIndex];
    const linkCodec = InutilTrackLinkCodec();
    final currentTrack = current.remote;
    final currentLocal = current.local;
    final seedVideoId =
        (currentTrack != null
            ? linkCodec.tryFromTrack(currentTrack)?.videoId
            : null) ??
        linkCodec.extractVideoId(currentLocal?.sourceUrl ?? '') ??
        linkCodec.extractVideoId(currentLocal?.sourceId ?? '');
    if (seedVideoId == null && current.presentation.title.trim().isEmpty) {
      return 0;
    }

    _smartShuffleFetching = true;
    try {
      String? resolvedSeed = seedVideoId;
      if (resolvedSeed == null) {
        final query =
            '${current.presentation.title} ${current.presentation.artist}'
                .trim();
        final matches = await searchService.searchSongs(query, limit: 3);
        for (final m in matches) {
          final id = linkCodec.extractVideoId(m.videoId);
          if (id != null) {
            resolvedSeed = id;
            break;
          }
        }
      }
      if (resolvedSeed == null ||
          _disposed ||
          shuffleMode != PlaybackShuffleMode.smart) {
        return 0;
      }

      final page = await (searchService as YouTubeMusicRelated).getNext(
        resolvedSeed,
        radio: true,
        limit: 16,
      );
      if (_disposed ||
          shuffleMode != PlaybackShuffleMode.smart ||
          page.songs.isEmpty) {
        return 0;
      }

      final existingKeys = <String>{
        for (final item in _queue) ...[
          item.id.toLowerCase(),
          '${item.presentation.title.trim().toLowerCase()}|${item.presentation.artist.trim().toLowerCase()}',
        ],
      };

      final freshItems = <_QueueItem>[];
      for (final song in page.songs) {
        final track = trackInfoFromInnerTubeSong(song);
        final key =
            '${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';
        if (existingKeys.contains(track.id.toLowerCase()) ||
            existingKeys.contains(key)) {
          continue;
        }
        existingKeys.add(track.id.toLowerCase());
        existingKeys.add(key);
        freshItems.add(
          _QueueItem.remote(
            track,
            logicalEntryId: 'smart:${track.id.isNotEmpty ? track.id : track.url}',
          ),
        );
        if (freshItems.length >= 6) break;
      }

      if (freshItems.isEmpty ||
          _disposed ||
          shuffleMode != PlaybackShuffleMode.smart) {
        return 0;
      }

      final firstNewIndex = _queue.length;
      _queue.addAll(freshItems);
      final insertedIndices = List<int>.generate(
        freshItems.length,
        (i) => firstNewIndex + i,
      );

      // Interleave 1 Smart Shuffle pick after every 2 existing upcoming tracks.
      final basePlan = List<int>.from(_shufflePlan);
      final mergedPlan = <int>[];
      var freshCursor = 0;
      var baseCursor = 0;
      if (basePlan.isEmpty) {
        mergedPlan.addAll(insertedIndices);
      } else {
        while (baseCursor < basePlan.length) {
          mergedPlan.add(basePlan[baseCursor++]);
          if (baseCursor < basePlan.length) {
            mergedPlan.add(basePlan[baseCursor++]);
          }
          if (freshCursor < insertedIndices.length) {
            mergedPlan.add(insertedIndices[freshCursor++]);
          }
        }
        while (freshCursor < insertedIndices.length) {
          mergedPlan.add(insertedIndices[freshCursor++]);
        }
      }

      _queueNavigation.restoreShuffleState(
        playedIndices: _shufflePlayedIndices,
        plan: mergedPlan,
      );
      _publishPlaybackQueue();
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
      return freshItems.length;
    } catch (_) {
      // Non-fatal: keep normal shuffle if related endpoint is unreachable.
      return 0;
    } finally {
      _smartShuffleFetching = false;
    }
  }

  Future<void> _playQueueItem(
    _QueueItem item, {
    bool automaticTransition = false,
  }) async {
    final sync = InutilPlaybackSyncService.instance;
    final shouldSendDirectlyToRemote =
        !sync.isPlaybackRouteSuppressed &&
        (!sync.isCurrentDeviceActive ||
            (!InutilPlaybackSyncService.isDesktopHost &&
                sync.autoPlayOnPc &&
                sync.hasConnectTarget));
    if (shouldSendDirectlyToRemote) {
      final remoteTrack =
          item.remote ??
          (item.local != null ? _catalogTrackForDownload(item.local!) : null);
      if (remoteTrack != null && remoteTrack.id.trim().isNotEmpty) {
        final exported = exportCompactRemoteQueue();
        final routed = await sync.playTrackOnPeer(
          trackId: remoteTrack.id,
          title: remoteTrack.title,
          artist: remoteTrack.artist,
          album: remoteTrack.album,
          thumbnailUrl: remoteTrack.thumbnailUrl,
          positionMs: 0,
          durationMs: remoteTrack.duration?.inMilliseconds ?? 0,
          queue: exported.items,
          queueIndex: exported.index,
          shuffleEnabled: _shuffleEnabled,
          repeatMode: _repeatMode.name,
        );
        if (routed) {
          final service = _ctrlRef.read(playerServiceProvider);
          _userPaused = true;
          _releasePlaybackIntent();
          unawaited(service.pause());
          final current = _ctrlState.value ?? service.currentSnapshot;
          _ctrlState = AsyncData(
            current.copyWith(
              trackId: remoteTrack.id,
              title: remoteTrack.title,
              artist: remoteTrack.artist,
              album: remoteTrack.album,
              thumbnailUrl: remoteTrack.thumbnailUrl,
              sourceUrl: remoteTrack.url,
              status: PlayerStatus.playing,
              playWhenReady: true,
              position: Duration.zero,
              duration: remoteTrack.duration,
              isRemote: true,
            ),
          );
          return;
        }
      }
    }

    final local = item.local;
    if (local != null) {
      final catalog = item.remote ?? _catalogTrackForDownload(local);
      if (catalog != null &&
          !local.isExternal &&
          _ctrlRef.read(playerServiceProvider) is AudioSourceUpgradePlayer) {
        _useNativeLocalQueue = false;
        final next = List<_QueueItem>.of(_queue);
        next[_queueIndex] = item.withRemoteTrack(catalog);
        _queue = List.unmodifiable(next);
        await _playRemoteTrack(
          catalog,
          automaticTransition: automaticTransition,
        );
        return;
      }
      final wasLive = isLiveQueueActive;
      final previousIndex = _queueIndex;
      final operation = _playLocalTrack(
        local,
        publishFailure: item.remote == null,
      );
      final requestId = _playRequestId;
      final result = await operation;
      if (result == _LocalPlaybackAttempt.played ||
          result == _LocalPlaybackAttempt.cancelled) {
        return;
      }
      if (wasLive &&
          item.remote == null &&
          !_disposed &&
          !_userPaused &&
          !_explicitlyStopped &&
          _isCurrentPlayRequest(requestId)) {
        if (_queueIndex < 0 && _queue.isNotEmpty) {
          // A missing file was removed; its successor now occupies its old
          // slot. Do not restart the requests that already played before it.
          _queueIndex = previousIndex - 1;
        }
        final navigationGeneration = _queueNavigationGeneration;
        unawaited(
          Future<void>(() async {
            if (!_disposed &&
                isLiveQueueActive &&
                _isCurrentPlayRequest(requestId) &&
                navigationGeneration == _queueNavigationGeneration &&
                !_userPaused &&
                !_explicitlyStopped) {
              await playNext(automatic: true);
            }
          }).catchError((Object error, StackTrace stackTrace) {
            debugPrint(
              '[PlayerController] LIVE local failure could not advance: $error\n$stackTrace',
            );
          }),
        );
      }
    }

    final remote = item.remote;
    if (remote != null) {
      await _playRemoteTrack(remote, automaticTransition: automaticTransition);
    }
  }

  Future<void> _warmUpcomingRemoteTracks(int requestId) async {
    if (_audioQualityUpgradeJob != null &&
        _ctrlRef.read(audioQualityUpgradeStateProvider).active) {
      return;
    }
    final cache = _ctrlRef.read(remotePlaybackCacheProvider);
    final service = _ctrlRef.read(playerServiceProvider);
    final plan = _remotePrefetchPlan();
    if (plan == null) {
      return;
    }
    final retainedEntryIds = <String>{
      plan.currentQueueEntryId,
      for (final entry in plan.upcoming) entry.queueEntryId,
    };
    _preparedRemoteAudioSources.removeWhere(
      (entryId, _) => !retainedEntryIds.contains(entryId),
    );
    final conserveCellular =
        !AppPlatform.isFlutterTest &&
        (PlaybackNetworkPressure.instance.isMobileData ||
            PlaybackNetworkPressure.instance.preferLowBandwidth);
    final upcomingTracks = plan.upcoming
        .take(2)
        .map((entry) => entry.track)
        .toList(growable: false);
    // On cellular or constrained links, skip the duplicate N+1/N+2 preloader:
    // `_remotePrefetch.prepare` already resolves N+1's lightweight stream URL
    // without launching parallel HTTP requests or full-file downloads over LTE.
    if (upcomingTracks.isNotEmpty && !conserveCellular) {
      unawaited(
        _playbackPreloader.scheduleQueuePreload(
          upcomingTracks: upcomingTracks,
          warmNetworkConnection: !cache.isEnabled,
          resolveTrack: (t) async {
            final resolved = await _resolveTrackWithPreResolvedHighQuality(
              t,
              resolveYoutube: () => _resolveRemoteTrack(
                t,
                shouldContinue: () =>
                    _isRemotePrefetchCurrent(requestId, plan.currentQueueEntryId),
              ),
              shouldContinue: () =>
                  _isRemotePrefetchCurrent(requestId, plan.currentQueueEntryId),
            );
            return resolved.playable;
          },
        ),
      );
    }
    await _remotePrefetch.prepare(
      plan: plan,
      cacheEnabled: cache.isEnabled && !conserveCellular,
      isCurrent: () =>
          _isRemotePrefetchCurrent(requestId, plan.currentQueueEntryId),
      retainOnlyTracks: (tracks) => cache.retainOnlyTracks(tracks),
      cachedFile: (track) async {
        // A permanent library file takes precedence over the temporary cache.
        // Resolve its file transport below so the format travels with it too.
        if (await _libraryDownloadFor(track) != null) return null;
        return cache.cachedFile(track);
      },
      warmResolved: (track) {
        final uri = Uri.tryParse(track.streamUrl ?? '');
        return uri?.scheme == 'file'
            ? Future.value(File.fromUri(uri!))
            : cache.warmResolved(track);
      },
      resolve: (track, shouldContinue) async {
        final preBudget = _ctrlRef.read(audioQualityPreResolveTimeoutProvider);
        final resolved = await _resolveTrackWithPreResolvedHighQuality(
          track,
          resolveYoutube: () =>
              _resolveRemoteTrack(track, shouldContinue: shouldContinue),
          shouldContinue: shouldContinue,
          budgetOverride: preBudget == null
              ? null
              : const Duration(milliseconds: 3000),
        );
        return resolved.playable;
      },
      networkSource: (track, queueIndex) =>
          _networkRemotePlaybackSource(track, queueIndex: queueIndex),
      onSourcePrepared: _rememberPreparedAudioSource,
      service: service,
      prepareCrossfade: service is CrossfadeCapablePlayer
          ? _scheduleCrossfadePreparation
          : null,
    );
  }

  Future<void> _stageLocalCrossfade() async {
    LocalTrack? successor;
    if (_queue.length > 1 &&
        _queueIndex >= 0 &&
        _queueIndex < _queue.length &&
        _queue[_queueIndex].local != null &&
        _repeatMode != PlaybackRepeatMode.one) {
      int nextIndex;
      if (_shuffleEnabled) {
        _ensureShufflePlan();
        nextIndex = _shufflePlan.isEmpty ? -1 : _shufflePlan.first;
      } else if (_queueIndex < _queue.length - 1) {
        nextIndex = _queueIndex + 1;
      } else {
        nextIndex = _repeatMode == PlaybackRepeatMode.all ? 0 : -1;
      }
      if (nextIndex >= 0 && nextIndex < _queue.length) {
        successor = _queue[nextIndex].local;
      }
    }
    await _scheduleCrossfadePreparation(
      successor == null ? null : LocalCrossfadePlaybackSource(successor),
    );
  }

  void _invalidateCrossfadePreparations() {
    _crossfadePreparation.invalidate();
    _playbackPreloader.cancel();
  }

  Future<void> _scheduleCrossfadePreparation(CrossfadePlaybackSource? source) {
    if (source != null &&
        _audioQualityUpgradeJob != null &&
        _ctrlRef.read(audioQualityUpgradeStateProvider).active) {
      return Future<void>.value();
    }
    return _crossfadePreparation.schedule(
      isDisposed: () => _disposed,
      service: () => _ctrlRef.read(playerServiceProvider),
      source: source,
      onError: (error, stackTrace) {
        debugPrint('Crossfade preparation failed: $error\n$stackTrace');
      },
    );
  }

  bool _isRemotePrefetchCurrent(int requestId, String currentQueueEntryId) {
    return !_disposed &&
        !_explicitlyStopped &&
        !_userPaused &&
        _playWhenReady &&
        _isCurrentPlayRequest(requestId) &&
        _playingRemoteTrack != null &&
        _currentRemoteQueueEntryId == currentQueueEntryId;
  }

  RemotePrefetchPlan? _remotePrefetchPlan() {
    if (_shuffleEnabled) {
      _ensureShufflePlan();
    }
    // Retain up to the last 3 previously played tracks in local audio cache so
    // stepping backwards multiple times (including in Shuffle) plays from disk
    // with 0 ms latency and zero network usage.
    final recentPrevious = <TrackInfo>[];
    if (_shuffleEnabled) {
      final history = _queueNavigation.shuffleHistory;
      final cursor = _queueNavigation.shuffleHistoryCursor;
      for (
        var i = cursor - 1;
        i >= 0 && recentPrevious.length < 3;
        i--
      ) {
        final idx = history[i];
        if (idx >= 0 && idx < _queue.length) {
          final remote = _queue[idx].remote;
          if (remote != null) recentPrevious.add(remote);
        }
      }
    } else if (_queueIndex > 0) {
      for (
        var offset = 1;
        offset <= 3 && _queueIndex - offset >= 0;
        offset++
      ) {
        final remote = _queue[_queueIndex - offset].remote;
        if (remote != null) recentPrevious.add(remote);
      }
    }
    return RemotePrefetchPlanner.build(
      queue: _queue.map((item) => item.remote).toList(growable: false),
      currentIndex: _queueIndex,
      queueGeneration: _remoteQueueEntries.generation,
      queueEntryIds: _queue
          .map((item) => item.remoteQueueEntryId)
          .toList(growable: false),
      shuffleEnabled: _shuffleEnabled,
      shufflePlan: _shufflePlan,
      repeatMode: _repeatMode,
      actualPreviousTrack: _previousRemoteTrackForCache,
      recentPreviousTracks: recentPrevious,
      depth: PlayerController._remotePrefetchDepth,
    );
  }

  List<TrackInfo> _remoteCacheWindow() {
    return _remotePrefetchPlan()?.cacheWindow ?? const <TrackInfo>[];
  }

  String _remoteTrackIdentity(TrackInfo track) {
    return PlaybackIdentity.remoteTrack(track);
  }

  bool _sameLogicalRemoteTrack(TrackInfo first, TrackInfo second) {
    return PlaybackIdentity.sameRemoteTrack(first, second);
  }

  List<LocalTrack>? get _localQueue {
    if (_queue.isEmpty || _queue.any((item) => item.local == null)) {
      return null;
    }
    return _queue.map((item) => item.local!).toList(growable: false);
  }

  bool _syncQueueIndexFromSnapshot(PlayerSnapshot snapshot) {
    if (_changingLocalTrack) {
      return false;
    }
    final trackId = snapshot.trackId;
    if (trackId == null || trackId.isEmpty || _queue.isEmpty) {
      return false;
    }

    var index = -1;
    final queueEntryId = snapshot.queueEntryId;
    if (queueEntryId != null && queueEntryId.isNotEmpty) {
      // Only the durable occurrence id can distinguish duplicate songs. A
      // reorder still validates the item now occupying the current index.
      if (_isCurrentRemoteQueueEntry(queueEntryId)) {
        _markCurrentQueueIndexPlayed();
        return false;
      }
      for (var candidate = 0; candidate < _queue.length; candidate++) {
        if (_queue[candidate].remote != null &&
            _remoteQueueEntryId(candidate) == queueEntryId) {
          index = candidate;
          break;
        }
      }
    }
    if (index < 0) {
      bool matches(_QueueItem item) =>
          item.local?.id == trackId ||
          item.remote?.id == trackId ||
          item.remote?.url == trackId ||
          item.id == trackId;
      // Controller-managed players may report only a track identity. Keep an
      // explicitly selected duplicate occurrence until a durable native entry
      // id identifies another one; indexWhere would jump to its first copy.
      if ((queueEntryId == null || queueEntryId.isEmpty) &&
          _queueIndex >= 0 &&
          _queueIndex < _queue.length &&
          matches(_queue[_queueIndex])) {
        _markCurrentQueueIndexPlayed();
        return false;
      }
      index = _queue.indexWhere(matches);
    }
    if (index < 0) {
      return false;
    }
    if (index == _queueIndex) {
      _markCurrentQueueIndexPlayed();
      return false;
    }
    _queueIndex = index;
    _remoteRetry.resetLoadAndFailureState();
    _markCurrentQueueIndexPlayed();
    _publishPlaybackQueue();
    return true;
  }

  void _observePlaybackHistory(PlayerSnapshot snapshot) {
    _playbackHistoryTracker?.update(
      track: _playbackHistoryTrackFor(snapshot),
      status: snapshot.status,
    );
  }

  PlaybackHistoryTrack? _playbackHistoryTrackFor(PlayerSnapshot snapshot) {
    if (snapshot.isExternal ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return null;
    }

    final item = _queue[_queueIndex];
    final local = item.local;
    if (local != null &&
        (snapshot.trackId == local.id ||
            (item.remote != null &&
                _snapshotBelongsToTrack(snapshot, item.remote!)))) {
      return PlaybackHistoryTrackFactory.local(
        snapshot: snapshot.copyWith(trackId: local.id, isRemote: false),
        track: local,
        playRequestId: _playRequestId,
        queueIndex: _queueIndex,
        queueSourceId: _activeLocalQueueSourceId,
        playlistId: PlayerController._playlistIdFromQueueSourceId(_activeLocalQueueSourceId),
        isFavorite: _ctrlRef.read(favoriteTrackIdsProvider).contains(local.id),
      );
    }

    final remote = item.remote;
    if (remote != null) {
      return PlaybackHistoryTrackFactory.remote(
        snapshot: snapshot,
        track: remote,
        expectedQueueEntryId: _currentRemoteQueueEntryId,
      );
    }

    if (local == null) {
      return null;
    }
    return PlaybackHistoryTrackFactory.local(
      snapshot: snapshot,
      track: local,
      playRequestId: _playRequestId,
      queueIndex: _queueIndex,
      queueSourceId: _activeLocalQueueSourceId,
      playlistId: PlayerController._playlistIdFromQueueSourceId(_activeLocalQueueSourceId),
      isFavorite: _ctrlRef.read(favoriteTrackIdsProvider).contains(local.id),
    );
  }

  List<int> _computeUpcomingQueueIndices({int maxTracks = 3}) {
    if (_queue.isEmpty || _queueIndex < 0 || _queueIndex >= _queue.length) {
      return const <int>[];
    }
    if (_shuffleEnabled) {
      _ensureShufflePlan();
      return _shufflePlan
          .where((idx) => idx >= 0 && idx < _queue.length && idx != _queueIndex)
          .take(maxTracks)
          .toList(growable: false);
    }
    final out = <int>[];
    final seen = <int>{_queueIndex};
    for (var offset = 1; offset <= maxTracks; offset++) {
      var idx = _queueIndex + offset;
      if (idx >= _queue.length) {
        if (_repeatMode == PlaybackRepeatMode.all && _queue.length > 1) {
          idx %= _queue.length;
        } else {
          break;
        }
      }
      if (seen.add(idx)) {
        out.add(idx);
      }
    }
    return out;
  }

  void _publishPlaybackQueue() {
    _ctrlRef
        .read(playbackQueueProvider.notifier)
        .replace(
          _queue.map((item) => item.presentation).toList(growable: false),
          _queueIndex,
          upcomingIndices: _computeUpcomingQueueIndices(maxTracks: 6),
          previousIndex: _queueNavigation.peekPreviousIndex(),
        );
  }

  int _nextQueueIndex({required bool automatic}) {
    return _queueNavigation.nextIndex(automatic: automatic);
  }

  void _ensureShufflePlan() {
    _queueNavigation.ensureShufflePlan();
  }

  void _resetShuffleHistory() {
    _queueNavigation.resetShuffleHistory();
  }

  void _markCurrentQueueIndexPlayed() {
    _queueNavigation.markCurrentIndexPlayed();
  }

  PlayerSnapshot _decorateSnapshot(PlayerSnapshot snapshot) {
    final remote = _playingRemoteTrack;
    final cachedRemote =
        remote != null && _isCachedRemoteSnapshot(snapshot, remote);
    final pending = _pendingRemoteSnapshot;
    if (pending != null &&
        !cachedRemote &&
        !_snapshotMatchesPending(snapshot, pending)) {
      return pending.copyWith(
        playWhenReady: _playWhenReady,
        volume: snapshot.volume,
        // Never borrow artwork from the outgoing snapshot while the new
        // remote item is loading; doing so leaves the player showing the
        // previous cover during a mixed local/stream transition.
        thumbnailUrl: pending.thumbnailUrl ?? snapshot.thumbnailUrl,
        shuffleEnabled: _shuffleEnabled,
        shuffleMode: shuffleMode,
        repeatMode: _repeatMode,
      );
    }

    if (remote != null) {
      snapshot = snapshot.copyWith(
        title: remote.title.trim().isEmpty ? snapshot.title : remote.title,
        artist: remote.artist.trim().isEmpty ? snapshot.artist : remote.artist,
        album: remote.album ?? snapshot.album,
        trackId: cachedRemote || (remote.id.isNotEmpty && snapshot.isRemote)
            ? (remote.id.isEmpty ? remote.url : remote.id)
            : snapshot.trackId,
        sourceUrl: remote.url,
        queueEntryId:
            snapshot.queueEntryId ??
            (_snapshotBelongsToTrack(snapshot, remote) || cachedRemote
                ? _currentRemoteQueueEntryId
                : null),
        // just_audio publishes the MediaItem artwork again after the source
        // is loaded. Keep the artwork selected by the search result instead
        // of allowing extractor metadata to swap in another crop mid-load.
        thumbnailUrl: _stableRemoteThumbnail(remote, snapshot.thumbnailUrl),
        duration: remote.duration ?? snapshot.duration,
        isRemote: true,
      );
    }

    final fallbackNotice = _fallbackNoticeFor(_playRequestId);
    if (fallbackNotice != null && remote != null) {
      if (snapshot.status == PlayerStatus.playing ||
          snapshot.status == PlayerStatus.paused) {
        _clearRemoteFallbackNotice(_playRequestId);
      } else if (snapshot.status == PlayerStatus.failed &&
          _isFallbackInnerTubeStream(remote)) {
        // The definitive fallback failure can now be reported by the retry
        // path; the previous source's recovery notice is no longer relevant.
        _clearRemoteFallbackNotice(_playRequestId);
      }
    }

    return snapshot.copyWith(
      playWhenReady: _playWhenReady,
      shuffleEnabled: _shuffleEnabled,
      shuffleMode: shuffleMode,
      repeatMode: _repeatMode,
    );
  }

  String? _stableRemoteThumbnail(TrackInfo track, [String? fallback]) {
    if (_queueIndex >= 0 && _queueIndex < _queue.length) {
      final saved = _queue[_queueIndex].local?.thumbnailPath?.trim();
      if (saved != null && saved.isNotEmpty) return saved;
    }
    return PlaybackIdentity.stableRemoteThumbnail(track, fallback);
  }

  bool _isCachedRemoteSnapshot(PlayerSnapshot snapshot, TrackInfo remote) {
    return PlaybackIdentity.cachedRemoteSnapshot(snapshot, remote);
  }

  bool _snapshotMatchesPending(
    PlayerSnapshot snapshot,
    PlayerSnapshot pending,
  ) {
    return PlaybackIdentity.snapshotMatchesPending(snapshot, pending);
  }

  TrackInfo? get _currentRemoteTrack {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) {
      return null;
    }
    return _queue[_queueIndex].remote;
  }

  TrackInfo? get _playingRemoteTrack =>
      _activePlaybackIsRemote ? _currentRemoteTrack : null;

  void _rememberPreparedAudioSource(RemotePlaybackSource source) {
    if (_disposed) return;
    _preparedRemoteAudioSources[source.queueEntryId] = source;
  }

  void _syncPlaybackOptions() {
    final snapshot =
        _ctrlState.value ?? _ctrlRef.read(playerServiceProvider).currentSnapshot;
    _ctrlState = AsyncData(_decorateSnapshot(snapshot));
    unawaited(_syncNativePlaybackOptions());
  }

  Future<void> _syncNativePlaybackOptions() {
    final desiredShuffle = _useNativeLocalQueue ? _shuffleEnabled : false;
    final desiredRepeat = _useNativeLocalQueue
        ? _repeatMode
        : PlaybackRepeatMode.off;
    return _playbackOptionsSync.synchronize(
      isDisposed: () => _disposed,
      service: () => _ctrlRef.read(playerServiceProvider),
      shuffleEnabled: desiredShuffle,
      repeatMode: desiredRepeat,
      onSuccess: () => _ctrlRef.read(playerActionFailureProvider.notifier).clear(),
      onFailure: (error, stackTrace) {
        debugPrint('Playback option sync failed: $error\n$stackTrace');
        _ctrlRef
            .read(playerActionFailureProvider.notifier)
            .report(
              PlayerActionFailure(
                action: 'sync_playback_options',
                error: error,
                stackTrace: stackTrace,
              ),
            );
      },
    );
  }

  void _maybeHandleCompletion(PlayerSnapshot snapshot) {
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      // En modo control remoto, no procesamos completaciones de reproducción locales:
      // el audio se reproduce y finaliza exclusivamente en el altavoz activo.
      return;
    }
    if (_explicitlyStopped ||
        _userPaused ||
        _changingLocalTrack ||
        (snapshot.status == PlayerStatus.failed && snapshot.isRemote) ||
        (snapshot.status != PlayerStatus.stopped &&
            snapshot.status != PlayerStatus.completed &&
            snapshot.status != PlayerStatus.failed) ||
        snapshot.trackId == null ||
        _queue.isEmpty ||
        _queueIndex < 0 ||
        _handlingCompletion) {
      return;
    }

    final completionNavigationGeneration = _queueNavigationGeneration;
    final completionQueueIndex = _queueIndex;
    final completionTrackId = snapshot.trackId!;
    final completionQueueEntryId = snapshot.queueEntryId?.trim();
    final completionSourceUrl = snapshot.sourceUrl?.trim();
    final completionToken = Object();
    _completionToken = completionToken;
    Future<void>(() async {
      try {
        // A native/crossfade handoff may publish the successor after the
        // outgoing backend has already queued its terminal snapshot. Never let
        // that stale completion advance from the newly selected item or reopen
        // it from position zero.
        if (!_isCurrentTerminalOccurrence(
          navigationGeneration: completionNavigationGeneration,
          queueIndex: completionQueueIndex,
          trackId: completionTrackId,
          queueEntryId: completionQueueEntryId,
          sourceUrl: completionSourceUrl,
        )) {
          return;
        }
        await playNext(automatic: true);
      } finally {
        if (identical(_completionToken, completionToken)) {
          _completionToken = null;
        }
      }
    });
  }

  bool _isCurrentTerminalOccurrence({
    required int navigationGeneration,
    required int queueIndex,
    required String trackId,
    required String? queueEntryId,
    required String? sourceUrl,
  }) {
    if (_disposed ||
        _explicitlyStopped ||
        navigationGeneration != _queueNavigationGeneration ||
        queueIndex != _queueIndex) {
      return false;
    }

    // Compare the same decorated representation that scheduled this task.
    // Cached remote sources intentionally have a private native track id and
    // file URL, while the controller publishes their canonical catalog
    // identity. Reading the raw service snapshot here would incorrectly
    // suppress every legitimate cached-track completion.
    final current = _ctrlState.value;
    if (current == null ||
        (current.status != PlayerStatus.stopped &&
            current.status != PlayerStatus.completed &&
            current.status != PlayerStatus.failed) ||
        current.trackId != trackId) {
      return false;
    }
    final currentQueueEntryId = current.queueEntryId?.trim();
    if (currentQueueEntryId != queueEntryId) {
      return false;
    }
    return current.sourceUrl?.trim() == sourceUrl;
  }
}

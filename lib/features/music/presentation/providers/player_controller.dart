part of 'music_providers.dart';

enum _LocalPlaybackAttempt { played, unavailable, cancelled }

class _InterruptedLiveQueuePlayback {
  const _InterruptedLiveQueuePlayback({
    required this.items,
    required this.index,
    required this.position,
  });

  final List<_QueueItem> items;
  final int index;
  final Duration position;
}

class _SuspendedLivePlayback {
  const _SuspendedLivePlayback({
    required this.items,
    required this.index,
    required this.snapshot,
    required this.useNativeLocalQueue,
    required this.activePlaybackIsRemote,
    required this.localSourceId,
    required this.remoteSourceId,
    required this.previousRemoteTrack,
    required this.shuffleEnabled,
    required this.repeatMode,
    required this.playedIndices,
    required this.shufflePlan,
    required this.recommendations,
  });

  final List<_QueueItem> items;
  final int index;
  final PlayerSnapshot snapshot;
  final bool useNativeLocalQueue;
  final bool activePlaybackIsRemote;
  final String? localSourceId;
  final String? remoteSourceId;
  final TrackInfo? previousRemoteTrack;
  final bool shuffleEnabled;
  final PlaybackRepeatMode repeatMode;
  final Set<int> playedIndices;
  final List<int> shufflePlan;
  final RecommendationQueueExtensionSnapshot? recommendations;
}

class PlayerController extends AsyncNotifier<PlayerSnapshot> {
  PlayerController({RemotePrefetchCoordinator? remotePrefetchCoordinator})
    : _remotePrefetch =
          remotePrefetchCoordinator ?? RemotePrefetchCoordinator();

  static const _playlistQueueSourcePrefix = 'playlist:';
  static const downloadedLibraryQueueSourceId = 'library:downloads';
  static const String liveQueueSourceId = 'tiktok-live';
  static const _remoteCacheTrackIdPrefix =
      PlaybackIdentity.remoteCacheTrackIdPrefix;
  static const _remotePrefetchDepth = 3;
  static const _recommendationQueueExtensionThreshold = 3;

  final QueueNavigationState<_QueueItem> _queueNavigation =
      QueueNavigationState<_QueueItem>(
        lookAheadDepth: _remotePrefetchDepth,
        artistKeyOf: (item) =>
            (item.remote?.artist ?? item.local?.artist ?? '')
                .trim()
                .toLowerCase(),
      );

  List<_QueueItem> get _queue => _queueNavigation.items;
  set _queue(List<_QueueItem> value) => _queueNavigation.replaceItems(value);
  int get _queueIndex => _queueNavigation.currentIndex;
  set _queueIndex(int value) => _queueNavigation.currentIndex = value;
  bool get _shuffleEnabled => _queueNavigation.shuffleEnabled;
  set _shuffleEnabled(bool value) => _queueNavigation.shuffleEnabled = value;
  PlaybackRepeatMode get _repeatMode => _queueNavigation.repeatMode;
  set _repeatMode(PlaybackRepeatMode value) =>
      _queueNavigation.repeatMode = value;
  Set<int> get _shufflePlayedIndices => _queueNavigation.playedIndices;
  List<int> get _shufflePlan => _queueNavigation.shufflePlan;
  Object? _completionToken;
  bool get _handlingCompletion => _completionToken != null;
  int? _changingLocalTrackRequestId;
  int? _remoteSelectionPauseRequestId;
  bool _explicitlyStopped = false;
  bool _playWhenReady = false;
  bool _userPaused = false;
  bool _awaitingPlayback = false;
  bool _nativeLoadIntentObserved = false;
  bool _resumeNeedsReload = false;
  DateTime? _lastPlayRequestAt;
  Duration? _resumePlaybackPosition;
  DateTime _lastResumePersistAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastPersistedTrackKey;
  int _lastPersistedPositionMs = -1;
  PlayerSnapshot? _lastSnapshotForPersist;
  ({int requestId, Duration position})? _pendingLiveRestorePosition;
  Timer? _playbackRecoveryTimer;
  Timer? _remoteClockTimer;
  Timer? _networkHandoffDebounceTimer;
  AudioNetworkKind _lastSettledConnectedNetwork = AudioNetworkKind.unknown;
  int _networkHandoffGeneration = 0;
  bool _useNativeLocalQueue = true;
  bool _activePlaybackIsRemote = false;
  // En modo mando a distancia la cola vive aquí, pero el audio lo pone el
  // altavoz remoto. Por eso el avance automático lo dispara la señal de
  // "canción terminada" que llega del par, nunca el reproductor local
  // (deliberadamente pausado). Se guarda la canción ya avanzada para no
  // repetir la orden con cada refresco de estado.
  String? _lastRemoteAdvanceTrackId;
  bool _remoteAdvanceInFlight = false;
  String? _hybridLocalFallbackEntryId;
  String? _pendingHybridLocalFailureEntryId;
  String? _activeLocalQueueSourceId;
  String? _activeRemoteQueueSourceId;
  _SuspendedLivePlayback? _suspendedLivePlayback;
  _InterruptedLiveQueuePlayback? _interruptedLiveQueuePlayback;
  final Set<VoidCallback> _liveQueueCompletionListeners = {};
  Completer<void>? _liveQueueRestoration;

  void addLiveQueueCompletionListener(VoidCallback listener) {
    _liveQueueCompletionListeners.add(listener);
  }

  void removeLiveQueueCompletionListener(VoidCallback listener) {
    _liveQueueCompletionListeners.remove(listener);
  }

  Future<void> waitForLiveQueueRestoration() =>
      _liveQueueRestoration?.future ?? Future<void>.value();

  bool get isLiveQueueActive =>
      _activeLocalQueueSourceId == liveQueueSourceId ||
      _activeRemoteQueueSourceId == liveQueueSourceId;
  int _playRequestId = 0;
  int _seekRequestId = 0;
  final _PlaybackOptionsSyncCoordinator _playbackOptionsSync =
      _PlaybackOptionsSyncCoordinator();
  final SessionSkipFeedbackTracker _sessionSkipFeedback =
      SessionSkipFeedbackTracker();

  bool _isAutoplayRadioSourceId(String? sourceId) {
    if (sourceId == null || sourceId.isEmpty) return false;
    return sourceId.startsWith('personalized-home:') ||
        sourceId.startsWith('home-') ||
        sourceId.startsWith('related:') ||
        sourceId.startsWith('radio:') ||
        sourceId.startsWith('search-radio:') ||
        sourceId.startsWith('voice-search:') ||
        sourceId.startsWith('shared-link:') ||
        sourceId.startsWith('auto-radio:') ||
        sourceId.startsWith('echo-radio:') ||
        sourceId.startsWith('version-radio:') ||
        sourceId.startsWith('featured-hero:');
  }
  final _RemoteQueueEntryIdentityCoordinator _remoteQueueEntries =
      _RemoteQueueEntryIdentityCoordinator();
  final RemotePlaybackRetryCoordinator _remoteRetry =
      RemotePlaybackRetryCoordinator();
  int? _liveTerminalAdvanceScheduledRequestId;
  TrackInfo? _previousRemoteTrackForCache;
  PlayerSnapshot? _pendingRemoteSnapshot;
  QualifiedPlaybackHistoryTracker? _playbackHistoryTracker;
  LocalDatabaseShutdownRegistration? _playbackHistoryShutdownRegistration;
  bool _recommendationHistorySuspended = false;
  final RemotePrefetchCoordinator _remotePrefetch;
  final Map<String, RemotePlaybackSource> _preparedRemoteAudioSources = {};
  ({Object token, String entryId, int requestId})? _audioQualityUpgradeJob;
  String? _lastAudioQualityUpgradeKey;
  String? _audioQualityNetworkRetrySelection;
  int _audioQualityNetworkRetryCount = 0;

  Ref get _audioSourceRef => ref;

  void _publishAudioSourceSnapshot(PlayerSnapshot snapshot) {
    state = AsyncData(_decorateSnapshot(snapshot));
  }

  Future<void> _crossfadeConfigurationTail = Future<void>.value();
  Future<void> _skipSilenceConfigurationTail = Future<void>.value();
  Future<void> _playbackSpeedConfigurationTail = Future<void>.value();
  Future<void> _audioEffectsConfigurationTail = Future<void>.value();
  final _CrossfadePreparationCoordinator _crossfadePreparation =
      _CrossfadePreparationCoordinator();
  final PlaybackPreloadCoordinator _playbackPreloader =
      PlaybackPreloadCoordinator();
  Future<void>? _nextNavigationInFlight;
  DateTime? _nextNavigationStartedAt;
  static const _nextNavigationMaxWait = Duration(milliseconds: 900);
  int _queueNavigationGeneration = 0;
  final RecommendationQueueExtensionCoordinator _recommendationExtension =
      RecommendationQueueExtensionCoordinator();
  bool _disposed = false;

  bool get _changingLocalTrack => _changingLocalTrackRequestId != null;

  @override
  Future<PlayerSnapshot> build() async {
    final service = ref.watch(playerServiceProvider);
    _activePlaybackIsRemote = service.currentSnapshot.isRemote;
    _playWhenReady = service.currentSnapshot.wantsToPlay;
    ref.listen<({bool enabled, Duration duration})?>(
      settingsControllerProvider.select((settings) {
        final value = settings.asData?.value;
        return value == null
            ? null
            : (
                enabled: value.crossfadeEnabled,
                duration: value.crossfadeDuration,
              );
      }),
      (previous, next) {
        if (next != null) {
          _scheduleCrossfadeConfiguration(
            enabled: next.enabled,
            duration: next.duration,
            prepareWhenEnabled:
                next.enabled && (previous == null || !previous.enabled),
          );
        }
      },
      fireImmediately: true,
    );
    ref.listen<bool?>(
      settingsControllerProvider.select(
        (settings) => settings.asData?.value.skipSilenceEnabled,
      ),
      (previous, next) {
        if (next != null && next != previous) {
          _scheduleSkipSilenceConfiguration(next);
        }
      },
      fireImmediately: true,
    );
    ref.listen<double?>(
      settingsControllerProvider.select(
        (settings) => settings.asData?.value.playbackSpeed,
      ),
      (previous, next) {
        if (next != null &&
            (previous != null
                ? next != previous
                : (next - defaultPlaybackSpeed).abs() > 0.001)) {
          _schedulePlaybackSpeedConfiguration(next);
        }
      },
      fireImmediately: true,
    );
    ref.listen<EqualizerSettings?>(
      settingsControllerProvider.select(
        (settings) => settings.asData?.value.equalizer,
      ),
      (previous, next) {
        if (next != null &&
            (previous != null ? next != previous : next.hasActiveProcessing)) {
          _scheduleAudioEffectsConfiguration(next);
        }
      },
      fireImmediately: true,
    );
    // `ref.listen(inutilPlaybackSyncProvider, …)` hacía que este controller y
    // `inutilPlaybackSyncProvider` se escucharan el uno al otro: el proveedor
    // de sincronización escucha al reproductor (`firebase_sync_providers.dart`)
    // y el reproductor escuchaba al proveedor. Riverpod sólo lo detecta en
    // `kDebugMode` (`riverpod-3.4.3/lib/src/core/element.dart:1003`,
    // `Ref._debugAssertCanDependOn`), por eso el APK de release funcionaba y
    // las pruebas no. Medido con un `ProviderObserver`: `PlayerController`
    // caía en `AsyncError` con `CircularDependencyError`
    // (`ChangeNotifierProvider<InutilPlaybackSyncService>` →
    // `AsyncNotifierProvider<PlayerController>` → el mismo proveedor) y
    // `tester.pumpWidget(_testApp())` no retornaba nunca
    // (`timeout 110 flutter test test/widget_test.dart --plain-name 'renders
    // Inutix Music shell'` → EXIT=124 también sobre el commit sin mis cambios,
    // o sea la traba era preexistente). El proveedor devuelve
    // `InutilPlaybackSyncService.instance`, así que suscribirse al singleton
    // notifica lo mismo en el mismo momento, pero no registra dependencia
    // riverpod: el ciclo desaparece y el grafo queda en un solo sentido.
    final syncService = InutilPlaybackSyncService.instance;
    void stopRemoteClockTimer() {
      _remoteClockTimer?.cancel();
      _remoteClockTimer = null;
    }

    void syncRemoteClockTimer(bool shouldTick) {
      if (!shouldTick) {
        stopRemoteClockTimer();
        return;
      }
      if (_remoteClockTimer != null) return;
      _remoteClockTimer = Timer.periodic(const Duration(milliseconds: 500), (
        _,
      ) {
        if (_disposed) {
          stopRemoteClockTimer();
          return;
        }
        final current = state.value;
        final remote = syncService.remoteSession;
        if (current == null ||
            !current.isRemote ||
            syncService.isCurrentDeviceActive ||
            remote == null ||
            !remote.isPlaying) {
          stopRemoteClockTimer();
          return;
        }
        final nextPos = Duration(milliseconds: remote.estimatedPositionMs);
        if ((current.position - nextPos).inMilliseconds.abs() >= 250) {
          state = AsyncData(current.copyWith(position: nextPos));
        }
      });
    }

    var wasMirroringRemoteSpeaker = false;

    void handleSyncServiceChange() {
      if (_disposed) {
        stopRemoteClockTimer();
        return;
      }
      final remote = syncService.remoteSession;
      final current = state.value;

      if (syncService.isCurrentDeviceActive) {
        stopRemoteClockTimer();
        // Somos el altavoz activo: lo que reporte otro par no pisa nuestro
        // estado local. Sólo limpiamos el espejo cuando veníamos espejando a
        // otro altavoz Connect (no cuando reproducimos YouTube localmente, que
        // también tiene `current.isRemote == true`).
        if (wasMirroringRemoteSpeaker &&
            current != null &&
            current.status == PlayerStatus.playing &&
            service.currentSnapshot.status != PlayerStatus.playing) {
          state = AsyncData(
            current.copyWith(
              status: service.currentSnapshot.status,
              playWhenReady: false,
              position: service.currentSnapshot.position,
              isRemote: false,
            ),
          );
        }
        wasMirroringRemoteSpeaker = false;
        return;
      }

      if (remote == null || remote.trackId.isEmpty) {
        stopRemoteClockTimer();
        // Perdimos de vista la sesión del altavoz: el mando muestra la
        // verdad de su propio motor (silencioso), no el último estado
        // espejado que se había quedado pegado en pantalla.
        if (wasMirroringRemoteSpeaker && current != null) {
          state = AsyncData(
            current.copyWith(
              status: service.currentSnapshot.status,
              playWhenReady: false,
              position: service.currentSnapshot.position,
              isRemote: false,
            ),
          );
        }
        wasMirroringRemoteSpeaker = false;
        return;
      }

      // Si acabamos de recibir una orden remota para reproducir AQUÍ, no
      // cancelar la carga en curso ni espejar la sesión saliente.
      if (syncService.isPlaybackRouteSuppressed) {
        return;
      }

      wasMirroringRemoteSpeaker = true;

      // Si otro dispositivo es el altavoz activo, nuestro motor local jamás
      // debe quedarse sonando en segundo plano ("canción fantasma").
      if (service.currentSnapshot.status == PlayerStatus.playing ||
          _playWhenReady ||
          _awaitingPlayback) {
        _userPaused = true;
        _releasePlaybackIntent();
        if (_awaitingPlayback || _changingLocalTrack) {
          _cancelPendingPlaybackForPause();
        }
        unawaited(service.pause());
      }

      final newStatus = remote.isPlaying
          ? PlayerStatus.playing
          : PlayerStatus.paused;
      final newRepeat = switch (remote.repeatMode.toLowerCase()) {
        'all' => PlaybackRepeatMode.all,
        'one' => PlaybackRepeatMode.one,
        _ => PlaybackRepeatMode.off,
      };
      _shuffleEnabled = remote.shuffleEnabled;
      _repeatMode = newRepeat;
      final newPosition = Duration(milliseconds: remote.estimatedPositionMs);
      syncRemoteClockTimer(remote.isPlaying);
      if (current != null &&
          current.isRemote &&
          current.trackId == remote.trackId &&
          current.status == newStatus &&
          current.shuffleEnabled == remote.shuffleEnabled &&
          current.repeatMode == newRepeat &&
          (current.volume - remote.volume).abs() < 0.02 &&
          (current.position - newPosition).inMilliseconds.abs() < 900) {
        return;
      }
      state = AsyncData(
        (current ?? service.currentSnapshot).copyWith(
          trackId: remote.trackId,
          title: remote.title,
          artist: remote.artist,
          album: remote.album,
          thumbnailUrl: remote.thumbnailUrl,
          status: newStatus,
          playWhenReady: remote.isPlaying,
          position: newPosition,
          duration: remote.durationMs > 0
              ? Duration(milliseconds: remote.durationMs)
              : current?.duration,
          volume: remote.volume,
          shuffleEnabled: remote.shuffleEnabled,
          repeatMode: newRepeat,
          isRemote: true,
        ),
      );
      // Hecho el espejo del estado remoto, comprobamos si el altavoz terminó
      // su canción: la cola vive en el mando, que es quien debe elegir la
      // siguiente pista y encaminársela.
      _maybeAdvanceForRemoteCompletion(remote);
    }

    syncService.addListener(handleSyncServiceChange);
    ref.onDispose(() => syncService.removeListener(handleSyncServiceChange));
    final initialSnapshot = _decorateSnapshot(service.currentSnapshot);
    final historySink = ref.read(playbackHistorySinkProvider);
    final historyTracker = QualifiedPlaybackHistoryTracker(
      onWrite: (write) async {
        await historySink.persist(write);
        if (!_disposed && write.isInitialQualification) {
          ref
            ..invalidate(historyProvider)
            ..invalidate(homeRecommendationsProvider);
        }
      },
    );
    final historyShutdownRegistration = ref
        .read(localDatabaseShutdownCoordinatorProvider)
        .register(historyTracker.dispose);
    final previousHistoryTracker = _playbackHistoryTracker;
    final previousHistoryShutdownRegistration =
        _playbackHistoryShutdownRegistration;
    _playbackHistoryTracker = historyTracker;
    _playbackHistoryShutdownRegistration = historyShutdownRegistration;
    if (previousHistoryTracker != null) {
      unawaited(
        previousHistoryShutdownRegistration?.dispose() ??
            previousHistoryTracker.dispose(),
      );
    }
    ref.listen<bool?>(
      settingsControllerProvider.select(
        (settings) => settings.asData?.value.recommendationHistoryEnabled,
      ),
      (previous, next) {
        if (_recommendationHistorySuspended || next != true) {
          unawaited(historyTracker.setEnabled(false));
          return;
        }
        unawaited(() async {
          await historyTracker.setEnabled(true);
          if (_disposed ||
              _recommendationHistorySuspended ||
              !identical(_playbackHistoryTracker, historyTracker)) {
            return;
          }
          final current = state.value ?? service.currentSnapshot;
          _observePlaybackHistory(_decorateSnapshot(current));
        }());
      },
      fireImmediately: true,
    );
    final activeRemoteSource =
        (initialSnapshot.isRemote ||
            initialSnapshot.trackId?.startsWith(_remoteCacheTrackIdPrefix) ==
                true)
        ? initialSnapshot.sourceUrl?.trim()
        : null;
    unawaited(
      ref
          .read(remotePlaybackCacheProvider)
          .prepareSession(
            protectedSourceUrls: [
              if (activeRemoteSource != null && activeRemoteSource.isNotEmpty)
                activeRemoteSource,
            ],
          ),
    );
    final subscription = service.snapshotStream.listen((snapshot) {
      if (_disposed) {
        return;
      }
      final sync = InutilPlaybackSyncService.instance;
      if (!sync.isCurrentDeviceActive) {
        // En modo control remoto, este dispositivo actúa como mando a distancia (Spotify Connect).
        // El audio suena en el equipo remoto (PC) y el estado de la UI es gobernado
        // exclusivamente por InutilPlaybackSyncService. Los snapshots del reproductor local
        // (que permanece inactivo en 0:00) NO deben pisar el estado remoto en la UI ni generar parpadeos.
        return;
      }
      if (snapshot.status == PlayerStatus.paused &&
          _remoteSelectionPauseRequestId == _playRequestId) {
        // This acknowledges pausing the outgoing source for a manual skip.
        // It is not a pause of the newly selected song, even when a repeated
        // song or wrapped queue has the same identity as the outgoing source.
        return;
      }
      if (snapshot.status == PlayerStatus.playing &&
          _remoteSelectionPauseRequestId == _playRequestId &&
          (_pendingRemoteSnapshot == null ||
              _snapshotMatchesPending(snapshot, _pendingRemoteSnapshot!))) {
        _remoteSelectionPauseRequestId = null;
      }
      if (_explicitlyStopped && _queue.isEmpty) return;
      if ((_userPaused && snapshot.status == PlayerStatus.playing) ||
          (_explicitlyStopped &&
              snapshot.status != PlayerStatus.stopped &&
              snapshot.status != PlayerStatus.idle)) {
        return;
      }
      if (_resumeNeedsReload && !_playWhenReady) {
        // The selected song was paused/cancelled before its source activated.
        // Native callbacks can still describe the outgoing source; keep the
        // selected metadata until an explicit resume or a new selection.
        return;
      }
      final internalRemoteTransition =
          _isNativeRemoteQueueSnapshot(snapshot) ||
          _isCrossfadeRemoteQueueSnapshot(snapshot);
      if (!internalRemoteTransition && _isStaleRemoteSnapshot(snapshot)) {
        return;
      }
      final previousRemoteTrack = _playingRemoteTrack;
      final failedCachedRemote =
          snapshot.status == PlayerStatus.failed &&
          previousRemoteTrack != null &&
          _isCachedRemoteSnapshot(snapshot, previousRemoteTrack);
      if (failedCachedRemote &&
          _remoteRetry.invalidatedCacheIdentity ==
              _remoteTrackIdentity(previousRemoteTrack)) {
        // MediaKit may report the same failed open through both its Future
        // and error stream. The Future path is already replacing this cache
        // source with the network stream.
        return;
      }
      // A remote-to-remote handoff can briefly publish the outgoing native
      // item as stopped (or as a local/idle snapshot) before the replacement
      // source is ready.  That snapshot belongs to the previous selection;
      // allowing it through would move `_queueIndex` back and cancel the new
      // resolver, making the Next button appear to do nothing until the old
      // song completes.  Keep the pending selection authoritative until the
      // backend identifies that same queue entry/track.
      final pendingRemote = _pendingRemoteSnapshot;
      final activeRemote = _playingRemoteTrack;
      if (!internalRemoteTransition &&
          pendingRemote != null &&
          !_snapshotMatchesPending(snapshot, pendingRemote) &&
          !(activeRemote != null &&
              _isCachedRemoteSnapshot(snapshot, activeRemote))) {
        return;
      }
      final queueIndexChanged = _syncQueueIndexFromSnapshot(snapshot);
      if (snapshot.isRemote) {
        _activePlaybackIsRemote = true;
        final currentRemote = _playingRemoteTrack;
        if (currentRemote != null &&
            _snapshotBelongsToTrack(snapshot, currentRemote)) {
          _hybridLocalFallbackEntryId = null;
          _pendingHybridLocalFailureEntryId = null;
        }
      } else if (_snapshotMatchesCurrentLocal(snapshot)) {
        // Stopping/configuring the rejected local backend can emit more local
        // snapshots while its catalog stream fallback is already starting.
        // Do not hand ownership back to the stale local representation.
        if (_hybridLocalFallbackEntryId == null) {
          _activePlaybackIsRemote = false;
        }
      }
      if (queueIndexChanged && snapshot.isRemote) {
        _resetQueueNavigation();
        // ExoPlayer did not reload, but every pending resolver/cache operation
        // still belongs to the previous logical track and must become stale.
        _playRequestId++;
        _pendingRemoteSnapshot = null;
        _remoteRetry.resetLoadAndFailureState();
        _previousRemoteTrackForCache = previousRemoteTrack;
      }
      if (_maybeRecoverHybridLocalFailure(snapshot)) {
        return;
      }
      if (_isDuplicateTerminalRemoteFailureSnapshot(snapshot) ||
          _isRemoteFailureRecoveryInFlightSnapshot(snapshot)) {
        return;
      }
      final playbackWasRequested = _playWhenReady;
      _observeNativePlaybackIntent(snapshot);
      var decorated = _decorateSnapshot(snapshot);
      // A failed source can be replaced automatically. Start that recovery
      // before publishing the backend failure so a transient aborted load
      // never flashes as a terminal error while the next source is prepared.
      final recovering = _maybeRecoverRemoteFailure(
        decorated,
        failedCachedRemote: failedCachedRemote,
      );
      if (!recovering) {
        if (snapshot.status == PlayerStatus.failed) {
          _updateTerminalPlaybackIntent();
          decorated = decorated.copyWith(playWhenReady: _playWhenReady);
        }
        _observePlaybackHistory(decorated);
        state = AsyncData(decorated);
        _maybePersistPlaybackSession(decorated);
        _maybeStartAudioQualityUpgrade(decorated);
      }
      if (queueIndexChanged && decorated.isRemote) {
        _remotePrefetch.invalidate();
        unawaited(_warmUpcomingRemoteTracks(_playRequestId));
      } else if (queueIndexChanged) {
        _resetQueueNavigation();
        unawaited(_stageLocalCrossfade());
      }
      if (queueIndexChanged) {
        unawaited(_maybeExtendRecommendationQueue());
      }
      if (!recovering && playbackWasRequested) {
        _maybeHandleCompletion(decorated);
      }
    });
    StreamSubscription<AudioNetworkKind>? networkSubscription;
    if (!AppPlatform.isFlutterTest) {
      final networkMonitor = ref.read(audioNetworkMonitorProvider);
      // Seed the initial transport state so PlaybackNetworkPressure knows
      // immediately whether we started on fast Wi-Fi or cellular data.
      unawaited(
        networkMonitor.current().then((initialKind) {
          if (_disposed) return;
          if (initialKind == AudioNetworkKind.wifi ||
              initialKind == AudioNetworkKind.mobile) {
            _lastSettledConnectedNetwork = initialKind;
          }
        }),
      );
      networkSubscription = networkMonitor.changes.listen((nextKind) {
        if (_disposed) return;
        _onNetworkTransportEvent(nextKind);
      });
    }
    final resumeStore = ref.read(playbackResumeStoreProvider);
    ref.onDispose(() {
      // Every asynchronous continuation checks this generation before it can
      // publish or persist work. Invalidate it before the provider and player
      // service are torn down so late completions become harmless.
      _disposed = true;
      _playRequestId++;
      _remoteQueueEntries.invalidate();
      _playbackOptionsSync.invalidate();
      _crossfadePreparation.invalidate();
      _recommendationExtension.invalidate();
      _remotePrefetch.dispose();
      _cancelPlaybackRecoveryTimer();
      _networkHandoffDebounceTimer?.cancel();
      _networkHandoffDebounceTimer = null;
      _networkHandoffGeneration++;
      _remoteClockTimer?.cancel();
      _remoteClockTimer = null;
      _liveQueueCompletionListeners.clear();
      _suspendedLivePlayback = null;
      _interruptedLiveQueuePlayback = null;
      final restoration = _liveQueueRestoration;
      _liveQueueRestoration = null;
      if (restoration != null && !restoration.isCompleted) {
        restoration.complete();
      }
      _changingLocalTrackRequestId = null;
      final cachedSession = _buildSavedPlaybackSession(
        _lastSnapshotForPersist,
      );
      if (cachedSession != null) {
        unawaited(resumeStore.save(cachedSession));
      }
      unawaited(historyShutdownRegistration.dispose());
      unawaited(subscription.cancel());
      unawaited(networkSubscription?.cancel() ?? Future<void>.value());
    });
    final restoredSnapshot = await _restoreSavedPlaybackSessionIfEmpty(
      initialSnapshot,
    );
    return restoredSnapshot ?? initialSnapshot;
  }

  /// Handles live transport changes (`Wi-Fi <-> Mobile <-> Offline`).
  ///
  /// On Android, toggling Wi-Fi off frequently emits `wifi -> offline -> mobile`
  /// within ~200-500 ms. Debouncing briefly coalesces that flicker into one
  /// clean handoff that:
  ///  1. Flushes zombie `HttpClient` keep-alive sockets bound to the dead radio
  ///     and resets transient provider cooldowns.
  ///  2. Invalidates IP-bound cached stream URLs (`&ip=...`) and queued prefetches.
  ///  3. Seamlessly hot-swaps the active remote HTTP stream onto the new network
  ///     via secondary deck promotion (or clean re-resolve if already buffering)
  ///     without touching local/downloaded files.
  void _onNetworkTransportEvent(AudioNetworkKind nextKind) {
    if (_disposed) return;
    if (nextKind == AudioNetworkKind.mobile) {
      // Immediately pause background disk cache warmups so cellular gives 100%
      // bandwidth to live audio.
      ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    } else if (nextKind == AudioNetworkKind.offline) {
      _networkHandoffDebounceTimer?.cancel();
      _networkHandoffDebounceTimer = null;
      return;
    }

    if (nextKind != AudioNetworkKind.wifi &&
        nextKind != AudioNetworkKind.mobile) {
      return;
    }

    final previousConnected = _lastSettledConnectedNetwork;
    final switchedRadio =
        previousConnected != AudioNetworkKind.unknown &&
        previousConnected != nextKind;

    _networkHandoffDebounceTimer?.cancel();
    _networkHandoffDebounceTimer = Timer(
      const Duration(milliseconds: 550),
      () {
        if (_disposed) return;
        _networkHandoffDebounceTimer = null;
        unawaited(
          _applySettledNetworkTransport(
            nextKind,
            switchedRadio: switchedRadio,
          ),
        );
      },
    );
  }

  @visibleForTesting
  Future<void> handleNetworkTransportChangedForTesting(
    AudioNetworkKind nextKind, {
    bool switchedRadio = true,
  }) => _applySettledNetworkTransport(nextKind, switchedRadio: switchedRadio);

  Future<void> _applySettledNetworkTransport(
    AudioNetworkKind nextKind, {
    required bool switchedRadio,
  }) async {
    if (_disposed) return;
    final handoffGen = ++_networkHandoffGeneration;
    _lastSettledConnectedNetwork = nextKind;

    if (nextKind == AudioNetworkKind.mobile) {
      ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    } else if (nextKind == AudioNetworkKind.wifi) {
      _lastAudioQualityUpgradeKey = null;
    }

    if (switchedRadio) {
      debugPrint(
        'InutilPlayback: Live network handoff settled -> ${nextKind.name}; '
        'flushing sockets, IP-bound URL caches, and prefetched remote queue',
      );
      // 1. Invalidate all cached IP-bound stream URLs so upcoming tracks and
      //    re-resolutions never reuse a dead Wi-Fi/mobile IP signature.
      await ref.read(remoteTrackResolverProvider).invalidateForNetworkChange();
      if (_disposed || handoffGen != _networkHandoffGeneration) return;

      // 2. Drop zombie keep-alive sockets and transient cooldowns across every
      //    audio & visual resolver.
      final resolver = ref.read(audioStreamResolverProvider);
      if (resolver is NetworkResettableAudioStreamResolver) {
        (resolver as NetworkResettableAudioStreamResolver).resetNetworkState();
      }
      VideoPreviewResolver.resetSharedHttpClient();
      AppleAnimatedArtworkResolver.resetSharedHttpClient();
      SpotifyCanvasResolver.resetSharedHttpClient();
      InutixSmartCacheService.resetSharedHttpClient();

      // 3. Clear prefetched ExoPlayer items (resolved on the old IP).
      _remotePrefetch.invalidate();
      _lastAudioQualityUpgradeKey = null;
    }

    // 4. Recover or proactively hot-swap active remote playback.
    final current = state.value;
    if (current == null ||
        _userPaused ||
        _explicitlyStopped ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return;
    }
    if (current.status == PlayerStatus.failed) {
      unawaited(resume());
      return;
    }
    if (!switchedRadio) return;

    final track = _playingRemoteTrack;
    final entryId = _currentRemoteQueueEntryId;
    if (track == null || entryId == null || !_activePlaybackIsRemote) return;

    // Never touch tracks already playing from a complete local cache file.
    final prepared = _preparedRemoteAudioSources[entryId];
    if (prepared != null && prepared.uri.scheme == 'file') {
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
      return;
    }

    if (current.status != PlayerStatus.playing &&
        current.status != PlayerStatus.loading) {
      return;
    }

    final requestId = _playRequestId;
    if (_isRemoteRecoveryInFlight(requestId, entryId) ||
        _isRemoteRetryInFlight(track, requestId, entryId)) {
      return;
    }

    await _hotSwapActiveRemoteStreamForNetworkHandoff(
      track,
      requestId: requestId,
      entryId: entryId,
      handoffGen: handoffGen,
    );
  }

  Future<void> _hotSwapActiveRemoteStreamForNetworkHandoff(
    TrackInfo track, {
    required int requestId,
    required String entryId,
    required int handoffGen,
  }) async {
    bool stillValid() =>
        !_disposed &&
        handoffGen == _networkHandoffGeneration &&
        _isCurrentRemoteSelection(track, requestId, entryId) &&
        !_userPaused &&
        !_explicitlyStopped;

    try {
      final refreshed = await _resolveRemoteTrack(
        track,
        forceRefresh: true,
        allowStaleStreamFallback: false,
        mode: AudioResolutionMode.primaryThenFallback,
        shouldContinue: stillValid,
      );
      if (!stillValid()) return;

      final service = ref.read(playerServiceProvider);
      final liveSnapshot = service.currentSnapshot;
      final source = _networkRemotePlaybackSource(refreshed);

      // Prefer zero-cut secondary-deck promotion while the current buffer is
      // still smoothly playing.
      if (service is AudioSourceUpgradePlayer &&
          liveSnapshot.status == PlayerStatus.playing) {
        await _scheduleCrossfadePreparation(null);
        await _remotePrefetch.waitForServiceMutations();
        if (!stillValid()) return;
        final promoted = await (service as AudioSourceUpgradePlayer)
            .upgradeRemoteSource(source, shouldContinue: stillValid);
        if (promoted && stillValid()) {
          _replaceCurrentRemoteTrack(refreshed);
          _rememberPreparedAudioSource(source);
          _publishAudioSourceSnapshot(service.currentSnapshot);
          unawaited(_warmUpcomingRemoteTracks(requestId));
          debugPrint(
            'InutilPlayback: Network handoff hot-swap promoted seamlessly for '
            '${refreshed.title}',
          );
          return;
        }
      }

      // If ExoPlayer was already stalled/buffering on the dead Wi-Fi socket,
      // replay cleanly on the new network at the exact live position.
      if (!stillValid()) return;
      final resumePos = service.currentSnapshot.position > Duration.zero
          ? service.currentSnapshot.position
          : (state.value?.position ?? Duration.zero);
      _replaceCurrentRemoteTrack(refreshed);
      _rememberPreparedAudioSource(source);
      if (service is NativeRemoteQueuePlayer) {
        await (service as NativeRemoteQueuePlayer).playRemoteSource(source);
      } else {
        await service.playRemote(refreshed);
      }
      if (!stillValid()) return;
      if (resumePos > Duration.zero) {
        final duration = refreshed.duration;
        final safePos = duration != null && resumePos >= duration
            ? Duration(
                microseconds: math.max(
                  0,
                  duration.inMicroseconds -
                      const Duration(seconds: 1).inMicroseconds,
                ),
              )
            : resumePos;
        await service.seek(safePos);
      }
      unawaited(_warmUpcomingRemoteTracks(requestId));
      debugPrint(
        'InutilPlayback: Network handoff reconnected cleanly at '
        '${resumePos.inSeconds}s for ${refreshed.title}',
      );
    } catch (error) {
      debugPrint(
        'InutilPlayback: Network handoff proactive hot-swap deferred ($error); '
        'watchdog recovery remains armed',
      );
    }
  }

  Future<PlayerSnapshot?> _restoreSavedPlaybackSessionIfEmpty(
    PlayerSnapshot initialSnapshot,
  ) async {
    if (_disposed ||
        _queue.isNotEmpty ||
        initialSnapshot.status != PlayerStatus.idle ||
        !InutilPlaybackSyncService.instance.isCurrentDeviceActive) {
      return null;
    }
    final store = ref.read(playbackResumeStoreProvider);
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
    final cache = ref.read(remotePlaybackCacheProvider);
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
      unawaited(ref.read(playbackResumeStoreProvider).save(session));
    }
  }

  /// Flushes the current song and exact playback timestamp to local storage so
  /// cold restarts reopen directly at the exact minute and second.
  Future<void> persistPlaybackSessionNow({bool force = true}) async {
    if (_disposed) return;
    final snapshot =
        state.value ??
        _lastSnapshotForPersist ??
        ref.read(playerServiceProvider).currentSnapshot;
    _lastSnapshotForPersist = snapshot;
    final session = _buildSavedPlaybackSession(snapshot);
    if (session == null) return;
    _lastPersistedTrackKey =
        snapshot.trackId?.trim() ?? snapshot.title?.trim() ?? '';
    _lastPersistedPositionMs = session.positionMs;
    _lastResumePersistAt = DateTime.now();
    await ref.read(playbackResumeStoreProvider).save(session);
  }

  void _prepareQueueSourceTransition(String? sourceId) {
    final wasLive = isLiveQueueActive;
    final restoring = _liveQueueRestoration != null;
    if (sourceId != liveQueueSourceId && wasLive && !restoring) {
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
    if (sourceId != liveQueueSourceId) {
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
        state.value ?? ref.read(playerServiceProvider).currentSnapshot;
    final native = ref.read(playerServiceProvider).currentSnapshot;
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

  /// Re-enters LIVE after a request is appended, retaining the interrupted
  /// request and its position. Explicit row selections use playRemote instead.
  Future<void> resumeRemoteLiveQueue(List<TrackInfo> tracks) async {
    if (tracks.isEmpty) return;
    final target = _liveQueueResumeTarget(
      tracks.map(_QueueItem.remote).toList(growable: false),
    );
    final operation = _startRemoteQueue(
      tracks[target.index],
      queue: tracks,
      initialQueueIndex: target.index,
      queueSourceId: liveQueueSourceId,
    );
    await _restoreLivePosition(operation, target.position);
  }

  Future<void> resumeLocalLiveQueue(List<LocalTrack> tracks) async {
    if (tracks.isEmpty) return;
    final target = _liveQueueResumeTarget(
      tracks.map(_QueueItem.local).toList(growable: false),
    );
    final operation = _startLocalQueue(
      tracks[target.index],
      queue: tracks,
      initialQueueIndex: target.index,
      useNativeQueue: false,
      queueSourceId: liveQueueSourceId,
    );
    await _restoreLivePosition(operation, target.position);
  }

  /// Retires a revoked request even while the normal queue is active. A later
  /// request for the same video is a fresh occurrence, with no old seek offset.
  void removeInterruptedLiveQueueItemAt(int index) {
    final saved = _interruptedLiveQueuePlayback;
    if (saved == null || index < 0 || index >= saved.items.length) return;
    final items = List<_QueueItem>.of(saved.items)..removeAt(index);
    _interruptedLiveQueuePlayback = _InterruptedLiveQueuePlayback(
      items: List<_QueueItem>.unmodifiable(items),
      index: index < saved.index ? saved.index - 1 : saved.index,
      position: index == saved.index ? Duration.zero : saved.position,
    );
  }

  ({int index, Duration position}) _liveQueueResumeTarget(
    List<_QueueItem> items,
  ) {
    final saved = _interruptedLiveQueuePlayback;
    if (saved == null) return (index: 0, position: Duration.zero);
    // Preserve the occurrence too: several viewers may request the same song.
    int matchingOccurrence(int oldIndex) {
      final item = saved.items[oldIndex];
      final ordinal = saved.items
          .take(oldIndex + 1)
          .where((entry) => _sameQueueRepresentation(entry, item))
          .length;
      var seen = 0;
      for (var i = 0; i < items.length; i++) {
        if (_sameQueueRepresentation(items[i], item) && ++seen == ordinal) {
          return i;
        }
      }
      return -1;
    }

    for (var i = saved.index; i < saved.items.length; i++) {
      final index = matchingOccurrence(i);
      if (index >= 0) {
        return (
          index: index,
          position: i == saved.index ? saved.position : Duration.zero,
        );
      }
    }
    // A removed final request yields to a new request appended in its place.
    return (
      index: math.min(saved.index, items.length - 1),
      position: Duration.zero,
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
          state.value?.status != PlayerStatus.failed &&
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
          ref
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
    ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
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
        state = AsyncData(
          PlayerSnapshot(
            status: PlayerStatus.idle,
            playWhenReady: false,
            volume: ref.read(playerServiceProvider).currentSnapshot.volume,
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
          state.value?.status == PlayerStatus.failed) {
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
    final timeout = ref.read(playbackRecoveryTimeoutProvider);
    if (timeout == null) return;
    _playbackRecoveryTimer = Timer(
      timeout,
      () => unawaited(_expirePlaybackRecovery()),
    );
  }

  Future<void> _expirePlaybackRecovery() async {
    _playbackRecoveryTimer = null;
    if (_disposed || !_playWhenReady) return;
    final current = state.value;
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
    state = AsyncData(failed);
    debugPrint('[PlaybackContinuity] bounded recovery expired ($requestId)');
    try {
      await ref.read(playerServiceProvider).stop();
    } catch (error) {
      debugPrint(
        '[PlaybackContinuity] stopping expired recovery failed: $error',
      );
    }
    if (!_disposed && _isCurrentPlayRequest(requestId) && _explicitlyStopped) {
      state = AsyncData(failed);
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
          ref.read(playerServiceProvider).currentSnapshot.playWhenReady ==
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
      final service = ref.read(playerServiceProvider);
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
      final service = ref.read(playerServiceProvider);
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
      final service = ref.read(playerServiceProvider);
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
      final service = ref.read(playerServiceProvider);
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

  Future<void> playRemote(
    TrackInfo track, {
    List<TrackInfo>? queue,
    String? queueSourceId,
    int? initialQueueIndex,
    Duration? initialPosition,
  }) => _startRemoteQueue(
    track,
    queue: queue,
    queueSourceId: queueSourceId,
    initialQueueIndex: initialQueueIndex,
    initialPosition: initialPosition,
  );

  bool _needsListeningRoomGuestIntercept(String? queueSourceId) {
    final roomService = ref.read(listeningRoomServiceProvider);
    if (!roomService.isInRoom || roomService.isHost) {
      return false;
    }
    if (queueSourceId != null && queueSourceId.startsWith('listening-room:')) {
      return false;
    }
    return true;
  }

  Future<bool> _interceptListeningRoomGuestTrack({
    required String? queueSourceId,
    TrackInfo? remoteTrack,
    LocalTrack? localTrack,
  }) async {
    final roomService = ref.read(listeningRoomServiceProvider);
    if (!roomService.isInRoom || roomService.isHost) {
      return false;
    }
    if (queueSourceId != null && queueSourceId.startsWith('listening-room:')) {
      return false;
    }
    final spanish = ref.read(appStringsProvider).language != 'en';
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
      ref
          .read(listeningRoomGuestNoticeProvider.notifier)
          .show(outcome.message!, isError: outcome.isError);
    }
    return true;
  }

  /// Starts [queue] in shuffled mode from a random track (Spotify/Apple Music
  /// "Shuffle Play" action for albums, playlists, and artist pages).
  Future<void> playRemoteShuffled(
    List<TrackInfo> queue, {
    String? queueSourceId,
  }) async {
    if (queue.isEmpty) return;
    final startIndex = queue.length == 1
        ? 0
        : math.Random().nextInt(queue.length);
    if (await _interceptListeningRoomGuestTrack(
      queueSourceId: queueSourceId,
      remoteTrack: queue[startIndex],
    )) {
      return;
    }
    if (!_shuffleEnabled) {
      setShuffleEnabled(true);
    }
    await _startRemoteQueue(
      queue[startIndex],
      queue: queue,
      queueSourceId: queueSourceId,
      initialQueueIndex: startIndex,
    );
  }

  /// Exporta una ventana compacta (hasta 30 pistas alrededor de `_queueIndex`)
  /// para transferir la cola completa a otro equipo Connect y que Siguiente /
  /// Anterior funcionen igual que en Spotify.
  ({List<Map<String, dynamic>> items, int index}) exportCompactRemoteQueue() {
    if (_queue.isEmpty) {
      return (items: const <Map<String, dynamic>>[], index: 0);
    }
    const maxItems = 30;
    final currentIdx = _queueIndex.clamp(0, _queue.length - 1).toInt();
    final start = (currentIdx - 5)
        .clamp(0, math.max(0, _queue.length - maxItems))
        .toInt();
    final end = math.min(_queue.length, start + maxItems);
    final items = <Map<String, dynamic>>[];
    var mappedIndex = 0;
    for (var i = start; i < end; i++) {
      final entry = _queue[i];
      final local = entry.local;
      final remote =
          entry.remote ??
          (local != null ? _catalogTrackForDownload(local) : null);
      if (remote == null || remote.id.trim().isEmpty) continue;
      if (i == currentIdx) {
        mappedIndex = items.length;
      }
      items.add(<String, dynamic>{
        'id': remote.id,
        'title': remote.title,
        'artist': remote.artist,
        if (remote.album != null && remote.album!.isNotEmpty)
          'album': remote.album,
        if (remote.thumbnailUrl != null && remote.thumbnailUrl!.isNotEmpty)
          'thumbnailUrl': remote.thumbnailUrl,
        if (remote.duration != null && remote.duration!.inMilliseconds > 0)
          'durationMs': remote.duration!.inMilliseconds,
        if (remote.url.isNotEmpty) 'url': remote.url,
      });
    }
    return (items: items, index: mappedIndex);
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
    final current = state.asData?.value;
    if (current != null) {
      state = AsyncData(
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
            state.value ?? ref.read(playerServiceProvider).currentSnapshot;
        state = AsyncData(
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
    final algorithmControl = ref
        .read(settingsControllerProvider)
        .asData
        ?.value
        .algorithmControl;
    if (algorithmControl?.algorithmDisabled == true) {
      return false;
    }
    final service = ref.read(youtubeMusicSearchProvider);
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

  /// Starts a recommendation shelf without splitting downloaded and remote
  /// entries into separate one-item queues.
  Future<void> playRecommendation(
    RecommendationPlaybackItem selected, {
    required List<RecommendationPlaybackItem> queue,
    String? queueSourceId,
    RecommendationQueueExtender? queueExtender,
  }) async {
    final hasShareableRemote =
        selected.track.url.trim().isNotEmpty ||
        (selected.localTrack == null && selected.track.id.trim().isNotEmpty);
    if (await _interceptListeningRoomGuestTrack(
      queueSourceId: queueSourceId,
      remoteTrack: hasShareableRemote ? selected.track : null,
      localTrack: selected.localTrack,
    )) {
      return;
    }
    _prepareQueueSourceTransition(queueSourceId);
    _resetQueueNavigation();
    _clearRecommendationQueueExtension();
    ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    final previousRemoteTrack = _playingRemoteTrack;
    _remotePrefetch.invalidate();
    _remoteQueueEntries.beginGeneration();
    _useNativeLocalQueue = false;
    _activeLocalQueueSourceId = queueSourceId;
    _activeRemoteQueueSourceId = queueSourceId;
    _previousRemoteTrackForCache = previousRemoteTrack;

    final normalizedQueue = queue.isEmpty
        ? <RecommendationPlaybackItem>[selected]
        : List<RecommendationPlaybackItem>.of(queue);
    _queueIndex = normalizedQueue.indexWhere(
      (item) => _sameRecommendationPlaybackItem(item, selected),
    );
    if (_queueIndex < 0) {
      normalizedQueue.insert(0, selected);
      _queueIndex = 0;
    }
    _queue = List<_QueueItem>.unmodifiable(
      normalizedQueue.map(_newRecommendationQueueItem),
    );
    _resetShuffleHistory();
    _publishPlaybackQueue();
    if (queueExtender != null &&
        queueSourceId != null &&
        queueSourceId.trim().isNotEmpty) {
      _recommendationExtension.configure(
        sourceId: queueSourceId,
        extender: queueExtender,
      );
    }
    await _playQueueItem(_queue[_queueIndex]);
    unawaited(_maybeExtendRecommendationQueue());
  }

  /// Starts a catalog-backed playlist without requiring every entry to have a
  /// downloaded file.
  ///
  /// Items carrying both representations are local-first. If the file was
  /// removed or cannot be opened, the same logical entry is streamed instead.
  Future<void> playCatalogPlaylist(
    CatalogPlaybackItem selected, {
    required List<CatalogPlaybackItem> queue,
    required String playlistId,
  }) async {
    if (await _interceptListeningRoomGuestTrack(
      queueSourceId: playlistQueueSourceId(playlistId),
      remoteTrack: selected.remoteTrack,
      localTrack: selected.localTrack,
    )) {
      return;
    }
    _prepareQueueSourceTransition(playlistQueueSourceId(playlistId));
    _resetQueueNavigation();
    _clearRecommendationQueueExtension();
    ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    final previousRemoteTrack = _playingRemoteTrack;
    _remotePrefetch.invalidate();
    _remoteQueueEntries.beginGeneration();
    _useNativeLocalQueue = false;
    final sourceId = playlistQueueSourceId(playlistId);
    _activeLocalQueueSourceId = sourceId;
    _activeRemoteQueueSourceId = sourceId;
    _previousRemoteTrackForCache = previousRemoteTrack;

    final normalizedQueue = queue.isEmpty
        ? <CatalogPlaybackItem>[selected]
        : List<CatalogPlaybackItem>.of(queue);
    _queueIndex = normalizedQueue.indexWhere(
      (item) => item.entryId == selected.entryId,
    );
    if (_queueIndex < 0) {
      normalizedQueue.insert(0, selected);
      _queueIndex = 0;
    }
    _queue = List<_QueueItem>.unmodifiable(
      normalizedQueue.map(_newCatalogQueueItem),
    );
    _resetShuffleHistory();
    _publishPlaybackQueue();
    await _playQueueItem(_queue[_queueIndex]);
  }

  /// Reconciles an active catalog playlist after a local edit or a remote
  /// synchronization pass without reopening the item that is already playing.
  Future<bool> syncCatalogPlaylistSource(
    String sourceId,
    List<CatalogPlaybackItem> items,
  ) async {
    final synchronized = await _syncLogicalQueueSource(
      sourceId,
      items.map(_catalogQueueItem).toList(growable: false),
    );
    if (!synchronized) {
      return false;
    }

    final service = ref.read(playerServiceProvider);
    if (_useNativeLocalQueue && service.supportsLocalQueueReplacement) {
      final localQueue = _queue
          .map((item) => item.local)
          .whereType<LocalTrack>()
          .toList(growable: false);
      if (localQueue.length == _queue.length) {
        await service.replaceLocalQueue(localQueue, _queueIndex);
      }
    }
    return true;
  }

  _QueueItem _newCatalogQueueItem(CatalogPlaybackItem item) {
    final queueItem = _catalogQueueItem(item);
    final remote = queueItem.remote;
    if (remote == null) {
      return queueItem;
    }
    final assigned = _remoteQueueEntries.newRemoteItem(remote);
    return queueItem.withRemoteQueueEntryId(assigned.remoteQueueEntryId!);
  }

  static _QueueItem _catalogQueueItem(CatalogPlaybackItem item) {
    final local = item.localTrack;
    final remote = item.remoteTrack;
    if (local != null && remote != null) {
      return _QueueItem.hybrid(
        local: local,
        remote: remote,
        logicalEntryId: item.entryId,
      );
    }
    if (remote != null) {
      return _QueueItem.remote(remote, logicalEntryId: item.entryId);
    }
    return _QueueItem.local(local!, logicalEntryId: item.entryId);
  }

  void _clearRecommendationQueueExtension() {
    _recommendationExtension.clear();
  }

  Future<bool> _maybeExtendRecommendationQueue({bool atQueueEnd = false}) {
    if (_queueIndex < 0 || _queueIndex >= _queue.length) {
      return Future<bool>.value(false);
    }
    final algorithmControl = ref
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
      threshold: _recommendationQueueExtensionThreshold,
      currentLength: () => _queue.length,
      isDisposed: () => _disposed,
      synchronize: syncRecommendationQueueSource,
      onError: (error) {
        // Related radio is optional. Preserve the visible, playable shelf.
        debugPrint('Recommendation queue extension failed: $error');
      },
    );
  }

  /// Appends asynchronously resolved radio entries while the selected
  /// recommendation keeps playing. Returns false when the user has moved to
  /// another queue in the meantime.
  Future<bool> syncRecommendationQueueSource(
    String sourceId,
    List<RecommendationPlaybackItem> items,
  ) {
    return _syncLogicalQueueSource(
      sourceId,
      items.map(_recommendationQueueItem).toList(growable: false),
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

  static _QueueItem _recommendationQueueItem(RecommendationPlaybackItem item) {
    final local = item.localTrack;
    return local == null
        ? _QueueItem.remote(item.track, logicalEntryId: item.logicalEntryId)
        : _QueueItem.hybrid(
            local: local,
            remote: item.track,
            logicalEntryId: item.logicalEntryId,
          );
  }

  _QueueItem _newRecommendationQueueItem(RecommendationPlaybackItem item) {
    final queueItem = _recommendationQueueItem(item);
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
    ref
        .read(remotePlaybackCacheProvider)
        .protectPlaybackWindow(_remoteCacheWindow());
    final pendingSnapshot = _remoteLoadingSnapshot(track);
    _pendingRemoteSnapshot = pendingSnapshot;
    state = AsyncData(pendingSnapshot);

    try {
      final service = ref.read(playerServiceProvider);
      final previousSnapshot = service.currentSnapshot;
      final replacingRemoteSource =
          wasRemotePlayback ||
          previousSnapshot.isRemote ||
          previousSnapshot.trackId?.startsWith(_remoteCacheTrackIdPrefix) ==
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
        unawaited(ref.read(remotePlaybackCacheProvider).evict(failedTrack));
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
          final service = ref.read(playerServiceProvider);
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
          final networkSource = _networkRemotePlaybackSource(playableTrack);
          await nativeRemoteService.playRemoteSource(networkSource);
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
          final activeCache = ref.read(remotePlaybackCacheProvider);
          if (!AppPlatform.isFlutterTest &&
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
          final service = ref.read(playerServiceProvider);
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
        final service = ref.read(playerServiceProvider);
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
          final fallbackService = ref.read(playerServiceProvider);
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
          state.value?.volume ??
          ref.read(playerServiceProvider).currentSnapshot.volume,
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
    // technical cause in diagnostics and show the normal loading state.
    final pending = _remoteLoadingSnapshot(track);
    _pendingRemoteSnapshot = pending;
    state = AsyncData(pending);
  }

  String? _fallbackNoticeFor(int requestId) {
    return _remoteRetry.noticeFor(requestId);
  }

  void _clearRemoteFallbackNotice([int? requestId]) {
    _remoteRetry.clearNotice(requestId);
  }

  bool _isCurrentPlayRequest(int requestId) => requestId == _playRequestId;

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
        final serviceSnapshot = ref
            .read(playerServiceProvider)
            .currentSnapshot
            .copyWith(errorMessage: null);
        state = AsyncData(_decorateSnapshot(serviceSnapshot));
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
      unawaited(ref.read(remotePlaybackCacheProvider).evict(track));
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
        ref.read(playerServiceProvider) is! NativeRemoteQueuePlayer) {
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
    final service = ref.read(playerServiceProvider);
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
    state = AsyncData(pendingSnapshot);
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
    final service = ref.read(playerServiceProvider);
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
      delay: ref.read(remotePlaybackRetryDelayProvider),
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
        state = errorState.copyWithPrevious(AsyncData(failedSnapshot));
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
    final serviceSnapshot = ref.read(playerServiceProvider).currentSnapshot;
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
    state = AsyncData(pending);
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
      state = AsyncData(
        _decorateSnapshot(ref.read(playerServiceProvider).currentSnapshot),
      );
    }
  }

  void _scheduleLiveAdvanceAfterTerminalRemoteFailure(
    TrackInfo track,
    int requestId,
    String? expectedQueueEntryId,
  ) {
    if (_activeRemoteQueueSourceId != liveQueueSourceId ||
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
            _activeRemoteQueueSourceId != liveQueueSourceId ||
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
        ref.read(playerServiceProvider) is AudioSourceUpgradePlayer) {
      final downloaded = await _usableDownloadedAudioTrack(track);
      if (downloaded != null) return downloaded;
    }
    if (!forceRefresh &&
        !AppPlatform.isMobile &&
        track.streamUrl != null &&
        track.thumbnailUrl != null) {
      return track;
    }

    return ref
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
      cachedFile: ref.read(remotePlaybackCacheProvider).cachedFile,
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
      cachedFile: ref.read(remotePlaybackCacheProvider).cachedFile,
    );
  }

  Future<void> playLocal(
    LocalTrack track, {
    List<LocalTrack>? queue,
    bool useNativeQueue = true,
    String? queueSourceId,
  }) => _startLocalQueue(
    track,
    queue: queue,
    useNativeQueue: useNativeQueue,
    queueSourceId: queueSourceId,
  );

  Future<void> _startLocalQueue(
    LocalTrack track, {
    List<LocalTrack>? queue,
    bool useNativeQueue = true,
    String? queueSourceId,
    int? initialQueueIndex,
  }) async {
    if (_needsListeningRoomGuestIntercept(queueSourceId) &&
        await _interceptListeningRoomGuestTrack(
          queueSourceId: queueSourceId,
          localTrack: track,
        )) {
      return;
    }
    if (!_ensurePlaybackAuthorized(online: false)) return;
    _prepareQueueSourceTransition(queueSourceId);
    _resetQueueNavigation();
    _clearRecommendationQueueExtension();
    ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    _remotePrefetch.invalidate();
    _remoteQueueEntries.beginGeneration();
    _preparedRemoteAudioSources.clear();
    final service = ref.read(playerServiceProvider);
    final isPlaylistQueue = _playlistIdFromQueueSourceId(queueSourceId) != null;
    _useNativeLocalQueue =
        useNativeQueue ||
        (isPlaylistQueue && service.supportsLocalQueueReplacement);
    _activeLocalQueueSourceId = queueSourceId;
    _activeRemoteQueueSourceId = null;
    _previousRemoteTrackForCache = null;
    if (queue != null && queue.isNotEmpty) {
      _queue = List.unmodifiable(queue.map(_downloadQueueItem));
      _queueIndex = _queue.indexWhere((item) => item.local?.id == track.id);
      if (initialQueueIndex != null &&
          initialQueueIndex >= 0 &&
          initialQueueIndex < _queue.length &&
          _queue[initialQueueIndex].local?.id == track.id) {
        _queueIndex = initialQueueIndex;
      }
      if (_queueIndex < 0) {
        _queue = List.unmodifiable([
          _downloadQueueItem(track),
          ...queue.map(_downloadQueueItem),
        ]);
        _queueIndex = 0;
      }
    } else {
      _queue = [_downloadQueueItem(track)];
      _queueIndex = 0;
    }
    if (_queue.any((item) => item.remote != null)) _useNativeLocalQueue = false;
    _resetShuffleHistory();
    _publishPlaybackQueue();

    // Si este dispositivo actúa como mando remoto (o tiene "Reproducir siempre
    // en la PC" activo) y la pista descargada corresponde a una canción de
    // catálogo, enviamos la selección + cola directamente al altavoz remoto y
    // silenciamos el motor local para que jamás suene una canción fantasma en
    // segundo plano.
    final sync = InutilPlaybackSyncService.instance;
    final shouldSendDirectlyToRemote =
        !sync.isPlaybackRouteSuppressed &&
        (!sync.isCurrentDeviceActive ||
            (!InutilPlaybackSyncService.isDesktopHost &&
                sync.autoPlayOnPc &&
                sync.hasConnectTarget));
    if (shouldSendDirectlyToRemote) {
      final remoteTrack =
          _queue[_queueIndex].remote ?? _catalogTrackForDownload(track);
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
          _userPaused = true;
          _releasePlaybackIntent();
          unawaited(service.pause());
          final current = state.value ?? service.currentSnapshot;
          state = AsyncData(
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

    await _playQueueItem(_queue[_queueIndex]);
    unawaited(
      ref
          .read(remotePlaybackCacheProvider)
          .retainOnlyTracks(const <TrackInfo>[]),
    );
  }

  /// Restores the playlist that was active when [track] was last played.
  ///
  /// History rows created before playlist context was introduced, deleted
  /// playlists and tracks removed from their former playlist keep the legacy
  /// behavior by using [fallbackQueue].
  Future<void> playFromHistory(
    LocalTrack track, {
    List<LocalTrack>? fallbackQueue,
  }) async {
    if (await _interceptListeningRoomGuestTrack(
      queueSourceId: 'history',
      localTrack: track,
    )) {
      return;
    }
    final playlistId = track.lastPlayedPlaylistId?.trim();
    if (playlistId != null && playlistId.isNotEmpty) {
      try {
        final repository = ref.read(libraryRepositoryProvider);
        final playlistsFuture = repository.getPlaylists();
        final tracksFuture = repository.getLocalTracks();
        final playlists = await playlistsFuture;
        final libraryTracks = await tracksFuture;

        Playlist? sourcePlaylist;
        for (final playlist in playlists) {
          if (playlist.id == playlistId) {
            sourcePlaylist = playlist;
            break;
          }
        }

        if (sourcePlaylist != null) {
          final tracksById = {
            for (final libraryTrack in libraryTracks)
              libraryTrack.id: libraryTrack,
          };
          final playlistQueue = sourcePlaylist.trackIds
              .map((trackId) => tracksById[trackId])
              .whereType<LocalTrack>()
              .toList(growable: false);
          final selectedIndex = playlistQueue.indexWhere(
            (candidate) => candidate.id == track.id,
          );
          if (selectedIndex >= 0) {
            await playLocal(
              playlistQueue[selectedIndex],
              queue: playlistQueue,
              useNativeQueue: false,
              queueSourceId: playlistQueueSourceId(playlistId),
            );
            return;
          }
        }
      } catch (error) {
        // History must remain playable if its optional context cannot be read.
        debugPrint('Recently played playlist restore failed: $error');
      }
    }

    final effectiveFallback = fallbackQueue ?? const <LocalTrack>[];
    if (effectiveFallback.length <= 1) {
      final algorithmControl = ref
          .read(settingsControllerProvider)
          .asData
          ?.value
          .algorithmControl;
      final service = ref.read(youtubeMusicSearchProvider);
      final canAttachRadio =
          algorithmControl?.algorithmDisabled != true &&
          service is YouTubeMusicRelated &&
          !(Platform.environment.containsKey('FLUTTER_TEST') &&
              service is InnerTubeSearchService);
      if (canAttachRadio) {
        final remoteCatalog =
            _catalogTrackForDownload(track) ??
            TrackInfo(
              id: track.sourceId?.trim().isNotEmpty == true
                  ? track.sourceId!.trim()
                  : track.id,
              title: track.title,
              artist: track.artist,
              url: track.sourceUrl ?? '',
              album: track.album,
              thumbnailUrl: track.thumbnailUrl,
              duration: track.duration,
            );
        final selected = RecommendationPlaybackItem(
          track: remoteCatalog,
          localTrack: track,
        );
        final initialQueue = <RecommendationPlaybackItem>[selected];
        final seedVideoId = relatedRadioVideoId(selected);
        final extender = seedVideoId != null
            ? buildRelatedRadioQueueExtender(
                related: service as YouTubeMusicRelated,
                seedVideoId: seedVideoId,
                initialQueue: initialQueue,
              )
            : buildMetadataRelatedRadioQueueExtender(
                search: service,
                related: service as YouTubeMusicRelated,
                selected: selected,
                initialQueue: initialQueue,
              );
        await playRecommendation(
          selected,
          queue: initialQueue,
          queueSourceId: 'home-history:${track.id}',
          queueExtender: extender,
        );
        return;
      }
    }

    await playLocal(track, queue: fallbackQueue);
  }

  void replaceLocalQueue(List<LocalTrack> tracks, {String? currentTrackId}) {
    _resetQueueNavigation();
    final previousQueue = _queue;
    final activeItem = _queueIndex >= 0 && _queueIndex < _queue.length
        ? _queue[_queueIndex]
        : null;
    if (tracks.isEmpty) {
      _queue = const [];
      _queueIndex = -1;
      _queueNavigation.restoreShuffleState(
        playedIndices: const <int>[],
        plan: const <int>[],
      );
      _useNativeLocalQueue = true;
      _activeLocalQueueSourceId = null;
      _publishPlaybackQueue();
      unawaited(_stageLocalCrossfade());
      return;
    }

    final activeTrackId =
        currentTrackId ??
        activeItem?.local?.id ??
        state.value?.trackId ??
        ref.read(playerServiceProvider).currentSnapshot.trackId;
    final previousByLocalId = <String, Queue<_QueueItem>>{};
    for (final previous in previousQueue) {
      final local = previous.local;
      if (local != null) {
        (previousByLocalId[local.id] ??= Queue<_QueueItem>()).add(previous);
      }
    }
    _queue = List.unmodifiable(
      tracks.map((track) {
        final occurrences = previousByLocalId[track.id];
        final previous = occurrences != null && occurrences.isNotEmpty
            ? occurrences.removeFirst()
            : null;
        if (previous != null && previous.remote != null) {
          // Reordering the downloads must preserve the audible transport
          // (including an upgrade) and its durable occurrence identity.
          return _QueueItem.hybrid(
            local: track,
            remote: previous.remote,
            logicalEntryId: previous.logicalEntryId,
            remoteQueueEntryId: previous.remoteQueueEntryId,
          );
        }
        return _downloadQueueItem(track);
      }),
    );
    final activeIndex = activeTrackId == null
        ? -1
        : _queue.indexWhere((item) => item.local?.id == activeTrackId);
    if (activeIndex >= 0) {
      _queueIndex = activeIndex;
    } else if (_queueIndex < 0 || _queueIndex >= _queue.length) {
      _queueIndex = 0;
    }
    _resetShuffleHistory();
    _publishPlaybackQueue();
    if (_playingRemoteTrack != null) {
      _remotePrefetch.invalidate();
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    } else {
      unawaited(_stageLocalCrossfade());
    }
  }

  static String playlistQueueSourceId(String playlistId) {
    return '$_playlistQueueSourcePrefix$playlistId';
  }

  static String? _playlistIdFromQueueSourceId(String? sourceId) {
    if (sourceId == null || !sourceId.startsWith(_playlistQueueSourcePrefix)) {
      return null;
    }
    final playlistId = sourceId.substring(_playlistQueueSourcePrefix.length);
    return playlistId.isEmpty ? null : playlistId;
  }

  bool isLocalQueueSourceActive(String sourceId) {
    return _activeLocalQueueSourceId == sourceId;
  }

  /// Identifier of the currently playing user playlist, when playback originated
  /// from a playlist queue.
  String? get activePlaylistId {
    final sourceId = _activePlaybackIsRemote
        ? _activeRemoteQueueSourceId
        : _activeLocalQueueSourceId;
    return _playlistIdFromQueueSourceId(sourceId);
  }

  Future<bool> syncLocalQueueSource(
    String sourceId,
    List<LocalTrack> tracks,
  ) async {
    if (_activeLocalQueueSourceId != sourceId) {
      return false;
    }
    final currentLocalId = _queueIndex >= 0 && _queueIndex < _queue.length
        ? _queue[_queueIndex].local?.id
        : null;
    final remote = _playingRemoteTrack;
    final currentUsesFile =
        remote != null &&
        preparedAudioSourceFor(remote.url)?.uri.scheme == 'file';
    replaceLocalQueue(tracks);
    _activeLocalQueueSourceId = sourceId;
    final service = ref.read(playerServiceProvider);
    final currentSnapshot = state.value ?? service.currentSnapshot;
    final currentTrackId =
        currentLocalId ?? currentSnapshot.trackId ?? currentSnapshot.sourceUrl;
    final currentTrackStillPresent =
        currentTrackId != null &&
        tracks.any((track) => track.id == currentTrackId);
    if (_useNativeLocalQueue && service.supportsLocalQueueReplacement) {
      await service.replaceLocalQueue(tracks, _queueIndex);
    } else if (!currentTrackStillPresent &&
        (!currentSnapshot.isRemote || currentUsesFile)) {
      if (tracks.isNotEmpty) {
        final safeIndex = _queueIndex >= 0 && _queueIndex < tracks.length
            ? _queueIndex
            : 0;
        if (currentUsesFile) {
          await _playQueueItem(_queue[safeIndex]);
        } else {
          await service.replaceLocalQueue(tracks, safeIndex);
        }
      } else {
        await service.stop();
      }
    }
    return true;
  }

  /// Extends or reconciles a logical remote queue without reopening the
  /// currently playing source. Stable per-entry ids keep Android's native
  /// current source mapped correctly even if reconciliation inserts or moves
  /// another item before it.
  Future<bool> syncRemoteQueueSource(
    String sourceId,
    List<TrackInfo> tracks,
  ) async {
    if (_activeRemoteQueueSourceId != sourceId) {
      return false;
    }
    if (tracks.isEmpty) {
      await clearQueueSource(sourceId);
      return true;
    }

    final previousQueue = _queue;
    final previousIndex = _queueIndex;
    final previousCurrent = _playingRemoteTrack;
    final nextQueue = _remoteQueueEntries
        .reconcile(
          tracks.map(_QueueItem.remote).toList(growable: false),
          previousQueue: previousQueue,
        )
        .toList();

    var nextIndex = -1;
    if (previousCurrent != null &&
        previousIndex >= 0 &&
        previousIndex < nextQueue.length &&
        _sameLogicalRemoteTrack(
          nextQueue[previousIndex].remote!,
          previousCurrent,
        )) {
      // Prefer the old numeric position. This is important when two LIVE
      // viewers request the same YouTube video and therefore share an id/url.
      nextIndex = previousIndex;
    } else if (previousCurrent != null) {
      nextIndex = nextQueue.indexWhere(
        (item) => _sameLogicalRemoteTrack(item.remote!, previousCurrent),
      );
    }
    if (nextIndex < 0) {
      nextIndex = previousIndex.clamp(0, nextQueue.length - 1).toInt();
    }

    // Resolution replaces the catalog URL of the active item with a signed
    // stream URL. Preserve that richer object while reconciling the remaining
    // catalog queue; otherwise appending a LIVE request would discard the
    // active transport metadata and trigger unnecessary re-resolution.
    if (previousCurrent != null &&
        nextIndex >= 0 &&
        nextIndex < nextQueue.length &&
        _sameLogicalRemoteTrack(
          nextQueue[nextIndex].remote!,
          previousCurrent,
        )) {
      nextQueue[nextIndex] = _QueueItem.remote(
        previousCurrent,
        remoteQueueEntryId: nextQueue[nextIndex].remoteQueueEntryId,
      );
    }

    _queue = List.unmodifiable(nextQueue);
    _queueIndex = nextIndex;
    _activeRemoteQueueSourceId = sourceId;
    _resetShuffleHistory();
    _publishPlaybackQueue();

    final queueChanged =
        previousQueue.length != _queue.length ||
        previousQueue.asMap().entries.any((entry) {
          if (entry.key >= _queue.length) {
            return true;
          }
          final before = entry.value.remote;
          final after = _queue[entry.key].remote;
          return before == null ||
              after == null ||
              !_sameLogicalRemoteTrack(before, after);
        });
    if (queueChanged) {
      _remotePrefetch.invalidate();
      ref
          .read(remotePlaybackCacheProvider)
          .protectPlaybackWindow(_remoteCacheWindow());
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    }
    return true;
  }

  /// Clears a queue owned by [sourceId], regardless of whether it contains
  /// downloaded files or remote streams. Playback itself is intentionally
  /// left to the caller so `clearLiveQueue(stopPlayback: false)` keeps its
  /// existing behavior.
  Future<bool> clearQueueSource(String sourceId) async {
    if (sourceId == liveQueueSourceId) {
      _interruptedLiveQueuePlayback = null;
    }
    final localMatches = _activeLocalQueueSourceId == sourceId;
    final remoteMatches = _activeRemoteQueueSourceId == sourceId;
    if (!localMatches && !remoteMatches) {
      return false;
    }
    if (sourceId == liveQueueSourceId) _suspendedLivePlayback = null;

    _resetQueueNavigation();
    if (_recommendationExtension.sourceId == sourceId) {
      _clearRecommendationQueueExtension();
    }

    if (remoteMatches) {
      ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
      _remotePrefetch.invalidate();
    }
    _queue = const [];
    _queueIndex = -1;
    _queueNavigation.restoreShuffleState(
      playedIndices: const <int>[],
      plan: const <int>[],
    );
    _useNativeLocalQueue = true;
    if (localMatches) {
      _activeLocalQueueSourceId = null;
    }
    if (remoteMatches) {
      _activeRemoteQueueSourceId = null;
    }
    _publishPlaybackQueue();

    final service = ref.read(playerServiceProvider);
    if (remoteMatches && service is NativeRemoteQueuePlayer) {
      await (service as NativeRemoteQueuePlayer).updateRemoteQueue(
        const <RemotePlaybackSource>[],
      );
    }
    if (service is CrossfadeCapablePlayer) {
      await _scheduleCrossfadePreparation(null);
    }
    return true;
  }

  Future<void> removeDeletedLocalTracks(Set<String> trackIds) async {
    if (trackIds.isEmpty) {
      return;
    }

    final snapshot =
        state.value ?? ref.read(playerServiceProvider).currentSnapshot;
    final activeItem = _queueIndex >= 0 && _queueIndex < _queue.length
        ? _queue[_queueIndex]
        : null;
    final activeLocal = activeItem?.local;
    final currentRemote = _playingRemoteTrack;
    final activeUri = currentRemote == null
        ? null
        : preparedAudioSourceFor(currentRemote.url)?.uri ??
              Uri.tryParse(currentRemote.streamUrl ?? '');
    final removedCurrent =
        (!snapshot.isRemote &&
            snapshot.trackId != null &&
            trackIds.contains(snapshot.trackId)) ||
        (activeLocal != null &&
            trackIds.contains(activeLocal.id) &&
            activeUri?.scheme == 'file');
    final removedQueuedLocal = _queue.any(
      (item) => item.local != null && trackIds.contains(item.local!.id),
    );
    if (!removedCurrent && !removedQueuedLocal) {
      // Deleting a library item must never reconcile the local backend over
      // an unrelated remote queue (where `_localQueue` is intentionally null).
      return;
    }
    final deletedPaths = <String>{
      for (final item in _queue)
        if (item.local != null && trackIds.contains(item.local!.id))
          p.normalize(File(item.local!.filePath).absolute.path),
    };
    _preparedRemoteAudioSources.removeWhere(
      (_, source) =>
          source.uri.scheme == 'file' &&
          deletedPaths.contains(
            p.normalize(File.fromUri(source.uri).absolute.path),
          ),
    );
    _remotePrefetch.invalidate();
    _removeLocalTracksFromQueue(trackIds);
    final localQueue = _localQueue ?? const <LocalTrack>[];
    final service = ref.read(playerServiceProvider);

    if (removedCurrent) {
      await stop();
      if (_useNativeLocalQueue && service.supportsLocalQueueReplacement) {
        // stop() deliberately preserves the controller queue, while the native
        // player may still hold sources for files that are about to be deleted.
        // Reconcile after stopping so playback remains stopped and every stale
        // source is released before the filesystem cleanup begins.
        await service.replaceLocalQueue(localQueue, 0);
      }
      return;
    }

    if (_useNativeLocalQueue && service.supportsLocalQueueReplacement) {
      await service.replaceLocalQueue(localQueue, _queueIndex);
      unawaited(_stageLocalCrossfade());
    } else if (_playingRemoteTrack != null) {
      // A promoted network source can keep playing when its old downloaded
      // payload is removed. Release deleted files in standby/lookahead before
      // filesystem cleanup, then rebuild against the updated library record.
      final requestId = _playRequestId;
      ref.invalidate(libraryTracksProvider);
      await _scheduleCrossfadePreparation(null);
      await _remotePrefetch.waitForServiceMutations();
      if (!_isCurrentPlayRequest(requestId)) return;
      if (service is NativeRemoteQueuePlayer) {
        await (service as NativeRemoteQueuePlayer).updateRemoteQueue(
          const <RemotePlaybackSource>[],
        );
      }
      if (_isCurrentPlayRequest(requestId)) {
        unawaited(_warmUpcomingRemoteTracks(requestId));
      }
    }
  }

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
      final service = ref.read(playerServiceProvider);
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
          final failed = ref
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
          state = errorState.copyWithPrevious(AsyncData(failed));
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
      final result = await ref
          .read(localLibraryReconcilerProvider)
          .reconcile(tracks: [track]);
      if (!result.changed) {
        return false;
      }

      _removeLocalTracksFromQueue(result.removedTrackIds);
      ref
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
      if (_activeLocalQueueSourceId != liveQueueSourceId) {
        _activeLocalQueueSourceId = null;
      }
    }
    _resetShuffleHistory();
    _publishPlaybackQueue();
  }

  Future<void> pause({bool notifyPeer = true}) async {
    final sync = InutilPlaybackSyncService.instance;
    final service = ref.read(playerServiceProvider);
    if (!sync.isCurrentDeviceActive) {
      // Asegurar que el motor local esté siempre silenciado en modo remoto.
      _userPaused = true;
      _releasePlaybackIntent();
      if (_awaitingPlayback || _changingLocalTrack) {
        _cancelPendingPlaybackForPause();
      }
      unawaited(service.pause());
      if (notifyPeer) {
        unawaited(sync.sendRemoteControlCommand(commandType: 'pause'));
        final current = state.value;
        if (current != null) {
          state = AsyncData(
            current.copyWith(status: PlayerStatus.paused, playWhenReady: false),
          );
        }
      }
      return;
    }
    final current = state.value ?? service.currentSnapshot;
    final pendingRemote = _pendingRemoteSnapshot;
    final pendingSourceActivated =
        pendingRemote != null &&
        service.currentSnapshot.status == PlayerStatus.playing &&
        _snapshotMatchesPending(service.currentSnapshot, pendingRemote);
    final pending =
        _awaitingPlayback ||
        (pendingRemote != null && !pendingSourceActivated) ||
        _changingLocalTrack;
    _userPaused = true;
    _remoteSelectionPauseRequestId = null;
    _releasePlaybackIntent();
    _resetQueueNavigation();
    if (pending) _cancelPendingPlaybackForPause();
    _remotePrefetch.invalidate();
    ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    final pausedSnapshot = current.copyWith(
      status: PlayerStatus.paused,
      playWhenReady: false,
      position: _resumePlaybackPosition ?? current.position,
    );
    state = AsyncData(pausedSnapshot);
    _maybePersistPlaybackSession(pausedSnapshot, force: true);
    await service.pause();
  }

  Future<void> resume() async {
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      unawaited(sync.sendRemoteControlCommand(commandType: 'play'));
      final current = state.value;
      if (current != null) {
        state = AsyncData(
          current.copyWith(status: PlayerStatus.playing, playWhenReady: true),
        );
      }
      return;
    }
    final service = ref.read(playerServiceProvider);
    final serviceSnapshot = service.currentSnapshot;
    final snapshot = state.value ?? serviceSnapshot;
    final serviceNeedsReload =
        serviceSnapshot.status == PlayerStatus.idle ||
        serviceSnapshot.status == PlayerStatus.stopped ||
        serviceSnapshot.status == PlayerStatus.failed;
    if ((_resumeNeedsReload ||
            serviceNeedsReload ||
            snapshot.status == PlayerStatus.failed ||
            snapshot.status == PlayerStatus.stopped ||
            snapshot.status == PlayerStatus.completed ||
            _explicitlyStopped) &&
        _queueIndex >= 0 &&
        _queueIndex < _queue.length) {
      final resumePosition = _resumePlaybackPosition;
      final operation = _playQueueItem(_queue[_queueIndex]);
      final requestId = _playRequestId;
      await operation;
      if (!_disposed &&
          _isCurrentPlayRequest(requestId) &&
          state.value?.status != PlayerStatus.failed &&
          resumePosition != null &&
          resumePosition > Duration.zero) {
        await seek(resumePosition);
      }
      return;
    }
    _explicitlyStopped = false;
    _requestPlayback();
    state = AsyncData(snapshot.copyWith(playWhenReady: true));
    await service.resume();
    unawaited(_warmUpcomingRemoteTracks(_playRequestId));
  }

  Future<void> togglePlayPause() async {
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      final isRemotePlaying = sync.remoteSession?.isPlaying ?? false;
      unawaited(
        sync.sendRemoteControlCommand(
          commandType: isRemotePlaying ? 'pause' : 'play',
        ),
      );
      final current = state.value;
      if (current != null) {
        state = AsyncData(
          current.copyWith(
            status: isRemotePlaying
                ? PlayerStatus.paused
                : PlayerStatus.playing,
            playWhenReady: !isRemotePlaying,
          ),
        );
      }
      return;
    }
    final snapshot =
        state.value ?? ref.read(playerServiceProvider).currentSnapshot;
    final isStartingLoad =
        snapshot.status == PlayerStatus.loading ||
        (snapshot.status == PlayerStatus.paused && snapshot.wantsToPlay);
    final lastRequestAt = _lastPlayRequestAt;
    if (!AppPlatform.isFlutterTest &&
        isStartingLoad &&
        lastRequestAt != null &&
        DateTime.now().difference(lastRequestAt) <
            const Duration(milliseconds: 400)) {
      // Prevent accidental double-taps right after pressing Play from
      // self-cancelling the in-flight load before audio starts.
      return;
    }
    if (snapshot.wantsToPlay) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> playPrevious() async {
    final roomService = ref.read(listeningRoomServiceProvider);
    if (roomService.isInRoom && !roomService.isHost) {
      final spanish = ref.read(appStringsProvider).language != 'en';
      ref
          .read(listeningRoomGuestNoticeProvider.notifier)
          .show(
            spanish
                ? 'El DJ controla la reproducción de la sala'
                : 'The DJ controls room playback',
          );
      return;
    }
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      unawaited(sync.sendRemoteControlCommand(commandType: 'previous'));
      return;
    }
    _resetQueueNavigation();
    if (_queue.isEmpty) {
      return;
    }
    final previousIndex = _queueIndex;
    final targetIndex = _queueNavigation.previousIndex();
    if (targetIndex < 0 || targetIndex >= _queue.length) {
      return;
    }
    if (targetIndex == previousIndex) {
      await seek(Duration.zero);
      return;
    }
    final previousRemoteTrack = _playingRemoteTrack;
    _queueIndex = targetIndex;
    if (_queue[_queueIndex].remote != null) {
      _previousRemoteTrackForCache = previousRemoteTrack;
    }
    _markCurrentQueueIndexPlayed();
    _publishPlaybackQueue();
    unawaited(_maybeExtendRecommendationQueue());
    await _playQueueItem(_queue[_queueIndex]);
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
    final current = state.value;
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

  Future<void> playNext({
    bool automatic = false,
    bool fromRemoteSpeaker = false,
  }) {
    final roomService = ref.read(listeningRoomServiceProvider);
    if (!automatic && roomService.isInRoom && !roomService.isHost) {
      final spanish = ref.read(appStringsProvider).language != 'en';
      ref
          .read(listeningRoomGuestNoticeProvider.notifier)
          .show(
            spanish
                ? 'El DJ controla la reproducción de la sala'
                : 'The DJ controls room playback',
          );
      return Future.value();
    }
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      if (automatic && !fromRemoteSpeaker) {
        // En modo control remoto, el avance disparado por el reproductor local
        // (pausado a propósito) no significa nada: se ignora.
        return Future.value();
      }
      if (!fromRemoteSpeaker) {
        // 'next' pulsado por el usuario: el altavoz remoto adelanta su cola.
        return sync.sendRemoteControlCommand(commandType: 'next');
      }
      // El altavoz terminó su canción; la cola real vive en el mando, que es
      // quien debe elegir la siguiente y encaminársela (cae al camino local).
    }
    final inFlight = _nextNavigationInFlight;
    if (inFlight != null) {
      final startedAt = _nextNavigationStartedAt;
      if (startedAt == null ||
          DateTime.now().difference(startedAt) < _nextNavigationMaxWait) {
        return inFlight;
      }
      // A stalled resolver must not make the Next button unusable until the
      // current song ends. Invalidate the old transition; its generation and
      // play-request checks will make any late completion harmless.
      _queueNavigationGeneration++;
      _nextNavigationInFlight = null;
      _nextNavigationStartedAt = null;
      _playRequestId++;
      _pendingRemoteSnapshot = null;
      _remoteRetry.resetForSelection();
    }

    final generation = _queueNavigationGeneration;
    final operation = _performPlayNext(
      automatic: automatic,
      navigationGeneration: generation,
    );
    _nextNavigationInFlight = operation;
    _nextNavigationStartedAt = DateTime.now();
    return operation.whenComplete(() {
      if (identical(_nextNavigationInFlight, operation)) {
        _nextNavigationInFlight = null;
        _nextNavigationStartedAt = null;
      }
    });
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
    final roomService = ref.read(listeningRoomServiceProvider);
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
    final currentSnap = state.value;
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
        final current = state.value;
        if (current != null) {
          state = AsyncData(current.copyWith(playWhenReady: false));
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

  Future<void> playQueueIndex(int index) async {
    final roomService = ref.read(listeningRoomServiceProvider);
    if (roomService.isGuest) {
      final spanish = ref.read(appStringsProvider).language != 'en';
      ref
          .read(listeningRoomGuestNoticeProvider.notifier)
          .show(
            spanish
                ? 'El DJ controla la reproducción de la sala'
                : 'The DJ controls room playback',
          );
      return;
    }
    _resetQueueNavigation();
    if (index < 0 || index >= _queue.length || index == _queueIndex) {
      return;
    }
    final previousRemoteTrack = _playingRemoteTrack;
    _queueIndex = index;
    if (_queue[_queueIndex].remote != null) {
      _previousRemoteTrackForCache = previousRemoteTrack;
    }
    _markCurrentQueueIndexPlayed();
    _publishPlaybackQueue();
    unawaited(_maybeExtendRecommendationQueue());
    await _playQueueItem(_queue[index]);
  }

  /// Reorders only the active playback queue. The library/playlist itself is
  /// left unchanged. On Android, just_audio receives the same order so its
  /// native next-track behavior stays in sync without restarting the current
  /// item.
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= _queue.length ||
        newIndex < 0 ||
        newIndex >= _queue.length ||
        oldIndex == newIndex ||
        _queue.length < 2) {
      return;
    }
    _resetQueueNavigation();

    _queueNavigation.reorder(oldIndex, newIndex);
    _resetShuffleHistory();
    _publishPlaybackQueue();

    final localQueue = _localQueue;
    final service = ref.read(playerServiceProvider);
    if (_useNativeLocalQueue &&
        localQueue != null &&
        service.supportsLocalQueueReplacement) {
      await service.replaceLocalQueue(localQueue, _queueIndex);
      unawaited(_stageLocalCrossfade());
      return;
    }
    if (_queueIndex >= 0 &&
        _queueIndex < _queue.length &&
        _queue[_queueIndex].remote != null) {
      _remotePrefetch.invalidate();
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    } else {
      unawaited(_stageLocalCrossfade());
    }
  }

  /// Inserts [track] right after the currently playing item in the active queue,
  /// or starts playing it immediately if nothing is queued yet.
  Future<void> enqueueRemoteNext(TrackInfo track) async {
    if (await _interceptListeningRoomGuestTrack(
      queueSourceId: 'enqueue-next',
      remoteTrack: track,
    )) {
      return;
    }
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      unawaited(
        sync.sendRemoteControlCommand(
          commandType: 'addToQueue',
          param: <String, dynamic>{
            'id': track.id,
            'title': track.title,
            'artist': track.artist,
            if (track.album != null) 'album': track.album,
            if (track.thumbnailUrl != null) 'thumbnailUrl': track.thumbnailUrl,
            if (track.duration != null)
              'durationMs': track.duration!.inMilliseconds,
            'url': track.url,
          },
        ),
      );
      return;
    }
    if (_queue.isEmpty || _queueIndex < 0) {
      await playRemote(track, queue: [track]);
      return;
    }
    final nextQueue = List<_QueueItem>.from(_queue);
    final insertIndex = (_queueIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insert(insertIndex, _remoteQueueEntries.newRemoteItem(track));
    _useNativeLocalQueue = false;
    _queue = List<_QueueItem>.unmodifiable(nextQueue);
    _resetShuffleHistory();
    _publishPlaybackQueue();
    _remotePrefetch.invalidate();
    unawaited(_warmUpcomingRemoteTracks(_playRequestId));
  }

  /// Inserts [track] right after the current item (preserving the rest of the
  /// active playlist/radio queue) and immediately starts playing it.
  Future<void> playInsertedNextRemote(TrackInfo track) async {
    if (await _interceptListeningRoomGuestTrack(
      queueSourceId: 'inserted-next',
      remoteTrack: track,
    )) {
      return;
    }
    if (_queue.isEmpty || _queueIndex < 0) {
      await playRemote(track, queue: [track]);
      return;
    }
    final nextQueue = List<_QueueItem>.from(_queue);
    final insertIndex = (_queueIndex + 1).clamp(0, nextQueue.length);
    nextQueue.insert(insertIndex, _remoteQueueEntries.newRemoteItem(track));
    _useNativeLocalQueue = false;
    _queue = List<_QueueItem>.unmodifiable(nextQueue);
    _resetShuffleHistory();
    _publishPlaybackQueue();
    _remotePrefetch.invalidate();
    await playQueueIndex(insertIndex);
  }

  Future<void> stop() async {
    await persistPlaybackSessionNow(force: true);
    _releasePlaybackIntent();
    _userPaused = false;
    _resumeNeedsReload = false;
    _resetQueueNavigation();
    ref.read(remotePlaybackCacheProvider).cancelPlaybackWarmups();
    _remotePrefetch.invalidate();
    _invalidateCrossfadePreparations();
    _playRequestId++;
    _changingLocalTrackRequestId = null;
    _pendingRemoteSnapshot = null;
    _remoteRetry.resetLoadAndFailureState();
    _explicitlyStopped = true;
    final current = state.value;
    if (current != null) {
      state = AsyncData(
        current.copyWith(status: PlayerStatus.stopped, playWhenReady: false),
      );
    }
    await ref.read(playerServiceProvider).stop();
    await _scheduleCrossfadePreparation(null);
    await ref
        .read(remotePlaybackCacheProvider)
        .retainOnlyTracks(const <TrackInfo>[]);
  }

  Future<void> seek(Duration position) async {
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      unawaited(
        sync.sendRemoteControlCommand(
          commandType: 'seek',
          param: position.inMilliseconds,
        ),
      );
      final current = state.value;
      if (current != null) {
        state = AsyncData(current.copyWith(position: position));
      }
      return;
    }
    if (_resumeNeedsReload && !_playWhenReady) {
      // A paused restored queue has no native source loaded yet. Seeking must
      // update its deferred resume point, not the outgoing LIVE source.
      final current = state.value;
      final duration = current?.duration;
      final upper = duration?.inMicroseconds ?? position.inMicroseconds;
      final clamped = Duration(
        microseconds: position.inMicroseconds.clamp(0, math.max(0, upper)),
      );
      _resumePlaybackPosition = clamped;
      if (current != null) {
        final updated = current.copyWith(position: clamped);
        state = AsyncData(updated);
        _maybePersistPlaybackSession(updated, force: true);
      }
      return;
    }
    final seekRequestId = ++_seekRequestId;
    final playRequestId = _playRequestId;
    await ref.read(playerServiceProvider).seek(position);
    if (_disposed ||
        seekRequestId != _seekRequestId ||
        playRequestId != _playRequestId) {
      return;
    }
    final afterSeek = state.value;
    if (afterSeek != null) {
      _maybePersistPlaybackSession(
        afterSeek.copyWith(position: position),
        force: true,
      );
    }
    if (_playingRemoteTrack != null) {
      _remotePrefetch.invalidate();
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    } else {
      unawaited(_stageLocalCrossfade());
    }
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    final sync = InutilPlaybackSyncService.instance;
    if (!sync.isCurrentDeviceActive) {
      unawaited(
        sync.sendRemoteControlCommand(commandType: 'setVolume', param: clamped),
      );
      final current = state.value;
      if (current != null) {
        state = AsyncData(current.copyWith(volume: clamped));
      }
      return;
    }
    await ref.read(playerServiceProvider).setVolume(clamped);
  }

  PlaybackShuffleMode _shuffleMode = PlaybackShuffleMode.off;

  PlaybackShuffleMode get shuffleMode => _shuffleEnabled
      ? (_shuffleMode == PlaybackShuffleMode.off
            ? PlaybackShuffleMode.standard
            : _shuffleMode)
      : PlaybackShuffleMode.off;

  void toggleShuffle() {
    setShuffleEnabled(!_shuffleEnabled);
  }

  /// Spotify-style 3-step cycle on tap:
  /// `Off → Aleatorio → Aleatorio inteligente ✨ → Off`.
  PlaybackShuffleMode cycleShuffleMode() {
    final next = switch (shuffleMode) {
      PlaybackShuffleMode.off => PlaybackShuffleMode.standard,
      PlaybackShuffleMode.standard => PlaybackShuffleMode.smart,
      PlaybackShuffleMode.smart ||
      PlaybackShuffleMode.discovery => PlaybackShuffleMode.off,
    };
    setShuffleMode(next);
    return next;
  }

  void setShuffleMode(
    PlaybackShuffleMode mode, {
    bool fromRemoteCommand = false,
  }) {
    if (isLiveQueueActive && mode != PlaybackShuffleMode.off) return;
    final enable = mode != PlaybackShuffleMode.off;
    final previousMode = shuffleMode;
    _shuffleMode = mode;

    if (_shuffleEnabled != enable) {
      setShuffleEnabled(enable, fromRemoteCommand: fromRemoteCommand);
    } else if (enable && previousMode != mode) {
      _resetQueueNavigation();
      _resetShuffleHistory();
      _ensureShufflePlan();
      if (mode == PlaybackShuffleMode.discovery) {
        _applyDiscoveryShuffleOrdering();
      }
      _publishPlaybackQueue();
      _syncPlaybackOptions();
      _remotePrefetch.invalidate();
      unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    } else {
      _syncPlaybackOptions();
    }

    if (mode == PlaybackShuffleMode.discovery && enable) {
      _applyDiscoveryShuffleOrdering();
      _publishPlaybackQueue();
    } else if (enable && _shuffleAvoidRecent) {
      _applyAvoidRecentOrdering();
      _publishPlaybackQueue();
    }
    if (mode == PlaybackShuffleMode.smart && enable) {
      unawaited(_injectSmartShuffleRecommendations());
    }
  }

  bool _shuffleAvoidRecent = true;

  bool get shuffleAvoidRecent => _shuffleAvoidRecent;

  int get upcomingShuffleCount => _shufflePlan.length;

  int get smartShuffleInjectedCount => _queue
      .where((item) => item.logicalEntryId?.startsWith('smart:') ?? false)
      .length;

  void setShuffleAvoidRecent(bool enabled) {
    if (_shuffleAvoidRecent == enabled) return;
    _shuffleAvoidRecent = enabled;
    if (_shuffleEnabled && _shufflePlan.length > 1) {
      if (enabled) {
        _applyAvoidRecentOrdering();
        if (shuffleMode == PlaybackShuffleMode.discovery) {
          _applyDiscoveryShuffleOrdering();
        }
        _publishPlaybackQueue();
      }
    }
  }

  /// Immediately re-randomizes the upcoming shuffle queue without interrupting
  /// the currently playing track.
  int reshuffleNow() {
    if (isLiveQueueActive || _queue.length <= 1) return 0;
    if (!_shuffleEnabled) {
      setShuffleMode(PlaybackShuffleMode.standard);
      return _shufflePlan.length;
    }
    _resetQueueNavigation();
    _resetShuffleHistory();
    _ensureShufflePlan();
    if (_shuffleAvoidRecent) {
      _applyAvoidRecentOrdering();
    }
    if (shuffleMode == PlaybackShuffleMode.discovery) {
      _applyDiscoveryShuffleOrdering();
    }
    _publishPlaybackQueue();
    _syncPlaybackOptions();
    _remotePrefetch.invalidate();
    unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    return _shufflePlan.length;
  }

  /// Moves tracks already heard in the recent listening history toward the back
  /// of the upcoming shuffle plan ("Menos repeticiones" Spotify behavior).
  void _applyAvoidRecentOrdering() {
    if (_queue.length <= 2 || _shufflePlan.length <= 1) return;
    final recent = ref.read(historyProvider).value ?? const <LocalTrack>[];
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

  /// Fetches and interleaves fresh Smart Shuffle recommendations on demand.
  Future<int> boostSmartShuffleRecommendations() async {
    if (isLiveQueueActive || _queue.isEmpty) return 0;
    if (shuffleMode != PlaybackShuffleMode.smart) {
      setShuffleMode(PlaybackShuffleMode.smart);
    }
    return _injectSmartShuffleRecommendations();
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

  bool _smartShuffleFetching = false;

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
    final searchService = ref.read(youtubeMusicSearchProvider);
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

  void setShuffleEnabled(bool enabled, {bool fromRemoteCommand = false}) {
    if (isLiveQueueActive && enabled) return;
    if (!enabled) {
      _shuffleMode = PlaybackShuffleMode.off;
    } else if (_shuffleMode == PlaybackShuffleMode.off) {
      _shuffleMode = PlaybackShuffleMode.standard;
    }
    final sync = InutilPlaybackSyncService.instance;
    if (!fromRemoteCommand && !sync.isCurrentDeviceActive) {
      _shuffleEnabled = enabled;
      unawaited(
        sync.sendRemoteControlCommand(
          commandType: 'setShuffle',
          param: enabled,
        ),
      );
      final current = state.value;
      if (current != null) {
        state = AsyncData(current.copyWith(shuffleEnabled: enabled));
      }
      return;
    }
    if (_shuffleEnabled == enabled) {
      return;
    }
    _resetQueueNavigation();
    _shuffleEnabled = enabled;
    _resetShuffleHistory();
    if (enabled) {
      _ensureShufflePlan();
    }
    _publishPlaybackQueue();
    _syncPlaybackOptions();
    _remotePrefetch.invalidate();
    if (enabled && _queue.length <= _recommendationQueueExtensionThreshold + 1) {
      unawaited(_maybeExtendRecommendationQueue(atQueueEnd: _queue.length <= 1));
    }
    unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    unawaited(_stageLocalCrossfade());
  }

  void cycleRepeatMode() {
    setRepeatMode(switch (_repeatMode) {
      PlaybackRepeatMode.off => PlaybackRepeatMode.all,
      PlaybackRepeatMode.all => PlaybackRepeatMode.one,
      PlaybackRepeatMode.one => PlaybackRepeatMode.off,
    });
  }

  Future<bool> toggleCurrentFavorite() async {
    final snapshot =
        state.value ?? ref.read(playerServiceProvider).currentSnapshot;
    if (snapshot.isExternal) return false;

    final playlists = ref.read(playlistsControllerProvider.notifier);
    if (_queueIndex >= 0 && _queueIndex < _queue.length) {
      final current = _queue[_queueIndex];
      final local = current.local;
      if (local != null) {
        return playlists.toggleFavorite(local.id);
      }
      final remote = current.remote;
      if (remote != null) return playlists.toggleFavoriteRemote(remote);
    }

    final trackId = snapshot.trackId?.trim();
    if (trackId == null || trackId.isEmpty) return false;
    if (!snapshot.isRemote) return playlists.toggleFavorite(trackId);

    final sourceUrl = snapshot.sourceUrl?.trim();
    if (sourceUrl == null || sourceUrl.isEmpty) return false;
    final remote =
        currentRemoteTrackFor(sourceUrl) ??
        TrackInfo(
          id: trackId,
          title: snapshot.title ?? 'Untitled',
          artist: snapshot.artist ?? 'Unknown',
          url: sourceUrl,
          thumbnailUrl: snapshot.thumbnailUrl,
          duration: snapshot.duration,
          album: snapshot.album,
        );
    return playlists.toggleFavoriteRemote(remote);
  }

  void setRepeatMode(
    PlaybackRepeatMode mode, {
    bool fromRemoteCommand = false,
  }) {
    if (isLiveQueueActive && mode != PlaybackRepeatMode.off) return;
    final sync = InutilPlaybackSyncService.instance;
    if (!fromRemoteCommand && !sync.isCurrentDeviceActive) {
      _repeatMode = mode;
      unawaited(
        sync.sendRemoteControlCommand(
          commandType: 'setRepeat',
          param: mode.name,
        ),
      );
      final current = state.value;
      if (current != null) {
        state = AsyncData(current.copyWith(repeatMode: mode));
      }
      return;
    }
    if (_repeatMode == mode) {
      return;
    }
    _resetQueueNavigation();
    _repeatMode = mode;
    _syncPlaybackOptions();
    _remotePrefetch.invalidate();
    unawaited(_warmUpcomingRemoteTracks(_playRequestId));
    unawaited(_stageLocalCrossfade());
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
          final service = ref.read(playerServiceProvider);
          _userPaused = true;
          _releasePlaybackIntent();
          unawaited(service.pause());
          final current = state.value ?? service.currentSnapshot;
          state = AsyncData(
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
          ref.read(playerServiceProvider) is AudioSourceUpgradePlayer) {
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
        ref.read(audioQualityUpgradeStateProvider).active) {
      return;
    }
    final cache = ref.read(remotePlaybackCacheProvider);
    final service = ref.read(playerServiceProvider);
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
    final upcomingTracks = plan.upcoming
        .take(2)
        .map((entry) => entry.track)
        .toList(growable: false);
    if (upcomingTracks.isNotEmpty) {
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
      cacheEnabled: cache.isEnabled,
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
        final preBudget = ref.read(audioQualityPreResolveTimeoutProvider);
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
        ref.read(audioQualityUpgradeStateProvider).active) {
      return Future<void>.value();
    }
    return _crossfadePreparation.schedule(
      isDisposed: () => _disposed,
      service: () => ref.read(playerServiceProvider),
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
      depth: _remotePrefetchDepth,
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
        playlistId: _playlistIdFromQueueSourceId(_activeLocalQueueSourceId),
        isFavorite: ref.read(favoriteTrackIdsProvider).contains(local.id),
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
      playlistId: _playlistIdFromQueueSourceId(_activeLocalQueueSourceId),
      isFavorite: ref.read(favoriteTrackIdsProvider).contains(local.id),
    );
  }

  /// Quiesces pending writes before recommendation rows are deleted.
  Future<void> resetRecommendationHistoryTracking() async {
    await _playbackHistoryTracker?.reset();
  }

  /// Prevents playback snapshots from writing into a database while a backup
  /// transaction replaces it. Pending writes are fully drained first.
  Future<void> suspendRecommendationHistoryTracking() async {
    _recommendationHistorySuspended = true;
    await _playbackHistoryTracker?.setEnabled(false);
  }

  Future<void> resumeRecommendationHistoryTracking() async {
    _recommendationHistorySuspended = false;
    if (_disposed) {
      return;
    }
    final enabled =
        ref
            .read(settingsControllerProvider)
            .asData
            ?.value
            .recommendationHistoryEnabled ??
        false;
    final tracker = _playbackHistoryTracker;
    await tracker?.setEnabled(enabled);
    if (enabled &&
        tracker != null &&
        identical(_playbackHistoryTracker, tracker)) {
      final service = ref.read(playerServiceProvider);
      final current = state.value ?? service.currentSnapshot;
      _observePlaybackHistory(_decorateSnapshot(current));
    }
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

  /// Returns the exact next remote tracks that will play (respecting shuffle
  /// history/plan and repeat-all wrap) so Smart Cache prefetches the right
  /// Canvas and HD artwork ahead of time.
  List<TrackInfo> upcomingRemoteTracksForPrefetch({int maxTracks = 3}) {
    final indices = _computeUpcomingQueueIndices(maxTracks: maxTracks);
    if (indices.isEmpty) return const <TrackInfo>[];
    final out = <TrackInfo>[];
    for (final idx in indices) {
      final entry = _queue[idx];
      final local = entry.local;
      final remote =
          entry.remote ??
          (local != null ? _catalogTrackForDownload(local) : null);
      if (remote != null && remote.id.trim().isNotEmpty) {
        out.add(remote);
      }
    }
    return out;
  }

  void _publishPlaybackQueue() {
    ref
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

  /// Returns the canonical catalog metadata for the currently playing remote
  /// item. Player actions use this instead of rebuilding a lossy TrackInfo
  /// from the compact playback snapshot.
  TrackInfo? currentRemoteTrackFor(String sourceUrl) {
    final current = _playingRemoteTrack;
    return current != null && current.url == sourceUrl ? current : null;
  }

  LocalTrack? currentLocalTrackFor(String? trackId) {
    if (_activePlaybackIsRemote ||
        _queueIndex < 0 ||
        _queueIndex >= _queue.length) {
      return null;
    }
    final current = _queue[_queueIndex].local;
    return current?.id == trackId ? current : null;
  }

  /// The native queue can start a prefetched song without resolving it again.
  /// Keep the format of that prepared source available to the player UI.
  RemotePlaybackSource? preparedAudioSourceFor(String sourceUrl) {
    final entryId = _currentRemoteQueueEntryId;
    if (entryId == null) return null;
    final source = _preparedRemoteAudioSources[entryId];
    return source?.track.url == sourceUrl ? source : null;
  }

  void _rememberPreparedAudioSource(RemotePlaybackSource source) {
    if (_disposed) return;
    _preparedRemoteAudioSources[source.queueEntryId] = source;
  }

  /// Refreshes the metadata of the active remote item without reopening its
  /// audio source or changing the current playback position.
  ///
  /// Shared links can begin playback while a slower catalog lookup is still
  /// resolving. The late result is accepted only if the same logical item is
  /// still active, so a previous link can never overwrite a newer song.
  bool enrichCurrentRemoteTrackMetadata(TrackInfo metadata) {
    final current = _playingRemoteTrack;
    if (current == null || !_sameLogicalRemoteTrack(current, metadata)) {
      return false;
    }

    final enriched = current.copyWith(
      title: metadata.title.trim().isEmpty ? current.title : metadata.title,
      artist: metadata.artist.trim().isEmpty ? current.artist : metadata.artist,
      thumbnailUrl: metadata.thumbnailUrl ?? current.thumbnailUrl,
      catalogThumbnailUrl:
          metadata.catalogThumbnailUrl ?? current.catalogThumbnailUrl,
      duration: metadata.duration ?? current.duration,
      album: metadata.album ?? current.album,
      albumBrowseId: metadata.albumBrowseId ?? current.albumBrowseId,
      viewCount: metadata.viewCount ?? current.viewCount,
      artists: metadata.artists.isEmpty ? current.artists : metadata.artists,
      artistBrowseIds: metadata.artistBrowseIds.isEmpty
          ? current.artistBrowseIds
          : metadata.artistBrowseIds,
      metadataSource: metadata.metadataSource,
    );
    _replaceCurrentRemoteTrack(enriched);

    final pending = _pendingRemoteSnapshot;
    if (pending != null && pending.queueEntryId == _currentRemoteQueueEntryId) {
      _pendingRemoteSnapshot = pending.copyWith(
        title: enriched.title,
        artist: enriched.artist,
        album: enriched.album,
        thumbnailUrl: _stableRemoteThumbnail(enriched, pending.thumbnailUrl),
        duration: enriched.duration ?? pending.duration,
      );
    }

    if (!_disposed) {
      final snapshot =
          state.value ?? ref.read(playerServiceProvider).currentSnapshot;
      state = AsyncData(_decorateSnapshot(snapshot));
    }
    return true;
  }

  void _syncPlaybackOptions() {
    final snapshot =
        state.value ?? ref.read(playerServiceProvider).currentSnapshot;
    state = AsyncData(_decorateSnapshot(snapshot));
    unawaited(_syncNativePlaybackOptions());
  }

  Future<void> _syncNativePlaybackOptions() {
    final desiredShuffle = _useNativeLocalQueue ? _shuffleEnabled : false;
    final desiredRepeat = _useNativeLocalQueue
        ? _repeatMode
        : PlaybackRepeatMode.off;
    return _playbackOptionsSync.synchronize(
      isDisposed: () => _disposed,
      service: () => ref.read(playerServiceProvider),
      shuffleEnabled: desiredShuffle,
      repeatMode: desiredRepeat,
      onSuccess: () => ref.read(playerActionFailureProvider.notifier).clear(),
      onFailure: (error, stackTrace) {
        debugPrint('Playback option sync failed: $error\n$stackTrace');
        ref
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
    final current = state.value;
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

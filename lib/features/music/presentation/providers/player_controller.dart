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
  Ref get _ctrlRef => ref;
  AsyncValue<PlayerSnapshot> get _ctrlState => state;
  set _ctrlState(AsyncValue<PlayerSnapshot> next) => state = next;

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
      InutilFirestoreService.instance.resetHttpClient();
      InutixMediaVaultClient.resetSharedHttpClient();
      NotificationArtworkService.instance.resetHttpClient();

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


  /// Fetches and interleaves fresh Smart Shuffle recommendations on demand.
  Future<int> boostSmartShuffleRecommendations() async {
    if (isLiveQueueActive || _queue.isEmpty) return 0;
    if (shuffleMode != PlaybackShuffleMode.smart) {
      setShuffleMode(PlaybackShuffleMode.smart);
    }
    return _injectSmartShuffleRecommendations();
  }


  bool _smartShuffleFetching = false;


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




}

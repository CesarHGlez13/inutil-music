import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/firebase/firebase_playback_sync_service.dart';
import '../../../../core/firebase/listening_room_service.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../../domain/entities/local_track.dart';
import 'music_providers.dart';

final listeningRoomServiceProvider = Provider<ListeningRoomService>((ref) {
  final service = ListeningRoomService();
  ref.onDispose(service.dispose);
  return service;
});

final listeningRoomStateProvider = StreamProvider<ListeningRoomState?>((ref) {
  final service = ref.watch(listeningRoomServiceProvider);
  late final StreamController<ListeningRoomState?> controller;
  void emit() {
    if (!controller.isClosed) {
      controller.add(service.room);
    }
  }

  controller = StreamController<ListeningRoomState?>.broadcast(
    onListen: emit,
  );
  service.addListener(emit);
  ref.onDispose(() {
    service.removeListener(emit);
    unawaited(controller.close());
  });
  return controller.stream;
});

/// True when the current user is inside an active Listening Room and permitted
/// to add tracks to its collaborative queue. Watching this boolean instead of
/// [listeningRoomStateProvider] prevents search/playlist rows from rebuilding
/// on every 2-second playback-position poll.
final listeningRoomCanQueueProvider = Provider<bool>((ref) {
  final service = ref.watch(listeningRoomServiceProvider);
  return ref.watch(
    listeningRoomStateProvider.select((state) {
      final room = state.hasValue ? state.value : service.room;
      if (room == null) return false;
      return service.isHost || room.allowGuestQueue;
    }),
  );
});

/// Ephemeral feedback message emitted when a Listening Room guest's tap on a
/// song or transport button is routed into the collaborative room queue instead
/// of hijacking local playback.
@immutable
class ListeningRoomGuestNotice {
  const ListeningRoomGuestNotice({
    required this.seq,
    required this.message,
    this.isError = false,
  });

  final int seq;
  final String message;
  final bool isError;
}

class ListeningRoomGuestNoticeNotifier
    extends Notifier<ListeningRoomGuestNotice?> {
  int _seq = 0;

  @override
  ListeningRoomGuestNotice? build() => null;

  void show(String message, {bool isError = false}) {
    state = ListeningRoomGuestNotice(
      seq: ++_seq,
      message: message,
      isError: isError,
    );
  }
}

final listeningRoomGuestNoticeProvider =
    NotifierProvider<
      ListeningRoomGuestNoticeNotifier,
      ListeningRoomGuestNotice?
    >(ListeningRoomGuestNoticeNotifier.new);

/// Outcome of intercepting a user-initiated playback request while in a room.
enum ListeningRoomGuestInterceptResult {
  /// Caller is not a guest, or this is an internal room-sync playback call.
  allowLocalPlayback,

  /// Caller is a guest and the tapped track was added to the collaborative queue.
  queuedToRoom,

  /// Caller is a guest and local playback was blocked (guest queue disabled,
  /// track is local-only without a shareable catalog ID, or queue write failed).
  blockedByRoom,
}

/// Converts a downloaded [LocalTrack] into a shareable [ListeningRoomTrack]
/// when it has a valid catalog `sourceUrl` / video ID; returns `null` for
/// pure offline files that other room members cannot stream.
ListeningRoomTrack? listeningRoomTrackFromLocalTrack(LocalTrack track) {
  final sourceUrl = track.sourceUrl?.trim() ?? '';
  final canonicalId = canonicalListeningRoomTrackId(
    sourceUrl: sourceUrl,
    rawTrackId: track.id,
  );
  // Require a catalog source URL (or 11-char YouTube ID) so we never push
  // device-only file hashes that other phones cannot play.
  final hasCatalogSource =
      sourceUrl.startsWith('http://') || sourceUrl.startsWith('https://');
  if (!hasCatalogSource || canonicalId.isEmpty) {
    return null;
  }
  return ListeningRoomTrack(
    trackId: canonicalId,
    title: track.title.trim().isNotEmpty ? track.title.trim() : 'Canción',
    artist: track.artist.trim().isNotEmpty
        ? track.artist.trim()
        : 'Inutix Music',
    album: track.album,
    thumbnailUrl: track.catalogThumbnailUrl ?? track.thumbnailPath,
    durationMs: track.duration?.inMilliseconds ?? 0,
    url: sourceUrl,
  );
}

/// Pure, testable guest-mode playback interceptor:
/// - Host or non-room users always proceed with normal local playback.
/// - Internal room sync calls (`queueSourceId` starting with `listening-room:`)
///   always proceed so the guest player follows the DJ.
/// - Any other song selection by a **guest** is routed to `service.addToQueue`
///   when `room.allowGuestQueue` is enabled, instead of overriding the room's
///   active song locally.
Future<({ListeningRoomGuestInterceptResult result, String? message, bool isError})>
interceptListeningRoomGuestTrackSelection({
  required ListeningRoomService service,
  required String? queueSourceId,
  required ListeningRoomTrack? track,
  bool spanish = true,
}) async {
  if (!service.isInRoom || service.isHost) {
    return (
      result: ListeningRoomGuestInterceptResult.allowLocalPlayback,
      message: null,
      isError: false,
    );
  }
  if (queueSourceId != null && queueSourceId.startsWith('listening-room:')) {
    return (
      result: ListeningRoomGuestInterceptResult.allowLocalPlayback,
      message: null,
      isError: false,
    );
  }
  final room = service.room;
  if (room == null) {
    return (
      result: ListeningRoomGuestInterceptResult.allowLocalPlayback,
      message: null,
      isError: false,
    );
  }
  if (!room.allowGuestQueue) {
    return (
      result: ListeningRoomGuestInterceptResult.blockedByRoom,
      message: spanish
          ? 'Solo el DJ puede elegir o agregar canciones en esta sala'
          : 'Only the DJ can change or queue songs in this room',
      isError: true,
    );
  }
  if (track == null || !track.isValid) {
    return (
      result: ListeningRoomGuestInterceptResult.blockedByRoom,
      message: spanish
          ? 'Solo puedes agregar canciones del catálogo a la cola de la sala'
          : 'Only catalog songs can be added to the room queue',
      isError: true,
    );
  }
  final ok = await service.addToQueue(track);
  if (ok) {
    return (
      result: ListeningRoomGuestInterceptResult.queuedToRoom,
      message: spanish
          ? '«${track.title}» añadida a la cola de la sala'
          : '«${track.title}» added to the room queue',
      isError: false,
    );
  }
  return (
    result: ListeningRoomGuestInterceptResult.blockedByRoom,
    message: spanish
        ? 'No se pudo añadir «${track.title}» a la cola de la sala'
        : 'Could not add «${track.title}» to the room queue',
    isError: true,
  );
}

/// Extracts the canonical video/track identifier for Listening Room comparisons.
String canonicalListeningRoomTrackId({
  String? sourceUrl,
  String? rawTrackId,
}) {
  const codec = InutilTrackLinkCodec();
  final url = sourceUrl?.trim() ?? '';
  final raw = rawTrackId?.trim() ?? '';
  if (url.isNotEmpty) {
    final fromUrl = codec.extractVideoId(url);
    if (fromUrl != null && fromUrl.isNotEmpty) return fromUrl;
  }
  if (raw.isNotEmpty) {
    final fromRaw = codec.extractVideoId(raw);
    if (fromRaw != null && fromRaw.isNotEmpty) return fromRaw;
    return raw;
  }
  return '';
}

/// Sync action planned for a Listening Room guest player.
@immutable
class ListeningRoomGuestSyncPlan {
  const ListeningRoomGuestSyncPlan({
    this.seekToMs,
    this.playbackSpeed,
  });

  /// Non-null when a direct seek is truly required (initial join mid-song,
  /// explicit host seek, or huge outage drift >= 10 s).
  final int? seekToMs;

  /// Non-null when smooth, pitch-preserved micro-speed catchup (or restoration
  /// back to base speed) should be applied instead of a jarring audio jump.
  final double? playbackSpeed;
}

/// Decides how a guest should align right after loading a track:
/// - **Initial join** into a room already mid-song (`targetMs >= 3000`): seek
///   immediately so the new member jumps straight to where everyone is.
/// - **Track change** while already in the room: NEVER chop the intro if the
///   host started near the beginning (`targetMs < 12000`). Let the guest hear
///   the clean intro from `0:00` and glide smoothly into sync via micro-speed.
/// - Only hard-seek on a track change when `targetMs >= 12000` (e.g. host
///   jumped straight into the middle or guest recovered from an outage).
@visibleForTesting
ListeningRoomGuestSyncPlan computeListeningRoomPostLoadSync({
  required bool isInitialJoin,
  required int targetMs,
  double baseSpeed = 1.0,
}) {
  if (isInitialJoin) {
    if (targetMs >= 3000) {
      return ListeningRoomGuestSyncPlan(
        seekToMs: targetMs,
        playbackSpeed: baseSpeed,
      );
    }
    return ListeningRoomGuestSyncPlan(playbackSpeed: baseSpeed);
  }
  if (targetMs >= 12000) {
    return ListeningRoomGuestSyncPlan(
      seekToMs: targetMs,
      playbackSpeed: baseSpeed,
    );
  }
  // Natural track change: keep 0:00 intro intact; gently nudge speed if
  // buffering left this device slightly behind.
  if (targetMs >= 1400) {
    return ListeningRoomGuestSyncPlan(playbackSpeed: baseSpeed * 1.07);
  }
  if (targetMs >= 500) {
    return ListeningRoomGuestSyncPlan(playbackSpeed: baseSpeed * 1.04);
  }
  return ListeningRoomGuestSyncPlan(playbackSpeed: baseSpeed);
}

/// Decides ongoing drift correction during playback (using the shared NTP-like
/// server clock so phone clock skew is eliminated):
/// - Explicit host seek (bumped `seekVersion`, `|drift| >= 1.8 s`) or huge
///   network stall drift (`|drift| >= 10 s`): clean direct seek + reset speed.
/// - Natural small/medium drift (`0.5 s – 9.9 s`): imperceptible pitch-preserved
///   time-stretch (`1.04x–1.07x` / `0.93x–0.96x`) so audio NEVER jumps or cuts.
/// - Within `±250 ms`: restore [baseSpeed] cleanly (tight hysteresis dead-band).
@visibleForTesting
ListeningRoomGuestSyncPlan computeListeningRoomOngoingSync({
  required int localMs,
  required int targetMs,
  required bool explicitHostSeek,
  required double baseSpeed,
  required double currentSpeed,
  required bool canHardSeek,
}) {
  final driftMs = targetMs - localMs;
  final absDrift = driftMs.abs();

  if (explicitHostSeek && absDrift >= 1800) {
    return ListeningRoomGuestSyncPlan(
      seekToMs: targetMs,
      playbackSpeed: baseSpeed,
    );
  }
  if (canHardSeek && absDrift >= 10000) {
    return ListeningRoomGuestSyncPlan(
      seekToMs: targetMs,
      playbackSpeed: baseSpeed,
    );
  }

  double desiredSpeed = currentSpeed;
  if (absDrift <= 250) {
    desiredSpeed = baseSpeed;
  } else if (driftMs >= 1400) {
    desiredSpeed = baseSpeed * 1.07;
  } else if (driftMs >= 500) {
    desiredSpeed = baseSpeed * 1.04;
  } else if (driftMs <= -1400) {
    desiredSpeed = baseSpeed * 0.93;
  } else if (driftMs <= -500) {
    desiredSpeed = baseSpeed * 0.96;
  }

  final clamped = clampPlaybackSpeed(desiredSpeed);
  if ((clamped - currentSpeed).abs() >= 0.005) {
    return ListeningRoomGuestSyncPlan(playbackSpeed: clamped);
  }
  return const ListeningRoomGuestSyncPlan();
}

/// Keeps the active [PlayerController] synchronized with the active Listening
/// Room (publishes playback and auto-advances collaborative queue when Host;
/// follows track/play/pause/position with smooth drift compensation when Guest).
final listeningRoomPlayerBridgeProvider = Provider<void>((ref) {
  final service = ref.watch(listeningRoomServiceProvider);
  String? lastPublishedTrackId;
  String? lastPublishedNextTrackId;
  bool? lastPublishedPlaying;
  int lastPublishedPosMs = 0;
  DateTime lastPublishAt = DateTime.fromMillisecondsSinceEpoch(0);

  String? lastAutoAdvancedTrackId;
  bool hostAutoAdvanceBusy = false;

  String? lastGuestTrackId;
  String? lastPrewarmedTrackId;
  int? lastObservedSeekVersion;
  bool hasSyncedFirstTrackInSession = false;
  double appliedGuestSpeed = 1.0;
  DateTime? lastGuestAttemptAt;
  DateTime? lastGuestSeekAt;
  bool guestSyncBusy = false;

  // Cache the user's base playback speed so the dispose path below never
  // calls `ref.read` inside a Riverpod life-cycle callback (which trips the
  // `_debugCallbackStack == 0` assertion in Riverpod 3).
  double cachedBaseSpeed = clampPlaybackSpeed(
    ref.read(settingsControllerProvider).asData?.value.playbackSpeed ?? 1.0,
  );
  ref.listen(settingsControllerProvider, (_, next) {
    cachedBaseSpeed = clampPlaybackSpeed(
      next.asData?.value.playbackSpeed ?? 1.0,
    );
  });
  PlaybackSpeedCapablePlayer? guestSpeedPlayer;
  bool guestSpeedActive = false;

  double userBaseSpeed() => cachedBaseSpeed;

  Future<void> applyGuestSpeed(double speed, {bool isGuest = true}) async {
    final normalized = clampPlaybackSpeed(speed);
    if ((appliedGuestSpeed - normalized).abs() < 0.005) return;
    appliedGuestSpeed = normalized;
    final playerService = ref.read(playerServiceProvider);
    if (playerService is PlaybackSpeedCapablePlayer) {
      guestSpeedPlayer = playerService as PlaybackSpeedCapablePlayer;
      guestSpeedActive = isGuest;
      try {
        await (playerService as PlaybackSpeedCapablePlayer).setPlaybackSpeed(
          normalized,
        );
      } catch (error) {
        debugPrint('ListeningRoom smooth speed sync failed: $error');
      }
    }
  }

  Future<void> restoreGuestBaseSpeed() =>
      applyGuestSpeed(cachedBaseSpeed, isGuest: false);

  void maybePrewarmUpcomingTrack(ListeningRoomState room) {
    final upcoming = room.sortedQueue.isNotEmpty
        ? room.sortedQueue.first.track
        : room.nextTrack;
    if (upcoming == null || !upcoming.isValid) return;
    final upcomingId = canonicalListeningRoomTrackId(
      sourceUrl: upcoming.url,
      rawTrackId: upcoming.trackId,
    );
    if (upcomingId.isEmpty ||
        upcomingId == lastPrewarmedTrackId ||
        upcomingId == lastGuestTrackId) {
      return;
    }
    lastPrewarmedTrackId = upcomingId;
    unawaited(
      ref
          .read(remoteTrackResolverProvider)
          .resolve(upcoming.toTrackInfo())
          .then<void>((_) {}, onError: (_) {}),
    );
  }

  Future<void> maybeAutoAdvanceCollaborativeQueue(
    String finishedTrackId,
  ) async {
    if (!service.isHost || hostAutoAdvanceBusy) return;
    final room = service.room;
    if (room == null || room.sortedQueue.isEmpty) return;
    if (lastAutoAdvancedTrackId == finishedTrackId) return;
    hostAutoAdvanceBusy = true;
    lastAutoAdvancedTrackId = finishedTrackId;
    try {
      final next = await service.popNextQueuedTrack();
      if (next != null && service.isHost) {
        await ref
            .read(playerControllerProvider.notifier)
            .playInsertedNextRemote(next.track.toTrackInfo());
      }
    } catch (error) {
      debugPrint('ListeningRoom auto-advance failed: $error');
    } finally {
      hostAutoAdvanceBusy = false;
    }
  }

  // 1. Host -> Room push when local PlayerController changes.
  ref.listen<AsyncValue<PlayerSnapshot>>(playerControllerProvider, (_, next) {
    final snap = next.asData?.value;
    if (snap == null || !service.isHost) return;
    final canonicalId = canonicalListeningRoomTrackId(
      sourceUrl: snap.sourceUrl,
      rawTrackId: snap.trackId,
    );
    if (canonicalId.isEmpty) return;

    // Auto-advance the highest-voted collaborative queue track when the host's
    // current song finishes.
    final durationMs = snap.duration?.inMilliseconds ?? 0;
    final posMs = snap.position.inMilliseconds;
    final nearTrackEnd =
        snap.status == PlayerStatus.completed ||
        (snap.status == PlayerStatus.playing &&
            durationMs > 8000 &&
            posMs >= durationMs - 1100);
    if (nearTrackEnd && (service.room?.sortedQueue.isNotEmpty ?? false)) {
      unawaited(maybeAutoAdvanceCollaborativeQueue(canonicalId));
      return;
    }

    if (canonicalId != lastAutoAdvancedTrackId &&
        snap.status == PlayerStatus.playing &&
        posMs < 5000) {
      lastAutoAdvancedTrackId = null;
    }

    final isPlaying = snap.status == PlayerStatus.playing;
    final now = DateTime.now();

    final trackChanged = canonicalId != lastPublishedTrackId;
    final playStateChanged = isPlaying != lastPublishedPlaying;
    // Compare against expected timeline progression so normal 1x playback never
    // triggers a false manual-seek event on guests.
    final elapsedSincePublishMs = now.difference(lastPublishAt).inMilliseconds;
    final expectedPosMs =
        lastPublishedPosMs +
        (lastPublishedPlaying == true && elapsedSincePublishMs > 0
            ? elapsedSincePublishMs
            : 0);
    final manualSeek =
        !trackChanged &&
        lastPublishAt.millisecondsSinceEpoch > 0 &&
        (posMs - expectedPosMs).abs() > 2500 &&
        elapsedSincePublishMs >= 600;
    final heartbeatDue =
        isPlaying && now.difference(lastPublishAt) >= const Duration(seconds: 4);

    // Advertise the host's upcoming track so guests pre-warm its audio stream
    // before the current song ends (near-zero transition delay).
    final collaborativeNext = service.room?.sortedQueue.isNotEmpty == true
        ? service.room!.sortedQueue.first.track
        : null;
    ListeningRoomTrack? upcomingNext = collaborativeNext;
    if (upcomingNext == null) {
      final hostUpcoming = ref
          .read(playerControllerProvider.notifier)
          .upcomingRemoteTracksForPrefetch(maxTracks: 1);
      if (hostUpcoming.isNotEmpty) {
        upcomingNext = ListeningRoomTrack.fromTrackInfo(hostUpcoming.first);
      }
    }
    final upcomingNextId = upcomingNext == null
        ? null
        : canonicalListeningRoomTrackId(
            sourceUrl: upcomingNext.url,
            rawTrackId: upcomingNext.trackId,
          );
    final nextTrackChanged =
        upcomingNextId != null &&
        upcomingNextId.isNotEmpty &&
        upcomingNextId != lastPublishedNextTrackId;

    if (!trackChanged &&
        !playStateChanged &&
        !manualSeek &&
        !heartbeatDue &&
        !nextTrackChanged) {
      return;
    }

    lastPublishedTrackId = canonicalId;
    if (upcomingNextId != null && upcomingNextId.isNotEmpty) {
      lastPublishedNextTrackId = upcomingNextId;
    }
    lastPublishedPlaying = isPlaying;
    lastPublishedPosMs = posMs;
    lastPublishAt = now;

    final track = ListeningRoomTrack(
      trackId: canonicalId,
      title: (snap.title ?? '').trim().isNotEmpty ? snap.title!.trim() : 'Canción',
      artist: (snap.artist ?? '').trim().isNotEmpty
          ? snap.artist!.trim()
          : 'Inutix Music',
      album: snap.album,
      thumbnailUrl: snap.thumbnailUrl,
      durationMs: durationMs,
      url: snap.sourceUrl?.trim().isNotEmpty == true
          ? snap.sourceUrl!.trim()
          : 'https://music.youtube.com/watch?v=$canonicalId',
    );
    unawaited(
      service.publishHostPlayback(
        track: track,
        nextTrack: upcomingNext,
        positionMs: posMs,
        isPlaying: isPlaying,
        isExplicitSeek: manualSeek,
      ),
    );
  });

  // 2. Room -> Guest pull when room updates arrive.
  Future<void> applyGuestSync() async {
    if (!service.isGuest || guestSyncBusy) return;
    final room = service.room;
    final remoteTrack = room?.currentTrack;
    if (room == null || remoteTrack == null || !remoteTrack.isValid) return;

    maybePrewarmUpcomingTrack(room);

    guestSyncBusy = true;
    try {
      final playerCtrl = ref.read(playerControllerProvider.notifier);
      final localSnap = ref.read(playerControllerProvider).asData?.value;
      final localTrackId = canonicalListeningRoomTrackId(
        sourceUrl: localSnap?.sourceUrl,
        rawTrackId: localSnap?.trackId,
      );
      final remoteCanonicalId = canonicalListeningRoomTrackId(
        sourceUrl: remoteTrack.url,
        rawTrackId: remoteTrack.trackId,
      );

      if (localTrackId != remoteCanonicalId &&
          lastGuestTrackId != remoteCanonicalId) {
        final now = DateTime.now();
        if (lastGuestAttemptAt != null &&
            now.difference(lastGuestAttemptAt!) < const Duration(seconds: 2)) {
          return;
        }
        lastGuestAttemptAt = now;
        final isInitialJoin = !hasSyncedFirstTrackInSession;
        final preLoadTargetMs = room.estimatedPositionMsAt(service.serverNow());
        // Mute briefly ONLY when we know we will immediately pause (host still
        // loading) or jump straight into mid-song on initial join, eliminating
        // any audible 0:00 blip before the seek/pause lands.
        final silentHandoff =
            !room.isPlaying || (isInitialJoin && preLoadTargetMs >= 3000);
        final savedVolume = (localSnap?.volume ?? 1.0).clamp(0.0, 1.0);
        await applyGuestSpeed(userBaseSpeed());
        if (silentHandoff && savedVolume > 0.01) {
          await playerCtrl.setVolume(0.0);
        }
        try {
          await playerCtrl.playRemote(
            remoteTrack.toTrackInfo(),
            queueSourceId: 'listening-room:${room.code}',
          );
          // Mark track synced only after playRemote succeeds so transient errors
          // can retry cleanly on the next poll.
          lastGuestTrackId = remoteCanonicalId;
          hasSyncedFirstTrackInSession = true;
          final latestRoom = service.room ?? room;
          lastObservedSeekVersion = latestRoom.seekVersion;
          final postLoadTargetMs = latestRoom.estimatedPositionMsAt(
            service.serverNow(),
          );
          if (!latestRoom.isPlaying) {
            await playerCtrl.pause();
            await restoreGuestBaseSpeed();
          } else {
            final plan = computeListeningRoomPostLoadSync(
              isInitialJoin: isInitialJoin,
              targetMs: postLoadTargetMs,
              baseSpeed: userBaseSpeed(),
            );
            if (plan.seekToMs != null) {
              lastGuestSeekAt = DateTime.now();
              await playerCtrl.seek(Duration(milliseconds: plan.seekToMs!));
            }
            if (plan.playbackSpeed != null) {
              await applyGuestSpeed(plan.playbackSpeed!);
            }
          }
        } finally {
          if (silentHandoff && savedVolume > 0.01) {
            await playerCtrl.setVolume(savedVolume);
          }
        }
        return;
      }

      if (localSnap != null) {
        // Never fight a track that is still loading.
        if (localSnap.status == PlayerStatus.loading) {
          return;
        }
        final localPlaying = localSnap.status == PlayerStatus.playing;
        if (room.isPlaying && !localPlaying) {
          await playerCtrl.resume();
        } else if (!room.isPlaying && localPlaying) {
          await playerCtrl.pause();
          await restoreGuestBaseSpeed();
          return;
        }
        if (!room.isPlaying) {
          await restoreGuestBaseSpeed();
          return;
        }

        final explicitHostSeek =
            lastObservedSeekVersion != null &&
            room.seekVersion > lastObservedSeekVersion!;
        lastObservedSeekVersion = room.seekVersion;

        final targetPosMs = room.estimatedPositionMsAt(service.serverNow());
        final localPosMs = localSnap.position.inMilliseconds;
        final now = DateTime.now();
        final canHardSeek =
            lastGuestSeekAt == null ||
            now.difference(lastGuestSeekAt!) >= const Duration(seconds: 5);

        final plan = computeListeningRoomOngoingSync(
          localMs: localPosMs,
          targetMs: targetPosMs,
          explicitHostSeek: explicitHostSeek,
          baseSpeed: userBaseSpeed(),
          currentSpeed: appliedGuestSpeed,
          canHardSeek: canHardSeek,
        );
        if (plan.seekToMs != null) {
          lastGuestSeekAt = now;
          await playerCtrl.seek(Duration(milliseconds: plan.seekToMs!));
        }
        if (plan.playbackSpeed != null) {
          await applyGuestSpeed(plan.playbackSpeed!);
        }
      }
    } catch (error) {
      debugPrint('ListeningRoom guest sync failed: $error');
    } finally {
      guestSyncBusy = false;
    }
  }

  void onRoomChanged() {
    InutilPlaybackSyncService.instance.setListeningRoomGuestMode(
      service.isGuest,
    );
    if (service.isGuest) {
      unawaited(applyGuestSync());
    } else if (!service.isInRoom) {
      lastPublishedTrackId = null;
      lastPublishedNextTrackId = null;
      lastPublishedPlaying = null;
      lastAutoAdvancedTrackId = null;
      lastGuestTrackId = null;
      lastPrewarmedTrackId = null;
      lastObservedSeekVersion = null;
      hasSyncedFirstTrackInSession = false;
      lastGuestAttemptAt = null;
      lastGuestSeekAt = null;
      unawaited(restoreGuestBaseSpeed());
    } else {
      // Became host -> ensure normal speed.
      unawaited(restoreGuestBaseSpeed());
    }
  }

  service.addListener(onRoomChanged);
  ref.onDispose(() {
    service.removeListener(onRoomChanged);
    InutilPlaybackSyncService.instance.setListeningRoomGuestMode(false);
    // Zero `ref.read` calls inside this life-cycle callback: restore the
    // cached base speed through the player captured while guest mode was
    // active, which keeps Riverpod 3's `_debugCallbackStack` assertion happy.
    final player = guestSpeedPlayer;
    if (guestSpeedActive && player != null) {
      unawaited(
        player.setPlaybackSpeed(cachedBaseSpeed).catchError((Object e) {
          debugPrint('ListeningRoom dispose speed restore failed: $e');
        }),
      );
    }
  });
});

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/firebase/firebase_firestore_service.dart';
import 'package:inutil_music/core/firebase/firebase_playback_sync_service.dart';
import 'package:inutil_music/core/firebase/listening_room_service.dart';
import 'package:inutil_music/features/music/presentation/providers/listening_room_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/services/sharing/incoming_track_link_service.dart';
import 'package:inutil_music/services/sharing/inutix_encrypted_link.dart';

class _FakeIncomingLinkService implements IncomingTrackLinkService {
  final StreamController<Uri> controller = StreamController<Uri>.broadcast();

  @override
  Stream<Uri> get links => controller.stream;
}

void main() {
  group('Listening Rooms — deep links y normalización', () {
    test('incomingListeningRoomLinkProvider detecta links de sala e ignora tracks', () async {
      final fakeLinks = _FakeIncomingLinkService();
      final container = ProviderContainer(
        overrides: [
          incomingTrackLinkServiceProvider.overrideWithValue(fakeLinks),
        ],
      );
      addTearDown(() async {
        await fakeLinks.controller.close();
        container.dispose();
      });

      final received = <String>[];
      final sub = container.listen<AsyncValue<String>>(
        incomingListeningRoomLinkProvider,
        (_, next) => next.whenData(received.add),
        fireImmediately: true,
      );
      addTearDown(sub.close);
      await Future<void>.delayed(Duration.zero);

      fakeLinks.controller.add(Uri.parse('inutilmusic://track/dQw4w9WgXcQ'));
      fakeLinks.controller.add(Uri.parse('inutilmusic://room/k7m9p2'));
      fakeLinks.controller.add(Uri.parse('https://inutix.com/room/ab34cd'));
      fakeLinks.controller.add(Uri.parse('https://api.inutix.com/room/ZZ99YY'));
      final encRoomUri =
          const InutixEncryptedLinkCodec().encodeRoomUri('Q8W2E4');
      fakeLinks.controller.add(encRoomUri);
      fakeLinks.controller.add(
        Uri.parse('inutilmusic://r/${encRoomUri.pathSegments[1]}'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(received, <String>['K7M9P2', 'AB34CD', 'ZZ99YY', 'Q8W2E4']);
    });

    test('canonicalListeningRoomTrackId normaliza URL, prefijos y videoId', () {
      expect(
        canonicalListeningRoomTrackId(
          sourceUrl: 'https://music.youtube.com/watch?v=dQw4w9WgXcQ',
          rawTrackId: 'remote:dQw4w9WgXcQ',
        ),
        'dQw4w9WgXcQ',
      );
      expect(
        canonicalListeningRoomTrackId(
          sourceUrl: '',
          rawTrackId: 'dQw4w9WgXcQ',
        ),
        'dQw4w9WgXcQ',
      );
    });

    test('parseRoomCode extrae el código incluso pegando la invitación completa de WhatsApp', () {
      const inviteLegacy =
          'Únete a mi sala «Noche de clásicos» en Inutix Music 🎧\n'
          'Código: 3F6B45\n'
          'inutilmusic://room/3F6B45';
      const inviteWeb =
          'Únete a mi sala «Noche de clásicos» en Inutix Music 🎧\n'
          'Entra directo aquí: https://api.inutix.com/room/3F6B45\n'
          'Código: 3F6B45';
      expect(ListeningRoomService.parseRoomCode(inviteLegacy), '3F6B45');
      expect(ListeningRoomService.parseRoomCode(inviteWeb), '3F6B45');
      expect(ListeningRoomService.parseRoomCode('Código: k7m9p2'), 'K7M9P2');
      expect(ListeningRoomService.parseRoomCode('  3f6-b45 '), '3F6B45');
    });

    test('webShareUrl genera enlace cifrado HTTPS en go.inutix.com y se decodifica completo', () {
      const state = ListeningRoomState(
        code: '3F6B45',
        name: 'Fiesta',
        hostUid: 'uid_host',
        hostName: 'Cesar',
        createdAtMs: 0,
      );
      final webUrl = state.webShareUrl;
      expect(webUrl, startsWith('https://go.inutix.com/r/'));
      expect(webUrl, isNot(contains('3F6B45')));
      expect(ListeningRoomService.parseRoomCode(webUrl), '3F6B45');
      expect(
        ListeningRoomService.parseRoomCode(
          'Únete a mi sala «Fiesta» en Inutix Music 🎧\nEntra directo aquí: $webUrl',
        ),
        '3F6B45',
      );
      expect(state.shareUri, 'inutilmusic://room/3F6B45');
    });

    test('fromFirestoreJson deriva hostName desde members si falta el campo hostName', () {
      final parsed = ListeningRoomState.fromFirestoreJson(<String, dynamic>{
        'code': '3F6B45',
        'hostUid': 'uid_sergio',
        'members': [
          {
            'uid': 'uid_sergio',
            'displayName': 'Sergio',
            'lastSeenMs': 1700000000000,
            'isHost': true,
          },
        ],
      });
      expect(parsed, isNotNull);
      expect(parsed!.hostName, 'Sergio');
      expect(parsed.name, 'Sala de Sergio');
    });
  });

  group('Listening Rooms — resiliencia de red, salas huérfanas y cola votada', () {
    test('tolera hasta 2 microcortes consecutivos antes de cerrar la sala', () async {
      final store = <String, Map<String, dynamic>>{};
      var now = DateTime(2026, 11, 24, 21, 0, 0);
      var simulateDrop = false;

      Future<Map<String, dynamic>?> getter(String path) async {
        if (simulateDrop) return null;
        return store[path];
      }

      Future<bool> setter(String path, Map<String, dynamic> data) async {
        final existing = Map<String, dynamic>.from(store[path] ?? const {});
        existing.addAll(data);
        store[path] = existing;
        return true;
      }

      final host = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_host',
        currentDisplayName: () => 'César',
        clock: () => now,
      );
      final guest = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_guest',
        currentDisplayName: () => 'Sergio',
        clock: () => now,
      );
      addTearDown(() {
        host.dispose();
        guest.dispose();
      });

      expect(await host.createRoom(name: 'Sala Prueba'), isTrue);
      final code = host.room!.code;
      expect(await guest.joinRoom(code), isTrue);
      expect(guest.isGuest, isTrue);

      // 2 consecutive null polls (transient network drop) must NOT kick guest.
      simulateDrop = true;
      await guest.pollNow();
      expect(guest.isInRoom, isTrue);
      await guest.pollNow();
      expect(guest.isInRoom, isTrue);

      // Network recovers -> counter resets.
      simulateDrop = false;
      await guest.pollNow();
      expect(guest.isInRoom, isTrue);

      // Host actually closes room -> 3 consecutive missing polls closes cleanly.
      await host.leaveRoom();
      await guest.pollNow();
      await guest.pollNow();
      expect(guest.isInRoom, isTrue);
      await guest.pollNow();
      expect(guest.isInRoom, isFalse);
      expect(guest.lastError, contains('cerró la sala'));
    });

    test('rechaza unirse a una sala huérfana (>10 min sin latido del anfitrión)', () async {
      final createdAt = DateTime(2026, 11, 24, 20, 0, 0);
      var guestClock = DateTime(2026, 11, 24, 20, 15, 0);
      final store = <String, Map<String, dynamic>>{};

      Future<Map<String, dynamic>?> getter(String path) async => store[path];
      Future<bool> setter(String path, Map<String, dynamic> data) async {
        final existing = Map<String, dynamic>.from(store[path] ?? const {});
        existing.addAll(data);
        store[path] = existing;
        return true;
      }

      final host = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_host',
        currentDisplayName: () => 'César',
        clock: () => createdAt,
      );
      final guest = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_guest',
        currentDisplayName: () => 'Sergio',
        clock: () => guestClock,
      );
      addTearDown(() {
        host.dispose();
        guest.dispose();
      });

      expect(await host.createRoom(name: 'Sala Abandonada'), isTrue);
      final code = host.room!.code;

      expect(await guest.joinRoom(code), isFalse);
      expect(guest.lastError, contains('inactividad'));
    });

    test('ordena cola colaborativa por votos descendentes y popNextQueuedTrack solo funciona para el host', () async {
      final store = <String, Map<String, dynamic>>{};
      var now = DateTime(2026, 11, 24, 21, 0, 0);

      Future<Map<String, dynamic>?> getter(String path) async => store[path];
      Future<bool> setter(String path, Map<String, dynamic> data) async {
        final existing = Map<String, dynamic>.from(store[path] ?? const {});
        existing.addAll(data);
        store[path] = existing;
        return true;
      }

      final host = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_host',
        currentDisplayName: () => 'César',
        clock: () => now,
      );
      final guest = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_guest',
        currentDisplayName: () => 'Sergio',
        clock: () => now,
      );
      addTearDown(() {
        host.dispose();
        guest.dispose();
      });

      await host.createRoom(name: 'Fiesta');
      final code = host.room!.code;
      await guest.joinRoom(code);

      await guest.addToQueue(
        const ListeningRoomTrack(
          trackId: 'track_a',
          title: 'Canción A',
          artist: 'Artista A',
        ),
      );
      now = now.add(const Duration(seconds: 2));
      await guest.addToQueue(
        const ListeningRoomTrack(
          trackId: 'track_b',
          title: 'Canción B',
          artist: 'Artista B',
        ),
      );

      // Host upvotes track_b so it beats track_a (2 votes vs 1 vote).
      await host.pollNow();
      final itemB = host.room!.queue.firstWhere(
        (q) => q.track.trackId == 'track_b',
      );
      await host.toggleVote(itemB.id);

      // Guest cannot pop next track.
      expect(await guest.popNextQueuedTrack(), isNull);

      // Host pops highest-voted track first (track_b).
      final popped = await host.popNextQueuedTrack();
      expect(popped?.track.trackId, 'track_b');
    });

    test('modo invitado Listening Room suprime ruteo de Inutix Connect', () {
      final sync = InutilPlaybackSyncService.instance;
      expect(sync.isListeningRoomGuestMode, isFalse);
      sync.setListeningRoomGuestMode(true);
      expect(sync.isListeningRoomGuestMode, isTrue);
      expect(sync.isPlaybackRouteSuppressed, isTrue);
      sync.setListeningRoomGuestMode(false);
      expect(sync.isListeningRoomGuestMode, isFalse);
    });

    test('tolerancia a jitter de reloj: reloj invitado atrasado no declara host inactivo ni genera posición negativa', () {
      final hostNow = DateTime.utc(2026, 11, 26, 12, 0, 10);
      // Reloj del invitado está 5 segundos atrasado con respecto al host
      final guestBehindNow = DateTime.utc(2026, 11, 26, 12, 0, 5);

      final state = ListeningRoomState(
        code: 'JITTER',
        name: 'Sala Jitter',
        hostUid: 'host_uid',
        hostName: 'Cesar',
        currentTrack: const ListeningRoomTrack(
          trackId: 'track_1',
          title: 'Canción',
          artist: 'Artista',
          durationMs: 180000,
        ),
        positionMs: 15000,
        isPlaying: true,
        playbackUpdatedAtMs: hostNow.millisecondsSinceEpoch,
        createdAtMs: hostNow.millisecondsSinceEpoch,
        members: [
          ListeningRoomMember(
            uid: 'host_uid',
            displayName: 'Cesar',
            lastSeenMs: hostNow.millisecondsSinceEpoch,
            isHost: true,
          ),
        ],
      );

      // El host NO debe ser declarado inactivo aunque el reloj del invitado esté atrasado
      expect(state.isHostStaleAt(guestBehindNow), isFalse);

      // La posición estimada no debe decrecer por debajo de positionMs ni ser negativa
      expect(state.estimatedPositionMsAt(guestBehindNow), 15000);

      // Cuando avanza en el futuro del host, debe sumar el delta correctamente
      final futureGuest = hostNow.add(const Duration(seconds: 10));
      expect(state.estimatedPositionMsAt(futureGuest), 25000);
    });

    test('serializa addToQueue concurrentes y actualiza room.queue localmente al instante', () async {
      final store = <String, Map<String, dynamic>>{};
      var now = DateTime(2026, 12, 1, 13, 0, 0);

      Future<Map<String, dynamic>?> getter(String path) async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final raw = store[path];
        return raw == null ? null : Map<String, dynamic>.from(raw);
      }

      Future<bool> setter(String path, Map<String, dynamic> data) async {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        final existing = Map<String, dynamic>.from(store[path] ?? const {});
        existing.addAll(data);
        store[path] = existing;
        return true;
      }

      final host = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_host',
        currentDisplayName: () => 'Cesar',
        clock: () => now,
      );
      addTearDown(host.dispose);

      expect(await host.createRoom(name: 'Sala Concurrente'), isTrue);

      // Dispara 3 addToQueue al mismo tiempo: sin serialización se pisarían.
      final results = await Future.wait<bool>([
        host.addToQueue(
          const ListeningRoomTrack(
            trackId: 't1',
            title: 'Primera',
            artist: 'A',
          ),
        ),
        host.addToQueue(
          const ListeningRoomTrack(
            trackId: 't2',
            title: 'Segunda',
            artist: 'B',
          ),
        ),
        host.addToQueue(
          const ListeningRoomTrack(
            trackId: 't3',
            title: 'Tercera',
            artist: 'C',
          ),
        ),
      ]);

      expect(results, everyElement(isTrue));
      // Sin necesitar un pollNow() extra, el estado local ya refleja las 3 pistas en orden.
      expect(
        host.room!.queue.map((q) => q.track.trackId).toList(),
        <String>['t1', 't2', 't3'],
      );
    });

    test(
      'sincronización suave: al entrar salta al punto actual, al cambiar de canción NO corta la intro y alcanza suavemente por velocidad',
      () {
        // 1. Nuevo miembro entra a media canción -> salta directo al segundo 75.
        final joinPlan = computeListeningRoomPostLoadSync(
          isInitialJoin: true,
          targetMs: 75000,
        );
        expect(joinPlan.seekToMs, 75000);
        expect(joinPlan.playbackSpeed, 1.0);

        // 2. Cambio de canción estando ya en la sala (3.8 s de retraso de carga)
        //    -> NO hace seek brusco (no corta la intro), solo aplica 1.07x suave.
        final trackChangePlan = computeListeningRoomPostLoadSync(
          isInitialJoin: false,
          targetMs: 3800,
        );
        expect(trackChangePlan.seekToMs, isNull);
        expect(trackChangePlan.playbackSpeed, closeTo(1.07, 0.001));

        // 3. Durante reproducción: desfase natural de 3.2 s -> catch-up suave sin salto.
        final catchUp = computeListeningRoomOngoingSync(
          localMs: 10000,
          targetMs: 13200,
          explicitHostSeek: false,
          baseSpeed: 1.0,
          currentSpeed: 1.0,
          canHardSeek: true,
        );
        expect(catchUp.seekToMs, isNull);
        expect(catchUp.playbackSpeed, closeTo(1.07, 0.001));

        // 4. Al acercarse dentro de ±250 ms -> vuelve a 1.0x sin oscilar.
        final settled = computeListeningRoomOngoingSync(
          localMs: 52000,
          targetMs: 52200,
          explicitHostSeek: false,
          baseSpeed: 1.0,
          currentSpeed: 1.07,
          canHardSeek: true,
        );
        expect(settled.seekToMs, isNull);
        expect(settled.playbackSpeed, closeTo(1.0, 0.001));

        // 5. Seek explícito del anfitrión -> salto directo + restablece 1.0x.
        final hostSeek = computeListeningRoomOngoingSync(
          localMs: 20000,
          targetMs: 24000,
          explicitHostSeek: true,
          baseSpeed: 1.0,
          currentSpeed: 1.06,
          canHardSeek: false,
        );
        expect(hostSeek.seekToMs, 24000);
        expect(hostSeek.playbackSpeed, closeTo(1.0, 0.001));

        // 6. Desfase masivo por microcorte de red (>= 10 s) -> salto directo.
        final outageRecovery = computeListeningRoomOngoingSync(
          localMs: 30000,
          targetMs: 44000,
          explicitHostSeek: false,
          baseSpeed: 1.0,
          currentSpeed: 1.06,
          canHardSeek: true,
        );
        expect(outageRecovery.seekToMs, 44000);
        expect(outageRecovery.playbackSpeed, closeTo(1.0, 0.001));
      },
    );

    test('publishHostPlayback incrementa seekVersion solo en seek explícito y propaga nextTrack', () async {
      final store = <String, Map<String, dynamic>>{};
      final now = DateTime(2026, 12, 2, 15, 0, 0);

      Future<Map<String, dynamic>?> getter(String path) async => store[path];
      Future<bool> setter(String path, Map<String, dynamic> data) async {
        final existing = Map<String, dynamic>.from(store[path] ?? const {});
        existing.addAll(data);
        store[path] = existing;
        return true;
      }

      final host = ListeningRoomService(
        getDocument: getter,
        setDocument: setter,
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_host',
        currentDisplayName: () => 'Cesar',
        clock: () => now,
      );
      addTearDown(host.dispose);

      expect(await host.createRoom(name: 'Sala Sync'), isTrue);
      expect(host.room!.seekVersion, 0);

      await host.publishHostPlayback(
        track: const ListeningRoomTrack(
          trackId: 't1',
          title: 'Actual',
          artist: 'Artista 1',
        ),
        nextTrack: const ListeningRoomTrack(
          trackId: 't2',
          title: 'Siguiente',
          artist: 'Artista 2',
        ),
        positionMs: 500,
        isPlaying: true,
        isExplicitSeek: false,
      );
      expect(host.room!.seekVersion, 0);
      expect(host.room!.nextTrack?.trackId, 't2');

      await host.publishHostPlayback(
        track: const ListeningRoomTrack(
          trackId: 't1',
          title: 'Actual',
          artist: 'Artista 1',
        ),
        positionMs: 65000,
        isPlaying: true,
        isExplicitSeek: true,
      );
      expect(host.room!.seekVersion, 1);
      final parsed = ListeningRoomState.fromFirestoreJson(
        store['listening_rooms/${host.room!.code}'],
      );
      expect(parsed?.seekVersion, 1);
      expect(parsed?.nextTrack?.trackId, 't2');
    });

    test('calibración NTP del reloj servidor elimina desfase entre teléfonos y polling adaptativo acelera en transiciones', () {
      final fs = InutilFirestoreService.instance;
      fs.resetServerClockOffsetForTest();
      addTearDown(fs.resetServerClockOffsetForTest);

      // Teléfono con reloj local 4.5 s atrasado frente al servidor (RTT 100 ms).
      const localSent = 1700000000000;
      const localRecv = localSent + 100;
      const serverExact = localSent + 50 + 4500;
      fs.observeServerTimestamp(
        serverUtcMs: serverExact,
        sentAtMs: localSent,
        receivedAtMs: localRecv,
        subSecondPrecision: true,
      );
      expect(fs.serverClockOffsetMs, 4500);
      final calibrated = fs.serverNow(
        localNow: DateTime.fromMillisecondsSinceEpoch(localSent, isUtc: true),
      );
      expect(calibrated.millisecondsSinceEpoch, localSent + 4500);

      // Polling adaptativo: 450 ms en intro (<6s), pausa o últimos 8s; 1200 ms a media pista.
      final now = DateTime.utc(2026, 12, 2, 16, 0, 0);
      ListeningRoomState roomAt(int posMs, {bool playing = true}) =>
          ListeningRoomState(
            code: 'ADAPT1',
            name: 'Sala',
            hostUid: 'host',
            hostName: 'Cesar',
            currentTrack: const ListeningRoomTrack(
              trackId: 'abc12345678',
              title: 'Canción',
              artist: 'Artista',
              durationMs: 180000,
            ),
            positionMs: posMs,
            isPlaying: playing,
            playbackUpdatedAtMs: now.millisecondsSinceEpoch,
            createdAtMs: now.millisecondsSinceEpoch,
          );

      expect(
        ListeningRoomService.recommendedPollIntervalFor(
          roomAt(1500),
          isGuest: true,
          now: now,
        ),
        const Duration(milliseconds: 450),
      );
      expect(
        ListeningRoomService.recommendedPollIntervalFor(
          roomAt(60000, playing: false),
          isGuest: true,
          now: now,
        ),
        const Duration(milliseconds: 450),
      );
      expect(
        ListeningRoomService.recommendedPollIntervalFor(
          roomAt(175000),
          isGuest: true,
          now: now,
        ),
        const Duration(milliseconds: 450),
      );
      expect(
        ListeningRoomService.recommendedPollIntervalFor(
          roomAt(60000, playing: true),
          isGuest: true,
          now: now,
        ),
        const Duration(milliseconds: 1200),
      );
    });

    test(
      'invitado que selecciona una canción la agrega a la cola de la sala en vez de reproducirla encima',
      () async {
        final store = <String, Map<String, dynamic>>{};
        final now = DateTime(2026, 12, 3, 0, 30, 0);

        Future<Map<String, dynamic>?> getter(String path) async => store[path];
        Future<bool> setter(String path, Map<String, dynamic> data) async {
          final existing = Map<String, dynamic>.from(store[path] ?? const {});
          existing.addAll(data);
          store[path] = existing;
          return true;
        }

        final host = ListeningRoomService(
          getDocument: getter,
          setDocument: setter,
          deleteDocument: (path) async => store.remove(path) != null,
          currentUid: () => 'uid_host',
          currentDisplayName: () => 'DJ Cesar',
          clock: () => now,
        );
        final guest = ListeningRoomService(
          getDocument: getter,
          setDocument: setter,
          deleteDocument: (path) async => store.remove(path) != null,
          currentUid: () => 'uid_guest',
          currentDisplayName: () => 'Amigo',
          clock: () => now,
        );
        addTearDown(() {
          host.dispose();
          guest.dispose();
        });

        expect(
          await host.createRoom(name: 'Sala Fiesta', allowGuestQueue: true),
          isTrue,
        );
        final code = host.room!.code;
        expect(await guest.joinRoom(code), isTrue);

        const pickedTrack = ListeningRoomTrack(
          trackId: 'vid_new_123',
          title: 'Nueva Rolita',
          artist: 'Artista X',
          url: 'https://music.youtube.com/watch?v=vid_new_123',
        );

        // 1. Invitado toca canción en búsqueda/Home -> se agrega a la cola, NO reproduce local.
        final guestPick = await interceptListeningRoomGuestTrackSelection(
          service: guest,
          queueSourceId: 'search',
          track: pickedTrack,
        );
        expect(
          guestPick.result,
          ListeningRoomGuestInterceptResult.queuedToRoom,
        );
        expect(guestPick.isError, isFalse);
        expect(guest.room!.queue.map((e) => e.track.trackId), ['vid_new_123']);

        // 2. Sincronización interna de la sala (`listening-room:`) SÍ reproduce en el invitado.
        final internalSync = await interceptListeningRoomGuestTrackSelection(
          service: guest,
          queueSourceId: 'listening-room:$code',
          track: pickedTrack,
        );
        expect(
          internalSync.result,
          ListeningRoomGuestInterceptResult.allowLocalPlayback,
        );

        // 3. El Host/DJ SÍ puede reproducir directamente cualquier canción que toque.
        final hostPick = await interceptListeningRoomGuestTrackSelection(
          service: host,
          queueSourceId: 'search',
          track: pickedTrack,
        );
        expect(
          hostPick.result,
          ListeningRoomGuestInterceptResult.allowLocalPlayback,
        );

        // 4. Si el track no es compartible (MP3 local sin URL) -> bloquea sin romper la sala.
        final localOnly = await interceptListeningRoomGuestTrackSelection(
          service: guest,
          queueSourceId: 'local',
          track: null,
        );
        expect(
          localOnly.result,
          ListeningRoomGuestInterceptResult.blockedByRoom,
        );
        expect(localOnly.isError, isTrue);
      },
    );

    test(
      'segundo teléfono con la misma cuenta (mismo UID) que entra vía joinRoom actúa como invitado y al salir NO borra la sala del host',
      () async {
        final store = <String, Map<String, dynamic>>{};
        final now = DateTime(2026, 12, 3, 0, 50, 0);

        Future<Map<String, dynamic>?> getter(String path) async => store[path];
        Future<bool> setter(String path, Map<String, dynamic> data) async {
          final existing = Map<String, dynamic>.from(store[path] ?? const {});
          existing.addAll(data);
          store[path] = existing;
          return true;
        }

        final phoneHost = ListeningRoomService(
          getDocument: getter,
          setDocument: setter,
          deleteDocument: (path) async => store.remove(path) != null,
          currentUid: () => 'same_uid_cesar',
          currentDisplayName: () => 'César',
          clock: () => now,
        );
        final phoneGuest = ListeningRoomService(
          getDocument: getter,
          setDocument: setter,
          deleteDocument: (path) async => store.remove(path) != null,
          currentUid: () => 'same_uid_cesar',
          currentDisplayName: () => 'César',
          clock: () => now,
        );
        addTearDown(() {
          phoneHost.dispose();
          phoneGuest.dispose();
        });

        expect(
          await phoneHost.createRoom(name: 'Sala Prueba', allowGuestQueue: true),
          isTrue,
        );
        final code = phoneHost.room!.code;
        expect(phoneHost.isHost, isTrue);
        expect(phoneHost.isGuest, isFalse);

        expect(await phoneGuest.joinRoom(code), isTrue);
        expect(phoneGuest.isHost, isFalse);
        expect(phoneGuest.isGuest, isTrue);

        const homeTrack = ListeningRoomTrack(
          trackId: 'home_rec_999',
          title: 'Desde Home',
          artist: 'Artista Home',
          url: 'https://music.youtube.com/watch?v=home_rec_999',
        );
        final picked = await interceptListeningRoomGuestTrackSelection(
          service: phoneGuest,
          queueSourceId: 'home:continue',
          track: homeTrack,
        );
        expect(picked.result, ListeningRoomGuestInterceptResult.queuedToRoom);
        expect(
          phoneGuest.room!.queue.map((e) => e.track.trackId),
          ['home_rec_999'],
        );

        // Si el segundo teléfono sale de la sala, el documento del Host sigue vivo.
        await phoneGuest.leaveRoom();
        expect(phoneGuest.isInRoom, isFalse);
        expect(store.containsKey('listening_rooms/$code'), isTrue);
        await phoneHost.pollNow();
        expect(phoneHost.isInRoom, isTrue);
        expect(phoneHost.isHost, isTrue);
      },
    );
  });
}

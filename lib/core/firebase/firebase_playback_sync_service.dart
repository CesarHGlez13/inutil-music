import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../platform/app_platform.dart';
import '../utils/release_paths.dart';
import '../../services/player/playback_network_pressure.dart';
import 'firebase_auth_service.dart';
import 'firebase_config.dart';
import 'firebase_firestore_service.dart';

part 'firebase_playback_sync_models.dart';
part 'firebase_playback_sync_network_extension.dart';

/// Callback para ejecutar acciones en el reproductor local cuando llega un comando remoto.
typedef RemotePlaybackCommandHandler =
    Future<void> Function(String commandType, dynamic param);

/// Coordinador de Sincronización entre Android, Linux y Windows.
/// Soporta vinculación automática y transferencia de reproducción en red local (LAN)
/// y sincronización en la nube con Firestore.
class InutilPlaybackSyncService extends ChangeNotifier {
  InutilPlaybackSyncService._();
  static final InutilPlaybackSyncService instance =
      InutilPlaybackSyncService._();

  static const int _defaultPort = 52445;
  static const int _udpPort = 52446;
  static const String _autoPlayOnPcPrefKey = 'inutil_autoplay_on_pc';
  static const String _knownHostsPrefKey = 'inutil_known_lan_hosts';

  /// Un peer de la red local deja de considerarse "en línea" tras este tiempo
  /// sin verse (los anuncios UDP llegan cada 2 s).
  static const Duration lanPeerTtl = Duration(seconds: 12);

  /// Idem para los peers vistos sólo a través de la nube: su heartbeat
  /// (`users/{uid}/devices`) es más lento para no castigar la cuota de
  /// Firestore, así que la ventana de vigencia es mayor.
  static const Duration cloudPeerTtl = Duration(seconds: 90);

  /// Cada cuánto publica este equipo su presencia en `users/{uid}/devices`.
  static const Duration presenceInterval = Duration(seconds: 30);

  /// Sondeos de la nube: lista de dispositivos de la cuenta y cola de comandos.
  static const Duration devicesPollInterval = Duration(seconds: 15);
  static const Duration commandsPollInterval = Duration(seconds: 3);

  /// Tras enviar un comando por la nube se mira la cola más a menudo durante
  /// esta ventana, para que el play/pause remoto responda en menos de un
  /// segundo en lugar de esperar al sondeo lento.
  static const Duration commandsBurstInterval = Duration(milliseconds: 700);
  static const Duration commandsBurstWindow = Duration(seconds: 8);

  /// Un comando que nadie ejecuta (el destino estaba apagado) se descarta.
  static const Duration commandTtl = Duration(minutes: 10);

  /// Subcolecciones bajo `users/{uid}/` que usa el relay en la nube. Las dos
  /// quedan dentro de la regla `match /users/{userId}/{sub}/{item}` del
  /// proyecto, que ya autoriza a leer y escribir al propio usuario.
  static const String devicesCollection = 'devices';
  static const String commandsCollection = 'commands';

  /// Ventana en la que no reenviamos la reproducción a otro dispositivo
  /// después de ejecutar un comando remoto (evita el bucle PC <-> móvil).
  static const Duration _routeSuppression = Duration(seconds: 6);

  /// Ventana en la que esperamos a que el altavoz remoto confirme la canción
  /// que acabamos de transferirle. Resolver el stream puede tardar varios
  /// segundos; mientras tanto el documento de la nube todavía describe la
  /// canción anterior y no debe pisar la sesión optimista del mando.
  static const Duration remoteHandoverGrace = Duration(seconds: 20);

  /// Ventana tras la cual un estado que sigue diciendo `isPlaying` pero dejó de
  /// refrescarse es un **fantasma**: el altavoz ya no escribe (cerró la app, se
  /// le cayó la red o su escritura no pasó por el relay). Mostrarlo como
  /// reproducción en curso deja el mando colgado fingiendo que suena — el bug
  /// medido: sesión congelada 28 min en `positionMs` 5611/186161.
  static const Duration sessionStaleAfter = Duration(seconds: 20);

  /// Ventana durante la cual un dispositivo que acaba de ceder la reproducción
  /// a otro **no** se declara altavoz activo, aunque pierda de vista al par.
  /// Sin esto un mando silencioso se cree el que suena y pisa el documento de
  /// la nube con su snapshot congelado (`isCurrentDeviceActive` era true solo
  /// porque `_currentRemoteSession` se había vacío).
  static const Duration handoffAuthorityGrace = Duration(seconds: 45);

  final InutilAuthService _auth = InutilAuthService.instance;
  final InutilFirestoreService _firestore = InutilFirestoreService.instance;

  HttpServer? _lanHttpServer;
  RawDatagramSocket? _udpBroadcastSocket;
  RawDatagramSocket? _udpSocket;
  int _currentLanPort = _defaultPort;

  PlaybackSyncSession? _currentLocalSession;
  PlaybackSyncSession? _currentRemoteSession;

  /// Equipo al que acabamos de ceder la reproducción y hasta cuándo seguimos
  /// creyendo que es él quien suena, aunque perdamos su sesión de vista (LAN
  /// barrida, firewall, presencia caducada). Es lo que evita que un mando
  /// silencioso se declare altavoz activo y congele la pantalla.
  String _handedOffDeviceId = '';
  String _handedOffDeviceName = '';
  DateTime _handedOffUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Canción transferida a un altavoz remoto que aún no la ha confirmado, y
  /// instante hasta el cual seguimos esperando su confirmación.
  String? _remoteHandoverTrackId;
  DateTime _remoteHandoverUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _syncPollingTimer;
  Timer? _lanDiscoveryTimer;
  Timer? _lanSessionTimer;
  DateTime _lastCloudSessionPoll = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _optimisticControlGuardUntil = DateTime.fromMillisecondsSinceEpoch(
    0,
  );
  String? _lastPlayTrackDedupKey;
  DateTime _lastPlayTrackDedupAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Última re-sonda del relay dentro del tick de 3 s, para no gastar
  /// handshakes TCP en cada tick.
  DateTime _lastRelayReprobe = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _relayReprobeInterval = Duration(seconds: 45);
  int _cloudPollFailures = 0;
  DateTime _cloudPollBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPositionPushTime = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastPushedTrackId = '';
  bool? _lastPushedIsPlaying;
  Timer? _cloudPushDebounceTimer;
  bool _cloudPushInFlight = false;
  ({String uid, PlaybackSyncSession session, bool pushPresence})?
  _pendingCloudPush;
  String _lastProcessedCommandId = '';
  RemotePlaybackCommandHandler? onRemoteCommandReceived;

  final Map<String, LanDevicePeer> _discoveredPeers = {};

  /// Dispositivos de la cuenta vistos en `users/{uid}/devices` (puede que no
  /// estén en esta red local, o que el firewall bloquee sus puertos).
  final Map<String, LanDevicePeer> _cloudDevices = {};

  /// Comandos de la nube ya ejecutados o descartados en esta ejecución de la
  /// app: evita repetir un `playTrack` si el sondeo vuelve a ver el documento.
  final Set<String> _processedCommandIds = {};

  LanDevicePeer? _autoPairedPeer;
  bool _autoPlayOnPc = false;

  Timer? _presenceTimer;
  Timer? _cloudDevicesTimer;
  Timer? _cloudCommandsTimer;
  int _lastPresencePushMs = 0;
  DateTime _commandsBurstUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Hosts (anunciados por UDP o recordados de sesiones anteriores) que ya
  /// respondieron a /api/ping: no hace falta volver a barrerlos cada 3 s.
  final Set<String> _liveHosts = {};
  Timer? _udpAnnounceTimer;
  DateTime _lastSubnetSweep = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _routeSuppressedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _localTakeoverAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _localTakeoverGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _localTakeoverGuard = Duration(seconds: 12);

  /// Lo que este dispositivo debe **mostrar** como "suena ahora": la sesión del
  /// altavoz si la tenemos y, si no, la nuestra — pero solo mientras siga
  /// fresca. [visibleSession] es lo que impide que un snapshot viejo que
  /// todavía dice `isPlaying` siga fingiendo reproducción en curso.
  PlaybackSyncSession? get remoteSession => visibleSession(
    remote: _currentRemoteSession,
    local: _currentLocalSession,
    now: DateTime.now(),
  );

  /// Sesión de reproducción registrada localmente en este dispositivo.
  PlaybackSyncSession? get localSession => _currentLocalSession;

  /// Restaura la sesión guardada desde el respaldo en la nube del usuario
  /// (donde se quedó: canción, posición en ms y cola activa).
  void restoreSessionFromBackup(PlaybackSyncSession session) {
    if (_currentLocalSession != null && _currentLocalSession!.isPlaying) return;
    _currentLocalSession = session;
    _currentRemoteSession = session;
    notifyListeners();
  }

  LanDevicePeer? get autoPairedPeer {
    final paired = _autoPairedPeer;
    if (paired == null) return null;
    return isSameAccountAsPeer(paired) ? paired : null;
  }

  List<LanDevicePeer> get discoveredPeers => _discoveredPeers.values
      .where((peer) => isPeerOnline(peer) && isSameAccountAsPeer(peer))
      .toList();

  /// Todos los destinos posibles del mando a distancia: los equipos de la red
  /// local y los que sólo se ven por Firestore, deduplicados y ordenados
  /// (primero los que suenan). Sólo expone dispositivos de la MISMA cuenta.
  List<LanDevicePeer> get connectTargets => mergeConnectTargets(
    lanPeers: _discoveredPeers.values.where(
      (peer) => isPeerOnline(peer) && isSameAccountAsPeer(peer),
    ),
    cloudPeers: _cloudDevices.values.where(
      (peer) => peer.isOnlineNow && isSameAccountAsPeer(peer),
    ),
  );

  bool get autoPlayOnPc => _autoPlayOnPc;
  int get currentLanPort => _currentLanPort;

  /// true si este dispositivo debe comportarse como "sumidero" de audio
  /// (escritorio) en lugar de como control remoto (móvil/tablet).
  static bool get isDesktopHost =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  bool _listeningRoomGuestMode = false;

  bool get isListeningRoomGuestMode => _listeningRoomGuestMode;

  /// Activa o desactiva la supresión de Inutix Connect mientras este dispositivo
  /// sigue como invitado una Listening Room sincronizada.
  void setListeningRoomGuestMode(bool active) {
    if (_listeningRoomGuestMode == active) return;
    _listeningRoomGuestMode = active;
    notifyListeners();
  }

  /// true si acabamos de ejecutar un comando remoto o estamos como invitado en
  /// una Listening Room: nuestra reproducción local no debe reenviarse a otro
  /// dispositivo por Inutix Connect.
  bool get isPlaybackRouteSuppressed =>
      _listeningRoomGuestMode || DateTime.now().isBefore(_routeSuppressedUntil);

  static bool isPeerOnline(LanDevicePeer peer) =>
      DateTime.now().difference(peer.lastSeen) < lanPeerTtl;

  // ---------------------------------------------------------------------------
  // Helpers puros del relay en la nube (sin red: los cubren los tests).
  // ---------------------------------------------------------------------------

  /// Une las vistas LAN y nube sin duplicar dispositivos.
  ///
  /// Si un mismo `deviceId` se vio por ambos canales manda la entrada LAN, que
  /// trae la IP y el puerto reales para comandar al instante; la nube sólo
  /// rellena lo que la LAN no sepa (nombre, versión, si el equipo es de
  /// escritorio). El orden prioriza los equipos que suenan.
  @visibleForTesting
  static List<LanDevicePeer> mergeConnectTargets({
    required Iterable<LanDevicePeer> lanPeers,
    required Iterable<LanDevicePeer> cloudPeers,
  }) {
    final byId = <String, LanDevicePeer>{};
    for (final peer in cloudPeers) {
      if (peer.deviceId.isEmpty) continue;
      byId[peer.deviceId] = peer;
    }
    for (final peer in lanPeers) {
      if (peer.deviceId.isEmpty) continue;
      final cloud = byId[peer.deviceId];
      if (cloud == null) {
        byId[peer.deviceId] = peer;
        continue;
      }
      byId[peer.deviceId] = LanDevicePeer(
        ip: peer.ip,
        port: peer.port,
        deviceId: peer.deviceId,
        deviceName: peer.deviceName.isNotEmpty
            ? peer.deviceName
            : cloud.deviceName,
        platform: peer.platform.isNotEmpty ? peer.platform : cloud.platform,
        userEmail: peer.userEmail,
        uid: peer.uid,
        isHost: peer.isHost || cloud.isHost,
        fromCloud: false,
        appVersion: peer.appVersion.isNotEmpty
            ? peer.appVersion
            : cloud.appVersion,
        lastSeen: peer.lastSeen.isAfter(cloud.lastSeen)
            ? peer.lastSeen
            : cloud.lastSeen,
      );
    }

    final merged = byId.values.toList(growable: false)
      ..sort((a, b) {
        if (a.isHost != b.isHost) return a.isHost ? -1 : 1;
        final byName = a.deviceName.compareTo(b.deviceName);
        return byName != 0 ? byName : a.deviceId.compareTo(b.deviceId);
      });
    return merged;
  }

  /// Convierte un documento `users/{uid}/devices/{deviceId}` en un peer en
  /// línea, o `null` si es este mismo equipo, está marcado como apagado o su
  /// heartbeat caducó.
  @visibleForTesting
  static LanDevicePeer? peerFromCloudDoc(
    Map<String, dynamic> doc, {
    required String myDeviceId,
    required DateTime now,
    String ownerUid = '',
    String ownerEmail = '',
  }) {
    final deviceId = (doc['deviceId'] ?? '').toString();
    if (deviceId.isEmpty || deviceId == myDeviceId) return null;
    if (doc['isOnline'] == false) return null;

    final lastSeen =
        _millisToDateTime(doc['lastSeenMs']) ??
        _millisToDateTime(doc['updatedAt']);
    if (lastSeen == null) return null;
    final age = now.difference(lastSeen);
    if (age.isNegative || age > cloudPeerTtl) return null;

    final lanPort = doc['lanPort'] is int
        ? doc['lanPort'] as int
        : int.tryParse(doc['lanPort']?.toString() ?? '') ?? 0;

    return LanDevicePeer(
      // La IP local se ignora a propósito: puede ser de otra red y no hay forma
      // de comprobarla sin esperar un timeout. Los comandos viajan por
      // Firestore hasta que un anuncio UDP confirme que sí es alcanzable.
      ip: '',
      port: lanPort,
      deviceId: deviceId,
      deviceName: (doc['name'] ?? 'Dispositivo Inútil').toString(),
      platform: (doc['platform'] ?? 'generic').toString(),
      userEmail: ownerEmail,
      uid: ownerUid,
      isHost: doc['isHost'] as bool? ?? false,
      fromCloud: true,
      appVersion: (doc['appVersion'] ?? '').toString(),
      lastSeen: lastSeen,
    );
  }

  /// Extrae un endpoint LAN privado (`192.168.*`, `10.*`, `172.16-31.*`)
  /// anunciado en el documento `users/{uid}/devices/{deviceId}` para intentar
  /// enlace directo por Wi-Fi (sin esperar UDP broadcast, que Android suele
  /// descartar en ahorro de batería).
  @visibleForTesting
  static ({String ip, int port})? extractProbeableLanEndpoint(
    Map<String, dynamic> doc,
  ) {
    final ip = (doc['lanIp'] ?? '').toString().trim();
    final port = doc['lanPort'] is int
        ? doc['lanPort'] as int
        : int.tryParse(doc['lanPort']?.toString() ?? '') ?? 0;
    if (ip.isEmpty || port <= 0 || port > 65535) return null;
    if (!_isPrivateLanIpv4(ip)) return null;
    return (ip: ip, port: port);
  }

  static bool _isPrivateLanIpv4(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return false;
      octets.add(n);
    }
    if (octets[0] == 10) return true;
    if (octets[0] == 192 && octets[1] == 168) return true;
    if (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) return true;
    return false;
  }

  /// Nombre del altavoz remoto a mostrar en verde en el reproductor / mini
  /// player: sólo se muestra cuando OTRO dispositivo está sonando actualmente,
  /// nunca cuando el audio suena localmente (comportamiento Spotify Connect).
  @visibleForTesting
  static String? remoteSpeakerBadgeName({
    required bool isCurrentDeviceActive,
    required String remoteActiveDeviceName,
  }) {
    if (isCurrentDeviceActive) return null;
    final trimmed = remoteActiveDeviceName.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Nombre del altavoz remoto activo ahora mismo (`null` si suena aquí).
  String? get activeRemoteSpeakerName => remoteSpeakerBadgeName(
    isCurrentDeviceActive: isCurrentDeviceActive,
    remoteActiveDeviceName: activeDeviceDisplayName,
  );

  /// `true` cuando existe al menos un destino Connect en línea (LAN o nube).
  bool get hasConnectTarget =>
      _autoPairedPeer != null || connectTargets.isNotEmpty;

  /// Candidato a vincularse automáticamente: un PC de la red local tiene
  /// preferencia (responde al instante); si no hay ninguno se usa el equipo de
  /// escritorio que la nube reporta en línea. Un móvil en la nube no se elige
  /// solo: ahí el usuario decide el altavoz desde el panel.
  @visibleForTesting
  static LanDevicePeer? pickAutoPairCandidate(List<LanDevicePeer> targets) {
    if (targets.isEmpty) return null;
    for (final peer in targets) {
      if (!peer.isCloudOnly && peer.isHost) return peer;
    }
    for (final peer in targets) {
      if (!peer.isCloudOnly) return peer;
    }
    for (final peer in targets) {
      if (peer.isHost) return peer;
    }
    return null;
  }

  /// Determina si una actualización de sesión remota debe ignorarse para
  /// respetar la autoridad del altavoz local (por ejemplo, justo después de que
  /// el usuario pulsó «Reproducir en este teléfono», o cuando un par en pausa
  /// intenta pisar un equipo que está reproduciendo activamente).
  @visibleForTesting
  static bool shouldIgnoreRemoteSessionForLocalAuthority({
    required PlaybackSyncSession incoming,
    required String myDeviceId,
    required bool isCurrentDeviceActive,
    required bool localIsPlaying,
    required DateTime now,
    required DateTime localTakeoverAt,
    required DateTime localTakeoverGuardUntil,
  }) {
    if (incoming.activeDeviceId.isEmpty ||
        incoming.activeDeviceId == myDeviceId) {
      return false;
    }
    if (now.isBefore(localTakeoverGuardUntil)) {
      if (!incoming.isPlaying) {
        return true;
      }
      final updatedAt = incoming.updatedAt;
      if (updatedAt == null ||
          !updatedAt.isAfter(localTakeoverAt.add(const Duration(seconds: 2)))) {
        return true;
      }
    }
    if (isCurrentDeviceActive && localIsPlaying && !incoming.isPlaying) {
      return true;
    }
    return false;
  }

  /// Determina si un cambio de pista en el móvil debe enviarse al altavoz remoto
  /// (PC) en lugar de sonar localmente (lógica Spotify Connect).
  static bool shouldRoutePlaybackToPeer({
    required bool autoPlayOnPc,
    required bool isCurrentDeviceActive,
    required String remoteActiveDeviceId,
    required bool hasTargetPeer,
    required bool isDesktopHost,
    required bool isPlaybackRouteSuppressed,
    required bool forcePush,
    required bool isPlaying,
    bool isRemoteSnapshot = false,
  }) {
    if (isDesktopHost) return false;
    if (isRemoteSnapshot) return false;
    if (isPlaybackRouteSuppressed) return false;
    if (!forcePush || !isPlaying) return false;
    if (!hasTargetPeer) return false;

    final isRemoteSpeakerActive =
        !isCurrentDeviceActive && remoteActiveDeviceId.isNotEmpty;
    return autoPlayOnPc || isRemoteSpeakerActive;
  }

  /// Id de documento para un comando: ordenable por tiempo y único aunque dos
  /// equipos envíen el mismo milisegundo.
  @visibleForTesting
  static String commandDocumentId({
    required int createdAtMs,
    required String targetDeviceId,
    required String issuerDeviceId,
    int nonce = 0,
  }) {
    final targetShort = targetDeviceId.length <= 8
        ? targetDeviceId
        : targetDeviceId.substring(0, 8);
    final noncePart = nonce > 0 ? '-$nonce' : '';
    return '$createdAtMs-$targetShort-$issuerDeviceId$noncePart';
  }

  /// Documento `users/{uid}/commands/{id}` -> comando para este dispositivo.
  /// Devuelve `null` si es para otro equipo, ya fue entregado o caducó.
  @visibleForTesting
  static CloudCommand? cloudCommandFromDoc(
    Map<String, dynamic> doc, {
    required String myDeviceId,
    required DateTime now,
  }) {
    final target = (doc['target'] ?? '').toString();
    if (target.isNotEmpty && target != myDeviceId) return null;

    final id = (doc['commandId'] ?? doc['docId'] ?? '').toString();
    if (id.isEmpty) return null;

    final deliveredMs = _millisToDateTime(doc['deliveredAtMs']);
    if (deliveredMs != null) return null;

    final createdAt = _millisToDateTime(doc['createdAtMs']);
    if (createdAt == null) return null;
    if (now.difference(createdAt) > commandTtl) return null;

    final paramJson = (doc['paramJson'] ?? '').toString();
    return CloudCommand(
      id: id,
      type: (doc['type'] ?? '').toString(),
      targetDeviceId: target,
      issuerDeviceId: (doc['issuer'] ?? '').toString(),
      issuerName: (doc['issuerName'] ?? '').toString(),
      param: paramJson.isEmpty ? null : decodeCloudParam(paramJson),
      createdAt: createdAt,
    );
  }

  /// Decodifica el parámetro de un comando guardado como JSON.
  @visibleForTesting
  static dynamic decodeCloudParam(String raw) {
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((key, value) => MapEntry(key.toString(), value));
      }
      return decoded;
    } catch (_) {
      // Versiones anteriores escribían `param.toString()`, que no es JSON.
      return raw;
    }
  }

  /// Da forma al parámetro recibido por cualquier canal (LAN, documento de
  /// sesión heredado o cola en la nube) antes de dárselo al reproductor.
  @visibleForTesting
  static dynamic normalizeRemoteParam(dynamic param) {
    if (param is Map<String, dynamic>) return param;
    if (param is Map) {
      return param.map((key, value) => MapEntry(key.toString(), value));
    }
    if (param is String && param.trim().isNotEmpty) {
      final decoded = decodeCloudParam(param);
      if (decoded is Map<String, dynamic>) return decoded;
    }
    return param;
  }

  /// true si el destino aún no entiende la cola de comandos en la nube y hay
  /// que dejarle también el `pendingCommand*` en el documento de sesión.
  ///
  /// Con la versión desconocida se asume «antigua» a propósito: un peer que no
  /// anuncia `appVersion` viene de una 2.5.7 o anterior, y si no le dejamos el
  /// puente heredado se queda sin comandos. El doble envío no repite la orden
  /// porque ambos canales comparten el mismo id y se descarta el duplicado.
  @visibleForTesting
  static bool needsLegacyCommandBridge(String? peerAppVersion) {
    final version = peerAppVersion?.trim() ?? '';
    if (version.isEmpty) return true;
    final parsed = parseVersionNumber(version);
    if (parsed == null) return true;
    return compareVersionNumbers(parsed, const <int>[2, 5, 8]) < 0;
  }

  /// `2.5.8+258` o `2.5.8` -> `[2, 5, 8]`; `null` si no se interpreta.
  @visibleForTesting
  static List<int>? parseVersionNumber(String version) {
    final core = version.split('+').first.trim();
    if (core.isEmpty) return null;
    final parts = core.split('.');
    final numbers = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part.trim());
      if (value == null) return null;
      numbers.add(value);
    }
    return numbers.isEmpty ? null : numbers;
  }

  /// Comparación numérica de versiones, rellenando con ceros (`2.5` < `2.5.1`).
  @visibleForTesting
  static int compareVersionNumbers(List<int> a, List<int> b) {
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final left = i < a.length ? a[i] : 0;
      final right = i < b.length ? b[i] : 0;
      if (left != right) return left < right ? -1 : 1;
    }
    return 0;
  }

  /// Recuerda un comando ya tramitado para no ejecutarlo dos veces (llega por
  /// la cola de la nube y por el documento de sesión heredado a la vez). El
  /// conjunto se recorta para que un PC encendido días no acumule ids.
  void _rememberProcessedCommand(String id) {
    if (id.isEmpty) return;
    if (_processedCommandIds.length > 200) _processedCommandIds.clear();
    _processedCommandIds.add(id);
  }

  /// Acepta milisegundos (int o string) y marcas de tiempo de Firestore.
  static DateTime? _millisToDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is int) {
      return value <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(value);
    }
    final asInt = int.tryParse(value.toString());
    if (asInt != null && asInt > 0) {
      return DateTime.fromMillisecondsSinceEpoch(asInt);
    }
    return DateTime.tryParse(value.toString());
  }

  /// Registra la canción que acabamos de transferir a un altavoz remoto para
  /// que su confirmación espere: el mando muestra la nueva canción desde ya.
  void _beginRemoteHandover(String trackId) {
    if (trackId.isEmpty) return;
    _remoteHandoverTrackId = trackId;
    _remoteHandoverUntil = DateTime.now().add(remoteHandoverGrace);
    // Desde ya somos el mando, no el altavoz: si perdemos de vista al par no
    // debemos declararnos activos y pisar su sesión con la nuestra.
    _markHandoffToPeer();
  }

  /// Cierra la espera cuando el altavoz (por LAN o por la nube) reporta justo
  /// la canción transferida.
  void _confirmRemoteHandover(String trackId) {
    final expected = _remoteHandoverTrackId;
    if (expected != null && expected == trackId) {
      _remoteHandoverTrackId = null;
    }
  }

  /// true mientras la transferencia a un altavoz remoto sigue en el aire: el
  /// documento de la nube, que todavía describe la canción anterior, no debe
  /// pisar la sesión optimista (el mando volvería a mostrar la canción vieja).
  bool _isAwaitingRemoteHandover(PlaybackSyncSession doc) {
    final expected = _remoteHandoverTrackId;
    if (expected == null) return false;
    if (doc.trackId == expected && doc.isPlaying) {
      _remoteHandoverTrackId = null;
      return false;
    }
    if (!DateTime.now().isBefore(_remoteHandoverUntil)) {
      // El altavoz nunca llegó a la canción (apagado, sin red o la perdió por
      // el camino): ya no hay nada que esperar, manda lo que reporte la nube.
      _remoteHandoverTrackId = null;
      return false;
    }
    return true;
  }

  // ── Política de "¿qué está sonando de verdad?" ─────────────────────────────
  // Todo el estado sincronizado se apoya en `updatedAt`: si el altavoz dejó de
  // escribir, el dato por bueno ya no describe la realidad, por muy
  // "reproduciendo" que diga. Estas funciones puras son las que deciden y están
  // cubiertas por test/core/firebase/playback_session_staleness_test.dart.

  /// true si [s] dice estar reproduciendo pero nadie lo refresca desde hace más
  /// de [sessionStaleAfter].
  static bool sessionIsGhost(PlaybackSyncSession s, {required DateTime now}) {
    final stamp = s.updatedAt;
    if (!s.isPlaying || stamp == null) return false;
    return now.difference(stamp) > sessionStaleAfter;
  }

  /// Sesión que el dispositivo debe mostrar: manda la del altavoz ([remote]);
  /// si no la hay, la local ([local]). Cualquiera que diga `isPlaying` sin
  /// refrescarse se marca **terminada**: es la única forma de que el mando se
  /// descoloque y la cola pueda avanzar.
  static PlaybackSyncSession? visibleSession({
    required PlaybackSyncSession? remote,
    required PlaybackSyncSession? local,
    required DateTime now,
  }) {
    final candidate = remote ?? local;
    if (candidate == null || candidate.trackId.isEmpty) return null;
    if (!sessionIsGhost(candidate, now: now)) return candidate;
    final end = candidate.durationMs > 0
        ? candidate.durationMs
        : candidate.positionMs;
    return candidate.copyWith(isPlaying: false, positionMs: end);
  }

  /// true si el altavoz que [session] declara sigue existiendo: aparece en la
  /// presencia viva ([liveDeviceIds]), es este mismo equipo, o no hay sesión
  /// remota que nombrar. Un id que ya no escribe presencia es un **fantasma**
  /// (el equipo se apagó, cambió de `deviceId` al reinstalar, o nos lo reenvió
  /// otro mando que tampoco lo ve), y mientras lo creyéramos nos dejaría de
  /// mando para siempre: la reproducción local se congela porque solo el
  /// altavoz escribe la sesión en la nube.
  static bool declaredSpeakerIsLive({
    required PlaybackSyncSession? session,
    required String myDeviceId,
    required Set<String> liveDeviceIds,
  }) {
    if (session == null) return true;
    final speaker = session.activeDeviceId;
    if (speaker.isEmpty || speaker == myDeviceId) return true;
    return liveDeviceIds.contains(speaker);
  }

  /// true si [deviceId] es el altavoz. Un mando que acaba de ceder la
  /// reproducción ([awaitingRemoteSpeaker]) NO lo es aunque pierda de vista al
  /// par; eso es lo que evita que se declare activo y congele la pantalla.
  /// Pero si el altavoz nombrado ya no existe ([speakerIsLive] = false) y
  /// además no estamos esperando a nadie, recuperar el audio local es lo
  /// correcto: no hay nadie sonando de verdad al otro lado.
  static bool deviceIsCurrentSpeaker({
    required PlaybackSyncSession? remote,
    required String deviceId,
    required bool awaitingRemoteSpeaker,
    bool speakerIsLive = true,
  }) {
    if (remote != null) {
      if (remote.activeDeviceId == deviceId) return true;
      if (!speakerIsLive && !awaitingRemoteSpeaker) return true;
      return false;
    }
    return !awaitingRemoteSpeaker;
  }

  /// true si el documento de la nube [doc] debe reemplazar lo guardado
  /// ([stored]). Compara con `>=` y no con `>`: un documento que vuelve a
  /// igualar el stamp ya guardado tiene que re-adoptarse, si no el mando se
  /// queda colgado en el último valor para siempre.
  static bool shouldAdoptDocument({
    required PlaybackSyncSession? stored,
    required PlaybackSyncSession doc,
  }) {
    if (stored == null) return true;
    final stamp = doc.updatedAt;
    if (stamp == null) return false;
    final old = stored.updatedAt;
    if (old == null) return true;
    return !stamp.isBefore(old);
  }

  /// Registra que acabamos de pasarle la reproducción a otro equipo: durante
  /// [handoffAuthorityGrace] no nos declaramos altavoz, aunque perdamos de
  /// vista al par (LAN barrida por el firewall, presencia caducada, etc.).
  void _markHandoffToPeer({String? deviceId, String? deviceName}) {
    final peer = _autoPairedPeer;
    final id = deviceId ?? peer?.deviceId ?? '';
    if (id.isEmpty || id == _auth.deviceId) return;
    _handedOffDeviceId = id;
    _handedOffDeviceName = deviceName ?? peer?.deviceName ?? '';
    _handedOffUntil = DateTime.now().add(handoffAuthorityGrace);
  }

  /// Este dispositivo sigue creyendo que otro es el altavoz: cedió hace menos
  /// de [handoffAuthorityGrace] y sigue a la espera de que lo confirme.
  bool get _awaitingRemoteSpeaker =>
      _handedOffDeviceId.isNotEmpty &&
      _handedOffDeviceId != _auth.deviceId &&
      DateTime.now().isBefore(_handedOffUntil);

  /// Conjunto de `deviceId` que **de verdad** están presentes ahora mismo: los
  /// documentos de `users/{uid}/devices` que no caducaron (ya filtrados por
  /// `cloudPeerTtl` al construir el peer), los pares de LAN que respondieron
  /// (`lanPeerTtl`) y el par con el que estamos vinculados. Es la lista contra
  /// la que se valida el `activeDeviceId` de la sesión compartida, igual que
  /// Spotify solo muestra en su panel de Connect los dispositivos que están
  /// mandando heartbeat.
  Set<String> _liveSpeakerIds() {
    final ids = <String>{};
    for (final peer in _cloudDevices.values) {
      if (peer.isOnlineNow && peer.deviceId.isNotEmpty) ids.add(peer.deviceId);
    }
    for (final peer in _discoveredPeers.values) {
      if (isPeerOnline(peer) && peer.deviceId.isNotEmpty) {
        ids.add(peer.deviceId);
      }
    }
    final paired = _autoPairedPeer;
    if (paired != null && paired.deviceId.isNotEmpty) ids.add(paired.deviceId);
    if (_handedOffDeviceId.isNotEmpty) ids.add(_handedOffDeviceId);
    return ids;
  }

  /// Ya no hay nadie al otro lado a quien esperar: este dispositivo recupera el
  /// control de su propio audio (lo usa el usuario al pulsar "activar").
  void _clearHandoffAuthority() {
    _handedOffDeviceId = '';
    _handedOffDeviceName = '';
    _handedOffUntil = DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// Si este dispositivo es el que actualmente reproduce el audio físicamente.
  bool get isCurrentDeviceActive => deviceIsCurrentSpeaker(
    remote: _currentRemoteSession,
    deviceId: _auth.deviceId,
    awaitingRemoteSpeaker: _awaitingRemoteSpeaker,
    speakerIsLive: declaredSpeakerIsLive(
      session: _currentRemoteSession,
      myDeviceId: _auth.deviceId,
      liveDeviceIds: _liveSpeakerIds(),
    ),
  );

  String get activeDeviceDisplayName {
    if (_currentRemoteSession != null) {
      return _currentRemoteSession!.activeDeviceName;
    }
    if (_awaitingRemoteSpeaker && _handedOffDeviceName.isNotEmpty) {
      return _handedOffDeviceName;
    }
    return _auth.deviceName;
  }

  /// Intervalo de sondeo en la nube para `playback_session/current`.
  ///
  /// * Con **un solo equipo en línea** (sin otro dispositivo con el que hacer
  ///   Connect) sondear cada 3 s quema ~1,200 req/h en el Worker y Firestore
  ///   sin ningún par al otro lado: baja a **30 s**.
  /// * Con enlace **LAN directo** (`:52445`) ya activo, baja a **15 s**.
  /// * Con un par remoto **sólo nube** (ej. 4G ↔ PC) mantiene **3 s**.
  @visibleForTesting
  static Duration cloudSessionPollInterval({
    required bool activeOnLan,
    required bool isCurrentDeviceActive,
    required bool hasAnyLanPeer,
    required bool hasAnyOnlinePeer,
  }) {
    if (isCurrentDeviceActive && !hasAnyOnlinePeer) {
      return const Duration(seconds: 30);
    }
    if (activeOnLan || (isCurrentDeviceActive && hasAnyLanPeer)) {
      return const Duration(seconds: 15);
    }
    return const Duration(seconds: 3);
  }

  /// Intervalo de sondeo en la nube para la cola `users/{uid}/commands`.
  @visibleForTesting
  static Duration cloudCommandPollInterval({
    required bool burst,
    required bool hasCloudOnlyPeer,
    required bool hasAnyLanPeer,
    required bool hasAnyOnlinePeer,
  }) {
    if (burst) return commandsBurstInterval;
    if (hasCloudOnlyPeer) return commandsPollInterval;
    if (hasAnyLanPeer || !hasAnyOnlinePeer) {
      return const Duration(seconds: 30);
    }
    return const Duration(seconds: 15);
  }

  String _boundAuthUid = '';
  String _boundAuthEmail = '';
  bool _authListenerAttached = false;

  void _handleAuthIdentityChanged() {
    final nextUid = (_auth.currentUser?.uid ?? '').trim();
    final nextEmail = (_auth.currentUser?.email ?? '').trim().toLowerCase();
    if (nextUid == _boundAuthUid && nextEmail == _boundAuthEmail) return;
    _boundAuthUid = nextUid;
    _boundAuthEmail = nextEmail;

    // Al cambiar de cuenta o cerrar sesión, purgar por completo peers y
    // sesiones remotas de la cuenta anterior para evitar cualquier cruce.
    _discoveredPeers.clear();
    _cloudDevices.clear();
    _autoPairedPeer = null;
    _currentRemoteSession = null;
    _clearHandoffAuthority();
    _liveHosts.clear();
    notifyListeners();

    if (nextUid.isNotEmpty || nextEmail.isNotEmpty) {
      unawaited(_announceUdp());
      unawaited(_performLanDiscovery());
      unawaited(_publishPresence(online: true));
      unawaited(_pollCloudDevices());
    }
  }

  /// Inicia el servidor LAN y la sincronización automática.
  void startSync() {
    _boundAuthUid = (_auth.currentUser?.uid ?? '').trim();
    _boundAuthEmail = (_auth.currentUser?.email ?? '').trim().toLowerCase();
    if (!_authListenerAttached) {
      _auth.addListener(_handleAuthIdentityChanged);
      _authListenerAttached = true;
    }
    _loadPreferences();
    _startLanServer();
    _startUdpAnnouncer();
    _startLanDiscovery();
    _startCloudRelay();

    _syncPollingTimer?.cancel();
    _syncPollingTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _maybeReprobeRelay();
      final now = DateTime.now();
      final activeRemoteId = _currentRemoteSession?.activeDeviceId ?? '';
      final activeOnLan =
          activeRemoteId.isNotEmpty &&
          activeRemoteId != _auth.deviceId &&
          _discoveredPeers[activeRemoteId] != null &&
          isPeerOnline(_discoveredPeers[activeRemoteId]!);
      final hasAnyLanPeer = _discoveredPeers.values.any(isPeerOnline);
      final hasAnyOnlinePeer = connectTargets.isNotEmpty;
      final minInterval = cloudSessionPollInterval(
        activeOnLan: activeOnLan,
        isCurrentDeviceActive: isCurrentDeviceActive,
        hasAnyLanPeer: hasAnyLanPeer,
        hasAnyOnlinePeer: hasAnyOnlinePeer,
      );
      if (minInterval > const Duration(seconds: 3) &&
          now.difference(_lastCloudSessionPoll) < minInterval) {
        return;
      }
      _lastCloudSessionPoll = now;
      _pollPlaybackSession();
    });
    _lanSessionTimer?.cancel();
    _lanSessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _pollActiveLanPeerSession();
    });
    _lastCloudSessionPoll = DateTime.now();
    _pollPlaybackSession();
  }

  void _pollActiveLanPeerSession() {
    if (isCurrentDeviceActive) return;
    final activeId = _currentRemoteSession?.activeDeviceId ?? '';
    LanDevicePeer? lanPeer = activeId.isNotEmpty
        ? _discoveredPeers[activeId]
        : null;
    if (lanPeer == null &&
        _autoPairedPeer != null &&
        !_autoPairedPeer!.isCloudOnly) {
      lanPeer = _autoPairedPeer;
    }
    if (lanPeer == null || lanPeer.isCloudOnly || !isPeerOnline(lanPeer)) {
      return;
    }
    unawaited(_fetchSessionFromPeer(lanPeer));
  }

  /// Re-sonda del relay del S7, colgada del tick de 3 s que ya existe.
  ///
  /// El problema que cierra: [FirebaseConfig.markRelayUnreachable] latchea
  /// Google para TODA la sesión. Si se reinicia `relay.py` (o el S7, o el
  /// WiFi) con la app abierta, las lecturas regresan a Firebase real y
  /// siguen pagando cuota de `users/{uid}/...` hasta que el usuario cierre y
  /// vuelva a abrir la app. Medido el 2026-11-20 justo después de reiniciar
  /// el relay: 0 peticiones de las apps al relay en 3 minutos, mientras los
  /// heartbeat de `users/{uid}/devices/*` aparecían escritos DIRECTO en Google
  /// con su `updatedAt` en el mismo segundo en que Google los recibía.
  ///
  /// Va aquí y no en un `Timer` nuevo porque el tick de 3 s ya existe y ya
  /// corre solo cuando hay sesión activa: no añade timers que queden pendientes
  /// en las pruebas de arranque. Y sondea sólo cuando
  /// [FirebaseConfig.relayRecoveryWorthy] (host horneado + declarado caído +
  /// este equipo sí tuvo relación con el relay), a lo sumo una vez cada
  /// [_relayReprobeInterval] para no gastar handshakes.
  void _maybeReprobeRelay() {
    if (!FirebaseConfig.relayRecoveryWorthy) return;
    final now = DateTime.now();
    if (now.difference(_lastRelayReprobe) < _relayReprobeInterval) return;
    _lastRelayReprobe = now;
    unawaited(
      FirebaseConfig.probeRelayReachability().then((ok) {
        if (!ok) return;
        debugPrint(
          'Relay del S7 recuperado en caliente: las lecturas vuelven a '
          'pasar por el telefono y dejan de pagar cuota.',
        );
      }),
    );
  }

  void stopSync() {
    if (_authListenerAttached) {
      _auth.removeListener(_handleAuthIdentityChanged);
      _authListenerAttached = false;
    }
    _syncPollingTimer?.cancel();
    _syncPollingTimer = null;
    _lanSessionTimer?.cancel();
    _lanSessionTimer = null;
    _lanDiscoveryTimer?.cancel();
    _lanDiscoveryTimer = null;
    _udpAnnounceTimer?.cancel();
    _udpAnnounceTimer = null;
    _presenceTimer?.cancel();
    _presenceTimer = null;
    _cloudDevicesTimer?.cancel();
    _cloudDevicesTimer = null;
    _cloudCommandsTimer?.cancel();
    _cloudCommandsTimer = null;
    _cloudPushDebounceTimer?.cancel();
    _cloudPushDebounceTimer = null;
    _pendingCloudPush = null;
    // Aviso de apagado: la lista en nube del resto de equipos deja de mostrar
    // este dispositivo en vez de esperar a que caduque el heartbeat.
    unawaited(_publishPresence(online: false));
    _lanHttpServer?.close(force: true);
    _lanHttpServer = null;
    _udpSocket?.close();
    _udpSocket = null;
    _udpBroadcastSocket?.close();
    _udpBroadcastSocket = null;
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // En el móvil la reproducción debe saltar sola a la PC cuando la PC está
      // encendida y comparte la misma cuenta (petición de Cesar: "en automático").
      final defaultAutoPlay = !isDesktopHost;
      _autoPlayOnPc = prefs.getBool(_autoPlayOnPcPrefKey) ?? defaultAutoPlay;

      // Hosts anunciados por UDP o visitados en sesiones anteriores: se sondean
      // primero para que la vinculación sea inmediata al abrir la app.
      final remembered =
          prefs.getStringList(_knownHostsPrefKey) ?? const <String>[];
      for (final entry in remembered) {
        final parts = entry.split(':');
        final ip = parts.first;
        if (ip.isEmpty) continue;
        final port = parts.length > 1
            ? int.tryParse(parts[1]) ?? _defaultPort
            : _defaultPort;
        _liveHosts.add('$ip:$port');
        unawaited(_probePeer(ip, port));
      }
      notifyListeners();
    } catch (e) {
      debugPrint('InutilSync: no se pudieron cargar hosts LAN guardados: $e');
    }
  }

  Future<void> setAutoPlayOnPc(bool value) async {
    _autoPlayOnPc = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoPlayOnPcPrefKey, value);
    } catch (e) {
      debugPrint('InutilSync: no se pudo guardar autoPlayOnPc: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // 1. SERVIDOR HTTP LOCAL (LAN RECEIVER)
  // ---------------------------------------------------------------------------
  Future<void> _startLanServer() async {
    if (_lanHttpServer != null) return;

    for (var port = _defaultPort; port <= _defaultPort + 5; port++) {
      try {
        _lanHttpServer = await HttpServer.bind(
          InternetAddress.anyIPv4,
          port,
          shared: true,
        );
        _currentLanPort = port;
        debugPrint('Inútil LAN Server activo en puerto: $_currentLanPort');
        break;
      } catch (e) {
        debugPrint('Inútil LAN: puerto $port ocupado, intentando siguiente...');
      }
    }

    if (_lanHttpServer == null) return;

    _lanHttpServer!.listen(
      _handleHttpRequest,
      onError: (e) {
        debugPrint('Inútil LAN Server error: $e');
      },
    );
  }

  void _handleHttpRequest(HttpRequest request) async {
    // Cabeceras CORS abiertas para red local
    request.response.headers.add('Access-Control-Allow-Origin', '*');
    request.response.headers.add(
      'Access-Control-Allow-Methods',
      'GET, POST, OPTIONS',
    );
    request.response.headers.add(
      'Access-Control-Allow-Headers',
      'Content-Type',
    );

    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
      return;
    }

    final path = request.uri.path;

    try {
      if (path == '/api/ping') {
        final payload = {
          'status': 'ok',
          'deviceId': _auth.deviceId,
          'deviceName': _auth.deviceName,
          'platform': _auth.devicePlatform,
          'userEmail': _auth.currentUser?.email ?? '',
          'uid': _auth.currentUser?.uid ?? '',
          'port': _currentLanPort,
          'isHost': isDesktopHost,
          'appVersion': AppConstants.appVersion,
        };
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(payload));
        await request.response.close();
        return;
      }

      if (path == '/api/session') {
        final myUid = (_auth.currentUser?.uid ?? '').trim();
        final myEmail = (_auth.currentUser?.email ?? '').trim().toLowerCase();
        final requesterUid =
            (request.headers.value('x-inutix-uid') ??
                    request.uri.queryParameters['uid'] ??
                    '')
                .trim();
        final requesterEmail =
            (request.headers.value('x-inutix-email') ??
                    request.uri.queryParameters['email'] ??
                    '')
                .trim()
                .toLowerCase();
        // Sin cuenta iniciada en este equipo, o si pregunta una cuenta distinta,
        // no exponemos la sesión de reproducción a otros usuarios de la LAN.
        final hasLocalAccount = myUid.isNotEmpty || myEmail.isNotEmpty;
        final requesterProvided =
            requesterUid.isNotEmpty || requesterEmail.isNotEmpty;
        final requesterMatches =
            !requesterProvided ||
            LanDevicePeer.isSameAccountIdentity(
              myUid: myUid,
              myEmail: myEmail,
              otherUid: requesterUid,
              otherEmail: requesterEmail,
            );
        if (!hasLocalAccount || !requesterMatches) {
          request.response
            ..statusCode = HttpStatus.forbidden
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'status': 'unauthorized'}));
          await request.response.close();
          return;
        }
        // Respondemos con **lo que este equipo muestra**, no con su snapshot
        // local congelado: si somos el mando, la sesión del altavoz. Y con la
        // posición estimada a este instante, para que el otro mando no vea la
        // barra quieta entre escrituras del altavoz.
        final session = remoteSession;
        final Map<String, dynamic> payload;
        if (session == null) {
          payload = {
            'activeDeviceId': _auth.deviceId,
            'activeDeviceName': _auth.deviceName,
            'activeDevicePlatform': _auth.devicePlatform,
            'isPlaying': false,
            'trackId': '',
          };
        } else {
          final now = DateTime.now();
          payload = session.toJson();
          payload['positionMs'] = session.estimatedPositionMsAt(now);
          // Siempre acompañar la posición estimada con el instante exacto en
          // que fue calculada; si se deja el `updatedAt` viejo, el receptor
          // vuelve a sumar `(now - updatedAt)` y la barra corre a 2x-10x.
          payload['updatedAt'] = now.toUtc().toIso8601String();
        }
        payload['ownerUid'] = myUid;
        payload['ownerEmail'] = myEmail;
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(payload));
        await request.response.close();
        return;
      }

      if (path == '/api/release') {
        // La PC hace de servidor de versiones: quien tenga el artefacto
        // descargado puede actualizar al resto de la casa sin pasar por la nube.
        final manifest = _readLocalReleaseManifest();
        request.response
          ..statusCode = manifest == null ? HttpStatus.notFound : HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(manifest ?? {'status': 'no releases'}));
        await request.response.close();
        return;
      }

      if (path.startsWith('/api/releases/') && request.method == 'GET') {
        await _serveLocalReleaseFile(request, path);
        return;
      }

      if (path == '/api/command' && request.method == 'POST') {
        final bodyStr = await utf8.decodeStream(request);
        final json = jsonDecode(bodyStr) as Map<String, dynamic>;
        final commandType =
            json['commandType'] as String? ?? json['command'] as String? ?? '';
        final param = json['param'];

        // Control de acceso estricto: sólo mandan dispositivos con la MISMA
        // cuenta iniciada en ambos extremos. Si este equipo no tiene sesión
        // iniciada o los UID/correos no coinciden, se rechaza con 403.
        final myUid = _auth.currentUser?.uid ?? '';
        final myEmail = _auth.currentUser?.email ?? '';
        final issuerUid = json['issuerUid'] as String? ?? '';
        final issuerEmail = json['issuerEmail'] as String? ?? '';
        final sameAccount = LanDevicePeer.isSameAccountIdentity(
          myUid: myUid,
          myEmail: myEmail,
          otherUid: issuerUid,
          otherEmail: issuerEmail,
        );
        if (!sameAccount) {
          debugPrint(
            'Inútil LAN: comando $commandType descartado (otra cuenta).',
          );
          request.response
            ..statusCode = HttpStatus.forbidden
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'status': 'unauthorized'}));
          await request.response.close();
          return;
        }

        debugPrint('Inútil LAN: comando recibido: $commandType');

        if (onRemoteCommandReceived != null && commandType.isNotEmpty) {
          // La reproducción que vamos a iniciar aquí viene de otro dispositivo:
          // no debe reenviarse de vuelta (evita el ping-pong móvil <-> PC).
          _routeSuppressedUntil = DateTime.now().add(_routeSuppression);
          if (commandType == 'playTrack') {
            _clearHandoffAuthority();
            _currentRemoteSession = null;
          }
          unawaited(
            onRemoteCommandReceived!(commandType, normalizeRemoteParam(param)),
          );
        }

        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'status': 'ok',
              'command': commandType,
              // `executed` sólo es verdadero si hay un reproductor escuchando los
              // comandos: así el emisor sabe si el mando hizo algo de verdad.
              'executed':
                  onRemoteCommandReceived != null && commandType.isNotEmpty,
            }),
          );
        await request.response.close();
        return;
      }

      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    } catch (e) {
      debugPrint('Inútil LAN request error ($path): $e');
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  /// Manifiesto de versión que este equipo tiene en `~/inutil-releases/release.json`.
  /// Sirve para actualizar el móvil u otro PC desde la red local cuando la nube
  /// todavía no tiene publicado el lanzamiento.
  Map<String, dynamic>? _readLocalReleaseManifest() {
    final file = InutilReleasePaths.manifestFile();
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) return null;
      // Reescribimos las URLs relativas para que apunten a este servidor.
      final manifest = Map<String, dynamic>.from(decoded);
      for (final key in const [
        'apkDownloadUrl',
        'linuxDownloadUrl',
        'linuxDebDownloadUrl',
        'linuxRpmDownloadUrl',
        'windowsDownloadUrl',
        'macosDownloadUrl',
        'macosArm64DownloadUrl',
        'macosX64DownloadUrl',
      ]) {
        final value = (manifest[key] ?? '').toString().trim();
        if (value.startsWith('/')) {
          manifest[key] = 'http://$localAddressHint:$_currentLanPort$value';
        }
      }
      return manifest;
    } catch (_) {
      return null;
    }
  }

  Future<void> _serveLocalReleaseFile(HttpRequest request, String path) async {
    final name = Uri.decodeComponent(path.substring('/api/releases/'.length));
    final file = InutilReleasePaths.artifact(name);
    if (file == null || !file.existsSync()) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    // Aceptamos Range para que la descarga del móvil se pueda reanudar.
    final total = file.lengthSync();
    final range = request.headers.value(HttpHeaders.rangeHeader);
    var start = 0;
    var end = total - 1;
    if (range != null && range.startsWith('bytes=')) {
      final spec = range.substring(6).split('-');
      start = int.tryParse(spec.first.trim()) ?? 0;
      if (spec.length > 1 && spec[1].trim().isNotEmpty) {
        end = int.tryParse(spec[1].trim()) ?? total - 1;
      }
      if (start >= total || end >= total || start > end) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$total',
      );
    }

    request.response.headers.contentType = ContentType.parse(
      'application/octet-stream',
    );
    request.response.contentLength = end - start + 1;
    await request.response.addStream(file.openRead(start, end + 1));
    await request.response.close();
  }

  /// Primera IP local no loopback: se usa para reescribir rutas relativas del
  /// manifiesto y para mostrarla en el panel de dispositivos.
  String get localAddressHint => _localAddressCache ?? '127.0.0.1';

  String? _localAddressCache;

  /// Manifiesto de versión publicado por alguno de los pares de la misma cuenta
  /// (`GET /api/release`). Permite actualizar un dispositivo desde otro de la
  /// misma red cuando la nube aún no tiene el lanzamiento.
  Future<Map<String, dynamic>?> fetchReleaseManifestFromPeers() async {
    for (final peer in discoveredPeers) {
      if (!isSameAccountAsPeer(peer)) continue;
      final client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 1200);
      try {
        final request = await client.getUrl(
          Uri.parse('${peer.httpBaseUrl}/api/release'),
        );
        final response = await request.close().timeout(
          const Duration(milliseconds: 1500),
        );
        if (response.statusCode != 200) continue;
        final decoded = jsonDecode(await utf8.decodeStream(response));
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        // El par no expone versiones (versión antigua de la app).
      } finally {
        client.close();
      }
    }
    return null;
  }

  /// true si el par pertenece estrictamente a la misma cuenta que este equipo.
  bool isSameAccountAsPeer(LanDevicePeer peer) {
    return peer.isSameAccount(_auth.currentUser?.email, _auth.currentUser?.uid);
  }

  /// Convierte [peer] en el destino preferido de los comandos remotos y carga
  /// la sesión que está sonando allí (el usuario elige el dispositivo desde el
  /// panel "Conectar a un dispositivo"). Sólo permite peers de la misma cuenta.
  void selectPeer(LanDevicePeer peer) {
    if (!isSameAccountAsPeer(peer)) {
      debugPrint(
        'Inutix Connect: selección de ${peer.deviceName} ignorada (otra cuenta).',
      );
      return;
    }
    if (_autoPairedPeer?.deviceId == peer.deviceId) return;
    _autoPairedPeer = peer;
    _currentRemoteSession = null;
    // Desde ya somos el mando: no nos declararemos altavoz aunque tardemos en
    // ver la sesión de [peer] (LAN lenta, documento caducado, etc.).
    _markHandoffToPeer(deviceId: peer.deviceId, deviceName: peer.deviceName);
    debugPrint(
      'Inútil LAN: destino remoto seleccionado: ${peer.deviceName} (${peer.ip}:${peer.port})',
    );
    unawaited(_fetchSessionFromPeer(peer));
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // 1b. ANUNCIOS UDP (DESCUBRIMIENTO ACTIVO EN CUALQUIER RED LOCAL)
  // ---------------------------------------------------------------------------
  // El barrido HTTP no escala a cualquier red, así que cada dispositivo anuncia
  // su presencia por UDP cada 2 s. Quien oye un anuncio sondea el HTTP del
  // anunciante para confirmar la cuenta y la sesión en curso.
  void _startUdpAnnouncer() {
    if (_udpSocket != null) return;
    unawaited(_bindUdp());
    _udpAnnounceTimer?.cancel();
    _udpAnnounceTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_announceUdp()),
    );
  }

  Future<void> _bindUdp() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        _udpPort,
        reuseAddress: true,
        reusePort: true,
      );
      socket.broadcastEnabled = true;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram == null) return;
          _handleUdpAnnouncement(datagram.address.address, datagram.data);
        },
        onError: (e) {
          debugPrint('Inútil LAN UDP error: $e');
        },
      );
      _udpSocket = socket;
      debugPrint('Inútil LAN: anuncios UDP activos en $_udpPort');
    } catch (e) {
      debugPrint('Inútil LAN: no se pudo abrir el UDP $_udpPort ($e)');
    }
  }

  /// Irreversible account hash broadcast over LAN UDP discovery so peers of
  /// the same account can match without ever exposing plaintext email or UID
  /// on shared Wi-Fi networks.
  static String _udpAccountTag({required String uid, required String email}) {
    final normalizedUid = uid.trim();
    final identity = normalizedUid.isNotEmpty
        ? 'uid:$normalizedUid'
        : 'email:${email.trim().toLowerCase()}';
    return sha256.convert(utf8.encode('inutix-lan-v2|$identity')).toString();
  }

  void _notifySyncListeners() => notifyListeners();

  /// Escribe un comando en la cola de la nube para [targetDeviceId].
  Future<bool> sendCloudCommand({
    required String targetDeviceId,
    required String commandType,
    dynamic param,
  }) async =>
      await writeCloudCommand(
        targetDeviceId: targetDeviceId,
        commandType: commandType,
        param: param,
      ) !=
      null;

  /// Igual que [sendCloudCommand] pero devuelve el id del comando escrito (o
  /// `null` si no se pudo escribir), para que el puente con versiones antiguas
  /// use el mismo id y nadie ejecute dos veces la misma orden.
  Future<String?> writeCloudCommand({
    required String targetDeviceId,
    required String commandType,
    dynamic param,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty || targetDeviceId.isEmpty) return null;

    final now = DateTime.now();
    final command = CloudCommand(
      id: commandDocumentId(
        createdAtMs: now.millisecondsSinceEpoch,
        targetDeviceId: targetDeviceId,
        issuerDeviceId: _auth.deviceId,
      ),
      type: commandType,
      targetDeviceId: targetDeviceId,
      issuerDeviceId: _auth.deviceId,
      issuerName: _auth.deviceName,
      param: param,
      createdAt: now,
    );

    try {
      final written = await _firestore.setDocument(
        'users/$uid/$commandsCollection/${command.id}',
        command.toFirestoreDoc(),
      );
      if (!written) {
        _noteCloudUnavailable();
        return null;
      }
      // Aceleramos el sondeo propio unos segundos para reflejar el resultado.
      _commandsBurstUntil = now.add(commandsBurstWindow);
      _scheduleCommandPoll();
      return command.id;
    } on FirestoreOperationException catch (error) {
      _noteCloudUnavailable();
      debugPrint(
        'Inutix Connect: comando $commandType no llegó a la nube '
        '($error).',
      );
      return null;
    } catch (_) {
      _noteCloudUnavailable();
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 3. ENVÍO DE COMANDOS EN TIEMPO REAL A LA PC / CELULAR (P2P LAN)
  // ---------------------------------------------------------------------------

  void _applyOptimisticCommand(String commandType, dynamic param) {
    final current = _currentRemoteSession;
    if (current == null) return;
    final now = DateTime.now();
    switch (commandType) {
      case 'pause':
        _optimisticControlGuardUntil = now.add(
          const Duration(milliseconds: 1400),
        );
        _currentRemoteSession = current.copyWith(
          isPlaying: false,
          positionMs: current.estimatedPositionMsAt(now),
          updatedAt: now,
        );
        notifyListeners();
        break;
      case 'play':
      case 'resume':
        _optimisticControlGuardUntil = now.add(
          const Duration(milliseconds: 1400),
        );
        final restartFromZero =
            current.durationMs > 0 &&
            current.positionMs >= current.durationMs - 2000;
        _currentRemoteSession = current.copyWith(
          isPlaying: true,
          positionMs: restartFromZero ? 0 : current.positionMs,
          updatedAt: now,
        );
        notifyListeners();
        break;
      case 'seek':
        final ms = int.tryParse(param?.toString() ?? '');
        if (ms != null) {
          _optimisticControlGuardUntil = now.add(
            const Duration(milliseconds: 1800),
          );
          _currentRemoteSession = current.copyWith(
            positionMs: ms.clamp(
              0,
              current.durationMs > 0 ? current.durationMs : ms,
            ),
            updatedAt: now,
          );
          notifyListeners();
        }
        break;
      case 'setVolume':
        final vol = double.tryParse(param?.toString() ?? '');
        if (vol != null) {
          _optimisticControlGuardUntil = now.add(
            const Duration(milliseconds: 1400),
          );
          _currentRemoteSession = current.copyWith(
            volume: vol.clamp(0.0, 1.0),
            updatedAt: now,
          );
          notifyListeners();
        }
        break;
      case 'setShuffle':
        final enabled = param == true || param?.toString() == 'true';
        _optimisticControlGuardUntil = now.add(
          const Duration(milliseconds: 1400),
        );
        _currentRemoteSession = current.copyWith(
          shuffleEnabled: enabled,
          updatedAt: now,
        );
        notifyListeners();
        break;
      case 'setRepeat':
        final mode = (param?.toString() ?? 'off').trim();
        _optimisticControlGuardUntil = now.add(
          const Duration(milliseconds: 1400),
        );
        _currentRemoteSession = current.copyWith(
          repeatMode: mode.isEmpty ? 'off' : mode,
          updatedAt: now,
        );
        notifyListeners();
        break;
    }
  }

  /// Envía un comando remoto por LAN (Play, Pause, Skip, Prev, Seek, Volume,
  /// Shuffle, Repeat).
  Future<bool> sendLanCommand({
    required String commandType,
    dynamic param,
    LanDevicePeer? targetPeer,
  }) async {
    final peer = targetPeer ?? autoPairedPeer;
    if (peer == null) return false;
    if (!isSameAccountAsPeer(peer)) {
      _purgeMismatchedPeer(peer.deviceId);
      return false;
    }
    // Un peer visto sólo en la nube no tiene IP útil: su comando viaja por
    // Firestore, y el llamador (sendRemoteControlCommand) se encarga de ello.
    if (peer.isCloudOnly) return false;

    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1500);
    try {
      final request = await client.postUrl(
        Uri.parse('${peer.httpBaseUrl}/api/command'),
      );
      request.headers.contentType = ContentType.json;
      final payload = jsonEncode({
        'commandType': commandType,
        'param': param,
        'issuerDeviceId': _auth.deviceId,
        'issuerUid': _auth.currentUser?.uid ?? '',
        'issuerEmail': _auth.currentUser?.email ?? '',
      });
      request.write(payload);
      final response = await request.close().timeout(
        const Duration(milliseconds: 2000),
      );
      final success = response.statusCode == HttpStatus.ok;
      if (success) {
        _applyOptimisticCommand(commandType, param);
        // Tras un skip o seek, refrescar sesión LAN pronto para reflejar pista
        // y duración reales en <500 ms.
        if (commandType == 'next' || commandType == 'previous') {
          Future<void>.delayed(const Duration(milliseconds: 600), () {
            unawaited(_fetchSessionFromPeer(peer));
          });
        }
      }
      return success;
    } catch (e) {
      debugPrint('Error enviando comando LAN: $e');
      return false;
    } finally {
      client.close();
    }
  }

  /// Transfiere y reproduce una canción (y su cola) directamente en el par remoto.
  Future<bool> playTrackOnPeer({
    required String trackId,
    required String title,
    required String artist,
    String? album,
    String? thumbnailUrl,
    int positionMs = 0,
    int durationMs = 0,
    List<Map<String, dynamic>>? queue,
    int queueIndex = 0,
    double? volume,
    bool? shuffleEnabled,
    String? repeatMode,
    LanDevicePeer? targetPeer,
  }) async {
    final activeId = _currentRemoteSession?.activeDeviceId ?? '';
    final peer =
        targetPeer ??
        (activeId.isNotEmpty && activeId != _auth.deviceId
            ? _discoveredPeers[activeId] ?? _cloudDevices[activeId]
            : null) ??
        (_autoPairedPeer != null
            ? _discoveredPeers[_autoPairedPeer!.deviceId] ?? _autoPairedPeer
            : null) ??
        pickAutoPairCandidate(connectTargets);
    if (peer == null) return false;
    if (!isSameAccountAsPeer(peer)) {
      _purgeMismatchedPeer(peer.deviceId);
      return false;
    }
    _autoPairedPeer = peer;

    // GUARD: Evitar reenvíos duplicados de `playTrack` al mismo altavoz
    // dentro de una ráfaga de snapshots del mismo toque (incluso con cola).
    final dedupKey = '${peer.deviceId}|$trackId';
    final now = DateTime.now();
    if (targetPeer == null &&
        _lastPlayTrackDedupKey == dedupKey &&
        now.difference(_lastPlayTrackDedupAt) <
            const Duration(milliseconds: 1500)) {
      return true;
    }
    if (targetPeer == null &&
        (queue == null || queue.isEmpty) &&
        _currentRemoteSession != null &&
        _currentRemoteSession!.activeDeviceId == peer.deviceId &&
        _currentRemoteSession!.trackId == trackId &&
        _currentRemoteSession!.isPlaying) {
      return true;
    }
    _lastPlayTrackDedupKey = dedupKey;
    _lastPlayTrackDedupAt = now;

    final lanQueue = (queue ?? const <Map<String, dynamic>>[])
        .take(30)
        .toList(growable: false);
    final cloudQueue = lanQueue.take(15).toList(growable: false);

    final lanTrackParam = <String, dynamic>{
      'trackId': trackId,
      'title': title,
      'artist': artist,
      'album': album ?? '',
      'thumbnailUrl': thumbnailUrl ?? '',
      'positionMs': positionMs,
      if (durationMs > 0) 'durationMs': durationMs,
      if (lanQueue.isNotEmpty) 'queue': lanQueue,
      if (lanQueue.isNotEmpty) 'queueIndex': queueIndex,
      'shuffleEnabled': ?shuffleEnabled,
      'repeatMode': ?repeatMode,
    };

    var success = false;
    if (!peer.isCloudOnly) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 2000);
      try {
        final request = await client.postUrl(
          Uri.parse('${peer.httpBaseUrl}/api/command'),
        );
        request.headers.contentType = ContentType.json;
        final payload = jsonEncode({
          'commandType': 'playTrack',
          'param': lanTrackParam,
          'issuerDeviceId': _auth.deviceId,
          'issuerUid': _auth.currentUser?.uid ?? '',
          'issuerEmail': _auth.currentUser?.email ?? '',
        });
        request.write(payload);
        final response = await request.close().timeout(
          const Duration(milliseconds: 2500),
        );
        success = response.statusCode == HttpStatus.ok;
      } catch (e) {
        debugPrint('Error ejecutando playTrack en peer LAN: $e');
        success = false;
      } finally {
        client.close();
      }
    }

    // Si era sólo nube o la LAN falló (ej. firewall / cambio de Wi-Fi),
    // enviamos por el relay de la nube para que nunca se pierda la selección.
    if (!success) {
      final cloudTrackParam = <String, dynamic>{
        ...lanTrackParam,
        if (cloudQueue.isNotEmpty) 'queue': cloudQueue,
      };
      success = await sendCloudCommand(
        targetDeviceId: peer.deviceId,
        commandType: 'playTrack',
        param: cloudTrackParam,
      );
    }

    if (success) {
      final prev = _currentRemoteSession;
      _currentRemoteSession = PlaybackSyncSession(
        activeDeviceId: peer.deviceId,
        activeDeviceName: peer.deviceName,
        activeDevicePlatform: peer.platform,
        trackId: trackId,
        title: title,
        artist: artist,
        album: album ?? '',
        thumbnailUrl: thumbnailUrl ?? '',
        positionMs: positionMs,
        durationMs: durationMs,
        isPlaying: true,
        volume: volume ?? prev?.volume ?? 1.0,
        shuffleEnabled: shuffleEnabled ?? prev?.shuffleEnabled ?? false,
        repeatMode: repeatMode ?? prev?.repeatMode ?? 'off',
        queue: lanQueue,
        queueIndex: queueIndex,
        // Marca de tiempo propia: sin ella el sondeo de la nube, que aún
        // describe la canción anterior, borraría esta sesión en menos de 3 s
        // y el mando volvería a mostrar la canción que ya venía sonando.
        updatedAt: DateTime.now(),
      );
      _markHandoffToPeer(deviceId: peer.deviceId, deviceName: peer.deviceName);
      _beginRemoteHandover(trackId);
      _optimisticControlGuardUntil = DateTime.now().add(
        const Duration(milliseconds: 3500),
      );
      notifyListeners();
      // Sólo forzamos presencia en nube si no hay enlace LAN directo.
      if (peer.isCloudOnly) {
        unawaited(_publishPresence(force: true));
      }
    }

    return success;
  }

  // ---------------------------------------------------------------------------
  Future<void> notifyPlaybackProgress({
    required String trackId,
    required String title,
    required String artist,
    required String? album,
    required String? thumbnailUrl,
    required int positionMs,
    required int durationMs,
    required bool isPlaying,
    double volume = 1.0,
    bool shuffleEnabled = false,
    String repeatMode = 'off',
    List<Map<String, dynamic>> queue = const <Map<String, dynamic>>[],
    int queueIndex = 0,
    bool force = false,
  }) async {
    final now = DateTime.now();
    final session = PlaybackSyncSession(
      activeDeviceId: _auth.deviceId,
      activeDeviceName: _auth.deviceName,
      activeDevicePlatform: _auth.devicePlatform,
      trackId: trackId,
      title: title,
      artist: artist,
      album: album ?? '',
      thumbnailUrl: thumbnailUrl ?? '',
      positionMs: positionMs,
      durationMs: durationMs,
      isPlaying: isPlaying,
      volume: volume.clamp(0.0, 1.0),
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      queue: queue,
      queueIndex: queueIndex,
      updatedAt: now,
    );

    _currentLocalSession = session;

    // Sólo si este dispositivo es el altavoz activo actualizamos remoteSession.
    // Así una PC actuando como mando remoto de un celular no pisa la sesión.
    if (isCurrentDeviceActive) {
      _currentRemoteSession = session;
    }

    notifyListeners();

    // Debouncing inteligente para ahorrar cuota de Firestore sin perder cambios
    // reales de estado:
    // - En LAN `/api/session` ya sirve cada actualización al instante (0 cuota).
    // - Si cambió la canción (`trackId`) o el estado `isPlaying` respecto a lo
    //   último publicado en la nube (p. ej. buffering `false` -> `true` a los
    //   300 ms), se publica de inmediato sin esperar 1.5 s ni 25 s.
    // - Durante reproducción continua sin cambio de estado, cada 25 s.
    final stateChanged =
        trackId != _lastPushedTrackId || isPlaying != _lastPushedIsPlaying;
    final timeSinceLastPush = now.difference(_lastPositionPushTime);
    if (!stateChanged &&
        ((!force && timeSinceLastPush.inSeconds < 25) ||
            (force && timeSinceLastPush.inMilliseconds < 1500))) {
      return;
    }
    _lastPositionPushTime = now;
    _lastPushedTrackId = trackId;
    _lastPushedIsPlaying = isPlaying;

    final uid = _auth.currentUser?.uid;
    // Sólo el dispositivo que está sonando de verdad escribe la sesión en la
    // nube; si no, el móvil apagado pisaría la sesión de la PC. Y mientras se
    // sepa que la nube no responde no se insiste: la LAN ya mantiene la
    // sincronía entre dispositivos de la misma casa.
    if (uid != null && uid.isNotEmpty && isCurrentDeviceActive && !_cloudBlocked) {
      final shouldPushPresence = force || stateChanged;
      if (!force && !AppPlatform.isFlutterTest) {
        // Coalesce rapid track skips / buffering transitions so cellular
        // uplinks never get flooded with overlapping PATCH queue uploads.
        final settleDelay = PlaybackNetworkPressure.instance.isMobileData
            ? const Duration(milliseconds: 2500)
            : const Duration(milliseconds: 1200);
        _cloudPushDebounceTimer?.cancel();
        _cloudPushDebounceTimer = Timer(settleDelay, () {
          _cloudPushDebounceTimer = null;
          unawaited(
            _enqueueCloudSessionPush(
              uid: uid,
              session: session,
              pushPresence: shouldPushPresence,
            ),
          );
        });
      } else {
        _cloudPushDebounceTimer?.cancel();
        _cloudPushDebounceTimer = null;
        await _enqueueCloudSessionPush(
          uid: uid,
          session: session,
          pushPresence: shouldPushPresence,
        );
      }
    } else if ((force || stateChanged) && uid != null && uid.isNotEmpty) {
      unawaited(_publishPresence(force: true));
    }
  }

  /// Serializes cloud playback session & presence PATCH writes so at most one
  /// upload is in flight at any time; rapid skips coalesce into the latest
  /// pending snapshot instead of stacking parallel TCP connections.
  Future<void> _enqueueCloudSessionPush({
    required String uid,
    required PlaybackSyncSession session,
    required bool pushPresence,
  }) async {
    _pendingCloudPush = (
      uid: uid,
      session: session,
      pushPresence: pushPresence || (_pendingCloudPush?.pushPresence ?? false),
    );
    if (_cloudPushInFlight) return;
    _cloudPushInFlight = true;
    try {
      while (_pendingCloudPush != null) {
        final next = _pendingCloudPush!;
        _pendingCloudPush = null;
        if (!isCurrentDeviceActive || _cloudBlocked) continue;
        try {
          final written = await _firestore.setDocument(
            'users/${next.uid}/playback_session/current',
            next.session.toCloudJson(),
          );
          if (!written) {
            _noteCloudUnavailable();
          }
        } catch (_) {
          _noteCloudUnavailable();
        }
        // La tarjeta de este equipo en la lista de dispositivos muestra lo que
        // está sonando: se refresca cuando cambia algo visible (play, pause,
        // canción nueva), no en cada tick de posición.
        if (next.pushPresence && !_cloudBlocked && _pendingCloudPush == null) {
          await _publishPresence(force: true);
        }
      }
    } finally {
      _cloudPushInFlight = false;
    }
  }

  Future<void> transferPlaybackToThisDevice({
    required String trackId,
    required String title,
    required String artist,
    required String? album,
    required String? thumbnailUrl,
    required int positionMs,
    required int durationMs,
    required bool isPlaying,
    double volume = 1.0,
    bool shuffleEnabled = false,
    String repeatMode = 'off',
    List<Map<String, dynamic>> queue = const <Map<String, dynamic>>[],
    int queueIndex = 0,
  }) async {
    // El usuario pidió explícitamente reproducir AQUÍ: bloqueamos el reenvío
    // automático al par remoto, activamos el escudo de toma de control local
    // (12 s) y apagamos autoPlayOnPc para que las siguientes canciones sigan
    // sonando en este equipo.
    final now = DateTime.now();
    _localTakeoverAt = now;
    _localTakeoverGuardUntil = now.add(_localTakeoverGuard);
    _routeSuppressedUntil = now.add(_routeSuppression);
    unawaited(setAutoPlayOnPc(false));

    // Si hay un altavoz remoto activo, pausarlo (preferiendo LAN directa y
    // esperando brevemente confirmación para evitar que su siguiente latido
    // devuelva la sesión al par anterior).
    final activeId = _currentRemoteSession?.activeDeviceId ?? '';
    final peer =
        (activeId.isNotEmpty && activeId != _auth.deviceId
            ? _discoveredPeers[activeId] ?? _cloudDevices[activeId]
            : null) ??
        (_autoPairedPeer != null
            ? _discoveredPeers[_autoPairedPeer!.deviceId] ?? _autoPairedPeer
            : null);

    // El usuario pidió explícitamente el audio para este equipo: ya no
    // esperamos a ningún altavoz remoto, somos nosotros.
    _clearHandoffAuthority();
    _currentRemoteSession = null;
    notifyListeners();

    if (peer != null) {
      try {
        var paused = false;
        if (!peer.isCloudOnly) {
          paused = await sendLanCommand(
            commandType: 'pause',
            targetPeer: peer,
          ).timeout(const Duration(milliseconds: 1200), onTimeout: () => false);
        }
        if (!paused) {
          unawaited(
            sendCloudCommand(
              targetDeviceId: peer.deviceId,
              commandType: 'pause',
            ),
          );
        }
      } catch (_) {}
    }

    await notifyPlaybackProgress(
      trackId: trackId,
      title: title,
      artist: artist,
      album: album,
      thumbnailUrl: thumbnailUrl,
      positionMs: positionMs,
      durationMs: durationMs,
      isPlaying: isPlaying,
      volume: volume,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      queue: queue,
      queueIndex: queueIndex,
      force: true,
    );
  }

  Future<void> sendRemoteControlCommand({
    required String commandType,
    dynamic param,
  }) async {
    final activeId = _currentRemoteSession?.activeDeviceId ?? '';
    final peer =
        (activeId.isNotEmpty && activeId != _auth.deviceId
            ? _discoveredPeers[activeId] ?? _cloudDevices[activeId]
            : null) ??
        (_autoPairedPeer != null
            ? _discoveredPeers[_autoPairedPeer!.deviceId] ?? _autoPairedPeer
            : null) ??
        pickAutoPairCandidate(connectTargets);
    if (peer != null) {
      _autoPairedPeer = peer;
    }

    // 1. Vía rápida por LAN: responde en milisegundos cuando el puerto 52445
    //    del destino está alcanzable (0 lecturas/escrituras de Firebase).
    if (peer != null && !peer.isCloudOnly) {
      final ok = await sendLanCommand(
        commandType: commandType,
        param: param,
        targetPeer: peer,
      );
      if (ok) {
        if (commandType == 'play' ||
            commandType == 'resume' ||
            commandType == 'pause') {
          _markPeerAsActiveDevice(peer, playing: commandType != 'pause');
        }
        return;
      }
    }

    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;

    // 2. Relay en la nube con el destino explícito (`users/{uid}/commands`).
    final targetId =
        peer?.deviceId ?? _currentRemoteSession?.activeDeviceId ?? '';
    final now = DateTime.now();
    final known = peer ?? _cloudDevices[targetId] ?? _discoveredPeers[targetId];
    String? cloudCommandId;
    if (targetId.isNotEmpty) {
      cloudCommandId = await writeCloudCommand(
        targetDeviceId: targetId,
        commandType: commandType,
        param: param,
      );
      if (cloudCommandId != null) {
        _applyOptimisticCommand(commandType, param);
        if (known != null &&
            (commandType == 'play' ||
                commandType == 'resume' ||
                commandType == 'pause')) {
          _markPeerAsActiveDevice(known, playing: commandType != 'pause');
        }
      }
    }

    // 3. Puente con versiones anteriores (2.5.7 y previas), que sólo miran los
    //    campos `pendingCommand*` del documento de sesión compartido. Se salta
    //    cuando el destino ya anuncia una versión con cola de comandos, y
    //    comparte el id de la cola para que, si los dos canales llegan, el
    //    comando se ejecute una sola vez y no dos.
    if (_currentRemoteSession != null &&
        needsLegacyCommandBridge(known?.appVersion)) {
      final legacyId =
          cloudCommandId ?? '${now.millisecondsSinceEpoch}_${_auth.deviceId}';
      _rememberProcessedCommand(legacyId);
      final updated = {
        ..._currentRemoteSession!.toJson(),
        'pendingCommandId': legacyId,
        'pendingCommandType': commandType,
        // Un mapa pasado por `toString()` ya no vuelve a leerse como mapa, así
        // que el parámetro se guarda como JSON.
        'pendingCommandParam': param == null
            ? ''
            : (param is String ? param : jsonEncode(param)),
        'pendingCommandIssuerId': _auth.deviceId,
        'updatedAt': now.toUtc().toIso8601String(),
      };
      try {
        await _firestore.setDocument(
          'users/$uid/playback_session/current',
          updated,
        );
      } catch (e) {
        debugPrint(
          'InutilSync: no se pudo actualizar playback_session/current: $e',
        );
      }
    }
  }

  /// Marca al par remoto como el dispositivo que está sonando, de forma que la
  /// interfaz del mando muestre «Sonando en la PC» y el reproductor local no
  /// sobrescriba la sesión compartida.
  void _markPeerAsActiveDevice(LanDevicePeer peer, {required bool playing}) {
    final base = _currentRemoteSession ?? _currentLocalSession;
    if (base == null) return;
    if (base.activeDeviceId == peer.deviceId && base.isPlaying == playing) {
      return;
    }

    _currentRemoteSession = PlaybackSyncSession(
      activeDeviceId: peer.deviceId,
      activeDeviceName: peer.deviceName,
      activeDevicePlatform: peer.platform,
      trackId: base.trackId,
      title: base.title,
      artist: base.artist,
      album: base.album,
      thumbnailUrl: base.thumbnailUrl,
      positionMs: base.positionMs,
      durationMs: base.durationMs,
      isPlaying: playing,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
  }
}

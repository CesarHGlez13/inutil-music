part of 'firebase_playback_sync_service.dart';


/// Dispositivo de la misma cuenta visible para el mando a distancia.
///
/// Puede conocerse por la red local (anuncio UDP + `GET /api/ping`) o por su
/// heartbeat en la nube (`users/{uid}/devices`). Un peer descubierto sólo en la
/// nube no tiene IP útil: sus comandos viajan por Firestore, igual que hace
/// Spotify Connect, y así funcionan aunque el PC esté en otra red o el
/// firewall bloquee los puertos LAN.
class LanDevicePeer {
  LanDevicePeer({
    required this.ip,
    required this.port,
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    this.userEmail = '',
    this.uid = '',
    this.isHost = false,
    this.fromCloud = false,
    this.appVersion = '',
    DateTime? lastSeen,
  }) : lastSeen = lastSeen ?? DateTime.now();

  final String ip;
  final int port;
  final String deviceId;
  final String deviceName;
  final String platform;
  final String userEmail;
  final String uid;

  /// true en equipos de escritorio (suenan) frente a móviles (mandos).
  final bool isHost;

  /// true si este peer viene del registro en la nube, no de un anuncio LAN.
  final bool fromCloud;

  /// Versión de la app anunciada por el peer (puede venir vacía).
  final String appVersion;

  DateTime lastSeen;

  String get httpBaseUrl => 'http://$ip:$port';

  /// Sin IP útil: sólo se le puede hablar a través de Firestore.
  bool get isCloudOnly => ip.isEmpty;

  /// Ventana de vigencia según el canal que mantiene vivo al peer: los
  /// anuncios UDP llegan cada 2 s, el heartbeat en la nube cada 30 s.
  bool get isOnlineNow => fromCloud
      ? DateTime.now().difference(lastSeen) <
            InutilPlaybackSyncService.cloudPeerTtl
      : DateTime.now().difference(lastSeen) <
            InutilPlaybackSyncService.lanPeerTtl;

  /// Determina estrictamente si dos identidades pertenecen a la MISMA cuenta.
  /// - Si falta cuenta local o remota -> `false` (nunca emparejar sin sesión).
  /// - Si ambos UID están presentes -> deben coincidir exactamente.
  /// - Sólo si falta uno de los UID se compara el correo en minúsculas.
  static bool isSameAccountIdentity({
    required String? myUid,
    required String? myEmail,
    required String? otherUid,
    required String? otherEmail,
  }) {
    final localUid = (myUid ?? '').trim();
    final localEmail = (myEmail ?? '').trim().toLowerCase();
    final remoteUid = (otherUid ?? '').trim();
    final remoteEmail = (otherEmail ?? '').trim().toLowerCase();

    if (localUid.isEmpty && localEmail.isEmpty) return false;
    if (remoteUid.isEmpty && remoteEmail.isEmpty) return false;

    if (localUid.isNotEmpty && remoteUid.isNotEmpty) {
      return localUid == remoteUid;
    }
    if (localEmail.isNotEmpty && remoteEmail.isNotEmpty) {
      return localEmail == remoteEmail;
    }
    return false;
  }

  /// Determina si el dispositivo pertenece al mismo usuario/cuenta.
  bool isSameAccount(String? myEmail, String? myUid) {
    return isSameAccountIdentity(
      myUid: myUid,
      myEmail: myEmail,
      otherUid: uid,
      otherEmail: userEmail,
    );
  }

  Map<String, dynamic> toJson() => {
    'ip': ip,
    'port': port,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'platform': platform,
    'userEmail': userEmail,
    'uid': uid,
    'isHost': isHost,
    'fromCloud': fromCloud,
    'appVersion': appVersion,
    'lastSeen': lastSeen.toUtc().toIso8601String(),
  };

  factory LanDevicePeer.fromJson(Map<String, dynamic> json) {
    return LanDevicePeer(
      ip: json['ip'] as String? ?? '127.0.0.1',
      port: json['port'] as int? ?? 52445,
      deviceId: json['deviceId'] as String? ?? '',
      deviceName: json['deviceName'] as String? ?? 'Inútil Device',
      platform: json['platform'] as String? ?? 'generic',
      userEmail: json['userEmail'] as String? ?? '',
      uid: json['uid'] as String? ?? '',
      isHost: json['isHost'] as bool? ?? false,
      fromCloud: json['fromCloud'] as bool? ?? false,
      appVersion: json['appVersion'] as String? ?? '',
      lastSeen:
          DateTime.tryParse(json['lastSeen']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

/// Modelo de sesión de reproducción compartida en tiempo real (Spotify Connect).
@immutable
class PlaybackSyncSession {
  const PlaybackSyncSession({
    required this.activeDeviceId,
    required this.activeDeviceName,
    required this.activeDevicePlatform,
    this.trackId = '',
    this.title = '',
    this.artist = '',
    this.album = '',
    this.thumbnailUrl = '',
    this.positionMs = 0,
    this.durationMs = 0,
    this.isPlaying = false,
    this.volume = 1.0,
    this.shuffleEnabled = false,
    this.repeatMode = 'off',
    this.queue = const <Map<String, dynamic>>[],
    this.queueIndex = 0,
    this.updatedAt,
    this.pendingCommandId = '',
    this.pendingCommandType = '',
    this.pendingCommandParam,
    this.pendingCommandIssuerId = '',
  });

  final String activeDeviceId;
  final String activeDeviceName;
  final String activeDevicePlatform;
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String thumbnailUrl;
  final int positionMs;
  final int durationMs;
  final bool isPlaying;
  final double volume;
  final bool shuffleEnabled;
  final String repeatMode;
  final List<Map<String, dynamic>> queue;
  final int queueIndex;
  final DateTime? updatedAt;
  final String pendingCommandId;
  final String pendingCommandType;
  final dynamic pendingCommandParam;
  final String pendingCommandIssuerId;

  /// Posición estimada **en el instante [now]**. Así se puede probar sin depender
  /// del reloj del equipo (el test usa un `now` fijo); ver
  /// test/core/firebase/playback_session_staleness_test.dart.
  int estimatedPositionMsAt(DateTime now) {
    final stamp = updatedAt;
    if (stamp == null || !isPlaying || durationMs <= 0) return positionMs;
    final elapsed = now.difference(stamp).inMilliseconds;
    if (elapsed <= 0) return positionMs;
    final advanced = positionMs + elapsed;
    return advanced > durationMs ? durationMs : advanced;
  }

  /// Posición estimada **en este instante** para el dispositivo que solo manda
  /// (el mando a distancia). El altavoz escribe la sesión cada ~8 s, así que
  /// entre escrituras hay que contar el tiempo transcurrido: sin esto la barra
  /// se queda congelada en el último refresco y parece "colgada sin avanzar".
  /// Se topa en la duración, nunca la rebasa.
  int get estimatedPositionMs => estimatedPositionMsAt(DateTime.now());

  PlaybackSyncSession copyWith({
    String? activeDeviceId,
    String? activeDeviceName,
    String? activeDevicePlatform,
    bool? isPlaying,
    int? positionMs,
    double? volume,
    bool? shuffleEnabled,
    String? repeatMode,
    List<Map<String, dynamic>>? queue,
    int? queueIndex,
    DateTime? updatedAt,
  }) {
    return PlaybackSyncSession(
      activeDeviceId: activeDeviceId ?? this.activeDeviceId,
      activeDeviceName: activeDeviceName ?? this.activeDeviceName,
      activeDevicePlatform: activeDevicePlatform ?? this.activeDevicePlatform,
      trackId: trackId,
      title: title,
      artist: artist,
      album: album,
      thumbnailUrl: thumbnailUrl,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs,
      isPlaying: isPlaying ?? this.isPlaying,
      volume: volume ?? this.volume,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      queue: queue ?? this.queue,
      queueIndex: queueIndex ?? this.queueIndex,
      updatedAt: updatedAt ?? this.updatedAt,
      pendingCommandId: pendingCommandId,
      pendingCommandType: pendingCommandType,
      pendingCommandParam: pendingCommandParam,
      pendingCommandIssuerId: pendingCommandIssuerId,
    );
  }

  /// Payload ligero para Firestore (omite `queue` para mantener el documento
  /// pequeño y ahorrar cuota/ancho de banda en nube).
  Map<String, dynamic> toCloudJson() => {
    'activeDeviceId': activeDeviceId,
    'activeDeviceName': activeDeviceName,
    'activeDevicePlatform': activeDevicePlatform,
    'trackId': trackId,
    'title': title,
    'artist': artist,
    'album': album,
    'thumbnailUrl': thumbnailUrl,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'isPlaying': isPlaying,
    'volume': volume.clamp(0.0, 1.0),
    'shuffleEnabled': shuffleEnabled,
    'repeatMode': repeatMode,
    'queueIndex': queueIndex,
    'updatedAt': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'pendingCommandId': pendingCommandId,
    'pendingCommandType': pendingCommandType,
    'pendingCommandParam': pendingCommandParam?.toString() ?? '',
    'pendingCommandIssuerId': pendingCommandIssuerId,
  };

  /// Payload completo para `/api/session` en LAN (incluye la cola compacta).
  Map<String, dynamic> toJson() => {
    ...toCloudJson(),
    if (queue.isNotEmpty) 'queue': queue,
  };

  factory PlaybackSyncSession.fromJson(Map<String, dynamic> map) {
    final rawQueue = map['queue'];
    final parsedQueue = <Map<String, dynamic>>[];
    if (rawQueue is List) {
      for (final item in rawQueue) {
        if (item is Map) {
          parsedQueue.add(Map<String, dynamic>.from(item));
        }
      }
    }
    final rawVolume = map['volume'];
    final parsedVolume = rawVolume is num
        ? rawVolume.toDouble().clamp(0.0, 1.0)
        : (double.tryParse(rawVolume?.toString() ?? '') ?? 1.0).clamp(0.0, 1.0);
    final rawRepeat = (map['repeatMode'] as String? ?? 'off').trim();
    return PlaybackSyncSession(
      activeDeviceId: map['activeDeviceId'] as String? ?? '',
      activeDeviceName:
          map['activeDeviceName'] as String? ?? 'Dispositivo Inútil',
      activeDevicePlatform: map['activeDevicePlatform'] as String? ?? 'generic',
      trackId: map['trackId'] as String? ?? '',
      title: map['title'] as String? ?? '',
      artist: map['artist'] as String? ?? '',
      album: map['album'] as String? ?? '',
      thumbnailUrl: map['thumbnailUrl'] as String? ?? '',
      positionMs: map['positionMs'] is int
          ? map['positionMs'] as int
          : int.tryParse(map['positionMs']?.toString() ?? '') ?? 0,
      durationMs: map['durationMs'] is int
          ? map['durationMs'] as int
          : int.tryParse(map['durationMs']?.toString() ?? '') ?? 0,
      isPlaying: map['isPlaying'] as bool? ?? false,
      volume: parsedVolume,
      shuffleEnabled: map['shuffleEnabled'] as bool? ?? false,
      repeatMode: rawRepeat.isEmpty ? 'off' : rawRepeat,
      queue: parsedQueue,
      queueIndex: map['queueIndex'] is int
          ? map['queueIndex'] as int
          : int.tryParse(map['queueIndex']?.toString() ?? '') ?? 0,
      updatedAt: map['updatedAt'] is DateTime
          ? map['updatedAt'] as DateTime
          : DateTime.tryParse(map['updatedAt']?.toString() ?? ''),
      pendingCommandId: map['pendingCommandId'] as String? ?? '',
      pendingCommandType: map['pendingCommandType'] as String? ?? '',
      pendingCommandParam: map['pendingCommandParam'],
      pendingCommandIssuerId: map['pendingCommandIssuerId'] as String? ?? '',
    );
  }
}

/// Comando de reproducción en tránsito por la nube (`users/{uid}/commands`).
///
/// Es el equivalente al `POST /api/command` de la red local para equipos que no
/// comparten Wi-Fi: quien manda escribe el documento y el destino lo ejecuta al
/// leerlo, sin necesidad de puertos abiertos ni de la misma subred.
@immutable
class CloudCommand {
  const CloudCommand({
    required this.id,
    required this.type,
    required this.targetDeviceId,
    required this.issuerDeviceId,
    this.param,
    this.issuerName = '',
    this.createdAt,
  });

  final String id;
  final String type;
  final String targetDeviceId;
  final String issuerDeviceId;
  final dynamic param;
  final String issuerName;
  final DateTime? createdAt;

  Map<String, dynamic> toFirestoreDoc() => {
    'commandId': id,
    'target': targetDeviceId,
    'type': type,
    // El parámetro viaja como JSON para que un mapa anidado (playTrack) no se
    // deforme al atravesar la API REST de Firestore.
    'paramJson': param == null ? '' : jsonEncode(param),
    'issuer': issuerDeviceId,
    'issuerName': issuerName,
    'createdAtMs': (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
    'deliveredAtMs': 0,
  };
}


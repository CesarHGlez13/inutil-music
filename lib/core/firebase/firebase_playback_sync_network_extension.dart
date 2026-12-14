part of 'firebase_playback_sync_service.dart';

extension _InutilPlaybackSyncNetworkExtension on InutilPlaybackSyncService {
  Future<void> _announceUdp() async {
    if (PlaybackNetworkPressure.instance.isMobileData) return;
    final socket = _udpSocket;
    if (socket == null) return;

    final user = _auth.currentUser;
    if (user == null || (user.uid.trim().isEmpty && user.email.trim().isEmpty)) {
      return;
    }
    final payload = utf8.encode(
      jsonEncode({
        'app': 'inutil_music',
        'deviceId': _auth.deviceId,
        'deviceName': _auth.deviceName,
        'platform': _auth.devicePlatform,
        'port': _currentLanPort,
        'accountTag': InutilPlaybackSyncService._udpAccountTag(uid: user.uid, email: user.email),
        'isHost': InutilPlaybackSyncService.isDesktopHost,
      }),
    );

    final targets = <InternetAddress>[
      InternetAddress('255.255.255.255', type: InternetAddressType.IPv4),
    ];
    // Broadcast dirigido por subred (192.168.x.255): algunos routers descartan
    // el broadcast limitado 255.255.255.255.
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          _localAddressCache ??= ip;
          final dot = ip.lastIndexOf('.');
          if (dot <= 0) continue;
          final broadcast = '${ip.substring(0, dot)}.255';
          if (broadcast == ip) continue;
          targets.add(
            InternetAddress(broadcast, type: InternetAddressType.IPv4),
          );
        }
      }
    } catch (e) {
      debugPrint(
        'InutilSync: no se pudieron listar interfaces para broadcast UDP: $e',
      );
    }

    for (final target in targets) {
      try {
        socket.send(payload, target, InutilPlaybackSyncService._udpPort);
      } catch (_) {}
    }
  }

  void _handleUdpAnnouncement(String senderIp, List<int> data) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['app'] != 'inutil_music') return;

      final deviceId = decoded['deviceId'] as String? ?? '';
      if (deviceId.isEmpty || deviceId == _auth.deviceId) return;

      final myUser = _auth.currentUser;
      if (myUser == null) return;

      final remoteAccountTag = (decoded['accountTag'] as String? ?? '').trim();
      final bool isSameAccount;
      if (remoteAccountTag.isNotEmpty) {
        final myTag = InutilPlaybackSyncService._udpAccountTag(uid: myUser.uid, email: myUser.email);
        isSameAccount = remoteAccountTag == myTag;
      } else {
        // Legacy compatibility for older desktop builds that still broadcast uid/email.
        final remoteUid = decoded['uid'] as String? ?? '';
        final remoteEmail = decoded['email'] as String? ?? '';
        isSameAccount = LanDevicePeer.isSameAccountIdentity(
          myUid: myUser.uid,
          myEmail: myUser.email,
          otherUid: remoteUid,
          otherEmail: remoteEmail,
        );
      }
      if (!isSameAccount) {
        // Si este equipo estaba emparejado antes y cambió a otra cuenta, purgarlo.
        _purgeMismatchedPeer(deviceId);
        return;
      }

      final port = decoded['port'] is int
          ? decoded['port'] as int
          : int.tryParse(decoded['port']?.toString() ?? '') ?? InutilPlaybackSyncService._defaultPort;

      // Confirmamos por HTTP (cuenta, nombre real y sesión actual).
      unawaited(_probePeer(senderIp, port));
    } catch (e) {
      debugPrint('InutilSync: paquete UDP de descubrimiento inválido: $e');
    }
  }

  void _purgeMismatchedPeer(String deviceId) {
    var changed = _discoveredPeers.remove(deviceId) != null;
    if (_autoPairedPeer?.deviceId == deviceId) {
      _autoPairedPeer = null;
      changed = true;
    }
    if (_currentRemoteSession?.activeDeviceId == deviceId) {
      _currentRemoteSession = null;
      _clearHandoffAuthority();
      changed = true;
    }
    if (changed) _notifySyncListeners();
  }

  // ---------------------------------------------------------------------------
  // 2. DESCUBRIMIENTO AUTOMÁTICO EN LA RED LOCAL (AUTO-PAIRING MISMA CUENTA)
  // ---------------------------------------------------------------------------
  void _startLanDiscovery() {
    _lanDiscoveryTimer?.cancel();
    _lanDiscoveryTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_performLanDiscovery());
    });
    // Primer intento inmediato
    unawaited(_performLanDiscovery());
  }

  Future<void> _performLanDiscovery() async {
    if (_auth.currentUser == null) return;

    // On cellular data there is no local LAN to discover; probing 10.0.2.2 or
    // sweeping a /24 subnet would fire 254–508 useless TCP SYN packets over
    // carrier CGNAT and starve live audio streaming.
    if (PlaybackNetworkPressure.instance.isMobileData) {
      _pruneStalePeers();
      return;
    }

    // 1. Emulador de Android -> host de la máquina física (10.0.2.2).
    if (Platform.isAndroid) {
      unawaited(_probePeer('10.0.2.2', InutilPlaybackSyncService._defaultPort));
    }

    // 2. Barrido completo de la subred /24 una vez por minuto (los hosts que ya
    //    respondieron se refrescan cada 3 s sin coste adicional).
    if (DateTime.now().difference(_lastSubnetSweep) >
        const Duration(seconds: 60)) {
      _lastSubnetSweep = DateTime.now();
      unawaited(_sweepLocalSubnets());
    }

    // 3. Refrescar la sesión únicamente de los peers de la MISMA cuenta.
    for (final peer in _discoveredPeers.values.toList()) {
      if (!InutilPlaybackSyncService.isPeerOnline(peer)) continue;
      if (!isSameAccountAsPeer(peer)) {
        _purgeMismatchedPeer(peer.deviceId);
        continue;
      }
      unawaited(_fetchSessionFromPeer(peer));
    }

    // 4. Retirar peers que desaparecieron (Wi-Fi apagado, PC apagada...).
    _pruneStalePeers();
  }

  static bool _isCellularOrTunnelInterfaceName(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('rmnet') ||
        lower.startsWith('ccmni') ||
        lower.startsWith('pdp') ||
        lower.startsWith('wwan') ||
        lower.startsWith('tun') ||
        lower.startsWith('ppp') ||
        lower.startsWith('clat');
  }

  Future<void> _sweepLocalSubnets() async {
    if (PlaybackNetworkPressure.instance.isMobileData) return;
    final subnets = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        if (_isCellularOrTunnelInterfaceName(iface.name)) continue;
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!ip.startsWith('192.168.') &&
              !ip.startsWith('10.') &&
              !ip.startsWith('172.')) {
            continue;
          }
          final dot = ip.lastIndexOf('.');
          if (dot > 0) subnets.add(ip.substring(0, dot));
        }
      }
    } catch (e) {
      debugPrint('InutilSync: no se pudieron listar subredes LAN: $e');
    }
    if (subnets.isEmpty) return;

    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 250);
    try {
      for (final subnet in subnets) {
        final futures = <Future<void>>[];
        for (var i = 1; i <= 254; i++) {
          final ip = '$subnet.$i';
          if (_liveHosts.contains('$ip:$InutilPlaybackSyncService._defaultPort')) continue;
          futures.add(_probePeer(ip, InutilPlaybackSyncService._defaultPort, client: client));
        }
        await Future.wait(futures);
      }
    } catch (e) {
      debugPrint('Inútil LAN: barrido de subred incompleto ($e)');
    } finally {
      client.close();
    }
  }

  void _pruneStalePeers() {
    final stale = _discoveredPeers.entries
        .where((entry) => !InutilPlaybackSyncService.isPeerOnline(entry.value))
        .map((entry) => entry.key)
        .toList();

    for (final id in stale) {
      _discoveredPeers.remove(id);
    }

    final paired = _autoPairedPeer;
    var dropped = false;
    if (paired != null && stale.contains(paired.deviceId)) {
      debugPrint('Inútil LAN: ${paired.deviceName} dejó de responder.');
      _autoPairedPeer = null;
      dropped = true;
      // El mismo equipo puede seguir vivo en la nube (está en otra red o su
      // firewall tapa el puerto): el mando no se queda huérfano, pasa a
      // comandarlo por Firestore.
      _maybeAutoPairFromCloud();
      if (_autoPairedPeer != null) {
        _notifySyncListeners();
        return;
      }
    } else if (paired != null &&
        paired.isCloudOnly &&
        !_cloudDevices.containsKey(paired.deviceId)) {
      debugPrint(
        'Inutix Connect: ${paired.deviceName} dejó de escribir su '
        'presencia en la nube.',
      );
      _autoPairedPeer = null;
      dropped = true;
    }

    // Sin un destino al que mandar los comandos, la sesión que mostrábamos del
    // equipo remoto ya no es accionable: el reproductor local vuelve a mandar
    // — pero solo después de la gracia de cesión, para que un mando silencioso
    // no pise con su snapshot congelado la sesión del altavoz que acaba de
    // perder de vista.
    if (dropped &&
        _currentRemoteSession != null &&
        _currentRemoteSession!.activeDeviceId != _auth.deviceId) {
      _markHandoffToPeer(
        deviceId: _currentRemoteSession!.activeDeviceId,
        deviceName: _currentRemoteSession!.activeDeviceName,
      );
      _currentRemoteSession = null;
    }
    // Sin cambios reales no hay que reconstruir el panel de dispositivos cada
    // tres segundos.
    if (!dropped && stale.isEmpty) return;
    _notifySyncListeners();
  }

  Future<void> _probePeer(String ip, int port, {HttpClient? client}) async {
    // Si es este mismo servidor en este mismo puerto, no sondearnos a nosotros mismos
    final isSelfPort = port == _currentLanPort;
    if (isSelfPort && (ip == '127.0.0.1' || ip == 'localhost')) return;

    final ownClient = client == null;
    final httpClient =
        client ??
        (HttpClient()..connectionTimeout = const Duration(milliseconds: 1200));
    try {
      final request = await httpClient.getUrl(
        Uri.parse('http://$ip:$port/api/ping'),
      );
      final response = await request.close().timeout(
        const Duration(milliseconds: 1500),
      );
      if (response.statusCode == 200) {
        final bodyStr = await utf8.decodeStream(response);
        final map = jsonDecode(bodyStr) as Map<String, dynamic>;
        final deviceId = map['deviceId'] as String? ?? '';

        // Ignorar si es este mismo dispositivo
        if (deviceId == _auth.deviceId || deviceId.isEmpty) return;

        final peer = LanDevicePeer(
          ip: ip,
          port: port,
          deviceId: deviceId,
          deviceName: map['deviceName'] as String? ?? 'Dispositivo Inútil',
          platform: map['platform'] as String? ?? 'generic',
          userEmail: map['userEmail'] as String? ?? '',
          uid: map['uid'] as String? ?? '',
          isHost: map['isHost'] as bool? ?? false,
          appVersion: map['appVersion'] as String? ?? '',
        );

        // AISLAMIENTO ESTRICTO DE CUENTAS: jamás registrar, mostrar ni sondear
        // dispositivos de otra cuenta aunque estén en el mismo Wi-Fi.
        final myEmail = _auth.currentUser?.email;
        final myUid = _auth.currentUser?.uid;
        final isSame = peer.isSameAccount(myEmail, myUid);
        if (!isSame) {
          _purgeMismatchedPeer(deviceId);
          return;
        }

        _discoveredPeers[deviceId] = peer;
        _liveHosts.add('$ip:$port');
        unawaited(_persistLiveHosts());

        // VINCULACIÓN AUTOMÁTICA SI ES LA MISMA CUENTA
        // Estabilidad: si ya estamos vinculados a un peer LAN vivo (especialmente
        // una PC/Laptop host o el altavoz activo), NO dejamos que un segundo
        // celular inactivo en la misma red secuestre `_autoPairedPeer`.
        final currentPaired = _autoPairedPeer;
        final currentStillOnline =
            currentPaired != null &&
            !currentPaired.isCloudOnly &&
            InutilPlaybackSyncService.isPeerOnline(currentPaired);
        final isActiveSpeakerPeer =
            _currentRemoteSession != null &&
            _currentRemoteSession!.activeDeviceId == peer.deviceId;
        final upgradesToHost =
            currentPaired != null && !currentPaired.isHost && peer.isHost;
        final shouldAdoptAutoPair =
            isSame &&
            (currentPaired == null ||
                currentPaired.isCloudOnly ||
                !currentStillOnline ||
                isActiveSpeakerPeer ||
                upgradesToHost);

        if (shouldAdoptAutoPair &&
            (currentPaired == null ||
                currentPaired.deviceId != peer.deviceId ||
                currentPaired.isCloudOnly)) {
          _autoPairedPeer = peer;
          debugPrint(
            'Inútil LAN: ¡Auto-vinculado con éxito con ${peer.deviceName} (${peer.ip}) por misma cuenta!',
          );
          _notifySyncListeners();
          // Arrastrar la sesión que ya está sonando en el peer para que el
          // mando remoto muestre desde el primer momento "Sonando en ...".
          unawaited(_fetchSessionFromPeer(peer));
        } else if (currentPaired?.deviceId == peer.deviceId) {
          _autoPairedPeer = peer;
        }

        _notifySyncListeners();
      }
    } catch (_) {
      // Endpoint no disponible o fuera de línea
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  /// Guarda la lista de hosts que respondieron para que la próxima sesión de la
  /// app se vincule al instante, sin esperar al barrido de la subred.
  Future<void> _persistLiveHosts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hosts = _liveHosts.take(12).toList();
      await prefs.setStringList(InutilPlaybackSyncService._knownHostsPrefKey, hosts);
    } catch (e) {
      debugPrint('InutilSync: no se pudieron persistir hosts LAN: $e');
    }
  }

  Future<void> _fetchSessionFromPeer(LanDevicePeer peer) async {
    if (!isSameAccountAsPeer(peer)) {
      _purgeMismatchedPeer(peer.deviceId);
      return;
    }
    final myUid = (_auth.currentUser?.uid ?? '').trim();
    final myEmail = (_auth.currentUser?.email ?? '').trim().toLowerCase();
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1200);
    try {
      final request = await client.getUrl(
        Uri.parse('${peer.httpBaseUrl}/api/session'),
      );
      if (myUid.isNotEmpty) request.headers.set('x-inutix-uid', myUid);
      if (myEmail.isNotEmpty) request.headers.set('x-inutix-email', myEmail);
      final response = await request.close().timeout(
        const Duration(milliseconds: 1500),
      );
      if (response.statusCode == HttpStatus.forbidden) {
        _purgeMismatchedPeer(peer.deviceId);
        return;
      }
      if (response.statusCode == 200) {
        final bodyStr = await utf8.decodeStream(response);
        final map = jsonDecode(bodyStr) as Map<String, dynamic>;
        final ownerUid = (map['ownerUid'] as String? ?? '').trim();
        final ownerEmail = (map['ownerEmail'] as String? ?? '').trim();
        if ((ownerUid.isNotEmpty || ownerEmail.isNotEmpty) &&
            !LanDevicePeer.isSameAccountIdentity(
              myUid: myUid,
              myEmail: myEmail,
              otherUid: ownerUid,
              otherEmail: ownerEmail,
            )) {
          _purgeMismatchedPeer(peer.deviceId);
          return;
        }
        final session = PlaybackSyncSession.fromJson(map);

        if (session.trackId.isNotEmpty) {
          // Nunca adoptar nuestro propio estado rebotado por un mando remoto:
          // el altavoz local es la única fuente de verdad de su reproducción y
          // aceptar el eco produce un bucle de ping-pong de posición/updatedAt.
          if (session.activeDeviceId == _auth.deviceId) {
            return;
          }
          if (InutilPlaybackSyncService.shouldIgnoreRemoteSessionForLocalAuthority(
            incoming: session,
            myDeviceId: _auth.deviceId,
            isCurrentDeviceActive: isCurrentDeviceActive,
            localIsPlaying: _currentLocalSession?.isPlaying ?? false,
            now: DateTime.now(),
            localTakeoverAt: _localTakeoverAt,
            localTakeoverGuardUntil: _localTakeoverGuardUntil,
          )) {
            return;
          }
          if (session.isPlaying) {
            _confirmRemoteHandover(session.trackId);
          }
          // Igual que con la nube: mientras esperamos que el altavoz estrene la
          // canción que le enviamos, su respuesta todavía puede describir la
          // anterior y pisaría la sesión optimista del mando.
          if (!_isAwaitingRemoteHandover(session)) {
            if (session.activeDeviceId != _auth.deviceId &&
                !_awaitingRemoteSpeaker &&
                !InutilPlaybackSyncService.declaredSpeakerIsLive(
                  session: session,
                  myDeviceId: _auth.deviceId,
                  liveDeviceIds: _liveSpeakerIds(),
                )) {
              // El par nos reenvía un altavoz que ya no existe (un mando que
              // responde con la sesión heredada): no lo adoptamos, y lo que
              // mostramos pasa a ser nuestra propia sesión, no la de un
              // fantasma.
              _currentRemoteSession = null;
            } else {
              final guarded = DateTime.now().isBefore(
                _optimisticControlGuardUntil,
              );
              final prev = _currentRemoteSession;
              if (guarded &&
                  prev != null &&
                  prev.trackId == session.trackId &&
                  prev.activeDeviceId == session.activeDeviceId) {
                _currentRemoteSession = session.copyWith(
                  positionMs: prev.estimatedPositionMs,
                  isPlaying: prev.isPlaying,
                  volume: prev.volume,
                  shuffleEnabled: prev.shuffleEnabled,
                  repeatMode: prev.repeatMode,
                  updatedAt: DateTime.now(),
                );
              } else {
                _currentRemoteSession = session;
              }
              if (session.activeDeviceId != _auth.deviceId) {
                _markHandoffToPeer(
                  deviceId: session.activeDeviceId,
                  deviceName: session.activeDeviceName,
                );
              }
            }
            _notifySyncListeners();
          }
        } else if (_currentRemoteSession != null &&
            _currentRemoteSession!.activeDeviceId == peer.deviceId &&
            (_currentLocalSession == null ||
                _handedOffDeviceId == peer.deviceId)) {
          // El peer ya no tiene nada cargado: el mando deja de mostrar sesión.
          // Antes esta rama estaba atada a que el mando no tuviera canción
          // local, y como su snapshot local queda congelado al ceder, nunca
          // llegaba a ejecutarse: el reproductor se quedaba "reproduciendo".
          _currentRemoteSession = null;
          _notifySyncListeners();
        }
      }
    } catch (e) {
      debugPrint(
        'InutilSync: error consultando sesión de ${peer.httpBaseUrl}: $e',
      );
    } finally {
      client.close();
    }
  }

  // ---------------------------------------------------------------------------
  // 2b. RELAY EN LA NUBE: PRESENCIA + COLA DE COMANDOS (FIRESTORE)
  // ---------------------------------------------------------------------------
  // Es lo que hace que «Conectar a un dispositivo» funcione como Spotify
  // Connect: sin abrir puertos, sin depender de la misma subred y aunque el
  // móvil vaya por datos. Cada equipo escribe su presencia en
  // `users/{uid}/devices/{deviceId}`; quien manda un comando escribe en
  // `users/{uid}/commands/{id}` y el destino lo ejecuta al leerlo. La red local
  // sigue siendo la vía rápida cuando ambos equipos comparten Wi-Fi.

  void _startCloudRelay() {
    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(InutilPlaybackSyncService.presenceInterval, (_) {
      unawaited(_publishPresence());
    });
    _cloudDevicesTimer?.cancel();
    _cloudDevicesTimer = Timer.periodic(InutilPlaybackSyncService.devicesPollInterval, (_) {
      unawaited(_pollCloudDevices());
    });
    unawaited(_publishPresence());
    unawaited(_pollCloudDevices());
    _scheduleCommandPoll();
  }

  /// Sondeo de la cola de comandos con cadencia adaptativa: lento mientras no
  /// hay nada en juego y rápido durante unos segundos después de mandar uno,
  /// para que el play/pause remoto conteste sin esperar al ciclo de 3 s.
  void _scheduleCommandPoll() {
    _cloudCommandsTimer?.cancel();
    final burst = DateTime.now().isBefore(_commandsBurstUntil);
    final targets = connectTargets;
    final hasCloudOnlyPeer = targets.any((peer) => peer.isCloudOnly);
    final hasAnyLanPeer = _discoveredPeers.values.any(InutilPlaybackSyncService.isPeerOnline);
    final interval = InutilPlaybackSyncService.cloudCommandPollInterval(
      burst: burst,
      hasCloudOnlyPeer: hasCloudOnlyPeer,
      hasAnyLanPeer: hasAnyLanPeer,
      hasAnyOnlinePeer: targets.isNotEmpty,
    );
    _cloudCommandsTimer = Timer(interval, () {
      unawaited(_pollCloudCommands().whenComplete(_scheduleCommandPoll));
    });
  }

  /// Escribe el heartbeat `users/{uid}/devices/{deviceId}` de este equipo.
  ///
  /// Con [online] en `false` se anuncia el apagado para que el resto de la casa
  /// deje de mostrarlo en la lista al instante. [force] salta el recorte de
  /// frecuencia y se usa cuando cambia algo que el usuario sí ve (pasa de
  /// «en pausa» a «sonando», por ejemplo).
  Future<void> _publishPresence({
    bool online = true,
    bool force = false,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;
    if (!online && _cloudBlocked) return;

    final now = DateTime.now();
    final sinceLastPush = now.millisecondsSinceEpoch - _lastPresencePushMs;
    if (online &&
        !force &&
        sinceLastPush <
            (InutilPlaybackSyncService.presenceInterval - const Duration(seconds: 3)).inMilliseconds) {
      return;
    }
    if (online) _lastPresencePushMs = now.millisecondsSinceEpoch;

    final local = _currentLocalSession;
    final remote = _currentRemoteSession;
    final isMe = isCurrentDeviceActive;
    final shown = isMe ? local : remote;

    try {
      final written = await _firestore.setDocument(
        'users/$uid/$InutilPlaybackSyncService.devicesCollection/${_auth.deviceId}',
        <String, dynamic>{
          'deviceId': _auth.deviceId,
          'name': _auth.deviceName,
          'platform': _auth.devicePlatform,
          'isHost': InutilPlaybackSyncService.isDesktopHost,
          'isOnline': online,
          'lastSeenMs': now.millisecondsSinceEpoch,
          'appVersion': AppConstants.appVersion,
          'lanIp': _localAddressCache ?? '',
          'lanPort': _currentLanPort,
          'activeDeviceId': isMe
              ? _auth.deviceId
              : (remote?.activeDeviceId ?? ''),
          'activeDeviceName': isMe
              ? _auth.deviceName
              : (remote?.activeDeviceName ?? ''),
          'isPlaying': shown?.isPlaying ?? false,
          'trackId': shown?.trackId ?? '',
          'title': shown?.title ?? '',
          'artist': shown?.artist ?? '',
          'updatedAt': now,
        },
      );
      if (written) {
        _cloudPollFailures = 0;
        _cloudPollBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
      } else {
        _noteCloudUnavailable();
      }
    } on FirestoreOperationException catch (error) {
      final capped = _noteCloudUnavailable();
      if (_cloudPollFailures == 1) {
        debugPrint(
          'Inutix Connect: no se pudo publicar la presencia ($error). '
          'Reintentando en $capped s.',
        );
      }
    } catch (_) {
      _noteCloudUnavailable();
    }
  }

  /// Lee `users/{uid}/devices` y mantiene la lista de equipos en línea de la
  /// cuenta, vengan o no de esta red local.
  Future<void> _pollCloudDevices() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;
    if (_cloudBlocked) return;

    try {
      final docs = await _firestore.listCollection(
        'users/$uid/$InutilPlaybackSyncService.devicesCollection',
      );
      _cloudPollFailures = 0;
      _cloudPollBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);

      final now = DateTime.now();
      final fresh = <String, LanDevicePeer>{};
      final ownerEmail = _auth.currentUser?.email ?? '';
      for (final doc in docs) {
        final peer = InutilPlaybackSyncService.peerFromCloudDoc(
          doc,
          myDeviceId: _auth.deviceId,
          now: now,
          ownerUid: uid,
          ownerEmail: ownerEmail,
        );
        if (peer == null) continue;
        fresh[peer.deviceId] = peer;

        // Aunque Android/routers descarten los broadcasts UDP, cada equipo
        // anuncia su IP LAN privada dentro de `users/{uid}/devices/{id}`.
        // Probamos esa IP en segundo plano: si están en el mismo Wi-Fi, el
        // enlace sube a LAN directa (<50 ms y 0 lecturas/escrituras Firebase).
        final existingLan = _discoveredPeers[peer.deviceId];
        if (!PlaybackNetworkPressure.instance.isMobileData &&
            (existingLan == null ||
                !InutilPlaybackSyncService.isPeerOnline(existingLan))) {
          final hint = InutilPlaybackSyncService.extractProbeableLanEndpoint(doc);
          if (hint != null) {
            unawaited(_probePeer(hint.ip, hint.port));
          }
        }
      }
      final hadNoPeersBefore = connectTargets.isEmpty;
      _cloudDevices
        ..clear()
        ..addAll(fresh);

      if (hadNoPeersBefore && fresh.isNotEmpty) {
        // Acaba de aparecer un segundo equipo en la cuenta: despertamos los
        // sondeos de sesión/comandos sin esperar el ciclo relajado de 30 s.
        _lastCloudSessionPoll = DateTime.fromMillisecondsSinceEpoch(0);
        _scheduleCommandPoll();
      }
      _maybeAutoPairFromCloud();
      _notifySyncListeners();
    } on FirestoreOperationException catch (error) {
      final capped = _noteCloudUnavailable();
      if (_cloudPollFailures == 1) {
        debugPrint(
          'Inutix Connect: no se pudo leer la lista de dispositivos '
          '($error). Reintentando en $capped s.',
        );
      }
    } catch (_) {
      _noteCloudUnavailable();
    }
  }

  /// Vincula el mando con el PC aunque no compartan red.
  void _maybeAutoPairFromCloud() {
    final current = _autoPairedPeer;
    if (current != null && (InutilPlaybackSyncService.isPeerOnline(current) || current.isOnlineNow)) {
      return;
    }
    final candidate = InutilPlaybackSyncService.pickAutoPairCandidate(connectTargets);
    if (candidate == null) return;
    _autoPairedPeer = candidate;
    debugPrint(
      'Inutix Connect: vinculado con ${candidate.deviceName} '
      '${candidate.isCloudOnly ? '(vía nube)' : '(red local)'}.',
    );
    _notifySyncListeners();
  }

  /// Sondea la cola `users/{uid}/commands` y ejecuta lo que vaya para este
  /// equipo. Tras cada comando enviado el sondeo se acelera unos segundos para
  /// que el play/pause remoto se note inmediato.
  Future<void> _pollCloudCommands() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;
    if (_cloudBlocked) return;

    final now = DateTime.now();
    try {
      final docs = await _firestore.listCollection(
        'users/$uid/$InutilPlaybackSyncService.commandsCollection',
        pageSize: 40,
      );
      _cloudPollFailures = 0;
      _cloudPollBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);

      final mine = <CloudCommand>[];
      for (final doc in docs) {
        final command = InutilPlaybackSyncService.cloudCommandFromDoc(
          doc,
          myDeviceId: _auth.deviceId,
          now: now,
        );
        if (command == null) continue;
        if (_processedCommandIds.contains(command.id)) continue;
        mine.add(command);
      }
      // Orden cronológico: si llegaron varias canciones, se tocan en orden.
      mine.sort((a, b) {
        final at = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bt = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return at.compareTo(bt);
      });

      for (final command in mine) {
        _rememberProcessedCommand(command.id);
        await _runCloudCommand(command);
      }

      await _cleanupCloudCommands(docs, now: now);
    } on FirestoreOperationException catch (error) {
      final capped = _noteCloudUnavailable();
      if (_cloudPollFailures == 1) {
        debugPrint(
          'Inutix Connect: no se pudo leer la cola de comandos '
          '($error). Reintentando en $capped s.',
        );
      }
    } catch (_) {
      _noteCloudUnavailable();
    }
  }

  /// Marca el comando como entregado y lo pasa al reproductor local.
  Future<void> _runCloudCommand(CloudCommand command) async {
    try {
      final uid = _auth.currentUser?.uid;
      if (uid != null && uid.isNotEmpty) {
        await _firestore.setDocument(
          'users/$uid/$InutilPlaybackSyncService.commandsCollection/${command.id}',
          {'deliveredAtMs': DateTime.now().millisecondsSinceEpoch},
        );
      }
    } catch (e) {
      // Si no se puede marcar, igual se ejecuta: a estas alturas mandó otro
      // equipo y el usuario espera que suene.
      debugPrint(
        'InutilSync: no se pudo marcar comando ${command.id} como entregado: $e',
      );
    }

    if (command.type.isEmpty || onRemoteCommandReceived == null) return;

    // La reproducción que arranca aquí viene de otro dispositivo: no debe
    // reenviarse de vuelta (evita el ping-pong móvil <-> PC).
    _routeSuppressedUntil = DateTime.now().add(InutilPlaybackSyncService._routeSuppression);
    unawaited(
      onRemoteCommandReceived!(
        command.type,
        InutilPlaybackSyncService.normalizeRemoteParam(command.param),
      ),
    );
  }

  /// Borra los comandos ya entregados y los caducados: la cola no crece y la
  /// lectura periódica se mantiene en una o dos documentos.
  Future<void> _cleanupCloudCommands(
    List<Map<String, dynamic>> docs, {
    required DateTime now,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || uid.isEmpty) return;

    for (final doc in docs) {
      final id = (doc['commandId'] ?? doc['docId'] ?? '').toString();
      if (id.isEmpty) continue;
      final delivered = InutilPlaybackSyncService._millisToDateTime(doc['deliveredAtMs']);
      final createdAt = InutilPlaybackSyncService._millisToDateTime(doc['createdAtMs']);
      final staleByAge =
          createdAt != null && now.difference(createdAt) > InutilPlaybackSyncService.commandTtl;
      if (delivered == null && !staleByAge) continue;
      try {
        await _firestore.deleteDocument('users/$uid/$InutilPlaybackSyncService.commandsCollection/$id');
      } catch (e) {
        debugPrint('InutilSync: no se pudo purgar comando $id: $e');
      }
    }
  }


  /// Backoff compartido del sondeo y de las escrituras de sesión.
  ///
  /// Cuando Firestore responde 403/5xx (proyecto mal configurado, reglas o
  /// credenciales) repetir la misma petición cada tres segundos sólo gasta
  /// batería y llena el log. Se duplica la espera hasta 60 s y se reutiliza
  /// para no escribir mientras la nube siga marcada como no disponible.
  /// Devuelve los segundos de espera aplicados.
  int _noteCloudUnavailable() {
    _cloudPollFailures = (_cloudPollFailures + 1).clamp(0, 8);
    final seconds = 3 * (1 << _cloudPollFailures);
    final capped = seconds > 60 ? 60 : seconds;
    _cloudPollBlockedUntil = DateTime.now().add(Duration(seconds: capped));
    return capped;
  }

  /// true mientras se sabe que la nube no responde: no hay que insistir.
  bool get _cloudBlocked => DateTime.now().isBefore(_cloudPollBlockedUntil);

  // 4. MÉTODOS DE COMPATIBILIDAD CON FIRESTORE Y LOCAL
  // ---------------------------------------------------------------------------
  Future<void> _pollPlaybackSession() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;

    // Backoff: sin credenciales válidas de proyecto Firestore cada sondeo
    // devuelve 403 y la app gastaría batería pidiendo cada 3 segundos.
    final now = DateTime.now();
    if (now.isBefore(_cloudPollBlockedUntil)) return;

    try {
      final doc = await _firestore.getDocument(
        'users/$uid/playback_session/current',
      );
      _cloudPollFailures = 0;
      _cloudPollBlockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
      if (doc != null) {
        final session = PlaybackSyncSession.fromJson(doc);
        // Si el documento en la nube habla de nosotros mismos y ya tenemos
        // sesión local viva, no dejamos que un snapshot viejo de Firestore pise
        // el estado real del altavoz.
        if (session.activeDeviceId == _auth.deviceId &&
            _currentLocalSession != null) {
          _clearHandoffAuthority();
          return;
        }
        if (InutilPlaybackSyncService.shouldIgnoreRemoteSessionForLocalAuthority(
          incoming: session,
          myDeviceId: _auth.deviceId,
          isCurrentDeviceActive: isCurrentDeviceActive,
          localIsPlaying: _currentLocalSession?.isPlaying ?? false,
          now: now,
          localTakeoverAt: _localTakeoverAt,
          localTakeoverGuardUntil: _localTakeoverGuardUntil,
        )) {
          return;
        }
        final stored = _currentRemoteSession;
        final fresher = InutilPlaybackSyncService.shouldAdoptDocument(stored: stored, doc: session);
        // La LAN es más rápida; el documento en la nube sólo gana si es al
        // menos igual de reciente, para no pisar el estado que acabamos de
        // leer del par. Tampoco gana mientras esperamos que confirme una
        // canción que le acabamos de transferir: aún hablaría de la anterior.
        final adopted = fresher && !_isAwaitingRemoteHandover(session);
        if (adopted) {
          final refresh =
              stored == null ||
              session.trackId != stored.trackId ||
              session.isPlaying != stored.isPlaying ||
              (session.updatedAt != null &&
                  stored.updatedAt != null &&
                  session.updatedAt!.isAfter(stored.updatedAt!));
          _currentRemoteSession = session;
          // Antes solo se adoptaba cuando cambió de canción: por eso la barra
          // del mando se quedaba quieta, la posición del altavoz nunca llegaba
          // hasta que empezaba otra pista.
          if (refresh) _notifySyncListeners();
        }

        // Mientras la nube siga nombrando a otro equipo como el que suena,
        // conservamos la autoridad de mando: un mando silencioso no debe
        // creerse altavoz solo porque su sondeo llegue lento o vacío.
        // Sólo adoptamos autoridad remota si la sesión se aceptó (no si fue
        // descartada por ser obsoleta o tras un takeover local).
        if (session.activeDeviceId == _auth.deviceId) {
          _clearHandoffAuthority();
        } else if (adopted &&
            InutilPlaybackSyncService.declaredSpeakerIsLive(
              session: session,
              myDeviceId: _auth.deviceId,
              liveDeviceIds: _liveSpeakerIds(),
            )) {
          _markHandoffToPeer(
            deviceId: session.activeDeviceId,
            deviceName: session.activeDeviceName,
          );
        } else if (!_awaitingRemoteSpeaker &&
            !InutilPlaybackSyncService.declaredSpeakerIsLive(
              session: session,
              myDeviceId: _auth.deviceId,
              liveDeviceIds: _liveSpeakerIds(),
            )) {
          // La nube nombra como altavoz a un equipo que ya no escribe
          // presencia: es un id fantasma y no hay nadie al otro lado. Soltamos
          // la sesión remota para que `visibleSession` devuelva la nuestra y
          // el audio local vuelva a andar; al ser otra vez el altavoz, la
          // próxima escritura de sesión reemplaza el id fantasma y el ciclo se
          // cierra solo, sin reiniciar la app.
          _currentRemoteSession = null;
          _notifySyncListeners();
        }

        if (session.activeDeviceId == _auth.deviceId) {
          if (session.pendingCommandId.isNotEmpty &&
              session.pendingCommandId != _lastProcessedCommandId &&
              !_processedCommandIds.contains(session.pendingCommandId) &&
              session.pendingCommandIssuerId != _auth.deviceId) {
            _lastProcessedCommandId = session.pendingCommandId;
            _rememberProcessedCommand(session.pendingCommandId);
            if (onRemoteCommandReceived != null) {
              await onRemoteCommandReceived!(
                session.pendingCommandType,
                InutilPlaybackSyncService.normalizeRemoteParam(session.pendingCommandParam),
              );
            }
          }
        }
      }
    } on FirestoreOperationException catch (error) {
      // 403/500: el proyecto o sus reglas no dejan leer. Subir el intervalo
      // de sondeo de 3 s a 60 s como máximo en lugar de castigar la red y la
      // batería con la misma petición cada tres segundos.
      final capped = _noteCloudUnavailable();
      if (_cloudPollFailures == 1) {
        debugPrint(
          'Inútil Sync: nube no disponible ($error). '
          'Reintentando en $capped s.',
        );
      }
    } catch (_) {
      _noteCloudUnavailable();
    }
  }

}

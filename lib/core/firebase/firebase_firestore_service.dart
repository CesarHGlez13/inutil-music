import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'firebase_auth_service.dart';
import 'firebase_config.dart';

/// Fallo al leer un documento de Firestore distinto de «no existe».
///
/// `toString()` se mantiene en una sola línea corta: los cuerpos de error de
/// Google son JSON de varias líneas y volcarlos completos inunda logcat cada
/// pocos segundos cuando el proyecto o sus reglas no permiten la lectura.
class FirestoreOperationException implements Exception {
  const FirestoreOperationException(this.path, this.statusCode, this.body);

  final String path;
  final int statusCode;
  final String body;

  @override
  String toString() =>
      'FirestoreOperationException($statusCode en $path): '
      '${InutilFirestoreService.briefErrorBody(body)}';
}

/// Servicio de Cloud Firestore multiplataforma mediante REST API optimizada.
class InutilFirestoreService {
  InutilFirestoreService._();
  static final InutilFirestoreService instance = InutilFirestoreService._();

  final InutilAuthService _auth = InutilAuthService.instance;

  HttpClient? _ioHttpClient;
  IOClient? _httpClient;

  /// Shared bounded keep-alive HTTP client so rapid track changes / sync ticks
  /// reuse 1–2 connections instead of opening dozens of cold TCP+TLS sockets
  /// that saturate cellular LTE uplinks and trigger carrier CGNAT SYN drops.
  http.Client get _client {
    final existing = _httpClient;
    if (existing != null) return existing;
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 2;
    _ioHttpClient = io;
    final created = IOClient(io);
    _httpClient = created;
    return created;
  }

  /// Drops zombie keep-alive sockets after a Wi-Fi <-> Mobile Data handoff.
  void resetHttpClient() {
    final staleIo = _ioHttpClient;
    final staleClient = _httpClient;
    _ioHttpClient = null;
    _httpClient = null;
    staleClient?.close();
    staleIo?.close(force: true);
  }

  // Passive NTP-style server clock calibration derived from Firestore REST
  // responses (microsecond `updateTime` on writes and HTTP `Date` header on
  // reads). Keeps Host and Guests on a single shared UTC timeline even when
  // individual phone clocks drift by several seconds.
  int _serverClockOffsetMs = 0;
  bool _hasServerClockSample = false;
  int _bestClockSampleRttMs = 1 << 30;

  /// Estimated offset (`serverUtcMs - localUtcMs`) in milliseconds.
  int get serverClockOffsetMs => _serverClockOffsetMs;

  /// Current UTC timestamp aligned to the shared Firestore/Inutix server clock.
  DateTime serverNow({DateTime? localNow}) {
    final base = localNow ?? DateTime.now();
    if (!_hasServerClockSample || _serverClockOffsetMs == 0) {
      return base;
    }
    return DateTime.fromMillisecondsSinceEpoch(
      base.millisecondsSinceEpoch + _serverClockOffsetMs,
      isUtc: base.isUtc,
    );
  }

  /// Incorporates a server timestamp observation measured over `[sentAtMs, receivedAtMs]`.
  /// Uses NTP midpoint estimation and prefers lower-RTT samples with smooth EMA
  /// damping so transient network jitter never causes sudden clock jumps.
  @visibleForTesting
  void observeServerTimestamp({
    required int serverUtcMs,
    required int sentAtMs,
    required int receivedAtMs,
    bool subSecondPrecision = false,
  }) {
    final rttMs = receivedAtMs - sentAtMs;
    if (rttMs < 0 || rttMs > 5000) return;
    // HTTP Date headers have 1-second resolution (truncated downward), so add
    // +500 ms to center the quantization error; Firestore `updateTime` already
    // has microsecond resolution.
    final centeredServerMs = subSecondPrecision ? serverUtcMs : serverUtcMs + 500;
    final localMidpointMs = sentAtMs + (rttMs ~/ 2);
    final rawOffsetMs = centeredServerMs - localMidpointMs;
    // Reject absurd offsets (> 24 h) caused by malformed headers.
    if (rawOffsetMs.abs() > 24 * 60 * 60 * 1000) return;

    if (!_hasServerClockSample) {
      _serverClockOffsetMs = rawOffsetMs;
      _hasServerClockSample = true;
      _bestClockSampleRttMs = rttMs;
      return;
    }

    // Prefer high-precision (`updateTime`) or tighter-RTT samples with faster
    // adaptation; damp noisier samples gently.
    if (subSecondPrecision || rttMs <= _bestClockSampleRttMs + 150) {
      if (rttMs < _bestClockSampleRttMs) {
        _bestClockSampleRttMs = rttMs;
      }
      final alpha = subSecondPrecision ? 0.55 : 0.35;
      _serverClockOffsetMs =
          (_serverClockOffsetMs * (1 - alpha) + rawOffsetMs * alpha).round();
    } else if ((rawOffsetMs - _serverClockOffsetMs).abs() > 1500) {
      // Device clock was manually changed or NTP-stepped on the OS.
      _serverClockOffsetMs =
          (_serverClockOffsetMs * 0.7 + rawOffsetMs * 0.3).round();
    }
  }

  @visibleForTesting
  void resetServerClockOffsetForTest() {
    _serverClockOffsetMs = 0;
    _hasServerClockSample = false;
    _bestClockSampleRttMs = 1 << 30;
  }

  void _recordServerClockFromResponse(
    http.Response response, {
    required int sentAtMs,
    required int receivedAtMs,
    Map<String, dynamic>? decodedBody,
  }) {
    // 0. Piggyback de época de licencia: detecta en <=60 s si el admin
    //    suspendió la cuenta, liberó dispositivos o actualizó vigencia.
    final epochHeader = response.headers['x-inutix-license-epoch'];
    if (epochHeader != null && epochHeader.isNotEmpty) {
      final serverEpoch = int.tryParse(epochHeader.trim());
      if (serverEpoch != null && serverEpoch > 0) {
        _auth.onServerLicenseEpochObserved(serverEpoch);
      }
    }
    // 1. On writes (PATCH), Firestore returns exact microsecond `updateTime`.
    final updateTimeRaw = decodedBody?['updateTime']?.toString();
    if (updateTimeRaw != null && updateTimeRaw.isNotEmpty) {
      final parsed = DateTime.tryParse(updateTimeRaw);
      if (parsed != null) {
        observeServerTimestamp(
          serverUtcMs: parsed.toUtc().millisecondsSinceEpoch,
          sentAtMs: sentAtMs,
          receivedAtMs: receivedAtMs,
          subSecondPrecision: true,
        );
        return;
      }
    }
    // 2. Fallback to standard HTTP `Date` header (present on all GET/PATCH).
    final dateHeader = response.headers['date'];
    if (dateHeader != null && dateHeader.isNotEmpty) {
      try {
        final parsed = HttpDate.parse(dateHeader);
        observeServerTimestamp(
          serverUtcMs: parsed.toUtc().millisecondsSinceEpoch,
          sentAtMs: sentAtMs,
          receivedAtMs: receivedAtMs,
          subSecondPrecision: false,
        );
      } catch (_) {}
    }
  }

  String? get _idToken => _auth.currentUser?.idToken;

  /// Reduce el cuerpo de un error de Google a una sola línea legible.
  static String briefErrorBody(String body) {
    final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.isEmpty) return 'sin respuesta';
    return flat.length <= 180 ? flat : '${flat.substring(0, 180)}…';
  }

  String? get _uid => _auth.currentUser?.uid;

  Map<String, String> _headers() {
    return {
      'Content-Type': 'application/json',
      if (!FirebaseConfig.useEmulator) 'X-Goog-Api-Key': FirebaseConfig.apiKey,
      if (_idToken != null && _idToken!.isNotEmpty)
        'Authorization': 'Bearer $_idToken',
    };
  }

  /// ¿El error es de conexión (el destino nunca respondió) o es una respuesta
  /// HTTP con código? Sólo los de conexión activan el reintento contra Google:
  /// un 403/429/500 sí llegó a un servidor y reintentarlo contra otro sería
  /// ciego (y en el caso del 429 de cuota, contraproducente).
  @visibleForTesting
  static bool isConnectionFailure(Object error) {
    if (error is TimeoutException) return true;
    if (error is SocketException) return true;
    if (error is HandshakeException) return true;
    if (error is TlsException) return true;
    if (error is http.ClientException) return true;
    final text = error.toString().toLowerCase();
    return text.contains('connection refused') ||
        text.contains('connection reset') ||
        text.contains('failed host lookup') ||
        text.contains('network is unreachable') ||
        text.contains('broken pipe') ||
        text.contains('network unreachable') ||
        text.contains('handshake') ||
        text.contains('certificate_verify_failed');
  }

  /// Manda una petición de Firestore con red de seguridad del relay del S7.
  ///
  /// Si [FirebaseConfig] tenía el relay por alcanzable y la petición muere por
  /// conexión (`Connection refused`, `SocketException`, `TimeoutException`),
  /// se marca como caído y se reintenta UNA sola vez: en cuanto
  /// `markRelayUnreachable()` corre, `firestoreBaseUrl` devuelve el endpoint de
  /// Google, así que el reintento va directo a la nube sin reiniciar la app y
  /// sin volver a tocar el relay en el resto de la sesión. Ésta es la parte de
  /// «y deja de tocarlo» del fallback: la sonda del arranque cubre al usuario
  /// que nunca estuvo en la LAN, y ésta cubre al `relay.py` que se cae a
  /// media sesión.
  ///
  /// Reintentar es seguro porque todo lo que este servicio manda es
  /// idempotente: los PATCH llevan `updateMask.fieldPaths`, los DELETE van por
  /// path, y un error de conexión significa que la petición nunca recibió
  /// respuesta. Un error con código HTTP se propaga tal cual.
  static bool _isTunnelUnavailableStatus(int statusCode) =>
      statusCode == 407 ||
      statusCode == 451 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 521 ||
      statusCode == 522 ||
      statusCode == 524 ||
      statusCode == 530;

  /// Detecta una página de bloqueo HTML inyectada por un proxy corporativo
  /// (Fortinet, Zscaler, Palo Alto, portal cautivo) cuando intercepta `*.inutix.com`
  /// con HTTP 403/401 en lugar de devolver JSON real del servidor.
  static bool _isCorporateProxyHtmlBlock(http.Response resp) {
    if (resp.statusCode != 403 && resp.statusCode != 401) return false;
    final trimmed = resp.body.trimLeft();
    return trimmed.startsWith('<!') ||
        trimmed.startsWith('<html') ||
        trimmed.startsWith('<HTML');
  }

  Future<http.Response> _sendWithRelayFallback({
    required String label,
    required Uri Function() urlBuilder,
    required Future<http.Response> Function(Uri url) send,
  }) async {
    final isNativeInutixToken = _idToken?.startsWith('inutix_') ?? false;
    for (var attempt = 0; attempt < 4; attempt++) {
      final lanWasUsable = FirebaseConfig.relayUsable;
      final cloudWasUsable = !lanWasUsable && FirebaseConfig.cloudRelayUsable;
      final backupWasUsable =
          !lanWasUsable && !cloudWasUsable && FirebaseConfig.backupRelayUsable;
      try {
        final resp = await send(urlBuilder());
        final blockedOrDown =
            _isTunnelUnavailableStatus(resp.statusCode) ||
            _isCorporateProxyHtmlBlock(resp);
        if (cloudWasUsable &&
            FirebaseConfig.backupRelayUsable &&
            blockedOrDown) {
          FirebaseConfig.markCloudRelayUnreachable();
          debugPrint(
            'Nodo principal inutix.com respondió HTTP ${resp.statusCode} en '
            '$label: conmutando a respaldo ${FirebaseConfig.backupRelayHost}.',
          );
          continue;
        }
        if (backupWasUsable && !isNativeInutixToken && blockedOrDown) {
          FirebaseConfig.markBackupRelayUnreachable();
          debugPrint(
            'Respaldo inutix.com bloqueado/caído (HTTP ${resp.statusCode}) en '
            '$label: conmutando a Google Firestore directo.',
          );
          continue;
        }
        return resp;
      } catch (error) {
        if (!isConnectionFailure(error)) rethrow;
        if (lanWasUsable) {
          FirebaseConfig.markRelayUnreachable();
          debugPrint(
            'Relay LAN del S7 sin respuesta en $label: '
            'reintentando en siguiente capa (${FirebaseConfig.dataTier.name}).',
          );
          continue;
        }
        if (cloudWasUsable && FirebaseConfig.backupRelayUsable) {
          FirebaseConfig.markCloudRelayUnreachable();
          debugPrint(
            'Nodo principal inutix.com sin respuesta en $label: '
            'conmutando a respaldo ${FirebaseConfig.backupRelayHost}.',
          );
          continue;
        }
        if (backupWasUsable && !isNativeInutixToken) {
          FirebaseConfig.markBackupRelayUnreachable();
          debugPrint(
            'Respaldo inutix.com sin respuesta en $label: '
            'conmutando a Google Firestore directo.',
          );
          continue;
        }
        rethrow;
      }
    }
    return await send(urlBuilder());
  }

  /// Misma ayuda, expuesta para pruebas (el binario de pruebas se compila sin
  /// `--dart-define=FB_RELAY_HOST`, así que `relayUsable` es `false` y sólo se
  /// puede ejercitar el camino de «sin relay: propaga la primera vez»).
  @visibleForTesting
  Future<http.Response> sendWithRelayFallbackForTest({
    required String label,
    required Uri Function() urlBuilder,
    required Future<http.Response> Function(Uri url) send,
  }) =>
      _sendWithRelayFallback(label: label, urlBuilder: urlBuilder, send: send);

  // ---------------------------------------------------------------------------
  // 1. SERIALIZACIÓN FIRESTORE REST (Dart Map <-> Firestore Value Formats)
  // ---------------------------------------------------------------------------
  Map<String, dynamic> _encodeFields(Map<String, dynamic> data) {
    final fields = <String, dynamic>{};
    for (final entry in data.entries) {
      fields[entry.key] = _encodeValue(entry.value);
    }
    return {'fields': fields};
  }

  Map<String, dynamic> _encodeValue(dynamic value) {
    if (value == null) {
      return {'nullValue': null};
    } else if (value is bool) {
      return {'booleanValue': value};
    } else if (value is int) {
      return {'integerValue': value.toString()};
    } else if (value is double) {
      return {'doubleValue': value};
    } else if (value is String) {
      return {'stringValue': value};
    } else if (value is DateTime) {
      return {'timestampValue': value.toUtc().toIso8601String()};
    } else if (value is List) {
      return {
        'arrayValue': {'values': value.map(_encodeValue).toList()},
      };
    } else if (value is Map<String, dynamic>) {
      final mapFields = <String, dynamic>{};
      for (final e in value.entries) {
        mapFields[e.key] = _encodeValue(e.value);
      }
      return {
        'mapValue': {'fields': mapFields},
      };
    }
    return {'stringValue': value.toString()};
  }

  Map<String, dynamic> _decodeDocument(Map<String, dynamic> doc) {
    final fields = doc['fields'] as Map<String, dynamic>?;
    if (fields == null) return {};
    final result = <String, dynamic>{};
    for (final entry in fields.entries) {
      result[entry.key] = _decodeValue(entry.value as Map<String, dynamic>);
    }
    return result;
  }

  dynamic _decodeValue(Map<String, dynamic> val) {
    if (val.containsKey('stringValue')) return val['stringValue'];
    if (val.containsKey('integerValue')) {
      return int.tryParse(val['integerValue']) ?? 0;
    }
    if (val.containsKey('doubleValue')) {
      return (val['doubleValue'] as num).toDouble();
    }
    if (val.containsKey('booleanValue')) return val['booleanValue'];
    if (val.containsKey('timestampValue')) {
      return DateTime.tryParse(val['timestampValue']);
    }
    if (val.containsKey('nullValue')) return null;
    if (val.containsKey('arrayValue')) {
      final values = val['arrayValue']['values'] as List?;
      if (values == null) return [];
      return values
          .map((e) => _decodeValue(e as Map<String, dynamic>))
          .toList();
    }
    if (val.containsKey('mapValue')) {
      final fields = val['mapValue']['fields'] as Map<String, dynamic>?;
      if (fields == null) return {};
      final res = <String, dynamic>{};
      for (final e in fields.entries) {
        res[e.key] = _decodeValue(e.value as Map<String, dynamic>);
      }
      return res;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 2. DOCUMENTOS Y COLECCIONES
  // ---------------------------------------------------------------------------

  /// Las colecciones de emparejamiento QR (`music_pairing/*`, `tv_pairing/*`)
  /// las crea un equipo SIN sesión iniciada (sin JWT de Firebase). Los relays
  /// (S7 y Cloudflare) exigen Bearer JWT en todas las rutas, así que estas
  /// rutas temporales (TTL 3 min) van directo a Google Firestore donde
  /// `firestore.rules` valida su esquema anónimo.
  @visibleForTesting
  static bool shouldBypassRelay(String path) {
    final normalized = path.trim().replaceFirst(RegExp(r'^/+'), '');
    return normalized.startsWith('music_pairing/') ||
        normalized == 'music_pairing' ||
        normalized.startsWith('tv_pairing/') ||
        normalized == 'tv_pairing' ||
        normalized.startsWith('listening_rooms/') ||
        normalized == 'listening_rooms';
  }

  static String _baseUrlForPath(String path) =>
      shouldBypassRelay(path) && !FirebaseConfig.isAuthoritativeInutixRelay
      ? FirebaseConfig.directFirestoreBaseUrl
      : FirebaseConfig.firestoreBaseUrl;

  Future<Map<String, dynamic>?> getDocument(String path) async {
    final sentAtMs = DateTime.now().millisecondsSinceEpoch;
    final response = await _sendWithRelayFallback(
      label: path,
      urlBuilder: () => Uri.parse('${_baseUrlForPath(path)}/$path'),
      send: (url) =>
          _client.get(url, headers: _headers()).timeout(const Duration(seconds: 8)),
    );
    final receivedAtMs = DateTime.now().millisecondsSinceEpoch;
    _recordServerClockFromResponse(
      response,
      sentAtMs: sentAtMs,
      receivedAtMs: receivedAtMs,
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      // Un 403/500 no es «el documento no existe»: es que el proyecto o las
      // reglas no dejan leer. Se propaga como excepción para que el sondeo
      // pueda aplicar backoff en vez de reintentar cada 3 segundos.
      throw FirestoreOperationException(
        path,
        response.statusCode,
        response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return _decodeDocument(json);
  }

  /// Lee un documento directamente contra Google Firestore sin pasar por
  /// relays/respaldo. Se usa como doble verificación antes de declarar que una
  /// cuenta ya no existe (404).
  Future<Map<String, dynamic>?> getDocumentDirect(String path) async {
    final token = _idToken;
    if (token != null && token.startsWith('inutix_')) {
      return null;
    }
    final url = Uri.parse('${FirebaseConfig.directFirestoreBaseUrl}/$path');
    final response = await _client
        .get(url, headers: _headers())
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw FirestoreOperationException(
        path,
        response.statusCode,
        response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return _decodeDocument(json);
  }

  /// Construye la URI de PATCH con `updateMask.fieldPaths` para actualizaciones
  /// parciales seguras (preservando `email`, `displayName`, `role`, etc.).
  @visibleForTesting
  static Uri buildPatchUri(
    String path,
    Iterable<String> fieldPaths, {
    bool merge = true,
  }) {
    final base = Uri.parse('${_baseUrlForPath(path)}/$path');
    if (!merge || fieldPaths.isEmpty) return base;
    return base.replace(
      queryParameters: {
        'updateMask.fieldPaths': fieldPaths.toList(growable: false),
      },
    );
  }

  Future<bool> setDocument(
    String path,
    Map<String, dynamic> data, {
    bool merge = true,
  }) async {
    final body = jsonEncode(_encodeFields(data));
    final sentAtMs = DateTime.now().millisecondsSinceEpoch;
    final response = await _sendWithRelayFallback(
      label: 'PATCH $path',
      urlBuilder: () => buildPatchUri(path, data.keys, merge: merge),
      send: (url) => _client
          .patch(url, headers: _headers(), body: body)
          .timeout(const Duration(seconds: 8)),
    );
    final receivedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (response.statusCode >= 200 && response.statusCode < 300) {
      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map<String, dynamic>) decoded = raw;
      } catch (_) {}
      _recordServerClockFromResponse(
        response,
        sentAtMs: sentAtMs,
        receivedAtMs: receivedAtMs,
        decodedBody: decoded,
      );
      return true;
    }
    debugPrint(
      'Firestore PATCH error ($path): '
      '${briefErrorBody(response.body)}',
    );
    return false;
  }

  Future<bool> deleteDocument(String path) async {
    final response = await _sendWithRelayFallback(
      label: 'DELETE $path',
      urlBuilder: () => Uri.parse('${_baseUrlForPath(path)}/$path'),
      send: (url) => _client
          .delete(url, headers: _headers())
          .timeout(const Duration(seconds: 8)),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  /// POST de JSON plano al endpoint de métricas del relay
  /// (`{BASE}/metrics/<uid>/daily`), el reporte diario de telemetría.
  ///
  /// JSON plano, NO la codificación `fields` de Firestore: es un endpoint
  /// propio de `relay.py`, no un documento, y por eso su respuesta es
  /// `{"ok": true, ...}`. Va por el canal de siempre: la misma resolución de
  /// endpoint por path (`_baseUrlForPath`, que respeta el tier del relay), los
  /// headers de siempre (mismo Bearer que ya se usa para escribir en Firestore)
  /// y el fallback de relay de `_sendWithRelayFallback`, que ya conmuta a la
  /// siguiente capa cuando el destino no responde. Reenviar el mismo total es
  /// seguro: el relay hace merge por columna.
  Future<http.Response> postJsonToRelay(String path, String jsonBody) {
    return _sendWithRelayFallback(
      label: 'POST $path',
      urlBuilder: () => Uri.parse('${_baseUrlForPath(path)}/$path'),
      send: (url) => _client
          .post(url, headers: _headers(), body: jsonBody)
          .timeout(const Duration(seconds: 8)),
    );
  }

  /// Lista los documentos de una colección/subcolección (`users/{uid}/devices`).
  ///
  /// Cada documento llega con sus campos decodificados y el id bajo [idField],
  /// que hace falta para borrarlo o actualizarlo después. Un 403/5xx se propaga
  /// como [FirestoreOperationException] para que el sondeo de dispositivos
  /// aplique el mismo backoff que la sesión en la nube en lugar de repetir la
  /// petición cada pocos segundos.
  Future<List<Map<String, dynamic>>> listCollection(
    String path, {
    int pageSize = 50,
    String idField = 'docId',
  }) async {
    final response = await _sendWithRelayFallback(
      label: 'LIST $path',
      urlBuilder: () => Uri.parse(
        '${FirebaseConfig.firestoreBaseUrl}/$path?pageSize=$pageSize',
      ),
      send: (url) => _client
          .get(url, headers: _headers())
          .timeout(const Duration(seconds: 5)),
    );
    if (response.statusCode == 404) return const [];
    if (response.statusCode != 200) {
      throw FirestoreOperationException(
        path,
        response.statusCode,
        response.body,
      );
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final docs = json['documents'] as List?;
    if (docs == null) return const [];
    final result = <Map<String, dynamic>>[];
    for (final doc in docs) {
      if (doc is! Map<String, dynamic>) continue;
      final fields = _decodeDocument(doc);
      final name = doc['name'] as String? ?? '';
      fields[idField] = name.split('/').last;
      result.add(fields);
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // 3. SINCRONIZACIÓN DE FAVORITOS
  // ---------------------------------------------------------------------------
  Future<void> syncFavoriteTrack({
    required String trackId,
    required String title,
    required String artist,
    required String? album,
    required String? thumbnailUrl,
    required bool isFavorite,
  }) async {
    final uid = _uid;
    if (uid == null) return;
    final path = 'users/$uid/favorites/$trackId';
    if (isFavorite) {
      await setDocument(path, {
        'trackId': trackId,
        'title': title,
        'artist': artist,
        'album': album ?? '',
        'thumbnailUrl': thumbnailUrl ?? '',
        'favoritedAt': DateTime.now(),
      });
    } else {
      await deleteDocument(path);
    }
  }

  // ---------------------------------------------------------------------------
  // 4. SINCRONIZACIÓN DE HISTORIAL
  // ---------------------------------------------------------------------------
  Future<void> recordHistory({
    required String trackId,
    required String title,
    required String artist,
    required String? album,
    required String? thumbnailUrl,
  }) async {
    final uid = _uid;
    if (uid == null) return;
    final path = 'users/$uid/history/$trackId';
    await setDocument(path, {
      'trackId': trackId,
      'title': title,
      'artist': artist,
      'album': album ?? '',
      'thumbnailUrl': thumbnailUrl ?? '',
      'playedAt': DateTime.now(),
    });
  }

  // ---------------------------------------------------------------------------
  // 5. GESTIÓN Y SINCRONIZACIÓN DE PERFILES DE USUARIOS (ADMINISTRACIÓN)
  // ---------------------------------------------------------------------------
  Future<bool> saveUserProfile(InutilUser user) async {
    final path = 'users/${user.uid}';
    return await setDocument(path, {
      'uid': user.uid,
      'email': user.email,
      'displayName': user.displayName,
      'role': user.role,
      'isActive': user.isActive,
      'accountExpiresAt': user.accountExpiresAt,
      'accountDurationDays': user.accountDurationDays,
      'lastLoginAt': DateTime.now(),
    });
  }

  Future<Map<String, dynamic>?> getUserProfile(String uid) async {
    return await getDocument('users/$uid');
  }

  Future<Map<String, dynamic>?> getUserProfileDirect(String uid) async {
    return await getDocumentDirect('users/$uid');
  }

  Future<bool> adminUpdateUser(String uid, Map<String, dynamic> updates) async {
    final path = 'users/$uid';
    return await setDocument(path, updates);
  }

  Future<List<Map<String, dynamic>>> getAllUsers() async {
    try {
      final response = await _sendWithRelayFallback(
        label: 'LIST users',
        urlBuilder: () =>
            Uri.parse('${FirebaseConfig.firestoreBaseUrl}/users?pageSize=100'),
        send: (url) => _client
            .get(url, headers: _headers())
            .timeout(const Duration(seconds: 4)),
      );
      if (response.statusCode != 200) {
        debugPrint('Firestore getAllUsers info: ${response.statusCode}');
        return [];
      }
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final docs = json['documents'] as List?;
      if (docs == null) return [];
      final result = <Map<String, dynamic>>[];
      for (final doc in docs) {
        if (doc is Map<String, dynamic>) {
          final fields = _decodeDocument(doc);
          final name = doc['name'] as String? ?? '';
          final docUid = name.split('/').last;
          if (!fields.containsKey('uid') || (fields['uid'] as String).isEmpty) {
            fields['uid'] = docUid;
          }
          result.add(fields);
        }
      }
      return result;
    } catch (e) {
      debugPrint('Firestore getAllUsers offline / fallback: $e');
      return [];
    }
  }
}

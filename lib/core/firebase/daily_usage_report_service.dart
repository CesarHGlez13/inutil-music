/// Reporte diario de telemetría de INUTIX MUSIC hacia el relay.
///
/// Contrato ya en producción y verificado (commit `8eddb17` de `inutil_relay`),
/// NO lo cambies:
///   `POST {BASE}/metrics/<uid>/daily`, donde `{BASE}` es el prefijo REST de
///   Firestore que la app YA usa (`.../databases/(default)/documents`).
///
/// El cuerpo es JSON plano con las claves de esta app (`musicMinutes`,
/// `musicPlays`, `musicOpens`, `musicPlaylists`, `musicFavorites` y
/// `source: "music"`), todas opcionales, y `day` en `YYYYMMDD`. Es el TOTAL
/// ACUMULADO del día calendario UTC, no un delta: el relay hace merge por
/// columna (el último valor del día gana), así que reenviar el mismo total es
/// idempotente y seguro.
///
/// Máximo 1 escritura por día por app. Se dispara en el momento de cierre que
/// ya existe — el `pushNow()` del respaldo en la nube, que `main.dart` llama al
/// pausar o salir — y nada más. No hay timers nuevos ni polls: el reintento
/// offline es el de la propia app, en el siguiente momento de cierre.
///
/// Todo lo decisivo es inyectable para poder probarlo sin levantar red.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/music/domain/entities/playlist.dart';
import '../../services/storage/local_database_service.dart';
import 'firebase_auth_service.dart';
import 'firebase_config.dart';
import 'firebase_firestore_service.dart';
import 'inutil_wrapped_service.dart';
import 'relay_tier_selector.dart';

/// Transporte HTTP inyectable: manda el JSON plano a la ruta del contrato
/// (`metrics/<uid>/daily`) y devuelve la respuesta. En producción es el cliente
/// REST de Firestore con su fallback de relay intacto; en las pruebas es un fake
/// sin red.
typedef DailyReportTransport =
    Future<http.Response> Function(String path, String jsonBody);

/// Contadores inyectables, leídos de la fuente real de cada número.
typedef DailyReportIntGetter = Future<int> Function();

/// Decisiones inyectables (gate de sesión).
typedef DailyReportBoolGetter = bool Function();

/// Lectura de los totales acumulados del día en el store de estadísticas.
typedef DailyReportDayTotals = Future<WrappedDayTotals> Function(String dayKey);

/// Tier de datos y host del endpoint resuelto, leídos del selector de tier.
typedef DailyReportTierGetter = RelayTier Function();
typedef DailyReportHostGetter = String Function();

/// Reloj inyectable para el día calendario UTC.
typedef DailyReportClock = DateTime Function();

/// Dependencias del reporte, todas opcionales: sin ellas usa las fuentes reales
/// de la app (`FirebaseConfig`, `InutilFirestoreService`,
/// `InutilWrappedService`, `InutilAuthService`). Las pruebas inyectan un fake
/// del layer HTTP, un uid sintáctico y un reloj fijo, así que ningún paso toca
/// la red ni la producción.
@immutable
class DailyUsageReportHooks {
  const DailyUsageReportHooks({
    this.currentUid,
    this.canSync,
    this.dataTier,
    this.endpointHost,
    this.dayTotals,
    this.playlistsCount,
    this.favoritesCount,
    this.transport,
    this.clock,
  });

  /// `null` = sin sesión iniciada: el reporte no se manda.
  final String? Function()? currentUid;

  /// Mismo gate que el resto de la app: autenticado, vigente y con token.
  final DailyReportBoolGetter? canSync;

  /// Tier de datos efectivo ahora mismo y host del endpoint resuelto.
  final DailyReportTierGetter? dataTier;
  final DailyReportHostGetter? endpointHost;

  /// Totales acumulados del día calendario UTC, leídos del mismo store que
  /// alimenta el Wrapped (`InutilWrappedService`).
  final DailyReportDayTotals? dayTotals;

  /// Playlists y favoritos del usuario, leídos de la base local.
  final DailyReportIntGetter? playlistsCount;
  final DailyReportIntGetter? favoritesCount;

  /// Capa HTTP.
  final DailyReportTransport? transport;

  /// Reloj del día calendario UTC.
  final DailyReportClock? clock;
}

/// Reporte diario de uso de INUTIX MUSIC: se dispara en el momento de cierre
/// que ya existe, y se repite cuando el total del día creció.
///
/// El marker de «ya reportado» se persiste en `SharedPreferences` porque el
/// umbral es por DÍA, no por sesión de la app. Antes se guardaba sólo
/// `<uid>|YYYYMMDD` — o sea UNA escritura por día — y todo lo escuchado después
/// del primer cierre se perdía para siempre: la consola mostraba 0.2 min cuando
/// la app tenía 3 min contados (Leilany) o 51.5 min cuando tenía 880.7 (Sergio),
/// medido en producción el 2026-11-28. Ahora el marker guarda el total enviado y
/// el momento del envío, y sólo se reescribe si el total es mayor y ya pasó
/// `_minGapBetweenReports`. Si la escritura falla por red, el marker no se toca y
/// el siguiente momento de cierre reintenta con el total acumulado a ese momento
/// — el relay hace merge por columna, así que reenviar es seguro.
class DailyUsageReportService {
  /// `[database]` es la base local: de ella salen los conteos de playlists y
  /// favoritos. `null` = sin fuente, y entonces esos dos números sólo los
  /// aportan las hooks de prueba.
  DailyUsageReportService({this.database, this.hooks});

  final LocalDatabaseService? database;

  @visibleForTesting
  final DailyUsageReportHooks? hooks;

  /// Clave de prefs del último reporte. El valor nuevo es
  /// `<uid>|YYYYMMDD|<minutos reportados>|<epochMillis>` (ver `_markerOf`): el
  /// umbral de reescritura es por cuenta, así que cambiar de cuenta no deja al
  /// usuario nuevo sin su reporte, y el total guardado es lo que permite decidir
  /// si hay total nuevo. Se sigue leyendo el formato viejo `<uid>|YYYYMMDD`.
  static const String reportedDayPrefKey = 'inutil_music_daily_report_day_v1';

  /// Clave de esta app en el contrato del relay.
  static const String source = 'music';

  String? get _uid =>
      hooks?.currentUid?.call() ?? InutilAuthService.instance.currentUser?.uid;

  bool get _canSync =>
      hooks?.canSync?.call() ??
      (InutilAuthService.instance.currentUser?.idToken.isNotEmpty == true &&
          InutilAuthService.instance.isAccessAllowed);

  /// Decisión pura: ¿el endpoint `metrics/<uid>/daily` existe en el destino al
  /// que la app está enrutando HOY?
  ///
  /// Sí en dos casos: el relay LAN del S7 (`relay.py`, que lo implementa) y los
  /// nodos nuestros de `inutix.com` — el S7 tras el túnel de Cloudflare y el
  /// nodo standby — que también son `relay.py`. En el Worker `*.workers.dev`
  /// no: ese nodo sólo conoce `metrics/<uid>/events`. Y en Google tampoco: ahí
  /// el prefijo REST es de documentos y no hay ruta de métricas que responder,
  /// así que por Google el reporte no se manda.
  @visibleForTesting
  static bool dailyRouteAvailable({
    required RelayTier tier,
    required String endpointHost,
  }) {
    final host = endpointHost.trim().toLowerCase();
    if (tier == RelayTier.lanRelay) return true;
    if (tier == RelayTier.cloudRelay || tier == RelayTier.backupRelay) {
      return host.endsWith('.inutix.com');
    }
    return false;
  }

  /// `YYYYMMDD` del día calendario UTC: la misma convención que traen los IDs
  /// de `metrics_daily` del relay.
  @visibleForTesting
  static String dayKeyOf(DateTime moment) {
    final utc = moment.toUtc();
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    return '${utc.year}$month$day';
  }

  /// Ruta del contrato a partir del uid: `metrics/<uid>/daily`, sobre el
  /// prefijo REST que la app ya usa para escribir en Firestore.
  @visibleForTesting
  static String pathFor(String uid) => 'metrics/$uid/daily';

  /// Cuerpo del reporte: el TOTAL ACUMULADO del día, no un delta. Las claves
  /// son exactamente las de esta app en el contrato y `source` es `music`. Las
  /// minutas se redondean a un decimal, la precisión con la que el relay las
  /// guarda (`ROUND(...,1)`).
  @visibleForTesting
  static Map<String, dynamic> buildBody({
    required String dayKey,
    required double minutes,
    required int plays,
    required int opens,
    required int playlists,
    required int favorites,
  }) {
    return <String, dynamic>{
      'musicMinutes': double.parse(minutes.toStringAsFixed(1)),
      'musicPlays': plays,
      'musicOpens': opens,
      'musicPlaylists': playlists,
      'musicFavorites': favorites,
      'source': source,
      'day': dayKey,
    };
  }

  /// Manda el reporte del día. Devuelve `true` sólo si la escritura llegó; en
  /// ese caso se guarda el total enviado, y el día se vuelve a reescribir cuando
  /// el total crece (ver `_parseMarker`).
  ///
  /// Devuelve `false` sin intentar nada cuando: no hay sesión, el tier de datos
  /// no tiene ruta por el relay (no se inventa una escritura nueva contra
  /// Google), el día no tiene ninguna actividad, o el total no creció desde el
  /// último reporte.
  Future<bool> reportNow() async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) return false;
    if (!_canSync) return false;

    final clock = hooks?.clock ?? DateTime.now;
    final dayKey = dayKeyOf(clock());

    final tier = hooks?.dataTier?.call() ?? FirebaseConfig.dataTier;
    final host =
        hooks?.endpointHost?.call() ??
        Uri.parse(FirebaseConfig.firestoreBaseUrl).host;
    if (!dailyRouteAvailable(tier: tier, endpointHost: host)) {
      return false;
    }

    final totals = await _dayTotals(dayKey);
    final playlists = await _playlistsCount();
    final favorites = await _favoritesCount();

    // Un día sin ninguna actividad no genera escritura: no hay total nuevo que
    // reportar y el relay ya lo sabe.
    if (totals.minutes <= 0 && totals.plays <= 0 && totals.opens <= 0) {
      return false;
    }

    final prefs = await SharedPreferences.getInstance();
    // Umbral de reescritura. El límite viejo era «una sola escritura por día» y
    // el marker sólo guardaba `<uid>|YYYYMMDD`, así que todo lo escuchado
    // después del primer cierre del día se perdía para siempre (medido en
    // producción, 2026-11-28: Leilany tenía 179 s = 3 min en `wrapped_2026` y el
    // nodo registraba 0.2 min; Sergio tenía 52 839 s = 880.7 min y el nodo
    // 51.5 min). Ahora el marker guarda el total enviado y su momento, y sólo se
    // reescribe si el total CRECIÓ: reenviar un total igual o MENOR sí perdería
    // información, porque `upsert_daily_usage` del relay reemplaza los campos
    // que le mandan.
    final last = _parseMarker(prefs.getString(reportedDayPrefKey), uid, dayKey);
    if (last != null) {
      final grew = totals.minutes > last.minutes ||
          totals.plays > last.plays ||
          totals.opens > last.opens;
      if (!grew) return false;
      if (clock().difference(last.postedAt) < _minGapBetweenReports) {
        // Creció, pero todavía no toca: el próximo cierre manda el acumulado.
        return false;
      }
    }

    final body = buildBody(
      dayKey: dayKey,
      minutes: totals.minutes,
      plays: totals.plays,
      opens: totals.opens,
      playlists: playlists,
      favorites: favorites,
    );

    final transport = hooks?.transport ?? _defaultTransport;
    final response = await transport(pathFor(uid), jsonEncode(body));
    if (response.statusCode != 200) {
      // No se marcó el día: el siguiente cierre lo reintenta con el total
      // acumulado a ese momento.
      return false;
    }
    // Se guarda el MISMO total que se envió (redondeado a un decimal, como el
    // cuerpo), junto con plays y opens: así el siguiente cierre puede comparar
    // y decidir si hubo actividad nueva.
    await prefs.setString(
      reportedDayPrefKey,
      _markerOf(
        uid,
        dayKey,
        body['musicMinutes'] as double,
        totals.plays,
        totals.opens,
        clock(),
      ),
    );
    return true;
  }

  /// Formato del marker de prefs:
  /// `<uid>|YYYYMMDD|<minutos>|<plays>|<opens>|<epochMillis>`.
  /// Se mantienen compatibles el formato viejo de 2 partes (`<uid>|YYYYMMDD`)
  /// y el intermedio de 4 partes (`<uid>|YYYYMMDD|<minutos>|<epochMillis>`).
  static String _markerOf(
    String uid,
    String dayKey,
    double minutes,
    int plays,
    int opens,
    DateTime postedAt,
  ) =>
      '$uid|$dayKey|${minutes.toStringAsFixed(1)}|$plays|$opens|'
      '${postedAt.toUtc().millisecondsSinceEpoch}';

  /// Lee el marker anterior. Devuelve `null` cuando es de otra cuenta, de otro
  /// día o está corrupto. Tolera el formato viejo `<uid>|YYYYMMDD` interpretán-
  /// dolo como «reportado una vez, total desconocido» (`minutes: -1`), que es
  /// justo lo que permite UNA reescritura tras actualizar la app: esa es la que
  /// corrige el día a medias que el usuario ya tenía marcado.
  static _LastReport? _parseMarker(
    String? raw,
    String uid,
    String dayKey,
  ) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('|');
    if (parts.length < 2 || parts[0] != uid || parts[1] != dayKey) return null;
    if (parts.length == 2) {
      return (minutes: -1, plays: -1, opens: -1, postedAt: DateTime.utc(2000));
    }
    if (parts.length == 4) {
      final minutes = double.tryParse(parts[2]);
      final millis = int.tryParse(parts[3]);
      if (minutes == null || millis == null) return null;
      return (
        minutes: minutes,
        plays: -1,
        opens: -1,
        postedAt: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
      );
    }
    if (parts.length != 6) return null;
    final minutes = double.tryParse(parts[2]);
    final plays = int.tryParse(parts[3]);
    final opens = int.tryParse(parts[4]);
    final millis = int.tryParse(parts[5]);
    if (minutes == null || plays == null || opens == null || millis == null) {
      return null;
    }
    return (
      minutes: minutes,
      plays: plays,
      opens: opens,
      postedAt: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
    );
  }

  /// Mínimo entre dos reportes del mismo día cuando el total creció. La app
  /// cierra/respalda con frecuencia, y sin este tope el cambio de umbral se
  /// convertiría en una escritura cada pocos minutos.
  static const Duration _minGapBetweenReports = Duration(minutes: 15);

  /// true si YA hay al menos un reporte de ese día en este equipo para la cuenta
  /// actual: el llamante puede saber si todavía hay algo pendiente. Con el marker
  /// nuevo (`<uid>|YYYYMMDD|<min>|<epoch>`) se compara por prefijo, y el formato
  /// viejo `<uid>|YYYYMMDD` también cuenta como reportado.
  Future<bool> isDayReported(String dayKey) async {
    final uid = _uid;
    if (uid == null || uid.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(reportedDayPrefKey);
    return raw != null &&
        (raw == '$uid|$dayKey' || raw.startsWith('$uid|$dayKey|'));
  }

  Future<WrappedDayTotals> _dayTotals(String dayKey) async {
    final hook = hooks?.dayTotals;
    if (hook != null) return hook(dayKey);
    return InutilWrappedService.instance.dayTotals(dayKey);
  }

  Future<int> _playlistsCount() async {
    final hook = hooks?.playlistsCount;
    if (hook != null) return hook();
    if (database == null) return 0;
    final playlists = await database!.getPlaylists();
    return playlists.where((p) => p.deletedAt == null).length;
  }

  Future<int> _favoritesCount() async {
    final hook = hooks?.favoritesCount;
    if (hook != null) return hook();
    if (database == null) return 0;
    final favorites = await database!.getCatalogPlaylist(Playlist.favoritesId);
    return favorites == null ? 0 : favorites.entries.length;
  }

  /// Capa HTTP real: el cliente REST de Firestore con su fallback de relay y
  /// sus headers de siempre. JSON plano, NO la codificación `fields` de
  /// Firestore: es un endpoint propio del relay, no un documento.
  Future<http.Response> _defaultTransport(String path, String jsonBody) =>
      InutilFirestoreService.instance.postJsonToRelay(path, jsonBody);
}

/// Último reporte del día tal como lo describe el marker de prefs. `minutes` es
/// el total que se envió (no un flag), así `reportNow` puede comparar contra el
/// acumulado actual y decidir si hay algo nuevo que mandar.
typedef _LastReport = ({
  double minutes,
  int plays,
  int opens,
  DateTime postedAt,
});

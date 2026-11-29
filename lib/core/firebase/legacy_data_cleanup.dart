import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'daily_usage_report_service.dart';
import 'firebase_auth_service.dart';
import 'inutil_wrapped_service.dart';

/// Limpieza ÚNICA (una vez por cuenta, en el primer arranque después del
/// update) de los datos locales que la versión anterior guardaba
/// **por dispositivo** y que ahora pueden chocar entre cuentas.
///
/// Por qué hace falta, medido en producción el 2026-11-28:
///
///  * El cubo anual del Wrapped vivía en `inutil_wrapped_stats_v1_<año>` —sin
///    `uid`—, o sea compartido por todas las cuentas del teléfono, y el empuje a
///    nube es un REPLACE sobre `users/<uid>/data/wrapped_<año>`. Cuatro cuentas
///    del mismo teléfono quedaron con el mismo `topTrack`, las mismas 120 pistas
///    (el tope de `prune()`) y `hourBuckets` idénticos a ±1 s.
///  * `_collectSettings` del respaldo copiaba TODAS las preferencias (salvo una
///    lista de exclusión), así que ese cubo compartido se respaldaba en la nube
///    de cada cuenta y `pullAndRestoreIfEmpty` lo restauraba al reinstalar o al
///    iniciar sesión: la contaminación también viajaba por ahí, no solo por la
///    memoria. Por eso esas claves entraron a la lista de excluidas.
///  * `inutil_music_daily_report_day_v1` y `inutil_wrapped_auto_shown_year_v1`
///    también eran por dispositivo, y los markers del reporte que escribió la
///    versión anterior no llevaban `uid`, así que entre cuentas son ambiguos.
///
/// Reglas, en el orden en que se aplican sobre la cuenta con la que se abre la
/// app después del update:
///
///  1. Cubo anual bajo la clave vieja: si el teléfono todavía no tiene NINGÚN
///     cubo procesado, se **adopta** (se renombra a la clave de esta cuenta).
///     Es el caso del teléfono de una sola cuenta: sus números son realmente
///     suyos y no se pierden. Si ya hubo otra cuenta antes, se **borra**: el cubo
///     compartido no se puede repartir, y cada cuenta lo reconstruye desde SU
///     propio documento de la nube (`pullYearFromCloud`, merge por máximo).
///  2. Marker del reporte diario: se borra. Costo: una reescritura limpia del
///     día por cuenta (hacia arriba), que es justo lo que se quiere.
///  3. «Año ya mostrado» del Wrapped: se borra, para que cada cuenta decida su
///     propio pop-up en vez de heredar el de la vecina.
///
/// Es idempotente: el progreso se guarda en [cleanupFlagKey] como la lista de
/// `uid` ya procesados, así una reinstalación no vuelve a borrar lo que ya se
/// repartió. Sin sesión no hace nada (y no marca nada): corre al iniciar sesión.
class InutilLegacyDataCleanup {
  InutilLegacyDataCleanup._();
  static final InutilLegacyDataCleanup instance = InutilLegacyDataCleanup._();

  /// Lista de `uid` ya procesados en ESTE dispositivo.
  static const String cleanupFlagKey = 'inutil_legacy_data_cleanup_v1';

  /// Clave vieja del cubo anual (`<prefijo><año>`, sin `uid`). El prefijo es el
  /// mismo que usa `InutilWrappedService`; las claves nuevas llevan `uid` en
  /// medio, así que basta con exigir 4 dígitos después del prefijo.
  static final RegExp legacyBucketKeyPattern =
      RegExp('^${InutilWrappedService.prefsPrefix}\\d{4}\$');

  /// Claves por dispositivo que se borran (ver clase).
  static const List<String> resetKeys = <String>[
    DailyUsageReportService.reportedDayPrefKey,
    InutilWrappedService.prefsShownYearKey,
  ];

  /// `uid` de la sesión actual, inyectable para las pruebas.
  String? _uid;
  @visibleForTesting
  set uidForTesting(String? uid) => _uid = uid;

  bool _running = false;

  /// Corre la limpieza. Devuelve un resumen (`cuenta`/`adoptadas`/`borradas`/
  /// `resets`) para el log y para las pruebas, o `null` cuando no había sesión o
  /// cuando esta cuenta ya estaba procesada.
  Future<Map<String, dynamic>?> runOnce({String? uid}) async {
    if (_running) return null;
    _running = true;
    try {
      final targetUid =
          uid ?? _uid ?? InutilAuthService.instance.currentUser?.uid ?? '';
      if (targetUid.isEmpty) return null;   // sin sesión: se corre al iniciar sesión
      final prefs = await SharedPreferences.getInstance();
      final done = List<String>.from(
        prefs.getStringList(cleanupFlagKey) ?? const <String>[],
      );
      if (done.contains(targetUid)) return null;

      final adopted = <String>[];
      final deleted = <String>[];
      final legacyKeys = prefs
          .getKeys()
          .where((k) => legacyBucketKeyPattern.hasMatch(k))
          .toList(growable: false)
        ..sort();
      // «Primera cuenta procesada» = la lista venía vacía: ese cubo compartido
      // es casi seguro suyo (teléfono de una sola cuenta) y se le deja.
      final primeraCuenta = done.isEmpty;
      for (final key in legacyKeys) {
        final year = key.substring(InutilWrappedService.prefsPrefix.length);
        final nueva = '${InutilWrappedService.prefsPrefix}${targetUid}_$year';
        final raw = prefs.getString(key);
        if (primeraCuenta && raw != null && raw.isNotEmpty) {
          await prefs.setString(nueva, raw);
          adopted.add(nueva);
        } else {
          deleted.add(key);
        }
        await prefs.remove(key);
      }

      final resets = <String>[];
      for (final key in resetKeys) {
        if (prefs.getKeys().contains(key)) {
          await prefs.remove(key);
          resets.add(key);
        }
      }

      done.add(targetUid);
      await prefs.setStringList(cleanupFlagKey, done);

      final resumen = <String, dynamic>{
        'cuenta': targetUid,
        'adoptadas': adopted,
        'borradas': deleted,
        'resets': resets,
      };
      if (adopted.isNotEmpty || deleted.isNotEmpty || resets.isNotEmpty) {
        debugPrint('LegacyDataCleanup: cuenta=$targetUid '
            'adoptadas=${adopted.length} borradas=${deleted.length} '
            'resets=${resets.length}');
      }
      return resumen;
    } catch (e) {
      // Una limpieza que falla no puede tumbar el arranque: la próxima apertura
      // del proceso lo intenta otra vez (la cuenta no quedó marcada).
      debugPrint('LegacyDataCleanup fallo: $e');
      return null;
    } finally {
      _running = false;
    }
  }
}

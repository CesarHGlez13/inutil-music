import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:inutil_music/core/firebase/daily_usage_report_service.dart';
import 'package:inutil_music/core/firebase/firebase_auth_service.dart';
import 'package:inutil_music/core/firebase/inutil_wrapped_service.dart';
import 'package:inutil_music/core/firebase/legacy_data_cleanup.dart';

/// Prueba de la limpieza única de datos de la versión anterior.
///
/// Motivo medido en producción el 2026-11-28: el cubo anual del Wrapped vivía en
/// `inutil_wrapped_stats_v1_<año>` —sin `uid`—, compartido por todas las cuentas
/// del teléfono, y `_collectSettings` del respaldo copiaba TODAS las
/// preferencias, así que el cubo contaminado también viajaba a la nube de cada
/// cuenta y volvía con el restore. Cuatro cuentas del mismo teléfono quedaron con
/// el mismo `topTrack`, 120 pistas (el tope de `prune()`) y `hourBuckets` iguales
/// a ±1 s.
///
/// Reglas probadas: la PRIMERA cuenta procesada se queda con el cubo (es el
/// teléfono de una sola cuenta: sus números son suyos), las siguientes lo pierden
/// porque no se puede repartir lo que ya estaba mezclado, y el marker del reporte
/// diario y el «año ya mostrado» se reinician para que cada cuenta decida por su
/// lado.
void main() {
  const legacyKey = 'inutil_wrapped_stats_v1_2026';
  const bucket = '{"year":2026,"totalSeconds":100,"totalPlays":2}';

  late SharedPreferences prefs;

  Future<void> setUpDevice({
    Map<String, Object> initial = const <String, Object>{},
  }) async {
    SharedPreferences.setMockInitialValues(initial);
    prefs = await SharedPreferences.getInstance();
  }

  setUp(() => setUpDevice());

  test('teléfono de una sola cuenta: el cubo viejo se adopta, no se pierde', () async {
    await setUpDevice(initial: <String, Object>{
      legacyKey: bucket,
      DailyUsageReportService.reportedDayPrefKey:
          'uid_a|20261128|1.5|1795000000000',
      InutilWrappedService.prefsShownYearKey: 2026,
    });

    final resumen =
        await InutilLegacyDataCleanup.instance.runOnce(uid: 'uid_a');

    expect(resumen, isNotNull);
    expect(
      resumen!['adoptadas'],
      contains('inutil_wrapped_stats_v1_uid_a_2026'),
    );
    expect(resumen['borradas'], isEmpty);
    expect(resumen['resets'], containsAll(<String>[
      DailyUsageReportService.reportedDayPrefKey,
      InutilWrappedService.prefsShownYearKey,
    ]));
    // El cubo sigue existiendo, solo que bajo la clave de su dueño.
    expect(prefs.getString('inutil_wrapped_stats_v1_uid_a_2026'), bucket);
    expect(prefs.getString(legacyKey), isNull);
    expect(prefs.getString(DailyUsageReportService.reportedDayPrefKey), isNull);
    expect(prefs.getInt(InutilWrappedService.prefsShownYearKey), isNull);
    expect(prefs.getStringList(InutilLegacyDataCleanup.cleanupFlagKey), ['uid_a']);
  });

  test('segunda cuenta del mismo teléfono: el cubo compartido se borra', () async {
    // El teléfono ya fue procesado por uid_a: lo que quede bajo la clave vieja
    // es lo que la app de la versión anterior compartía entre las dos cuentas.
    await setUpDevice(initial: <String, Object>{
      legacyKey: bucket,
      InutilLegacyDataCleanup.cleanupFlagKey: <String>['uid_a'],
    });

    final resumen =
        await InutilLegacyDataCleanup.instance.runOnce(uid: 'uid_b');

    expect(resumen, isNotNull);
    expect(resumen!['adoptadas'], isEmpty);
    expect(resumen['borradas'], contains(legacyKey));
    expect(prefs.getString(legacyKey), isNull);
    // La bandera quedó con las dos cuentas: es el registro por dispositivo.
    expect(prefs.getStringList(InutilLegacyDataCleanup.cleanupFlagKey),
        <String>['uid_a', 'uid_b']);
  });

  test('idempotente: la misma cuenta no se procesa dos veces', () async {
    await setUpDevice(initial: <String, Object>{legacyKey: bucket});

    final primera =
        await InutilLegacyDataCleanup.instance.runOnce(uid: 'uid_a');
    expect(primera, isNotNull);
    expect(primera!['adoptadas'], isNotEmpty);

    final segunda =
        await InutilLegacyDataCleanup.instance.runOnce(uid: 'uid_a');
    expect(segunda, isNull, reason: 'ya estaba procesada: no debe tocar nada');
    // Lo adoptado en la primera pasada sigue intacto.
    expect(prefs.getString('inutil_wrapped_stats_v1_uid_a_2026'), bucket);
  });

  test('sin sesión no borra nada y no marca la cuenta', () async {
    await setUpDevice(initial: <String, Object>{legacyKey: bucket});

    expect(await InutilLegacyDataCleanup.instance.runOnce(), isNull);
    // El cubo viejo sigue ahí: la limpieza corre al iniciar sesión.
    expect(prefs.getString(legacyKey), bucket);
    expect(prefs.getStringList(InutilLegacyDataCleanup.cleanupFlagKey), isNull);
  });

  test('un teléfono limpio no toca datos pero deja la bandera sentada', () async {
    final resumen =
        await InutilLegacyDataCleanup.instance.runOnce(uid: 'uid_a');
    expect(resumen, isNotNull);
    expect(resumen!['adoptadas'], isEmpty);
    expect(resumen['borradas'], isEmpty);
    expect(resumen['resets'], isEmpty);
    // La bandera sí: es lo que evita que la limpieza vuelva a correr.
    expect(prefs.getStringList(InutilLegacyDataCleanup.cleanupFlagKey), ['uid_a']);
  });

  test('el JSON adoptado se puede leer: la limpieza no rompe el cubo', () async {
    await setUpDevice(initial: <String, Object>{legacyKey: bucket});
    await InutilLegacyDataCleanup.instance.runOnce(uid: 'uid_a');

    final raw = prefs.getString('inutil_wrapped_stats_v1_uid_a_2026');
    expect(raw, isNotNull);
    final mapa = (jsonDecode(raw!) as Map).cast<String, dynamic>();
    expect(mapa['totalSeconds'], 100);
    expect(mapa['totalPlays'], 2);
  });

  test(
    'runOnce() sin argumento usa el uid activo de InutilAuthService (arranque en frío)',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      FlutterSecureStorage.setMockInitialValues(<String, String>{});
      InutilAuthService.testSkipOnlineValidation = true;
      await setUpDevice(initial: <String, Object>{
        legacyKey: bucket,
        'inutil_music_auth_user_v3': jsonEncode(<String, dynamic>{
          'uid': 'uid_cold_start',
          'email': 'cold@test.local',
          'displayName': 'Cold',
          'role': 'user',
          'status': 'active',
          'isActive': true,
          'accountExpiresAt': DateTime.now()
              .add(const Duration(days: 30))
              .toIso8601String(),
        }),
        'inutil_music_auth_session_v3': jsonEncode(<String, dynamic>{
          'uid': 'uid_cold_start',
          'email': 'cold@test.local',
          'idToken': 'tok',
          'refreshToken': 'ref',
        }),
      });
      await InutilAuthService.instance.initialize();
      try {
        final resumen = await InutilLegacyDataCleanup.instance.runOnce();
        expect(resumen, isNotNull);
        expect(resumen!['cuenta'], 'uid_cold_start');
        expect(
          resumen['adoptadas'],
          contains('inutil_wrapped_stats_v1_uid_cold_start_2026'),
        );
        expect(prefs.getString(legacyKey), isNull);
        expect(
          prefs.getString('inutil_wrapped_stats_v1_uid_cold_start_2026'),
          bucket,
        );
      } finally {
        await InutilAuthService.instance.signOut();
      }
    },
  );
}

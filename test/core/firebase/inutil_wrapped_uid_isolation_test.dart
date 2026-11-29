import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:inutil_music/core/firebase/inutil_wrapped_service.dart';

/// Motor del Wrapped con reloj fijo: las pruebas no pueden depender de la hora
/// de la máquina (el cubo se clavea por año).
DateTime _clock = DateTime.utc(2026, 11, 28, 18, 0, 0);

Map<String, dynamic> _stored(SharedPreferences prefs, String key) {
  final raw = prefs.getString(key);
  expect(raw, isNotNull, reason: 'falta el cubo en la clave $key');
  return (jsonDecode(raw!) as Map).cast<String, dynamic>();
}

int _opensOf(Map<String, dynamic> bucket, String dayKey) {
  final counters = (bucket['dailyCounters'] as List).cast<Map<String, dynamic>>();
  final day = counters.firstWhere((c) => c['day'] == dayKey);
  return (day['opens'] as num).toInt();
}

/// Prueba del aislamiento POR CUENTA del almacenamiento local del Wrapped.
///
/// Bug medido el 2026-11-28: la clave local era `inutil_wrapped_stats_v1_<año>`
/// —sin uid— y `SharedPreferences` es por DISPOSITIVO, así que las cuentas que
/// comparten teléfono compartían también el cubo anual. Como
/// `syncCurrentYearToCloud` hace un REPLACE (`setDocument`) sobre
/// `users/<uid>/data/wrapped_<año>`, la cuenta que abría la app después le
/// escribía en SU documento lo que había escuchado la otra. En Google quedaron
/// cuatro cuentas con `dailyCounters`, `topTrack` y `hourBuckets` idénticos
/// (`g_1025640657…`, `R5Le1MWILROd…`, `g_1030637029…`, `6Y4Hr8LTc9VZ…`), y de ahí
/// salen los totales inflados que ve la consola. El arreglo tiene dos partes: la
/// clave lleva el uid, y `onAccountSwitch()` tira el cubo en memoria (y cancela
/// los timers pendientes) cuando cambia la cuenta.
void main() {
  late InutilWrappedService service;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _clock = DateTime.utc(2026, 11, 28, 18, 0, 0);
    service = InutilWrappedService.instance;
    service.clockForTesting = () => _clock;
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() {
    service.uidForTesting = null;
    service.clockForTesting = null;
  });

  test('el cubo local se clavea con el uid, cuenta por cuenta', () async {
    service.uidForTesting = 'uid_a';
    await service.onAccountSwitch();      // parte sin cubo en memoria
    service.noteAppBackgrounded();
    service.recordAppOpen();              // apertura 1 de A
    await service.persistNow();

    service.uidForTesting = 'uid_b';
    await service.onAccountSwitch();      // el enganche: descarta el cubo de A
    service.noteAppBackgrounded();
    service.recordAppOpen();              // apertura 1 de B, solo suya
    await service.persistNow();

    expect(prefs.getKeys(), contains('inutil_wrapped_stats_v1_uid_a_2026'));
    expect(prefs.getKeys(), contains('inutil_wrapped_stats_v1_uid_b_2026'));
    // Cada quien con lo suyo: sin `onAccountSwitch` el cubo de A habría viajado
    // hasta la clave de B y aquí B mostraría 2 aperturas.
    expect(_opensOf(_stored(prefs, 'inutil_wrapped_stats_v1_uid_a_2026'), '20261128'), 1);
    expect(_opensOf(_stored(prefs, 'inutil_wrapped_stats_v1_uid_b_2026'), '20261128'), 1);
  });

  test('un teléfono con una sola cuenta no pierde su año: migra desde la clave vieja',
      () async {
    SharedPreferences.setMockInitialValues({
      'inutil_wrapped_stats_v1_2026': jsonEncode({
        'year': 2026,
        'dailyCounters': [
          {'day': '20261128', 'seconds': 0, 'plays': 0, 'opens': 1},
        ],
      }),
    });
    prefs = await SharedPreferences.getInstance();

    service.uidForTesting = 'uid_a';
    await service.onAccountSwitch();
    service.noteAppBackgrounded();
    service.recordAppOpen();              // la apertura de ESTA sesión
    await service.persistNow();

    // 1 de la clave vieja + 1 de esta sesión: la migración leyó la clave vieja y
    // el escrito ya quedó bajo la clave con uid.
    expect(prefs.getKeys(), contains('inutil_wrapped_stats_v1_uid_a_2026'));
    expect(_opensOf(_stored(prefs, 'inutil_wrapped_stats_v1_uid_a_2026'), '20261128'), 2);
  });

  test('sin sesión la clave sigue siendo la vieja (no se rompe lo instalado)', () async {
    service.uidForTesting = null;
    await service.onAccountSwitch();
    service.noteAppBackgrounded();
    service.recordAppOpen();
    await service.persistNow();

    expect(prefs.getKeys(), contains('inutil_wrapped_stats_v1_2026'));
    expect(_opensOf(_stored(prefs, 'inutil_wrapped_stats_v1_2026'), '20261128'), 1);
  });
}

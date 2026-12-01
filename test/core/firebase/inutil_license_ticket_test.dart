import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inutil_music/core/firebase/inutil_license_ticket_service.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';

({pc.ECPrivateKey priv, String pubHex}) _generateTestP256KeyPair() {
  final rnd = pc.FortunaRandom();
  final seed = Uint8List.fromList(
    List<int>.generate(32, (i) => (i * 37 + 11) & 0xFF),
  );
  rnd.seed(pc.KeyParameter(seed));
  final gen = pc.ECKeyGenerator()
    ..init(
      pc.ParametersWithRandom(
        pc.ECKeyGeneratorParameters(pc.ECCurve_secp256r1()),
        rnd,
      ),
    );
  final pair = gen.generateKeyPair();
  final priv = pair.privateKey;
  final pub = pair.publicKey;
  final pubBytes = pub.Q!.getEncoded(false);
  final pubHex = pubBytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return (priv: priv, pubHex: pubHex);
}

Uint8List _bigIntTo32Bytes(BigInt value) {
  final out = Uint8List(32);
  var v = value;
  for (var i = 31; i >= 0; i--) {
    out[i] = (v & BigInt.from(0xff)).toInt();
    v = v >> 8;
  }
  return out;
}

String _signTicket(Map<String, Object?> payload, pc.ECPrivateKey priv) {
  final payloadB64 = base64Url
      .encode(utf8.encode(jsonEncode(payload)))
      .replaceAll('=', '');
  final signer = pc.ECDSASigner(pc.SHA256Digest(), pc.HMac(pc.SHA256Digest(), 64));
  signer.init(true, pc.PrivateKeyParameter<pc.ECPrivateKey>(priv));
  final sig = signer.generateSignature(
    Uint8List.fromList(ascii.encode(payloadB64)),
  ) as pc.ECSignature;
  final rawSig = Uint8List(64)
    ..setRange(0, 32, _bigIntTo32Bytes(sig.r))
    ..setRange(32, 64, _bigIntTo32Bytes(sig.s));
  final sigB64 = base64Url.encode(rawSig).replaceAll('=', '');
  return '$payloadB64.$sigB64';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ({pc.ECPrivateKey priv, String pubHex}) keys;
  const officialCert =
      '64279ecd07b29f38429f0a49b1a521b9ad7f465c92be644a58e4525265b13676';
  const tamperedCert =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    keys = _generateTestP256KeyPair();
  });

  test('Compiled production k1 public key is pinned and active', () {
    const k1 = InutixLicenseTicketService.compiledPublicKeyK1Hex;
    expect(k1.length, 130);
    expect(k1.startsWith('04'), isTrue);
    expect(InutixLicenseTicketService.instance.isStrictEnforcementActive, isTrue);
  });

  test('ES256 verifier accepts authentic ticket and rejects tampered payload', () {
    final now = DateTime.utc(2026, 11, 27, 4, 0);
    final payload = <String, Object?>{
      'v': 1,
      'kid': 'k1',
      'uid': 'u_valid',
      'role': 'user',
      'status': 'active',
      'deviceId': 'dev_1',
      'platform': 'android',
      'apkCertSha256': officialCert,
      'iatMs': now.millisecondsSinceEpoch,
      'expMs': now.add(const Duration(hours: 24)).millisecondsSinceEpoch,
      'offlineExpMs': now.add(const Duration(hours: 72)).millisecondsSinceEpoch,
      'allowStreaming': true,
      'allowDownloads': true,
      'profileVersions': {'visionOS': '1.05'},
    };
    final ticket = _signTicket(payload, keys.priv);

    InutixLicenseTicketPayload? verified;
    expect(
      InutixEs256Verifier.verifyTicket(
        ticket: ticket,
        pinnedPublicKeysHex: {'k1': keys.pubHex},
        onVerified: (p) => verified = p,
      ),
      isTrue,
    );
    expect(verified?.uid, 'u_valid');
    expect(verified?.profileVersions['visionOS'], '1.05');

    // Tamper payload (change status/exp) while keeping original signature -> MUST FAIL.
    final tamperedPayload = Map<String, Object?>.of(payload)
      ..['expMs'] = now.add(const Duration(days: 365)).millisecondsSinceEpoch;
    final tamperedB64 = base64Url
        .encode(utf8.encode(jsonEncode(tamperedPayload)))
        .replaceAll('=', '');
    final origSig = ticket.split('.')[1];
    expect(
      InutixEs256Verifier.verifyTicket(
        ticket: '$tamperedB64.$origSig',
        pinnedPublicKeysHex: {'k1': keys.pubHex},
      ),
      isFalse,
    );
  });

  test('Ticket enforces uid, deviceId, APK cert, online/offline windows, and anti-clock-rollback', () async {
    var clockNow = DateTime.utc(2026, 11, 27, 4, 0);
    final ticket = _signTicket({
      'v': 1,
      'kid': 'k1',
      'uid': 'u_1',
      'role': 'user',
      'status': 'active',
      'deviceId': 'dev_phone_1',
      'platform': 'android',
      'apkCertSha256': officialCert,
      'iatMs': clockNow.millisecondsSinceEpoch,
      'expMs': clockNow.add(const Duration(hours: 24)).millisecondsSinceEpoch,
      'offlineExpMs':
          clockNow.add(const Duration(hours: 72)).millisecondsSinceEpoch,
      'allowStreaming': true,
      'allowDownloads': true,
    }, keys.priv);

    final mockClient = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'ok': true,
          'keyId': 'k1',
          'serverNowMs': clockNow.millisecondsSinceEpoch,
          'ticket': ticket,
        }),
        200,
      );
    });

    final service = InutixLicenseTicketService(
      httpClient: mockClient,
      integrityLoader: () async => const InutixAppIntegrityInfo(
        packageName: 'com.inutilmusic.app',
        apkCertSha256: officialCert,
      ),
      clock: () => clockNow,
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    final res = await service.refreshFromServer(
      idToken: 'tok_123',
      uid: 'u_1',
      deviceId: 'dev_phone_1',
      appVersion: '2.6.0+6400',
    );
    expect(res.status, LicenseTicketRefreshStatus.ok);
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_1', deviceId: 'dev_phone_1'),
      isTrue,
    );
    // Wrong user, wrong phone, or repackaged APK certificate -> REJECTED!
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_other', deviceId: 'dev_phone_1'),
      isFalse,
    );
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_1', deviceId: 'dev_phone_2'),
      isFalse,
    );
    expect(
      service.isOnlineStreamingAuthorized(
        uid: 'u_1',
        deviceId: 'dev_phone_1',
        apkCertSha256Override: tamperedCert,
      ),
      isFalse,
    );

    // 30h later: online expired, offline grace (72h) still valid!
    clockNow = clockNow.add(const Duration(hours: 30));
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_1', deviceId: 'dev_phone_1'),
      isFalse,
    );
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_1', deviceId: 'dev_phone_1'),
      isTrue,
    );

    // 80h later: both online and offline expired.
    clockNow = clockNow.add(const Duration(hours: 50));
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_1', deviceId: 'dev_phone_1'),
      isFalse,
    );

    // Clock rollback attack (wind clock back 2 days before serverNowMs) -> REJECTED!
    clockNow = DateTime.utc(2026, 11, 25, 0, 0);
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_1', deviceId: 'dev_phone_1'),
      isFalse,
    );
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_1', deviceId: 'dev_phone_1'),
      isFalse,
    );
  });

  test('Server 403 revokes previously cached ticket immediately', () async {
    final clockNow = DateTime.utc(2026, 11, 27, 4, 0);
    final ticket = _signTicket({
      'v': 1,
      'kid': 'k1',
      'uid': 'u_rev',
      'role': 'user',
      'status': 'active',
      'deviceId': 'dev_1',
      'platform': 'android',
      'apkCertSha256': officialCert,
      'iatMs': clockNow.millisecondsSinceEpoch,
      'expMs': clockNow.add(const Duration(hours: 24)).millisecondsSinceEpoch,
      'offlineExpMs':
          clockNow.add(const Duration(hours: 72)).millisecondsSinceEpoch,
      'allowStreaming': true,
      'allowDownloads': true,
    }, keys.priv);

    var shouldBlock = false;
    final mockClient = MockClient((req) async {
      if (shouldBlock) {
        return http.Response(
          jsonEncode({
            'ok': false,
            'code': 'LICENSE_BLOCKED',
            'message': 'Cuenta suspendida por el administrador.',
          }),
          403,
        );
      }
      return http.Response(
        jsonEncode({
          'ok': true,
          'keyId': 'k1',
          'serverNowMs': clockNow.millisecondsSinceEpoch,
          'ticket': ticket,
        }),
        200,
      );
    });

    final service = InutixLicenseTicketService(
      httpClient: mockClient,
      integrityLoader: () async => const InutixAppIntegrityInfo(
        packageName: 'com.inutilmusic.app',
        apkCertSha256: officialCert,
      ),
      clock: () => clockNow,
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    await service.refreshFromServer(
      idToken: 'tok',
      uid: 'u_rev',
      deviceId: 'dev_1',
      appVersion: '2.6.0+6400',
    );
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_rev', deviceId: 'dev_1'),
      isTrue,
    );

    // Admin blocks account -> server returns 403 -> local ticket wiped immediately!
    shouldBlock = true;
    final res = await service.refreshFromServer(
      idToken: 'tok',
      uid: 'u_rev',
      deviceId: 'dev_1',
      appVersion: '2.6.0+6400',
      force: true,
    );
    expect(res.status, LicenseTicketRefreshStatus.rejectedByServer);
    expect(res.rejectionCode, 'LICENSE_BLOCKED');
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_rev', deviceId: 'dev_1'),
      isFalse,
    );
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_rev', deviceId: 'dev_1'),
      isFalse,
    );
    // Keep lint happy if Random unused.
    expect(Random(1).nextInt(10), greaterThanOrEqualTo(0));
  });

  test('getIntegrityInfo retries once on empty result and never caches empty', () async {
    var calls = 0;
    final service = InutixLicenseTicketService(
      integrityRetryDelay: const Duration(milliseconds: 5),
      integrityLoader: () async {
        calls++;
        // First 2 calls fail (cold-start AudioServiceActivity race): must NOT cache!
        if (calls <= 2) return InutixAppIntegrityInfo.empty;
        return const InutixAppIntegrityInfo(
          packageName: 'com.inutilmusic.app',
          apkCertSha256: officialCert,
        );
      },
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    // First call tries once + retries once -> both empty -> returns empty WITHOUT caching.
    final first = await service.getIntegrityInfo();
    expect(calls, 2);
    expect(first.hasCertificate, isFalse);

    // Next call queries loader again (proves empty was never cached) and caches valid cert.
    final second = await service.getIntegrityInfo();
    expect(calls, 3);
    expect(second.packageName, 'com.inutilmusic.app');
    expect(second.apkCertSha256, officialCert);

    // Subsequent calls hit cache without invoking loader again.
    final third = await service.getIntegrityInfo();
    expect(calls, 3);
    expect(third.apkCertSha256, officialCert);
  });

  test('getIntegrityInfo succeeds on first retry when plugin attaches after 300ms race', () async {
    var calls = 0;
    final service = InutixLicenseTicketService(
      integrityRetryDelay: const Duration(milliseconds: 5),
      integrityLoader: () async {
        calls++;
        if (calls == 1) return InutixAppIntegrityInfo.empty;
        return const InutixAppIntegrityInfo(
          packageName: 'com.inutilmusic.app',
          apkCertSha256: officialCert,
        );
      },
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    final info = await service.getIntegrityInfo();
    expect(calls, 2);
    expect(info.packageName, 'com.inutilmusic.app');
    expect(info.hasCertificate, isTrue);
  });

  test('Transient 403 rejection clears cleanly when server returns 200 ok on retry', () async {
    final clockNow = DateTime.utc(2026, 11, 27, 6, 0);
    final ticket = _signTicket({
      'v': 1,
      'kid': 'k1',
      'uid': 'u_sergio',
      'role': 'user',
      'status': 'active',
      'deviceId': 'dev_s24',
      'platform': 'android',
      'apkCertSha256': officialCert,
      'iatMs': clockNow.millisecondsSinceEpoch,
      'expMs': clockNow.add(const Duration(hours: 24)).millisecondsSinceEpoch,
      'offlineExpMs':
          clockNow.add(const Duration(hours: 72)).millisecondsSinceEpoch,
      'allowStreaming': true,
      'allowDownloads': true,
    }, keys.priv);

    var rejectOnce = true;
    final service = InutixLicenseTicketService(
      httpClient: MockClient((req) async {
        if (rejectOnce) {
          rejectOnce = false;
          return http.Response(
            jsonEncode({
              'ok': false,
              'code': 'UNOFFICIAL_APP',
              'message': 'Versión no oficial de la aplicación.',
            }),
            403,
          );
        }
        return http.Response(
          jsonEncode({
            'ok': true,
            'keyId': 'k1',
            'serverNowMs': clockNow.millisecondsSinceEpoch,
            'ticket': ticket,
          }),
          200,
        );
      }),
      integrityLoader: () async => const InutixAppIntegrityInfo(
        packageName: 'com.inutilmusic.app',
        apkCertSha256: officialCert,
      ),
      clock: () => clockNow,
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    final first = await service.refreshFromServer(
      idToken: 'tok',
      uid: 'u_sergio',
      deviceId: 'dev_s24',
      appVersion: '2.6.1+6401',
      force: true,
    );
    expect(first.status, LicenseTicketRefreshStatus.rejectedByServer);
    expect(service.hasServerRejection, isTrue);

    final second = await service.refreshFromServer(
      idToken: 'tok',
      uid: 'u_sergio',
      deviceId: 'dev_s24',
      appVersion: '2.6.1+6401',
      force: true,
    );
    expect(second.status, LicenseTicketRefreshStatus.ok);
    expect(service.hasServerRejection, isFalse);
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_sergio', deviceId: 'dev_s24'),
      isTrue,
    );
  });

  test('Endpoint sin desplegar (404): la reproducción no se bloquea y la revocación explícita sí aplica', () async {
    final clockNow = DateTime.utc(2026, 11, 30, 12, 0);
    var blockByServer = false;
    final service = InutixLicenseTicketService(
      httpClient: MockClient((req) async {
        if (blockByServer) {
          return http.Response(
            jsonEncode({
              'ok': false,
              'code': 'LICENSE_BLOCKED',
              'message': 'Cuenta suspendida por el administrador.',
            }),
            403,
          );
        }
        return http.Response(
          jsonEncode({
            'error': {'message': 'fuera de alcance', 'status': 404},
          }),
          404,
        );
      }),
      integrityLoader: () async => const InutixAppIntegrityInfo(
        packageName: 'com.inutilmusic.app',
        apkCertSha256: officialCert,
      ),
      clock: () => clockNow,
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    final res = await service.refreshFromServer(
      idToken: 'tok',
      uid: 'u_corp',
      deviceId: 'dev_corp',
      appVersion: '2.6.3+8403',
    );
    expect(res.status, LicenseTicketRefreshStatus.endpointUnavailable);
    expect(service.endpointLiveConfirmed, isFalse);
    // Sin pase firmado y con el endpoint sin confirmar: gracia intacta.
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_corp', deviceId: 'dev_corp'),
      isTrue,
    );
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_corp', deviceId: 'dev_corp'),
      isTrue,
    );

    // Si el servidor revoca explícitamente, eso sí bloquea aunque el endpoint
    // todavía no esté confirmado como vivo.
    blockByServer = true;
    final rev = await service.refreshFromServer(
      idToken: 'tok',
      uid: 'u_corp',
      deviceId: 'dev_corp',
      appVersion: '2.6.3+8403',
      force: true,
    );
    expect(rev.status, LicenseTicketRefreshStatus.rejectedByServer);
    expect(service.endpointLiveConfirmed, isTrue);
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_corp', deviceId: 'dev_corp'),
      isFalse,
    );
  });

  test('Primario caído por red: se reintenta contra el respaldo de borde', () async {
    final clockNow = DateTime.utc(2026, 11, 30, 12, 0);
    final ticket = _signTicket({
      'v': 1,
      'kid': 'k1',
      'uid': 'u_corp2',
      'role': 'user',
      'status': 'active',
      'deviceId': 'dev_corp2',
      'platform': 'android',
      'apkCertSha256': officialCert,
      'iatMs': clockNow.millisecondsSinceEpoch,
      'expMs': clockNow.add(const Duration(hours: 24)).millisecondsSinceEpoch,
      'offlineExpMs':
          clockNow.add(const Duration(hours: 72)).millisecondsSinceEpoch,
      'allowStreaming': true,
      'allowDownloads': true,
    }, keys.priv);

    final calls = <String>[];
    final service = InutixLicenseTicketService(
      httpClient: MockClient((req) async {
        calls.add(req.url.toString());
        if (req.url.toString().contains('api.inutix.com')) {
          throw Exception('red corporativa corta la ruta');
        }
        return http.Response(
          jsonEncode({
            'ok': true,
            'keyId': 'k1',
            'serverNowMs': clockNow.millisecondsSinceEpoch,
            'ticket': ticket,
          }),
          200,
        );
      }),
      integrityLoader: () async => const InutixAppIntegrityInfo(
        packageName: 'com.inutilmusic.app',
        apkCertSha256: officialCert,
      ),
      clock: () => clockNow,
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    final res = await service.refreshFromServer(
      idToken:
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1X2NvcnAyIn0.zPn7TqYkVcJmHoAsBxRuWsDfLgNuKcTaWbXdEeRvZqM',
      uid: 'u_corp2',
      deviceId: 'dev_corp2',
      appVersion: '2.6.3+8403',
    );
    expect(calls.length, 2);
    expect(res.status, LicenseTicketRefreshStatus.ok);
    expect(service.endpointLiveConfirmed, isTrue);
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_corp2', deviceId: 'dev_corp2'),
      isTrue,
    );
  });

  test('Sesión nativa con primario cortado por la red: no se reintenta en el '
      'respaldo y la gracia queda intacta', () async {
    final clockNow = DateTime.utc(2026, 11, 30, 12, 0);
    final calls = <String>[];
    final service = InutixLicenseTicketService(
      httpClient: MockClient((req) async {
        calls.add(req.url.toString());
        if (req.url.toString().contains('api.inutix.com')) {
          throw Exception('red corporativa corta la ruta');
        }
        // Medido el 30-nov contra backup.inutix.com con un `inutix_ses_*` real:
        // responde 401 porque el worker no puede resolver sesiones nativas (su
        // D1 no tiene tabla `sessions` y reenvía esas sesiones al primario).
        return http.Response(
          jsonEncode({
            'ok': false,
            'code': 'UNAUTHORIZED',
            'message': 'Autenticación requerida.',
          }),
          401,
        );
      }),
      integrityLoader: () async => const InutixAppIntegrityInfo(
        packageName: 'com.inutilmusic.app',
        apkCertSha256: officialCert,
      ),
      clock: () => clockNow,
      pinnedPublicKeysHex: {'k1': keys.pubHex},
    );

    final res = await service.refreshFromServer(
      idToken: 'inutix_ses_c0ff4cb1a700528dad55e1f007e2cb88c351dfe694c9b305',
      uid: 'u_corp3',
      deviceId: 'dev_corp3',
      appVersion: '2.6.3+8403',
    );
    expect(calls.length, 1);
    expect(res.status, LicenseTicketRefreshStatus.networkError);
    expect(service.endpointLiveConfirmed, isFalse);
    expect(
      service.isOfflinePlaybackAuthorized(uid: 'u_corp3', deviceId: 'dev_corp3'),
      isTrue,
    );
    expect(
      service.isOnlineStreamingAuthorized(uid: 'u_corp3', deviceId: 'dev_corp3'),
      isTrue,
    );
  });

  test(
    'Proxy corporativo que devuelve HTML 403 no revoca el pase local ni bloquea reproducción',
    () async {
      final clockNow = DateTime.utc(2026, 12, 1, 12, 0);
      final ticket = _signTicket({
        'v': 1,
        'kid': 'k1',
        'uid': 'u_proxy',
        'role': 'admin',
        'status': 'active',
        'deviceId': 'dev_proxy',
        'platform': 'android',
        'apkCertSha256': officialCert,
        'iatMs': clockNow.millisecondsSinceEpoch,
        'expMs': clockNow.add(const Duration(hours: 24)).millisecondsSinceEpoch,
        'offlineExpMs': clockNow
            .add(const Duration(hours: 72))
            .millisecondsSinceEpoch,
        'allowStreaming': true,
        'allowDownloads': true,
      }, keys.priv);

      var proxyBlocked = false;
      final service = InutixLicenseTicketService(
        httpClient: MockClient((req) async {
          if (proxyBlocked) {
            return http.Response(
              '<!DOCTYPE html><html><body>Access Denied by Corporate Firewall</body></html>',
              403,
              headers: {'content-type': 'text/html'},
            );
          }
          return http.Response(
            jsonEncode({
              'ok': true,
              'keyId': 'k1',
              'serverNowMs': clockNow.millisecondsSinceEpoch,
              'ticket': ticket,
            }),
            200,
          );
        }),
        integrityLoader: () async => const InutixAppIntegrityInfo(
          packageName: 'com.inutilmusic.app',
          apkCertSha256: officialCert,
        ),
        clock: () => clockNow,
        pinnedPublicKeysHex: {'k1': keys.pubHex},
      );

      final first = await service.refreshFromServer(
        idToken: 'inutix_ses_ok',
        uid: 'u_proxy',
        deviceId: 'dev_proxy',
        appVersion: '2.6.4-beta.2',
      );
      expect(first.status, LicenseTicketRefreshStatus.ok);

      proxyBlocked = true;
      final blocked = await service.refreshFromServer(
        idToken: 'inutix_ses_ok',
        uid: 'u_proxy',
        deviceId: 'dev_proxy',
        appVersion: '2.6.4-beta.2',
        force: true,
      );
      expect(blocked.status, LicenseTicketRefreshStatus.networkError);
      expect(service.hasServerRejection, isFalse);
      expect(
        service.isOfflinePlaybackAuthorized(
          uid: 'u_proxy',
          deviceId: 'dev_proxy',
        ),
        isTrue,
      );
      expect(
        service.isOnlineStreamingAuthorized(
          uid: 'u_proxy',
          deviceId: 'dev_proxy',
        ),
        isTrue,
      );
    },
  );
}

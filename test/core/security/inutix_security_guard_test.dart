import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inutil_music/core/firebase/firebase_auth_service.dart';
import 'package:inutil_music/core/security/inutix_pinned_http_client.dart';
import 'package:inutil_music/core/security/inutix_security_guard.dart';

void main() {
  const officialPkg = 'com.inutilmusic.app';
  const officialCert =
      '64279ecd07b29f38429f0a49b1a521b9ad7f465c92be644a58e4525265b13676';
  const repackagedCert =
      'deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef';

  Map<String, dynamic> buildNativeReply({
    required String nonce,
    String pkg = officialPkg,
    String cert = officialCert,
    bool isDebugBuild = false,
    bool isDebuggable = false,
    bool debuggerAttached = false,
    bool hookDetected = false,
    bool isTampered = false,
    String? overrideProof,
  }) {
    final proof =
        overrideProof ??
        InutixSecurityGuard.computeExpectedProof(
          nonce: nonce,
          packageName: pkg,
          apkCertSha256: cert,
          isTampered: isTampered,
        );
    return <String, dynamic>{
      'packageName': pkg,
      'apkCertSha256': cert,
      'isDebugBuild': isDebugBuild,
      'isDebuggable': isDebuggable,
      'debuggerAttached': debuggerAttached,
      'hookDetected': hookDetected,
      'isTampered': isTampered,
      'challengeProof': proof,
    };
  }

  group('InutixSecurityGuard', () {
    test('accepts authentic official release APK with valid challenge proof', () async {
      final guard = InutixSecurityGuard(
        enforceReleaseIntegrity: true,
        bypassInFlutterTest: false,
        nativeChannelCaller: (nonce) async => buildNativeReply(nonce: nonce),
      );

      final verdict = await guard.refreshIntegrityCheck(force: true);
      expect(verdict.checked, isTrue);
      expect(verdict.isTampered, isFalse);
      expect(verdict.challengeVerified, isTrue);
      expect(verdict.tamperReasons, isEmpty);
      expect(guard.isAppTampered, isFalse);
      expect(guard.verifyGateAccess(), isTrue);
    });

    test('detects re-signed / repackaged APK and blocks all checkpoints', () async {
      final guard = InutixSecurityGuard(
        enforceReleaseIntegrity: true,
        bypassInFlutterTest: false,
        nativeChannelCaller: (nonce) async => buildNativeReply(
          nonce: nonce,
          cert: repackagedCert,
          isTampered: true,
        ),
      );

      final verdict = await guard.refreshIntegrityCheck(force: true);
      expect(verdict.isTampered, isTrue);
      expect(verdict.tamperReasons, contains('SIGNATURE_MISMATCH'));
      expect(guard.isAppTampered, isTrue);
      expect(guard.verifyGateAccess(), isFalse);
      expect(guard.verifyPlaybackAccess(online: true), isFalse);
      expect(guard.verifyPlaybackAccess(online: false), isFalse);
      expect(guard.verifyStreamResolutionAccess(), isFalse);
      expect(guard.verifyDownloadAccess(), isFalse);
      expect(guard.verifyCatalogAccess(), isFalse);
      expect(guard.verifyVaultAccess(), isFalse);
      expect(guard.verifyCloudSyncAccess(), isFalse);
    });

    test('rejects naive Frida/MethodChannel spoofing with invalid challenge proof', () async {
      final guard = InutixSecurityGuard(
        enforceReleaseIntegrity: true,
        bypassInFlutterTest: false,
        nativeChannelCaller: (nonce) async => buildNativeReply(
          nonce: nonce,
          overrideProof: '0' * 64,
        ),
      );

      final verdict = await guard.refreshIntegrityCheck(force: true);
      expect(verdict.isTampered, isTrue);
      expect(verdict.challengeVerified, isFalse);
      expect(verdict.tamperReasons, contains('CHALLENGE_PROOF_INVALID'));
      expect(guard.verifyGateAccess(), isFalse);
    });

    test('detects debuggable release manifest, active debugger, and Frida/Xposed hooks', () async {
      final guard = InutixSecurityGuard(
        enforceReleaseIntegrity: true,
        bypassInFlutterTest: false,
        nativeChannelCaller: (nonce) async => buildNativeReply(
          nonce: nonce,
          isDebuggable: true,
          debuggerAttached: true,
          hookDetected: true,
          isTampered: true,
        ),
      );

      final verdict = await guard.refreshIntegrityCheck(force: true);
      expect(verdict.isTampered, isTrue);
      expect(
        verdict.tamperReasons,
        containsAll(<String>[
          'DEBUGGABLE_RELEASE',
          'DEBUGGER_ATTACHED',
          'HOOK_FRAMEWORK',
        ]),
      );
    });
  });

  group('InutixPinnedHttpClient & Auth hardening', () {
    test('blocks cleartext HTTP downgrade on protected inutix.com hosts', () async {
      final client = InutixPinnedHttpClient(
        inner: MockClient((_) async => http.Response('ok', 200)),
      );
      expect(
        () => client.get(Uri.parse('http://api.inutix.com/v1/music/license-ticket')),
        throwsA(isA<HandshakeException>()),
      );
      final okRes = await client.get(
        Uri.parse('https://api.inutix.com/v1/music/license-ticket'),
      );
      expect(okRes.statusCode, 200);
    });

    test('hashed bootstrap admin check matches founder identities and offlineGrace is 24h', () {
      expect(
        InutilAuthService.isBootstrapAdminEmail('cesar@inutilmusic.com'),
        isTrue,
      );
      expect(
        InutilAuthService.isBootstrapAdminEmail('HUMBERTOGLEZ96@GMAIL.COM'),
        isTrue,
      );
      expect(
        InutilAuthService.isBootstrapAdminEmail('cesarmaster133@gmail.com'),
        isTrue,
      );
      expect(
        InutilAuthService.isBootstrapAdminEmail('attacker@evil.com'),
        isFalse,
      );
      expect(InutilAuthService.offlineGrace, const Duration(hours: 24));
    });
  });
}

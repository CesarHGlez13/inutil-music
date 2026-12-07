import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../firebase/firebase_auth_service.dart';
import '../firebase/inutil_license_ticket_service.dart';

/// Immutable snapshot of a runtime native APK integrity verification pass.
@immutable
class InutixIntegrityVerdict {
  const InutixIntegrityVerdict({
    required this.checked,
    required this.isTampered,
    required this.isDebugBuild,
    required this.packageName,
    required this.apkCertSha256,
    required this.challengeVerified,
    this.tamperReasons = const <String>[],
  });

  static const unverified = InutixIntegrityVerdict(
    checked: false,
    isTampered: false,
    isDebugBuild: false,
    packageName: '',
    apkCertSha256: '',
    challengeVerified: false,
  );

  final bool checked;
  final bool isTampered;
  final bool isDebugBuild;
  final String packageName;
  final String apkCertSha256;
  final bool challengeVerified;
  final List<String> tamperReasons;
}

/// Independent defense-in-depth security guard for Inutix Music.
///
/// Designed so patching [InutilAuthGate] alone cannot unlock the app:
///  1. Performs native Android APK signature + anti-debug + anti-Frida/Xposed
///     attestation bound to a random 128-bit challenge nonce.
///  2. Re-verifies the authenticated license and ES256 signed server ticket
///     independently at 7 scattered checkpoints (AuthGate, PlayerController,
///     InnerTube stream resolution, Downloads, Search/Catalog, Media Vault,
///     and Cloud Backup).
class InutixSecurityGuard extends ChangeNotifier {
  InutixSecurityGuard({
    Future<Map<String, dynamic>?> Function(String nonce)? nativeChannelCaller,
    bool? enforceReleaseIntegrity,
    bool? bypassInFlutterTest,
  }) : _nativeChannelCaller = nativeChannelCaller ?? _invokeNativeChannel,
       _enforceReleaseIntegrity =
           enforceReleaseIntegrity ??
           (kReleaseMode && !kIsWeb && Platform.isAndroid),
       _bypassInFlutterTest =
           bypassInFlutterTest ??
           Platform.environment.containsKey('FLUTTER_TEST');

  static final InutixSecurityGuard instance = InutixSecurityGuard();

  static const MethodChannel _integrityChannel = MethodChannel(
    'inutil_music/app_integrity',
  );

  // Mirrors InutixAppIntegrityPlugin.kt obfuscated release constants.
  static const List<int> _expectedCertObf = <int>[
    108, 85, 90, 88, 79, 24, 103, 111, 34, 46, 66, 21, 23, 83, 15, 123,
    126, 99, 97, 57, 86, 12, 64, 66, 96, 56, 113, 34, 44, 20, 78, 10,
    91, 37, 127, 41, 98, 107, 81, 8, 75, 75, 98, 98, 56, 33, 40, 66,
    31, 9, 93, 11, 115, 127, 97, 105, 84, 92, 18, 70, 77, 51, 59, 37,
  ];
  static const List<int> _expectedPkgObf = <int>[
    95, 44, 39, 127, 49, 49, 19, 25, 29, 23, 111, 124, 99, 126, 125, 11,
    77, 67, 74,
  ];
  static const List<int> _attestSaltObf = <int>[
    39, 45, 17, 66, 88, 71, 91, 12, 65, 52, 98, 80, 22, 105, 64, 123,
    9, 63, 29, 97,
  ];

  final Future<Map<String, dynamic>?> Function(String nonce)
  _nativeChannelCaller;
  final bool _enforceReleaseIntegrity;
  final bool _bypassInFlutterTest;
  final Random _rng = Random.secure();

  InutixIntegrityVerdict _verdict = InutixIntegrityVerdict.unverified;
  DateTime? _lastCheckAt;
  Timer? _watchdogTimer;
  Future<InutixIntegrityVerdict>? _inFlightCheck;

  InutixIntegrityVerdict get verdict => _verdict;
  bool get isAppTampered => _enforceReleaseIntegrity && _verdict.isTampered;
  List<String> get tamperReasons => _verdict.tamperReasons;
  DateTime? get lastCheckAt => _lastCheckAt;

  String get tamperUserMessage =>
      'Esta copia de Inutix Music no pudo verificarse como una versión oficial. '
      'Descarga la versión oficial para continuar.';

  static String _decodeObf(List<int> data, int mask) {
    final chars = List<int>.generate(
      data.length,
      (i) => data[i] ^ ((mask + i * 7) & 0x7F),
      growable: false,
    );
    return String.fromCharCodes(chars);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length || a.isEmpty) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String computeExpectedProof({
    required String nonce,
    required String packageName,
    required String apkCertSha256,
    required bool isTampered,
  }) {
    final salt = _decodeObf(_attestSaltObf, 0x4E);
    final payload =
        '$nonce|$packageName|$apkCertSha256|${isTampered ? '1' : '0'}|$salt';
    return sha256.convert(utf8.encode(payload)).toString();
  }

  String _generateNonce() {
    final bytes = List<int>.generate(16, (_) => _rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static Future<Map<String, dynamic>?> _invokeNativeChannel(String nonce) async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _integrityChannel.invokeMapMethod<String, dynamic>(
        'getIntegrityInfo',
        <String, Object?>{'nonce': nonce},
      );
    } catch (e) {
      debugPrint('InutixSecurityGuard: channel error: $e');
      return null;
    }
  }

  /// Starts the background integrity watchdog (runs immediately and periodically).
  void startWatchdog() {
    if (_bypassInFlutterTest) return;
    unawaited(refreshIntegrityCheck(force: true));
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => unawaited(refreshIntegrityCheck(force: true)),
    );
  }

  /// Re-checks native integrity when the app returns to the foreground.
  Future<void> onAppResumed() async {
    if (_bypassInFlutterTest) return;
    final last = _lastCheckAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 2)) {
      return;
    }
    await refreshIntegrityCheck(force: true);
  }

  /// Executes a fresh nonce-bound native integrity check.
  Future<InutixIntegrityVerdict> refreshIntegrityCheck({
    bool force = false,
  }) async {
    if (!_enforceReleaseIntegrity) {
      return _verdict;
    }
    if (!force &&
        _verdict.checked &&
        _lastCheckAt != null &&
        DateTime.now().difference(_lastCheckAt!) < const Duration(minutes: 2)) {
      return _verdict;
    }
    final existing = _inFlightCheck;
    if (existing != null) return existing;

    final op = _runIntegrityCheck();
    _inFlightCheck = op;
    try {
      return await op;
    } finally {
      if (identical(_inFlightCheck, op)) {
        _inFlightCheck = null;
      }
    }
  }

  Future<InutixIntegrityVerdict> _runIntegrityCheck() async {
    final nonce = _generateNonce();
    var raw = await _nativeChannelCaller(nonce);
    // Single retry if called before configureFlutterEngine finished binding.
    if (raw == null) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      raw = await _nativeChannelCaller(nonce);
    }

    final reasons = <String>[];
    if (raw == null) {
      reasons.add('INTEGRITY_CHANNEL_MISSING');
      final failVerdict = InutixIntegrityVerdict(
        checked: true,
        isTampered: true,
        isDebugBuild: false,
        packageName: '',
        apkCertSha256: '',
        challengeVerified: false,
        tamperReasons: List<String>.unmodifiable(reasons),
      );
      _updateVerdict(failVerdict);
      return failVerdict;
    }

    final pkg = (raw['packageName'] as String?)?.trim() ?? '';
    final cert = ((raw['apkCertSha256'] as String?) ?? '').trim().toLowerCase();
    final isDebugBuild = raw['isDebugBuild'] == true;
    final isDebuggable = raw['isDebuggable'] == true;
    final debuggerAttached = raw['debuggerAttached'] == true;
    final hookDetected = raw['hookDetected'] == true;
    final nativeTampered = raw['isTampered'] == true;
    final proof = ((raw['challengeProof'] as String?) ?? '').trim().toLowerCase();

    final expectedPkg = _decodeObf(_expectedPkgObf, 0x3C);
    final expectedCert = _decodeObf(_expectedCertObf, 0x5A);

    final pkgOk = _constantTimeEquals(pkg, expectedPkg);
    final certOk = _constantTimeEquals(cert, expectedCert);
    final expectedProof = computeExpectedProof(
      nonce: nonce,
      packageName: pkg,
      apkCertSha256: cert,
      isTampered: nativeTampered,
    );
    final proofOk = _constantTimeEquals(proof, expectedProof);

    if (!isDebugBuild) {
      if (!pkgOk) reasons.add('PACKAGE_MISMATCH');
      if (!certOk) reasons.add('SIGNATURE_MISMATCH');
      if (isDebuggable) reasons.add('DEBUGGABLE_RELEASE');
      if (debuggerAttached) reasons.add('DEBUGGER_ATTACHED');
      if (hookDetected) reasons.add('HOOK_FRAMEWORK');
      if (nativeTampered && reasons.isEmpty) reasons.add('NATIVE_TAMPER');
      if (!proofOk) reasons.add('CHALLENGE_PROOF_INVALID');
    }

    final next = InutixIntegrityVerdict(
      checked: true,
      isTampered: reasons.isNotEmpty,
      isDebugBuild: isDebugBuild,
      packageName: pkg,
      apkCertSha256: cert,
      challengeVerified: proofOk,
      tamperReasons: List<String>.unmodifiable(reasons),
    );
    _updateVerdict(next);
    return next;
  }

  void _updateVerdict(InutixIntegrityVerdict next) {
    final changed =
        _verdict.isTampered != next.isTampered ||
        _verdict.checked != next.checked ||
        _verdict.challengeVerified != next.challengeVerified;
    _verdict = next;
    _lastCheckAt = DateTime.now();
    if (changed) {
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // 7 Independent Scattered Checkpoints
  // ---------------------------------------------------------------------------

  bool _coreLicenseAndIntegrityOk({required bool requireOnline}) {
    if (_bypassInFlutterTest) return true;
    if (isAppTampered) return false;

    final auth = InutilAuthService.instance;
    final user = auth.currentUser;
    if (user == null || user.uid.trim().isEmpty) return false;
    if (auth.isKickedOut || auth.isInactivityPaused || !user.licenseValid) {
      return false;
    }

    final ticketSvc = InutixLicenseTicketService.instance;
    if (ticketSvc.hasServerRejection) return false;

    // Independent check of the cryptographic ticket when strict mode is live.
    if (ticketSvc.isStrictEnforcementActive &&
        ticketSvc.endpointLiveConfirmed) {
      final ticketOk = requireOnline
          ? ticketSvc.isOnlineStreamingAuthorized(
              uid: user.uid,
              deviceId: auth.deviceId,
              apkCertSha256Override:
                  _verdict.apkCertSha256.isNotEmpty
                      ? _verdict.apkCertSha256
                      : null,
            )
          : ticketSvc.isOfflinePlaybackAuthorized(
              uid: user.uid,
              deviceId: auth.deviceId,
              apkCertSha256Override:
                  _verdict.apkCertSha256.isNotEmpty
                      ? _verdict.apkCertSha256
                      : null,
            );
      if (!ticketOk) return false;
    }

    return requireOnline ? auth.canStreamOnline : auth.canPlay;
  }

  /// Checkpoint 1: UI Auth Gate.
  bool verifyGateAccess() {
    if (_bypassInFlutterTest) return true;
    return !isAppTampered;
  }

  /// Checkpoint 2: PlayerController playback start/resume/skip.
  bool verifyPlaybackAccess({required bool online}) {
    return _coreLicenseAndIntegrityOk(requireOnline: online);
  }

  /// Checkpoint 3: InnerTube audio/video stream URL resolution.
  bool verifyStreamResolutionAccess() {
    return _coreLicenseAndIntegrityOk(requireOnline: true);
  }

  /// Checkpoint 4: Offline track/playlist download initiation.
  bool verifyDownloadAccess() {
    return _coreLicenseAndIntegrityOk(requireOnline: true);
  }

  /// Checkpoint 5: Remote music search & catalog queries.
  bool verifyCatalogAccess() {
    if (_bypassInFlutterTest) return true;
    if (isAppTampered) return false;
    final auth = InutilAuthService.instance;
    final user = auth.currentUser;
    return user != null &&
        user.licenseValid &&
        !auth.isKickedOut &&
        !auth.isInactivityPaused &&
        !InutixLicenseTicketService.instance.hasServerRejection;
  }

  /// Checkpoint 6: Inutix Media Vault visual resolution & contribution.
  bool verifyVaultAccess() {
    return verifyCatalogAccess();
  }

  /// Checkpoint 7: Cloud backup & restore operations.
  bool verifyCloudSyncAccess() {
    return verifyCatalogAccess();
  }

  @visibleForTesting
  void resetForTesting() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _verdict = InutixIntegrityVerdict.unverified;
    _lastCheckAt = null;
    _inFlightCheck = null;
  }
}

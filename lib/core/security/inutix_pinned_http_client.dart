import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Hardened HTTP client for Inutix license, auth, and control endpoints.
///
/// Defenses applied:
///  - Strict TLS verification using Dart/BoringSSL's bundled Mozilla root store
///    (immune to Android user-installed MITM CAs such as Burp, mitmproxy,
///    Charles, or HTTP Toolkit).
///  - `badCertificateCallback` always returns `false` (zero self-signed or
///    certificate-override bypasses).
///  - Refuses cleartext `http://` downgrade on any `*.inutix.com` host.
///  - In release builds on Android, disables system HTTP proxy routing for
///    `*.inutix.com` so a local Wi-Fi MITM proxy cannot intercept license checks.
class InutixPinnedHttpClient extends http.BaseClient {
  InutixPinnedHttpClient({
    http.Client? inner,
    bool? enforceDirectInutixRouting,
  }) : _inner =
           inner ??
           _createHardenedIoClient(
             enforceDirectInutixRouting:
                 enforceDirectInutixRouting ?? (kReleaseMode && !kIsWeb),
           );

  final http.Client _inner;

  static const Set<String> _pinnedHosts = <String>{
    'inutix.com',
    'api.inutix.com',
    'backup.inutix.com',
    'ota.inutix.com',
    'meta.inutix.com',
  };

  static bool isProtectedInutixHost(String host) {
    final normalized = host.trim().toLowerCase();
    return _pinnedHosts.contains(normalized) ||
        normalized.endsWith('.inutix.com');
  }

  static http.Client _createHardenedIoClient({
    required bool enforceDirectInutixRouting,
  }) {
    final ioHttp = HttpClient(context: SecurityContext.defaultContext);
    ioHttp.connectionTimeout = const Duration(seconds: 10);
    // Explicitly reject any untrusted or self-signed certificate.
    ioHttp.badCertificateCallback =
        (X509Certificate cert, String host, int port) => false;
    if (enforceDirectInutixRouting) {
      ioHttp.findProxy = (Uri uri) {
        if (isProtectedInutixHost(uri.host)) {
          return 'DIRECT';
        }
        return HttpClient.findProxyFromEnvironment(uri);
      };
    }
    return IOClient(ioHttp);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    if (isProtectedInutixHost(uri.host) && uri.scheme.toLowerCase() != 'https') {
      throw const HandshakeException(
        'InutixPinnedHttpClient: cleartext HTTP blocked for protected host.',
      );
    }
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}

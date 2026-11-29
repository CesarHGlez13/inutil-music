import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Compact stateless AES-256-GCM link codec for Inutix Music (`go.inutix.com`).
///
/// Wire format (Base64URL without `=` padding):
///   byte[0]      = 0x01 (protocol version)
///   byte[1..12]  = 12-byte CSPRNG IV (96-bit NIST SP 800-38D nonce)
///   byte[13..N]  = AES-256-GCM ciphertext + 16-byte authentication tag
///   AAD          = UTF-8("inutix-link-v1")
///
/// Plaintext payloads (UTF-8):
///   - Track: `t|<videoId>` or `t|<videoId>|<startSeconds>`
///   - Room:  `r|<ROOM_CODE>`
///
/// Encrypted tokens never expose raw YouTube video IDs or room codes in URLs
/// and are cryptographically authenticated so tampered URLs are rejected.
class InutixEncryptedLinkCodec {
  const InutixEncryptedLinkCodec({String? keyHex}) : _keyHexOverride = keyHex;

  static const String baseHost = 'go.inutix.com';

  static const Set<String> acceptedHosts = <String>{
    'go.inutix.com',
    'api.inutix.com',
    'inutix.com',
    'www.inutix.com',
  };

  static const int _version = 0x01;
  static const int _ivLength = 12;
  static const int _tagBitLength = 128;
  static const int _tagByteLength = _tagBitLength ~/ 8;
  static const String _aadString = 'inutix-link-v1';

  /// Shared AES-256 key (32 bytes / 64 hex chars) for stateless link sealing.
  static const String defaultKeyHex =
      '3bb140187f04a503e1f3155cc230c09df5c86353602ba6549f3babbcb6aa9ce6';

  static final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static final RegExp _roomCodePattern = RegExp(r'^[A-Z0-9_-]{4,32}$');
  static final RegExp _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{32,200}$');
  static final RegExp _encryptedRoomUrlRegex = RegExp(
    r'(?:inutilmusic://r/|https?://[A-Za-z0-9.-]+/r/)([A-Za-z0-9_-]{32,200})',
    caseSensitive: false,
  );

  final String? _keyHexOverride;

  Uint8List get _keyBytes => _hexToBytes(_keyHexOverride ?? defaultKeyHex);

  /// Encodes a YouTube video ID (plus optional moment start offset in seconds)
  /// into an opaque encrypted link: `https://go.inutix.com/t/<TOKEN>`.
  Uri encodeTrackUri(
    String videoId, {
    int? startSeconds,
    Uint8List? fixedIvForTest,
  }) {
    final trimmed = videoId.trim();
    if (!_videoIdPattern.hasMatch(trimmed)) {
      throw FormatException('Invalid track videoId for encrypted link.', videoId);
    }
    final normalizedStart =
        startSeconds != null && startSeconds > 0 && startSeconds <= 86400
        ? startSeconds
        : null;
    final payload = normalizedStart == null
        ? 't|$trimmed'
        : 't|$trimmed|$normalizedStart';
    final token = _seal(payload, fixedIv: fixedIvForTest);
    return Uri.https(baseHost, '/t/$token');
  }

  /// Encodes a Listening Room code into an opaque encrypted link:
  /// `https://go.inutix.com/r/<TOKEN>`.
  Uri encodeRoomUri(String roomCode, {Uint8List? fixedIvForTest}) {
    final normalized = roomCode.trim().toUpperCase();
    if (!_roomCodePattern.hasMatch(normalized)) {
      throw FormatException(
        'Invalid room code for encrypted link.',
        roomCode,
      );
    }
    final token = _seal('r|$normalized', fixedIv: fixedIvForTest);
    return Uri.https(baseHost, '/r/$token');
  }

  /// Decodes an encrypted track link from either `https://go.inutix.com/t/<TOK>`,
  /// `https://api.inutix.com/t/<TOK>`, or `inutilmusic://t/<TOK>`.
  ({String videoId, int? startSeconds})? tryDecodeTrack(Uri uri) {
    final token = _extractToken(uri, kind: 't');
    if (token == null) return null;
    final plain = _open(token);
    if (plain == null) return null;
    final parts = plain.split('|');
    if (parts.length < 2 || parts.length > 3 || parts[0] != 't') {
      return null;
    }
    final videoId = parts[1];
    if (!_videoIdPattern.hasMatch(videoId)) return null;
    int? startSeconds;
    if (parts.length == 3) {
      final parsed = int.tryParse(parts[2]);
      if (parsed == null || parsed < 0 || parsed > 86400) return null;
      startSeconds = parsed > 0 ? parsed : null;
    }
    return (videoId: videoId, startSeconds: startSeconds);
  }

  /// Decodes an encrypted room link from either `https://go.inutix.com/r/<TOK>`,
  /// `https://api.inutix.com/r/<TOK>`, or `inutilmusic://r/<TOK>`.
  String? tryDecodeRoom(Uri uri) {
    final token = _extractToken(uri, kind: 'r');
    if (token == null) return null;
    return _openRoomToken(token);
  }

  /// Scans arbitrary shared text (such as a pasted WhatsApp invite) for an
  /// encrypted room link and returns the decrypted room code, if valid.
  String? tryDecodeRoomFromText(String raw) {
    final match = _encryptedRoomUrlRegex.firstMatch(raw);
    if (match == null) return null;
    return _openRoomToken(match.group(1)!);
  }

  String? _openRoomToken(String token) {
    final plain = _open(token);
    if (plain == null) return null;
    final parts = plain.split('|');
    if (parts.length != 2 || parts[0] != 'r') return null;
    final code = parts[1].trim().toUpperCase();
    return _roomCodePattern.hasMatch(code) ? code : null;
  }

  String? _extractToken(Uri uri, {required String kind}) {
    if (uri.userInfo.isNotEmpty || uri.hasPort) return null;
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    String? candidate;
    if (scheme == 'inutilmusic') {
      if (host == kind && uri.pathSegments.length == 1) {
        candidate = uri.pathSegments.single;
      }
    } else if (scheme == 'https' || scheme == 'http') {
      if (acceptedHosts.contains(host) &&
          uri.pathSegments.length == 2 &&
          uri.pathSegments[0].toLowerCase() == kind) {
        candidate = uri.pathSegments[1];
      }
    }
    if (candidate == null || !_tokenPattern.hasMatch(candidate)) {
      return null;
    }
    return candidate;
  }

  String _seal(String plaintext, {Uint8List? fixedIv}) {
    final iv = fixedIv ?? _randomBytes(_ivLength);
    if (iv.length != _ivLength) {
      throw ArgumentError.value(iv.length, 'fixedIv', 'IV must be 12 bytes.');
    }
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters<KeyParameter>(
          KeyParameter(_keyBytes),
          _tagBitLength,
          iv,
          Uint8List.fromList(utf8.encode(_aadString)),
        ),
      );
    final input = Uint8List.fromList(utf8.encode(plaintext));
    final encrypted = cipher.process(input);
    final out = Uint8List(1 + _ivLength + encrypted.length);
    out[0] = _version;
    out.setRange(1, 1 + _ivLength, iv);
    out.setRange(1 + _ivLength, out.length, encrypted);
    return base64Url.encode(out).replaceAll('=', '');
  }

  String? _open(String token) {
    try {
      final normalized = base64Url.normalize(token);
      final raw = base64Url.decode(normalized);
      if (raw.length < 1 + _ivLength + _tagByteLength + 1) return null;
      if (raw[0] != _version) return null;
      final iv = Uint8List.sublistView(raw, 1, 1 + _ivLength);
      final ciphertext = Uint8List.sublistView(raw, 1 + _ivLength);
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters<KeyParameter>(
            KeyParameter(_keyBytes),
            _tagBitLength,
            iv,
            Uint8List.fromList(utf8.encode(_aadString)),
          ),
        );
      final decrypted = cipher.process(ciphertext);
      return utf8.decode(decrypted);
    } catch (_) {
      return null;
    }
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  static Uint8List _hexToBytes(String hex) {
    final clean = hex.trim();
    if (clean.length != 64) {
      throw FormatException('AES-256 key must be 64 hex chars.');
    }
    final out = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}

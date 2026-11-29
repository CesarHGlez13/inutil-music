import '../../features/music/domain/entities/track_info.dart';
import 'inutix_encrypted_link.dart';

/// An Inutix Music link backed by a canonical YouTube video identity and an
/// optional moment start offset in seconds.
///
/// Stream URLs are deliberately never represented here: Google Video URLs
/// are signed, short lived, and may contain request credentials.
/// Outgoing shares use encrypted HTTPS links on `go.inutix.com`; [appUri]
/// remains available so links shared by older versions keep opening in
/// Inutix Music.
final class InutilTrackLink {
  const InutilTrackLink({
    required this.videoId,
    this.startSeconds,
  });

  final String videoId;
  final int? startSeconds;

  Uri get appUri => Uri(
    scheme: InutilTrackLinkCodec.scheme,
    host: InutilTrackLinkCodec.host,
    pathSegments: [videoId],
  );

  /// Encrypted clickable App Link (`https://go.inutix.com/t/<TOKEN>`).
  Uri get shareUri => const InutixEncryptedLinkCodec().encodeTrackUri(
    videoId,
    startSeconds: startSeconds,
  );

  Uri get youtubeUri =>
      Uri.https('www.youtube.com', '/watch', <String, String>{'v': videoId});

  Uri get youtubeMusicUri =>
      Uri.https('music.youtube.com', '/watch', <String, String>{'v': videoId});
}

/// Encodes and validates the public link contract used by Inutix Music.
class InutilTrackLinkCodec {
  const InutilTrackLinkCodec({
    InutixEncryptedLinkCodec? encryptedCodec,
  }) : _encryptedCodec = encryptedCodec ?? const InutixEncryptedLinkCodec();

  static const scheme = 'inutilmusic';
  static const host = 'track';
  static final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

  final InutixEncryptedLinkCodec _encryptedCodec;

  InutilTrackLink decode(Uri uri) {
    final decoded = tryDecode(uri);
    if (decoded == null) {
      throw FormatException('Invalid Inutix Music track link.', uri);
    }
    return decoded;
  }

  InutilTrackLink? tryDecode(Uri uri) {
    final encrypted = _encryptedCodec.tryDecodeTrack(uri);
    if (encrypted != null) {
      return InutilTrackLink(
        videoId: encrypted.videoId,
        startSeconds: encrypted.startSeconds,
      );
    }
    final schemeName = uri.scheme.toLowerCase();
    if (schemeName != scheme ||
        uri.host.toLowerCase() != host ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.length != 1) {
      return null;
    }
    final videoId = uri.pathSegments.single;
    return _videoIdPattern.hasMatch(videoId)
        ? InutilTrackLink(videoId: videoId)
        : null;
  }

  InutilTrackLink fromTrack(TrackInfo track) {
    final link = tryFromTrack(track);
    if (link == null) {
      throw const FormatException(
        'The track does not contain a shareable YouTube identity.',
      );
    }
    return link;
  }

  InutilTrackLink? tryFromTrack(TrackInfo track) {
    // Prefer the canonical catalog URL. An id is used only when the URL is
    // absent or not a recognized YouTube reference.
    final videoId = extractVideoId(track.url) ?? extractVideoId(track.id);
    return videoId == null ? null : InutilTrackLink(videoId: videoId);
  }

  /// Returns an encrypted clickable HTTPS link on `go.inutix.com` suitable for
  /// messaging applications (WhatsApp, Telegram, SMS).
  Uri shareUriForTrack(TrackInfo track, {int? startSeconds}) {
    final link = fromTrack(track);
    return _encryptedCodec.encodeTrackUri(
      link.videoId,
      startSeconds: startSeconds,
    );
  }

  /// Returns an encrypted clickable HTTPS link directly from a raw video ID or
  /// track source URL, optionally embedding a moment start offset in seconds.
  Uri? tryShareUriFromCandidate(String candidate, {int? startSeconds}) {
    final videoId = extractVideoId(candidate);
    if (videoId == null) return null;
    return _encryptedCodec.encodeTrackUri(
      videoId,
      startSeconds: startSeconds,
    );
  }

  String? extractVideoId(String candidate) {
    final normalized = candidate.trim();
    if (_videoIdPattern.hasMatch(normalized)) {
      return normalized;
    }

    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'https' &&
            uri.scheme.toLowerCase() != 'http')) {
      return null;
    }

    final normalizedHost = uri.host.toLowerCase();
    if (normalizedHost == 'youtu.be') {
      return _validVideoId(uri.pathSegments.firstOrNull);
    }
    final isYouTubeHost =
        normalizedHost == 'youtube.com' ||
        normalizedHost.endsWith('.youtube.com') ||
        normalizedHost == 'youtube-nocookie.com' ||
        normalizedHost.endsWith('.youtube-nocookie.com');
    if (!isYouTubeHost) {
      return null;
    }

    if (uri.path == '/watch') {
      return _validVideoId(uri.queryParameters['v']);
    }
    if (uri.pathSegments.length == 2 &&
        const {'shorts', 'embed', 'live'}.contains(uri.pathSegments.first)) {
      return _validVideoId(uri.pathSegments[1]);
    }
    return null;
  }

  String? _validVideoId(String? candidate) {
    return candidate != null && _videoIdPattern.hasMatch(candidate)
        ? candidate
        : null;
  }
}

extension<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

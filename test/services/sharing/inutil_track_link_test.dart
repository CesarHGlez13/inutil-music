import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/services/sharing/inutil_track_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const codec = InutilTrackLinkCodec();
  const videoId = 'dQw4w9WgXcQ';

  TrackInfo track({
    required String id,
    required String url,
    TrackMetadataSource metadataSource = TrackMetadataSource.youtube,
  }) {
    return TrackInfo(
      id: id,
      title: 'Never Gonna Give You Up',
      artist: 'Rick Astley',
      url: url,
      metadataSource: metadataSource,
    );
  }

  group('InutilTrackLink', () {
    test('builds legacy app and canonical YouTube URIs', () {
      const link = InutilTrackLink(videoId: videoId);

      expect(link.appUri.toString(), 'inutilmusic://track/$videoId');
      expect(
        link.youtubeUri.toString(),
        'https://www.youtube.com/watch?v=$videoId',
      );
      expect(
        link.youtubeMusicUri.toString(),
        'https://music.youtube.com/watch?v=$videoId',
      );
      expect(link.appUri.hasQuery, isFalse);
      expect(link.appUri.hasFragment, isFalse);
    });
  });

  group('InutilTrackLinkCodec.shareUriForTrack', () {
    test('returns an encrypted go.inutix.com link without exposing the raw videoId', () {
      final uri = codec.shareUriForTrack(
        track(id: videoId, url: 'https://www.youtube.com/watch?v=$videoId'),
      );

      expect(uri.scheme, 'https');
      expect(uri.host, 'go.inutix.com');
      expect(uri.pathSegments, hasLength(2));
      expect(uri.pathSegments.first, 't');
      expect(uri.toString(), isNot(contains(videoId)));

      final decoded = codec.decode(uri);
      expect(decoded.videoId, videoId);
      expect(decoded.startSeconds, isNull);
    });

    test('embeds and round-trips moment startSeconds in encrypted track links', () {
      final uri = codec.shareUriForTrack(
        track(
          id: videoId,
          url: 'https://music.youtube.com/watch?v=$videoId',
          metadataSource: TrackMetadataSource.youtubeMusic,
        ),
        startSeconds: 47,
      );

      expect(uri.host, 'go.inutix.com');
      expect(uri.pathSegments.first, 't');
      expect(uri.toString(), isNot(contains(videoId)));

      final decoded = codec.decode(uri);
      expect(decoded.videoId, videoId);
      expect(decoded.startSeconds, 47);

      // Also decodes when redirected by the server to inutilmusic://t/<TOKEN>
      final appRedirect = Uri.parse('inutilmusic://t/${uri.pathSegments[1]}');
      final decodedRedirect = codec.decode(appRedirect);
      expect(decodedRedirect.videoId, videoId);
      expect(decodedRedirect.startSeconds, 47);
    });

    test('rejects tampered encrypted tokens (GCM authentication tag)', () {
      final uri = codec.shareUriForTrack(
        track(id: videoId, url: 'https://music.youtube.com/watch?v=$videoId'),
      );
      final token = uri.pathSegments[1];
      final tamperedChar = token.endsWith('A') ? 'B' : 'A';
      final tampered = Uri.https(
        'go.inutix.com',
        '/t/${token.substring(0, token.length - 1)}$tamperedChar',
      );
      expect(codec.tryDecode(tampered), isNull);
    });

    test('extracts canonical videoId from a noisy YouTube Music URL before sealing', () {
      const urlVideoId = 'M7lc1UVf-VE';
      final uri = codec.shareUriForTrack(
        track(
          id: videoId,
          url:
              'https://music.youtube.com/watch?feature=share&v=$urlVideoId'
              '&list=RDAMVM$urlVideoId&index=4&si=tracking',
        ),
      );

      expect(uri.host, 'go.inutix.com');
      expect(codec.decode(uri).videoId, urlVideoId);
    });

    test('throws when the track has no shareable YouTube identity', () {
      final unsupported = track(
        id: 'invalid',
        url: 'https://music.youtube.com/watch?list=playlist-only',
        metadataSource: TrackMetadataSource.youtubeMusic,
      );

      expect(() => codec.shareUriForTrack(unsupported), throwsFormatException);
    });
  });

  group('InutilTrackLinkCodec.decode', () {
    test('decodes the canonical custom-scheme URI', () {
      final link = codec.decode(Uri.parse('inutilmusic://track/$videoId'));

      expect(link.videoId, videoId);
    });

    test('treats URI scheme and host case-insensitively', () {
      final link = codec.decode(Uri.parse('INUTILMUSIC://TRACK/$videoId'));

      expect(link.videoId, videoId);
    });

    for (final invalidUri in <String>[
      'https://track/$videoId',
      'inutilmusic://album/$videoId',
      'inutilmusic://track/too-short',
      'inutilmusic://track/$videoId/extra',
      'inutilmusic://track/$videoId?title=Injected',
      'inutilmusic://track/$videoId#fragment',
      'inutilmusic://user@track/$videoId',
      'inutilmusic://track:1234/$videoId',
      'inutilmusic://track/',
    ]) {
      test('rejects non-canonical URI: $invalidUri', () {
        final uri = Uri.parse(invalidUri);

        expect(codec.tryDecode(uri), isNull);
        expect(() => codec.decode(uri), throwsFormatException);
      });
    }
  });

  group('InutilTrackLinkCodec.tryFromTrack', () {
    final acceptedUrls = <String>[
      'https://www.youtube.com/watch?v=$videoId',
      'https://youtube.com/watch?feature=share&v=$videoId',
      'https://music.youtube.com/watch?v=$videoId&list=RDAMVM',
      'https://m.youtube.com/watch?v=$videoId',
      'https://youtu.be/$videoId?t=42',
      'https://www.youtube.com/shorts/$videoId',
      'https://www.youtube.com/embed/$videoId?autoplay=1',
      'https://www.youtube.com/live/$videoId?si=abc',
    ];

    for (final url in acceptedUrls) {
      test('extracts the video ID from $url', () {
        final link = codec.tryFromTrack(track(id: 'invalid', url: url));

        expect(link?.videoId, videoId);
      });
    }

    test('uses the catalog URL before a different valid track id', () {
      const urlVideoId = 'M7lc1UVf-VE';
      final link = codec.fromTrack(
        track(
          id: videoId,
          url: 'https://music.youtube.com/watch?v=$urlVideoId',
        ),
      );

      expect(link.videoId, urlVideoId);
    });

    test('falls back to the track id when its URL is not recognized', () {
      final link = codec.fromTrack(
        track(id: videoId, url: 'https://example.com/audio'),
      );

      expect(link.videoId, videoId);
    });

    for (final rejectedUrl in <String>[
      'https://rr1---sn.example.googlevideo.com/videoplayback?id=$videoId',
      'file:///storage/emulated/0/Music/song.mp3',
      'https://example.com/watch?v=$videoId',
      'https://youtube.com.evil.example/watch?v=$videoId',
      'https://www.youtube.com/playlist?list=$videoId',
      'not a URL',
    ]) {
      test('rejects a non-YouTube source: $rejectedUrl', () {
        final candidate = track(id: 'also-invalid', url: rejectedUrl);

        expect(codec.tryFromTrack(candidate), isNull);
        expect(() => codec.fromTrack(candidate), throwsFormatException);
      });
    }

    test('rejects video IDs that do not have exactly 11 valid characters', () {
      final candidates = <String>[
        'short',
        'dQw4w9WgXcQx',
        'dQw4w9WgXc!',
        'dQw4w9WgXc ',
      ];

      for (final candidate in candidates) {
        expect(
          codec.tryFromTrack(
            track(id: candidate, url: 'https://example.com/audio'),
          ),
          isNull,
          reason: candidate,
        );
      }
    });
  });
}

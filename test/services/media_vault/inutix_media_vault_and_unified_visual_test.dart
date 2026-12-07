import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/services/animated_artwork/apple_animated_artwork_resolver.dart';
import 'package:inutil_music/services/media_vault/inutix_media_vault_client.dart';
import 'package:inutil_music/services/player/unified_visual_resolver.dart';
import 'package:inutil_music/services/spotify_canvas/spotify_canvas_resolver.dart';
import 'package:inutil_music/services/video_preview/video_preview_resolver.dart';

void main() {
  group('InutixMediaVaultClient (HANDOFF_CONTRACT)', () {
    test(
      'resolves relative /v1/media/blob URLs and populates Frame-0 peekCached',
      () async {
        var getCalls = 0;
        final client = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'test-token',
          httpGet: (uri, headers, timeout) async {
            getCalls++;
            expect(headers['Authorization'], 'Bearer test-token');
            expect(uri.path, '/v1/media/resolve');
            expect(uri.queryParameters['title'], 'DtMF');
            expect(uri.queryParameters['artist'], 'Bad Bunny');
            return (
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'found': true,
                'canonicalKey': 'dtmf|bad bunny',
                'title': 'DtMF',
                'artist': 'Bad Bunny',
                'winner': 'canvas',
                'canvas': <String, dynamic>{
                  'sha256': 'abc123',
                  'mimeType': 'video/mp4',
                  'bytes': 1850000,
                  'width': 720,
                  'height': 1280,
                  'durationMs': 8200,
                  'sourceKind': 'innertube_canvas',
                  'url': '/v1/media/blob/canvas/abc123',
                },
                'cover1024': <String, dynamic>{
                  'sha256': 'def456',
                  'mimeType': 'image/jpeg',
                  'bytes': 92000,
                  'width': 1024,
                  'height': 1024,
                  'url': '/v1/media/blob/cover/def456',
                },
              }),
            );
          },
        );

        final entry = await client.resolveVisual(
          title: 'DtMF',
          artist: 'Bad Bunny',
          videoId: 'vid-1',
        );
        expect(entry, isNotNull);
        expect(entry!.found, isTrue);
        expect(entry.winner, MediaVaultVisualWinner.canvas);
        expect(
          entry.canvas!.url.toString(),
          'https://api.inutix.com/v1/media/blob/canvas/abc123',
        );
        expect(
          entry.bestCoverUrl.toString(),
          'https://api.inutix.com/v1/media/blob/cover/def456',
        );

        // Synchronous Frame-0 peek hits RAM cache with 0 extra HTTP calls.
        final peek = client.peekCached(title: 'DtMF', artist: 'Bad Bunny');
        expect(peek.known, isTrue);
        expect(peek.entry?.canvas?.sha256, 'abc123');

        final second = await client.resolveVisual(
          title: 'DtMF',
          artist: 'Bad Bunny',
        );
        expect(second?.canvas?.sha256, 'abc123');
        expect(getCalls, 1);
      },
    );

    test(
      'legitimate 404 {"found": false} does not trip circuit breaker, whereas 2 infra failures trip 5-min cooldown',
      () async {
        var now = DateTime(2026, 12, 1, 12, 0);
        var getCalls = 0;
        var mode = 'miss';

        final client = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'test-token',
          clock: () => now,
          circuitCooldown: const Duration(minutes: 5),
          httpGet: (uri, headers, timeout) async {
            getCalls++;
            if (mode == 'miss') {
              return (statusCode: 404, body: '{"found": false}');
            }
            return null; // Simulated timeout / corporate firewall drop
          },
        );

        // Legitimate Vault miss should not trip circuit.
        expect(
          await client.resolveVisual(title: 'Song A', artist: 'Artist A'),
          isNull,
        );
        expect(
          await client.resolveVisual(title: 'Song B', artist: 'Artist B'),
          isNull,
        );
        expect(client.isCircuitOpen, isFalse);
        expect(getCalls, 2);

        // Now simulate 2 consecutive network/proxy failures.
        mode = 'fail';
        expect(
          await client.resolveVisual(title: 'Song C', artist: 'Artist C'),
          isNull,
        );
        expect(client.isCircuitOpen, isFalse);
        expect(
          await client.resolveVisual(title: 'Song D', artist: 'Artist D'),
          isNull,
        );
        expect(client.isCircuitOpen, isTrue);
        expect(getCalls, 4);

        // While circuit is open, requests short-circuit in 0 ms with 0 HTTP calls.
        expect(
          await client.resolveVisual(title: 'Song E', artist: 'Artist E'),
          isNull,
        );
        expect(getCalls, 4);

        // After 5-min cooldown elapses, circuit closes automatically.
        now = now.add(const Duration(minutes: 6));
        expect(client.isCircuitOpen, isFalse);
      },
    );

    test('resolveBatch and fetchTrends parse entries and warm RAM cache', () async {
      final client = InutixMediaVaultClient(
        baseUrls: const <String>['https://api.inutix.com'],
        bearerTokenProvider: () => 'test-token',
        httpPost: (uri, headers, body, timeout) async {
          expect(uri.path, '/v1/media/resolve-batch');
          return (
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'found': true,
                  'canonicalKey': 'monaco|bad bunny',
                  'title': 'MONACO',
                  'artist': 'Bad Bunny',
                  'winner': 'animated',
                  'animated': <String, dynamic>{
                    'sha256': 'anim777',
                    'mimeType': 'video/mp4',
                    'bytes': 900000,
                    'width': 720,
                    'height': 960,
                    'sourceKind': 'apple_animated',
                    'url': '/v1/media/blob/canvas/anim777',
                  },
                },
              ],
            }),
          );
        },
        httpGet: (uri, headers, timeout) async {
          expect(uri.path, '/v1/media/trends');
          return (
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'found': true,
                  'canonicalKey': 'lala|myke towers',
                  'title': 'LALA',
                  'artist': 'Myke Towers',
                  'videoId': 'yt-lala',
                  'winner': 'cover',
                },
              ],
            }),
          );
        },
      );

      final batch = await client.resolveBatch(const <MediaVaultTrackQuery>[
        MediaVaultTrackQuery(title: 'MONACO', artist: 'Bad Bunny'),
      ]);
      expect(batch.length, 1);
      expect(
        batch['monaco|bad bunny']?.videoUrlForMode(
          canvasMode: false,
          animatedMode: true,
        ),
        Uri.parse('https://api.inutix.com/v1/media/blob/canvas/anim777'),
      );

      final trends = await client.fetchTrends(genres: const <String>['reggaeton']);
      expect(trends.length, 1);
      expect(trends.first.title, 'LALA');
    });

    test(
      'shares album animated cover across sibling album tracks on Frame 0 and supports resolveAlbumVisual',
      () async {
        var getCalls = 0;
        final client = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'test-token',
          httpGet: (uri, headers, timeout) async {
            getCalls++;
            expect(uri.path, '/v1/media/resolve');
            expect(uri.queryParameters['album'], 'Un Verano Sin Ti');
            expect(uri.queryParameters['artist'], 'Bad Bunny');
            return (
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'found': true,
                'canonicalKey': 'moscow mule|bad bunny',
                'title': 'Moscow Mule',
                'artist': 'Bad Bunny',
                'album': 'Un Verano Sin Ti',
                'winner': 'animated',
                'animated': <String, dynamic>{
                  'sha256': 'uvst_anim_01',
                  'mimeType': 'video/mp4',
                  'bytes': 1250000,
                  'width': 720,
                  'height': 960,
                  'sourceKind': 'apple_animated',
                  'url': '/v1/media/blob/animated/uvst_anim_01',
                },
              }),
            );
          },
        );

        expect(
          canonicalVisualAlbumKey('Un Verano Sin Ti', 'Bad Bunny & Chencho'),
          'un verano sin ti|bad bunny',
        );

        final first = await client.resolveVisual(
          title: 'Moscow Mule',
          artist: 'Bad Bunny',
          album: 'Un Verano Sin Ti',
        );
        expect(first?.animated?.sha256, 'uvst_anim_01');
        expect(getCalls, 1);

        // Sibling track from the same album hits Frame-0 RAM album cache with 0 HTTP calls!
        final siblingPeek = client.peekCached(
          title: 'Tití Me Preguntó',
          artist: 'Bad Bunny',
          album: 'Un Verano Sin Ti',
        );
        expect(siblingPeek.known, isTrue);
        expect(
          siblingPeek.entry?.animated?.url.toString(),
          'https://api.inutix.com/v1/media/blob/animated/uvst_anim_01',
        );

        // Album detail header also hits the same cached entry with 0 extra HTTP calls.
        final albumEntry = await client.resolveAlbumVisual(
          album: 'Un Verano Sin Ti',
          artist: 'Bad Bunny',
        );
        expect(albumEntry?.animated?.sha256, 'uvst_anim_01');
        expect(getCalls, 1);
      },
    );

    test(
      'canonicalVisualAssetKey normalizes signed Vault blob URLs across hosts and expiring HMAC signatures',
      () {
        const sha =
            '529a70291d330db239606aacd6338672c2349c408dea9f9b996c697d06d79c4a';
        final primary = Uri.parse(
          'https://api.inutix.com/v1/media/blob/animated/$sha?exp=1796302000&sig=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        );
        final backup = Uri.parse(
          'https://backup.inutix.com/v1/media/blob/animated/$sha?exp=1796309999&sig=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
        );
        expect(
          canonicalVisualAssetUriKey(primary),
          'inutix-vault-blob/animated/$sha',
        );
        expect(
          canonicalVisualAssetUriKey(primary),
          canonicalVisualAssetUriKey(backup),
        );
        const externalUrl = 'https://mvod.itunes.apple.com/itunes-assets/test.mp4';
        expect(canonicalVisualAssetKey(externalUrl), externalUrl);
      },
    );

    test(
      'prefers cover1200 over cover1024 and cover512 in resolve responses',
      () async {
        final client = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'tok',
          httpGet: (uri, headers, timeout) async => (
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'found': true,
              'canonicalKey': 'tv|billie eilish',
              'winner': 'cover',
              'cover512': {
                'sha256': 'a' * 64,
                'mimeType': 'image/webp',
                'bytes': 40000,
                'width': 512,
                'height': 512,
                'url': '/v1/media/blob/cover/${'a' * 64}?exp=1&sig=s',
              },
              'cover1024': {
                'sha256': 'b' * 64,
                'mimeType': 'image/webp',
                'bytes': 90000,
                'width': 1024,
                'height': 1024,
                'url': '/v1/media/blob/cover/${'b' * 64}?exp=1&sig=s',
              },
              'cover1200': {
                'sha256': 'c' * 64,
                'mimeType': 'image/webp',
                'bytes': 140000,
                'width': 1200,
                'height': 1200,
                'url': '/v1/media/blob/cover/${'c' * 64}?exp=1&sig=s',
              },
            }),
          ),
        );

        final entry = await client.resolveVisual(
          title: 'TV',
          artist: 'Billie Eilish',
        );
        expect(entry?.cover1200?.width, 1200);
        expect(
          entry?.bestCoverUrl.toString(),
          'https://api.inutix.com/v1/media/blob/cover/${'c' * 64}?exp=1&sig=s',
        );
      },
    );

    test(
      'contributeVisual enforces anti-SSRF allowlist, deduplicates per session, and handles 202/429 silently',
      () async {
        final posted = <Map<String, dynamic>>[];
        var nextStatus = 202;
        final client = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'user-jwt',
          httpPost: (uri, headers, jsonBody, timeout) async {
            expect(uri.path, '/v1/media/contribute');
            expect(headers['Authorization'], 'Bearer user-jwt');
            posted.add(jsonDecode(jsonBody) as Map<String, dynamic>);
            return (
              statusCode: nextStatus,
              body: jsonEncode(<String, dynamic>{
                'ok': nextStatus == 202,
                'status': nextStatus == 202 ? 'accepted' : 'rate_limited',
              }),
            );
          },
        );

        // 1. Rejects ephemeral googlevideo.com without making any HTTP request.
        final blockedGoogleVideo = await client.contributeVisual(
          title: 'Ni Contigo Ni Sin Ti',
          artist: 'Grupo Historia',
          kind: MediaVaultContributeKind.canvas,
          sourceUrl: Uri.parse(
            'https://rr1---sn-test.googlevideo.com/videoplayback?id=63UJL8AVkDU',
          ),
        );
        expect(blockedGoogleVideo, isNull);
        expect(posted, isEmpty);

        // 2. Sends clean 11-char youtubeVideoId and deduplicates repeat calls.
        final accepted = await client.contributeVisual(
          title: 'Ni Contigo Ni Sin Ti',
          artist: 'Grupo Historia',
          kind: MediaVaultContributeKind.canvas,
          youtubeVideoId: 'https://www.youtube.com/watch?v=63UJL8AVkDU',
        );
        expect(accepted, 'accepted');
        expect(posted, hasLength(1));
        expect(posted.single['youtubeVideoId'], '63UJL8AVkDU');
        expect(posted.single.containsKey('sourceUrl'), isFalse);
        expect(posted.single['canonicalKey'], 'ni contigo ni sin ti|grupo historia');

        // Second call for the same track+kind is deduplicated locally (0 HTTP).
        final duplicate = await client.contributeVisual(
          title: 'Ni Contigo Ni Sin Ti',
          artist: 'Grupo Historia',
          kind: MediaVaultContributeKind.canvas,
          youtubeVideoId: '63UJL8AVkDU',
        );
        expect(duplicate, isNull);
        expect(posted, hasLength(1));

        // 3. Album-level animated cover deduplicates across sibling tracks.
        final animStatus = await client.contributeVisual(
          title: 'Moscow Mule',
          artist: 'Bad Bunny',
          album: 'Un Verano Sin Ti',
          kind: MediaVaultContributeKind.animated,
          sourceUrl: Uri.parse('https://mvod.itunes.apple.com/loop.mp4'),
        );
        expect(animStatus, 'accepted');
        expect(posted, hasLength(2));
        expect(posted.last['albumKey'], 'un verano sin ti|bad bunny');

        final siblingAnim = await client.contributeVisual(
          title: 'Tití Me Preguntó',
          artist: 'Bad Bunny',
          album: 'Un Verano Sin Ti',
          kind: MediaVaultContributeKind.animated,
          sourceUrl: Uri.parse('https://mvod.itunes.apple.com/loop.mp4'),
        );
        expect(siblingAnim, isNull);
        expect(posted, hasLength(2));

        // 4. HTTP 429 is swallowed silently and never trips the main circuit.
        nextStatus = 429;
        final limited = await client.contributeVisual(
          title: 'Stay With Me',
          artist: 'Sam Smith',
          kind: MediaVaultContributeKind.cover,
          coverUrl:
              'https://is1-ssl.mzstatic.com/image/thumb/x/1200x1200bb.jpg',
        );
        expect(limited, isNull);
        expect(client.isCircuitOpen, isFalse);
      },
    );
  });

  group('UnifiedVisualResolver (Single-Decision Cascade)', () {
    test(
      'selects Vault Canvas deterministically in canvas mode and skips video in hdCover mode',
      () async {
        final vault = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'tok',
          httpGet: (uri, headers, timeout) async => (
            statusCode: 200,
            body: jsonEncode(<String, dynamic>{
              'found': true,
              'canonicalKey': 'titi me pregunto|bad bunny',
              'winner': 'canvas',
              'canvas': <String, dynamic>{
                'sha256': 'cv1',
                'mimeType': 'video/mp4',
                'bytes': 1500000,
                'width': 720,
                'height': 1280,
                'url': '/v1/media/blob/canvas/cv1',
              },
              'animated': <String, dynamic>{
                'sha256': 'an1',
                'mimeType': 'video/mp4',
                'bytes': 1100000,
                'width': 720,
                'height': 960,
                'url': '/v1/media/blob/canvas/an1',
              },
            }),
          ),
        );

        final resolver = UnifiedVisualResolver(
          mediaVault: vault,
          spotifyCanvas: SpotifyCanvasResolver(fetchJson: (_) async => null),
          videoPreview: VideoPreviewResolver(
            fetchJson: (_) async => null,
            persistToDisk: false,
          ),
          appleAnimated: AppleAnimatedArtworkResolver(
            fetchJson: (_) async => null,
            fetchText: (_) async => null,
            persistToDisk: false,
          ),
        );

        final canvasDecision = await resolver.resolve(
          title: 'Tití Me Preguntó',
          artist: 'Bad Bunny',
          mode: UnifiedVisualMode.canvas,
        );
        expect(canvasDecision.winner, UnifiedVisualWinner.canvas);
        expect(canvasDecision.timedOutToCover, isFalse);
        expect(
          canvasDecision.videoUrl.toString(),
          'https://api.inutix.com/v1/media/blob/canvas/cv1',
        );

        final hdDecision = await resolver.resolve(
          title: 'Tití Me Preguntó',
          artist: 'Bad Bunny',
          mode: UnifiedVisualMode.hdCover,
        );
        expect(hdDecision.winner, UnifiedVisualWinner.hdCover);
        expect(hdDecision.videoUrl, isNull);
      },
    );

    test(
      'enforces hard decision budget and locks to hdCover with timedOutToCover when remote lookup stalls',
      () async {
        final slowCompleter = Completer<({int statusCode, String body})?>();
        final vault = InutixMediaVaultClient(
          baseUrls: const <String>['https://api.inutix.com'],
          bearerTokenProvider: () => 'tok',
          httpGet: (uri, headers, timeout) => slowCompleter.future,
        );

        final resolver = UnifiedVisualResolver(
          mediaVault: vault,
          spotifyCanvas: SpotifyCanvasResolver(
            fetchJson: (_) => Completer<Map<String, dynamic>?>().future,
          ),
          videoPreview: VideoPreviewResolver(
            fetchJson: (_) => Completer<Map<String, dynamic>?>().future,
            persistToDisk: false,
          ),
          appleAnimated: AppleAnimatedArtworkResolver(
            fetchJson: (_) => Completer<Map<String, dynamic>?>().future,
            fetchText: (_) => Completer<String?>().future,
            persistToDisk: false,
          ),
          normalDecisionBudget: const Duration(milliseconds: 60),
          slowNetworkDecisionBudget: const Duration(milliseconds: 40),
        );

        final sw = Stopwatch()..start();
        final decision = await resolver.resolve(
          title: 'Slow Track',
          artist: 'Slow Artist',
          mode: UnifiedVisualMode.canvas,
        );
        sw.stop();

        expect(decision.winner, UnifiedVisualWinner.hdCover);
        expect(decision.timedOutToCover, isTrue);
        expect(decision.videoUrl, isNull);
        expect(sw.elapsedMilliseconds, lessThan(400));

        // Release pending completer so test teardown stays clean.
        slowCompleter.complete(null);
      },
    );

    test(
      'promotes already-cached Apple Animated Cover on Frame 0 in canvas mode when Canvas is not cached yet',
      () async {
        final vault = InutixMediaVaultClient(
          baseUrls: const <String>[],
          bearerTokenProvider: () => '',
        );
        final apple = AppleAnimatedArtworkResolver(
          fetchJson: (uri) async {
            if (uri.host == 'artwork.m8tec.top') {
              return <String, dynamic>{
                'artist': 'Bad Bunny',
                'album': 'DtMF Album',
                'url_tall': 'https://mvod.itunes.apple.com/dtmf_anim.m3u8',
              };
            }
            return null;
          },
          fetchText: (uri) async {
            if (uri.path.endsWith('dtmf_anim.m3u8')) {
              return '#EXTM3U\n'
                  '#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=720x960,CODECS="avc1.640028"\n'
                  'dtmf_720p.m3u8\n';
            }
            return '#EXTM3U\n#EXT-X-MAP:URI="dtmf_720p.mp4"\n';
          },
          persistToDisk: false,
        );

        // Pre-populate Apple animated cache as if already cached on device.
        await apple.resolve(
          const AppleAnimatedArtworkTrack(
            title: 'DtMF',
            artist: 'Bad Bunny',
            album: 'DtMF Album',
            duration: Duration.zero,
            preferVertical: true,
          ),
        );

        final resolver = UnifiedVisualResolver(
          mediaVault: vault,
          spotifyCanvas: SpotifyCanvasResolver(fetchJson: (_) async => null),
          videoPreview: VideoPreviewResolver(
            fetchJson: (_) async => null,
            persistToDisk: false,
          ),
          appleAnimated: apple,
        );

        final frame0 = resolver.peekCached(
          title: 'DtMF',
          artist: 'Bad Bunny',
          album: 'DtMF Album',
          mode: UnifiedVisualMode.canvas,
        );
        expect(frame0, isNotNull);
        expect(frame0!.winner, UnifiedVisualWinner.animatedCover);
        expect(frame0.fromCache, isTrue);
        expect(
          frame0.videoUrl.toString(),
          'https://mvod.itunes.apple.com/dtmf_720p.mp4',
        );
      },
    );
  });
}

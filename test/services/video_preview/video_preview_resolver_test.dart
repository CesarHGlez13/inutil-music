import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/services/video_preview/video_preview_resolver.dart';
import 'package:inutil_music/services/youtube_music/innertube_search_service.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_client_profile.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_playback_service.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_stream_models.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_stream_validator.dart';

void main() {
  group('VideoPreviewResolver', () {
    test(
      'parses iTunes musicVideo payload and upgrades artwork resolution',
      () {
        final clips = VideoPreviewResolver.parseItunesMusicVideoResults({
          'resultCount': 2,
          'results': [
            {
              'trackName': 'De Los Besos Que Te Di',
              'artistName': 'Christian Nodal',
              'primaryGenreName': 'Música Mexicana',
              'previewUrl':
                  'https://video-ssl.itunes.apple.com/assets/clip1.m4v',
              'artworkUrl100':
                  'https://is1-ssl.mzstatic.com/image/thumb/x/100x100bb.jpg',
              'trackTimeMillis': 167000,
            },
            {
              'trackName': 'Sin preview',
              'artistName': 'Christian Nodal',
              'previewUrl': null,
            },
          ],
        });

        expect(clips, hasLength(1));
        expect(clips.first.title, 'De Los Besos Que Te Di');
        expect(clips.first.artist, 'Christian Nodal');
        expect(
          clips.first.videoUrl,
          Uri.parse('https://video-ssl.itunes.apple.com/assets/clip1.m4v'),
        );
        expect(
          clips.first.artworkUrl,
          'https://is1-ssl.mzstatic.com/image/thumb/x/600x600bb.jpg',
        );
        expect(clips.first.tags, contains('#música mexicana'));
        expect(clips.first.duration, const Duration(milliseconds: 167000));
      },
    );

    test(
      'resolveForTrack matches exact track and caches subsequent lookups',
      () async {
        var calls = 0;
        final resolver = VideoPreviewResolver(
          fetchJson: (uri) async {
            calls++;
            return {
              'results': [
                {
                  'trackName': 'Otra Canción',
                  'artistName': 'Christian Nodal',
                  'previewUrl': 'https://video-ssl.itunes.apple.com/other.m4v',
                },
                {
                  'trackName': 'De Los Besos Que Te Di',
                  'artistName': 'Christian Nodal',
                  'previewUrl': 'https://video-ssl.itunes.apple.com/besos.m4v',
                },
              ],
            };
          },
        );

        final first = await resolver.resolveForTrack(
          title: 'De Los Besos Que Te Di',
          artist: 'Christian Nodal',
        );
        final second = await resolver.resolveForTrack(
          title: 'De Los Besos Que Te Di',
          artist: 'Christian Nodal',
        );

        expect(
          first?.videoUrl.toString(),
          'https://video-ssl.itunes.apple.com/besos.m4v',
        );
        expect(second, equals(first));
        expect(calls, 1);
      },
    );

    test(
      'resolveClipsForArtist filters unrelated artists and deduplicates titles',
      () async {
        final resolver = VideoPreviewResolver(
          fetchJson: (_) async => {
            'results': [
              {
                'trackName': 'Adiós Amor',
                'artistName': 'Christian Nodal',
                'previewUrl': 'https://video-ssl.itunes.apple.com/a1.m4v',
              },
              {
                'trackName': 'Adiós Amor',
                'artistName': 'Christian Nodal',
                'previewUrl': 'https://video-ssl.itunes.apple.com/a2.m4v',
              },
              {
                'trackName': 'Cover Tribute',
                'artistName': 'Banda Ajena',
                'previewUrl': 'https://video-ssl.itunes.apple.com/other.m4v',
              },
              {
                'trackName': 'Se Me Olvidó',
                'artistName': 'Christian Nodal',
                'previewUrl': 'https://video-ssl.itunes.apple.com/s1.m4v',
              },
            ],
          },
        );

        final clips = await resolver.resolveClipsForArtist(
          artistName: 'Christian Nodal',
        );
        expect(clips.map((c) => c.title), ['Adiós Amor', 'Se Me Olvidó']);
      },
    );

    test('returns null/empty cleanly when network fails', () async {
      final resolver = VideoPreviewResolver(
        fetchJson: (_) async => throw StateError('offline'),
      );

      expect(
        await resolver.resolveForTrack(title: 'Test', artist: 'Artist'),
        isNull,
      );
      expect(
        await resolver.resolveClipsForArtist(artistName: 'Artist'),
        isEmpty,
      );
    });

    test(
      'resolveForTrack never borrows a different song video from the same artist when exact track has no clip',
      () async {
        final resolverWithSameArtist = VideoPreviewResolver(
          fetchJson: (_) async => {
            'results': [
              {
                'trackName': 'Y Tú',
                'artistName': 'Julión Álvarez y su Norteño Banda',
                'previewUrl': 'https://video-ssl.itunes.apple.com/ytu.m4v',
              },
              {
                'trackName': 'Te Hubieras Ido Antes',
                'artistName': 'Julión Álvarez y su Norteño Banda',
                'previewUrl': 'https://video-ssl.itunes.apple.com/antes.m4v',
              },
            ],
          },
        );

        final resolvedSameArtist = await resolverWithSameArtist.resolveForTrack(
          title: 'Lo Tienes Todo',
          artist: 'Julión Álvarez y su Norteño Banda',
        );
        expect(resolvedSameArtist, isNull);

        final resolverWithUnrelated = VideoPreviewResolver(
          fetchJson: (_) async => {
            'results': [
              {
                'trackName': 'Canción Random',
                'artistName': 'Otro Artista Ajeno',
                'previewUrl': 'https://video-ssl.itunes.apple.com/wrong.m4v',
              },
            ],
          },
        );

        final resolvedUnrelated = await resolverWithUnrelated.resolveForTrack(
          title: 'Perdonarte ¿Para Qué?',
          artist: 'Christian Nodal',
        );
        expect(resolvedUnrelated, isNull);
      },
    );

    test(
      'resolveForTrack finds exact match via title-only search when combined query returns nothing',
      () async {
        var queryCount = 0;
        // Combined "Artist Title" → empty; title-only → has the exact match.
        final resolver = VideoPreviewResolver(
          fetchJson: (uri) async {
            queryCount++;
            final term = uri.queryParameters['term'] ?? '';
            if (term == 'Christian Nodal Perdonarte Para Que' ||
                term == 'Christian Nodal') {
              return {'results': <dynamic>[]};
            }
            // title-only query
            return {
              'results': [
                {
                  'trackName': 'Perdonarte Para Que',
                  'artistName': 'Christian Nodal',
                  'previewUrl':
                      'https://video-ssl.itunes.apple.com/perdonarte.m4v',
                },
              ],
            };
          },
        );

        final resolved = await resolver.resolveForTrack(
          title: 'Perdonarte Para Que',
          artist: 'Christian Nodal',
        );

        expect(
          resolved?.videoUrl.toString(),
          'https://video-ssl.itunes.apple.com/perdonarte.m4v',
        );
        // Combined + title-only searches fired (artist-only not needed).
        expect(queryCount, 2);
      },
    );

    test(
      'resolveForTrack finds exact match via artist-only search when combined and title queries return nothing',
      () async {
        var queryCount = 0;
        final resolver = VideoPreviewResolver(
          fetchJson: (uri) async {
            queryCount++;
            final term = uri.queryParameters['term'] ?? '';
            if (term.contains('Nodal') && term.contains('Besos')) {
              return {'results': <dynamic>[]};
            }
            if (term == 'De Los Besos Que Te Di') {
              return {'results': <dynamic>[]};
            }
            // artist-only query returns the right clip
            return {
              'results': [
                {
                  'trackName': 'De Los Besos Que Te Di',
                  'artistName': 'Christian Nodal',
                  'previewUrl': 'https://video-ssl.itunes.apple.com/besos.m4v',
                },
              ],
            };
          },
        );

        final resolved = await resolver.resolveForTrack(
          title: 'De Los Besos Que Te Di',
          artist: 'Christian Nodal',
        );

        expect(
          resolved?.videoUrl.toString(),
          'https://video-ssl.itunes.apple.com/besos.m4v',
        );
        expect(queryCount, 3); // combined + title-only + artist-only
      },
    );

    test(
      'resolveForTrack still returns null when extended searches return only wrong artist',
      () async {
        final resolver = VideoPreviewResolver(
          fetchJson: (_) async => {
            'results': [
              {
                'trackName': 'De Los Besos Que Te Di',
                'artistName': 'Artista Incorrecto',
                'previewUrl': 'https://video-ssl.itunes.apple.com/wrong.m4v',
              },
            ],
          },
        );

        final resolved = await resolver.resolveForTrack(
          title: 'De Los Besos Que Te Di',
          artist: 'Christian Nodal',
        );

        expect(resolved, isNull);
      },
    );

    test(
      'resolveForTrack falls back to YouTube progressive video format when iTunes has no clip',
      () async {
        final fakePlayback = _FakePlaybackService(
          resolvedAudio: InnerTubeResolvedAudio(
            videoId: 'yt123',
            uri: Uri.parse('https://googlevideo.com/videoplayback?id=yt123'),
            headers: const {},
            profile: InnerTubeClientRegistry.androidSdkless,
            format: InnerTubeAudioFormat(
              source: InnerTubeFormatSource.formats,
              itag: 18,
              uri: Uri.parse('https://googlevideo.com/videoplayback?id=yt123'),
              mimeType: 'video/mp4',
              container: 'mp4',
              codecs: const ['avc1.42001E', 'mp4a.40.2'],
              bitrate: 500000,
            ),
            expiresAt: DateTime.now().add(const Duration(hours: 4)),
            resolutionElapsed: const Duration(milliseconds: 100),
            probe: const InnerTubeStreamProbe(
              statusCode: 206,
              elapsed: Duration(milliseconds: 30),
              probedOffset: 0,
              receivedBytes: 32768,
              contentLength: 2000000,
            ),
          ),
        );

        final resolver = VideoPreviewResolver(
          fetchJson: (_) async => {'results': []},
          innerTubePlayback: fakePlayback,
        );

        final resolved = await resolver.resolveForTrack(
          title: 'Song Without Itunes Clip',
          artist: 'Some Artist',
          videoId: 'yt123',
        );

        expect(resolved, isNotNull);
        expect(
          resolved!.videoUrl.toString(),
          'https://googlevideo.com/videoplayback?id=yt123',
        );
        expect(resolved.tags, contains('#video canvas'));
      },
    );

    test(
      'resolveForTrack resolves YouTube adaptive video-only H.264 720p stream via resolveVideo',
      () async {
        final fakePlayback = _FakeVideoOnlyPlaybackService(
          resolvedVideo: InnerTubeResolvedAudio(
            videoId: '63UJL8AVkDU',
            uri: Uri.parse(
              'https://rr1---sn-test.googlevideo.com/videoplayback?id=63UJL8AVkDU&itag=136',
            ),
            headers: const {},
            profile: InnerTubeClientRegistry.androidSdkless,
            format: InnerTubeAudioFormat(
              source: InnerTubeFormatSource.adaptiveFormats,
              itag: 136,
              uri: Uri.parse(
                'https://rr1---sn-test.googlevideo.com/videoplayback?id=63UJL8AVkDU&itag=136',
              ),
              mimeType: 'video/mp4',
              container: 'mp4',
              codecs: const ['avc1.4d401f'],
              bitrate: 1850000,
              videoWidth: 1280,
              videoHeight: 720,
              qualityLabel: '720p',
            ),
            expiresAt: DateTime.now().add(const Duration(hours: 4)),
            resolutionElapsed: const Duration(milliseconds: 85),
            probe: const InnerTubeStreamProbe(
              statusCode: 206,
              elapsed: Duration(milliseconds: 25),
              probedOffset: 0,
              receivedBytes: 32768,
              contentLength: 18000000,
            ),
          ),
        );

        final resolver = VideoPreviewResolver(
          fetchJson: (_) async => {'results': []},
          innerTubePlayback: fakePlayback,
        );

        final resolved = await resolver.resolveForTrack(
          title: 'Ni Contigo Ni Sin Ti',
          artist: 'Grupo Historia',
          videoId: 'https://www.youtube.com/watch?v=63UJL8AVkDU',
        );

        expect(resolved, isNotNull);
        expect(fakePlayback.requestedIds, ['63UJL8AVkDU']);
        expect(
          resolved!.videoUrl.toString(),
          contains('itag=136'),
        );
      },
    );

    test(
      'resolveForTrack YouTube video search matches exact "Artist - Title (Video Oficial)" and rejects medleys/other songs',
      () async {
        final fakePlayback = _FakeVideoOnlyPlaybackService(
          resolvedVideo: InnerTubeResolvedAudio(
            videoId: 'exactLoTienes',
            uri: Uri.parse(
              'https://rr1---sn-test.googlevideo.com/videoplayback?id=exactLoTienes&itag=136',
            ),
            headers: const {},
            profile: InnerTubeClientRegistry.androidSdkless,
            format: InnerTubeAudioFormat(
              source: InnerTubeFormatSource.adaptiveFormats,
              itag: 136,
              uri: Uri.parse(
                'https://rr1---sn-test.googlevideo.com/videoplayback?id=exactLoTienes&itag=136',
              ),
              mimeType: 'video/mp4',
              container: 'mp4',
              codecs: const ['avc1.4d401f'],
              bitrate: 1850000,
              videoWidth: 1280,
              videoHeight: 720,
              qualityLabel: '720p',
            ),
            expiresAt: DateTime.now().add(const Duration(hours: 4)),
            resolutionElapsed: const Duration(milliseconds: 85),
            probe: const InnerTubeStreamProbe(
              statusCode: 206,
              elapsed: Duration(milliseconds: 25),
              probedOffset: 0,
              receivedBytes: 32768,
              contentLength: 18000000,
            ),
          ),
        );

        final fakeCatalog = _FakeVideoCatalog(
          videos: [
            InnerTubeSong(
              videoId: 'wrongSongId',
              title: 'Julión Álvarez y su Norteño Banda - Y Tú (Video Oficial)',
              artists: const ['Julión Álvarez y su Norteño Banda'],
            ),
            InnerTubeSong(
              videoId: 'medleyId001',
              title: 'Popurrí Julión Álvarez: Y Tú / Lo Tienes Todo',
              artists: const ['Julión Álvarez y su Norteño Banda'],
            ),
            InnerTubeSong(
              videoId: 'wrongArtId1',
              title: 'Lo Tienes Todo (Video Oficial)',
              artists: const ['Abraham Vazquez'],
            ),
            InnerTubeSong(
              videoId: 'exactLoTienes',
              title:
                  'Julión Álvarez y su Norteño Banda - Lo Tienes Todo (Video Oficial)',
              artists: const ['Julión Álvarez y su Norteño Banda'],
            ),
          ],
        );

        final resolver = VideoPreviewResolver(
          fetchJson: (_) async => {'results': []},
          innerTubePlayback: fakePlayback,
          catalog: fakeCatalog,
        );

        final resolved = await resolver.resolveForTrack(
          title: 'Lo Tienes Todo',
          artist: 'Julión Álvarez y su Norteño Banda',
        );

        expect(resolved, isNotNull);
        expect(fakePlayback.requestedIds, ['exactLoTienes']);
        expect(resolved!.youtubeVideoId, 'exactLoTienes');

        // When YouTube only returns unrelated songs by the same artist, return null.
        final wrongOnlyPlayback = _FakeVideoOnlyPlaybackService(
          resolvedVideo: fakePlayback.resolvedVideo,
        );
        final wrongOnlyResolver = VideoPreviewResolver(
          fetchJson: (_) async => {'results': []},
          innerTubePlayback: wrongOnlyPlayback,
          catalog: _FakeVideoCatalog(
            videos: [
              InnerTubeSong(
                videoId: 'wrongSongId',
                title: 'Y Tú (Video Oficial)',
                artists: const ['Julión Álvarez y su Norteño Banda'],
              ),
            ],
          ),
        );
        final none = await wrongOnlyResolver.resolveForTrack(
          title: 'Lo Tienes Todo',
          artist: 'Julión Álvarez y su Norteño Banda',
        );
        expect(none, isNull);
        expect(wrongOnlyPlayback.requestedIds, isEmpty);
      },
    );

    test(
      'resolveOfficialYouTubeVideosForTrack matches label-channel official music video, preserves headers, and ranks above Topic/Audio',
      () async {
        final fakePlayback = _FakeVideoOnlyPlaybackService(
          resolvedVideo: InnerTubeResolvedAudio(
            videoId: 'foundUOffMV',
            uri: Uri.parse(
              'https://rr2---sn-test.googlevideo.com/videoplayback?id=foundUOffMV&itag=136',
            ),
            headers: const {'User-Agent': 'com.google.android.youtube/19.29.37'},
            profile: InnerTubeClientRegistry.androidSdkless,
            format: InnerTubeAudioFormat(
              source: InnerTubeFormatSource.adaptiveFormats,
              itag: 136,
              uri: Uri.parse(
                'https://rr2---sn-test.googlevideo.com/videoplayback?id=foundUOffMV&itag=136',
              ),
              mimeType: 'video/mp4',
              container: 'mp4',
              codecs: const ['avc1.4d401f'],
              bitrate: 1850000,
              videoWidth: 1280,
              videoHeight: 720,
              qualityLabel: '720p',
            ),
            expiresAt: DateTime.now().add(const Duration(hours: 4)),
            resolutionElapsed: const Duration(milliseconds: 85),
            probe: const InnerTubeStreamProbe(
              statusCode: 206,
              elapsed: Duration(milliseconds: 25),
              probedOffset: 0,
              receivedBytes: 32768,
              contentLength: 18000000,
            ),
          ),
        );

        final fakeCatalog = _FakeVideoCatalog(
          videos: [
            InnerTubeSong(
              videoId: 'topicArt001',
              title: 'Found U (Official Audio)',
              artists: const ['DIMMI - Topic'],
            ),
            InnerTubeSong(
              videoId: 'foundUOffMV',
              title: 'DIMMI & Zeeba - Found U (Official Music Video)',
              artists: const ['Armada Music TV'],
            ),
          ],
        );

        final resolver = VideoPreviewResolver(
          fetchJson: (_) async => {'results': []},
          innerTubePlayback: fakePlayback,
          catalog: fakeCatalog,
        );

        final clips = await resolver.resolveOfficialYouTubeVideosForTrack(
          title: 'Found U',
          artist: 'Dimmi, Zeeba',
          videoId: 'topicArt001',
        );

        expect(clips, isNotEmpty);
        expect(clips.first.youtubeVideoId, 'foundUOffMV');
        expect(clips.first.isFullYouTubeVideo, isTrue);
        expect(
          clips.first.headers['User-Agent'],
          'com.google.android.youtube/19.29.37',
        );
      },
    );

    test(
      'orderPreferredInnerTubeVideos picks 720p H.264 adaptive MP4 on Wi-Fi and 480p on slow networks',
      () {
        final f360Muxed = InnerTubeAudioFormat(
          source: InnerTubeFormatSource.formats,
          itag: 18,
          uri: Uri.parse('https://googlevideo.com/360'),
          mimeType: 'video/mp4',
          container: 'mp4',
          codecs: const ['avc1.42001E', 'mp4a.40.2'],
          bitrate: 500000,
          videoWidth: 640,
          videoHeight: 360,
        );
        final f480Adaptive = InnerTubeAudioFormat(
          source: InnerTubeFormatSource.adaptiveFormats,
          itag: 135,
          uri: Uri.parse('https://googlevideo.com/480'),
          mimeType: 'video/mp4',
          container: 'mp4',
          codecs: const ['avc1.4d401e'],
          bitrate: 900000,
          videoWidth: 854,
          videoHeight: 480,
        );
        final f720Adaptive = InnerTubeAudioFormat(
          source: InnerTubeFormatSource.adaptiveFormats,
          itag: 136,
          uri: Uri.parse('https://googlevideo.com/720'),
          mimeType: 'video/mp4',
          container: 'mp4',
          codecs: const ['avc1.4d401f'],
          bitrate: 1900000,
          videoWidth: 1280,
          videoHeight: 720,
        );
        final f720Vp9 = InnerTubeAudioFormat(
          source: InnerTubeFormatSource.adaptiveFormats,
          itag: 247,
          uri: Uri.parse('https://googlevideo.com/720vp9'),
          mimeType: 'video/webm',
          container: 'webm',
          codecs: const ['vp9'],
          bitrate: 1500000,
          videoWidth: 1280,
          videoHeight: 720,
        );

        final hdOrder = orderPreferredInnerTubeVideos(
          [f360Muxed, f480Adaptive, f720Vp9, f720Adaptive],
          targetHeight: 720,
        );
        expect(hdOrder.first.itag, 136);

        final slowOrder = orderPreferredInnerTubeVideos(
          [f360Muxed, f480Adaptive, f720Vp9, f720Adaptive],
          targetHeight: 480,
        );
        expect(slowOrder.first.itag, 135);
      },
    );
  });
}

class _FakeVideoOnlyPlaybackService extends Fake
    implements InnerTubePlaybackService {
  _FakeVideoOnlyPlaybackService({required this.resolvedVideo});

  final InnerTubeResolvedAudio resolvedVideo;
  final List<String> requestedIds = [];

  @override
  Future<InnerTubeResolvedAudio> resolveVideo(
    String videoReference, {
    InnerTubeContinuation? shouldContinue,
  }) async {
    requestedIds.add(videoReference);
    return resolvedVideo;
  }
}

class _FakeVideoCatalog extends Fake implements InnerTubeSearchService {
  _FakeVideoCatalog({required this.videos});

  final List<InnerTubeSong> videos;

  @override
  Future<List<InnerTubeSong>> searchVideos(
    String query, {
    int limit = 20,
  }) async => videos;
}

class _FakePlaybackService extends Fake implements InnerTubePlaybackService {
  _FakePlaybackService({required this.resolvedAudio});

  final InnerTubeResolvedAudio resolvedAudio;

  @override
  Future<InnerTubeResolvedAudio> resolve(
    String videoReference, {
    bool skipPrimary = false,
    bool requireAudioOnly = false,
    Set<String> excludedProfileKeys = const <String>{},
    InnerTubeContinuation? shouldContinue,
  }) async {
    return resolvedAudio;
  }
}

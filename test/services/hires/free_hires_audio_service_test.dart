import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/local_track.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/skins/skin_data_bridge.dart';
import 'package:inutil_music/services/audio_output/audio_output_service.dart';
import 'package:inutil_music/services/audio_sources/audio_format_details.dart';
import 'package:inutil_music/services/hires/free_hires_audio_service.dart';
import 'package:inutil_music/services/player/player_service.dart';

class _StubQualityController extends PlayerController {
  _StubQualityController({this.localTrack, this.remoteTrack});

  final LocalTrack? localTrack;
  final TrackInfo? remoteTrack;

  @override
  LocalTrack? currentLocalTrackFor(String? trackId) => localTrack;

  @override
  TrackInfo? currentRemoteTrackFor(String? sourceUrl) => remoteTrack;
}

void main() {
  group('FreeHiResAudioService', () {
    test('exposes 6 verified HTTPS Radio Paradise FLAC stations', () {
      expect(FreeHiResAudioService.radioParadiseStations.length, 6);
      for (final station in FreeHiResAudioService.radioParadiseStations) {
        expect(station.streamUrl, startsWith('https://stream.radioparadise.com/'));
        expect(station.formatBadge, contains('FLAC'));
      }
    });

    test('buildStationTrack enriches metadata from Radio Paradise now_playing', () async {
      final service = FreeHiResAudioService(
        jsonFetcher: (uri) async {
          expect(uri.host, 'api.radioparadise.com');
          return <String, dynamic>{
            'title': 'Teardrop',
            'artist': 'Massive Attack',
            'album': 'Mezzanine',
            'cover': 'https://img.radioparadise.com/covers/l/123.jpg',
          };
        },
      );
      final station = FreeHiResAudioService.radioParadiseStations.first;
      final nowPlaying = await service.fetchRadioParadiseNowPlaying(station.channelId);
      final track = service.buildStationTrack(station, nowPlaying: nowPlaying);

      expect(track.title, 'Teardrop');
      expect(track.artist, contains('Massive Attack'));
      expect(track.streamSource, 'hires_radio');
      expect(track.streamExtension, 'flac');
      expect(track.streamUrl, station.streamUrl);
      expect(track.thumbnailUrl, 'https://img.radioparadise.com/covers/l/123.jpg');
    });

    test('searchArchiveFlac and loadArchiveFlacTracks parse 24-bit and 16-bit FLAC', () async {
      final service = FreeHiResAudioService(
        jsonFetcher: (uri) async {
          if (uri.path == '/advancedsearch.php') {
            return <String, dynamic>{
              'response': <String, dynamic>{
                'docs': [
                  {
                    'identifier': 'gd1977-05-08.flac24',
                    'title': 'Cornell 77 Live',
                    'creator': ['Grateful Dead'],
                    'downloads': 50000,
                  },
                ],
              },
            };
          }
          if (uri.path == '/metadata/gd1977-05-08.flac24') {
            return <String, dynamic>{
              'files': [
                {'name': 'cover.jpg', 'format': 'JPEG'},
                {
                  'name': '01 Scarlet Begonias.flac',
                  'title': 'Scarlet Begonias',
                  'format': '24bit Flac',
                  'length': '542.5',
                },
                {
                  'name': '02 Fire on the Mountain.flac',
                  'format': 'Flac',
                  'length': '11:04',
                },
              ],
            };
          }
          return null;
        },
      );

      final releases = await service.searchArchiveFlac('grateful dead');
      expect(releases, hasLength(1));
      expect(releases.first.creator, 'Grateful Dead');

      final tracks = await service.loadArchiveFlacTracks(releases.first);
      expect(tracks, hasLength(2));
      expect(tracks[0].streamSource, 'archive_flac');
      expect(tracks[0].streamClientProfileKey, 'archive-24bit-flac');
      expect(
        tracks[0].streamUrl,
        'https://archive.org/download/gd1977-05-08.flac24/01%20Scarlet%20Begonias.flac',
      );
      expect(tracks[0].duration, const Duration(milliseconds: 542500));
      expect(tracks[1].streamClientProfileKey, 'archive-16bit-flac');
      expect(tracks[1].duration, const Duration(minutes: 11, seconds: 4));
    });
  });

  group('AudioFormatDetails & AudioOutputState spatial/Hi-Res detection', () {
    test('AudioFormatDetails detects verified Hi-Res and Dolby Atmos honestly', () {
      const hiRes = AudioFormatDetails(
        codec: 'flac',
        mimeType: 'audio/flac',
        sampleRate: 96000,
        bitDepth: 24,
      );
      expect(hiRes.isLossless, isTrue);
      expect(hiRes.isHiRes, isTrue);
      expect(hiRes.hasVerifiedDolbyAtmos, isFalse);

      const cdFlac = AudioFormatDetails(
        codec: 'flac',
        mimeType: 'audio/flac',
        sampleRate: 44100,
        bitDepth: 16,
      );
      expect(cdFlac.isLossless, isTrue);
      expect(cdFlac.isHiRes, isFalse);

      final atmos = AudioFormatDetails.fromMap(const {
        'codec': 'Dolby Atmos',
        'mimeType': 'audio/eac3-joc',
        'sampleRate': 48000,
        'channels': 6,
        'dolbyAtmos': true,
      });
      expect(atmos, isNotNull);
      expect(atmos!.hasVerifiedDolbyAtmos, isTrue);

      const opus = AudioFormatDetails(
        codec: 'opus',
        mimeType: 'audio/opus',
        sampleRate: 48000,
        bitrate: 128000,
      );
      expect(opus.isLossless, isFalse);
      expect(opus.isHiRes, isFalse);
      expect(opus.hasVerifiedDolbyAtmos, isFalse);
    });

    test('AudioOutputState parses Android Spatializer hardware telemetry', () {
      final state = AudioOutputState.fromMap(const {
        'supported': true,
        'spatialSupported': true,
        'spatialEnabled': true,
        'spatialAvailable': true,
        'spatialActive': true,
        'headTrackerAvailable': true,
        'dolbyAtmosOutputSupported': true,
      });
      expect(state.spatialSupported, isTrue);
      expect(state.spatialActive, isTrue);
      expect(state.headTrackerAvailable, isTrue);
      expect(state.dolbyAtmosOutputSupported, isTrue);
    });

    test('resolveSkinAudioQuality maps Hi-Res, Dolby Atmos, Radio FLAC and Opus honestly', () {
      final localAtmos = LocalTrack(
        id: 'local-atmos',
        title: 'Atmos Test',
        artist: 'Studio',
        filePath: '/music/test.m4a',
        addedAt: DateTime(2026),
        audioFormat: const AudioFormatDetails(
          codec: 'Dolby Atmos',
          mimeType: 'audio/eac3-joc',
          isDolbyAtmos: true,
        ),
      );
      final atmosQ = resolveSkinAudioQuality(
        controller: _StubQualityController(localTrack: localAtmos),
        snapshot: const PlayerSnapshot(
          status: PlayerStatus.playing,
          trackId: 'local-atmos',
          isRemote: false,
        ),
      );
      expect(atmosQ.isDolbyAtmos, isTrue);
      expect(atmosQ.studioBadge, 'DOLBY ATMOS');

      final localHiRes = LocalTrack(
        id: 'local-hires',
        title: 'Master',
        artist: 'Artist',
        filePath: '/music/master.flac',
        addedAt: DateTime(2026),
        audioFormat: const AudioFormatDetails(
          codec: 'FLAC',
          mimeType: 'audio/flac',
          sampleRate: 96000,
          bitDepth: 24,
        ),
      );
      final hiResQ = resolveSkinAudioQuality(
        controller: _StubQualityController(localTrack: localHiRes),
        snapshot: const PlayerSnapshot(
          status: PlayerStatus.playing,
          trackId: 'local-hires',
          isRemote: false,
        ),
      );
      expect(hiResQ.isHiRes, isTrue);
      expect(hiResQ.studioBadge, 'HI-RES · FLAC · 24-bit · 96 kHz');

      final radioTrack = FreeHiResAudioService().buildStationTrack(
        FreeHiResAudioService.radioParadiseStations.first,
      );
      final radioQ = resolveSkinAudioQuality(
        controller: _StubQualityController(remoteTrack: radioTrack),
        snapshot: PlayerSnapshot(
          status: PlayerStatus.playing,
          trackId: radioTrack.id,
          sourceUrl: radioTrack.url,
          isRemote: true,
        ),
      );
      expect(radioQ.isLossless, isTrue);
      expect(radioQ.studioBadge, 'LOSSLESS · FLAC 16/44.1');

      const archive24 = TrackInfo(
        id: 'a24',
        title: 'Live 24bit',
        artist: 'Band',
        url: 'https://archive.org/download/x/1.flac',
        streamUrl: 'https://archive.org/download/x/1.flac',
        streamSource: 'archive_flac',
        streamClientProfileKey: 'archive-24bit-flac',
      );
      final archiveQ = resolveSkinAudioQuality(
        controller: _StubQualityController(remoteTrack: archive24),
        snapshot: const PlayerSnapshot(
          status: PlayerStatus.playing,
          trackId: 'a24',
          sourceUrl: 'https://archive.org/download/x/1.flac',
          isRemote: true,
        ),
      );
      expect(archiveQ.isHiRes, isTrue);
      expect(archiveQ.studioBadge, 'HI-RES · FLAC 24-bit');
    });
  });
}

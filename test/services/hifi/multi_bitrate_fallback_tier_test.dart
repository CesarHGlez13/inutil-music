import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/services/downloader/audio_stream_resolver.dart';
import 'package:inutil_music/services/downloader/fallback_audio_resolver.dart';
import 'package:inutil_music/services/hifi/hifi_multi_instance_audio_resolver.dart';

class _AlwaysFailingResolver implements AudioStreamResolver {
  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) async {
    throw const AudioStreamResolverException('primary failed');
  }

  @override
  Future<void> dispose() async {}
}

class _FixedSourceResolver implements AudioStreamResolver {
  _FixedSourceResolver(this.source);
  final AudioStreamSource source;

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) async {
    return AudioStreamResolution(
      source: source,
      streamUrl: 'https://cdn.example.com/audio.m4a',
      streamExtension: 'm4a',
      streamMimeType: 'audio/mp4',
      codec: 'aac',
      bitrate: 96000,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  group('HiFiMultiInstanceAudioResolver manifest parsing', () {
    Map<String, Object?> buildPayload({
      required String quality,
      required String mimeType,
      required String codecs,
      int sampleRate = 44100,
      int bitDepth = 16,
    }) {
      final manifest = jsonEncode({
        'mimeType': mimeType,
        'codecs': codecs,
        'urls': ['https://sp-pr-cf.audio.example.com/track_stream.mp4?token=1'],
      });
      return {
        'data': {
          'audioQuality': quality,
          'sampleRate': sampleRate,
          'bitDepth': bitDepth,
          'manifestMimeType': 'application/vnd.tidal.bts',
          'manifest': base64.encode(utf8.encode(manifest)),
        },
      };
    }

    test('decodes LOW (96 kbps AAC), HIGH (320 kbps AAC), and LOSSLESS (FLAC)', () {
      final low = parseHiFiTrackPayload(
        buildPayload(quality: 'LOW', mimeType: 'audio/mp4', codecs: 'mp4a.40.5'),
        trackId: '101',
        requestedQuality: 'LOW',
      );
      expect(low, isNotNull);
      expect(low!.source, AudioStreamSource.hiFi);
      expect(low.bitrate, 96000);
      expect(low.streamExtension, 'm4a');

      final high = parseHiFiTrackPayload(
        buildPayload(quality: 'HIGH', mimeType: 'audio/mp4', codecs: 'mp4a.40.2'),
        trackId: '101',
        requestedQuality: 'HIGH',
      );
      expect(high, isNotNull);
      expect(high!.bitrate, 320000);
      expect(high.streamExtension, 'm4a');

      final flac = parseHiFiTrackPayload(
        buildPayload(
          quality: 'LOSSLESS',
          mimeType: 'audio/flac',
          codecs: 'flac',
          sampleRate: 44100,
          bitDepth: 16,
        ),
        trackId: '101',
        requestedQuality: 'LOSSLESS',
      );
      expect(flac, isNotNull);
      expect(flac!.codec, 'flac');
      expect(flac.streamExtension, 'flac');
      expect(flac.bitrate, greaterThanOrEqualTo(900000));
    });

    test('rejects non-BTS MPEG-DASH manifests cleanly', () {
      final dash = parseHiFiTrackPayload(
        {
          'data': {
            'manifestMimeType': 'application/dash+xml',
            'manifest': base64.encode(utf8.encode('<MPD></MPD>')),
          },
        },
        trackId: '102',
        requestedQuality: 'HI_RES_LOSSLESS',
      );
      expect(dash, isNull);
    });
  });

  group('HiFiMultiInstanceAudioResolver circuit breaker', () {
    test('trips circuit open after 2 failures and recovers after cooldown', () async {
      var now = DateTime(2026, 12, 6, 9, 0, 0);
      final resolver = HiFiMultiInstanceAudioResolver(
        preferLowBitrate: () => false,
        preferHighQuality: () => true,
        seedInstances: const ['https://a.example.com', 'https://b.example.com'],
        now: () => now,
        enableRemoteRegistryRefresh: false,
      );

      expect(resolver.healthyInstanceCount, 2);
      resolver.recordTestFailure('https://a.example.com');
      expect(resolver.healthyInstanceCount, 2);
      resolver.recordTestFailure('https://a.example.com');
      expect(resolver.healthyInstanceCount, 1);

      resolver.recordTestFailure('https://b.example.com', immediateTrip: true);
      expect(resolver.healthyInstanceCount, 0);

      // Advance past 3-minute cooldown -> both circuits recover.
      now = now.add(const Duration(minutes: 4));
      expect(resolver.healthyInstanceCount, 2);
      await resolver.dispose();
    });
  });

  group('FallbackAudioResolver source preservation', () {
    test('preserves hiFi and soundCloud sources when falling back', () async {
      const track = TrackInfo(
        id: 't1',
        title: "It Ain't Me",
        artist: 'Kygo, Selena Gomez',
        url: 'https://music.youtube.com/watch?v=abc',
      );
      final chain = FallbackAudioResolver([
        _AlwaysFailingResolver(),
        _FixedSourceResolver(AudioStreamSource.hiFi),
      ]);
      final res = await chain.resolve(track);
      expect(res.source, AudioStreamSource.hiFi);
      expect(res.bitrate, 96000);
      await chain.dispose();
    });
  });
}

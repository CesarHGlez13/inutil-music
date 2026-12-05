import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/errors/app_exception.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/player/remote_playback_retry_coordinator.dart';
import 'package:inutil_music/services/player/playback_network_pressure.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_playback_service.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_stream_models.dart';

void main() {
  tearDown(() {
    PlaybackNetworkPressure.instance.resetForTesting();
  });

  group('Red mediocre — PlaybackNetworkPressure & bitrate adaptable', () {
    test(
      'reportPlaybackStall mantiene modo ligero incluso ante un probe rápido',
      () {
        final pressure = PlaybackNetworkPressure.instance..resetForTesting();
        expect(pressure.preferLowBandwidth, isFalse);

        pressure.reportPlaybackStall(holdDuration: const Duration(minutes: 2));
        expect(pressure.preferLowBandwidth, isTrue);
        expect(pressure.isSlowNetwork, isTrue);
        expect(pressure.shouldDeferHeavyVisuals, isTrue);

        // Un probe pequeño de 2 KB que responda rápido NO debe apagar el latch.
        pressure.setSlowNetwork(false);
        expect(pressure.preferLowBandwidth, isTrue);
        expect(pressure.isSlowNetwork, isTrue);

        // Tras reproducción fluida sostenida sí se libera el modo ligero.
        pressure.reportHealthyPlayback();
        pressure.setSlowNetwork(false);
        expect(pressure.preferLowBandwidth, isFalse);
        expect(pressure.isSlowNetwork, isFalse);
      },
    );

    test('InnerTube selecciona Opus ligero <= 76 kbps tras un stall', () {
      final formats = <InnerTubeAudioFormat>[
        InnerTubeAudioFormat(
          source: InnerTubeFormatSource.adaptiveFormats,
          itag: 251,
          uri: Uri.parse('https://example.invalid/opus140'),
          mimeType: 'audio/webm; codecs="opus"',
          container: 'webm',
          codecs: const ['opus'],
          bitrate: 142000,
          averageBitrate: 138000,
        ),
        InnerTubeAudioFormat(
          source: InnerTubeFormatSource.adaptiveFormats,
          itag: 250,
          uri: Uri.parse('https://example.invalid/opus70'),
          mimeType: 'audio/webm; codecs="opus"',
          container: 'webm',
          codecs: const ['opus'],
          bitrate: 72000,
          averageBitrate: 68000,
        ),
        InnerTubeAudioFormat(
          source: InnerTubeFormatSource.adaptiveFormats,
          itag: 249,
          uri: Uri.parse('https://example.invalid/opus50'),
          mimeType: 'audio/webm; codecs="opus"',
          container: 'webm',
          codecs: const ['opus'],
          bitrate: 52000,
          averageBitrate: 49000,
        ),
      ];

      final normalChoice = selectPreferredInnerTubeAudio(formats);
      expect(normalChoice?.itag, 251);

      final mediocreNetChoice = selectPreferredInnerTubeAudio(
        formats,
        maxPreferredBitrate: InnerTubePlaybackService.lowBandwidthBitrateCap,
      );
      expect(mediocreNetChoice?.itag, 250);
    });

    test('buffering_stall se clasifica como error transitorio recuperable', () {
      const track = TrackInfo(
        id: 'vid_slow_1',
        title: 'Test Track',
        artist: 'Test Artist',
        url: 'https://music.youtube.com/watch?v=vid_slow_1',
        streamUrl: 'https://example.invalid/audio.webm',
      );
      const stallError = PlayerException(
        'Reproducción detenida por red lenta; reconectando con menor consumo.',
        code: 'buffering_stall',
      );

      expect(RemotePlaybackFailureClassifier.shouldRefresh(stallError), isTrue);
      expect(
        RemotePlaybackFailureClassifier.shouldRecover(track, stallError),
        isTrue,
      );
    });
  });
}

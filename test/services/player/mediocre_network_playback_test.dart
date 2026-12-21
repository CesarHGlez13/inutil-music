import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/errors/app_exception.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/player/remote_playback_retry_coordinator.dart';
import 'package:inutil_music/services/audio_sources/audio_network_monitor.dart';
import 'package:inutil_music/services/audio_sources/audio_source_policy.dart';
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

    test(
      'escalera de 4 niveles: survival (<=54k) en señal crítica, standard en datos y superior en Wi-Fi rápido',
      () {
        final pressure = PlaybackNetworkPressure.instance..resetForTesting();

        // 2 stalls seguidos en 60s -> modo supervivencia (<=54 kbps Opus)
        pressure.reportPlaybackStall();
        expect(pressure.currentTier, AdaptiveAudioTier.low);
        expect(pressure.adaptiveBitrateCapBps, 76000);
        expect(pressure.shouldDeferBackgroundCache, isTrue);

        pressure.reportPlaybackStall();
        expect(pressure.currentTier, AdaptiveAudioTier.survival);
        expect(pressure.adaptiveBitrateCapBps, 54000);

        // Cambio a Wi-Fi rápido -> libera el latch y desbloquea calidad superior
        pressure.recordTransportChange(AudioNetworkKind.wifi);
        expect(pressure.currentTier, AdaptiveAudioTier.superior);
        expect(pressure.preferSuperiorQuality, isTrue);
        expect(pressure.adaptiveBitrateCapBps, isNull);
        expect(pressure.shouldDeferBackgroundCache, isFalse);

        // Wi-Fi débil / congestionado (latencia 1100 ms) -> baja a low incluso en Wi-Fi
        pressure.recordObservedProbe(latency: const Duration(milliseconds: 1100));
        expect(pressure.currentTier, AdaptiveAudioTier.low);
        expect(pressure.preferLowBandwidth, isTrue);
        expect(pressure.preferSuperiorQuality, isFalse);

        // Cambio Wi-Fi -> Datos móviles -> arranca conservador en `low`
        // (<=76 kbps Opus) priorizando la pista sobre visuales y caché.
        pressure.reportHealthyPlayback();
        pressure.recordTransportChange(AudioNetworkKind.mobile);
        expect(pressure.isMobileData, isTrue);
        expect(pressure.currentTier, AdaptiveAudioTier.low);
        expect(pressure.adaptiveBitrateCapBps, 76000);
        expect(pressure.shouldDeferHeavyVisuals, isTrue);
        expect(pressure.shouldDeferBackgroundCache, isTrue);

        // Un probe celular rápido sin throughput verificado NO sube de golpe
        // a 160 kbps (evita bufferbloat en LTE con latencia engañosa).
        pressure.recordObservedProbe(latency: const Duration(milliseconds: 220));
        expect(pressure.currentTier, AdaptiveAudioTier.low);

        // Solo throughput celular alto verificado (>=160 KB/s y <=350 ms)
        // promueve a standard (160 kbps), manteniendo caché/visuales diferidos.
        pressure.recordObservedProbe(
          latency: const Duration(milliseconds: 200),
          bytesPerSecond: 200 * 1024,
        );
        expect(pressure.currentTier, AdaptiveAudioTier.standard);
        expect(pressure.adaptiveBitrateCapBps, 160000);
        expect(pressure.shouldDeferHeavyVisuals, isTrue);
        expect(pressure.shouldDeferBackgroundCache, isTrue);
      },
    );

    test(
      'AudioNetworkMonitor emite cambios Wi-Fi <-> Mobile <-> Offline en tiempo real',
      () async {
        final controller = StreamController<AudioNetworkKind>.broadcast();
        final monitor = AudioNetworkMonitor(
          reader: () async => AudioNetworkKind.mobile,
          changes: controller.stream,
        );
        addTearDown(() async {
          await monitor.dispose();
          await controller.close();
        });

        final seen = <AudioNetworkKind>[];
        final sub = monitor.changes.listen(seen.add);
        addTearDown(sub.cancel);

        controller.add(AudioNetworkKind.mobile);
        controller.add(AudioNetworkKind.offline);
        controller.add(AudioNetworkKind.wifi);
        await Future<void>.delayed(Duration.zero);

        expect(seen, [
          AudioNetworkKind.mobile,
          AudioNetworkKind.offline,
          AudioNetworkKind.wifi,
        ]);
        expect(
          PlaybackNetworkPressure.instance.currentTransport,
          AudioNetworkKind.wifi,
        );
        // En handoff breve (<15s) Mobile -> Offline -> Wi-Fi se asume Wi-Fi rápido
        // para recuperación instantánea sin degradar innecesariamente la calidad.
        expect(
          PlaybackNetworkPressure.instance.currentTier,
          AdaptiveAudioTier.superior,
        );
        // Al medir Wi-Fi veloz (<460ms), promueve automáticamente a calidad superior.
        PlaybackNetworkPressure.instance.recordObservedProbe(
          latency: const Duration(milliseconds: 180),
        );
        expect(PlaybackNetworkPressure.instance.preferSuperiorQuality, isTrue);
      },
    );
  });
}

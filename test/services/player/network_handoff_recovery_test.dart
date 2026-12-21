import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/services/audio_sources/audio_source_policy.dart';
import 'package:inutil_music/services/downloader/audio_stream_resolver.dart';
import 'package:inutil_music/services/downloader/fallback_audio_resolver.dart';
import 'package:inutil_music/services/hifi/hifi_multi_instance_audio_resolver.dart';
import 'package:inutil_music/services/player/playback_network_pressure.dart';
import 'package:inutil_music/services/youtube_music/innertube_transport.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_client_profile.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_client_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeResettableResolver
    implements AudioStreamResolver, NetworkResettableAudioStreamResolver {
  _FakeResettableResolver({required this.urlBuilder});

  final String Function(int callCount) urlBuilder;
  int resolveCalls = 0;
  int resetCalls = 0;
  bool shouldFail = false;

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) async {
    resolveCalls++;
    if (shouldFail) {
      throw const AudioStreamResolverException('Simulated upstream rejection');
    }
    return AudioStreamResolution(
      source: AudioStreamSource.innerTube,
      streamUrl: urlBuilder(resolveCalls),
      streamExtension: 'm4a',
      streamMimeType: 'audio/mp4',
      bitrate: 128000,
    );
  }

  @override
  void resetNetworkState() {
    resetCalls++;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  setUp(() {
    PlaybackNetworkPressure.instance.resetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    PlaybackNetworkPressure.instance.resetForTesting();
  });

  test(
    'PlaybackNetworkPressure treats Wi-Fi -> brief offline -> Mobile as clean '
    'handoff and clears stale Wi-Fi stall latch',
    () {
      final pressure = PlaybackNetworkPressure.instance;
      pressure.recordTransportChange(AudioNetworkKind.wifi);
      expect(pressure.currentTier, AdaptiveAudioTier.superior);

      // Dying Wi-Fi socket triggers two stalls -> survival mode + 2m hold.
      pressure.reportPlaybackStall();
      pressure.reportPlaybackStall();
      expect(pressure.currentTier, AdaptiveAudioTier.survival);
      expect(pressure.preferLowBandwidth, isTrue);

      // Android turns off Wi-Fi: brief offline then mobile data.
      pressure.recordTransportChange(AudioNetworkKind.offline);
      pressure.recordTransportChange(AudioNetworkKind.mobile);

      expect(pressure.currentTransport, AudioNetworkKind.mobile);
      expect(pressure.currentTier, AdaptiveAudioTier.low);
      expect(pressure.adaptiveBitrateCapBps, 76000);
      expect(pressure.isSlowNetwork, isFalse);
      expect(pressure.preferLowBandwidth, isTrue);
      expect(pressure.shouldDeferHeavyVisuals, isTrue);
      expect(pressure.isRecentTransportHandoff, isTrue);
    },
  );

  test(
    'InnerTubeClientRouter.resetTransientFailures clears cooldowns after handoff',
    () {
      final now = DateTime.utc(2026, 12, 13, 12);
      final router = InnerTubeClientRouter(
        failuresBeforeCooldown: 2,
        clock: () => now,
      );
      final primary = InnerTubeClientRegistry.primary.key;

      router.recordFailure(primary, InnerTubeClientFailureKind.timeout);
      router.recordFailure(primary, InnerTubeClientFailureKind.timeout);
      expect(router.healthFor(primary).isCoolingDownAt(now), isTrue);

      router.resetTransientFailures();
      expect(router.healthFor(primary).isCoolingDownAt(now), isFalse);
      expect(router.healthFor(primary).consecutiveFailures, 0);
      expect(router.candidates().first.key, primary);
    },
  );

  test(
    'FallbackAudioResolver.resetNetworkState resets tier circuits and child resolvers',
    () async {
      final childA = _FakeResettableResolver(
        urlBuilder: (n) => 'https://cdn.example.com/a-$n.m4a',
      )..shouldFail = true;
      final childB = _FakeResettableResolver(
        urlBuilder: (n) => 'https://cdn.example.com/b-$n.m4a',
      );
      const testSeeds = <String>[
        'https://hifi-a.example.test',
        'https://hifi-b.example.test',
      ];
      final hifi = HiFiMultiInstanceAudioResolver(
        preferLowBitrate: () => false,
        preferHighQuality: () => true,
        seedInstances: testSeeds,
        enableRemoteRegistryRefresh: false,
      );
      hifi.recordTestFailure(testSeeds.first, immediateTrip: true);
      expect(hifi.healthyInstanceCount, lessThan(testSeeds.length));

      final fallback = FallbackAudioResolver(
        [childA, childB, hifi],
        tripThreshold: 1,
      );
      const track = TrackInfo(
        id: 'dQw4w9WgXcQ',
        title: 'Test Track',
        artist: 'Test Artist',
        url: 'https://music.youtube.com/watch?v=dQw4w9WgXcQ',
      );
      await fallback.resolve(track);
      expect(fallback.isTierCircuitOpen(0), isTrue);

      fallback.resetNetworkState();
      expect(fallback.isTierCircuitOpen(0), isFalse);
      expect(childA.resetCalls, 1);
      expect(childB.resetCalls, 1);
      expect(hifi.healthyInstanceCount, testSeeds.length);

      await fallback.dispose();
    },
  );

  test(
    'RemoteTrackResolver.invalidateForNetworkChange flushes IP-bound stream URLs',
    () async {
      final fakeResolver = _FakeResettableResolver(
        urlBuilder: (n) =>
            'https://rr1.googlevideo.com/videoplayback?ip=10.0.0.$n',
      );
      final container = ProviderContainer(
        overrides: [
          audioStreamResolverProvider.overrideWithValue(fakeResolver),
        ],
      );
      addTearDown(container.dispose);

      const track = TrackInfo(
        id: 'abc12345678',
        title: 'Network Switch Song',
        artist: 'Artist',
        url: 'https://music.youtube.com/watch?v=abc12345678',
      );

      final resolver = container.read(remoteTrackResolverProvider);
      final onWifi = await resolver.resolve(track);
      expect(onWifi.streamUrl, contains('ip=10.0.0.1'));
      expect(fakeResolver.resolveCalls, 1);

      // Cached hit before network change.
      final cachedHit = await resolver.resolve(track);
      expect(cachedHit.streamUrl, contains('ip=10.0.0.1'));
      expect(fakeResolver.resolveCalls, 1);

      // Switch Wi-Fi -> Mobile Data: must clear cached Wi-Fi IP URL.
      await resolver.invalidateForNetworkChange();
      final onMobile = await resolver.resolve(track);
      expect(onMobile.streamUrl, contains('ip=10.0.0.2'));
      expect(fakeResolver.resolveCalls, 2);
    },
  );

  test('IoInnerTubeTransport.resetConnections replaces owned HttpClient safely', () {
    final transport = IoInnerTubeTransport(
      connectionTimeout: const Duration(seconds: 4),
    );
    expect(() => transport.resetConnections(), returnsNormally);
    transport.close();
    // Safe no-op after close.
    expect(() => transport.resetConnections(), returnsNormally);
  });

  test('IoInnerTubeTransport respects external HttpClient ownership', () {
    final external = HttpClient();
    addTearDown(() => external.close(force: true));
    final transport = IoInnerTubeTransport(client: external);
    // Must not force-close caller-owned client.
    expect(() => transport.resetConnections(), returnsNormally);
  });
}

import 'dart:convert';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/services/downloader/audio_stream_resolver.dart';
import 'package:inutil_music/services/downloader/fallback_audio_resolver.dart';
import 'package:inutil_music/services/hifi/hifi_multi_instance_audio_resolver.dart';
import 'package:inutil_music/services/search/secondary_catalog_search_service.dart';

class _AlwaysFailingResolver implements AudioStreamResolver {
  int calls = 0;

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) async {
    calls++;
    throw const AudioStreamResolverException('primary failed');
  }

  @override
  Future<void> dispose() async {}
}

class _FixedSourceResolver implements AudioStreamResolver {
  _FixedSourceResolver(this.source);
  final AudioStreamSource source;
  int calls = 0;

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) async {
    calls++;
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

class _TimeoutResolver implements AudioStreamResolver {
  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) async {
    throw TimeoutException('Weak mobile link timed out');
  }

  @override
  Future<void> dispose() async {}
}

class _InternalFallbackPrimaryResolver
    implements AudioStreamResolver, FallbackAwareAudioStreamResolver {
  final List<AudioResolutionMode> modesSeen = [];

  @override
  Future<AudioStreamResolution> resolve(TrackInfo track) =>
      resolveWithMode(track);

  @override
  Future<AudioStreamResolution> resolveWithMode(
    TrackInfo track, {
    AudioResolutionMode mode = AudioResolutionMode.primaryThenFallback,
    AudioResolverFailureCallback? onResolverFailure,
    AudioResolverContinuationCallback? shouldContinue,
  }) async {
    modesSeen.add(mode);
    return AudioStreamResolution(
      source: mode == AudioResolutionMode.fallbackOnly
          ? AudioStreamSource.innerTubeFallback
          : AudioStreamSource.innerTube,
      streamUrl: 'https://cdn.example.com/innerTube-alt.opus',
      streamExtension: 'webm',
      bitrate: 64000,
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

    test('fails fast in 0ms when dead default seed instances are pruned', () async {
      expect(HiFiMultiInstanceAudioResolver.defaultSeedInstances, isEmpty);
      final resolver = HiFiMultiInstanceAudioResolver(
        preferLowBitrate: () => false,
        preferHighQuality: () => true,
      );
      expect(resolver.healthyInstanceCount, 0);
      const track = TrackInfo(
        id: 'ff1',
        title: 'Get Lucky',
        artist: 'Daft Punk',
        url: 'https://music.youtube.com/watch?v=5NV6Rdv1a3I',
      );
      final sw = Stopwatch()..start();
      await expectLater(
        resolver.resolve(track),
        throwsA(isA<AudioStreamResolverException>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(200));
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

    test('per-tier circuit breaker demotes failing Tier 1 so Tier 2 runs first in 0ms', () async {
      var now = DateTime(2026, 12, 6, 10, 0, 0);
      final tier1 = _AlwaysFailingResolver();
      final tier2 = _FixedSourceResolver(AudioStreamSource.jioSaavn);
      final chain = FallbackAudioResolver(
        [tier1, tier2],
        now: () => now,
        tripThreshold: 3,
      );
      const track = TrackInfo(
        id: 't1',
        title: "It Ain't Me",
        artist: 'Kygo, Selena Gomez',
        url: 'https://music.youtube.com/watch?v=abc',
      );

      // First 3 tracks trip Tier 1 circuit breaker.
      for (var i = 0; i < 3; i++) {
        final r = await chain.resolve(track);
        expect(r.source, AudioStreamSource.jioSaavn);
      }
      expect(tier1.calls, 3);
      expect(chain.isTierCircuitOpen(0), isTrue);

      // Track 4 skips Tier 1 completely (0 calls to tier1) and goes straight to Tier 2.
      final r4 = await chain.resolve(track);
      expect(r4.source, AudioStreamSource.jioSaavn);
      expect(tier1.calls, 3);
      expect(tier2.calls, 4);

      // After cooldown expires, Tier 1 is probed again.
      now = now.add(const Duration(minutes: 4));
      expect(chain.isTierCircuitOpen(0), isFalse);
      await chain.resolve(track);
      expect(tier1.calls, 4);
      await chain.dispose();
    });

    test('authorization guard blocks audio resolution when license is inactive', () async {
      final tier1 = _FixedSourceResolver(AudioStreamSource.innerTube);
      final chain = FallbackAudioResolver(
        [tier1],
        isAuthorized: () => false,
      );
      const track = TrackInfo(
        id: 't1',
        title: 'Test',
        artist: 'Artist',
        url: 'https://music.youtube.com/watch?v=abc',
      );
      await expectLater(
        chain.resolve(track),
        throwsA(isA<AudioStreamResolverException>()),
      );
      expect(tier1.calls, 0);
      await chain.dispose();
    });

    test('transient local network timeouts do NOT trip Tier 1 circuit and trigger slow-network signal', () async {
      var slowSignals = 0;
      final timeoutTier1 = _TimeoutResolver();
      final tier2 = _FixedSourceResolver(AudioStreamSource.jioSaavn);
      final chain = FallbackAudioResolver(
        [timeoutTier1, tier2],
        tripThreshold: 3,
        onSlowNetworkDetected: () => slowSignals++,
      );
      const track = TrackInfo(
        id: 't1',
        title: 'Gemini',
        artist: 'Neptunica',
        url: 'https://music.youtube.com/watch?v=abc',
      );
      for (var i = 0; i < 4; i++) {
        final r = await chain.resolve(track);
        expect(r.source, AudioStreamSource.jioSaavn);
      }
      expect(chain.isTierCircuitOpen(0), isFalse);
      expect(slowSignals, 4);
      await chain.dispose();
    });

    test('fallbackOnly with allowPrimaryRescueOnFallbackMiss rescues niche tracks via Tier 1', () async {
      final tier1 = _FixedSourceResolver(AudioStreamSource.innerTube);
      final tier2 = _AlwaysFailingResolver();
      final tier3 = _AlwaysFailingResolver();
      final chain = FallbackAudioResolver(
        [tier1, tier2, tier3],
        allowPrimaryRescueOnFallbackMiss: true,
      );
      const track = TrackInfo(
        id: 't1',
        title: 'Gemini',
        artist: 'Neptunica, Teknoclash, Lost Identity',
        url: 'https://music.youtube.com/watch?v=abc',
      );
      final res = await chain.resolveWithMode(
        track,
        mode: AudioResolutionMode.fallbackOnly,
      );
      expect(res.source, AudioStreamSource.innerTube);
      expect(tier2.calls, 1);
      expect(tier3.calls, 1);
      expect(tier1.calls, 1);
      await chain.dispose();
    });

    test('tryPrimaryInternalFallbackFirst invokes primary internal fallback clients before external catalogs', () async {
      final primary = _InternalFallbackPrimaryResolver();
      final tier2 = _AlwaysFailingResolver();
      final chain = FallbackAudioResolver(
        [primary, tier2],
        tryPrimaryInternalFallbackFirst: true,
        allowPrimaryRescueOnFallbackMiss: true,
      );
      const track = TrackInfo(
        id: 't1',
        title: 'Gemini',
        artist: 'Neptunica, Teknoclash, Lost Identity',
        url: 'https://music.youtube.com/watch?v=abc',
      );
      final res = await chain.resolveWithMode(
        track,
        mode: AudioResolutionMode.fallbackOnly,
      );
      expect(res.source, AudioStreamSource.innerTubeFallback);
      expect(primary.modesSeen, [AudioResolutionMode.fallbackOnly]);
      expect(tier2.calls, 0);
      await chain.dispose();
    });

    test('userFacingAudioStreamError never leaks secondary catalog client strings', () {
      const err = AudioStreamResolverException(
        'All audio stream resolvers failed.',
        cause: AudioStreamResolverException(
          'Unable to initialize secondary catalog client.',
        ),
      );
      final msgEs = userFacingAudioStreamError(err, spanish: true);
      expect(msgEs.toLowerCase(), isNot(contains('secondary')));
      expect(msgEs.toLowerCase(), isNot(contains('initialize')));
      expect(msgEs, contains('No se pudo cargar el audio'));
    });
  });

  group('SecondaryCatalogSearchService iTunes parser', () {
    test('parses 600px tracks, deduplicates, and filters short clips', () {
      final tracks = parseItunesSearchTracks({
        'results': [
          {
            'trackId': 12345,
            'trackName': "It Ain't Me",
            'artistName': 'Kygo & Selena Gomez',
            'collectionName': "It Ain't Me - Single",
            'trackTimeMillis': 220000,
            'artworkUrl100': 'https://is1-ssl.mzstatic.com/image/100x100bb.jpg',
          },
          {
            'trackId': 12346,
            'trackName': "It Ain't Me",
            'artistName': 'Kygo & Selena Gomez',
            'trackTimeMillis': 220000,
          },
          {
            'trackId': 99999,
            'trackName': 'Short Intro',
            'artistName': 'Kygo',
            'trackTimeMillis': 15000,
          },
        ],
      });
      expect(tracks, hasLength(1));
      expect(tracks.first.title, "It Ain't Me");
      expect(tracks.first.thumbnailUrl, contains('600x600bb.jpg'));
      expect(tracks.first.duration, const Duration(seconds: 220));
    });
  });
}

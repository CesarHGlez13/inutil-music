import 'package:inutil_music/services/player/player_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('playback intent is independent of loading and audible status', () {
    const loading = PlayerSnapshot(
      status: PlayerStatus.loading,
      playWhenReady: true,
    );
    expect(loading.wantsToPlay, isTrue);
    expect(loading.copyWith(status: PlayerStatus.failed).wantsToPlay, isTrue);
    expect(loading.copyWith(playWhenReady: false).wantsToPlay, isFalse);
    expect(loading.copyWith(playWhenReady: null).wantsToPlay, isFalse);
    expect(
      const PlayerSnapshot(status: PlayerStatus.playing).wantsToPlay,
      isTrue,
    );
    expect(
      const PlayerSnapshot(status: PlayerStatus.paused).wantsToPlay,
      isFalse,
    );
  });

  test('PlayerSnapshot copyWith retains omitted nullable metadata', () {
    const snapshot = PlayerSnapshot(
      status: PlayerStatus.playing,
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
      trackId: 'track-1',
      sourceUrl: 'https://example.test/source',
      thumbnailUrl: 'https://example.test/art.jpg',
      duration: Duration(minutes: 3),
      errorMessage: 'old error',
      isExternal: true,
    );

    final updated = snapshot.copyWith(status: PlayerStatus.paused);

    expect(updated.status, PlayerStatus.paused);
    expect(updated.title, snapshot.title);
    expect(updated.artist, snapshot.artist);
    expect(updated.album, snapshot.album);
    expect(updated.trackId, snapshot.trackId);
    expect(updated.sourceUrl, snapshot.sourceUrl);
    expect(updated.thumbnailUrl, snapshot.thumbnailUrl);
    expect(updated.duration, snapshot.duration);
    expect(updated.errorMessage, snapshot.errorMessage);
    expect(updated.isExternal, isTrue);
    expect(updated.copyWith(isExternal: false).isExternal, isFalse);
  });

  test('PlayerSnapshot copyWith can explicitly clear nullable metadata', () {
    const snapshot = PlayerSnapshot(
      status: PlayerStatus.playing,
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
      trackId: 'track-1',
      sourceUrl: 'https://example.test/source',
      thumbnailUrl: 'https://example.test/art.jpg',
      duration: Duration(minutes: 3),
      errorMessage: 'old error',
    );

    final updated = snapshot.copyWith(
      title: null,
      artist: null,
      album: null,
      trackId: null,
      sourceUrl: null,
      thumbnailUrl: null,
      duration: null,
      errorMessage: null,
    );

    expect(updated.title, isNull);
    expect(updated.artist, isNull);
    expect(updated.album, isNull);
    expect(updated.trackId, isNull);
    expect(updated.sourceUrl, isNull);
    expect(updated.thumbnailUrl, isNull);
    expect(updated.duration, isNull);
    expect(updated.errorMessage, isNull);
  });

  group('PlaybackSpeed helpers', () {
    test('clampPlaybackSpeed bounds out-of-range and non-finite inputs', () {
      expect(clampPlaybackSpeed(0.1), minPlaybackSpeed);
      expect(clampPlaybackSpeed(4.0), maxPlaybackSpeed);
      expect(clampPlaybackSpeed(1.25), 1.25);
      expect(clampPlaybackSpeed(double.nan), defaultPlaybackSpeed);
      expect(clampPlaybackSpeed(double.infinity), defaultPlaybackSpeed);
    });

    test('formatPlaybackSpeedLabel formats multipliers cleanly', () {
      expect(formatPlaybackSpeedLabel(1.0), '1×');
      expect(formatPlaybackSpeedLabel(2.0), '2×');
      expect(formatPlaybackSpeedLabel(1.5), '1.5×');
      expect(formatPlaybackSpeedLabel(1.25), '1.25×');
      expect(formatPlaybackSpeedLabel(0.75), '0.75×');
    });
  });

  group('EqualizerSettings', () {
    test('normalizes unknown presets and out-of-range band gains', () {
      final eq = EqualizerSettings(
        enabled: true,
        presetId: 'nonexistent',
        bandGainsDb: const [-30, 5, double.nan, 18, 2, 99],
        loudnessEnabled: true,
        loudnessGainDb: 50,
      );
      expect(eq.presetId, flatAudioEqualizerPresetId);
      expect(eq.bandGainsDb, const [-12.0, 5.0, 0.0, 12.0, 2.0]);
      expect(eq.loudnessGainDb, 12.0);
      expect(eq.hasActiveProcessing, isTrue);
    });

    test('round-trips JSON serialization and handles malformed payloads', () {
      final original = EqualizerSettings(
        enabled: true,
        presetId: 'bass_boost',
        bandGainsDb: const [6, 4, 0, -1, 1],
        loudnessEnabled: true,
        loudnessGainDb: 6.0,
      );
      final restored = EqualizerSettings.fromJsonString(original.toJsonString());
      expect(restored, original);
      expect(restored.hashCode, original.hashCode);

      expect(EqualizerSettings.fromJsonString(null), EqualizerSettings.defaults);
      expect(EqualizerSettings.fromJsonString(''), EqualizerSettings.defaults);
      expect(
        EqualizerSettings.fromJsonString('{not valid json'),
        EqualizerSettings.defaults,
      );
      expect(
        EqualizerSettings.fromJsonString('[]'),
        EqualizerSettings.defaults,
      );
    });

    test('hasActiveProcessing ignores disabled flat EQ when loudness is off', () {
      const flatDisabled = EqualizerSettings.defaults;
      expect(flatDisabled.hasActiveProcessing, isFalse);

      final flatEnabled = EqualizerSettings(enabled: true);
      expect(flatEnabled.hasActiveProcessing, isFalse);

      final loudnessOnly = EqualizerSettings(loudnessEnabled: true);
      expect(loudnessOnly.hasActiveProcessing, isTrue);
    });
  });
}

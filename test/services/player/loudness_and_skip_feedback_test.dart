import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/services/player/just_audio_player_service.dart';
import 'package:inutil_music/services/recommendations/session_skip_feedback.dart';
import 'package:inutil_music/services/youtube_music/playback/innertube_player_response_parser.dart';

void main() {
  group('InnerTube loudnessDb parsing & normalization gain', () {
    test('extracts playerConfig.audioConfig.loudnessDb cleanly', () {
      const parser = InnerTubePlayerResponseParser();
      final parsed = parser.parse(
        <String, dynamic>{
          'playabilityStatus': <String, dynamic>{'status': 'OK'},
          'videoDetails': <String, dynamic>{
            'videoId': 'abc12345678',
            'title': 'Loud Track',
            'author': 'Artist',
            'lengthSeconds': '195',
          },
          'playerConfig': <String, dynamic>{
            'audioConfig': <String, dynamic>{'loudnessDb': 6.02},
          },
          'streamingData': <String, dynamic>{
            'formats': const <Object>[],
            'adaptiveFormats': const <Object>[],
          },
        },
        clientId: 'ANDROID_MUSIC',
      );
      expect(parsed.loudnessDb, closeTo(6.02, 0.001));
    });

    test(
      'attenuates loud tracks accurately and never clips quiet tracks (> 1.0)',
      () {
        expect(computeTrackLoudnessGain(null), 1.0);
        expect(computeTrackLoudnessGain(-5.5), 1.0);
        expect(computeTrackLoudnessGain(0.4), 1.0);
        // +6.02 dB above -14 LUFS -> ~0.50x linear amplitude.
        expect(computeTrackLoudnessGain(6.02), closeTo(0.50, 0.01));
        // Extreme loudness is bounded at a safe 0.42 floor (~-7.5 dB).
        expect(computeTrackLoudnessGain(18.0), 0.42);
      },
    );
  });

  group('SessionSkipFeedbackTracker (Spotify-style quick-skip signal)', () {
    test(
      'suppresses quick-skipped tracks, cools down artist after 2 quick-skips, and forgives on engaged listen',
      () {
        var now = DateTime(2026, 12, 2, 12, 0);
        final tracker = SessionSkipFeedbackTracker(clock: () => now);

        // Accidental instant tap (< 1.5 s) is ignored.
        expect(
          tracker.recordManualSkip(
            title: 'Song A',
            artist: 'Bad Bunny',
            position: const Duration(milliseconds: 800),
            duration: const Duration(minutes: 3),
          ),
          isFalse,
        );

        // First real quick-skip suppresses track, not artist yet.
        expect(
          tracker.recordManualSkip(
            title: 'Song A',
            artist: 'Bad Bunny',
            position: const Duration(seconds: 6),
            duration: const Duration(minutes: 3),
          ),
          isTrue,
        );
        expect(
          tracker.shouldSuppressInAutoplay(title: 'Song A', artist: 'Bad Bunny'),
          isTrue,
        );
        expect(
          tracker.shouldSuppressInAutoplay(title: 'Song B', artist: 'Bad Bunny'),
          isFalse,
        );

        // Second quick-skip of same artist triggers 30-min artist cooldown.
        expect(
          tracker.recordManualSkip(
            title: 'Song B',
            artist: 'Bad Bunny & Feid',
            position: const Duration(seconds: 9),
            duration: const Duration(minutes: 3),
          ),
          isTrue,
        );
        expect(
          tracker.shouldSuppressInAutoplay(title: 'Song C', artist: 'Bad Bunny'),
          isTrue,
        );

        // Upcoming autoplay queue filters out cooled-down artist safely.
        final upcoming = const <(String, String)>[
          ('Song C', 'Bad Bunny'),
          ('un x100to', 'Grupo Frontera'),
          ('Ojos Marrones', 'Lasso'),
        ];
        final filtered = tracker.filterUpcomingCandidates(
          upcoming,
          titleOf: (e) => e.$1,
          artistOf: (e) => e.$2,
        );
        expect(filtered.length, 2);
        expect(filtered.any((e) => e.$2 == 'Bad Bunny'), isFalse);

        // Engaged listen immediately forgives artist cooldown.
        tracker.recordEngagedListen(title: 'DtMF', artist: 'Bad Bunny');
        expect(
          tracker.shouldSuppressInAutoplay(title: 'Song C', artist: 'Bad Bunny'),
          isFalse,
        );

        // TTL expiry also clears track suppression cleanly.
        tracker.recordManualSkip(
          title: 'Temporary Skip',
          artist: 'Feid',
          position: const Duration(seconds: 5),
          duration: const Duration(minutes: 3),
        );
        expect(
          tracker.shouldSuppressInAutoplay(
            title: 'Temporary Skip',
            artist: 'Feid',
          ),
          isTrue,
        );
        now = now.add(const Duration(minutes: 50));
        expect(
          tracker.shouldSuppressInAutoplay(
            title: 'Temporary Skip',
            artist: 'Feid',
          ),
          isFalse,
        );
      },
    );
  });
}

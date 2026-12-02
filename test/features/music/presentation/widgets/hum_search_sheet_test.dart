import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/widgets/hum_search_sheet.dart';
import 'package:inutil_music/services/youtube_music/search/innertube_audio_search_service.dart';

class _FakeAudioSearchService extends InnertubeAudioSearchService {
  _FakeAudioSearchService({
    this.startMusicOk = true,
    this.peekOutcome,
    this.livePartial = '',
  });

  final bool startMusicOk;
  final AudioSearchOutcome? peekOutcome;
  final String livePartial;
  int peekCalls = 0;
  bool cancelled = false;

  @override
  Stream<double> get amplitudeStream => Stream<double>.value(0.55);

  @override
  Future<bool> startMusicListening() async => startMusicOk;

  @override
  Future<AudioSearchOutcome?> peekMusicListeningAndRecognize() async {
    peekCalls++;
    return peekOutcome;
  }

  @override
  Future<AudioSearchOutcome> stopMusicListeningAndRecognize() async =>
      const AudioSearchOutcome(tracks: []);

  @override
  Future<bool> startListening() async => true;

  @override
  Future<String> peekVoicePartial() async => livePartial;

  @override
  Future<List<TrackInfo>> stopListeningAndSearch() async => const [];

  @override
  Future<void> cancel() async {
    cancelled = true;
  }
}

void main() {
  testWidgets(
    'HumSearchSheet stays 100% in-app without Google Hum button',
    (WidgetTester tester) async {
      final fake = _FakeAudioSearchService();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: HumSearchSheet(audioService: fake)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('audio-mode-music')), findsOneWidget);
      expect(find.byKey(const ValueKey('audio-mode-voice')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('audio-google-hum-button')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('hum-waveform-visualizer')),
        findsOneWidget,
      );
      expect(
        find.text('Acerca el celular a la canción que suena'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'HumSearchSheet stops listening immediately on first progressive match',
    (WidgetTester tester) async {
      const matchedTrack = TrackInfo(
        id: 'vid_x100to',
        title: 'un x100to',
        artist: 'Grupo Frontera & Bad Bunny',
        url: 'https://youtube.com/watch?v=vid_x100to',
        duration: Duration(minutes: 3, seconds: 14),
      );
      final fake = _FakeAudioSearchService(
        peekOutcome: const AudioSearchOutcome(
          tracks: [matchedTrack],
          recognizedLabel: 'un x100to — Grupo Frontera & Bad Bunny',
          matchedVia: 'shazam',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: HumSearchSheet(audioService: fake)),
          ),
        ),
      );
      await tester.pump();

      // Advance to the 4 s progressive probe without waiting the full 15 s.
      await tester.pump(const Duration(milliseconds: 4100));
      await tester.pump();
      await tester.pump();

      expect(fake.peekCalls, 1);
      expect(fake.cancelled, isTrue);
      expect(find.text('un x100to'), findsOneWidget);
      expect(find.text('Grupo Frontera & Bad Bunny'), findsOneWidget);
    },
  );

  testWidgets(
    'HumSearchSheet displays live partial transcript in voice mode',
    (WidgetTester tester) async {
      final fake = _FakeAudioSearchService(
        livePartial: 'me queda un porciento',
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: HumSearchSheet(
                audioService: fake,
                initialMode: AudioSearchMode.voiceOrLyrics,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump();

      expect(find.byKey(const ValueKey('voice-live-partial')), findsOneWidget);
      expect(find.text('«me queda un porciento»'), findsOneWidget);
    },
  );

  testWidgets('HumSearchSheet shows honest error when mic cannot start', (
    WidgetTester tester,
  ) async {
    final fake = _FakeAudioSearchService(startMusicOk: false);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: HumSearchSheet(audioService: fake)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Intentar de nuevo'), findsOneWidget);
    expect(find.byKey(const ValueKey('hum-waveform-visualizer')), findsNothing);
  });

  testWidgets('HumSearchSheet displays matches when tracks are found', (
    WidgetTester tester,
  ) async {
    const testTrack = TrackInfo(
      id: 'test_vid_123',
      title: 'Bohemian Rhapsody',
      artist: 'Queen',
      album: 'A Night at the Opera',
      url: 'https://youtube.com/watch?v=test_vid_123',
      duration: Duration(minutes: 5, seconds: 55),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: HumSearchSheet(
              audioService: _FakeAudioSearchService(),
              initialTracks: const [testTrack],
            ),
          ),
        ),
      ),
    );

    expect(find.text('Bohemian Rhapsody'), findsOneWidget);
    expect(find.text('Queen'), findsOneWidget);
  });
}

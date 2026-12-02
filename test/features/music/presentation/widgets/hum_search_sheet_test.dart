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
    this.startVoiceOk = true,
    this.musicOutcome = const AudioSearchOutcome(tracks: []),
  });

  final bool startMusicOk;
  final bool startVoiceOk;
  final AudioSearchOutcome musicOutcome;
  bool cancelled = false;

  @override
  Stream<double> get amplitudeStream => Stream<double>.value(0.55);

  @override
  Future<bool> startMusicListening() async => startMusicOk;

  @override
  Future<AudioSearchOutcome> stopMusicListeningAndRecognize() async =>
      musicOutcome;

  @override
  Future<bool> startListening() async => startVoiceOk;

  @override
  Future<List<TrackInfo>> stopListeningAndSearch() async => const [];

  @override
  Future<void> cancel() async {
    cancelled = true;
  }
}

void main() {
  testWidgets(
    'HumSearchSheet shows both modes, live waveform and Google Hum button',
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
        findsOneWidget,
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

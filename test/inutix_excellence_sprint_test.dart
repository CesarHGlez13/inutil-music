import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/inutix_trust_onboarding_sheet.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_audio_quick_presets.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_network_status_pill.dart';
import 'package:inutil_music/services/player/playback_network_pressure.dart';
import 'package:inutil_music/services/sharing/desktop_moment_exporter.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// Minimal valid 1x1 dark PNG.
final _samplePng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
  0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0x60, 0x60, 0x60, 0x00,
  0x00, 0x00, 0x04, 0x00, 0x01, 0x27, 0x34, 0x27, 0x0A, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlaybackNetworkPressure.instance.resetForTesting();
  });

  tearDown(() {
    PlaybackNetworkPressure.instance.resetForTesting();
  });

  group('DesktopMomentExporter (Linux/Windows real parity)', () {
    test('exports real 1080x1920 H.264 + AAC InutixMusic_*.mp4 via ffmpeg when available', () async {
      final outDir = await Directory.systemTemp.createTemp('inutix_desk_mp4_');
      addTearDown(() async {
        if (await outDir.exists()) await outDir.delete(recursive: true);
      });

      final exporter = DesktopMomentExporter(
        outputDirectoryFactory: () async => outDir,
      );
      final ffmpeg = await exporter.resolveFfmpegBinary();
      if (ffmpeg == null) {
        // Fallback test if host lacks ffmpeg.
        final res = await exporter.export(
          cardPngBytes: _samplePng,
          title: 'Gym Session',
        );
        expect(res.isVideoMp4, isFalse);
        expect(p.basename(res.outputPath), startsWith('InutixMusic_Gym_Session_'));
        return;
      }

      // Generate a real 5s test audio WAV with ffmpeg.
      final wavPath = p.join(outDir.path, 'tone.wav');
      final gen = await Process.run(ffmpeg, [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=440:duration=5',
        wavPath,
      ]);
      expect(gen.exitCode, 0);

      final result = await exporter.export(
        cardPngBytes: _samplePng,
        title: 'Gym Session',
        audioUri: wavPath,
        start: const Duration(seconds: 1),
        duration: const Duration(seconds: 3),
      );

      expect(result.isVideoMp4, isTrue);
      expect(p.basename(result.outputPath), startsWith('InutixMusic_Gym_Session_'));
      expect(p.basename(result.outputPath), endsWith('.mp4'));
      expect(result.sizeBytes, greaterThan(4096));

      // Verify actual 1080x1920 H.264 video + AAC audio stream using ffprobe if installed.
      final ffprobe = ffmpeg.replaceFirst(RegExp(r'ffmpeg(\.exe)?$'), 'ffprobe');
      if (File(ffprobe).existsSync()) {
        final probe = await Process.run(ffprobe, [
          '-v',
          'error',
          '-show_entries',
          'stream=codec_type,codec_name,width,height',
          '-of',
          'default=noprint_wrappers=1',
          result.outputPath,
        ]);
        expect(probe.exitCode, 0);
        final out = probe.stdout as String;
        expect(out, contains('codec_name=h264'));
        expect(out, contains('width=1080'));
        expect(out, contains('height=1920'));
        expect(out, contains('codec_type=audio'));
        expect(out, contains('codec_name=aac'));
      }
    });

    test('falls back cleanly to InutixMusic_*.png when no audio is provided', () async {
      final outDir = await Directory.systemTemp.createTemp('inutix_desk_png_');
      addTearDown(() async {
        if (await outDir.exists()) await outDir.delete(recursive: true);
      });
      final exporter = DesktopMomentExporter(
        outputDirectoryFactory: () async => outDir,
      );
      final res = await exporter.export(
        cardPngBytes: _samplePng,
        title: 'Noche Editorial',
      );
      expect(res.isVideoMp4, isFalse);
      expect(p.basename(res.outputPath), startsWith('InutixMusic_Noche_Editorial_'));
      expect(p.basename(res.outputPath), endsWith('.png'));
      expect(await File(res.outputPath).exists(), isTrue);
    });
  });

  group('PlayerNetworkStatusPill & PlayerAudioQuickPresetsBar', () {
    testWidgets('network pill stays hidden on healthy network, appears on stall, and resets on tap', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerNetworkStatusPill(
              strings: AppStrings(AppLanguage.spanish),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('player-low-bandwidth-pill')),
        findsNothing,
      );

      PlaybackNetworkPressure.instance.reportPlaybackStall();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('player-low-bandwidth-pill')),
        findsOneWidget,
      );
      expect(find.text('Modo red ligera · Opus'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player-low-bandwidth-pill')));
      await tester.pump();
      expect(PlaybackNetworkPressure.instance.preferLowBandwidth, isFalse);
      expect(
        find.byKey(const ValueKey('player-low-bandwidth-pill')),
        findsNothing,
      );
    });

    testWidgets('1-tap audio quick presets toggle low-bandwidth mode and Normal cleanly', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioEffectsSupportedProvider.overrideWithValue(true),
            appStringsProvider.overrideWithValue(
              const AppStrings(AppLanguage.spanish),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: PlayerAudioQuickPresetsBar(accentColor: Color(0xFF1DB954)),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('audio-quick-preset-normal')), findsOneWidget);
      expect(find.byKey(const ValueKey('audio-quick-preset-gym')), findsOneWidget);
      expect(find.byKey(const ValueKey('audio-quick-preset-vocal')), findsOneWidget);
      expect(find.byKey(const ValueKey('audio-quick-preset-low-bw')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('audio-quick-preset-low-bw')));
      await tester.pump();
      expect(PlaybackNetworkPressure.instance.preferLowBandwidth, isTrue);

      await tester.tap(find.byKey(const ValueKey('audio-quick-preset-normal')));
      await tester.pump();
      expect(PlaybackNetworkPressure.instance.preferLowBandwidth, isFalse);
    });
  });

  group('InutixTrustOnboardingSheet', () {
    testWidgets('shows once per install with clean Inutix Music branding and accessible CTA', (tester) async {
      late BuildContext captured;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              captured = ctx;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      );

      final firstShownFuture = InutixTrustOnboardingSheet.showOnceIfNeeded(
        captured,
        strings: const AppStrings(AppLanguage.spanish),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('inutix-trust-onboarding-sheet')),
        findsOneWidget,
      );
      expect(find.textContaining('Inutix Music'), findsWidgets);
      expect(find.textContaining('InutilMusic'), findsNothing);
      expect(find.textContaining('inutil_music'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('inutix-trust-onboarding-accept')),
      );
      await tester.pumpAndSettle();
      expect(await firstShownFuture, isTrue);

      // Second invocation must NOT show again.
      final secondShown = await InutixTrustOnboardingSheet.showOnceIfNeeded(
        captured,
        strings: const AppStrings(AppLanguage.spanish),
      );
      expect(secondShown, isFalse);
    });
  });
}

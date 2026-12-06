import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:inutil_music/core/platform/app_platform.dart';
import 'package:inutil_music/features/music/domain/entities/lyrics.dart';
import 'package:inutil_music/features/music/presentation/providers/moment_clip_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/animated_artwork_motion.dart';
import 'package:inutil_music/features/music/presentation/widgets/moment_share_sheet.dart';
import 'package:inutil_music/features/music/presentation/widgets/spotify_canvas_video.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:inutil_music/services/sharing/moment_clip_export_service.dart';
import 'package:inutil_music/services/sharing/moment_clip_models.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MomentClipWindow', () {
    test('clamps duration to [5s, 30s] and shifts start inside track bounds', () {
      final shortReq = MomentClipWindow.resolve(
        requestedStart: const Duration(seconds: 20),
        requestedDuration: const Duration(seconds: 2),
        trackDuration: const Duration(minutes: 3),
      );
      expect(shortReq.duration, const Duration(seconds: 5));
      expect(shortReq.start, const Duration(seconds: 20));
      expect(shortReq.end, const Duration(seconds: 25));

      final longReq = MomentClipWindow.resolve(
        requestedStart: const Duration(seconds: 170),
        requestedDuration: const Duration(seconds: 45),
        trackDuration: const Duration(minutes: 3),
      );
      expect(longReq.duration, const Duration(seconds: 30));
      expect(longReq.start, const Duration(seconds: 150));
      expect(longReq.end, const Duration(seconds: 180));
    });

    test('handles tracks shorter than 5 seconds gracefully', () {
      final tiny = MomentClipWindow.resolve(
        requestedStart: const Duration(seconds: 2),
        requestedDuration: const Duration(seconds: 15),
        trackDuration: const Duration(seconds: 3),
      );
      expect(tiny.start, Duration.zero);
      expect(tiny.duration, const Duration(seconds: 3));
      expect(tiny.end, const Duration(seconds: 3));
    });
  });

  group('MomentClipExportRequest', () {
    test('serializes mode, headers, and valid word timings to channel payload', () {
      const request = MomentClipExportRequest(
        jobId: 'job-1',
        mode: MomentClipMode.lyrics,
        title: 'Nadie Sabe Lo Que Tiene',
        artist: 'Efecto Elegante',
        album: 'En Vivo',
        audioSource: MomentExportableAudioSource(
          uri: 'https://example.com/audio.webm',
          httpHeaders: {'User-Agent': 'InutilTest/1.0'},
        ),
        videoUri: null,
        artworkSource: 'https://example.com/cover.jpg',
        accentColorArgb: 0xFF1DB954,
        start: Duration(seconds: 25),
        end: Duration(seconds: 40),
        trackDuration: Duration(minutes: 3, seconds: 41),
        lyricsOffset: Duration(milliseconds: -200),
        lyricsCentered: true,
        lyrics: [
          LyricLine(
            timestamp: Duration(seconds: 28),
            text: 'Un gran amor',
            words: [
              LyricWord(
                text: 'Un',
                start: Duration(seconds: 28),
                end: Duration(seconds: 28, milliseconds: 400),
                startOffset: 0,
                endOffset: 2,
              ),
              LyricWord(
                text: 'gran',
                start: Duration(seconds: 28, milliseconds: 400),
                end: Duration(seconds: 28, milliseconds: 900),
                startOffset: 3,
                endOffset: 7,
              ),
              LyricWord(
                text: 'amor',
                start: Duration(seconds: 28, milliseconds: 900),
                end: Duration(seconds: 29, milliseconds: 500),
                startOffset: 8,
                endOffset: 12,
              ),
            ],
          ),
        ],
      );

      final map = request.toChannelMap(outputPath: '/tmp/clip.mp4');
      expect(map['mode'], 'lyrics');
      expect(map['audioUri'], 'https://example.com/audio.webm');
      expect(map['audioHeaders'], {'User-Agent': 'InutilTest/1.0'});
      expect(map['startMs'], 25000);
      expect(map['endMs'], 40000);
      expect(map['lyricsOffsetMs'], -200);
      expect(map['lyricsCentered'], true);
      expect(map['outputPath'], '/tmp/clip.mp4');

      final serializedLyrics = map['lyrics'] as List<dynamic>;
      expect(serializedLyrics, hasLength(1));
      final firstLine = serializedLyrics.first as Map<String, Object?>;
      expect(firstLine['text'], 'Un gran amor');
      expect((firstLine['words'] as List<dynamic>), hasLength(3));
    });
  });

  group('DefaultMomentClipExportService', () {
    test('reports Android supported and Linux unsupported', () {
      final androidService = DefaultMomentClipExportService(
        platform: () => AppPlatformType.android,
      );
      final linuxService = DefaultMomentClipExportService(
        platform: () => AppPlatformType.linux,
      );
      expect(androidService.isSupported, isTrue);
      expect(linuxService.isSupported, isFalse);
    });

    test('exports via channel, shares as video/mp4, and saves via Android exporter', () async {
      final tempRoot = await Directory.systemTemp.createTemp('moment_test_');
      addTearDown(() async {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      const methodChannel = MethodChannel('test/moment_exporter');
      const progressChannel = EventChannel('test/moment_exporter/progress');
      Map<dynamic, dynamic>? capturedArgs;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            if (call.method == 'exportMoment') {
              capturedArgs = call.arguments as Map<dynamic, dynamic>;
              final outPath = capturedArgs!['outputPath'] as String;
              await File(outPath).writeAsBytes(const [0, 0, 0, 24, 102, 116, 121, 112]);
              return {
                'outputPath': outPath,
                'width': 1080,
                'height': 1920,
                'fps': 60,
                'sizeBytes': 8,
                'durationMs': 15000,
              };
            }
            if (call.method == 'probeCapabilities') {
              return {'width': 1080, 'height': 1920, 'fps': 60};
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
      });

      ShareParams? capturedShare;
      String? capturedSaveMime;
      final service = DefaultMomentClipExportService(
        platform: () => AppPlatformType.android,
        methodChannel: methodChannel,
        progressChannel: progressChannel,
        temporaryDirectoryFactory: () async => tempRoot,
        nativeShare: (params) async {
          capturedShare = params;
        },
        androidSave: ({required sourcePath, required fileName, required mimeType}) async {
          capturedSaveMime = mimeType;
          return 'content://media/external/video/42';
        },
      );

      final caps = await service.probeCapabilities();
      expect(caps?.badgeLabel, '1080p · 60fps');

      final result = await service.exportMoment(
        const MomentClipExportRequest(
          jobId: 'job-export-1',
          mode: MomentClipMode.player,
          title: 'Nadie Sabe Lo Que Tiene',
          artist: 'Efecto Elegante',
          audioSource: MomentExportableAudioSource(uri: '/music/song.m4a'),
          start: Duration(seconds: 10),
          end: Duration(seconds: 25),
          trackDuration: Duration(minutes: 3),
          accentColorArgb: 0xFF6C8CFF,
        ),
      );

      expect(result.width, 1080);
      expect(result.height, 1920);
      expect(result.fps, 60);
      expect(p.basename(result.outputPath), 'InutixMusic_Nadie_Sabe_Lo_Que_Tiene.mp4');
      expect(capturedArgs?['mode'], 'player');

      await service.shareClip(
        filePath: result.outputPath,
        title: 'Nadie Sabe Lo Que Tiene',
        sharePositionOrigin: const Rect.fromLTWH(0, 0, 100, 100),
        text: '🎧 Nadie Sabe Lo Que Tiene\nhttps://go.inutix.com/t/testtoken',
      );
      expect(capturedShare?.files?.single.mimeType, 'video/mp4');
      expect(capturedShare?.text, contains('https://go.inutix.com/t/'));

      final savedUri = await service.saveClip(
        filePath: result.outputPath,
        title: 'Nadie Sabe Lo Que Tiene',
      );
      expect(savedUri, 'content://media/external/video/42');
      expect(capturedSaveMime, 'video/mp4');
    });

    test('maps CANCELLED platform error to MomentExportCancelledException', () async {
      final tempRoot = await Directory.systemTemp.createTemp('moment_cancel_');
      addTearDown(() async {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      const methodChannel = MethodChannel('test/moment_exporter_cancel');
      const progressChannel = EventChannel('test/moment_exporter_cancel/progress');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            throw PlatformException(code: 'CANCELLED', message: 'cancelled');
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
      });

      final service = DefaultMomentClipExportService(
        platform: () => AppPlatformType.android,
        methodChannel: methodChannel,
        progressChannel: progressChannel,
        temporaryDirectoryFactory: () async => tempRoot,
      );

      await expectLater(
        () => service.exportMoment(
          const MomentClipExportRequest(
            jobId: 'job-cancel',
            mode: MomentClipMode.lyrics,
            title: 'Song',
            artist: 'Artist',
            audioSource: MomentExportableAudioSource(uri: '/music/song.m4a'),
            start: Duration.zero,
            end: Duration(seconds: 15),
            trackDuration: Duration(minutes: 2),
            accentColorArgb: 0xFF6C8CFF,
          ),
        ),
        throwsA(isA<MomentExportCancelledException>()),
      );
    });
  });

  group('MomentShareSheet widget', () {
    testWidgets('renders mode pills, watermark, presets and switches modes', (tester) async {
      final fakeService = _FakeMomentClipExportService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            momentClipExportServiceProvider.overrideWithValue(fakeService),
            playerControllerProvider.overrideWith(_FakePlayerController.new),
            currentLyricsDocumentProvider.overrideWithValue(
              const LyricsDocument(
                provider: 'Better Lyrics',
                trackName: 'Nadie Sabe Lo Que Tiene',
                artistName: 'Efecto Elegante',
                lines: [
                  LyricLine(
                    timestamp: Duration(seconds: 28),
                    text: 'Un gran amor tuve ayer',
                  ),
                  LyricLine(
                    timestamp: Duration(seconds: 34),
                    text: 'Era tan linda y hermosa',
                  ),
                ],
              ),
            ),
          ],
          child: const MaterialApp(
            home: MomentShareSheet(initialMode: MomentClipMode.lyrics),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Inutix Music'), findsWidgets);
      expect(find.byKey(const ValueKey('moment-mode-lyrics')), findsOneWidget);
      expect(find.byKey(const ValueKey('moment-mode-player')), findsOneWidget);

      // Full-screen Story Studio: open Letra drawer to verify lyric anchors.
      await tester.tap(find.byKey(const ValueKey('moment-tool-lyrics')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('moment-lyric-anchor-0')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('moment-mode-player')));
      await tester.pumpAndSettle();
      expect(find.text('Nadie Sabe Lo Que Tiene'), findsWidgets);

      // Open Recorte drawer to verify duration presets and live range update.
      await tester.tap(find.byKey(const ValueKey('moment-tool-trim')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('moment-duration-15s')), findsOneWidget);
      expect(find.byKey(const ValueKey('moment-duration-30s')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('moment-duration-20s')));
      await tester.pumpAndSettle();
      expect(find.text('0:28 – 0:48'), findsOneWidget);
    });

    testWidgets(
      'preview follows the visual mode in use: Canvas, Animación (video or motion), and Portada (static)',
      (tester) async {
        final fakeService = _FakeMomentClipExportService();

        Widget sheetWith({
          required MomentVisualStyle visualStyle,
          Uri? videoUri,
          String? artworkSource = 'https://example.com/cover.jpg',
        }) => ProviderScope(
          overrides: [
            momentClipExportServiceProvider.overrideWithValue(fakeService),
            playerControllerProvider.overrideWith(_FakePlayerController.new),
          ],
          child: MaterialApp(
            home: MomentShareSheet(
              initialMode: MomentClipMode.player,
              visualStyle: visualStyle,
              videoUri: videoUri,
              artworkSource: artworkSource,
            ),
          ),
        );

        // 1. Canvas selected: keeps the exact untouched SpotifyCanvasVideo path.
        await tester.pumpWidget(
          sheetWith(
            visualStyle: MomentVisualStyle.canvas,
            videoUri: Uri.file('/tmp/fake-canvas.mp4'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        final canvasVideo = tester.widget<SpotifyCanvasVideo>(
          find.byType(SpotifyCanvasVideo),
        );
        expect(canvasVideo.portraitFitWidth, isFalse);

        // 1b. Canvas selected WITHOUT videoUri (e.g. Light Network or track has
        //     no Canvas): falls back honestly to crisp static HD cover instead
        //     of leaving a blurry void.
        await tester.pumpWidget(
          sheetWith(
            visualStyle: MomentVisualStyle.canvas,
            videoUri: null,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(find.byType(SpotifyCanvasVideo), findsNothing);
        expect(
          find.byKey(const ValueKey('moment-static-cover')),
          findsOneWidget,
        );

        // 2a. Animación selected WITH official Apple animated cover video.
        await tester.pumpWidget(
          sheetWith(
            visualStyle: MomentVisualStyle.animatedCover,
            videoUri: Uri.file('/tmp/fake-apple-motion.mp4'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        final appleVideo = tester.widget<SpotifyCanvasVideo>(
          find.byType(SpotifyCanvasVideo),
        );
        expect(appleVideo.portraitFitWidth, isTrue);

        // 2b. Animación selected WITHOUT official video: falls back cleanly to static HD cover.
        await tester.pumpWidget(
          sheetWith(
            visualStyle: MomentVisualStyle.animatedCover,
            videoUri: null,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(find.byType(SpotifyCanvasVideo), findsNothing);
        expect(find.byType(AnimatedArtworkMotion), findsNothing);
        expect(
          find.byKey(const ValueKey('moment-static-cover')),
          findsOneWidget,
        );

        // 3. Portada selected: static HD cover only, zero video and zero motion
        //    even if a videoUri is supplied.
        await tester.pumpWidget(
          sheetWith(
            visualStyle: MomentVisualStyle.hdCover,
            videoUri: Uri.file('/tmp/should-be-ignored.mp4'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(find.byType(SpotifyCanvasVideo), findsNothing);
        expect(find.byType(AnimatedArtworkMotion), findsNothing);
        expect(
          find.byKey(const ValueKey('moment-static-cover')),
          findsOneWidget,
        );
      },
    );

    test('MomentPhotoPreset produces valid 5x4 matrices and blends cleanly from identity', () {
      const identity = <double>[
        1, 0, 0, 0, 0,
        0, 1, 0, 0, 0,
        0, 0, 1, 0, 0,
        0, 0, 0, 1, 0,
      ];
      for (final preset in MomentPhotoPreset.values) {
        final zero = preset.colorMatrix(0.0);
        expect(zero, hasLength(20));
        for (var i = 0; i < 20; i++) {
          expect(zero[i], closeTo(identity[i], 1e-6));
        }

        final full = preset.colorMatrix(1.0);
        expect(full, hasLength(20));
        expect(full[18], closeTo(1.0, 1e-6));
        expect(full[19], closeTo(0.0, 1e-6));
      }

      // Noir Gym must desaturate to Rec.709 luminance proportions.
      final noir = MomentPhotoPreset.noirGym.colorMatrix(1.0);
      expect(noir[0] / noir[1], closeTo(0.2126 / 0.7152, 1e-3));
      expect(noir[5] / noir[6], closeTo(0.2126 / 0.7152, 1e-3));

      // Night Pulse responds to track accent color.
      final redPulse = MomentPhotoPreset.nightPulse.colorMatrix(
        1.0,
        accentColorArgb: 0xFFFF2020,
      );
      final bluePulse = MomentPhotoPreset.nightPulse.colorMatrix(
        1.0,
        accentColorArgb: 0xFF2020FF,
      );
      expect(redPulse[4], greaterThan(bluePulse[4]));
      expect(bluePulse[14], greaterThan(redPulse[14]));
    });

    test('MomentClipExportRequest serializes visualStyle and custom photo grading payload', () {
      MomentClipExportRequest buildRequest(MomentVisualStyle style) =>
          MomentClipExportRequest(
            jobId: 'job-style-${style.wireValue}',
            mode: MomentClipMode.player,
            visualStyle: style,
            customPhotoPath: style == MomentVisualStyle.customPhoto
                ? '/tmp/gym_photo.jpg'
                : null,
            photoPreset: MomentPhotoPreset.noirGym,
            photoFilterIntensity: 0.9,
            photoDimAmount: 0.45,
            photoScale: 1.35,
            photoOffsetX: -0.12,
            photoOffsetY: 0.08,
            title: 'Song',
            artist: 'Artist',
            audioSource: const MomentExportableAudioSource(
              uri: '/tmp/audio.m4a',
            ),
            start: Duration.zero,
            end: const Duration(seconds: 15),
            trackDuration: const Duration(minutes: 3),
            accentColorArgb: 0xFF6C8CFF,
          );

      expect(
        buildRequest(MomentVisualStyle.canvas)
            .toChannelMap(outputPath: '/tmp/out.mp4')['visualStyle'],
        'canvas',
      );
      expect(
        buildRequest(MomentVisualStyle.animatedCover)
            .toChannelMap(outputPath: '/tmp/out.mp4')['visualStyle'],
        'animatedCover',
      );
      expect(
        buildRequest(MomentVisualStyle.hdCover)
            .toChannelMap(outputPath: '/tmp/out.mp4')['visualStyle'],
        'hdCover',
      );

      final photoMap = buildRequest(
        MomentVisualStyle.customPhoto,
      ).toChannelMap(outputPath: '/tmp/out.mp4');
      expect(photoMap['visualStyle'], 'customPhoto');
      expect(photoMap['customPhotoPath'], '/tmp/gym_photo.jpg');
      expect(photoMap['photoPreset'], 'noirGym');
      expect(photoMap['photoFilterIntensity'], closeTo(0.9, 1e-6));
      expect(photoMap['photoDimAmount'], closeTo(0.45, 1e-6));
      expect(photoMap['photoScale'], closeTo(1.35, 1e-6));
      expect(photoMap['photoOffsetX'], closeTo(-0.12, 1e-6));
      expect(photoMap['photoOffsetY'], closeTo(0.08, 1e-6));
    });

    testWidgets(
      'Tu foto flow allows picking camera/gallery, switching Gym presets, and exports customPhoto request',
      (tester) async {
        const connectivityChannel = MethodChannel(
          'dev.fluttercommunity.plus/connectivity_status',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(connectivityChannel, (_) async => null);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(connectivityChannel, null);
        });

        final tempDir = Directory.systemTemp.createTempSync('moment_photo_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        // Minimal valid 1x1 PNG bytes so Image.file + ImageDescriptor decode cleanly.
        final photoFile = File(p.join(tempDir.path, 'gym_test.png'));
        photoFile.writeAsBytesSync(const <int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
          0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
          0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
          0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
          0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
          0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ]);

        final fakeService = _FakeMomentClipExportService();
        ImageSource? capturedSource;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              momentClipExportServiceProvider.overrideWithValue(fakeService),
              playerControllerProvider.overrideWith(_FakePlayerController.new),
            ],
            child: MaterialApp(
              home: MomentShareSheet(
                initialMode: MomentClipMode.player,
                visualStyle: MomentVisualStyle.canvas,
                videoUri: Uri.file('/tmp/should-be-ignored-for-photo.mp4'),
                photoPickerOverride: (source) async {
                  capturedSource = source;
                  return photoFile.path;
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Open Fondo drawer and switch backdrop to "Tu foto".
        await tester.tap(find.byKey(const ValueKey('moment-tool-backdrop')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.byKey(const ValueKey('moment-visual-photo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.byKey(const ValueKey('moment-photo-retake-camera')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('moment-photo-retake-gallery')),
          findsOneWidget,
        );

        // Tap Camera -> picks our test photo.
        await tester.tap(
          find.byKey(const ValueKey('moment-photo-retake-camera')),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(capturedSource, ImageSource.camera);
        expect(find.byKey(const ValueKey('moment-custom-photo')), findsOneWidget);
        expect(find.byType(SpotifyCanvasVideo), findsNothing);

        // Open full-size Filtros drawer -> presets + full-width sliders ready.
        await tester.tap(find.byKey(const ValueKey('moment-tool-filters')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const ValueKey('moment-photo-preset-gymMoody')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('moment-photo-preset-noirGym')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('moment-photo-intensity-slider')),
          findsOneWidget,
        );

        // Select "Noir Gym" preset and tap Save to inspect exported request.
        await tester.tap(
          find.byKey(const ValueKey('moment-photo-preset-noirGym')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        await tester.tap(find.byKey(const ValueKey('moment-save-button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final req = fakeService.lastRequest;
        expect(req, isNotNull);
        expect(req!.visualStyle, MomentVisualStyle.customPhoto);
        expect(req.customPhotoPath, photoFile.path);
        expect(req.photoPreset, MomentPhotoPreset.noirGym);
        expect(req.videoUri, isNull);
      },
    );
  });
}

class _FakePlayerController extends PlayerController {
  @override
  Future<PlayerSnapshot> build() async => const PlayerSnapshot(
    status: PlayerStatus.playing,
    title: 'Nadie Sabe Lo Que Tiene',
    artist: 'Efecto Elegante',
    album: 'En Vivo',
    trackId: 'track-1',
    sourceUrl: '/tmp/fake.m4a',
    position: Duration(seconds: 29),
    duration: Duration(minutes: 3, seconds: 41),
  );

  @override
  Future<void> pause({bool notifyPeer = true}) async {}

  @override
  Future<void> seek(Duration position, {bool notifyPeer = true}) async {}
}

class _FakeMomentClipExportService implements MomentClipExportService {
  MomentClipExportRequest? lastRequest;

  @override
  bool get isSupported => true;

  @override
  Future<MomentClipCapabilities?> probeCapabilities() async =>
      const MomentClipCapabilities(width: 1080, height: 1920, fps: 60);

  @override
  Future<MomentClipExportResult> exportMoment(
    MomentClipExportRequest request, {
    void Function(MomentClipProgress progress)? onProgress,
  }) async {
    lastRequest = request;
    onProgress?.call(
      MomentClipProgress(
        jobId: request.jobId,
        stage: MomentExportStage.done,
        progress: 1.0,
      ),
    );
    return MomentClipExportResult(
      outputPath: '/tmp/out.mp4',
      width: 1080,
      height: 1920,
      fps: 60,
      sizeBytes: 1024,
      duration: request.end - request.start,
    );
  }

  @override
  Future<void> cancelExport({String? jobId}) async {}

  @override
  Future<void> shareClip({
    required String filePath,
    required String title,
    required Rect sharePositionOrigin,
    String? text,
  }) async {}

  @override
  Future<String?> saveClip({
    required String filePath,
    required String title,
  }) async => 'content://saved/out.mp4';
}

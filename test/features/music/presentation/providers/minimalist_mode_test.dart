import 'dart:io';

import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/core/platform/app_platform.dart';
import 'package:inutil_music/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory sandbox;
  late String documentsPath;

  ProviderContainer buildContainer() {
    return ProviderContainer(
      overrides: [
        settingsControllerProvider.overrideWith(
          () => SettingsController.forPlatform(AppPlatformType.ios),
        ),
      ],
    );
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sandbox = await Directory.systemTemp.createTemp('inutil-minimalist-');
    documentsPath = p.join(sandbox.path, 'documents');
    await Directory(documentsPath).create(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return switch (call.method) {
            'getDownloadsDirectory' => null,
            'getApplicationDocumentsDirectory' => documentsPath,
            _ => null,
          };
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  test('iX CALM 2026 tokens and geometry match the design study', () {
    const calm = AppVisualTheme.calm2026;
    expect(calm.scaffoldDark, const Color(0xFF101014));
    expect(calm.surfaceDark, const Color(0xFF1A1A20));
    expect(calm.surfaceElevatedDark, const Color(0xFF22222A));
    expect(calm.chipDark, const Color(0xFF26262E));
    expect(calm.primaryAccent, const Color(0xFFA78BFA));
    expect(calm.matchingAccent, AppAccent.lavender);
    expect(calm.isCalm2026, isTrue);
    expect(calm.isPureBlack, isFalse);
    expect(AppVisualTheme.fromCode('calm2026'), calm);

    const shape = AppShapeStyle.calm;
    expect(shape.cardRadius, 24.0);
    expect(shape.artworkRadius, 20.0);
    expect(shape.heroRadius, 28.0);
    expect(shape.chipRadius, 999.0);
    expect(AppShapeStyle.fromCode('calm'), shape);
  });

  test(
    'minimalist mode forces the calm preset and restores the exact snapshot',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = buildContainer();
      addTearDown(container.dispose);
      final initial = await container.read(settingsControllerProvider.future);
      expect(initial.minimalistMode, isFalse);
      expect(initial.appVisualTheme, AppVisualTheme.carbonNeutral);

      final controller = container.read(settingsControllerProvider.notifier);

      // User's own appearance before touching the minimal mode.
      await controller.setAccent(AppAccent.green);
      await controller.setAppVisualTheme(AppVisualTheme.spotifyOled);
      await controller.setAppShapeStyle(AppShapeStyle.editorial);
      await controller.setSurfaceBackgroundMode(
        SurfaceBackgroundMode.liquidGlass,
      );
      await controller.setMiniPlayerEffectStyle(
        MiniPlayerEffectStyle.starlight,
      );

      await controller.setMinimalistMode(true);
      final calm = container.read(settingsControllerProvider).value!;
      expect(calm.minimalistMode, isTrue);
      expect(calm.appVisualTheme, AppVisualTheme.calm2026);
      expect(calm.accent, AppAccent.lavender);
      expect(calm.appShapeStyle, AppShapeStyle.calm);
      expect(calm.themeMode, AppThemeMode.dark);
      expect(calm.miniPlayerEffectStyle, MiniPlayerEffectStyle.minimal);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings.minimalistMode'), isTrue);
      expect(prefs.getString('settings.appVisualTheme'), 'calm2026');
      expect(prefs.getString('settings.minimalistSnapshot'), isNotNull);

      // Restart: the forced preset must survive a cold start.
      container.dispose();
      final restarted = buildContainer();
      addTearDown(restarted.dispose);
      final rehydrated = await restarted.read(
        settingsControllerProvider.future,
      );
      expect(rehydrated.minimalistMode, isTrue);
      expect(rehydrated.appVisualTheme, AppVisualTheme.calm2026);
      restarted.dispose();

      // Turning it off restores the user's exact previous appearance.
      final restoring = buildContainer();
      addTearDown(restoring.dispose);
      await restoring.read(settingsControllerProvider.future);
      await restoring
          .read(settingsControllerProvider.notifier)
          .setMinimalistMode(false);
      final restored = restoring.read(settingsControllerProvider).value!;
      expect(restored.minimalistMode, isFalse);
      expect(restored.accent, AppAccent.green);
      expect(restored.appVisualTheme, AppVisualTheme.spotifyOled);
      expect(restored.appShapeStyle, AppShapeStyle.editorial);
      expect(restored.surfaceBackgroundMode, SurfaceBackgroundMode.liquidGlass);
      expect(restored.miniPlayerEffectStyle, MiniPlayerEffectStyle.starlight);

      final finalPrefs = await SharedPreferences.getInstance();
      expect(finalPrefs.getBool('settings.minimalistMode'), isFalse);
      expect(finalPrefs.getString('settings.minimalistSnapshot'), isNull);
      expect(finalPrefs.getString('settings.appVisualTheme'), 'spotifyOled');
    },
  );
}

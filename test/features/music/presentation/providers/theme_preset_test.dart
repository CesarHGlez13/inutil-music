import 'dart:io';

import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/core/platform/app_platform.dart';
import 'package:inutil_music/core/theme/app_theme.dart';
import 'package:inutil_music/core/theme/app_theme_presets.dart';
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
    sandbox = await Directory.systemTemp.createTemp('inutil-theme-preset-');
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

  test('every preset bundles a coherent whole-app appearance', () {
    for (final preset in AppThemePreset.values) {
      // Signature-accent presets must match their canvas; neutral-canvas
      // presets (YouTube Music, SoundCloud) intentionally override.
      if (preset.visualTheme.matchingAccent != AppAccent.white) {
        expect(preset.visualTheme.matchingAccent, preset.accent,
            reason: '${preset.displayName} accent mismatch');
      }
      expect(preset.themeMode, AppThemeMode.dark);
      expect(preset.previewColors.length, 2);
      expect(AppThemePreset.fromCode(preset.code), preset);
    }
    expect(AppThemePreset.fromCode('bogus'), isNull);
    expect(
      AppThemePreset.appleMusic.visualTheme,
      AppVisualTheme.appleObsidian,
    );
    expect(AppVisualTheme.appleObsidian.scaffoldDark, const Color(0xFF1C1C1E));
  });

  test('applyThemePreset re-skins the whole app and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final container = buildContainer();
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);

    await controller.applyThemePreset(AppThemePreset.spotify);
    var state = container.read(settingsControllerProvider).value!;
    expect(state.themePreset, AppThemePreset.spotify);
    expect(state.appVisualTheme, AppVisualTheme.spotifyOled);
    expect(state.accent, AppAccent.green);
    expect(state.appShapeStyle, AppShapeStyle.editorial);
    expect(state.themeMode, AppThemeMode.dark);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings.themePreset'), 'spotify');
    expect(prefs.getString('settings.appVisualTheme'), 'spotifyOled');
    expect(prefs.getString('settings.accent'), 'green');

    // A cold start rehydrates the selected preset marker.
    container.dispose();
    final restarted = buildContainer();
    addTearDown(restarted.dispose);
    final rehydrated = await restarted.read(settingsControllerProvider.future);
    expect(rehydrated.themePreset, AppThemePreset.spotify);
    expect(rehydrated.appVisualTheme, AppVisualTheme.spotifyOled);
  });
}

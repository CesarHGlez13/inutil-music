import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/theme/app_theme.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/inutil_audio_effects_sheet.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestSettingsController extends SettingsController {
  @override
  Future<SettingsState> build() async => const SettingsState(
    downloadDirectory: '/tmp/Inutil-Music',
    language: AppLanguage.spanish,
  );
}

ThemeData _buildTestTheme() {
  const accent = AppAccent.green;
  const visual = AppVisualTheme.carbonNeutral;
  final scheme = ColorScheme.fromSeed(
    seedColor: accent.seedColor,
    brightness: Brightness.dark,
  ).copyWith(
    primary: accent.seedColor,
    surface: visual.surfaceDark,
    surfaceContainerHighest: visual.surfaceElevatedDark,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: visual.scaffoldDark,
    extensions: [
      AppAccentTheme.fromAccent(accent),
      const AppSurfaceTheme(backgroundMode: SurfaceBackgroundMode.accent),
      const AppVisualThemeData(theme: visual),
      const AppShapeTheme(style: AppShapeStyle.editorial),
    ],
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'allows changing playback speed, equalizer preset, loudness, and resetting',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              _TestSettingsController.new,
            ),
            appStringsProvider.overrideWithValue(
              const AppStrings(AppLanguage.spanish),
            ),
            playbackSpeedSupportedProvider.overrideWithValue(true),
            audioEffectsSupportedProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: _buildTestTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => InutilAudioEffectsSheet.show(context),
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(InutilAudioEffectsSheet)),
      );

      expect(find.text('Ecualizador y Audio'), findsOneWidget);
      expect(find.byKey(const ValueKey('audio-speed-badge')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('speed-chip-1.5x')));
      await tester.pumpAndSettle();
      expect(
        container.read(settingsControllerProvider).requireValue.playbackSpeed,
        1.5,
      );
      expect(find.text('1.5×'), findsWidgets);

      final bassChip = find.byKey(const ValueKey('eq-preset-bass_boost'));
      await tester.ensureVisible(bassChip);
      await tester.tap(bassChip);
      await tester.pumpAndSettle();

      final eqAfterPreset =
          container.read(settingsControllerProvider).requireValue.equalizer;
      expect(eqAfterPreset.enabled, isTrue);
      expect(eqAfterPreset.presetId, 'bass_boost');
      expect(eqAfterPreset.bandGainsDb, const [6.0, 4.0, 0.0, -1.0, 1.0]);

      final loudnessSwitch = find.byKey(
        const ValueKey('loudness-enabled-switch'),
      );
      await tester.ensureVisible(loudnessSwitch);
      await tester.tap(loudnessSwitch);
      await tester.pumpAndSettle();
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .equalizer
            .loudnessEnabled,
        isTrue,
      );

      final resetButton = find.byKey(const ValueKey('audio-effects-reset'));
      await tester.ensureVisible(resetButton);
      await tester.tap(resetButton);
      await tester.pumpAndSettle();

      final finalState =
          container.read(settingsControllerProvider).requireValue;
      expect(finalState.playbackSpeed, defaultPlaybackSpeed);
      expect(finalState.equalizer, EqualizerSettings.defaults);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'supports live Party DJ Mode, live crossfade pills, and parametric EQ curve',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              _TestSettingsController.new,
            ),
            appStringsProvider.overrideWithValue(
              const AppStrings(AppLanguage.spanish),
            ),
            playbackSpeedSupportedProvider.overrideWithValue(true),
            audioEffectsSupportedProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: _buildTestTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => InutilAudioEffectsSheet.show(context),
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(InutilAudioEffectsSheet)),
      );

      // Parametric frequency curve is rendered.
      expect(
        find.byKey(const ValueKey('audio-eq-frequency-curve')),
        findsOneWidget,
      );

      // Activate 1-tap Party DJ Mode.
      final partyToggle = find.byKey(const ValueKey('audio-party-mode-toggle'));
      expect(partyToggle, findsOneWidget);
      await tester.tap(partyToggle);
      await tester.pumpAndSettle();

      final partyState =
          container.read(settingsControllerProvider).requireValue;
      expect(partyState.crossfadeEnabled, isTrue);
      expect(partyState.crossfadeDuration, const Duration(seconds: 6));
      expect(partyState.equalizer.loudnessEnabled, isTrue);
      expect(partyState.equalizer.enabled, isTrue);
      expect(partyState.equalizer.presetId, 'bass_boost');

      // Live crossfade duration chip changes crossfade directly from the sheet.
      final chip8s = find.byKey(const ValueKey('audio-crossfade-8s'));
      await tester.ensureVisible(chip8s);
      await tester.tap(chip8s);
      await tester.pumpAndSettle();
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .crossfadeDuration,
        const Duration(seconds: 8),
      );

      // Tapping Party Mode again turns off crossfade & loudness cleanly.
      await tester.ensureVisible(partyToggle);
      await tester.tap(partyToggle);
      await tester.pumpAndSettle();
      final afterOff = container.read(settingsControllerProvider).requireValue;
      expect(afterOff.crossfadeEnabled, isFalse);
      expect(afterOff.equalizer.loudnessEnabled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}

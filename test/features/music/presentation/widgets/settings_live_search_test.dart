import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/youtube_music_auth_controller.dart';
import 'package:inutil_music/features/music/presentation/widgets/settings_panel.dart';

void main() {
  testWidgets('SettingsPanel live search filters cards and restores cleanly', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view
        ..resetPhysicalSize()
        ..resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsControllerProvider.overrideWith(_FakeSettingsController.new),
          youtubeMusicAuthControllerProvider.overrideWith(
            _FakeYouTubeMusicAuthController.new,
          ),
          appStringsProvider.overrideWithValue(
            const AppStrings(AppLanguage.spanish),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsPanel())),
      ),
    );
    await tester.pumpAndSettle();

    final searchField = find.byKey(const ValueKey('settings-search-input'));
    expect(searchField, findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-card-spotify-import')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-card-appearance')),
      findsOneWidget,
    );

    // Search for Spotify -> only Spotify import card stays visible.
    await tester.enterText(searchField, 'spotify');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-card-spotify-import')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-card-appearance')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings-search-clear')),
      findsOneWidget,
    );

    // Accent-insensitive Spanish query for Smart Cache.
    await tester.enterText(searchField, 'caché');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-card-smart-cache')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-card-spotify-import')),
      findsNothing,
    );

    // Unmatched query renders empty state cleanly.
    await tester.enterText(searchField, 'zzzz_no_existe');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-search-empty')),
      findsOneWidget,
    );

    // Clear button restores full settings list.
    await tester.tap(find.byKey(const ValueKey('settings-search-clear')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-search-empty')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings-card-spotify-import')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-card-appearance')),
      findsOneWidget,
    );

    // Search for Tutorial -> finds Recorrido interactivo en vivo directly.
    await tester.enterText(searchField, 'tutorial');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-about-onboarding-tour')),
      findsOneWidget,
    );

    // Search for Gustos -> expands advanced and finds Gustos musicales under Recommendations.
    await tester.enterText(searchField, 'gustos');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-about-taste-profile')),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });
}

class _FakeSettingsController extends SettingsController {
  @override
  Future<SettingsState> build() async => const SettingsState(
    downloadDirectory: 'Inutil-Music',
    language: AppLanguage.spanish,
  );
}

class _FakeYouTubeMusicAuthController extends YouTubeMusicAuthController {
  @override
  YouTubeMusicAuthState build() => const YouTubeMusicAuthState(
    phase: YouTubeMusicAuthPhase.anonymous,
    generation: 0,
  );

  @override
  Future<void> refreshProfile({bool force = false}) async {}
}

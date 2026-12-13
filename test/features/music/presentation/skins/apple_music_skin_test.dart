import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/theme/app_interface_theme.dart';
import 'package:inutil_music/features/music/presentation/skins/apple_sf_icons.dart';
import 'package:inutil_music/features/music/presentation/skins/skin_bottom_navs.dart';
import 'package:inutil_music/features/music/presentation/skins/skin_data_bridge.dart';

void main() {
  testWidgets('Apple Music iOS 26 bottom nav renders all 5 official tabs', (
    tester,
  ) async {
    var selected = 0;
    var appleNew = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: StatefulBuilder(
            builder: (context, setState) => SkinnedBottomNav(
              skin: AppInterfaceTheme.appleMusic,
              selectedIndex: selected,
              homeIndex: 0,
              searchIndex: 1,
              localIndex: 2,
              libraryIndex: 3,
              settingsIndex: 4,
              systemBottomInset: 0,
              appleNewSelected: appleNew,
              onSelectAppleNew: () => setState(() {
                selected = 0;
                appleNew = true;
              }),
              onSelectIndex: (index) => setState(() {
                selected = index;
                if (index == 0) appleNew = false;
              }),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('skin-nav-apple-music')), findsOneWidget);
    expect(find.text('Inicio'), findsOneWidget);
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.text('Radio'), findsOneWidget);
    expect(find.text('Biblioteca'), findsOneWidget);
    expect(find.text('Buscar'), findsOneWidget);

    await tester.tap(find.text('Nuevo'));
    await tester.pumpAndSettle();
    expect(appleNew, isTrue);

    await tester.tap(find.text('Biblioteca'));
    await tester.pumpAndSettle();
    expect(selected, 3);
  });

  testWidgets('AppleCollapsedLiquidDock expands tabs and opens search', (
    tester,
  ) async {
    var expanded = false;
    var searched = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppleCollapsedLiquidDock(
            activeIcon: Icons.home_rounded,
            systemBottomInset: 0,
            miniPlayer: const Text('Cruel World'),
            onExpandTabs: () => expanded = true,
            onOpenSearch: () => searched = true,
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('skin-nav-apple-collapsed')),
      findsOneWidget,
    );
    expect(find.text('Cruel World'), findsOneWidget);

    await tester.tap(find.byType(AppleTabHomeIcon));
    await tester.pump();
    expect(expanded, isTrue);

    await tester.tap(find.byType(AppleTabSearchIcon));
    await tester.pump();
    expect(searched, isTrue);
  });

  testWidgets(
    'AppleDockScrollTracker collapses on first upward swipe and expands on downward swipe',
    (tester) async {
      final tracker = AppleDockScrollTracker();
      addTearDown(tracker.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationListener<ScrollNotification>(
              onNotification: tracker.handleNotification,
              child: ListView.builder(
                itemCount: 40,
                itemBuilder: (_, i) => ListTile(title: Text('Row $i')),
              ),
            ),
          ),
        ),
      );

      expect(tracker.collapsed.value, isFalse);

      // Single swipe up (scroll content down) must collapse on the FIRST drag.
      await tester.drag(find.byType(ListView), const Offset(0, -140));
      await tester.pump();
      expect(tracker.collapsed.value, isTrue);

      // Single swipe down (scroll content up) must expand immediately.
      await tester.drag(find.byType(ListView), const Offset(0, 120));
      await tester.pump();
      expect(tracker.collapsed.value, isFalse);
    },
  );

  testWidgets('Apple Music SF Symbols & Liquid Glass surfaces paint cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppleLiquidGlassSurface(
                width: 44,
                height: 44,
                isCircle: true,
                child: AppleQuoteBubbleIcon(
                  color: Color(0xFF1C1C1E),
                  filled: true,
                ),
              ),
              AppleAirPlayAudioIcon(color: Colors.white),
              ApplePlaylistsIcon(color: Color(0xFFFA243C)),
              AppleMicIcon(color: Color(0xFFFA243C)),
              AppleAlbumsIcon(color: Color(0xFFFA243C)),
              AppleDownloadedIcon(color: Color(0xFFFA243C)),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(AppleLiquidGlassSurface), findsOneWidget);
    expect(find.byType(AppleQuoteBubbleIcon), findsOneWidget);
    expect(find.byType(ApplePlaylistsIcon), findsOneWidget);
    expect(find.byType(AppleDownloadedIcon), findsOneWidget);
  });

  testWidgets('Apple Music Light Mode palette and SF transport icons paint cleanly', (
    tester,
  ) async {
    final lightTheme = applyInterfaceThemeOverride(
      ThemeData.light(useMaterial3: true),
      AppInterfaceTheme.appleMusic,
    );
    expect(lightTheme.brightness, Brightness.light);
    expect(lightTheme.scaffoldBackgroundColor, const Color(0xFFFFFFFF));
    expect(lightTheme.colorScheme.onSurface, const Color(0xFF000000));

    late AppleMusicPalette resolved;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: Builder(
          builder: (context) {
            resolved = AppleMusicPalette.of(context);
            return Scaffold(
              backgroundColor: resolved.canvas,
              body: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AppleBackwardFillIcon(color: Colors.black, height: 22),
                  ApplePauseFillIcon(color: Colors.black, size: 24),
                  ApplePlayFillIcon(color: Colors.black, size: 24),
                  AppleForwardFillIcon(color: Colors.black, height: 22),
                ],
              ),
            );
          },
        ),
      ),
    );

    expect(resolved.isDark, isFalse);
    expect(resolved.canvas, const Color(0xFFFFFFFF));
    expect(resolved.onSurface, const Color(0xFF000000));
    expect(resolved.libraryRowIcon, const Color(0xFF000000));
    expect(find.byType(ApplePauseFillIcon), findsOneWidget);
    expect(find.byType(AppleForwardFillIcon), findsOneWidget);
  });

  testWidgets('Interface themes expose brand-safe names and profile avatar builds cleanly', (
    tester,
  ) async {
    expect(AppInterfaceTheme.original.displayName, 'Inutix Music');
    expect(AppInterfaceTheme.appleMusic.displayName, 'Glass');
    expect(AppInterfaceTheme.tidal.displayName, 'Studio');
    expect(AppInterfaceTheme.youtubeMusic.displayName, 'Wave');
    expect(AppInterfaceTheme.fromCode('spotify'), AppInterfaceTheme.original);
    expect(AppInterfaceTheme.values.length, 4);

    // Wave 2026 bottom bar exposes Inicio | Explorar | Buscar | Biblioteca.
    var waveSelected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: StatefulBuilder(
            builder: (context, setState) => SkinnedBottomNav(
              skin: AppInterfaceTheme.youtubeMusic,
              selectedIndex: waveSelected,
              homeIndex: 0,
              searchIndex: 1,
              localIndex: 2,
              libraryIndex: 3,
              settingsIndex: 4,
              systemBottomInset: 0,
              onSelectIndex: (idx) => setState(() => waveSelected = idx),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('skin-nav-youtube-music')), findsOneWidget);
    expect(find.text('Inicio'), findsOneWidget);
    expect(find.text('Explorar'), findsOneWidget);
    expect(find.text('Buscar'), findsOneWidget);
    expect(find.text('Biblioteca'), findsOneWidget);
    await tester.tap(find.text('Explorar'));
    await tester.pump();
    expect(waveSelected, 2);

    var tapped = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppleProfileAvatarButton(
                initial: 'C',
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('C'), findsOneWidget);
    await tester.tap(find.byType(AppleProfileAvatarButton));
    await tester.pump();
    expect(tapped, isTrue);
  });
}

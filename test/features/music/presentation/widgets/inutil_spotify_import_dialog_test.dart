import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/theme/app_colors.dart';
import 'package:inutil_music/core/theme/app_theme.dart';
import 'package:inutil_music/core/widgets/liquid_glass_surface.dart';
import 'package:inutil_music/features/music/presentation/widgets/inutil_spotify_import_dialog.dart';

ThemeData _buildTestTheme({
  required Brightness brightness,
  required AppVisualTheme visual,
  required AppAccent accent,
  SurfaceBackgroundMode surfaceMode = SurfaceBackgroundMode.accent,
  AppShapeStyle shapeStyle = AppShapeStyle.editorial,
}) {
  final primary = brightness == Brightness.dark
      ? (accent == AppAccent.white ? visual.primaryAccent : accent.seedColor)
      : accent.darkColor;
  final scheme = ColorScheme.fromSeed(
    seedColor: accent.seedColor,
    brightness: brightness,
  ).copyWith(
    primary: primary,
    secondary: accent.darkColor,
    surface: brightness == Brightness.dark
        ? visual.surfaceDark
        : const Color(0xFFF5F8F6),
    surfaceContainerLowest: brightness == Brightness.dark
        ? visual.scaffoldDark
        : Colors.white,
    surfaceContainerLow: brightness == Brightness.dark
        ? visual.surfaceDark
        : const Color(0xFFF0F2F0),
    surfaceContainerHighest: brightness == Brightness.dark
        ? visual.surfaceElevatedDark
        : const Color(0xFFE4E7E4),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: brightness == Brightness.dark
        ? visual.scaffoldDark
        : const Color(0xFFF5F8F6),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.dialogSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceMode,
      ),
      surfaceTintColor: Colors.transparent,
      barrierColor: AppColors.dialogBarrierForTheme(
        scheme,
        backgroundMode: surfaceMode,
      ),
    ),
    extensions: [
      AppAccentTheme.fromAccent(accent),
      AppSurfaceTheme(backgroundMode: surfaceMode),
      AppVisualThemeData(theme: visual),
      AppShapeTheme(style: shapeStyle),
    ],
  );
}

void main() {
  Future<void> openImportDialog(
    WidgetTester tester, {
    required ThemeData theme,
    Size viewport = const Size(390, 844),
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: FilledButton(
                  onPressed: () => showInutilSpotifyImportDialog(context, ref),
                  child: const Text('Abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('se adapta a tema Claro sin usar superficies oscuras fijas', (
    tester,
  ) async {
    final lightTheme = _buildTestTheme(
      brightness: Brightness.light,
      visual: AppVisualTheme.carbonNeutral,
      accent: AppAccent.blue,
    );
    await openImportDialog(tester, theme: lightTheme);

    expect(find.text('Importador de Playlists'), findsOneWidget);
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(SafeArea),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(material.color!.computeLuminance(), greaterThan(0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('mantiene Negro Puro real sin tinte gris cuando el acento es blanco', (
    tester,
  ) async {
    final pureBlackTheme = _buildTestTheme(
      brightness: Brightness.dark,
      visual: AppVisualTheme.pureBlackNeutral,
      accent: AppAccent.white,
    );
    await openImportDialog(tester, theme: pureBlackTheme);

    final materials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(SafeArea),
        matching: find.byType(Material),
      ),
    );
    expect(
      materials.any((m) => m.color == AppVisualTheme.pureBlackNeutral.surfaceDark),
      isTrue,
    );
    expect(
      materials.any(
        (m) =>
            m.color ==
            AppColors.dialogSurfaceForTheme(
              AppAccent.white,
              pureBlackTheme.colorScheme,
              backgroundMode: SurfaceBackgroundMode.accent,
            ),
      ),
      isFalse,
    );

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Analizar Enlace de Spotify'),
    );
    final bg = button.style?.backgroundColor?.resolve({});
    expect(bg, AppVisualTheme.pureBlackNeutral.primaryAccent);
    expect(tester.takeException(), isNull);
  });

  testWidgets('adopta la superficie del tema visual y el color de acento activo', (
    tester,
  ) async {
    final purpleTheme = _buildTestTheme(
      brightness: Brightness.dark,
      visual: AppVisualTheme.carbonNeutral,
      accent: AppAccent.purple,
    );
    await openImportDialog(tester, theme: purpleTheme);

    final expectedDialogBg = Color.alphaBlend(
      AppAccent.purple.seedColor.withValues(alpha: 0.045),
      AppVisualTheme.carbonNeutral.surfaceDark,
    );
    final materials = tester.widgetList<Material>(
      find.descendant(
        of: find.byType(SafeArea),
        matching: find.byType(Material),
      ),
    );
    expect(materials.any((m) => m.color == expectedDialogBg), isTrue);

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Analizar Enlace de Spotify'),
    );
    final bg = button.style?.backgroundColor?.resolve({});
    expect(bg, AppAccent.purple.seedColor);

    expect(find.text('Spotify'), findsOneWidget);
    expect(find.text('Archivo CSV'), findsOneWidget);
    expect(find.text('Texto libre'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('usa LiquidGlassSurface en modo Cristal Líquido y radio Estudio', (
    tester,
  ) async {
    final glassTheme = _buildTestTheme(
      brightness: Brightness.dark,
      visual: AppVisualTheme.pureBlackNeutral,
      accent: AppAccent.red,
      surfaceMode: SurfaceBackgroundMode.liquidGlass,
      shapeStyle: AppShapeStyle.studio,
    );
    await openImportDialog(tester, theme: glassTheme);

    expect(find.byType(LiquidGlassSurface), findsOneWidget);

    // Cambiar entre pestañas funciona en pantallas angostas (360px) sin overflow
    await tester.tap(find.text('Archivo CSV'));
    await tester.pumpAndSettle();
    expect(find.text('Seleccionar Archivo .CSV'), findsOneWidget);

    await tester.tap(find.text('Texto libre'));
    await tester.pumpAndSettle();
    expect(find.text('Importar Lista de Canciones'), findsOneWidget);

    // Validación con lista vacía muestra banner de error con colors.error del tema
    await tester.tap(find.text('Importar Lista de Canciones'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Pega al menos una línea'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('mantiene acento verde cuando el tema activo es Spotify', (
    tester,
  ) async {
    final spotifyTheme = _buildTestTheme(
      brightness: Brightness.dark,
      visual: AppVisualTheme.spotifyOled,
      accent: AppAccent.green,
    );
    await openImportDialog(tester, theme: spotifyTheme, viewport: const Size(360, 740));

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Analizar Enlace de Spotify'),
    );
    final bg = button.style?.backgroundColor?.resolve({});
    expect(bg, AppAccent.green.seedColor);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'detecta enlace de Spotify en portapapeles y permite seleccionar canciones',
    (tester) async {
      const playlistUrl =
          'https://open.spotify.com/playlist/37i9dQZF1DX0XUsuxWHRQd';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': playlistUrl};
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final fakePayload = jsonEncode({
        'props': {
          'pageProps': {
            'state': {
              'data': {
                'entity': {
                  'title': 'Mix Prueba',
                  'trackList': [
                    {
                      'title': 'Canción Uno',
                      'subtitle': 'Artista A',
                      'duration': 180000,
                      'uri': 'spotify:track:1',
                    },
                    {
                      'title': 'Canción Dos',
                      'subtitle': 'Artista B',
                      'duration': 200000,
                      'uri': 'spotify:track:2',
                    },
                  ],
                },
              },
            },
          },
        },
      });
      debugSpotifyEmbedHtmlOverride = (_) async =>
          '<script id="__NEXT_DATA__" type="application/json">$fakePayload</script>';
      addTearDown(() => debugSpotifyEmbedHtmlOverride = null);

      final darkTheme = _buildTestTheme(
        brightness: Brightness.dark,
        visual: AppVisualTheme.carbonNeutral,
        accent: AppAccent.green,
      );
      await openImportDialog(tester, theme: darkTheme);

      expect(find.text('Enlace detectado en portapapeles'), findsOneWidget);
      expect(find.text(playlistUrl), findsOneWidget);

      await tester.tap(find.text('Analizar Enlace de Spotify'));
      await tester.pumpAndSettle();

      expect(find.text('2 de 2 seleccionadas'), findsOneWidget);
      expect(find.text('Importar Playlist Ahora (2 canciones)'), findsOneWidget);

      await tester.ensureVisible(find.text('Canción Uno'));
      await tester.tap(find.text('Canción Uno'));
      await tester.pumpAndSettle();
      expect(find.text('1 de 2 seleccionadas'), findsOneWidget);
      expect(find.text('Importar Playlist Ahora (1 canción)'), findsOneWidget);

      await tester.ensureVisible(find.text('Seleccionar todo'));
      await tester.tap(find.text('Seleccionar todo'));
      await tester.pumpAndSettle();
      expect(find.text('2 de 2 seleccionadas'), findsOneWidget);

      await tester.ensureVisible(find.text('Deseleccionar todo'));
      await tester.tap(find.text('Deseleccionar todo'));
      await tester.pumpAndSettle();
      expect(find.text('0 de 2 seleccionadas'), findsOneWidget);
      expect(find.text('Importar Playlist Ahora (0 canciones)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

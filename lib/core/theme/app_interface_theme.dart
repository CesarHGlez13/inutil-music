import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Full-interface visual skin for the entire application.
///
/// Selecting [original] preserves the native Inutix Music layout, colors,
/// shapes, and visual effects untouched. Selecting any cloned music-app skin
/// transforms the entire interface (Home structure, navigation bar,
/// mini-player, full-screen Now Playing layout, typography, surfaces, and
/// sub-page chrome) while keeping all playback, library, search, and account
/// logic decoupled and intact.
enum AppInterfaceTheme {
  original('original'),
  appleMusic('apple_music'),
  tidal('tidal'),
  spotify('spotify'),
  youtubeMusic('youtube_music');

  const AppInterfaceTheme(this.code);

  final String code;

  bool get isOriginal => this == AppInterfaceTheme.original;

  static AppInterfaceTheme fromCode(String? code) => switch (code) {
    'apple_music' => AppInterfaceTheme.appleMusic,
    'tidal' => AppInterfaceTheme.tidal,
    'spotify' => AppInterfaceTheme.spotify,
    'youtube_music' => AppInterfaceTheme.youtubeMusic,
    _ => AppInterfaceTheme.original,
  };

  /// Display title shown in the theme selector.
  String get displayName => switch (this) {
    AppInterfaceTheme.original => 'Inutix Music',
    AppInterfaceTheme.appleMusic => 'Apple Music',
    AppInterfaceTheme.tidal => 'TIDAL · OpenTune',
    AppInterfaceTheme.spotify => 'Spotify',
    AppInterfaceTheme.youtubeMusic => 'YouTube Music',
  };

  /// Short subtitle describing the structural identity of each skin.
  String get subtitle => switch (this) {
    AppInterfaceTheme.original => 'Interfaz original con tus colores y ajustes',
    AppInterfaceTheme.appleMusic => 'Editorial · Barra translúcida · Crimson',
    AppInterfaceTheme.tidal => 'Hi-Fi · Negro puro · Insignias HiRes FLAC',
    AppInterfaceTheme.spotify => 'Grid rápido 2×3 · Chips · Verde vibrante',
    AppInterfaceTheme.youtubeMusic =>
      'Selecciones 4 filas · Marcado 3×3 · Rojo',
  };

  /// Short badge tag for the selector cards.
  String get badgeLabel => switch (this) {
    AppInterfaceTheme.original => 'Predeterminado',
    AppInterfaceTheme.appleMusic => 'iOS Editorial',
    AppInterfaceTheme.tidal => 'Hi-Fi FLAC',
    AppInterfaceTheme.spotify => 'Streaming',
    AppInterfaceTheme.youtubeMusic => 'Radio & Mix',
  };

  /// Primary brand accent used across active controls and badges.
  Color get primaryAccent => switch (this) {
    AppInterfaceTheme.original => const Color(0xFFF5F7F5),
    AppInterfaceTheme.appleMusic => const Color(0xFFFA243C),
    AppInterfaceTheme.tidal => const Color(0xFFFFFFFF),
    AppInterfaceTheme.spotify => const Color(0xFF1ED760),
    AppInterfaceTheme.youtubeMusic => const Color(0xFFFF0000),
  };

  /// Secondary accent (e.g. Tidal golden FLAC badge / player highlight).
  Color get secondaryAccent => switch (this) {
    AppInterfaceTheme.original => const Color(0xFF3D8BFF),
    AppInterfaceTheme.appleMusic => const Color(0xFFFF4DC3),
    AppInterfaceTheme.tidal => const Color(0xFFFFFFFF),
    AppInterfaceTheme.spotify => const Color(0xFF1DB954),
    AppInterfaceTheme.youtubeMusic => const Color(0xFFFFFFFF),
  };

  /// Signature Apple Music hero gradient (red → magenta → aubergine) used on
  /// editorial hero cards and the profile ring.
  List<Color> get heroGradient => switch (this) {
    AppInterfaceTheme.appleMusic => const [
      Color(0xFFFA243C),
      Color(0xFFFF4DC3),
      Color(0xFF591962),
    ],
    _ => const [Color(0xFF1E1E20), Color(0xFF121212)],
  };

  /// Base scaffold canvas color for the skin.
  Color get canvasColor => switch (this) {
    AppInterfaceTheme.original => const Color(0xFF0A0D0B),
    AppInterfaceTheme.appleMusic => const Color(0xFF000000),
    AppInterfaceTheme.tidal => const Color(0xFF000000),
    AppInterfaceTheme.spotify => const Color(0xFF121212),
    AppInterfaceTheme.youtubeMusic => const Color(0xFF030303),
  };

  /// Elevated card / panel surface color.
  Color get surfaceColor => switch (this) {
    AppInterfaceTheme.original => const Color(0xFF161B18),
    AppInterfaceTheme.appleMusic => const Color(0xFF1C1C1E),
    AppInterfaceTheme.tidal => const Color(0xFF141418),
    AppInterfaceTheme.spotify => const Color(0xFF181818),
    AppInterfaceTheme.youtubeMusic => const Color(0xFF1D1D1D),
  };

  /// Elevated surface for nav bar / chips / inputs.
  Color get chromeColor => switch (this) {
    AppInterfaceTheme.original => const Color(0xFF181D1A),
    // Official Apple Music 7.0.3 `apple_material_background_dark` token.
    AppInterfaceTheme.appleMusic => const Color(0xFF262628),
    AppInterfaceTheme.tidal => const Color(0xFF0E0E12),
    AppInterfaceTheme.spotify => const Color(0xFF282828),
    AppInterfaceTheme.youtubeMusic => const Color(0xFF212121),
  };

  /// Hairline divider / subtle border color.
  Color get borderColor => switch (this) {
    AppInterfaceTheme.original => const Color(0x26FFFFFF),
    AppInterfaceTheme.appleMusic => const Color(0x1FFFFFFF),
    AppInterfaceTheme.tidal => const Color(0xFF26262C),
    AppInterfaceTheme.spotify => const Color(0x1AFFFFFF),
    AppInterfaceTheme.youtubeMusic => const Color(0x22FFFFFF),
  };

  /// Primary text color on dark skin surfaces.
  Color get onSurfaceColor => const Color(0xFFF6F6F7);

  /// Brand typeface used across the cloned interface so each skin reads with
  /// the same typographic personality as the real app (Apple: SF-Pro-like
  /// Inter; Spotify: Circular-like Montserrat; YTM: Roboto/Google Sans;
  /// TIDAL: neutral grotesque Inter per the official redesign).
  String? get brandFontFamily => switch (this) {
    AppInterfaceTheme.original => null,
    // Genuine SF Pro extracted from the real Apple Music 7.0.3 APK.
    AppInterfaceTheme.appleMusic => 'SF Pro',
    AppInterfaceTheme.tidal => 'Inter',
    AppInterfaceTheme.spotify => 'Montserrat',
    AppInterfaceTheme.youtubeMusic => 'Roboto',
  };

  /// Muted secondary text color.
  Color get mutedTextColor => switch (this) {
    AppInterfaceTheme.original => const Color(0xFFA0ABA4),
    AppInterfaceTheme.appleMusic => const Color(0xFF98989F),
    AppInterfaceTheme.tidal => const Color(0xFF8C8D96),
    AppInterfaceTheme.spotify => const Color(0xFFB3B3B3),
    AppInterfaceTheme.youtubeMusic => const Color(0xFFAAAAAA),
  };

  /// Card corner radius characteristic of each app.
  double get cardRadius => switch (this) {
    AppInterfaceTheme.original => 16.0,
    AppInterfaceTheme.appleMusic => 14.0,
    AppInterfaceTheme.tidal => 12.0,
    AppInterfaceTheme.spotify => 6.0,
    AppInterfaceTheme.youtubeMusic => 8.0,
  };

  /// Editorial font family override for titles when applicable.
  String? get displayFontFamily => switch (this) {
    _ => null,
  };
}

/// Exposes the active [AppInterfaceTheme] through `Theme.of(context)`.
@immutable
class AppInterfaceThemeData extends ThemeExtension<AppInterfaceThemeData> {
  const AppInterfaceThemeData({this.skin = AppInterfaceTheme.original});

  final AppInterfaceTheme skin;

  @override
  AppInterfaceThemeData copyWith({AppInterfaceTheme? skin}) {
    return AppInterfaceThemeData(skin: skin ?? this.skin);
  }

  @override
  AppInterfaceThemeData lerp(
    ThemeExtension<AppInterfaceThemeData>? other,
    double t,
  ) {
    if (other is! AppInterfaceThemeData) return this;
    return t < 0.5 ? this : other;
  }
}

/// Reads the active [AppInterfaceTheme] from [BuildContext].
AppInterfaceTheme appInterfaceThemeFor(BuildContext context) {
  return Theme.of(context).extension<AppInterfaceThemeData>()?.skin ??
      AppInterfaceTheme.original;
}

/// Applies the cloned app's visual palette, surface colors, card geometry,
/// and typography across pushed sub-pages (Search, Library, Local, Settings,
/// Artist, Album, Lyrics, Login, and dialogs).
///
/// When [skin] is [AppInterfaceTheme.original], [base] is returned untouched
/// with only the [AppInterfaceThemeData] extension attached.
ThemeData applyInterfaceThemeOverride(ThemeData base, AppInterfaceTheme skin) {
  final existingExtensions = Map<Object, ThemeExtension<dynamic>>.from(
    base.extensions,
  );
  existingExtensions[AppInterfaceThemeData] = AppInterfaceThemeData(skin: skin);

  if (skin.isOriginal) {
    return base.copyWith(extensions: existingExtensions.values);
  }

  final accent = skin.primaryAccent;
  final onPrimary = accent.computeLuminance() > 0.5
      ? const Color(0xFF0A0A0A)
      : Colors.white;
  final scheme = ColorScheme.dark(
    primary: accent,
    onPrimary: onPrimary,
    primaryContainer: accent.withValues(alpha: 0.22),
    onPrimaryContainer: Colors.white,
    secondary: skin.secondaryAccent,
    onSecondary: skin.secondaryAccent.computeLuminance() > 0.5
        ? const Color(0xFF0A0A0A)
        : Colors.white,
    secondaryContainer: skin.chromeColor,
    onSecondaryContainer: skin.onSurfaceColor,
    tertiary: skin.secondaryAccent,
    surface: skin.canvasColor,
    onSurface: skin.onSurfaceColor,
    surfaceContainerLowest: skin.canvasColor,
    surfaceContainerLow: skin.surfaceColor,
    surfaceContainer: skin.surfaceColor,
    surfaceContainerHigh: skin.chromeColor,
    surfaceContainerHighest: Color.alphaBlend(
      Colors.white.withValues(alpha: 0.06),
      skin.chromeColor,
    ),
    onSurfaceVariant: skin.mutedTextColor,
    outline: skin.borderColor,
    outlineVariant: skin.borderColor,
  );

  // Align Inutix custom theme extensions so shared widgets (SettingsPanel,
  // LibraryPanel, SearchView, LocalMusicPanel, ArtistProfilePage) adopt the
  // active skin's exact surfaces without breaking contrast.
  final mappedAccent = switch (skin) {
    AppInterfaceTheme.appleMusic => AppAccent.red,
    AppInterfaceTheme.tidal => AppAccent.blue,
    AppInterfaceTheme.spotify => AppAccent.green,
    AppInterfaceTheme.youtubeMusic => AppAccent.red,
    AppInterfaceTheme.original => AppAccent.white,
  };
  final mappedShape = switch (skin) {
    AppInterfaceTheme.appleMusic => AppShapeStyle.organic,
    AppInterfaceTheme.tidal => AppShapeStyle.studio,
    AppInterfaceTheme.spotify => AppShapeStyle.editorial,
    AppInterfaceTheme.youtubeMusic => AppShapeStyle.editorial,
    AppInterfaceTheme.original => AppShapeStyle.organic,
  };

  existingExtensions[AppAccentTheme] = AppAccentTheme.fromAccent(mappedAccent);
  existingExtensions[AppSurfaceTheme] = const AppSurfaceTheme(
    backgroundMode: SurfaceBackgroundMode.accent,
  );
  existingExtensions[AppVisualThemeData] = const AppVisualThemeData(
    theme: AppVisualTheme.pureBlackNeutral,
  );
  existingExtensions[AppShapeTheme] = AppShapeTheme(style: mappedShape);

  return base.copyWith(
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: skin.canvasColor,
    canvasColor: skin.canvasColor,
    cardColor: skin.surfaceColor,
    dividerColor: skin.borderColor,
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: skin.canvasColor,
      foregroundColor: skin.onSurfaceColor,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: skin.surfaceColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(skin.cardRadius),
        side: BorderSide(color: skin.borderColor),
      ),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: skin == AppInterfaceTheme.appleMusic
          ? skin.chromeColor
          : skin.surfaceColor,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: skin == AppInterfaceTheme.appleMusic
          ? skin.chromeColor
          : skin.surfaceColor,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: skin.chromeColor,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(
          skin == AppInterfaceTheme.spotify ? 8 : 12,
        ),
        borderSide: BorderSide.none,
      ),
    ),
    // Propagate the brand typeface through the ThemeData so Material/Scaffold/
    // Card/Dialog and pushed routes inherit it (DefaultTextStyle alone is
    // reset by Material widgets).
    textTheme: skin.brandFontFamily == null
        ? base.textTheme
        : base.textTheme.apply(fontFamily: skin.brandFontFamily),
    primaryTextTheme: skin.brandFontFamily == null
        ? base.primaryTextTheme
        : base.primaryTextTheme.apply(fontFamily: skin.brandFontFamily),
    extensions: existingExtensions.values,
  );
}

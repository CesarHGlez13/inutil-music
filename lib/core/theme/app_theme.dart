import 'package:flutter/material.dart';

/// The appearance modes exposed by the settings screen.
enum AppThemeMode {
  system,
  light,
  dark;

  String get code => name;

  ThemeMode get materialMode => switch (this) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };

  static AppThemeMode fromCode(String? code) => switch (code) {
    'light' => AppThemeMode.light,
    'system' => AppThemeMode.system,
    _ => AppThemeMode.dark,
  };
}

/// Background treatment shared by fixed application chrome such as tab
/// headings and navigation menus.
enum SurfaceBackgroundMode {
  accent,
  transparent,
  liquidGlass;

  String get code => name;

  bool get usesBackdrop => this != SurfaceBackgroundMode.accent;

  bool get isLiquidGlass => this == SurfaceBackgroundMode.liquidGlass;

  static SurfaceBackgroundMode fromCode(String? code) => switch (code) {
    'transparent' => SurfaceBackgroundMode.transparent,
    'liquidGlass' => SurfaceBackgroundMode.liquidGlass,
    _ => SurfaceBackgroundMode.accent,
  };
}

/// Accent palettes are intentionally small and curated so every choice keeps
/// enough contrast for buttons, tabs, and progress indicators.
enum AppAccent {
  white,
  green,
  blue,
  purple,
  orange,
  red,
  yellow,
  pink,
  teal,
  cyan,
  indigo,
  lime,
  mint,
  magenta,
  coral,
  brown,
  lavender,
  ocean;

  String get code => name;

  Color get seedColor => switch (this) {
    AppAccent.white => const Color(0xFFF5F7F5),
    AppAccent.green => const Color(0xFF18C75A),
    AppAccent.blue => const Color(0xFF3D8BFF),
    AppAccent.purple => const Color(0xFFA66CFF),
    AppAccent.orange => const Color(0xFFFFA047),
    AppAccent.red => const Color(0xFFFF3B3F),
    AppAccent.yellow => const Color(0xFFFFD54F),
    AppAccent.pink => const Color(0xFFFF5C93),
    AppAccent.teal => const Color(0xFF2DD4BF),
    AppAccent.cyan => const Color(0xFF22D3EE),
    AppAccent.indigo => const Color(0xFF818CF8),
    AppAccent.lime => const Color(0xFFA3E635),
    AppAccent.mint => const Color(0xFF6EE7B7),
    AppAccent.magenta => const Color(0xFFD946EF),
    AppAccent.coral => const Color(0xFFFF6F61),
    AppAccent.brown => const Color(0xFF8D6E63),
    AppAccent.lavender => const Color(0xFFC4B5FD),
    AppAccent.ocean => const Color(0xFF38BDF8),
  };

  Color get darkColor => switch (this) {
    AppAccent.white => const Color(0xFF8E9891),
    AppAccent.green => const Color(0xFF0B8F43),
    AppAccent.blue => const Color(0xFF1F58B5),
    AppAccent.purple => const Color(0xFF6C2FC7),
    AppAccent.orange => const Color(0xFFC86A16),
    AppAccent.red => const Color(0xFFC62828),
    AppAccent.yellow => const Color(0xFFC49A00),
    AppAccent.pink => const Color(0xFFC52D65),
    AppAccent.teal => const Color(0xFF0F8F80),
    AppAccent.cyan => const Color(0xFF0E7490),
    AppAccent.indigo => const Color(0xFF4338CA),
    AppAccent.lime => const Color(0xFF4D7C0F),
    AppAccent.mint => const Color(0xFF047857),
    AppAccent.magenta => const Color(0xFF86198F),
    AppAccent.coral => const Color(0xFFB8322A),
    AppAccent.brown => const Color(0xFF4E342E),
    AppAccent.lavender => const Color(0xFF6D28D9),
    AppAccent.ocean => const Color(0xFF0369A1),
  };

  static AppAccent fromCode(String? code) => switch (code) {
    'white' => AppAccent.white,
    'green' => AppAccent.green,
    'blue' => AppAccent.blue,
    'purple' => AppAccent.purple,
    'orange' => AppAccent.orange,
    'red' => AppAccent.red,
    'yellow' => AppAccent.yellow,
    'pink' => AppAccent.pink,
    'teal' => AppAccent.teal,
    'cyan' => AppAccent.cyan,
    'indigo' => AppAccent.indigo,
    'lime' => AppAccent.lime,
    'mint' => AppAccent.mint,
    'magenta' => AppAccent.magenta,
    'coral' => AppAccent.coral,
    'brown' => AppAccent.brown,
    'amber' => AppAccent.brown,
    'lavender' => AppAccent.lavender,
    'ocean' => AppAccent.ocean,
    _ => AppAccent.white,
  };
}

/// Theme data used by widgets that need the accent gradient rather than a
/// single Material color (for example download progress bars).
@immutable
class AppAccentTheme extends ThemeExtension<AppAccentTheme> {
  const AppAccentTheme({required this.accent});

  final AppAccent accent;

  Color get seed => accent.seedColor;
  Color get dark => accent.darkColor;
  List<Color> get downloadGradient => [seed, dark];

  static AppAccentTheme fromAccent(AppAccent accent) {
    return AppAccentTheme(accent: accent);
  }

  @override
  AppAccentTheme copyWith({AppAccent? accent}) {
    return AppAccentTheme(accent: accent ?? this.accent);
  }

  @override
  AppAccentTheme lerp(ThemeExtension<AppAccentTheme>? other, double t) {
    if (other is! AppAccentTheme) {
      return this;
    }
    return t < 0.5 ? this : other;
  }
}

/// Makes the persisted surface preference available to presentation widgets
/// without coupling reusable chrome to the settings provider.
@immutable
class AppSurfaceTheme extends ThemeExtension<AppSurfaceTheme> {
  const AppSurfaceTheme({required this.backgroundMode});

  final SurfaceBackgroundMode backgroundMode;

  bool get isTransparent => backgroundMode == SurfaceBackgroundMode.transparent;
  bool get usesBackdrop => backgroundMode.usesBackdrop;
  bool get isLiquidGlass => backgroundMode.isLiquidGlass;

  @override
  AppSurfaceTheme copyWith({SurfaceBackgroundMode? backgroundMode}) {
    return AppSurfaceTheme(
      backgroundMode: backgroundMode ?? this.backgroundMode,
    );
  }

  @override
  AppSurfaceTheme lerp(ThemeExtension<AppSurfaceTheme>? other, double t) {
    if (other is! AppSurfaceTheme) {
      return this;
    }
    return t < 0.5 ? this : other;
  }
}

/// Curated, neutral-first editorial themes with zero garish AI neon colors.
/// Defaults to Carbon Neutral (#121212) with solid floating navigation dock,
/// plus the restored Original Inutix palette, true #000000 OLED Neutral,
/// and Spotify Pure Black + Green.
enum AppVisualTheme {
  carbonNeutral,
  inutixOriginal,
  pureBlackNeutral,
  spotifyOled,
  calm2026,
  appleObsidian;

  String get code => name;

  bool get isPureBlack =>
      this == AppVisualTheme.pureBlackNeutral ||
      this == AppVisualTheme.spotifyOled;

  bool get isNeutral => this != AppVisualTheme.spotifyOled;

  /// iX CALM 2026 soft-minimalism preset: warm carbon instead of clinical
  /// black, one calm lavender accent, and generous rounded geometry.
  bool get isCalm2026 => this == AppVisualTheme.calm2026;

  String get displayName => switch (this) {
    AppVisualTheme.carbonNeutral => 'Carbón',
    AppVisualTheme.inutixOriginal => 'Original',
    AppVisualTheme.pureBlackNeutral => 'Negro Puro',
    AppVisualTheme.spotifyOled => 'Spotify',
    AppVisualTheme.calm2026 => 'Calm 2026',
    AppVisualTheme.appleObsidian => 'Apple',
  };

  String get subtitle => switch (this) {
    AppVisualTheme.carbonNeutral => 'Gris neutro',
    AppVisualTheme.inutixOriginal => 'Inutix clásico',
    AppVisualTheme.pureBlackNeutral => 'OLED neutro',
    AppVisualTheme.spotifyOled => 'Negro + verde',
    AppVisualTheme.calm2026 => 'Minimalismo inmersivo',
    AppVisualTheme.appleObsidian => 'Obsidiana + rojo',
  };

  Color get scaffoldDark => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFF121212),
    AppVisualTheme.inutixOriginal => const Color(0xFF070709),
    AppVisualTheme.pureBlackNeutral => const Color(0xFF000000),
    AppVisualTheme.spotifyOled => const Color(0xFF000000),
    AppVisualTheme.calm2026 => const Color(0xFF101014),
    AppVisualTheme.appleObsidian => const Color(0xFF1C1C1E),
  };

  Color get surfaceDark => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFF181818),
    AppVisualTheme.inutixOriginal => const Color(0xFF0C0C0F),
    AppVisualTheme.pureBlackNeutral => const Color(0xFF0B0B0B),
    AppVisualTheme.spotifyOled => const Color(0xFF0A0A0A),
    AppVisualTheme.calm2026 => const Color(0xFF1A1A20),
    AppVisualTheme.appleObsidian => const Color(0xFF2C2C2E),
  };

  Color get surfaceElevatedDark => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFF232323),
    AppVisualTheme.inutixOriginal => const Color(0xFF15151C),
    AppVisualTheme.pureBlackNeutral => const Color(0xFF161616),
    AppVisualTheme.spotifyOled => const Color(0xFF161616),
    AppVisualTheme.calm2026 => const Color(0xFF22222A),
    AppVisualTheme.appleObsidian => const Color(0xFF3A3A3C),
  };

  /// Fully opaque solid surface color for the floating navigation dock and
  /// detached search button when Solid surface mode is active.
  Color get dockSolidDark => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFF242424),
    AppVisualTheme.inutixOriginal => const Color(0xFF181820),
    AppVisualTheme.pureBlackNeutral => const Color(0xFF171717),
    AppVisualTheme.spotifyOled => const Color(0xFF171717),
    AppVisualTheme.calm2026 => const Color(0xFF1E1E26),
    AppVisualTheme.appleObsidian => const Color(0xFF2C2C2E),
  };

  Color get chipDark => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFF2A2A2A),
    AppVisualTheme.inutixOriginal => const Color(0xFF1C1C22),
    AppVisualTheme.pureBlackNeutral => const Color(0xFF1E1E1E),
    AppVisualTheme.spotifyOled => const Color(0xFF1E1E1E),
    AppVisualTheme.calm2026 => const Color(0xFF26262E),
    AppVisualTheme.appleObsidian => const Color(0xFF3A3A3C),
  };

  Color get primaryAccent => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFFF2F2F2),
    AppVisualTheme.inutixOriginal => const Color(0xFFF5F7F5),
    AppVisualTheme.pureBlackNeutral => const Color(0xFFFFFFFF),
    AppVisualTheme.spotifyOled => const Color(0xFF1ED760),
    AppVisualTheme.calm2026 => const Color(0xFFA78BFA),
    AppVisualTheme.appleObsidian => const Color(0xFFFA243C),
  };

  Color get avatarFill => switch (this) {
    AppVisualTheme.carbonNeutral => const Color(0xFF2C2C2E),
    AppVisualTheme.inutixOriginal => const Color(0xFF24242B),
    AppVisualTheme.pureBlackNeutral => const Color(0xFF222222),
    AppVisualTheme.spotifyOled => const Color(0xFF242424),
    AppVisualTheme.calm2026 => const Color(0xFF26262E),
    AppVisualTheme.appleObsidian => const Color(0xFF3A3A3C),
  };

  AppAccent get matchingAccent => switch (this) {
    AppVisualTheme.carbonNeutral => AppAccent.white,
    AppVisualTheme.inutixOriginal => AppAccent.white,
    AppVisualTheme.pureBlackNeutral => AppAccent.white,
    AppVisualTheme.spotifyOled => AppAccent.green,
    AppVisualTheme.calm2026 => AppAccent.lavender,
    AppVisualTheme.appleObsidian => AppAccent.red,
  };

  static AppVisualTheme fromCode(String? code) => switch (code) {
    'carbonNeutral' => AppVisualTheme.carbonNeutral,
    'spotifyCarbon' => AppVisualTheme.carbonNeutral,
    'inutixOriginal' => AppVisualTheme.inutixOriginal,
    'pureBlackNeutral' => AppVisualTheme.pureBlackNeutral,
    'appleNoir' => AppVisualTheme.pureBlackNeutral,
    'spotifyOled' => AppVisualTheme.spotifyOled,
    'calm2026' => AppVisualTheme.calm2026,
    'appleObsidian' => AppVisualTheme.appleObsidian,
    _ => AppVisualTheme.carbonNeutral,
  };
}

/// Global geometry preset applied consistently across cards, covers, chips,
/// hero banners, and containers throughout the app.
enum AppShapeStyle {
  editorial,
  organic,
  studio,
  calm;

  String get code => name;

  String get displayName => switch (this) {
    AppShapeStyle.editorial => 'Editorial',
    AppShapeStyle.organic => 'Orgánico',
    AppShapeStyle.studio => 'Estudio',
    AppShapeStyle.calm => 'Calm',
  };

  String get subtitle => switch (this) {
    AppShapeStyle.editorial => 'Bordes limpios estilo Spotify',
    AppShapeStyle.organic => 'Curvas amplias estilo Inutix',
    AppShapeStyle.studio => 'Recto y preciso estilo Hi-Fi',
    AppShapeStyle.calm => 'Curvas suaves estilo 2026',
  };

  double get cardRadius => switch (this) {
    AppShapeStyle.editorial => 12.0,
    AppShapeStyle.organic => 18.0,
    AppShapeStyle.studio => 6.0,
    AppShapeStyle.calm => 24.0,
  };

  double get artworkRadius => switch (this) {
    AppShapeStyle.editorial => 8.0,
    AppShapeStyle.organic => 13.0,
    AppShapeStyle.studio => 4.0,
    AppShapeStyle.calm => 20.0,
  };

  double get chipRadius => switch (this) {
    AppShapeStyle.editorial => 999.0,
    AppShapeStyle.organic => 999.0,
    AppShapeStyle.studio => 8.0,
    AppShapeStyle.calm => 999.0,
  };

  double get heroRadius => switch (this) {
    AppShapeStyle.editorial => 14.0,
    AppShapeStyle.organic => 22.0,
    AppShapeStyle.studio => 8.0,
    AppShapeStyle.calm => 28.0,
  };

  static AppShapeStyle fromCode(String? code) => switch (code) {
    'editorial' => AppShapeStyle.editorial,
    'organic' => AppShapeStyle.organic,
    'studio' => AppShapeStyle.studio,
    'calm' => AppShapeStyle.calm,
    _ => AppShapeStyle.organic,
  };
}

@immutable
class AppVisualThemeData extends ThemeExtension<AppVisualThemeData> {
  const AppVisualThemeData({required this.theme});

  final AppVisualTheme theme;

  Color get scaffoldDark => theme.scaffoldDark;
  Color get surfaceDark => theme.surfaceDark;
  Color get surfaceElevatedDark => theme.surfaceElevatedDark;
  Color get chipDark => theme.chipDark;
  Color get primaryAccent => theme.primaryAccent;
  Color get avatarFill => theme.avatarFill;

  @override
  AppVisualThemeData copyWith({AppVisualTheme? theme}) =>
      AppVisualThemeData(theme: theme ?? this.theme);

  @override
  AppVisualThemeData lerp(ThemeExtension<AppVisualThemeData>? other, double t) {
    if (other is! AppVisualThemeData) return this;
    return t < 0.5 ? this : other;
  }
}

@immutable
class AppShapeTheme extends ThemeExtension<AppShapeTheme> {
  const AppShapeTheme({
    required this.style,
    this.cardRadiusOverride,
    this.artworkRadiusOverride,
    this.heroRadiusOverride,
  });

  final AppShapeStyle style;

  /// Per-preset geometry overrides (e.g. Apple Music's 24px cards vs Tidal's
  /// 4px razor edges) so the whole app clones each brand's real shape system.
  final double? cardRadiusOverride;
  final double? artworkRadiusOverride;
  final double? heroRadiusOverride;

  double get cardRadius => cardRadiusOverride ?? style.cardRadius;
  double get artworkRadius => artworkRadiusOverride ?? style.artworkRadius;
  double get chipRadius => style.chipRadius;
  double get heroRadius => heroRadiusOverride ?? style.heroRadius;

  @override
  AppShapeTheme copyWith({
    AppShapeStyle? style,
    Object? cardRadiusOverride = _unchangedShapeOverride,
    Object? artworkRadiusOverride = _unchangedShapeOverride,
    Object? heroRadiusOverride = _unchangedShapeOverride,
  }) => AppShapeTheme(
    style: style ?? this.style,
    cardRadiusOverride: identical(cardRadiusOverride, _unchangedShapeOverride)
        ? this.cardRadiusOverride
        : cardRadiusOverride as double?,
    artworkRadiusOverride: identical(artworkRadiusOverride, _unchangedShapeOverride)
        ? this.artworkRadiusOverride
        : artworkRadiusOverride as double?,
    heroRadiusOverride: identical(heroRadiusOverride, _unchangedShapeOverride)
        ? this.heroRadiusOverride
        : heroRadiusOverride as double?,
  );

  @override
  AppShapeTheme lerp(ThemeExtension<AppShapeTheme>? other, double t) {
    if (other is! AppShapeTheme) return this;
    return t < 0.5 ? this : other;
  }
}

const Object _unchangedShapeOverride = Object();

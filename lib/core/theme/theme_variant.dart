import 'package:flutter/material.dart';

/// Structural identity of a visual theme.
///
/// Unlike [AppVisualTheme] (which only swaps palettes), an
/// [AppThemeVariant] re-skins the WHOLE player experience: layout, cover
/// shape/size, button style, typography scale, information density and
/// background. Playback logic never reads this enum — only presentation does.
enum AppThemeVariant {
  /// The existing Inútil Music player (unchanged legacy path).
  classic,

  /// iX CALM 2026: soft carbon + calm lavender, deep immersion.
  ixCalm,

  /// Minimal/modern with a dynamic accent and typographic focus.
  modernMinimal,

  /// Immersive: full-bleed blurred artwork behind clean controls.
  immersiveBlur,

  /// Retro Hi-Fi: spinning vinyl, hardware panels, amber glow.
  retroHifi;

  String get code => name;

  String get displayName => switch (this) {
    AppThemeVariant.classic => 'Clásico',
    AppThemeVariant.ixCalm => 'iX CALM 2026',
    AppThemeVariant.modernMinimal => 'Minimal Moderno',
    AppThemeVariant.immersiveBlur => 'Inmersivo Blur',
    AppThemeVariant.retroHifi => 'Retro Hi-Fi',
  };

  String get subtitle => switch (this) {
    AppThemeVariant.classic => 'El reproductor de siempre',
    AppThemeVariant.ixCalm => 'Carbón suave + lavanda, inmersión total',
    AppThemeVariant.modernMinimal => 'Tipografía grande, acento dinámico',
    AppThemeVariant.immersiveBlur => 'Portada difusa, controles limpios',
    AppThemeVariant.retroHifi => 'Vinilo giratorio y paneles analógicos',
  };

  static AppThemeVariant fromCode(String? code) => switch (code) {
    'ixCalm' => AppThemeVariant.ixCalm,
    'modernMinimal' => AppThemeVariant.modernMinimal,
    'immersiveBlur' => AppThemeVariant.immersiveBlur,
    'retroHifi' => AppThemeVariant.retroHifi,
    _ => AppThemeVariant.classic,
  };
}

/// Cover geometry: rounded square (modern), circular vinyl (retro) or
/// full-bleed background art (immersive).
enum CoverShape { roundedSquare, circularVinyl, fullBleed }

/// Overall screen arrangement of the now-playing experience.
enum PlayerLayoutMode { verticalClassic, centeredImmersive, retroPanel }

/// Control affordance language.
enum ControlButtonStyle { modernMinimal, largeFocus, retroHardware }

/// How much metadata the screen shows.
enum InfoDensity { compact, comfortable, rich }

/// Background treatment.
enum BackgroundStyle { flatCarbon, artworkBlur, retroTexture }

/// Structural + palette tokens a variant contributes on top of the base
/// [ThemeData]. Registered as a [ThemeExtension] so any widget can read the
/// active variant's geometry without knowing the variant itself.
@immutable
class ThemeStructureTokens extends ThemeExtension<ThemeStructureTokens> {
  const ThemeStructureTokens({
    required this.coverShape,
    required this.layoutMode,
    required this.buttonStyle,
    required this.density,
    required this.typographyScale,
    required this.backgroundStyle,
    required this.accent,
    required this.scaffold,
    required this.surface,
    required this.textPrimary,
    required this.textSecondary,
    required this.cardRadius,
    required this.controlSize,
    this.monoFonts = false,
  });

  final CoverShape coverShape;
  final PlayerLayoutMode layoutMode;
  final ControlButtonStyle buttonStyle;
  final InfoDensity density;
  final double typographyScale;
  final BackgroundStyle backgroundStyle;
  final Color accent;
  final Color scaffold;
  final Color surface;
  final Color textPrimary;
  final Color textSecondary;
  final double cardRadius;
  final double controlSize;
  final bool monoFonts;

  @override
  ThemeStructureTokens copyWith({
    CoverShape? coverShape,
    PlayerLayoutMode? layoutMode,
    ControlButtonStyle? buttonStyle,
    InfoDensity? density,
    double? typographyScale,
    BackgroundStyle? backgroundStyle,
    Color? accent,
    Color? scaffold,
    Color? surface,
    Color? textPrimary,
    Color? textSecondary,
    double? cardRadius,
    double? controlSize,
    bool? monoFonts,
  }) {
    return ThemeStructureTokens(
      coverShape: coverShape ?? this.coverShape,
      layoutMode: layoutMode ?? this.layoutMode,
      buttonStyle: buttonStyle ?? this.buttonStyle,
      density: density ?? this.density,
      typographyScale: typographyScale ?? this.typographyScale,
      backgroundStyle: backgroundStyle ?? this.backgroundStyle,
      accent: accent ?? this.accent,
      scaffold: scaffold ?? this.scaffold,
      surface: surface ?? this.surface,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      cardRadius: cardRadius ?? this.cardRadius,
      controlSize: controlSize ?? this.controlSize,
      monoFonts: monoFonts ?? this.monoFonts,
    );
  }

  @override
  ThemeExtension<ThemeStructureTokens> lerp(
    ThemeExtension<ThemeStructureTokens>? other,
    double t,
  ) {
    if (other is! ThemeStructureTokens) return this;
    return t < 0.5 ? this : other;
  }
}

/// Variant → structural tokens + palette. Single source of truth for the
/// look of each theme; adding a future theme means adding one case here.
extension AppThemeVariantStructure on AppThemeVariant {
  ThemeStructureTokens get structure => switch (this) {
    AppThemeVariant.classic => const ThemeStructureTokens(
      coverShape: CoverShape.roundedSquare,
      layoutMode: PlayerLayoutMode.verticalClassic,
      buttonStyle: ControlButtonStyle.modernMinimal,
      density: InfoDensity.comfortable,
      typographyScale: 1.0,
      backgroundStyle: BackgroundStyle.flatCarbon,
      accent: Color(0xFFF2F2F2),
      scaffold: Color(0xFF121212),
      surface: Color(0xFF181818),
      textPrimary: Color(0xFFF5F5F7),
      textSecondary: Color(0xFFA7A7B3),
      cardRadius: 18.0,
      controlSize: 56.0,
    ),
    AppThemeVariant.ixCalm => const ThemeStructureTokens(
      coverShape: CoverShape.roundedSquare,
      layoutMode: PlayerLayoutMode.centeredImmersive,
      buttonStyle: ControlButtonStyle.modernMinimal,
      density: InfoDensity.compact,
      typographyScale: 1.05,
      backgroundStyle: BackgroundStyle.flatCarbon,
      accent: Color(0xFFA78BFA),
      scaffold: Color(0xFF101014),
      surface: Color(0xFF1A1A20),
      textPrimary: Color(0xFFF2F2F0),
      textSecondary: Color(0xFF8A8A94),
      cardRadius: 24.0,
      controlSize: 64.0,
    ),
    AppThemeVariant.modernMinimal => const ThemeStructureTokens(
      coverShape: CoverShape.roundedSquare,
      layoutMode: PlayerLayoutMode.verticalClassic,
      buttonStyle: ControlButtonStyle.modernMinimal,
      density: InfoDensity.compact,
      typographyScale: 1.15,
      backgroundStyle: BackgroundStyle.flatCarbon,
      accent: Color(0xFF22D3EE),
      scaffold: Color(0xFF0E0E10),
      surface: Color(0xFF16161A),
      textPrimary: Color(0xFFFAFAFA),
      textSecondary: Color(0xFF9CA3AF),
      cardRadius: 8.0,
      controlSize: 52.0,
    ),
    AppThemeVariant.immersiveBlur => const ThemeStructureTokens(
      coverShape: CoverShape.fullBleed,
      layoutMode: PlayerLayoutMode.centeredImmersive,
      buttonStyle: ControlButtonStyle.largeFocus,
      density: InfoDensity.compact,
      typographyScale: 1.0,
      backgroundStyle: BackgroundStyle.artworkBlur,
      accent: Color(0xFFFFFFFF),
      scaffold: Color(0xFF0A0A0C),
      surface: Color(0xFF141418),
      textPrimary: Color(0xFFFFFFFF),
      textSecondary: Color(0xCCFFFFFF),
      cardRadius: 28.0,
      controlSize: 72.0,
    ),
    AppThemeVariant.retroHifi => const ThemeStructureTokens(
      coverShape: CoverShape.circularVinyl,
      layoutMode: PlayerLayoutMode.retroPanel,
      buttonStyle: ControlButtonStyle.retroHardware,
      density: InfoDensity.rich,
      typographyScale: 0.95,
      backgroundStyle: BackgroundStyle.retroTexture,
      accent: Color(0xFFFFB454),
      scaffold: Color(0xFF171310),
      surface: Color(0xFF241D16),
      textPrimary: Color(0xFFF5E9D8),
      textSecondary: Color(0xFFB3A48E),
      cardRadius: 10.0,
      controlSize: 60.0,
      monoFonts: true,
    ),
  };
}

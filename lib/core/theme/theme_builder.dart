import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'app_theme_presets.dart';

/// Structural identity cloned from each reference app's real design system:
/// typography family/scale, card geometry, navigation treatment and the
/// ambient background glow. Colors alone are not enough — each preset must
/// LOOK like the app it clones.
extension AppThemePresetIdentity on AppThemePreset {
  /// Bundled font family that best approximates each brand's type system:
  /// Apple ≈ SF Pro (neutral grotesque → Roboto), Spotify ≈ Circular
  /// (rounded → Nunito), Tidal ≈ neutral grotesque (Roboto), YouTube Music
  /// ≈ Google Sans (Roboto), SoundCloud ≈ rounded geometric (Nunito),
  /// iX CALM ≈ soft rounded (Nunito).
  String get fontFamily => switch (this) {
    AppThemePreset.appleMusic => 'Roboto',
    AppThemePreset.spotify => 'Nunito',
    AppThemePreset.tidal => 'Roboto',
    AppThemePreset.youtubeMusic => 'Roboto',
    AppThemePreset.soundCloud => 'Nunito',
    AppThemePreset.ixCalm => 'Nunito',
  };

  /// Brand typography scale: Apple runs large confident type, Spotify is
  /// compact and dense, Tidal precise, YTM standard, SoundCloud friendly.
  double get textScale => switch (this) {
    AppThemePreset.appleMusic => 1.08,
    AppThemePreset.spotify => 0.94,
    AppThemePreset.tidal => 1.0,
    AppThemePreset.youtubeMusic => 1.0,
    AppThemePreset.soundCloud => 1.06,
    AppThemePreset.ixCalm => 1.05,
  };

  /// Signature card geometry per brand: Apple's big soft radii, Spotify's
  /// tight 8px tiles, Tidal's razor edges, YTM's 12px, SoundCloud's pills,
  /// iX CALM's generous 24px.
  double get cardRadius => switch (this) {
    AppThemePreset.appleMusic => 24.0,
    AppThemePreset.spotify => 8.0,
    AppThemePreset.tidal => 4.0,
    AppThemePreset.youtubeMusic => 12.0,
    AppThemePreset.soundCloud => 20.0,
    AppThemePreset.ixCalm => 24.0,
  };

  /// Ambient glow color painted behind the app header (Apple's red bleed,
  /// Spotify's green, Tidal's cold white, YTM's red marker, SoundCloud's
  /// orange, iX CALM's lavender). Null = no glow (Tidal stays stark).
  Color? get atmosphereGlow => switch (this) {
    AppThemePreset.appleMusic => const Color(0xFFFA243C),
    AppThemePreset.spotify => const Color(0xFF1ED760),
    AppThemePreset.tidal => null,
    AppThemePreset.youtubeMusic => const Color(0xFFFF3B3F),
    AppThemePreset.soundCloud => const Color(0xFFFFA047),
    AppThemePreset.ixCalm => const Color(0xFFA78BFA),
  };

  /// Navigation indicator intensity per brand.
  double get navIndicatorAlpha => switch (this) {
    AppThemePreset.appleMusic => 0.22,
    AppThemePreset.spotify => 0.18,
    AppThemePreset.tidal => 0.12,
    AppThemePreset.youtubeMusic => 0.2,
    AppThemePreset.soundCloud => 0.2,
    AppThemePreset.ixCalm => 0.18,
  };
}

/// Clones a reference app's structural identity on top of the base
/// [ThemeData]: font family, scaled typography, palette, card geometry,
/// navigation treatment and dialogs. Applied app-wide so home, nav, login,
/// player and mini player all change together.
ThemeData applyThemePreset(ThemeData base, AppThemePreset preset) {
  final accent = preset.accent.darkColor;
  final scheme = base.colorScheme.copyWith(
    primary: accent,
    secondary: accent,
    tertiary: accent,
    // Keep readable contrast on the brand accent (Tidal's white accent needs
    // dark on-primary text).
    onPrimary: accent.computeLuminance() > 0.45
        ? const Color(0xFF0A0A0A)
        : const Color(0xFFFFFFFF),
  );
  final scaledText = _scaleTextTheme(
    base.textTheme,
    preset.textScale,
    preset.fontFamily,
  );
  final cardRadius = preset.cardRadius;
  return base.copyWith(
    colorScheme: scheme,
    textTheme: scaledText,
    primaryTextTheme: scaledText,
    navigationBarTheme: base.navigationBarTheme.copyWith(
      indicatorColor: accent.withValues(alpha: preset.navIndicatorAlpha),
    ),
    navigationRailTheme: base.navigationRailTheme.copyWith(
      indicatorColor: accent.withValues(alpha: preset.navIndicatorAlpha),
    ),
    cardTheme: CardThemeData(
      color: preset.visualTheme.surfaceDark,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius > 16 ? 999 : 8),
      ),
    ),
    // The whole app's cards, covers and heroes adopt the brand geometry:
    // every widget already reads AppShapeTheme through appCardRadiusFor().
    extensions: [
      ...base.extensions.values.where((e) => e is! AppShapeTheme),
      AppShapeTheme(
        style: preset.shapeStyle,
        cardRadiusOverride: cardRadius,
        artworkRadiusOverride: cardRadius * 0.8,
        heroRadiusOverride: cardRadius + 4,
      ),
    ],
  );
}

/// Scales every text style's font size by [scale] so each brand's typographic
/// density is cloned (Apple large, Spotify compact…).
TextTheme _scaleTextTheme(TextTheme source, double scale, String fontFamily) {
  TextStyle withIdentity(TextStyle style) {
    final size = style.fontSize;
    return style.copyWith(
      fontFamily: fontFamily,
      fontSize: size == null ? null : size * scale,
    );
  }

  if (scale == 1.0 && fontFamily.isEmpty) return source;
  return source.copyWith(
    displayLarge: withIdentity(source.displayLarge ?? const TextStyle()),
    displayMedium: withIdentity(source.displayMedium ?? const TextStyle()),
    displaySmall: withIdentity(source.displaySmall ?? const TextStyle()),
    headlineLarge: withIdentity(source.headlineLarge ?? const TextStyle()),
    headlineMedium: withIdentity(source.headlineMedium ?? const TextStyle()),
    headlineSmall: withIdentity(source.headlineSmall ?? const TextStyle()),
    titleLarge: withIdentity(source.titleLarge ?? const TextStyle()),
    titleMedium: withIdentity(source.titleMedium ?? const TextStyle()),
    titleSmall: withIdentity(source.titleSmall ?? const TextStyle()),
    bodyLarge: withIdentity(source.bodyLarge ?? const TextStyle()),
    bodyMedium: withIdentity(source.bodyMedium ?? const TextStyle()),
    bodySmall: withIdentity(source.bodySmall ?? const TextStyle()),
    labelLarge: withIdentity(source.labelLarge ?? const TextStyle()),
    labelMedium: withIdentity(source.labelMedium ?? const TextStyle()),
    labelSmall: withIdentity(source.labelSmall ?? const TextStyle()),
  );
}

/// Ambient brand glow painted behind the app's header area, cloning the
/// colored bleeds each platform uses (Apple's red, Spotify's green…).
class PresetAtmosphereOverlay extends StatelessWidget {
  const PresetAtmosphereOverlay({required this.preset, required this.child, super.key});

  final AppThemePreset preset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final glow = preset.atmosphereGlow;
    return Stack(
      children: [
        child,
        if (glow != null)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      glow.withValues(alpha: 0.14),
                      glow.withValues(alpha: 0.0),
                    ],
                    stops: const [0.0, 0.38],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

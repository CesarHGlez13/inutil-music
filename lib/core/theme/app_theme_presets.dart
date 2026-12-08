import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Whole-app visual themes modeled after the design languages the biggest
/// music apps converged on (research 2026): dark-first immersion, content-
/// first surfaces, one functional brand accent, and pill/rounded geometry.
///
/// Each preset bundles EVERY appearance decision — base palette, geometry,
/// accent, brightness and surface treatment — so selecting one re-skins the
/// ENTIRE app (home, navigation, login, player, mini player) by default.
/// Playback logic never reads this enum; it only drives ThemeData.
enum AppThemePreset {
  /// Apple Music: obsidian charcoal (#1C1C1E/#2C2C2E), frosted depth and
  /// the signature red as the only functional accent.
  appleMusic,

  /// Spotify: layered near-black (#121212/#181818) with electric green and
  /// clean editorial geometry.
  spotify,

  /// Tidal: stark pure black + white, zero decoration, editorial precision.
  tidal,

  /// YouTube Music: neutral carbon canvas with the red marker anchoring
  /// navigation.
  youtubeMusic,

  /// SoundCloud: warm carbon with the iconic orange energy.
  soundCloud,

  /// iX CALM 2026: soft carbon + calm lavender deep immersion.
  ixCalm;

  String get code => name;

  String get displayName => switch (this) {
    AppThemePreset.appleMusic => 'Apple Music',
    AppThemePreset.spotify => 'Spotify',
    AppThemePreset.tidal => 'Tidal',
    AppThemePreset.youtubeMusic => 'YouTube Music',
    AppThemePreset.soundCloud => 'SoundCloud',
    AppThemePreset.ixCalm => 'iX CALM 2026',
  };

  String get subtitle => switch (this) {
    AppThemePreset.appleMusic => 'Obsidiana + rojo, profundidad frosted',
    AppThemePreset.spotify => 'Negro en capas + verde eléctrico',
    AppThemePreset.tidal => 'Negro puro + blanco, precisión Hi-Fi',
    AppThemePreset.youtubeMusic => 'Carbón neutro + marcador rojo',
    AppThemePreset.soundCloud => 'Carbón cálido + naranja icónico',
    AppThemePreset.ixCalm => 'Carbón suave + lavanda, inmersión total',
  };

  /// Two-swatch preview of the preset identity (background + accent).
  List<Color> get previewColors => switch (this) {
    AppThemePreset.appleMusic => [
      const Color(0xFF1C1C1E),
      const Color(0xFFFA243C),
    ],
    AppThemePreset.spotify => [const Color(0xFF121212), const Color(0xFF1ED760)],
    AppThemePreset.tidal => [const Color(0xFF000000), const Color(0xFFFFFFFF)],
    AppThemePreset.youtubeMusic => [
      const Color(0xFF121212),
      const Color(0xFFFF3B3F),
    ],
    AppThemePreset.soundCloud => [
      const Color(0xFF121212),
      const Color(0xFFFFA047),
    ],
    AppThemePreset.ixCalm => [const Color(0xFF101014), const Color(0xFFA78BFA)],
  };

  AppVisualTheme get visualTheme => switch (this) {
    AppThemePreset.appleMusic => AppVisualTheme.appleObsidian,
    AppThemePreset.spotify => AppVisualTheme.spotifyOled,
    AppThemePreset.tidal => AppVisualTheme.pureBlackNeutral,
    AppThemePreset.youtubeMusic => AppVisualTheme.carbonNeutral,
    AppThemePreset.soundCloud => AppVisualTheme.carbonNeutral,
    AppThemePreset.ixCalm => AppVisualTheme.calm2026,
  };

  AppShapeStyle get shapeStyle => switch (this) {
    AppThemePreset.appleMusic => AppShapeStyle.organic,
    AppThemePreset.spotify => AppShapeStyle.editorial,
    AppThemePreset.tidal => AppShapeStyle.editorial,
    AppThemePreset.youtubeMusic => AppShapeStyle.editorial,
    AppThemePreset.soundCloud => AppShapeStyle.organic,
    AppThemePreset.ixCalm => AppShapeStyle.calm,
  };

  AppAccent get accent => switch (this) {
    AppThemePreset.appleMusic => AppAccent.red,
    AppThemePreset.spotify => AppAccent.green,
    AppThemePreset.tidal => AppAccent.white,
    AppThemePreset.youtubeMusic => AppAccent.red,
    AppThemePreset.soundCloud => AppAccent.orange,
    AppThemePreset.ixCalm => AppAccent.lavender,
  };

  AppThemeMode get themeMode => AppThemeMode.dark;

  SurfaceBackgroundMode get surfaceBackgroundMode =>
      SurfaceBackgroundMode.accent;

  static AppThemePreset? fromCode(String? code) {
    if (code == null) return null;
    for (final preset in AppThemePreset.values) {
      if (preset.code == code) return preset;
    }
    return null;
  }
}

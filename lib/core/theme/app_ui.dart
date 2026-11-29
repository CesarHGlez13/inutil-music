import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_theme.dart';

/// Horizontal page margin used by all tab content.
const double appPagePaddingHorizontal = 12.0;

/// Volume glyphs need a little more visual weight beside the playback icons.
const double appVolumeIconScale = 1.15;

/// Horizontal inset shared by the fixed tab title and section headings.
const double appTabTitleHorizontalPadding = 16.0;

/// Breathing room between a fixed tab title and its first section heading.
const double appTabFirstSectionTopGap = 8.0;

/// Vertical inset inside the fixed tab title surface.
const double appTabTitleVerticalPadding = 8.0;

/// Horizontal padding applied to horizontal scrolling shelves inside sections.
const double appShelfPaddingHorizontal = 6.0;

/// Vertical spacing between a section title and the content below it.
const double appSectionTitleGap = 8.0;

/// Vertical spacing between separate sections on the same page.
const double appSectionGap = 16.0;

/// Vertical spacing between a group heading and the first card inside it.
const double appGroupHeadingGap = 10.0;

/// Vertical spacing between consecutive cards inside the same group.
const double appCardGap = 6.0;

/// Small external gap between consecutive song rows, preserving their hit area.
const double appTrackRowGap = 2.0;

/// Horizontal padding inside a list card's content area.
const double appListCardPaddingHorizontal = 16.0;

/// Vertical padding inside a list card's content area.
const double appListCardPaddingVertical = 12.0;

/// Minimum height of a list card row (icon + text + optional trailing).
const double appListCardMinHeight = 78.0;

/// Icon container size used inside list cards.
const double appListCardIconSize = 44.0;

/// Icon container radius used inside list cards (modern squircle).
const double appListCardIconRadius = 14.0;

/// Maximum width of constrained content (e.g. settings cards).
const double appContentMaxWidth = 760.0;

/// Border radius shared by all list cards across the app (sleek rounded editorial).
const double appCardRadius = 16.0;

/// Shared radius for square artwork across search, library, player and lyrics.
const double appArtworkRadius = 10.0;

/// Border radius used for bottom navigation items.
const double appNavItemRadius = 20.0;

/// Dynamic card radius driven by the user's selected [AppShapeStyle].
double appCardRadiusFor(BuildContext context) =>
    Theme.of(context).extension<AppShapeTheme>()?.cardRadius ?? appCardRadius;

/// Dynamic artwork radius driven by the user's selected [AppShapeStyle].
double appArtworkRadiusFor(BuildContext context) =>
    Theme.of(context).extension<AppShapeTheme>()?.artworkRadius ??
    appArtworkRadius;

/// Dynamic chip/pill radius driven by the user's selected [AppShapeStyle].
double appChipRadiusFor(BuildContext context) =>
    Theme.of(context).extension<AppShapeTheme>()?.chipRadius ?? 999.0;

/// Dynamic hero/featured card radius driven by the user's selected [AppShapeStyle].
double appHeroRadiusFor(BuildContext context) =>
    Theme.of(context).extension<AppShapeTheme>()?.heroRadius ?? 14.0;

/// Active [AppVisualTheme] resolved from the current [ThemeData].
AppVisualTheme appVisualThemeFor(BuildContext context) =>
    Theme.of(context).extension<AppVisualThemeData>()?.theme ??
    AppVisualTheme.carbonNeutral;

/// Shared text style for tab header titles (Home, Biblioteca, Ajustes, etc.).
TextStyle appTabTitleStyle(BuildContext context) {
  return Theme.of(context).textTheme.headlineMedium!.copyWith(
    fontWeight: FontWeight.w800,
    letterSpacing: -0.65,
  );
}

/// Shared text style for section headings inside a page
/// (e.g. "Recently Played", "My Playlists", "General", "Appearance").
TextStyle appSectionTitleStyle(BuildContext context) {
  return Theme.of(context).textTheme.titleLarge!.copyWith(
    fontWeight: FontWeight.w800,
    letterSpacing: -0.35,
    color: AppColors.contentHeadingFor(context),
  );
}

/// Shared text style for the title text inside a list card.
TextStyle appListCardTitleStyle(BuildContext context) {
  return Theme.of(
    context,
  ).textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w800);
}

/// Shared text style for the subtitle text inside a list card.
TextStyle appListCardSubtitleStyle(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return Theme.of(context).textTheme.bodyMedium!.copyWith(
    color: colors.onSurfaceVariant,
    height: 1.25,
  );
}

/// Shared text style for secondary labels (e.g. "Command permissions",
/// "Pending requests" inside a settings detail page).
TextStyle appSecondaryLabelStyle(BuildContext context) {
  return Theme.of(
    context,
  ).textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800);
}

/// Returns the card surface color for the current context.
Color appListCardSurface(BuildContext context) =>
    AppColors.cardSurfaceFor(context);

/// Returns the card border color for the current context.
Color appListCardBorder(
  BuildContext context, {
  bool solidInLiquidGlass = false,
}) => AppColors.cardBorderFor(context, solidInLiquidGlass: solidInLiquidGlass);

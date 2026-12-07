import 'package:flutter/material.dart';

import 'theme_variant.dart';

/// Layers a structural variant on top of any base [ThemeData] without
/// touching the huge legacy theme factories in `main.dart`. The base theme
/// keeps its structure; the variant overrides palette, scaffolding and
/// registers [ThemeStructureTokens] so presentation widgets can read the
/// active geometry/palette.
ThemeData applyThemeVariant(ThemeData base, AppThemeVariant variant) {
  final tokens = variant.structure;
  final scheme = base.colorScheme.copyWith(
    primary: tokens.accent,
    secondary: tokens.accent,
    surface: tokens.surface,
    onSurface: tokens.textPrimary,
    onSurfaceVariant: tokens.textSecondary,
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: tokens.scaffold,
    extensions: [
      ...base.extensions.values.where((e) => e is! ThemeStructureTokens),
      tokens,
    ],
  );
}

/// Convenience accessor used by variant views.
ThemeStructureTokens structureTokensOf(BuildContext context) {
  return Theme.of(context).extension<ThemeStructureTokens>() ??
      AppThemeVariant.classic.structure;
}

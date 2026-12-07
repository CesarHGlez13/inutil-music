import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/theme/theme_variant.dart';

const _themeVariantKey = 'settings.themeVariant';

/// Persisted controller for the structural visual theme.
///
/// Kept separate from [SettingsState] so switching themes never rebuilds the
/// whole settings tree and so the selector can live in the "Temas" section
/// without entangling audio logic.
class ThemeVariantController extends AsyncNotifier<AppThemeVariant> {
  @override
  Future<AppThemeVariant> build() async {
    final prefs = await SharedPreferences.getInstance();
    return AppThemeVariant.fromCode(prefs.getString(_themeVariantKey));
  }

  Future<void> setVariant(AppThemeVariant variant) async {
    final current = state.asData?.value ?? await future;
    if (current == variant) return;
    state = AsyncData(variant);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeVariantKey, variant.code);
  }
}

final themeVariantProvider =
    AsyncNotifierProvider<ThemeVariantController, AppThemeVariant>(
      ThemeVariantController.new,
    );

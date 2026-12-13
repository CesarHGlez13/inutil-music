import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/app_strings.dart';
import '../providers/music_providers.dart';

/// Resolves localized [AppStrings] for any cloned skin widget.
///
/// Uses reactive [WidgetRef.watch] when [ref] is provided, falls back to
/// reading the nearest [ProviderScope] container, and degrades gracefully to
/// system/Spanish locale inside isolated widget tests without [ProviderScope].
AppStrings skinStringsOf(BuildContext context, [WidgetRef? ref]) {
  if (ref != null) {
    return ref.watch(appStringsProvider);
  }
  try {
    return ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appStringsProvider);
  } catch (_) {
    return const AppStrings(AppLanguage.spanish);
  }
}

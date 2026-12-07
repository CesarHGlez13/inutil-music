import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../services/player/player_service.dart';
import '../../providers/app_strings.dart';
import '../../providers/theme_variant_provider.dart';
import '../../../../../core/theme/theme_variant.dart';
import 'variants/ix_calm_player_view.dart';
import 'variants/immersive_blur_player_view.dart';
import 'variants/modern_minimal_player_view.dart';
import 'variants/retro_hifi_player_view.dart';

/// Everything a now-playing variant needs, decoupled from audio logic.
///
/// [PlayerSnapshot] carries the track state (title, artist, position,
/// duration, status) and the callbacks forward user intent to the SAME
/// [PlayerController] methods regardless of the visual theme on screen.
@immutable
class NowPlayingViewData {
  const NowPlayingViewData({
    required this.snapshot,
    required this.artworkUrl,
    required this.strings,
    required this.onTogglePlayPause,
    required this.onNext,
    required this.onPrevious,
    required this.onSeek,
    this.onCollapse,
  });

  final PlayerSnapshot snapshot;
  final String? artworkUrl;
  final AppStrings strings;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final ValueChanged<Duration> onSeek;
  final VoidCallback? onCollapse;

  bool get isPlaying => snapshot.status == PlayerStatus.playing;
  String get titleText => snapshot.title ?? '';
  String get artistText => snapshot.artist ?? '';
}

typedef NowPlayingViewBuilder =
    Widget Function(BuildContext context, NowPlayingViewData data);

/// Container that renders the appearance of the active [AppThemeVariant]
/// while every variant consumes the identical [NowPlayingViewData].
///
/// Adding a future theme = register one more builder in [_registry]; the
/// playback logic and the rest of the app never change.
class ThemedNowPlayingHost extends ConsumerWidget {
  const ThemedNowPlayingHost({
    required this.data,
    this.classicBuilder,
    super.key,
  });

  final NowPlayingViewData data;

  /// The legacy Inútil Music tree, injected by PlayerPanel so the classic
  /// variant keeps its battle-tested visuals inside this same architecture.
  final WidgetBuilder? classicBuilder;

  static final Map<AppThemeVariant, NowPlayingViewBuilder> _registry = {
    // Fallback so mounting the host without a classicBuilder (tests, other
    // surfaces) never null-crashes on the classic variant.
    AppThemeVariant.classic:
        (context, data) => ColoredBox(
              color: data.snapshot.title == null
                  ? const Color(0xFF121212)
                  : const Color(0xFF121212),
              child: const SizedBox.expand(),
            ),
    AppThemeVariant.ixCalm: (context, data) => IxCalmPlayerView(data: data),
    AppThemeVariant.modernMinimal:
        (context, data) => ModernMinimalPlayerView(data: data),
    AppThemeVariant.immersiveBlur:
        (context, data) => ImmersiveBlurPlayerView(data: data),
    AppThemeVariant.retroHifi: (context, data) => RetroHiFiPlayerView(data: data),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final variant =
        ref.watch(themeVariantProvider.select((v) => v.value)) ??
        AppThemeVariant.classic;
    final Widget child;
    if (variant == AppThemeVariant.classic) {
      child =
          classicBuilder?.call(context) ??
          _registry[AppThemeVariant.classic]!(context, data);
    } else {
      child = _registry[variant]!(context, data);
    }
    // Smooth, flicker-free theme swap: cross-fade + slight scale, keyed by
    // the variant so Flutter animates between distinct appearances.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: Tween(begin: 0.98, end: 1.0).animate(animation), child: child),
      ),
      child: KeyedSubtree(key: ValueKey<String>(variant.code), child: child),
    );
  }
}

import 'package:flutter/material.dart';
import '../../../../core/widgets/app_shared_widgets.dart';

/// A neutral, transparent pill that lets the player's existing backdrop show
/// through without introducing another artwork hue or decoding another image.
class PlayerControlsCapsule extends StatelessWidget {
  const PlayerControlsCapsule({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.12),
                  Colors.white.withValues(alpha: 0.06),
                ]
              : [
                  Colors.black.withValues(alpha: 0.04),
                  Colors.black.withValues(alpha: 0.07),
                ],
        ),
        borderRadius: const BorderRadius.all(Radius.circular(40)),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.15)
              : Colors.black.withValues(alpha: 0.09),
          width: 0.9,
        ),
        boxShadow: isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.20),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: child,
      ),
    );
  }
}

/// Circular playback actions follow the app's configured surface material.
class PlayerActionSurface extends StatelessWidget {
  const PlayerActionSurface({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => AppInsetHeaderSurface(
    padding: EdgeInsets.zero,
    borderRadius: 999,
    child: child,
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../services/player/playback_network_pressure.dart';
import '../providers/app_strings.dart';

/// Discreet, reactive indicator shown in the player ONLY when Inutix Music's
/// adaptive low-bandwidth guard (`Opus <=76 kbps` + silent Canvas yield) is
/// active. Gives users full transparency and a 1-tap way to restore normal
/// quality once they are back on fast Wi-Fi/5G.
class PlayerNetworkStatusPill extends StatelessWidget {
  const PlayerNetworkStatusPill({
    required this.strings,
    this.accentColor,
    super.key,
  });

  final AppStrings strings;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: PlaybackNetworkPressure.instance.slowNetwork,
      builder: (context, isSlow, _) {
        if (!isSlow) return const SizedBox.shrink();
        final accent = accentColor ?? const Color(0xFFFFB74D);
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Align(
            alignment: Alignment.center,
            child: Material(
              key: const ValueKey('player-low-bandwidth-pill'),
              color: const Color(0xFF141821).withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () {
                  HapticFeedback.selectionClick();
                  PlaybackNetworkPressure.instance.reportHealthyPlayback();
                  PlaybackNetworkPressure.instance.setSlowNetwork(false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        strings.choose(
                          'Modo red ligera desactivado · calidad normal restaurada',
                          'Light-network mode off · normal quality restored',
                        ),
                      ),
                    ),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4.5,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.45),
                      width: 0.9,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.network_check_rounded,
                        size: 13.5,
                        color: accent,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        strings.choose(
                          'Modo red ligera · Opus',
                          'Light network · Opus',
                        ),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.close_rounded,
                        size: 12.5,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';

/// 1-Tap flagship audio & network preset strip (`Normal`, `Gym Bass`, `Vocal`,
/// `Red ligera`) for instant acoustic and bandwidth switching with zero friction.
class PlayerAudioQuickPresetsBar extends ConsumerWidget {
  const PlayerAudioQuickPresetsBar({
    required this.accentColor,
    super.key,
  });

  final Color accentColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).asData?.value;
    final eq = settings?.equalizer ?? EqualizerSettings.defaults;
    final supportsEffects = ref.watch(audioEffectsSupportedProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';

    return ValueListenableBuilder<bool>(
      valueListenable: PlaybackNetworkPressure.instance.slowNetwork,
      builder: (context, lowBwActive, _) {
        final isNormal = !eq.enabled && !eq.loudnessEnabled && !lowBwActive;
        final isGym = eq.enabled && eq.presetId == 'bass_boost';
        final isVocal = eq.enabled && eq.presetId == 'vocal';

        final presets = <({
          String key,
          IconData icon,
          String label,
          bool selected,
          VoidCallback onTap,
        })>[
          (
            key: 'audio-quick-preset-normal',
            icon: Icons.graphic_eq_rounded,
            label: 'Normal',
            selected: isNormal,
            onTap: () {
              HapticFeedback.selectionClick();
              if (supportsEffects) {
                controller.setEqualizerEnabled(false);
                controller.setLoudnessEnhancerEnabled(false);
              }
              PlaybackNetworkPressure.instance.reportHealthyPlayback();
              PlaybackNetworkPressure.instance.setSlowNetwork(false);
            },
          ),
          if (supportsEffects) ...[
            (
              key: 'audio-quick-preset-gym',
              icon: Icons.fitness_center_rounded,
              label: 'Gym Bass',
              selected: isGym,
              onTap: () {
                HapticFeedback.selectionClick();
                controller.setEqualizerEnabled(true);
                controller.setEqualizerPreset('bass_boost');
                controller.setLoudnessEnhancerEnabled(true);
                controller.setLoudnessEnhancerGain(3);
              },
            ),
            (
              key: 'audio-quick-preset-vocal',
              icon: Icons.record_voice_over_rounded,
              label: 'Vocal',
              selected: isVocal,
              onTap: () {
                HapticFeedback.selectionClick();
                controller.setEqualizerEnabled(true);
                controller.setEqualizerPreset('vocal');
                controller.setLoudnessEnhancerEnabled(false);
              },
            ),
          ],
          (
            key: 'audio-quick-preset-low-bw',
            icon: Icons.network_check_rounded,
            label: spanish ? 'Red ligera' : 'Light net',
            selected: lowBwActive,
            onTap: () {
              HapticFeedback.selectionClick();
              if (lowBwActive) {
                PlaybackNetworkPressure.instance.reportHealthyPlayback();
                PlaybackNetworkPressure.instance.setSlowNetwork(false);
              } else {
                PlaybackNetworkPressure.instance.reportPlaybackStall(
                  holdDuration: const Duration(minutes: 15),
                );
              }
            },
          ),
        ];

        final isDark = Theme.of(context).brightness == Brightness.dark;
        return SizedBox(
          key: const ValueKey('player-audio-quick-presets-bar'),
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: presets.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = presets[index];
              final activeFill = accentColor;
              final activeFg = activeFill.computeLuminance() > 0.42
                  ? Colors.black
                  : Colors.white;
              return GestureDetector(
                key: ValueKey(item.key),
                onTap: item.onTap,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: item.selected
                        ? activeFill
                        : (isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: item.selected
                          ? activeFill
                          : (isDark
                                ? Colors.white.withValues(alpha: 0.14)
                                : Theme.of(context).colorScheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.icon,
                        size: 14.5,
                        color: item.selected
                            ? activeFg
                            : (isDark
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : Theme.of(context).colorScheme.onSurface),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        item.label,
                        style: TextStyle(
                          color: item.selected
                              ? activeFg
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.90)
                                    : Theme.of(context).colorScheme.onSurface),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

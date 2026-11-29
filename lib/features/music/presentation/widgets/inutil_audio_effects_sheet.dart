import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';

/// Formats a compact summary of active speed, equalizer preset, and loudness
/// processing, or returns an empty string when everything is at defaults.
String buildAudioEffectsStatusSummary({
  required double playbackSpeed,
  required EqualizerSettings equalizer,
  required AppStrings strings,
}) {
  final parts = <String>[
    if ((playbackSpeed - defaultPlaybackSpeed).abs() >= 0.005)
      formatPlaybackSpeedLabel(playbackSpeed),
    if (equalizer.enabled) strings.equalizerPresetLabel(equalizer.presetId),
    if (equalizer.loudnessEnabled) 'Loudness',
  ];
  return parts.join(' · ');
}

/// Sleek bottom sheet for adjusting playback speed (0.5x - 2.0x), the 5-band
/// hardware/native equalizer, and loudness normalization without interrupting playback.
class InutilAudioEffectsSheet extends ConsumerWidget {
  const InutilAudioEffectsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => const InutilAudioEffectsSheet(),
    );
  }

  String _formatDb(double db) {
    final rounded = db.roundToDouble();
    final value = (db - rounded).abs() < 0.05
        ? rounded.toInt().toString()
        : db.toStringAsFixed(1);
    return db > 0.05 ? '+$value' : value;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(settingsControllerProvider);
    final settings = settingsAsync.asData?.value;
    final playbackSpeed = settings?.playbackSpeed ?? defaultPlaybackSpeed;
    final eq = settings?.equalizer ?? EqualizerSettings.defaults;
    final supportsSpeed = ref.watch(playbackSpeedSupportedProvider);
    final supportsEffects = ref.watch(audioEffectsSupportedProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final strings = ref.watch(appStringsProvider);

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final surface = AppColors.cardSurfaceFor(context);
    final cardRadius = appCardRadiusFor(context);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.88;

    final statusSummary = buildAudioEffectsStatusSummary(
      playbackSpeed: playbackSpeed,
      equalizer: eq,
      strings: strings,
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: EdgeInsets.fromLTRB(20, 14, 20, bottomInset + 18),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            colors.surface.withValues(alpha: 0.92),
            surface,
          ),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          colors.primary.withValues(alpha: 0.24),
                          colors.primary.withValues(alpha: 0.08),
                        ],
                      ),
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      color: colors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.equalizerAndAudio,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusSummary.isEmpty
                              ? strings.normalSpeed
                              : statusSummary,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: statusSummary.isEmpty
                                ? colors.onSurfaceVariant
                                : colors.primary,
                            fontWeight: statusSummary.isEmpty
                                ? FontWeight.w500
                                : FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('audio-effects-reset'),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      controller.setPlaybackSpeed(defaultPlaybackSpeed);
                      controller.resetEqualizer();
                    },
                    child: Text(strings.resetEqualizer),
                  ),
                ],
              ),
              if (supportsSpeed) ...[
                const SizedBox(height: 18),
                _AudioSectionCard(
                  radius: cardRadius,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.speed_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              strings.playbackSpeed,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              formatPlaybackSpeedLabel(playbackSpeed),
                              key: const ValueKey('audio-speed-badge'),
                              style: TextStyle(
                                color: colors.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final speed in supportedPlaybackSpeeds)
                            _SelectablePill(
                              key: ValueKey('speed-chip-${speed}x'),
                              label: formatPlaybackSpeedLabel(speed),
                              selected: (playbackSpeed - speed).abs() < 0.01,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                controller.setPlaybackSpeed(speed);
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          activeTrackColor: colors.primary,
                          inactiveTrackColor: colors.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                          thumbColor: colors.primary,
                          trackHeight: 3,
                        ),
                        child: Slider(
                          key: const ValueKey('audio-speed-slider'),
                          value: clampPlaybackSpeed(playbackSpeed),
                          min: minPlaybackSpeed,
                          max: maxPlaybackSpeed,
                          divisions: 30,
                          label: formatPlaybackSpeedLabel(playbackSpeed),
                          onChanged: controller.setPlaybackSpeed,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (supportsEffects) ...[
                const SizedBox(height: 12),
                _AudioSectionCard(
                  radius: cardRadius,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.equalizer_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              strings.equalizer,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Switch.adaptive(
                            key: const ValueKey('equalizer-enabled-switch'),
                            value: eq.enabled,
                            onChanged: controller.setEqualizerEnabled,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in audioEqualizerPresets)
                            _SelectablePill(
                              key: ValueKey('eq-preset-${preset.id}'),
                              label: strings.equalizerPresetLabel(preset.id),
                              selected: eq.enabled && eq.presetId == preset.id,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                controller.setEqualizerPreset(preset.id);
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 176,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final band in audioEqualizerBands)
                              Expanded(
                                child: _EqualizerBandColumn(
                                  label: band.label,
                                  gainDb: band.index < eq.bandGainsDb.length
                                      ? eq.bandGainsDb[band.index]
                                      : 0.0,
                                  formattedGain: _formatDb(
                                    band.index < eq.bandGainsDb.length
                                        ? eq.bandGainsDb[band.index]
                                        : 0.0,
                                  ),
                                  enabled: eq.enabled,
                                  sliderKey: ValueKey(
                                    'eq-band-${band.index}-slider',
                                  ),
                                  onChanged: (value) => controller
                                      .setEqualizerBandGain(band.index, value),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _AudioSectionCard(
                  radius: cardRadius,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.surround_sound_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  strings.loudnessEnhancer,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  strings.loudnessEnhancerSummary,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            key: const ValueKey('loudness-enabled-switch'),
                            value: eq.loudnessEnabled,
                            onChanged: controller.setLoudnessEnhancerEnabled,
                          ),
                        ],
                      ),
                      if (eq.loudnessEnabled && AppPlatform.isAndroid) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final gainDb in const <double>[2, 4, 6, 8])
                              _SelectablePill(
                                key: ValueKey('loudness-gain-${gainDb.toInt()}'),
                                label: '+${gainDb.toInt()} dB',
                                selected: (eq.loudnessGainDb - gainDb).abs() < 0.2,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  controller.setLoudnessEnhancerGain(gainDb);
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AudioSectionCard extends StatelessWidget {
  const _AudioSectionCard({required this.radius, required this.child});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: child,
    );
  }
}

class _SelectablePill extends StatelessWidget {
  const _SelectablePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? colors.primary
                : colors.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? colors.primary
                  : colors.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? colors.onPrimary : colors.onSurface,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _EqualizerBandColumn extends StatelessWidget {
  const _EqualizerBandColumn({
    required this.label,
    required this.gainDb,
    required this.formattedGain,
    required this.enabled,
    required this.sliderKey,
    required this.onChanged,
  });

  final String label;
  final double gainDb;
  final String formattedGain;
  final bool enabled;
  final Key sliderKey;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final activeColor = enabled
        ? colors.primary
        : colors.onSurfaceVariant.withValues(alpha: 0.45);
    return Column(
      children: [
        Text(
          '${formattedGain}dB',
          style: theme.textTheme.labelSmall?.copyWith(
            color: activeColor,
            fontWeight: FontWeight.w800,
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: activeColor,
                inactiveTrackColor: colors.outlineVariant.withValues(
                  alpha: 0.35,
                ),
                thumbColor: activeColor,
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                key: sliderKey,
                value: gainDb.clamp(
                  audioEqualizerMinGainDb,
                  audioEqualizerMaxGainDb,
                ),
                min: audioEqualizerMinGainDb,
                max: audioEqualizerMaxGainDb,
                divisions: 24,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w700,
            fontSize: 10.5,
          ),
        ),
      ],
    );
  }
}

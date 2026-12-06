import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';
import 'player_audio_quick_presets.dart';

const _quickCrossfadeDurations = <Duration>[
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 6),
  Duration(seconds: 8),
  Duration(seconds: 12),
];

/// Formats a compact summary of active speed, equalizer preset, loudness,
/// and crossfade processing, or returns an empty string when everything is at defaults.
String buildAudioEffectsStatusSummary({
  required double playbackSpeed,
  required EqualizerSettings equalizer,
  required AppStrings strings,
  bool crossfadeEnabled = false,
  Duration? crossfadeDuration,
}) {
  final parts = <String>[
    if (crossfadeEnabled)
      'Mix ${(crossfadeDuration ?? defaultCrossfadeDuration).inSeconds}s',
    if ((playbackSpeed - defaultPlaybackSpeed).abs() >= 0.005)
      formatPlaybackSpeedLabel(playbackSpeed),
    if (equalizer.enabled) strings.equalizerPresetLabel(equalizer.presetId),
    if (equalizer.loudnessEnabled) 'Loudness',
  ];
  return parts.join(' · ');
}

/// Flagship audio studio bottom sheet for live DJ crossfade / Party Mode,
/// playback speed (0.5x - 2.0x), a live 5-band parametric EQ curve, and
/// loudness enhancement — strictly adhering to the active theme palette.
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
    final crossfadeEnabled = settings?.crossfadeEnabled ?? false;
    final crossfadeDuration =
        settings?.crossfadeDuration ?? defaultCrossfadeDuration;
    final skipSilenceEnabled = settings?.skipSilenceEnabled ?? false;

    final supportsSpeed = ref.watch(playbackSpeedSupportedProvider);
    final supportsEffects = ref.watch(audioEffectsSupportedProvider);
    final supportsSkipSilence = ref.watch(skipSilenceSupportedProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final strings = ref.watch(appStringsProvider);

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final surface = AppColors.cardSurfaceFor(context);
    final cardRadius = appCardRadiusFor(context);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.90;

    final statusSummary = buildAudioEffectsStatusSummary(
      playbackSpeed: playbackSpeed,
      equalizer: eq,
      strings: strings,
      crossfadeEnabled: crossfadeEnabled,
      crossfadeDuration: crossfadeDuration,
    );
    final hasActiveDsp = statusSummary.isNotEmpty;
    final isPartyModeActive =
        crossfadeEnabled &&
        crossfadeDuration.inSeconds >= 5 &&
        (!supportsEffects || eq.loudnessEnabled);

    final resolvedBands = List<double>.generate(
      audioEqualizerBands.length,
      (index) =>
          index < eq.bandGainsDb.length ? eq.bandGainsDb[index] : 0.0,
    );

    void togglePartyMode() {
      HapticFeedback.mediumImpact();
      if (isPartyModeActive) {
        controller.setCrossfadeEnabled(false);
        if (supportsEffects) {
          controller.setLoudnessEnhancerEnabled(false);
        }
      } else {
        controller.setCrossfadeDuration(const Duration(seconds: 6));
        controller.setCrossfadeEnabled(true);
        if (supportsEffects) {
          controller.setLoudnessEnhancerEnabled(true);
          if (AppPlatform.isAndroid) {
            controller.setLoudnessEnhancerGain(4);
          }
          if (!eq.enabled) {
            controller.setEqualizerPreset('bass_boost');
          }
        }
      }
    }

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            colors.surface.withValues(alpha: 0.94),
            surface,
          ),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
            color: hasActiveDsp
                ? colors.primary.withValues(alpha: 0.34)
                : colors.outlineVariant.withValues(alpha: 0.45),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.32),
              blurRadius: 34,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -1.15),
              radius: 1.25,
              colors: [
                colors.primary.withValues(alpha: hasActiveDsp ? 0.14 : 0.06),
                Colors.transparent,
              ],
            ),
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(18, 12, 18, bottomInset + 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.36),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            colors.primary.withValues(
                              alpha: hasActiveDsp ? 0.30 : 0.18,
                            ),
                            colors.primary.withValues(alpha: 0.07),
                          ],
                        ),
                        border: Border.all(
                          color: colors.primary.withValues(
                            alpha: hasActiveDsp ? 0.45 : 0.20,
                          ),
                        ),
                      ),
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        color: colors.primary,
                        size: 23,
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
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              if (hasActiveDsp) ...[
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: colors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: Text(
                                  statusSummary.isEmpty
                                      ? strings.normalSpeed
                                      : statusSummary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: statusSummary.isEmpty
                                        ? colors.onSurfaceVariant
                                        : colors.primary,
                                    fontWeight: statusSummary.isEmpty
                                        ? FontWeight.w500
                                        : FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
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
                        if (crossfadeEnabled) {
                          controller.setCrossfadeEnabled(false);
                        }
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSurfaceVariant,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        textStyle: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: Text(strings.resetEqualizer),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                PlayerAudioQuickPresetsBar(accentColor: colors.primary),
                const SizedBox(height: 14),

                // ── Party Mode & Smart Crossfade DJ Card ──
                _AudioSectionCard(
                  radius: cardRadius,
                  highlighted: isPartyModeActive || crossfadeEnabled,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Material(
                        color: isPartyModeActive
                            ? colors.primary.withValues(alpha: 0.18)
                            : colors.surfaceContainerHighest.withValues(
                                alpha: 0.50,
                              ),
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('audio-party-mode-toggle'),
                          onTap: togglePartyMode,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isPartyModeActive
                                    ? colors.primary.withValues(alpha: 0.52)
                                    : colors.outlineVariant.withValues(
                                        alpha: 0.35,
                                      ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: isPartyModeActive
                                        ? colors.primary
                                        : colors.primary.withValues(
                                            alpha: 0.14,
                                          ),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 19,
                                    color: isPartyModeActive
                                        ? colors.onPrimary
                                        : colors.primary,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        strings.choose(
                                          'Modo Fiesta DJ',
                                          'Party DJ Mode',
                                        ),
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                              color: isPartyModeActive
                                                  ? colors.primary
                                                  : colors.onSurface,
                                            ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        strings.choose(
                                          'Mezcla continua 6s + Pegada + Loudness en 1 toque',
                                          '6s seamless mix + Bass punch + Loudness in 1 tap',
                                        ),
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                              fontSize: 11.5,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isPartyModeActive
                                        ? colors.primary
                                        : colors.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    isPartyModeActive
                                        ? strings.choose('ACTIVO', 'ON')
                                        : strings.choose('ACTIVAR', 'OFF'),
                                    style: TextStyle(
                                      color: isPartyModeActive
                                          ? colors.onPrimary
                                          : colors.onSurfaceVariant,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Icon(
                            Icons.waves_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  strings.crossfade,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  crossfadeEnabled
                                      ? strings.choose(
                                          'Transición suave de ${crossfadeDuration.inSeconds} s entre pistas',
                                          '${crossfadeDuration.inSeconds} s smooth overlap between tracks',
                                        )
                                      : strings.choose(
                                          'Enlaza canciones sin pausas bruscas',
                                          'Blend songs seamlessly without gaps',
                                        ),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            key: const ValueKey('audio-crossfade-switch'),
                            value: crossfadeEnabled,
                            onChanged: (enabled) {
                              HapticFeedback.selectionClick();
                              controller.setCrossfadeEnabled(enabled);
                            },
                          ),
                        ],
                      ),
                      if (crossfadeEnabled) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final dur in _quickCrossfadeDurations)
                              _SelectablePill(
                                key: ValueKey(
                                  'audio-crossfade-${dur.inSeconds}s',
                                ),
                                label: '${dur.inSeconds} s',
                                selected:
                                    crossfadeDuration.inSeconds ==
                                    dur.inSeconds,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  controller.setCrossfadeDuration(dur);
                                },
                              ),
                          ],
                        ),
                      ],
                      if (supportsSkipSilence) ...[
                        const SizedBox(height: 10),
                        Divider(
                          height: 1,
                          color: colors.outlineVariant.withValues(alpha: 0.28),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              Icons.fast_forward_rounded,
                              size: 18,
                              color: colors.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                strings.skipSilence,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                            Switch.adaptive(
                              key: const ValueKey('audio-skip-silence-switch'),
                              value: skipSilenceEnabled,
                              onChanged: (enabled) {
                                HapticFeedback.selectionClick();
                                controller.setSkipSilenceEnabled(enabled);
                              },
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                if (supportsSpeed) ...[
                  const SizedBox(height: 12),
                  _AudioSectionCard(
                    radius: cardRadius,
                    highlighted:
                        (playbackSpeed - defaultPlaybackSpeed).abs() >= 0.005,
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
                                color: colors.primary.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: colors.primary.withValues(alpha: 0.30),
                                ),
                              ),
                              child: Text(
                                formatPlaybackSpeedLabel(playbackSpeed),
                                key: const ValueKey('audio-speed-badge'),
                                style: TextStyle(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
                            inactiveTrackColor: colors.outlineVariant
                                .withValues(alpha: 0.36),
                            thumbColor: colors.primary,
                            trackHeight: 3.5,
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
                    highlighted: eq.enabled,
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
                        const SizedBox(height: 10),
                        // Live parametric response curve canvas
                        _EqualizerFrequencyCurve(
                          key: const ValueKey('audio-eq-frequency-curve'),
                          bandGainsDb: resolvedBands,
                          enabled: eq.enabled,
                        ),
                        const SizedBox(height: 12),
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
                                        .setEqualizerBandGain(
                                          band.index,
                                          value,
                                        ),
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
                    highlighted: eq.loudnessEnabled,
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
                                  key: ValueKey(
                                    'loudness-gain-${gainDb.toInt()}',
                                  ),
                                  label: '+${gainDb.toInt()} dB',
                                  selected:
                                      (eq.loudnessGainDb - gainDb).abs() < 0.2,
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
      ),
    );
  }
}

class _EqualizerFrequencyCurve extends StatelessWidget {
  const _EqualizerFrequencyCurve({
    super.key,
    required this.bandGainsDb,
    required this.enabled,
  });

  final List<double> bandGainsDb;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: enabled
              ? colors.primary.withValues(alpha: 0.24)
              : colors.outlineVariant.withValues(alpha: 0.28),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: CustomPaint(
          painter: _EqualizerCurvePainter(
            gainsDb: bandGainsDb,
            lineColor: enabled
                ? colors.primary
                : colors.onSurfaceVariant.withValues(alpha: 0.42),
            gridColor: colors.outlineVariant.withValues(alpha: 0.30),
            nodeCenterColor: colors.surface,
            enabled: enabled,
          ),
        ),
      ),
    );
  }
}

class _EqualizerCurvePainter extends CustomPainter {
  const _EqualizerCurvePainter({
    required this.gainsDb,
    required this.lineColor,
    required this.gridColor,
    required this.nodeCenterColor,
    required this.enabled,
  });

  final List<double> gainsDb;
  final Color lineColor;
  final Color gridColor;
  final Color nodeCenterColor;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    if (gainsDb.isEmpty || size.isEmpty) return;

    const padX = 18.0;
    const padY = 14.0;
    final usableW = math.max(1.0, size.width - padX * 2);
    final usableH = math.max(1.0, size.height - padY * 2);
    final midY = padY + usableH / 2;

    // Subtle 0 dB dashed reference line and +/-6 dB rails.
    final railPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.45)
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(padX, padY + usableH * 0.25),
      Offset(size.width - padX, padY + usableH * 0.25),
      railPaint,
    );
    canvas.drawLine(
      Offset(padX, padY + usableH * 0.75),
      Offset(size.width - padX, padY + usableH * 0.75),
      railPaint,
    );

    final zeroPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;
    const dash = 4.0;
    const gap = 4.0;
    for (double x = padX; x < size.width - padX; x += dash + gap) {
      canvas.drawLine(
        Offset(x, midY),
        Offset(math.min(x + dash, size.width - padX), midY),
        zeroPaint,
      );
    }

    const range = audioEqualizerMaxGainDb - audioEqualizerMinGainDb;
    final count = gainsDb.length;
    final points = <Offset>[];
    for (var i = 0; i < count; i++) {
      final t = count == 1 ? 0.5 : i / (count - 1);
      final clamped = gainsDb[i].clamp(
        audioEqualizerMinGainDb,
        audioEqualizerMaxGainDb,
      );
      final norm = (clamped - audioEqualizerMinGainDb) / range;
      final x = padX + usableW * t;
      final y = padY + usableH * (1.0 - norm);
      points.add(Offset(x, y));
    }

    final curvePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      curvePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    // Soft area fill beneath the parametric curve.
    final fillPath = Path.from(curvePath)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          lineColor.withValues(alpha: enabled ? 0.28 : 0.08),
          lineColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    if (enabled) {
      final glowPaint = Paint()
        ..color = lineColor.withValues(alpha: 0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(curvePath, glowPaint);
    }

    final strokePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(curvePath, strokePaint);

    // Band control nodes.
    final outerDot = Paint()..color = lineColor;
    final innerDot = Paint()..color = nodeCenterColor;
    for (final pt in points) {
      canvas.drawCircle(pt, enabled ? 4.4 : 3.4, outerDot);
      canvas.drawCircle(pt, enabled ? 2.0 : 1.5, innerDot);
    }
  }

  @override
  bool shouldRepaint(covariant _EqualizerCurvePainter oldDelegate) {
    if (oldDelegate.enabled != enabled ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.gainsDb.length != gainsDb.length) {
      return true;
    }
    for (var i = 0; i < gainsDb.length; i++) {
      if ((oldDelegate.gainsDb[i] - gainsDb[i]).abs() > 0.001) return true;
    }
    return false;
  }
}

class _AudioSectionCard extends StatelessWidget {
  const _AudioSectionCard({
    required this.radius,
    required this.child,
    this.highlighted = false,
  });

  final double radius;
  final Widget child;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            highlighted
                ? Color.alphaBlend(
                    colors.primary.withValues(alpha: 0.08),
                    colors.surfaceContainerHighest.withValues(alpha: 0.46),
                  )
                : colors.surfaceContainerHighest.withValues(alpha: 0.46),
            colors.surfaceContainerHighest.withValues(alpha: 0.28),
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: highlighted
              ? colors.primary.withValues(alpha: 0.30)
              : colors.outlineVariant.withValues(alpha: 0.38),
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
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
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
              fontFeatures: const [FontFeature.tabularFigures()],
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
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
            color: enabled && gainDb.abs() >= 0.1
                ? colors.primary.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            '${formattedGain}dB',
            style: theme.textTheme.labelSmall?.copyWith(
              color: activeColor,
              fontWeight: FontWeight.w800,
              fontSize: 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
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

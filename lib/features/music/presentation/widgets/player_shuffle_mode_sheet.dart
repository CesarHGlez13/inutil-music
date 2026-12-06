import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';

/// Shows a sleek, non-intrusive toast confirming the active Spotify-style
/// shuffle mode when cycling or selecting from the Shuffle Mode sheet.
void showShuffleModeFeedback(
  BuildContext context,
  PlaybackShuffleMode mode, {
  required bool spanish,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final (IconData icon, String message) = switch (mode) {
    PlaybackShuffleMode.off => (
      Icons.format_list_numbered_rounded,
      spanish ? 'Orden normal' : 'Normal order',
    ),
    PlaybackShuffleMode.standard => (
      Icons.shuffle_rounded,
      spanish ? 'Aleatorio activado' : 'Shuffle on',
    ),
    PlaybackShuffleMode.smart => (
      Icons.auto_awesome_rounded,
      spanish
          ? 'Aleatorio inteligente · mezclando recomendaciones'
          : 'Smart Shuffle · mixing recommendations',
    ),
    PlaybackShuffleMode.discovery => (
      Icons.explore_rounded,
      spanish
          ? 'Aleatorio sin repetir artista'
          : 'Artist-spread discovery shuffle',
    ),
  };

  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 2200),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Row(
          children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
}

/// Opens the Spotify-style Shuffle Mode selector sheet (`Orden normal`,
/// `Aleatorio`, `Aleatorio inteligente ✨`, `Sin repetir artista`).
Future<void> showPlayerShuffleModeSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  HapticFeedback.mediumImpact();
  final visual = appVisualThemeFor(context);
  final accent = visual.primaryAccent;
  final strings = ref.read(appStringsProvider);
  final spanish = strings.language != 'en';
  final current =
      ref.read(playerControllerProvider).value?.effectiveShuffleMode ??
      PlaybackShuffleMode.off;

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final isDark = theme.brightness == Brightness.dark;
      final bg = isDark ? visual.surfaceElevatedDark : theme.colorScheme.surface;

      final options = <({
        PlaybackShuffleMode mode,
        IconData icon,
        String title,
        String subtitle,
        String? badge,
      })>[
        (
          mode: PlaybackShuffleMode.off,
          icon: Icons.format_list_numbered_rounded,
          title: spanish ? 'Orden normal' : 'Normal order',
          subtitle: spanish
              ? 'Reproduce la lista exactamente en su orden original'
              : 'Play the queue in its original order',
          badge: null,
        ),
        (
          mode: PlaybackShuffleMode.standard,
          icon: Icons.shuffle_rounded,
          title: spanish ? 'Aleatorio' : 'Shuffle',
          subtitle: spanish
              ? 'Mezcla todas las canciones de tu cola actual sin repetir'
              : 'Shuffle all tracks in your current queue',
          badge: null,
        ),
        (
          mode: PlaybackShuffleMode.smart,
          icon: Icons.auto_awesome_rounded,
          title: spanish ? 'Aleatorio inteligente' : 'Smart Shuffle',
          subtitle: spanish
              ? 'Mezcla tu cola e intercala recomendaciones afines a tu vibra'
              : 'Mixes your queue with fresh vibe-matched recommendations',
          badge: 'PRO',
        ),
        (
          mode: PlaybackShuffleMode.discovery,
          icon: Icons.explore_rounded,
          title: spanish ? 'Sin repetir artista' : 'Spread artists',
          subtitle: spanish
              ? 'Evita bloques seguidos del mismo artista y renueva el flujo'
              : 'Spreads repeated artists apart for a fresher mix',
          badge: null,
        ),
      ];

      return StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final notifier = ref.read(playerControllerProvider.notifier);
          final avoidRecent = notifier.shuffleAvoidRecent;
          final upcomingCount = notifier.upcomingShuffleCount;
          final smartCount = notifier.smartShuffleInjectedCount;
          final activeMode =
              ref.read(playerControllerProvider).value?.effectiveShuffleMode ??
              current;

          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.08),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Icon(Icons.shuffle_rounded, size: 22, color: accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            spanish ? 'Modo aleatorio' : 'Shuffle mode',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        if (upcomingCount > 0 || smartCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              smartCount > 0
                                  ? (spanish
                                        ? '$upcomingCount en mezcla · +$smartCount ✨'
                                        : '$upcomingCount queued · +$smartCount ✨')
                                  : (spanish
                                        ? '$upcomingCount en mezcla'
                                        : '$upcomingCount queued'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      spanish
                          ? 'Toca para ciclar rápido o personaliza tu mezcla estilo Spotify:'
                          : 'Tap to cycle quickly or fine-tune your Spotify-style mix:',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontSize: 12.2,
                      ),
                    ),
                    const SizedBox(height: 14),
                    for (final opt in options) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          key: ValueKey('shuffle-mode-option-${opt.mode.name}'),
                          color: activeMode == opt.mode
                              ? accent.withValues(alpha: 0.16)
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : theme.colorScheme.surfaceContainerLow),
                          borderRadius: BorderRadius.circular(18),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              notifier.setShuffleMode(opt.mode);
                              Navigator.of(sheetContext).pop();
                              showShuffleModeFeedback(
                                context,
                                opt.mode,
                                spanish: spanish,
                              );
                            },
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: activeMode == opt.mode
                                      ? accent.withValues(alpha: 0.65)
                                      : Colors.white.withValues(alpha: 0.08),
                                  width: activeMode == opt.mode ? 1.2 : 0.8,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: activeMode == opt.mode
                                          ? accent.withValues(alpha: 0.24)
                                          : Colors.white.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      opt.icon,
                                      size: 20,
                                      color: activeMode == opt.mode
                                          ? accent
                                          : theme.colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                opt.title,
                                                style: theme
                                                    .textTheme
                                                    .titleSmall
                                                    ?.copyWith(
                                                      fontSize: 14.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                              ),
                                            ),
                                            if (opt.badge != null) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: accent.withValues(
                                                    alpha: 0.22,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                ),
                                                child: Text(
                                                  opt.badge!,
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w900,
                                                    color: accent,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          opt.subtitle,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                fontSize: 11.8,
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (activeMode == opt.mode)
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: 22,
                                      color: accent,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.04)
                            : theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.history_toggle_off_rounded,
                                size: 19,
                                color: accent,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      spanish
                                          ? 'Menos repeticiones'
                                          : 'Fewer repeats',
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    Text(
                                      spanish
                                          ? 'Prioriza canciones que no has escuchado recientemente'
                                          : 'Prioritizes tracks you have not heard recently',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontSize: 11.2,
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                key: const ValueKey(
                                  'shuffle-avoid-recent-toggle',
                                ),
                                value: avoidRecent,
                                activeThumbColor: accent,
                                onChanged: (val) {
                                  HapticFeedback.selectionClick();
                                  notifier.setShuffleAvoidRecent(val);
                                  setSheetState(() {});
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  key: const ValueKey('shuffle-reshuffle-now'),
                                  onPressed: () {
                                    HapticFeedback.mediumImpact();
                                    final count = notifier.reshuffleNow();
                                    Navigator.of(sheetContext).pop();
                                    ScaffoldMessenger.maybeOf(context)
                                      ?..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          behavior: SnackBarBehavior.floating,
                                          duration: const Duration(
                                            milliseconds: 2000,
                                          ),
                                          content: Text(
                                            spanish
                                                ? 'Cola re-mezclada ($count canciones listas)'
                                                : 'Queue reshuffled ($count tracks ready)',
                                          ),
                                        ),
                                      );
                                  },
                                  icon: const Icon(
                                    Icons.casino_rounded,
                                    size: 17,
                                  ),
                                  label: Text(
                                    spanish ? 'Re-mezclar' : 'Reshuffle',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor:
                                        theme.colorScheme.onSurface,
                                    side: BorderSide(
                                      color: Colors.white.withValues(
                                        alpha: 0.14,
                                      ),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  key: const ValueKey('shuffle-boost-smart'),
                                  onPressed: () async {
                                    HapticFeedback.mediumImpact();
                                    Navigator.of(sheetContext).pop();
                                    final added = await notifier
                                        .boostSmartShuffleRecommendations();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.maybeOf(context)
                                      ?..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        SnackBar(
                                          behavior: SnackBarBehavior.floating,
                                          duration: const Duration(
                                            milliseconds: 2200,
                                          ),
                                          content: Text(
                                            added > 0
                                                ? (spanish
                                                      ? '+$added recomendaciones mezcladas en tu cola ✨'
                                                      : '+$added vibe-matched picks added to your queue ✨')
                                                : (spanish
                                                      ? 'Aleatorio inteligente activado ✨'
                                                      : 'Smart Shuffle enabled ✨'),
                                          ),
                                        ),
                                      );
                                  },
                                  icon: const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 17,
                                  ),
                                  label: Text(
                                    spanish ? '+ Sugerencias' : '+ Smart picks',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: accent.withValues(
                                      alpha: 0.18,
                                    ),
                                    foregroundColor: accent,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

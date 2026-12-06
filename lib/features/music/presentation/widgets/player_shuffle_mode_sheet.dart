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

      return SafeArea(
        top: false,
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
                ],
              ),
              const SizedBox(height: 4),
              Text(
                spanish
                    ? 'Toca el botón aleatorio para alternar rápido o elige tu modo:'
                    : 'Tap shuffle to cycle quickly or choose your mode:',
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
                    color: current == opt.mode
                        ? accent.withValues(alpha: 0.16)
                        : (isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : theme.colorScheme.surfaceContainerLow),
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref
                            .read(playerControllerProvider.notifier)
                            .setShuffleMode(opt.mode);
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
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: current == opt.mode
                                ? accent.withValues(alpha: 0.65)
                                : Colors.white.withValues(alpha: 0.08),
                            width: current == opt.mode ? 1.2 : 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: current == opt.mode
                                    ? accent.withValues(alpha: 0.24)
                                    : Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                opt.icon,
                                size: 20,
                                color: current == opt.mode
                                    ? accent
                                    : theme.colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          opt.title,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                      ),
                                      if (opt.badge != null) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(
                                              alpha: 0.22,
                                            ),
                                            borderRadius: BorderRadius.circular(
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
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 11.8,
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (current == opt.mode)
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
            ],
          ),
        ),
      );
    },
  );
}

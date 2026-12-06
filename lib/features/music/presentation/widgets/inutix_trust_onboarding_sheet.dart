import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/constants/app_constants.dart';
import '../providers/app_strings.dart';

const inutixTrustSheetSeenKey = 'inutix.trustOnboardingSeen.v1';

/// First-run & permanent Settings transparency sheet explaining why Inutix
/// Music is safe, private, offline-resilient, and independently distributed.
class InutixTrustOnboardingSheet extends StatelessWidget {
  const InutixTrustOnboardingSheet({
    required this.strings,
    super.key,
  });

  final AppStrings strings;

  /// Shows the trust sheet once per install (persisted in SharedPreferences).
  static Future<bool> showOnceIfNeeded(
    BuildContext context, {
    required AppStrings strings,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(inutixTrustSheetSeenKey) == true) {
      return false;
    }
    await prefs.setBool(inutixTrustSheetSeenKey, true);
    if (!context.mounted) return false;
    await show(context, strings: strings);
    return true;
  }

  static Future<void> show(
    BuildContext context, {
    required AppStrings strings,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InutixTrustOnboardingSheet(strings: strings),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final spanish = strings.language != 'en';

    final items = <({IconData icon, String title, String body, Color tint})>[
      (
        icon: Icons.verified_user_rounded,
        title: spanish
            ? 'Privacidad primero y cero rastreo'
            : 'Privacy first, zero ad tracking',
        body: spanish
            ? 'Tu historial, playlists y recuerdos se guardan localmente en tu dispositivo. Nunca vendemos datos ni mostramos anuncios.'
            : 'Your history, playlists, and memories stay locally on your device. We never sell data or show ads.',
        tint: const Color(0xFF4ADE80),
      ),
      (
        icon: Icons.lock_open_rounded,
        title: spanish
            ? 'Permisos claros, solo cuando los usas'
            : 'Permissions only when you ask',
        body: spanish
            ? 'Cámara y galería solo se usan si eliges "Tu foto" en Compartir Momento; almacenamiento solo al descargar música offline.'
            : 'Camera and gallery are used only for "Your photo" in Share Moment; storage only when saving offline tracks.',
        tint: const Color(0xFF60A5FA),
      ),
      (
        icon: Icons.signal_cellular_alt_rounded,
        title: spanish
            ? 'Blindada para señal débil y offline'
            : 'Built for weak signal & offline',
        body: spanish
            ? 'Si tu red se debilita, Inutix activa automáticamente audio ligero Opus y pausa videos pesados para que la música no se corte.'
            : 'On weak networks, Inutix automatically switches to lightweight Opus audio and yields heavy video so playback stays smooth.',
        tint: const Color(0xFFFFB74D),
      ),
      (
        icon: Icons.devices_rounded,
        title: spanish
            ? 'Multiplataforma firmada e independiente'
            : 'Signed & independent cross-platform',
        body: spanish
            ? 'Actualizaciones verificadas con firma oficial para Android, Linux y Windows, incluyendo exportación de momentos HD en escritorio y móvil.'
            : 'Verified signed builds for Android, Linux, and Windows, including HD Moment export across desktop and mobile.',
        tint: const Color(0xFFA78BFA),
      ),
    ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: Material(
          key: const ValueKey('inutix-trust-onboarding-sheet'),
          color: isDark ? const Color(0xFF12141B) : colors.surface,
          borderRadius: BorderRadius.circular(26),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : colors.outlineVariant.withValues(alpha: 0.45),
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
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.shield_rounded,
                          color: colors.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              spanish
                                  ? 'Cómo te cuida ${AppConstants.appName}'
                                  : 'How ${AppConstants.appName} protects you',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            Text(
                              spanish
                                  ? 'Transparencia de privacidad, permisos y red'
                                  : 'Privacy, permissions & network transparency',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ...items.map(
                    (item) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: item.tint.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(item.icon, size: 18, color: item.tint),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.body,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    height: 1.32,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  FilledButton(
                    key: const ValueKey('inutix-trust-onboarding-accept'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: Text(
                      spanish ? 'Entendido, vamos a escuchar' : 'Got it, let’s listen',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

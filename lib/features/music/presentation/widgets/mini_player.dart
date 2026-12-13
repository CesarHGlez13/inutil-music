import 'dart:async';
import 'player_lyrics_icon.dart';
import 'player_panel.dart' show showDesktopPlaybackQueue;
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../../../core/animation/frame_rate_ticker_provider.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutix_seasonal_theme.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../services/downloader/audio_stream_resolver.dart';
import '../../../../services/player/player_service.dart';
import '../providers/music_providers.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/playback_artwork_provider.dart';
import '../providers/playback_visual_cache_provider.dart';
import 'favorite_star_badge.dart';
import 'inutil_connect_sheet.dart';
import 'decorative_progress_transition.dart';
import 'playback_progress_line.dart';
import 'source_image.dart';
import 'track_change_transition.dart';

typedef _EditorialMiniPalette = ({
  Color accentHighlight,
  Color surfaceStart,
  Color surfaceEnd,
  Color progressColor,
});

final Map<
  (int?, bool, int, int, int),
  _EditorialMiniPalette
> _editorialMiniPaletteCache = <(int?, bool, int, int, int), _EditorialMiniPalette>{};

/// Builds a restrained, neutral-respecting editorial surface palette from
/// the real dominant artwork color. Keeps saturation natural and never invents
/// artificial neon or AI-slop gradients. Memoized by color + theme key so
/// frequent mini-player rebuilds skip repeated HSL conversions.
_EditorialMiniPalette _editorialMiniPalette({
  required Color? rawAccent,
  required AppVisualTheme visualTheme,
}) {
  final cacheKey = (
    rawAccent?.toARGB32(),
    visualTheme.isNeutral,
    visualTheme.surfaceElevatedDark.toARGB32(),
    visualTheme.surfaceDark.toARGB32(),
    visualTheme.primaryAccent.toARGB32(),
  );
  final cached = _editorialMiniPaletteCache[cacheKey];
  if (cached != null) return cached;

  _EditorialMiniPalette result;
  if (rawAccent != null) {
    final hsl = HSLColor.fromColor(rawAccent);
    if (hsl.saturation >= 0.16 && hsl.lightness > 0.05 && hsl.lightness < 0.96) {
      final hue = hsl.hue;
      final sat = visualTheme.isNeutral
          ? hsl.saturation.clamp(0.20, 0.42)
          : hsl.saturation.clamp(0.32, 0.56);
      final start = HSLColor.fromAHSL(
        1.0,
        hue,
        sat,
        visualTheme.isNeutral ? 0.19 : 0.24,
      ).toColor();
      final end = HSLColor.fromAHSL(
        1.0,
        (hue + 5.0) % 360.0,
        (sat * 0.88).clamp(0.16, 0.50),
        visualTheme.isNeutral ? 0.13 : 0.17,
      ).toColor();
      final highlight = HSLColor.fromAHSL(
        1.0,
        hue,
        (sat + 0.08).clamp(0.28, 0.62),
        0.72,
      ).toColor();
      result = (
        accentHighlight: highlight,
        surfaceStart: start,
        surfaceEnd: end,
        progressColor: Colors.white,
      );
    } else {
      result = (
        accentHighlight: visualTheme.primaryAccent,
        surfaceStart: visualTheme.surfaceElevatedDark,
        surfaceEnd: visualTheme.surfaceDark,
        progressColor: Colors.white,
      );
    }
  } else {
    result = (
      accentHighlight: visualTheme.primaryAccent,
      surfaceStart: visualTheme.surfaceElevatedDark,
      surfaceEnd: visualTheme.surfaceDark,
      progressColor: Colors.white,
    );
  }
  if (_editorialMiniPaletteCache.length >= 24) {
    _editorialMiniPaletteCache.clear();
  }
  _editorialMiniPaletteCache[cacheKey] = result;
  return result;
}

/// Opens the Inutix Appearance & Style sheet with a live preview of Themes,
/// Surface Style (Solid / Transparent / Liquid Glass), Global Shapes, and
/// Mini-Player shape + effects.
Future<void> showInutixMiniPlayerStudioSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => const _InutixMiniPlayerStudioSheet(),
  );
}

class _InutixMiniPlayerStudioSheet extends ConsumerWidget {
  const _InutixMiniPlayerStudioSheet();

  static const _effectPresets =
      <
        ({
          MiniPlayerEffectStyle style,
          String title,
          String subtitle,
          IconData icon,
        })
      >[
        (
          style: MiniPlayerEffectStyle.minimal,
          title: 'Puro',
          subtitle: 'Limpio, sin barras ni animaciones extra',
          icon: Icons.palette_outlined,
        ),
        (
          style: MiniPlayerEffectStyle.spectrum,
          title: 'Ecualizador Fino',
          subtitle: 'Barras discretas sincronizadas al ritmo',
          icon: Icons.equalizer_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.neonWave,
          title: 'Onda Acústica',
          subtitle: 'Curvas suaves detrás del título',
          icon: Icons.waves_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.aurora,
          title: 'Bruma Suave',
          subtitle: 'Luz ambiental sutil derivada de la portada',
          icon: Icons.blur_circular_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.pulseOrbs,
          title: 'Pulso Vinilo',
          subtitle: 'Anillos finos emanando desde la carátula',
          icon: Icons.album_outlined,
        ),
        (
          style: MiniPlayerEffectStyle.liquidSilk,
          title: 'Seda Líquida',
          subtitle: 'Cintas iridiscentes de cristal fluido en 3 capas',
          icon: Icons.water_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.prismGlow,
          title: 'Prisma Óptico',
          subtitle: 'Refracción luminosa y reflejo especular en el borde',
          icon: Icons.lens_blur_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.starlight,
          title: 'Polvo Estelar',
          subtitle: 'Constelación bokeh con paralaje y destellos suaves',
          icon: Icons.auto_awesome_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.heartbeat,
          title: 'Trazo Estudio',
          subtitle: 'Osciloscopio láser Hi-Fi con haz luminoso continuo',
          icon: Icons.show_chart_rounded,
        ),
        (
          style: MiniPlayerEffectStyle.snowfall,
          title: 'Copos de Nieve',
          subtitle: 'Nieve invernal en 2 planos con brisa suave y escarcha',
          icon: Icons.ac_unit_rounded,
        ),
      ];

  static const _seasonalPresets =
      <({SeasonalEffectMode mode, String label, IconData icon})>[
        (
          mode: SeasonalEffectMode.auto,
          label: 'Automático',
          icon: Icons.auto_awesome_motion_rounded,
        ),
        (
          mode: SeasonalEffectMode.christmas,
          label: 'Navidad',
          icon: Icons.ac_unit_rounded,
        ),
        (
          mode: SeasonalEffectMode.newYear,
          label: 'Año Nuevo',
          icon: Icons.celebration_rounded,
        ),
        (
          mode: SeasonalEffectMode.threeKings,
          label: 'Día de Reyes',
          icon: Icons.auto_awesome_rounded,
        ),
        (
          mode: SeasonalEffectMode.carnival,
          label: 'Carnaval',
          icon: Icons.theater_comedy_rounded,
        ),
        (
          mode: SeasonalEffectMode.valentine,
          label: 'San Valentín',
          icon: Icons.favorite_outline_rounded,
        ),
        (
          mode: SeasonalEffectMode.stPatricks,
          label: 'San Patricio',
          icon: Icons.eco_rounded,
        ),
        (
          mode: SeasonalEffectMode.spring,
          label: 'Primavera',
          icon: Icons.wb_sunny_outlined,
        ),
        (
          mode: SeasonalEffectMode.mothersDay,
          label: 'Día Madres',
          icon: Icons.filter_vintage_rounded,
        ),
        (
          mode: SeasonalEffectMode.patriotic,
          label: 'Fiestas Patrias',
          icon: Icons.flag_rounded,
        ),
        (
          mode: SeasonalEffectMode.halloweenDiaMuertos,
          label: 'Día de Muertos',
          icon: Icons.local_florist_rounded,
        ),
        (
          mode: SeasonalEffectMode.halloween,
          label: 'Halloween',
          icon: Icons.nightlight_round,
        ),
        (
          mode: SeasonalEffectMode.autumn,
          label: 'Otoño',
          icon: Icons.park_rounded,
        ),
        (
          mode: SeasonalEffectMode.velitas,
          label: 'Velitas (CO)',
          icon: Icons.local_fire_department_rounded,
        ),
        (
          mode: SeasonalEffectMode.usIndependence,
          label: '4 de Julio (US)',
          icon: Icons.star_rounded,
        ),
        (
          mode: SeasonalEffectMode.usMemorial,
          label: 'Memorial (US)',
          icon: Icons.military_tech_rounded,
        ),
        (
          mode: SeasonalEffectMode.juneteenth,
          label: 'Juneteenth (US)',
          icon: Icons.flare_rounded,
        ),
        (
          mode: SeasonalEffectMode.easter,
          label: 'Pascua / Easter',
          icon: Icons.egg_rounded,
        ),
        (
          mode: SeasonalEffectMode.off,
          label: 'Desactivado',
          icon: Icons.block_rounded,
        ),
      ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider).value;
    final controller = ref.read(settingsControllerProvider.notifier);
    final currentInterface =
        settings?.interfaceTheme ?? AppInterfaceTheme.original;
    final isOriginalInterface = currentInterface.isOriginal;
    final currentThemeMode = settings?.themeMode ?? AppThemeMode.system;
    final currentTheme =
        settings?.appVisualTheme ?? AppVisualTheme.carbonNeutral;
    final currentSurface =
        settings?.surfaceBackgroundMode ?? SurfaceBackgroundMode.accent;
    final currentShape = settings?.appShapeStyle ?? AppShapeStyle.organic;
    final currentEffect =
        settings?.miniPlayerEffectStyle ?? MiniPlayerEffectStyle.spectrum;
    final currentSeasonalMode =
        settings?.seasonalEffectMode ?? SeasonalEffectMode.auto;
    final deviceRegion = detectDeviceCountryCode();
    final qaCountryOverride = kShowSeasonalQaPreviewStudio
        ? ref.watch(seasonalQaCountryOverrideProvider)
        : null;
    final effectiveRegion = ref.watch(effectiveSeasonalCountryCodeProvider);
    final resolvedSeasonal = ref.watch(activeSeasonalThemeProvider);
    final currentMode = settings?.miniPlayerMode ?? MiniPlayerMode.capsule;
    final activeAccent = isOriginalInterface
        ? currentTheme.primaryAccent
        : currentInterface.primaryAccent;
    final platformDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final isLightSheet =
        currentInterface == AppInterfaceTheme.appleMusic &&
        (currentThemeMode == AppThemeMode.light ||
            (currentThemeMode == AppThemeMode.system && !platformDark));
    final sheetBg = isLightSheet
        ? const Color(0xFFF2F2F7)
        : currentTheme.surfaceDark;
    final cardSurface = isLightSheet
        ? Colors.white
        : currentTheme.surfaceElevatedDark;
    final primaryText = isLightSheet ? const Color(0xFF111116) : Colors.white;
    final secondaryText = isLightSheet
        ? const Color(0xFF5C5C66)
        : const Color(0xFF9E9EA8);
    final subtleBorder = isLightSheet
        ? Colors.black.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.08);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 12, 8),
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: primaryText.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Apariencia y Superficies',
                                style: TextStyle(
                                  color: primaryText,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                'Interfaz, temas y vista previa en vivo',
                                style: TextStyle(
                                  color: secondaryText,
                                  fontSize: 12.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.close_rounded,
                            color: primaryText.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            // Sticky live preview so the user sees every change immediately
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: isOriginalInterface
                    ? _LiveAppearancePreview(
                        key: const ValueKey('studio-original-live-preview'),
                        visualTheme: currentTheme,
                        surfaceMode: currentSurface,
                        shapeStyle: currentShape,
                        miniMode: currentMode,
                        effectStyle: currentEffect,
                        seasonalTheme: resolvedSeasonal,
                        seasonalCountryCode: effectiveRegion,
                      )
                    : _InterfaceLivePreview(
                        key: ValueKey(
                          'studio-interface-live-preview-${currentInterface.code}-${currentThemeMode.code}',
                        ),
                        interfaceTheme: currentInterface,
                        themeMode: currentThemeMode,
                      ),
              ),
            ),
            Divider(
              height: 1,
              color: subtleBorder,
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StudioSectionLabel(
                      'INTERFAZ DE LA APP',
                      isLight: isLightSheet,
                    ),
                    const SizedBox(height: 10),
                    GridView.builder(
                      key: const ValueKey('studio-interface-theme-grid'),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: AppInterfaceTheme.values.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 2.25,
                          ),
                      itemBuilder: (context, index) {
                        final option = AppInterfaceTheme.values[index];
                        final selected = currentInterface == option;
                        final swatch = option == AppInterfaceTheme.appleMusic
                            ? const Color(0xFF0A84FF)
                            : option == AppInterfaceTheme.tidal
                            ? const Color(0xFF34D399)
                            : option == AppInterfaceTheme.youtubeMusic
                            ? const Color(0xFFFF2D55)
                            : const Color(0xFFD4C5A9);
                        return InkWell(
                          key: ValueKey('studio-interface-${option.code}'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(controller.setInterfaceTheme(option));
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: selected
                                  ? swatch.withValues(
                                      alpha: isLightSheet ? 0.12 : 0.16,
                                    )
                                  : cardSurface,
                              border: Border.all(
                                color: selected ? swatch : subtleBorder,
                                width: selected ? 1.6 : 0.9,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: option.canvasColor,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: swatch.withValues(alpha: 0.65),
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: swatch,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        option.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: primaryText,
                                          fontSize: 12.6,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      Text(
                                        option.badgeLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: primaryText.withValues(
                                            alpha: 0.58,
                                          ),
                                          fontSize: 10.6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (selected) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.check_circle_rounded,
                                    color: swatch,
                                    size: 15,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    if (currentInterface == AppInterfaceTheme.appleMusic) ...[
                      const SizedBox(height: 18),
                      _StudioSectionLabel(
                        'MODO CLARO / OSCURO (GLASS)',
                        isLight: isLightSheet,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          for (final mode in AppThemeMode.values) ...[
                            if (mode != AppThemeMode.values.first)
                              const SizedBox(width: 8),
                            Expanded(
                              child: _SurfaceOptionCard(
                                title: switch (mode) {
                                  AppThemeMode.system => 'Sistema',
                                  AppThemeMode.light => 'Claro',
                                  AppThemeMode.dark => 'Oscuro',
                                },
                                subtitle: switch (mode) {
                                  AppThemeMode.system => 'Automático',
                                  AppThemeMode.light => 'Liquid Light',
                                  AppThemeMode.dark => 'Liquid Dark',
                                },
                                icon: switch (mode) {
                                  AppThemeMode.system =>
                                    Icons.settings_suggest_rounded,
                                  AppThemeMode.light =>
                                    Icons.light_mode_rounded,
                                  AppThemeMode.dark => Icons.dark_mode_rounded,
                                },
                                selected: currentThemeMode == mode,
                                accent: const Color(0xFF0A84FF),
                                surface: cardSurface,
                                isLight: isLightSheet,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  unawaited(controller.setThemeMode(mode));
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (!isOriginalInterface) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: isLightSheet
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.05),
                          border: Border.all(color: subtleBorder),
                        ),
                        child: Text(
                          '${currentInterface.displayName} usa su propio estilo de superficies, barra y reproductor. Vuelve a Inutix Music arriba si quieres personalizar colores neutros, formas y efectos.',
                          style: TextStyle(
                            color: primaryText.withValues(alpha: 0.72),
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                    if (isOriginalInterface) ...[
                    const SizedBox(height: 20),
                    const _StudioSectionLabel('TEMA DE INUTIX (PALETAS)'),
                    const SizedBox(height: 10),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: AppVisualTheme.values.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 2.35,
                          ),
                      itemBuilder: (context, index) {
                        final preset = AppVisualTheme.values[index];
                        final selected = currentTheme == preset;
                        return InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(controller.setAppVisualTheme(preset));
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: preset.surfaceElevatedDark,
                              border: Border.all(
                                color: selected
                                    ? preset.primaryAccent
                                    : Colors.white.withValues(alpha: 0.08),
                                width: selected ? 1.6 : 0.9,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: preset.scaffoldDark,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.16,
                                      ),
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Container(
                                    width: 12,
                                    height: 12,
                                    decoration: BoxDecoration(
                                      color: preset.primaryAccent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        preset.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.2,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        preset.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.56,
                                          ),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 20),
                    const _StudioSectionLabel('ESTILO DE LAS SUPERFICIES'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _SurfaceOptionCard(
                            title: 'Sólido',
                            subtitle: 'Neutro mate',
                            icon: Icons.layers_rounded,
                            selected:
                                currentSurface == SurfaceBackgroundMode.accent,
                            accent: activeAccent,
                            surface: currentTheme.surfaceElevatedDark,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(
                                controller.setSurfaceBackgroundMode(
                                  SurfaceBackgroundMode.accent,
                                ),
                              );
                              unawaited(
                                controller.setMiniPlayerBackgroundMode(
                                  MiniPlayerBackgroundMode.artwork,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _SurfaceOptionCard(
                            title: 'Traslúcido',
                            subtitle: 'Desenfoque',
                            icon: Icons.blur_on_rounded,
                            selected:
                                currentSurface ==
                                SurfaceBackgroundMode.transparent,
                            accent: activeAccent,
                            surface: currentTheme.surfaceElevatedDark,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(
                                controller.setSurfaceBackgroundMode(
                                  SurfaceBackgroundMode.transparent,
                                ),
                              );
                              unawaited(
                                controller.setMiniPlayerBackgroundMode(
                                  MiniPlayerBackgroundMode.transparent,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _SurfaceOptionCard(
                            title: 'Liquid Glass',
                            subtitle: 'Cristal vivo',
                            icon: Icons.water_drop_outlined,
                            selected:
                                currentSurface ==
                                SurfaceBackgroundMode.liquidGlass,
                            accent: activeAccent,
                            surface: currentTheme.surfaceElevatedDark,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(
                                controller.setSurfaceBackgroundMode(
                                  SurfaceBackgroundMode.liquidGlass,
                                ),
                              );
                              unawaited(
                                controller.setMiniPlayerBackgroundMode(
                                  MiniPlayerBackgroundMode.liquidGlass,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const _StudioSectionLabel('FORMA GLOBAL DE LA APP'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (var i = 0; i < AppShapeStyle.values.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: _AppShapeCard(
                              style: AppShapeStyle.values[i],
                              selected:
                                  currentShape == AppShapeStyle.values[i],
                              accent: activeAccent,
                              surface: currentTheme.surfaceElevatedDark,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                unawaited(
                                  controller.setAppShapeStyle(
                                    AppShapeStyle.values[i],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 20),
                    const _StudioSectionLabel('FORMA DEL MINI REPRODUCTOR'),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _ShapeChoiceTile(
                            title: 'Tarjeta',
                            subtitle: 'Rectangular + barra fina',
                            icon: Icons.view_stream_rounded,
                            selected: currentMode == MiniPlayerMode.standard,
                            accent: activeAccent,
                            surface: currentTheme.surfaceElevatedDark,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(
                                controller.setMiniPlayerMode(
                                  MiniPlayerMode.standard,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _ShapeChoiceTile(
                            title: 'Cápsula',
                            subtitle: 'Curva + se centra al bajar',
                            icon: Icons.radio_button_checked_rounded,
                            selected: currentMode == MiniPlayerMode.capsule,
                            accent: activeAccent,
                            surface: currentTheme.surfaceElevatedDark,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(
                                controller.setMiniPlayerMode(
                                  MiniPlayerMode.capsule,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const _StudioSectionLabel('EFECTO DEL MINI REPRODUCTOR'),
                    const SizedBox(height: 10),
                    for (final item in _effectPresets)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(
                              controller.setMiniPlayerEffectStyle(item.style),
                            );
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: currentEffect == item.style
                                  ? activeAccent.withValues(alpha: 0.12)
                                  : currentTheme.surfaceElevatedDark,
                              border: Border.all(
                                color: currentEffect == item.style
                                    ? activeAccent
                                    : Colors.white.withValues(alpha: 0.06),
                                width: currentEffect == item.style ? 1.4 : 0.8,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  item.icon,
                                  color: currentEffect == item.style
                                      ? activeAccent
                                      : Colors.white70,
                                  size: 19,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        item.subtitle,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.58,
                                          ),
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (currentEffect == item.style)
                                  Icon(
                                    Icons.check_circle_rounded,
                                    color: activeAccent,
                                    size: 19,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    const _StudioSectionLabel('EFECTOS DE TEMPORADA'),
                    const SizedBox(height: 6),
                    if (!kShowSeasonalQaPreviewStudio)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.09),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Decoraciones de temporada',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Aparecen automáticamente en fechas especiales de tu región ($deviceRegion).',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.56),
                                      fontSize: 11.8,
                                      height: 1.25,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Switch.adaptive(
                              key: const ValueKey('studio-seasonal-prod-toggle'),
                              value: currentSeasonalMode != SeasonalEffectMode.off,
                              activeThumbColor: activeAccent,
                              onChanged: (enabled) {
                                HapticFeedback.selectionClick();
                                unawaited(
                                  controller.setSeasonalEffectMode(
                                    enabled
                                        ? SeasonalEffectMode.auto
                                        : SeasonalEffectMode.off,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Text(
                        'Modo QA: prueba cualquier festividad y país ($effectiveRegion). En producción solo aparece un interruptor Activar/Desactivar y cada fiesta salta únicamente en su región.',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.56),
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        key: const ValueKey('studio-seasonal-mode-wrap'),
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in _seasonalPresets)
                            Material(
                              color: currentSeasonalMode == preset.mode
                                  ? activeAccent.withValues(alpha: 0.22)
                                  : Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(999),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: ValueKey(
                                  'studio-seasonal-${preset.mode.code}',
                                ),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  unawaited(
                                    controller.setSeasonalEffectMode(preset.mode),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: currentSeasonalMode == preset.mode
                                          ? activeAccent.withValues(alpha: 0.72)
                                          : Colors.white.withValues(alpha: 0.10),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        preset.icon,
                                        size: 15,
                                        color: currentSeasonalMode == preset.mode
                                            ? activeAccent
                                            : Colors.white.withValues(alpha: 0.8),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        preset.mode == SeasonalEffectMode.patriotic
                                            ? 'Fiestas ($effectiveRegion)'
                                            : preset.label,
                                        style: TextStyle(
                                          color:
                                              currentSeasonalMode == preset.mode
                                              ? Colors.white
                                              : Colors.white.withValues(
                                                  alpha: 0.82,
                                                ),
                                          fontSize: 12.2,
                                          fontWeight:
                                              currentSeasonalMode == preset.mode
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'SIMULAR PAÍS (QA · BANDERAS Y CALENDARIO)',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.45),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Wrap(
                        key: const ValueKey('studio-seasonal-country-qa-wrap'),
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: Text('Auto ($deviceRegion)'),
                            selected: qaCountryOverride == null,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              ref
                                  .read(
                                    seasonalQaCountryOverrideProvider.notifier,
                                  )
                                  .setCountry(null);
                            },
                            labelStyle: TextStyle(
                              color: qaCountryOverride == null
                                  ? Colors.white
                                  : Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                            selectedColor: activeAccent.withValues(alpha: 0.28),
                            backgroundColor: Colors.white.withValues(alpha: 0.06),
                            side: BorderSide(
                              color: qaCountryOverride == null
                                  ? activeAccent.withValues(alpha: 0.72)
                                  : Colors.white.withValues(alpha: 0.10),
                            ),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                          for (final item in kSeasonalQaCountries)
                            ChoiceChip(
                              key: ValueKey('studio-qa-country-${item.code}'),
                              label: Text(item.label),
                              selected: qaCountryOverride == item.code,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                ref
                                    .read(
                                      seasonalQaCountryOverrideProvider.notifier,
                                    )
                                    .setCountry(item.code);
                              },
                              labelStyle: TextStyle(
                                color: qaCountryOverride == item.code
                                    ? Colors.white
                                    : Colors.white70,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                              selectedColor: activeAccent.withValues(alpha: 0.28),
                              backgroundColor: Colors.white.withValues(alpha: 0.06),
                              side: BorderSide(
                                color: qaCountryOverride == item.code
                                    ? activeAccent.withValues(alpha: 0.72)
                                    : Colors.white.withValues(alpha: 0.10),
                              ),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                        ],
                      ),
                    ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

/// Interactive live miniature preview showing the selected theme, surface
/// style (including Liquid Glass floating dock + centered mini player),
/// global shapes, mini player geometry, and active mini player effect.
class _LiveAppearancePreview extends StatelessWidget {
  const _LiveAppearancePreview({
    super.key,
    required this.visualTheme,
    required this.surfaceMode,
    required this.shapeStyle,
    required this.miniMode,
    required this.effectStyle,
    this.seasonalTheme = ActiveSeasonalTheme.none,
    this.seasonalCountryCode,
  });

  final AppVisualTheme visualTheme;
  final SurfaceBackgroundMode surfaceMode;
  final AppShapeStyle shapeStyle;
  final MiniPlayerMode miniMode;
  final MiniPlayerEffectStyle effectStyle;
  final ActiveSeasonalTheme seasonalTheme;
  final String? seasonalCountryCode;

  @override
  Widget build(BuildContext context) {
    final isLiquid = surfaceMode.isLiquidGlass;
    final isTransparent = surfaceMode == SurfaceBackgroundMode.transparent;
    final accent = visualTheme.primaryAccent;
    final activeChipText = accent.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final artR = shapeStyle.artworkRadius.clamp(3.0, 12.0);
    final chipR = shapeStyle.chipRadius;
    final miniR = miniMode == MiniPlayerMode.capsule ? 20.0 : artR;

    final miniBar = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(miniR),
        color: isLiquid
            ? Colors.white.withValues(alpha: 0.11)
            : isTransparent
            ? visualTheme.surfaceElevatedDark.withValues(alpha: 0.72)
            : visualTheme.surfaceElevatedDark,
        border: Border.all(
          color: Colors.white.withValues(
            alpha: isLiquid ? 0.22 : 0.08,
          ),
          width: isLiquid ? 0.9 : 0.6,
        ),
      ),
      child: Stack(
        children: [
          if (effectStyle != MiniPlayerEffectStyle.minimal)
            Positioned.fill(
              child: CustomPaint(
                painter: _MiniEqualizerPainter(
                  elapsedSeconds: 1.4,
                  energy: 0.85,
                  accentColor: accent,
                  isDark: true,
                  effectStyle: effectStyle,
                  seasonalTheme: seasonalTheme,
                  seasonalCountryCode: seasonalCountryCode,
                ),
              ),
            ),
          Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  shape: miniMode == MiniPlayerMode.capsule
                      ? BoxShape.circle
                      : BoxShape.rectangle,
                  borderRadius: miniMode == MiniPlayerMode.capsule
                      ? null
                      : BorderRadius.circular(artR * 0.55),
                ),
                child: const Icon(
                  Icons.music_note_rounded,
                  size: 13,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 6,
                      width: 68,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 4.5,
                      width: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.play_arrow_rounded,
                size: 18,
                color: Colors.white,
              ),
            ],
          ),
        ],
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: visualTheme.scaffoldDark,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 1,
              ),
            ),
            child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top miniature header + chips
          Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: visualTheme.avatarFill,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const Text(
                  'C',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(chipR),
                ),
                child: Text(
                  'Todo',
                  style: TextStyle(
                    color: activeChipText,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: visualTheme.chipDark,
                  borderRadius: BorderRadius.circular(chipR),
                ),
                child: const Text(
                  'Recientes',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isLiquid
                      ? 'Liquid Glass'
                      : isTransparent
                      ? 'Traslúcido'
                      : 'Sólido neutro',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.48),
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Miniature album covers reflecting global shape
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 34,
                    decoration: BoxDecoration(
                      color: visualTheme.surfaceElevatedDark,
                      borderRadius: BorderRadius.circular(artR),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      children: [
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(artR * 0.5),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          // Floating dock + centered mini player shared across Solid,
          // Translucent, and Liquid Glass — only the material changes!
          Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isLiquid
                      ? Colors.white.withValues(alpha: 0.11)
                      : isTransparent
                      ? visualTheme.surfaceElevatedDark.withValues(alpha: 0.78)
                      : visualTheme.surfaceElevatedDark,
                  border: Border.all(
                    color: Colors.white.withValues(
                      alpha: isLiquid ? 0.22 : 0.10,
                    ),
                    width: 0.9,
                  ),
                ),
                child: Icon(Icons.home_rounded, size: 17, color: accent),
              ),
              const SizedBox(width: 7),
              Expanded(child: miniBar),
              const SizedBox(width: 7),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isLiquid
                      ? Colors.white.withValues(alpha: 0.11)
                      : isTransparent
                      ? visualTheme.surfaceElevatedDark.withValues(alpha: 0.78)
                      : visualTheme.surfaceElevatedDark,
                  border: Border.all(
                    color: Colors.white.withValues(
                      alpha: isLiquid ? 0.22 : 0.10,
                    ),
                    width: 0.9,
                  ),
                ),
                child: const Icon(
                  Icons.search_rounded,
                  size: 17,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
        ],
      ),
          ),
          if (seasonalTheme != ActiveSeasonalTheme.none)
            Positioned.fill(
              child: IgnorePointer(
                child: InutixSeasonalOverlay(
                  key: ValueKey(
                    'studio-live-seasonal-${seasonalTheme.name}-${seasonalCountryCode ?? ''}',
                  ),
                  theme: seasonalTheme,
                  variant: SeasonalSurfaceVariant.homeHeader,
                  countryCode: seasonalCountryCode,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SurfaceOptionCard extends StatelessWidget {
  const _SurfaceOptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.surface,
    required this.onTap,
    this.isLight = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final Color accent;
  final Color surface;
  final VoidCallback onTap;
  final bool isLight;

  @override
  Widget build(BuildContext context) {
    final fg = isLight ? const Color(0xFF111116) : Colors.white;
    final sub = isLight
        ? const Color(0xFF5C5C66)
        : Colors.white.withValues(alpha: 0.54);
    final borderUnselected = isLight
        ? Colors.black.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.06);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected
              ? accent.withValues(alpha: isLight ? 0.12 : 0.13)
              : surface,
          border: Border.all(
            color: selected ? accent : borderUnselected,
            width: selected ? 1.5 : 0.8,
          ),
        ),
        child: Column(
          children: [
            Icon(
              icon,
              color: selected ? accent : fg.withValues(alpha: 0.72),
              size: 19,
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: sub,
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudioSectionLabel extends StatelessWidget {
  const _StudioSectionLabel(this.text, {this.isLight = false});

  final String text;
  final bool isLight;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: isLight
            ? const Color(0xFF5C5C66)
            : Colors.white.withValues(alpha: 0.55),
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.9,
      ),
    );
  }
}

/// Live miniature mockup preview for Glass (Light & Dark Liquid Glass),
/// Studio (Hi-Fi FLAC OLED), and Wave (3×3 Speed Dial + Canción | Video).
class _InterfaceLivePreview extends StatelessWidget {
  const _InterfaceLivePreview({
    super.key,
    required this.interfaceTheme,
    required this.themeMode,
  });

  final AppInterfaceTheme interfaceTheme;
  final AppThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return switch (interfaceTheme) {
      AppInterfaceTheme.appleMusic => _buildGlassPreview(context),
      AppInterfaceTheme.tidal => _buildStudioPreview(),
      AppInterfaceTheme.youtubeMusic => _buildWavePreview(),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };
  }

  Widget _buildGlassPreview(BuildContext context) {
    final isLight = switch (themeMode) {
      AppThemeMode.light => true,
      AppThemeMode.dark => false,
      AppThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.light,
    };
    final bg = isLight ? const Color(0xFFF5F5F7) : const Color(0xFF000000);
    final ink = isLight ? const Color(0xFF111114) : Colors.white;
    final muted = ink.withValues(alpha: 0.55);
    final glassFill = isLight
        ? Colors.white.withValues(alpha: 0.82)
        : const Color(0xFF242428).withValues(alpha: 0.88);
    final glassBorder = isLight
        ? Colors.black.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.16);
    const blue = Color(0xFF0A84FF);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isLight
              ? Colors.black.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.14),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'Inicio',
                style: TextStyle(
                  color: ink,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: blue.withValues(alpha: isLight ? 0.14 : 0.22),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isLight ? 'Liquid Light' : 'Liquid Dark',
                  style: const TextStyle(
                    color: blue,
                    fontSize: 8.8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0A84FF), Color(0xFF5E5CE6)],
                  ),
                  border: Border.all(color: glassBorder),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'C',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF0A84FF), Color(0xFF2E9E8C)],
                    ),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Text(
                    'Selección para ti',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9.8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                flex: 2,
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF4C3A74), Color(0xFF1F2740)],
                    ),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Text(
                    'Recientes',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: glassFill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: glassBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFA243C), Color(0xFF591962)],
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Icon(Icons.play_arrow_rounded, size: 14, color: ink),
                const SizedBox(width: 4),
                Icon(Icons.fast_forward_rounded, size: 13, color: muted),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: glassFill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: glassBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: blue.withValues(alpha: isLight ? 0.14 : 0.24),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Icon(Icons.home_rounded, size: 12, color: blue),
                ),
                Icon(Icons.grid_view_rounded, size: 12, color: muted),
                Icon(Icons.sensors_rounded, size: 12, color: muted),
                Icon(Icons.library_music_rounded, size: 12, color: muted),
                Icon(Icons.search_rounded, size: 12, color: muted),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStudioPreview() {
    const emerald = Color(0xFF34D399);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF000000),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text(
                'Studio',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: emerald.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: emerald.withValues(alpha: 0.55)),
                ),
                child: const Text(
                  'STUDIO · OLED',
                  style: TextStyle(
                    color: emerald,
                    fontSize: 8.4,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const Spacer(),
              Icon(
                Icons.high_quality_rounded,
                size: 15,
                color: Colors.white.withValues(alpha: 0.65),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final item in const [
                ('Master', Color(0xFF1F2937)),
                ('HiRes', Color(0xFF113530)),
                ('Mix Hi-Fi', Color(0xFF26262C)),
              ]) ...[
                if (item.$1 != 'Master') const SizedBox(width: 7),
                Expanded(
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      color: item.$2,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      item.$1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF141418),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: const Color(0xFF27272A),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const Icon(
                          Icons.graphic_eq_rounded,
                          size: 11,
                          color: emerald,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Container(
                          height: 4.5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      const Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(8),
                  ),
                  child: LinearProgressIndicator(
                    value: 0.58,
                    minHeight: 2,
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: const [
              Icon(Icons.home_filled, size: 13, color: Colors.white),
              Icon(Icons.explore_outlined, size: 13, color: Colors.white54),
              Icon(Icons.search_rounded, size: 13, color: Colors.white54),
              Icon(Icons.album_outlined, size: 13, color: Colors.white54),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWavePreview() {
    const waveRed = Color(0xFFFF2D55);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1A090D), Color(0xFF030303)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Flexible(
                child: Text(
                  'Inutix Music',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                child: const Text(
                  'Canción | Video',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 8.6,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  'Energía',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Signature Marcado rápido 3×3 row mockup
          Row(
            children: [
              for (final swatch in const [
                Color(0xFF2B5876),
                Color(0xFF7B2846),
                Color(0xFF1F4E3D),
                Color(0xFF5B3A1D),
              ]) ...[
                if (swatch != const Color(0xFF2B5876)) const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: swatch,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    alignment: Alignment.bottomLeft,
                    padding: const EdgeInsets.all(4),
                    child: Container(
                      height: 3.5,
                      width: 28,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF212121),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: waveRed,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Container(
                          height: 4.5,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Icon(
                        Icons.cast_rounded,
                        size: 12,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.play_arrow_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
                LinearProgressIndicator(
                  value: 0.42,
                  minHeight: 1.8,
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: const [
              Icon(Icons.home_filled, size: 13, color: Colors.white),
              Icon(Icons.explore_outlined, size: 13, color: Colors.white54),
              Icon(Icons.search_rounded, size: 13, color: Colors.white54),
              Icon(
                Icons.library_music_outlined,
                size: 13,
                color: Colors.white54,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AppShapeCard extends StatelessWidget {
  const _AppShapeCard({
    required this.style,
    required this.selected,
    required this.accent,
    required this.surface,
    required this.onTap,
  });

  final AppShapeStyle style;
  final bool selected;
  final Color accent;
  final Color surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected ? accent.withValues(alpha: 0.14) : surface,
          border: Border.all(
            color: selected ? accent : Colors.white.withValues(alpha: 0.06),
            width: selected ? 1.5 : 0.8,
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 34,
              height: 24,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(style.artworkRadius),
                border: Border.all(
                  color: selected ? accent : Colors.white70,
                  width: 1.8,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              style.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.6,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShapeChoiceTile extends StatelessWidget {
  const _ShapeChoiceTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.surface,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final Color accent;
  final Color surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected ? accent.withValues(alpha: 0.14) : surface,
          border: Border.all(
            color: selected ? accent : Colors.white.withValues(alpha: 0.06),
            width: selected ? 1.4 : 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: selected ? accent : Colors.white70, size: 19),
                const Spacer(),
                if (selected)
                  Icon(Icons.check_circle_rounded, color: accent, size: 17),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.58),
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

double miniPlayerHeightFor(
  BuildContext context, {
  MiniPlayerMode mode = MiniPlayerMode.standard,
}) {
  final compactMobile = AppPlatform.isMobileTargetPlatform(
    Theme.of(context).platform,
  );
  final baseHeight = compactMobile
      ? 65.0
      : AppPlatform.isDesktop
      ? 98.0
      : 78.0;
  final textScale = MediaQuery.textScalerOf(context).scale(1.0);
  final contentHeight = baseHeight + math.max(0.0, (textScale - 1.0) * 35.0);
  return contentHeight + _miniPlayerMarginFor(context, mode).vertical;
}

EdgeInsets _miniPlayerMarginFor(BuildContext context, MiniPlayerMode mode) {
  if (mode != MiniPlayerMode.capsule) {
    return EdgeInsets.zero;
  }
  final compactMobile = AppPlatform.isMobileTargetPlatform(
    Theme.of(context).platform,
  );
  if (compactMobile) {
    return const EdgeInsets.fromLTRB(8, 5, 8, 8);
  }
  if (AppPlatform.isDesktop) {
    return const EdgeInsets.fromLTRB(14, 8, 14, 10);
  }
  return const EdgeInsets.fromLTRB(12, 6, 12, 8);
}

@visibleForTesting
const miniPlayerSwipeSettleDuration = Duration(milliseconds: 190);

@visibleForTesting
const miniPlayerSwipeDistanceFraction = 0.18;

@visibleForTesting
const miniPlayerSwipeMinimumFlingVelocity = 700.0;

/// The artwork ring is only ~44 px wide: sub-second position changes cannot
/// be seen, but animating each 250 ms update keeps the raster thread busy.
/// Advance it once per second while leaving the full-player seek bars precise.
@visibleForTesting
double miniArtworkRingProgress(Duration position, Duration? duration) {
  final totalMilliseconds = duration?.inMilliseconds ?? 0;
  if (totalMilliseconds <= 0) return 0;
  final wholeSeconds = position.inSeconds.clamp(0, duration!.inSeconds);
  return (wholeSeconds * 1000 / totalMilliseconds).clamp(0.0, 1.0).toDouble();
}

/// Returns `true` only when [snapshot] represents an active or restored track
/// (or a visible playback error) that should display the mini-player.
///
/// Fresh installs (`PlayerStatus.idle`) and explicit stops (`PlayerStatus.stopped`)
/// return `false` so the mini-player remains hidden until the user plays a song
/// or a previously saved session is restored.
bool hasMiniPlayerPlayback(PlayerSnapshot? snapshot) {
  if (snapshot == null) return false;
  final hasTrackIdentity =
      snapshot.trackId?.trim().isNotEmpty == true ||
      snapshot.title?.trim().isNotEmpty == true;
  if (!hasTrackIdentity) {
    return snapshot.errorMessage?.trim().isNotEmpty == true;
  }
  if (snapshot.status == PlayerStatus.idle ||
      snapshot.status == PlayerStatus.stopped) {
    return false;
  }
  return true;
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({
    this.onOpenPlayer,
    this.onOpenLyrics,
    this.mode = MiniPlayerMode.standard,
    this.backgroundMode = MiniPlayerBackgroundMode.artwork,
    this.liquidGlassBackdropGroupKey,
    this.liquidGlassBackdropMotion,
    this.liquidGlassBackdropEnvelopeWidth,
    super.key,
  });

  final VoidCallback? onOpenPlayer;
  final VoidCallback? onOpenLyrics;
  final MiniPlayerMode mode;
  final MiniPlayerBackgroundMode backgroundMode;
  final BackdropKey? liquidGlassBackdropGroupKey;
  final ValueListenable<bool>? liquidGlassBackdropMotion;

  /// Stable horizontal filter extent while the visible capsule morphs.
  /// Unsupported renderers and other background modes keep their native clip.
  final double? liquidGlassBackdropEnvelopeWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presentation = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        final rawError = player.error ?? snapshot?.errorMessage;
        return (
          status: snapshot?.status,
          wantsToPlay: snapshot?.wantsToPlay ?? false,
          title: snapshot?.title,
          artist: snapshot?.artist,
          trackId: snapshot?.trackId,
          sourceUrl: snapshot?.sourceUrl,
          thumbnailUrl: snapshot?.thumbnailUrl,
          volume: snapshot?.volume ?? 1.0,
          shuffleEnabled: snapshot?.shuffleEnabled ?? false,
          repeatMode: snapshot?.repeatMode ?? PlaybackRepeatMode.off,
          hasError:
              player.hasError ||
              snapshot?.status == PlayerStatus.failed ||
              snapshot?.errorMessage?.trim().isNotEmpty == true,
          errorText: rawError,
        );
      }),
    );
    final strings = ref.watch(appStringsProvider);
    final safeErrorText = presentation.errorText == null
        ? null
        : userFacingAudioStreamError(
            presentation.errorText!,
            spanish: strings.language != 'en',
          );
    final artwork = ref.watch(playbackArtworkProvider);
    final artworkSource = artwork.source;
    final artworkFallbackSource = artwork.fallback;
    final artworkAccentColor = artworkSource?.trim().isNotEmpty == true
        ? ref.watch(artworkProgressColorProvider(artworkSource)).value
        : null;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) => ids.contains(presentation.trackId),
      ),
    );
    final theme = Theme.of(context);
    final visualTheme = appVisualThemeFor(context);
    final effectStyle = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.miniPlayerEffectStyle ??
            MiniPlayerEffectStyle.spectrum,
      ),
    );
    final editorialPalette = _editorialMiniPalette(
      rawAccent: artworkAccentColor,
      visualTheme: visualTheme,
    );
    final effectiveAccent = editorialPalette.accentHighlight;
    final compactMobile = AppPlatform.isMobileTargetPlatform(theme.platform);
    final usesDesktopLayout = AppPlatform.isDesktop && !compactMobile;
    final windowsLayout =
        usesDesktopLayout && MediaQuery.sizeOf(context).width >= 360;
    final horizontalPadding = compactMobile
        ? 12.0
        : windowsLayout
        ? 12.0
        : 20.0;
    final artworkSize = compactMobile
        ? 44.0
        : windowsLayout
        ? 64.0
        : 52.0;
    final isPlaying = presentation.status == PlayerStatus.playing;
    final showPauseIcon = presentation.wantsToPlay;
    final playControlSize = compactMobile ? 50.0 : 54.0;
    final playIconSize = compactMobile
        ? showPauseIcon
              ? 37.0
              : 45.0
        : windowsLayout
        ? showPauseIcon
              ? 41.0
              : 45.0
        : 35.0;
    final minimumHeight = miniPlayerHeightFor(context);
    final isDark = theme.brightness == Brightness.dark;
    final liquidLightTextColor = backgroundMode.isLiquidGlass && !isDark
        ? Colors.black
        : null;
    final capsule = mode == MiniPlayerMode.capsule;
    final capsuleMargin = _miniPlayerMarginFor(context, mode);
    final capsuleRadius = compactMobile
        ? 28.0
        : AppPlatform.isDesktop
        ? 40.0
        : 32.0;
    final hasTrack =
        presentation.trackId != null &&
        presentation.status != null &&
        presentation.status != PlayerStatus.idle &&
        presentation.status != PlayerStatus.stopped &&
        presentation.status != PlayerStatus.failed;
    final compactErrorText = compactMobile && presentation.hasError
        ? safeErrorText ?? strings.playbackError
        : null;
    final visualIdentity = playbackVisualIdentity(
      trackId: presentation.trackId,
      sourceUrl: presentation.sourceUrl,
      title: presentation.title,
      artist: presentation.artist,
      thumbnailUrl: artworkSource,
    );
    final visualCache = ref.watch(playbackVisualCacheProvider);
    final remoteSpeakerName = ref.watch(
      inutilPlaybackSyncProvider.select((sync) => sync.activeRemoteSpeakerName),
    );
    final metadata = TrackChangeTransition(
      key: const ValueKey('mini-player-metadata'),
      switcherKey: const ValueKey('mini-player-track-transition'),
      identity: visualIdentity,
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          _MiniArtwork(
            url: hasTrack ? artworkSource : null,
            fallbackUrl: artworkFallbackSource,
            size: artworkSize,
            isFavorite: isFavorite,
            circular: capsule,
            isPlaying: isPlaying,
            accentColor: effectiveAccent,
          ),
          SizedBox(
            width: compactMobile
                ? 8
                : windowsLayout
                ? 10
                : 12,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MarqueeText(
                  key: const ValueKey('mini-player-track-title-marquee'),
                  presentation.title ?? strings.noPlayback,
                  pause: const Duration(milliseconds: 1700),
                  travel: const Duration(milliseconds: 6200),
                  style: TextStyle(
                    fontSize: windowsLayout ? 16 : null,
                    fontWeight: windowsLayout
                        ? FontWeight.w900
                        : FontWeight.w800,
                    color:
                        liquidLightTextColor ??
                        AppColors.playbackTitleFor(context),
                    shadows: isDark
                        ? const [
                            Shadow(color: Color(0xAA000000), blurRadius: 8),
                          ]
                        : null,
                  ),
                ),
                const SizedBox(height: 3),
                if (compactErrorText == null && remoteSpeakerName != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.speaker_group_rounded,
                        size: 13,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          remoteSpeakerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: windowsLayout ? 12.5 : 12,
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    compactErrorText ??
                        presentation.artist ??
                        AppConstants.appName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: windowsLayout ? 13 : null,
                      color: compactErrorText == null
                          ? liquidLightTextColor ??
                                AppColors.contentSubtitleFor(context)
                          : theme.colorScheme.error,
                      shadows: compactErrorText == null && isDark
                          ? const [
                              Shadow(color: Color(0x99000000), blurRadius: 7),
                            ]
                          : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    final primaryControl = SizedBox.square(
      dimension: playControlSize,
      child: IconButton(
        key: const ValueKey('mini-player-primary-control'),
        tooltip: showPauseIcon ? strings.pause : strings.play,
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: AppColors.playbackControlForegroundFor(context),
          disabledBackgroundColor: Colors.transparent,
          disabledForegroundColor: AppColors.playbackControlForegroundFor(
            context,
          ).withValues(alpha: 0.62),
          shape: const CircleBorder(),
        ),
        iconSize: playIconSize,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tight(Size.square(playControlSize)),
        icon: compactMobile
            ? Transform.translate(
                offset: !showPauseIcon ? const Offset(1.0, 0) : Offset.zero,
                child: Icon(
                  showPauseIcon
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  size: showPauseIcon ? 30 : 34,
                  color: liquidLightTextColor ?? Colors.white,
                ),
              )
            : Transform.translate(
                offset: windowsLayout && !showPauseIcon
                    ? const Offset(1, 0)
                    : Offset.zero,
                child: Icon(
                  showPauseIcon
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
        onPressed: () {
          if (compactMobile && !AppPlatform.isFlutterTest) {
            HapticFeedback.lightImpact();
          }
          ref.read(playerControllerProvider.notifier).togglePlayPause();
        },
      ),
    );
    final previousControl = _MiniTransportButton(
      key: const ValueKey('mini-player-previous-control'),
      tooltip: strings.previous,
      icon: Icons.skip_previous_rounded,
      dimension: 48,
      iconSize: compactMobile ? 28 : 30,
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).playPrevious(),
    );
    final nextControl = _MiniTransportButton(
      key: const ValueKey('mini-player-next-control'),
      tooltip: strings.next,
      icon: Icons.skip_next_rounded,
      dimension: 48,
      iconSize: compactMobile ? 28 : 30,
      onPressed: () => ref.read(playerControllerProvider.notifier).playNext(),
    );
    final desktopShuffle = _MiniTransportButton(
      key: const ValueKey('mini-player-shuffle-control'),
      tooltip: presentation.shuffleEnabled
          ? strings.deactivateShuffle
          : strings.activateShuffle,
      icon: Icons.shuffle_rounded,
      iconSize: 26,
      color: presentation.shuffleEnabled
          ? AppColors.downloadAccentFor(context)
          : null,
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).toggleShuffle(),
    );
    final desktopRepeat = _MiniTransportButton(
      key: const ValueKey('mini-player-repeat-control'),
      tooltip: switch (presentation.repeatMode) {
        PlaybackRepeatMode.off => strings.repeatQueue,
        PlaybackRepeatMode.all => strings.repeatOne,
        PlaybackRepeatMode.one => strings.disableRepeat,
      },
      icon: presentation.repeatMode == PlaybackRepeatMode.one
          ? Icons.repeat_one_rounded
          : Icons.repeat_rounded,
      iconSize: 26,
      color: presentation.repeatMode == PlaybackRepeatMode.off
          ? null
          : AppColors.downloadAccentFor(context),
      onPressed: () =>
          ref.read(playerControllerProvider.notifier).cycleRepeatMode(),
    );
    final desktopVolume = _MiniVolumeControl(
      key: const ValueKey('mini-player-volume-control'),
      volume: presentation.volume,
      tooltip: strings.volume,
    );
    final desktopLyrics = _MiniTransportButton(
      key: const ValueKey('mini-player-lyrics-control'),
      tooltip: strings.lyrics,
      icon: Icons.lyrics_rounded,
      customIcon: const PlayerLyricsIcon(),
      onPressed: onOpenLyrics,
    );
    final desktopQueue = _MiniTransportButton(
      key: const ValueKey('mini-player-queue-control'),
      tooltip: strings.playbackQueue,
      icon: Icons.format_list_bulleted_rounded,
      onPressed: () => showDesktopPlaybackQueue(context),
    );
    final desktopConnect = _MiniTransportButton(
      key: const ValueKey('mini-player-connect-control'),
      tooltip: remoteSpeakerName != null
          ? 'Escuchando en $remoteSpeakerName'
          : 'Conectar a un dispositivo',
      icon: Icons.speaker_group_rounded,
      color: remoteSpeakerName != null
          ? Theme.of(context).colorScheme.primary
          : null,
      onPressed: () => InutilConnectSheet.show(context),
    );
    final swipeEnabled =
        compactMobile &&
        presentation.status != null &&
        presentation.status != PlayerStatus.idle &&
        presentation.status != PlayerStatus.stopped &&
        presentation.status != PlayerStatus.failed &&
        (presentation.trackId != null || presentation.sourceUrl != null);

    final miniCardRadius = compactMobile
        ? (appShapeStyleRadius(context))
        : 0.0;
    final miniPlayer = Container(
      key: const ValueKey('mini-player-container'),
      margin: capsule
          ? capsuleMargin
          : compactMobile
          ? const EdgeInsets.fromLTRB(8, 4, 8, 6)
          : EdgeInsets.zero,
      // LiquidGlassSurface already clips its complete child to the same
      // superellipse. Avoid a second anti-aliased clip around that layer.
      clipBehavior: backgroundMode.isLiquidGlass ? Clip.none : Clip.antiAlias,
      decoration: capsule
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(capsuleRadius),
              boxShadow: backgroundMode.isLiquidGlass
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.38 : 0.12,
                        ),
                        blurRadius: compactMobile ? 14 : 10,
                        offset: Offset(0, compactMobile ? 4 : 2),
                      ),
                    ],
            )
          : BoxDecoration(
              borderRadius: compactMobile
                  ? BorderRadius.circular(miniCardRadius)
                  : BorderRadius.zero,
              boxShadow: compactMobile && !backgroundMode.isLiquidGlass
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.32 : 0.10,
                        ),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
      foregroundDecoration: capsule && !backgroundMode.isLiquidGlass
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(capsuleRadius),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.22),
                width: 0.6,
                strokeAlign: BorderSide.strokeAlignInside,
              ),
            )
          : null,
      child: _MiniPlayerBackgroundFrame(
        backgroundMode: backgroundMode,
        borderRadius: capsule
            ? BorderRadius.circular(capsuleRadius)
            : compactMobile
            ? BorderRadius.circular(miniCardRadius)
            : BorderRadius.zero,
        backdropGroupKey: liquidGlassBackdropGroupKey,
        backdropMotion: liquidGlassBackdropMotion,
        backdropEnvelopeWidth: liquidGlassBackdropEnvelopeWidth == null
            ? null
            : liquidGlassBackdropEnvelopeWidth! - capsuleMargin.horizontal,
        child: Material(
          key: const ValueKey('mini-player-frame'),
          color: Colors.transparent,
          child: Stack(
            children: [
              if (backgroundMode == MiniPlayerBackgroundMode.accent &&
                  !compactMobile)
                Positioned.fill(
                  child: _MiniAccentBackground(
                    legacyDesktopKey: usesDesktopLayout,
                  ),
                )
              else if (backgroundMode == MiniPlayerBackgroundMode.artwork &&
                  !compactMobile)
                Positioned.fill(
                  key: const ValueKey('mini-player-artwork-background'),
                  child: TrackChangeTransition(
                    key: const ValueKey(
                      'mini-player-background-transition-state',
                    ),
                    switcherKey: const ValueKey(
                      'mini-player-background-track-transition',
                    ),
                    identity:
                        'mini-background:$visualIdentity\u0000${artworkSource ?? ''}'
                        '\u0000${artworkFallbackSource ?? ''}',
                    duration: const Duration(milliseconds: 520),
                    child: RepaintBoundary(
                      child: _MiniBlurBackground(
                        url: hasTrack ? artworkSource : null,
                        fallbackUrl: artworkFallbackSource,
                      ),
                    ),
                  ),
                ),
              if (backgroundMode == MiniPlayerBackgroundMode.transparent &&
                  !compactMobile)
                const Positioned.fill(child: _MiniGlassBackground()),
              // Keep Liquid Glass truly clean & neutral when the user selects
              // Liquid Glass, and tint solid/artwork modes with the restrained
              // editorial artwork surface color.
              if ((compactMobile && !backgroundMode.isLiquidGlass) ||
                  backgroundMode == MiniPlayerBackgroundMode.artwork)
                Positioned.fill(
                  child: AnimatedContainer(
                    key: const ValueKey('mini-player-background-overlay'),
                    duration: const Duration(milliseconds: 360),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: hasTrack
                            ? isDark
                                  ? [
                                      editorialPalette.surfaceStart.withValues(
                                        alpha: (!capsule && compactMobile)
                                            ? 0.99
                                            : backgroundMode.usesBackdrop
                                            ? 0.92
                                            : (compactMobile ? 0.98 : 0.92),
                                      ),
                                      editorialPalette.surfaceEnd.withValues(
                                        alpha: (!capsule && compactMobile)
                                            ? 0.99
                                            : backgroundMode.usesBackdrop
                                            ? 0.95
                                            : (compactMobile ? 0.98 : 0.95),
                                      ),
                                    ]
                                  : [
                                      Color.lerp(
                                        const Color(0xFFF5F6F8),
                                        effectiveAccent,
                                        0.16,
                                      )!.withValues(
                                        alpha: backgroundMode.usesBackdrop
                                            ? 0.80
                                            : 0.96,
                                      ),
                                      Color.lerp(
                                        const Color(0xFFECEFF3),
                                        effectiveAccent,
                                        0.22,
                                      )!.withValues(
                                        alpha: backgroundMode.usesBackdrop
                                            ? 0.84
                                            : 0.96,
                                      ),
                                    ]
                            : isDark
                            ? [
                                visualTheme.surfaceElevatedDark,
                                visualTheme.surfaceDark,
                              ]
                            : const [
                                Color(0xFFEFEFEF),
                                Color(0xFFE5E5E5),
                              ],
                      ),
                    ),
                  ),
                ),
              if (hasTrack)
                Positioned.fill(
                  child: IgnorePointer(
                    child: _MiniEqualizerBackground(
                      isPlaying: isPlaying,
                      accentColor: effectiveAccent,
                      isDark: isDark,
                      effectStyle: effectStyle,
                      seasonalTheme: ref.watch(activeSeasonalThemeProvider),
                      seasonalCountryCode: ref.watch(
                        effectiveSeasonalCountryCodeProvider,
                      ),
                    ),
                  ),
                ),
              if (compactMobile)
                Positioned(
                  top: 0,
                  left: capsule ? 22 : 10,
                  right: capsule ? 22 : 10,
                  height: 1.0,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('mini-player-specular-top'),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.transparent,
                            Colors.white.withValues(
                              alpha: isDark ? 0.24 : 0.55,
                            ),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (capsule && compactMobile && hasTrack)
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 2,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: isDark
                            ? [
                                BoxShadow(
                                  color: effectiveAccent.withValues(
                                    alpha: 0.42,
                                  ),
                                  blurRadius: 6,
                                ),
                              ]
                            : null,
                      ),
                      child: _MiniProgress(
                        key: const ValueKey('mini-player-capsule-progress'),
                        height: 2.8,
                        rounded: true,
                        accentColorOverride: editorialPalette.progressColor,
                      ),
                    ),
                  ),
                ),
              if (!windowsLayout && !capsule)
                Positioned(
                  left: compactMobile ? 10 : 0,
                  right: compactMobile ? 10 : 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: isDark && compactMobile
                          ? [
                              BoxShadow(
                                color: effectiveAccent.withValues(alpha: 0.36),
                                blurRadius: 5,
                              ),
                            ]
                          : null,
                    ),
                    child: _MiniProgress(
                      key: const ValueKey('mini-player-progress'),
                      height: compactMobile ? 2.8 : 2.2,
                      rounded: true,
                      accentColorOverride: compactMobile
                          ? editorialPalette.progressColor
                          : null,
                    ),
                  ),
                ),
              _MiniPlayerSwipeRegion(
                enabled: swipeEnabled,
                animationsEnabled:
                    !(AppPlatform.isFlutterTest &&
                        MediaQuery.disableAnimationsOf(context)),
                nextSemanticsLabel: strings.next,
                previousSemanticsLabel: strings.previous,
                onNext: () => unawaited(
                  ref.read(playerControllerProvider.notifier).playNext(),
                ),
                onPrevious: () => unawaited(
                  ref.read(playerControllerProvider.notifier).playPrevious(),
                ),
                child: InkWell(
                  onTap: onOpenPlayer,
                  onLongPress: compactMobile
                      ? () {
                          HapticFeedback.mediumImpact();
                          unawaited(showInutixMiniPlayerStudioSheet(context));
                        }
                      : null,
                  splashFactory: backgroundMode.isLiquidGlass
                      ? NoSplash.splashFactory
                      : null,
                  overlayColor: backgroundMode.isLiquidGlass
                      ? const WidgetStatePropertyAll<Color>(Colors.transparent)
                      : null,
                  child: ConstrainedBox(
                    key: const ValueKey('mini-player-surface'),
                    constraints: BoxConstraints(minHeight: minimumHeight),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: horizontalPadding,
                        vertical: windowsLayout ? 1 : 4,
                      ),
                      child: windowsLayout
                          ? Column(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      Expanded(flex: 3, child: metadata),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        flex: 4,
                                        child: Center(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 6,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    desktopShuffle,
                                                    previousControl,
                                                    primaryControl,
                                                    nextControl,
                                                    desktopRepeat,
                                                  ],
                                                ),
                                                const SizedBox(height: 0),
                                                if (!capsule)
                                                  Align(
                                                    alignment: Alignment.center,
                                                    child: ConstrainedBox(
                                                      constraints:
                                                          const BoxConstraints(
                                                            maxWidth: 480,
                                                          ),
                                                      child: SizedBox(
                                                        width: double.infinity,
                                                        child: _MiniProgress(
                                                          interactive: true,
                                                          textColor:
                                                              liquidLightTextColor,
                                                          key: ValueKey(
                                                            'mini-player-progress',
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        flex: 3,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: 8,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.end,
                                            children: [
                                              if (presentation.hasError)
                                                Flexible(
                                                  child: Text(
                                                    safeErrorText ??
                                                        strings.playbackError,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.right,
                                                    style: TextStyle(
                                                      color: theme
                                                          .colorScheme
                                                          .error,
                                                    ),
                                                  ),
                                                ),
                                              if (presentation.hasError)
                                                const SizedBox(width: 12),
                                              desktopLyrics,
                                              const SizedBox(width: 4),
                                              desktopQueue,
                                              const SizedBox(width: 4),
                                              desktopConnect,
                                              const SizedBox(width: 4),
                                              Flexible(child: desktopVolume),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                if (compactMobile) {
                                  final showPosition =
                                      constraints.maxWidth >= 280;
                                  return Row(
                                    children: [
                                      Expanded(child: metadata),
                                      if (showPosition)
                                        SizedBox(
                                          width: 42,
                                          child: _MiniPositionText(
                                            color: liquidLightTextColor,
                                          ),
                                        ),
                                      primaryControl,
                                    ],
                                  );
                                }

                                return Row(
                                  children: [
                                    Expanded(child: metadata),
                                    if (presentation.hasError)
                                      Flexible(
                                        child: Text(
                                          safeErrorText ??
                                              strings.playbackError,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: theme.colorScheme.error,
                                          ),
                                        ),
                                      ),
                                    const SizedBox(width: 14),
                                    SizedBox(
                                      width: 54,
                                      child: _MiniPositionText(
                                        color: liquidLightTextColor,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    primaryControl,
                                  ],
                                );
                              },
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return PlaybackArtworkCacheScope(
      revision: visualCache.revision,
      // Reuse only files finished in the full player. Mini-player never starts
      // a full-size artwork or Canvas download of its own.
      tracksSource: (source) => visualCache.coverPathFor(source) != null,
      localPathFor: visualCache.coverPathFor,
      child: miniPlayer,
    );
  }
}

class _MiniPlayerSwipeRegion extends StatefulWidget {
  const _MiniPlayerSwipeRegion({
    required this.enabled,
    required this.animationsEnabled,
    required this.nextSemanticsLabel,
    required this.previousSemanticsLabel,
    required this.onNext,
    required this.onPrevious,
    required this.child,
  });

  final bool enabled;
  final bool animationsEnabled;
  final String nextSemanticsLabel;
  final String previousSemanticsLabel;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final Widget child;

  @override
  State<_MiniPlayerSwipeRegion> createState() => _MiniPlayerSwipeRegionState();
}

class _MiniPlayerSwipeRegionState extends State<_MiniPlayerSwipeRegion> {
  static const _minimumCommitDistance = 52.0;
  static const _maximumCommitDistance = 76.0;
  static const _minimumFlingDistance = 20.0;
  static const _dragResistance = 0.30;
  static const _maximumVisualOffset = 34.0;

  double _dragDistance = 0;
  double _visualOffset = 0;
  bool _dragging = false;
  bool _crossedThresholdHaptic = false;

  @override
  void didUpdateWidget(_MiniPlayerSwipeRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _dragDistance = 0;
      _visualOffset = 0;
      _dragging = false;
      _crossedThresholdHaptic = false;
    }
  }

  void _handleDragStart(DragStartDetails details) {
    setState(() {
      _dragDistance = 0;
      _visualOffset = 0;
      _dragging = true;
      _crossedThresholdHaptic = false;
    });
  }

  void _handleDragUpdate(DragUpdateDetails details, double width) {
    final delta = details.primaryDelta ?? 0;
    if (delta == 0) {
      return;
    }
    _dragDistance += delta;
    final commitDistance = math.min(
      _maximumCommitDistance,
      math.max(_minimumCommitDistance, width * miniPlayerSwipeDistanceFraction),
    );
    if (!_crossedThresholdHaptic && _dragDistance.abs() >= commitDistance) {
      _crossedThresholdHaptic = true;
      HapticFeedback.selectionClick();
    } else if (_crossedThresholdHaptic &&
        _dragDistance.abs() < commitDistance * 0.75) {
      _crossedThresholdHaptic = false;
    }
    if (!widget.animationsEnabled) {
      return;
    }
    final maximumOffset = math.min(_maximumVisualOffset, width * 0.1);
    final resistedOffset = _dragDistance * _dragResistance;
    setState(() {
      _visualOffset = resistedOffset
          .clamp(-maximumOffset, maximumOffset)
          .toDouble();
    });
  }

  void _handleDragEnd(DragEndDetails details, double width) {
    final velocity = details.primaryVelocity ?? 0;
    final commitDistance = math.min(
      _maximumCommitDistance,
      math.max(_minimumCommitDistance, width * miniPlayerSwipeDistanceFraction),
    );
    final crossedDistance = _dragDistance.abs() >= commitDistance;
    final isFling =
        _dragDistance.abs() >= _minimumFlingDistance &&
        velocity.abs() >= miniPlayerSwipeMinimumFlingVelocity &&
        velocity.sign == _dragDistance.sign;
    final direction = crossedDistance
        ? _dragDistance.sign
        : isFling
        ? velocity.sign
        : 0;

    _settle();
    if (direction < 0) {
      widget.onNext();
    } else if (direction > 0) {
      widget.onPrevious();
    }
  }

  void _settle() {
    setState(() {
      _dragDistance = 0;
      _visualOffset = 0;
      _dragging = false;
      _crossedThresholdHaptic = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final maxVisual = math.min(_maximumVisualOffset, width * 0.1);
        final swipeFraction = maxVisual > 0
            ? (_visualOffset.abs() / maxVisual).clamp(0.0, 1.0)
            : 0.0;
        final showingNextHint = _dragging && _visualOffset < -4;
        final showingPrevHint = _dragging && _visualOffset > 4;
        return Semantics(
          customSemanticsActions: {
            CustomSemanticsAction(label: widget.nextSemanticsLabel):
                widget.onNext,
            CustomSemanticsAction(label: widget.previousSemanticsLabel):
                widget.onPrevious,
          },
          child: GestureDetector(
            key: const ValueKey('mini-player-swipe-region'),
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: _handleDragStart,
            onHorizontalDragUpdate: (details) =>
                _handleDragUpdate(details, width),
            onHorizontalDragEnd: (details) => _handleDragEnd(details, width),
            onHorizontalDragCancel: _settle,
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                AnimatedContainer(
                  key: const ValueKey('mini-player-swipe-motion'),
                  duration: _dragging || !widget.animationsEnabled
                      ? Duration.zero
                      : miniPlayerSwipeSettleDuration,
                  curve: Curves.easeOutCubic,
                  transform: Matrix4.translationValues(_visualOffset, 0, 0),
                  child: widget.child,
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: Align(
                      alignment: showingNextHint
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Opacity(
                          opacity: (showingNextHint || showingPrevHint)
                              ? (0.25 + swipeFraction * 0.75).clamp(0.0, 1.0)
                              : 0.0,
                          child: Transform.scale(
                            scale: 0.85 + swipeFraction * 0.25,
                            child: Icon(
                              showingNextHint
                                  ? Icons.skip_next_rounded
                                  : Icons.skip_previous_rounded,
                              size: 22,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MiniPlayerBackgroundFrame extends StatelessWidget {
  const _MiniPlayerBackgroundFrame({
    required this.backgroundMode,
    required this.borderRadius,
    required this.backdropGroupKey,
    required this.backdropMotion,
    this.backdropEnvelopeWidth,
    required this.child,
  });

  final MiniPlayerBackgroundMode backgroundMode;
  final BorderRadius borderRadius;
  final BackdropKey? backdropGroupKey;
  final ValueListenable<bool>? backdropMotion;
  final double? backdropEnvelopeWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!backgroundMode.isLiquidGlass) {
      return child;
    }
    Widget glass(bool moving, Widget child, {Rect? envelope}) =>
        LiquidGlassSurface(
          key: const ValueKey('mini-player-liquid-glass-background'),
          borderRadius: borderRadius,
          blurSigma: 8,
          intensity: LiquidGlassSurface.chromeIntensity,
          materialOpacity: LiquidGlassSurface.chromeOpacity,
          backdropGroupKey: backdropGroupKey,
          backdropMotion: moving,
          backdropEnvelope: envelope,
          shadowClipInsets: envelope == null
              ? null
              : _miniPlayerMarginFor(context, MiniPlayerMode.capsule),
          child: child,
        );
    Widget buildGlass({Rect? envelope}) {
      final motion = backdropMotion;
      if (motion == null) return glass(false, child, envelope: envelope);
      return ValueListenableBuilder<bool>(
        valueListenable: motion,
        builder: (context, moving, child) =>
            glass(moving, child!, envelope: envelope),
        child: child,
      );
    }

    final envelopeWidth = backdropEnvelopeWidth;
    if (envelopeWidth == null) return buildGlass();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.biggest.isFinite ||
            envelopeWidth < constraints.maxWidth) {
          return buildGlass();
        }
        return SizedBox.fromSize(
          size: constraints.biggest,
          child: buildGlass(
            envelope: Rect.fromLTWH(
              (constraints.maxWidth - envelopeWidth) / 2,
              0,
              envelopeWidth,
              constraints.maxHeight,
            ),
          ),
        );
      },
    );
  }
}

class _MiniTransportButton extends StatelessWidget {
  const _MiniTransportButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.dimension = 48,
    this.iconSize,
    this.color,
    this.customIcon,
    super.key,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final double dimension;
  final double? iconSize;
  final Color? color;
  final Widget? customIcon;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: dimension,
      child: IconButton(
        tooltip: tooltip,
        icon: customIcon ?? Icon(icon),
        color: color ?? AppColors.playbackControlForegroundFor(context),
        iconSize: iconSize,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: dimension,
          height: dimension,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

class _MiniVolumeControl extends ConsumerWidget {
  const _MiniVolumeControl({
    required this.volume,
    required this.tooltip,
    super.key,
  });

  final double volume;
  final String tooltip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = AppColors.downloadAccentFor(context);
    final inactive = AppColors.menuInactiveSliderFor(context);
    final normalizedVolume = volume.clamp(0.0, 1.0).toDouble();
    final increasedVolume = (normalizedVolume + 0.05)
        .clamp(0.0, 1.0)
        .toDouble();
    final decreasedVolume = (normalizedVolume - 0.05)
        .clamp(0.0, 1.0)
        .toDouble();

    void setVolume(double value) =>
        unawaited(ref.read(playerControllerProvider.notifier).setVolume(value));

    String percentage(double value) => '${(value * 100).round()}%';

    return Semantics(
      container: true,
      slider: true,
      label: tooltip,
      value: percentage(normalizedVolume),
      increasedValue: percentage(increasedVolume),
      decreasedValue: percentage(decreasedVolume),
      onIncrease: normalizedVolume < 1
          ? () => setVolume(increasedVolume)
          : null,
      onDecrease: normalizedVolume > 0
          ? () => setVolume(decreasedVolume)
          : null,
      child: ExcludeSemantics(
        child: SizedBox(
          width: 152,
          height: 44,
          child: Row(
            children: [
              Icon(
                _miniVolumeIcon(normalizedVolume),
                size: 22 * appVolumeIconScale,
                color: AppColors.playbackControlForegroundFor(context),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _MiniSliderControl(
                  key: const ValueKey('mini-player-volume-slider'),
                  value: normalizedVolume,
                  activeColor: accent,
                  inactiveColor: inactive,
                  onChanged: setVolume,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniSliderControl extends StatefulWidget {
  const _MiniSliderControl({
    required this.value,
    required this.activeColor,
    required this.inactiveColor,
    required this.onChanged,
    this.onChangeEnd,
    this.trackHeight = 3,
    this.keyboardStep = 0.05,
    super.key,
  });

  final double value;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double trackHeight;
  final double keyboardStep;

  @override
  State<_MiniSliderControl> createState() => _MiniSliderControlState();
}

class _MiniSliderControlState extends State<_MiniSliderControl> {
  static const double _thumbDiameter = 14;

  double? _lastInteractionValue;

  @override
  Widget build(BuildContext context) {
    final normalizedValue = widget.value.clamp(0.0, 1.0).toDouble();
    final enabled = widget.onChanged != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final thumbRadius = _thumbDiameter / 2;
        final usableWidth = math.max(1.0, width - _thumbDiameter).toDouble();
        final thumbLeft = usableWidth * normalizedValue;
        final trackTop = (height - widget.trackHeight) / 2;
        final thumbTop = (height - _thumbDiameter) / 2;

        void updateFromPosition(double dx) {
          if (!enabled) {
            return;
          }
          final value = ((dx - thumbRadius) / usableWidth)
              .clamp(0.0, 1.0)
              .toDouble();
          _lastInteractionValue = value;
          widget.onChanged!(value);
        }

        void finishInteraction() {
          if (!enabled) {
            return;
          }
          final value = _lastInteractionValue ?? normalizedValue;
          _lastInteractionValue = null;
          widget.onChangeEnd?.call(value);
        }

        KeyEventResult handleKeyEvent(FocusNode node, KeyEvent event) {
          if (!enabled) {
            return KeyEventResult.ignored;
          }
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          double? nextValue;
          if (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowDown) {
            nextValue = (normalizedValue - widget.keyboardStep)
                .clamp(0.0, 1.0)
                .toDouble();
          } else if (key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.arrowUp) {
            nextValue = (normalizedValue + widget.keyboardStep)
                .clamp(0.0, 1.0)
                .toDouble();
          }
          if (nextValue != null) {
            widget.onChanged!(nextValue);
            widget.onChangeEnd?.call(nextValue);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }

        return Focus(
          canRequestFocus: enabled,
          onKeyEvent: handleKeyEvent,
          child: Builder(
            builder: (focusContext) => MouseRegion(
              cursor: enabled
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: enabled
                    ? (details) {
                        Focus.of(focusContext).requestFocus();
                        updateFromPosition(details.localPosition.dx);
                      }
                    : null,
                onTapUp: enabled ? (_) => finishInteraction() : null,
                onTapCancel: enabled
                    ? () => _lastInteractionValue = null
                    : null,
                onHorizontalDragStart: enabled
                    ? (details) {
                        Focus.of(focusContext).requestFocus();
                        updateFromPosition(details.localPosition.dx);
                      }
                    : null,
                onHorizontalDragUpdate: enabled
                    ? (details) => updateFromPosition(details.localPosition.dx)
                    : null,
                onHorizontalDragEnd: enabled
                    ? (_) => finishInteraction()
                    : null,
                onHorizontalDragCancel: enabled
                    ? () => _lastInteractionValue = null
                    : null,
                child: Stack(
                  children: [
                    Positioned(
                      left: thumbRadius,
                      right: thumbRadius,
                      top: trackTop,
                      height: widget.trackHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.inactiveColor,
                          borderRadius: BorderRadius.circular(
                            widget.trackHeight / 2,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: thumbRadius,
                      top: trackTop,
                      width: usableWidth * normalizedValue,
                      height: widget.trackHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.activeColor,
                          borderRadius: BorderRadius.circular(
                            widget.trackHeight / 2,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: thumbLeft,
                      top: thumbTop,
                      width: _thumbDiameter,
                      height: _thumbDiameter,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.activeColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

IconData _miniVolumeIcon(double volume) {
  if (volume <= 0) {
    return Icons.volume_off_rounded;
  }
  if (volume < 0.5) {
    return Icons.volume_down_rounded;
  }
  return Icons.volume_up_rounded;
}

class _MiniEqualizerBackground extends StatefulWidget {
  const _MiniEqualizerBackground({
    required this.isPlaying,
    required this.accentColor,
    required this.isDark,
    this.effectStyle = MiniPlayerEffectStyle.spectrum,
    this.seasonalTheme = ActiveSeasonalTheme.none,
    this.seasonalCountryCode,
  });

  final bool isPlaying;
  final Color accentColor;
  final bool isDark;
  final MiniPlayerEffectStyle effectStyle;
  final ActiveSeasonalTheme seasonalTheme;
  final String? seasonalCountryCode;

  @override
  State<_MiniEqualizerBackground> createState() =>
      _MiniEqualizerBackgroundState();
}

class _MiniEqualizerBackgroundState extends State<_MiniEqualizerBackground>
    with TickerProviderStateMixin {
  // Continuous unbounded phase clock throttled to ~60 fps so high-refresh
  // displays do not rebuild gradient shaders every vsync, and animations NEVER
  // wrap from 1.0 -> 0.0 or snap/reset mid-loop.
  final _vsync = FrameRateTickerProvider();
  final ValueNotifier<double> _elapsedSeconds = ValueNotifier<double>(0.0);
  late final Ticker _phaseTicker;
  Duration? _lastTickElapsed;
  late final AnimationController _energyController;

  AnimationBehavior get _behavior => AppPlatform.isFlutterTest
      ? AnimationBehavior.normal
      : AnimationBehavior.preserve;

  bool get _hasContinuousAmbient =>
      widget.effectStyle == MiniPlayerEffectStyle.snowfall ||
      (widget.effectStyle != MiniPlayerEffectStyle.minimal &&
          widget.seasonalTheme != ActiveSeasonalTheme.none);

  @override
  void initState() {
    super.initState();
    _phaseTicker = _vsync.createTicker(_onPhaseTick);
    _energyController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: widget.isPlaying ? 1.0 : 0.0,
      animationBehavior: _behavior,
    );
    if ((widget.isPlaying || _hasContinuousAmbient) &&
        !AppPlatform.isFlutterTest) {
      _startTicker();
    }
  }

  void _startTicker() {
    if (_phaseTicker.isActive) return;
    _lastTickElapsed = null;
    _phaseTicker.start();
  }

  void _stopTicker() {
    if (!_phaseTicker.isActive) return;
    _phaseTicker.stop();
    _lastTickElapsed = null;
  }

  void _onPhaseTick(Duration elapsed) {
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    if (prev == null) return;
    final dt = ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.0, 0.05);
    if (dt <= 0) return;
    // Advance smoothly without wrapping (periodic seam = impossible).
    _elapsedSeconds.value += dt;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
  }

  @override
  void didUpdateWidget(covariant _MiniEqualizerBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        if (!AppPlatform.isFlutterTest) {
          _startTicker();
        }
        _energyController.forward();
      } else {
        _energyController.reverse().whenComplete(() {
          if (mounted && !widget.isPlaying && !_hasContinuousAmbient) {
            _stopTicker();
          }
        });
      }
    } else if (_hasContinuousAmbient && !AppPlatform.isFlutterTest) {
      _startTicker();
    } else if (!widget.isPlaying && !_hasContinuousAmbient) {
      _stopTicker();
    }
  }

  @override
  void dispose() {
    _phaseTicker.dispose();
    _elapsedSeconds.dispose();
    _energyController.dispose();
    _vsync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.effectStyle == MiniPlayerEffectStyle.minimal) {
      return const SizedBox.shrink();
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([_elapsedSeconds, _energyController]),
        builder: (context, _) => CustomPaint(
          painter: _MiniEqualizerPainter(
            elapsedSeconds: _elapsedSeconds.value,
            energy: Curves.easeOutCubic.transform(_energyController.value),
            accentColor: widget.accentColor,
            isDark: widget.isDark,
            effectStyle: widget.effectStyle,
            seasonalTheme: widget.seasonalTheme,
            seasonalCountryCode: widget.seasonalCountryCode,
          ),
        ),
      ),
    );
  }
}

double appShapeStyleRadius(BuildContext context) {
  final style =
      Theme.of(context).extension<AppShapeTheme>()?.style ??
      AppShapeStyle.editorial;
  return switch (style) {
    AppShapeStyle.editorial => 10.0,
    AppShapeStyle.organic => 18.0,
    AppShapeStyle.studio => 6.0,
  };
}

class _MiniEqualizerPainter extends CustomPainter {
  _MiniEqualizerPainter({
    required this.elapsedSeconds,
    required this.energy,
    required this.accentColor,
    required this.isDark,
    required this.effectStyle,
    this.seasonalTheme = ActiveSeasonalTheme.none,
    this.seasonalCountryCode,
  });

  final double elapsedSeconds;
  final double energy;
  final Color accentColor;
  final bool isDark;
  final MiniPlayerEffectStyle effectStyle;
  final ActiveSeasonalTheme seasonalTheme;
  final String? seasonalCountryCode;

  static const int _barCount = 26;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    if (effectStyle == MiniPlayerEffectStyle.snowfall) {
      paintSeasonalParticles(
        canvas: canvas,
        size: size,
        theme: ActiveSeasonalTheme.christmas,
        elapsedSeconds: elapsedSeconds,
        particleCount: 22,
        opacityScale: (0.76 + 0.24 * energy) * (isDark ? 1.0 : 0.72),
        drawTopFrostRim: true,
        compactStrip: true,
      );
      return;
    }

    _paintBaseEffect(canvas, size);

    if (seasonalTheme != ActiveSeasonalTheme.none) {
      paintSeasonalParticles(
        canvas: canvas,
        size: size,
        theme: seasonalTheme,
        elapsedSeconds: elapsedSeconds,
        particleCount: 12,
        countryCode: seasonalCountryCode,
        opacityScale: (0.48 + 0.14 * energy) * (isDark ? 1.0 : 0.70),
        drawTopFrostRim: seasonalTheme == ActiveSeasonalTheme.christmas,
        compactStrip: true,
      );
    }
  }

  void _paintBaseEffect(Canvas canvas, Size size) {
    // Continuous unbounded radian clock (never resets, zero loop seam).
    final t = elapsedSeconds * 2.25;
    final softLight = Color.alphaBlend(
      Colors.white.withValues(alpha: isDark ? 0.45 : 0.25),
      accentColor,
    );

    if (effectStyle == MiniPlayerEffectStyle.aurora) {
      final orb1X = size.width * (0.30 + 0.20 * math.sin(t * 0.42));
      final orb1Y = size.height * (0.52 + 0.16 * math.cos(t * 0.31));
      final orb2X = size.width * (0.74 + 0.16 * math.cos(t * 0.35));
      final orb2Y = size.height * (0.38 + 0.18 * math.sin(t * 0.27));
      final orbRadius = size.width * 0.48;
      final alpha1 = ((isDark ? 0.25 : 0.15) * (0.55 + 0.45 * energy)).clamp(
        0.0,
        0.36,
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              softLight.withValues(alpha: alpha1),
              softLight.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(orb1X, orb1Y),
              radius: orbRadius,
            ),
          ),
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              accentColor.withValues(alpha: alpha1 * 0.78),
              accentColor.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(orb2X, orb2Y),
              radius: orbRadius * 0.88,
            ),
          ),
      );
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.pulseOrbs) {
      _paintVinylPulse(canvas, size, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.neonWave) {
      _paintAcousticWaves(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.liquidSilk) {
      _paintLiquidSilk(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.prismGlow) {
      _paintPrismGlow(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.starlight) {
      _paintStarlight(canvas, size, t, softLight);
      return;
    }

    if (effectStyle == MiniPlayerEffectStyle.heartbeat) {
      _paintStudioTrace(canvas, size, t, softLight);
      return;
    }

    // Default: MiniPlayerEffectStyle.spectrum — ultra-light single-shader bars
    const barWidth = 2.6;
    const horizontalInset = 14.0;
    final usableWidth = math.max(1.0, size.width - horizontalInset * 2);
    final totalSpacing = usableWidth - (_barCount * barWidth);
    final gap = (totalSpacing / (_barCount - 1)).clamp(2.0, 18.0);

    // One shared vertical shader for all 26 bars (zero per-bar shader allocation)
    final barPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          softLight.withValues(
            alpha: (isDark ? 0.34 : 0.24) * (0.30 + 0.70 * energy),
          ),
          softLight.withValues(alpha: 0.04),
        ],
      ).createShader(Offset.zero & size);

    for (var i = 0; i < _barCount; i++) {
      final frac = i / (_barCount - 1);
      final x = horizontalInset + i * (barWidth + gap);
      final wave1 = 0.5 + 0.5 * math.sin(t * 2.15 + i * 0.44);
      final wave2 = 0.5 + 0.5 * math.cos(t * 1.47 - i * 0.31);
      final envelope = 0.28 + 0.72 * math.sin(frac * math.pi);
      final activeHeight = (0.12 + (0.42 * wave1 + 0.28 * wave2) * envelope)
          .clamp(0.08, 0.68);
      final restingHeight = 0.05 + 0.025 * math.sin(frac * math.pi * 2.0);
      final normalizedHeight = lerpDouble(restingHeight, activeHeight, energy)!;
      final barHeight = size.height * normalizedHeight;
      final y = size.height - barHeight - 3.5;

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barWidth, barHeight),
          const Radius.circular(barWidth / 2),
        ),
        barPaint,
      );
    }
  }

  void _paintAcousticWaves(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    const steps = 28;
    for (var layer = 0; layer < 2; layer++) {
      final path = Path();
      final fillPath = Path()..moveTo(0, size.height);
      final speed = layer == 0 ? 1.55 : -2.05;
      final freq = layer == 0 ? 2.6 : 3.8;
      final baseAmp = (layer == 0 ? 0.22 : 0.15) * (0.22 + 0.78 * energy);
      for (var s = 0; s <= steps; s++) {
        final frac = s / steps;
        final x = frac * size.width;
        final env = math.sin(frac * math.pi);
        final yOffset =
            math.sin(t * speed + frac * math.pi * freq + layer * 1.2) *
            baseAmp *
            env;
        final y = size.height * (0.68 + yOffset);
        if (s == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        fillPath.lineTo(x, y);
      }
      fillPath
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              softLight.withValues(
                alpha: (layer == 0 ? 0.16 : 0.12) * (0.3 + 0.7 * energy),
              ),
              Colors.transparent,
            ],
          ).createShader(Offset.zero & size),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 1 ? 1.3 : 1.0
          ..color = softLight.withValues(
            alpha: (layer == 1 ? 0.38 : 0.24) * (0.3 + 0.7 * energy),
          ),
      );
    }
  }

  void _paintVinylPulse(
    Canvas canvas,
    Size size,
    Color softLight,
  ) {
    final artCenter = Offset(34.0, size.height / 2);
    for (var ring = 0; ring < 3; ring++) {
      final phase = (elapsedSeconds * 0.34 + ring / 3.0) % 1.0;
      final radius = 20.0 + Curves.easeOut.transform(phase) * 66.0;
      // Smooth bell-curve alpha so rings fade IN gently at origin and dissolve
      // smoothly at max radius with zero sudden pop-in or snap.
      final smoothEnvelope = math.sin(phase * math.pi);
      final alpha = (smoothEnvelope * 0.28 * (0.25 + 0.75 * energy)).clamp(
        0.0,
        0.32,
      );
      canvas.drawCircle(
        artCenter,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..color = softLight.withValues(alpha: alpha),
      );
    }
  }

  /// Luxury 3-layer iridescent liquid silk ribbons (Apple VisionOS style),
  /// strictly continuous via unbounded radian clock [t].
  void _paintLiquidSilk(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    final hsl = HSLColor.fromColor(accentColor);
    final warmShift = hsl
        .withHue((hsl.hue + 28.0) % 360.0)
        .withSaturation((hsl.saturation * 0.92).clamp(0.25, 0.95))
        .withLightness((hsl.lightness + 0.14).clamp(0.35, 0.85))
        .toColor();
    final coolShift = hsl
        .withHue((hsl.hue + 325.0) % 360.0)
        .withSaturation((hsl.saturation * 0.88).clamp(0.25, 0.95))
        .withLightness((hsl.lightness + 0.10).clamp(0.35, 0.82))
        .toColor();
    final ribbonColors = [accentColor, warmShift, coolShift];
    const steps = 32;
    final motion = 0.25 + 0.75 * energy;

    for (var layer = 0; layer < 3; layer++) {
      final topPath = Path();
      final fillPath = Path()..moveTo(0, size.height);
      final speed = layer == 0
          ? 0.62
          : (layer == 1 ? -0.48 : 0.36);
      final baseY = size.height * (0.50 + layer * 0.14);
      final amp = size.height * (0.22 - layer * 0.03) * motion;

      for (var s = 0; s <= steps; s++) {
        final u = s / steps;
        final x = u * size.width;
        final waveA = math.sin(u * math.pi * (1.8 + layer * 0.45) + t * speed + layer * 1.4);
        final waveB = math.cos(u * math.pi * (3.1 - layer * 0.35) - t * speed * 0.72);
        final y = baseY + (0.64 * waveA + 0.36 * waveB) * amp;
        if (s == 0) {
          topPath.moveTo(x, y);
        } else {
          topPath.lineTo(x, y);
        }
        fillPath.lineTo(x, y);
      }
      fillPath
        ..lineTo(size.width, size.height)
        ..close();

      final col = ribbonColors[layer];
      final fillAlpha = ((isDark ? 0.22 : 0.14) - layer * 0.03) * motion;
      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              col.withValues(alpha: fillAlpha.clamp(0.04, 0.28)),
              col.withValues(alpha: 0.0),
            ],
          ).createShader(Offset.zero & size),
      );
      // Specular silk crest highlight
      canvas.drawPath(
        topPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 0 ? 1.5 : 1.0
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              softLight.withValues(
                alpha: ((layer == 0 ? 0.52 : 0.28) * motion).clamp(0.0, 0.60),
              ),
              col.withValues(alpha: (0.34 * motion).clamp(0.0, 0.45)),
              Colors.transparent,
            ],
            stops: const [0.0, 0.32, 0.68, 1.0],
          ).createShader(Offset.zero & size),
      );
    }
  }

  /// Luxury optical prism refraction sweeping smoothly across glass + top
  /// specular hairline shimmer (Apple Titanium / Dynamic Island feel).
  void _paintPrismGlow(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    final hsl = HSLColor.fromColor(accentColor);
    final prismA = hsl
        .withHue((hsl.hue + 42.0) % 360.0)
        .withLightness((hsl.lightness + 0.18).clamp(0.45, 0.88))
        .toColor();
    final prismB = hsl
        .withHue((hsl.hue + 312.0) % 360.0)
        .withLightness((hsl.lightness + 0.14).clamp(0.42, 0.85))
        .toColor();
    final motion = 0.30 + 0.70 * energy;

    // 3 overlapping continuous chromatic caustic pools
    final p1x = size.width * (0.24 + 0.28 * math.sin(t * 0.34));
    final p2x = size.width * (0.56 + 0.26 * math.cos(t * 0.27 + 0.8));
    final p3x = size.width * (0.80 + 0.22 * math.sin(t * 0.31 + 2.1));
    final r = size.width * 0.42;

    void drawPool(Offset center, Color color, double alpha, double radius) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: alpha.clamp(0.0, 0.34)),
              color.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    final baseAlpha = (isDark ? 0.22 : 0.14) * motion;
    drawPool(Offset(p1x, size.height * 0.28), prismA, baseAlpha, r);
    drawPool(Offset(p2x, size.height * 0.64), softLight, baseAlpha * 0.88, r * 0.9);
    drawPool(Offset(p3x, size.height * 0.36), prismB, baseAlpha * 0.92, r * 0.95);

    // Continuous diagonal glass shimmer sweeping endlessly left -> right
    final beamCenter = ((elapsedSeconds * 0.22) % 1.6) - 0.3;
    final bx = beamCenter * size.width;
    final beamW = size.width * 0.26;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.transparent,
            Colors.white.withValues(alpha: (isDark ? 0.11 : 0.16) * motion),
            softLight.withValues(alpha: (isDark ? 0.14 : 0.12) * motion),
            Colors.transparent,
          ],
          stops: const [0.0, 0.42, 0.58, 1.0],
        ).createShader(Rect.fromLTWH(bx - beamW * 0.5, 0, beamW, size.height)),
    );

    // Top-edge optical prism hairline glow
    final edgeX = size.width * (0.5 + 0.38 * math.sin(t * 0.44));
    canvas.drawLine(
      const Offset(10, 0.9),
      Offset(size.width - 10, 0.9),
      Paint()
        ..strokeWidth = 1.4
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.65 * motion),
            prismA.withValues(alpha: 0.40 * motion),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(edgeX, 0.9), radius: size.width * 0.32),
        ),
    );
  }

  /// Luxury OLED Starlight / Spatial Bokeh constellation with 2 depth planes
  /// drifting seamlessly without wrap jumps.
  void _paintStarlight(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    final motion = 0.28 + 0.72 * energy;

    // Subtle deep nebula glow underneath the particles
    final nebX = size.width * (0.50 + 0.24 * math.sin(t * 0.24));
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accentColor.withValues(alpha: (isDark ? 0.20 : 0.11) * motion),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(
            center: Offset(nebX, size.height * 0.50),
            radius: size.width * 0.52,
          ),
        ),
    );

    // 20 deterministic starlight particles in 2 parallax depth layers
    const count = 20;
    for (var i = 0; i < count; i++) {
      final farPlane = i.isEven;
      final speed = farPlane ? 0.032 : 0.058;
      final seedX = ((i * 37 + 13) % 100) / 100.0;
      final seedY = ((i * 53 + 29) % 86 + 7) / 100.0;
      final u = (seedX + elapsedSeconds * speed) % 1.0;
      // Smooth edge fade so particles enter and exit invisibly at left/right edges
      final edgeFade = math.sin(u * math.pi);
      final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * (1.2 + (i % 5) * 0.35) + i * 1.7));
      final alpha = (edgeFade * twinkle * (farPlane ? 0.55 : 0.85) * motion)
          .clamp(0.0, 0.92);
      if (alpha <= 0.01) continue;

      final x = u * size.width;
      final y = size.height * seedY + math.sin(t * 0.65 + i) * (farPlane ? 2.2 : 3.8);
      final radius = farPlane ? 1.15 : (1.55 + (i % 3) * 0.45);
      final col = i % 3 == 0 ? Colors.white : softLight;

      // Soft bokeh halo on foreground particles
      if (!farPlane) {
        canvas.drawCircle(
          Offset(x, y),
          radius * 3.4,
          Paint()..color = col.withValues(alpha: alpha * 0.20),
        );
      }
      canvas.drawCircle(
        Offset(x, y),
        radius,
        Paint()..color = col.withValues(alpha: alpha),
      );
    }
  }

  /// Hi-Fi Studio Monitor laser oscilloscope trace with luminous travelling
  /// pulse head and soft fading glow trail.
  void _paintStudioTrace(
    Canvas canvas,
    Size size,
    double t,
    Color softLight,
  ) {
    const steps = 48;
    final motion = 0.20 + 0.80 * energy;
    final headU = (elapsedSeconds * 0.42) % 1.0;
    final centerY = size.height * 0.54;
    final maxAmp = size.height * 0.32 * motion;

    final path = Path();
    Offset? headPoint;

    for (var s = 0; s <= steps; s++) {
      final u = s / steps;
      final x = u * size.width;
      // Organic dual-harmonic studio waveform with soft tapered edges
      final edgeEnv = math.sin(u * math.pi);
      final pulseDist = ((u - headU + 1.0) % 1.0);
      final headBoost = math.exp(-math.pow(math.min(pulseDist, 1.0 - pulseDist) * 7.5, 2));
      final wave =
          math.sin(u * math.pi * 6.0 - t * 2.4) * 0.55 +
          math.sin(u * math.pi * 11.0 + t * 3.3) * 0.28 +
          math.cos(u * math.pi * 3.0 - t * 1.1) * 0.17;
      final y = centerY + wave * maxAmp * edgeEnv * (0.45 + 0.75 * headBoost);
      if (s == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      if ((u - headU).abs() <= 1.0 / steps) {
        headPoint = Offset(x, y);
      }
    }

    // Soft outer luminous glow stroke
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = accentColor.withValues(alpha: (0.20 * motion).clamp(0.0, 0.28)),
    );

    // Crisp laser core stroke with gradient
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.65
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            softLight.withValues(alpha: (0.72 * motion).clamp(0.0, 0.82)),
            Colors.white.withValues(alpha: (0.88 * motion).clamp(0.0, 0.92)),
            accentColor.withValues(alpha: (0.65 * motion).clamp(0.0, 0.75)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.22, 0.50, 0.78, 1.0],
        ).createShader(Offset.zero & size),
    );

    // Glowing tracer bead gliding along the waveform
    if (headPoint != null && energy > 0.05) {
      final edgeFade = math.sin(headU * math.pi);
      canvas.drawCircle(
        headPoint,
        10.0,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: 0.75 * edgeFade * motion),
              softLight.withValues(alpha: 0.28 * edgeFade * motion),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: headPoint, radius: 10.0)),
      );
      canvas.drawCircle(
        headPoint,
        2.4,
        Paint()..color = Colors.white.withValues(alpha: 0.95 * edgeFade * motion),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniEqualizerPainter oldDelegate) =>
      elapsedSeconds != oldDelegate.elapsedSeconds ||
      energy != oldDelegate.energy ||
      accentColor != oldDelegate.accentColor ||
      isDark != oldDelegate.isDark ||
      effectStyle != oldDelegate.effectStyle ||
      seasonalTheme != oldDelegate.seasonalTheme ||
      seasonalCountryCode != oldDelegate.seasonalCountryCode;
}

class _MiniBlurBackground extends StatelessWidget {
  const _MiniBlurBackground({required this.url, required this.fallbackUrl});

  final String? url;
  final String? fallbackUrl;

  @override
  Widget build(BuildContext context) {
    final source = url?.trim();
    if (source == null || source.isEmpty) {
      return const _MiniFallbackBackground();
    }
    // This is a heavily blurred, narrow strip. A small cached bitmap with a
    // bounded blur inside its own RepaintBoundary keeps mid-range Android GPUs
    // smooth while scrolling Home/Library.
    return RepaintBoundary(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Transform.scale(
          scale: 1.24,
          child: SourceImage(
            source: source,
            fallbackSource: fallbackUrl,
            fit: BoxFit.cover,
            cacheWidth: 192,
            filterQuality: FilterQuality.low,
            fallback: const _MiniFallbackBackground(),
          ),
        ),
      ),
    );
  }
}

class _MiniAccentBackground extends StatelessWidget {
  const _MiniAccentBackground({required this.legacyDesktopKey});

  final bool legacyDesktopKey;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: legacyDesktopKey
          ? const ValueKey('mini-player-desktop-background')
          : const ValueKey('mini-player-accent-background'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: AppColors.desktopMiniPlayerGradientFor(context),
        ),
      ),
    );
  }
}

class _MiniGlassBackground extends StatelessWidget {
  const _MiniGlassBackground();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = AppColors.downloadAccentFor(context);
    final surface = theme.colorScheme.surface;
    final surfaceAlpha = isDark ? 0.36 : 0.42;

    Color glassColor(double accentAlpha) => Color.alphaBlend(
      accent.withValues(alpha: accentAlpha),
      surface.withValues(alpha: surfaceAlpha),
    );

    final blurSigma = !AppPlatform.isFlutterTest && AppPlatform.isLinux
        ? 9.0
        : 16.0;
    return ClipRect(
      child: BackdropFilter(
        key: const ValueKey('mini-player-glass-blur'),
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: DecoratedBox(
          key: const ValueKey('mini-player-glass-background'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                glassColor(isDark ? 0.04 : 0.028),
                glassColor(isDark ? 0.075 : 0.052),
                glassColor(isDark ? 0.035 : 0.024),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniProgress extends ConsumerStatefulWidget {
  const _MiniProgress({
    this.interactive = false,
    this.height = 3,
    this.rounded = false,
    this.textColor,
    this.accentColorOverride,
    super.key,
  });

  final bool interactive;
  final double height;
  final bool rounded;
  final Color? textColor;
  final Color? accentColorOverride;

  @override
  ConsumerState<_MiniProgress> createState() => _MiniProgressState();
}

class _MiniProgressState extends ConsumerState<_MiniProgress> {
  double? _dragProgress;

  @override
  Widget build(BuildContext context) {
    final timelineProvider = playerControllerProvider.select((player) {
      final snapshot = player.value;
      return (
        position: snapshot?.position ?? Duration.zero,
        duration: snapshot?.duration,
        isPlaying: snapshot?.status == PlayerStatus.playing,
      );
    });
    final timeline = TickerMode.valuesOf(context).enabled
        ? ref.watch(timelineProvider)
        : ref.read(timelineProvider);
    final progressColor =
        widget.accentColorOverride ?? AppColors.downloadAccentFor(context);
    final strings = ref.watch(appStringsProvider);
    final duration = timeline.duration;
    final position = timeline.position;
    final progress = duration == null || duration.inMilliseconds <= 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble();

    if (!widget.interactive) {
      final line = PlaybackProgressLine(
        value: progress,
        color: progressColor,
        animateProgress: timeline.isPlaying,
        height: widget.height,
        colorAnimationKey: const ValueKey('mini-progress-color-animation'),
        fillKey: const ValueKey('mini-progress-fill'),
        semanticsLabel: strings.choose(
          'Progreso de reproducción',
          'Playback progress',
        ),
      );
      return widget.rounded
          ? ClipRRect(
              borderRadius: BorderRadius.circular(widget.height / 2),
              child: line,
            )
          : line;
    }

    final totalMicroseconds = duration?.inMicroseconds ?? 0;
    final canSeek = totalMicroseconds > 0;
    final inactiveColor = AppColors.menuInactiveSliderFor(context);
    final displayedProgress = (_dragProgress ?? progress)
        .clamp(0.0, 1.0)
        .toDouble();
    final keyboardStep = canSeek
        ? (const Duration(seconds: 5).inMicroseconds / totalMicroseconds)
              .clamp(0.01, 0.1)
              .toDouble()
        : 0.05;
    final increasedProgress = (displayedProgress + keyboardStep)
        .clamp(0.0, 1.0)
        .toDouble();
    final decreasedProgress = (displayedProgress - keyboardStep)
        .clamp(0.0, 1.0)
        .toDouble();

    Duration positionFor(double value) => Duration(
      microseconds: (totalMicroseconds * value.clamp(0.0, 1.0)).round(),
    );

    void seekTo(double value) {
      if (!canSeek) {
        return;
      }
      final seek = ref
          .read(playerControllerProvider.notifier)
          .seek(positionFor(value));
      unawaited(
        seek.whenComplete(() {
          if (mounted) {
            setState(() => _dragProgress = null);
          }
        }),
      );
    }

    return SizedBox(
      height: 32,
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: _MiniTimeText(
              key: const ValueKey('mini-player-current-time'),
              duration: position,
              alignment: Alignment.centerRight,
              textAlign: TextAlign.right,
              color: widget.textColor,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              container: true,
              slider: true,
              enabled: canSeek,
              label: strings.choose(
                'Progreso de reproducción',
                'Playback progress',
              ),
              value: formatDuration(positionFor(displayedProgress)),
              increasedValue: formatDuration(positionFor(increasedProgress)),
              decreasedValue: formatDuration(positionFor(decreasedProgress)),
              onIncrease: canSeek && displayedProgress < 1
                  ? () => seekTo(increasedProgress)
                  : null,
              onDecrease: canSeek && displayedProgress > 0
                  ? () => seekTo(decreasedProgress)
                  : null,
              child: ExcludeSemantics(
                child: _MiniSliderControl(
                  key: const ValueKey('mini-player-progress-control'),
                  value: displayedProgress,
                  activeColor: progressColor,
                  inactiveColor: inactiveColor,
                  trackHeight: 3,
                  keyboardStep: keyboardStep,
                  onChanged: canSeek
                      ? (value) => setState(() => _dragProgress = value)
                      : null,
                  onChangeEnd: canSeek ? seekTo : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 48,
            child: _MiniTimeText(
              key: const ValueKey('mini-player-total-time'),
              duration: duration,
              alignment: Alignment.centerLeft,
              textAlign: TextAlign.left,
              color: widget.textColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTimeText extends StatelessWidget {
  const _MiniTimeText({
    required this.duration,
    required this.alignment,
    required this.textAlign,
    this.color,
    super.key,
  });

  final Duration? duration;
  final Alignment alignment;
  final TextAlign textAlign;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(
        formatDuration(duration),
        maxLines: 1,
        softWrap: false,
        textAlign: textAlign,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color ?? AppColors.contentSubtitleFor(context),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _MiniPositionText extends ConsumerWidget {
  const _MiniPositionText({this.color});

  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final positionProvider = playerControllerProvider.select(
      (player) => player.value?.position.inSeconds ?? 0,
    );
    // Retain the last view while the complete mini is offscreen, but do not
    // rebuild hidden text for every native playback-position notification.
    // TickerMode becoming active rebuilds this consumer with the latest time.
    final seconds = TickerMode.valuesOf(context).enabled
        ? ref.watch(positionProvider)
        : ref.read(positionProvider);
    return _MiniTimeText(
      duration: Duration(seconds: seconds),
      alignment: Alignment.centerRight,
      textAlign: TextAlign.right,
      color: color,
    );
  }
}

class _MiniFallbackBackground extends StatelessWidget {
  const _MiniFallbackBackground();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      key: const ValueKey('mini-player-neutral-background'),
      color: isDark ? const Color(0xFF0B0B0B) : const Color(0xFFF1F1F1),
    );
  }
}

class _MiniArtwork extends StatelessWidget {
  const _MiniArtwork({
    required this.url,
    required this.fallbackUrl,
    required this.size,
    required this.isFavorite,
    required this.circular,
    this.isPlaying = false,
    this.accentColor,
  });

  final String? url;
  final String? fallbackUrl;
  final double size;
  final bool isFavorite;
  final bool circular;
  final bool isPlaying;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final ringInset = circular ? 2.5 : 0.0;
    final haloColor = accentColor ?? AppColors.downloadAccentFor(context);

    return SizedBox(
      key: const ValueKey('mini-player-artwork'),
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (circular && isPlaying)
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: haloColor.withValues(alpha: 0.42),
                    blurRadius: 12,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
            ),
          if (circular)
            Padding(
              padding: EdgeInsets.all(ringInset),
              child: ClipOval(
                key: const ValueKey('mini-player-artwork-circle'),
                clipBehavior: Clip.antiAlias,
                child: _MiniArtworkImage(url: url, fallbackUrl: fallbackUrl),
              ),
            )
          else
            ClipRRect(
              key: const ValueKey('mini-player-artwork-rounded-rect'),
              borderRadius: BorderRadius.circular(
                appArtworkRadiusFor(context).clamp(4.0, 10.0),
              ),
              clipBehavior: Clip.antiAlias,
              child: _MiniArtworkImage(url: url, fallbackUrl: fallbackUrl),
            ),
          if (circular)
            Positioned.fill(
              // Position ticks only rebuild and paint this small ring. The
              // artwork underneath keeps its image stream and raster layer.
              child: RepaintBoundary(
                child: ExcludeSemantics(
                  child: _MiniArtworkProgressRing(colorOverride: accentColor),
                ),
              ),
            ),
          if (isFavorite)
            const Positioned(
              top: 3,
              right: 3,
              child: FavoriteStarBadge(iconSize: 11),
            ),
        ],
      ),
    );
  }
}

class _MiniArtworkProgressRing extends ConsumerWidget {
  const _MiniArtworkProgressRing({this.colorOverride});

  final Color? colorOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timelineProvider = playerControllerProvider.select((player) {
      final snapshot = player.value;
      return (
        progress: miniArtworkRingProgress(
          snapshot?.position ?? Duration.zero,
          snapshot?.duration,
        ),
        isPlaying: snapshot?.status == PlayerStatus.playing,
      );
    });
    final timeline = TickerMode.valuesOf(context).enabled
        ? ref.watch(timelineProvider)
        : ref.read(timelineProvider);
    return RepaintBoundary(
      child: DecorativeProgressTransition(
        key: const ValueKey('mini-player-artwork-progress-animation'),
        value: timeline.progress,
        animateProgress: timeline.isPlaying,
        duration: const Duration(milliseconds: 160),
        builder: (context, animatedProgress, _) => CircularProgressIndicator(
          key: const ValueKey('mini-player-artwork-progress-ring'),
          value: animatedProgress,
          strokeWidth: 2,
          strokeCap: StrokeCap.round,
          color: colorOverride ?? AppColors.downloadAccentFor(context),
          backgroundColor: AppColors.menuInactiveSliderFor(
            context,
          ).withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

class _MiniArtworkImage extends StatelessWidget {
  const _MiniArtworkImage({required this.url, required this.fallbackUrl});

  final String? url;
  final String? fallbackUrl;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: url == null
            ? Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF1B1B1B)
                  : const Color(0xFFE5E5E5)
            : Theme.of(context).colorScheme.primaryContainer,
      ),
      child: url == null
          ? const Icon(Icons.graphic_eq_rounded)
          : ProportionalArtwork(
              source: url,
              fallbackSource: fallbackUrl,
              cacheWidth: 256,
              filterQuality: FilterQuality.high,
              fallback: const Icon(Icons.graphic_eq_rounded),
            ),
    );
  }
}

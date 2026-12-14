part of 'mini_player.dart';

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


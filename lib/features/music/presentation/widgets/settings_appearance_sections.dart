part of 'settings_panel.dart';

class _CsvProfileDialog extends StatelessWidget {
  const _CsvProfileDialog({
    required this.strings,
    required this.onSelected,
    required this.onCancel,
  });

  final AppStrings strings;
  final ValueChanged<LibraryCsvProfile> onSelected;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final options = <(LibraryCsvProfile, String)>[
      (LibraryCsvProfile.inutil, strings.csvProfileInutil),
      (LibraryCsvProfile.metroList, strings.csvProfileMetroList),
      (LibraryCsvProfile.harmony, strings.csvProfileHarmony),
      (LibraryCsvProfile.soundiiz, strings.csvProfileSoundiiz),
    ];
    return AppAlertDialog(
      key: const ValueKey('csv-export-profile-dialog'),
      scrollable: true,
      title: Text(strings.chooseCsvProfile),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var index = 0; index < options.length; index++) ...[
                if (index > 0) const SizedBox(height: 6),
                Material(
                  key: ValueKey(
                    'csv-profile-surface-${options[index].$1.name}',
                  ),
                  color: AppColors.cardSurfaceFor(context),
                  borderRadius: BorderRadius.circular(appCardRadius),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: ValueKey('csv-profile-${options[index].$1.name}'),
                    minVerticalPadding: 10,
                    title: Text(options[index].$2),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => onSelected(options[index].$1),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('csv-export-profile-cancel'),
          onPressed: onCancel,
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

String _ensureCsvExtension(String path) =>
    path.toLowerCase().endsWith('.csv') ? path : '$path.csv';

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({
    required this.route,
    required this.title,
    required this.strings,
    required this.onBack,
  });

  final _SettingsRoute route;
  final String title;
  final AppStrings strings;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final style = appTabTitleStyle(context);
    if (route == _SettingsRoute.root) {
      return Text(
        key: const ValueKey('settings-tab-title'),
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('settings-detail-back'),
            tooltip: strings.back,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              key: const ValueKey('settings-detail-title'),
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsEntryCard extends StatelessWidget {
  const _SettingsEntryCard({
    this.icon,
    this.glyph,
    this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.accent,
    this.status,
    this.trailing,
    super.key,
  }) : assert(icon != null || glyph != null || leading != null);

  final IconData? icon;
  final InutilGlyph? glyph;
  final Widget? leading;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Color? accent;
  final bool? status;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final desktopLayout =
        AppPlatform.isDesktop && theme.platform != TargetPlatform.android;
    final highlight = accent ?? colors.primary;
    final card = _SettingsItemSurface(
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 74),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        highlight.withValues(alpha: 0.22),
                        highlight.withValues(alpha: 0.07),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(appListCardIconRadius),
                    border: Border.all(
                      color: highlight.withValues(alpha: 0.22),
                      width: 0.9,
                    ),
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(color: highlight, size: 22),
                    child: Center(
                      child:
                          leading ??
                          (glyph != null
                              ? InutilIcon(
                                  glyph!,
                                  color: highlight,
                                  size: 22,
                                  filled: true,
                                )
                              : Icon(icon, color: highlight, size: 22)),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: appListCardSubtitleStyle(context),
                      ),
                    ],
                  ),
                ),
                if (status != null) ...[
                  const SizedBox(width: 8),
                  Icon(
                    status! ? Icons.check_circle_rounded : Icons.error_rounded,
                    color: status! ? colors.primary : colors.error,
                    size: 19,
                  ),
                ],
                if (trailing case final trailing?) ...[
                  const SizedBox(width: 8),
                  trailing,
                ] else if (onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopLayout ? double.infinity : 760,
      ),
      child: card,
    );
  }
}

class _AboutApplicationSettings extends StatelessWidget {
  const _AboutApplicationSettings({
    required this.strings,
    required this.checkingForUpdates,
    required this.onVersion,
    required this.onSupport,
    required this.onGitHub,
  });

  final AppStrings strings;
  final bool checkingForUpdates;
  final VoidCallback onVersion;
  final VoidCallback onSupport;
  final VoidCallback onGitHub;

  @override
  Widget build(BuildContext context) {
    return _SettingsSectionPanel(
      children: [
        _SettingsEntryCard(
          key: const ValueKey('settings-about-version'),
          glyph: InutilGlyph.tag,
          title: strings.versionLabel,
          subtitle: AppConstants.appVersion,
          onTap: checkingForUpdates ? null : onVersion,
          trailing: checkingForUpdates
              ? const SizedBox.square(
                  key: ValueKey('settings-version-check-progress'),
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              : null,
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-whats-new'),
          glyph: InutilGlyph.sparkles,
          title: strings.whatsNewTitle(AppConstants.appVersion),
          subtitle: strings.whatsNewSummary,
          onTap: () => _showWhatsNew(context),
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-ota-update'),
          glyph: InutilGlyph.update,
          title: 'Buscar actualizaciones',
          subtitle: 'Verifica si hay una versión más reciente disponible',
          onTap: () async {
            final release = await InutilUpdateService.instance.checkForUpdate();
            if (context.mounted) {
              await showInutilUpdateDialog(context, release);
            }
          },
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-support'),
          glyph: InutilGlyph.heart,
          title: strings.supportDevelopmentTitle,
          subtitle: strings.supportDevelopmentBody,
          onTap: onSupport,
        ),
        const SizedBox(height: appCardGap),
        const _WrappedPreviewEntryCard(),
        const SizedBox(height: appCardGap),
        const _OnboardingTourEntryCard(),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-creator-popup'),
          glyph: InutilGlyph.sparkles,
          title: 'Mensaje del creador',
          subtitle: 'Ver tarjeta de apoyo voluntario (rota en cada apertura)',
          onTap: () async {
            final campaign = await InutilPromoPopupService.instance
                .nextRotatingCampaign();
            if (context.mounted) {
              await InutilSupportPopupDialog.show(context, campaign);
            }
          },
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-github'),
          glyph: InutilGlyph.code,
          title: strings.githubRepositoryTitle,
          subtitle: strings.githubRepositoryBody,
          onTap: onGitHub,
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-licenses'),
          glyph: InutilGlyph.info,
          title: strings.openSourceLicensesTitle,
          subtitle: strings.openSourceLicensesBody,
          onTap: () => _showOpenSourceLicenses(context),
        ),
        const SizedBox(height: 24),
        Center(
          child: Text(
            'Inutix Music v${AppConstants.appVersion} · '
            '${AppConstants.supportEmail}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10.5,
              color: Colors.white24,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showWhatsNew(BuildContext context) async {
    final highlights = strings.whatsNewHighlights;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('settings-about-whats-new-dialog'),
        title: Text(strings.whatsNewTitle(AppConstants.appVersion)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < highlights.length; index++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: index == highlights.length - 1 ? 0 : 14,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(
                            Icons.check_circle_outline_rounded,
                            size: 18,
                            color: Theme.of(dialogContext).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: Text(highlights[index])),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('settings-about-whats-new-close'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(strings.close),
          ),
        ],
      ),
    );
  }

  Future<void> _showOpenSourceLicenses(BuildContext context) async {
    String notices;
    try {
      notices = await rootBundle.loadString('THIRD_PARTY_NOTICES.md');
    } catch (_) {
      notices = await rootBundle.loadString('LICENSE');
    }
    if (!context.mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('settings-about-licenses-dialog'),
        title: Text(strings.openSourceLicensesTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 420),
          child: SingleChildScrollView(
            child: SelectableText(
              notices,
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                fontFamily: 'Space Mono',
                height: 1.45,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('settings-about-licenses-packages'),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              showLicensePage(
                context: context,
                applicationName: AppConstants.appName,
                applicationVersion: AppConstants.appVersion,
              );
            },
            child: Text(strings.openSourcePackagesAction),
          ),
          TextButton(
            key: const ValueKey('settings-about-licenses-close'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(strings.close),
          ),
        ],
      ),
    );
  }
}

class _LanguageSelectorDialog extends StatelessWidget {
  const _LanguageSelectorDialog({
    required this.language,
    required this.strings,
  });

  final AppLanguage language;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-language-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.language),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < AppLanguage.values.length; index++) ...[
              if (index > 0) const SizedBox(height: 8),
              _SettingsDialogOption(
                key: ValueKey(
                  'settings-language-option-${AppLanguage.values[index].name}',
                ),
                selected: language == AppLanguage.values[index],
                icon: Icons.language_rounded,
                label: AppLanguage.values[index].label,
                onTap: () =>
                    Navigator.of(context).pop(AppLanguage.values[index]),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-language-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _SettingsDialogOption extends StatelessWidget {
  const _SettingsDialogOption({
    required this.selected,
    this.icon,
    this.leading,
    required this.label,
    this.subtitle,
    required this.onTap,
    super.key,
  }) : assert(icon != null || leading != null);

  final bool selected;
  final IconData? icon;
  final Widget? leading;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(
                alpha: AppColors.cardSurfaceOpacityFor(context),
              )
            : AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(appListCardIconRadius),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  IconTheme.merge(
                    data: IconThemeData(
                      color: selected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                      size: 24,
                    ),
                    child:
                        leading ??
                        Icon(
                          icon,
                          color: selected
                              ? colors.primary
                              : colors.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                color: selected
                                    ? colors.onPrimaryContainer
                                    : null,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (subtitle != null &&
                            subtitle!.trim().isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color:
                                      (selected
                                              ? colors.onPrimaryContainer
                                              : colors.onSurfaceVariant)
                                          .withValues(alpha: 0.8),
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? colors.primary : colors.onSurfaceVariant,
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

class _PlayerFontSelectorDialog extends StatefulWidget {
  const _PlayerFontSelectorDialog({required this.font, required this.strings});

  final PlayerFont font;
  final AppStrings strings;

  @override
  State<_PlayerFontSelectorDialog> createState() =>
      _PlayerFontSelectorDialogState();
}

class _PlayerFontSelectorDialogState extends State<_PlayerFontSelectorDialog> {
  late PlayerFont selected = widget.font;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-player-font-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.strings.playerFont),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final font in PlayerFont.values) ...[
              if (font != PlayerFont.current) const SizedBox(height: 8),
              _PlayerFontOption(
                key: ValueKey('settings-player-font-option-${font.code}'),
                font: font,
                selected: selected == font,
                strings: widget.strings,
                onTap: () => setState(() => selected = font),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.strings.cancel),
        ),
        FilledButton(
          key: const ValueKey('settings-player-font-apply'),
          onPressed: () => Navigator.of(context).pop(selected),
          child: Text(widget.strings.apply),
        ),
      ],
    );
  }
}

class _PlayerFontOption extends StatelessWidget {
  const _PlayerFontOption({
    required this.font,
    required this.selected,
    required this.strings,
    required this.onTap,
    super.key,
  });

  final PlayerFont font;
  final bool selected;
  final AppStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: strings.playerFontLabel(font),
      excludeSemantics: true,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(
                alpha: AppColors.cardSurfaceOpacityFor(context),
              )
            : AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(appListCardIconRadius),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.text_fields_rounded,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        strings.playerFontLabel(font),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: font.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? colors.onPrimaryContainer
                              : colors.onSurface,
                        ),
                      ),
                      Text(
                        strings.playerFontDescription(font),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: selected
                              ? colors.onPrimaryContainer.withValues(alpha: 0.8)
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerVisualModeCard extends StatelessWidget {
  const _PlayerVisualModeCard({
    super.key,
    required this.mode,
    required this.supportsVideo,
    required this.strings,
    required this.onChanged,
  });

  final PlayerVisualBackdropMode mode;
  final bool supportsVideo;
  final AppStrings strings;
  final Future<void> Function(PlayerVisualBackdropMode) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final isCanvas =
        supportsVideo && mode == PlayerVisualBackdropMode.videoCanvas;
    final isAnimated =
        supportsVideo && mode == PlayerVisualBackdropMode.appleAnimatedArtwork;
    final isHd = !isCanvas && !isAnimated;

    final activeSubtitle = isCanvas
        ? strings.choose(
            'Automático: elige Canvas → Portada animada → Portada HD según disponibilidad y red.',
            'Automatic: chooses Canvas → Animated cover → HD cover based on availability and network.',
          )
        : isAnimated
        ? strings.choose(
            'Prioriza el video oficial de portada animada → Portada HD si el álbum no tiene animación.',
            'Prioritizes official animated cover video → HD cover if the album has no animation.',
          )
        : strings.choose(
            'Siempre Portada HD nítida · 0 MB de descargas de video y ahorro máximo de batería.',
            'Always crisp HD cover · 0 MB video downloads and maximum battery savings.',
          );

    Widget option({
      required Key key,
      required IconData icon,
      required String label,
      required bool selected,
      required bool enabled,
      required VoidCallback onTap,
    }) {
      final bg = selected
          ? scheme.primary
          : (dark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.04));
      final fg = selected
          ? scheme.onPrimary
          : scheme.onSurface.withValues(alpha: enabled ? 0.84 : 0.40);
      return Expanded(
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            onTap: enabled ? onTap : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: dark
            ? Colors.white.withValues(alpha: 0.045)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: dark ? 0.28 : 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isCanvas
                    ? Icons.movie_filter_rounded
                    : isAnimated
                    ? Icons.auto_awesome_rounded
                    : Icons.hd_rounded,
                size: 20,
                color: scheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  strings.playerMenuVisualModeTitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            activeSubtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              option(
                key: const ValueKey('player-cover-mode-canvas'),
                icon: Icons.auto_awesome_motion_rounded,
                label: strings.choose('Automático', 'Automatic'),
                selected: isCanvas,
                enabled: supportsVideo,
                onTap: () =>
                    unawaited(onChanged(PlayerVisualBackdropMode.videoCanvas)),
              ),
              const SizedBox(width: 8),
              option(
                key: const ValueKey('player-cover-mode-animated'),
                icon: Icons.auto_awesome_rounded,
                label: strings.playerMenuModeAnimated,
                selected: isAnimated,
                enabled: supportsVideo,
                onTap: () => unawaited(
                  onChanged(PlayerVisualBackdropMode.appleAnimatedArtwork),
                ),
              ),
              const SizedBox(width: 8),
              option(
                key: const ValueKey('player-cover-mode-normal-hd'),
                icon: Icons.hd_rounded,
                label: strings.playerMenuModeHdCover,
                selected: isHd,
                enabled: true,
                onTap: () =>
                    unawaited(onChanged(PlayerVisualBackdropMode.staticCover)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlayerVisualTransitionCard extends StatelessWidget {
  const _PlayerVisualTransitionCard({
    super.key,
    required this.style,
    required this.strings,
    required this.onChanged,
  });

  final PlayerVisualTransitionStyle style;
  final AppStrings strings;
  final Future<void> Function(PlayerVisualTransitionStyle) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final spanish = strings.language != 'en';

    final activeIcon = switch (style) {
      PlayerVisualTransitionStyle.blurMorph => Icons.blur_on_rounded,
      PlayerVisualTransitionStyle.directionalSlide => Icons.swipe_rounded,
      PlayerVisualTransitionStyle.spatialFlip => Icons.threed_rotation_rounded,
      PlayerVisualTransitionStyle.cinematicZoom => Icons.zoom_in_map_rounded,
      PlayerVisualTransitionStyle.deckLift => Icons.layers_rounded,
      PlayerVisualTransitionStyle.prismSweep => Icons.flare_rounded,
    };

    final activeSubtitle = switch (style) {
      PlayerVisualTransitionStyle.blurMorph =>
        strings.playerVisualTransitionBlurMorphDescription,
      PlayerVisualTransitionStyle.directionalSlide =>
        strings.playerVisualTransitionSlideDescription,
      PlayerVisualTransitionStyle.spatialFlip =>
        spanish
            ? 'Giro 3D espacial en perspectiva estilo Cover Flow al cambiar de pista.'
            : 'Spatial 3D perspective flip (Cover Flow style) when switching tracks.',
      PlayerVisualTransitionStyle.cinematicZoom =>
        spanish
            ? 'Zoom cinemático con profundidad atmosférica tipo IMAX al entrar la nueva portada.'
            : 'Cinematic depth zoom as the outgoing track recedes and the next blooms in.',
      PlayerVisualTransitionStyle.deckLift =>
        spanish
            ? 'Elevación editorial de tarjeta: la canción anterior cede espacio y la nueva sube con suavidad.'
            : 'Editorial card deck lift: outgoing cover settles back while the next rises smoothly.',
      PlayerVisualTransitionStyle.prismSweep =>
        spanish
            ? 'Destello prismático de luz que barre la pantalla revelando la nueva canción.'
            : 'Luminous optical prism sweep gliding across the frame to reveal the next track.',
    };

    final activeLabel = switch (style) {
      PlayerVisualTransitionStyle.blurMorph =>
        strings.playerVisualTransitionBlurMorph,
      PlayerVisualTransitionStyle.directionalSlide =>
        strings.playerVisualTransitionSlide,
      PlayerVisualTransitionStyle.spatialFlip =>
        spanish ? 'Giro 3D' : '3D Flip',
      PlayerVisualTransitionStyle.cinematicZoom =>
        spanish ? 'Zoom Cine' : 'Cine Zoom',
      PlayerVisualTransitionStyle.deckLift =>
        spanish ? 'Elevación' : 'Deck Lift',
      PlayerVisualTransitionStyle.prismSweep =>
        spanish ? 'Destello' : 'Prism Sweep',
    };

    Future<void> openPicker() async {
      final options =
          <
            ({
              PlayerVisualTransitionStyle value,
              Key key,
              IconData icon,
              String label,
              String subtitle,
            })
          >[
            (
              value: PlayerVisualTransitionStyle.blurMorph,
              key: const ValueKey('player-visual-transition-blur-morph'),
              icon: Icons.blur_on_rounded,
              label: strings.playerVisualTransitionBlurMorph,
              subtitle: strings.playerVisualTransitionBlurMorphDescription,
            ),
            (
              value: PlayerVisualTransitionStyle.directionalSlide,
              key: const ValueKey('player-visual-transition-slide'),
              icon: Icons.swipe_rounded,
              label: strings.playerVisualTransitionSlide,
              subtitle: strings.playerVisualTransitionSlideDescription,
            ),
            (
              value: PlayerVisualTransitionStyle.spatialFlip,
              key: const ValueKey('player-visual-transition-spatial-flip'),
              icon: Icons.threed_rotation_rounded,
              label: spanish ? 'Giro 3D' : '3D Flip',
              subtitle: spanish
                  ? 'Perspectiva espacial estilo Cover Flow al cambiar de pista.'
                  : 'Spatial 3D Cover Flow perspective flip.',
            ),
            (
              value: PlayerVisualTransitionStyle.cinematicZoom,
              key: const ValueKey('player-visual-transition-cinematic-zoom'),
              icon: Icons.zoom_in_map_rounded,
              label: spanish ? 'Zoom Cine' : 'Cine Zoom',
              subtitle: spanish
                  ? 'Zoom con profundidad atmosférica tipo IMAX.'
                  : 'Atmospheric IMAX-style depth zoom.',
            ),
            (
              value: PlayerVisualTransitionStyle.deckLift,
              key: const ValueKey('player-visual-transition-deck-lift'),
              icon: Icons.layers_rounded,
              label: spanish ? 'Elevación' : 'Deck Lift',
              subtitle: spanish
                  ? 'La nueva canción sube en tarjeta editorial con suavidad.'
                  : 'Editorial card deck lift when advancing tracks.',
            ),
            (
              value: PlayerVisualTransitionStyle.prismSweep,
              key: const ValueKey('player-visual-transition-prism-sweep'),
              icon: Icons.flare_rounded,
              label: spanish ? 'Destello' : 'Prism Sweep',
              subtitle: spanish
                  ? 'Haz luminoso prismático que barre la pantalla.'
                  : 'Luminous optical prism sweep across the frame.',
            ),
          ];

      final picked = await showModalBottomSheet<PlayerVisualTransitionStyle>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
                  child: Text(
                    strings.playerVisualTransitionTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                for (final item in options)
                  ListTile(
                    key: item.key,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    selected: style == item.value,
                    selectedTileColor: scheme.primary.withValues(alpha: 0.14),
                    leading: Icon(
                      item.icon,
                      color: style == item.value ? scheme.primary : null,
                    ),
                    title: Text(
                      item.label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      item.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: style == item.value
                        ? Icon(
                            Icons.check_circle_rounded,
                            color: scheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(ctx).pop(item.value),
                  ),
              ],
            ),
          ),
        ),
      );
      if (picked != null) {
        unawaited(onChanged(picked));
      }
    }

    return Material(
      color: dark
          ? Colors.white.withValues(alpha: 0.045)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => unawaited(openPicker()),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: scheme.outlineVariant.withValues(
                alpha: dark ? 0.28 : 0.45,
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(activeIcon, size: 22, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.playerVisualTransitionTitle,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      activeSubtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.25,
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
                  color: scheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  activeLabel,
                  style: TextStyle(
                    color: scheme.primary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerSaveButtonActionDialog extends StatelessWidget {
  const _PlayerSaveButtonActionDialog({
    required this.action,
    required this.strings,
  });

  final PlayerSaveButtonAction action;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-player-save-button-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.playerSaveButtonActionTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey('settings-save-button-option-smart'),
              selected: action == PlayerSaveButtonAction.smart,
              icon: Icons.auto_awesome_rounded,
              label: strings.playerSaveButtonSmart,
              subtitle: strings.playerSaveButtonSmartDescription,
              onTap: () =>
                  Navigator.of(context).pop(PlayerSaveButtonAction.smart),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-save-button-option-picker'),
              selected: action == PlayerSaveButtonAction.picker,
              icon: Icons.playlist_add_check_rounded,
              label: strings.playerSaveButtonPicker,
              subtitle: strings.playerSaveButtonPickerDescription,
              onTap: () =>
                  Navigator.of(context).pop(PlayerSaveButtonAction.picker),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-save-button-option-favorites'),
              selected: action == PlayerSaveButtonAction.favoritesOnly,
              icon: Icons.favorite_rounded,
              label: strings.playerSaveButtonFavoritesOnly,
              subtitle: strings.playerSaveButtonFavoritesOnlyDescription,
              onTap: () => Navigator.of(
                context,
              ).pop(PlayerSaveButtonAction.favoritesOnly),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

enum _AppBackgroundChoice { none, custom }

class _AppBackgroundSelectorDialog extends StatelessWidget {
  const _AppBackgroundSelectorDialog({
    required this.customSelected,
    required this.strings,
  });

  final bool customSelected;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return AppAlertDialog(
      key: const ValueKey('settings-app-background-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.appBackground),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SettingsDialogOption(
              key: const ValueKey('settings-app-background-option-none'),
              selected: !customSelected,
              icon: Icons.hide_image_rounded,
              label: strings.appBackgroundNone,
              onTap: () => Navigator.of(context).pop(_AppBackgroundChoice.none),
            ),
            const SizedBox(height: 8),
            _SettingsDialogOption(
              key: const ValueKey('settings-app-background-option-custom'),
              selected: customSelected,
              icon: Icons.add_photo_alternate_rounded,
              label: strings.appBackgroundCustom,
              onTap: () =>
                  Navigator.of(context).pop(_AppBackgroundChoice.custom),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('settings-app-background-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}

class _AppearanceSettings extends ConsumerWidget {
  const _AppearanceSettings({
    required this.themeMode,
    required this.accent,
    required this.surfaceBackgroundMode,
    required this.appBackgroundPath,
    required this.playerFont,
    required this.liveWidgetStyle,
    this.onOpenLiveWidget,
    required this.playerStyle,
    required this.showAudioQuality,
    required this.animatedArtworkEnabled,
    required this.playerArtworkStyle,
    required this.appleAnimatedArtworkEnabled,
    required this.spotifyCanvasEnabled,
    required this.preferAnimatedCover,
    required this.visualBackdropMode,
    required this.playerVisualTransitionStyle,
    required this.dynamicPlayerAccent,
    required this.playerSaveButtonAction,
    required this.miniPlayerMode,
    required this.miniPlayerBackgroundMode,
    required this.strings,
    required this.onThemeModeChanged,
    required this.onAccentChanged,
    required this.onSurfaceBackgroundModeChanged,
    required this.onPickAppBackgroundPhoto,
    required this.onAppBackgroundPhotoSelected,
    required this.onAppBackgroundCleared,
    required this.onPlayerFontChanged,
    required this.onOpenPlayerStyles,
    required this.onShowAudioQualityChanged,
    required this.onAnimatedArtworkEnabledChanged,
    required this.onPlayerArtworkStyleChanged,
    required this.onAppleAnimatedArtworkEnabledChanged,
    required this.onSpotifyCanvasEnabledChanged,
    required this.onPreferAnimatedCoverChanged,
    required this.onPlayerVisualBackdropModeChanged,
    required this.onPlayerVisualTransitionStyleChanged,
    required this.onDynamicPlayerAccentChanged,
    required this.onPlayerSaveButtonActionChanged,
    required this.onMiniPlayerModeChanged,
    required this.onMiniPlayerBackgroundModeChanged,
  });

  final AppThemeMode themeMode;
  final AppAccent accent;
  final SurfaceBackgroundMode surfaceBackgroundMode;
  final String? appBackgroundPath;
  final PlayerFont playerFont;
  final LiveWidgetStyle liveWidgetStyle;
  final VoidCallback? onOpenLiveWidget;
  final PlayerStyle playerStyle;
  final bool showAudioQuality;
  final bool animatedArtworkEnabled;
  final PlayerArtworkStyle playerArtworkStyle;
  final bool appleAnimatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final bool preferAnimatedCover;
  final PlayerVisualBackdropMode visualBackdropMode;
  final PlayerVisualTransitionStyle playerVisualTransitionStyle;
  final bool dynamicPlayerAccent;
  final PlayerSaveButtonAction playerSaveButtonAction;
  final MiniPlayerMode miniPlayerMode;
  final MiniPlayerBackgroundMode miniPlayerBackgroundMode;
  final AppStrings strings;
  final ValueChanged<AppThemeMode> onThemeModeChanged;
  final ValueChanged<AppAccent> onAccentChanged;
  final Future<void> Function(SurfaceBackgroundMode)
  onSurfaceBackgroundModeChanged;
  final AppBackgroundPhotoPicker onPickAppBackgroundPhoto;
  final Future<void> Function(File) onAppBackgroundPhotoSelected;
  final Future<void> Function() onAppBackgroundCleared;
  final Future<void> Function(PlayerFont) onPlayerFontChanged;
  final VoidCallback onOpenPlayerStyles;
  final Future<void> Function(bool) onShowAudioQualityChanged;
  final Future<void> Function(bool) onAnimatedArtworkEnabledChanged;
  final Future<void> Function(PlayerArtworkStyle) onPlayerArtworkStyleChanged;
  final Future<void> Function(bool) onAppleAnimatedArtworkEnabledChanged;
  final Future<void> Function(bool) onSpotifyCanvasEnabledChanged;
  final Future<void> Function(bool) onPreferAnimatedCoverChanged;
  final Future<void> Function(PlayerVisualBackdropMode)
  onPlayerVisualBackdropModeChanged;
  final Future<void> Function(PlayerVisualTransitionStyle)
  onPlayerVisualTransitionStyleChanged;
  final Future<void> Function(bool) onDynamicPlayerAccentChanged;
  final Future<void> Function(PlayerSaveButtonAction)
  onPlayerSaveButtonActionChanged;
  final Future<void> Function(MiniPlayerMode) onMiniPlayerModeChanged;
  final Future<void> Function(MiniPlayerBackgroundMode)
  onMiniPlayerBackgroundModeChanged;

  Future<void> _choosePlayerSaveButtonAction(BuildContext context) async {
    final selected = await showAppDialog<PlayerSaveButtonAction>(
      context: context,
      builder: (_) => _PlayerSaveButtonActionDialog(
        action: playerSaveButtonAction,
        strings: strings,
      ),
    );
    if (!context.mounted ||
        selected == null ||
        selected == playerSaveButtonAction) {
      return;
    }
    await onPlayerSaveButtonActionChanged(selected);
  }

  Future<void> _choosePlayerFont(BuildContext context) async {
    final selected = await showAppDialog<PlayerFont>(
      context: context,
      builder: (_) =>
          _PlayerFontSelectorDialog(font: playerFont, strings: strings),
    );
    if (!context.mounted || selected == null || selected == playerFont) return;
    await onPlayerFontChanged(selected);
  }

  Future<void> _chooseAppBackground(BuildContext context) async {
    final selected = await showAppDialog<_AppBackgroundChoice>(
      context: context,
      builder: (_) => _AppBackgroundSelectorDialog(
        customSelected: appBackgroundPath != null,
        strings: strings,
      ),
    );
    if (!context.mounted || selected == null) return;
    try {
      if (selected == _AppBackgroundChoice.none) {
        await onAppBackgroundCleared();
        return;
      }
      final image = await onPickAppBackgroundPhoto();
      if (image != null) {
        await onAppBackgroundPhotoSelected(image);
      }
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.appBackgroundSelectionFailed)),
      );
      debugPrint('Could not select app background: $error');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Bajo una skin clonada, las opciones de acentos/formas/superficies quedan
    // inservibles y se ocultan. Apple Music sí soporta Modo Claro/Oscuro nativo.
    final activeSkin =
        ref.watch(settingsControllerProvider).asData?.value.interfaceTheme ??
        AppInterfaceTheme.original;
    final showOriginalAppearance = activeSkin == AppInterfaceTheme.original;
    final showThemeModeSelector =
        showOriginalAppearance || activeSkin == AppInterfaceTheme.appleMusic;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 520),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showThemeModeSelector)
            _SettingsSectionPanel(
              title: strings.theme,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                  child: SegmentedButton<AppThemeMode>(
                    selected: {themeMode},
                    style: ButtonStyle(
                      minimumSize: WidgetStateProperty.all(const Size(0, 50)),
                      padding: WidgetStateProperty.all(
                        const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      textStyle: WidgetStateProperty.all(
                        Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      iconSize: WidgetStateProperty.all(22),
                    ),
                    segments: [
                      ButtonSegment(
                        value: AppThemeMode.system,
                        icon: const Icon(Icons.settings_suggest_rounded),
                        label: Text(strings.themeSystem),
                      ),
                      ButtonSegment(
                        value: AppThemeMode.light,
                        icon: const Icon(Icons.light_mode_rounded),
                        label: Text(strings.themeLight),
                      ),
                      ButtonSegment(
                        value: AppThemeMode.dark,
                        icon: const Icon(Icons.dark_mode_rounded),
                        label: Text(strings.themeDark),
                      ),
                    ],
                    onSelectionChanged: (selection) =>
                        onThemeModeChanged(selection.first),
                  ),
                ),
              ],
            ),
          if (showOriginalAppearance) const SizedBox(height: appSectionGap),
          if (showOriginalAppearance)
            _SettingsSectionPanel(
              title: strings.accentColor,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 328),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final columnCount = ((constraints.maxWidth + 8) / 56)
                              .floor()
                              .clamp(1, 6);
                          return GridView.builder(
                            key: const ValueKey('accent-palette-grid'),
                            shrinkWrap: true,
                            primary: false,
                            physics: const NeverScrollableScrollPhysics(),
                            padding: EdgeInsets.zero,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columnCount,
                                  crossAxisSpacing: 8,
                                  mainAxisSpacing: 8,
                                ),
                            itemCount: AppAccent.values.length,
                            itemBuilder: (context, index) {
                              final option = AppAccent.values[index];
                              return _AccentSwatch(
                                accent: option,
                                selected: option == accent,
                                label: strings.accentLabel(option),
                                onTap: () => onAccentChanged(option),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          if (showOriginalAppearance) const SizedBox(height: appSectionGap),
          if (showOriginalAppearance)
            _SettingsSectionPanel(
              title: strings.choose(
                'Apariencia y superficies',
                'Appearance & surfaces',
              ),
              children: [
                _SettingsEntryCard(
                  key: const ValueKey('appearance-themes-studio-selector'),
                  icon: Icons.palette_outlined,
                  title: strings.choose(
                    'Temas, superficies y mini reproductor',
                    'Themes, surfaces & mini player',
                  ),
                  subtitle:
                      '${appVisualThemeFor(context).displayName} · ${switch (surfaceBackgroundMode) {
                        SurfaceBackgroundMode.accent => strings.choose('Sólido', 'Solid'),
                        SurfaceBackgroundMode.transparent => strings.choose('Traslúcido', 'Translucent'),
                        SurfaceBackgroundMode.liquidGlass => 'Liquid Glass',
                      }} · ${Theme.of(context).extension<AppShapeTheme>()?.style.displayName ?? 'Editorial'}',
                  onTap: () => showInutixMiniPlayerStudioSheet(context),
                ),
                const SizedBox(height: appCardGap),
                _SettingsEntryCard(
                  key: const ValueKey('app-background-selector'),
                  icon: Icons.wallpaper_rounded,
                  title: strings.appBackground,
                  subtitle: appBackgroundPath == null
                      ? strings.appBackgroundNone
                      : strings.appBackgroundCustom,
                  onTap: () => _chooseAppBackground(context),
                ),
                const SizedBox(height: appCardGap),
                _SettingsEntryCard(
                  key: const ValueKey('player-font-selector'),
                  icon: Icons.text_fields_rounded,
                  title: strings.playerFont,
                  subtitle: strings.playerFontLabel(playerFont),
                  onTap: () => _choosePlayerFont(context),
                ),
              ],
            ),
          if (showOriginalAppearance) const SizedBox(height: appSectionGap),
          _SettingsSectionPanel(
            title: strings.player,
            children: [
              _PlayerVisualModeCard(
                key: const ValueKey('player-cover-mode-selector'),
                mode: visualBackdropMode,
                supportsVideo: AppPlatform.supportsRemoteArtworkVideo,
                strings: strings,
                onChanged: onPlayerVisualBackdropModeChanged,
              ),
              if (showOriginalAppearance) ...[
                const SizedBox(height: appCardGap),
                _PlayerVisualTransitionCard(
                  key: const ValueKey('player-visual-transition-selector'),
                  style: playerVisualTransitionStyle,
                  strings: strings,
                  onChanged: onPlayerVisualTransitionStyleChanged,
                ),
                const SizedBox(height: appCardGap),
                _SettingsEntryCard(
                  key: const ValueKey('dynamic-player-accent-toggle'),
                  icon: Icons.palette_outlined,
                  title: strings.dynamicPlayerAccent,
                  subtitle: strings.dynamicPlayerAccentDescription,
                  onTap: () =>
                      onDynamicPlayerAccentChanged(!dynamicPlayerAccent),
                  trailing: Switch.adaptive(
                    key: const ValueKey('dynamic-player-accent-switch'),
                    value: dynamicPlayerAccent,
                    onChanged: onDynamicPlayerAccentChanged,
                  ),
                ),
                const SizedBox(height: appCardGap),
                _SettingsEntryCard(
                  key: const ValueKey('player-save-button-action-selector'),
                  icon: Icons.playlist_add_check_circle_outlined,
                  title: strings.playerSaveButtonActionTitle,
                  subtitle: switch (playerSaveButtonAction) {
                    PlayerSaveButtonAction.smart =>
                      strings.playerSaveButtonSmart,
                    PlayerSaveButtonAction.picker =>
                      strings.playerSaveButtonPicker,
                    PlayerSaveButtonAction.favoritesOnly =>
                      strings.playerSaveButtonFavoritesOnly,
                  },
                  onTap: () => _choosePlayerSaveButtonAction(context),
                ),
                const SizedBox(height: appCardGap),
                _SettingsEntryCard(
                  key: const ValueKey('show-audio-quality-toggle'),
                  icon: Icons.high_quality_rounded,
                  title: strings.showAudioQuality,
                  subtitle: strings.showAudioQualityDescription,
                  onTap: () => onShowAudioQualityChanged(!showAudioQuality),
                  trailing: Switch.adaptive(
                    key: const ValueKey('show-audio-quality-switch'),
                    value: showAudioQuality,
                    onChanged: onShowAudioQualityChanged,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: appSectionGap),
          if (onOpenLiveWidget != null) ...[
            _SettingsSectionPanel(
              title: strings.liveWidget,
              children: [
                _SettingsEntryCard(
                  key: const ValueKey('live-widget-style-selector'),
                  icon: Icons.live_tv_rounded,
                  title: strings.liveWidget,
                  subtitle: strings.liveWidgetStyleLabel(liveWidgetStyle),
                  onTap: onOpenLiveWidget,
                ),
              ],
            ),
          ],
          const SizedBox(height: appSectionGap),
          // Al final para no empujar `player-style-selector` fuera del
          // viewport inicial en pantallas angostas (settings_navigation_test).
          _SettingsSectionPanel(
            title: 'Interfaz de la app',
            children: const [
              Padding(
                key: ValueKey('interface-theme-selector-section'),
                padding: EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: InterfaceThemeSelectorSection(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LyricsAppearanceSettings extends ConsumerWidget {
  const _LyricsAppearanceSettings({
    required this.enabledProviders,
    required this.onOpenProviders,
    required this.animationStyle,
    required this.alignment,
    required this.romanizationEnabled,
    required this.romanizationLanguages,
    required this.strings,
    required this.onAnimationChanged,
    required this.onAlignmentChanged,
    required this.onRomanizationEnabledChanged,
    required this.onRomanizationLanguagesChanged,
  });

  final Set<LyricsProvider> enabledProviders;
  final VoidCallback onOpenProviders;
  final LyricsAnimationStyle animationStyle;
  final LyricsTextAlignment alignment;
  final bool romanizationEnabled;
  final Set<LyricsRomanizationLanguage> romanizationLanguages;
  final AppStrings strings;
  final ValueChanged<LyricsAnimationStyle> onAnimationChanged;
  final ValueChanged<LyricsTextAlignment> onAlignmentChanged;
  final ValueChanged<bool> onRomanizationEnabledChanged;
  final ValueChanged<Set<LyricsRomanizationLanguage>>
  onRomanizationLanguagesChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Bajo una skin clonada, las opciones de tema/acentos/formas/superficies
    // quedan inservibles (la skin las controla), así que se ocultan.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 520),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SettingsSectionPanel(
            children: [
              _SettingsEntryCard(
                key: const ValueKey('settings-card-lyrics-providers'),
                icon: Icons.library_music_rounded,
                title: strings.lyricsProviders,
                subtitle: enabledProviders.isEmpty
                    ? strings.noLyricsProvidersEnabled
                    : LyricsProvider.values
                          .where(enabledProviders.contains)
                          .map((provider) => provider.label)
                          .join(' · '),
                onTap: onOpenProviders,
              ),
            ],
          ),
          const SizedBox(height: appSectionGap),
          _SettingsSectionPanel(
            title: strings.lyricsAnimation,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: Wrap(
                  key: const ValueKey('lyrics-animation-options'),
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in LyricsAnimationStyle.values)
                      ChoiceChip(
                        key: ValueKey('lyrics-animation-option-${option.code}'),
                        selected: animationStyle == option,
                        showCheckmark: true,
                        avatar: Icon(_lyricsAnimationIcon(option), size: 18),
                        label: Text(strings.lyricsAnimationLabel(option)),
                        onSelected: (_) => onAnimationChanged(option),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: appSectionGap),
          _SettingsSectionPanel(
            title: strings.lyricsAlignment,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<LyricsTextAlignment>(
                    key: const ValueKey('lyrics-alignment-options'),
                    selected: {alignment},
                    segments: [
                      ButtonSegment(
                        value: LyricsTextAlignment.normal,
                        icon: const Icon(Icons.format_align_left_rounded),
                        label: Text(strings.normalLyricsAlignment),
                      ),
                      ButtonSegment(
                        value: LyricsTextAlignment.centered,
                        icon: const Icon(Icons.format_align_center_rounded),
                        label: Text(strings.centeredLyricsAlignment),
                      ),
                    ],
                    onSelectionChanged: (selection) =>
                        onAlignmentChanged(selection.first),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: appSectionGap),
          _SettingsSectionPanel(
            title: strings.lyricsRomanization,
            children: [
              _SettingsItemSurface(
                key: const ValueKey('lyrics-romanization-card'),
                child: Column(
                  children: [
                    SwitchListTile.adaptive(
                      key: const ValueKey('lyrics-romanization-toggle'),
                      value: romanizationEnabled,
                      title: Text(strings.romanizeLyrics),
                      subtitle: Text(
                        strings.romanizeLyricsSummary,
                        style: appListCardSubtitleStyle(context),
                      ),
                      secondary: const Icon(Icons.translate_rounded),
                      onChanged: onRomanizationEnabledChanged,
                    ),
                    if (romanizationEnabled) ...[
                      const Divider(height: 1),
                      Padding(
                        key: const ValueKey('lyrics-romanization-languages'),
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                strings.romanizationLanguages,
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final language
                                      in LyricsRomanizationLanguage.values)
                                    FilterChip(
                                      key: ValueKey(
                                        'lyrics-romanization-language-'
                                        '${language.code}',
                                      ),
                                      selected: romanizationLanguages.contains(
                                        language,
                                      ),
                                      showCheckmark: true,
                                      label: Text(
                                        strings.romanizationLanguageLabel(
                                          language,
                                        ),
                                      ),
                                      onSelected:
                                          romanizationLanguages.contains(
                                                language,
                                              ) &&
                                              romanizationLanguages.length == 1
                                          ? null
                                          : (selected) {
                                              final next = romanizationLanguages
                                                  .toSet();
                                              if (selected) {
                                                next.add(language);
                                              } else {
                                                next.remove(language);
                                              }
                                              onRomanizationLanguagesChanged(
                                                next,
                                              );
                                            },
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: appSectionGap),
          _SettingsSectionPanel(
            title: strings.lyricsPreview,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: _LyricsAnimationPreview(
                  animationStyle: animationStyle,
                  alignment: alignment,
                  romanizationEnabled: romanizationEnabled,
                  romanizationLanguages: romanizationLanguages,
                  strings: strings,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LyricsProvidersSettings extends ConsumerWidget {
  const _LyricsProvidersSettings({
    required this.enabledProviders,
    required this.strings,
    required this.onChanged,
  });

  final Set<LyricsProvider> enabledProviders;
  final AppStrings strings;
  final void Function(LyricsProvider provider, bool enabled) onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Bajo una skin clonada, las opciones de tema/acentos/formas/superficies
    // quedan inservibles (la skin las controla), así que se ocultan.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 520),
      ),
      child: _SettingsSectionPanel(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(
              strings.lyricsProvidersHint,
              style: appListCardSubtitleStyle(context),
            ),
          ),
          const SizedBox(height: 16),
          _SettingsItemSurface(
            key: const ValueKey('lyrics-providers-card'),
            child: Column(
              children: [
                for (final provider in LyricsProvider.values) ...[
                  if (provider != LyricsProvider.values.first)
                    const Divider(height: 1),
                  SwitchListTile.adaptive(
                    key: ValueKey('lyrics-provider-toggle-${provider.name}'),
                    title: Text(provider.label),
                    subtitle: provider == LyricsProvider.betterLyrics
                        ? Text(
                            strings.betterLyricsAvailabilityHint,
                            style: appListCardSubtitleStyle(context),
                          )
                        : null,
                    value: enabledProviders.contains(provider),
                    onChanged: (enabled) => onChanged(provider, enabled),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Text(
              enabledProviders.isEmpty
                  ? strings.lyricsProvidersDisabledHint
                  : strings.lyricsProvidersFallbackHint,
              key: const ValueKey('lyrics-providers-status'),
              style: appListCardSubtitleStyle(context),
            ),
          ),
        ],
      ),
    );
  }
}

IconData _lyricsAnimationIcon(LyricsAnimationStyle style) => switch (style) {
  LyricsAnimationStyle.smooth => Icons.auto_awesome_rounded,
  LyricsAnimationStyle.slide => Icons.swipe_up_rounded,
  LyricsAnimationStyle.highlight => Icons.zoom_in_rounded,
  LyricsAnimationStyle.karaoke => Icons.waves_rounded,
  LyricsAnimationStyle.cinematic => Icons.movie_filter_rounded,
  LyricsAnimationStyle.zoom => Icons.format_size_rounded,
};

class _LyricsAnimationPreview extends ConsumerStatefulWidget {
  const _LyricsAnimationPreview({
    required this.animationStyle,
    required this.alignment,
    required this.romanizationEnabled,
    required this.romanizationLanguages,
    required this.strings,
  });

  final LyricsAnimationStyle animationStyle;
  final LyricsTextAlignment alignment;
  final bool romanizationEnabled;
  final Set<LyricsRomanizationLanguage> romanizationLanguages;
  final AppStrings strings;

  @override
  ConsumerState<_LyricsAnimationPreview> createState() =>
      _LyricsAnimationPreviewState();
}

class _LyricsAnimationPreviewState
    extends ConsumerState<_LyricsAnimationPreview> {
  int _replayToken = 0;
  late List<String> _sourceLines;
  late Future<List<String>> _romanizedLines;

  @override
  void initState() {
    super.initState();
    _refreshDisplayLines();
  }

  @override
  void didUpdateWidget(covariant _LyricsAnimationPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animationStyle != widget.animationStyle ||
        oldWidget.alignment != widget.alignment ||
        oldWidget.romanizationEnabled != widget.romanizationEnabled ||
        oldWidget.romanizationLanguages != widget.romanizationLanguages ||
        oldWidget.strings.appLanguage != widget.strings.appLanguage) {
      _replayToken++;
    }
    if (oldWidget.romanizationEnabled != widget.romanizationEnabled ||
        oldWidget.romanizationLanguages != widget.romanizationLanguages ||
        oldWidget.strings.appLanguage != widget.strings.appLanguage) {
      _refreshDisplayLines();
    }
  }

  void _refreshDisplayLines() {
    _sourceLines = widget.romanizationEnabled
        ? _lyricsRomanizationPreviewLines(_previewLanguage())
        : [
            widget.strings.lyricsPreviewPreviousLine,
            widget.strings.lyricsPreviewActiveLine,
            widget.strings.lyricsPreviewNextLine,
          ];
    _romanizedLines = widget.romanizationEnabled
        ? ref
              .read(lyricsRomanizationServiceProvider)
              .romanizePreview(_sourceLines, widget.romanizationLanguages)
        : Future<List<String>>.value(const <String>[]);
  }

  LyricsRomanizationLanguage _previewLanguage() {
    return LyricsRomanizationLanguage.values.firstWhere(
      widget.romanizationLanguages.contains,
      orElse: () => LyricsRomanizationLanguage.korean,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final centered = widget.alignment == LyricsTextAlignment.centered;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    return FutureBuilder<List<String>>(
      key: ObjectKey(_romanizedLines),
      future: _romanizedLines,
      builder: (context, snapshot) {
        final romanizedLines = widget.romanizationEnabled
            ? snapshot.data
            : null;
        String? romanizedLineAt(int index) {
          if (romanizedLines == null || index >= romanizedLines.length) {
            return null;
          }
          return romanizedLines[index];
        }

        return Container(
          key: const ValueKey('lyrics-animation-preview'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF111715), Color(0xFF030504)],
            ),
            borderRadius: BorderRadius.circular(appCardRadius),
            border: Border.all(color: accent.withValues(alpha: 0.28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LyricsPreviewLine(
                slot: 'previous',
                original: _sourceLines[0],
                romanized: romanizedLineAt(0),
                textAlign: textAlign,
                originalStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.38),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
                romanizedStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.48),
                  fontSize: 12,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 13),
              LyricsAnimationPreviewTransition(
                key: ValueKey(
                  'lyrics-preview-${widget.animationStyle.code}-'
                  '${widget.alignment.name}-$_replayToken',
                ),
                style: widget.animationStyle,
                accent: accent,
                alignment: centered ? Alignment.center : Alignment.centerLeft,
                child: _LyricsPreviewLine(
                  slot: 'active',
                  original: _sourceLines[1],
                  romanized: romanizedLineAt(1),
                  textAlign: textAlign,
                  romanizationGap: 4,
                  originalStyle: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    height: 1.15,
                    fontWeight: FontWeight.w900,
                    shadows: [
                      Shadow(
                        color: accent.withValues(alpha: 0.30),
                        blurRadius: 10,
                      ),
                      Shadow(
                        color: accent.withValues(alpha: 0.14),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                  romanizedStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 13),
              _LyricsPreviewLine(
                slot: 'next',
                original: _sourceLines[2],
                romanized: romanizedLineAt(2),
                textAlign: textAlign,
                originalStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.38),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
                romanizedStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.48),
                  fontSize: 12,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: centered ? Alignment.center : Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('lyrics-preview-replay'),
                  onPressed: () => setState(() => _replayToken++),
                  style: TextButton.styleFrom(foregroundColor: accent),
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: Text(widget.strings.replayAnimation),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LyricsPreviewLine extends StatelessWidget {
  const _LyricsPreviewLine({
    required this.slot,
    required this.original,
    required this.romanized,
    required this.textAlign,
    required this.originalStyle,
    required this.romanizedStyle,
    this.romanizationGap = 2,
  });

  final String slot;
  final String original;
  final String? romanized;
  final TextAlign textAlign;
  final TextStyle originalStyle;
  final TextStyle romanizedStyle;
  final double romanizationGap;

  @override
  Widget build(BuildContext context) {
    final romanizedText = romanized?.trim();
    final showRomanization =
        romanizedText != null &&
        romanizedText.isNotEmpty &&
        romanizedText != original.trim();
    return Column(
      key: ValueKey('lyrics-preview-$slot-pair'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          original,
          key: ValueKey('lyrics-preview-$slot-line'),
          textAlign: textAlign,
          style: originalStyle,
        ),
        if (showRomanization) ...[
          SizedBox(height: romanizationGap),
          Text(
            romanizedText,
            key: ValueKey('lyrics-preview-$slot-romanized-line'),
            textAlign: textAlign,
            style: romanizedStyle,
          ),
        ],
      ],
    );
  }
}

List<String> _lyricsRomanizationPreviewLines(
  LyricsRomanizationLanguage language,
) => switch (language) {
  LyricsRomanizationLanguage.japanese => const [
    'よるが かがやきはじめる',
    'いっしょに このうたを うたう',
    'リズムが またはじまる',
  ],
  LyricsRomanizationLanguage.korean => const [
    '밤이 빛나기 시작해',
    '함께 이 노래를 불러',
    '리듬이 다시 시작돼',
  ],
  LyricsRomanizationLanguage.chinese => const ['夜空开始闪耀', '我们一起唱这首歌', '节奏再次开始'],
  LyricsRomanizationLanguage.cyrillic => const [
    'Ночь начинает сиять',
    'Мы вместе поём эту песню',
    'И ритм начинается снова',
  ],
  LyricsRomanizationLanguage.arabic => const [
    'يبدأ الليل في التألق',
    'نغني هذه الأغنية معًا',
    'ويبدأ الإيقاع من جديد',
  ],
  LyricsRomanizationLanguage.hebrew => const [
    'הלילה מתחיל לזהור',
    'אנחנו שרים יחד',
    'והקצב מתחיל שוב',
  ],
};

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final AppAccent accent;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      key: ValueKey('accent-${accent.code}'),
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(appListCardIconRadius),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 48,
            height: 48,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [accent.seedColor, accent.darkColor],
              ),
              borderRadius: BorderRadius.circular(appListCardIconRadius),
              border: Border.all(
                color: selected ? scheme.onSurface : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: accent.seedColor.withValues(alpha: 0.38),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: selected
                ? Icon(
                    Icons.check_rounded,
                    color: accent.seedColor.computeLuminance() > 0.58
                        ? Colors.black
                        : Colors.white,
                    size: 22,
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// Selector de "Temas de interfaz" completo: clona la apariencia de las
/// grandes apps de música (Apple Music, TIDAL, Spotify y YouTube Music) o
/// restaura la interfaz original de Inutix Music con todos los ajustes
/// previos del usuario (colores, formas, reproductor y efectos).
class InterfaceThemeSelectorSection extends ConsumerWidget {
  const InterfaceThemeSelectorSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      settingsControllerProvider.select(
        (settings) =>
            settings.value?.interfaceTheme ?? AppInterfaceTheme.original,
      ),
    );
    return Column(
      key: const ValueKey('interface-theme-selector'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in AppInterfaceTheme.values) ...[
          _InterfaceThemeOptionCard(
            option: option,
            selected: option == active,
            onTap: option == active
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    unawaited(
                      ref
                          .read(settingsControllerProvider.notifier)
                          .setInterfaceTheme(option),
                    );
                  },
          ),
          if (option != AppInterfaceTheme.values.last)
            const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _InterfaceThemeOptionCard extends StatelessWidget {
  const _InterfaceThemeOptionCard({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppInterfaceTheme option;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? option.primaryAccent.withValues(alpha: 0.14)
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? option.primaryAccent
                  : Theme.of(context).colorScheme.outlineVariant,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              // Mini teléfono con la paleta real de cada app.
              _InterfaceThemePhonePreview(option: option),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            option.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: option.primaryAccent.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            option.badgeLabel,
                            style: TextStyle(
                              // TIDAL's monochrome accent is white; on a light
                              // card it would vanish, so fall back to the
                              // surface ink color in that case.
                              color:
                                  Theme.of(context).brightness ==
                                          Brightness.light &&
                                      option.primaryAccent.computeLuminance() >
                                          0.7
                                  ? Theme.of(context).colorScheme.onSurface
                                  : option.primaryAccent,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      option.subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected
                    ? option.primaryAccent
                    : Theme.of(context).colorScheme.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InterfaceThemePhonePreview extends StatelessWidget {
  const _InterfaceThemePhonePreview({required this.option});

  final AppInterfaceTheme option;

  @override
  Widget build(BuildContext context) {
    final headerLabel = option.isOriginal
        ? 'IM'
        : switch (option) {
            AppInterfaceTheme.appleMusic => 'Inicio',
            AppInterfaceTheme.tidal => 'Home',
            AppInterfaceTheme.spotify => 'Inicio',
            AppInterfaceTheme.youtubeMusic => 'Music',
            AppInterfaceTheme.original => 'IM',
          };
    return Container(
      width: 44,
      height: 84,
      decoration: BoxDecoration(
        color: option.canvasColor,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: option.borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 16,
            alignment: Alignment.center,
            child: Text(
              headerLabel,
              style: TextStyle(
                color: option.onSurfaceColor,
                fontSize: 7.5,
                fontWeight: FontWeight.w800,
                fontFamily: option.displayFontFamily,
              ),
            ),
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 6),
            width: 32,
            height: 26,
            decoration: BoxDecoration(
              color: option.surfaceColor,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: option.borderColor, width: 0.5),
            ),
            child: Icon(
              Icons.music_note_rounded,
              size: 13,
              color: option.primaryAccent,
            ),
          ),
          const Spacer(),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            height: 12,
            decoration: BoxDecoration(
              color: option.chromeColor,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Container(
            height: 12,
            decoration: BoxDecoration(
              color: option.chromeColor,
              border: Border(
                top: BorderSide(color: option.borderColor, width: 0.5),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (var index = 0; index < 4; index++)
                  Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: index == 0
                          ? option.primaryAccent
                          : option.mutedTextColor.withValues(alpha: 0.6),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

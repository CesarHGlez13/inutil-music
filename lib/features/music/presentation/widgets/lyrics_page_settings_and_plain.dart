part of 'lyrics_page.dart';

enum _LyricsSettingsAction { selectLines, shareMoment }

class _LyricsSettingsMenu extends ConsumerWidget {
  const _LyricsSettingsMenu({
    required this.onSelectLines,
    required this.onShareMoment,
  });

  final VoidCallback onSelectLines;
  final VoidCallback onShareMoment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final settings = ref.watch(settingsControllerProvider).value;
    final lyrics = ref.watch(currentLyricsDocumentProvider);
    final offset = ref.watch(lyricsOffsetControllerProvider);
    final offsetController = ref.read(lyricsOffsetControllerProvider.notifier);
    final settingsController = ref.read(settingsControllerProvider.notifier);
    final translationEnabled = settings?.lyricsTranslationEnabled == true;
    final translation = translationEnabled
        ? ref.watch(currentLyricsTranslationProvider)
        : null;
    final foreground = AppColors.menuForegroundFor(context);
    final canTranslate =
        lyrics != null && lyrics.hasContent && !lyrics.instrumental;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('lyrics-settings-menu'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.lyricsSettings,
                    style: Theme.of(
                      context,
                    ).textTheme.titleLarge?.copyWith(color: foreground),
                  ),
                ),
                IconButton(
                  key: const ValueKey('lyrics-settings-close'),
                  tooltip: strings.close,
                  color: foreground,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              strings.lyricsOffset,
              style: TextStyle(color: foreground, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              lyrics?.hasSyncedLyrics == true
                  ? strings.lyricsOffsetHint
                  : strings.lyricsOffsetUnavailable,
              style: TextStyle(color: foreground.withValues(alpha: .7)),
            ),
            if (lyrics?.hasSyncedLyrics == true) ...[
              const SizedBox(height: 12),
              Center(
                child: _LyricsOffsetControls(
                  offset: offset,
                  onDecrease: offset > LyricsOffsetController.minimum
                      ? offsetController.decrease
                      : null,
                  onIncrease: offset < LyricsOffsetController.maximum
                      ? offsetController.increase
                      : null,
                  onReset: offsetController.reset,
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Divider(),
            Row(
              children: [
                Icon(Icons.opacity_rounded, size: 18, color: foreground),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    strings.lyricsBackdropOpacity,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${((settings?.lyricsBackdropOpacity ?? 0.3) * 100).round()}%',
                  style: TextStyle(
                    color: foreground.withValues(alpha: 0.78),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              strings.lyricsBackdropOpacityHint,
              style: TextStyle(
                color: foreground.withValues(alpha: .7),
                fontSize: 12.5,
              ),
            ),
            Slider(
              key: const ValueKey('lyrics-menu-backdrop-opacity-slider'),
              value: (settings?.lyricsBackdropOpacity ?? 0.3).clamp(0.15, 0.95),
              min: 0.15,
              max: 0.95,
              divisions: 16,
              onChanged: settings == null
                  ? null
                  : (value) => unawaited(
                      settingsController.setLyricsBackdropOpacity(value),
                    ),
            ),
            const SizedBox(height: 8),
            const Divider(),
            Text(
              strings.lyricsAnimation,
              style: TextStyle(color: foreground, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              key: const ValueKey('lyrics-menu-animation-options'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final style in LyricsAnimationStyle.values)
                  ChoiceChip(
                    selected:
                        (settings?.lyricsAnimationStyle ??
                            LyricsAnimationStyle.smooth) ==
                        style,
                    label: Text(strings.lyricsAnimationLabel(style)),
                    onSelected: settings == null
                        ? null
                        : (_) => unawaited(
                            settingsController.setLyricsAnimationStyle(style),
                          ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(),
            Text(
              strings.lyricsAlignment,
              style: TextStyle(color: foreground, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<LyricsTextAlignment>(
                key: const ValueKey('lyrics-menu-alignment-options'),
                selected: {
                  settings?.lyricsTextAlignment ?? LyricsTextAlignment.normal,
                },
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
                onSelectionChanged: settings == null
                    ? null
                    : (selection) => unawaited(
                        settingsController.setLyricsTextAlignment(
                          selection.first,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            const Divider(),
            SwitchListTile(
              key: const ValueKey('lyrics-menu-romanization-toggle'),
              contentPadding: EdgeInsets.zero,
              value: settings?.lyricsRomanizationEnabled == true,
              title: Text(
                strings.romanizeLyrics,
                style: TextStyle(color: foreground),
              ),
              subtitle: Text(
                strings.romanizeLyricsSummary,
                style: TextStyle(color: foreground.withValues(alpha: .7)),
              ),
              onChanged: settings == null
                  ? null
                  : (enabled) => unawaited(
                      settingsController.setLyricsRomanizationEnabled(enabled),
                    ),
            ),
            SwitchListTile(
              key: const ValueKey('lyrics-menu-translation-toggle'),
              contentPadding: EdgeInsets.zero,
              value: translationEnabled,
              title: Text(
                strings.translateLyrics,
                style: TextStyle(color: foreground),
              ),
              subtitle: Text(
                strings.translateLyricsSummary,
                style: TextStyle(color: foreground.withValues(alpha: .7)),
              ),
              onChanged:
                  settings == null || (!canTranslate && !translationEnabled)
                  ? null
                  : (enabled) => unawaited(
                      settingsController.setLyricsTranslationEnabled(enabled),
                    ),
            ),
            if (canTranslate && translation != null)
              translation.when(
                skipLoadingOnRefresh: false,
                loading: () => Row(
                  children: [
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        strings.lyricsTranslationLoading,
                        style: TextStyle(color: foreground),
                      ),
                    ),
                  ],
                ),
                error: (_, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.lyricsTranslationError,
                      style: TextStyle(color: foreground.withValues(alpha: .7)),
                    ),
                    TextButton(
                      key: const ValueKey('lyrics-translation-retry'),
                      onPressed: () =>
                          ref.invalidate(currentLyricsTranslationProvider),
                      child: Text(strings.retry),
                    ),
                  ],
                ),
                data: (view) => view?.alreadyInTargetLanguage == true
                    ? Text(
                        strings.lyricsAlreadyInAppLanguage,
                        style: TextStyle(
                          color: foreground.withValues(alpha: .7),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            const Divider(),
            ListTile(
              key: const ValueKey('lyrics-menu-share-lines'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.ios_share_rounded, color: foreground),
              title: Text(
                strings.lyricsShareTitle,
                style: TextStyle(color: foreground),
              ),
              subtitle: Text(
                strings.lyricsShareSelectHint,
                style: TextStyle(color: foreground.withValues(alpha: .7)),
              ),
              enabled: canTranslate,
              onTap: canTranslate ? onSelectLines : null,
            ),
            if (ref.watch(momentClipExportServiceProvider).isSupported)
              ListTile(
                key: const ValueKey('lyrics-menu-share-moment'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.movie_creation_outlined, color: foreground),
                title: Text(
                  strings.shareMoment,
                  style: TextStyle(color: foreground),
                ),
                subtitle: Text(
                  strings.shareMomentSubtitle,
                  style: TextStyle(color: foreground.withValues(alpha: .7)),
                ),
                onTap: onShareMoment,
              ),
          ],
        ),
      ),
    );
  }
}

class _LyricsOffsetControls extends ConsumerWidget {
  const _LyricsOffsetControls({
    required this.offset,
    required this.onDecrease,
    required this.onIncrease,
    required this.onReset,
  });

  final Duration offset;
  final VoidCallback? onDecrease;
  final VoidCallback? onIncrease;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final accent = Theme.of(context).colorScheme.primary;
    final opaqueSurface = AppColors.menuBackgroundFor(context);
    final border = AppColors.menuBorderFor(context);
    final subtleTextAccent = Color.alphaBlend(
      accent.withValues(alpha: 0.08),
      AppColors.menuForegroundFor(context),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = opaqueSurface.withValues(alpha: isDark ? 0.62 : 0.72);
    final seconds = offset.inMilliseconds / 1000;
    final formatted =
        '${seconds >= 0 ? '+' : ''}${seconds.toStringAsFixed(2)} s';

    return Semantics(
      container: true,
      label: strings.lyricsOffset,
      value: formatted,
      child: Container(
        key: const ValueKey('lyrics-offset-control'),
        height: 48,
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: border),
          boxShadow: [
            BoxShadow(
              color: isDark ? const Color(0x48000000) : const Color(0x20000000),
              blurRadius: 12,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 48,
              child: IconButton(
                key: const ValueKey('lyrics-offset-decrease'),
                tooltip: strings.choose(
                  'Atrasar letra 0.50 segundos',
                  'Delay lyrics by 0.50 seconds',
                ),
                padding: EdgeInsets.zero,
                iconSize: 19,
                color: accent,
                icon: const Icon(Icons.remove_rounded),
                onPressed: onDecrease,
              ),
            ),
            SizedBox(
              width: 92,
              height: 40,
              child: Semantics(
                label: strings.resetLyricsOffset,
                value: formatted,
                button: true,
                enabled: offset != Duration.zero,
                excludeSemantics: true,
                child: Tooltip(
                  message: strings.resetLyricsOffset,
                  child: TextButton(
                    key: const ValueKey('lyrics-offset-reset'),
                    onPressed: offset == Duration.zero ? null : onReset,
                    style: TextButton.styleFrom(
                      foregroundColor: accent,
                      disabledForegroundColor: accent.withValues(alpha: 0.54),
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(92, 40),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (offset != Duration.zero) ...[
                            const Icon(Icons.restart_alt_rounded, size: 15),
                            const SizedBox(width: 3),
                          ],
                          Text(
                            formatted,
                            key: const ValueKey('lyrics-offset-value'),
                            maxLines: 1,
                            style: TextStyle(
                              color: offset == Duration.zero
                                  ? subtleTextAccent.withValues(alpha: 0.72)
                                  : subtleTextAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox.square(
              dimension: 48,
              child: IconButton(
                key: const ValueKey('lyrics-offset-increase'),
                tooltip: strings.choose(
                  'Adelantar letra 0.50 segundos',
                  'Advance lyrics by 0.50 seconds',
                ),
                padding: EdgeInsets.zero,
                iconSize: 19,
                color: accent,
                icon: const Icon(Icons.add_rounded),
                onPressed: onIncrease,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlainLyricsView extends ConsumerWidget {
  const _PlainLyricsView({
    required this.lyrics,
    required this.romanizedLyrics,
    required this.sourceFooter,
    required this.lyricsCentered,
    required this.selectingLines,
    required this.selectedLines,
    required this.onSelectLine,
    this.isTranslation = false,
  });

  final String lyrics;
  final String? romanizedLyrics;
  final bool isTranslation;
  final String sourceFooter;
  final bool lyricsCentered;
  final bool selectingLines;
  final Set<int> selectedLines;
  final ValueChanged<int> onSelectLine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final typography = _lyricsTypographyFor(context);
    final accent = AppColors.downloadAccentFor(context);
    final fontFamily = DefaultTextStyle.of(context).style.fontFamily;
    final displayedLyrics = lyricsCentered
        ? lyrics.split('\n').map((line) => line.trim()).join('\n')
        : lyrics;
    final trimmedRomanization = romanizedLyrics?.trim();
    final showRomanization =
        trimmedRomanization != null &&
        trimmedRomanization.isNotEmpty &&
        trimmedRomanization != lyrics.trim();
    final displayedRomanization = showRomanization
        ? (lyricsCentered
              ? trimmedRomanization
                    .split('\n')
                    .map((line) => line.trim())
                    .join('\n')
              : trimmedRomanization)
        : null;
    final originalLines = displayedLyrics.split('\n');
    final romanizedLines = displayedRomanization?.split('\n');
    final canPairLines =
        romanizedLines != null && romanizedLines.length == originalLines.length;
    final originalStyle = TextStyle(
      fontFamily: fontFamily,
      color: Colors.white.withValues(alpha: 0.9),
      fontSize: typography.plain,
      height: 1.38,
      fontWeight: FontWeight.w800,
      shadows: [
        Shadow(color: accent.withValues(alpha: 0.16), blurRadius: 12),
        Shadow(color: accent.withValues(alpha: 0.06), blurRadius: 24),
      ],
    );
    final romanizedStyle = TextStyle(
      fontFamily: fontFamily,
      color: Colors.white.withValues(alpha: 0.62),
      fontSize: typography.plain * 0.62,
      height: 1.36,
      fontWeight: FontWeight.w600,
    );
    final horizontalPadding =
        AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
        ? 16.0
        : 28.0;
    return SingleChildScrollView(
      key: const ValueKey('plain-lyrics-scroll'),
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        26,
        horizontalPadding,
        selectingLines ? 132 : 48,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.24),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    strings.lyricsUnsynced,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _LyricsSourceAttribution(source: sourceFooter, placement: 'top'),
          const SizedBox(height: 24),
          Column(
            key: const ValueKey('plain-lyrics-text'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: canPairLines
                ? [
                    for (var index = 0; index < originalLines.length; index++)
                      _LyricsPlainSelectionTarget(
                        key: ValueKey('plain-lyrics-line-$index'),
                        selecting: selectingLines,
                        selected: selectedLines.contains(index),
                        onSelect: () => onSelectLine(index),
                        child: _PlainLyricLine(
                          key: ValueKey('plain-lyrics-pair-$index'),
                          originalKey: ValueKey('plain-lyrics-original-$index'),
                          romanizationKey: ValueKey(
                            'plain-lyrics-${isTranslation ? 'translation' : 'romanization'}-$index',
                          ),
                          original: originalLines[index],
                          romanized: romanizedLines[index],
                          textAlign: lyricsCentered
                              ? TextAlign.center
                              : TextAlign.start,
                          originalStyle: originalStyle,
                          romanizedStyle: romanizedStyle,
                        ),
                      ),
                  ]
                : selectingLines
                ? [
                    for (var index = 0; index < originalLines.length; index++)
                      _LyricsPlainSelectionTarget(
                        key: ValueKey('plain-lyrics-line-$index'),
                        selecting: true,
                        selected: selectedLines.contains(index),
                        onSelect: () => onSelectLine(index),
                        child: Text(
                          originalLines[index],
                          key: ValueKey('plain-lyrics-original-$index'),
                          textAlign: lyricsCentered
                              ? TextAlign.center
                              : TextAlign.start,
                          style: originalStyle,
                        ),
                      ),
                  ]
                : [
                    LayoutBuilder(
                      builder: (context, constraints) => GestureDetector(
                        onLongPressStart: (details) {
                          // Keep the existing paragraph layout until selection
                          // starts. Hit testing runs only for this gesture and
                          // also handles a source line wrapping on screen.
                          final painter = TextPainter(
                            text: TextSpan(
                              text: displayedLyrics,
                              style: DefaultTextStyle.of(
                                context,
                              ).style.merge(originalStyle),
                            ),
                            textDirection: Directionality.of(context),
                            textAlign: lyricsCentered
                                ? TextAlign.center
                                : TextAlign.start,
                            textScaler: MediaQuery.textScalerOf(context),
                            locale: Localizations.maybeLocaleOf(context),
                          );
                          try {
                            painter.layout(maxWidth: constraints.maxWidth);
                            final position = painter.getPositionForOffset(
                              details.localPosition,
                            );
                            final index =
                                displayedLyrics
                                    .substring(
                                      0,
                                      position.offset.clamp(
                                        0,
                                        displayedLyrics.length,
                                      ),
                                    )
                                    .split('\n')
                                    .length -
                                1;
                            onSelectLine(index);
                          } finally {
                            painter.dispose();
                          }
                        },
                        child: Text(
                          key: const ValueKey('plain-lyrics-original'),
                          displayedLyrics,
                          textAlign: lyricsCentered
                              ? TextAlign.center
                              : TextAlign.start,
                          style: originalStyle,
                        ),
                      ),
                    ),
                  ],
          ),
          if (displayedRomanization != null && !canPairLines) ...[
            const SizedBox(height: 12),
            Text(
              key: ValueKey(
                'plain-lyrics-${isTranslation ? 'translation' : 'romanization'}',
              ),
              displayedRomanization,
              textAlign: lyricsCentered ? TextAlign.center : TextAlign.start,
              style: romanizedStyle,
            ),
          ],
          const SizedBox(height: 32),
          _LyricsSourceAttribution(source: sourceFooter, placement: 'bottom'),
        ],
      ),
    );
  }
}

class _LyricsPlainSelectionTarget extends StatelessWidget {
  const _LyricsPlainSelectionTarget({
    super.key,
    required this.selecting,
    required this.selected,
    required this.onSelect,
    required this.child,
  });

  final bool selecting;
  final bool selected;
  final VoidCallback onSelect;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selecting && selected,
    button: true,
    onLongPress: onSelect,
    onTap: selecting ? onSelect : null,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onLongPress: onSelect,
      onTap: selecting ? onSelect : null,
      child: _LyricsLineSelectionDecoration(
        selecting: selecting,
        selected: selected,
        child: child,
      ),
    ),
  );
}

/// Paint-only selection state preserves the cached lyric row measurements.
class _LyricsLineSelectionDecoration extends StatelessWidget {
  const _LyricsLineSelectionDecoration({
    required this.selecting,
    required this.selected,
    required this.child,
  });

  final bool selecting;
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!selecting) return child;
    final accent = AppColors.downloadAccentFor(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected
            ? accent.withValues(alpha: 0.22)
            : const Color(0x08FFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected
              ? accent.withValues(alpha: 0.85)
              : const Color(0x14FFFFFF),
        ),
      ),
      child: child,
    );
  }
}

class _LyricsSourceAttribution extends StatelessWidget {
  const _LyricsSourceAttribution({
    required this.source,
    required this.placement,
  });

  final String source;
  final String placement;

  @override
  Widget build(BuildContext context) {
    return Text(
      source,
      key: ValueKey('lyrics-source-$placement'),
      textAlign: TextAlign.center,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.42),
        fontSize: 11,
        height: 1.25,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _SyncedLyricsGuidance extends StatelessWidget {
  const _SyncedLyricsGuidance({
    required this.source,
    required this.placement,
    required this.seekHint,
  });

  final String source;
  final String placement;
  final String seekHint;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LyricsSourceAttribution(source: source, placement: placement),
        const SizedBox(height: 6),
        Text(
          key: ValueKey('lyrics-seek-hint-$placement'),
          seekHint,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.52),
            fontSize: 12,
            height: 1.25,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _PlainLyricLine extends StatelessWidget {
  const _PlainLyricLine({
    required this.originalKey,
    required this.romanizationKey,
    required this.original,
    required this.romanized,
    required this.textAlign,
    required this.originalStyle,
    required this.romanizedStyle,
    super.key,
  });

  final Key originalKey;
  final Key romanizationKey;
  final String original;
  final String romanized;
  final TextAlign textAlign;
  final TextStyle originalStyle;
  final TextStyle romanizedStyle;

  @override
  Widget build(BuildContext context) {
    final trimmedRomanization = romanized.trim();
    final showRomanization =
        trimmedRomanization.isNotEmpty &&
        trimmedRomanization != original.trim();
    final semanticLabel = showRomanization
        ? '$original\n$trimmedRomanization'
        : original;
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              original,
              key: originalKey,
              textAlign: textAlign,
              style: originalStyle,
            ),
            if (showRomanization) ...[
              const SizedBox(height: 4),
              Text(
                trimmedRomanization,
                key: romanizationKey,
                textAlign: textAlign,
                style: romanizedStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LyricsMessage extends StatelessWidget {
  const _LyricsMessage({
    required this.icon,
    required this.message,
    this.loading = false,
    this.actionLabel,
    this.actionIcon = Icons.refresh_rounded,
    this.onAction,
    this.footer,
  });

  final IconData icon;
  final String message;
  final bool loading;
  final String? actionLabel;
  final IconData actionIcon;
  final VoidCallback? onAction;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading)
              const SizedBox.square(
                dimension: 38,
                child: CircularProgressIndicator(strokeWidth: 4),
              )
            else
              icon == Icons.lyrics_outlined
                  ? IconTheme(
                      data: IconThemeData(
                        size: 52,
                        color: AppColors.downloadAccentFor(context),
                      ),
                      child: const PlayerLyricsIcon(),
                    )
                  : Icon(
                      icon,
                      size: 52,
                      color: AppColors.downloadAccentFor(context),
                    ),
            const SizedBox(height: 18),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.downloadAccentFor(context),
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  side: BorderSide(
                    color: AppColors.downloadAccentFor(
                      context,
                    ).withValues(alpha: 0.72),
                  ),
                ),
                icon: Icon(actionIcon),
                label: Text(actionLabel!),
              ),
            ],
            if (footer != null) ...[
              const SizedBox(height: 18),
              Text(
                footer!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.42),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _formatLyricsDuration(Duration duration) {
  final totalSeconds = duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

double _measureSyncedLyricsGuidanceExtent({
  required String source,
  required String seekHint,
  required double contentWidth,
  required String? fontFamily,
  required TextScaler textScaler,
  required TextDirection textDirection,
  required Locale? locale,
}) {
  final sourceHeight = _measureTextHeight(
    text: source,
    style: TextStyle(
      fontFamily: fontFamily,
      fontSize: 11,
      height: 1.25,
      fontWeight: FontWeight.w700,
    ),
    maxWidth: contentWidth,
    textScaler: textScaler,
    textDirection: textDirection,
    locale: locale,
  );
  final hintHeight = _measureTextHeight(
    text: seekHint,
    style: TextStyle(
      fontFamily: fontFamily,
      fontSize: 12,
      height: 1.25,
      fontWeight: FontWeight.w700,
    ),
    maxWidth: contentWidth,
    textScaler: textScaler,
    textDirection: textDirection,
    locale: locale,
  );
  return (sourceHeight + 6 + hintHeight).ceilToDouble();
}

double _measureTextHeight({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required TextScaler textScaler,
  required TextDirection textDirection,
  required Locale? locale,
}) => measureLyricsParagraphHeight(
  text: text,
  style: style,
  maxWidth: maxWidth,
  textDirection: textDirection,
  textScaler: textScaler,
  locale: locale,
);

String? _displayedRomanization(String originalText, String? romanizedText) {
  final trimmed = romanizedText?.trim();
  if (trimmed == null || trimmed.isEmpty || trimmed == originalText.trim()) {
    return null;
  }
  return trimmed;
}

int _activeTimelineEntryIndex(
  List<_LyricsTimelineEntry> entries,
  Duration effectivePosition,
) {
  var low = 0;
  var high = entries.length - 1;
  var result = -1;
  final target = effectivePosition.inMilliseconds;
  while (low <= high) {
    final middle = low + ((high - low) >> 1);
    if (entries[middle].timestamp.inMilliseconds <= target) {
      result = middle;
      low = middle + 1;
    } else {
      high = middle - 1;
    }
  }
  return result;
}

/// Full-bleed looping Spotify Canvas (or animated artwork fallback) rendered
/// behind the synced lyrics screen on both mobile and desktop.
class _LyricsCanvasBackground extends ConsumerWidget {
  const _LyricsCanvasBackground();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canvasEnabled = ref.watch(
      settingsControllerProvider.select(
        (s) =>
            (s.value?.spotifyCanvasEnabled ?? true) ||
            (s.value?.animatedArtworkEnabled ?? true),
      ),
    );
    if (!canvasEnabled) {
      return const SizedBox.shrink();
    }

    // Select only metadata/status fields so 200ms position ticks never
    // rebuild the full-screen Canvas backdrop 5x/second.
    final playback = ref.watch(
      playerControllerProvider.select((p) {
        final s = p.value;
        if (s == null) return null;
        return (
          status: s.status,
          trackId: s.trackId,
          sourceUrl: s.sourceUrl,
          title: s.title,
          artist: s.artist,
          thumbnailUrl: s.thumbnailUrl,
          duration: s.duration,
        );
      }),
    );
    if (playback == null ||
        playback.status == PlayerStatus.idle ||
        playback.status == PlayerStatus.failed) {
      return const SizedBox.shrink();
    }

    final isPlaying = playback.status == PlayerStatus.playing;
    final visualCache = ref.watch(playbackVisualCacheProvider);
    final artwork = ref.watch(playbackArtworkProvider);
    final artworkSource = artwork.source ?? playback.thumbnailUrl;
    final artworkFallback = artwork.fallback;
    final visualIdentity =
        playback.trackId ??
        playback.sourceUrl ??
        '${playback.title ?? ''}|${playback.artist ?? ''}';

    final canvasTrack = SpotifyCanvasTrack(
      playback.title ?? '',
      playback.artist ?? '',
      playback.duration ?? Duration.zero,
    );
    final spotifyCanvasAsync = ref.watch(spotifyCanvasUrlProvider(canvasTrack));
    final spotifyCanvasUrl = spotifyCanvasAsync.value;
    final fallbackVideoPreviewUrl =
        spotifyCanvasUrl == null && !spotifyCanvasAsync.isLoading
        ? ref
              .watch(
                trackVideoPreviewProvider((
                  title: playback.title ?? '',
                  artist: playback.artist ?? '',
                  videoId: playback.trackId,
                )),
              )
              .value
              ?.videoUrl
        : null;
    final effectiveVideoUrl = spotifyCanvasUrl ?? fallbackVideoPreviewUrl;
    final playableUri =
        (effectiveVideoUrl != null
            ? visualCache.videoFileFor(visualIdentity, effectiveVideoUrl)
            : null) ??
        effectiveVideoUrl;

    final disableAnimations =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);

    if (playableUri != null) {
      return SpotifyCanvasVideo(
        key: const ValueKey('lyrics-canvas-video'),
        url: playableUri,
        isPlaying: isPlaying,
        identity: visualIdentity,
        revealDuration: disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 650),
        revealCurve: Curves.easeInOutCubic,
      );
    }

    if (artworkSource?.trim().isNotEmpty == true) {
      return Opacity(
        opacity: 0.46,
        child: SourceImage(
          key: ValueKey('lyrics-canvas-artwork-$visualIdentity'),
          source: artworkSource,
          fallbackSource: artworkFallback,
          fit: BoxFit.cover,
          cacheWidth: 960,
          fallback: const SizedBox.shrink(),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

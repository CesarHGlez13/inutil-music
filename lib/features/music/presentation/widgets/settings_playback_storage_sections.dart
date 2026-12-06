part of 'settings_panel.dart';

class _SleepTimerDurationDialog extends StatefulWidget {
  const _SleepTimerDurationDialog({
    required this.initialDuration,
    required this.strings,
  });

  final Duration initialDuration;
  final AppStrings strings;

  @override
  State<_SleepTimerDurationDialog> createState() =>
      _SleepTimerDurationDialogState();
}

class _SleepTimerDurationDialogState extends State<_SleepTimerDurationDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialDuration.inMinutes.toString(),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AppAlertDialog(
      title: Text(strings.timerDuration),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: strings.timerMinutes(30),
          prefixIcon: const Icon(Icons.timer_outlined),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(strings.startTimer),
        ),
      ],
    );
  }
}

class _SleepTimerSettingsScope extends ConsumerWidget {
  const _SleepTimerSettingsScope({
    required this.strings,
    required this.onCustomDuration,
  });

  final AppStrings strings;
  final ValueChanged<SleepTimerState> onCustomDuration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sleepTimerControllerProvider);
    final controller = ref.read(sleepTimerControllerProvider.notifier);
    return _SleepTimerSettings(
      state: state,
      strings: strings,
      onEnabledChanged: controller.setEnabled,
      onDurationSelected: controller.selectDuration,
      onCustomDuration: () => onCustomDuration(state),
    );
  }
}

class _SleepTimerSettings extends StatelessWidget {
  const _SleepTimerSettings({
    required this.state,
    required this.strings,
    required this.onEnabledChanged,
    required this.onDurationSelected,
    required this.onCustomDuration,
  });

  static const _presets = [
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 60),
  ];

  final SleepTimerState state;
  final AppStrings strings;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<Duration> onDurationSelected;
  final VoidCallback onCustomDuration;

  @override
  Widget build(BuildContext context) {
    final customSelected = !_presets.contains(state.selectedDuration);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: _SettingsItemSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              value: state.isActive,
              onChanged: onEnabledChanged,
              secondary: const Icon(Icons.bedtime_rounded),
              title: Text(
                strings.automaticShutdown,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text(
                state.isActive
                    ? strings.sleepTimerRemaining(state.remaining)
                    : strings.sleepTimerOff,
                style: appListCardSubtitleStyle(context),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: state.isActive
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              for (
                                var index = 0;
                                index < _presets.length;
                                index++
                              ) ...[
                                if (index > 0) const SizedBox(width: 8),
                                Expanded(
                                  child: _PlaybackOptionButton(
                                    selected:
                                        state.selectedDuration ==
                                        _presets[index],
                                    inactiveIcon: Icons.schedule_rounded,
                                    label: strings.timerMinutes(
                                      _presets[index].inMinutes,
                                    ),
                                    onTap: () =>
                                        onDurationSelected(_presets[index]),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          _PlaybackOptionButton(
                            selected: customSelected,
                            inactiveIcon: Icons.tune_rounded,
                            label: strings.customDuration,
                            onTap: onCustomDuration,
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _CrossfadeSettings extends StatelessWidget {
  const _CrossfadeSettings({
    required this.enabled,
    required this.duration,
    required this.strings,
    required this.onEnabledChanged,
    required this.onDurationSelected,
    super.key,
  });

  final bool enabled;
  final Duration duration;
  final AppStrings strings;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<Duration> onDurationSelected;

  @override
  Widget build(BuildContext context) {
    final desktopLayout =
        AppPlatform.isDesktop &&
        Theme.of(context).platform != TargetPlatform.android;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopLayout ? double.infinity : 520,
      ),
      child: _SettingsItemSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              key: const ValueKey('settings-crossfade-switch'),
              value: enabled,
              onChanged: onEnabledChanged,
              secondary: const Icon(Icons.multitrack_audio_rounded),
              title: Text(
                strings.crossfade,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: Text(
                strings.crossfadeSummary,
                style: appListCardSubtitleStyle(context),
              ),
            ),
            AnimatedSwitcher(
              key: const ValueKey('settings-crossfade-options-transition'),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              reverseDuration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => ClipRect(
                child: SizeTransition(
                  sizeFactor: animation,
                  alignment: Alignment.topCenter,
                  child: FadeTransition(opacity: animation, child: child),
                ),
              ),
              child: enabled
                  ? Padding(
                      key: const ValueKey('settings-crossfade-options'),
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: _CrossfadeDurationSlider(
                        duration: duration,
                        strings: strings,
                        onDurationSelected: onDurationSelected,
                      ),
                    )
                  : const SizedBox.shrink(
                      key: ValueKey('settings-crossfade-options-hidden'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SkipSilenceSettings extends StatelessWidget {
  const _SkipSilenceSettings({
    required this.enabled,
    required this.strings,
    required this.onEnabledChanged,
    super.key,
  });

  final bool enabled;
  final AppStrings strings;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) {
    final desktopLayout =
        AppPlatform.isDesktop &&
        Theme.of(context).platform != TargetPlatform.android;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: desktopLayout ? double.infinity : 520,
      ),
      child: _SettingsItemSurface(
        child: SwitchListTile.adaptive(
          key: const ValueKey('settings-skip-silence-switch'),
          value: enabled,
          onChanged: onEnabledChanged,
          secondary: const Icon(Icons.fast_forward_rounded),
          title: Text(
            strings.skipSilence,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          subtitle: Text(
            strings.skipSilenceSummary,
            style: appListCardSubtitleStyle(context),
          ),
        ),
      ),
    );
  }
}

class _CrossfadeDurationSlider extends StatefulWidget {
  const _CrossfadeDurationSlider({
    required this.duration,
    required this.strings,
    required this.onDurationSelected,
  });

  final Duration duration;
  final AppStrings strings;
  final ValueChanged<Duration> onDurationSelected;

  @override
  State<_CrossfadeDurationSlider> createState() =>
      _CrossfadeDurationSliderState();
}

class _CrossfadeDurationSliderState extends State<_CrossfadeDurationSlider> {
  static const _thumbDiameter = 18.0;
  static const _trackHeight = 3.0;
  static const _labelTargetWidth = 48.0;

  int? _dragPreviewIndex;
  bool _isDragging = false;

  @override
  Widget build(BuildContext context) {
    final durations = supportedCrossfadeDurations;
    const labeledSeconds = [1, 5, 10, 15];
    final committedIndex = durations
        .indexOf(widget.duration)
        .clamp(0, durations.length - 1);
    final selectedIndex = (_dragPreviewIndex ?? committedIndex).clamp(
      0,
      durations.length - 1,
    );
    final accent = AppColors.downloadAccentFor(context);
    final inactive = AppColors.menuInactiveSliderFor(context);
    final selected = durations[selectedIndex];
    final increasedIndex = (selectedIndex + 1).clamp(0, durations.length - 1);
    final decreasedIndex = (selectedIndex - 1).clamp(0, durations.length - 1);
    final motionDuration =
        MediaQuery.disableAnimationsOf(context) || _isDragging
        ? Duration.zero
        : const Duration(milliseconds: 150);

    void previewIndex(int index) {
      final nextIndex = index.clamp(0, durations.length - 1);
      if (_dragPreviewIndex != nextIndex) {
        setState(() => _dragPreviewIndex = nextIndex);
      }
    }

    void commitIndex(int index) {
      final next = durations[index.clamp(0, durations.length - 1)];
      if (_dragPreviewIndex != null) {
        setState(() => _dragPreviewIndex = null);
      }
      if (next != widget.duration) {
        widget.onDurationSelected(next);
      }
    }

    return Semantics(
      container: true,
      slider: true,
      label: widget.strings.crossfadeDuration,
      value: widget.strings.secondsShort(selected.inSeconds),
      increasedValue: widget.strings.secondsShort(
        durations[increasedIndex].inSeconds,
      ),
      decreasedValue: widget.strings.secondsShort(
        durations[decreasedIndex].inSeconds,
      ),
      onIncrease: selectedIndex < durations.length - 1
          ? () => commitIndex(selectedIndex + 1)
          : null,
      onDecrease: selectedIndex > 0
          ? () => commitIndex(selectedIndex - 1)
          : null,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.strings.crossfadeDuration,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: AppColors.contentSubtitleFor(context),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                AnimatedSwitcher(
                  duration: motionDuration,
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: Text(
                    key: ValueKey(
                      'settings-crossfade-current-${selected.inSeconds}s',
                    ),
                    widget.strings.secondsShort(selected.inSeconds),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            SizedBox(
              key: const ValueKey('settings-crossfade-duration-slider'),
              height: 48,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final thumbRadius = _thumbDiameter / 2;
                  final usableWidth = (width - _thumbDiameter).clamp(
                    1.0,
                    double.infinity,
                  );
                  final selectedFraction =
                      selectedIndex / (durations.length - 1);
                  final thumbLeft = usableWidth * selectedFraction;
                  final trackTop = (constraints.maxHeight - _trackHeight) / 2;
                  final thumbTop = (constraints.maxHeight - _thumbDiameter) / 2;

                  int indexForPosition(double dx) {
                    final fraction = ((dx - thumbRadius) / usableWidth).clamp(
                      0.0,
                      1.0,
                    );
                    return (fraction * (durations.length - 1)).round();
                  }

                  KeyEventResult handleKeyEvent(
                    FocusNode node,
                    KeyEvent event,
                  ) {
                    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                        event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      commitIndex(selectedIndex - 1);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      commitIndex(selectedIndex + 1);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.home) {
                      commitIndex(0);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.end) {
                      commitIndex(durations.length - 1);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  }

                  return Focus(
                    onKeyEvent: handleKeyEvent,
                    child: Builder(
                      builder: (focusContext) {
                        final focused = Focus.of(focusContext).hasFocus;
                        return AnimatedContainer(
                          duration: motionDuration,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: focused
                                  ? accent.withValues(alpha: 0.7)
                                  : Colors.transparent,
                            ),
                          ),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapDown: (_) {
                                Focus.of(focusContext).requestFocus();
                              },
                              onTapUp: (details) {
                                commitIndex(
                                  indexForPosition(details.localPosition.dx),
                                );
                              },
                              onHorizontalDragStart: (details) {
                                Focus.of(focusContext).requestFocus();
                                setState(() {
                                  _isDragging = true;
                                  _dragPreviewIndex = indexForPosition(
                                    details.localPosition.dx,
                                  );
                                });
                              },
                              onHorizontalDragUpdate: (details) => previewIndex(
                                indexForPosition(details.localPosition.dx),
                              ),
                              onHorizontalDragEnd: (_) {
                                final preview =
                                    _dragPreviewIndex ?? committedIndex;
                                setState(() => _isDragging = false);
                                commitIndex(preview);
                              },
                              onHorizontalDragCancel: () {
                                if (_isDragging || _dragPreviewIndex != null) {
                                  setState(() {
                                    _isDragging = false;
                                    _dragPreviewIndex = null;
                                  });
                                }
                              },
                              child: Stack(
                                children: [
                                  Positioned(
                                    left: thumbRadius,
                                    right: thumbRadius,
                                    top: trackTop,
                                    height: _trackHeight,
                                    child: DecoratedBox(
                                      key: const ValueKey(
                                        'settings-crossfade-duration-track',
                                      ),
                                      decoration: BoxDecoration(
                                        color: inactive,
                                        borderRadius: BorderRadius.circular(
                                          _trackHeight / 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  AnimatedPositioned(
                                    key: const ValueKey(
                                      'settings-crossfade-duration-fill',
                                    ),
                                    duration: motionDuration,
                                    curve: Curves.easeOutCubic,
                                    left: thumbRadius,
                                    top: trackTop,
                                    width: usableWidth * selectedFraction,
                                    height: _trackHeight,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: accent,
                                        borderRadius: BorderRadius.circular(
                                          _trackHeight / 2,
                                        ),
                                      ),
                                    ),
                                  ),
                                  for (
                                    var index = 0;
                                    index < durations.length;
                                    index++
                                  )
                                    Positioned(
                                      left:
                                          thumbRadius +
                                          usableWidth *
                                              (index / (durations.length - 1)) -
                                          3,
                                      top: (constraints.maxHeight - 6) / 2,
                                      width: 6,
                                      height: 6,
                                      child: DecoratedBox(
                                        key: ValueKey(
                                          'settings-crossfade-tick-'
                                          '${durations[index].inSeconds}s',
                                        ),
                                        decoration: BoxDecoration(
                                          color: index <= selectedIndex
                                              ? accent
                                              : inactive,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                  AnimatedPositioned(
                                    key: const ValueKey(
                                      'settings-crossfade-duration-thumb',
                                    ),
                                    duration: motionDuration,
                                    curve: Curves.easeOutCubic,
                                    left: thumbLeft,
                                    top: thumbTop,
                                    width: _thumbDiameter,
                                    height: _thumbDiameter,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: accent,
                                        shape: BoxShape.circle,
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x30000000),
                                            blurRadius: 5,
                                            offset: Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              height: 48,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final usableWidth = (width - _thumbDiameter).clamp(
                    1.0,
                    double.infinity,
                  );
                  final targetWidth = width < _labelTargetWidth
                      ? width
                      : _labelTargetWidth;
                  return Stack(
                    children: [
                      for (final seconds in labeledSeconds)
                        Builder(
                          builder: (context) {
                            final fraction =
                                (seconds - 1) / (durations.length - 1);
                            final markerCenter =
                                _thumbDiameter / 2 + usableWidth * fraction;
                            final left = (markerCenter - targetWidth / 2).clamp(
                              0.0,
                              width - targetWidth,
                            );
                            final translation =
                                markerCenter - (left + targetWidth / 2);
                            return Positioned(
                              left: left,
                              top: 0,
                              width: targetWidth,
                              height: 48,
                              child: InkWell(
                                key: ValueKey('settings-crossfade-${seconds}s'),
                                onTap: () => commitIndex(seconds - 1),
                                borderRadius: BorderRadius.circular(6),
                                child: Transform.translate(
                                  offset: Offset(translation, 0),
                                  child: Center(
                                    child: Text(
                                      widget.strings.secondsShort(seconds),
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: seconds == selected.inSeconds
                                                ? accent
                                                : AppColors.contentSubtitleFor(
                                                    context,
                                                  ),
                                            fontWeight:
                                                seconds == selected.inSeconds
                                                ? FontWeight.w900
                                                : FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackOptionButton extends StatelessWidget {
  const _PlaybackOptionButton({
    required this.selected,
    required this.inactiveIcon,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final IconData inactiveIcon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(appListCardIconRadius);
    return SizedBox(
      height: 52,
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(
                alpha: AppColors.cardSurfaceOpacityFor(context),
              )
            : AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected ? Icons.check_rounded : inactiveIcon,
                  size: 19,
                  color: selected ? colors.onSurface : colors.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    this.titleKey,
    required this.title,
    required this.children,
  });

  final Key? titleKey;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: appSectionGap),
      child: _SettingsSectionPanel(
        title: title,
        titleKey: titleKey,
        children: children,
      ),
    );
  }
}

/// Shares a single, inexpensive painted surface between related settings.
/// Rows use this Material for their ink response instead of adding individual
/// cards, borders, blur filters, or composited opacity layers.
class _SettingsSectionPanel extends StatelessWidget {
  const _SettingsSectionPanel({
    this.title,
    this.titleKey,
    required this.children,
  });

  final String? title;
  final Key? titleKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: Card(
        key: title == null ? null : ValueKey('settings-section-panel-$title'),
        margin: EdgeInsets.zero,
        elevation: 0,
        color: colors.surfaceContainerLow.withValues(alpha: 0.88),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: _SettingsSectionScope(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    child: Text(
                      title!,
                      key: titleKey,
                      style: appSectionTitleStyle(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                for (final child in children)
                  if (child is SizedBox &&
                      child.child == null &&
                      child.height == appCardGap)
                    const Divider(height: 1, indent: 16, endIndent: 16)
                  else
                    child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionScope extends InheritedWidget {
  const _SettingsSectionScope({required super.child});

  static bool contains(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SettingsSectionScope>() !=
      null;

  @override
  bool updateShouldNotify(_SettingsSectionScope oldWidget) => false;
}

class _SettingsItemSurface extends StatelessWidget {
  const _SettingsItemSurface({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (_SettingsSectionScope.contains(context)) return child;
    return AppCardGradientBorder(
      solidInLiquidGlass: true,
      child: Material(
        color: AppColors.cardSurfaceFor(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(appCardRadius),
          side: BorderSide(
            color: AppColors.cardBorderFor(context, solidInLiquidGlass: true),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

class _AudioSourcesSettings extends StatelessWidget {
  const _AudioSourcesSettings({
    required this.jioSaavnEnabled,
    required this.strings,
    required this.onJioSaavnChanged,
  });

  final bool jioSaavnEnabled;
  final AppStrings strings;
  final ValueChanged<bool> onJioSaavnChanged;

  @override
  Widget build(BuildContext context) => _SettingsSectionPanel(
    children: [
      _SettingsEntryCard(
        key: const ValueKey('audio-source-youtube-music'),
        icon: Icons.play_circle_rounded,
        title: 'YouTube Music',
        subtitle: strings.youtubeMusicSourceDescription,
        onTap: null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: strings.audioSourceAlwaysEnabled,
              child: const Icon(Icons.lock_outline_rounded, size: 18),
            ),
            Switch.adaptive(
              key: const ValueKey('audio-source-youtube-music-switch'),
              value: true,
              onChanged: null,
            ),
          ],
        ),
      ),
      const SizedBox(height: appCardGap),
      _SettingsEntryCard(
        key: const ValueKey('audio-source-jiosaavn'),
        icon: Icons.high_quality_rounded,
        title: 'JioSaavn',
        subtitle: strings.jioSaavnSourceDescription,
        onTap: () => onJioSaavnChanged(!jioSaavnEnabled),
        trailing: Switch.adaptive(
          key: const ValueKey('audio-source-jiosaavn-switch'),
          value: jioSaavnEnabled,
          onChanged: onJioSaavnChanged,
        ),
      ),
    ],
  );
}

class _DataSavingSettings extends StatelessWidget {
  const _DataSavingSettings({
    required this.state,
    required this.strings,
    required this.singleProfile,
    required this.onWifiTap,
    required this.onMobileTap,
  });

  final SettingsState state;
  final AppStrings strings;
  final bool singleProfile;
  final VoidCallback onWifiTap;
  final VoidCallback onMobileTap;

  String _selectionLabel(AudioQualityProfile saved) {
    final high = state.jioSaavnEnabled && saved == AudioQualityProfile.high;
    return high
        ? '${strings.highAudioQuality} · JioSaavn'
        : '${strings.standardAudioQuality} · YouTube Music';
  }

  @override
  Widget build(BuildContext context) => _SettingsSectionPanel(
    children: [
      _SettingsEntryCard(
        key: ValueKey(
          singleProfile ? 'data-saving-quality' : 'data-saving-wifi',
        ),
        icon: singleProfile ? Icons.headphones_rounded : Icons.wifi_rounded,
        title: singleProfile ? strings.audioQuality : strings.wifiNetwork,
        subtitle: _selectionLabel(state.wifiAudioQuality),
        onTap: onWifiTap,
      ),
      if (!singleProfile) ...[
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('data-saving-mobile'),
          icon: Icons.signal_cellular_alt_rounded,
          title: strings.mobileNetwork,
          subtitle: _selectionLabel(state.mobileAudioQuality),
          onTap: onMobileTap,
        ),
      ],
    ],
  );
}

class _AudioQualityProfileDialog extends StatelessWidget {
  const _AudioQualityProfileDialog({
    required this.networkLabel,
    required this.selected,
    required this.jioSaavnEnabled,
    required this.strings,
  });

  final String networkLabel;
  final AudioQualityProfile selected;
  final bool jioSaavnEnabled;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) => AppAlertDialog(
    key: const ValueKey('audio-quality-profile-dialog'),
    scrollable: true,
    title: Text(networkLabel),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (jioSaavnEnabled) ...[
            _option(
              context,
              profile: AudioQualityProfile.high,
              title: strings.highAudioQuality,
              provider: 'JioSaavn',
              icon: Icons.high_quality_rounded,
            ),
            const SizedBox(height: appCardGap),
          ],
          _option(
            context,
            profile: AudioQualityProfile.standard,
            title: strings.standardAudioQuality,
            provider: 'YouTube Music',
            icon: Icons.play_circle_rounded,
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

  Widget _option(
    BuildContext context, {
    required AudioQualityProfile profile,
    required String title,
    required String provider,
    required IconData icon,
  }) => _SettingsEntryCard(
    key: ValueKey('audio-quality-profile-${profile.name}'),
    icon: icon,
    title: title,
    subtitle: provider,
    onTap: () => Navigator.of(context).pop(profile),
    trailing: Icon(
      selected == profile
          ? Icons.check_circle_rounded
          : Icons.radio_button_unchecked_rounded,
      color: selected == profile ? Theme.of(context).colorScheme.primary : null,
    ),
  );
}

class _StorageSettings extends StatelessWidget {
  const _StorageSettings({
    required this.strings,
    required this.canChangeDownloadDirectory,
    required this.downloadPathController,
    required this.downloadPathFocusNode,
    required this.busy,
    required this.onBrowse,
    required this.onImportBackup,
    required this.onImportCsv,
    required this.onImportSpotify,
    required this.onExportBackup,
    required this.onExportCsv,
  });

  final AppStrings strings;
  final bool canChangeDownloadDirectory;
  final TextEditingController downloadPathController;
  final FocusNode downloadPathFocusNode;
  final bool busy;
  final VoidCallback onBrowse;
  final VoidCallback onImportBackup;
  final VoidCallback onImportCsv;
  final VoidCallback onImportSpotify;
  final VoidCallback onExportBackup;
  final VoidCallback onExportCsv;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (canChangeDownloadDirectory) ...[
          _SettingsSectionPanel(
            title: strings.downloads,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: _PathField(
                  controller: downloadPathController,
                  focusNode: downloadPathFocusNode,
                  label: strings.folder,
                  icon: Icons.folder_rounded,
                  browseTooltip: strings.browseFolder,
                  onBrowse: onBrowse,
                ),
              ),
            ],
          ),
          const SizedBox(height: appSectionGap),
        ],
        _StorageTransferSection(
          title: strings.importData,
          children: [
            _SettingsEntryCard(
              key: const ValueKey('storage-import-backup'),
              icon: Icons.settings_backup_restore_rounded,
              title: strings.importFromLocalBackup,
              subtitle: strings.importBackupSummary,
              onTap: busy ? null : onImportBackup,
            ),
            const SizedBox(height: appCardGap),
            _SettingsEntryCard(
              key: const ValueKey('storage-import-csv'),
              icon: Icons.upload_file_rounded,
              title: strings.importFromCsv,
              subtitle: strings.importCsvSummary,
              onTap: busy ? null : onImportCsv,
            ),
            const SizedBox(height: appCardGap),
            _SettingsEntryCard(
              key: const ValueKey('storage-import-spotify'),
              icon: Icons.queue_music_rounded,
              title: 'Importar desde Spotify',
              subtitle: 'Playlists públicas, álbumes o listas en texto',
              onTap: busy ? null : onImportSpotify,
            ),
          ],
        ),
        const SizedBox(height: appSectionGap),
        _StorageTransferSection(
          title: strings.exportData,
          children: [
            _SettingsEntryCard(
              key: const ValueKey('storage-export-backup'),
              icon: Icons.inventory_2_rounded,
              title: strings.exportLocalBackup,
              subtitle: strings.exportBackupSummary,
              onTap: busy ? null : onExportBackup,
            ),
            const SizedBox(height: appCardGap),
            _SettingsEntryCard(
              key: const ValueKey('storage-export-csv'),
              icon: Icons.download_for_offline_rounded,
              title: strings.exportToCsv,
              subtitle: strings.exportCsvSummary,
              onTap: busy ? null : onExportCsv,
            ),
          ],
        ),
      ],
    );
  }
}

bool _sameLocalMusicFilters(
  Set<LocalMusicFilter> first,
  Set<LocalMusicFilter> second,
) {
  return first.length == second.length && first.containsAll(second);
}

class _LocalMusicFiltersDialog extends StatefulWidget {
  const _LocalMusicFiltersDialog({
    required this.filters,
    required this.strings,
  });

  final Set<LocalMusicFilter> filters;
  final AppStrings strings;

  @override
  State<_LocalMusicFiltersDialog> createState() =>
      _LocalMusicFiltersDialogState();
}

class _LocalMusicFiltersDialogState extends State<_LocalMusicFiltersDialog> {
  late final Set<LocalMusicFilter> _filters = widget.filters.toSet();

  void _setFilter(LocalMusicFilter filter, {required bool selected}) {
    setState(() {
      if (selected) {
        _filters.add(filter);
      } else {
        _filters.remove(filter);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AppAlertDialog(
      key: const ValueKey('settings-local-music-filters-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(strings.localMusicFilters),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-whatsapp'),
              selected: _filters.contains(LocalMusicFilter.hideWhatsAppAudio),
              icon: Icons.chat_rounded,
              title: strings.hideWhatsAppAudio,
              subtitle: strings.hideWhatsAppAudioSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideWhatsAppAudio,
                selected: selected,
              ),
            ),
            const SizedBox(height: 8),
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-telegram'),
              selected: _filters.contains(LocalMusicFilter.hideTelegramAudio),
              icon: Icons.send_rounded,
              title: strings.hideTelegramAudio,
              subtitle: strings.hideTelegramAudioSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideTelegramAudio,
                selected: selected,
              ),
            ),
            const SizedBox(height: 8),
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-recordings'),
              selected: _filters.contains(LocalMusicFilter.hideAudioRecordings),
              icon: Icons.mic_off_rounded,
              title: strings.hideAudioRecordings,
              subtitle: strings.hideAudioRecordingsSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideAudioRecordings,
                selected: selected,
              ),
            ),
            const SizedBox(height: 8),
            _LocalMusicFilterOption(
              key: const ValueKey('local-music-filter-short-tracks'),
              selected: _filters.contains(
                LocalMusicFilter.hideTracksUnder30Seconds,
              ),
              icon: Icons.timer_off_outlined,
              title: strings.hideTracksUnder30Seconds,
              subtitle: strings.hideTracksUnder30SecondsSummary,
              onChanged: (selected) => _setFilter(
                LocalMusicFilter.hideTracksUnder30Seconds,
                selected: selected,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('local-music-filters-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const ValueKey('local-music-filters-apply'),
          onPressed: () => Navigator.of(
            context,
          ).pop(Set<LocalMusicFilter>.unmodifiable(_filters)),
          child: Text(strings.apply),
        ),
      ],
    );
  }
}

class _LocalMusicFilterOption extends StatelessWidget {
  const _LocalMusicFilterOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onChanged,
    super.key,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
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
      child: CheckboxListTile.adaptive(
        value: selected,
        onChanged: (value) => onChanged(value ?? false),
        secondary: Icon(
          icon,
          color: selected ? colors.primary : colors.onSurfaceVariant,
        ),
        title: Text(title),
        subtitle: Text(subtitle, style: appListCardSubtitleStyle(context)),
        controlAffinity: ListTileControlAffinity.trailing,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      ),
    );
  }
}

class _StorageTransferSection extends StatelessWidget {
  const _StorageTransferSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return _SettingsSectionPanel(title: title, children: children);
  }
}

class _LiveRequestStorageCard extends StatelessWidget {
  const _LiveRequestStorageCard({
    required this.state,
    required this.strings,
    required this.onChanged,
  });

  final TikTokLiveState? state;
  final AppStrings strings;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final liveState = state;
    final savesToLibrary = liveState?.saveRequestsToLibrary ?? false;
    final hasQueuedRequests = liveState?.liveQueue.isNotEmpty ?? false;
    final canChange = liveState != null && !hasQueuedRequests;
    return _SettingsEntryCard(
      key: const ValueKey('settings-card-live-request-storage'),
      icon: savesToLibrary
          ? Icons.library_add_check_rounded
          : Icons.cloud_queue_rounded,
      title: strings.saveLiveRequestsToLibrary,
      subtitle: hasQueuedRequests
          ? strings.saveLiveRequestsToLibraryLocked
          : savesToLibrary
          ? strings.saveLiveRequestsToLibraryEnabled
          : strings.saveLiveRequestsToLibraryDisabled,
      onTap: canChange ? () => onChanged(!savesToLibrary) : null,
      trailing: Switch.adaptive(
        key: const ValueKey('tiktok-live-save-requests-to-library'),
        value: savesToLibrary,
        onChanged: canChange ? onChanged : null,
      ),
    );
  }
}

class _TikTokLiveSettings extends StatelessWidget {
  const _TikTokLiveSettings({
    required this.controller,
    required this.focusNode,
    required this.state,
    required this.strings,
    required this.onConnect,
    required this.onDisconnect,
    required this.onCommandPermissionChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TikTokLiveState state;
  final AppStrings strings;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final _TikTokCommandPermissionChanged onCommandPermissionChanged;

  @override
  Widget build(BuildContext context) {
    final connected = state.isConnected;
    final busy = state.isBusy;
    final statusColor = switch (state.status) {
      TikTokLiveStatus.connected => Theme.of(context).colorScheme.primary,
      TikTokLiveStatus.error => Theme.of(context).colorScheme.error,
      TikTokLiveStatus.liveEnded => Theme.of(context).colorScheme.error,
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 760),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.tiktokLive, style: appSectionTitleStyle(context)),
          const SizedBox(height: appSectionTitleGap),
          LayoutBuilder(
            builder: (context, constraints) {
              final input = TextField(
                key: const ValueKey('tiktok-live-user-field'),
                controller: controller,
                focusNode: focusNode,
                enabled: !busy && !connected,
                decoration: InputDecoration(
                  labelText: strings.tiktokLiveUser,
                  prefixIcon: const Icon(Icons.live_tv_rounded),
                ),
                onSubmitted: (_) {
                  if (!connected && !busy) {
                    onConnect();
                  }
                },
              );
              final action = connected || busy
                  ? FilledButton.tonalIcon(
                      key: const ValueKey('tiktok-live-disconnect'),
                      icon: Icon(
                        busy ? Icons.close_rounded : Icons.link_off_rounded,
                      ),
                      label: Text(strings.disconnect),
                      onPressed: onDisconnect,
                    )
                  : FilledButton.icon(
                      key: const ValueKey('tiktok-live-connect'),
                      icon: const Icon(Icons.sensors_rounded),
                      label: Text(strings.connect),
                      onPressed: onConnect,
                    );
              if (constraints.maxWidth < 600) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    input,
                    const SizedBox(height: 10),
                    SizedBox(height: 48, child: action),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: input),
                  const SizedBox(width: 10),
                  action,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Column(
            key: const ValueKey('tiktok-live-session-details'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_statusIcon(state.status), color: statusColor, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: statusColor),
                    ),
                  ),
                ],
              ),
              if (state.roomId != null && state.roomId!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '${strings.roomId}: ${state.roomId}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (state.pendingPlayCommands > 0) ...[
                const SizedBox(height: 6),
                Text(
                  '${strings.pendingRequests}: ${state.pendingPlayCommands}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              if (state.lastCommand != null) ...[
                const SizedBox(height: 6),
                Text(
                  '${strings.lastCommand}: ${state.lastCommand!.text}'
                  '${_commandRoleSuffix(state.lastCommand!, strings)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
          const _LiveOverlayServerControl(),
          const SizedBox(height: 12),
          Text(
            strings.commandPermissions,
            style: appSecondaryLabelStyle(context),
          ),
          const SizedBox(height: 8),
          _TikTokCommandAudienceSection(
            audience: TikTokCommandAudience.everyone,
            permissions: state.commandPermissions,
            strings: strings,
            onChanged: onCommandPermissionChanged,
          ),
          const SizedBox(height: 10),
          _TikTokCommandAudienceSection(
            audience: TikTokCommandAudience.followers,
            permissions: state.commandPermissions,
            strings: strings,
            onChanged: onCommandPermissionChanged,
          ),
          const SizedBox(height: 10),
          _TikTokCommandAudienceSection(
            audience: TikTokCommandAudience.moderators,
            permissions: state.commandPermissions,
            strings: strings,
            onChanged: onCommandPermissionChanged,
          ),
          const SizedBox(height: 10),
          _TikTokCommandAudienceSection(
            audience: TikTokCommandAudience.subscribers,
            permissions: state.commandPermissions,
            strings: strings,
            onChanged: onCommandPermissionChanged,
          ),
        ],
      ),
    );
  }

  IconData _statusIcon(TikTokLiveStatus status) {
    return switch (status) {
      TikTokLiveStatus.connected => Icons.check_circle_rounded,
      TikTokLiveStatus.connecting => Icons.sync_rounded,
      TikTokLiveStatus.error => Icons.error_rounded,
      TikTokLiveStatus.liveEnded => Icons.stop_circle_rounded,
      _ => Icons.info_rounded,
    };
  }

  String _commandRoleSuffix(TikTokLiveChatCommand command, AppStrings strings) {
    final roles = <String>[
      if (command.isModerator) strings.moderator,
      if (command.isFollower) strings.follower,
      if (command.isSubscriber) strings.subscriber,
    ];
    return roles.isEmpty ? '' : ' - ${roles.join(', ')}';
  }
}

class _LiveOverlayServerControl extends ConsumerWidget {
  const _LiveOverlayServerControl();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available = ref.watch(liveOverlayAvailableProvider);
    if (!available || Theme.of(context).platform != TargetPlatform.windows) {
      return const SizedBox.shrink();
    }

    final overlay = ref.watch(liveOverlayControllerProvider);
    final strings = ref.watch(appStringsProvider);
    final canStop = overlay.isActive;
    final canStart =
        !overlay.isBusy &&
        !overlay.isActive &&
        overlay.status != LiveOverlayStatus.unsupported;
    final canToggle = canStop || canStart;
    final subtitle = switch (overlay.status) {
      LiveOverlayStatus.inactive => strings.liveOverlayInactive,
      LiveOverlayStatus.starting => strings.liveOverlayStarting,
      LiveOverlayStatus.active =>
        overlay.error ??
            strings.liveOverlayActive(
              (overlay.url ?? Uri.parse(liveOverlayUrl)).toString(),
            ),
      LiveOverlayStatus.stopping => strings.liveOverlayStopping,
      LiveOverlayStatus.unsupported =>
        overlay.error ?? strings.liveOverlayUnsupported,
      LiveOverlayStatus.error => overlay.error ?? strings.liveOverlayError,
    };

    void toggle() {
      final controller = ref.read(liveOverlayControllerProvider.notifier);
      if (overlay.isActive) {
        unawaited(controller.stop());
      } else if (canStart) {
        unawaited(controller.start());
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: _SettingsEntryCard(
        key: const ValueKey('tiktok-live-overlay-card'),
        icon: overlay.isActive ? Icons.language_rounded : Icons.web_rounded,
        title: strings.liveOverlay,
        subtitle: subtitle,
        onTap: canToggle ? toggle : null,
        accent:
            overlay.status == LiveOverlayStatus.error ||
                overlay.status == LiveOverlayStatus.unsupported
            ? Theme.of(context).colorScheme.error
            : null,
        trailing: overlay.isBusy
            ? const SizedBox.square(
                key: ValueKey('tiktok-live-overlay-progress'),
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (overlay.isActive) ...[
                    IconButton(
                      key: const ValueKey('tiktok-live-overlay-copy-url'),
                      tooltip: strings.copyOverlayUrl,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(
                        Clipboard.setData(
                          ClipboardData(
                            text: (overlay.url ?? Uri.parse(liveOverlayUrl))
                                .toString(),
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.content_copy_rounded, size: 20),
                    ),
                    IconButton(
                      key: const ValueKey('tiktok-live-overlay-preview'),
                      tooltip: strings.openOverlayPreview,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(
                        launchUrl(
                          overlay.url ?? Uri.parse(liveOverlayUrl),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 20),
                    ),
                  ],
                  Switch.adaptive(
                    key: const ValueKey('tiktok-live-overlay-switch'),
                    value: overlay.isActive,
                    onChanged: canToggle ? (_) => toggle() : null,
                  ),
                ],
              ),
      ),
    );
  }
}

class _TikTokCommandAudienceSection extends StatelessWidget {
  const _TikTokCommandAudienceSection({
    required this.audience,
    required this.permissions,
    required this.strings,
    required this.onChanged,
  });

  final TikTokCommandAudience audience;
  final TikTokCommandPermissions permissions;
  final AppStrings strings;
  final _TikTokCommandPermissionChanged onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      key: ValueKey('tiktok-command-section-${audience.name}'),
      color: AppColors.cardSurfaceFor(context),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(_icon, size: 20, color: colorScheme.primary),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _hint,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            for (final command in TikTokLiveCommand.values)
              _commandTile(context, command),
          ],
        ),
      ),
    );
  }

  Widget _commandTile(BuildContext context, TikTokLiveCommand command) {
    final inherited =
        audience != TikTokCommandAudience.everyone &&
        permissions.everyone.contains(command);
    final selected =
        inherited || permissions.isExplicitlyEnabled(audience, command);
    final description = _commandDescription(command);
    return CheckboxListTile(
      key: ValueKey('tiktok-command-${audience.name}-${command.name}'),
      value: selected,
      onChanged: inherited
          ? null
          : (value) => onChanged(audience, command, value ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      visualDensity: const VisualDensity(horizontal: -2, vertical: -2),
      contentPadding: EdgeInsets.zero,
      title: Text(
        _commandLabel(command),
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        inherited
            ? '$description ${strings.commandAllowedForEveryone}'
            : description,
      ),
    );
  }

  IconData get _icon => switch (audience) {
    TikTokCommandAudience.everyone => Icons.groups_rounded,
    TikTokCommandAudience.followers => Icons.person_add_alt_1_rounded,
    TikTokCommandAudience.moderators => Icons.shield_rounded,
    TikTokCommandAudience.subscribers => Icons.workspace_premium_rounded,
  };

  String get _title => switch (audience) {
    TikTokCommandAudience.everyone => strings.everyone,
    TikTokCommandAudience.followers => strings.followers,
    TikTokCommandAudience.moderators => strings.moderators,
    TikTokCommandAudience.subscribers => strings.subscribers,
  };

  String get _hint => switch (audience) {
    TikTokCommandAudience.everyone => strings.everyoneCommandPermissionsHint,
    TikTokCommandAudience.followers => strings.followerCommandPermissionsHint,
    TikTokCommandAudience.moderators => strings.moderatorCommandPermissionsHint,
    TikTokCommandAudience.subscribers =>
      strings.subscriberCommandPermissionsHint,
  };

  String _commandLabel(TikTokLiveCommand command) => switch (command) {
    TikTokLiveCommand.play => strings.livePlayCommand,
    TikTokLiveCommand.skip => strings.liveSkipCommand,
    TikTokLiveCommand.revoke => strings.liveRevokeCommand,
    TikTokLiveCommand.stop => strings.liveStopCommand,
  };

  String _commandDescription(TikTokLiveCommand command) => switch (command) {
    TikTokLiveCommand.play => strings.livePlayCommandDescription,
    TikTokLiveCommand.skip => strings.liveSkipCommandDescription,
    TikTokLiveCommand.revoke => strings.liveRevokeCommandDescription,
    TikTokLiveCommand.stop => strings.liveStopCommandDescription,
  };
}

class _PathField extends StatelessWidget {
  const _PathField({
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.icon,
    required this.browseTooltip,
    required this.onBrowse,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final IconData icon;
  final String browseTooltip;
  final VoidCallback? onBrowse;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: _settingsContentMaxWidth(context, 760),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('download-directory-field'),
              controller: controller,
              focusNode: focusNode,
              readOnly: true,
              decoration: InputDecoration(
                labelText: label,
                prefixIcon: Icon(icon),
              ),
            ),
          ),
          if (onBrowse != null) ...[
            const SizedBox(width: 10),
            IconButton.filledTonal(
              key: const ValueKey('download-directory-browse'),
              tooltip: browseTooltip,
              icon: const Icon(Icons.folder_open_rounded),
              onPressed: onBrowse,
            ),
          ],
        ],
      ),
    );
  }
}

class _InutilAccountSettingsCard extends ConsumerWidget {
  const _InutilAccountSettingsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(inutilAuthProvider);
    final user = auth.currentUser;
    if (user == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isExpired = !user.isAdmin && user.isExpired;
    final isSuspended = !user.isAdmin && !user.isActive;
    final days = user.daysRemaining;

    final Color badgeColor;
    final String badgeText;
    if (isSuspended) {
      badgeColor = colors.error;
      badgeText = 'Suspendida';
    } else if (isExpired) {
      badgeColor = colors.error;
      badgeText = 'Vencida';
    } else if (user.isAdmin || user.isPermanent) {
      badgeColor = colors.primary;
      badgeText = 'Activa';
    } else {
      badgeColor = colors.primary;
      badgeText = 'Activa · $days d';
    }

    final displayName = user.displayName.trim().isNotEmpty
        ? user.displayName.trim()
        : user.email.split('@').first;
    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U';

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow.withValues(alpha: 0.88),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: colors.primary.withValues(alpha: 0.16),
                  foregroundColor: colors.primary,
                  child: Text(
                    initial,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        user.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: badgeColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    badgeText,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: badgeColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => InutilAccountDialog.show(context),
                    icon: InutilIcon(
                      InutilGlyph.profile,
                      size: 18,
                      color: colors.onPrimary,
                    ),
                    label: const Text('Mi cuenta'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => InutilConnectSheet.show(context),
                    icon: InutilIcon(
                      InutilGlyph.devices,
                      size: 18,
                      color: colors.primary,
                    ),
                    label: const Text('Dispositivos'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WrappedPreviewEntryCard extends ConsumerWidget {
  const _WrappedPreviewEntryCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = DateTime.now().year;
    return _SettingsEntryCard(
      key: const ValueKey('settings-about-wrapped'),
      glyph: InutilGlyph.player,
      title: 'Tu Resumen del Año ($year)',
      subtitle: 'Inutix Wrapped: horas, artista #1, canción favorita y más',
      onTap: () async {
        final history = ref.read(historyProvider).value ?? const [];
        final playlists =
            ref.read(playlistsControllerProvider).value ?? const [];
        final user = ref.read(inutilAuthProvider).currentUser;
        final summary = await InutilWrappedService.instance.buildSummary(
          year: year,
          fallbackHistory: history,
        );
        if (!context.mounted) return;
        await InutilWrappedDialog.show(
          context,
          summary: summary,
          userName: user?.displayName ?? '',
          playlistCount: playlists.length,
        );
      },
    );
  }
}

class _OnboardingTourEntryCard extends ConsumerWidget {
  const _OnboardingTourEntryCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SettingsEntryCard(
          key: const ValueKey('settings-about-taste-profile'),
          glyph: InutilGlyph.equalizer,
          title: 'Gustos musicales y tendencias',
          subtitle:
              'Elige tus géneros y artistas favoritos para personalizar Inicio y precargar tendencias en Wi-Fi',
          onTap: () async {
            final saved = await TasteOnboardingSheet.show(
              context,
              isEditingExisting: true,
            );
            if (saved && context.mounted) {
              await ExperiencePersonalizingScreen.show(context);
            }
          },
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-onboarding-tour'),
          glyph: InutilGlyph.sparkles,
          title: 'Recorrido interactivo en vivo',
          subtitle:
              'Guía cinemática con foco luminoso sobre Inutix Connect, Compartir Momento, Máquina del Tiempo, Echo Memory, Algoritmo y Salas',
          onTap: () async {
            final days = ref.read(inutilAuthProvider).inactivityPolicyDays;
            await InutilOnboardingTour.show(context, inactivityDays: days);
          },
        ),
        const SizedBox(height: appCardGap),
        _SettingsEntryCard(
          key: const ValueKey('settings-about-reset-live-tips'),
          glyph: InutilGlyph.info,
          title: 'Reiniciar consejos en tiempo real',
          subtitle:
              'Vuelve a activar los tips contextuales al navegar por Buscar, Local, Biblioteca y Reproductor',
          onTap: () async {
            await InutixLiveGuideController.instance.resetContextualTips();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text(
                    'Consejos en tiempo real reactivados. Explora la app para verlos.',
                  ),
                ),
              );
          },
        ),
      ],
    );
  }
}

part of 'home_page.dart';

class _ShellVisibilityTransition extends StatefulWidget {
  const _ShellVisibilityTransition({
    required this.visible,
    required this.duration,
    required this.child,
    this.suspended = false,
    this.hiddenTranslation = const Offset(0, 0.08),
    this.hiddenScale = 1,
    this.clipKey,
    this.opacityKey,
    this.translationKey,
    this.scaleKey,
    this.preserveBackdropMaterial = false,
    this.fixedHorizontalClipWidth,
    this.clipTopOutset = 0,
    super.key,
  });

  final bool visible;
  final Duration duration;
  final Widget child;
  // Native IME resizing must not carry the chrome up the screen. Offstage
  // retains playback/navigation state without painting or ticking it.
  final bool suspended;
  final Offset hiddenTranslation;
  final double hiddenScale;
  final Key? clipKey;
  final Key? opacityKey;
  final Key? translationKey;
  final Key? scaleKey;
  final bool preserveBackdropMaterial;
  final double? fixedHorizontalClipWidth;
  final double clipTopOutset;

  @override
  State<_ShellVisibilityTransition> createState() =>
      _ShellVisibilityTransitionState();
}

class _ShellVisibilityTransitionState extends State<_ShellVisibilityTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.visible ? 1.0 : 0.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
  }

  @override
  void didUpdateWidget(covariant _ShellVisibilityTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _controller.duration = widget.duration;
    }
    if (widget.visible != oldWidget.visible) {
      if (widget.duration == Duration.zero) {
        _controller.value = widget.visible ? 1.0 : 0.0;
      } else {
        _controller.animateTo(
          widget.visible ? 1.0 : 0.0,
          duration: widget.duration,
          curve: widget.visible ? Curves.easeOutCubic : Curves.easeInCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _KeyboardChromeTransition(
      hidden: widget.suspended,
      disableAnimations: widget.duration == Duration.zero,
      child: ExcludeFocus(
        excluding: !widget.visible || widget.suspended,
        child: IgnorePointer(
          ignoring: !widget.visible || widget.suspended,
          child: ExcludeSemantics(
            excluding: !widget.visible || widget.suspended,
            child: AnimatedBuilder(
              animation: _controller,
              child: widget.child,
              builder: (context, child) {
                final value = _controller.value;
                final scale = lerpDouble(widget.hiddenScale, 1, value)!;
                final movingChild = FractionalTranslation(
                  key: widget.translationKey,
                  translation: Offset.lerp(
                    widget.hiddenTranslation,
                    Offset.zero,
                    value,
                  )!,
                  child: Transform.scale(
                    key: widget.scaleKey,
                    scaleX: scale,
                    // A live backdrop must keep its physical height. Scaling it
                    // vertically stretches the captured pixels and flattens the
                    // rim while the sheet is moving.
                    scaleY: widget.preserveBackdropMaterial ? 1 : scale,
                    alignment: Alignment.bottomCenter,
                    // Keep every visible exit frame (and the live material)
                    // unchanged. Once the sheet has completely left its clip,
                    // its retained marquee/progress clocks must not request
                    // frames behind the full player. This does not mute any
                    // browsing text that is visible underneath Liquid Glass.
                    child: TickerMode(
                      enabled: widget.visible || value > 0,
                      child: child!,
                    ),
                  ),
                );
                final isCompletelyHidden = !widget.visible && value <= 0.001;
                return Offstage(
                  offstage: isCompletelyHidden,
                  child: ClipRect(
                    key: widget.clipKey,
                    clipper:
                        widget.fixedHorizontalClipWidth == null &&
                            widget.clipTopOutset == 0
                        ? null
                        : _ShellBoundsClipper(
                            widget.fixedHorizontalClipWidth,
                            topOutset: widget.clipTopOutset,
                          ),
                    // Keep Liquid Glass out of an Opacity save layer: fading the
                    // complete BackdropFilter also fades its sampled background and
                    // makes the material look like a flat overlay. Its full-height
                    // translation exits through this clip instead. Other surface
                    // modes retain their established fade.
                    child: widget.preserveBackdropMaterial
                        ? KeyedSubtree(
                            key: widget.opacityKey,
                            child: movingChild,
                          )
                        : Opacity(
                            key: widget.opacityKey,
                            opacity:
                                1 -
                                math.pow(1 - value.clamp(0.0, 1.0), 3).toDouble(),
                            child: movingChild,
                          ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyboardChromeTransition extends StatelessWidget {
  const _KeyboardChromeTransition({
    required this.hidden,
    required this.disableAnimations,
    required this.child,
  });

  final bool hidden;
  final bool disableAnimations;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(end: hidden ? 0 : 1),
    duration: disableAnimations
        ? Duration.zero
        : Duration(milliseconds: hidden ? 80 : 100),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, value, child) => Offstage(
      offstage: hidden && value == 0,
      child: TickerMode(
        enabled: !hidden || value > 0,
        // Scaffold follows the IME insets. Keep the exiting chrome at the
        // screen bottom, behind the keyboard, during its short fade out.
        // Read the view directly: Scaffold removes the body's MediaQuery insets.
        child: Transform.translate(
          key: const ValueKey('keyboard-chrome-position'),
          offset: Offset(
            0,
            hidden
                ? View.of(context).viewInsets.bottom /
                      View.of(context).devicePixelRatio
                : 0,
          ),
          child: Opacity(
            key: const ValueKey('keyboard-chrome-opacity'),
            opacity: value,
            child: Transform.scale(
              key: const ValueKey('keyboard-chrome-scale'),
              scale: lerpDouble(0.98, 1, value)!,
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

class _ShellBoundsClipper extends CustomClipper<Rect> {
  const _ShellBoundsClipper(this.width, {this.topOutset = 0});

  final double? width;
  final double topOutset;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    (size.width - (width ?? size.width)) / 2,
    -topOutset,
    width ?? size.width,
    size.height + topOutset,
  );

  @override
  bool shouldReclip(_ShellBoundsClipper oldClipper) =>
      width != oldClipper.width || topOutset != oldClipper.topOutset;
}

class _AppDestination {
  const _AppDestination({
    required this.index,
    required this.icon,
    required this.glyph,
    required this.label,
  });

  final int index;
  final IconData icon;
  final InutilGlyph glyph;
  final String label;
}

class _BottomNavigation extends StatelessWidget {
  const _BottomNavigation({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.onExpandLiquidNavigation,
    required this.destinations,
    required this.detachedSearchDestination,
    required this.liquidGlass,
    required this.useGlassMaterial,
    required this.liquidCollapsed,
    required this.backdropGroupKey,
    required this.backdropMotion,
    required this.transitionDuration,
    required this.glassyCompact,
    required this.systemBottomInset,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onExpandLiquidNavigation;
  final List<_AppDestination> destinations;
  final _AppDestination? detachedSearchDestination;
  final bool liquidGlass;
  final bool useGlassMaterial;
  final bool liquidCollapsed;
  final BackdropKey backdropGroupKey;
  final ValueListenable<bool> backdropMotion;
  final Duration transitionDuration;
  final bool glassyCompact;
  final double systemBottomInset;

  static double baseHeight({required bool glassyCompact}) =>
      glassyCompact ? 72.0 : 78.0;

  static double liquidContentHeight({required bool glassyCompact}) =>
      baseHeight(glassyCompact: glassyCompact) - 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final transparent = surfaceMode.usesBackdrop;
    final navigationItems = Row(
      children: [
        for (final destination in destinations)
          Expanded(
            child: _BottomNavigationItem(
              destinationIndex: destination.index,
              glyph: destination.glyph,
              label: destination.label,
              selected: selectedIndex == destination.index,
              onTap: () => onDestinationSelected(destination.index),
              liquidGlass: liquidGlass,
            ),
          ),
      ],
    );
    if (liquidGlass) {
      final radius = BorderRadius.circular(34);
      final liquidHeight = liquidContentHeight(glassyCompact: glassyCompact);
      final homeDestination = destinations.first;
      final contentTransitionDuration = Duration(
        milliseconds: math.min(220, transitionDuration.inMilliseconds),
      );
      final mainContent = AnimatedSwitcher(
        duration: contentTransitionDuration,
        reverseDuration: contentTransitionDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: <Widget>[...previousChildren, ?currentChild],
        ),
        child: liquidCollapsed
            ? _LiquidNavigationSelectionLayer(
                key: const ValueKey('bottom-navigation-liquid-collapsed'),
                selectedOrdinal: selectedIndex == homeDestination.index
                    ? 0
                    : -1,
                itemCount: 1,
                transitionDuration: transitionDuration,
                useGlassMaterial: useGlassMaterial,
                child: SizedBox.expand(
                  child: _BottomNavigationItem(
                    semanticsKey: const ValueKey(
                      'bottom-navigation-collapsed-home',
                    ),
                    semanticsHint: MaterialLocalizations.of(
                      context,
                    ).showMenuTooltip,
                    semanticsExpanded: false,
                    destinationIndex: homeDestination.index,
                    glyph: homeDestination.glyph,
                    label: homeDestination.label,
                    selected: selectedIndex == homeDestination.index,
                    onTap: onExpandLiquidNavigation,
                    liquidGlass: true,
                    iconOnly: true,
                  ),
                ),
              )
            : _LiquidNavigationSelectionLayer(
                key: const ValueKey('bottom-navigation-liquid-expanded'),
                selectedOrdinal: destinations.indexWhere(
                  (destination) => destination.index == selectedIndex,
                ),
                itemCount: destinations.length,
                transitionDuration: transitionDuration,
                useGlassMaterial: useGlassMaterial,
                onOrdinalSelected: (ordinal) =>
                    onDestinationSelected(destinations[ordinal].index),
                child: navigationItems,
              ),
      );
      final isDark = theme.brightness == Brightness.dark;
      final visualTheme = appVisualThemeFor(context);
      final customAccent = theme.extension<AppAccentTheme>()?.accent;
      final solidBase = isDark
          ? visualTheme.dockSolidDark
          : theme.colorScheme.surfaceContainerHigh;
      final tintedSolid =
          (customAccent != null && customAccent != AppAccent.white)
          ? Color.alphaBlend(
              customAccent.seedColor.withValues(alpha: isDark ? 0.08 : 0.06),
              solidBase,
            )
          : solidBase;
      // Solid mode is 100% opaque (alpha 1.0) so scrolling content never bleeds
      // through behind the floating dock or search button.
      final neutralDockFill = transparent
          ? tintedSolid.withValues(alpha: isDark ? 0.78 : 0.84)
          : tintedSolid;
      final neutralDockBorder = isDark
          ? Colors.white.withValues(alpha: transparent ? 0.12 : 0.09)
          : Colors.black.withValues(alpha: 0.08);
      final mainGlassContent = DecoratedBox(
        key: const ValueKey('bottom-navigation-surface'),
        decoration: BoxDecoration(
          color: useGlassMaterial
              ? AppColors.surfaceChromeFor(context)
              : neutralDockFill,
          borderRadius: radius,
          border: useGlassMaterial
              ? null
              : Border.all(color: neutralDockBorder, width: 0.9),
          boxShadow: useGlassMaterial
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: SizedBox(
          key: const ValueKey('bottom-navigation-content'),
          child: mainContent,
        ),
      );
      return Padding(
        // Native safe-area changes follow the viewport immediately. Only the
        // compact/expanded navigation geometry uses the longer shell motion.
        padding: EdgeInsets.only(bottom: systemBottomInset),
        child: AnimatedPadding(
          duration: transitionDuration,
          curve: Curves.easeOutCubic,
          padding: liquidCollapsed
              ? const EdgeInsets.fromLTRB(10, 0, 10, 8)
              : const EdgeInsets.fromLTRB(10, 4, 10, 4),
          child: SizedBox(
            height: liquidHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final searchExtent = detachedSearchDestination == null
                    ? 0.0
                    : liquidHeight + 8;
                final expandedMainWidth = math.max(
                  0.0,
                  constraints.maxWidth - searchExtent,
                );
                final collapsedMainWidth = math.min(
                  liquidHeight,
                  expandedMainWidth,
                );
                return TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: liquidCollapsed ? 0 : 1),
                  duration: transitionDuration,
                  curve: Curves.easeOutCubic,
                  child: mainGlassContent,
                  builder: (context, value, mainGlassContent) {
                    final mainWidth = lerpDouble(
                      collapsedMainWidth,
                      expandedMainWidth,
                      value,
                    )!;
                    final rtl = Directionality.of(context) == TextDirection.rtl;
                    final envelope =
                        useGlassMaterial &&
                            glassyCompact &&
                            theme.platform == TargetPlatform.android
                        ? Rect.fromLTWH(
                            rtl ? mainWidth - expandedMainWidth : 0,
                            0,
                            expandedMainWidth,
                            liquidHeight,
                          )
                        : null;
                    final Widget mainSurface = useGlassMaterial
                        ? ValueListenableBuilder<bool>(
                            valueListenable: backdropMotion,
                            child: mainGlassContent,
                            builder: (context, moving, child) =>
                                LiquidGlassSurface(
                                  key: const ValueKey('bottom-navigation-glass'),
                                  borderRadius: radius,
                                  blurSigma: 8,
                                  intensity: LiquidGlassSurface.chromeIntensity,
                                  materialOpacity:
                                      LiquidGlassSurface.chromeOpacity,
                                  backdropGroupKey: backdropGroupKey,
                                  backdropEnvelope: envelope,
                                  backdropMotion: moving,
                                  allowContentOverflow: true,
                                  child: child!,
                                ),
                          )
                        : transparent
                        ? (AppPlatform.isAndroid
                              ? ClipRRect(
                                  borderRadius: radius,
                                  child: mainGlassContent!,
                                )
                              : ClipRRect(
                                  borderRadius: radius,
                                  child: BackdropFilter(
                                    filter: ImageFilter.blur(
                                      sigmaX: 12,
                                      sigmaY: 12,
                                    ),
                                    child: mainGlassContent!,
                                  ),
                                ))
                        : mainGlassContent!;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: mainWidth,
                          child: mainSurface,
                        ),
                        const Spacer(),
                        if (detachedSearchDestination case final search?) ...[
                          const SizedBox(width: 8),
                          SizedBox.square(
                            dimension: liquidHeight,
                            child: useGlassMaterial
                                ? ValueListenableBuilder<bool>(
                                    valueListenable: backdropMotion,
                                    builder: (context, moving, child) =>
                                        LiquidGlassSurface(
                                          key: const ValueKey(
                                            'bottom-navigation-search-glass',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            liquidHeight / 2,
                                          ),
                                          blurSigma: 8,
                                          intensity: LiquidGlassSurface
                                              .chromeIntensity,
                                          materialOpacity:
                                              LiquidGlassSurface.chromeOpacity,
                                          backdropGroupKey: backdropGroupKey,
                                          backdropMotion: moving,
                                          child: child!,
                                        ),
                                    child: DecoratedBox(
                                      key: const ValueKey(
                                        'bottom-navigation-search-surface',
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.surfaceChromeFor(
                                          context,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: _DetachedSearchButton(
                                        destination: search,
                                        selected: selectedIndex == search.index,
                                        onTap: () => onDestinationSelected(
                                          search.index,
                                        ),
                                      ),
                                    ),
                                  )
                                : DecoratedBox(
                                    key: const ValueKey(
                                      'bottom-navigation-search-surface',
                                    ),
                                    decoration: BoxDecoration(
                                      color: neutralDockFill,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: neutralDockBorder,
                                        width: 0.9,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: isDark ? 0.45 : 0.12,
                                          ),
                                          blurRadius: 16,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: _DetachedSearchButton(
                                      destination: search,
                                      selected: selectedIndex == search.index,
                                      onTap: () =>
                                          onDestinationSelected(search.index),
                                    ),
                                  ),
                          ),
                        ],
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      );
    }
    final isDark = theme.brightness == Brightness.dark;
    final visualTheme = appVisualThemeFor(context);
    final isPureBlack = isDark && visualTheme.isPureBlack;
    final content = SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: systemBottomInset),
        child: ConstrainedBox(
          key: const ValueKey('bottom-navigation-content'),
          constraints: BoxConstraints(
            minHeight: baseHeight(glassyCompact: glassyCompact),
          ),
          child: navigationItems,
        ),
      ),
    );
    final navGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: isDark
          ? isPureBlack
                ? const [
                    Color(0x00000000),
                    Color(0xE6000000),
                    Color(0xFF000000),
                  ]
                : const [
                    Color(0x0008090C),
                    Color(0xCC07080B),
                    Color(0xF8040507),
                  ]
          : const [
              Color(0x00FFFFFF),
              Color(0xD8F5F6F8),
              Color(0xFAF0F2F5),
            ],
      stops: const [0.0, 0.42, 1.0],
    );
    if (!glassyCompact && !transparent) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: isPureBlack
              ? Colors.black
              : AppColors.surfaceChromeFor(context, accentTintAlpha: 0.06),
          border: Border(
            top: BorderSide(
              color: isPureBlack
                  ? const Color(0xFF141414)
                  : theme.colorScheme.outlineVariant,
            ),
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: navGradient),
          child: content,
        ),
      );
    }

    final surface = DecoratedBox(
      key: const ValueKey('bottom-navigation-surface'),
      decoration: BoxDecoration(
        color: isPureBlack
            ? Colors.black.withValues(alpha: transparent ? 0.65 : 0.94)
            : AppColors.surfaceChromeFor(
                context,
                accentModeAlpha: 0.86,
                transparentDarkAlpha: 0.42,
                transparentLightAlpha: 0.5,
                accentTintAlpha: transparent ? 0.05 : 0.06,
              ),
        border: Border(
          top: BorderSide(
            color: isPureBlack
                ? const Color(0xFF141414)
                : theme.colorScheme.outlineVariant,
          ),
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: navGradient),
        child: content,
      ),
    );
    if (AppPlatform.isAndroid) {
      return ClipRect(
        key: const ValueKey('bottom-navigation-glass'),
        child: surface,
      );
    }
    return ClipRect(
      key: const ValueKey('bottom-navigation-glass'),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: transparent ? 14 : 16,
          sigmaY: transparent ? 14 : 16,
        ),
        child: surface,
      ),
    );
  }
}

/// One persistent convex lens shared by the navigation items.
///
/// The painted highlights remain cached while a tightly clipped, real
/// refractive lens samples both the backdrop and navigation controls. Its fixed
/// maximum viewport avoids resizing a live texture during the growth animation.
class _LiquidNavigationSelectionLayer extends StatefulWidget {
  const _LiquidNavigationSelectionLayer({
    super.key,
    required this.selectedOrdinal,
    required this.itemCount,
    required this.transitionDuration,
    required this.child,
    this.useGlassMaterial = true,
    this.onOrdinalSelected,
  });

  final int selectedOrdinal;
  final int itemCount;
  final Duration transitionDuration;
  final Widget child;
  final bool useGlassMaterial;
  final ValueChanged<int>? onOrdinalSelected;

  @override
  State<_LiquidNavigationSelectionLayer> createState() =>
      _LiquidNavigationSelectionLayerState();
}

class _LiquidNavigationSelectionLayerState
    extends State<_LiquidNavigationSelectionLayer>
    with SingleTickerProviderStateMixin {
  static const _activeScale = 1.22;
  late int _lastVisibleOrdinal;
  late final AnimationController _pressGrowth;
  final _dragOrdinal = ValueNotifier<double?>(null);
  int? _pointer;
  bool _dragging = false;

  @override
  void dispose() {
    _pressGrowth.dispose();
    _dragOrdinal.dispose();
    super.dispose();
  }

  void _beginInteraction(PointerDownEvent event) {
    if (_pointer != null ||
        widget.onOrdinalSelected == null ||
        event.buttons != kPrimaryButton) {
      return;
    }
    _pointer = event.pointer;
  }

  void _updateDrag(Offset position, double slotWidth) {
    if (_pointer == null) return;
    if (!_dragging) {
      setState(() => _dragging = true);
      if (widget.transitionDuration != Duration.zero) _pressGrowth.forward();
    }
    // Only the small transform subtree observes pointer motion. The tabs,
    // labels, glass shader and retained lens paint do not rebuild per event.
    _dragOrdinal.value = (position.dx / slotWidth - 0.5).clamp(
      0.0,
      widget.itemCount - 1.0,
    );
  }

  void _endInteraction({bool commit = false}) {
    if (_pointer == null) return;
    _pointer = null;
    if (!_dragging) return;
    final ordinal = commit && _dragging ? _dragOrdinal.value?.round() : null;
    setState(() {
      _dragging = false;
      _dragOrdinal.value = null;
    });
    if (widget.transitionDuration == Duration.zero) {
      _pressGrowth.value = 0;
    } else {
      _pressGrowth.reverse();
    }
    if (ordinal != null) widget.onOrdinalSelected?.call(ordinal);
  }

  @override
  void initState() {
    super.initState();
    _lastVisibleOrdinal = math.max(0, widget.selectedOrdinal);
    _pressGrowth = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      reverseDuration: const Duration(milliseconds: 180),
    );
  }

  @override
  void didUpdateWidget(_LiquidNavigationSelectionLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedOrdinal >= 0) {
      _lastVisibleOrdinal = widget.selectedOrdinal;
    }
    if (widget.itemCount != oldWidget.itemCount ||
        widget.onOrdinalSelected == null) {
      _pointer = null;
      _dragging = false;
      _dragOrdinal.value = null;
      _pressGrowth.value = 0;
    }
    if (widget.transitionDuration == Duration.zero) _pressGrowth.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount <= 0) {
      return widget.child;
    }
    final reducedMotion = widget.transitionDuration == Duration.zero;
    final travelDuration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final fadeDuration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final colors = Theme.of(context).colorScheme;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;

    return LayoutBuilder(
      builder: (context, constraints) {
        final slotWidth = constraints.maxWidth / widget.itemCount;
        final ordinal = _lastVisibleOrdinal.clamp(0, widget.itemCount - 1);
        final compatibleBlendMode = switch (Theme.of(context).platform) {
          TargetPlatform.android || TargetPlatform.windows => true,
          _ => false,
        };
        final paintedLens = widget.useGlassMaterial
            ? CustomPaint(
                key: const ValueKey('bottom-navigation-selection-lens'),
                painter: _LiquidNavigationSelectionPainter(
                  brightness: colors.brightness,
                  accent: colors.primary,
                  highContrast: highContrast,
                  useCompatibleBlendMode: compatibleBlendMode,
                ),
                child: const SizedBox.expand(),
              )
            : DecoratedBox(
                key: const ValueKey('bottom-navigation-selection-lens'),
                decoration: BoxDecoration(
                  color: colors.brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.11)
                      : Colors.black.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const SizedBox.expand(),
              );
        final lens = AnimatedOpacity(
          key: const ValueKey('bottom-navigation-selection-lens-opacity'),
          opacity: widget.selectedOrdinal >= 0 || _dragging ? 1 : 0,
          duration: fadeDuration,
          curve: Curves.easeOutCubic,
          child: IgnorePointer(
            // Src-over optics can retain the complete shadow and
            // gradients while only their composited position changes. Other
            // platforms retain direct paint: soft-light depends on the live
            // destination and must not be cached against transparent pixels.
            child: compatibleBlendMode
                ? RepaintBoundary(child: paintedLens)
                : paintedLens,
          ),
        );
        Widget refractedLens(Size base, double scale, Widget highlight) =>
            Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -base.width * (_activeScale - 1) / 2 - 1,
                  top: -base.height * (_activeScale - 1) * 0.7 - 1,
                  width: base.width * _activeScale + 2,
                  height: base.height * _activeScale + 2,
                  child: IgnorePointer(
                    child: LiquidGlassRefractiveLens(
                      baseSize: base,
                      scale: scale,
                      maxScale: _activeScale,
                      // Taps only translate the retained highlight. Capture
                      // and refract the backdrop while dragging and settling.
                      enabled:
                          !reducedMotion &&
                          (_dragging || _pressGrowth.value > 0),
                    ),
                  ),
                ),
                Transform.scale(
                  key: const ValueKey('bottom-navigation-selection-lens-scale'),
                  scale: scale,
                  alignment: const Alignment(0, 0.4),
                  child: highlight,
                ),
              ],
            );
        final selection = Stack(
          key: const ValueKey('bottom-navigation-selection-stack'),
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            // Paint the controls once, before the live lens, so its backdrop
            // includes their actual glyphs. Only pixels covered by the droplet
            // are refracted; the rest of the row and its hit targets stay put.
            // Do not repaint a second, undistorted copy above the filter.
            ClipRRect(
              key: const ValueKey('bottom-navigation-refracted-controls'),
              borderRadius: BorderRadius.circular(34),
              child: widget.child,
            ),
            if (widget.itemCount == 1)
              Positioned(
                key: const ValueKey(
                  'bottom-navigation-selection-lens-position',
                ),
                left: 3,
                top: 2,
                right: 3,
                bottom: 2,
                child: refractedLens(
                  Size(
                    math.max(0, constraints.maxWidth - 6),
                    math.max(0, constraints.maxHeight - 4),
                  ),
                  1,
                  lens,
                ),
              )
            else
              ValueListenableBuilder<double?>(
                valueListenable: _dragOrdinal,
                // Travel only changes this retained subtree's transform.
                // Growth and refraction have their own clock, active only
                // while dragging and during its release animation.
                child: AnimatedBuilder(
                  animation: _pressGrowth,
                  child: lens,
                  builder: (context, child) => refractedLens(
                    Size(
                      math.max(0, slotWidth - 6),
                      math.max(0, constraints.maxHeight - 4),
                    ),
                    1 +
                        Curves.easeOutCubic.transform(_pressGrowth.value) *
                            (_activeScale - 1),
                    child!,
                  ),
                ),
                builder: (context, dragOrdinal, child) =>
                    TweenAnimationBuilder<double>(
                      key: const ValueKey(
                        'bottom-navigation-selection-lens-position',
                      ),
                      tween: Tween<double>(
                        end: slotWidth * (dragOrdinal ?? ordinal) + 3,
                      ),
                      duration: dragOrdinal != null
                          ? Duration.zero
                          : travelDuration,
                      curve: Curves.easeOutQuart,
                      child: child,
                      builder: (context, left, child) => Positioned(
                        left: 0,
                        top: 2,
                        bottom: 2,
                        width: math.max(0, slotWidth - 6),
                        child: Transform.translate(
                          offset: Offset(left, 0),
                          child: child,
                        ),
                      ),
                    ),
              ),
          ],
        );
        if (widget.onOrdinalSelected == null || slotWidth <= 0) {
          return selection;
        }
        return Listener(
          onPointerDown: _beginInteraction,
          onPointerUp: (event) {
            if (event.pointer != _pointer) return;
            _endInteraction(
              commit:
                  event.localPosition.dy >= -12 &&
                  event.localPosition.dy <= constraints.maxHeight + 12,
            );
          },
          onPointerCancel: (event) {
            if (event.pointer == _pointer) _endInteraction();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (details) =>
                _updateDrag(details.localPosition, slotWidth),
            onHorizontalDragUpdate: (details) =>
                _updateDrag(details.localPosition, slotWidth),
            onHorizontalDragCancel: _endInteraction,
            child: selection,
          ),
        );
      },
    );
  }
}

class _LiquidNavigationSelectionPainter extends CustomPainter {
  const _LiquidNavigationSelectionPainter({
    required this.brightness,
    required this.accent,
    required this.highContrast,
    required this.useCompatibleBlendMode,
  });

  final Brightness brightness;
  final Color accent;
  final bool highContrast;
  final bool useCompatibleBlendMode;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dark = brightness == Brightness.dark;
    final contrast =
        (highContrast ? 1.25 : 1.0) *
        LiquidGlassSurface.chromeOpacity *
        LiquidGlassSurface.chromeIntensity;
    final opticalBlendMode = useCompatibleBlendMode
        ? BlendMode.srcOver
        : BlendMode.softLight;
    final bounds = (Offset.zero & size).deflate(0.75);
    final radius = BorderRadius.circular(bounds.height / 2);
    final shape = radius.toRSuperellipse(bounds);
    final shadowBounds = bounds.shift(const Offset(0, 1.5));

    canvas.drawRSuperellipse(
      radius.toRSuperellipse(shadowBounds),
      Paint()
        ..color = Colors.black.withValues(
          alpha: ((dark ? 0.19 : 0.11) * contrast).clamp(0.0, 0.26),
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 4.5),
    );
    canvas.drawRSuperellipse(
      shape,
      Paint()
        ..blendMode = opticalBlendMode
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.15 : 0.2),
            Colors.transparent,
            Colors.black.withValues(alpha: dark ? 0.11 : 0.065),
            Colors.white.withValues(alpha: dark ? 0.075 : 0.1),
          ],
          stops: const [0, 0.3, 0.72, 1],
        ).createShader(bounds),
    );
    canvas.drawRSuperellipse(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = highContrast ? 1.35 : 1.0
        ..blendMode = opticalBlendMode
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.66 : 0.74),
            accent.withValues(alpha: dark ? 0.14 : 0.1),
            Colors.white.withValues(alpha: dark ? 0.42 : 0.52),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(bounds),
    );
    final innerBounds = bounds.deflate(1.5);
    if (!innerBounds.isEmpty) {
      canvas.drawRSuperellipse(
        BorderRadius.circular(
          innerBounds.height / 2,
        ).toRSuperellipse(innerBounds),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.65
          ..blendMode = opticalBlendMode
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: dark ? 0.18 : 0.12),
              Colors.transparent,
              Colors.black.withValues(alpha: dark ? 0.13 : 0.08),
            ],
            stops: const [0, 0.56, 1],
          ).createShader(innerBounds),
      );
    }
  }

  @override
  bool shouldRepaint(_LiquidNavigationSelectionPainter oldDelegate) =>
      oldDelegate.brightness != brightness ||
      oldDelegate.accent != accent ||
      oldDelegate.highContrast != highContrast ||
      oldDelegate.useCompatibleBlendMode != useCompatibleBlendMode;
}

class _DetachedSearchButton extends StatelessWidget {
  const _DetachedSearchButton({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _AppDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final animatedIcon = TweenAnimationBuilder<double>(
      key: ValueKey('bottom-navigation-selection-${destination.index}'),
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => Transform.scale(
        key: ValueKey('bottom-navigation-icon-scale-${destination.index}'),
        scale: lerpDouble(1, 1.12, value)!,
        child: InutilIcon(
          destination.glyph,
          size: 26,
          filled: selected,
          color: Color.lerp(colors.onSurfaceVariant, colors.primary, value),
        ),
      ),
    );
    final hoverTarget = LiquidGlassHoverTarget(
      key: ValueKey('bottom-navigation-hover-glass-${destination.index}'),
      borderRadius: BorderRadius.circular(32),
      intensity: 0.72,
      // An Android emulator reports the host cursor as a mouse and can leave
      // this droplet latched over a single item. That extra rim intersects the
      // parent capsule and makes one cap look thicker than the Search orb.
      enabled: _supportsNavigationHover(context),
      child: Center(child: animatedIcon),
    );
    return Tooltip(
      message: destination.label,
      excludeFromSemantics: true,
      child: Semantics(
        key: const ValueKey('bottom-navigation-detached-search'),
        label: destination.label,
        button: true,
        selected: selected,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('bottom-navigation-item-${destination.index}'),
          onTap: onTap,
          customBorder: const CircleBorder(),
          splashFactory: NoSplash.splashFactory,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return colors.primary.withValues(alpha: 0.12);
            }
            return Colors.transparent;
          }),
          child: hoverTarget,
        ),
      ),
    );
  }
}

class _BottomNavigationItem extends StatelessWidget {
  const _BottomNavigationItem({
    required this.destinationIndex,
    required this.glyph,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.liquidGlass,
    this.semanticsKey,
    this.semanticsHint,
    this.semanticsExpanded,
    this.iconOnly = false,
  });

  final int destinationIndex;
  final InutilGlyph glyph;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool liquidGlass;
  final Key? semanticsKey;
  final String? semanticsHint;
  final bool? semanticsExpanded;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = colors.primary;
    final inactive = colors.onSurfaceVariant.withValues(alpha: 0.72);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final animatedSelection = TweenAnimationBuilder<double>(
      key: ValueKey('bottom-navigation-selection-$destinationIndex'),
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        final foreground = Color.lerp(inactive, active, value)!;
        if (iconOnly) {
          return Center(
            child: Transform.scale(
              key: ValueKey('bottom-navigation-icon-scale-$destinationIndex'),
              scale: lerpDouble(1, 1.12, value)!,
              child: InutilIcon(
                glyph,
                color: foreground,
                size: 26,
                filled: selected,
              ),
            ),
          );
        }
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Colors.transparent,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.scale(
                key: ValueKey('bottom-navigation-icon-scale-$destinationIndex'),
                scale: lerpDouble(1, 1.12, value)!,
                child: InutilIcon(
                  glyph,
                  color: foreground,
                  size: 25,
                  filled: value > 0.5,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall!.copyWith(
                  color: foreground,
                  fontSize: 11.2,
                  letterSpacing: 0.1,
                  fontWeight: FontWeight.lerp(
                    FontWeight.w500,
                    FontWeight.w800,
                    value,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: lerpDouble(0, 16, value)!,
                height: 2.5,
                decoration: BoxDecoration(
                  color: active.withValues(alpha: value),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ],
          ),
        );
      },
    );
    final scaledSelection = liquidGlass
        ? MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.35,
            child: animatedSelection,
          )
        : animatedSelection;
    final item = liquidGlass
        ? LiquidGlassHoverTarget(
            key: ValueKey('bottom-navigation-hover-glass-$destinationIndex'),
            borderRadius: BorderRadius.circular(iconOnly ? 32 : 22),
            intensity: 0.72,
            // Bottom navigation is touch chrome on Android, including when it
            // is hosted by an emulator with a desktop mouse attached. Keeping
            // hover droplets desktop-only leaves every mobile edge on the
            // same single LiquidGlassSurface.
            enabled: _supportsNavigationHover(context),
            child: scaledSelection,
          )
        : scaledSelection;
    final control = InkWell(
      key: ValueKey('bottom-navigation-item-$destinationIndex'),
      onTap: onTap,
      borderRadius: iconOnly ? null : BorderRadius.circular(appNavItemRadius),
      customBorder: iconOnly ? const CircleBorder() : null,
      splashFactory: liquidGlass ? NoSplash.splashFactory : null,
      overlayColor: liquidGlass
          ? WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return active.withValues(alpha: 0.12);
              }
              return Colors.transparent;
            })
          : null,
      child: item,
    );
    if (!liquidGlass) {
      return control;
    }
    final semantics = Semantics(
      key:
          semanticsKey ??
          ValueKey('bottom-navigation-primary-destination-$destinationIndex'),
      label: label,
      hint: semanticsHint,
      button: true,
      selected: selected,
      expanded: semanticsExpanded,
      onTap: onTap,
      excludeSemantics: true,
      child: control,
    );
    if (!iconOnly) {
      return semantics;
    }
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: semantics,
    );
  }
}

class _SideNavigation extends StatelessWidget {
  const _SideNavigation({
    required this.selectedIndex,
    required this.dimPlaybackBackground,
    required this.transitionDuration,
    required this.onSelected,
    required this.destinations,
    this.showNowPlayingToggle = false,
    this.nowPlayingRailOpen = false,
    this.onToggleNowPlayingRail,
  });

  final int selectedIndex;
  final bool dimPlaybackBackground;
  final Duration transitionDuration;
  final ValueChanged<int> onSelected;
  final List<_AppDestination> destinations;
  final bool showNowPlayingToggle;
  final bool nowPlayingRailOpen;
  final VoidCallback? onToggleNowPlayingRail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final transparent = surfaceMode.usesBackdrop;
    final liquidGlass = surfaceMode.isLiquidGlass;
    const liquidRadius = BorderRadius.horizontal(right: Radius.circular(28));
    final surface = AnimatedContainer(
      key: const ValueKey('side-navigation-surface'),
      duration: transitionDuration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: AppColors.surfaceChromeFor(
          context,
          accentModeAlpha: dimPlaybackBackground ? 0.72 : 0.9,
          transparentDarkAlpha: dimPlaybackBackground ? 0.28 : 0.34,
          transparentLightAlpha: dimPlaybackBackground ? 0.34 : 0.42,
          accentTintAlpha: transparent ? 0.05 : 0.06,
        ),
        border: liquidGlass
            ? null
            : Border(
                right: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
        borderRadius: liquidGlass ? liquidRadius : null,
      ),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: 248,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 20, 18, 26),
                child: _SideNavigationBrand(),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: destinations.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final destination = destinations[index];
                    return _SideNavigationItem(
                      destinationIndex: destination.index,
                      glyph: destination.glyph,
                      label: destination.label,
                      selected: selectedIndex == destination.index,
                      onTap: () => onSelected(destination.index),
                    );
                  },
                ),
              ),
              if (showNowPlayingToggle && onToggleNowPlayingRail != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 92),
                  child: InkWell(
                    key: const ValueKey('side-navigation-now-playing-toggle'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: onToggleNowPlayingRail,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: nowPlayingRailOpen
                            ? const Color(0xFF1ED760).withValues(alpha: 0.14)
                            : AppColors.cardSurfaceFor(context),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: nowPlayingRailOpen
                              ? const Color(0xFF1ED760).withValues(alpha: 0.36)
                              : AppColors.cardBorderFor(context),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.movie_filter_rounded,
                            size: 18,
                            color: nowPlayingRailOpen
                                ? const Color(0xFF1ED760)
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Ahora suena · Canvas',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: nowPlayingRailOpen
                                    ? const Color(0xFF1ED760)
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (surfaceMode.isLiquidGlass) {
      return LiquidGlassSurface(
        key: const ValueKey('side-navigation-liquid-glass'),
        borderRadius: liquidRadius,
        blurSigma: 8,
        intensity: 1,
        edgeTreatment: LiquidGlassEdgeTreatment.none,
        child: surface,
      );
    }
    final blurSigma = !AppPlatform.isFlutterTest && AppPlatform.isLinux
        ? (transparent ? 9.0 : 12.0)
        : (transparent ? 18.0 : 32.0);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: surface,
      ),
    );
  }
}

class _SideNavigationItem extends StatelessWidget {
  const _SideNavigationItem({
    required this.destinationIndex,
    required this.glyph,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final int destinationIndex;
  final InutilGlyph glyph;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = Theme.of(context).colorScheme.primary;
    final inactive = Theme.of(context).colorScheme.onSurfaceVariant;
    final itemBorderRadius = BorderRadius.circular(10);
    final liquidGlass = AppColors.surfaceBackgroundModeFor(
      context,
    ).isLiquidGlass;
    final selectedSurface = liquidGlass
        ? Colors.transparent
        : AppColors.cardSurfaceFor(context);
    final selectedBorder = liquidGlass
        ? Colors.transparent
        : AppColors.cardBorderFor(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final animatedSelection = TweenAnimationBuilder<double>(
      key: ValueKey('side-navigation-selection-$destinationIndex'),
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        final foreground = Color.lerp(inactive, active, value)!;
        return Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: Color.lerp(Colors.transparent, selectedSurface, value),
            borderRadius: itemBorderRadius,
            border: Border.all(
              color: Color.lerp(Colors.transparent, selectedBorder, value)!,
            ),
          ),
          child: Row(
            children: [
              Transform.scale(
                key: ValueKey('side-navigation-icon-scale-$destinationIndex'),
                scale: lerpDouble(1, 1.12, value)!,
                child: InutilIcon(
                  glyph,
                  color: foreground,
                  size: 25,
                  filled: value > 0.5,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall!.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.lerp(
                      FontWeight.w700,
                      FontWeight.w900,
                      value,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    final item = liquidGlass
        ? LiquidGlassHoverTarget(
            key: ValueKey('side-navigation-hover-glass-$destinationIndex'),
            borderRadius: BorderRadius.circular(16),
            intensity: 0.7,
            child: animatedSelection,
          )
        : animatedSelection;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('side-navigation-item-$destinationIndex'),
        onTap: onTap,
        borderRadius: itemBorderRadius,
        hoverColor: liquidGlass ? Colors.transparent : const Color(0x12080A08),
        focusColor: const Color(0x18080A08),
        highlightColor: liquidGlass
            ? Colors.transparent
            : const Color(0x22080A08),
        splashFactory: liquidGlass ? NoSplash.splashFactory : null,
        child: item,
      ),
    );
  }
}

class _SideNavigationBrand extends StatelessWidget {
  const _SideNavigationBrand();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const InutilLogo(size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              AppConstants.appName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              strutStyle: const StrutStyle(
                fontSize: 14,
                height: 1.1,
                forceStrutHeight: true,
              ),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontSize: 15,
                height: 1.1,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersistentCurrentViews extends StatefulWidget {
  const _PersistentCurrentViews({
    required this.selectedIndex,
    required this.homeIndex,
    required this.searchIndex,
    required this.localIndex,
    required this.playerIndex,
    required this.libraryIndex,
    required this.settingsIndex,
    required this.viewportBottomPadding,
    required this.contentBottomPadding,
    required this.playerTransitionDuration,
    required this.playerReverseTransitionDuration,
    required this.playerTransitionActive,
    required this.enablePlayerCapsuleMorph,
    required this.miniPlayerMorphHeight,
    required this.miniPlayerMorphBottomOffset,
    required this.miniPlayerMorphHorizontalInset,
    required this.miniPlayerMorphBorderRadius,
    required this.libraryNavigationController,
    required this.localMusicNavigationController,
    required this.settingsNavigationController,
    required this.playerStyle,
    required this.playerArtworkStyle,
    required this.animatedArtworkEnabled,
    required this.spotifyCanvasEnabled,
    required this.appleAnimatedArtworkEnabled,
    required this.onOpenPlayer,
    required this.onCollapsePlayer,
    required this.onOpenSearch,
    required this.onAddRemoteTracksToPlaylist,
  });

  final int selectedIndex;
  final int homeIndex;
  final int searchIndex;
  final int localIndex;
  final int playerIndex;
  final int libraryIndex;
  final int settingsIndex;
  final double viewportBottomPadding;
  final double contentBottomPadding;
  final Duration playerTransitionDuration;
  final Duration playerReverseTransitionDuration;
  final bool playerTransitionActive;
  final bool enablePlayerCapsuleMorph;
  final double miniPlayerMorphHeight;
  final double miniPlayerMorphBottomOffset;
  final double miniPlayerMorphHorizontalInset;
  final double miniPlayerMorphBorderRadius;
  final LibraryNavigationController libraryNavigationController;
  final LocalMusicNavigationController localMusicNavigationController;
  final SettingsNavigationController settingsNavigationController;
  final PlayerStyle playerStyle;
  final PlayerArtworkStyle playerArtworkStyle;
  final bool animatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final bool appleAnimatedArtworkEnabled;
  final VoidCallback onOpenPlayer;
  final VoidCallback onCollapsePlayer;
  final VoidCallback onOpenSearch;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  // Compare inputs, not widgets or descendants. Inherited themes/locales and
  // Riverpod updates still reach each page normally, while chrome-only shell
  // updates can keep the exact same child widget instance.
  Object get configuration => (
    selectedIndex,
    homeIndex,
    searchIndex,
    localIndex,
    playerIndex,
    libraryIndex,
    settingsIndex,
    viewportBottomPadding,
    contentBottomPadding,
    playerTransitionDuration,
    playerReverseTransitionDuration,
    playerTransitionActive,
    enablePlayerCapsuleMorph,
    libraryNavigationController,
    localMusicNavigationController,
    settingsNavigationController,
    playerStyle,
    playerArtworkStyle,
    animatedArtworkEnabled,
    spotifyCanvasEnabled,
    appleAnimatedArtworkEnabled,
    onOpenPlayer,
    onCollapsePlayer,
    onOpenSearch,
    onAddRemoteTracksToPlaylist,
  );

  @override
  State<_PersistentCurrentViews> createState() =>
      _PersistentCurrentViewsState();
}

class _PersistentCurrentViewsState extends State<_PersistentCurrentViews> {
  late final Set<int> _visitedIndexes = {widget.selectedIndex};
  final _homeContent = _PersistentViewContentCache();
  final _searchContent = _PersistentViewContentCache();
  final _localContent = _PersistentViewContentCache();
  final _libraryContent = _PersistentViewContentCache();
  final _settingsContent = _PersistentViewContentCache();
  late final bool _playerWasInitialDestination;
  late bool _playerVisuallyCoversBrowsing =
      widget.selectedIndex == widget.playerIndex;
  Timer? _playerTransitionMilestoneTimer;
  int? _playerTransitionOriginIndex;
  int _tabTransitionDirection = 1;

  @override
  void initState() {
    super.initState();
    _playerWasInitialDestination = widget.selectedIndex == widget.playerIndex;
    if (!_playerWasInitialDestination &&
        AppPlatform.isMobileTargetPlatform(defaultTargetPlatform)) {
      // Construct the full player after the first visible frame. Its artwork
      // can then decode while the user is still browsing instead of during
      // the first mini-player expansion.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _visitedIndexes.contains(widget.playerIndex)) {
          return;
        }
        setState(() => _visitedIndexes.add(widget.playerIndex));
      });
    }
  }

  @override
  void didUpdateWidget(covariant _PersistentCurrentViews oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visitedIndexes.add(widget.selectedIndex);
    if (widget.selectedIndex != oldWidget.selectedIndex &&
        widget.selectedIndex != widget.playerIndex &&
        oldWidget.selectedIndex != widget.playerIndex) {
      _tabTransitionDirection =
          widget.selectedIndex > oldWidget.selectedIndex ? 1 : -1;
    }
    if (widget.selectedIndex != oldWidget.selectedIndex &&
        (widget.selectedIndex == widget.playerIndex ||
            oldWidget.selectedIndex == widget.playerIndex)) {
      _playerTransitionOriginIndex = oldWidget.selectedIndex;
      _schedulePlayerTransitionMilestone();
    }
    if (!widget.playerTransitionActive) {
      _playerTransitionMilestoneTimer?.cancel();
      _playerTransitionMilestoneTimer = null;
      _playerVisuallyCoversBrowsing =
          widget.selectedIndex == widget.playerIndex;
      _playerTransitionOriginIndex = null;
    }
  }

  void _schedulePlayerTransitionMilestone() {
    _playerTransitionMilestoneTimer?.cancel();
    _playerTransitionMilestoneTimer = null;
    final enteringPlayer = widget.selectedIndex == widget.playerIndex;
    if (!widget.playerTransitionActive) {
      _playerVisuallyCoversBrowsing = enteringPlayer;
      return;
    }

    // Match a maintained route: browsing remains rendered beneath the full
    // player while it enters and is revealed immediately when it reverses.
    _playerVisuallyCoversBrowsing = !enteringPlayer;
    final delay = enteringPlayer
        ? widget.playerTransitionDuration
        : Duration.zero;
    if (delay == Duration.zero) {
      _playerVisuallyCoversBrowsing = enteringPlayer;
      return;
    }
    _playerTransitionMilestoneTimer = Timer(delay, () {
      _playerTransitionMilestoneTimer = null;
      if (mounted) {
        setState(() => _playerVisuallyCoversBrowsing = enteringPlayer);
      }
    });
  }

  @override
  void dispose() {
    _playerTransitionMilestoneTimer?.cancel();
    super.dispose();
  }

  bool _isBrowsingViewSelected(int index) {
    final awaitingExitFade =
        widget.playerTransitionActive &&
        _playerTransitionOriginIndex == widget.playerIndex &&
        _playerVisuallyCoversBrowsing;
    return widget.selectedIndex == index && !awaitingExitFade;
  }

  bool _keepBrowsingViewVisible(int index) {
    return widget.playerTransitionActive &&
        widget.selectedIndex == widget.playerIndex &&
        _playerTransitionOriginIndex == index &&
        !_playerVisuallyCoversBrowsing;
  }

  bool _switchBrowsingViewImmediately(int index) {
    return widget.selectedIndex == widget.playerIndex ||
        (widget.playerTransitionActive && widget.selectedIndex == index);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_visitedIndexes.contains(widget.homeIndex))
          _PersistentViewSlot(
            key: const ValueKey('home-view'),
            selected: _isBrowsingViewSelected(widget.homeIndex),
            keepVisible: _keepBrowsingViewVisible(widget.homeIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.homeIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _homeContent.resolve(
              (
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.onAddRemoteTracksToPlaylist,
              ),
              () => _HomeView(
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.searchIndex))
          _PersistentViewSlot(
            key: const ValueKey('search-view'),
            selected: _isBrowsingViewSelected(widget.searchIndex),
            keepVisible: _keepBrowsingViewVisible(widget.searchIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.searchIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _searchContent.resolve(
              (
                widget.selectedIndex == widget.searchIndex,
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.onAddRemoteTracksToPlaylist,
              ),
              () => SearchView(
                active: widget.selectedIndex == widget.searchIndex,
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                onAddToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.localIndex))
          _PersistentViewSlot(
            key: const ValueKey('local-view'),
            selected: _isBrowsingViewSelected(widget.localIndex),
            keepVisible: _keepBrowsingViewVisible(widget.localIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.localIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _localContent.resolve(
              (
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.localMusicNavigationController,
              ),
              () => LocalMusicPanel(
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                navigationController: widget.localMusicNavigationController,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.libraryIndex))
          _PersistentViewSlot(
            key: const ValueKey('library-view'),
            selected: _isBrowsingViewSelected(widget.libraryIndex),
            keepVisible: _keepBrowsingViewVisible(widget.libraryIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.libraryIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _libraryContent.resolve(
              (
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.libraryNavigationController,
              ),
              () => LibraryPanel(
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                navigationController: widget.libraryNavigationController,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.settingsIndex))
          _PersistentViewSlot(
            key: const ValueKey('settings-view'),
            selected: _isBrowsingViewSelected(widget.settingsIndex),
            keepVisible: _keepBrowsingViewVisible(widget.settingsIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.settingsIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _settingsContent.resolve(
              (
                widget.contentBottomPadding,
                widget.selectedIndex == widget.settingsIndex,
                widget.settingsNavigationController,
              ),
              () => SettingsPanel(
                bottomContentPadding: widget.contentBottomPadding,
                active: widget.selectedIndex == widget.settingsIndex,
                navigationController: widget.settingsNavigationController,
              ),
            ),
          ),
        // The player is the transition foreground. Keeping it last lets the
        // outgoing browsing view remain perfectly still underneath, just as
        // it does while the Lyrics route enters and leaves.
        if (_visitedIndexes.contains(widget.playerIndex))
          _PersistentViewSlot(
            key: const ValueKey('player-view'),
            selected: widget.selectedIndex == widget.playerIndex,
            bottomPadding: 0,
            transitionStyle: _PersistentViewTransitionStyle.player,
            transitionDuration: widget.playerTransitionDuration,
            reverseTransitionDuration: widget.playerReverseTransitionDuration,
            keepTickerEnabled: widget.playerTransitionActive,
            animateInitialEntry: !_playerWasInitialDestination,
            enableCapsuleMorph: widget.enablePlayerCapsuleMorph,
            morphOriginHeight: widget.miniPlayerMorphHeight,
            morphOriginBottomOffset: widget.miniPlayerMorphBottomOffset,
            morphOriginHorizontalInset: widget.miniPlayerMorphHorizontalInset,
            morphOriginBorderRadius: widget.miniPlayerMorphBorderRadius,
            child: _MobilePlaybackSystemBars(
              playerVisible: true,
              regionKey: const ValueKey('player-status-bar-style'),
              child: PlayerPanel(
                active:
                    widget.selectedIndex == widget.playerIndex ||
                    widget.playerTransitionActive,
                transitioning: widget.playerTransitionActive,
                onOpenSearch: widget.onOpenSearch,
                onCollapse: widget.onCollapsePlayer,
                // Keep the dark artwork backdrop scoped to the player. The
                // navigation and queue remain on the surrounding app theme.
                drawBackground: true,
                style: widget.playerStyle,
                artworkStyle: widget.playerArtworkStyle,
                animatedArtworkEnabled: widget.animatedArtworkEnabled,
                spotifyCanvasEnabled: widget.spotifyCanvasEnabled,
                appleAnimatedArtworkEnabled: widget.appleAnimatedArtworkEnabled,
                trackTransitionsEnabled:
                    widget.selectedIndex == widget.playerIndex ||
                    widget.playerTransitionActive,
              ),
            ),
          ),
      ],
    );
  }
}

/// Retains only the latest constructor configuration for one browsing page.
/// Reusing its widget skips parent-driven rebuilds during a tab transition;
/// provider, Theme and MediaQuery dependencies still notify its Element.
class _PersistentViewContentCache {
  Object? _configuration;
  Widget? _content;

  Widget resolve(Object configuration, Widget Function() create) {
    if (_content == null || _configuration != configuration) {
      _configuration = configuration;
      _content = create();
    }
    return _content!;
  }
}

enum _PersistentViewTransitionStyle { tab, player }

class _PersistentViewSlot extends StatefulWidget {
  const _PersistentViewSlot({
    required this.selected,
    required this.bottomPadding,
    required this.child,
    this.transitionStyle = _PersistentViewTransitionStyle.tab,
    this.transitionDuration,
    this.reverseTransitionDuration,
    this.transitionDirection = 1,
    this.keepTickerEnabled = false,
    this.animateInitialEntry = true,
    this.keepVisible = false,
    this.instantVisibilityChange = false,
    this.enableCapsuleMorph = false,
    this.morphOriginHeight = 72.0,
    this.morphOriginBottomOffset = 82.0,
    this.morphOriginHorizontalInset = 8.0,
    this.morphOriginBorderRadius = 32.0,
    super.key,
  });

  final bool selected;
  final double bottomPadding;
  final Widget child;
  final _PersistentViewTransitionStyle transitionStyle;
  final Duration? transitionDuration;
  final Duration? reverseTransitionDuration;
  final int transitionDirection;
  final bool keepTickerEnabled;
  final bool animateInitialEntry;
  final bool keepVisible;
  final bool instantVisibilityChange;
  final bool enableCapsuleMorph;
  final double morphOriginHeight;
  final double morphOriginBottomOffset;
  final double morphOriginHorizontalInset;
  final double morphOriginBorderRadius;

  @override
  State<_PersistentViewSlot> createState() => _PersistentViewSlotState();
}

class _PersistentViewSlotState extends State<_PersistentViewSlot>
    with SingleTickerProviderStateMixin {
  bool _hasEntered = false;
  late final AnimationController _tabController;
  int _activeDirection = 1;

  bool get _isPlayerStyle =>
      widget.transitionStyle == _PersistentViewTransitionStyle.player;

  @override
  void initState() {
    super.initState();
    _activeDirection = widget.transitionDirection;
    _tabController = AnimationController(
      vsync: this,
      duration: widget.transitionDuration ?? const Duration(milliseconds: 280),
      reverseDuration:
          widget.reverseTransitionDuration ?? const Duration(milliseconds: 220),
      value: widget.selected && !widget.animateInitialEntry ? 1.0 : 0.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    if (widget.selected) {
      // A player restored as the initial destination has no preceding shell
      // state to transition from. Mount it fully visible on its first frame.
      if (!widget.animateInitialEntry) {
        _hasEntered = true;
      } else {
        _scheduleEntryAnimation();
      }
    } else {
      _hasEntered = true;
    }
  }

  @override
  void didUpdateWidget(covariant _PersistentViewSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasVisible = oldWidget.selected || oldWidget.keepVisible;
    final nowVisible = widget.selected || widget.keepVisible;
    if (widget.selected && !oldWidget.selected) {
      _activeDirection = widget.transitionDirection;
      if (widget.instantVisibilityChange) {
        _hasEntered = true;
      } else if (!_hasEntered) {
        // Newly mounted destinations still need one hidden frame. A retained
        // destination is already resting at its hidden offset, so changing
        // its target immediately avoids adding a frame of input latency.
        _scheduleEntryAnimation();
      }
    } else if (!widget.selected && oldWidget.selected) {
      _activeDirection = widget.transitionDirection;
    }

    if (!_isPlayerStyle &&
        (wasVisible != nowVisible ||
            widget.instantVisibilityChange !=
                oldWidget.instantVisibilityChange)) {
      _syncTabAnimation(nowVisible);
    }
  }

  void _syncTabAnimation(bool visible) {
    if (_isPlayerStyle) return;
    final disableAnimations =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final enterDuration =
        widget.transitionDuration ?? const Duration(milliseconds: 280);
    final exitDuration =
        widget.reverseTransitionDuration ?? const Duration(milliseconds: 220);
    if (disableAnimations ||
        widget.instantVisibilityChange ||
        enterDuration == Duration.zero) {
      _tabController.value = visible ? 1.0 : 0.0;
    } else if (visible) {
      _tabController.animateTo(
        1.0,
        duration: enterDuration,
        curve: Curves.easeOutCubic,
      );
    } else {
      _tabController.animateTo(
        0.0,
        duration: exitDuration,
        curve: Curves.easeInOutCubic,
      );
    }
  }

  void _scheduleEntryAnimation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _hasEntered = true);
        if (!_isPlayerStyle && (widget.selected || widget.keepVisible)) {
          _syncTabAnimation(true);
        }
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final stableGlassTabGeometry =
        Theme.of(context).platform == TargetPlatform.android &&
        AppColors.surfaceBackgroundModeFor(context).isLiquidGlass;
    final duration = disableAnimations || widget.instantVisibilityChange
        ? Duration.zero
        : widget.transitionDuration ?? const Duration(milliseconds: 280);
    final reverseDuration = disableAnimations || widget.instantVisibilityChange
        ? Duration.zero
        : widget.reverseTransitionDuration ??
              const Duration(milliseconds: 220);
    final visible = widget.selected || widget.keepVisible;
    final entered = visible && (_hasEntered || disableAnimations);
    if (!_isPlayerStyle && disableAnimations) {
      _tabController.value = entered ? 1.0 : 0.0;
    }
    final playerTransition = _isPlayerStyle;
    final tickerContent = TickerMode(
      enabled: widget.selected || widget.keepTickerEnabled,
      // Browsing pages keep their original safe viewport throughout player
      // transitions. The full player owns only its controls' inset, allowing
      // its artwork background to paint behind the system status bar.
      child: SafeArea(
        top: !playerTransition,
        left: false,
        right: false,
        bottom: false,
        child: widget.child,
      ),
    );
    final transitionedContent = playerTransition
        // Use exactly the same maintained-page motion as Lyrics: the artwork,
        // metadata, bars, and controls travel and fade as one surface.
        ? PlaybackPageVisibilityTransition(
            fadeKey: const ValueKey('player-view-fade-transition'),
            visible: entered,
            duration: duration,
            reverseDuration: reverseDuration,
            animateInitialEntry: widget.animateInitialEntry,
            slideKey: const ValueKey('player-view-slide-transition'),
            repaintBoundaryKey: const ValueKey('player-view-repaint-boundary'),
            enableCapsuleMorph: widget.enableCapsuleMorph,
            morphOriginHeight: widget.morphOriginHeight,
            morphOriginBottomOffset: widget.morphOriginBottomOffset,
            morphOriginHorizontalInset: widget.morphOriginHorizontalInset,
            morphOriginBorderRadius: widget.morphOriginBorderRadius,
            child: tickerContent,
          )
        : AnimatedBuilder(
            animation: _tabController,
            child: RepaintBoundary(child: tickerContent),
            builder: (context, child) {
              final value = _tabController.value;
              final isHidden = !visible && value <= 0.001;
              final slideFactor = stableGlassTabGeometry
                  ? 0.0
                  : (1.0 - value) *
                        (widget.selected ? 0.032 : -0.022) *
                        _activeDirection;
              final scale = stableGlassTabGeometry
                  ? 1.0
                  : lerpDouble(widget.selected ? 0.986 : 0.992, 1.0, value)!;
              return Offstage(
                offstage: isHidden,
                child: Opacity(
                  opacity: value.clamp(0.0, 1.0),
                  child: FractionalTranslation(
                    translation: Offset(slideFactor, 0),
                    child: Transform.scale(scale: scale, child: child),
                  ),
                ),
              );
            },
          );

    return Positioned.fill(
      child: Padding(
        padding: EdgeInsets.only(bottom: widget.bottomPadding),
        child: IgnorePointer(
          ignoring: !widget.selected,
          child: ExcludeFocus(
            excluding: !widget.selected,
            child: ExcludeSemantics(
              excluding: !widget.selected,
              child: transitionedContent,
            ),
          ),
        ),
      ),
    );
  }
}


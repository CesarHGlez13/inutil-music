import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../pages/remote_collection_detail_page.dart';
import '../pages/search_view.dart';
import '../providers/playback_artwork_provider.dart';
import '../widgets/library_panel.dart';
import '../widgets/local_music_panel.dart';
import '../widgets/settings_panel.dart';
import 'skin_bottom_navs.dart';
import 'skin_data_bridge.dart';
import 'skin_home_views.dart';
import 'skin_mini_players.dart';
import 'skin_now_playing.dart';

/// Complete cloned-interface shell: renders the active skin's Home, faithful
/// bottom navigation, faithful mini-player, and faithful full-screen player
/// while reusing Inutix Music's real views (Search, Library, Local, Settings)
/// and the same [HomePage] tab indices and callbacks.
class SkinnedInterfaceShell extends StatefulWidget {
  const SkinnedInterfaceShell({
    required this.skin,
    required this.selectedIndex,
    required this.homeIndex,
    required this.searchIndex,
    required this.localIndex,
    required this.libraryIndex,
    required this.settingsIndex,
    required this.playerIndex,
    required this.systemBottomInset,
    required this.libraryNavigationController,
    required this.localMusicNavigationController,
    required this.settingsNavigationController,
    required this.onSelectIndex,
    required this.onOpenPlayer,
    required this.onCollapsePlayer,
    required this.onOpenSearch,
    required this.onAddRemoteTracksToPlaylist,
    super.key,
  });

  final AppInterfaceTheme skin;
  final int selectedIndex;
  final int homeIndex;
  final int searchIndex;
  final int localIndex;
  final int libraryIndex;
  final int settingsIndex;
  final int playerIndex;
  final double systemBottomInset;
  final LibraryNavigationController libraryNavigationController;
  final LocalMusicNavigationController localMusicNavigationController;
  final SettingsNavigationController settingsNavigationController;
  final ValueChanged<int> onSelectIndex;
  final VoidCallback onOpenPlayer;
  final VoidCallback onCollapsePlayer;
  final VoidCallback onOpenSearch;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  State<SkinnedInterfaceShell> createState() => _SkinnedInterfaceShellState();
}

class _SkinnedInterfaceShellState extends State<SkinnedInterfaceShell>
    with SingleTickerProviderStateMixin {
  final Set<int> _visited = <int>{};

  // --- Apple Music mini -> full shared-element morph ---------------------
  // A proxy cover overlay flies between the mini-player cover rect and the
  // full-player cover rect while the real covers fade out/in, mirroring the
  // native Apple Music capsule morph (400ms open / 320ms close).
  final GlobalKey _stackKey = GlobalKey(debugLabel: 'skin-shell-stack');
  final GlobalKey _miniArtKey = GlobalKey(debugLabel: 'skin-mini-artwork');
  final GlobalKey _miniCompactArtKey = GlobalKey(
    debugLabel: 'skin-mini-artwork-compact',
  );
  final GlobalKey _playerArtKey = GlobalKey(debugLabel: 'skin-player-artwork');

  late final AnimationController _morphController;
  Rect? _cachedMiniRect;
  Rect? _playerRect;
  bool _lastMorphAnimating = false;

  /// Continuous scroll tracker for Apple Music iOS 26 dock collapse (collapses
  /// immediately on the first upward swipe and expands on the first downward
  /// swipe).
  final AppleDockScrollTracker _dockScrollTracker = AppleDockScrollTracker();

  /// Whether the Apple Music 5th tab ("Nuevo") is currently active inside the
  /// home slot.
  bool _appleNewTab = false;

  @override
  void initState() {
    super.initState();
    _visited.add(widget.homeIndex);
    _visited.add(widget.selectedIndex);
    _morphController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
      reverseDuration: const Duration(milliseconds: 320),
    )..addListener(_onMorphTick);
    // Direct entry into the player (e.g. opened from a notification) must
    // start with the morph timeline complete, otherwise the staggered
    // controls would render at Opacity(0).
    if (widget.selectedIndex == widget.playerIndex) {
      _morphController.value = 1.0;
    }
  }

  @override
  void dispose() {
    _dockScrollTracker.dispose();
    _morphController.dispose();
    super.dispose();
  }

  void _onMorphTick() {
    // Only rebuild the shell when the animation starts/ends; per-frame
    // updates happen inside the overlay's own AnimatedBuilder.
    final animating = _morphController.isAnimating;
    if (animating == _lastMorphAnimating) {
      return;
    }
    _lastMorphAnimating = animating;
    if (mounted) {
      setState(() {});
    }
  }

  Rect? _measureRect(GlobalKey targetKey) {
    final stackContext = _stackKey.currentContext;
    final targetContext = targetKey.currentContext;
    if (stackContext == null || targetContext == null) {
      return null;
    }
    final stackBox = stackContext.findRenderObject() as RenderBox?;
    final targetBox = targetContext.findRenderObject() as RenderBox?;
    if (stackBox == null || targetBox == null || !targetBox.hasSize) {
      return null;
    }
    final origin = targetBox.localToGlobal(Offset.zero, ancestor: stackBox);
    return origin & targetBox.size;
  }

  Rect _fallbackPlayerRect() {
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final size = stackBox != null && stackBox.hasSize
        ? stackBox.size
        : const Size(390, 780);
    final side = (size.shortestSide * 0.74).clamp(120.0, 360.0);
    return Offset((size.width - side) / 2, size.height * 0.16) &
        Size(side, side);
  }

  @override
  void didUpdateWidget(covariant SkinnedInterfaceShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _visited.add(widget.selectedIndex);
      // A fresh tab always starts at its scroll origin with the dock expanded.
      _dockScrollTracker.expand();
      if (widget.selectedIndex != widget.homeIndex) {
        _appleNewTab = false;
      }
    }
    if (oldWidget.skin != widget.skin) {
      _morphController.stop();
      _morphController.value = 0;
      _cachedMiniRect = null;
      _playerRect = null;
      _lastMorphAnimating = false;
      _dockScrollTracker.expand();
      _appleNewTab = false;
      return;
    }
    final isApple = widget.skin == AppInterfaceTheme.appleMusic;
    if (!isApple) {
      return;
    }
    final wasVisible = oldWidget.selectedIndex == oldWidget.playerIndex;
    final isVisible = widget.selectedIndex == widget.playerIndex;
    if (wasVisible == isVisible) {
      return;
    }
    if (isVisible) {
      // Opening: the mini-player is still mounted in the current tree, so
      // capture its cover rect before this frame removes it.
      final collapsed = _dockScrollTracker.collapsed.value;
      _cachedMiniRect =
          _measureRect(collapsed ? _miniCompactArtKey : _miniArtKey) ??
          _measureRect(collapsed ? _miniArtKey : _miniCompactArtKey) ??
          _cachedMiniRect;
      _playerRect = null;
      _morphController.forward();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final measured = _measureRect(_playerArtKey);
        if (measured != null &&
            measured != _playerRect &&
            widget.selectedIndex == widget.playerIndex) {
          setState(() => _playerRect = measured);
        }
      });
    } else {
      _morphController.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    final playerVisible = widget.selectedIndex == widget.playerIndex;
    final navHeight = SkinnedBottomNav.barHeightFor(skin);
    final isApple = skin == AppInterfaceTheme.appleMusic;
    final morphAnimating = isApple && _morphController.isAnimating;
    final morphOverlayVisible =
        isApple &&
        _cachedMiniRect != null &&
        // Only while the controller is actually moving: after `forward()`
        // completes, `value` stays at 1.0 and a `value > 0` test would keep
        // the proxy painted over the real cover forever.
        morphAnimating;

    final isLightCanvas =
        isApple &&
        !playerVisible &&
        Theme.brightnessOf(context) == Brightness.light;
    final shellBgColor = isApple
        ? (isLightCanvas ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
        : skin.canvasColor;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isLightCanvas
          ? SystemUiOverlayStyle.dark.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
            )
          : SystemUiOverlayStyle.light.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
            ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontFamily: skin.brandFontFamily),
        child: ColoredBox(
          color: shellBgColor,
        child: NotificationListener<ScrollNotification>(
          // Apple Music iOS 26 scroll collapse: continuous delta tracking
          // collapses the dock on the VERY FIRST upward swipe and expands on
          // the VERY FIRST downward swipe.
          onNotification: (notification) {
            if (skin != AppInterfaceTheme.appleMusic) {
              return false;
            }
            return _dockScrollTracker.handleNotification(notification);
          },
          child: Stack(
            key: _stackKey,
            fit: StackFit.expand,
            children: [
              // Retained tab content: each visited panel stays alive so search
              // focus, scroll positions, and settings routes survive tab changes.
              for (final index in _visited)
                if (index != widget.playerIndex)
                  _SkinViewSlot(
                    key: ValueKey('skin-tab-$index'),
                    visible: widget.selectedIndex == index,
                    child: _buildPanel(index),
                  ),
              if (_visited.contains(widget.playerIndex) || playerVisible)
                _SkinViewSlot(
                  key: const ValueKey('skin-tab-player'),
                  // Stay mounted through the closing morph so the proxy cover
                  // and staggered controls can fly back to the mini-player.
                  visible: playerVisible || morphAnimating,
                  child: SkinnedNowPlaying(
                    skin: skin,
                    onCollapse: widget.onCollapsePlayer,
                    visible: playerVisible || morphAnimating,
                    artworkKey: _playerArtKey,
                    morphAnimation: isApple ? _morphController : null,
                    hideArtwork: morphAnimating,
                  ),
                ),
              // Apple Music iOS 26 Liquid Glass dock (supports live 1-swipe
              // scroll collapse into `[ActiveTab] [CompactMini] [Search]`).
              if (!playerVisible && isApple)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Opacity(
                    opacity: morphAnimating ? 0 : 1,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _dockScrollTracker.collapsed,
                      builder: (context, dockCollapsed, _) => AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.bottomCenter,
                              children: <Widget>[
                                ...previousChildren,
                                ?currentChild,
                              ],
                            ),
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.12),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: dockCollapsed
                            ? AppleCollapsedLiquidDock(
                                key: const ValueKey('apple-dock-collapsed'),
                                activeIcon: SkinnedBottomNav.appleTabIcon(
                                  selectedIndex: widget.selectedIndex,
                                  homeIndex: widget.homeIndex,
                                  localIndex: widget.localIndex,
                                  libraryIndex: widget.libraryIndex,
                                  searchIndex: widget.searchIndex,
                                  appleNewSelected: _appleNewTab,
                                ),
                                systemBottomInset: widget.systemBottomInset,
                                miniPlayer: SkinnedMiniPlayer(
                                  skin: skin,
                                  compactApple: true,
                                  onTapOpenPlayer: widget.onOpenPlayer,
                                  artworkKey: _miniCompactArtKey,
                                ),
                                onExpandTabs: _dockScrollTracker.expand,
                                onOpenSearch: () {
                                  _dockScrollTracker.expand();
                                  if (_appleNewTab) {
                                    setState(() => _appleNewTab = false);
                                  }
                                  widget.onSelectIndex(widget.searchIndex);
                                },
                              )
                            : Column(
                                key: const ValueKey('apple-dock-expanded'),
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SkinnedMiniPlayer(
                                    skin: skin,
                                    onTapOpenPlayer: widget.onOpenPlayer,
                                    artworkKey: _miniArtKey,
                                  ),
                                  SkinnedBottomNav(
                                    skin: skin,
                                    selectedIndex: widget.selectedIndex,
                                    homeIndex: widget.homeIndex,
                                    searchIndex: widget.searchIndex,
                                    localIndex: widget.localIndex,
                                    libraryIndex: widget.libraryIndex,
                                    settingsIndex: widget.settingsIndex,
                                    systemBottomInset: widget.systemBottomInset,
                                    appleNewSelected: _appleNewTab,
                                    onSelectAppleNew: () {
                                      _dockScrollTracker.expand();
                                      setState(() => _appleNewTab = true);
                                      widget.onSelectIndex(widget.homeIndex);
                                    },
                                    onSelectIndex: (target) {
                                      if (target == widget.homeIndex &&
                                          _appleNewTab) {
                                        setState(() => _appleNewTab = false);
                                      }
                                      widget.onSelectIndex(target);
                                    },
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              // Non-Apple skins: Mini-player docked above the navigation chrome.
              if (!playerVisible && !isApple)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: navHeight + widget.systemBottomInset,
                  child: SkinnedMiniPlayer(
                    skin: skin,
                    onTapOpenPlayer: widget.onOpenPlayer,
                  ),
                ),
              if (!playerVisible && !isApple)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SkinnedBottomNav(
                    skin: skin,
                    selectedIndex: widget.selectedIndex,
                    homeIndex: widget.homeIndex,
                    searchIndex: widget.searchIndex,
                    localIndex: widget.localIndex,
                    libraryIndex: widget.libraryIndex,
                    settingsIndex: widget.settingsIndex,
                    systemBottomInset: widget.systemBottomInset,
                    onSelectIndex: widget.onSelectIndex,
                  ),
                ),
              // LAST child: the morph proxy must paint above the mini/nav
              // (closing case). IgnorePointer lives INSIDE Positioned.fromRect
              // because IgnorePointer creates a RenderObject that would break
              // the StackParentData chain between Stack and Positioned.
              if (morphOverlayVisible)
                _AppleMorphOverlay(
                  controller: _morphController,
                  miniRect: _cachedMiniRect!,
                  playerRect: _playerRect ?? _fallbackPlayerRect(),
                ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildPanel(int index) {
    // Content padding clears the mini-player + navigation chrome.
    final bottomPadding =
        SkinnedMiniPlayer.heightFor(widget.skin) +
        SkinnedBottomNav.barHeightFor(widget.skin) +
        widget.systemBottomInset +
        12;

    if (index == widget.searchIndex) {
      return SafeArea(
        bottom: false,
        child: SearchView(
          active: widget.selectedIndex == index,
          bottomContentPadding: bottomPadding,
          onOpenPlayer: widget.onOpenPlayer,
          onAddToPlaylist: widget.onAddRemoteTracksToPlaylist,
          onOpenSettings: () => widget.onSelectIndex(widget.settingsIndex),
        ),
      );
    }
    if (index == widget.localIndex) {
      if (widget.skin == AppInterfaceTheme.appleMusic) {
        return AppleMusicRadioView(
          bottomContentPadding: bottomPadding,
          onOpenPlayer: widget.onOpenPlayer,
          onOpenSettings: () => widget.onSelectIndex(widget.settingsIndex),
          onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
          localFallbackBuilder: (_) => SafeArea(
            bottom: false,
            child: LocalMusicPanel(
              bottomContentPadding: bottomPadding,
              onOpenPlayer: widget.onOpenPlayer,
              navigationController: widget.localMusicNavigationController,
            ),
          ),
        );
      }
      return SafeArea(
        bottom: false,
        child: LocalMusicPanel(
          bottomContentPadding: bottomPadding,
          onOpenPlayer: widget.onOpenPlayer,
          navigationController: widget.localMusicNavigationController,
        ),
      );
    }
    if (index == widget.libraryIndex) {
      return LibraryPanel(
        bottomContentPadding: bottomPadding,
        onOpenPlayer: widget.onOpenPlayer,
        navigationController: widget.libraryNavigationController,
        onOpenSettings: () => widget.onSelectIndex(widget.settingsIndex),
      );
    }
    if (index == widget.settingsIndex) {
      return SafeArea(
        bottom: false,
        child: SettingsPanel(
          bottomContentPadding: bottomPadding,
          active: widget.selectedIndex == index,
          navigationController: widget.settingsNavigationController,
        ),
      );
    }
    return SkinnedHomeView(
      skin: widget.skin,
      bottomContentPadding: bottomPadding,
      appleNewTab: _appleNewTab,
      onOpenPlayer: widget.onOpenPlayer,
      onOpenSearch: widget.onOpenSearch,
      onOpenLibrary: () {
        HapticFeedback.selectionClick();
        widget.onSelectIndex(widget.libraryIndex);
      },
      onOpenSettings: () {
        HapticFeedback.selectionClick();
        widget.onSelectIndex(widget.settingsIndex);
      },
      onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
    );
  }
}

/// Proxy cover that flies between the mini-player and the full-player rects
/// during the Apple Music shared-element morph. Painted as the LAST Stack
/// child inside an [IgnorePointer] so it covers the mini/nav while closing
/// without stealing taps. Only the Positioned/ClipRRect wrappers rebuild per
/// frame; the artwork bitmap itself is a cached [RepaintBoundary] child.
class _AppleMorphOverlay extends ConsumerWidget {
  const _AppleMorphOverlay({
    required this.controller,
    required this.miniRect,
    required this.playerRect,
  });

  final AnimationController controller;
  final Rect miniRect;
  final Rect playerRect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artwork = ref.watch(
      playbackArtworkProvider.select(
        (a) => (source: a.source, fallback: a.fallback),
      ),
    );
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final value = controller.value.clamp(0.0, 1.0);
        // Apple's own motion: decelerated curve opening, symmetric ease both
        // ways closing (extracted from the 7.0.3 player motion tokens).
        // Flutter 3.50 made AnimationDirection private, so use status.
        final closing =
            controller.status == AnimationStatus.reverse ||
            controller.status == AnimationStatus.dismissed;
        final t = closing
            ? Curves.easeInOutCubic.transform(value)
            : const Cubic(0.22, 1.0, 0.36, 1.0).transform(value);
        final rect = Rect.lerp(miniRect, playerRect, t)!;
        final radius = lerpDouble(7, 14, t)!;
        return Positioned.fromRect(
          rect: rect,
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: child!,
            ),
          ),
        );
      },
      child: RepaintBoundary(
        child: SkinArtwork(
          source: artwork.source,
          fallbackSource: artwork.fallback,
          borderRadius: 0,
          cacheWidth: 320,
        ),
      ),
    );
  }
}

/// Keeps one tab subtree mounted while toggling visibility, mirroring the
/// native [_PersistentViewSlot] behaviour without the capsule morph. Hidden
/// panels keep their state and scroll position but release focus and
/// semantics so the search input never keeps the keyboard alive.
class _SkinViewSlot extends StatelessWidget {
  const _SkinViewSlot({required this.visible, required this.child, super.key});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0, 0.015),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: ExcludeFocus(
            excluding: !visible,
            child: ExcludeSemantics(excluding: !visible, child: child),
          ),
        ),
      ),
    );
  }
}

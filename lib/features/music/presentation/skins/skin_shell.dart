import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../pages/remote_collection_detail_page.dart';
import '../pages/search_view.dart';
import '../widgets/library_panel.dart';
import '../widgets/local_music_panel.dart';
import '../widgets/settings_panel.dart';
import 'skin_bottom_navs.dart';
import 'skin_data_bridge.dart';
import 'skin_home_views.dart';
import 'skin_mini_players.dart';
import 'skin_now_playing.dart';
import 'wave_views.dart';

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

class _SkinnedInterfaceShellState extends State<SkinnedInterfaceShell> {
  final Set<int> _visited = <int>{};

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
  }

  @override
  void dispose() {
    _dockScrollTracker.dispose();
    super.dispose();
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
      _dockScrollTracker.expand();
      _appleNewTab = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    final playerVisible = widget.selectedIndex == widget.playerIndex;
    final navHeight = SkinnedBottomNav.barHeightFor(skin);
    final isApple = skin == AppInterfaceTheme.appleMusic;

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
                  visible: playerVisible,
                  child: SkinnedNowPlaying(
                    skin: skin,
                    onCollapse: widget.onCollapsePlayer,
                    visible: playerVisible,
                    morphAnimation: null,
                    hideArtwork: false,
                  ),
                ),
              // Apple Music iOS 26 Liquid Glass dock (supports live 1-swipe
              // scroll collapse into `[ActiveTab] [CompactMini] [Search]`).
              if (!playerVisible && isApple)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _dockScrollTracker.collapsed,
                    builder: (context, dockCollapsed, _) => AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: Alignment.bottomCenter,
                        children: <Widget>[...previousChildren, ?currentChild],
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
        (widget.skin == AppInterfaceTheme.appleMusic ? 36 : 16);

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
      if (widget.skin == AppInterfaceTheme.youtubeMusic) {
        return WaveExploreView(
          bottomContentPadding: bottomPadding,
          onOpenPlayer: widget.onOpenPlayer,
          onOpenSearch: widget.onOpenSearch,
          onOpenSettings: () => widget.onSelectIndex(widget.settingsIndex),
          onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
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
        onOpenSearch: widget.onOpenSearch,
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

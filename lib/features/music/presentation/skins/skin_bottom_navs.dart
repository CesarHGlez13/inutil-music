import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import 'apple_sf_icons.dart';

/// Renders the active cloned music-app bottom navigation bar mapped cleanly
/// onto HomePage's existing tab indices.
class SkinnedBottomNav extends StatelessWidget {
  const SkinnedBottomNav({
    required this.skin,
    required this.selectedIndex,
    required this.homeIndex,
    required this.searchIndex,
    required this.localIndex,
    required this.libraryIndex,
    required this.settingsIndex,
    required this.systemBottomInset,
    required this.onSelectIndex,
    this.appleNewSelected = false,
    this.onSelectAppleNew,
    super.key,
  });

  final AppInterfaceTheme skin;
  final int selectedIndex;
  final int homeIndex;
  final int searchIndex;
  final int localIndex;
  final int libraryIndex;
  final int settingsIndex;
  final double systemBottomInset;
  final ValueChanged<int> onSelectIndex;

  /// Whether the Apple Music iOS 26 "Nuevo" tab is currently active.
  final bool appleNewSelected;

  /// Called when the user taps the Apple Music iOS 26 "Nuevo" tab.
  final VoidCallback? onSelectAppleNew;

  /// Approximate bar height (excluding system bottom inset) used to position
  /// the mini-player cleanly above each skin's navigation chrome.
  static double barHeightFor(AppInterfaceTheme skin) => switch (skin) {
    // Floating Liquid Glass capsule (62) + bottom margin (10) + gap (8).
    AppInterfaceTheme.appleMusic => 80,
    AppInterfaceTheme.tidal => 62,
    AppInterfaceTheme.spotify => 60,
    AppInterfaceTheme.youtubeMusic => 58,
    AppInterfaceTheme.original => 68,
  };

  /// Returns the icon matching the active Apple Music tab (used in the
  /// scroll-collapsed Liquid Glass pill).
  static IconData appleTabIcon({
    required int selectedIndex,
    required int homeIndex,
    required int localIndex,
    required int libraryIndex,
    required int searchIndex,
    required bool appleNewSelected,
  }) {
    if (appleNewSelected && selectedIndex == homeIndex) {
      return Icons.grid_view_rounded;
    }
    if (selectedIndex == localIndex) {
      return Icons.sensors_rounded;
    }
    if (selectedIndex == libraryIndex) {
      return Icons.library_music_rounded;
    }
    if (selectedIndex == searchIndex) {
      return Icons.search_rounded;
    }
    return Icons.home_rounded;
  }

  void _tap(int target) {
    if (target != selectedIndex) {
      HapticFeedback.selectionClick();
    }
    onSelectIndex(target);
  }

  @override
  Widget build(BuildContext context) {
    return switch (skin) {
      AppInterfaceTheme.appleMusic => _buildAppleMusic(context),
      AppInterfaceTheme.tidal => _buildTidal(context),
      AppInterfaceTheme.spotify => _buildSpotify(context),
      AppInterfaceTheme.youtubeMusic => _buildYouTubeMusic(context),
      AppInterfaceTheme.original => const SizedBox.shrink(),
    };
  }

  // Official Apple Music iOS 26 Liquid Glass floating 5-tab capsule:
  // Inicio, Nuevo, Radio, Biblioteca, Buscar — with a gliding luminous glass
  // lens behind the active tab, drag-to-switch thumb gesture, and crimson highlight.
  Widget _buildAppleMusic(BuildContext context) {
    final items =
        <
          ({
            String key,
            IconData filled,
            IconData outlined,
            String label,
            bool selected,
            VoidCallback onTap,
          })
        >[
          (
            key: 'home',
            filled: Icons.home_rounded,
            outlined: Icons.home_rounded,
            label: 'Inicio',
            selected: selectedIndex == homeIndex && !appleNewSelected,
            onTap: () => _tap(homeIndex),
          ),
          (
            key: 'new',
            filled: Icons.grid_view_rounded,
            outlined: Icons.grid_view_rounded,
            label: 'Nuevo',
            selected: selectedIndex == homeIndex && appleNewSelected,
            onTap: () {
              HapticFeedback.selectionClick();
              if (onSelectAppleNew != null) {
                onSelectAppleNew!();
              } else {
                _tap(homeIndex);
              }
            },
          ),
          (
            key: 'radio',
            filled: Icons.sensors_rounded,
            outlined: Icons.sensors_rounded,
            label: 'Radio',
            selected: selectedIndex == localIndex,
            onTap: () => _tap(localIndex),
          ),
          (
            key: 'library',
            filled: Icons.library_music_rounded,
            outlined: Icons.library_music_rounded,
            label: 'Biblioteca',
            selected: selectedIndex == libraryIndex,
            onTap: () => _tap(libraryIndex),
          ),
          (
            key: 'search',
            filled: Icons.search_rounded,
            outlined: Icons.search_rounded,
            label: 'Buscar',
            selected: selectedIndex == searchIndex,
            onTap: () => _tap(searchIndex),
          ),
        ];

    return _AppleLiquidTabBar(
      systemBottomInset: systemBottomInset,
      items: items,
    );
  }

  // Exact match to yyan115/tidal-app (OpenTune):
  // Pure dark 4-tab bar with thin outline icons & ice-blue active state.
  // Settings is reached via the top-right gear icon on Home (and long-press).
  Widget _buildTidal(BuildContext context) {
    final items = <(int, IconData, String)>[
      (homeIndex, Icons.headphones_outlined, 'Inicio'),
      (searchIndex, Icons.search_rounded, 'Buscar'),
      (libraryIndex, Icons.library_books_outlined, 'Biblioteca'),
      (localIndex, Icons.smartphone_outlined, 'Dispositivo'),
    ];
    return Container(
      key: const ValueKey('skin-nav-tidal'),
      padding: EdgeInsets.only(bottom: systemBottomInset),
      decoration: const BoxDecoration(
        color: Color(0xFF000000),
        border: Border(top: BorderSide(color: Color(0xFF1D1D22))),
      ),
      child: SizedBox(
        height: barHeightFor(AppInterfaceTheme.tidal),
        child: Row(
          children: [
            for (final item in items)
              Expanded(
                child: InkWell(
                  onTap: () => _tap(item.$1),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        item.$2,
                        size: 22,
                        color: selectedIndex == item.$1
                            ? Colors.white
                            : const Color(0xFF8C8D96),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.$3,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selectedIndex == item.$1
                              ? Colors.white
                              : const Color(0xFF8C8D96),
                          fontSize: 10.5,
                          fontWeight: selectedIndex == item.$1
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // Spotify gradient-fade bottom bar
  Widget _buildSpotify(BuildContext context) {
    final items = <(int, IconData, IconData, String)>[
      (homeIndex, Icons.home_outlined, Icons.home_filled, 'Inicio'),
      (searchIndex, Icons.search_rounded, Icons.search_rounded, 'Buscar'),
      (
        libraryIndex,
        Icons.library_music_outlined,
        Icons.library_music_rounded,
        'Biblioteca',
      ),
      (settingsIndex, Icons.tune_outlined, Icons.tune_rounded, 'Ajustes'),
    ];
    return Container(
      key: const ValueKey('skin-nav-spotify'),
      padding: EdgeInsets.only(bottom: systemBottomInset),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFF121212).withValues(alpha: 0.90),
            const Color(0xFF0A0A0A),
          ],
        ),
      ),
      child: SizedBox(
        height: barHeightFor(AppInterfaceTheme.spotify),
        child: Row(
          children: [
            for (final item in items)
              Expanded(
                child: InkWell(
                  onTap: () => _tap(item.$1),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        selectedIndex == item.$1 ? item.$3 : item.$2,
                        size: 24,
                        color: selectedIndex == item.$1
                            ? Colors.white
                            : const Color(0xFFB3B3B3),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.$4,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selectedIndex == item.$1
                              ? Colors.white
                              : const Color(0xFFB3B3B3),
                          fontSize: 10.5,
                          fontWeight: selectedIndex == item.$1
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // YouTube Music docked #212121 bottom bar
  Widget _buildYouTubeMusic(BuildContext context) {
    final items = <(int, IconData, IconData, String)>[
      (homeIndex, Icons.home_outlined, Icons.home_rounded, 'Inicio'),
      (localIndex, Icons.explore_outlined, Icons.explore_rounded, 'Local'),
      (
        libraryIndex,
        Icons.library_music_outlined,
        Icons.library_music_rounded,
        'Biblioteca',
      ),
      (
        settingsIndex,
        Icons.settings_outlined,
        Icons.settings_rounded,
        'Ajustes',
      ),
    ];
    return Container(
      key: const ValueKey('skin-nav-youtube-music'),
      padding: EdgeInsets.only(bottom: systemBottomInset),
      color: const Color(0xFF212121),
      child: SizedBox(
        height: barHeightFor(AppInterfaceTheme.youtubeMusic),
        child: Row(
          children: [
            for (final item in items)
              Expanded(
                child: InkWell(
                  onTap: () => _tap(item.$1),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        selectedIndex == item.$1 ? item.$3 : item.$2,
                        size: 23,
                        color: selectedIndex == item.$1
                            ? Colors.white
                            : const Color(0xFFAAAAAA),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.$4,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selectedIndex == item.$1
                              ? Colors.white
                              : const Color(0xFFAAAAAA),
                          fontSize: 10.5,
                          fontWeight: selectedIndex == item.$1
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Official Apple Music iOS 26 scroll-collapsed bottom dock: collapses the
/// 5-tab bar + mini-player into a single floating Liquid Glass row containing:
/// `[Active Tab Circle]` + `[Compact Mini-Player Capsule]` + `[Search Circle]`.
class AppleCollapsedLiquidDock extends StatelessWidget {
  const AppleCollapsedLiquidDock({
    required this.activeIcon,
    required this.systemBottomInset,
    required this.miniPlayer,
    required this.onExpandTabs,
    required this.onOpenSearch,
    super.key,
  });

  final IconData activeIcon;
  final double systemBottomInset;
  final Widget miniPlayer;
  final VoidCallback onExpandTabs;
  final VoidCallback onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.brightnessOf(context) == Brightness.dark;
    final activeBlue = isDark
        ? const Color(0xFF0A84FF)
        : const Color(0xFF0080F4);
    final neutralIcon = isDark
        ? Colors.white.withValues(alpha: 0.92)
        : const Color(0xFF000000);
    // Avoid rendering two identical magnifying-glass buttons when the user is
    // currently browsing inside the Search tab.
    final isSearchActive = activeIcon == Icons.search_rounded;
    final leftIcon = isSearchActive ? Icons.home_rounded : activeIcon;
    final leftColor = isSearchActive ? neutralIcon : activeBlue;
    final rightColor = isSearchActive ? activeBlue : neutralIcon;
    return Padding(
      key: const ValueKey('skin-nav-apple-collapsed'),
      padding: EdgeInsets.fromLTRB(14, 0, 14, 10 + systemBottomInset),
      child: Row(
        children: [
          _AppleLiquidCircleButton(
            icon: leftIcon,
            iconColor: leftColor,
            onTap: () {
              HapticFeedback.selectionClick();
              onExpandTabs();
            },
          ),
          const SizedBox(width: 8),
          Expanded(child: miniPlayer),
          const SizedBox(width: 8),
          _AppleLiquidCircleButton(
            icon: Icons.search_rounded,
            iconColor: rightColor,
            onTap: () {
              HapticFeedback.selectionClick();
              onOpenSearch();
            },
          ),
        ],
      ),
    );
  }
}

class _AppleLiquidCircleButton extends StatelessWidget {
  const _AppleLiquidCircleButton({
    required this.icon,
    required this.iconColor,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AppleLiquidGlassSurface(
        width: 52,
        height: 52,
        isCircle: true,
        child: Center(
          child: switch (icon) {
            Icons.home_rounded => AppleTabHomeIcon(color: iconColor, size: 24),
            Icons.grid_view_rounded => AppleTabNewIcon(
              color: iconColor,
              size: 23,
            ),
            Icons.sensors_rounded => AppleTabRadioIcon(
              color: iconColor,
              size: 24,
            ),
            Icons.library_music_rounded => AppleTabLibraryIcon(
              color: iconColor,
              size: 24,
            ),
            Icons.search_rounded => AppleTabSearchIcon(
              color: iconColor,
              size: 24,
            ),
            _ => Icon(icon, color: iconColor, size: 22),
          },
        ),
      ),
    );
  }
}

typedef _AppleTabItem = ({
  String key,
  IconData filled,
  IconData outlined,
  String label,
  bool selected,
  VoidCallback onTap,
});

/// Interactive Apple Music iOS 26 Liquid Glass 5-tab capsule with gliding
/// frosted lens and horizontal thumb drag-to-switch (scrub across tabs).
class _AppleLiquidTabBar extends StatefulWidget {
  const _AppleLiquidTabBar({
    required this.systemBottomInset,
    required this.items,
  });

  final double systemBottomInset;
  final List<_AppleTabItem> items;

  @override
  State<_AppleLiquidTabBar> createState() => _AppleLiquidTabBarState();
}

class _AppleLiquidTabBarState extends State<_AppleLiquidTabBar> {
  static const _activeBlueLight = Color(0xFF0080F4);
  static const _activeBlueDark = Color(0xFF0A84FF);

  double? _dragFraction;
  int? _dragHoveredIndex;

  int get _selectedIndex {
    final idx = widget.items.indexWhere((e) => e.selected);
    return idx < 0 ? 0 : idx;
  }

  void _updateDrag(double localX, double trackWidth) {
    final count = widget.items.length;
    if (count == 0 || trackWidth <= 0) return;
    final slotWidth = trackWidth / count;
    final rawIndex = ((localX - slotWidth / 2) / (trackWidth - slotWidth))
        .clamp(0.0, 1.0);
    final hovered = (localX / slotWidth).floor().clamp(0, count - 1);
    if (_dragHoveredIndex != hovered) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _dragFraction = rawIndex;
      _dragHoveredIndex = hovered;
    });
  }

  void _finishDrag() {
    final target = _dragHoveredIndex;
    setState(() {
      _dragFraction = null;
      _dragHoveredIndex = null;
    });
    if (target != null &&
        target >= 0 &&
        target < widget.items.length &&
        target != _selectedIndex) {
      widget.items[target].onTap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final activeIdx = _dragHoveredIndex ?? _selectedIndex;
    final dragging = _dragFraction != null;
    final alignmentX = dragging
        ? (_dragFraction! * 2.0 - 1.0)
        : (count <= 1 ? 0.0 : (_selectedIndex / (count - 1)) * 2.0 - 1.0);

    return Padding(
      key: const ValueKey('skin-nav-apple-music'),
      padding: EdgeInsets.fromLTRB(14, 0, 14, 10 + widget.systemBottomInset),
      child: AppleLiquidGlassSurface(
        height: 62,
        borderRadius: 31,
        padding: const EdgeInsets.all(4),
        allowContentOverflow: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final trackWidth = constraints.maxWidth;
            final slotWidth = count > 0 ? trackWidth / count : trackWidth;
            final slotHeight = constraints.maxHeight;
            final isDark = Theme.brightnessOf(context) == Brightness.dark;
            final activeColor = isDark ? _activeBlueDark : _activeBlueLight;
            final inactiveColor = isDark
                ? Colors.white.withValues(alpha: 0.92)
                : const Color(0xFF000000);
            final lensColor = isDark
                ? Colors.white.withValues(alpha: dragging ? 0.16 : 0.12)
                : Colors.black.withValues(alpha: dragging ? 0.10 : 0.065);
            const activeScale = 1.18;

            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (d) =>
                  _updateDrag(d.localPosition.dx, trackWidth),
              onHorizontalDragUpdate: (d) =>
                  _updateDrag(d.localPosition.dx, trackWidth),
              onHorizontalDragEnd: (_) => _finishDrag(),
              onHorizontalDragCancel: () => setState(() {
                _dragFraction = null;
                _dragHoveredIndex = null;
              }),
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  // Soft borderless optical lens behind active tab.
                  AnimatedAlign(
                    alignment: Alignment(alignmentX, 0),
                    duration: dragging
                        ? const Duration(milliseconds: 35)
                        : const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    child: Container(
                      width: slotWidth,
                      height: double.infinity,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(27),
                        color: lensColor,
                      ),
                    ),
                  ),
                  // Pixel-exact Apple Music iOS 26 SF Symbols row.
                  Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.items[i].onTap,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                AnimatedScale(
                                  scale: activeIdx == i ? 1.04 : 1.0,
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutBack,
                                  child: _buildAppleTabGlyph(
                                    key: widget.items[i].key,
                                    fallback: widget.items[i].filled,
                                    color: activeIdx == i
                                        ? activeColor
                                        : inactiveColor,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  widget.items[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: activeIdx == i
                                        ? activeColor
                                        : inactiveColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  // Real GPU refractive magnifying droplet while scrubbing tabs.
                  if (dragging && slotWidth > 0 && slotHeight > 0)
                    AnimatedAlign(
                      alignment: Alignment(alignmentX, 0),
                      duration: const Duration(milliseconds: 35),
                      child: SizedBox(
                        width: slotWidth * activeScale,
                        height: slotHeight * activeScale,
                        child: IgnorePointer(
                          child: LiquidGlassRefractiveLens(
                            baseSize: Size(slotWidth, slotHeight),
                            scale: activeScale,
                            maxScale: activeScale,
                            enabled: true,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildAppleTabGlyph({
    required String key,
    required IconData fallback,
    required Color color,
  }) {
    return switch (key) {
      'home' => AppleTabHomeIcon(color: color, size: 25),
      'new' => AppleTabNewIcon(color: color, size: 24),
      'radio' => AppleTabRadioIcon(color: color, size: 25),
      'library' => AppleTabLibraryIcon(color: color, size: 25),
      'search' => AppleTabSearchIcon(color: color, size: 25),
      _ => Icon(fallback, size: 24, color: color),
    };
  }
}

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_interface_theme.dart';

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
  // Inicio, Nuevo, Radio, Biblioteca, Buscar — with a soft full-height glass
  // pill behind the active tab and crimson (#FA243C) highlight.
  Widget _buildAppleMusic(BuildContext context) {
    const activeCrimson = Color(0xFFFA243C);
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
            outlined: Icons.home_outlined,
            label: 'Inicio',
            selected: selectedIndex == homeIndex && !appleNewSelected,
            onTap: () => _tap(homeIndex),
          ),
          (
            key: 'new',
            filled: Icons.grid_view_rounded,
            outlined: Icons.grid_view_outlined,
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
            outlined: Icons.sensors_outlined,
            label: 'Radio',
            selected: selectedIndex == localIndex,
            onTap: () => _tap(localIndex),
          ),
          (
            key: 'library',
            filled: Icons.library_music_rounded,
            outlined: Icons.library_music_outlined,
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

    return Padding(
      key: const ValueKey('skin-nav-apple-music'),
      padding: EdgeInsets.fromLTRB(12, 0, 12, 10 + systemBottomInset),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Container(
            height: 62,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF3A3A3E).withValues(alpha: 0.78),
                  const Color(0xFF242427).withValues(alpha: 0.84),
                ],
              ),
              borderRadius: BorderRadius.circular(32),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
                width: 0.85,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.42),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Row(
              children: [
                for (final item in items)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: item.onTap,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          color: item.selected
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(28),
                          border: item.selected
                              ? Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  width: 0.6,
                                )
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AnimatedScale(
                              scale: item.selected ? 1.07 : 1.0,
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeOutBack,
                              child: Icon(
                                item.selected ? item.filled : item.outlined,
                                size: 22,
                                color: item.selected
                                    ? activeCrimson
                                    : Colors.white.withValues(alpha: 0.86),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: item.selected
                                    ? activeCrimson
                                    : Colors.white.withValues(alpha: 0.72),
                                fontSize: 10,
                                fontWeight: item.selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                letterSpacing: -0.1,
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
      ),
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
    return Padding(
      key: const ValueKey('skin-nav-apple-collapsed'),
      padding: EdgeInsets.fromLTRB(12, 0, 12, 10 + systemBottomInset),
      child: Row(
        children: [
          _AppleLiquidCircleButton(
            icon: activeIcon,
            iconColor: const Color(0xFFFA243C),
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
            iconColor: Colors.white.withValues(alpha: 0.92),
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
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF3A3A3E).withValues(alpha: 0.78),
                  const Color(0xFF242427).withValues(alpha: 0.85),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.20),
                width: 0.85,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.38),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(icon, color: iconColor, size: 23),
          ),
        ),
      ),
    );
  }
}

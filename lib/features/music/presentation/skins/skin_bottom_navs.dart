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

  /// Approximate bar height (excluding system bottom inset) used to position
  /// the mini-player cleanly above each skin's navigation chrome.
  static double barHeightFor(AppInterfaceTheme skin) => switch (skin) {
    // Floating capsule (64) + bottom margin (8) + breathing gap (4).
    AppInterfaceTheme.appleMusic => 76,
    AppInterfaceTheme.tidal => 62,
    AppInterfaceTheme.spotify => 60,
    AppInterfaceTheme.youtubeMusic => 58,
    AppInterfaceTheme.original => 68,
  };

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

  // Exact match to Coffee-Expert/Apple-Music-New-UI:
  // Frosted dark translucent 5-tab bar where ONLY the active tab shows its
  // crimson icon + red label beneath it.
  Widget _buildAppleMusic(BuildContext context) {
    // Official Apple Music iOS 26 tab bar: exactly four tabs (Inicio, Radio,
    // Biblioteca, Buscar) with filled glyphs for the active tab and outlined
    // glyphs otherwise, mirroring the SF Symbol swap of the native app.
    final items = <(int, IconData, IconData, String)>[
      (homeIndex, Icons.home_rounded, Icons.home_outlined, 'Inicio'),
      (localIndex, Icons.radio_rounded, Icons.radio_outlined, 'Radio'),
      (
        libraryIndex,
        Icons.library_books_rounded,
        Icons.library_books_outlined,
        'Biblioteca',
      ),
      (searchIndex, Icons.search_rounded, Icons.search_outlined, 'Buscar'),
    ];
    return Padding(
      key: const ValueKey('skin-nav-apple-music'),
      padding: EdgeInsets.fromLTRB(12, 0, 12, 8 + systemBottomInset),
      // iOS 26 Liquid Glass: the tab bar is a FLOATING translucent capsule,
      // not a full-width bar. The capsule refracts the content behind it.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            height: 64,
            decoration: BoxDecoration(
              color: const Color(0xD93A3A3C),
              borderRadius: BorderRadius.circular(32),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              children: [
                for (final item in items)
                  Expanded(
                    child: InkWell(
                      onTap: () => _tap(item.$1),
                      borderRadius: BorderRadius.circular(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // The real Apple Music tab bar bounces the active
                          // icon and keeps every label visible; animate both
                          // so tab changes feel native (270 ms easeOutBack).
                          AnimatedScale(
                            scale: selectedIndex == item.$1 ? 1.09 : 1.0,
                            duration: const Duration(milliseconds: 270),
                            curve: Curves.easeOutBack,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: selectedIndex == item.$1
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Icon(
                                selectedIndex == item.$1 ? item.$2 : item.$3,
                                size: 22,
                                color: selectedIndex == item.$1
                                    ? const Color(0xFFFA243C)
                                    : Colors.white.withValues(alpha: 0.88),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 270),
                            curve: Curves.easeOutCubic,
                            style: TextStyle(
                              color: selectedIndex == item.$1
                                  ? const Color(0xFFFA243C)
                                  : Colors.white.withValues(alpha: 0.55),
                              fontSize: 10,
                              fontWeight: selectedIndex == item.$1
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                            child: Text(
                              item.$4,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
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

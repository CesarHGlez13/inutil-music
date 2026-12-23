import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../platform_channels/android_file_export_channel.dart';
import '../../../../platform_channels/android_supported_links_settings_channel.dart';
import '../../../../platform_channels/ios_file_export_channel.dart';
import '../../../../services/app_update/github_release_checker.dart';
import '../../../../services/audio_sources/audio_source_policy.dart';
import '../../../../services/live/tiktok_live_command_service.dart';
import '../../../../services/notifications/android_media_notification_bridge.dart';
import '../../../../services/storage/library_csv_service.dart';
import '../providers/live_overlay_controller.dart';
import '../providers/music_providers.dart';
import 'algorithm_control_settings.dart';
import 'app_update_dialog.dart';
import 'library_csv_import_dialog.dart';
import 'lyrics_animation_transition.dart';
import 'live_widget_style_settings.dart';
import 'mini_player.dart' show showInutixMiniPlayerStudioSheet;
import 'scrolled_under_tab_frame.dart';
import 'smart_cache_settings_page.dart';
import 'player_style_gallery.dart';
import 'youtube_music_settings_account_card.dart';
import 'inutil_account_dialog.dart';
import 'user_profile_avatar.dart';
import 'inutil_audio_effects_sheet.dart';
import 'inutix_trust_onboarding_sheet.dart';
import 'inutil_connect_sheet.dart';
import 'experience_personalizing_screen.dart';
import 'inutil_onboarding_tour.dart';
import 'inutix_live_guide.dart';
import 'taste_onboarding_sheet.dart';
import 'inutil_spotify_import_dialog.dart';
import 'inutil_support_popup.dart';
import 'inutil_wrapped_dialog.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/firebase/inutil_promo_popup_service.dart';
import '../../../../core/firebase/inutil_update_service.dart';
import '../../../../core/firebase/inutil_wrapped_service.dart';

part 'settings_appearance_sections.dart';
part 'settings_playback_storage_sections.dart';

typedef DownloadDirectoryPicker =
    Future<String?> Function({String? dialogTitle, String? initialDirectory});

bool _usesSingleAudioQuality(BuildContext context) =>
    AppPlatform.isDesktop &&
    !AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);

double _settingsContentMaxWidth(BuildContext context, double compactWidth) {
  final desktopLayout =
      AppPlatform.isDesktop &&
      Theme.of(context).platform != TargetPlatform.android;
  return desktopLayout ? double.infinity : compactWidth;
}

final downloadDirectoryPickerProvider = Provider<DownloadDirectoryPicker>((
  ref,
) {
  return ({String? dialogTitle, String? initialDirectory}) =>
      FilePicker.getDirectoryPath(
        dialogTitle: dialogTitle,
        initialDirectory: initialDirectory,
      );
});

typedef StorageImportFilePicker =
    Future<String?> Function({
      required String dialogTitle,
      required List<String> allowedExtensions,
    });

final storageImportFilePickerProvider = Provider<StorageImportFilePicker>((
  ref,
) {
  return ({
    required String dialogTitle,
    required List<String> allowedExtensions,
  }) async {
    final file = await FilePicker.pickFile(
      dialogTitle: dialogTitle,
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
      windowsOptions: const WindowsOptions(lockParentWindow: true),
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
    return file?.path;
  };
});

typedef AppBackgroundPhotoPicker = Future<File?> Function();

final appBackgroundPhotoPickerProvider = Provider<AppBackgroundPhotoPicker>((
  ref,
) {
  return () async {
    if (AppPlatform.isMobile) {
      final selected = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
      );
      return selected == null ? null : File(selected.path);
    }
    final selected = await FilePicker.pickFile(
      type: FileType.image,
      windowsOptions: const WindowsOptions(lockParentWindow: true),
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
    return selected?.path == null ? null : File(selected!.path!);
  };
});

typedef SettingsExternalLauncher = Future<bool> Function(Uri url);

final settingsExternalLauncherProvider = Provider<SettingsExternalLauncher>(
  (ref) =>
      (url) => launchUrl(url, mode: LaunchMode.externalApplication),
);

typedef SettingsReleaseChecker =
    Future<AppReleaseCheckResult> Function({required String currentVersion});

final settingsReleaseCheckerProvider = Provider<SettingsReleaseChecker>((ref) {
  final checker = GitHubReleaseChecker();
  Future<AppReleaseCheckResult>? pendingCheck;
  return ({required currentVersion}) {
    return pendingCheck ??= checker
        .check(currentVersion: currentVersion)
        .whenComplete(() => pendingCheck = null);
  };
});

typedef SettingsSupportedLinksLauncher = Future<bool> Function();

typedef _TikTokCommandPermissionChanged =
    void Function(
      TikTokCommandAudience audience,
      TikTokLiveCommand command,
      bool enabled,
    );

final settingsSupportedLinksLauncherProvider =
    Provider<SettingsSupportedLinksLauncher>((ref) {
      const channel = AndroidSupportedLinksSettingsChannel();
      return channel.open;
    });

enum _SettingsRoute {
  root,
  appearance,
  playerStyles,
  liveWidget,
  lyrics,
  lyricsProviders,
  algorithmControl,
  storage,
  smartCache,
  audioSources,
  dataSaving,
  live,
  about,
}

const double _settingsRootCardHorizontalPadding = 6.0;

class SettingsNavigationController extends ChangeNotifier {
  _SettingsPanelState? _state;
  bool _disposed = false;

  bool get canPop => _state?._canPop ?? false;

  bool maybePop() => _state?._popRoute() ?? false;

  void _attach(_SettingsPanelState state) {
    _state = state;
  }

  void _detach(_SettingsPanelState state) {
    if (_state == state) {
      _state = null;
    }
  }

  void _routeChanged() => _notifySafely();

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _state = null;
    super.dispose();
  }
}

class SettingsPanel extends ConsumerStatefulWidget {
  const SettingsPanel({
    this.active = true,
    this.navigationController,
    this.bottomContentPadding = 0,
    super.key,
  });

  final bool active;
  final SettingsNavigationController? navigationController;
  final double bottomContentPadding;

  @override
  ConsumerState<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends ConsumerState<SettingsPanel> {
  final _downloadPathController = TextEditingController();
  final _tiktokLiveController = TextEditingController();
  final _settingsSearchController = TextEditingController();
  final _downloadPathFocusNode = FocusNode();
  final _tiktokLiveFocusNode = FocusNode();
  String _settingsSearchQuery = '';
  bool _showAdvancedSettings = false;
  bool _backupBusy = false;
  bool _recommendationClearBusy = false;
  bool _releaseCheckBusy = false;
  _SettingsRoute _route = _SettingsRoute.root;

  @override
  void initState() {
    super.initState();
    widget.navigationController?._attach(this);
  }

  @override
  void didUpdateWidget(covariant SettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigationController != widget.navigationController) {
      oldWidget.navigationController?._detach(this);
      widget.navigationController?._attach(this);
    }
    if (!oldWidget.active && widget.active) {
      _route = _SettingsRoute.root;
    }
  }

  @override
  void dispose() {
    widget.navigationController?._detach(this);
    _downloadPathController.dispose();
    _tiktokLiveController.dispose();
    _settingsSearchController.dispose();
    _downloadPathFocusNode.dispose();
    _tiktokLiveFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider);
    // Import progress can publish several updates per second. The storage
    // page only needs to know when actions must be disabled; the progress
    // dialog owns the detailed subscription below. Selecting this single bit
    // keeps the complete Settings navigator out of those progress frames.
    final csvTransferBusy = _route == _SettingsRoute.storage
        ? ref.watch(
            libraryCsvTransferControllerProvider.select(
              (transfer) => transfer.isBusy,
            ),
          )
        : false;
    final supportsTikTokLive =
        AppPlatform.supportsTikTokLive ||
        AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);
    final tiktokLive = supportsTikTokLive && _route == _SettingsRoute.live
        ? ref.watch(tiktokLiveControllerProvider)
        : null;
    final strings = ref.watch(appStringsProvider);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final transitionDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);

    Widget routeFrame(Widget body, {List<Widget>? rootSlivers}) {
      if (_route == _SettingsRoute.playerStyles) return body;
      final header = _SettingsHeader(
        route: _route,
        title: _routeTitle(_route, strings),
        strings: strings,
        onBack: _goBack,
      );
      if (_route != _SettingsRoute.root) {
        final desktopLayout =
            AppPlatform.isDesktop &&
            Theme.of(context).platform != TargetPlatform.android;
        return ScrolledUnderTabFrame(
          surfaceKey: ValueKey('settings-detail-header-surface-${_route.name}'),
          scrollKey: ValueKey('settings-detail-scroll-${_route.name}'),
          header: header,
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                appTabFirstSectionTopGap,
                12,
                widget.bottomContentPadding + 28,
              ),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: desktopLayout ? double.infinity : null,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: desktopLayout ? double.infinity : 760,
                      ),
                      child: body,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }
      return ScrolledUnderTabFrame(
        surfaceKey: const ValueKey('settings-tab-header-surface'),
        scrollKey: const ValueKey('settings-root'),
        header: header,
        slivers:
            rootSlivers ??
            [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: body,
                ),
              ),
            ],
      );
    }

    return settings.when(
      data: (state) {
        _syncControllers(state);
        final tiktokState = tiktokLive?.value;
        if (tiktokState != null) {
          _syncTikTokController(tiktokState);
        }
        final rootSelected = _route == _SettingsRoute.root;
        final routeBody = rootSelected
            ? const SizedBox.shrink()
            : _buildRoute(
                state: state,
                tiktokLive: tiktokLive,
                csvTransferBusy: csvTransferBusy,
                strings: strings,
              );
        return AnimatedSwitcher(
          key: const ValueKey('settings-route-switcher'),
          duration: transitionDuration,
          reverseDuration: transitionDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            fit: StackFit.expand,
            alignment: Alignment.topLeft,
            children: <Widget>[...previousChildren, ?currentChild],
          ),
          child: RepaintBoundary(
            key: ValueKey('settings-detail-${_route.name}'),
            child: KeyedSubtree(
              child: routeFrame(
                routeBody,
                rootSlivers: rootSelected
                    ? _buildRootSlivers(
                        state: state,
                        supportsTikTokLive: supportsTikTokLive,
                        strings: strings,
                      )
                    : null,
              ),
            ),
          ),
        );
      },
      loading: () =>
          routeFrame(const Center(child: CircularProgressIndicator())),
      error: (error, _) => routeFrame(Center(child: Text(error.toString()))),
    );
  }

  bool get _canPop => _route != _SettingsRoute.root;

  bool _popRoute() {
    if (!_canPop) {
      return false;
    }
    _goBack();
    return true;
  }

  void _openRoute(_SettingsRoute route) {
    if (route == _route) {
      return;
    }
    setState(() => _route = route);
    widget.navigationController?._routeChanged();
  }

  void _goBack() {
    if (_route == _SettingsRoute.root) {
      return;
    }
    setState(() {
      _route = switch (_route) {
        _SettingsRoute.liveWidget => _SettingsRoute.live,
        _SettingsRoute.playerStyles => _SettingsRoute.appearance,
        _SettingsRoute.lyricsProviders => _SettingsRoute.lyrics,
        _ => _SettingsRoute.root,
      };
    });
    widget.navigationController?._routeChanged();
  }

  String _routeTitle(_SettingsRoute route, AppStrings strings) {
    return switch (route) {
      _SettingsRoute.root => strings.settings,
      _SettingsRoute.appearance => strings.appearance,
      _SettingsRoute.playerStyles => strings.playerStyles,
      _SettingsRoute.liveWidget => strings.liveWidget,
      _SettingsRoute.lyrics => strings.lyricsAppearance,
      _SettingsRoute.lyricsProviders => strings.lyricsProviders,
      _SettingsRoute.algorithmControl => strings.choose(
        'Centro de control del algoritmo',
        'Algorithm control center',
      ),
      _SettingsRoute.storage => strings.storage,
      _SettingsRoute.smartCache => 'Inutix Smart Cache',
      _SettingsRoute.audioSources => strings.audioSources,
      _SettingsRoute.dataSaving => strings.dataSaving,
      _SettingsRoute.live => strings.liveConnection,
      _SettingsRoute.about => strings.aboutApplication,
    };
  }

  Widget _buildRoute({
    required SettingsState state,
    required AsyncValue<TikTokLiveState>? tiktokLive,
    required bool csvTransferBusy,
    required AppStrings strings,
  }) {
    final content = switch (_route) {
      _SettingsRoute.appearance => _AppearanceSettings(
        themeMode: state.themeMode,
        accent: state.accent,
        surfaceBackgroundMode: state.surfaceBackgroundMode,
        appBackgroundPath: state.appBackgroundPath,
        playerFont: state.playerFont,
        playerStyle: state.playerStyle,
        showAudioQuality: state.showAudioQuality,
        animatedArtworkEnabled: state.animatedArtworkEnabled,
        playerArtworkStyle: state.playerArtworkStyle,
        appleAnimatedArtworkEnabled: state.appleAnimatedArtworkEnabled,
        spotifyCanvasEnabled: state.spotifyCanvasEnabled,
        preferAnimatedCover: state.preferAnimatedCover,
        visualBackdropMode: state.visualBackdropMode,
        playerVisualTransitionStyle: state.playerVisualTransitionStyle,
        dynamicPlayerAccent: state.dynamicPlayerAccent,
        playerSaveButtonAction: state.playerSaveButtonAction,
        miniPlayerMode: state.miniPlayerMode,
        miniPlayerBackgroundMode: state.miniPlayerBackgroundMode,
        strings: strings,
        onThemeModeChanged: (mode) =>
            ref.read(settingsControllerProvider.notifier).setThemeMode(mode),
        onAccentChanged: (accent) =>
            ref.read(settingsControllerProvider.notifier).setAccent(accent),
        onSurfaceBackgroundModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setSurfaceBackgroundMode(mode),
        onPickAppBackgroundPhoto: ref.read(appBackgroundPhotoPickerProvider),
        onAppBackgroundPhotoSelected: (file) => ref
            .read(settingsControllerProvider.notifier)
            .setAppBackgroundPhoto(file),
        onAppBackgroundCleared: () => ref
            .read(settingsControllerProvider.notifier)
            .clearAppBackgroundPhoto(),
        onPlayerFontChanged: (font) =>
            ref.read(settingsControllerProvider.notifier).setPlayerFont(font),
        onOpenPlayerStyles: () => _openRoute(_SettingsRoute.playerStyles),
        onShowAudioQualityChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setShowAudioQuality(enabled),
        onAnimatedArtworkEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setAnimatedArtworkEnabled(enabled),
        onPlayerArtworkStyleChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setPlayerArtworkStyle(style),
        onAppleAnimatedArtworkEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setAppleAnimatedArtworkEnabled(enabled),
        onSpotifyCanvasEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setSpotifyCanvasEnabled(enabled),
        onPreferAnimatedCoverChanged: (animated) => ref
            .read(settingsControllerProvider.notifier)
            .setPreferAnimatedCover(animated),
        onPlayerVisualBackdropModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setPlayerVisualBackdropMode(mode),
        onPlayerVisualTransitionStyleChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setPlayerVisualTransitionStyle(style),
        onDynamicPlayerAccentChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setDynamicPlayerAccent(enabled),
        onPlayerSaveButtonActionChanged: (action) => ref
            .read(settingsControllerProvider.notifier)
            .setPlayerSaveButtonAction(action),
        onMiniPlayerModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setMiniPlayerMode(mode),
        onMiniPlayerBackgroundModeChanged: (mode) => ref
            .read(settingsControllerProvider.notifier)
            .setMiniPlayerBackgroundMode(mode),
      ),
      _SettingsRoute.playerStyles => PlayerStyleGalleryPage(
        style: state.playerStyle,
        strings: strings,
        header: _SettingsHeader(
          route: _SettingsRoute.playerStyles,
          title: strings.playerStyles,
          strings: strings,
          onBack: _goBack,
        ),
        bottomContentPadding: widget.bottomContentPadding,
        onChanged: (style) async {
          await ref
              .read(settingsControllerProvider.notifier)
              .setPlayerStyle(style);
        },
      ),
      _SettingsRoute.liveWidget => LiveWidgetStyleSettings(
        style: state.liveWidgetStyle,
        accent: state.accent,
        strings: strings,
        onChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setLiveWidgetStyle(style),
      ),
      _SettingsRoute.lyrics => _LyricsAppearanceSettings(
        enabledProviders: state.enabledLyricsProviders,
        onOpenProviders: () => _openRoute(_SettingsRoute.lyricsProviders),
        animationStyle: state.lyricsAnimationStyle,
        alignment: state.lyricsTextAlignment,
        romanizationEnabled: state.lyricsRomanizationEnabled,
        romanizationLanguages: state.lyricsRomanizationLanguages,
        strings: strings,
        onAnimationChanged: (style) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsAnimationStyle(style),
        onAlignmentChanged: (alignment) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsTextAlignment(alignment),
        onRomanizationEnabledChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsRomanizationEnabled(enabled),
        onRomanizationLanguagesChanged: (languages) => ref
            .read(settingsControllerProvider.notifier)
            .setLyricsRomanizationLanguages(languages),
      ),
      _SettingsRoute.lyricsProviders => _LyricsProvidersSettings(
        enabledProviders: state.enabledLyricsProviders,
        strings: strings,
        onChanged: (provider, enabled) => ref
            .read(settingsControllerProvider.notifier)
            .toggleLyricsProvider(provider, enabled),
      ),
      _SettingsRoute.audioSources => _AudioSourcesSettings(
        jioSaavnEnabled: state.jioSaavnEnabled,
        strings: strings,
        onJioSaavnChanged: (enabled) => ref
            .read(settingsControllerProvider.notifier)
            .setJioSaavnEnabled(enabled),
      ),
      _SettingsRoute.dataSaving => _DataSavingSettings(
        state: state,
        strings: strings,
        singleProfile: _usesSingleAudioQuality(context),
        onWifiTap: () => _chooseAudioQuality(wifi: true),
        onMobileTap: () => _chooseAudioQuality(wifi: false),
      ),
      _SettingsRoute.smartCache => const SmartCacheSettingsPage(),
      _SettingsRoute.storage => _StorageSettings(
        strings: strings,
        canChangeDownloadDirectory:
            AppPlatform.isDesktop &&
            Theme.of(context).platform != TargetPlatform.android,
        downloadPathController: _downloadPathController,
        downloadPathFocusNode: _downloadPathFocusNode,
        busy: _backupBusy || csvTransferBusy,
        onBrowse: _pickDownloadDirectory,
        onImportBackup: _importBackup,
        onImportCsv: _importCsv,
        onExportBackup: _exportBackup,
        onExportCsv: _exportCsv,
      ),
      _SettingsRoute.live =>
        tiktokLive == null
            ? Text(strings.liveUnavailable)
            : tiktokLive.when(
                data: (liveState) => _TikTokLiveSettings(
                  controller: _tiktokLiveController,
                  focusNode: _tiktokLiveFocusNode,
                  state: liveState,
                  strings: strings,
                  onConnect: () => ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .connect(_tiktokLiveController.text),
                  onDisconnect: () => ref
                      .read(tiktokLiveControllerProvider.notifier)
                      .disconnect(),
                  onCommandPermissionChanged: (audience, command, enabled) =>
                      ref
                          .read(tiktokLiveControllerProvider.notifier)
                          .setCommandPermission(audience, command, enabled),
                  liveWidgetStyle: state.liveWidgetStyle,
                  onOpenLiveWidget:
                      AppPlatform.isDesktop &&
                          !AppPlatform.isMobileTargetPlatform(
                            Theme.of(context).platform,
                          )
                      ? () => _openRoute(_SettingsRoute.liveWidget)
                      : null,
                ),
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Text(error.toString()),
              ),
      _SettingsRoute.about => _AboutApplicationSettings(
        strings: strings,
        checkingForUpdates: _releaseCheckBusy,
        onVersion: _checkForAppUpdate,
        onSupport: _openSupportDevelopment,
        onGitHub: _openGitHubRepository,
      ),
      _SettingsRoute.algorithmControl => const AlgorithmControlSettingsView(),
      _SettingsRoute.root => const SizedBox.shrink(),
    };

    return content;
  }

  String _normalizeSettingsSearch(String input) {
    return input
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .trim();
  }

  bool _matchesSettingsQuery(String normalizedQuery, String keywords) {
    if (normalizedQuery.isEmpty) return true;
    final haystack = _normalizeSettingsSearch(keywords);
    final tokens = normalizedQuery
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty);
    return tokens.every(haystack.contains);
  }

  Widget _buildFilteredGroup({
    Key? titleKey,
    required String title,
    required List<Widget> items,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    final spaced = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) spaced.add(const SizedBox(height: appCardGap));
      spaced.add(items[i]);
    }
    return _SettingsGroup(titleKey: titleKey, title: title, children: spaced);
  }

  Widget _buildSettingsSearchBar(AppStrings strings) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasQuery = _settingsSearchQuery.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: appSectionGap),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.34),
          ),
        ),
        child: TextField(
          key: const ValueKey('settings-search-input'),
          controller: _settingsSearchController,
          textInputAction: TextInputAction.search,
          onChanged: (value) {
            if (value == _settingsSearchQuery) return;
            setState(() => _settingsSearchQuery = value);
          },
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
          decoration: InputDecoration(
            isDense: true,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            hintText: strings.choose(
              'Buscar ajustes (ej. interfaz, letras, ecualizador, caché...)',
              'Search settings (e.g. interface, lyrics, equalizer, cache...)',
            ),
            hintStyle: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant.withValues(alpha: 0.78),
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
            suffixIcon: hasQuery
                ? IconButton(
                    key: const ValueKey('settings-search-clear'),
                    tooltip: strings.choose('Limpiar búsqueda', 'Clear search'),
                    onPressed: () {
                      _settingsSearchController.clear();
                      setState(() => _settingsSearchQuery = '');
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildRootSlivers({
    required SettingsState state,
    required bool supportsTikTokLive,
    required AppStrings strings,
  }) {
    final showSupportedLinks =
        AppPlatform.isAndroid ||
        Theme.of(context).platform == TargetPlatform.android;
    final showSkipSilence = ref.watch(skipSilenceSupportedProvider);
    final showAudioEffects =
        ref.watch(playbackSpeedSupportedProvider) ||
        ref.watch(audioEffectsSupportedProvider);
    final audioEffectsSummary = buildAudioEffectsStatusSummary(
      playbackSpeed: state.playbackSpeed,
      equalizer: state.equalizer,
      strings: strings,
    );
    final query = _normalizeSettingsSearch(_settingsSearchQuery);
    final isSearching = query.isNotEmpty;

    final servicesItems = <Widget>[
      if (_matchesSettingsQuery(
        query,
        'youtube music cuenta biblioteca servicios ytm sync google account services libraries',
      ))
        YouTubeMusicSettingsAccountCard(
          strings: strings,
          active: widget.active,
          compact: true,
        ),
      if (_matchesSettingsQuery(
        query,
        'importar desde spotify playlist playlists migrar biblioteca import from spotify',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-spotify-import'),
          glyph: InutilGlyph.library,
          title: strings.choose(
            'Importar desde Spotify',
            'Import from Spotify',
          ),
          subtitle: strings.choose(
            'Trae tus playlists públicas directo a tu biblioteca',
            'Bring your public playlists straight into your library',
          ),
          onTap: () => showInutilSpotifyImportDialog(context, ref),
        ),
    ];

    final isOriginalInterface = state.interfaceTheme.isOriginal;
    final appearanceItems = <Widget>[
      if (!isOriginalInterface &&
          _matchesSettingsQuery(
            query,
            'interfaz skins glass studio wave apariencia theme skins interface',
          ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-interface-theme'),
          glyph: InutilGlyph.palette,
          title: strings.choose('Interfaz de la app', 'App interface'),
          subtitle:
              '${state.interfaceTheme.displayName} · ${strings.choose('Cambia entre Inutix, Glass, Studio o Wave', 'Switch between Inutix, Glass, Studio or Wave')}',
          onTap: () => _openRoute(_SettingsRoute.appearance),
        ),
      if (isOriginalInterface &&
          _matchesSettingsQuery(
            query,
            '${strings.appearance} interfaz skins glass studio wave tema oscuro claro acento color mini reproductor canvas portada animada apariencia theme accent mini player',
          ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-appearance'),
          glyph: InutilGlyph.palette,
          title: strings.appearance,
          subtitle:
              '${state.interfaceTheme.displayName} · '
              '${strings.themeModeLabel(state.themeMode)} · '
              '${strings.accentLabel(state.accent)}',
          onTap: () => _openRoute(_SettingsRoute.appearance),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.lyrics} letras karaoke traduccion romanizacion alineacion animacion fuente lyrics animation alignment',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-lyrics-appearance'),
          glyph: InutilGlyph.lyrics,
          title: strings.lyrics,
          subtitle:
              '${strings.lyricsAnimationLabel(state.lyricsAnimationStyle)}'
              ' · '
              '${state.lyricsTextAlignment == LyricsTextAlignment.centered ? strings.centeredLyricsAlignment : strings.normalLyricsAlignment}',
          onTap: () => _openRoute(_SettingsRoute.lyrics),
        ),
    ];

    final playbackItems = <Widget>[
      if (_matchesSettingsQuery(
        query,
        '${strings.playback} temporizador dormir sleep timer reproduccion playback',
      ))
        KeyedSubtree(
          key: const ValueKey('settings-inline-timer'),
          child: _SleepTimerSettingsScope(
            strings: strings,
            onCustomDuration: _chooseSleepTimerDuration,
          ),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.playback} crossfade transicion fundido suave mezcla reproduccion playback',
      ))
        _CrossfadeSettings(
          key: const ValueKey('settings-inline-crossfade'),
          enabled: state.crossfadeEnabled,
          duration: state.crossfadeDuration,
          strings: strings,
          onEnabledChanged: ref
              .read(settingsControllerProvider.notifier)
              .setCrossfadeEnabled,
          onDurationSelected: ref
              .read(settingsControllerProvider.notifier)
              .setCrossfadeDuration,
        ),
      if (showSkipSilence &&
          _matchesSettingsQuery(
            query,
            '${strings.playback} omitir silencios skip silence pausas reproduccion playback',
          ))
        _SkipSilenceSettings(
          key: const ValueKey('settings-inline-skip-silence'),
          enabled: state.skipSilenceEnabled,
          strings: strings,
          onEnabledChanged: ref
              .read(settingsControllerProvider.notifier)
              .setSkipSilenceEnabled,
        ),
      if (showAudioEffects &&
          _matchesSettingsQuery(
            query,
            '${strings.playback} ${strings.equalizerAndAudio} ecualizador eq velocidad bass graves efectos audio normalizacion loudness equalizer speed',
          ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-audio-effects'),
          glyph: InutilGlyph.equalizer,
          title: strings.equalizerAndAudio,
          subtitle: audioEffectsSummary.isEmpty
              ? strings.equalizerSummary
              : audioEffectsSummary,
          status: audioEffectsSummary.isNotEmpty,
          onTap: () => unawaited(InutilAudioEffectsSheet.show(context)),
        ),
    ];

    final audioNetworkItems = <Widget>[
      if (_matchesSettingsQuery(
        query,
        '${strings.storage} audio red inutix smart cache precarga predictiva portadas canvas ahorro datos almacenamiento storage network',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-smart-cache'),
          glyph: InutilGlyph.storage,
          title: 'Inutix Smart Cache',
          subtitle: strings.choose(
            'Precarga predictiva de portadas y Canvas con ahorro de datos',
            'Predictive cover and Canvas cache with data saving',
          ),
          onTap: () => _openRoute(_SettingsRoute.smartCache),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.storage} ${strings.dataSaving} audio red ahorro de datos calidad audio wifi movil streaming bitrate data saving quality network',
      ))
        _SettingsEntryCard(
          key: const ValueKey('storage-data-saving'),
          glyph: InutilGlyph.dataSaver,
          title: strings.dataSaving,
          subtitle: _usesSingleAudioQuality(context)
              ? strings.desktopDataSavingSummary
              : strings.dataSavingSummary,
          onTap: () => _openRoute(_SettingsRoute.dataSaving),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.integrations} ${strings.audioSources} audio red fuentes de audio proveedores streaming youtube jiosaavn hifi audio sources integrations',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-audio-sources'),
          glyph: InutilGlyph.sources,
          title: strings.audioSources,
          subtitle: strings.audioSourcesSummary,
          onTap: () => _openRoute(_SettingsRoute.audioSources),
        ),
    ];

    final storageItems = <Widget>[
      if (_matchesSettingsQuery(
        query,
        '${strings.storage} ${strings.backupAndRestore} respaldo copia seguridad restaurar csv exportar importar descargas carpeta backup restore storage',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-storage'),
          glyph: InutilGlyph.storage,
          title: strings.backupAndRestore,
          subtitle: strings.storageSummary,
          onTap: () => _openRoute(_SettingsRoute.storage),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.storage} ${strings.localMusicFilters} filtros musica local carpetas duracion whatsapp notas local music filters',
      ))
        _SettingsEntryCard(
          key: const ValueKey('storage-local-music-filters'),
          glyph: InutilGlyph.filter,
          title: strings.localMusicFilters,
          subtitle: strings.localMusicFiltersSummary(
            state.localMusicFilters.length,
          ),
          onTap: () => _chooseLocalMusicFilters(
            filters: state.localMusicFilters,
            strings: strings,
          ),
        ),
    ];

    final privacyItems = <Widget>[
      if (_matchesSettingsQuery(
        query,
        '${strings.privacyAndRecommendations} centro de control del algoritmo recomendaciones sintonias algoritmo privacidad algorithm control recommendations privacy',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-algorithm-control'),
          glyph: InutilGlyph.sparkles,
          title: strings.choose(
            'Centro de control del algoritmo',
            'Algorithm control center',
          ),
          subtitle: state.algorithmControl.summaryLabel(
            spanish: strings.language != 'en',
          ),
          onTap: () => _openRoute(_SettingsRoute.algorithmControl),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.privacyAndRecommendations} gustos musicales tendencias generos artistas recomendaciones inicio taste onboarding preferences',
      ))
        const _TasteProfileEntryCard(),
      if (_matchesSettingsQuery(
        query,
        '${strings.privacyAndRecommendations} ${strings.recommendationHistory} historial recomendaciones privacidad recommendation history privacy',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-recommendation-history'),
          glyph: InutilGlyph.sparkles,
          title: strings.recommendationHistory,
          subtitle: state.recommendationHistoryEnabled
              ? strings.recommendationHistoryEnabled
              : strings.recommendationHistoryDisabled,
          onTap: _recommendationClearBusy || _backupBusy
              ? null
              : () => ref
                    .read(settingsControllerProvider.notifier)
                    .setRecommendationHistoryEnabled(
                      !state.recommendationHistoryEnabled,
                    ),
          trailing: Switch.adaptive(
            key: const ValueKey('recommendation-history-switch'),
            value: state.recommendationHistoryEnabled,
            onChanged: _recommendationClearBusy || _backupBusy
                ? null
                : ref
                      .read(settingsControllerProvider.notifier)
                      .setRecommendationHistoryEnabled,
          ),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.privacyAndRecommendations} privacidad confianza permisos seguridad datos offline red debil privacy trust permissions security',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-trust'),
          glyph: InutilGlyph.sparkles,
          title: strings.choose('Privacidad y confianza', 'Privacy & trust'),
          subtitle: strings.choose(
            'Cómo cuidamos tus datos, permisos y reproducción en red débil',
            'How we protect your data, permissions & weak-network playback',
          ),
          onTap: () =>
              InutixTrustOnboardingSheet.show(context, strings: strings),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.privacyAndRecommendations} ${strings.clearRecommendationHistory} borrar limpiar historial recomendaciones clear recommendation history',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-clear-recommendations'),
          glyph: InutilGlyph.trash,
          title: strings.clearRecommendationHistory,
          subtitle: strings.clearRecommendationHistorySummary,
          accent: Theme.of(context).colorScheme.error,
          onTap: _recommendationClearBusy || _backupBusy
              ? null
              : _clearRecommendationHistory,
          trailing: _recommendationClearBusy
              ? const SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                )
              : null,
        ),
    ];

    final generalItems = <Widget>[
      if (_matchesSettingsQuery(
        query,
        '${strings.general} ${strings.language} idioma espanol ingles language english spanish',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-language'),
          glyph: InutilGlyph.globe,
          title: strings.language,
          subtitle: state.language.label,
          onTap: () => _chooseLanguage(
            currentLanguage: state.language,
            strings: strings,
          ),
        ),
      if (_matchesSettingsQuery(
        query,
        '${strings.general} resumen del ano wrapped estadisticas horas artista cancion year summary stats',
      ))
        const _WrappedPreviewEntryCard(),
      if (_matchesSettingsQuery(
        query,
        '${strings.general} tutorial guia recorrido interactivo en vivo ayuda consejos tips reiniciar onboarding walkthrough',
      ))
        const _LiveGuideEntryCard(),
      if (_matchesSettingsQuery(
        query,
        '${strings.general} ${strings.aboutApplication} acerca de version novedades actualizaciones ota licencias apoyo github inutix about updates',
      ))
        _SettingsEntryCard(
          key: const ValueKey('settings-card-about'),
          glyph: InutilGlyph.info,
          title: strings.aboutApplication,
          subtitle: strings.aboutApplicationSummary,
          onTap: () => _openRoute(_SettingsRoute.about),
        ),
    ];

    final showSupportedLinksCard =
        showSupportedLinks &&
        _matchesSettingsQuery(
          query,
          '${strings.integrations} ${strings.supportedLinks} enlaces compatibles abrir links android supported links',
        );
    final showTikTokCards =
        supportsTikTokLive &&
        _matchesSettingsQuery(
          query,
          '${strings.integrations} ${strings.liveConnection} tiktok live widget overlay conexion directo peticiones solicitudes requests',
        );
    final hasAnyIntegrationMatch = showSupportedLinksCard || showTikTokCards;

    final hasAccountCard =
        ref.watch(inutilAuthProvider).currentUser != null &&
        (!isSearching ||
            _matchesSettingsQuery(
              query,
              'cuenta perfil foto avatar sesion sincronizacion respaldo nube account profile photo cloud sync',
            ));

    final hasAnyResults =
        hasAccountCard ||
        servicesItems.isNotEmpty ||
        appearanceItems.isNotEmpty ||
        playbackItems.isNotEmpty ||
        audioNetworkItems.isNotEmpty ||
        storageItems.isNotEmpty ||
        privacyItems.isNotEmpty ||
        hasAnyIntegrationMatch ||
        generalItems.isNotEmpty;

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          _settingsRootCardHorizontalPadding,
          appTabFirstSectionTopGap,
          _settingsRootCardHorizontalPadding,
          widget.bottomContentPadding + 24,
        ),
        sliver: SliverList.list(
          children: [
            _buildSettingsSearchBar(strings),
            // Sin sesión la tarjeta de cuenta no se pinta; tampoco debe dejar
            // su padding, que desplazaría el resto del panel hacia abajo.
            if (hasAccountCard)
              const Padding(
                padding: EdgeInsets.only(bottom: appSectionGap),
                child: _InutilAccountSettingsCard(),
              ),
            if (!hasAnyResults && isSearching)
              Padding(
                key: const ValueKey('settings-search-empty'),
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.search_off_rounded,
                      size: 38,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      strings.choose(
                        'Sin ajustes para "$_settingsSearchQuery"',
                        'No settings match "$_settingsSearchQuery"',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        _settingsSearchController.clear();
                        setState(() => _settingsSearchQuery = '');
                      },
                      child: Text(
                        strings.choose('Limpiar búsqueda', 'Clear search'),
                      ),
                    ),
                  ],
                ),
              ),
            if (appearanceItems.isNotEmpty)
              _buildFilteredGroup(
                titleKey: const ValueKey('settings-first-section-title'),
                title: strings.choose(
                  'Interfaz y apariencia',
                  'Interface & appearance',
                ),
                items: appearanceItems,
              ),
            if (playbackItems.isNotEmpty)
              _buildFilteredGroup(
                title: strings.playback,
                items: playbackItems,
              ),
            if (servicesItems.isNotEmpty)
              _buildFilteredGroup(
                title: strings.choose(
                  'Servicios y bibliotecas',
                  'Services & libraries',
                ),
                items: servicesItems,
              ),
            if (generalItems.isNotEmpty)
              _buildFilteredGroup(title: strings.general, items: generalItems),
            if (audioNetworkItems.isNotEmpty ||
                storageItems.isNotEmpty ||
                privacyItems.isNotEmpty ||
                hasAnyIntegrationMatch) ...[
              if (!isSearching)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 10),
                  child: Material(
                    key: const ValueKey('settings-advanced-toggle'),
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white.withValues(alpha: 0.06)
                        : Theme.of(context).colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => setState(
                        () => _showAdvancedSettings = !_showAdvancedSettings,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              size: 20,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    strings.choose(
                                      'Ajustes avanzados',
                                      'Advanced settings',
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    strings.choose(
                                      'Audio, red, almacenamiento, recomendaciones e integraciones',
                                      'Audio, network, storage, recommendations & integrations',
                                    ),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              _showAdvancedSettings
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (isSearching || _showAdvancedSettings) ...[
                if (audioNetworkItems.isNotEmpty)
                  _buildFilteredGroup(
                    title: strings.choose(
                      'Audio, caché y red',
                      'Audio, cache & network',
                    ),
                    items: audioNetworkItems,
                  ),
                if (storageItems.isNotEmpty)
                  _buildFilteredGroup(
                    title: strings.storage,
                    items: storageItems,
                  ),
                if (privacyItems.isNotEmpty)
                  _buildFilteredGroup(
                    title: strings.privacyAndRecommendations,
                    items: privacyItems,
                  ),
                if (hasAnyIntegrationMatch)
                  Consumer(
                    builder: (context, scopedRef, _) {
                      final tiktokLive = supportsTikTokLive
                          ? scopedRef.watch(tiktokLiveControllerProvider)
                          : null;
                      final liveState = tiktokLive?.value;
                      final showMediaNotificationsCard =
                          AppPlatform.isAndroid &&
                          _matchesSettingsQuery(
                            query,
                            '${strings.integrations} notificaciones mini reproductor pantalla bloqueo controles multimedia permisos notifications media player lockscreen',
                          );
                      final integrationItems = <Widget>[
                        if (showMediaNotificationsCard)
                          _SettingsEntryCard(
                            key: const ValueKey(
                              'settings-card-media-notifications',
                            ),
                            glyph: InutilGlyph.player,
                            title: strings.choose(
                              'Mini reproductor en notificaciones',
                              'Notification media player',
                            ),
                            subtitle: strings.choose(
                              'Activa o revisa el permiso de notificaciones si los controles no aparecen al salir de la app',
                              'Enable or review notification settings if controls do not appear when leaving the app',
                            ),
                            onTap: _openMediaNotificationSettings,
                          ),
                        if (showSupportedLinksCard)
                          _SettingsEntryCard(
                            key: const ValueKey(
                              'settings-card-supported-links',
                            ),
                            glyph: InutilGlyph.link,
                            title: strings.supportedLinks,
                            subtitle: strings.supportedLinksSummary,
                            onTap: _openSupportedLinksSettings,
                          ),
                        if (tiktokLive != null && showTikTokCards) ...[
                          _SettingsEntryCard(
                            key: const ValueKey('settings-card-live'),
                            glyph: InutilGlyph.live,
                            title: strings.liveConnection,
                            subtitle:
                                liveState?.message ??
                                strings.liveConnectionSummary,
                            status: switch (liveState?.status) {
                              TikTokLiveStatus.connected => true,
                              TikTokLiveStatus.error ||
                              TikTokLiveStatus.liveEnded => false,
                              _ => null,
                            },
                            onTap: () => _openRoute(_SettingsRoute.live),
                          ),
                          _LiveRequestStorageCard(
                            state: liveState,
                            strings: strings,
                            onChanged: (value) => scopedRef
                                .read(tiktokLiveControllerProvider.notifier)
                                .setSaveRequestsToLibrary(value),
                          ),
                        ],
                      ];
                      return _buildFilteredGroup(
                        title: strings.integrations,
                        items: integrationItems,
                      );
                    },
                  ),
              ],
            ],
          ],
        ),
      ),
    ];
  }

  void _syncControllers(SettingsState state) {
    if (!_downloadPathFocusNode.hasFocus &&
        _downloadPathController.text != state.downloadDirectory) {
      _downloadPathController.text = state.downloadDirectory;
    }
  }

  Future<void> _clearRecommendationHistory() async {
    if (_recommendationClearBusy || _backupBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('recommendation-history-clear-confirmation'),
        title: Text(strings.clearRecommendationHistoryTitle),
        content: Text(strings.clearRecommendationHistoryMessage),
        actions: [
          TextButton(
            key: const ValueKey('recommendation-history-clear-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const ValueKey('recommendation-history-clear-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.clearRecommendationHistory),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    setState(() => _recommendationClearBusy = true);
    try {
      await ref
          .read(settingsControllerProvider.notifier)
          .clearRecommendationHistory();
      if (mounted) {
        _showSnackBar(strings.recommendationHistoryCleared);
      }
    } finally {
      if (mounted) {
        setState(() => _recommendationClearBusy = false);
      }
    }
  }

  Future<void> _chooseLanguage({
    required AppLanguage currentLanguage,
    required AppStrings strings,
  }) async {
    final selected = await showAppDialog<AppLanguage>(
      context: context,
      builder: (_) =>
          _LanguageSelectorDialog(language: currentLanguage, strings: strings),
    );
    if (!mounted || selected == null || selected == currentLanguage) {
      return;
    }
    await ref.read(settingsControllerProvider.notifier).setLanguage(selected);
  }

  Future<void> _chooseAudioQuality({required bool wifi}) async {
    final state = ref.read(settingsControllerProvider).value;
    if (state == null) return;
    final strings = ref.read(appStringsProvider);
    final saved = wifi ? state.wifiAudioQuality : state.mobileAudioQuality;
    final selected = await showAppDialog<AudioQualityProfile>(
      context: context,
      builder: (_) => _AudioQualityProfileDialog(
        networkLabel: _usesSingleAudioQuality(context)
            ? strings.audioQuality
            : wifi
            ? strings.wifiNetwork
            : strings.mobileNetwork,
        selected: state.jioSaavnEnabled ? saved : AudioQualityProfile.standard,
        jioSaavnEnabled: state.jioSaavnEnabled,
        strings: strings,
      ),
    );
    if (!mounted || selected == null) return;
    // The source may be disabled while a dialog is open. Never select an
    // unavailable provider; the mandatory YouTube Music choice stays usable.
    final current = ref.read(settingsControllerProvider).value;
    if (current == null ||
        (selected == AudioQualityProfile.high && !current.jioSaavnEnabled)) {
      return;
    }
    final controller = ref.read(settingsControllerProvider.notifier);
    if (wifi) {
      await controller.setWifiAudioQuality(selected);
    } else {
      await controller.setMobileAudioQuality(selected);
    }
  }

  Future<void> _chooseLocalMusicFilters({
    required Set<LocalMusicFilter> filters,
    required AppStrings strings,
  }) async {
    final selected = await showAppDialog<Set<LocalMusicFilter>>(
      context: context,
      builder: (_) =>
          _LocalMusicFiltersDialog(filters: filters, strings: strings),
    );
    if (!mounted ||
        selected == null ||
        _sameLocalMusicFilters(selected, filters)) {
      return;
    }
    await ref
        .read(settingsControllerProvider.notifier)
        .setLocalMusicFilters(selected);
  }

  Future<void> _chooseSleepTimerDuration(SleepTimerState timer) async {
    final strings = ref.read(appStringsProvider);
    final entered = await showAppDialog<String>(
      context: context,
      builder: (_) => _SleepTimerDurationDialog(
        initialDuration: timer.selectedDuration,
        strings: strings,
      ),
    );
    if (!mounted || entered == null) {
      return;
    }
    final minutes = int.tryParse(entered.trim());
    if (minutes == null || minutes < 1 || minutes > 720) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(strings.invalidTimerDuration)));
      return;
    }
    ref
        .read(sleepTimerControllerProvider.notifier)
        .selectDuration(Duration(minutes: minutes));
  }

  void _syncTikTokController(TikTokLiveState state) {
    if (!_tiktokLiveFocusNode.hasFocus &&
        _tiktokLiveController.text != state.creatorInput) {
      _tiktokLiveController.text = state.creatorInput;
    }
  }

  Future<void> _openSupportDevelopment() async {
    await _openExternalPage(
      url: AppConstants.supportDevelopmentUrl,
      failureMessage: ref.read(appStringsProvider).supportDevelopmentOpenFailed,
    );
  }

  Future<void> _checkForAppUpdate() async {
    if (_releaseCheckBusy) {
      return;
    }
    setState(() => _releaseCheckBusy = true);
    final strings = ref.read(appStringsProvider);
    AppReleaseCheckResult result;
    try {
      result = await ref.read(settingsReleaseCheckerProvider)(
        currentVersion: AppConstants.appVersion,
      );
    } catch (_) {
      if (mounted && _route == _SettingsRoute.about) {
        _showSnackBar(strings.updateCheckFailed);
      }
      return;
    } finally {
      if (mounted) {
        setState(() => _releaseCheckBusy = false);
      }
    }
    if (!mounted || _route != _SettingsRoute.about) {
      return;
    }
    if (!result.updateAvailable) {
      _showSnackBar(strings.appIsUpToDate);
      return;
    }
    await showAppUpdateAvailableDialog(
      context: context,
      strings: strings,
      release: result,
      onDownload: _openUpdateDownloadPage,
    );
  }

  /// Descarga la actualización dentro de la aplicación. En Linux el servicio
  /// reemplanta el bundle en `~/.local/share/inutil-music` y reinicia Inútil
  /// Music; en Android entrega el APK al instalador del sistema. Si la versión
  /// publicada no trae enlace de descarga directa se abre la página de
  /// descargas en el navegador, como respaldo.
  Future<void> _openUpdateDownloadPage() async {
    final strings = ref.read(appStringsProvider);
    final messenger = ScaffoldMessenger.of(context);
    InutilReleaseInfo release;
    try {
      release = await InutilUpdateService.instance.checkForUpdate(
        currentVersion: AppConstants.appVersion,
      );
    } catch (_) {
      release = InutilReleaseInfo.defaultCinemaEdition(
        currentVersion: AppConstants.appVersion,
      );
    }
    if (!mounted) {
      return;
    }
    if (release.platformDownloadUrl.trim().isEmpty) {
      await _openExternalPage(
        url: AppConstants.appDownloadUrl,
        failureMessage: strings.updateDownloadOpenFailed,
      );
      return;
    }

    final progress = ValueNotifier<double?>(null);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (context, value, _) => AlertDialog(
            title: Text(strings.downloading),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: value),
                const SizedBox(height: 12),
                Text(
                  value == null
                      ? '…'
                      : '${(value * 100).clamp(0, 100).round()} %',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).maybePop(),
                child: const Text('OK'),
              ),
            ],
          ),
        ),
      ),
    );

    String? failure;
    try {
      await InutilUpdateService.instance.downloadUpdate(
        release,
        onProgress: (received, total) {
          progress.value = total > 0 ? received / total : null;
        },
      );
    } catch (error) {
      failure = error is FileSystemException || error is HttpException
          ? strings.updateDownloadOpenFailed
          : '${strings.updateDownloadOpenFailed}: $error';
    } finally {
      progress.dispose();
    }

    if (failure == null) {
      // En Linux la instalación diferida espera a que este proceso cierre para
      // reemplazar los binarios y volver a abrir la aplicación.
      if (Platform.isLinux) {
        exit(0);
      }
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text(failure)));
  }

  Future<void> _openGitHubRepository() async {
    await _openExternalPage(
      url: AppConstants.githubRepositoryUrl,
      failureMessage: ref.read(appStringsProvider).githubRepositoryOpenFailed,
    );
  }

  Future<void> _openMediaNotificationSettings() async {
    try {
      final opened = await AndroidMediaNotificationBridge.instance
          .openNotificationSettings();
      if (!mounted || opened) {
        return;
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
    }
    _showSnackBar(
      ref
          .read(appStringsProvider)
          .choose(
            'No se pudieron abrir los ajustes de notificaciones.',
            'Could not open notification settings.',
          ),
    );
  }

  Future<void> _openSupportedLinksSettings() async {
    try {
      final opened = await ref.read(settingsSupportedLinksLauncherProvider)();
      if (!mounted || opened) {
        return;
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
    }
    _showSnackBar(ref.read(appStringsProvider).supportedLinksOpenFailed);
  }

  Future<void> _openExternalPage({
    required String url,
    required String failureMessage,
  }) async {
    try {
      final opened = await ref.read(settingsExternalLauncherProvider)(
        Uri.parse(url),
      );
      if (!mounted || opened) {
        return;
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
    }
    _showSnackBar(failureMessage);
  }

  Future<void> _pickDownloadDirectory() async {
    final strings = ref.read(appStringsProvider);
    final controller = ref.read(settingsControllerProvider.notifier);
    final pickDirectory = ref.read(downloadDirectoryPickerProvider);
    final previousPath = _downloadPathController.text;
    try {
      final selected = await pickDirectory(
        dialogTitle: strings.selectDownloadFolder,
        initialDirectory: previousPath.isEmpty ? null : previousPath,
      );
      if (!mounted || selected == null) {
        return;
      }
      await controller.setDownloadDirectory(selected);
      if (!mounted) {
        return;
      }
      _downloadPathController.text =
          ref.read(settingsControllerProvider).value?.downloadDirectory ??
          selected;
    } catch (_) {
      if (!mounted) {
        return;
      }
      _downloadPathController.text =
          ref.read(settingsControllerProvider).value?.downloadDirectory ??
          previousPath;
      _showSnackBar(strings.downloadFolderSaveFailed);
    }
  }

  Future<void> _exportBackup() async {
    if (_backupBusy) {
      return;
    }
    setState(() => _backupBusy = true);
    File? backupFile;
    try {
      final strings = ref.read(appStringsProvider);
      backupFile = await ref
          .read(settingsControllerProvider.notifier)
          .createBackupFile();
      if (!mounted) {
        return;
      }
      final fileName = _backupFileName();
      final String? path;
      if (AppPlatform.isAndroid) {
        path = await const AndroidFileExportChannel().saveFile(
          sourcePath: backupFile.path,
          fileName: fileName,
        );
      } else if (AppPlatform.isIOS) {
        path = await const IosFileExportChannel().saveFile(
          sourcePath: backupFile.path,
          fileName: fileName,
        );
      } else {
        final destination = await FilePicker.saveFile(
          dialogTitle: strings.exportBackupTitle,
          fileName: fileName,
          bytes: await backupFile.readAsBytes(),
          initialDirectory: _downloadPathController.text,
          type: FileType.custom,
          allowedExtensions: const ['zip'],
          windowsOptions: const WindowsOptions(lockParentWindow: true),
          linuxOptions: const LinuxOptions(lockParentWindow: true),
        );
        path = destination?.toString();
      }
      if (!mounted) {
        return;
      }
      _showSnackBar(
        path == null ? strings.backupCancelled : strings.backupExported,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      _showSnackBar('${ref.read(appStringsProvider).backupFailed} $error');
    } finally {
      try {
        if (backupFile != null && await backupFile.exists()) {
          await backupFile.delete();
        }
      } catch (_) {
        // Cleanup failure must never leave Storage permanently disabled.
      }
      if (mounted) {
        setState(() => _backupBusy = false);
      }
    }
  }

  Future<void> _importBackup() async {
    if (_backupBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        key: const ValueKey('backup-import-confirmation'),
        title: Text(strings.replaceLibraryTitle),
        content: Text(strings.replaceLibraryMessage),
        actions: [
          TextButton(
            key: const ValueKey('backup-import-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const ValueKey('backup-import-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.restoreAndReplace),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    setState(() => _backupBusy = true);
    try {
      final path = await ref.read(storageImportFilePickerProvider)(
        dialogTitle: strings.importBackupTitle,
        allowedExtensions: const ['zip'],
      );
      if (path == null) {
        if (mounted) {
          _showSnackBar(strings.backupCancelled);
        }
        return;
      }
      if (path.trim().isEmpty) {
        throw const FormatException('No se pudo leer el archivo seleccionado.');
      }
      await ref
          .read(settingsControllerProvider.notifier)
          .restoreBackupFile(path);
      if (!mounted) {
        return;
      }
      _showSnackBar(strings.backupImported);
    } catch (error) {
      if (!mounted) {
        return;
      }
      _showSnackBar('${ref.read(appStringsProvider).backupFailed} $error');
    } finally {
      if (mounted) {
        setState(() => _backupBusy = false);
      }
    }
  }

  Future<void> _importCsv() async {
    if (_backupBusy || ref.read(libraryCsvTransferControllerProvider).isBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    setState(() => _backupBusy = true);
    try {
      final path = await ref.read(storageImportFilePickerProvider)(
        dialogTitle: strings.importFromCsv,
        allowedExtensions: const ['csv', 'tsv', 'txt'],
      );
      if (path == null) {
        if (mounted) _showSnackBar(strings.backupCancelled);
        return;
      }
      if (path.trim().isEmpty) {
        throw const FormatException('No se pudo leer el archivo seleccionado.');
      }

      if (!mounted) return;
      await showLibraryCsvImportFlow(context: context, ref: ref, path: path);
    } catch (error) {
      if (mounted) {
        _showSnackBar('${strings.csvImportFailed} ${readableCsvError(error)}');
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _exportCsv() => runLibraryCsvTransferFlow(
    ref: ref,
    operation: () async {
      if (mounted) await _exportCsvNow();
    },
  );

  Future<void> _exportCsvNow() async {
    if (_backupBusy || ref.read(libraryCsvTransferControllerProvider).isBusy) {
      return;
    }
    final strings = ref.read(appStringsProvider);
    final profile = await showAppDialog<LibraryCsvProfile>(
      context: context,
      builder: (dialogContext) => _CsvProfileDialog(
        strings: strings,
        onSelected: (value) => Navigator.of(dialogContext).pop(value),
        onCancel: () => Navigator.of(dialogContext).pop(),
      ),
    );
    if (!mounted || profile == null) return;

    setState(() => _backupBusy = true);
    Directory? transferDirectory;
    try {
      final controller = ref.read(
        libraryCsvTransferControllerProvider.notifier,
      );
      controller.reset();
      final document = await controller.prepareExport();
      final temporaryRoot = await getTemporaryDirectory();
      transferDirectory = await temporaryRoot.createTemp('inutil-csv-');
      final fileName = _csvFileName(profile);
      final source = await ref
          .read(libraryCsvServiceProvider)
          .createExportFile(
            document: document,
            profile: profile,
            outputPath:
                '${transferDirectory.path}${Platform.pathSeparator}$fileName',
          );
      if (!mounted) return;

      final String? destination;
      if (AppPlatform.isAndroid) {
        destination = await const AndroidFileExportChannel().saveFile(
          sourcePath: source.path,
          fileName: fileName,
          mimeType: 'text/csv',
        );
      } else if (AppPlatform.isIOS) {
        destination = await const IosFileExportChannel().saveFile(
          sourcePath: source.path,
          fileName: fileName,
          mimeType: 'text/csv',
        );
      } else {
        final selectedPath = await FilePicker.saveFile(
          dialogTitle: strings.exportToCsv,
          fileName: fileName,
          bytes: await source.readAsBytes(),
          mimeType: 'text/csv',
          initialDirectory: _downloadPathController.text,
          type: FileType.custom,
          allowedExtensions: const ['csv'],
          windowsOptions: const WindowsOptions(lockParentWindow: true),
          linuxOptions: const LinuxOptions(lockParentWindow: true),
        );
        destination = selectedPath == null
            ? null
            : _ensureCsvExtension(selectedPath.toString());
      }
      if (!mounted) return;
      _showSnackBar(
        destination == null ? strings.backupCancelled : strings.csvExported,
      );
      controller.reset();
    } catch (error) {
      ref.read(libraryCsvTransferControllerProvider.notifier).reset();
      if (mounted) {
        _showSnackBar('${strings.csvExportFailed} ${readableCsvError(error)}');
      }
    } finally {
      try {
        if (transferDirectory != null && await transferDirectory.exists()) {
          await transferDirectory.delete(recursive: true);
        }
      } catch (_) {
        // Cleanup must never leave Storage permanently disabled.
      }
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  String _backupFileName() {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    return 'inutil-music-backup-$stamp.zip';
  }

  String _csvFileName(LibraryCsvProfile profile) {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    return 'inutil-music-${profile.name}-$stamp.csv';
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

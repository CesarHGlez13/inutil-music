part of 'music_providers.dart';

final settingsControllerProvider =
    AsyncNotifierProvider<SettingsController, SettingsState>(
      SettingsController.new,
    );

final appBackgroundImageServiceProvider = Provider<AppBackgroundImageService>(
  (ref) => AppBackgroundImageService(),
);

const _unchangedAppBackground = Object();

const supportedCrossfadeDurations = <Duration>[
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 3),
  Duration(seconds: 4),
  Duration(seconds: 5),
  Duration(seconds: 6),
  Duration(seconds: 7),
  Duration(seconds: 8),
  Duration(seconds: 9),
  Duration(seconds: 10),
  Duration(seconds: 11),
  Duration(seconds: 12),
  Duration(seconds: 13),
  Duration(seconds: 14),
  Duration(seconds: 15),
];

const defaultCrossfadeDuration = Duration(seconds: 5);
const defaultAnimatedArtworkEnabled = true;

/// iOS application containers can receive a different absolute prefix after
/// an update or restore. Always reconstruct the private media root from the
/// current container; startup then migrates/rebases any persisted references.
/// Cross-platform cloud restores can also persist an Android path (such as
/// `/data/user/0/...` or `/storage/emulated/...`) on Linux/macOS or a POSIX
/// path on Windows; discard incompatible foreign roots immediately.
@visibleForTesting
String downloadDirectoryForPlatform({
  required AppPlatformType platform,
  required String candidateDirectory,
  required String defaultDirectory,
}) {
  if (platform == AppPlatformType.ios) {
    return defaultDirectory;
  }
  final normalized = candidateDirectory.trim();
  if (normalized.isEmpty) {
    return defaultDirectory;
  }
  final isWindowsDrive = RegExp(r'^[A-Za-z]:[\\/]').hasMatch(normalized);
  final isAndroidInternalOrShared =
      normalized.startsWith('/data/user/') ||
      normalized.startsWith('/data/data/') ||
      normalized.startsWith('/storage/emulated/') ||
      normalized.startsWith('/sdcard/');
  if (platform == AppPlatformType.windows) {
    if (!isWindowsDrive && !normalized.startsWith(r'\\')) {
      return defaultDirectory;
    }
    return normalized;
  }
  if (platform == AppPlatformType.linux || platform == AppPlatformType.macos) {
    if (isWindowsDrive || isAndroidInternalOrShared) {
      return defaultDirectory;
    }
  }
  return normalized;
}

Duration crossfadeDurationFromStoredSeconds(int? seconds) {
  return supportedCrossfadeDurations.firstWhere(
    (duration) => duration.inSeconds == seconds,
    orElse: () => defaultCrossfadeDuration,
  );
}

enum LyricsTextAlignment {
  normal,
  centered;

  String get code => name;

  static LyricsTextAlignment fromCode(String? code) {
    return switch (code) {
      'centered' => LyricsTextAlignment.centered,
      _ => LyricsTextAlignment.normal,
    };
  }
}

enum MiniPlayerEffectStyle {
  spectrum,
  neonWave,
  aurora,
  pulseOrbs,
  liquidSilk,
  starlight,
  prismGlow,
  heartbeat,
  snowfall,
  minimal;

  String get code => name;

  static MiniPlayerEffectStyle fromCode(String? code) {
    return switch (code) {
      'spectrum' => MiniPlayerEffectStyle.spectrum,
      'neonWave' => MiniPlayerEffectStyle.neonWave,
      'aurora' => MiniPlayerEffectStyle.aurora,
      'pulseOrbs' => MiniPlayerEffectStyle.pulseOrbs,
      'liquidSilk' => MiniPlayerEffectStyle.liquidSilk,
      'starlight' => MiniPlayerEffectStyle.starlight,
      'prismGlow' => MiniPlayerEffectStyle.prismGlow,
      'heartbeat' => MiniPlayerEffectStyle.heartbeat,
      'snowfall' => MiniPlayerEffectStyle.snowfall,
      'minimal' => MiniPlayerEffectStyle.minimal,
      _ => MiniPlayerEffectStyle.starlight,
    };
  }
}

enum LocalMusicFilter {
  hideWhatsAppAudio,
  hideTelegramAudio,
  hideAudioRecordings,
  hideTracksUnder30Seconds;

  String get code => name;

  static Set<LocalMusicFilter> fromCodes(List<String>? codes) {
    if (codes == null) {
      return defaultLocalMusicFilters;
    }
    final storedCodes = codes.toSet();
    return Set<LocalMusicFilter>.unmodifiable(
      LocalMusicFilter.values.where(
        (filter) => storedCodes.contains(filter.code),
      ),
    );
  }
}

const defaultLocalMusicFilters = <LocalMusicFilter>{
  LocalMusicFilter.hideWhatsAppAudio,
  LocalMusicFilter.hideTelegramAudio,
  LocalMusicFilter.hideAudioRecordings,
  LocalMusicFilter.hideTracksUnder30Seconds,
};

enum PlayerSaveButtonAction {
  smart('smart'),
  picker('picker'),
  favoritesOnly('favorites_only');

  const PlayerSaveButtonAction(this.code);

  final String code;

  static PlayerSaveButtonAction fromCode(String? code) => switch (code) {
    'picker' => PlayerSaveButtonAction.picker,
    'favorites_only' => PlayerSaveButtonAction.favoritesOnly,
    _ => PlayerSaveButtonAction.smart,
  };
}

enum PlayerVisualBackdropMode {
  staticCover,
  subtleMotion,
  appleAnimatedArtwork,
  videoCanvas,
}

enum PlayerVisualTransitionStyle {
  blurMorph('blur_morph'),
  directionalSlide('directional_slide'),
  spatialFlip('spatial_flip'),
  cinematicZoom('cinematic_zoom'),
  deckLift('deck_lift'),
  prismSweep('prism_sweep');

  const PlayerVisualTransitionStyle(this.code);
  final String code;

  static PlayerVisualTransitionStyle fromCode(String? code) => switch (code) {
    'blur_morph' => PlayerVisualTransitionStyle.blurMorph,
    'directional_slide' => PlayerVisualTransitionStyle.directionalSlide,
    'spatial_flip' => PlayerVisualTransitionStyle.spatialFlip,
    'cinematic_zoom' => PlayerVisualTransitionStyle.cinematicZoom,
    'deck_lift' => PlayerVisualTransitionStyle.deckLift,
    'prism_sweep' => PlayerVisualTransitionStyle.prismSweep,
    _ => PlayerVisualTransitionStyle.deckLift,
  };
}

AudioQualityProfile _audioQualityProfileFromCode(
  String? code, {
  required AudioQualityProfile fallback,
}) => switch (code) {
  'high' => AudioQualityProfile.high,
  'standard' => AudioQualityProfile.standard,
  _ => fallback,
};

class SettingsState {
  const SettingsState({
    required this.downloadDirectory,
    required this.language,
    this.themeMode = AppThemeMode.dark,
    this.accent = AppAccent.white,
    this.appVisualTheme = AppVisualTheme.carbonNeutral,
    this.appShapeStyle = AppShapeStyle.organic,
    this.interfaceTheme = AppInterfaceTheme.original,
    this.surfaceBackgroundMode = SurfaceBackgroundMode.accent,
    this.appBackgroundFileName,
    this.appBackgroundPath,
    this.playerStyle = defaultPlayerStyle,
    this.playerFont = defaultPlayerFont,
    this.liveWidgetStyle = LiveWidgetStyle.classic,
    this.showAudioQuality = false,
    this.jioSaavnEnabled = true,
    this.wifiAudioQuality = AudioQualityProfile.high,
    this.mobileAudioQuality = AudioQualityProfile.standard,
    this.animatedArtworkEnabled = defaultAnimatedArtworkEnabled,
    this.playerArtworkStyle = defaultPlayerArtworkStyle,
    this.appleAnimatedArtworkEnabled = false,
    this.spotifyCanvasEnabled = false,
    this.preferAnimatedCover = true,
    this.playerVisualTransitionStyle = PlayerVisualTransitionStyle.deckLift,
    this.miniPlayerMode = defaultMiniPlayerMode,
    this.miniPlayerBackgroundMode = defaultMiniPlayerBackgroundMode,
    this.miniPlayerEffectStyle = MiniPlayerEffectStyle.starlight,
    this.seasonalEffectMode = SeasonalEffectMode.auto,
    this.lyricsTextAlignment = LyricsTextAlignment.normal,
    this.enabledLyricsProviders = defaultLyricsProviders,
    this.lyricsAnimationStyle = LyricsAnimationStyle.smooth,
    this.lyricsBackdropOpacity = 0.3,
    this.lyricsRomanizationEnabled = false,
    this.lyricsTranslationEnabled = false,
    this.lyricsRomanizationLanguages = defaultLyricsRomanizationLanguages,
    this.recommendationHistoryEnabled = true,
    this.localMusicFilters = defaultLocalMusicFilters,
    this.crossfadeEnabled = false,
    this.crossfadeDuration = defaultCrossfadeDuration,
    this.skipSilenceEnabled = false,
    this.playbackSpeed = defaultPlaybackSpeed,
    this.equalizer = EqualizerSettings.defaults,
    this.dynamicPlayerAccent = false,
    this.playerSaveButtonAction = PlayerSaveButtonAction.smart,
    this.algorithmControl = AlgorithmControlSettings.defaults,
    this.echoMemoryBannerEnabled = true,
  });

  final String downloadDirectory;
  final AppLanguage language;
  final AppThemeMode themeMode;
  final AppAccent accent;
  final AppVisualTheme appVisualTheme;
  final AppShapeStyle appShapeStyle;
  final AppInterfaceTheme interfaceTheme;
  final SurfaceBackgroundMode surfaceBackgroundMode;

  /// Relative file name owned by [AppBackgroundImageService].
  final String? appBackgroundFileName;

  /// Resolved path in the current app container; never persisted directly.
  final String? appBackgroundPath;
  final PlayerStyle playerStyle;
  final PlayerFont playerFont;
  final LiveWidgetStyle liveWidgetStyle;
  final bool showAudioQuality;
  final bool jioSaavnEnabled;
  final AudioQualityProfile wifiAudioQuality;
  final AudioQualityProfile mobileAudioQuality;
  final bool animatedArtworkEnabled;
  final PlayerArtworkStyle playerArtworkStyle;
  final bool appleAnimatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final bool preferAnimatedCover;
  final PlayerVisualTransitionStyle playerVisualTransitionStyle;
  final MiniPlayerMode miniPlayerMode;
  final MiniPlayerBackgroundMode miniPlayerBackgroundMode;
  final MiniPlayerEffectStyle miniPlayerEffectStyle;
  final SeasonalEffectMode seasonalEffectMode;
  final LyricsTextAlignment lyricsTextAlignment;
  final Set<LyricsProvider> enabledLyricsProviders;
  final LyricsAnimationStyle lyricsAnimationStyle;
  final double lyricsBackdropOpacity;
  final bool lyricsRomanizationEnabled;
  final bool lyricsTranslationEnabled;
  final Set<LyricsRomanizationLanguage> lyricsRomanizationLanguages;
  final bool recommendationHistoryEnabled;
  final Set<LocalMusicFilter> localMusicFilters;
  final bool crossfadeEnabled;
  final Duration crossfadeDuration;
  final bool skipSilenceEnabled;
  final double playbackSpeed;
  final EqualizerSettings equalizer;
  final bool dynamicPlayerAccent;
  final PlayerSaveButtonAction playerSaveButtonAction;
  final AlgorithmControlSettings algorithmControl;
  final bool echoMemoryBannerEnabled;

  PlayerVisualBackdropMode get visualBackdropMode {
    if (spotifyCanvasEnabled) return PlayerVisualBackdropMode.videoCanvas;
    if (appleAnimatedArtworkEnabled) {
      return PlayerVisualBackdropMode.appleAnimatedArtwork;
    }
    if (animatedArtworkEnabled) return PlayerVisualBackdropMode.subtleMotion;
    return PlayerVisualBackdropMode.staticCover;
  }

  SettingsState copyWith({
    String? downloadDirectory,
    AppLanguage? language,
    AppThemeMode? themeMode,
    AppAccent? accent,
    AppVisualTheme? appVisualTheme,
    AppShapeStyle? appShapeStyle,
    AppInterfaceTheme? interfaceTheme,
    SurfaceBackgroundMode? surfaceBackgroundMode,
    Object? appBackgroundFileName = _unchangedAppBackground,
    Object? appBackgroundPath = _unchangedAppBackground,
    PlayerStyle? playerStyle,
    PlayerFont? playerFont,
    LiveWidgetStyle? liveWidgetStyle,
    bool? showAudioQuality,
    bool? jioSaavnEnabled,
    AudioQualityProfile? wifiAudioQuality,
    AudioQualityProfile? mobileAudioQuality,
    bool? animatedArtworkEnabled,
    PlayerArtworkStyle? playerArtworkStyle,
    bool? appleAnimatedArtworkEnabled,
    bool? spotifyCanvasEnabled,
    bool? preferAnimatedCover,
    PlayerVisualTransitionStyle? playerVisualTransitionStyle,
    MiniPlayerMode? miniPlayerMode,
    MiniPlayerBackgroundMode? miniPlayerBackgroundMode,
    MiniPlayerEffectStyle? miniPlayerEffectStyle,
    SeasonalEffectMode? seasonalEffectMode,
    LyricsTextAlignment? lyricsTextAlignment,
    Set<LyricsProvider>? enabledLyricsProviders,
    LyricsAnimationStyle? lyricsAnimationStyle,
    double? lyricsBackdropOpacity,
    bool? lyricsRomanizationEnabled,
    bool? lyricsTranslationEnabled,
    Set<LyricsRomanizationLanguage>? lyricsRomanizationLanguages,
    bool? recommendationHistoryEnabled,
    Set<LocalMusicFilter>? localMusicFilters,
    bool? crossfadeEnabled,
    Duration? crossfadeDuration,
    bool? skipSilenceEnabled,
    double? playbackSpeed,
    EqualizerSettings? equalizer,
    bool? dynamicPlayerAccent,
    PlayerSaveButtonAction? playerSaveButtonAction,
    AlgorithmControlSettings? algorithmControl,
    bool? echoMemoryBannerEnabled,
  }) {
    return SettingsState(
      downloadDirectory: downloadDirectory ?? this.downloadDirectory,
      language: language ?? this.language,
      themeMode: themeMode ?? this.themeMode,
      accent: accent ?? this.accent,
      appVisualTheme: appVisualTheme ?? this.appVisualTheme,
      appShapeStyle: appShapeStyle ?? this.appShapeStyle,
      interfaceTheme: interfaceTheme ?? this.interfaceTheme,
      surfaceBackgroundMode:
          surfaceBackgroundMode ?? this.surfaceBackgroundMode,
      appBackgroundFileName:
          identical(appBackgroundFileName, _unchangedAppBackground)
          ? this.appBackgroundFileName
          : appBackgroundFileName as String?,
      appBackgroundPath: identical(appBackgroundPath, _unchangedAppBackground)
          ? this.appBackgroundPath
          : appBackgroundPath as String?,
      playerStyle: playerStyle ?? this.playerStyle,
      playerFont: playerFont ?? this.playerFont,
      liveWidgetStyle: liveWidgetStyle ?? this.liveWidgetStyle,
      showAudioQuality: showAudioQuality ?? this.showAudioQuality,
      jioSaavnEnabled: jioSaavnEnabled ?? this.jioSaavnEnabled,
      wifiAudioQuality: wifiAudioQuality ?? this.wifiAudioQuality,
      mobileAudioQuality: mobileAudioQuality ?? this.mobileAudioQuality,
      animatedArtworkEnabled:
          animatedArtworkEnabled ?? this.animatedArtworkEnabled,
      playerArtworkStyle: playerArtworkStyle ?? this.playerArtworkStyle,
      appleAnimatedArtworkEnabled:
          appleAnimatedArtworkEnabled ?? this.appleAnimatedArtworkEnabled,
      spotifyCanvasEnabled: spotifyCanvasEnabled ?? this.spotifyCanvasEnabled,
      preferAnimatedCover: preferAnimatedCover ?? this.preferAnimatedCover,
      playerVisualTransitionStyle:
          playerVisualTransitionStyle ?? this.playerVisualTransitionStyle,
      miniPlayerMode: miniPlayerMode ?? this.miniPlayerMode,
      miniPlayerBackgroundMode:
          miniPlayerBackgroundMode ?? this.miniPlayerBackgroundMode,
      miniPlayerEffectStyle:
          miniPlayerEffectStyle ?? this.miniPlayerEffectStyle,
      seasonalEffectMode: seasonalEffectMode ?? this.seasonalEffectMode,
      lyricsTextAlignment: lyricsTextAlignment ?? this.lyricsTextAlignment,
      enabledLyricsProviders:
          enabledLyricsProviders ?? this.enabledLyricsProviders,
      lyricsAnimationStyle: lyricsAnimationStyle ?? this.lyricsAnimationStyle,
      lyricsBackdropOpacity:
          lyricsBackdropOpacity ?? this.lyricsBackdropOpacity,
      lyricsRomanizationEnabled:
          lyricsRomanizationEnabled ?? this.lyricsRomanizationEnabled,
      lyricsTranslationEnabled:
          lyricsTranslationEnabled ?? this.lyricsTranslationEnabled,
      lyricsRomanizationLanguages:
          lyricsRomanizationLanguages ?? this.lyricsRomanizationLanguages,
      recommendationHistoryEnabled:
          recommendationHistoryEnabled ?? this.recommendationHistoryEnabled,
      localMusicFilters: localMusicFilters ?? this.localMusicFilters,
      crossfadeEnabled: crossfadeEnabled ?? this.crossfadeEnabled,
      crossfadeDuration: crossfadeDuration ?? this.crossfadeDuration,
      skipSilenceEnabled: skipSilenceEnabled ?? this.skipSilenceEnabled,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      equalizer: equalizer ?? this.equalizer,
      dynamicPlayerAccent: dynamicPlayerAccent ?? this.dynamicPlayerAccent,
      playerSaveButtonAction:
          playerSaveButtonAction ?? this.playerSaveButtonAction,
      algorithmControl: algorithmControl ?? this.algorithmControl,
      echoMemoryBannerEnabled:
          echoMemoryBannerEnabled ?? this.echoMemoryBannerEnabled,
    );
  }
}

class SettingsController extends AsyncNotifier<SettingsState> {
  SettingsController() : _platformOverride = null;

  @visibleForTesting
  SettingsController.forPlatform(this._platformOverride);

  final AppPlatformType? _platformOverride;

  AppPlatformType get _platform => _platformOverride ?? AppPlatform.current;

  static const _downloadDirectoryKey = 'settings.downloadDirectory';
  static const _downloadDirectoryMigrationJournalKey =
      'settings.downloadDirectoryMigration.v1';
  static const _languageKey = 'settings.language';
  static const _themeModeKey = 'settings.themeMode';
  static const _accentKey = 'settings.accent';
  static const _appVisualThemeKey = 'settings.appVisualTheme';
  static const _appShapeStyleKey = 'settings.appShapeStyle';
  static const _interfaceThemeKey = 'settings.interfaceTheme';
  static const _interfaceThemeOriginalSnapshotKey =
      'settings.interfaceThemeOriginalSnapshot';
  static const _surfaceBackgroundModeKey = 'settings.surfaceBackgroundMode';
  static const _appBackgroundFileNameKey = 'settings.appBackgroundFileName';
  static const _playerStyleKey = 'settings.playerStyle';
  static const _playerFontKey = 'settings.playerFont';
  static const _liveWidgetStyleKey = 'settings.liveWidgetStyle';
  static const _showAudioQualityKey = 'settings.showAudioQuality';
  static const _jioSaavnEnabledKey = 'settings.jioSaavnEnabled';
  static const _wifiAudioQualityKey = 'settings.wifiAudioQuality';
  static const _mobileAudioQualityKey = 'settings.mobileAudioQuality';
  static const _audioQualityNormalizedV261Key =
      'settings.audioQualityNormalizedV261';
  static const _animatedArtworkEnabledKey = 'settings.animatedArtworkEnabled';
  static const _playerArtworkStyleKey = 'settings.playerArtworkStyle';
  static const _appleAnimatedArtworkEnabledKey =
      'settings.appleAnimatedArtworkEnabled';
  static const _preferAnimatedCoverKey = 'settings.preferAnimatedCover';
  static const _spotifyCanvasEnabledKey = 'settings.spotifyCanvasEnabled';
  static const _playerVisualTransitionStyleKey =
      'settings.playerVisualTransitionStyle';
  static const _miniPlayerModeKey = 'settings.miniPlayerMode';
  static const _miniPlayerBackgroundModeKey =
      'settings.miniPlayerBackgroundMode';
  static const _miniPlayerEffectStyleKey = 'settings.miniPlayerEffectStyle';
  static const _seasonalEffectModeKey = 'settings.seasonalEffectMode';
  static const _lyricsTextAlignmentKey = 'settings.lyricsAlignment';
  static const _enabledLyricsProvidersKey = 'settings.enabledLyricsProviders';
  static const _lyricsAnimationStyleKey = 'settings.lyricsAnimation';
  static const _lyricsBackdropOpacityKey = 'settings.lyricsBackdropOpacity';
  static const _lyricsRomanizationEnabledKey =
      'settings.lyricsRomanizationEnabled';
  static const _lyricsTranslationEnabledKey =
      'settings.lyricsTranslationEnabled';
  static const _lyricsRomanizationLanguagesKey =
      'settings.lyricsRomanizationLanguages';
  static const _recommendationHistoryEnabledKey =
      'settings.recommendationHistoryEnabled';
  static const _localMusicFiltersKey = 'settings.localMusicFilters';
  static const _crossfadeEnabledKey = 'settings.crossfadeEnabled';
  static const _crossfadeSecondsKey = 'settings.crossfadeSeconds';
  static const _skipSilenceEnabledKey = 'settings.skipSilenceEnabled';
  static const _playbackSpeedKey = 'settings.playbackSpeed';
  static const _equalizerKey = 'settings.equalizer.v1';
  static const _dynamicPlayerAccentKey = 'settings.dynamicPlayerAccent';
  static const _playerSaveButtonActionKey = 'settings.playerSaveButtonAction';
  static const _algorithmControlKey = 'settings.algorithmControl';
  static const _echoMemoryBannerEnabledKey = 'settings.echoMemoryBannerEnabled';
  static const _mediaRootDirectoryName = 'Inutil-Music';
  Future<void> _lyricsTextAlignmentWriteTail = Future<void>.value();
  Future<void> _enabledLyricsProvidersWriteTail = Future<void>.value();
  Future<void> _animatedArtworkWriteTail = Future<void>.value();
  Future<void> _audioSourceSettingsWriteTail = Future<void>.value();
  Future<void> _remoteArtworkWriteTail = Future<void>.value();
  Future<void> _lyricsAnimationStyleWriteTail = Future<void>.value();
  Future<void> _lyricsRomanizationWriteTail = Future<void>.value();
  Future<void> _recommendationHistoryWriteTail = Future<void>.value();
  Future<void> _localMusicFiltersWriteTail = Future<void>.value();
  Future<void> _crossfadeWriteTail = Future<void>.value();
  Future<void> _skipSilenceWriteTail = Future<void>.value();
  Future<void> _playbackSpeedWriteTail = Future<void>.value();
  Future<void> _equalizerWriteTail = Future<void>.value();
  Future<void> _appBackgroundWriteTail = Future<void>.value();
  Future<void> _liveWidgetStyleWriteTail = Future<void>.value();

  @override
  Future<SettingsState> build() async {
    final prefs = await SharedPreferences.getInstance();
    final defaultDirectory = await _defaultDownloadDirectory();
    final language = AppLanguageLabel.fromCode(prefs.getString(_languageKey));
    final themeMode = AppThemeMode.fromCode(prefs.getString(_themeModeKey));
    final storedAccentCode = prefs.getString(_accentKey);
    final accent = AppAccent.fromCode(storedAccentCode);
    if (storedAccentCode == 'amber') {
      await prefs.setString(_accentKey, accent.code);
    }
    final appVisualTheme = AppVisualTheme.fromCode(
      prefs.getString(_appVisualThemeKey),
    );
    final appShapeStyle = AppShapeStyle.fromCode(
      prefs.getString(_appShapeStyleKey),
    );
    final interfaceTheme = AppInterfaceTheme.fromCode(
      prefs.getString(_interfaceThemeKey),
    );
    final surfaceBackgroundMode = SurfaceBackgroundMode.fromCode(
      prefs.getString(_surfaceBackgroundModeKey),
    );
    final appBackgroundService = ref.read(appBackgroundImageServiceProvider);
    var appBackgroundFileName = prefs.getString(_appBackgroundFileNameKey);
    var appBackgroundPath = await appBackgroundService.resolve(
      appBackgroundFileName,
    );
    if (appBackgroundFileName != null && appBackgroundPath == null) {
      await prefs.remove(_appBackgroundFileNameKey);
      appBackgroundFileName = null;
    }
    // Android can reclaim the activity while the system photo picker is open.
    // Recover that choice without ever discarding a previously selected photo
    // unless the optimized copy and preference write both succeed.
    if (_platform == AppPlatformType.android && Platform.isAndroid) {
      try {
        final lyricsPhotoPending =
            prefs.getBool(lyricsSharePhotoPendingKey) ?? false;
        final avatarPhotoPending =
            prefs.getBool(profileAvatarPhotoPendingKey) ?? false;
        // If another feature owns the pending Android photo picker result
        // (lyrics share card or profile avatar), leave retrieveLostData() alone
        // so it can never overwrite the user's app wallpaper.
        if (lyricsPhotoPending) {
          await prefs.remove(lyricsSharePhotoPendingKey);
        }
        if (!lyricsPhotoPending && !avatarPhotoPending) {
          final lost = await ImagePicker().retrieveLostData();
          final files = lost.files;
          if (files != null && files.isNotEmpty) {
            final recoveredName = await appBackgroundService.saveFile(
              File(files.first.path),
            );
            if (await prefs.setString(
              _appBackgroundFileNameKey,
              recoveredName,
            )) {
              final previousName = appBackgroundFileName;
              appBackgroundFileName = recoveredName;
              appBackgroundPath = await appBackgroundService.resolve(
                recoveredName,
              );
              try {
                await appBackgroundService.delete(previousName);
              } catch (error) {
                debugPrint('Could not remove old app background: $error');
              }
            } else {
              await appBackgroundService.delete(recoveredName);
            }
          }
        }
      } catch (error) {
        debugPrint('Could not recover selected app background: $error');
      }
    }
    final playerStyle = PlayerStyle.fromCode(prefs.getString(_playerStyleKey));
    final playerFont = PlayerFont.fromCode(prefs.getString(_playerFontKey));
    final liveWidgetStyle = LiveWidgetStyle.fromCode(
      prefs.getString(_liveWidgetStyleKey),
    );
    final showAudioQuality = prefs.getBool(_showAudioQualityKey) ?? false;
    final jioSaavnEnabled = prefs.getBool(_jioSaavnEnabledKey) ?? true;
    var wifiAudioQuality = _audioQualityProfileFromCode(
      prefs.getString(_wifiAudioQualityKey),
      fallback: AudioQualityProfile.high,
    );
    var mobileAudioQuality = _audioQualityProfileFromCode(
      prefs.getString(_mobileAudioQualityKey),
      fallback: AudioQualityProfile.standard,
    );
    if (prefs.getBool(_audioQualityNormalizedV261Key) != true) {
      if (wifiAudioQuality == AudioQualityProfile.standard &&
          mobileAudioQuality == AudioQualityProfile.high) {
        wifiAudioQuality = AudioQualityProfile.high;
        mobileAudioQuality = AudioQualityProfile.standard;
        await prefs.setString(_wifiAudioQualityKey, wifiAudioQuality.name);
        await prefs.setString(_mobileAudioQualityKey, mobileAudioQuality.name);
      }
      await prefs.setBool(_audioQualityNormalizedV261Key, true);
    }
    final animatedArtworkEnabled =
        prefs.getBool(_animatedArtworkEnabledKey) ??
        defaultAnimatedArtworkEnabled;
    final playerArtworkStyle = PlayerArtworkStyle.fromCode(
      prefs.getString(_playerArtworkStyleKey),
    );
    final defaultSpotifyCanvas = !Platform.environment.containsKey(
      'FLUTTER_TEST',
    );
    final spotifyCanvasEnabled =
        prefs.getBool(_spotifyCanvasEnabledKey) ?? defaultSpotifyCanvas;
    // Old or concurrently written preferences must never enable both sources.
    final appleAnimatedArtworkEnabled =
        (prefs.getBool(_appleAnimatedArtworkEnabledKey) ?? false) &&
        !spotifyCanvasEnabled;
    final preferAnimatedCover =
        prefs.getBool(_preferAnimatedCoverKey) ??
        (appleAnimatedArtworkEnabled || animatedArtworkEnabled);
    final playerVisualTransitionStyle = PlayerVisualTransitionStyle.fromCode(
      prefs.getString(_playerVisualTransitionStyleKey),
    );
    final miniPlayerMode = MiniPlayerMode.fromCode(
      prefs.getString(_miniPlayerModeKey),
      platform: defaultTargetPlatform,
    );
    final miniPlayerBackgroundMode = MiniPlayerBackgroundMode.fromCode(
      prefs.getString(_miniPlayerBackgroundModeKey),
    );
    final miniPlayerEffectStyle = MiniPlayerEffectStyle.fromCode(
      prefs.getString(_miniPlayerEffectStyleKey),
    );
    final seasonalEffectMode = SeasonalEffectMode.fromCode(
      prefs.getString(_seasonalEffectModeKey),
    );
    final lyricsTextAlignment = LyricsTextAlignment.fromCode(
      prefs.getString(_lyricsTextAlignmentKey),
    );
    final enabledLyricsProviders = LyricsProvider.fromCodes(
      prefs.getStringList(_enabledLyricsProvidersKey),
    );
    final storedLyricsAnimationStyle = prefs.getString(
      _lyricsAnimationStyleKey,
    );
    final lyricsAnimationStyle = LyricsAnimationStyle.fromCode(
      storedLyricsAnimationStyle,
    );
    if (storedLyricsAnimationStyle == 'none') {
      await prefs.setString(
        _lyricsAnimationStyleKey,
        lyricsAnimationStyle.code,
      );
    }
    final lyricsBackdropOpacity =
        (prefs.getDouble(_lyricsBackdropOpacityKey) ?? 0.3).clamp(0.15, 0.95);
    final lyricsTranslationEnabled =
        prefs.getBool(_lyricsTranslationEnabledKey) ?? false;
    final lyricsRomanizationEnabled =
        (prefs.getBool(_lyricsRomanizationEnabledKey) ?? false) &&
        !lyricsTranslationEnabled;
    final lyricsRomanizationLanguages = LyricsRomanizationLanguage.fromCodes(
      prefs.getStringList(_lyricsRomanizationLanguagesKey),
    );
    final recommendationHistoryEnabled =
        prefs.getBool(_recommendationHistoryEnabledKey) ?? true;
    final localMusicFilters = LocalMusicFilter.fromCodes(
      prefs.getStringList(_localMusicFiltersKey),
    );
    final crossfadeSeconds = prefs.getInt(_crossfadeSecondsKey);
    final crossfadeDuration = crossfadeDurationFromStoredSeconds(
      crossfadeSeconds,
    );
    final crossfadeEnabled = prefs.getBool(_crossfadeEnabledKey) ?? false;
    final skipSilenceEnabled = prefs.getBool(_skipSilenceEnabledKey) ?? false;
    final playbackSpeed = clampPlaybackSpeed(
      prefs.getDouble(_playbackSpeedKey) ?? defaultPlaybackSpeed,
    );
    final equalizer = EqualizerSettings.fromJsonString(
      prefs.getString(_equalizerKey),
    );
    final dynamicPlayerAccent = prefs.getBool(_dynamicPlayerAccentKey) ?? false;
    final playerSaveButtonAction = PlayerSaveButtonAction.fromCode(
      prefs.getString(_playerSaveButtonActionKey),
    );
    final algorithmControl = AlgorithmControlSettings.fromJsonString(
      prefs.getString(_algorithmControlKey),
    );
    final echoMemoryBannerEnabled =
        prefs.getBool(_echoMemoryBannerEnabledKey) ?? true;
    final storedDirectory = prefs.getString(_downloadDirectoryKey);
    final encodedMigrationJournal = prefs.getString(
      _downloadDirectoryMigrationJournalKey,
    );
    var pendingMigration = DownloadDirectoryMigrationJournal.tryDecode(
      encodedMigrationJournal,
    );
    if (encodedMigrationJournal != null && pendingMigration == null) {
      await prefs.remove(_downloadDirectoryMigrationJournalKey);
    }

    final iosJournal = pendingMigration;
    if (_platform == AppPlatformType.ios &&
        iosJournal != null &&
        await _isUnreachableIosMigrationJournal(iosJournal)) {
      // iOS can restore the app's Documents contents under a new container
      // UUID while SharedPreferences still contains the previous absolute
      // prefix. Never recreate an unreachable source or target below that old
      // sandbox. Dropping the journal lets the normal iOS path-rebase branch
      // below repair persisted database references against today's container.
      debugPrint(
        'Discarding a download migration journal from a relocated iOS '
        'container.',
      );
      await prefs.remove(_downloadDirectoryMigrationJournalKey);
      pendingMigration = null;
    }

    // A journal is untrusted persisted input. Validate its canonical source
    // relationship before entering the exclusive migration phase so a stale,
    // hand-edited, or corrupted journal cannot brick Settings on every start.
    // Recoverable I/O failures after a valid migration starts still keep the
    // journal and are handled by the migrator's idempotent resume path.
    final journalToValidate = pendingMigration;
    if (journalToValidate != null) {
      try {
        final migrator = const DownloadDirectoryMigrator();
        final paths = await migrator.validatePaths(
          sourceRoot: journalToValidate.sourceRoot,
          targetRoot: journalToValidate.targetRoot,
        );
        await migrator.validateReferenceSourceRoot(
          referenceSourceRoot: journalToValidate.referenceSourceRoot,
          canonicalSourceRoot: paths.sourceRoot,
        );
      } on ArgumentError catch (error) {
        debugPrint('Discarding an invalid download migration journal: $error');
        await prefs.remove(_downloadDirectoryMigrationJournalKey);
        pendingMigration = null;
      }
    }

    late String downloadDirectory;
    final migrationToRecover = pendingMigration;
    if (migrationToRecover != null) {
      final coordinator = ref.read(libraryOperationCoordinatorProvider);
      downloadDirectory = await coordinator.runExclusive(
        LibraryMaintenancePhase.migratingDirectory,
        () => _migrateDownloadDirectory(
          prefs: prefs,
          oldDirectory: migrationToRecover.sourceRoot,
          newDirectory: migrationToRecover.targetRoot,
          stopPlayer: false,
          recoveringJournal: true,
          referenceSourceDirectory: migrationToRecover.referenceSourceRoot,
        ),
      );
    } else {
      final candidateDirectory = _migrateLegacyDownloadDirectory(
        storedDirectory ?? defaultDirectory,
        defaultDirectory: defaultDirectory,
      );
      var canMigrateStoredDirectory = storedDirectory != null;
      try {
        final normalizedCandidate =
            DownloadDirectoryMigrator.normalizeAbsoluteRoot(
              candidateDirectory,
              parameterName: 'downloadDirectory',
            );
        downloadDirectory = downloadDirectoryForPlatform(
          platform: _platform,
          candidateDirectory: normalizedCandidate,
          defaultDirectory: DownloadDirectoryMigrator.normalizeAbsoluteRoot(
            defaultDirectory,
            parameterName: 'defaultDownloadDirectory',
          ),
        );
        if (_platform != AppPlatformType.ios &&
            !DownloadDirectoryMigrator.rootsEqual(
              normalizedCandidate,
              downloadDirectory,
            )) {
          // Foreign OS path restored by a cross-platform cloud backup (e.g.
          // Android `/data/user/...` on Linux): never try to migrate files from
          // that nonexistent/unreadable path.
          canMigrateStoredDirectory = false;
        }
      } on ArgumentError catch (error) {
        // A download root persisted by an older or hand-edited installation is
        // untrusted input. In particular, never pass a filesystem root into
        // migration: falling back must only create Inutix Music's default folders.
        debugPrint(
          'Discarding an invalid persisted download directory: $error',
        );
        downloadDirectory = DownloadDirectoryMigrator.normalizeAbsoluteRoot(
          defaultDirectory,
          parameterName: 'defaultDownloadDirectory',
        );
        canMigrateStoredDirectory = false;
      }
      if (_platform == AppPlatformType.android &&
          !await _isAndroidWritableDownloadDirectory(downloadDirectory)) {
        downloadDirectory = DownloadDirectoryMigrator.normalizeAbsoluteRoot(
          defaultDirectory,
          parameterName: 'defaultDownloadDirectory',
        );
      }
      if (canMigrateStoredDirectory &&
          _platform == AppPlatformType.ios &&
          !DownloadDirectoryMigrator.rootsEqual(
            storedDirectory!,
            downloadDirectory,
          )) {
        // iOS may relocate the whole app container while preserving its
        // contents. The previous absolute root is then inaccessible, but the
        // same relative files already exist below today's container root.
        // Rebase database references lexically instead of trying to copy from
        // the stale container path. This is idempotent across interrupted
        // preference writes.
        await _ensureMediaDirectories(downloadDirectory);
        await ref
            .read(databaseServiceProvider)
            .rewriteLocalTrackMediaRoot(
              mediaRoot: downloadDirectory,
              oldMediaRoot: storedDirectory,
            );
        await _writeDownloadDirectoryPreference(prefs, downloadDirectory);
        canMigrateStoredDirectory = false;
      }
      if (canMigrateStoredDirectory &&
          !DownloadDirectoryMigrator.rootsEqual(
            storedDirectory!,
            downloadDirectory,
          )) {
        final coordinator = ref.read(libraryOperationCoordinatorProvider);
        downloadDirectory = await coordinator.runExclusive(
          LibraryMaintenancePhase.migratingDirectory,
          () => _migrateDownloadDirectory(
            prefs: prefs,
            oldDirectory: storedDirectory,
            newDirectory: downloadDirectory,
            stopPlayer: false,
          ),
        );
      }
    }
    try {
      await _ensureMediaDirectories(downloadDirectory);
    } on FileSystemException catch (error) {
      final fallbackDirectory = DownloadDirectoryMigrator.normalizeAbsoluteRoot(
        defaultDirectory,
        parameterName: 'defaultDownloadDirectory',
      );
      if (!DownloadDirectoryMigrator.rootsEqual(
        downloadDirectory,
        fallbackDirectory,
      )) {
        debugPrint(
          'Download directory "$downloadDirectory" is not writable ($error); '
          'falling back to "$fallbackDirectory".',
        );
        downloadDirectory = fallbackDirectory;
        await _ensureMediaDirectories(downloadDirectory);
      } else {
        rethrow;
      }
    }
    await const DownloadDirectoryMigrator().cleanupStaleArtifacts(
      downloadDirectory,
    );
    await _writeDownloadDirectoryPreference(prefs, downloadDirectory);
    return SettingsState(
      downloadDirectory: downloadDirectory,
      language: language,
      themeMode: themeMode,
      accent: accent,
      appVisualTheme: appVisualTheme,
      appShapeStyle: appShapeStyle,
      interfaceTheme: interfaceTheme,
      surfaceBackgroundMode: surfaceBackgroundMode,
      appBackgroundFileName: appBackgroundPath == null
          ? null
          : appBackgroundFileName,
      appBackgroundPath: appBackgroundPath,
      playerStyle: playerStyle,
      playerFont: playerFont,
      liveWidgetStyle: liveWidgetStyle,
      showAudioQuality: showAudioQuality,
      jioSaavnEnabled: jioSaavnEnabled,
      wifiAudioQuality: wifiAudioQuality,
      mobileAudioQuality: mobileAudioQuality,
      animatedArtworkEnabled: animatedArtworkEnabled,
      playerArtworkStyle: playerArtworkStyle,
      appleAnimatedArtworkEnabled: appleAnimatedArtworkEnabled,
      spotifyCanvasEnabled: spotifyCanvasEnabled,
      preferAnimatedCover: preferAnimatedCover,
      playerVisualTransitionStyle: playerVisualTransitionStyle,
      miniPlayerMode: miniPlayerMode,
      miniPlayerBackgroundMode: miniPlayerBackgroundMode,
      miniPlayerEffectStyle: miniPlayerEffectStyle,
      seasonalEffectMode: seasonalEffectMode,
      lyricsTextAlignment: lyricsTextAlignment,
      enabledLyricsProviders: enabledLyricsProviders,
      lyricsAnimationStyle: lyricsAnimationStyle,
      lyricsBackdropOpacity: lyricsBackdropOpacity,
      lyricsRomanizationEnabled: lyricsRomanizationEnabled,
      lyricsTranslationEnabled: lyricsTranslationEnabled,
      lyricsRomanizationLanguages: lyricsRomanizationLanguages,
      recommendationHistoryEnabled: recommendationHistoryEnabled,
      localMusicFilters: localMusicFilters,
      crossfadeEnabled: crossfadeEnabled,
      crossfadeDuration: crossfadeDuration,
      skipSilenceEnabled: skipSilenceEnabled,
      playbackSpeed: playbackSpeed,
      equalizer: equalizer,
      dynamicPlayerAccent: dynamicPlayerAccent,
      playerSaveButtonAction: playerSaveButtonAction,
      algorithmControl: algorithmControl,
      echoMemoryBannerEnabled: echoMemoryBannerEnabled,
    );
  }

  Future<void> setDownloadDirectory(String path) async {
    final coordinator = ref.read(libraryOperationCoordinatorProvider);
    return coordinator.runExclusive(
      LibraryMaintenancePhase.migratingDirectory,
      () => _setDownloadDirectoryInternal(path),
    );
  }

  Future<void> _setDownloadDirectoryInternal(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final defaultDirectory = await _defaultDownloadDirectory();
    var normalized = _migrateLegacyDownloadDirectory(
      path.trim(),
      defaultDirectory: defaultDirectory,
    );
    if (AppPlatform.isAndroid &&
        !await _isAndroidWritableDownloadDirectory(normalized)) {
      normalized = defaultDirectory;
    }
    normalized = DownloadDirectoryMigrator.normalizeAbsoluteRoot(
      normalized,
      parameterName: 'path',
    );

    final current = await future;
    final oldDirectory = current.downloadDirectory.trim();
    if (oldDirectory.isEmpty ||
        DownloadDirectoryMigrator.rootsEqual(oldDirectory, normalized)) {
      await _ensureMediaDirectories(normalized);
      await _writeDownloadDirectoryPreference(prefs, normalized);
      final latest = state.asData?.value ?? await future;
      state = AsyncData(latest.copyWith(downloadDirectory: normalized));
      return;
    }

    normalized = await _migrateDownloadDirectory(
      prefs: prefs,
      oldDirectory: oldDirectory,
      newDirectory: normalized,
      stopPlayer: true,
    );
    ref
      ..invalidate(libraryTracksProvider)
      ..invalidate(historyProvider)
      ..invalidate(playlistsControllerProvider);
    final latest = state.asData?.value ?? await future;
    state = AsyncData(latest.copyWith(downloadDirectory: normalized));
  }

  Future<String> _migrateDownloadDirectory({
    required SharedPreferences prefs,
    required String oldDirectory,
    required String newDirectory,
    required bool stopPlayer,
    bool recoveringJournal = false,
    String? referenceSourceDirectory,
  }) async {
    final migrator = const DownloadDirectoryMigrator();
    final paths = await migrator.validatePaths(
      sourceRoot: oldDirectory,
      targetRoot: newDirectory,
    );
    final referenceSourceRoot = await migrator.validateReferenceSourceRoot(
      referenceSourceRoot: referenceSourceDirectory ?? oldDirectory,
      canonicalSourceRoot: paths.sourceRoot,
    );
    await _writeDownloadDirectoryMigrationJournal(
      prefs,
      paths,
      referenceSourceRoot: referenceSourceRoot,
    );

    try {
      if (stopPlayer && await migrator.hasManagedContent(paths.sourceRoot)) {
        await ref.read(playerControllerProvider.notifier).stop();
      }

      final database = ref.read(databaseServiceProvider);
      LocalTrackMediaRootRewrite? databaseRewrite;
      final result = await migrator.migrate(
        sourceRoot: paths.sourceRoot,
        targetRoot: paths.targetRoot,
        commitReferences: (committedPaths) async {
          // The durable journal records an arbitrary user-selected target.
          // Database paths commit first and the visible preference commits
          // last; startup can therefore resume every interruption point.
          databaseRewrite = await database
              .rewriteLocalTrackMediaRootWithSnapshot(
                mediaRoot: committedPaths.targetRoot,
                oldMediaRoot: referenceSourceRoot,
                canonicalOldMediaRoot: committedPaths.sourceRoot,
              );
          await _writeDownloadDirectoryPreference(
            prefs,
            committedPaths.targetRoot,
          );
        },
        rollbackReferences: (_) async {
          Object? firstError;
          StackTrace? firstStackTrace;
          final rewrite = databaseRewrite;
          if (rewrite != null) {
            try {
              // Restore only rows changed by this operation. A broad target to
              // source rewrite could corrupt tracks that already belonged to
              // the destination before migration started.
              await database.restoreLocalTrackMediaPaths(rewrite);
            } catch (error, stackTrace) {
              firstError = error;
              firstStackTrace = stackTrace;
            }
          }
          try {
            await _writeDownloadDirectoryPreference(prefs, referenceSourceRoot);
          } catch (error, stackTrace) {
            firstError ??= error;
            firstStackTrace ??= stackTrace;
          }
          if (firstError != null) {
            Error.throwWithStackTrace(firstError, firstStackTrace!);
          }
        },
      );
      await _clearDownloadDirectoryMigrationJournal(prefs);
      return result.targetRoot;
    } catch (error, stackTrace) {
      // A regular failure with a complete rollback has no work to resume. A
      // failed rollback, or any failure while recovering an earlier crash,
      // keeps the journal so startup cannot forget the selected target.
      if (!recoveringJournal && error is! DownloadDirectoryMigrationException) {
        try {
          await _removeDownloadDirectoryMigrationJournal(prefs);
        } catch (journalError) {
          throw DownloadDirectoryMigrationException(
            cause: error,
            rollbackErrors: <Object>[journalError],
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _writeDownloadDirectoryMigrationJournal(
    SharedPreferences prefs,
    DownloadDirectoryMigrationPaths paths, {
    required String referenceSourceRoot,
  }) async {
    final journal = DownloadDirectoryMigrationJournal(
      sourceRoot: paths.sourceRoot,
      targetRoot: paths.targetRoot,
      referenceSourceRoot: referenceSourceRoot,
    );
    if (!await prefs.setString(
      _downloadDirectoryMigrationJournalKey,
      journal.encode(),
    )) {
      throw StateError('No se pudo preparar la migración de descargas.');
    }
  }

  Future<void> _removeDownloadDirectoryMigrationJournal(
    SharedPreferences prefs,
  ) async {
    if (!await prefs.remove(_downloadDirectoryMigrationJournalKey)) {
      throw StateError('No se pudo cerrar la migración de descargas.');
    }
  }

  Future<void> _clearDownloadDirectoryMigrationJournal(
    SharedPreferences prefs,
  ) async {
    try {
      await prefs.remove(_downloadDirectoryMigrationJournalKey);
    } catch (_) {
      // A stale success journal is safe: recovery is idempotent and simply
      // reaffirms the already committed target on the next startup.
    }
  }

  Future<void> _writeDownloadDirectoryPreference(
    SharedPreferences prefs,
    String path,
  ) async {
    if (!await prefs.setString(_downloadDirectoryKey, path)) {
      throw StateError('No se pudo guardar el directorio de descargas.');
    }
  }

  Future<void> setLanguage(AppLanguage language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_languageKey, language.code);
    final current = await future;
    state = AsyncData(current.copyWith(language: language));
  }

  Future<void> setThemeMode(AppThemeMode themeMode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, themeMode.code);
    final current = await future;
    state = AsyncData(current.copyWith(themeMode: themeMode));
  }

  Future<void> setAccent(AppAccent accent) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accentKey, accent.code);
    final current = await future;
    state = AsyncData(current.copyWith(accent: accent));
  }

  Future<void> setAppVisualTheme(AppVisualTheme visualTheme) async {
    final current = state.asData?.value ?? await future;
    final matchingAccent = visualTheme.matchingAccent;
    state = AsyncData(
      current.copyWith(appVisualTheme: visualTheme, accent: matchingAccent),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_appVisualThemeKey, visualTheme.code);
    await prefs.setString(_accentKey, matchingAccent.code);
  }

  Future<void> setAppShapeStyle(AppShapeStyle shapeStyle) async {
    final current = state.asData?.value ?? await future;
    if (current.appShapeStyle == shapeStyle) {
      return;
    }
    state = AsyncData(current.copyWith(appShapeStyle: shapeStyle));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_appShapeStyleKey, shapeStyle.code);
  }

  Future<void> setSurfaceBackgroundMode(SurfaceBackgroundMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_surfaceBackgroundModeKey, mode.code);
    final current = await future;
    state = AsyncData(current.copyWith(surfaceBackgroundMode: mode));
  }

  Future<void> setAppBackgroundPhoto(File file) =>
      _queueAppBackgroundWrite(() => _setAppBackgroundPhoto(file));

  Future<void> _setAppBackgroundPhoto(File file) async {
    final current = state.asData?.value ?? await future;
    final service = ref.read(appBackgroundImageServiceProvider);
    final nextFileName = await service.saveFile(file);
    final nextPath = await service.resolve(nextFileName);
    if (nextPath == null) {
      await service.delete(nextFileName);
      throw StateError('No se pudo guardar el fondo de la app.');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_appBackgroundFileNameKey, nextFileName)) {
        throw StateError('No se pudo guardar el fondo de la app.');
      }
    } catch (_) {
      await service.delete(nextFileName);
      rethrow;
    }
    state = AsyncData(
      current.copyWith(
        appBackgroundFileName: nextFileName,
        appBackgroundPath: nextPath,
      ),
    );
    if (current.appBackgroundFileName != null) {
      try {
        await service.delete(current.appBackgroundFileName);
      } catch (error) {
        debugPrint('Could not remove old app background: $error');
      }
    }
  }

  Future<void> clearAppBackgroundPhoto() =>
      _queueAppBackgroundWrite(_clearAppBackgroundPhoto);

  Future<void> _clearAppBackgroundPhoto() async {
    final current = state.asData?.value ?? await future;
    if (current.appBackgroundFileName == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_appBackgroundFileNameKey)) {
      throw StateError('No se pudo quitar el fondo de la app.');
    }
    state = AsyncData(
      current.copyWith(appBackgroundFileName: null, appBackgroundPath: null),
    );
    try {
      await ref
          .read(appBackgroundImageServiceProvider)
          .delete(current.appBackgroundFileName);
    } catch (error) {
      debugPrint('Could not remove old app background: $error');
    }
  }

  Future<void> _queueAppBackgroundWrite(Future<void> Function() operation) {
    final write = _appBackgroundWriteTail
        .catchError((_) {})
        .then((_) => operation());
    _appBackgroundWriteTail = write.catchError((_) {});
    return write;
  }

  Future<void> setPlayerStyle(PlayerStyle style) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playerStyleKey, style.code);
    final current = await future;
    state = AsyncData(current.copyWith(playerStyle: style));
  }

  Future<void> setPlayerFont(PlayerFont font) async {
    final current = state.asData?.value ?? await future;
    if (current.playerFont == font) return;
    state = AsyncData(current.copyWith(playerFont: font));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playerFontKey, font.code);
  }

  Future<void> setShowAudioQuality(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.showAudioQuality == enabled) return;
    state = AsyncData(current.copyWith(showAudioQuality: enabled));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showAudioQualityKey, enabled);
  }

  Future<void> setJioSaavnEnabled(bool enabled) async {
    final loaded = state.asData?.value ?? await future;
    final current = state.asData?.value ?? loaded;
    if (current.jioSaavnEnabled == enabled) return;
    state = AsyncData(current.copyWith(jioSaavnEnabled: enabled));
    await _persistAudioSourceSetting(
      (prefs) => prefs.setBool(_jioSaavnEnabledKey, enabled),
    );
  }

  Future<void> setWifiAudioQuality(AudioQualityProfile profile) async {
    final loaded = state.asData?.value ?? await future;
    final current = state.asData?.value ?? loaded;
    if (current.wifiAudioQuality == profile) return;
    state = AsyncData(current.copyWith(wifiAudioQuality: profile));
    await _persistAudioSourceSetting(
      (prefs) => prefs.setString(_wifiAudioQualityKey, profile.name),
    );
  }

  Future<void> setMobileAudioQuality(AudioQualityProfile profile) async {
    final loaded = state.asData?.value ?? await future;
    final current = state.asData?.value ?? loaded;
    if (current.mobileAudioQuality == profile) return;
    state = AsyncData(current.copyWith(mobileAudioQuality: profile));
    await _persistAudioSourceSetting(
      (prefs) => prefs.setString(_mobileAudioQualityKey, profile.name),
    );
  }

  Future<void> _persistAudioSourceSetting(
    Future<bool> Function(SharedPreferences prefs) persist,
  ) async {
    final write = _audioSourceSettingsWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await persist(prefs);
    });
    _audioSourceSettingsWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setLiveWidgetStyle(LiveWidgetStyle style) async {
    final current = state.asData?.value ?? await future;
    if (current.liveWidgetStyle == style) return;
    state = AsyncData(current.copyWith(liveWidgetStyle: style));
    final write = _liveWidgetStyleWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_liveWidgetStyleKey, style.code);
    });
    _liveWidgetStyleWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setAnimatedArtworkEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.animatedArtworkEnabled == enabled) {
      return;
    }
    state = AsyncData(current.copyWith(animatedArtworkEnabled: enabled));
    final write = _animatedArtworkWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_animatedArtworkEnabledKey, enabled);
    });
    _animatedArtworkWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setPlayerArtworkStyle(PlayerArtworkStyle style) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playerArtworkStyleKey, style.code);
    final current = await future;
    state = AsyncData(current.copyWith(playerArtworkStyle: style));
  }

  Future<void> setSpotifyCanvasEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.spotifyCanvasEnabled == enabled &&
        (!enabled || !current.appleAnimatedArtworkEnabled)) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        spotifyCanvasEnabled: enabled,
        appleAnimatedArtworkEnabled: enabled
            ? false
            : current.appleAnimatedArtworkEnabled,
      ),
    );
    final write = _remoteArtworkWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_spotifyCanvasEnabledKey, enabled);
      if (enabled) await prefs.setBool(_appleAnimatedArtworkEnabledKey, false);
    });
    _remoteArtworkWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setAppleAnimatedArtworkEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.appleAnimatedArtworkEnabled == enabled &&
        (!enabled || !current.spotifyCanvasEnabled)) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        appleAnimatedArtworkEnabled: enabled,
        spotifyCanvasEnabled: enabled ? false : current.spotifyCanvasEnabled,
      ),
    );
    final write = _remoteArtworkWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_appleAnimatedArtworkEnabledKey, enabled);
      if (enabled) await prefs.setBool(_spotifyCanvasEnabledKey, false);
    });
    _remoteArtworkWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setPreferAnimatedCover(bool animated) async {
    final targetMode = animated
        ? PlayerVisualBackdropMode.appleAnimatedArtwork
        : PlayerVisualBackdropMode.staticCover;
    await setPlayerVisualBackdropMode(targetMode);
  }

  Future<void> setPlayerVisualBackdropMode(
    PlayerVisualBackdropMode mode,
  ) async {
    final current = state.asData?.value ?? await future;
    final animated = mode != PlayerVisualBackdropMode.staticCover;
    final apple = mode == PlayerVisualBackdropMode.appleAnimatedArtwork;
    final canvas = mode == PlayerVisualBackdropMode.videoCanvas;
    final nextPreferAnimated = switch (mode) {
      PlayerVisualBackdropMode.appleAnimatedArtwork => true,
      PlayerVisualBackdropMode.staticCover ||
      PlayerVisualBackdropMode.subtleMotion => false,
      PlayerVisualBackdropMode.videoCanvas => current.preferAnimatedCover,
    };
    if (current.animatedArtworkEnabled == animated &&
        current.appleAnimatedArtworkEnabled == apple &&
        current.spotifyCanvasEnabled == canvas &&
        current.preferAnimatedCover == nextPreferAnimated) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        animatedArtworkEnabled: animated,
        appleAnimatedArtworkEnabled: apple,
        spotifyCanvasEnabled: canvas,
        preferAnimatedCover: nextPreferAnimated,
      ),
    );
    final write = _remoteArtworkWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_animatedArtworkEnabledKey, animated);
      await prefs.setBool(_appleAnimatedArtworkEnabledKey, apple);
      await prefs.setBool(_spotifyCanvasEnabledKey, canvas);
      await prefs.setBool(_preferAnimatedCoverKey, nextPreferAnimated);
    });
    _remoteArtworkWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setPlayerVisualTransitionStyle(
    PlayerVisualTransitionStyle style,
  ) async {
    final current = state.asData?.value ?? await future;
    if (current.playerVisualTransitionStyle == style) return;
    state = AsyncData(current.copyWith(playerVisualTransitionStyle: style));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playerVisualTransitionStyleKey, style.code);
  }

  Future<void> setDynamicPlayerAccent(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.dynamicPlayerAccent == enabled) return;
    state = AsyncData(current.copyWith(dynamicPlayerAccent: enabled));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_dynamicPlayerAccentKey, enabled);
  }

  Future<void> setPlayerSaveButtonAction(PlayerSaveButtonAction action) async {
    final current = state.asData?.value ?? await future;
    if (current.playerSaveButtonAction == action) return;
    state = AsyncData(current.copyWith(playerSaveButtonAction: action));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playerSaveButtonActionKey, action.code);
  }

  Future<void> setAlgorithmControl(AlgorithmControlSettings control) async {
    final current = state.asData?.value ?? await future;
    if (current.algorithmControl == control) return;
    state = AsyncData(current.copyWith(algorithmControl: control));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_algorithmControlKey, control.toJsonString());
  }

  Future<void> applyAlgorithmPreset(AlgorithmPreset preset) {
    return setAlgorithmControl(AlgorithmControlSettings.forPreset(preset));
  }

  Future<void> setEchoMemoryBannerEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.echoMemoryBannerEnabled == enabled) return;
    state = AsyncData(current.copyWith(echoMemoryBannerEnabled: enabled));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_echoMemoryBannerEnabledKey, enabled);
  }

  Future<void> setMiniPlayerMode(MiniPlayerMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_miniPlayerModeKey, mode.code);
    final current = await future;
    state = AsyncData(current.copyWith(miniPlayerMode: mode));
  }

  Future<void> setMiniPlayerBackgroundMode(
    MiniPlayerBackgroundMode mode,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_miniPlayerBackgroundModeKey, mode.code);
    final current = await future;
    state = AsyncData(current.copyWith(miniPlayerBackgroundMode: mode));
  }

  Future<void> setEnabledLyricsProviders(Set<LyricsProvider> providers) async {
    final selected = Set<LyricsProvider>.unmodifiable(providers);
    final loaded = state.asData?.value ?? await future;
    // Re-read after startup: other pending toggles may already have updated
    // the state while this invocation was waiting for preferences to load.
    final current = state.asData?.value ?? loaded;
    if (current.enabledLyricsProviders.length == selected.length &&
        current.enabledLyricsProviders.containsAll(selected)) {
      return;
    }
    state = AsyncData(current.copyWith(enabledLyricsProviders: selected));
    final write = _enabledLyricsProvidersWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_enabledLyricsProvidersKey, [
        for (final provider in LyricsProvider.values)
          if (selected.contains(provider)) provider.code,
      ]);
    });
    _enabledLyricsProvidersWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> toggleLyricsProvider(
    LyricsProvider provider,
    bool enabled,
  ) async {
    final loaded = state.asData?.value ?? await future;
    final current = state.asData?.value ?? loaded;
    final selected = current.enabledLyricsProviders.toSet();
    if (enabled) {
      selected.add(provider);
    } else {
      selected.remove(provider);
    }
    await setEnabledLyricsProviders(selected);
  }

  Future<void> setLyricsTextAlignment(
    LyricsTextAlignment lyricsTextAlignment,
  ) async {
    final current = state.asData?.value ?? await future;
    if (current.lyricsTextAlignment == lyricsTextAlignment) {
      return;
    }
    state = AsyncData(
      current.copyWith(lyricsTextAlignment: lyricsTextAlignment),
    );
    final write = _lyricsTextAlignmentWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lyricsTextAlignmentKey, lyricsTextAlignment.code);
    });
    _lyricsTextAlignmentWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> toggleLyricsTextAlignment() async {
    final current = state.asData?.value ?? await future;
    final next = current.lyricsTextAlignment == LyricsTextAlignment.centered
        ? LyricsTextAlignment.normal
        : LyricsTextAlignment.centered;
    await setLyricsTextAlignment(next);
  }

  Future<void> setLyricsAnimationStyle(
    LyricsAnimationStyle lyricsAnimationStyle,
  ) async {
    final current = state.asData?.value ?? await future;
    if (current.lyricsAnimationStyle == lyricsAnimationStyle) {
      return;
    }
    state = AsyncData(
      current.copyWith(lyricsAnimationStyle: lyricsAnimationStyle),
    );
    final write = _lyricsAnimationStyleWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _lyricsAnimationStyleKey,
        lyricsAnimationStyle.code,
      );
    });
    _lyricsAnimationStyleWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setLyricsBackdropOpacity(double opacity) async {
    final clamped = opacity.clamp(0.15, 0.95).toDouble();
    final current = state.asData?.value ?? await future;
    if ((current.lyricsBackdropOpacity - clamped).abs() < 0.005) {
      return;
    }
    state = AsyncData(current.copyWith(lyricsBackdropOpacity: clamped));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_lyricsBackdropOpacityKey, clamped);
  }

  Future<void> setMiniPlayerEffectStyle(
    MiniPlayerEffectStyle effectStyle,
  ) async {
    final current = state.asData?.value ?? await future;
    if (current.miniPlayerEffectStyle == effectStyle) {
      return;
    }
    state = AsyncData(current.copyWith(miniPlayerEffectStyle: effectStyle));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_miniPlayerEffectStyleKey, effectStyle.code);
  }

  Future<void> setSeasonalEffectMode(SeasonalEffectMode mode) async {
    final current = state.asData?.value ?? await future;
    if (current.seasonalEffectMode == mode) {
      return;
    }
    state = AsyncData(current.copyWith(seasonalEffectMode: mode));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seasonalEffectModeKey, mode.code);
  }

  Future<void> setLyricsRomanizationEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.lyricsRomanizationEnabled == enabled &&
        (!enabled || !current.lyricsTranslationEnabled)) {
      return;
    }
    await _setLyricsModes(
      current.copyWith(
        lyricsRomanizationEnabled: enabled,
        lyricsTranslationEnabled: enabled
            ? false
            : current.lyricsTranslationEnabled,
      ),
    );
  }

  Future<void> setLyricsTranslationEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.lyricsTranslationEnabled == enabled &&
        (!enabled || !current.lyricsRomanizationEnabled)) {
      return;
    }
    await _setLyricsModes(
      current.copyWith(
        lyricsTranslationEnabled: enabled,
        lyricsRomanizationEnabled: enabled
            ? false
            : current.lyricsRomanizationEnabled,
      ),
    );
  }

  Future<void> _setLyricsModes(SettingsState next) async {
    state = AsyncData(next);
    final write = _lyricsRomanizationWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(
        _lyricsRomanizationEnabledKey,
        next.lyricsRomanizationEnabled,
      );
      await prefs.setBool(
        _lyricsTranslationEnabledKey,
        next.lyricsTranslationEnabled,
      );
    });
    _lyricsRomanizationWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setLyricsRomanizationLanguages(
    Set<LyricsRomanizationLanguage> languages,
  ) async {
    if (languages.isEmpty) {
      return;
    }
    final selected = Set<LyricsRomanizationLanguage>.unmodifiable(languages);
    final current = state.asData?.value ?? await future;
    if (current.lyricsRomanizationLanguages.length == selected.length &&
        current.lyricsRomanizationLanguages.containsAll(selected)) {
      return;
    }
    state = AsyncData(current.copyWith(lyricsRomanizationLanguages: selected));
    final write = _lyricsRomanizationWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_lyricsRomanizationLanguagesKey, [
        for (final language in LyricsRomanizationLanguage.values)
          if (selected.contains(language)) language.code,
      ]);
    });
    _lyricsRomanizationWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> toggleLyricsRomanizationLanguage(
    LyricsRomanizationLanguage language,
  ) async {
    final current = state.asData?.value ?? await future;
    final selected = current.lyricsRomanizationLanguages.toSet();
    if (!selected.add(language) && selected.length > 1) {
      selected.remove(language);
    }
    await setLyricsRomanizationLanguages(selected);
  }

  Future<void> setRecommendationHistoryEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.recommendationHistoryEnabled == enabled) {
      return;
    }
    state = AsyncData(current.copyWith(recommendationHistoryEnabled: enabled));
    final write = _recommendationHistoryWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_recommendationHistoryEnabledKey, enabled);
    });
    _recommendationHistoryWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> clearRecommendationHistory() async {
    final player = ref.read(playerControllerProvider.notifier);
    final database = ref.read(databaseServiceProvider);
    final coordinator = ref.read(libraryOperationCoordinatorProvider);
    await coordinator.runWithGate(() async {
      await player.resetRecommendationHistoryTracking();
      await database.clearRecommendationHistory();
    });
    ref
      ..invalidate(historyProvider)
      // Drop the in-memory artist-release cache together with SQLite data.
      // A later qualifying listen creates a completely fresh engine.
      ..invalidate(personalizedHomeFeedSourceProvider)
      ..invalidate(homeRecommendationsProvider);
  }

  Future<void> setLocalMusicFilters(Set<LocalMusicFilter> filters) async {
    final selected = Set<LocalMusicFilter>.unmodifiable(filters);
    final current = state.asData?.value ?? await future;
    if (current.localMusicFilters.length == selected.length &&
        current.localMusicFilters.containsAll(selected)) {
      return;
    }
    state = AsyncData(current.copyWith(localMusicFilters: selected));
    final write = _localMusicFiltersWriteTail.catchError((_) {}).then((
      _,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_localMusicFiltersKey, [
        for (final filter in LocalMusicFilter.values)
          if (selected.contains(filter)) filter.code,
      ]);
    });
    _localMusicFiltersWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> toggleLocalMusicFilter(LocalMusicFilter filter) async {
    final current = state.asData?.value ?? await future;
    final selected = current.localMusicFilters.toSet();
    if (!selected.add(filter)) {
      selected.remove(filter);
    }
    await setLocalMusicFilters(selected);
  }

  Future<void> setCrossfadeEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.crossfadeEnabled == enabled) {
      return;
    }
    state = AsyncData(current.copyWith(crossfadeEnabled: enabled));
    final write = _crossfadeWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_crossfadeEnabledKey, enabled);
    });
    _crossfadeWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setCrossfadeDuration(Duration duration) async {
    if (!supportedCrossfadeDurations.contains(duration)) {
      throw ArgumentError.value(
        duration,
        'duration',
        'Crossfade must be a whole number of seconds from 1 through 15.',
      );
    }
    final current = state.asData?.value ?? await future;
    if (current.crossfadeDuration == duration) {
      return;
    }
    state = AsyncData(current.copyWith(crossfadeDuration: duration));
    final write = _crossfadeWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_crossfadeSecondsKey, duration.inSeconds);
    });
    _crossfadeWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setSkipSilenceEnabled(bool enabled) async {
    final current = state.asData?.value ?? await future;
    if (current.skipSilenceEnabled == enabled) {
      return;
    }
    state = AsyncData(current.copyWith(skipSilenceEnabled: enabled));
    final write = _skipSilenceWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_skipSilenceEnabledKey, enabled);
    });
    _skipSilenceWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setPlaybackSpeed(double speed) async {
    final normalized = clampPlaybackSpeed(speed);
    final current = state.asData?.value ?? await future;
    if ((current.playbackSpeed - normalized).abs() < 0.001) {
      return;
    }
    state = AsyncData(current.copyWith(playbackSpeed: normalized));
    final write = _playbackSpeedWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_playbackSpeedKey, normalized);
    });
    _playbackSpeedWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> _updateEqualizerSettings(
    EqualizerSettings Function(EqualizerSettings current) transform,
  ) async {
    final current = state.asData?.value ?? await future;
    final updated = transform(current.equalizer);
    if (updated == current.equalizer) {
      return;
    }
    state = AsyncData(current.copyWith(equalizer: updated));
    final serialized = updated.toJsonString();
    final write = _equalizerWriteTail.catchError((_) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_equalizerKey, serialized);
    });
    _equalizerWriteTail = write.catchError((_) {});
    await write;
  }

  Future<void> setEqualizerEnabled(bool enabled) =>
      _updateEqualizerSettings((current) => current.copyWith(enabled: enabled));

  Future<void> setEqualizerPreset(String presetId) =>
      _updateEqualizerSettings((current) {
        final preset = EqualizerSettings.presetById(presetId);
        if (preset == null) return current;
        return current.copyWith(
          enabled: true,
          presetId: preset.id,
          bandGainsDb: preset.gainsDb,
        );
      });

  Future<void> setEqualizerBandGain(int bandIndex, double gainDb) =>
      _updateEqualizerSettings((current) {
        if (bandIndex < 0 || bandIndex >= audioEqualizerBands.length) {
          return current;
        }
        final updatedBands = List<double>.of(current.bandGainsDb);
        updatedBands[bandIndex] = gainDb
            .clamp(audioEqualizerMinGainDb, audioEqualizerMaxGainDb)
            .toDouble();
        return current.copyWith(
          enabled: true,
          presetId: customAudioEqualizerPresetId,
          bandGainsDb: updatedBands,
        );
      });

  Future<void> setLoudnessEnhancerEnabled(bool enabled) =>
      _updateEqualizerSettings(
        (current) => current.copyWith(loudnessEnabled: enabled),
      );

  Future<void> setLoudnessEnhancerGain(double gainDb) =>
      _updateEqualizerSettings(
        (current) => current.copyWith(loudnessGainDb: gainDb),
      );

  Future<void> resetEqualizer() => _updateEqualizerSettings(
    (_) => EqualizerSettings.defaults,
  );

  Future<File> createBackupFile() async {
    final current = await future;
    final player = ref.read(playerControllerProvider.notifier);
    await player.suspendRecommendationHistoryTracking();
    try {
      return await ref
          .read(backupServiceProvider)
          .createBackupFile(mediaRoot: current.downloadDirectory);
    } finally {
      await player.resumeRecommendationHistoryTracking();
    }
  }

  Future<void> restoreBackupFile(String backupPath) async {
    final current = await future;
    final player = ref.read(playerControllerProvider.notifier);
    final database = ref.read(databaseServiceProvider);
    await player.suspendRecommendationHistoryTracking();
    database.advanceRecommendationGeneration();
    try {
      await ref
          .read(backupServiceProvider)
          .restoreBackupFile(
            backupPath: backupPath,
            mediaRoot: current.downloadDirectory,
          );
    } finally {
      // The restore operation advances the epoch while it still owns the
      // maintenance barrier. Advance it once more before rebuilding providers
      // so work from the previous source can never publish into the restored
      // database during the hand-off.
      database.advanceRecommendationGeneration();
      await player.resumeRecommendationHistoryTracking();
      ref
        ..invalidate(libraryTracksProvider)
        ..invalidate(historyProvider)
        ..invalidate(playlistsControllerProvider)
        ..invalidate(personalizedHomeFeedSourceProvider)
        ..invalidate(homeRecommendationsProvider);
    }
  }

  Future<String> _defaultDownloadDirectory() async {
    if (_platform == AppPlatformType.android) {
      final appRoot = await _androidAppDataRootDirectory();
      return p.join(appRoot.path, _mediaRootDirectoryName);
    }

    if (_platform == AppPlatformType.ios) {
      // NSDownloadsDirectory is not an application-owned writable location on
      // iOS. In particular, re-signed/sideloaded builds can receive a path such
      // as `<container>/Downloads` even though the sandbox only grants the app
      // access to its standard Documents/Library/tmp directories. Selecting
      // that value bricks Settings and every provider awaiting Settings before
      // the first download even starts. Documents is stable, private to the
      // current container, and is also the root expected by our iOS path-rebase
      // migration when the container UUID changes after an update or restore.
      final documents = await getApplicationDocumentsDirectory();
      return p.join(documents.path, _mediaRootDirectoryName);
    }

    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) {
        return p.join(downloads.path, _mediaRootDirectoryName);
      }
    } catch (_) {
      // Some platforms do not expose a downloads directory through path_provider.
    }
    final documents = await getApplicationDocumentsDirectory();
    return p.join(documents.path, _mediaRootDirectoryName);
  }

  Future<bool> _isAndroidWritableDownloadDirectory(String path) async {
    if (_platform != AppPlatformType.android || path.trim().isEmpty) {
      return path.trim().isNotEmpty;
    }

    final appRoot = await _androidAppDataRootDirectory();
    final normalizedBase = appRoot.absolute.path;
    final normalizedPath = Directory(path).absolute.path;
    return normalizedPath == normalizedBase ||
        normalizedPath.startsWith('$normalizedBase${Platform.pathSeparator}');
  }

  Future<bool> _isUnreachableIosMigrationJournal(
    DownloadDirectoryMigrationJournal journal,
  ) async {
    final roots = <String>{
      journal.sourceRoot,
      journal.targetRoot,
      journal.referenceSourceRoot,
    };
    for (final root in roots) {
      try {
        if (await FileSystemEntity.type(root, followLinks: false) !=
            FileSystemEntityType.notFound) {
          return false;
        }
      } on FileSystemException {
        // An old iOS container is outside the current sandbox and may report
        // either "not found" or a permission failure depending on OS version.
      }
    }
    return true;
  }

  Future<Directory> _androidAppDataRootDirectory() async {
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(documents.path);
    if (p.basename(directory.path) == 'app_flutter') {
      return directory.parent;
    }
    return directory;
  }

  String _migrateLegacyDownloadDirectory(
    String path, {
    required String defaultDirectory,
  }) {
    if (path.isEmpty) {
      return path;
    }

    final normalized = path;

    if (_platform == AppPlatformType.android &&
        p.basename(normalized) == _mediaRootDirectoryName &&
        p.basename(p.dirname(normalized)) == 'app_flutter') {
      final appRootCandidate = p.dirname(p.dirname(normalized));
      final defaultParent = p.dirname(defaultDirectory);
      if (appRootCandidate == defaultParent) {
        return defaultDirectory;
      }
      return p.join(appRootCandidate, _mediaRootDirectoryName);
    }

    return normalized;
  }

  bool _interfaceThemeSwitching = false;

  Future<void> setInterfaceTheme(AppInterfaceTheme target) async {
    if (_interfaceThemeSwitching) return;
    _interfaceThemeSwitching = true;
    try {
      final current = await future;
      if (current.interfaceTheme == target) return;
      final prefs = await SharedPreferences.getInstance();

      if (current.interfaceTheme.isOriginal && !target.isOriginal) {
        // Snapshot every user visual setting once before leaving Original so
        // returning to Original always restores their exact colors, theme,
        // shapes, player style, mini-player style, and seasonal effects.
        if (prefs.getString(_interfaceThemeOriginalSnapshotKey) == null) {
          final snapshot = <String, dynamic>{
            'themeMode': current.themeMode.code,
            'accent': current.accent.code,
            'appVisualTheme': current.appVisualTheme.code,
            'appShapeStyle': current.appShapeStyle.code,
            'surfaceBackgroundMode': current.surfaceBackgroundMode.code,
            'playerStyle': current.playerStyle.code,
            'playerFont': current.playerFont.code,
            'playerArtworkStyle': current.playerArtworkStyle.code,
            'animatedArtworkEnabled': current.animatedArtworkEnabled,
            'spotifyCanvasEnabled': current.spotifyCanvasEnabled,
            'appleAnimatedArtworkEnabled': current.appleAnimatedArtworkEnabled,
            'miniPlayerMode': current.miniPlayerMode.code,
            'miniPlayerBackgroundMode': current.miniPlayerBackgroundMode.code,
            'miniPlayerEffectStyle': current.miniPlayerEffectStyle.code,
            'seasonalEffectMode': current.seasonalEffectMode.code,
            'dynamicPlayerAccent': current.dynamicPlayerAccent,
          };
          await prefs.setString(
            _interfaceThemeOriginalSnapshotKey,
            jsonEncode(snapshot),
          );
        }
        await prefs.setString(_interfaceThemeKey, target.code);
        final latest = state.asData?.value ?? current;
        state = AsyncData(latest.copyWith(interfaceTheme: target));
        return;
      }

    if (target.isOriginal) {
      final rawSnapshot = prefs.getString(_interfaceThemeOriginalSnapshotKey);
      var restored = (state.asData?.value ?? current).copyWith(
        interfaceTheme: AppInterfaceTheme.original,
      );
      if (rawSnapshot != null && rawSnapshot.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawSnapshot);
          if (decoded is Map<String, dynamic>) {
            final themeMode = AppThemeMode.fromCode(
              decoded['themeMode'] as String?,
            );
            final accent = AppAccent.fromCode(decoded['accent'] as String?);
            final appVisualTheme = AppVisualTheme.fromCode(
              decoded['appVisualTheme'] as String?,
            );
            final appShapeStyle = AppShapeStyle.fromCode(
              decoded['appShapeStyle'] as String?,
            );
            final surfaceBackgroundMode = SurfaceBackgroundMode.fromCode(
              decoded['surfaceBackgroundMode'] as String?,
            );
            final playerStyle = PlayerStyle.fromCode(
              decoded['playerStyle'] as String?,
            );
            final playerFont = PlayerFont.fromCode(
              decoded['playerFont'] as String?,
            );
            final miniPlayerMode = MiniPlayerMode.fromCode(
              decoded['miniPlayerMode'] as String?,
              platform: defaultTargetPlatform,
            );
            final miniPlayerBackgroundMode = MiniPlayerBackgroundMode.fromCode(
              decoded['miniPlayerBackgroundMode'] as String?,
            );
            final miniPlayerEffectStyle = MiniPlayerEffectStyle.fromCode(
              decoded['miniPlayerEffectStyle'] as String?,
            );
            final seasonalEffectMode = SeasonalEffectMode.fromCode(
              decoded['seasonalEffectMode'] as String?,
            );
            final dynamicPlayerAccent =
                decoded['dynamicPlayerAccent'] as bool? ??
                restored.dynamicPlayerAccent;
            final playerArtworkStyle = PlayerArtworkStyle.fromCode(
              decoded['playerArtworkStyle'] as String?,
            );
            final animatedArtworkEnabled =
                decoded['animatedArtworkEnabled'] as bool? ??
                restored.animatedArtworkEnabled;
            final spotifyCanvasEnabled =
                decoded['spotifyCanvasEnabled'] as bool? ??
                restored.spotifyCanvasEnabled;
            final appleAnimatedArtworkEnabled =
                decoded['appleAnimatedArtworkEnabled'] as bool? ??
                restored.appleAnimatedArtworkEnabled;

            await prefs.setString(_themeModeKey, themeMode.code);
            await prefs.setString(_accentKey, accent.code);
            await prefs.setString(_appVisualThemeKey, appVisualTheme.code);
            await prefs.setString(_appShapeStyleKey, appShapeStyle.code);
            await prefs.setString(
              _surfaceBackgroundModeKey,
              surfaceBackgroundMode.code,
            );
            await prefs.setString(_playerStyleKey, playerStyle.code);
            await prefs.setString(_playerFontKey, playerFont.code);
            await prefs.setString(_miniPlayerModeKey, miniPlayerMode.code);
            await prefs.setString(
              _miniPlayerBackgroundModeKey,
              miniPlayerBackgroundMode.code,
            );
            await prefs.setString(
              _miniPlayerEffectStyleKey,
              miniPlayerEffectStyle.code,
            );
            await prefs.setString(
              _seasonalEffectModeKey,
              seasonalEffectMode.code,
            );
            await prefs.setBool(_dynamicPlayerAccentKey, dynamicPlayerAccent);
            await prefs.setString(
              _playerArtworkStyleKey,
              playerArtworkStyle.code,
            );
            await prefs.setBool(
              _animatedArtworkEnabledKey,
              animatedArtworkEnabled,
            );
            await prefs.setBool(_spotifyCanvasEnabledKey, spotifyCanvasEnabled);
            await prefs.setBool(
              _appleAnimatedArtworkEnabledKey,
              appleAnimatedArtworkEnabled,
            );

            restored = restored.copyWith(
              themeMode: themeMode,
              accent: accent,
              appVisualTheme: appVisualTheme,
              appShapeStyle: appShapeStyle,
              surfaceBackgroundMode: surfaceBackgroundMode,
              playerStyle: playerStyle,
              playerFont: playerFont,
              playerArtworkStyle: playerArtworkStyle,
              animatedArtworkEnabled: animatedArtworkEnabled,
              spotifyCanvasEnabled: spotifyCanvasEnabled,
              appleAnimatedArtworkEnabled: appleAnimatedArtworkEnabled,
              miniPlayerMode: miniPlayerMode,
              miniPlayerBackgroundMode: miniPlayerBackgroundMode,
              miniPlayerEffectStyle: miniPlayerEffectStyle,
              seasonalEffectMode: seasonalEffectMode,
              dynamicPlayerAccent: dynamicPlayerAccent,
              interfaceTheme: AppInterfaceTheme.original,
            );
          }
        } catch (error) {
          debugPrint('Could not restore interface theme snapshot: $error');
        }
        await prefs.remove(_interfaceThemeOriginalSnapshotKey);
      }
      await prefs.setString(_interfaceThemeKey, AppInterfaceTheme.original.code);
      state = AsyncData(restored);
      return;
    }

    // Switching directly between two cloned app skins: preserve the original
    // snapshot untouched so returning to Original later still restores it.
    await prefs.setString(_interfaceThemeKey, target.code);
    final latest = state.asData?.value ?? current;
    state = AsyncData(latest.copyWith(interfaceTheme: target));
    } finally {
      _interfaceThemeSwitching = false;
    }
  }

  Future<void> _ensureMediaDirectories(String rootPath) async {
    if (rootPath.trim().isEmpty) {
      return;
    }
    await Directory(p.join(rootPath, 'audio')).create(recursive: true);
    await Directory(p.join(rootPath, 'thumbnails')).create(recursive: true);
  }
}

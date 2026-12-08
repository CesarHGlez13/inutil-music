import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/constants/app_constants.dart';
import 'core/firebase/firebase_config.dart';
import 'core/platform/app_platform.dart';
import 'core/startup/app_startup_coordinator.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_builder.dart';
import 'core/widgets/liquid_glass_surface.dart';
import 'core/widgets/desktop_window_shortcuts.dart';
import 'features/music/presentation/pages/home_page.dart';
import 'features/music/presentation/providers/music_providers.dart';
import 'services/player/notification_artwork_service.dart';
import 'services/player/artwork_video_rendering.dart';
import 'services/media_session/audio_service_desktop_media_session.dart';
import 'core/firebase/firebase_auth_service.dart';
import 'core/firebase/firebase_playback_sync_service.dart';
import 'core/firebase/firebase_sync_providers.dart';
import 'core/firebase/inutil_auth_gate.dart';
import 'core/firebase/inutil_wrapped_service.dart';
import 'core/firebase/inutil_update_gate.dart';
import 'core/security/inutix_security_guard.dart';
import 'core/firebase/legacy_data_cleanup.dart';
import 'core/startup/inutil_settings_hydration_gate.dart';

void main() {
  launchInutilMusicApp();
}

typedef AppStartupScheduler = void Function(VoidCallback callback);

@visibleForTesting
Set<OptionalStartupService> startupServicesForPlatform({
  required AppPlatformType platform,
  bool? initializeAndroidServices,
}) {
  if (initializeAndroidServices != null) {
    return initializeAndroidServices
        ? const <OptionalStartupService>{
            OptionalStartupService.notificationArtwork,
            OptionalStartupService.audioService,
          }
        : const <OptionalStartupService>{};
  }
  return switch (platform) {
    AppPlatformType.android => const <OptionalStartupService>{
      OptionalStartupService.notificationArtwork,
      OptionalStartupService.audioService,
    },
    AppPlatformType.ios => const <OptionalStartupService>{
      OptionalStartupService.notificationArtwork,
      OptionalStartupService.audioService,
    },
    _ => const <OptionalStartupService>{},
  };
}

void _scheduleStartupAfterFirstFrame(VoidCallback callback) {
  WidgetsBinding.instance.addPostFrameCallback((_) => callback());
}

/// Sondea el relay propio del S7 (`--dart-define=FB_RELAY_HOST`) y decide con
/// qué endpoint arranca la app, sin castigar a nadie por estar fuera de la LAN
/// de Cesar:
///
/// * Si el build no trae host horneado, no hace nada y todo va a Firebase
///   real (el default de producción, intacto).
/// * Si hay host y la IP responde, [FirebaseConfig] empieza a redirigir
///   Firestore y Storage al relay, que es lo que ahorra la cuota de
///   `RESOURCE_EXHAUSTED` que frenaba la app.
/// * Si la IP no responde —el caso medido de un usuario fuera de la LAN—
///   [FirebaseConfig] se queda con Google y la app funciona igual que antes
///   del relay.
///
/// Se cachea el resultado (`inutil_relay_reachable_v1`) sólo como telemetría:
/// cada arranque vuelve a sondear, así que llevar el laptop de la casa a otra
/// red se autodetecta sin reinstalar ni reconfigurar nada.
Future<void> _probeRelayReachabilityAndCache() async {
  if (FirebaseConfig.relayHost.trim().isEmpty) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getBool(FirebaseConfig.relayReachabilityCacheKey);
    final reachable = await FirebaseConfig.probeRelayReachability();
    if (reachable) {
      debugPrint(
        'Relay del S7 alcanzable: lecturas por él '
        '(cacheaba ${cached == null ? "nada" : "$cached"}).',
      );
    } else {
      debugPrint(
        'Relay del S7 sin respuesta: lecturas directo a Google '
        '(cacheaba ${cached == null ? "nada" : "$cached"}).',
      );
      // Caso medido el 2026-11-20: el S7 se está reiniciando (o el WiFi) y la
      // app abrió primero. Este equipo SÍ vivió en la LAN del relay, así que
      // pedimos que se re-sondee en segundo plano; si no, las lecturas se
      // quedarían en Google todo el resto de la sesión pagando cuota.
      if (cached == true) FirebaseConfig.noteRelayRecoveryWanted();
    }
    if (cached != reachable) {
      await prefs.setBool(FirebaseConfig.relayReachabilityCacheKey, reachable);
    }
  } catch (error) {
    debugPrint('Sonda de relay falló (se asume Google): $error');
    FirebaseConfig.markRelayUnreachable();
  }
}

/// Arranca la sesión de licencia y la sincronización LAN sin propagar sus
/// fallos al montaje de la interfaz: si faltan los plugins nativos (pruebas
/// de widget) o no hay red, la app queda simplemente "sin sesión" hasta que
/// el usuario vuelva a iniciarla, en lugar de abortar el arranque.
Future<void> _startLicenceServices() async {
  try {
    InutixSecurityGuard.instance.startWatchdog();
  } catch (error) {
    debugPrint('InutixSecurityGuard.startWatchdog falló: $error');
  }
  try {
    await InutilAuthService.instance.initialize();
  } catch (error) {
    debugPrint('InutilAuthService.initialize falló: $error');
  }
  try {
    InutilPlaybackSyncService.instance.startSync();
  } catch (error) {
    debugPrint('InutilPlaybackSyncService.startSync falló: $error');
  }
}

@visibleForTesting
AppStartupCoordinator launchInutilMusicApp({
  bool? initializeAndroidServices,
  OptionalStartupOperation? initializeNotificationArtwork,
  OptionalStartupOperation? initializeAudioService,
  void Function(Widget application)? runApplication,
  AppStartupScheduler? scheduleStartup,
}) {
  WidgetsFlutterBinding.ensureInitialized();
  configureArtworkVideoRendering();
  // La sonda se lanza antes que los servicios que hacen peticiones, para que
  // el endpoint elegido esté decidido en las primeras lecturas. No se espera:
  // un usuario fuera de la LAN paga ~1.2 s de sondeo en paralelo, nunca un
  // arranque bloqueado.
  unawaited(_probeRelayReachabilityAndCache());
  unawaited(_startLicenceServices());
  // Keep artwork thumbnails cached cleanly across Home, Search, Library, and
  // Local tabs without hitting Flutter's default 100 MiB / 1,000-entry limit.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 240;
  imageCache.maximumSizeBytes = 64 * 1024 * 1024;
  // Begin compiling the optional Impeller lens before Liquid Glass surfaces
  // mount. Unsupported desktop renderers keep the portable fallback.
  unawaited(LiquidGlassSurface.warmUp());
  final startupServices = startupServicesForPlatform(
    platform: AppPlatform.current,
    initializeAndroidServices: initializeAndroidServices,
  );
  final startup = AppStartupCoordinator(
    operations: <OptionalStartupService, OptionalStartupOperation>{
      if (startupServices.contains(OptionalStartupService.notificationArtwork))
        OptionalStartupService.notificationArtwork:
            initializeNotificationArtwork ??
            NotificationArtworkService.instance.initialize,
      if (startupServices.contains(OptionalStartupService.audioService))
        OptionalStartupService.audioService:
            initializeAudioService ??
            AudioServiceDesktopMediaSession.ensureInitialized,
    },
  );

  // The UI is intentionally mounted before optional mobile integrations are
  // attempted. Transient failures retry in the background with a bounded
  // backoff, without trapping the user on a blank launch screen.
  (runApplication ?? runApp)(
    const ProviderScope(
      child: _LocalArtworkMaintenance(
        child: InutilMusicApp(checkForUpdatesOnStartup: false),
      ),
    ),
  );
  (scheduleStartup ?? _scheduleStartupAfterFirstFrame)(() {
    unawaited(startup.initialize());
  });
  return startup;
}

/// Runs non-blocking library maintenance only for the production app shell.
/// Widget tests that mount [InutilMusicApp] directly remain deterministic.
class _LocalArtworkMaintenance extends ConsumerStatefulWidget {
  const _LocalArtworkMaintenance({required this.child});

  final Widget child;

  @override
  ConsumerState<_LocalArtworkMaintenance> createState() =>
      _LocalArtworkMaintenanceState();
}

class _LocalArtworkMaintenanceState
    extends ConsumerState<_LocalArtworkMaintenance>
    with WidgetsBindingObserver {
  static const _resumeRepairCooldown = Duration(seconds: 30);

  Future<void>? _repairInFlight;
  DateTime? _lastRepairStartedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _requestArtworkRepair(force: true);
      }
    });
    // El mando remoto (Spotify Connect) necesita que el proveedor de
    // sincronización esté vivo desde el arranque: su constructor registra el
    // callback que ejecuta los comandos que llegan por LAN y escucha al
    // reproductor local. Si se construía perezosamente al abrir el panel, la
    // app aceptaba los comandos pero no los ejecutaba nunca.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(inutilPlaybackSyncProvider);
      }
    });
    // Respaldo en la nube: restaura playlists/biblioteca/ajustes si esta
    // instalación está vacía (desinstalaste o borraste datos) y mantiene el
    // auto-respaldo periódico mientras la app vive.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_postStartupFirstFrame());
      }
    });
  }

  /// Primer plano del arranque en frío. La limpieza de datos de la versión
  /// anterior corre PRIMERO —con la sesión ya restaurada— para que el cubo del
  /// Wrapped que se lee sea el de esta cuenta, y recién después se cuenta la
  /// apertura y arranca el respaldo, que es justo el camino por el que el cubo
  /// compartido de un teléfono viajaba de una cuenta a otra. Sin sesión todavía,
  /// `runOnce` no hace nada y la limpieza corre al iniciar sesión.
  Future<void> _postStartupFirstFrame() async {
    await InutilLegacyDataCleanup.instance.runOnce();
    if (!mounted) return;
    // Arranque en frío: es la primera apertura del día y el momento que ya
    // existe para contarla. El store lo marca sucio y el flush diferido de
    // siempre lo baja a disco; no hay timers nuevos.
    InutilWrappedService.instance.recordAppOpen();
    final backup = ref.read(inutilCloudBackupProvider);
    backup.startAutoSync();
    unawaited(_restoreCloudBackupAndRefresh());
  }

  Future<void> _restoreCloudBackupAndRefresh() async {
    final backup = ref.read(inutilCloudBackupProvider);
    await backup.pullAndRestoreIfEmpty();
    if (!mounted) return;
    if (backup.lastRestoreHadChanges) {
      ref
        ..invalidate(libraryTracksProvider)
        ..invalidate(playlistsControllerProvider)
        ..invalidate(catalogPlaylistsProvider)
        ..invalidate(catalogPlaylistProvider)
        ..invalidate(favoriteTrackIdsProvider)
        ..invalidate(historyProvider);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      // Revalida integridad nativa y licencia (vigencia, teléfono único) al
      // volver a primer plano e intenta restaurar respaldo en la nube.
      unawaited(InutixSecurityGuard.instance.onAppResumed());
      unawaited(InutilAuthService.instance.onAppResumed());
      unawaited(_restoreCloudBackupAndRefresh());
      // Volver a primer plano cuenta como una apertura de la app: es el número
      // `musicOpens` del reporte diario, y el contador ya está armado porque el
      // bloque de `paused`/`detached` lo preparó al salir.
      InutilWrappedService.instance.recordAppOpen();
      // A legacy download may have started while offline or before artwork
      // persistence existed. Resuming gives the cache/network repair another
      // chance without touching its already downloaded audio.
      _requestArtworkRepair();
    } else if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) &&
        mounted) {
      // Al salir de la app se fuerza el respaldo pendiente: es el momento
      // crítico antes de que el usuario desinstale o borre datos. El mismo
      // camino lleva el reporte diario de telemetría al relay (una escritura al
      // día), y el contador de aperturas se arma para que la próxima visita en
      // primer plano cuente como apertura nueva.
      InutilWrappedService.instance.noteAppBackgrounded();
      unawaited(ref.read(inutilCloudBackupProvider).pushNow());
    }
  }

  void _requestArtworkRepair({bool force = false}) {
    if (_repairInFlight != null) {
      return;
    }
    final now = DateTime.now();
    final previousStart = _lastRepairStartedAt;
    if (!force &&
        previousStart != null &&
        now.difference(previousStart) < _resumeRepairCooldown) {
      return;
    }
    _lastRepairStartedAt = now;
    late final Future<void> repair;
    repair = _repairStoredArtwork().whenComplete(() {
      if (identical(_repairInFlight, repair)) {
        _repairInFlight = null;
      }
    });
    _repairInFlight = repair;
    unawaited(repair);
  }

  Future<void> _repairStoredArtwork() async {
    try {
      // Android may first rewrite managed-media paths during reconciliation.
      // Repair only after those paths are stable.
      await ref.read(localLibraryReconciliationProvider.future);
      final tracks = await ref.read(libraryRepositoryProvider).getLocalTracks();
      await ref
          .read(localTrackDownloadHelperProvider)
          .repairStoredArtwork(tracks);
    } catch (error, stackTrace) {
      debugPrint('Stored artwork repair failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Reacciona inmediatamente cuando la sesión se carga de forma asíncrona en
    // el arranque O cuando el usuario inicia sesión tras reinstalar la app. Sin
    // este listener, initState() encontraba canSync == false antes del login y
    // nunca restauraba playlists hasta un futuro resumed.
    ref.listen<({String? uid, bool canSync})>(
      inutilAuthProvider.select(
        (auth) => (
          uid: auth.currentUser?.uid,
          canSync:
              auth.currentUser?.idToken.isNotEmpty == true &&
              auth.isAccessAllowed,
        ),
      ),
      (previous, next) {
        final backup = ref.read(inutilCloudBackupProvider);
        if (next.uid == null) {
          backup.stopAutoSync();
          backup.resetSessionState();
          return;
        }
        final userChanged = previous?.uid != next.uid;
        if (userChanged) {
          backup.resetSessionState();
        }
        if (next.canSync && (previous?.canSync != true || userChanged)) {
          backup.startAutoSync();
          unawaited(_restoreCloudBackupAndRefresh());
        }
      },
    );
    return widget.child;
  }
}

class InutilMusicApp extends ConsumerWidget {
  /// [enforceLicenseGates] aplica la barrera de licencia y el kill switch de
  /// OTA sobre la pantalla de inicio. Las pruebas de widget lo desactivan
  /// porque nunca inicializan Firebase y montan el shell directamente; en
  /// producción ([launchInutilMusicApp]) siempre se aplica.
  const InutilMusicApp({
    this.checkForUpdatesOnStartup = false,
    this.enforceLicenseGates = true,
    super.key,
  });

  final bool checkForUpdatesOnStartup;
  final bool enforceLicenseGates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(desktopMediaSessionProvider);
    ref.watch(homeScreenWidgetSyncProvider);
    // Keep the per-track lyrics offset synchronized even while its route is
    // closed, without rebuilding the app when the offset itself changes.
    ref.watch(lyricsOffsetControllerProvider.select((_) => null));
    final appearance = ref.watch(
      settingsControllerProvider.select((settings) {
        final value = settings.value;
        return (
          language: value?.language ?? AppLanguage.spanish,
          accent: value?.accent ?? AppAccent.white,
          appVisualTheme:
              value?.appVisualTheme ?? AppVisualTheme.carbonNeutral,
          appShapeStyle: value?.appShapeStyle ?? AppShapeStyle.organic,
          surfaceBackgroundMode:
              value?.surfaceBackgroundMode ?? SurfaceBackgroundMode.accent,
          playerFont: value?.playerFont ?? defaultPlayerFont,
          themeMode: value?.themeMode.materialMode ?? ThemeMode.system,
          themePreset: value?.themePreset,
        );
      }),
    );
    final language = appearance.language;
    final accent = appearance.accent;
    final appVisualTheme = appearance.appVisualTheme;
    final appShapeStyle = appearance.appShapeStyle;
    final surfaceBackgroundMode = appearance.surfaceBackgroundMode;
    final playerFont = appearance.playerFont;
    final themeMode = appearance.themeMode;
    final themePreset = appearance.themePreset;
    final isDesktop = AppPlatform.isDesktop;
    final iconButtonSize = isDesktop ? 52.0 : 48.0;
    final textButtonHeight = isDesktop ? 52.0 : 48.0;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: AppConstants.appName,
      scrollBehavior: const _InutixAppScrollBehavior(),
      locale: Locale(language.code),
      supportedLocales: const [
        Locale('es'),
        Locale('en'),
        Locale('pt'),
        Locale('fr'),
        Locale('ko'),
        Locale('zh'),
        Locale('ja'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      themeMode: themeMode,
      // Smooth, flicker-free re-skin when the user picks another whole-app
      // theme preset: MaterialApp cross-fades between ThemeData instances.
      themeAnimationDuration: const Duration(milliseconds: 280),
      themeAnimationCurve: Curves.easeOutCubic,
      theme: themePreset == null
          ? _buildLightTheme(
              accent: accent,
              appVisualTheme: appVisualTheme,
              appShapeStyle: appShapeStyle,
              surfaceBackgroundMode: surfaceBackgroundMode,
              playerFont: playerFont,
              isDesktop: isDesktop,
              iconButtonSize: iconButtonSize,
              textButtonHeight: textButtonHeight,
            )
          : applyThemePreset(
              _buildLightTheme(
                accent: accent,
                appVisualTheme: appVisualTheme,
                appShapeStyle: appShapeStyle,
                surfaceBackgroundMode: surfaceBackgroundMode,
                playerFont: playerFont,
                isDesktop: isDesktop,
                iconButtonSize: iconButtonSize,
                textButtonHeight: textButtonHeight,
              ),
              themePreset,
            ),
      darkTheme: themePreset == null
          ? _buildDarkTheme(
              accent: accent,
              appVisualTheme: appVisualTheme,
              appShapeStyle: appShapeStyle,
              surfaceBackgroundMode: surfaceBackgroundMode,
              playerFont: playerFont,
              isDesktop: isDesktop,
              iconButtonSize: iconButtonSize,
              textButtonHeight: textButtonHeight,
            )
          : applyThemePreset(
              _buildDarkTheme(
                accent: accent,
                appVisualTheme: appVisualTheme,
                appShapeStyle: appShapeStyle,
                surfaceBackgroundMode: surfaceBackgroundMode,
                playerFont: playerFont,
                isDesktop: isDesktop,
                iconButtonSize: iconButtonSize,
                textButtonHeight: textButtonHeight,
              ),
              themePreset,
            ),
      builder: (context, child) => DesktopWindowShortcuts(
        child: ScrollNotificationObserver(
          child: themePreset == null
              ? (child ?? const SizedBox.shrink())
              : PresetAtmosphereOverlay(
                  preset: themePreset,
                  child: child ?? const SizedBox.shrink(),
                ),
        ),
      ),
      // El kill switch de OTA envuelve la barrera de autenticación: una
      // versión deshabilitada queda inservible incluso antes de iniciar
      // sesión (el manifiesto se puede leer sin token). Las pruebas de
      // widget montan el shell con las barreras apagadas porque nunca
      // inicializan Firebase.
      home: () {
        final home = HomePage(
          checkForUpdatesOnStartup: checkForUpdatesOnStartup,
          enableFirstRunExperience: enforceLicenseGates,
        );
        // `settingsControllerProvider` hace I/O real de plataforma, así que el
        // primer frame siempre lo encuentra sin resolver y `HomePage` cae a sus
        // defaults (reproductor "Inutix Music" clásico, artwork square, Canvas
        // apagado). Ver esos defaults y luego lo que el usuario eligió es el
        // salto de "primero sale la interfaz vieja y luego la correcta": el
        // lienzo de hidratación pinta el esqueleto esos frames iniciales y
        // entrega el shell ya con las preferencias reales.
        final hydrated = InutilSettingsHydrationGate(child: home);
        if (!enforceLicenseGates) return hydrated;
        return InutilUpdateGate(child: InutilAuthGate(child: hydrated));
      }(),
    );
  }
}

ThemeData _buildDarkTheme({
  required AppAccent accent,
  required AppVisualTheme appVisualTheme,
  required AppShapeStyle appShapeStyle,
  required SurfaceBackgroundMode surfaceBackgroundMode,
  required PlayerFont playerFont,
  required bool isDesktop,
  required double iconButtonSize,
  required double textButtonHeight,
}) {
  final effectivePrimary = accent == AppAccent.white
      ? appVisualTheme.primaryAccent
      : accent.seedColor;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: effectivePrimary,
        brightness: Brightness.dark,
      ).copyWith(
        surface: appVisualTheme.surfaceDark,
        surfaceContainerLowest: appVisualTheme.scaffoldDark,
        surfaceContainerLow: appVisualTheme.surfaceDark,
        surfaceContainer: appVisualTheme.surfaceElevatedDark,
        surfaceContainerHighest: appVisualTheme.surfaceElevatedDark,
        primary: effectivePrimary,
        primaryContainer: accent.darkColor,
        secondary: accent.darkColor,
        tertiary: effectivePrimary,
        onSurface: const Color(0xFFF5F5F7),
        onSurfaceVariant: const Color(0xFFA7A7B3),
        outlineVariant: const Color(0xFF2C2C32),
      );
  final menuIcon = Color.alphaBlend(
    effectivePrimary.withValues(alpha: 0.62),
    AppColors.menuForeground,
  );
  final menuForeground = Color.alphaBlend(
    effectivePrimary.withValues(alpha: 0.04),
    Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily:
        playerFont.fontFamily ?? (AppPlatform.isLinux ? 'Roboto' : null),
    fontFamilyFallback: AppPlatform.isLinux && playerFont == PlayerFont.current
        ? const []
        : null,
    brightness: Brightness.dark,
    colorScheme: scheme,
    extensions: [
      AppAccentTheme.fromAccent(accent),
      AppSurfaceTheme(backgroundMode: surfaceBackgroundMode),
      AppVisualThemeData(theme: appVisualTheme),
      AppShapeTheme(style: appShapeStyle),
    ],
    scaffoldBackgroundColor: appVisualTheme.scaffoldDark,
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: appVisualTheme.scaffoldDark,
      indicatorColor: effectivePrimary.withValues(alpha: 0.18),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: appVisualTheme.scaffoldDark,
      indicatorColor: effectivePrimary.withValues(alpha: 0.18),
    ),
    cardTheme: CardThemeData(
      color: appVisualTheme.surfaceDark,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(appShapeStyle.cardRadius),
        side: BorderSide(
          color: Colors.white.withValues(alpha: 0.06),
        ),
      ),
    ),
    segmentedButtonTheme: _segmentedButtonTheme(accent, scheme),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.dialogSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      barrierColor: AppColors.dialogBarrierForTheme(
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      shadowColor: const Color(0xB8000000),
      elevation: 18,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: AppColors.dialogBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.menuBackgroundForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0xB3000000),
      elevation: 14,
      textStyle: TextStyle(color: menuForeground, fontWeight: FontWeight.w600),
      iconColor: menuIcon,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: AppColors.menuBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
    ),
    iconButtonTheme: _iconButtonTheme(iconButtonSize),
    filledButtonTheme: _filledButtonTheme(isDesktop, textButtonHeight),
    textButtonTheme: _textButtonTheme(isDesktop, textButtonHeight),
  );
}

ThemeData _buildLightTheme({
  required AppAccent accent,
  required AppVisualTheme appVisualTheme,
  required AppShapeStyle appShapeStyle,
  required SurfaceBackgroundMode surfaceBackgroundMode,
  required PlayerFont playerFont,
  required bool isDesktop,
  required double iconButtonSize,
  required double textButtonHeight,
}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent.seedColor,
        brightness: Brightness.light,
      ).copyWith(
        primary: accent.darkColor,
        primaryContainer: accent.seedColor.withValues(alpha: 0.18),
        secondary: accent.darkColor,
        tertiary: accent.seedColor,
      );
  final menuForeground = Color.alphaBlend(
    accent.darkColor.withValues(alpha: 0.12),
    scheme.onSurface,
  );
  final menuIcon = Color.alphaBlend(
    accent.darkColor.withValues(alpha: 0.72),
    scheme.onSurface,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily:
        playerFont.fontFamily ?? (AppPlatform.isLinux ? 'Roboto' : null),
    fontFamilyFallback: AppPlatform.isLinux && playerFont == PlayerFont.current
        ? const []
        : null,
    brightness: Brightness.light,
    colorScheme: scheme,
    extensions: [
      AppAccentTheme.fromAccent(accent),
      AppSurfaceTheme(backgroundMode: surfaceBackgroundMode),
      AppVisualThemeData(theme: appVisualTheme),
      AppShapeTheme(style: appShapeStyle),
    ],
    scaffoldBackgroundColor: const Color(0xFFF5F8F6),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.white,
      indicatorColor: accent.seedColor.withValues(alpha: 0.21),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: accent.seedColor.withValues(alpha: 0.21),
    ),
    cardTheme: CardThemeData(
      color: Color.alphaBlend(
        accent.seedColor.withValues(alpha: 0.055),
        scheme.surface,
      ).withValues(alpha: 0.72),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: Color.alphaBlend(
            accent.seedColor.withValues(alpha: 0.18),
            scheme.outlineVariant,
          ).withValues(alpha: 0.78),
        ),
      ),
    ),
    segmentedButtonTheme: _segmentedButtonTheme(accent, scheme),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.dialogSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      barrierColor: AppColors.dialogBarrierForTheme(
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      shadowColor: const Color(0x40000000),
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: AppColors.dialogBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AppColors.menuBackgroundForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      surfaceTintColor: Colors.transparent,
      shadowColor: const Color(0x40000000),
      elevation: 8,
      textStyle: TextStyle(color: menuForeground, fontWeight: FontWeight.w600),
      iconColor: menuIcon,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: AppColors.menuBorderForTheme(
            accent,
            scheme,
            backgroundMode: surfaceBackgroundMode,
          ),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputSurfaceForTheme(
        accent,
        scheme,
        backgroundMode: surfaceBackgroundMode,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
    ),
    iconButtonTheme: _iconButtonTheme(iconButtonSize),
    filledButtonTheme: _filledButtonTheme(isDesktop, textButtonHeight),
    textButtonTheme: _textButtonTheme(isDesktop, textButtonHeight),
  );
}

IconButtonThemeData _iconButtonTheme(double size) {
  return IconButtonThemeData(
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.square(size)),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
    ),
  );
}

FilledButtonThemeData _filledButtonTheme(bool isDesktop, double height) {
  return FilledButtonThemeData(
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, height)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 16),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
  );
}

TextButtonThemeData _textButtonTheme(bool isDesktop, double height) {
  return TextButtonThemeData(
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, height)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: isDesktop ? 18 : 14),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
  );
}

SegmentedButtonThemeData _segmentedButtonTheme(
  AppAccent accent,
  ColorScheme scheme,
) {
  final selectedBorder = scheme.brightness == Brightness.dark
      ? accent.seedColor
      : accent.darkColor;
  return SegmentedButtonThemeData(
    style: ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (!states.contains(WidgetState.selected)) {
          return null;
        }
        return accent.seedColor.withValues(alpha: 0.22);
      }),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (!states.contains(WidgetState.selected)) {
          return null;
        }
        return BorderSide(
          color: selectedBorder.withValues(alpha: 0.66),
          width: 1.2,
        );
      }),
    ),
  );
}

/// Enables click-and-drag scrolling with a mouse or trackpad across the entire
/// desktop app (vertical lists, Home, Library, Search, Lyrics, horizontal
/// shelves) so laptop users can navigate smoothly without a scroll wheel.
class _InutixAppScrollBehavior extends MaterialScrollBehavior {
  const _InutixAppScrollBehavior();

  static const Set<PointerDeviceKind> _desktopDragDevices = {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.unknown,
  };

  @override
  Set<PointerDeviceKind> get dragDevices => _desktopDragDevices;
}

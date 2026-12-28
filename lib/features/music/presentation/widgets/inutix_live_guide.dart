import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import 'tour_motion_primitives.dart';

/// Secciones reales de la app que el recorrido interactivo puede navegar en vivo.
enum InutixGuideSection { home, search, local, library, settings, player }

/// Anclas (`GlobalKey` y objetivos dinámicos) montadas sobre widgets reales de
/// `HomePage` y `PlayerPanel` para que el foco luminoso (*spotlight*) persiga
/// los botones auténticos de la interfaz.
class InutixGuideAnchors {
  InutixGuideAnchors._();

  static const String playerShareMomentId = 'player-share-moment';
  static const String playerMenuId = 'player-menu';

  static final GlobalKey voiceSearchButton = GlobalKey(
    debugLabel: 'guide-voice-search',
  );
  static final GlobalKey connectButton = GlobalKey(debugLabel: 'guide-connect');
  static final GlobalKey accountButton = GlobalKey(debugLabel: 'guide-account');
  static final GlobalKey timeMachineChip = GlobalKey(
    debugLabel: 'guide-time-machine',
  );
  static final GlobalKey echoMemoryChip = GlobalKey(
    debugLabel: 'guide-echo-memory',
  );
  static final GlobalKey algorithmChip = GlobalKey(
    debugLabel: 'guide-algorithm',
  );
  static final GlobalKey listeningRoomsChip = GlobalKey(
    debugLabel: 'guide-listening-rooms',
  );
  static final GlobalKey miniPlayer = GlobalKey(
    debugLabel: 'guide-mini-player',
  );
  static final GlobalKey bottomNav = GlobalKey(debugLabel: 'guide-bottom-nav');
  static final GlobalKey sideNav = GlobalKey(debugLabel: 'guide-side-nav');

  static final Map<String, List<BuildContext>> _dynamicTargets =
      <String, List<BuildContext>>{};

  static void registerTarget(String id, BuildContext context) {
    final list = _dynamicTargets.putIfAbsent(id, () => <BuildContext>[]);
    list.remove(context);
    list.add(context);
  }

  static void unregisterTarget(String id, BuildContext context) {
    final list = _dynamicTargets[id];
    if (list == null) return;
    list.remove(context);
    if (list.isEmpty) {
      _dynamicTargets.remove(id);
    }
  }

  static List<BuildContext> targetsFor(String id) {
    final list = _dynamicTargets[id];
    if (list == null || list.isEmpty) return const <BuildContext>[];
    list.removeWhere((ctx) => !ctx.mounted);
    if (list.isEmpty) {
      _dynamicTargets.remove(id);
      return const <BuildContext>[];
    }
    return List<BuildContext>.unmodifiable(list.reversed);
  }

  static void pruneUnmountedTargets() {
    _dynamicTargets.removeWhere((_, list) {
      list.removeWhere((ctx) => !ctx.mounted);
      return list.isEmpty;
    });
  }

  @visibleForTesting
  static void clearDynamicTargetsForTesting() {
    _dynamicTargets.clear();
  }
}

/// Registra un widget real como objetivo de foco sin riesgo de colisiones de
/// `GlobalKey` cuando coexisten transiciones (`AnimatedSwitcher`, desktop/móvil).
class InutixGuideAnchorTarget extends StatefulWidget {
  const InutixGuideAnchorTarget({
    super.key,
    required this.id,
    required this.child,
  });

  final String id;
  final Widget child;

  @override
  State<InutixGuideAnchorTarget> createState() =>
      _InutixGuideAnchorTargetState();
}

class _InutixGuideAnchorTargetState extends State<InutixGuideAnchorTarget> {
  @override
  void initState() {
    super.initState();
    InutixGuideAnchors.registerTarget(widget.id, context);
  }

  @override
  void didUpdateWidget(covariant InutixGuideAnchorTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      InutixGuideAnchors.unregisterTarget(oldWidget.id, context);
      InutixGuideAnchors.registerTarget(widget.id, context);
    }
  }

  @override
  void dispose() {
    InutixGuideAnchors.unregisterTarget(widget.id, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Consejo contextual en tiempo real que aparece una sola vez al descubrir una
/// sección avanzada durante el uso cotidiano de la app.
@immutable
class InutixContextualTip {
  const InutixContextualTip({
    required this.id,
    required this.section,
    required this.icon,
    required this.accent,
    required this.title,
    required this.body,
    this.badge = 'TIP EN VIVO',
  });

  final String id;
  final InutixGuideSection section;
  final IconData icon;
  final Color accent;
  final String title;
  final String body;
  final String badge;
}

/// Controlador singleton que coordina:
/// 1. El **Recorrido Interactivo Cinemático en Vivo** (spotlight real sobre la app).
/// 2. Los **Consejos Contextuales en Tiempo Real** mientras el usuario explora.
class InutixLiveGuideController extends ChangeNotifier {
  InutixLiveGuideController._();
  static final InutixLiveGuideController instance =
      InutixLiveGuideController._();

  static const String tourCompletedPrefsKey = 'inutil_onboarding_completed_v1';
  static const String liveTourVersionPrefsKey =
      'inutix_live_spotlight_tour_v2_done';
  static const String tipsEnabledPrefsKey = 'inutix_live_tips_enabled_v1';
  static const String _tipPrefix = 'inutix_live_tip_seen_';

  /// Catálogo de micro-consejos contextuales en tiempo real.
  static const List<InutixContextualTip> contextualTips = <InutixContextualTip>[
    InutixContextualTip(
      id: 'search_swipe_queue',
      section: InutixGuideSection.search,
      icon: Icons.swipe_right_rounded,
      accent: Color(0xFFE8E8EA),
      title: 'Gesto rápido en resultados',
      body:
          'Desliza cualquier canción hacia la derecha para ponerla «A continuación» sin cortar lo que está sonando.',
    ),
    InutixContextualTip(
      id: 'local_offline_hifi',
      section: InutixGuideSection.local,
      icon: Icons.offline_bolt_rounded,
      accent: Color(0xFF8FB8A6),
      title: 'Tu bóveda sin internet',
      body:
          'Tus descargas permanentes viven aquí intactas, separadas del Caché Inteligente que acelera tus portadas y Canvas en Wi-Fi.',
    ),
    InutixContextualTip(
      id: 'library_cloud_import',
      section: InutixGuideSection.library,
      icon: Icons.cloud_done_rounded,
      accent: Color(0xFFC8A97E),
      title: 'Playlists y foto respaldadas en la nube',
      body:
          'Importa listas por enlace o CSV en segundos. Tus playlists, favoritos y foto de perfil se respaldan automáticamente en tu cuenta Inutix.',
    ),
    InutixContextualTip(
      id: 'player_share_moment',
      section: InutixGuideSection.player,
      icon: Icons.movie_creation_rounded,
      accent: Color(0xFFD6A0A6),
      badge: 'STUDIO',
      title: 'Compartir momento en 1080p 60 fps',
      body:
          'Toca Compartir o el menú ⋯ → «Compartir momento» para exportar un video de 5–30 s con letras karaoke, Canvas o tu Echo Memory.',
    ),
  ];

  void Function(InutixGuideSection section)? _sectionNavigator;
  InutixGuideSection Function()? _currentSectionReader;
  VoidCallback? _scrollHomeToTop;
  OverlayEntry? _activeOverlay;
  Completer<void>? _activeTourCompleter;

  bool _tourActive = false;
  bool get isTourActive => _tourActive;

  bool get isAttached => _sectionNavigator != null;

  InutixContextualTip? _activeTip;
  InutixContextualTip? get activeTip => _tourActive ? null : _activeTip;

  bool _tipsEnabled = true;
  bool get tipsEnabled => _tipsEnabled;

  final Set<String> _seenTipIds = <String>{};
  bool _prefsLoaded = false;

  /// Registra el host real (`HomePage`) para permitir navegación y scroll en vivo.
  void attachHost({
    required void Function(InutixGuideSection section) onSelectSection,
    required InutixGuideSection Function() readCurrentSection,
    VoidCallback? onScrollHomeToTop,
  }) {
    _sectionNavigator = onSelectSection;
    _currentSectionReader = readCurrentSection;
    _scrollHomeToTop = onScrollHomeToTop;
    unawaited(_ensurePrefsLoaded());
  }

  void detachHost(void Function(InutixGuideSection section) onSelectSection) {
    if (_sectionNavigator == onSelectSection) {
      _sectionNavigator = null;
      _currentSectionReader = null;
      _scrollHomeToTop = null;
      _removeOverlay();
      InutixGuideAnchors.pruneUnmountedTargets();
    }
  }

  Future<void> _ensurePrefsLoaded() async {
    if (_prefsLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _tipsEnabled = prefs.getBool(tipsEnabledPrefsKey) ?? true;
      for (final tip in contextualTips) {
        if (prefs.getBool('$_tipPrefix${tip.id}') == true) {
          _seenTipIds.add(tip.id);
        }
      }
      _prefsLoaded = true;
    } catch (_) {
      _prefsLoaded = true;
    }
  }

  /// Indica si conviene iniciar el recorrido interactivo en el primer arranque.
  Future<bool> shouldAutoLaunchTour() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(tourCompletedPrefsKey) != true;
    } catch (_) {
      return false;
    }
  }

  Future<void> markTourCompleted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(tourCompletedPrefsKey, true);
      await prefs.setBool(liveTourVersionPrefsKey, true);
    } catch (_) {}
  }

  /// Notifica que el usuario entró en [section] durante uso real.
  /// Si hay un tip contextual pendiente para esa sección y el tour no está
  /// activo, lo muestra discretamente con animación Liquid Glass.
  Future<void> notifySectionEntered(InutixGuideSection section) async {
    await _ensurePrefsLoaded();
    if (_tourActive || !_tipsEnabled) {
      if (_activeTip != null && _activeTip!.section != section) {
        _activeTip = null;
        notifyListeners();
      }
      return;
    }

    InutixContextualTip? match;
    for (final tip in contextualTips) {
      if (tip.section == section && !_seenTipIds.contains(tip.id)) {
        match = tip;
        break;
      }
    }

    if (_activeTip?.id != match?.id) {
      _activeTip = match;
      notifyListeners();
    }
  }

  /// Marca el consejo activo como visto y lo oculta suavemente.
  Future<void> dismissActiveTip() async {
    final tip = _activeTip;
    if (tip == null) return;
    _seenTipIds.add(tip.id);
    _activeTip = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('$_tipPrefix${tip.id}', true);
    } catch (_) {}
  }

  /// Desactiva por completo los consejos contextuales en tiempo real.
  Future<void> disableAllContextualTips() async {
    _tipsEnabled = false;
    _activeTip = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(tipsEnabledPrefsKey, false);
    } catch (_) {}
  }

  /// Reactiva y reinicia todos los consejos contextuales en tiempo real.
  Future<void> resetContextualTips() async {
    _tipsEnabled = true;
    _seenTipIds.clear();
    _activeTip = null;
    _prefsLoaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(tipsEnabledPrefsKey, true);
      for (final tip in contextualTips) {
        await prefs.remove('$_tipPrefix${tip.id}');
      }
    } catch (_) {}
  }

  void navigateTo(InutixGuideSection section) {
    _sectionNavigator?.call(section);
  }

  void scrollHomeToTop() {
    _scrollHomeToTop?.call();
  }

  InutixGuideSection get currentSection =>
      _currentSectionReader?.call() ?? InutixGuideSection.home;

  void Function(bool busy)? _tourTransitionObserver;

  /// Registers a lightweight callback invoked while the live Tour is preparing
  /// or morphing between spotlights so background Wi-Fi preloading yields UI
  /// and network bandwidth cleanly.
  void setTourTransitionObserver(void Function(bool busy)? observer) {
    _tourTransitionObserver = observer;
  }

  void _notifyTourTransitionBusy(bool busy) {
    _tourTransitionObserver?.call(busy);
  }

  /// Lanza el **Recorrido Interactivo Cinemático en Vivo** sobre la app real.
  /// Devuelve `true` si se pudo montar sobre el `Overlay` del host real.
  ///
  /// Cuando [express] es `true` (primer arranque tras la encuesta de gustos),
  /// muestra un recorrido ágil de 6 paradas de alto impacto (~20 s). Desde
  /// Ajustes (`express: false`) ejecuta el recorrido completo de 13 paradas.
  Future<bool> startLiveTour(
    BuildContext context, {
    int inactivityDays = 15,
    bool express = false,
    TourMediaSnapshot? media,
  }) async {
    if (!isAttached) return false;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return false;

    if (_tourActive) {
      await _activeTourCompleter?.future;
      return true;
    }

    _tourActive = true;
    _activeTip = null;
    notifyListeners();

    final originSection = currentSection;
    // Empezamos siempre desde Inicio (y arriba del todo) para que las cápsulas
    // y el encabezado estén listos desde el primer frame.
    navigateTo(InutixGuideSection.home);
    scrollHomeToTop();

    final completer = Completer<void>();
    _activeTourCompleter = completer;

    final entry = OverlayEntry(
      builder: (_) => _InutixLiveSpotlightOverlay(
        inactivityDays: inactivityDays,
        express: express,
        media: media,
        onFinished: (bool returnHome) {
          _notifyTourTransitionBusy(false);
          _removeOverlay();
          if (returnHome) {
            navigateTo(InutixGuideSection.home);
          } else {
            navigateTo(originSection);
          }
          unawaited(markTourCompleted());
          if (!completer.isCompleted) {
            completer.complete();
          }
        },
      ),
    );
    _activeOverlay = entry;
    overlay.insert(entry);

    await completer.future;
    return true;
  }

  void _removeOverlay() {
    _activeOverlay?.remove();
    _activeOverlay = null;
    if (_tourActive) {
      _tourActive = false;
      notifyListeners();
    }
    if (_activeTourCompleter != null && !_activeTourCompleter!.isCompleted) {
      _activeTourCompleter!.complete();
    }
    _activeTourCompleter = null;
  }

  @visibleForTesting
  void resetForTesting() {
    _removeOverlay();
    _sectionNavigator = null;
    _currentSectionReader = null;
    _scrollHomeToTop = null;
    _activeTip = null;
    _seenTipIds.clear();
    _tipsEnabled = true;
    _prefsLoaded = false;
    InutixGuideAnchors.clearDynamicTargetsForTesting();
  }
}

/// Paso individual del recorrido interactivo en vivo.
class _LiveTourStep {
  const _LiveTourStep({
    required this.id,
    required this.section,
    required this.accent,
    required this.icon,
    required this.eyebrow,
    required this.title,
    required this.body,
    required this.highlights,
    this.anchorKey,
    this.fallbackAnchorKey,
    this.anchorId,
    this.fallbackAnchorId,
    this.padding = const EdgeInsets.all(8),
    this.borderRadius = 22,
    this.ensureHorizontalScroll = false,
    this.isHeroWelcome = false,
    this.showShareMomentStudioPreview = false,
    this.nextLabel,
    this.actionHint,
  });

  final String id;
  final InutixGuideSection section;
  final Color accent;
  final IconData icon;
  final String eyebrow;
  final String title;
  final String body;
  final List<String> highlights;
  final GlobalKey? anchorKey;
  final GlobalKey? fallbackAnchorKey;
  final String? anchorId;
  final String? fallbackAnchorId;
  final EdgeInsets padding;
  final double borderRadius;
  final bool ensureHorizontalScroll;
  final bool isHeroWelcome;
  final bool showShareMomentStudioPreview;
  final String? nextLabel;
  final String? actionHint;
}

class _InutixLiveSpotlightOverlay extends StatefulWidget {
  const _InutixLiveSpotlightOverlay({
    required this.inactivityDays,
    required this.onFinished,
    this.express = false,
    this.media,
  });

  final int inactivityDays;
  final bool express;
  final TourMediaSnapshot? media;
  final void Function(bool returnHome) onFinished;

  @override
  State<_InutixLiveSpotlightOverlay> createState() =>
      _InutixLiveSpotlightOverlayState();
}

class _InutixLiveSpotlightOverlayState
    extends State<_InutixLiveSpotlightOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _entranceCtrl;
  late final AnimationController _morphCtrl;
  late final AnimationController _ambientCtrl;

  int _index = 0;
  int _prepareGeneration = 0;
  Rect? _fromRect;
  Rect? _targetRect;
  double _fromRadius = 26;
  double _targetRadius = 26;
  bool _closing = false;
  final Set<String> _interactedSteps = <String>{};
  bool _showSkipHint = false;
  Timer? _skipTimer;
  Color? _previewThemeAccent;
  late final AnimationController _tapRippleCtrl;
  Offset? _tapRippleCenter;

  // Rehacer: 3 momentos, no 6. Apple enseña con contenido real, no con
  // una demo vacía. El resto de pasos vive como micro-tips contextuales.
  static const Set<String> _expressStepIds = <String>{
    'welcome',
    'search_tab',
    'mini_player',
  };

  late final List<_LiveTourStep> _steps = widget.express
      ? _allSteps
            .where((s) => _expressStepIds.contains(s.id))
            .toList(growable: false)
      : _allSteps;

  late final List<_LiveTourStep> _allSteps = <_LiveTourStep>[
    const _LiveTourStep(
      id: 'welcome',
      section: InutixGuideSection.home,
      accent: Color(0xFFF2F2F2),
      icon: Icons.graphic_eq_rounded,
      eyebrow: 'RECORRIDO EN VIVO',
      title: 'Conoce lo nuevo en\nInutix Music',
      body:
          'Recorre tu app real y descubre las 4 interfaces (Inutix, Glass, Studio '
          'y Wave), modo Video 16:9 sincronizado, respaldo en la nube y cambio '
          'fluido entre Wi-Fi y datos.',
      highlights: <String>[
        '4 Interfaces completas',
        'Video 16:9 sincronizado',
        'Perfil en la nube',
        'Wi-Fi ↔ Datos sin cortes',
        'Inutix Connect',
      ],
      isHeroWelcome: true,
    ),
    _LiveTourStep(
      id: 'voice_search',
      section: InutixGuideSection.home,
      accent: const Color(0xFFE4E4E7),
      icon: Icons.mic_rounded,
      eyebrow: 'VOZ Y TARAREO',
      title: 'Identifica canciones\nal instante desde la app',
      body:
          'Acerca el celular a la canción que suena o canta un pedazo de la letra '
          'sin salir de Inutix Music para encontrarla y reproducirla.',
      highlights: <String>['Reconocimiento acústico', 'Voz y letras en vivo'],
      anchorKey: InutixGuideAnchors.voiceSearchButton,
      fallbackAnchorKey: InutixGuideAnchors.connectButton,
      padding: const EdgeInsets.all(7),
      borderRadius: 999,
    ),
    _LiveTourStep(
      id: 'connect',
      section: InutixGuideSection.home,
      accent: const Color(0xFFB8C4D4),
      icon: Icons.devices_rounded,
      eyebrow: 'INUTIX CONNECT',
      title: 'Tu PC y tu celular,\nun solo reproductor',
      body:
          'Abre Inutix Music en tu computadora y contrólala desde aquí al '
          'instante: volumen, pausa o transferencia de sesión sin cortes.',
      highlights: <String>['Sincronía instantánea', 'Control remoto LAN/Nube'],
      anchorKey: InutixGuideAnchors.connectButton,
      padding: const EdgeInsets.all(7),
      borderRadius: 999,
      actionHint: 'Toca aquí en cualquier momento para ver tus dispositivos',
    ),
    _LiveTourStep(
      id: 'themes_studio',
      section: InutixGuideSection.home,
      accent: const Color(0xFFD4C5A9),
      icon: Icons.palette_outlined,
      eyebrow: 'ESTUDIO VISUAL',
      title: '4 interfaces completas:\nInutix, Glass, Studio y Wave',
      body:
          'Toca Apariencia y Superficies (icono de paleta) o entra en Ajustes → '
          'Interfaz de la app para cambiar al instante entre Inutix Music, Glass '
          '(claro/oscuro), Studio Hi-Fi y Wave.',
      highlights: <String>[
        'Glass Liquid Light/Dark',
        'Wave 3×3 + Vista Dual',
        'Studio Hi-Fi',
      ],
      anchorKey: InutixGuideAnchors.accountButton,
      fallbackAnchorKey: InutixGuideAnchors.connectButton,
      padding: const EdgeInsets.all(7),
      borderRadius: 999,
    ),
    _LiveTourStep(
      id: 'time_machine',
      section: InutixGuideSection.home,
      accent: const Color(0xFFC8A97E),
      icon: Icons.history_toggle_off_rounded,
      eyebrow: 'MÁQUINA DEL TIEMPO',
      title: 'Viaja a cualquier mes\nde tu historia musical',
      body:
          'Revive tus canciones olvidadas, lo que sonaba en esta época y explora '
          'tu historial mes a mes con un toque para guardarlo como playlist.',
      highlights: <String>['Modo Nostalgia', 'Explorar por mes'],
      anchorKey: InutixGuideAnchors.timeMachineChip,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      borderRadius: 999,
      ensureHorizontalScroll: true,
    ),
    _LiveTourStep(
      id: 'echo_memory',
      section: InutixGuideSection.home,
      accent: const Color(0xFFC99A9E),
      icon: Icons.auto_stories_rounded,
      eyebrow: 'ECHO MEMORY',
      title: 'Guarda recuerdos dentro\nde cada canción',
      body:
          'Anota un momento, fecha o foto ligada a tu canción favorita. Cada vez '
          'que vuelva a sonar, tu recuerdo reaparece contigo de forma privada.',
      highlights: <String>['Diario musical privado', 'Respaldo en tu cuenta'],
      anchorKey: InutixGuideAnchors.echoMemoryChip,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      borderRadius: 999,
      ensureHorizontalScroll: true,
    ),
    _LiveTourStep(
      id: 'algorithm_control',
      section: InutixGuideSection.home,
      accent: const Color(0xFF8FB8A6),
      icon: Icons.tune_rounded,
      eyebrow: 'CONTROL DEL ALGORITMO',
      title: 'Tú mandas sobre lo que\nte recomendamos',
      body:
          'Activa el modo «Sin algoritmo», ajusta el equilibrio entre conocidas, '
          'descubrimiento y nostalgia, o activa anti-repetición por días.',
      highlights: <String>['Modo sin algoritmo', 'Mezcla personalizable'],
      anchorKey: InutixGuideAnchors.algorithmChip,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      borderRadius: 999,
      ensureHorizontalScroll: true,
    ),
    _LiveTourStep(
      id: 'listening_rooms',
      section: InutixGuideSection.home,
      accent: const Color(0xFF9AC2B0),
      icon: Icons.groups_rounded,
      eyebrow: 'SALAS EN VIVO',
      title: 'Escucha al mismo segundo\njunto con tus amigos',
      body:
          'Crea una sala privada con código o QR y comparte tu cola colaborativa '
          'en tiempo real aunque estén a kilómetros de distancia.',
      highlights: <String>['Código o QR rápido', 'Cola colaborativa'],
      anchorKey: InutixGuideAnchors.listeningRoomsChip,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      borderRadius: 999,
      ensureHorizontalScroll: true,
    ),
    _LiveTourStep(
      id: 'mini_player',
      section: InutixGuideSection.home,
      accent: const Color(0xFFD4B28C),
      icon: Icons.music_note_rounded,
      eyebrow: 'REPRODUCTOR',
      title: 'Video 16:9, Letras,\nPortadas vivas y Playlists',
      body:
          'Toca el título o el artista para abrir su álbum o perfil al instante. '
          'En Wave alterna Canción | Video 16:9 sin desfase; en Glass añade a '
          'playlists con el botón ≡+ junto a tus portadas animadas y letras karaoke.',
      highlights: <String>[
        'Canción | Video 16:9',
        'Toca título/artista',
        'Botón ≡+ en Glass',
      ],
      anchorKey: InutixGuideAnchors.miniPlayer,
      fallbackAnchorKey: InutixGuideAnchors.bottomNav,
      padding: const EdgeInsets.all(6),
      borderRadius: 28,
      nextLabel: 'Abrir reproductor',
    ),
    const _LiveTourStep(
      id: 'share_moment',
      section: InutixGuideSection.player,
      accent: Color(0xFFD6A0A6),
      icon: Icons.movie_creation_rounded,
      eyebrow: 'COMPARTIR MOMENTO · STUDIO',
      title: 'Exporta clips en 1080p\n60 fps desde el reproductor',
      body:
          'Toca Compartir (o el menú ⋯) → «Compartir momento». Recorta 5–30 s '
          'con letras karaoke, Canvas o tu Echo Memory listo para WhatsApp HD, '
          'Reels y TikTok sin grabar pantalla.',
      highlights: <String>[
        '5–30 s · MP4 1080p 60 fps',
        'Letras o Canvas',
        'WhatsApp HD · Reels · TikTok',
      ],
      anchorId: InutixGuideAnchors.playerShareMomentId,
      fallbackAnchorId: InutixGuideAnchors.playerMenuId,
      padding: EdgeInsets.all(8),
      borderRadius: 999,
      showShareMomentStudioPreview: true,
    ),
    _LiveTourStep(
      id: 'search_tab',
      section: InutixGuideSection.search,
      accent: const Color(0xFFA8B9CE),
      icon: Icons.search_rounded,
      eyebrow: 'BÚSQUEDA + RADIO INFINITA',
      title: 'Encuentra todo al instante\ny desliza a la cola',
      body:
          'Escribe cualquier canción, álbum o artista. Desliza una pista hacia '
          'la derecha para ponerla «A continuación» sin interrumpir tu sesión.',
      highlights: <String>['Desliza → A continuación', 'Audio Hi-Fi y video'],
      anchorKey: InutixGuideAnchors.bottomNav,
      fallbackAnchorKey: InutixGuideAnchors.sideNav,
      padding: const EdgeInsets.all(6),
      borderRadius: 26,
    ),
    _LiveTourStep(
      id: 'library_tab',
      section: InutixGuideSection.library,
      accent: const Color(0xFFD1B88E),
      icon: Icons.library_music_rounded,
      eyebrow: 'BIBLIOTECA Y OFFLINE',
      title: 'Importa listas/CSV\ny escucha sin internet',
      body:
          'Aquí viven tus playlists, favoritos y descargas permanentes. Todo —'
          'incluida tu foto de perfil— se respalda automáticamente en tu cuenta Inutix.',
      highlights: <String>[
        'Importador de listas/CSV',
        'Descargas permanentes',
        'Foto en la nube',
      ],
      anchorKey: InutixGuideAnchors.bottomNav,
      fallbackAnchorKey: InutixGuideAnchors.sideNav,
      padding: const EdgeInsets.all(6),
      borderRadius: 26,
    ),
    _LiveTourStep(
      id: 'settings_finish',
      section: InutixGuideSection.settings,
      accent: const Color(0xFFF2F2F2),
      icon: Icons.bolt_rounded,
      eyebrow: 'RED ADAPTATIVA Y CUENTA',
      title: 'Cambio fluido Wi-Fi ↔ Datos\ny respaldo total en la nube',
      body:
          'Al cambiar entre Wi-Fi y datos móviles, la app reconecta tu audio '
          'automáticamente sin cortes y el Caché Inteligente ahorra megas. '
          'Recuerda abrir la app cada ${widget.inactivityDays} días para mantener tu acceso activo.',
      highlights: <String>[
        'Wi-Fi ↔ Datos sin cortes',
        'Respaldo + foto en la nube',
        'Caché Inteligente',
      ],
      anchorKey: InutixGuideAnchors.bottomNav,
      fallbackAnchorKey: InutixGuideAnchors.sideNav,
      padding: const EdgeInsets.all(6),
      borderRadius: 26,
    ),
  ];

  _LiveTourStep get _step => _steps[_index];
  bool get _isLast => _index == _steps.length - 1;

  @override
  void initState() {
    super.initState();
    _entranceCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
    _morphCtrl = AnimationController.unbounded(vsync: this)
      ..addStatusListener((status) {
        final busy =
            status == AnimationStatus.forward ||
            status == AnimationStatus.reverse;
        InutixLiveGuideController.instance._notifyTourTransitionBusy(busy);
      });
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
    _tapRippleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _prepareStep(_index, initial: true);
    });
  }

  @override
  void dispose() {
    _entranceCtrl.dispose();
    _morphCtrl.dispose();
    _skipTimer?.cancel();
    _ambientCtrl.dispose();
    _tapRippleCtrl.dispose();
    super.dispose();
  }

  Future<void> _prepareStep(int index, {bool initial = false}) async {
    if (!mounted) return;
    _skipTimer?.cancel();
    if (mounted) setState(() => _showSkipHint = false);
    _skipTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _showSkipHint = true);
    });
    final gen = ++_prepareGeneration;
    final step = _steps[index];
    final guide = InutixLiveGuideController.instance;
    final previousSection = guide.currentSection;
    final sectionChanged = previousSection != step.section;
    final involvesPlayerTransition =
        sectionChanged &&
        (previousSection == InutixGuideSection.player ||
            step.section == InutixGuideSection.player);

    // 1. Navegar realmente a la sección de este paso.
    if (sectionChanged) {
      guide.navigateTo(step.section);
    }
    if (step.section == InutixGuideSection.home &&
        !step.ensureHorizontalScroll) {
      guide.scrollHomeToTop();
    }

    // Esperar a que termine la transición del reproductor abierto (320 ms)
    // antes de medir las coordenadas finales de sus botones reales.
    if (involvesPlayerTransition) {
      await Future<void>.delayed(const Duration(milliseconds: 380));
      if (!mounted || gen != _prepareGeneration) return;
    }

    // Esperar un frame para que el árbol destino termine su layout.
    await _waitNextFrame();
    if (!mounted || gen != _prepareGeneration) return;

    // 2. Si el chip está en una barra horizontal, llevarlo al centro visible.
    if (step.ensureHorizontalScroll && step.anchorKey?.currentContext != null) {
      try {
        await Scrollable.ensureVisible(
          step.anchorKey!.currentContext!,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: 0.5,
        );
      } catch (_) {}
      await _waitNextFrame();
      if (!mounted || gen != _prepareGeneration) return;
    }

    // 3. Medir el Rect real en pantalla del widget objetivo (GlobalKey o ID dinámico).
    final measured = step.isHeroWelcome
        ? null
        : _measureAnchorById(step.anchorId, step.padding) ??
              _measureAnchor(step.anchorKey, step.padding) ??
              _measureAnchorById(step.fallbackAnchorId, step.padding) ??
              _measureAnchor(step.fallbackAnchorKey, step.padding);

    final prevRect = _currentAnimatedRect();
    final prevRadius = _currentAnimatedRadius();

    setState(() {
      _fromRect = initial ? measured : prevRect;
      _targetRect = measured;
      _fromRadius = initial ? step.borderRadius : prevRadius;
      _targetRadius = step.borderRadius;
    });

    _morphCtrl.value = 0;
    tourSpringTo(_morphCtrl, 1.0);
  }

  Future<void> _waitNextFrame() {
    final completer = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  Rect? _measureAnchorById(String? id, EdgeInsets padding) {
    if (id == null) return null;
    for (final ctx in InutixGuideAnchors.targetsFor(id)) {
      if (!ctx.mounted) continue;
      final measured = _measureContext(ctx, padding);
      if (measured != null) return measured;
    }
    return null;
  }

  Rect? _measureAnchor(GlobalKey? key, EdgeInsets padding) {
    final ctx = key?.currentContext;
    if (ctx == null) return null;
    return _measureContext(ctx, padding);
  }

  Rect? _measureContext(BuildContext ctx, EdgeInsets padding) {
    var hiddenByOffstage = false;
    ctx.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Offstage && widget.offstage) {
        hiddenByOffstage = true;
        return false;
      }
      return true;
    });
    if (hiddenByOffstage) return null;
    final renderObj = ctx.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      return null;
    }
    final topLeft = renderObj.localToGlobal(Offset.zero);
    final rect = topLeft & renderObj.size;
    if (rect.width <= 0 || rect.height <= 0) return null;
    final screen = MediaQuery.sizeOf(context);
    // Verificar que el rect intersecta razonablemente la pantalla.
    if (rect.right < 0 ||
        rect.left > screen.width ||
        rect.bottom < 0 ||
        rect.top > screen.height) {
      return null;
    }
    final inflated = Rect.fromLTRB(
      (rect.left - padding.left).clamp(4.0, screen.width - 4.0),
      (rect.top - padding.top).clamp(4.0, screen.height - 4.0),
      (rect.right + padding.right).clamp(4.0, screen.width - 4.0),
      (rect.bottom + padding.bottom).clamp(4.0, screen.height - 4.0),
    );
    return inflated;
  }

  Rect? _currentAnimatedRect() {
    // Spring-like morph: easeOutBack overshoots slightly past the target
    // rect (t > 1), giving the spotlight a physical settle instead of a
    // flat easeOutExpo. GlobalKey measurement is untouched.
    final t = _morphCtrl.value;
    if (_targetRect == null) return null;
    if (_fromRect == null) return _targetRect;
    final raw = Rect.lerp(_fromRect, _targetRect, t)!;
    return Rect.fromLTWH(
      math.min(raw.left, raw.right),
      math.min(raw.top, raw.bottom),
      math.max(1.0, raw.width.abs()),
      math.max(1.0, raw.height.abs()),
    );
  }

  double _currentAnimatedRadius() {
    // Spring-like morph: easeOutBack overshoots slightly past the target
    // rect (t > 1), giving the spotlight a physical settle instead of a
    // flat easeOutExpo. GlobalKey measurement is untouched.
    final t = _morphCtrl.value;
    return lerpDouble(_fromRadius, _targetRadius, t) ?? _targetRadius;
  }

  void _goTo(int nextIndex) {
    if (_closing || nextIndex < 0 || nextIndex >= _steps.length) return;
    HapticFeedback.selectionClick();
    setState(() => _index = nextIndex);
    unawaited(_prepareStep(nextIndex));
  }

  void _next() {
    // Sin gate trampa: Siguiente siempre avanza. La interacción con el
    // botón real es una sugerencia visual (halo), no un candado.
    if (_isLast) {
      _close(returnHome: true);
    } else {
      _goTo(_index + 1);
    }
  }

  void _back() {
    if (_index > 0) {
      _goTo(_index - 1);
    }
  }

  Future<void> _close({required bool returnHome}) async {
    _skipTimer?.cancel();
    if (_closing) return;
    _closing = true;
    HapticFeedback.mediumImpact();
    try {
      await _entranceCtrl.reverse();
    } catch (_) {}
    if (mounted) {
      widget.onFinished(returnHome);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    final step = _step;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_index > 0) {
          _back();
        } else {
          unawaited(_close(returnHome: true));
        }
      },
      child: Material(
        key: const ValueKey('inutix-live-spotlight-tour'),
        type: MaterialType.transparency,
        child: FadeTransition(
          opacity: CurvedAnimation(
            parent: _entranceCtrl,
            curve: Curves.easeOutCubic,
          ),
          child: AnimatedBuilder(
            animation: Listenable.merge(<Listenable>[
              _morphCtrl,
              _ambientCtrl,
              _tapRippleCtrl,
            ]),
            builder: (context, _) {
              final spotlight = _currentAnimatedRect();
              final radius = _currentAnimatedRadius();
              final activeAccent =
                  step.id == 'themes_studio' && _previewThemeAccent != null
                  ? _previewThemeAccent!
                  : step.accent;
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  // 1. Fondo cinemático con recorte luminoso, aura acentuada y onda táctil.
                  //    Tocar directamente el control destacado dentro del recorte
                  //    dispara una onda táctil y avanza al siguiente paso.
                  if (step.isHeroWelcome)
                    TourMediaBackdrop(
                      media: widget.media,
                      phase: _ambientCtrl.value,
                    ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      if (!step.isHeroWelcome &&
                          spotlight != null &&
                          spotlight
                              .inflate(14)
                              .contains(details.localPosition)) {
                        HapticFeedback.mediumImpact();
                        setState(() {
                          _interactedSteps.add(step.id);
                          _tapRippleCenter = spotlight.center;
                        });
                        _tapRippleCtrl.forward(from: 0);
                        Future<void>.delayed(
                          const Duration(milliseconds: 190),
                          () {
                            if (mounted && !_closing) _next();
                          },
                        );
                      }
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _SpotlightBackdropPainter(
                        spotlightRect: spotlight,
                        borderRadius: radius,
                        accent: activeAccent,
                        phase: _ambientCtrl.value,
                        backdropAlpha: step.isHeroWelcome ? 0.86 : 0.76,
                        tapRippleCenter: _tapRippleCenter,
                        tapRippleProgress: _tapRippleCtrl.value,
                      ),
                    ),
                  ),

                  // 2. Tarjeta Obsidian Studio interactiva posicionada inteligentemente.
                  _buildPositionedCard(
                    context: context,
                    size: size,
                    padding: media.padding,
                    step: step,
                    spotlight: spotlight,
                    activeAccent: activeAccent,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPositionedCard({
    required BuildContext context,
    required Size size,
    required EdgeInsets padding,
    required _LiveTourStep step,
    required Rect? spotlight,
    required Color activeAccent,
  }) {
    final maxCardWidth = math.min(430.0, size.width - 28.0);
    final card = TourTilt(
      child: _GlassTourCard(
        step: step,
        index: _index,
        total: _steps.length,
        isLast: _isLast,
        ambientPhase: _ambientCtrl.value,
        overrideAccent: activeAccent,
        interacted: _interactedSteps.contains(step.id),
        hasLiveSpotlight: !step.isHeroWelcome && spotlight != null,
        onInteracted: () {
          if (!_interactedSteps.contains(step.id)) {
            setState(() => _interactedSteps.add(step.id));
          }
        },
        onPreviewAccentChanged: (color) {
          setState(() => _previewThemeAccent = color);
        },
        onSkip: () => _close(returnHome: true),
        onBack: _index > 0 ? _back : null,
        onNext: _next,
        showSkipHint: _showSkipHint,
      ),
    );

    if (step.isHeroWelcome || spotlight == null) {
      return SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxCardWidth,
                maxHeight: size.height - padding.vertical - 32,
              ),
              child: card,
            ),
          ),
        ),
      );
    }

    // Decidir si la tarjeta luce mejor arriba o abajo del elemento iluminado,
    // garantizando separación limpia (`gap = 14 dp`) para no encimar jamás la
    // tarjeta sobre el control destacado.
    const double gap = 14.0;
    const double connectorH = 11.0;
    final safeTop = padding.top + 14.0;
    final safeBottom = size.height - padding.bottom - 14.0;
    final spaceAbove = (spotlight.top - safeTop - gap).clamp(0.0, size.height);
    final spaceBelow = (safeBottom - spotlight.bottom - gap).clamp(
      0.0,
      size.height,
    );
    final placeBelow = spaceBelow >= spaceAbove;
    final rawAvailable = placeBelow ? spaceBelow : spaceAbove;
    final availableHeight = math.max(180.0, rawAvailable);

    final horizontalLeft = ((size.width - maxCardWidth) / 2.0)
        .clamp(14.0, math.max(14.0, size.width - maxCardWidth - 14.0))
        .toDouble();

    // Posición horizontal del puntero apuntando al centro real del control.
    final pointerX = (spotlight.center.dx - horizontalLeft)
        .clamp(28.0, maxCardWidth - 28.0)
        .toDouble();

    final double? topPos = placeBelow
        ? (spotlight.bottom + gap)
              .clamp(safeTop, math.max(safeTop, safeBottom - 180.0))
              .toDouble()
        : null;
    final double? bottomPos = placeBelow
        ? null
        : (size.height - spotlight.top + gap)
              .clamp(
                padding.bottom + 14.0,
                math.max(padding.bottom + 14.0, size.height - safeTop - 180.0),
              )
              .toDouble();

    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final isDark = theme.brightness == Brightness.dark;
    final connectorFill = isDark ? visual.surfaceDark : const Color(0xFF18181A);
    final connectorBorder = Colors.white.withValues(alpha: 0.16);

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 560),
      curve: TourMotion.emphasized,
      left: horizontalLeft,
      width: maxCardWidth,
      top: topPos,
      bottom: bottomPos,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: availableHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (placeBelow)
              _SpotlightConnector(
                offsetX: pointerX,
                fillColor: connectorFill,
                borderColor: connectorBorder,
                pointingUp: true,
                height: connectorH,
              ),
            Flexible(child: card),
            if (!placeBelow)
              _SpotlightConnector(
                offsetX: pointerX,
                fillColor: connectorFill,
                borderColor: connectorBorder,
                pointingUp: false,
                height: connectorH,
              ),
          ],
        ),
      ),
    );
  }
}

class _SpotlightConnector extends StatelessWidget {
  const _SpotlightConnector({
    required this.offsetX,
    required this.fillColor,
    required this.borderColor,
    required this.pointingUp,
    this.height = 11.0,
  });

  final double offsetX;
  final Color fillColor;
  final Color borderColor;
  final bool pointingUp;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned(
            left: offsetX - 10,
            top: pointingUp ? 1 : -1,
            child: CustomPaint(
              size: Size(20, height),
              painter: _ConnectorTrianglePainter(
                fillColor: fillColor,
                borderColor: borderColor,
                pointingUp: pointingUp,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectorTrianglePainter extends CustomPainter {
  const _ConnectorTrianglePainter({
    required this.fillColor,
    required this.borderColor,
    required this.pointingUp,
  });

  final Color fillColor;
  final Color borderColor;
  final bool pointingUp;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    if (pointingUp) {
      path
        ..moveTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
    } else {
      path
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close();
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = fillColor
        ..style = PaintingStyle.fill,
    );
    final edge = Path();
    if (pointingUp) {
      edge
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 0)
        ..lineTo(size.width, size.height);
    } else {
      edge
        ..moveTo(0, 0)
        ..lineTo(size.width / 2, size.height)
        ..lineTo(size.width, 0);
    }
    canvas.drawPath(
      edge,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _ConnectorTrianglePainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.pointingUp != pointingUp;
}

class _SpotlightBackdropPainter extends CustomPainter {
  const _SpotlightBackdropPainter({
    required this.spotlightRect,
    required this.borderRadius,
    required this.accent,
    required this.phase,
    required this.backdropAlpha,
    this.tapRippleCenter,
    this.tapRippleProgress = 0.0,
  });

  final Rect? spotlightRect;
  final double borderRadius;
  final Color accent;
  final double phase;
  final double backdropAlpha;
  final Offset? tapRippleCenter;
  final double tapRippleProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final rect = spotlightRect;

    if (rect == null) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = Colors.black.withValues(alpha: backdropAlpha),
      );
      return;
    }

    final effectiveRadius = math.max(
      0.0,
      math.min(borderRadius, math.min(rect.width, rect.height) / 2),
    );
    final holeRRect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(effectiveRadius),
    );
    final holePath = Path()..addRRect(holeRRect);
    final overlayPath = Path.combine(PathOperation.difference, full, holePath);

    canvas.drawPath(
      overlayPath,
      Paint()..color = Colors.black.withValues(alpha: backdropAlpha),
    );

    // 1. Halo luminoso acentuado + onda expansiva suave alrededor del control real.
    final pulsePhase = phase % 1.0;
    final inflate = 2.0 + pulsePhase * 14.0;
    final pulseAlpha = (1.0 - pulsePhase) * (1.0 - pulsePhase) * 0.45;
    final pulseRRect = RRect.fromRectAndRadius(
      rect.inflate(inflate),
      Radius.circular(effectiveRadius + inflate * 0.55),
    );
    canvas.drawRRect(
      pulseRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = accent.withValues(alpha: pulseAlpha),
    );

    // 2. Halo exterior suave para guiar la mirada al instante.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.inflate(3.0),
        Radius.circular(effectiveRadius + 2.0),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..color = accent.withValues(alpha: 0.22),
    );

    // 3. Marco editorial nítido sobre el control enfocado.
    canvas.drawRRect(
      holeRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = Color.lerp(
          Colors.white,
          accent,
          0.35,
        )!.withValues(alpha: 0.94),
    );

    // 4. Onda táctil expansiva cuando el usuario toca directamente el control iluminado.
    if (tapRippleCenter != null &&
        tapRippleProgress > 0.0 &&
        tapRippleProgress < 1.0) {
      final eased = Curves.easeOutCubic.transform(tapRippleProgress);
      final rippleRadius = 18.0 + eased * 64.0;
      canvas.drawCircle(
        tapRippleCenter!,
        rippleRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0 * (1.0 - eased)
          ..color = accent.withValues(alpha: (1.0 - eased) * 0.85),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightBackdropPainter oldDelegate) =>
      oldDelegate.spotlightRect != spotlightRect ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.accent != accent ||
      oldDelegate.phase != phase ||
      oldDelegate.backdropAlpha != backdropAlpha ||
      oldDelegate.tapRippleCenter != tapRippleCenter ||
      oldDelegate.tapRippleProgress != tapRippleProgress;
}

class _GlassTourCard extends StatelessWidget {
  const _GlassTourCard({
    required this.step,
    required this.index,
    required this.total,
    required this.isLast,
    required this.ambientPhase,
    required this.overrideAccent,
    required this.interacted,
    required this.hasLiveSpotlight,
    required this.onInteracted,
    required this.onPreviewAccentChanged,
    required this.onSkip,
    required this.onBack,
    required this.onNext,
    this.showSkipHint = false,
  });

  final _LiveTourStep step;
  final int index;
  final int total;
  final bool isLast;
  final double ambientPhase;
  final Color overrideAccent;
  final bool interacted;
  final bool hasLiveSpotlight;
  final VoidCallback onInteracted;
  final ValueChanged<Color> onPreviewAccentChanged;
  final VoidCallback onSkip;
  final VoidCallback? onBack;
  final VoidCallback onNext;
  final bool showSkipHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardSurface = isDark
        ? (visual.isNeutral ? const Color(0xFF141519) : visual.surfaceDark)
        : const Color(0xFF141519);
    final accent = step.id == 'themes_studio'
        ? overrideAccent
        : (visual.isNeutral ? overrideAccent : theme.colorScheme.primary);
    final ctaBg = step.id == 'themes_studio'
        ? overrideAccent
        : theme.colorScheme.primary;
    final ctaFg = ctaBg.computeLuminance() > 0.38
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final cardRadius = math.max(appCardRadiusFor(context), 22.0);
    // Glass real (Pro): BackdropFilter sigma 22 sobre superficie cálida.
    // Envolvido en RepaintBoundary para no re-blurear el árbol en vivo.
    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(cardRadius),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              Colors.white.withValues(alpha: 0.28),
              accent.withValues(alpha: 0.22),
              Colors.white.withValues(alpha: 0.08),
            ],
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.62),
              blurRadius: 32,
              offset: const Offset(0, 16),
            ),
            BoxShadow(
              color: accent.withValues(alpha: 0.12),
              blurRadius: 24,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        padding: const EdgeInsets.all(1.1),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(cardRadius - 1),
          child: Container(
            decoration: BoxDecoration(color: cardSurface),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            child: LiquidGlassSurface(
              borderRadius: BorderRadius.circular(cardRadius - 1),
              blurSigma: 22,
              materialOpacity: 0.55,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Barra de progreso segmentada editorial con brillo en el paso activo
                  Row(
                    children: List<Widget>.generate(total, (i) {
                      final active = i == index;
                      final done = i < index;
                      return Expanded(
                        flex: active ? 2 : 1,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          height: 3.5,
                          margin: EdgeInsets.only(
                            right: i == total - 1 ? 0 : 4,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: active
                                ? accent
                                : done
                                ? accent.withValues(alpha: 0.48)
                                : Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 14),

                  // Encabezado: icono con aura + eyebrow + badge ¡Probado! + Omitir
                  Row(
                    children: <Widget>[
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accent.withValues(alpha: 0.14),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.42),
                          ),
                        ),
                        child: Icon(step.icon, size: 18, color: accent),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              step.eyebrow,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.25,
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Text(
                                  'Paso ${index + 1} de $total',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.54),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (interacted)
                                  Container(
                                    key: ValueKey('live-tour-tried-${step.id}'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      color: const Color(
                                        0xFF1DB954,
                                      ).withValues(alpha: 0.18),
                                      border: Border.all(
                                        color: const Color(
                                          0xFF1DB954,
                                        ).withValues(alpha: 0.55),
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Icon(
                                          Icons.check_rounded,
                                          size: 11,
                                          color: Color(0xFF4ADE80),
                                        ),
                                        SizedBox(width: 3),
                                        Text(
                                          'Probado',
                                          style: TextStyle(
                                            color: Color(0xFF4ADE80),
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (!isLast)
                        TextButton(
                          key: const ValueKey('live-tour-skip'),
                          onPressed: onSkip,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white.withValues(
                              alpha: 0.65,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            showSkipHint ? 'Saltar · no bloquea' : 'Omitir',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),

                  Flexible(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // Emblema hero orbital en la pantalla de bienvenida
                          if (step.isHeroWelcome) ...<Widget>[
                            const SizedBox(height: 16),
                            Center(
                              child: _HeroBrandEmblem(
                                accent: accent,
                                phase: ambientPhase,
                              ),
                            ),
                          ],

                          const SizedBox(height: 12),

                          // Título y descripción editorial
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 240),
                            switchInCurve: Curves.easeOutCubic,
                            child: Column(
                              key: ValueKey(step.id),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  step.title,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20.5,
                                    fontWeight: FontWeight.w900,
                                    height: 1.14,
                                    letterSpacing: -0.45,
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  step.body,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.78),
                                    fontSize: 13,
                                    height: 1.42,
                                  ),
                                ),
                                const SizedBox(height: 12),

                                // Mini-laboratorio interactivo real por cada paso
                                _InteractiveStepPlayground(
                                  key: ValueKey('live-playground-${step.id}'),
                                  stepId: step.id,
                                  accent: accent,
                                  phase: ambientPhase,
                                  interacted: interacted,
                                  onInteracted: onInteracted,
                                  onPreviewAccentChanged:
                                      onPreviewAccentChanged,
                                ),

                                if (hasLiveSpotlight &&
                                    !interacted) ...<Widget>[
                                  const SizedBox(height: 9),
                                  Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.touch_app_rounded,
                                        size: 13.5,
                                        color: accent.withValues(alpha: 0.85),
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          'Pruébalo arriba o toca el botón iluminado para avanzar',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white.withValues(
                                              alpha: 0.52,
                                            ),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Controles inferiores
                  Row(
                    children: <Widget>[
                      if (onBack != null) ...<Widget>[
                        SizedBox(
                          width: 44,
                          height: 46,
                          child: OutlinedButton(
                            key: const ValueKey('live-tour-back'),
                            onPressed: onBack,
                            style: OutlinedButton.styleFrom(
                              padding: EdgeInsets.zero,
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.18),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Icon(
                              Icons.arrow_back_rounded,
                              size: 19,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: FilledButton(
                            key: ValueKey(
                              isLast ? 'live-tour-finish' : 'live-tour-next',
                            ),
                            onPressed: onNext,
                            onLongPress: onInteracted,
                            style: FilledButton.styleFrom(
                              backgroundColor: ctaBg,
                              foregroundColor: ctaFg,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    step.nextLabel ??
                                        (step.isHeroWelcome
                                            ? 'Comenzar recorrido'
                                            : isLast
                                            ? '¡Listo, a escuchar!'
                                            : 'Siguiente'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  isLast
                                      ? Icons.check_rounded
                                      : Icons.arrow_forward_rounded,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroBrandEmblem extends StatelessWidget {
  const _HeroBrandEmblem({required this.accent, required this.phase});

  final Color accent;
  final double phase;

  @override
  Widget build(BuildContext context) {
    final breathe = 0.96 + math.sin(phase * math.pi * 2) * 0.04;
    return SizedBox(
      width: 108,
      height: 108,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Transform.scale(
            scale: breathe,
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFFD4B483).withValues(alpha: 0.34),
                  width: 1.3,
                ),
                gradient: RadialGradient(
                  colors: <Color>[
                    const Color(0xFFD4B483).withValues(alpha: 0.18),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF141519),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.24),
                width: 1.5,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/icons/inutil_icon.png',
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    Icon(Icons.music_note_rounded, color: accent, size: 38),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Laboratorio interactivo compacto montado dentro de cada paso del recorrido
/// en vivo para que el usuario pruebe gestos, switches, reacciones y recortes
/// reales antes de pasar al siguiente paso.
class _InteractiveStepPlayground extends StatefulWidget {
  const _InteractiveStepPlayground({
    super.key,
    required this.stepId,
    required this.accent,
    required this.phase,
    required this.interacted,
    required this.onInteracted,
    required this.onPreviewAccentChanged,
  });

  final String stepId;
  final Color accent;
  final double phase;
  final bool interacted;
  final VoidCallback onInteracted;
  final ValueChanged<Color> onPreviewAccentChanged;

  @override
  State<_InteractiveStepPlayground> createState() =>
      _InteractiveStepPlaygroundState();
}

class _InteractiveStepPlaygroundState
    extends State<_InteractiveStepPlayground> {
  // Estados interactivos por paso
  bool _welcomeBoost = false;
  int _voiceStage = 0; // 0 idle, 1 listening, 2 matched
  Timer? _voiceTimer;
  bool _connectOnPc = false;
  int _themeIndex = 0;
  int _monthIndex = 0;
  bool _echoSaved = false;
  bool _noAlgoEnabled = false;
  int _roomQueueCount = 1;
  String? _lastReaction;
  int _miniTrackIndex = 0;
  bool _miniPlaying = true;
  double _miniDragDx = 0;
  double _swipeQueueDx = 0;
  bool _swipeQueued = false;
  bool _offlineVaultOn = false;
  bool _smartCacheOn = true;

  static const List<({String name, Color swatch})> _themeOptions = [
    (name: 'Inutix', swatch: Color(0xFFD4C5A9)),
    (name: 'Glass', swatch: Color(0xFF0A84FF)),
    (name: 'Studio', swatch: Color(0xFF34D399)),
    (name: 'Wave', swatch: Color(0xFFFF2D55)),
  ];

  static const List<({String title, String artist})> _miniTracks = [
    (title: 'Adiós Amor', artist: 'Christian Nodal'),
    (title: 'Amor Completo', artist: 'Mon Laferte'),
    (title: 'Amor del Bueno', artist: 'Reyli Barba'),
  ];

  static const List<({String month, String track})> _months = [
    (month: 'Ene', track: 'Tu top de invierno'),
    (month: 'May', track: 'Favoritas de mayo'),
    (month: 'Oct', track: 'Nostalgia de otoño'),
  ];

  @override
  void dispose() {
    _voiceTimer?.cancel();
    super.dispose();
  }

  void _markDone() {
    widget.onInteracted();
  }

  Widget _shell({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.symmetric(
      horizontal: 12,
      vertical: 10,
    ),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(
          color: widget.interacted
              ? widget.accent.withValues(alpha: 0.45)
              : Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    switch (widget.stepId) {
      case 'welcome':
        return GestureDetector(
          key: const ValueKey('live-demo-welcome'),
          onTap: () {
            HapticFeedback.lightImpact();
            setState(() => _welcomeBoost = !_welcomeBoost);
            _markDone();
          },
          child: _shell(
            child: Row(
              children: <Widget>[
                SizedBox(
                  height: 26,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: List<Widget>.generate(7, (i) {
                      final wave =
                          0.5 +
                          0.5 * math.sin(widget.phase * math.pi * 4 + i * 0.9);
                      final h = _welcomeBoost
                          ? 8.0 + wave * 18.0
                          : 5.0 + wave * 9.0;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: 3.5,
                        height: h,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(99),
                          color: _welcomeBoost
                              ? const Color(0xFFD4B483)
                              : Colors.white.withValues(alpha: 0.65),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _welcomeBoost
                            ? 'Audio Hi-Fi + gestos en vivo'
                            : 'Toca aquí para probar el pulso',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Cada parada tiene un control real para practicar',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.58),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _welcomeBoost
                      ? Icons.check_circle_rounded
                      : Icons.touch_app_rounded,
                  size: 18,
                  color: _welcomeBoost
                      ? const Color(0xFF4ADE80)
                      : const Color(0xFFD4B483),
                ),
              ],
            ),
          ),
        );

      case 'voice_search':
        return GestureDetector(
          key: const ValueKey('live-demo-voice'),
          onTap: () {
            HapticFeedback.mediumImpact();
            _voiceTimer?.cancel();
            setState(() => _voiceStage = 1);
            _markDone();
            _voiceTimer = Timer(const Duration(milliseconds: 950), () {
              if (mounted) {
                HapticFeedback.selectionClick();
                setState(() => _voiceStage = 2);
              }
            });
          },
          child: _shell(
            child: Row(
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _voiceStage == 1
                        ? accent
                        : accent.withValues(alpha: 0.16),
                    border: Border.all(color: accent.withValues(alpha: 0.65)),
                  ),
                  child: Icon(
                    _voiceStage == 2 ? Icons.check_rounded : Icons.mic_rounded,
                    size: 19,
                    color: _voiceStage == 1 ? const Color(0xFF0A0A0C) : accent,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _voiceStage == 0
                            ? 'Toca el micrófono para probar'
                            : _voiceStage == 1
                            ? 'Escuchando melodía...'
                            : 'Identificada · Adiós Amor',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      if (_voiceStage == 1)
                        SizedBox(
                          height: 12,
                          child: Row(
                            children: List<Widget>.generate(14, (i) {
                              final h =
                                  4.0 +
                                  8.0 *
                                      (0.5 +
                                          0.5 *
                                              math.sin(
                                                widget.phase * math.pi * 6 +
                                                    i * 0.7,
                                              ));
                              return Container(
                                width: 3,
                                height: h,
                                margin: const EdgeInsets.only(right: 3),
                                decoration: BoxDecoration(
                                  color: accent,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              );
                            }),
                          ),
                        )
                      else
                        Text(
                          _voiceStage == 2
                              ? 'Christian Nodal · lista para reproducir'
                              : 'Reconoce música ambiental o tu voz',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.60),
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

      case 'themes_studio':
        return _shell(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List<Widget>.generate(_themeOptions.length, (i) {
              final opt = _themeOptions[i];
              final selected = _themeIndex == i;
              return Expanded(
                child: GestureDetector(
                  key: ValueKey('live-demo-theme-$i'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _themeIndex = i);
                    widget.onPreviewAccentChanged(opt.swatch);
                    _markDone();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      color: selected
                          ? opt.swatch.withValues(alpha: 0.22)
                          : Colors.white.withValues(alpha: 0.04),
                      border: Border.all(
                        color: selected
                            ? opt.swatch
                            : Colors.white.withValues(alpha: 0.10),
                        width: selected ? 1.5 : 1.0,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: opt.swatch,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.4),
                            ),
                          ),
                          child: selected
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 12,
                                  color: opt.swatch.computeLuminance() > 0.38
                                      ? const Color(0xFF0A0A0C)
                                      : Colors.white,
                                )
                              : null,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          opt.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.65),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        );

      case 'listening_rooms':
        return _shell(
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF4ADE80),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _lastReaction == null
                                ? 'Sala en vivo · $_roomQueueCount en cola'
                                : 'Reacción $_lastReaction · $_roomQueueCount en cola',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        for (final emoji in const <String>['🔥', '❤️', '🙌'])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: GestureDetector(
                              key: ValueKey('live-demo-room-react-$emoji'),
                              onTap: () {
                                HapticFeedback.lightImpact();
                                setState(() => _lastReaction = emoji);
                                _markDone();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: _lastReaction == emoji
                                      ? accent.withValues(alpha: 0.28)
                                      : Colors.white.withValues(alpha: 0.08),
                                  border: Border.all(
                                    color: _lastReaction == emoji
                                        ? accent
                                        : Colors.white.withValues(alpha: 0.12),
                                  ),
                                ),
                                child: Text(
                                  emoji,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              GestureDetector(
                key: const ValueKey('live-demo-room-queue'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _roomQueueCount++);
                  _markDone();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    color: accent.withValues(alpha: 0.20),
                    border: Border.all(color: accent.withValues(alpha: 0.55)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.queue_music_rounded, size: 14, color: accent),
                      const SizedBox(width: 4),
                      Text(
                        '+ Cola',
                        style: TextStyle(
                          color: accent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

      case 'mini_player':
        final track = _miniTracks[_miniTrackIndex];
        return GestureDetector(
          key: const ValueKey('live-demo-mini-player'),
          onHorizontalDragUpdate: (d) {
            setState(() {
              _miniDragDx = (_miniDragDx + d.delta.dx).clamp(-56.0, 56.0);
            });
          },
          onHorizontalDragEnd: (_) {
            if (_miniDragDx.abs() > 20) {
              HapticFeedback.mediumImpact();
              final delta = _miniDragDx < 0 ? 1 : -1;
              setState(() {
                _miniTrackIndex =
                    (_miniTrackIndex + delta + _miniTracks.length) %
                    _miniTracks.length;
                _miniDragDx = 0;
              });
              _markDone();
            } else {
              setState(() => _miniDragDx = 0);
            }
          },
          child: _shell(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            child: Transform.translate(
              offset: Offset(_miniDragDx * 0.45, 0),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      gradient: LinearGradient(
                        colors: <Color>[
                          accent.withValues(alpha: 0.85),
                          const Color(0xFF272930),
                        ],
                      ),
                    ),
                    child: const Icon(
                      Icons.music_note_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${track.artist} · desliza ⇄ para cambiar',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.58),
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('live-demo-mini-play'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 34,
                      height: 34,
                    ),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      setState(() => _miniPlaying = !_miniPlaying);
                      _markDone();
                    },
                    icon: Icon(
                      _miniPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

      case 'share_moment':
        return _ShareMomentStudioPreview(
          accent: accent,
          phase: widget.phase,
          onInteracted: _markDone,
        );

      case 'search_tab':
        return GestureDetector(
          key: const ValueKey('live-demo-swipe-queue'),
          onHorizontalDragUpdate: (d) {
            setState(() {
              _swipeQueueDx = (_swipeQueueDx + d.delta.dx).clamp(0.0, 96.0);
            });
          },
          onHorizontalDragEnd: (_) {
            if (_swipeQueueDx > 36) {
              HapticFeedback.mediumImpact();
              setState(() {
                _swipeQueued = true;
                _swipeQueueDx = 0;
              });
              _markDone();
            } else {
              setState(() => _swipeQueueDx = 0);
            }
          },
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _swipeQueued = !_swipeQueued);
            _markDone();
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: Container(
                    color: accent.withValues(alpha: 0.24),
                    padding: const EdgeInsets.only(left: 14),
                    alignment: Alignment.centerLeft,
                    child: Icon(Icons.queue_music_rounded, color: accent),
                  ),
                ),
                Transform.translate(
                  offset: Offset(_swipeQueueDx, 0),
                  child: _shell(
                    child: Row(
                      children: <Widget>[
                        Icon(
                          _swipeQueued
                              ? Icons.check_circle_rounded
                              : Icons.swipe_right_rounded,
                          color: _swipeQueued
                              ? const Color(0xFF4ADE80)
                              : accent,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _swipeQueued
                                ? '¡Añadida «A continuación» en tu cola!'
                                : 'Desliza esta fila hacia la derecha →',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                            ),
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

      case 'connect':
        return _shell(
          padding: const EdgeInsets.all(6),
          child: Row(
            children: <Widget>[
              for (final isPc in const <bool>[false, true])
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _connectOnPc = isPc);
                      _markDone();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: _connectOnPc == isPc
                            ? accent.withValues(alpha: 0.22)
                            : Colors.transparent,
                        border: Border.all(
                          color: _connectOnPc == isPc
                              ? accent.withValues(alpha: 0.65)
                              : Colors.transparent,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(
                            isPc
                                ? Icons.computer_rounded
                                : Icons.smartphone_rounded,
                            size: 15,
                            color: _connectOnPc == isPc
                                ? accent
                                : Colors.white60,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            isPc ? 'Tu PC' : 'Celular',
                            style: TextStyle(
                              color: _connectOnPc == isPc
                                  ? Colors.white
                                  : Colors.white60,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

      case 'time_machine':
        final selectedMonth = _months[_monthIndex];
        return _shell(
          child: Row(
            children: <Widget>[
              for (var i = 0; i < _months.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _monthIndex = i);
                      _markDone();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: _monthIndex == i
                            ? accent
                            : Colors.white.withValues(alpha: 0.08),
                      ),
                      child: Text(
                        _months[i].month,
                        style: TextStyle(
                          color: _monthIndex == i
                              ? const Color(0xFF0A0A0C)
                              : Colors.white70,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Text(
                  selectedMonth.track,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.80),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        );

      case 'echo_memory':
        return GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            setState(() => _echoSaved = !_echoSaved);
            _markDone();
          },
          child: _shell(
            child: Row(
              children: <Widget>[
                Icon(
                  _echoSaved
                      ? Icons.favorite_rounded
                      : Icons.auto_stories_rounded,
                  color: _echoSaved ? const Color(0xFFF472B6) : accent,
                  size: 19,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _echoSaved
                        ? 'Recuerdo privado sellado en esta canción'
                        : 'Toca para guardar un recuerdo de prueba',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      case 'algorithm_control':
        return GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _noAlgoEnabled = !_noAlgoEnabled);
            _markDone();
          },
          child: _shell(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _noAlgoEnabled
                        ? 'Modo «Sin algoritmo» activo'
                        : 'Activar modo «Sin algoritmo»',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Switch.adaptive(
                  value: _noAlgoEnabled,
                  activeThumbColor: accent,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => _noAlgoEnabled = v);
                    _markDone();
                  },
                ),
              ],
            ),
          ),
        );

      case 'library_tab':
        return GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _offlineVaultOn = !_offlineVaultOn);
            _markDone();
          },
          child: _shell(
            child: Row(
              children: <Widget>[
                Icon(
                  _offlineVaultOn
                      ? Icons.offline_pin_rounded
                      : Icons.cloud_download_outlined,
                  color: _offlineVaultOn ? const Color(0xFF4ADE80) : accent,
                  size: 19,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _offlineVaultOn
                        ? 'Bóveda offline lista · sin consumir datos'
                        : 'Toca para probar la bóveda sin internet',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      default:
        return GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _smartCacheOn = !_smartCacheOn);
            _markDone();
          },
          child: _shell(
            child: Row(
              children: <Widget>[
                Icon(
                  _smartCacheOn ? Icons.wifi_rounded : Icons.bolt_rounded,
                  color: accent,
                  size: 19,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _smartCacheOn
                        ? 'Caché Inteligente Wi-Fi activo (0 datos móviles)'
                        : 'Toca para activar precarga inteligente Wi-Fi',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    }
  }
}

/// Mini estudio interactivo «Compartir momento» dentro del recorrido:
/// permite arrastrar la ventana de recorte 5–30 s en vivo y alternar formato.
class _ShareMomentStudioPreview extends StatefulWidget {
  const _ShareMomentStudioPreview({
    required this.accent,
    required this.phase,
    this.onInteracted,
  });

  final Color accent;
  final double phase;
  final VoidCallback? onInteracted;

  @override
  State<_ShareMomentStudioPreview> createState() =>
      _ShareMomentStudioPreviewState();
}

class _ShareMomentStudioPreviewState extends State<_ShareMomentStudioPreview> {
  double? _manualStart;
  int _modeIndex = 0; // 0 Letras, 1 Canvas, 2 Echo

  static const List<String> _modes = <String>['Letras', 'Canvas', 'Echo'];

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    final slideWave = 0.5 + 0.5 * math.sin(widget.phase * math.pi * 2);
    const windowWidth = 0.42;
    final windowStart = (_manualStart ?? (0.12 + slideWave * 0.34)).clamp(
      0.0,
      1.0 - windowWidth,
    );

    return Container(
      key: const ValueKey('share-moment-studio-preview'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: Colors.white.withValues(alpha: 0.05),
        border: Border.all(
          color: _manualStart != null
              ? accent.withValues(alpha: 0.48)
              : Colors.white.withValues(alpha: 0.14),
          width: 1,
        ),
      ),
      child: Row(
        children: <Widget>[
          // Mini marco vertical 9:16 interactivo (tocar cambia estilo)
          GestureDetector(
            key: const ValueKey('live-demo-share-mode'),
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _modeIndex = (_modeIndex + 1) % _modes.length);
              widget.onInteracted?.call();
            },
            child: Container(
              width: 40,
              height: 56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    accent.withValues(alpha: 0.78),
                    const Color(0xFF262629),
                    const Color(0xFF121214),
                  ],
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.30),
                  width: 0.9,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  SizedBox(
                    height: 12,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: List<Widget>.generate(4, (i) {
                        final h =
                            4.0 +
                            7.0 *
                                (0.5 +
                                    0.5 *
                                        math.sin(
                                          widget.phase * math.pi * 2 + i * 1.15,
                                        ));
                        return Container(
                          width: 3,
                          height: h,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        );
                      }),
                    ),
                  ),
                  Text(
                    _modes[_modeIndex],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 7.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    '9:16',
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.80),
                      fontSize: 7,
                      height: 1.0,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 11),
          // Línea de recorte 5–30 s realmente arrastrable
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.content_cut_rounded, size: 12, color: accent),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _manualStart != null
                            ? 'Clip 0:${(10 + (windowStart * 45).round()).toString().padLeft(2, '0')} · ${_modes[_modeIndex]}'
                            : 'Arrastra el recorte · toca 9:16',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.90),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final totalW = math.max(constraints.maxWidth, 60.0);
                    final leftPx = totalW * windowStart;
                    final boxW = totalW * windowWidth;
                    return GestureDetector(
                      key: const ValueKey('live-demo-share-trim'),
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (details) {
                        final next =
                            ((_manualStart ?? windowStart) +
                                    details.delta.dx / totalW)
                                .clamp(0.0, 1.0 - windowWidth);
                        setState(() => _manualStart = next);
                        widget.onInteracted?.call();
                      },
                      onTapDown: (details) {
                        HapticFeedback.selectionClick();
                        final next =
                            ((details.localPosition.dx - boxW / 2) / totalW)
                                .clamp(0.0, 1.0 - windowWidth);
                        setState(() => _manualStart = next);
                        widget.onInteracted?.call();
                      },
                      child: SizedBox(
                        height: 22,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: List<Widget>.generate(22, (i) {
                                final barH =
                                    4.0 +
                                    8.0 *
                                        (0.5 + 0.5 * math.sin(i * 0.85 + 0.4));
                                return Container(
                                  width: 2.2,
                                  height: barH,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.24),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                );
                              }),
                            ),
                            Positioned(
                              left: leftPx,
                              width: boxW,
                              top: 1,
                              bottom: 1,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  color: accent.withValues(alpha: 0.26),
                                  border: Border.all(color: accent, width: 1.6),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 9),
          // Sello MP4 1080p 60 FPS
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: accent.withValues(alpha: 0.16),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '1080p',
                  style: TextStyle(
                    color: accent,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    height: 1.05,
                  ),
                ),
                Text(
                  '60 FPS',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Banner flotante *Liquid Glass* para los **Consejos Contextuales en Tiempo Real**.
/// Se monta discretamente en `HomePage` y aparece una sola vez cuando el usuario
/// descubre por primera vez pantallas clave (Buscar, Local, Biblioteca o Reproductor).
class InutixContextualCoachBanner extends StatelessWidget {
  const InutixContextualCoachBanner({
    super.key,
    required this.bottomOffset,
    required this.topAligned,
  });

  final double bottomOffset;
  final bool topAligned;

  @override
  Widget build(BuildContext context) {
    final guide = InutixLiveGuideController.instance;
    return ListenableBuilder(
      listenable: guide,
      builder: (context, _) {
        final tip = guide.activeTip;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 340),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            final slide = Tween<Offset>(
              begin: Offset(0, topAligned ? -0.25 : 0.25),
              end: Offset.zero,
            ).animate(animation);
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(position: slide, child: child),
            );
          },
          child: tip == null
              ? const SizedBox.shrink(key: ValueKey('no-contextual-tip'))
              : Align(
                  key: ValueKey('contextual-tip-${tip.id}'),
                  alignment: topAligned
                      ? Alignment.topCenter
                      : Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      topAligned ? MediaQuery.paddingOf(context).top + 12 : 0,
                      14,
                      topAligned ? 0 : bottomOffset,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                math.max(appCardRadiusFor(context), 14.0),
                              ),
                              color: appVisualThemeFor(
                                context,
                              ).surfaceDark.withValues(alpha: 0.96),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.14),
                                width: 1.0,
                              ),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 22,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: tip.accent.withValues(alpha: 0.16),
                                    border: Border.all(
                                      color: tip.accent.withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Icon(
                                    tip.icon,
                                    color: tip.accent,
                                    size: 19,
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        tip.badge,
                                        style: TextStyle(
                                          color: tip.accent,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.2,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        tip.title,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        tip.body,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.78,
                                          ),
                                          fontSize: 12,
                                          height: 1.35,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: <Widget>[
                                          FilledButton(
                                            key: const ValueKey(
                                              'contextual-tip-dismiss',
                                            ),
                                            onPressed: () {
                                              HapticFeedback.selectionClick();
                                              unawaited(
                                                guide.dismissActiveTip(),
                                              );
                                            },
                                            style: FilledButton.styleFrom(
                                              backgroundColor: tip.accent,
                                              foregroundColor: const Color(
                                                0xFF06100C,
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                    vertical: 6,
                                                  ),
                                              minimumSize: Size.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                            ),
                                            child: const Text(
                                              'Entendido',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          TextButton(
                                            key: const ValueKey(
                                              'contextual-tip-disable-all',
                                            ),
                                            onPressed: () {
                                              HapticFeedback.selectionClick();
                                              unawaited(
                                                guide
                                                    .disableAllContextualTips(),
                                              );
                                            },
                                            style: TextButton.styleFrom(
                                              foregroundColor: Colors.white
                                                  .withValues(alpha: 0.55),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 6,
                                                  ),
                                              minimumSize: Size.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            child: const Text(
                                              'No mostrar tips',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

import 'dart:async';
import 'player_lyrics_icon.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../platform_channels/android_screen_channel.dart';
import '../../../../platform_channels/lyrics_presentation_chrome.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/lyrics/lyrics_romanization_service.dart';
import '../../../../services/lyrics/lyrics_translation_service.dart';
import '../../../../services/lyrics/lyrics_service.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/sharing/moment_clip_models.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../domain/entities/lyrics.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/moment_clip_providers.dart';
import '../providers/music_providers.dart';
import '../providers/playback_visual_cache_provider.dart';
import '../providers/spotify_canvas_provider.dart';
import '../providers/video_preview_provider.dart';
import '../skins/skin_mini_players.dart';
import 'lyrics_animation_transition.dart';
import 'lyrics_line_layout.dart';
import 'lyrics_share_preview.dart';
import 'lyrics_text_style_transition.dart';
import 'lyrics_word_timing_text.dart';
import 'mini_player.dart';
import 'moment_share_sheet.dart';
import 'playback_gradient_background.dart';
import 'playback_menu_bottom_sheet.dart';
import 'playback_progress_line.dart';
import '../providers/playback_artwork_provider.dart';
import 'source_image.dart';
import 'spotify_canvas_video.dart';
import 'decorative_progress_transition.dart';
import 'uniform_playback_slider_track_shape.dart';
import 'wavy_playback_seek_bar.dart';

part 'lyrics_page_companion_and_header.dart';
part 'lyrics_page_synced_timeline.dart';
part 'lyrics_page_settings_and_plain.dart';

bool _usesMobileLyricsLayout(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };

double _lyricsCompanionWidthFor(Size size, {required bool mobileLayout}) {
  final preferred = size.width * (mobileLayout ? 0.38 : 0.34);
  final minimum = mobileLayout ? 210.0 : 300.0;
  final maximum = mobileLayout ? 300.0 : 580.0;
  final viewportMaximum = math.max(150.0, size.width * 0.50);
  return math.min(preferred.clamp(minimum, maximum), viewportMaximum);
}

double _lyricsDesktopCompanionGapFor(
  double viewportWidth, {
  required bool mobileLayout,
}) {
  if (mobileLayout) {
    return 0;
  }
  return math.min(80.0, math.max(0.0, (viewportWidth - 1720.0) * 0.40));
}

({double inactive, double active, double plain}) _lyricsTypographyFor(
  BuildContext context,
) {
  final desktop = switch (Theme.of(context).platform) {
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.macOS => true,
    _ => false,
  };
  if (!desktop) {
    return (inactive: 27, active: 28, plain: 25);
  }

  final width = MediaQuery.sizeOf(context).width;
  if (width < 840) {
    return (inactive: 29, active: 30, plain: 27);
  }

  // Scale continuously with the desktop window instead of jumping between
  // three fixed sizes. A maximized 1920 px window gets ~48 px active lyrics,
  // while the cap keeps very wide monitors readable without oversized lines.
  final progress = ((width - 840) / 360).clamp(0.0, 1.0);
  final beyondMediumWindow = math.max(0.0, width - 1200.0);
  final active = (30.0 + (7.0 * progress) + (beyondMediumWindow * 0.015))
      .clamp(30.0, 56.0)
      .toDouble();
  final plain = (27.0 + (6.0 * progress) + (beyondMediumWindow * 0.015))
      .clamp(27.0, 52.0)
      .toDouble();
  return (inactive: active - 1.0, active: active, plain: plain);
}

({
  Color color,
  double innerAlpha,
  double innerBlur,
  double outerAlpha,
  double outerBlur,
})
_lyricsHaloFor(BuildContext context, Color accent) {
  final mobileLayout = _usesMobileLyricsLayout(context);
  final haloColor = accent.computeLuminance() < 0.40
      ? Color.alphaBlend(
          Colors.white.withValues(alpha: mobileLayout ? 0.18 : 0.10),
          accent,
        )
      : accent;
  return (
    color: haloColor,
    // Smaller mobile glyphs and the artwork-derived background need a little
    // more contrast than desktop for the same perceived outer glow. Only the
    // Gaussian shadows are strengthened; the glyph itself remains white.
    innerAlpha: mobileLayout ? 0.48 : 0.30,
    innerBlur: 10,
    outerAlpha: mobileLayout ? 0.24 : 0.14,
    outerBlur: mobileLayout ? 26 : 24,
  );
}

class LyricsPage extends ConsumerStatefulWidget {
  const LyricsPage({
    super.key,
    this.presentationChrome = const LyricsPresentationChrome(),
    this.monotonicClock,
    this.embeddedInSheet = false,
    this.onRequestClose,
    this.onHeaderVerticalDragUpdate,
    this.onHeaderVerticalDragEnd,
  });

  @visibleForTesting
  final LyricsPresentationChrome presentationChrome;

  /// Test seam for advancing the lyric boundary clock without wall-clock
  /// sleeps. Production uses a private [Stopwatch] owned by the timeline.
  @visibleForTesting
  final Duration Function()? monotonicClock;

  /// When embedded inside the full-screen player's interactive lyrics drawer,
  /// omit duplicate video/gradient backgrounds and forward header drag/close
  /// actions directly to the parent drawer controller for locked 120fps motion.
  final bool embeddedInSheet;
  final VoidCallback? onRequestClose;
  final GestureDragUpdateCallback? onHeaderVerticalDragUpdate;
  final GestureDragEndCallback? onHeaderVerticalDragEnd;

  @override
  ConsumerState<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends ConsumerState<LyricsPage>
    with SingleTickerProviderStateMixin {
  static const _mobileLayoutTransitionDuration = Duration(milliseconds: 500);

  final _manualSearchController = TextEditingController();
  final _screenChannel = const AndroidScreenChannel();
  late final AnimationController _mobileLayoutController;
  late final Animation<double> _mobileSideLayoutAnimation;
  String? _lookupIdentity;
  bool _showSimilarLyrics = false;
  String _manualSearchTitle = '';
  LyricsDocument? _romanizationSource;
  Set<LyricsRomanizationLanguage>? _romanizationLanguages;
  Future<RomanizedLyricsView>? _romanizationFuture;
  Future<void> _presentationChromeQueue = Future<void>.value();
  TargetPlatform? _presentationChromePlatform;
  bool _presentationChromeActive = false;
  bool? _mobileLandscapeTarget;
  bool? _mobileLayoutReducedMotion;
  int _mobileLayoutAnimationRevision = 0;
  LyricsDocument? _shareSelectionDocument;
  Set<int> _shareSelectedLines = const {};

  bool get _selectingLines => _shareSelectionDocument != null;

  @override
  void initState() {
    super.initState();
    _mobileLayoutController = AnimationController(
      vsync: this,
      duration: _mobileLayoutTransitionDuration,
    );
    _mobileSideLayoutAnimation = CurvedAnimation(
      parent: _mobileLayoutController,
      curve: Curves.easeInOutCubic,
      reverseCurve: Curves.easeInOutCubic,
    );
    _setKeepScreenOn(true);
  }

  @override
  void dispose() {
    _setKeepScreenOn(false);
    _setPresentationChromeActive(false, platform: _presentationChromePlatform);
    _mobileLayoutController.dispose();
    _manualSearchController.dispose();
    super.dispose();
  }

  void _setKeepScreenOn(bool enabled) {
    if (AppPlatform.isMobile) {
      unawaited(_screenChannel.setKeepScreenOn(enabled));
    }
  }

  void _setPresentationChromeActive(bool active, {TargetPlatform? platform}) {
    final resolvedPlatform = platform ?? _presentationChromePlatform;
    if (resolvedPlatform == null ||
        (_presentationChromeActive == active &&
            (!active || _presentationChromePlatform == resolvedPlatform))) {
      return;
    }

    final previousPlatform = _presentationChromePlatform;
    final wasActive = _presentationChromeActive;
    _presentationChromeActive = active;
    _presentationChromePlatform = resolvedPlatform;

    if (wasActive &&
        active &&
        previousPlatform != null &&
        previousPlatform != resolvedPlatform) {
      _enqueuePresentationChrome(previousPlatform, false);
    }
    _enqueuePresentationChrome(resolvedPlatform, active);
  }

  void _enqueuePresentationChrome(TargetPlatform platform, bool active) {
    _presentationChromeQueue = _presentationChromeQueue.then((_) async {
      try {
        await widget.presentationChrome.setSideModeActive(
          platform: platform,
          active: active,
        );
      } catch (_) {
        // Window chrome is cosmetic and must never make Lyrics unusable.
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mobileLayout = _usesMobileLyricsLayout(context);
    final size = MediaQuery.sizeOf(context);
    final landscapeTarget = mobileLayout && size.width > size.height;
    final reducedMotion =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final previousTarget = _mobileLandscapeTarget;
    final reducedMotionChanged =
        _mobileLayoutReducedMotion != null &&
        _mobileLayoutReducedMotion != reducedMotion;
    _mobileLandscapeTarget = landscapeTarget;
    _mobileLayoutReducedMotion = reducedMotion;

    if (previousTarget == null || reducedMotion) {
      _mobileLayoutAnimationRevision++;
      _mobileLayoutController.stop();
      _mobileLayoutController.value = landscapeTarget ? 1 : 0;
    } else if (previousTarget != landscapeTarget) {
      final revision = ++_mobileLayoutAnimationRevision;
      _mobileLayoutController.stop();
      // Let the first frame at the new size retain the previous arrangement.
      // Otherwise the platform's own rotation animation can consume most of
      // this transition before Flutter presents a frame to the user.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            revision != _mobileLayoutAnimationRevision ||
            _mobileLandscapeTarget != landscapeTarget ||
            _mobileLayoutReducedMotion == true) {
          return;
        }
        unawaited(
          _mobileLayoutController.animateTo(
            landscapeTarget ? 1 : 0,
            curve: Curves.linear,
          ),
        );
      });
    } else if (reducedMotionChanged) {
      _mobileLayoutAnimationRevision++;
      _mobileLayoutController.stop();
      _mobileLayoutController.value = landscapeTarget ? 1 : 0;
    }

    if (!mobileLayout) {
      return;
    }
    _setPresentationChromeActive(
      size.width > size.height,
      platform: Theme.of(context).platform,
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final lookup = ref.watch(currentLyricsLookupProvider);
    final offset = ref.watch(lyricsOffsetControllerProvider);
    final selectedLyrics = ref.watch(selectedLyricsControllerProvider);
    final settings = ref.watch(settingsControllerProvider).value;
    final lyricsTextAlignment =
        settings?.lyricsTextAlignment ?? LyricsTextAlignment.normal;
    final lyricsCentered = lyricsTextAlignment == LyricsTextAlignment.centered;
    final lyricsAnimationStyle =
        settings?.lyricsAnimationStyle ?? LyricsAnimationStyle.smooth;
    final lyricsRomanizationEnabled =
        settings?.lyricsRomanizationEnabled ?? false;
    final lyricsRomanizationLanguages =
        settings?.lyricsRomanizationLanguages ??
        defaultLyricsRomanizationLanguages;
    final miniPlayerMode =
        settings?.miniPlayerMode ??
        defaultMiniPlayerModeForPlatform(Theme.of(context).platform);
    final miniPlayerBackgroundMode =
        settings?.miniPlayerBackgroundMode ?? defaultMiniPlayerBackgroundMode;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final systemLeftInset = math.max(viewPadding.left, mediaPadding.left);
    final systemRightInset = math.max(viewPadding.right, mediaPadding.right);
    final systemBottomInset = math.max(viewPadding.bottom, mediaPadding.bottom);
    final mobileLayout = _usesMobileLyricsLayout(context);
    final mediaSize = MediaQuery.sizeOf(context);
    final landscape = mediaSize.width > mediaSize.height;
    final showSideCompanion = mobileLayout ? landscape : true;
    final hasActivePlayback = ref.watch(
      playerControllerProvider.select(
        (player) => hasMiniPlayerPlayback(player.value),
      ),
    );
    final showBottomMiniPlayer =
        !mobileLayout && !showSideCompanion && hasActivePlayback;
    final sideCompanionGap = showSideCompanion
        ? _lyricsDesktopCompanionGapFor(
            mediaSize.width,
            mobileLayout: mobileLayout,
          )
        : 0.0;
    final sideLayoutWidth = showSideCompanion && !mobileLayout
        ? math.min(mediaSize.width, 1720.0 + sideCompanionGap)
        : mediaSize.width;
    final sideLayoutWidthFactor = sideLayoutWidth / mediaSize.width;
    final companionLayoutSize = mobileLayout
        ? Size(
            math.max(mediaSize.width, mediaSize.height),
            math.min(mediaSize.width, mediaSize.height),
          )
        : Size(sideLayoutWidth, mediaSize.height);
    final companionWidth = _lyricsCompanionWidthFor(
      companionLayoutSize,
      mobileLayout: mobileLayout,
    );
    // Base mobile sizing on the orientation-independent long/short sides. The
    // outgoing companion therefore keeps its landscape width while portrait
    // clips it away instead of visibly snapping to a narrower width first.
    final animatedMobileCompanionWidth = math.min(
      math.max(210.0, companionWidth),
      math.min(mediaSize.width, mediaSize.height),
    );
    final animatedMobileCompanionSlotWidth = math.min(
      animatedMobileCompanionWidth,
      math.max(0.0, mediaSize.width - 150),
    );
    final miniPlayerHeight = miniPlayerHeightFor(context, mode: miniPlayerMode);
    final bottomChromeHeight = !mobileLayout && showBottomMiniPlayer
        ? miniPlayerHeight
        : 0.0;
    _syncLookup(lookup);
    if (_selectingLines &&
        !identical(
          ref.watch(currentLyricsDocumentProvider),
          _shareSelectionDocument,
        )) {
      _shareSelectionDocument = null;
      _shareSelectedLines = const {};
    }

    final lyricsPresentation = lookup == null
        ? _LyricsMessage(
            icon: Icons.lyrics_outlined,
            message: strings.noPlayback,
          )
        : _showSimilarLyrics
        ? _buildSimilarLyrics(lookup)
        : selectedLyrics != null
        ? _buildLyrics(
            selectedLyrics,
            offset,
            lyricsCentered,
            lyricsAnimationStyle,
            lyricsRomanizationEnabled,
            lyricsRomanizationLanguages,
          )
        : ref
              .watch(lyricsProvider(lookup))
              .when(
                loading: () => _LyricsMessage(
                  icon: Icons.manage_search_rounded,
                  message: strings.lyricsLoading,
                  loading: true,
                ),
                error: (error, _) {
                  final noInternet = error is LyricsConnectionException;
                  return _LyricsMessage(
                    icon: noInternet
                        ? Icons.wifi_off_rounded
                        : Icons.cloud_off_rounded,
                    message: noInternet
                        ? strings.lyricsNoInternet
                        : strings.lyricsLoadError,
                    actionLabel: strings.retry,
                    onAction: () => ref.invalidate(lyricsProvider(lookup)),
                  );
                },
                data: (lyrics) => _buildLyrics(
                  lyrics,
                  offset,
                  lyricsCentered,
                  lyricsAnimationStyle,
                  lyricsRomanizationEnabled,
                  lyricsRomanizationLanguages,
                ),
              );

    final lyricsContentLayer = _buildLyricsContentLayer(
      content: lyricsPresentation,
      mobileLayout: mobileLayout,
    );

    final backdropOpacity = (settings?.lyricsBackdropOpacity ?? 0.3)
        .clamp(0.15, 0.95)
        .toDouble();
    final headerWidget = _LyricsHeader(
      lookup: lookup,
      onClose: widget.onRequestClose,
      onHeaderVerticalDragUpdate: widget.onHeaderVerticalDragUpdate,
      onHeaderVerticalDragEnd: widget.onHeaderVerticalDragEnd,
    );

    final bodyStack = Stack(
      fit: StackFit.expand,
      children: [
        if (!widget.embeddedInSheet) ...[
          const PlayerPlaybackGradientBackground(),
          if (!AppPlatform.isFlutterTest &&
              AppPlatform.supportsRemoteArtworkVideo)
            const Positioned.fill(
              child: IgnorePointer(child: _LyricsCanvasBackground()),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: backdropOpacity),
            ),
          ),
        ] else
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF090D12).withValues(
                    alpha: (backdropOpacity + 0.06).clamp(0.15, 0.96),
                  ),
                  const Color(0xFF070A0E).withValues(alpha: backdropOpacity),
                  const Color(0xFF05070A).withValues(
                    alpha: (backdropOpacity + 0.10).clamp(0.20, 0.98),
                  ),
                ],
              ),
            ),
          ),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: systemBottomInset + bottomChromeHeight,
            ),
            child: mobileLayout
                ? _LyricsMobileOrientationLayout(
                    landscape: landscape,
                    animation: _mobileSideLayoutAnimation,
                    companionWidth: animatedMobileCompanionWidth,
                    companionSlotWidth: animatedMobileCompanionSlotWidth,
                    header: headerWidget,
                    companion: const _LyricsPlaybackCompanion(
                      mobileLayout: true,
                    ),
                    content: lyricsContentLayer,
                  )
                : Column(
                    children: [
                      if (!showSideCompanion) headerWidget,
                      Expanded(
                        child: FractionallySizedBox(
                          key: const ValueKey('lyrics-side-layout-frame'),
                          widthFactor: sideLayoutWidthFactor,
                          alignment: Alignment.center,
                          child: Row(
                            children: [
                              if (showSideCompanion)
                                SizedBox(
                                  key: const ValueKey('lyrics-companion-width'),
                                  width: companionWidth,
                                  child: const _LyricsPlaybackCompanion(
                                    mobileLayout: false,
                                  ),
                                ),
                              if (showSideCompanion)
                                SizedBox(
                                  key: const ValueKey(
                                    'lyrics-desktop-companion-gap',
                                  ),
                                  width: sideCompanionGap,
                                ),
                              Expanded(
                                key: const ValueKey('lyrics-content-region'),
                                child: lyricsContentLayer,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        if (!mobileLayout)
          Positioned(
            top: math.max(viewPadding.top, mediaPadding.top) + 12,
            right: systemRightInset + 12,
            // Anchor the desktop controls to the viewport, not the centered,
            // width-limited lyrics panel (including on ultrawide displays).
            child: _buildLyricsToolbar(mobileLayout: false),
          ),
        if (!mobileLayout && showBottomMiniPlayer && !widget.embeddedInSheet)
          Positioned(
            left: systemLeftInset,
            right: systemRightInset,
            bottom: systemBottomInset,
            child:
                // Under a cloned interface the lyrics dock keeps the
                // faithful per-app mini bar instead of the native one with
                // its user-configured particle effects.
                (settings?.interfaceTheme ?? AppInterfaceTheme.original) ==
                    AppInterfaceTheme.original
                ? SizedBox(
                    key: const ValueKey('lyrics-player-dock'),
                    height: bottomChromeHeight,
                    child: MiniPlayer(
                      mode: miniPlayerMode,
                      backgroundMode: miniPlayerBackgroundMode,
                      onOpenPlayer: () => Navigator.of(context).pop(),
                    ),
                  )
                : Theme(
                    data: Theme.of(context).copyWith(
                      brightness: Brightness.dark,
                    ),
                    child: SkinnedMiniPlayer(
                      skin:
                          settings?.interfaceTheme ??
                          AppInterfaceTheme.original,
                      onTapOpenPlayer: () => Navigator.of(context).pop(),
                    ),
                  ),
          ),
        if (_selectingLines)
          Positioned(
            left: systemLeftInset + 12,
            right: systemRightInset + 12,
            bottom: systemBottomInset + bottomChromeHeight + 12,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: _buildLineSelectionBar(strings),
              ),
            ),
          ),
      ],
    );

    if (widget.embeddedInSheet) {
      return Scaffold(backgroundColor: Colors.transparent, body: bodyStack);
    }

    return PopScope(
      canPop: !_selectingLines,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectingLines) _cancelLineSelection();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF030504),
        body: bodyStack,
      ),
    );
  }

  Widget _buildLineSelectionBar(AppStrings strings) {
    return Material(
      key: const ValueKey('lyrics-line-selection-bar'),
      color: const Color(0xF21B1E23),
      elevation: 8,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 340 ||
                MediaQuery.textScalerOf(context).scale(14) > 20;
            return Row(
              children: [
                IconButton(
                  key: const ValueKey('lyrics-line-selection-cancel'),
                  tooltip: strings.cancel,
                  color: Colors.white,
                  onPressed: _cancelLineSelection,
                  icon: const Icon(Icons.close_rounded),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    strings.lyricsShareSelectedCount(
                      _shareSelectedLines.length,
                    ),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (ref.watch(momentClipExportServiceProvider).isSupported &&
                    (_shareSelectionDocument?.hasSyncedLyrics ?? false)) ...[
                  if (compact)
                    IconButton.outlined(
                      key: const ValueKey('lyrics-line-selection-moment'),
                      tooltip: strings.shareMoment,
                      color: Colors.white,
                      onPressed: _shareSelectedLines.isEmpty
                          ? null
                          : _shareSelectedLinesAsMoment,
                      icon: const Icon(Icons.movie_creation_outlined),
                    )
                  else
                    OutlinedButton.icon(
                      key: const ValueKey('lyrics-line-selection-moment'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                      ),
                      onPressed: _shareSelectedLines.isEmpty
                          ? null
                          : _shareSelectedLinesAsMoment,
                      icon: const Icon(Icons.movie_creation_outlined, size: 18),
                      label: Text(strings.shareSelectedLinesClip),
                    ),
                  const SizedBox(width: 8),
                ],
                if (compact)
                  IconButton.filled(
                    key: const ValueKey('lyrics-line-selection-share'),
                    tooltip: strings.lyricsShareTitle,
                    onPressed: _shareSelectedLines.isEmpty
                        ? null
                        : _previewSelectedLines,
                    icon: const Icon(Icons.ios_share_rounded),
                  )
                else
                  FilledButton.icon(
                    key: const ValueKey('lyrics-line-selection-share'),
                    onPressed: _shareSelectedLines.isEmpty
                        ? null
                        : _previewSelectedLines,
                    icon: const Icon(Icons.ios_share_rounded, size: 18),
                    label: Text(strings.lyricsShareTitle),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _cancelLineSelection() {
    setState(() {
      _shareSelectionDocument = null;
      _shareSelectedLines = const {};
    });
  }

  List<String> _shareLinesFor(LyricsDocument lyrics) => lyrics.lines.isNotEmpty
      ? lyrics.lines.map((line) => line.text).toList(growable: false)
      : (lyrics.plainLyrics?.trim() ?? '').split('\n');

  void _toggleLineSelection(LyricsDocument lyrics, int index) {
    final lines = _shareLinesFor(lyrics);
    if (index < 0 || index >= lines.length || lines[index].trim().isEmpty) {
      return;
    }
    final selected = identical(lyrics, _shareSelectionDocument)
        ? _shareSelectedLines
        : const <int>{};
    if (!selected.contains(index) && selected.length >= 5) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text(ref.read(appStringsProvider).lyricsShareLimit)),
      );
      return;
    }
    setState(() {
      _shareSelectionDocument = lyrics;
      _shareSelectedLines = Set.unmodifiable(
        selected.contains(index)
            ? (Set<int>.of(selected)..remove(index))
            : {...selected, index},
      );
    });
  }

  Future<void> _previewSelectedLines() async {
    final lyrics = _shareSelectionDocument;
    if (lyrics == null || _shareSelectedLines.isEmpty) return;
    final lines = _shareLinesFor(lyrics);
    final indices = _shareSelectedLines.toList()..sort();
    final snapshot = ref.read(playerControllerProvider).value;
    final artwork = ref.read(playbackArtworkProvider);
    await showLyricsSharePreview(
      context: context,
      data: LyricsShareCardData(
        title: snapshot?.title?.trim().isNotEmpty == true
            ? snapshot!.title!
            : lyrics.trackName,
        artist: snapshot?.artist?.trim().isNotEmpty == true
            ? snapshot!.artist!
            : lyrics.artistName,
        lines: [for (final index in indices) lines[index].trim()],
        artworkSource: artwork.source,
        artworkFallbackSource: artwork.fallback,
      ),
    );
  }

  Widget _buildLyricsContentLayer({
    required Widget content,
    required bool mobileLayout,
  }) {
    if (!mobileLayout) {
      return content;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        if (!_selectingLines)
          Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8, right: 12),
              child: _buildLyricsToolbar(mobileLayout: true),
            ),
          ),
      ],
    );
  }

  Widget _buildLyricsToolbar({required bool mobileLayout}) {
    final strings = ref.watch(appStringsProvider);
    return Row(
      key: const ValueKey('lyrics-overlay-toolbar'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _LyricsRoundButton(
          buttonKey: const ValueKey('lyrics-settings-button'),
          icon: Icons.settings_rounded,
          tooltip: strings.lyricsSettings,
          onPressed: _showLyricsSettings,
        ),
        if (!mobileLayout) ...[
          const SizedBox(width: 8),
          _LyricsRoundButton(
            buttonKey: const ValueKey('lyrics-exit-button'),
            icon: Icons.close_rounded,
            tooltip: strings.choose('Salir de Letras', 'Exit Lyrics'),
            onPressed: () {
              final onClose = widget.onRequestClose;
              if (onClose != null) {
                onClose();
              } else {
                unawaited(Navigator.of(context).maybePop());
              }
            },
          ),
        ],
      ],
    );
  }

  Future<void> _showLyricsSettings() async {
    final action = await showPlaybackMenuBottomSheet<_LyricsSettingsAction>(
      context: context,
      useRootNavigator: true,
      builder: (menuContext) => _LyricsSettingsMenu(
        onSelectLines: () =>
            Navigator.of(menuContext).pop(_LyricsSettingsAction.selectLines),
        onShareMoment: () =>
            Navigator.of(menuContext).pop(_LyricsSettingsAction.shareMoment),
      ),
    );
    if (!mounted || action == null) return;
    if (action == _LyricsSettingsAction.shareMoment) {
      await _openShareMomentFromLyrics();
      return;
    }
    final lyrics = ref.read(currentLyricsDocumentProvider);
    if (lyrics == null || lyrics.instrumental || !lyrics.hasContent) return;
    setState(() {
      _shareSelectionDocument = lyrics;
      _shareSelectedLines = const {};
    });
  }

  Future<void> _shareSelectedLinesAsMoment() async {
    final lyrics = _shareSelectionDocument;
    if (lyrics == null ||
        _shareSelectedLines.isEmpty ||
        !lyrics.hasSyncedLyrics) {
      return;
    }
    final indices = _shareSelectedLines.toList()..sort();
    final firstIdx = indices.first.clamp(0, lyrics.lines.length - 1);
    final lastIdx = indices.last.clamp(0, lyrics.lines.length - 1);
    final start = lyrics.lines[firstIdx].timestamp;
    final rawEnd = lastIdx + 1 < lyrics.lines.length
        ? lyrics.lines[lastIdx + 1].timestamp
        : lyrics.lines[lastIdx].timestamp + const Duration(seconds: 5);
    final duration = rawEnd - start;
    await _openShareMomentFromLyrics(
      initialStart: start,
      initialDuration: duration,
    );
  }

  Future<void> _openShareMomentFromLyrics({
    Duration? initialStart,
    Duration? initialDuration,
  }) async {
    final snapshot = ref.read(playerControllerProvider).value;
    if (snapshot == null ||
        snapshot.status == PlayerStatus.idle ||
        snapshot.status == PlayerStatus.failed) {
      return;
    }
    final visualCache = ref.read(playbackVisualCacheProvider);
    final artwork = ref.read(playbackArtworkProvider);
    final artworkSource = artwork.source ?? snapshot.thumbnailUrl;
    final visualIdentity =
        snapshot.trackId ??
        snapshot.sourceUrl ??
        '${snapshot.title ?? ''}|${snapshot.artist ?? ''}';
    final settings = ref.read(settingsControllerProvider).value;
    var momentVisualStyle = (settings?.spotifyCanvasEnabled ?? false)
        ? MomentVisualStyle.canvas
        : (settings?.appleAnimatedArtworkEnabled ?? false)
        ? MomentVisualStyle.animatedCover
        : MomentVisualStyle.hdCover;
    Uri? playableUri;

    Uri? lookupAppleAnimated() {
      final viewport = MediaQuery.sizeOf(context);
      final appleQuery = (
        title: snapshot.title ?? '',
        artist: snapshot.artist ?? '',
        album: snapshot.album ?? '',
        preferVertical: viewport.height >= viewport.width,
      );
      final peeked = ref
          .read(appleAnimatedArtworkResolverProvider)
          .peekCached(
            AppleAnimatedArtworkTrack(
              title: appleQuery.title,
              artist: appleQuery.artist,
              album: appleQuery.album,
              duration: Duration.zero,
              preferVertical: appleQuery.preferVertical,
            ),
          )
          .url;
      final appleUrl =
          peeked ?? ref.read(appleAnimatedArtworkUrlProvider(appleQuery)).value;
      if (appleUrl == null) return null;
      return visualCache.cachedVideoFileSync(visualIdentity, appleUrl) ??
          appleUrl;
    }

    if (momentVisualStyle == MomentVisualStyle.canvas) {
      final canvasTrack = SpotifyCanvasTrack(
        snapshot.title ?? '',
        snapshot.artist ?? '',
        snapshot.duration ?? Duration.zero,
      );
      final spotifyCanvasUrl = ref
          .read(spotifyCanvasUrlProvider(canvasTrack))
          .value;
      final fallbackVideoUrl = spotifyCanvasUrl == null
          ? ref
                .read(
                  trackVideoPreviewProvider((
                    title: snapshot.title ?? '',
                    artist: snapshot.artist ?? '',
                    videoId: snapshot.trackId,
                  )),
                )
                .value
                ?.videoUrl
          : null;
      final effectiveVideoUrl = spotifyCanvasUrl ?? fallbackVideoUrl;
      playableUri =
          (effectiveVideoUrl != null
              ? visualCache.videoFileFor(visualIdentity, effectiveVideoUrl)
              : null) ??
          effectiveVideoUrl;
      if (playableUri == null) {
        final appleFallback = lookupAppleAnimated();
        if (appleFallback != null) {
          playableUri = appleFallback;
          momentVisualStyle = MomentVisualStyle.animatedCover;
        }
      }
    } else if (momentVisualStyle == MomentVisualStyle.animatedCover) {
      playableUri = lookupAppleAnimated();
    }

    if (playableUri == null &&
        (momentVisualStyle == MomentVisualStyle.canvas ||
            momentVisualStyle == MomentVisualStyle.animatedCover)) {
      momentVisualStyle = MomentVisualStyle.hdCover;
    }

    await showMomentShareSheet(
      context: context,
      initialMode: MomentClipMode.lyrics,
      visualStyle: momentVisualStyle,
      videoUri: playableUri,
      artworkSource: artworkSource,
      artworkFallbackSource: artwork.fallback,
      accentColor: ref.read(playbackArtworkColorProvider),
      initialStart: initialStart,
      initialDuration: initialDuration,
    );
  }

  Widget _buildLyrics(
    LyricsDocument? lyrics,
    Duration offset,
    bool lyricsCentered,
    LyricsAnimationStyle lyricsAnimationStyle,
    bool lyricsRomanizationEnabled,
    Set<LyricsRomanizationLanguage> lyricsRomanizationLanguages,
  ) {
    final strings = ref.watch(appStringsProvider);
    if (ref
            .watch(settingsControllerProvider)
            .value
            ?.enabledLyricsProviders
            .isEmpty ==
        true) {
      return _LyricsMessage(
        icon: Icons.lyrics_outlined,
        message: strings.lyricsProvidersDisabledHint,
      );
    }
    if (lyrics == null) {
      return _LyricsMessage(
        icon: Icons.search_off_rounded,
        message: strings.lyricsNotFound,
        actionLabel: strings.similarLyrics,
        actionIcon: Icons.manage_search_rounded,
        onAction: () => setState(() => _showSimilarLyrics = true),
      );
    }
    final sourceFooter = strings.lyricsSourceForProvider(lyrics.provider);
    if (lyrics.instrumental) {
      return _LyricsMessage(
        icon: Icons.piano_rounded,
        message: strings.lyricsInstrumental,
        footer: sourceFooter,
      );
    }
    if (ref.watch(settingsControllerProvider).value?.lyricsTranslationEnabled ==
        true) {
      final result = ref.watch(currentLyricsTranslationProvider).asData?.value;
      final translated = result?.alreadyInTargetLanguage == false
          ? result
          : null;
      return _buildLyricsContent(
        lyrics,
        offset: offset,
        lyricsCentered: lyricsCentered,
        lyricsAnimationStyle: lyricsAnimationStyle,
        sourceFooter: translated == null
            ? sourceFooter
            : '$sourceFooter\n${strings.lyricsTranslationAttribution}',
        translated: translated,
      );
    }
    final romanizationFuture =
        lyricsRomanizationEnabled && lyricsRomanizationLanguages.isNotEmpty
        ? _romanizedLyrics(lyrics, lyricsRomanizationLanguages)
        : null;
    return FutureBuilder<RomanizedLyricsView>(
      future: romanizationFuture,
      builder: (context, snapshot) => _buildLyricsContent(
        lyrics,
        offset: offset,
        lyricsCentered: lyricsCentered,
        lyricsAnimationStyle: lyricsAnimationStyle,
        sourceFooter: sourceFooter,
        romanized:
            lyricsRomanizationEnabled &&
                snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null,
      ),
    );
  }

  Future<RomanizedLyricsView> _romanizedLyrics(
    LyricsDocument lyrics,
    Set<LyricsRomanizationLanguage> languages,
  ) {
    final sameLanguages =
        _romanizationLanguages?.length == languages.length &&
        _romanizationLanguages?.containsAll(languages) == true;
    if (identical(_romanizationSource, lyrics) &&
        sameLanguages &&
        _romanizationFuture != null) {
      return _romanizationFuture!;
    }
    _romanizationSource = lyrics;
    _romanizationLanguages = Set.unmodifiable(languages);
    final future = ref
        .read(lyricsRomanizationServiceProvider)
        .romanizeDocument(lyrics, languages);
    _romanizationFuture = future;
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          if (identical(_romanizationFuture, future)) {
            _romanizationSource = null;
            _romanizationLanguages = null;
            _romanizationFuture = null;
          }
        },
      ),
    );
    return future;
  }

  Widget _buildLyricsContent(
    LyricsDocument lyrics, {
    required Duration offset,
    required bool lyricsCentered,
    required LyricsAnimationStyle lyricsAnimationStyle,
    required String sourceFooter,
    RomanizedLyricsView? romanized,
    TranslatedLyricsView? translated,
  }) {
    if (lyrics.lines.isNotEmpty) {
      return _SyncedLyricsTimeline(
        lines: lyrics.lines,
        romanizedLines: translated?.syncedLines ?? romanized?.syncedLines,
        isTranslation: translated != null,
        offset: offset,
        sourceFooter: sourceFooter,
        lyricsCentered: lyricsCentered,
        animationStyle: lyricsAnimationStyle,
        monotonicClock: widget.monotonicClock,
        selectingLines: identical(lyrics, _shareSelectionDocument),
        selectedLines: identical(lyrics, _shareSelectionDocument)
            ? _shareSelectedLines
            : const {},
        onSelectLine: (index) => _toggleLineSelection(lyrics, index),
      );
    }

    final plainLyrics = lyrics.plainLyrics?.trim();
    if (plainLyrics != null && plainLyrics.isNotEmpty) {
      return _PlainLyricsView(
        lyrics: plainLyrics,
        romanizedLyrics:
            translated?.plainLyrics ?? romanized?.plainLyrics?.trim(),
        isTranslation: translated != null,
        sourceFooter: sourceFooter,
        lyricsCentered: lyricsCentered,
        selectingLines: identical(lyrics, _shareSelectionDocument),
        selectedLines: identical(lyrics, _shareSelectionDocument)
            ? _shareSelectedLines
            : const {},
        onSelectLine: (index) => _toggleLineSelection(lyrics, index),
      );
    }
    return _LyricsMessage(
      icon: Icons.search_off_rounded,
      message: ref.watch(appStringsProvider).lyricsNotFound,
      actionLabel: ref.watch(appStringsProvider).similarLyrics,
      actionIcon: Icons.manage_search_rounded,
      onAction: () => setState(() => _showSimilarLyrics = true),
    );
  }

  Widget _buildSimilarLyrics(LyricsLookup lookup) {
    final strings = ref.watch(appStringsProvider);
    final manualRequest = _manualSearchTitle.isEmpty
        ? null
        : (title: _manualSearchTitle, context: lookup);
    final candidates = manualRequest == null
        ? ref.watch(similarLyricsProvider(lookup))
        : ref.watch(manualLyricsSearchProvider(manualRequest));
    return Column(
      key: const ValueKey('similar-lyrics-panel'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('similar-lyrics-back'),
                tooltip: strings.backToLyrics,
                color: AppColors.downloadAccentFor(context),
                onPressed: () => setState(() => _showSimilarLyrics = false),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.similarLyrics,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      strings.chooseSimilarLyrics,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.58),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: TextField(
            key: const ValueKey('manual-lyrics-search-field'),
            controller: _manualSearchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _submitManualLyricsSearch(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
            decoration: InputDecoration(
              hintText: strings.manualLyricsSearchHint,
              hintStyle: TextStyle(
                color: Colors.white.withValues(alpha: 0.46),
                fontWeight: FontWeight.w700,
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                color: AppColors.downloadAccentFor(context),
              ),
              suffixIcon: IconButton(
                key: ValueKey(
                  _manualSearchTitle.isEmpty
                      ? 'manual-lyrics-search-submit'
                      : 'manual-lyrics-search-clear',
                ),
                tooltip: _manualSearchTitle.isEmpty
                    ? strings.manualLyricsSearchAction
                    : strings.backToLyrics,
                onPressed: _manualSearchTitle.isEmpty
                    ? _submitManualLyricsSearch
                    : _clearManualLyricsSearch,
                icon: Icon(
                  _manualSearchTitle.isEmpty
                      ? Icons.arrow_forward_rounded
                      : Icons.close_rounded,
                  color: AppColors.downloadAccentFor(context),
                ),
              ),
              filled: true,
              fillColor: Colors.black.withValues(alpha: 0.5),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 13,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.1),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: AppColors.downloadAccentFor(context),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: candidates.when(
            loading: () => _LyricsMessage(
              icon: Icons.manage_search_rounded,
              message: strings.similarLyricsLoading,
              loading: true,
            ),
            error: (error, _) {
              final noInternet = error is LyricsConnectionException;
              return _LyricsMessage(
                icon: noInternet
                    ? Icons.wifi_off_rounded
                    : Icons.cloud_off_rounded,
                message: noInternet
                    ? strings.lyricsNoInternet
                    : strings.lyricsLoadError,
                actionLabel: strings.retry,
                onAction: () => manualRequest == null
                    ? ref.invalidate(similarLyricsProvider(lookup))
                    : ref.invalidate(manualLyricsSearchProvider(manualRequest)),
              );
            },
            data: (items) {
              if (items.isEmpty) {
                return _LyricsMessage(
                  icon: Icons.search_off_rounded,
                  message: strings.similarLyricsEmpty,
                );
              }
              return _SimilarLyricsList(
                candidates: items,
                onSelected: (candidate) {
                  ref
                      .read(selectedLyricsControllerProvider.notifier)
                      .select(candidate.document);
                  setState(() {
                    _showSimilarLyrics = false;
                  });
                },
              );
            },
          ),
        ),
      ],
    );
  }

  void _syncLookup(LyricsLookup? lookup) {
    final nextIdentity = lookup == null
        ? null
        : (lookup.sourceId?.trim().isNotEmpty ?? false)
        ? 'source:${lookup.sourceId!.trim()}'
        : '${lookup.title.trim().toLowerCase()}\u0000'
              '${lookup.artist.trim().toLowerCase()}';
    if (nextIdentity == _lookupIdentity) {
      return;
    }
    _lookupIdentity = nextIdentity;
    _shareSelectionDocument = null;
    _shareSelectedLines = const {};
    _showSimilarLyrics = false;
    _manualSearchTitle = '';
    if (_manualSearchController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _lookupIdentity == nextIdentity) {
          _manualSearchController.clear();
        }
      });
    }
  }

  void _submitManualLyricsSearch() {
    final title = _manualSearchController.text.trim();
    if (title.isEmpty || title == _manualSearchTitle) {
      return;
    }
    setState(() => _manualSearchTitle = title);
  }

  void _clearManualLyricsSearch() {
    _manualSearchController.clear();
    if (_manualSearchTitle.isEmpty) {
      return;
    }
    setState(() => _manualSearchTitle = '');
  }
}

/// Applies the new orientation's geometry once, then animates only composited
/// opacity/translation layers. This avoids remeasuring every lyric line on
/// each frame while its available width changes.

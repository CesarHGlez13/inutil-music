part of 'player_panel.dart';

/// Full-screen edge-to-edge Spotify Canvas player layout:
/// looping muted video fills 100% of the viewport behind a Spotify-style
/// top bar, floating live synced lyric line, mini cover + title + circular
/// favorite button, crisp white timeline, large white circular play/pause
/// button, device/share/queue bar, and a bottom "Muestra de la letra" card.
class _SpotifyFullscreenCanvasPlayer extends ConsumerStatefulWidget {
  const _SpotifyFullscreenCanvasPlayer({
    super.key,
    required this.snapshot,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.visualIdentity,
    required this.trackTransitionsEnabled,
    this.transitioning = false,
    this.animatedArtworkEnabled = true,
    this.spotifyCanvasEnabled = false,
    this.appleAnimatedArtworkEnabled = false,
    this.visualEngineKind = PlayerVisualEngineKind.hdCover,
    this.visualTransitionStyle = PlayerVisualTransitionStyle.blurMorph,
    this.trackTransitionDirection = 1,
    this.forceReloadNonce = 0,
    required this.canvasUrl,
    this.canvasCanonicalKey,
    this.isResolvingCanvas = false,
    this.isResolvingArtwork = false,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.hasTrack,
    required this.isFavorite,
    required this.savedTrackId,
    required this.hasError,
    required this.errorText,
    required this.queueVisible,
    required this.onToggleQueue,
    required this.onCollapse,
    required this.onOpenLyrics,
    required this.onOpenSearch,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final String visualIdentity;
  final bool trackTransitionsEnabled;
  final bool transitioning;
  final bool animatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final bool appleAnimatedArtworkEnabled;
  final PlayerVisualEngineKind visualEngineKind;
  final PlayerVisualTransitionStyle visualTransitionStyle;
  final int trackTransitionDirection;
  final int forceReloadNonce;
  final Uri? canvasUrl;
  final String? canvasCanonicalKey;
  final bool isResolvingCanvas;
  final bool isResolvingArtwork;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final bool hasTrack;
  final bool isFavorite;
  final String? savedTrackId;
  final bool hasError;
  final String? errorText;
  final bool queueVisible;
  final VoidCallback onToggleQueue;
  final VoidCallback? onCollapse;
  final VoidCallback onOpenLyrics;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final AppStrings strings;

  @override
  ConsumerState<_SpotifyFullscreenCanvasPlayer> createState() =>
      _SpotifyFullscreenCanvasPlayerState();
}

class _SpotifyFullscreenCanvasPlayerState
    extends ConsumerState<_SpotifyFullscreenCanvasPlayer>
    with SingleTickerProviderStateMixin {
  static final Set<_SpotifyFullscreenCanvasPlayerState> _mountedInstances = {};

  static bool closeActiveInlineLyricsDrawer() {
    for (final instance in _mountedInstances.toList()) {
      if (instance.mounted && instance.isLyricsOpen) {
        instance.closeLyricsDrawer();
        return true;
      }
    }
    return false;
  }

  late final AnimationController _lyricsController;
  bool _lyricsSheetOpenFlag = false;
  double _viewportHeight = 760.0;
  LocalHistoryEntry? _lyricsHistoryEntry;
  bool _ignoreLyricsHistoryRemoval = false;

  bool get isLyricsOpen => _lyricsController.value > 0.05;

  @override
  void initState() {
    super.initState();
    _mountedInstances.add(this);
    _lyricsController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    _lyricsController.addListener(_syncLyricsOpenFlag);
  }

  void _syncLyricsOpenFlag() {
    final open = _lyricsController.value > 0.05;
    if (open != _lyricsSheetOpenFlag && mounted) {
      setState(() => _lyricsSheetOpenFlag = open);
      if (open) {
        _ensureLyricsHistoryEntry();
      } else {
        _removeLyricsHistoryEntry();
      }
    }
  }

  void _ensureLyricsHistoryEntry() {
    if (_lyricsHistoryEntry != null || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (identical(_lyricsHistoryEntry, entry)) {
          _lyricsHistoryEntry = null;
        }
        if (!mounted || _ignoreLyricsHistoryRemoval) return;
        if (isLyricsOpen) {
          closeLyricsDrawer();
        }
      },
    );
    _lyricsHistoryEntry = entry;
    route.addLocalHistoryEntry(entry);
  }

  void _removeLyricsHistoryEntry() {
    final entry = _lyricsHistoryEntry;
    if (entry == null) return;
    _lyricsHistoryEntry = null;
    _ignoreLyricsHistoryRemoval = true;
    try {
      entry.remove();
    } finally {
      _ignoreLyricsHistoryRemoval = false;
    }
  }

  @override
  void dispose() {
    _mountedInstances.remove(this);
    _removeLyricsHistoryEntry();
    _lyricsController.removeListener(_syncLyricsOpenFlag);
    _lyricsController.dispose();
    super.dispose();
  }

  void handleLyricsDragUpdate(double deltaDy) {
    if (deltaDy == 0) return;
    final height = _viewportHeight > 120.0 ? _viewportHeight : 760.0;
    _lyricsController.value =
        (_lyricsController.value - (deltaDy / height)).clamp(0.0, 1.0);
  }

  void handleLyricsDragEnd(double velocityDy) {
    if (velocityDy < -280) {
      openLyricsDrawer();
    } else if (velocityDy > 280) {
      closeLyricsDrawer();
    } else if (_lyricsController.value > 0.28) {
      openLyricsDrawer();
    } else {
      closeLyricsDrawer();
    }
  }

  void openLyricsDrawer() {
    final remaining = (1.0 - _lyricsController.value).clamp(0.0, 1.0);
    final ms = (180 + remaining * 160).round();
    _lyricsController.animateTo(
      1.0,
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
    );
  }

  void closeLyricsDrawer() {
    final remaining = _lyricsController.value.clamp(0.0, 1.0);
    final ms = (160 + remaining * 150).round();
    _lyricsController.animateTo(
      0.0,
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
    );
  }

  PlayerSnapshot get snapshot => widget.snapshot;
  String? get artworkSource => widget.artworkSource;
  String? get artworkFallbackSource => widget.artworkFallbackSource;
  String get visualIdentity => widget.visualIdentity;
  bool get trackTransitionsEnabled => widget.trackTransitionsEnabled;
  bool get animatedArtworkEnabled => widget.animatedArtworkEnabled;
  Uri? get canvasUrl => widget.canvasUrl;
  bool get isResolvingCanvas => widget.isResolvingCanvas;
  bool get isResolvingArtwork => widget.isResolvingArtwork;
  Duration get videoStartOffset => widget.videoStartOffset;
  Duration get videoDurationHint => widget.videoDurationHint;
  bool get hasTrack => widget.hasTrack;
  bool get isFavorite => widget.isFavorite;
  String? get savedTrackId => widget.savedTrackId;
  bool get hasError => widget.hasError;
  String? get errorText => widget.errorText;
  bool get queueVisible => widget.queueVisible;
  VoidCallback get onToggleQueue => widget.onToggleQueue;
  VoidCallback? get onCollapse => widget.onCollapse;
  VoidCallback get onOpenLyrics => widget.onOpenLyrics;
  VoidCallback? get onOpenSearch => widget.onOpenSearch;
  VoidCallback? get onOpenArtist => widget.onOpenArtist;
  VoidCallback? get onOpenAlbum => widget.onOpenAlbum;
  AppStrings get strings => widget.strings;

  Widget _buildAudioEffectsButton(
    BuildContext context, {
    required Color effectiveAccent,
    required double playbackSpeed,
    required EqualizerSettings equalizer,
  }) {
    final speedModified =
        (playbackSpeed - defaultPlaybackSpeed).abs() >= 0.005;
    final active = speedModified || equalizer.hasActiveProcessing;
    return IconButton(
      key: const ValueKey('spotify-canvas-audio-effects'),
      tooltip: strings.equalizerAndAudio,
      onPressed: () => InutilAudioEffectsSheet.show(context),
      icon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InutilIcon(
            InutilGlyph.equalizer,
            size: 21,
            filled: active,
            color: active
                ? effectiveAccent
                : Colors.white.withValues(alpha: 0.88),
          ),
          if (speedModified) ...[
            const SizedBox(width: 4),
            Text(
              formatPlaybackSpeedLabel(playbackSpeed),
              style: TextStyle(
                color: effectiveAccent,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = _playerTopSafeInset(context);
    final bottomInset = math.max(
      MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.paddingOf(context).bottom,
    );
    final isPlaying = snapshot.status == PlayerStatus.playing;
    final showPauseIcon = snapshot.wantsToPlay;
    final player = ref.read(playerControllerProvider.notifier);
    final pairedDeviceName = ref.watch(
      inutilPlaybackSyncProvider.select((s) => s.activeRemoteSpeakerName),
    );
    final sleepTimer = ref.watch(sleepTimerControllerProvider);
    final shareTrack = snapshot.isExternal
        ? null
        : _shareTrackForSnapshot(
            snapshot,
            ref,
            strings,
            savedTrackId: savedTrackId,
          );
    final artistLabel = (snapshot.artist ?? '').trim().isNotEmpty
        ? snapshot.artist!.trim()
        : 'Inutix Music';

    final disableAnimations =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final activeCanvasUrl = canvasUrl;
    final artworkAccentColor = artworkSource?.trim().isNotEmpty == true
        ? ref.watch(artworkProgressColorProvider(artworkSource)).value
        : null;
    final settings = ref.watch(settingsControllerProvider).value;
    final playbackSpeed = settings?.playbackSpeed ?? defaultPlaybackSpeed;
    final equalizer = settings?.equalizer ?? EqualizerSettings.defaults;
    final supportsAudioEffectsSheet =
        ref.watch(playbackSpeedSupportedProvider) ||
        ref.watch(audioEffectsSupportedProvider);
    final dynamicAccentEnabled = settings?.dynamicPlayerAccent ?? false;
    final themePrimary = Theme.of(context).colorScheme.primary;
    final rawAccent = dynamicAccentEnabled
        ? (artworkAccentColor ?? themePrimary)
        : themePrimary;
    final effectiveAccent = rawAccent.computeLuminance() < 0.24
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.35), rawAccent)
        : rawAccent;
    // Keep `motionAllowed` enabled across mini <-> full-screen transitions so
    // `AnimatedArtworkMotion` freezes cleanly at its current phase (via
    // `isPlaying: isPlaying && !widget.transitioning`) instead of snapping back
    // to neutral pose 0.0 and triggering a full repaint on Frame 1.
    final motionAllowed = !disableAnimations && animatedArtworkEnabled;
    final gestureScope = PlayerGestureScope.maybeOf(context);
    final canvasOffset = gestureScope?.horizontalOffset ?? 0.0;
    final canvasDragFraction = gestureScope?.dragFraction ?? 1.0;

    final backdropStage = PlayerVisualBackdropStage(
      request: PlayerVisualBackdropRequest(
        engineKind: widget.visualEngineKind,
        trackIdentity: visualIdentity,
        artworkSource: artworkSource,
        artworkFallbackSource: artworkFallbackSource,
        isResolvingArtwork: isResolvingArtwork,
        videoUrl: activeCanvasUrl,
        videoCanonicalKey: widget.canvasCanonicalKey,
        isResolvingVideo: isResolvingCanvas,
        videoStartOffset: videoStartOffset,
        videoDurationHint: videoDurationHint,
        isPlaying: isPlaying && !widget.transitioning,
        isLoadingAudio: snapshot.status == PlayerStatus.loading,
        motionAllowed: motionAllowed,
        accentColor: artworkAccentColor ?? effectiveAccent,
        secondaryAccentColor: effectiveAccent,
        transitionStyle: widget.visualTransitionStyle,
        trackTransitionsEnabled: trackTransitionsEnabled,
        disableAnimations: disableAnimations,
        transitionDirection: widget.trackTransitionDirection,
        forceReloadNonce: widget.forceReloadNonce,
      ),
    );
    return Stack(
      key: const ValueKey('spotify-fullscreen-canvas-player'),
      fit: StackFit.expand,
      children: [
        // 1 & 2. Dedicated Visual Backdrop Engine (Canvas / Animated Cover /
        // HD Cover) running inside a double-buffered Hold-Previous-Until-Ready
        // transition stage. Constant Transform + Opacity tree depth ensures
        // horizontal swipe gestures never remount the active video decoder,
        // while RenderOpacity(1.0) fast-paths with zero saveLayer when idle.
        Positioned.fill(
          child: Transform.translate(
            offset: Offset(canvasOffset, 0),
            child: Opacity(
              opacity: canvasDragFraction.clamp(0.0, 1.0),
              child: backdropStage,
            ),
          ),
        ),

        // 3. Cinematic readability scrim (clear center window for video).
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.58),
                    Colors.black.withValues(alpha: 0.12),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.34),
                    Colors.black.withValues(alpha: 0.78),
                    Colors.black.withValues(alpha: 0.95),
                  ],
                  stops: const [0.0, 0.15, 0.42, 0.62, 0.82, 1.0],
                ),
              ),
            ),
          ),
        ),

        // 3.5. Subtle top-band seasonal atmosphere across both HD Cover and
        //      Canvas / Animated Cover playback (isolated in RepaintBoundary
        //      and automatically paused during track transitions or lyrics).
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 210,
          child: InutixSeasonalOverlay(
            key: const ValueKey('player-hd-seasonal-top-overlay'),
            theme: ref.watch(activeSeasonalThemeProvider),
            variant: SeasonalSurfaceVariant.playerTop,
            countryCode: ref.watch(effectiveSeasonalCountryCodeProvider),
            enabled: !widget.transitioning && !isLyricsOpen,
          ),
        ),

        // 4. Foreground Spotify layout:
        // On desktop windows (wide layout), render full desktop width with the
        // bottom control deck adopting the exact capsule, liquid glass, and
        // 3-section layout of the desktop mini reproductor.
        LayoutBuilder(
          builder: (context, constraints) {
            final compactMobile = AppPlatform.isMobileTargetPlatform(
              Theme.of(context).platform,
            );
            final isDesktop = AppPlatform.isDesktop && !compactMobile;
            final isWideDesktop = isDesktop && constraints.maxWidth >= 720;
            final isWideCanvas = constraints.maxWidth >= 720;

            _viewportHeight = constraints.maxHeight;

            final Widget framedForeground;
            if (isWideDesktop) {
              framedForeground = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top bar (desktop): Botón Atrás + Reproduciendo desde Artista + Menú.
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      32,
                      topInset + 14,
                      32,
                      0,
                    ),
                    child: Row(
                      children: [
                        Material(
                          color: Colors.white.withValues(alpha: 0.12),
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('spotify-canvas-collapse'),
                            onTap: onCollapse,
                            child: Tooltip(
                              message: strings.back,
                              child: const SizedBox.square(
                                dimension: 40,
                                child: Icon(
                                  Icons.arrow_back_rounded,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        InkWell(
                          onTap: onOpenArtist,
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Reproduciendo desde Artista',
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.75),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      artistLabel,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                                Text(
                                  'Por Inutix Music',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.75),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (!snapshot.isExternal)
                          _PlayerMenu(
                            snapshot: snapshot,
                            isFavorite: isFavorite,
                            savedTrackId: savedTrackId,
                            onOpenSearch: onOpenSearch,
                            onOpenArtist: onOpenArtist,
                            onOpenAlbum: onOpenAlbum,
                            strings: strings,
                            compact: true,
                          ),
                      ],
                    ),
                  ),

                  // Open center window showcasing full-bleed HD animated artwork / video.
                  const Expanded(
                    child: _ArtworkAudioQualityOverlay(
                      child: SizedBox.expand(),
                    ),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 48),
                      child: _CanvasFloatingLyricLine(
                        onTap: onOpenLyrics,
                        isDesktop: true,
                      ),
                    ),
                  ),
                  const Spacer(),

                  // Desktop controls capsule with the exact same appearance as the mini player!
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      0,
                      24,
                      18 + bottomInset,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1280),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(40),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                            child: Container(
                              height: 104,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x6612161A),
                                borderRadius: BorderRadius.circular(40),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.15),
                                  width: 0.8,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    blurRadius: 20,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  // Left section: metadata + favorite button
                                  Expanded(
                                    flex: 3,
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              InkWell(
                                                key: const ValueKey(
                                                  'player-track-title-action',
                                                ),
                                                onTap: onOpenAlbum,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                child: MarqueeText(
                                                  key: const ValueKey(
                                                    'player-track-title',
                                                  ),
                                                  snapshot.title ??
                                                      strings.noPlayback,
                                                  pause: const Duration(
                                                    milliseconds: 1700,
                                                  ),
                                                  travel: const Duration(
                                                    milliseconds: 6200,
                                                  ),
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .titleMedium
                                                      ?.copyWith(
                                                        fontSize: 16,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: Colors.white,
                                                        shadows: const [
                                                          Shadow(
                                                            color: Color(
                                                              0xAA000000,
                                                            ),
                                                            blurRadius: 8,
                                                          ),
                                                        ],
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              if (pairedDeviceName != null)
                                                Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.speaker_group_rounded,
                                                      size: 13,
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .primary,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Flexible(
                                                      child: Text(
                                                        pairedDeviceName,
                                                        maxLines: 1,
                                                        overflow:
                                                            TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 12.5,
                                                          color: Theme.of(context)
                                                              .colorScheme
                                                              .primary,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              else
                                                InkWell(
                                                  key: const ValueKey(
                                                    'player-track-artist-action',
                                                  ),
                                                  onTap: onOpenArtist,
                                                  child: Text(
                                                    artistLabel,
                                                    key: const ValueKey(
                                                      'player-track-artist',
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall
                                                        ?.copyWith(
                                                          fontSize: 13,
                                                          color: Colors.white
                                                              .withValues(
                                                                alpha: 0.78,
                                                              ),
                                                          fontWeight:
                                                              FontWeight.w500,
                                                          shadows: const [
                                                            Shadow(
                                                              color: Color(
                                                                0x99000000,
                                                              ),
                                                              blurRadius: 7,
                                                            ),
                                                          ],
                                                        ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        if (!snapshot.isExternal)
                                          _SpotifyCircleFavoriteButton(
                                            snapshot: snapshot,
                                            isFavorite: isFavorite,
                                            savedTrackId: savedTrackId,
                                            artworkSource: artworkSource,
                                            artworkFallbackSource:
                                                artworkFallbackSource,
                                            accentColor: effectiveAccent,
                                            strings: strings,
                                          ),
                                      ],
                                    ),
                                  ),

                                  const SizedBox(width: 16),

                                  // Center section: Transport controls + seek bar
                                  Expanded(
                                    flex: 4,
                                    child: Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              _SpotifyToggleControl(
                                                key: const ValueKey(
                                                  'player-shuffle-control',
                                                ),
                                                tooltip: switch (snapshot
                                                    .effectiveShuffleMode) {
                                                  PlaybackShuffleMode.off =>
                                                    strings.activateShuffle,
                                                  PlaybackShuffleMode
                                                      .standard =>
                                                    strings.choose(
                                                      'Aleatorio · toca para Inteligente (mantén para modos)',
                                                      'Shuffle · tap for Smart Shuffle (hold for modes)',
                                                    ),
                                                  PlaybackShuffleMode.smart =>
                                                    strings.choose(
                                                      'Aleatorio inteligente activo (mantén para modos)',
                                                      'Smart Shuffle on (hold for modes)',
                                                    ),
                                                  PlaybackShuffleMode
                                                      .discovery =>
                                                    strings.choose(
                                                      'Sin repetir artista activo (mantén para modos)',
                                                      'Artist-spread shuffle on (hold for modes)',
                                                    ),
                                                },
                                                icon: Icons.shuffle_rounded,
                                                active: snapshot.shuffleEnabled,
                                                sparkleBadge:
                                                    snapshot
                                                            .effectiveShuffleMode ==
                                                        PlaybackShuffleMode
                                                            .smart ||
                                                    snapshot
                                                            .effectiveShuffleMode ==
                                                        PlaybackShuffleMode
                                                            .discovery,
                                                activeColor: effectiveAccent,
                                                onPressed: hasTrack
                                                    ? () {
                                                        HapticFeedback.selectionClick();
                                                        final next = player
                                                            .cycleShuffleMode();
                                                        showShuffleModeFeedback(
                                                          context,
                                                          next,
                                                          spanish:
                                                              strings
                                                                  .language !=
                                                              'en',
                                                        );
                                                      }
                                                    : null,
                                                onLongPress: hasTrack
                                                    ? () => unawaited(
                                                        showPlayerShuffleModeSheet(
                                                          context,
                                                          ref,
                                                        ),
                                                      )
                                                    : null,
                                              ),
                                              IconButton(
                                                key: const ValueKey(
                                                  'player-previous-control',
                                                ),
                                                tooltip: strings.previous,
                                                color: Colors.white,
                                                disabledColor: Colors.white38,
                                                iconSize: 32,
                                                onPressed: hasTrack
                                                    ? () => player.playPrevious()
                                                    : null,
                                                icon: const Icon(
                                                  Icons.skip_previous_rounded,
                                                ),
                                              ),
                                              SizedBox.square(
                                                dimension: 52,
                                                child: IconButton(
                                                  key: const ValueKey(
                                                    'player-primary-control',
                                                  ),
                                                  tooltip: showPauseIcon
                                                      ? strings.pause
                                                      : strings.play,
                                                  style: IconButton.styleFrom(
                                                    backgroundColor: Colors.white,
                                                    disabledBackgroundColor:
                                                        Colors.white38,
                                                    shape: const CircleBorder(),
                                                  ),
                                                  color: Colors.black,
                                                  disabledColor: Colors.black45,
                                                  iconSize: 32,
                                                  padding: EdgeInsets.zero,
                                                  icon: Icon(
                                                    showPauseIcon
                                                        ? Icons.pause_rounded
                                                        : Icons
                                                              .play_arrow_rounded,
                                                  ),
                                                  onPressed: hasTrack
                                                      ? () => player
                                                            .togglePlayPause()
                                                      : null,
                                                ),
                                              ),
                                              IconButton(
                                                key: const ValueKey(
                                                  'player-next-control',
                                                ),
                                                tooltip: strings.next,
                                                color: Colors.white,
                                                disabledColor: Colors.white38,
                                                iconSize: 32,
                                                onPressed: hasTrack
                                                    ? () => player.playNext()
                                                    : null,
                                                icon: const Icon(
                                                  Icons.skip_next_rounded,
                                                ),
                                              ),
                                              _SpotifyToggleControl(
                                                key: const ValueKey(
                                                  'player-repeat-control',
                                                ),
                                                tooltip: switch (
                                                  snapshot.repeatMode
                                                ) {
                                                  PlaybackRepeatMode.off =>
                                                    strings.repeatQueue,
                                                  PlaybackRepeatMode.all =>
                                                    strings.repeatOne,
                                                  PlaybackRepeatMode.one =>
                                                    strings.disableRepeat,
                                                },
                                                icon: snapshot.repeatMode ==
                                                        PlaybackRepeatMode.one
                                                    ? Icons.repeat_one_rounded
                                                    : Icons.repeat_rounded,
                                                active:
                                                    snapshot.repeatMode !=
                                                    PlaybackRepeatMode.off,
                                                activeColor: effectiveAccent,
                                                onPressed: hasTrack
                                                    ? () => player
                                                          .cycleRepeatMode()
                                                    : null,
                                              ),
                                            ],
                                          ),
                                          _AppleMusicTimeline(
                                            strings: strings,
                                            compact: true,
                                            trackHeight: 3,
                                            sliderHeight: 18,
                                            showThumb: true,
                                            sliderKey: const ValueKey(
                                              'spotify-player-linear-seek',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),

                                  const SizedBox(width: 16),

                                  // Right section: Utility controls + volume
                                  Expanded(
                                    flex: 3,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerRight,
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                      children: [
                                        IconButton(
                                          tooltip: strings.lyrics,
                                          color: Colors.white.withValues(
                                            alpha: 0.88,
                                          ),
                                          iconSize: 22,
                                          onPressed: onOpenLyrics,
                                          icon: const PlayerLyricsIcon(),
                                        ),
                                        if (supportsAudioEffectsSheet)
                                          _buildAudioEffectsButton(
                                            context,
                                            effectiveAccent: effectiveAccent,
                                            playbackSpeed: playbackSpeed,
                                            equalizer: equalizer,
                                          ),
                                        IconButton(
                                          key: const ValueKey(
                                            'spotify-canvas-sleep-timer',
                                          ),
                                          tooltip: 'Temporizador de sueño',
                                          onPressed: () =>
                                              InutilSleepTimerSheet.show(context),
                                          icon: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              InutilIcon(
                                                InutilGlyph.sleepTimer,
                                                size: 21,
                                                filled: sleepTimer.isActive,
                                                color: sleepTimer.isActive
                                                    ? effectiveAccent
                                                    : Colors.white.withValues(
                                                        alpha: 0.88,
                                                      ),
                                              ),
                                              if (sleepTimer.isActive) ...[
                                                const SizedBox(width: 4),
                                                Text(
                                                  '${sleepTimer.remaining.inMinutes + 1}m',
                                                  style: TextStyle(
                                                    color: effectiveAccent,
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          key: const ValueKey(
                                            'player-queue-toggle',
                                          ),
                                          tooltip: 'Cola de reproducción',
                                          onPressed: onToggleQueue,
                                          icon: InutilIcon(
                                            InutilGlyph.queue,
                                            size: 22,
                                            filled: queueVisible,
                                            color: queueVisible
                                                ? effectiveAccent
                                                : Colors.white.withValues(
                                                    alpha: 0.88,
                                                  ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: pairedDeviceName != null
                                              ? 'Escuchando en $pairedDeviceName'
                                              : 'Conectar a un dispositivo',
                                          onPressed: () =>
                                              InutilConnectSheet.show(context),
                                          icon: InutilIcon(
                                            InutilGlyph.devices,
                                            size: 21,
                                            filled: pairedDeviceName != null,
                                            color: pairedDeviceName != null
                                                ? effectiveAccent
                                                : Colors.white.withValues(
                                                    alpha: 0.88,
                                                  ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        _CanvasVolumeControl(
                                          volume: snapshot.volume,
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
                      ),
                    ),
                  ),
                ],
              );
            } else {
              final isCompactHeight = constraints.maxHeight < 640;
              final isUltraShort = constraints.maxHeight < 460;
              final mobileColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: isUltraShort
                      ? MainAxisSize.min
                      : MainAxisSize.max,
                  children: [
                    // Top bar: Collapse, "Reproduciendo desde Artista", Menu.
                  Row(
                    children: [
                      IconButton(
                        key: const ValueKey('spotify-canvas-collapse'),
                        tooltip: strings.minimizePlayer,
                        onPressed: onCollapse,
                        color: Colors.white,
                        iconSize: 30,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 40,
                          height: 40,
                        ),
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          onTap: onOpenArtist,
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: isCompactHeight ? 1 : 4,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!isCompactHeight) ...[
                                  Text(
                                    strings.choose(
                                      'Reproduciendo desde Artista',
                                      'Playing from Artist',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.78,
                                      ),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                ],
                                Text(
                                  artistLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                if (!isCompactHeight) ...[
                                  const SizedBox(height: 1),
                                  Text(
                                    strings.choose(
                                      'Por Inutix Music',
                                      'By Inutix Music',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.78,
                                      ),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (!snapshot.isExternal)
                        _PlayerMenu(
                          snapshot: snapshot,
                          isFavorite: isFavorite,
                          savedTrackId: savedTrackId,
                          onOpenSearch: onOpenSearch,
                          onOpenArtist: onOpenArtist,
                          onOpenAlbum: onOpenAlbum,
                          strings: strings,
                          compact: true,
                        )
                      else
                        const SizedBox(width: 40),
                    ],
                  ),

                  SizedBox(height: isCompactHeight ? 4 : 8),
                  _PlayerLiveOverlaysBar(
                    snapshot: snapshot,
                    spanish: strings.language != 'en',
                    accentColor: effectiveAccent,
                  ),

                  // Open center window showcasing full-bleed HD animated artwork / video.
                  if (isUltraShort)
                    const SizedBox(
                      height: 20,
                      child: _ArtworkAudioQualityOverlay(
                        child: SizedBox.expand(),
                      ),
                    )
                  else
                    const Expanded(
                      child: _ArtworkAudioQualityOverlay(
                        child: SizedBox.expand(),
                      ),
                    ),

                  // Live floating synced lyric line right over the video.
                  _CanvasFloatingLyricLine(onTap: openLyricsDrawer),
                  SizedBox(height: isCompactHeight ? 6 : 18),

                  // Track row: bold title/artist + direct heart favorite + circular +/playlist.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: TrackChangeTransition(
                          switcherKey: const ValueKey(
                            'spotify-canvas-metadata-transition',
                          ),
                          identity: visualIdentity,
                          enabled: trackTransitionsEnabled,
                          alignment: Alignment.centerLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                key: const ValueKey(
                                  'player-track-title-action',
                                ),
                                onTap: onOpenAlbum,
                                borderRadius: BorderRadius.circular(6),
                                child: MarqueeText(
                                  key: const ValueKey('player-track-title'),
                                  snapshot.title ?? strings.noPlayback,
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(
                                        color: Colors.white,
                                        fontSize: isCompactHeight ? 18 : 21,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.3,
                                      ),
                                ),
                              ),
                              const SizedBox(height: 2),
                              InkWell(
                                key: const ValueKey(
                                  'player-track-artist-action',
                                ),
                                onTap: onOpenArtist,
                                child: Text(
                                  artistLabel,
                                  key: const ValueKey('player-track-artist'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: Colors.white.withValues(
                                          alpha: 0.78,
                                        ),
                                        fontSize: isCompactHeight ? 13 : 14.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (!snapshot.isExternal && hasTrack) ...[
                        IconButton(
                          key: const ValueKey('player-direct-favorite-heart'),
                          tooltip: isFavorite
                              ? strings.removeFromFavorites
                              : strings.addToFavorites,
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            unawaited(player.toggleCurrentFavorite());
                          },
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          icon: Icon(
                            isFavorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            color: isFavorite
                                ? const Color(0xFFFF3B5C)
                                : Colors.white.withValues(alpha: 0.90),
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (!snapshot.isExternal)
                        _SpotifyCircleFavoriteButton(
                          snapshot: snapshot,
                          isFavorite: isFavorite,
                          savedTrackId: savedTrackId,
                          artworkSource: artworkSource,
                          artworkFallbackSource: artworkFallbackSource,
                          accentColor: effectiveAccent,
                          strings: strings,
                        ),
                    ],
                  ),

                  SizedBox(height: isCompactHeight ? 6 : 12),

                  // Crisp white progress bar with timestamps (includes the
                  // optional audio quality pill when enabled in Settings).
                  _AppleMusicTimeline(
                    strings: strings,
                    compact: true,
                    trackHeight: 3,
                    sliderHeight: isCompactHeight ? 18 : 22,
                    showThumb: true,
                    sliderKey: const ValueKey('spotify-player-linear-seek'),
                  ),

                  SizedBox(height: isCompactHeight ? 4 : 10),

                  // Main Spotify transport controls.
                  Row(
                    key: const ValueKey('spotify-player-transport'),
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _SpotifyToggleControl(
                        key: const ValueKey('player-shuffle-control'),
                        tooltip: switch (snapshot.effectiveShuffleMode) {
                          PlaybackShuffleMode.off => strings.activateShuffle,
                          PlaybackShuffleMode.standard => strings.choose(
                            'Aleatorio · toca para Inteligente (mantén para modos)',
                            'Shuffle · tap for Smart Shuffle (hold for modes)',
                          ),
                          PlaybackShuffleMode.smart => strings.choose(
                            'Aleatorio inteligente activo (mantén para modos)',
                            'Smart Shuffle on (hold for modes)',
                          ),
                          PlaybackShuffleMode.discovery => strings.choose(
                            'Sin repetir artista activo (mantén para modos)',
                            'Artist-spread shuffle on (hold for modes)',
                          ),
                        },
                        icon: Icons.shuffle_rounded,
                        active: snapshot.shuffleEnabled,
                        sparkleBadge:
                            snapshot.effectiveShuffleMode ==
                                PlaybackShuffleMode.smart ||
                            snapshot.effectiveShuffleMode ==
                                PlaybackShuffleMode.discovery,
                        activeColor: effectiveAccent,
                        onPressed: hasTrack
                            ? () {
                                HapticFeedback.selectionClick();
                                final next = player.cycleShuffleMode();
                                showShuffleModeFeedback(
                                  context,
                                  next,
                                  spanish: strings.language != 'en',
                                );
                              }
                            : null,
                        onLongPress: hasTrack
                            ? () => unawaited(
                                showPlayerShuffleModeSheet(context, ref),
                              )
                            : null,
                      ),
                      IconButton(
                        key: const ValueKey('player-previous-control'),
                        tooltip: strings.previous,
                        color: Colors.white,
                        disabledColor: Colors.white38,
                        iconSize: 38,
                        onPressed: hasTrack
                            ? () => player.playPrevious()
                            : null,
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      SizedBox.square(
                        dimension: 66,
                        child: IconButton(
                          key: const ValueKey('player-primary-control'),
                          tooltip: showPauseIcon ? strings.pause : strings.play,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white,
                            disabledBackgroundColor: Colors.white38,
                            shape: const CircleBorder(),
                          ),
                          color: Colors.black,
                          disabledColor: Colors.black45,
                          iconSize: 38,
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            showPauseIcon
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                          onPressed: hasTrack
                              ? () => player.togglePlayPause()
                              : null,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('player-next-control'),
                        tooltip: strings.next,
                        color: Colors.white,
                        disabledColor: Colors.white38,
                        iconSize: 38,
                        onPressed: hasTrack ? () => player.playNext() : null,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                      _SpotifyToggleControl(
                        key: const ValueKey('player-repeat-control'),
                        tooltip: switch (snapshot.repeatMode) {
                          PlaybackRepeatMode.off => strings.repeatQueue,
                          PlaybackRepeatMode.all => strings.repeatOne,
                          PlaybackRepeatMode.one => strings.disableRepeat,
                        },
                        icon: snapshot.repeatMode == PlaybackRepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        active: snapshot.repeatMode != PlaybackRepeatMode.off,
                        activeColor: effectiveAccent,
                        onPressed: hasTrack
                            ? () => player.cycleRepeatMode()
                            : null,
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),

                  // Adaptive bitrate & transport switching run silently in the
                  // background so playback stays imperceptible to the listener.

                  // Bottom utility row: crisp micro-labeled controls so every action
                  // is self-explanatory at a glance without hunting tooltips.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: MediaQuery.sizeOf(context).width -
                            (isWideCanvas ? 56 : 40),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                      _CanvasLabeledUtilityButton(
                        tooltip: pairedDeviceName != null
                            ? 'Escuchando en $pairedDeviceName'
                            : 'Dispositivos',
                        label: pairedDeviceName ?? 'Dispositivos',
                        active: pairedDeviceName != null,
                        activeColor: effectiveAccent,
                        onTap: () => InutilConnectSheet.show(context),
                        icon: InutilIcon(
                          InutilGlyph.devices,
                          size: 20,
                          filled: pairedDeviceName != null,
                          color: pairedDeviceName != null
                              ? effectiveAccent
                              : Colors.white.withValues(alpha: 0.90),
                        ),
                      ),
                      if (supportsAudioEffectsSheet)
                        _CanvasLabeledUtilityButton(
                          tooltip: strings.equalizerAndAudio,
                          label: 'Audio',
                          active:
                              (playbackSpeed - 1.0).abs() > 0.001 ||
                              equalizer.hasActiveProcessing,
                          activeColor: effectiveAccent,
                          onTap: () => InutilAudioEffectsSheet.show(context),
                          icon: InutilIcon(
                            InutilGlyph.equalizer,
                            size: 20,
                            filled:
                                (playbackSpeed - 1.0).abs() > 0.001 ||
                                equalizer.hasActiveProcessing,
                            color:
                                ((playbackSpeed - 1.0).abs() > 0.001 ||
                                    equalizer.hasActiveProcessing)
                                ? effectiveAccent
                                : Colors.white.withValues(alpha: 0.90),
                          ),
                        ),
                      _CanvasLabeledUtilityButton(
                        key: const ValueKey('spotify-canvas-sleep-timer'),
                        tooltip: 'Temporizador de sueño',
                        label: sleepTimer.isActive
                            ? '${sleepTimer.remaining.inMinutes + 1}m'
                            : 'Dormir',
                        active: sleepTimer.isActive,
                        activeColor: effectiveAccent,
                        onTap: () => InutilSleepTimerSheet.show(context),
                        icon: InutilIcon(
                          InutilGlyph.sleepTimer,
                          size: 20,
                          filled: sleepTimer.isActive,
                          color: sleepTimer.isActive
                              ? effectiveAccent
                              : Colors.white.withValues(alpha: 0.90),
                        ),
                      ),
                      if (shareTrack != null ||
                          (ref.watch(momentClipExportServiceProvider).isSupported &&
                              hasTrack))
                        InutixGuideAnchorTarget(
                          id: InutixGuideAnchors.playerShareMomentId,
                          child: _CanvasLabeledUtilityButton(
                            key: const ValueKey('spotify-canvas-share-button'),
                            tooltip: strings.shareSong,
                            label: strings.choose('Compartir', 'Share'),
                            active: false,
                            activeColor: effectiveAccent,
                            onTap: () {
                              final momentSupported = ref
                                  .read(momentClipExportServiceProvider)
                                  .isSupported;
                              if (!momentSupported || !hasTrack) {
                                if (shareTrack != null) {
                                  unawaited(
                                    _shareTrack(
                                      context: context,
                                      ref: ref,
                                      track: shareTrack,
                                      strings: strings,
                                    ),
                                  );
                                }
                                return;
                              }
                              unawaited(
                                _showCanvasSharePicker(
                                  context: context,
                                  ref: ref,
                                  strings: strings,
                                  shareTrack: shareTrack,
                                  snapshot: snapshot,
                                  visualEngineKind: widget.visualEngineKind,
                                  activeCanvasUrl: activeCanvasUrl,
                                  videoStartOffset: videoStartOffset,
                                  artworkSource: artworkSource,
                                  artworkFallbackSource: artworkFallbackSource,
                                  artworkAccentColor: artworkAccentColor,
                                ),
                              );
                            },
                            icon: Icon(
                              Icons.share_outlined,
                              size: 20,
                              color: Colors.white.withValues(alpha: 0.90),
                            ),
                          ),
                        ),
                      _CanvasLabeledUtilityButton(
                        key: const ValueKey('player-queue-toggle'),
                        tooltip: 'Cola de reproducción',
                        label: strings.choose('Cola', 'Queue'),
                        active: queueVisible,
                        activeColor: effectiveAccent,
                        onTap: onToggleQueue,
                        icon: InutilIcon(
                          InutilGlyph.queue,
                          size: 20,
                          filled: queueVisible,
                          color: queueVisible
                              ? effectiveAccent
                              : Colors.white.withValues(alpha: 0.90),
                        ),
                      ),
                        ],
                      ),
                    ),
                  ),

                  if (hasError) ...[
                    const SizedBox(height: 6),
                    PlayerErrorMessage(
                      key: const ValueKey('player-error-message'),
                      message: errorText ?? strings.playbackError,
                    ),
                  ],

                  const SizedBox(height: 6),

                  // Sleek compact "Letras" peek pill so the Canvas/cover breathes.
                  Center(
                    child: GestureDetector(
                      key: const ValueKey('player-lyrics-control'),
                      behavior: HitTestBehavior.opaque,
                      onTap: openLyricsDrawer,
                      onVerticalDragUpdate: (details) {
                        handleLyricsDragUpdate(details.primaryDelta ?? 0);
                      },
                      onVerticalDragEnd: (details) {
                        handleLyricsDragEnd(
                          details.velocity.pixelsPerSecond.dy,
                        );
                      },
                      onVerticalDragCancel: () => handleLyricsDragEnd(0),
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 7.5,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lyrics_rounded,
                                size: 15,
                                color: Colors.white.withValues(alpha: 0.92),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                strings.lyrics,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.1,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.keyboard_arrow_up_rounded,
                                size: 17,
                                color: Colors.white.withValues(alpha: 0.80),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
              final foreground = Padding(
                padding: EdgeInsets.fromLTRB(
                  isWideCanvas ? 28 : 20,
                  topInset + (isCompactHeight ? 2 : (isWideCanvas ? 12 : 4)),
                  isWideCanvas ? 28 : 20,
                  bottomInset +
                      (isCompactHeight ? 4 : (isWideCanvas ? 18 : 10)),
                ),
                child: isUltraShort
                    ? SingleChildScrollView(
                        key: const ValueKey('player-content-scroll'),
                        child: mobileColumn,
                      )
                    : mobileColumn,
              );

            final mobileFramed = !isWideCanvas
                ? foreground
                : Align(
                    alignment: Alignment.center,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: foreground,
                    ),
                  );
            framedForeground = mobileFramed;
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                AnimatedBuilder(
                  animation: _lyricsController,
                  child: framedForeground,
                  builder: (context, child) {
                    final progress = _lyricsController.value;
                    if (progress <= 0.001) {
                      return child!;
                    }
                    final controlsOpacity =
                        (1.0 - progress * 1.65).clamp(0.0, 1.0);
                    return IgnorePointer(
                      ignoring: progress > 0.05,
                      child: Opacity(
                        opacity: controlsOpacity,
                        child: child,
                      ),
                    );
                  },
                ),

                // Interactive 1:1 GPU-accelerated drag-to-reveal lyrics sheet.
                // Mounts LyricsPage only while visible/dragging so opening and
                // collapsing the player stays at locked 120fps.
                AnimatedBuilder(
                  animation: _lyricsController,
                  builder: (context, _) {
                    final progress = _lyricsController.value;
                    if (progress <= 0.001) {
                      return const SizedBox.shrink();
                    }
                    final translateY = (1.0 - progress) * constraints.maxHeight;
                    final topRadius = lerpDouble(26.0, 0.0, progress)!;
                    return Positioned.fill(
                      child: RepaintBoundary(
                        child: Transform.translate(
                          offset: Offset(0, translateY),
                          child: ClipRRect(
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(topRadius),
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: NotificationListener<ScrollNotification>(
                                onNotification: (notification) {
                                  if (notification.metrics.pixels <= 0) {
                                    if (notification
                                            is OverscrollNotification &&
                                        notification.overscroll < 0) {
                                      handleLyricsDragUpdate(
                                        -notification.overscroll,
                                      );
                                    } else if (notification
                                            is ScrollUpdateNotification &&
                                        notification.dragDetails != null) {
                                      final delta =
                                          notification.scrollDelta ?? 0;
                                      if (delta < 0) {
                                        handleLyricsDragUpdate(-delta);
                                      }
                                    } else if (notification
                                            is ScrollEndNotification &&
                                        _lyricsController.value < 0.99 &&
                                        _lyricsController.value > 0.0) {
                                      handleLyricsDragEnd(0);
                                    }
                                  }
                                  return false;
                                },
                                child: LyricsPage(
                                  embeddedInSheet: true,
                                  onRequestClose: closeLyricsDrawer,
                                  onHeaderVerticalDragUpdate: (details) {
                                    handleLyricsDragUpdate(
                                      details.primaryDelta ?? 0,
                                    );
                                  },
                                  onHeaderVerticalDragEnd: (details) {
                                    handleLyricsDragEnd(
                                      details.velocity.pixelsPerSecond.dy,
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Resolves the active synced lyric line for [position] using binary search
/// over ordered [doc.lines], falling back to the first non-empty line before
/// the initial timestamp.
String activeSyncedLyricLineText(LyricsDocument doc, Duration position) {
  final lines = doc.lines;
  if (lines.isEmpty) return '';
  var low = 0;
  var high = lines.length - 1;
  var upperBound = -1;
  while (low <= high) {
    final mid = (low + high) ~/ 2;
    if (position >= lines[mid].timestamp) {
      upperBound = mid;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  for (var i = upperBound; i >= 0; i--) {
    final candidate = lines[i].text.trim();
    if (candidate.isNotEmpty) return candidate;
  }
  for (final line in lines) {
    final candidate = line.text.trim();
    if (candidate.isNotEmpty) return candidate;
  }
  return '';
}

class _CanvasFloatingLyricLine extends ConsumerWidget {
  const _CanvasFloatingLyricLine({
    required this.onTap,
    this.isDesktop = false,
  });

  final VoidCallback onTap;
  final bool isDesktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doc = ref.watch(currentLyricsDocumentProvider);
    if (doc == null || !doc.hasSyncedLyrics) {
      return const SizedBox.shrink();
    }
    // Select only the resolved lyric line string so 200 ms position ticks
    // do not rebuild or allocate until the active lyric text changes.
    final activeText = ref.watch(
      playerControllerProvider.select(
        (player) => activeSyncedLyricLineText(
          doc,
          player.value?.position ?? Duration.zero,
        ),
      ),
    );
    if (activeText.isEmpty) return const SizedBox.shrink();

    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: Align(
            key: ValueKey(activeText),
            alignment: isDesktop ? Alignment.center : Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.34),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                activeText,
                maxLines: 2,
                textAlign: isDesktop ? TextAlign.center : TextAlign.left,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isDesktop ? 26 : 18,
                  fontWeight: FontWeight.w800,
                  height: 1.28,
                  shadows: const [
                    Shadow(
                      color: Color(0xEE000000),
                      blurRadius: 16,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CanvasVolumeControl extends ConsumerWidget {
  const _CanvasVolumeControl({required this.volume});

  final double volume;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final normalizedVolume = volume.clamp(0.0, 1.0);
    return SizedBox(
      width: 140,
      height: 40,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            iconSize: 20 * appVolumeIconScale,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: Icon(
              normalizedVolume <= 0
                  ? Icons.volume_off_rounded
                  : normalizedVolume < 0.5
                  ? Icons.volume_down_rounded
                  : Icons.volume_up_rounded,
              color: Colors.white.withValues(alpha: 0.88),
            ),
            onPressed: () {
              final newVol = normalizedVolume > 0 ? 0.0 : 0.8;
              unawaited(
                ref.read(playerControllerProvider.notifier).setVolume(newVol),
              );
            },
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
              ),
              child: Slider(
                value: normalizedVolume,
                onChanged: (val) {
                  unawaited(
                    ref.read(playerControllerProvider.notifier).setVolume(val),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpotifyToggleControl extends StatelessWidget {
  const _SpotifyToggleControl({
    required this.tooltip,
    required this.icon,
    required this.active,
    required this.activeColor,
    required this.onPressed,
    this.sparkleBadge = false,
    this.onLongPress,
    super.key,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final bool sparkleBadge;
  final Color activeColor;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = active
        ? activeColor
        : Colors.white.withValues(alpha: 0.78);
    return GestureDetector(
      onLongPress: onLongPress,
      behavior: HitTestBehavior.translucent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: tooltip,
            color: effectiveColor,
            disabledColor: Colors.white30,
            iconSize: 26,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 40),
            onPressed: onPressed,
            icon: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Icon(icon),
                if (sparkleBadge)
                  Positioned(
                    top: -4,
                    right: -6,
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      size: 12,
                      color: activeColor,
                    ),
                  ),
              ],
            ),
          ),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: active ? 1 : 0,
            child: Container(
              width: sparkleBadge ? 6 : 4,
              height: 4,
              decoration: BoxDecoration(
                color: activeColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpotifyCircleFavoriteButton extends ConsumerWidget {
  const _SpotifyCircleFavoriteButton({
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.accentColor,
    required this.strings,
  });

  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final Color accentColor;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasIdentity =
        (snapshot.trackId?.trim().isNotEmpty ?? false) ||
        (snapshot.sourceUrl?.trim().isNotEmpty ?? false);
    final catalogPlaylists =
        ref.watch(catalogPlaylistsProvider).value ?? const [];
    final sourceUrl = snapshot.sourceUrl?.trim();
    final remoteTrack =
        snapshot.isRemote && sourceUrl != null && sourceUrl.isNotEmpty
        ? ref
              .read(playerControllerProvider.notifier)
              .currentRemoteTrackFor(sourceUrl)
        : null;
    final savedInLibrary = isSnapshotSavedInLibrary(
      catalogPlaylists: catalogPlaylists,
      snapshot: snapshot,
      isFavorite: isFavorite,
      savedTrackId: savedTrackId,
      remoteTrack: remoteTrack,
    );
    final saveAction =
        ref.watch(
          settingsControllerProvider.select(
            (s) => s.value?.playerSaveButtonAction,
          ),
        ) ??
        PlayerSaveButtonAction.smart;
    final onAccent = accentColor.computeLuminance() > 0.55
        ? Colors.black
        : Colors.white;

    Future<void> openQuickSheet() => showTrackLibraryQuickSheet(
      context: context,
      ref: ref,
      snapshot: snapshot,
      savedTrackId: savedTrackId,
      artworkSource: artworkSource,
      artworkFallbackSource: artworkFallbackSource,
      accentColor: accentColor,
    );

    void handleTap() {
      switch (saveAction) {
        case PlayerSaveButtonAction.picker:
          unawaited(openQuickSheet());
        case PlayerSaveButtonAction.favoritesOnly:
          unawaited(
            _toggleFavoriteForSnapshot(
              context: context,
              ref: ref,
              snapshot: snapshot,
              isFavorite: isFavorite,
              savedTrackId: savedTrackId,
              strings: strings,
            ),
          );
        case PlayerSaveButtonAction.smart:
          if (savedInLibrary) {
            unawaited(openQuickSheet());
          } else {
            unawaited(
              _toggleFavoriteForSnapshot(
                context: context,
                ref: ref,
                snapshot: snapshot,
                isFavorite: isFavorite,
                savedTrackId: savedTrackId,
                strings: strings,
              ),
            );
          }
      }
    }

    return Tooltip(
      message: savedInLibrary
          ? strings.saveToLibraryTitle
          : strings.addToFavorites,
      child: InkWell(
        key: const ValueKey('player-favorite-control'),
        customBorder: const CircleBorder(),
        onTap: hasIdentity ? handleTap : null,
        onLongPress: hasIdentity ? () => unawaited(openQuickSheet()) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: savedInLibrary ? accentColor : Colors.transparent,
            border: Border.all(
              color: savedInLibrary ? accentColor : Colors.white,
              width: 2,
            ),
          ),
          child: Icon(
            savedInLibrary ? Icons.check_rounded : Icons.add_rounded,
            size: 20,
            color: savedInLibrary ? onAccent : Colors.white,
          ),
        ),
      ),
    );
  }
}

enum _CanvasShareChoice { moment, song }

Future<void> _showCanvasSharePicker({
  required BuildContext context,
  required WidgetRef ref,
  required AppStrings strings,
  required TrackInfo? shareTrack,
  required PlayerSnapshot snapshot,
  required PlayerVisualEngineKind visualEngineKind,
  required Uri? activeCanvasUrl,
  required Duration videoStartOffset,
  required String? artworkSource,
  required String? artworkFallbackSource,
  required Color? artworkAccentColor,
}) async {
  final choice = await showPlaybackMenuBottomSheet<_CanvasShareChoice>(
    context: context,
    useRootNavigator: true,
    builder: (menuContext) {
      final foreground = AppColors.menuForegroundFor(menuContext);
      final iconColor = AppColors.menuIconFor(menuContext);
      return SafeArea(
        top: false,
        child: Padding(
          key: const ValueKey('canvas-share-picker-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.shareSong,
                      style: Theme.of(menuContext)
                          .textTheme
                          .titleLarge
                          ?.copyWith(color: foreground),
                    ),
                  ),
                  IconButton(
                    tooltip: strings.close,
                    color: foreground,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(menuContext).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ListTile(
                key: const ValueKey('canvas-share-option-moment'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.movie_creation_outlined, color: iconColor),
                title: Text(
                  strings.shareMoment,
                  style: TextStyle(
                    color: foreground,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  strings.shareMomentSubtitle,
                  style: TextStyle(color: foreground.withValues(alpha: .7)),
                ),
                onTap: () =>
                    Navigator.of(menuContext).pop(_CanvasShareChoice.moment),
              ),
              if (shareTrack != null)
                ListTile(
                  key: const ValueKey('canvas-share-option-song'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.share_rounded, color: iconColor),
                  title: Text(
                    strings.shareSong,
                    style: TextStyle(color: foreground),
                  ),
                  subtitle: Text(
                    strings.shareSongSubtitle,
                    style: TextStyle(color: foreground.withValues(alpha: .7)),
                  ),
                  onTap: () =>
                      Navigator.of(menuContext).pop(_CanvasShareChoice.song),
                ),
            ],
          ),
        ),
      );
    },
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case _CanvasShareChoice.moment:
      await _openShareMomentFromPlayer(
        context: context,
        ref: ref,
        snapshot: snapshot,
        visualEngineKind: visualEngineKind,
        videoUri: activeCanvasUrl,
        videoStartOffset: videoStartOffset,
        artworkSource: artworkSource,
        artworkFallbackSource: artworkFallbackSource,
        accentColor: artworkAccentColor,
      );
    case _CanvasShareChoice.song:
      if (shareTrack != null) {
        await _shareTrack(
          context: context,
          ref: ref,
          track: shareTrack,
          strings: strings,
        );
      }
  }
}

/// Subtle translucent banner pills inside the fullscreen player for:
/// 1) Active Listening Room status + live emoji reactions
/// 2) Saved Echo Memory for the currently playing song (dismissible & privacy-gated)
class _PlayerLiveOverlaysBar extends ConsumerStatefulWidget {
  const _PlayerLiveOverlaysBar({
    required this.snapshot,
    required this.spanish,
    required this.accentColor,
  });

  final PlayerSnapshot snapshot;
  final bool spanish;
  final Color accentColor;

  @override
  ConsumerState<_PlayerLiveOverlaysBar> createState() =>
      _PlayerLiveOverlaysBarState();
}

class _PlayerLiveOverlaysBarState
    extends ConsumerState<_PlayerLiveOverlaysBar> {
  String? _dismissedMemoryId;

  @override
  Widget build(BuildContext context) {
    final memory = ref.watch(activeTrackEchoMemoryProvider);
    final bannerAllowed = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.echoMemoryBannerEnabled ?? true,
      ),
    );
    final roomService = ref.watch(listeningRoomServiceProvider);
    final activeRoom =
        ref.watch(listeningRoomStateProvider).asData?.value ?? roomService.room;

    final showMemory =
        bannerAllowed &&
        memory != null &&
        memory.showOnPlayback &&
        memory.id != _dismissedMemoryId;

    if (!showMemory && activeRoom == null) {
      return const SizedBox.shrink();
    }

    final latestReaction = roomService.recentBurstReactions.isNotEmpty
        ? roomService.recentBurstReactions.last
        : null;

    return LiveFloatingReactionsOverlay(
      autoListenRoom: true,
      bottomOffset: 50,
      maxTravelHeight: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (activeRoom != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: InkWell(
              onTap: () => ListeningRoomSheet.show(context),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0xFF1ED760).withValues(alpha: 0.55),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.circle,
                      size: 8,
                      color: Color(0xFF1ED760),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${activeRoom.name} · ${activeRoom.activeMembersAt(DateTime.now()).length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (latestReaction != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        '${latestReaction.emoji} ${latestReaction.senderName}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        if (showMemory)
          Material(
            color: Colors.black.withValues(alpha: 0.52),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('player-echo-memory-banner'),
              onTap: () => EchoMemoryEditorSheet.show(
                context,
                trackKey: memory.trackKey,
                trackTitle: memory.trackTitle,
                trackArtist: memory.trackArtist,
                trackThumbnailUrl: memory.trackThumbnailUrl,
                existing: memory,
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: widget.accentColor.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.auto_stories_rounded,
                      size: 16,
                      color: widget.accentColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Echo Memory · ${memory.formattedDate(spanish: widget.spanish)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: widget.accentColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            memory.note,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.94),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 28,
                      ),
                      onPressed: () =>
                          setState(() => _dismissedMemoryId = memory.id),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: Colors.white.withValues(alpha: 0.72),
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
  }
}

class _CanvasLabeledUtilityButton extends StatelessWidget {
  const _CanvasLabeledUtilityButton({
    required this.tooltip,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.icon,
    required this.onTap,
    super.key,
  });

  final String tooltip;
  final String label;
  final bool active;
  final Color activeColor;
  final Widget icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(height: 3),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 68),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active
                        ? activeColor
                        : Colors.white.withValues(alpha: 0.72),
                    fontSize: 9.8,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: 0.05,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


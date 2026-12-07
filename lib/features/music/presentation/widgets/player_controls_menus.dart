part of 'player_panel.dart';

class _VolumeButton extends ConsumerStatefulWidget {
  const _VolumeButton({
    required this.snapshot,
    required this.size,
    required this.tooltip,
    required this.iconSize,
    required this.color,
  });

  final PlayerSnapshot snapshot;
  final double size;
  final String tooltip;
  final double iconSize;
  final Color color;

  @override
  ConsumerState<_VolumeButton> createState() => _VolumeButtonState();
}

class _VolumeButtonState extends ConsumerState<_VolumeButton> {
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _overlayController = OverlayPortalController();

  void _togglePopover() {
    _overlayController.toggle();
  }

  void _hidePopover() {
    if (_overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final surroundingTheme = _PlayerSurroundingTheme.maybeOf(context);
    return OverlayPortal(
      controller: _overlayController,
      overlayChildBuilder: (context) {
        final viewportWidth = MediaQuery.sizeOf(context).width;
        final popoverWidth = math.min(244.0, viewportWidth - 32);
        final target = this.context.findRenderObject();
        var horizontalOffset = -4.0;
        if (target is RenderBox && target.hasSize) {
          final targetRight = target
              .localToGlobal(Offset(target.size.width, 0))
              .dx;
          final left = (targetRight - popoverWidth - 4).clamp(
            16.0,
            viewportWidth - popoverWidth - 16,
          );
          horizontalOffset = left + popoverWidth - targetRight;
        }
        final popover = Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _hidePopover,
              ),
            ),
            CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.centerRight,
              followerAnchor: Alignment.centerRight,
              offset: Offset(horizontalOffset, 0),
              child: _VolumePopover(onClose: _hidePopover),
            ),
          ],
        );
        if (surroundingTheme == null) {
          return popover;
        }
        return Theme(data: surroundingTheme, child: popover);
      },
      child: CompositedTransformTarget(
        link: _layerLink,
        child: _ControlButton(
          size: widget.size,
          tooltip: widget.tooltip,
          iconSize: widget.iconSize,
          color: widget.color,
          icon: _volumeIcon(widget.snapshot.volume),
          onPressed: _togglePopover,
        ),
      ),
    );
  }
}

class _VolumePopover extends ConsumerWidget {
  const _VolumePopover({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final volume = ref.watch(
      playerControllerProvider.select(
        (player) => (player.value?.volume ?? 1).clamp(0.0, 1.0).toDouble(),
      ),
    );
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final liquidGlass = surfaceMode.isLiquidGlass;
    final menuBackground = AppColors.menuBackgroundFor(context);
    final menuForeground = AppColors.menuForegroundFor(context);
    final menuIcon = AppColors.menuIconFor(context);
    final menuBorder = AppColors.menuBorderFor(context);
    final menuInactiveSlider = AppColors.menuInactiveSliderFor(context);
    final accent = AppColors.downloadAccentFor(context);

    final popover = Container(
      key: const ValueKey('volume-popover'),
      width: math.min(244.0, MediaQuery.sizeOf(context).width - 32),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        gradient: liquidGlass
            ? null
            : AppColors.glassSurfaceGradientFor(
                context,
                baseColor: menuBackground,
                intensity: 0.82,
              ),
        borderRadius: BorderRadius.circular(14),
        border: liquidGlass ? null : Border.all(color: menuBorder),
      ),
      child: Semantics(
        key: const ValueKey('volume-popover-semantics'),
        container: true,
        onDismiss: onClose,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Icon(
                _volumeIcon(volume),
                color: menuIcon,
                size: 19 * appVolumeIconScale,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    activeTrackColor: accent,
                    inactiveTrackColor: menuInactiveSlider,
                    thumbColor: accent,
                    overlayColor: accent.withValues(alpha: 0.14),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 13,
                    ),
                  ),
                  child: Slider(
                    value: volume,
                    semanticFormatterCallback: (value) =>
                        '${strings.volume} ${(value * 100).round()}%',
                    onChanged: (value) => unawaited(
                      ref
                          .read(playerControllerProvider.notifier)
                          .setVolume(value),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 38,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    key: const ValueKey('volume-popover-percentage'),
                    '${(volume * 100).round()}%',
                    maxLines: 1,
                    style: TextStyle(
                      color: menuForeground,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final roundedPopover = liquidGlass
        ? LiquidGlassSurface(
            key: const ValueKey('volume-popover-liquid-glass'),
            borderRadius: BorderRadius.circular(14),
            blurSigma: 8,
            intensity: 1,
            edgeTreatment: LiquidGlassEdgeTreatment.perimeter,
            child: popover,
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: surfaceMode.usesBackdrop
                ? BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: popover,
                  )
                : popover,
          );

    return DecoratedBox(
      key: const ValueKey('volume-popover-shadow'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        // LiquidGlassSurface paints its own shape-aware exterior shadow.
        // Preserve this legacy shadow only for the non-liquid treatments.
        boxShadow: liquidGlass
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: Theme.of(context).brightness == Brightness.dark
                        ? 0.38
                        : 0.2,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Material(color: Colors.transparent, child: roundedPopover),
    );
  }
}

IconData _volumeIcon(double volume) {
  if (volume <= 0.001) {
    return Icons.volume_off_rounded;
  }
  if (volume < 0.5) {
    return Icons.volume_down_rounded;
  }
  return Icons.volume_up_rounded;
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.size,
    required this.tooltip,
    required this.iconSize,
    required this.color,
    required this.icon,
    required this.onPressed,
  });

  final double size;
  final String tooltip;
  final double iconSize;
  final Color color;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tight(Size.square(size)),
        iconSize: iconSize,
        color: color,
        icon: Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

class _PlayerMenu extends ConsumerWidget {
  const _PlayerMenu({
    required this.snapshot,
    required this.isFavorite,
    required this.savedTrackId,
    required this.onOpenSearch,
    required this.onOpenArtist,
    required this.onOpenAlbum,
    required this.strings,
    this.compact = false,
  });

  final PlayerSnapshot snapshot;
  final bool isFavorite;
  final String? savedTrackId;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenArtist;
  final VoidCallback? onOpenAlbum;
  final AppStrings strings;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackTheme = Theme.of(context);
    final playbackIconColor = AppColors.playbackControlForegroundFor(context);
    final sourceUrl = snapshot.sourceUrl;
    final downloadTask = ref.watch(
      downloadControllerProvider.select(
        (tasks) => sourceUrl == null ? null : tasks[sourceUrl],
      ),
    );
    final canCancelDownload = downloadTask?.isCancellable == true;
    final shareTrack = !snapshot.isExternal
        ? _shareTrackForSnapshot(
            snapshot,
            ref,
            strings,
            savedTrackId: savedTrackId,
          )
        : null;
    final shareService = ref.read(trackShareServiceProvider);
    final canShare = shareTrack != null && shareService.canShare(shareTrack);
    final canShareMoment =
        ref.watch(momentClipExportServiceProvider).isSupported &&
        snapshot.trackId != null;
    Widget buildButton(BuildContext actionContext) {
      return Theme(
        data: playbackTheme,
        child: IconButton(
          key: const ValueKey('player-menu-control'),
          tooltip: strings.moreOptions,
          padding: EdgeInsets.zero,
          color: playbackIconColor,
          icon: const Icon(Icons.more_vert_rounded, size: 34),
          onPressed: snapshot.trackId == null
              ? null
              : () async {
                  final activeMemory = ref.read(activeTrackEchoMemoryProvider);
                  final currentVisualMode =
                      ref
                          .read(settingsControllerProvider)
                          .value
                          ?.visualBackdropMode ??
                      PlayerVisualBackdropMode.videoCanvas;
                  final spanish = strings.language != 'en';
                  final lowBwActive = PlaybackNetworkPressure
                      .instance
                      .shouldDeferHeavyVisuals;
                  final canvasTrack = SpotifyCanvasTrack(
                    snapshot.title ?? '',
                    snapshot.artist ?? '',
                    snapshot.duration ?? Duration.zero,
                  );
                  final canvasPeek = ref
                      .read(spotifyCanvasResolverProvider)
                      .peekCached(canvasTrack);
                  final hasCanvasLoaded =
                      canvasPeek.uri != null ||
                      ref.read(spotifyCanvasUrlProvider(canvasTrack)).value !=
                          null ||
                      ref
                              .read(
                                trackVideoPreviewProvider((
                                  title: snapshot.title ?? '',
                                  artist: snapshot.artist ?? '',
                                  videoId: snapshot.trackId,
                                )),
                              )
                              .value
                              ?.videoUrl !=
                          null;
                  final viewport = MediaQuery.sizeOf(actionContext);
                  final appleQuery = (
                    title: snapshot.title ?? '',
                    artist: snapshot.artist ?? '',
                    album: snapshot.album ?? '',
                    preferVertical: viewport.height >= viewport.width,
                  );
                  final applePeek = ref
                      .read(appleAnimatedArtworkResolverProvider)
                      .peekCached(
                        AppleAnimatedArtworkTrack(
                          title: appleQuery.title,
                          artist: appleQuery.artist,
                          album: appleQuery.album,
                          duration: Duration.zero,
                          preferVertical: appleQuery.preferVertical,
                        ),
                      );
                  final hasAnimatedLoaded =
                      applePeek.url != null ||
                      ref
                              .read(appleAnimatedArtworkUrlProvider(appleQuery))
                              .value !=
                          null;
                  final visualCache = ref.read(playbackVisualCacheProvider);
                  final trackVisualId = playbackVisualIdentity(
                    trackId: snapshot.trackId,
                    sourceUrl: snapshot.sourceUrl,
                    title: snapshot.title,
                    artist: snapshot.artist,
                    thumbnailUrl: snapshot.thumbnailUrl,
                  );
                  final canonicalTitleMenu = normalVisualText(
                    withoutFeaturedTitle(
                      cleanVisualTrackTitle(snapshot.title ?? ''),
                    ),
                  );
                  final canonicalArtistMenu = normalVisualText(
                    primaryVisualArtist(snapshot.artist ?? ''),
                  );
                  final canonicalKeyMenu =
                      canonicalTitleMenu.isNotEmpty &&
                          canonicalArtistMenu.isNotEmpty
                      ? '$canonicalTitleMenu|$canonicalArtistMenu'
                      : null;
                  final resolvedCanvasUri =
                      canvasPeek.uri ??
                      ref.read(spotifyCanvasUrlProvider(canvasTrack)).value ??
                      ref
                          .read(
                            trackVideoPreviewProvider((
                              title: snapshot.title ?? '',
                              artist: snapshot.artist ?? '',
                              videoId: snapshot.trackId,
                            )),
                          )
                          .value
                          ?.videoUrl;
                  final resolvedAnimatedUri =
                      applePeek.url ??
                      ref.read(appleAnimatedArtworkUrlProvider(appleQuery)).value;
                  final hasCachedCanvasLocal =
                      visualCache.cachedVideoFileSync(
                        trackVisualId,
                        resolvedCanvasUri,
                        canonicalTrackKey: canonicalKeyMenu,
                      ) !=
                      null;
                  final hasCachedAnimatedLocal =
                      visualCache.cachedVideoFileSync(
                        trackVisualId,
                        resolvedAnimatedUri,
                        canonicalTrackKey: canonicalKeyMenu,
                      ) !=
                      null;
                  final String visualStatusLabel;
                  var canForceLoadVisual = false;
                  if (currentVisualMode ==
                          PlayerVisualBackdropMode.staticCover ||
                      currentVisualMode ==
                          PlayerVisualBackdropMode.subtleMotion) {
                    visualStatusLabel = spanish
                        ? 'En esta pista: Portada HD · 0 MB de video'
                        : 'This track: HD Cover · 0 MB video';
                  } else if (currentVisualMode ==
                      PlayerVisualBackdropMode.videoCanvas) {
                    if (hasCachedCanvasLocal) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Canvas activo'
                          : 'This track: Canvas active';
                    } else if (hasCachedAnimatedLocal) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada animada (en caché)'
                          : 'This track: Animated cover (cached)';
                      canForceLoadVisual = true;
                    } else if (hasCanvasLoaded || hasAnimatedLoaded) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada HD · Canvas listo para cargar'
                          : 'This track: HD Cover · Canvas ready to load';
                      canForceLoadVisual = true;
                    } else if (lowBwActive) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada HD · pausado por Red ligera'
                          : 'This track: HD Cover · paused by Light Network';
                      canForceLoadVisual = true;
                    } else {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada HD · sin Canvas en caché'
                          : 'This track: HD Cover · no cached Canvas';
                      canForceLoadVisual = true;
                    }
                  } else {
                    if (hasCachedAnimatedLocal) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada animada activa'
                          : 'This track: Animated cover active';
                    } else if (hasAnimatedLoaded) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada HD · animación lista para cargar'
                          : 'This track: HD Cover · animation ready to load';
                      canForceLoadVisual = true;
                    } else if (lowBwActive) {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada HD · pausado por Red ligera'
                          : 'This track: HD Cover · paused by Light Network';
                      canForceLoadVisual = true;
                    } else {
                      visualStatusLabel = spanish
                          ? 'En esta pista: Portada HD · sin animación oficial'
                          : 'This track: HD Cover · no animated cover';
                      canForceLoadVisual = true;
                    }
                  }
                  final currentTransitionStyle =
                      ref
                          .read(settingsControllerProvider)
                          .value
                          ?.playerVisualTransitionStyle ??
                      PlayerVisualTransitionStyle.blurMorph;
                  final value = await showPlaybackMenuBottomSheet<String>(
                    context: actionContext,
                    builder: (_) => _PlayerOptionsMenu(
                      strings: strings,
                      visualBackdropMode: currentVisualMode,
                      visualTransitionStyle: currentTransitionStyle,
                      visualStatusLabel: visualStatusLabel,
                      canForceLoadVisual:
                          canForceLoadVisual &&
                          (AppPlatform.supportsRemoteArtworkVideo ||
                              AppPlatform.isFlutterTest),
                      supportsRemoteVideo:
                          AppPlatform.supportsRemoteArtworkVideo ||
                          AppPlatform.isFlutterTest,
                      canShare: canShare,
                      canShareMoment: canShareMoment,
                      hasEchoMemory: activeMemory != null,
                      canFindVersions: (snapshot.title ?? '').trim().isNotEmpty,
                      canOpenArtist: onOpenArtist != null,
                      canOpenAlbum: onOpenAlbum != null,
                      canDownload:
                          snapshot.isRemote && snapshot.sourceUrl != null,
                      canCancelDownload: canCancelDownload,
                      isFavorite: isFavorite,
                    ),
                  );
                  // Keep the original player context: the menu has already closed
                  // before navigation, the playlist picker or the native share sheet.
                  if (value == null || !actionContext.mounted) return;
                  if (value.startsWith('visual-transition:') &&
                      value != 'visual-transition:open-picker') {
                    final code = value.substring('visual-transition:'.length);
                    final nextStyle = PlayerVisualTransitionStyle.fromCode(
                      code,
                    );
                    unawaited(
                      ref
                          .read(settingsControllerProvider.notifier)
                          .setPlayerVisualTransitionStyle(nextStyle),
                    );
                    return;
                  }
                  switch (value) {
                    case 'visual-mode:open-picker':
                      final pickedMode =
                          await showPlaybackMenuBottomSheet<String>(
                            context: actionContext,
                            builder: (pickerCtx) => _PlayerVisualModePickerSheet(
                              strings: strings,
                              currentMode: currentVisualMode,
                              visualStatusLabel: visualStatusLabel,
                              canForceLoadVisual:
                                  canForceLoadVisual &&
                                  (AppPlatform.supportsRemoteArtworkVideo ||
                                      AppPlatform.isFlutterTest),
                              supportsRemoteVideo:
                                  AppPlatform.supportsRemoteArtworkVideo ||
                                  AppPlatform.isFlutterTest,
                            ),
                          );
                      if (pickedMode == null || !actionContext.mounted) return;
                      if (pickedMode == 'visual-mode:force-load') {
                        PlaybackNetworkPressure.instance
                            .reportHealthyPlayback();
                        ref.invalidate(spotifyCanvasUrlProvider(canvasTrack));
                        ref.invalidate(
                          appleAnimatedArtworkUrlProvider(appleQuery),
                        );
                        ref
                            .read(playerVisualForceReloadNonceProvider.notifier)
                            .bump();
                        ScaffoldMessenger.maybeOf(actionContext)
                          ?..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              behavior: SnackBarBehavior.floating,
                              duration: const Duration(milliseconds: 2200),
                              content: Text(
                                spanish
                                    ? 'Buscando Canvas / portada animada para esta canción…'
                                    : 'Fetching Canvas / animated cover for this track…',
                              ),
                            ),
                          );
                      } else if (pickedMode == 'visual-mode:canvas') {
                        unawaited(
                          ref
                              .read(settingsControllerProvider.notifier)
                              .setPlayerVisualBackdropMode(
                                PlayerVisualBackdropMode.videoCanvas,
                              ),
                        );
                      } else if (pickedMode == 'visual-mode:animated') {
                        unawaited(
                          ref
                              .read(settingsControllerProvider.notifier)
                              .setPlayerVisualBackdropMode(
                                PlayerVisualBackdropMode.appleAnimatedArtwork,
                              ),
                        );
                      } else if (pickedMode == 'visual-mode:hd') {
                        unawaited(
                          ref
                              .read(settingsControllerProvider.notifier)
                              .setPlayerVisualBackdropMode(
                                PlayerVisualBackdropMode.staticCover,
                              ),
                        );
                      }
                      return;
                    case 'visual-transition:open-picker':
                      final pickedStyle =
                          await showPlaybackMenuBottomSheet<
                            PlayerVisualTransitionStyle
                          >(
                            context: actionContext,
                            builder: (_) => _PlayerTransitionPickerSheet(
                              strings: strings,
                              currentStyle: currentTransitionStyle,
                            ),
                          );
                      if (pickedStyle == null || !actionContext.mounted) return;
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualTransitionStyle(pickedStyle),
                      );
                      return;
                    case 'visual-mode:force-load':
                      PlaybackNetworkPressure.instance.reportHealthyPlayback();
                      ref.invalidate(spotifyCanvasUrlProvider(canvasTrack));
                      ref.invalidate(
                        appleAnimatedArtworkUrlProvider(appleQuery),
                      );
                      ref
                          .read(playerVisualForceReloadNonceProvider.notifier)
                          .bump();
                      ScaffoldMessenger.maybeOf(actionContext)
                        ?..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            behavior: SnackBarBehavior.floating,
                            duration: const Duration(milliseconds: 2200),
                            content: Text(
                              spanish
                                  ? 'Buscando Canvas / portada animada para esta canción…'
                                  : 'Fetching Canvas / animated cover for this track…',
                            ),
                          ),
                        );
                      return;
                    case 'visual-mode:canvas':
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualBackdropMode(
                              PlayerVisualBackdropMode.videoCanvas,
                            ),
                      );
                      return;
                    case 'visual-mode:animated':
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualBackdropMode(
                              PlayerVisualBackdropMode.appleAnimatedArtwork,
                            ),
                      );
                      return;
                    case 'visual-mode:hd':
                      unawaited(
                        ref
                            .read(settingsControllerProvider.notifier)
                            .setPlayerVisualBackdropMode(
                              PlayerVisualBackdropMode.staticCover,
                            ),
                      );
                      return;
                    case 'share':
                      if (shareTrack != null) {
                        unawaited(
                          _shareTrack(
                            context: actionContext,
                            ref: ref,
                            track: shareTrack,
                            strings: strings,
                          ),
                        );
                      }
                      return;
                    case 'share-moment':
                      unawaited(
                        _openShareMomentFromPlayer(
                          context: actionContext,
                          ref: ref,
                          snapshot: snapshot,
                        ),
                      );
                      return;
                    case 'echo-memory':
                      const codec = InutilTrackLinkCodec();
                      final trackKey =
                          codec.extractVideoId(snapshot.sourceUrl ?? '') ??
                          codec.extractVideoId(snapshot.trackId ?? '') ??
                          snapshot.trackId ??
                          '';
                      unawaited(
                        EchoMemoryEditorSheet.show(
                          actionContext,
                          trackKey: trackKey,
                          trackTitle: snapshot.title ?? 'Canción',
                          trackArtist: snapshot.artist ?? 'Inutix Music',
                          trackThumbnailUrl: snapshot.thumbnailUrl,
                          existing: activeMemory,
                        ),
                      );
                      return;
                    case 'versions':
                      const codec = InutilTrackLinkCodec();
                      final currentVideoId =
                          codec.extractVideoId(snapshot.sourceUrl ?? '') ??
                          codec.extractVideoId(snapshot.trackId ?? '');
                      unawaited(
                        TrackVersionsSheet.show(
                          actionContext,
                          title: snapshot.title ?? '',
                          artist: snapshot.artist ?? '',
                          currentVideoId: currentVideoId,
                        ),
                      );
                      return;
                    case 'listening-room':
                      unawaited(ListeningRoomSheet.show(actionContext));
                      return;
                    case 'audio-output':
                      unawaited(showAudioOutputPicker(actionContext, ref));
                      return;
                    case 'sleep-timer':
                      unawaited(InutilSleepTimerSheet.show(actionContext));
                      return;
                    case 'audio-effects':
                      unawaited(InutilAudioEffectsSheet.show(actionContext));
                      return;
                    case 'cast':
                      unawaited(showCastDevicesMenu(actionContext));
                      return;
                    case 'download':
                      unawaited(_downloadCurrent(actionContext, ref));
                      return;
                    case 'playlist':
                      unawaited(_showPlaylistPicker(actionContext, ref));
                      return;
                    case 'favorite':
                      unawaited(
                        _toggleFavoriteForSnapshot(
                          context: actionContext,
                          ref: ref,
                          snapshot: snapshot,
                          isFavorite: isFavorite,
                          savedTrackId: savedTrackId,
                          strings: strings,
                        ),
                      );
                      return;
                    case 'artist':
                      onOpenArtist?.call();
                      return;
                    case 'album':
                      onOpenAlbum?.call();
                      return;
                  }
                },
        ),
      );
    }

    final surroundingTheme = _PlayerSurroundingTheme.maybeOf(context);
    final Widget menuButton = surroundingTheme == null
        ? buildButton(context)
        : Theme(
            data: surroundingTheme,
            child: Builder(builder: buildButton),
          );
    return InutixGuideAnchorTarget(
      id: InutixGuideAnchors.playerMenuId,
      child: menuButton,
    );
  }

  Future<void> _downloadCurrent(BuildContext context, WidgetRef ref) async {
    final sourceUrl = snapshot.sourceUrl;
    if (sourceUrl == null || sourceUrl.trim().isEmpty) {
      return;
    }

    final controller = ref.read(downloadControllerProvider.notifier);
    final cancelling =
        ref.read(downloadControllerProvider)[sourceUrl]?.isCancellable == true;
    try {
      if (cancelling) {
        await controller.cancelDownload(sourceUrl);
      } else {
        await controller.downloadAudio(_trackInfoFromSnapshot(sourceUrl, ref));
      }
    } catch (_) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(strings.downloadQueueFailed)));
      return;
    }
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            cancelling ? strings.downloadCancelled : strings.downloadQueued,
          ),
        ),
      );
  }

  Future<void> _showPlaylistPicker(BuildContext context, WidgetRef ref) async {
    final currentTrackId = snapshot.trackId;
    if (currentTrackId == null || currentTrackId.trim().isEmpty) {
      return;
    }

    final playlists = (await ref.read(
      playlistsControllerProvider.future,
    )).where((playlist) => !playlist.isFavorites).toList(growable: false);
    if (!context.mounted) {
      return;
    }
    if (playlists.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.createPlaylistFirst)));
      return;
    }

    final localTracks = await ref
        .read(libraryRepositoryProvider)
        .getLocalTracks();
    final catalogPlaylists = await ref.read(catalogPlaylistsProvider.future);
    if (!context.mounted) {
      return;
    }

    final playlistId = await showAppDialog<String>(
      context: context,
      builder: (context) {
        return PlaylistPickerDialog(
          title: strings.choosePlaylist,
          playlists: playlists,
          tracks: localTracks,
          catalogPlaylists: catalogPlaylists,
        );
      },
    );
    if (playlistId == null || !context.mounted) {
      return;
    }

    if (snapshot.isRemote) {
      final sourceUrl = snapshot.sourceUrl;
      if (sourceUrl == null || sourceUrl.trim().isEmpty) {
        return;
      }
      try {
        final added = await ref
            .read(playlistsControllerProvider.notifier)
            .addRemoteTrackToPlaylist(
              playlistId,
              _trackInfoFromSnapshot(sourceUrl, ref),
            );
        if (added == null) {
          return;
        }
      } catch (error) {
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(error.toString())));
        return;
      }
      if (!context.mounted) {
        return;
      }
    } else {
      await ref
          .read(playlistsControllerProvider.notifier)
          .addTrackToPlaylist(playlistId, currentTrackId);
    }
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(strings.songAddedToPlaylist)));
  }

  TrackInfo _trackInfoFromSnapshot(String sourceUrl, WidgetRef ref) {
    final canonical = ref
        .read(playerControllerProvider.notifier)
        .currentRemoteTrackFor(sourceUrl);
    if (canonical != null) {
      return canonical;
    }
    return TrackInfo(
      id: snapshot.trackId ?? sourceUrl,
      title: snapshot.title ?? strings.noTitle,
      artist: snapshot.artist ?? strings.unknownArtist,
      url: sourceUrl,
      thumbnailUrl: snapshot.thumbnailUrl,
      duration: snapshot.duration,
      album: snapshot.album,
    );
  }
}

class _PlayerOptionsMenu extends StatelessWidget {
  const _PlayerOptionsMenu({
    required this.strings,
    required this.visualBackdropMode,
    this.visualTransitionStyle = PlayerVisualTransitionStyle.blurMorph,
    required this.supportsRemoteVideo,
    required this.canShare,
    required this.canShareMoment,
    this.visualStatusLabel,
    this.canForceLoadVisual = false,
    this.hasEchoMemory = false,
    this.canFindVersions = false,
    required this.canOpenArtist,
    required this.canOpenAlbum,
    required this.canDownload,
    required this.canCancelDownload,
    required this.isFavorite,
  });

  final AppStrings strings;
  final PlayerVisualBackdropMode visualBackdropMode;
  final PlayerVisualTransitionStyle visualTransitionStyle;
  final String? visualStatusLabel;
  final bool canForceLoadVisual;
  final bool supportsRemoteVideo;
  final bool canShare;
  final bool canShareMoment;
  final bool hasEchoMemory;
  final bool canFindVersions;
  final bool canOpenArtist;
  final bool canOpenAlbum;
  final bool canDownload;
  final bool canCancelDownload;
  final bool isFavorite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = AppColors.menuForegroundFor(context);
    final iconColor = AppColors.menuIconFor(context);
    final isCanvasSelected =
        visualBackdropMode == PlayerVisualBackdropMode.videoCanvas;
    final isAnimatedSelected =
        visualBackdropMode == PlayerVisualBackdropMode.appleAnimatedArtwork;

    Widget action({
      required String key,
      required String value,
      required IconData icon,
      required String label,
      bool enabled = true,
      Color? color,
    }) => ListTile(
      key: ValueKey(key),
      enabled: enabled,
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 24,
      horizontalTitleGap: 12,
      leading: Icon(
        icon,
        color: enabled ? color ?? iconColor : iconColor.withValues(alpha: .38),
      ),
      title: Text(
        label,
        style: TextStyle(
          color: enabled ? foreground : foreground.withValues(alpha: .38),
        ),
      ),
      onTap: enabled ? () => Navigator.of(context).pop(value) : null,
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('player-options-menu'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.moreOptions,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: foreground,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('player-options-close'),
                  tooltip: strings.close,
                  color: foreground,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Builder(
              builder: (context) {
                final spanish = strings.language != 'en';
                final activeVisualLabel = isCanvasSelected
                    ? strings.choose('Automático', 'Automatic')
                    : isAnimatedSelected
                    ? strings.playerMenuModeAnimated
                    : strings.playerMenuModeHdCover;
                final activeVisualIcon = isCanvasSelected
                    ? Icons.auto_awesome_motion_rounded
                    : isAnimatedSelected
                    ? Icons.auto_awesome_rounded
                    : Icons.hd_rounded;
                final (IconData activeTransIcon, String activeTransLabel) =
                    switch (visualTransitionStyle) {
                      PlayerVisualTransitionStyle.blurMorph => (
                        Icons.blur_on_rounded,
                        strings.playerVisualTransitionBlurMorph,
                      ),
                      PlayerVisualTransitionStyle.directionalSlide => (
                        Icons.swipe_rounded,
                        strings.playerVisualTransitionSlide,
                      ),
                      PlayerVisualTransitionStyle.spatialFlip => (
                        Icons.threed_rotation_rounded,
                        strings.choose('Giro 3D', '3D Flip'),
                      ),
                      PlayerVisualTransitionStyle.cinematicZoom => (
                        Icons.zoom_in_map_rounded,
                        strings.choose('Zoom Cine', 'Cine Zoom'),
                      ),
                      PlayerVisualTransitionStyle.deckLift => (
                        Icons.layers_rounded,
                        strings.choose('Elevación', 'Deck Lift'),
                      ),
                      PlayerVisualTransitionStyle.prismSweep => (
                        Icons.flare_rounded,
                        strings.choose('Destello', 'Prism Sweep'),
                      ),
                    };

                return Container(
                  key: const ValueKey('player-menu-visual-compact-card'),
                  decoration: BoxDecoration(
                    color: foreground.withValues(alpha: 0.055),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: foreground.withValues(alpha: 0.09),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        key: const ValueKey('player-menu-visual-mode-strip'),
                        onTap: () => Navigator.of(
                          context,
                        ).pop('visual-mode:open-picker'),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                          child: Row(
                            children: [
                              Icon(
                                activeVisualIcon,
                                size: 20,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      strings.playerMenuVisualModeTitle,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: foreground,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (visualStatusLabel != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        visualStatusLabel!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: foreground.withValues(
                                                alpha: 0.65,
                                              ),
                                              fontSize: 11.5,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (canForceLoadVisual) ...[
                                TextButton(
                                  key: const ValueKey(
                                    'player-menu-visual-force-load',
                                  ),
                                  onPressed: () => Navigator.of(
                                    context,
                                  ).pop('visual-mode:force-load'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: scheme.primary,
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text(
                                    spanish ? 'Cargar' : 'Load',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 2),
                              ],
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  activeVisualLabel,
                                  style: TextStyle(
                                    color: scheme.primary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: foreground.withValues(alpha: 0.45),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Divider(
                        height: 1,
                        indent: 14,
                        endIndent: 14,
                        color: foreground.withValues(alpha: 0.08),
                      ),
                      InkWell(
                        key: const ValueKey('player-menu-transition-strip'),
                        onTap: () => Navigator.of(
                          context,
                        ).pop('visual-transition:open-picker'),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
                          child: Row(
                            children: [
                              Icon(
                                activeTransIcon,
                                size: 20,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  strings.playerVisualTransitionTitle,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: foreground,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: foreground.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  activeTransLabel,
                                  style: TextStyle(
                                    color: foreground.withValues(alpha: 0.88),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: foreground.withValues(alpha: 0.45),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            Divider(height: 1, color: foreground.withValues(alpha: 0.10)),
            const SizedBox(height: 6),
            if (AppPlatform.isMobileTargetPlatform(
              Theme.of(context).platform,
            )) ...[
              action(
                key: 'player-menu-cast',
                value: 'cast',
                icon: Icons.cast_rounded,
                label: strings.castTo,
              ),
            ],
            action(
              key: 'player-menu-sleep-timer',
              value: 'sleep-timer',
              icon: Icons.bedtime_outlined,
              label: 'Temporizador de sueño',
            ),
            action(
              key: 'player-menu-audio-effects',
              value: 'audio-effects',
              icon: Icons.graphic_eq_rounded,
              label: strings.equalizerAndAudio,
            ),
            action(
              key: 'player-menu-audio-output',
              value: 'audio-output',
              icon: Icons.speaker_rounded,
              label:
                  AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
                  ? strings.audioOutput
                  : strings.playerAudioOutput,
            ),
            action(
              key: 'player-menu-share',
              value: 'share',
              icon: Icons.share_rounded,
              label: strings.shareSong,
              enabled: canShare,
            ),
            if (canShareMoment)
              action(
                key: 'player-menu-share-moment',
                value: 'share-moment',
                icon: Icons.movie_creation_outlined,
                label: strings.shareMoment,
              ),
            action(
              key: 'player-menu-echo-memory',
              value: 'echo-memory',
              icon: hasEchoMemory
                  ? Icons.auto_stories_rounded
                  : Icons.auto_stories_outlined,
              label: hasEchoMemory
                  ? strings.choose(
                      'Echo Memory · Ver recuerdo',
                      'Echo Memory · View memory',
                    )
                  : strings.choose(
                      'Echo Memory · Guardar recuerdo',
                      'Echo Memory · Save memory',
                    ),
              color: hasEchoMemory
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
            if (canFindVersions)
              action(
                key: 'player-menu-versions',
                value: 'versions',
                icon: Icons.layers_rounded,
                label: strings.choose(
                  'Otras versiones (en vivo, acústica, remix)',
                  'Other versions (live, acoustic, remix)',
                ),
              ),
            action(
              key: 'player-menu-listening-room',
              value: 'listening-room',
              icon: Icons.groups_rounded,
              label: strings.choose(
                'Listening Rooms · Salas con amigos',
                'Listening Rooms · Listen with friends',
              ),
            ),
            if (canOpenArtist)
              action(
                key: 'player-menu-go-to-artist',
                value: 'artist',
                icon: Icons.person_search_rounded,
                label: strings.goToArtist,
              ),
            if (canOpenAlbum)
              action(
                key: 'player-menu-go-to-album',
                value: 'album',
                icon: Icons.album_rounded,
                label: strings.goToAlbum,
              ),
            if (canDownload)
              action(
                key: 'player-menu-download',
                value: 'download',
                icon: canCancelDownload
                    ? Icons.close_rounded
                    : Icons.download_rounded,
                label: canCancelDownload
                    ? strings.cancelDownload
                    : strings.download,
              ),
            action(
              key: 'player-menu-playlist',
              value: 'playlist',
              icon: Icons.playlist_add_rounded,
              label: strings.addToPlaylist,
            ),
            action(
              key: 'player-menu-favorite',
              value: 'favorite',
              icon: isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: isFavorite
                  ? strings.removeFromFavorites
                  : strings.addToFavorites,
              color: isFavorite ? Theme.of(context).colorScheme.primary : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerVisualModePickerSheet extends StatelessWidget {
  const _PlayerVisualModePickerSheet({
    required this.strings,
    required this.currentMode,
    required this.visualStatusLabel,
    required this.canForceLoadVisual,
    required this.supportsRemoteVideo,
  });

  final AppStrings strings;
  final PlayerVisualBackdropMode currentMode;
  final String? visualStatusLabel;
  final bool canForceLoadVisual;
  final bool supportsRemoteVideo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = AppColors.menuForegroundFor(context);
    final spanish = strings.language != 'en';
    final isAuto = currentMode == PlayerVisualBackdropMode.videoCanvas;
    final isAnimated =
        currentMode == PlayerVisualBackdropMode.appleAnimatedArtwork;
    final isHd = !isAuto && !isAnimated;

    Widget row({
      required String key,
      required String value,
      required IconData icon,
      required String title,
      required String subtitle,
      required bool selected,
      required bool enabled,
      String? badge,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: selected
              ? scheme.primary.withValues(alpha: 0.16)
              : foreground.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(key),
            onTap: enabled ? () => Navigator.of(context).pop(value) : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected
                      ? scheme.primary.withValues(alpha: 0.65)
                      : foreground.withValues(alpha: 0.08),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: selected
                        ? scheme.primary
                        : foreground.withValues(alpha: enabled ? 0.80 : 0.35),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: foreground.withValues(
                                    alpha: enabled ? 1.0 : 0.40,
                                  ),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (badge != null) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  badge,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: foreground.withValues(alpha: 0.68),
                            fontSize: 11.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 20,
                      color: scheme.primary,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.playerMenuVisualModeTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: foreground,
                    ),
                  ),
                ),
                if (canForceLoadVisual)
                  TextButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop('visual-mode:force-load'),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(spanish ? 'Cargar' : 'Load'),
                  ),
              ],
            ),
            if (visualStatusLabel != null) ...[
              const SizedBox(height: 4),
              Text(
                visualStatusLabel!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: foreground.withValues(alpha: 0.65),
                ),
              ),
            ],
            const SizedBox(height: 14),
            row(
              key: 'player-menu-visual-canvas',
              value: 'visual-mode:canvas',
              icon: Icons.auto_awesome_motion_rounded,
              title: spanish ? 'Automático' : 'Automatic',
              badge: spanish ? 'Recomendado' : 'Recommended',
              subtitle: spanish
                  ? 'Elige Canvas → Portada animada → Portada HD según disponibilidad y red.'
                  : 'Picks Canvas → Animated cover → HD cover based on availability and network.',
              selected: isAuto,
              enabled: supportsRemoteVideo,
            ),
            row(
              key: 'player-menu-visual-animated',
              value: 'visual-mode:animated',
              icon: Icons.auto_awesome_rounded,
              title: strings.playerMenuModeAnimated,
              subtitle: spanish
                  ? 'Prioriza el video oficial de portada animada del álbum.'
                  : 'Prioritizes the album official animated cover video.',
              selected: isAnimated,
              enabled: supportsRemoteVideo,
            ),
            row(
              key: 'player-menu-visual-hd',
              value: 'visual-mode:hd',
              icon: Icons.hd_rounded,
              title: strings.playerMenuModeHdCover,
              subtitle: spanish
                  ? 'Carátula HD nítida sin consumo de video ni batería extra.'
                  : 'Crisp HD artwork with zero video data usage.',
              selected: isHd,
              enabled: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerTransitionPickerSheet extends StatelessWidget {
  const _PlayerTransitionPickerSheet({
    required this.strings,
    required this.currentStyle,
  });

  final AppStrings strings;
  final PlayerVisualTransitionStyle currentStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = AppColors.menuForegroundFor(context);
    final spanish = strings.language != 'en';

    final items = <({
      PlayerVisualTransitionStyle style,
      IconData icon,
      String title,
      String subtitle,
    })>[
      (
        style: PlayerVisualTransitionStyle.blurMorph,
        icon: Icons.blur_on_rounded,
        title: strings.playerVisualTransitionBlurMorph,
        subtitle: spanish
            ? 'Fundido editorial suave con micro-escala.'
            : 'Smooth editorial cross-dissolve.',
      ),
      (
        style: PlayerVisualTransitionStyle.directionalSlide,
        icon: Icons.swipe_rounded,
        title: strings.playerVisualTransitionSlide,
        subtitle: spanish
            ? 'Desplazamiento direccional al pasar o retroceder.'
            : 'Directional slide synced with Next/Previous.',
      ),
      (
        style: PlayerVisualTransitionStyle.spatialFlip,
        icon: Icons.threed_rotation_rounded,
        title: spanish ? 'Giro 3D' : '3D Flip',
        subtitle: spanish
            ? 'Perspectiva espacial estilo Cover Flow.'
            : 'Spatial 3D Cover Flow perspective flip.',
      ),
      (
        style: PlayerVisualTransitionStyle.cinematicZoom,
        icon: Icons.zoom_in_map_rounded,
        title: spanish ? 'Zoom Cine' : 'Cine Zoom',
        subtitle: spanish
            ? 'Profundidad atmosférica tipo IMAX al cambiar.'
            : 'Atmospheric IMAX-style depth zoom.',
      ),
      (
        style: PlayerVisualTransitionStyle.deckLift,
        icon: Icons.layers_rounded,
        title: spanish ? 'Elevación' : 'Deck Lift',
        subtitle: spanish
            ? 'La nueva pista asciende sobre la anterior en profundidad.'
            : 'Next artwork rises smoothly over the outgoing card.',
      ),
      (
        style: PlayerVisualTransitionStyle.prismSweep,
        icon: Icons.flare_rounded,
        title: spanish ? 'Destello' : 'Prism Sweep',
        subtitle: spanish
            ? 'Haz luminoso prismático con el acento de la portada.'
            : 'Luminous optical prism sweep tinted by the cover.',
      ),
    ];

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              strings.playerVisualTransitionTitle,
              style: theme.textTheme.titleLarge?.copyWith(color: foreground),
            ),
            const SizedBox(height: 12),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: currentStyle == item.style
                      ? scheme.primary.withValues(alpha: 0.16)
                      : foreground.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('player-menu-transition-${item.style.code}'),
                    onTap: () => Navigator.of(context).pop(item.style),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: currentStyle == item.style
                              ? scheme.primary.withValues(alpha: 0.65)
                              : foreground.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            item.icon,
                            size: 20,
                            color: currentStyle == item.style
                                ? scheme.primary
                                : foreground.withValues(alpha: 0.80),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: foreground,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: foreground.withValues(alpha: 0.66),
                                    fontSize: 11.6,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (currentStyle == item.style)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: scheme.primary,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _openShareMomentFromPlayer({
  required BuildContext context,
  required WidgetRef ref,
  required PlayerSnapshot snapshot,
  PlayerVisualEngineKind? visualEngineKind,
  Uri? videoUri,
  Duration videoStartOffset = Duration.zero,
  String? artworkSource,
  String? artworkFallbackSource,
  Color? accentColor,
}) async {
  final visualCache = ref.read(playbackVisualCacheProvider);
  final artwork = ref.read(playbackArtworkProvider);
  final resolvedArtwork = artworkSource ?? artwork.source ?? snapshot.thumbnailUrl;
  final visualIdentity =
      snapshot.trackId ??
      snapshot.sourceUrl ??
      '${snapshot.title ?? ''}|${snapshot.artist ?? ''}';
  // Share Moment previews and exports exactly what the player is showing right
  // now: Canvas keeps the official clip unchanged, Animación uses the official
  // Apple animated cover or animated HD cover motion, and Portada stays on the
  // crisp static cover with zero video substitution.
  final settings = ref.read(settingsControllerProvider).value;
  final resolvedEngineKind =
      visualEngineKind ??
      ((settings?.spotifyCanvasEnabled ?? false)
          ? PlayerVisualEngineKind.canvas
          : (settings?.appleAnimatedArtworkEnabled ?? false)
          ? PlayerVisualEngineKind.animatedCover
          : PlayerVisualEngineKind.hdCover);
  var momentVisualStyle = switch (resolvedEngineKind) {
    PlayerVisualEngineKind.canvas => MomentVisualStyle.canvas,
    PlayerVisualEngineKind.animatedCover => MomentVisualStyle.animatedCover,
    PlayerVisualEngineKind.hdCover => MomentVisualStyle.hdCover,
  };
  Uri? resolvedVideo =
      resolvedEngineKind == PlayerVisualEngineKind.hdCover ? null : videoUri;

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

  // Unified deterministic visual cascade:
  // 1) Canvas (if selected and actually resolved)
  // 2) Apple Animated Cover (if selected or Canvas unavailable)
  // 3) Crisp HD Cover (guaranteed fallback — never pass Canvas with null video!)
  if (resolvedVideo == null) {
    if (resolvedEngineKind == PlayerVisualEngineKind.canvas) {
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
      final effective = spotifyCanvasUrl ?? fallbackVideoUrl;
      resolvedVideo =
          (effective != null
              ? visualCache.videoFileFor(visualIdentity, effective)
              : null) ??
          effective;
      // If Canvas has no playable video, cascade cleanly to Apple Animated Cover.
      if (resolvedVideo == null) {
        final appleFallback = lookupAppleAnimated();
        if (appleFallback != null) {
          resolvedVideo = appleFallback;
          momentVisualStyle = MomentVisualStyle.animatedCover;
        }
      }
    } else if (resolvedEngineKind == PlayerVisualEngineKind.animatedCover) {
      resolvedVideo = lookupAppleAnimated();
    }
  }

  // Final ironclad fallback: if no video asset is available, commit honestly
  // to HD Cover so both live preview and native MP4 render the crisp album art.
  if (resolvedVideo == null &&
      (momentVisualStyle == MomentVisualStyle.canvas ||
          momentVisualStyle == MomentVisualStyle.animatedCover)) {
    momentVisualStyle = MomentVisualStyle.hdCover;
  }

  await showMomentShareSheet(
    context: context,
    initialMode: MomentClipMode.player,
    visualStyle: momentVisualStyle,
    videoUri: resolvedVideo,
    videoStartOffset: videoStartOffset,
    artworkSource: resolvedArtwork,
    artworkFallbackSource: artworkFallbackSource ?? artwork.fallback,
    accentColor: accentColor ?? ref.read(playbackArtworkColorProvider),
  );
}

Future<void> _toggleFavoriteForSnapshot({
  required BuildContext context,
  required WidgetRef ref,
  required PlayerSnapshot snapshot,
  required bool isFavorite,
  required String? savedTrackId,
  required AppStrings strings,
}) async {
  var trackId = savedTrackId;
  final currentTrackId = snapshot.trackId?.trim();

  if (trackId == null && !snapshot.isRemote) {
    trackId = currentTrackId;
  }
  if (trackId == null && isFavorite && !snapshot.isRemote) {
    trackId = currentTrackId;
  }

  if (trackId == null || trackId.isEmpty) {
    final sourceUrl = snapshot.sourceUrl?.trim();
    if (sourceUrl == null || sourceUrl.isEmpty) {
      return;
    }

    try {
      final canonical = ref
          .read(playerControllerProvider.notifier)
          .currentRemoteTrackFor(sourceUrl);
      final remote =
          canonical ??
          TrackInfo(
            id: snapshot.trackId ?? sourceUrl,
            title: snapshot.title ?? strings.noTitle,
            artist: snapshot.artist ?? strings.unknownArtist,
            url: sourceUrl,
            thumbnailUrl: snapshot.thumbnailUrl,
            duration: snapshot.duration,
            album: snapshot.album,
          );
      // Remote tracks are added to Favorites first. Downloading is a
      // best-effort follow-up, so a network failure cannot lose the like.
      final isNowFavorite = await ref
          .read(playlistsControllerProvider.notifier)
          .toggleFavoriteRemote(remote);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              isNowFavorite
                  ? strings.addedToFavorites
                  : strings.removedFromFavorites,
            ),
          ),
        );
      return;
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.toString())));
      return;
    }
  }

  final isNowFavorite = await ref
      .read(playlistsControllerProvider.notifier)
      .toggleFavorite(trackId);
  if (!context.mounted) {
    return;
  }
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          isNowFavorite
              ? strings.addedToFavorites
              : strings.removedFromFavorites,
        ),
      ),
    );
}

/// The quality pill follows each style's time row, above or below its slider.
/// Shared measurement keeps the clock labels aligned without shrinking them.
class _PlaybackTimelineLabels extends StatelessWidget {
  const _PlaybackTimelineLabels({
    required this.positionLabel,
    required this.durationLabel,
    required this.labelStyle,
    required this.positionKey,
    required this.durationKey,
  });

  final String positionLabel;
  final String durationLabel;
  final TextStyle? labelStyle;
  final Key positionKey;
  final Key durationKey;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final effectiveStyle = DefaultTextStyle.of(
        context,
      ).style.merge(labelStyle);
      double widthOf(String value) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: effectiveStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final sideWidth = math.max(
        widthOf(positionLabel),
        widthOf(durationLabel),
      );
      final position = Text(
        positionLabel,
        key: positionKey,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle,
      );
      final duration = Text(
        durationLabel,
        key: durationKey,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle,
      );
      final clocksFit = sideWidth * 2 + 8 <= constraints.maxWidth;
      final pillFits = sideWidth * 2 + 72 <= constraints.maxWidth;
      Widget side(Widget text, AlignmentGeometry alignment) => SizedBox(
        width: sideWidth,
        child: Align(alignment: alignment, child: text),
      );
      final clocks = clocksFit
          ? Row(
              key: const ValueKey('player-timeline-time-row'),
              children: [
                side(position, AlignmentDirectional.centerStart),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: pillFits
                        ? const Center(child: _PlaybackTimelineQuality())
                        : const SizedBox.shrink(),
                  ),
                ),
                side(duration, AlignmentDirectional.centerEnd),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: position,
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: duration,
                ),
              ],
            );
      if (pillFits) return clocks;
      // Large accessibility fonts can consume the entire clock row. Keep the
      // capsule in this label group instead of overflowing into its controls.
      return Column(children: [clocks, const _PlaybackTimelineQuality()]);
    },
  );
}

({TrackInfo track, Uri? preparedUri})? _audibleRemoteAudioFormat(
  PlayerSnapshot snapshot,
  PlayerController controller,
) {
  final sourceUrl = snapshot.sourceUrl?.trim();
  if (sourceUrl == null || sourceUrl.isEmpty) return null;
  final current = controller.currentRemoteTrackFor(sourceUrl);
  final prepared = controller.preparedAudioSourceFor(sourceUrl);
  final preparedTrack = prepared?.track;
  if (prepared != null &&
      prepared.uri.scheme == 'file' &&
      preparedTrack != null) {
    // A downloaded payload can differ from the current online rendition. Its
    // stored format describes the file actually opened by the player.
    return (track: preparedTrack, preparedUri: prepared.uri);
  }
  if (current?.streamUrl?.isNotEmpty == true &&
      preparedTrack?.streamUrl?.isNotEmpty == true &&
      current!.streamUrl != preparedTrack!.streamUrl &&
      (current.streamCodec != preparedTrack.streamCodec ||
          current.streamMimeType != preparedTrack.streamMimeType ||
          current.streamExtension != preparedTrack.streamExtension ||
          current.streamSampleRate != preparedTrack.streamSampleRate ||
          current.streamBitrate != preparedTrack.streamBitrate ||
          current.streamChannels != preparedTrack.streamChannels)) {
    // Native lookahead can replace an old resolved queue entry, while a
    // later recovery can refresh only the current entry. Neither URL alone
    // proves which conflicting format is audible: do not show stale facts.
    return null;
  }
  final track = current?.streamUrl?.isNotEmpty == true
      ? current
      : preparedTrack ?? current;
  if (track == null) return null;
  return (track: track, preparedUri: prepared?.uri);
}

String? _audioQualityForSnapshot(
  PlayerSnapshot? snapshot,
  PlayerController controller,
  AppStrings strings,
) {
  if (snapshot == null ||
      (snapshot.status != PlayerStatus.playing &&
          snapshot.status != PlayerStatus.paused &&
          snapshot.status != PlayerStatus.completed)) {
    return null;
  }
  final sourceUrl = snapshot.sourceUrl?.trim();

  if (snapshot.isRemote) {
    if (sourceUrl == null || sourceUrl.isEmpty) return null;
    final format = _audibleRemoteAudioFormat(snapshot, controller);
    if (format == null) return null;
    final track = format.track;
    return playbackAudioQualityLabel(
      codec: track.streamCodec,
      mimeType: track.streamMimeType,
      extension: track.streamExtension,
      bitrate: track.streamBitrate,
      sampleRate: track.streamSampleRate,
      channels: track.streamChannels,
      stereoLabel: strings.audioQualityStereo,
      monoLabel: strings.audioQualityMono,
      channelCountLabel: strings.audioQualityChannels,
      localSource: format.preparedUri?.scheme == 'file'
          ? format.preparedUri!.toFilePath()
          : null,
    );
  }
  final local = controller.currentLocalTrackFor(snapshot.trackId);
  final format = local?.audioFormat;
  return playbackAudioQualityLabel(
    codec: format?.codec,
    mimeType: format?.mimeType,
    bitrate: format?.bitrate,
    sampleRate: format?.sampleRate,
    channels: format?.channels,
    stereoLabel: strings.audioQualityStereo,
    monoLabel: strings.audioQualityMono,
    channelCountLabel: strings.audioQualityChannels,
    localSource: local?.filePath ?? sourceUrl,
  );
}

String? _localAudioQualitySource(
  PlayerSnapshot? snapshot,
  PlayerController controller,
) {
  if (snapshot == null ||
      snapshot.isRemote ||
      (snapshot.status != PlayerStatus.playing &&
          snapshot.status != PlayerStatus.paused &&
          snapshot.status != PlayerStatus.completed)) {
    return null;
  }
  final local = controller.currentLocalTrackFor(snapshot.trackId);
  // Owned downloads carry resolver facts in the library record. Reading tags
  // again on playback would duplicate that work; probing is only for legacy
  // records and external local files without known technical information.
  if (local?.audioFormat != null) return null;
  final source = local?.filePath ?? snapshot.sourceUrl;
  return source != null && isSupportedLocalAudioQualitySource(source)
      ? source
      : null;
}

class _PlaybackTimelineQuality extends ConsumerWidget {
  const _PlaybackTimelineQuality();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!TickerMode.valuesOf(context).enabled) return const SizedBox.shrink();
    final enabled = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.showAudioQuality ?? false,
      ),
    );
    final controller = ref.watch(playerControllerProvider.notifier);
    final audio = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        final active =
            snapshot != null &&
            (snapshot.status == PlayerStatus.playing ||
                snapshot.status == PlayerStatus.paused ||
                snapshot.status == PlayerStatus.completed);
        final track = enabled && snapshot != null && active && snapshot.isRemote
            ? _audibleRemoteAudioFormat(snapshot, controller)?.track
            : null;
        final localFormat =
            enabled && snapshot != null && active && !snapshot.isRemote
            ? controller.currentLocalTrackFor(snapshot.trackId)?.audioFormat
            : null;
        return (
          queueEntryId: snapshot?.queueEntryId,
          provider: switch (track?.streamSource) {
            'innerTube' || 'innerTubeFallback' => 'YouTube Music',
            'jioSaavn' => 'JioSaavn',
            _ => null,
          },
          tier: playbackAudioQualityTier(
            codec: track?.streamCodec ?? localFormat?.codec,
            mimeType: track?.streamMimeType ?? localFormat?.mimeType,
            bitrate: track?.streamBitrate ?? localFormat?.bitrate,
          ),
          localSource: enabled
              ? _localAudioQualitySource(snapshot, controller)
              : null,
        );
      }),
    );
    final upgrading = ref.watch(
      audioQualityUpgradeStateProvider.select(
        (upgrade) =>
            upgrade.active &&
            audio.queueEntryId != null &&
            upgrade.queueEntryId == audio.queueEntryId,
      ),
    );
    var tier = audio.tier;
    final localSource = audio.localSource;
    if (localSource != null) {
      // This source-keyed future is also used by the artwork overlay. Both
      // consumers share the same bounded probe and cached result.
      final quality = ref
          .watch(localPlaybackAudioQualityProvider(localSource))
          .value;
      if (quality != null) {
        tier = playbackAudioQualityTier(
          codec: quality.codec,
          mimeType: quality.mimeType,
          bitrate: quality.bitrate,
        );
      }
    }
    if (tier == null && !upgrading) return const SizedBox.shrink();
    final strings = ref.watch(appStringsProvider);
    final label = switch (tier) {
      PlaybackAudioQualityTier.low => strings.lowAudioQuality,
      PlaybackAudioQualityTier.standard => strings.standardAudioQuality,
      PlaybackAudioQualityTier.high => strings.highAudioQuality,
      null => null,
    };
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 10,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: AppColors.playbackSecondaryControlForegroundFor(context),
    );
    final primary = upgrading ? strings.improvingAudioQuality : label!;
    return PlayerControlsCapsule(
      key: const ValueKey('player-audio-quality-capsule'),
      child: Padding(
        key: const ValueKey('player-timeline-audio-quality'),
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: LayoutBuilder(
          builder: (context, constraints) {
            double widthOf(String text) {
              final painter = TextPainter(
                text: TextSpan(text: text, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              final width = painter.width;
              painter.dispose();
              return width;
            }

            final source = '\u00b7 ${audio.provider}';
            final showSource =
                !upgrading &&
                audio.provider != null &&
                widthOf(primary) + widthOf(source) + 26 <= constraints.maxWidth;
            final primaryText = Text(
              primary,
              key: ValueKey(
                upgrading
                    ? 'player-audio-quality-upgrading'
                    : 'player-audio-quality-tier',
              ),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            );
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.headphones_rounded,
                  key: const ValueKey('player-audio-quality-headphones'),
                  size: 14,
                  color: style?.color,
                ),
                const SizedBox(width: 4),
                Flexible(child: primaryText),
                if (showSource) ...[
                  const SizedBox(width: 8),
                  Text(
                    source,
                    key: const ValueKey('player-audio-quality-source'),
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ArtworkAudioQualityOverlay extends ConsumerWidget {
  const _ArtworkAudioQualityOverlay({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.showAudioQuality ?? false,
      ),
    );
    String? label;
    if (enabled && TickerMode.valuesOf(context).enabled) {
      final strings = ref.watch(appStringsProvider);
      final controller = ref.watch(playerControllerProvider.notifier);
      // Position updates must not rebuild the cover when its format is unchanged.
      final audio = ref.watch(
        playerControllerProvider.select(
          (player) => (
            label: _audioQualityForSnapshot(player.value, controller, strings),
            localSource: _localAudioQualitySource(player.value, controller),
          ),
        ),
      );
      label = audio.label;
      final localSource = audio.localSource;
      if (localSource != null) {
        final quality = ref
            .watch(localPlaybackAudioQualityProvider(localSource))
            .value;
        if (quality != null) {
          label = playbackAudioQualityLabel(
            codec: quality.codec,
            mimeType: quality.mimeType,
            sampleRate: quality.sampleRate,
            bitrate: quality.bitrate,
            channels: quality.channels,
            localSource: localSource,
            stereoLabel: strings.audioQualityStereo,
            monoLabel: strings.audioQualityMono,
            channelCountLabel: strings.audioQualityChannels,
          );
        }
      }
    }
    return Stack(
      key: const ValueKey('player-artwork-quality-slot'),
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        child,
        if (label != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Padding(
                key: const ValueKey('player-audio-quality-overlay'),
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 7),
                child: Text(
                  label,
                  key: const ValueKey('player-audio-quality'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? AppColors.playbackSecondaryControlForegroundFor(
                            context,
                          )
                        : alwaysDarkPlaybackTheme(
                            Theme.of(context),
                          ).colorScheme.onSurfaceVariant,
                    fontSize: 10,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    shadows: const [
                      Shadow(
                        color: Color(0xDD000000),
                        blurRadius: 2,
                        offset: Offset(0, 1),
                      ),
                      Shadow(color: Color(0x99000000), blurRadius: 4),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

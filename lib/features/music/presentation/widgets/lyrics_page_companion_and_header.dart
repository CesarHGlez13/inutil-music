part of 'lyrics_page.dart';

class _LyricsMobileOrientationLayout extends AnimatedWidget {
  const _LyricsMobileOrientationLayout({
    required this.landscape,
    required Animation<double> animation,
    required this.companionWidth,
    required this.companionSlotWidth,
    required this.header,
    required this.companion,
    required this.content,
  }) : super(listenable: animation);

  final bool landscape;
  final double companionWidth;
  final double companionSlotWidth;
  final Widget header;
  final Widget companion;
  final Widget content;

  Animation<double> get _animation => listenable as Animation<double>;

  @override
  Widget build(BuildContext context) {
    final landscapeFactor = _animation.value.clamp(0.0, 1.0).toDouble();
    final headerFactor = 1 - landscapeFactor;
    final settleFactor = landscape ? landscapeFactor : headerFactor;

    Widget companionFrame({required Widget child, Key? key}) {
      return SizedBox(
        key: key,
        width: companionSlotWidth,
        child: ClipRect(
          child: OverflowBox(
            alignment: AlignmentDirectional.centerStart,
            minWidth: companionWidth,
            maxWidth: companionWidth,
            child: SizedBox(
              key: const ValueKey('lyrics-companion-width'),
              width: companionWidth,
              child: child,
            ),
          ),
        ),
      );
    }

    return Stack(
      key: const ValueKey('lyrics-mobile-orientation-layout'),
      fit: StackFit.expand,
      clipBehavior: Clip.hardEdge,
      children: [
        Column(
          children: [
            if (landscape)
              const SizedBox.shrink(key: ValueKey('lyrics-mobile-header-slot'))
            else
              _LyricsPaintTransition(
                key: const ValueKey('lyrics-mobile-header-layout-transition'),
                opacityKey: const ValueKey(
                  'lyrics-mobile-header-layout-opacity',
                ),
                slideKey: const ValueKey('lyrics-mobile-header-layout-slide'),
                factor: headerFactor,
                hiddenOffset: const Offset(0, -14),
                child: header,
              ),
            Expanded(
              key: const ValueKey('lyrics-mobile-row-region'),
              child: FractionallySizedBox(
                key: const ValueKey('lyrics-side-layout-frame'),
                widthFactor: 1,
                child: Row(
                  children: [
                    if (landscape)
                      companionFrame(
                        key: const ValueKey('lyrics-mobile-companion-slot'),
                        child: _LyricsPaintTransition(
                          key: const ValueKey(
                            'lyrics-mobile-companion-layout-transition',
                          ),
                          opacityKey: const ValueKey(
                            'lyrics-mobile-companion-layout-opacity',
                          ),
                          slideKey: const ValueKey(
                            'lyrics-mobile-companion-layout-slide',
                          ),
                          factor: landscapeFactor,
                          hiddenOffset: const Offset(-24, 0),
                          child: companion,
                        ),
                      )
                    else
                      const SizedBox.shrink(
                        key: ValueKey('lyrics-mobile-companion-slot'),
                      ),
                    Expanded(
                      key: const ValueKey('lyrics-content-region'),
                      child: _LyricsContentSettleTransition(
                        factor: settleFactor,
                        landscape: landscape,
                        child: content,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (landscape && headerFactor > 0.001)
          Align(
            alignment: Alignment.topCenter,
            child: _LyricsPaintTransition(
              key: const ValueKey('lyrics-mobile-header-layout-transition'),
              opacityKey: const ValueKey('lyrics-mobile-header-layout-opacity'),
              slideKey: const ValueKey('lyrics-mobile-header-layout-slide'),
              factor: headerFactor,
              hiddenOffset: const Offset(0, -14),
              allowInteraction: false,
              child: header,
            ),
          ),
        if (!landscape && landscapeFactor > 0.001)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: companionSlotWidth,
            child: companionFrame(
              child: _LyricsPaintTransition(
                key: const ValueKey(
                  'lyrics-mobile-companion-layout-transition',
                ),
                opacityKey: const ValueKey(
                  'lyrics-mobile-companion-layout-opacity',
                ),
                slideKey: const ValueKey(
                  'lyrics-mobile-companion-layout-slide',
                ),
                factor: landscapeFactor,
                hiddenOffset: const Offset(-24, 0),
                allowInteraction: false,
                child: companion,
              ),
            ),
          ),
      ],
    );
  }
}

class _LyricsPaintTransition extends StatelessWidget {
  const _LyricsPaintTransition({
    required this.opacityKey,
    required this.slideKey,
    required this.factor,
    required this.hiddenOffset,
    required this.child,
    this.allowInteraction = true,
    super.key,
  });

  final Key opacityKey;
  final Key slideKey;
  final double factor;
  final Offset hiddenOffset;
  final bool allowInteraction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final progress = factor.clamp(0.0, 1.0).toDouble();
    return Opacity(
      key: opacityKey,
      opacity: progress,
      child: ExcludeSemantics(
        excluding: !allowInteraction || progress < 0.999,
        child: IgnorePointer(
          ignoring: !allowInteraction || progress < 0.999,
          child: Transform.translate(
            key: slideKey,
            offset: hiddenOffset * (1 - progress),
            transformHitTests: false,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _LyricsContentSettleTransition extends StatelessWidget {
  const _LyricsContentSettleTransition({
    required this.factor,
    required this.landscape,
    required this.child,
  });

  final double factor;
  final bool landscape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final progress = factor.clamp(0.0, 1.0).toDouble();
    final hiddenOffset = landscape ? const Offset(18, 0) : const Offset(-18, 0);
    final transitioning = progress < 0.999;
    return ExcludeSemantics(
      excluding: transitioning,
      child: IgnorePointer(
        ignoring: transitioning,
        child: Opacity(
          key: const ValueKey('lyrics-mobile-content-opacity'),
          opacity: 0.72 + (0.28 * progress),
          child: Transform.translate(
            key: const ValueKey('lyrics-mobile-content-slide'),
            offset: hiddenOffset * (1 - progress),
            transformHitTests: false,
            child: RepaintBoundary(
              key: const ValueKey('lyrics-mobile-content-repaint-boundary'),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _SimilarLyricsList extends ConsumerWidget {
  const _SimilarLyricsList({
    required this.candidates,
    required this.onSelected,
  });

  final List<LyricsCandidate> candidates;
  final ValueChanged<LyricsCandidate> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return ListView.separated(
      key: const ValueKey('similar-lyrics-list'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      itemCount: candidates.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final candidate = candidates[index];
        final accent = AppColors.downloadAccentFor(context);
        final duration = candidate.duration;
        final metadata = <String>[
          if (duration != null) _formatLyricsDuration(duration),
          candidate.isSynced
              ? strings.syncedLyricsLabel
              : strings.plainLyricsLabel,
        ].join('  •  ');
        return Material(
          key: ValueKey(
            'similar-lyrics-candidate-'
            '${candidate.document.providerId ?? index}',
          ),
          color: Colors.black.withValues(alpha: 0.46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: accent.withValues(alpha: 0.30)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onSelected(candidate),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    candidate.isSynced
                        ? Icons.graphic_eq_rounded
                        : Icons.subject_rounded,
                    color: accent.withValues(alpha: 0.86),
                    size: 23,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          candidate.trackName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          candidate.artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.67),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          metadata,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.46),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: accent.withValues(alpha: 0.70),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LyricsRoundButton extends StatelessWidget {
  const _LyricsRoundButton({
    required this.tooltip,
    required this.onPressed,
    required this.icon,
    required this.buttonKey,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.downloadAccentFor(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = AppColors.menuBackgroundFor(
      context,
    ).withValues(alpha: isDark ? 0.62 : 0.72);
    final border = AppColors.menuBorderFor(context);
    return SizedBox.square(
      dimension: 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surface,
          shape: BoxShape.circle,
          border: Border.all(color: border),
          boxShadow: [
            BoxShadow(
              color: isDark ? const Color(0x48000000) : const Color(0x20000000),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: IconButton(
          key: buttonKey,
          tooltip: tooltip,
          icon: Icon(icon),
          iconSize: 24,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            maximumSize: const Size.square(48),
            foregroundColor: accent,
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            shape: const CircleBorder(),
          ),
          onPressed: onPressed,
        ),
      ),
    );
  }
}

class _LyricsPlaybackCompanion extends ConsumerWidget {
  const _LyricsPlaybackCompanion({required this.mobileLayout});

  final bool mobileLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          title: snapshot?.title,
          artist: snapshot?.artist,
          thumbnailUrl: snapshot?.thumbnailUrl,
        );
      }),
    );
    final theme = Theme.of(context);
    final title = playback.title?.trim();
    final artist = playback.artist?.trim();
    final radius = BorderRadius.circular(mobileLayout ? 18 : 22);

    return Container(
      key: const ValueKey('lyrics-playback-companion'),
      margin: EdgeInsetsDirectional.fromSTEB(
        mobileLayout ? 8 : 14,
        mobileLayout ? 6 : 12,
        mobileLayout ? 5 : 8,
        mobileLayout ? 6 : 12,
      ),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: radius,
        border: Border.all(color: Colors.transparent),
      ),
      child: DecoratedBox(
        key: const ValueKey('lyrics-companion-glass-surface'),
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: radius,
          border: Border.all(color: Colors.transparent),
        ),
        child: Padding(
          padding: mobileLayout
              ? const EdgeInsets.fromLTRB(12, 12, 12, 0)
              : const EdgeInsets.all(18),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // The compact landscape companion has 113 dp of fixed timeline,
              // transport and spacing. Give the rest to one square and use
              // that exact width for every playback element, so duration and
              // progress can never extend beyond the artwork.
              final mobileArtworkExtent = math.min(
                constraints.maxWidth,
                math.max(0.0, constraints.maxHeight - 113.0),
              );
              final artwork = AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  key: const ValueKey('lyrics-companion-artwork'),
                  borderRadius: BorderRadius.circular(appArtworkRadius),
                  child: SourceImage(
                    source: playback.thumbnailUrl,
                    cacheWidth: mobileLayout ? 512 : 1024,
                    fallback: ColoredBox(
                      key: const ValueKey('lyrics-companion-artwork-fallback'),
                      color: Colors.white.withValues(alpha: 0.08),
                      child: Icon(
                        Icons.music_note_rounded,
                        size: mobileLayout ? 42 : 58,
                        color: Colors.white.withValues(alpha: 0.62),
                      ),
                    ),
                  ),
                ),
              );
              final content = Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (mobileLayout)
                    SizedBox.square(
                      dimension: mobileArtworkExtent,
                      child: artwork,
                    )
                  else
                    Flexible(fit: FlexFit.loose, child: artwork),
                  SizedBox(height: mobileLayout ? 3 : 8),
                  if (!mobileLayout) ...[
                    MarqueeText(
                      title == null || title.isEmpty
                          ? strings.noPlayback
                          : title,
                      key: const ValueKey('lyrics-companion-title'),
                      pause: const Duration(milliseconds: 1700),
                      travel: const Duration(milliseconds: 6200),
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      artist == null || artist.isEmpty
                          ? strings.unknownArtist
                          : artist,
                      key: const ValueKey('lyrics-companion-artist'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.68),
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  _LyricsCompanionTimeline(mobileLayout: mobileLayout),
                  _LyricsCompanionControls(mobileLayout: mobileLayout),
                ],
              );
              if (!mobileLayout) {
                return content;
              }
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(width: mobileArtworkExtent, child: content),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _LyricsCompanionControls extends ConsumerWidget {
  const _LyricsCompanionControls({required this.mobileLayout});

  final bool mobileLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          status: snapshot?.status,
          trackId: snapshot?.trackId,
          sourceUrl: snapshot?.sourceUrl,
          title: snapshot?.title,
          artist: snapshot?.artist,
        );
      }),
    );
    final hasTrack =
        playback.status != null &&
        playback.status != PlayerStatus.idle &&
        playback.status != PlayerStatus.failed &&
        (playback.trackId?.trim().isNotEmpty == true ||
            playback.sourceUrl?.trim().isNotEmpty == true ||
            playback.title?.trim().isNotEmpty == true ||
            playback.artist?.trim().isNotEmpty == true);
    final isPlaying = playback.status == PlayerStatus.playing;
    final foreground = Colors.white.withValues(alpha: 0.94);
    final sideSize = mobileLayout ? 44.0 : 40.0;
    final sideIconSize = mobileLayout ? 28.0 : 26.0;
    final primarySize = mobileLayout ? 48.0 : 46.0;
    final primaryIconSize = isPlaying
        ? mobileLayout
              ? 34.0
              : 32.0
        : mobileLayout
        ? 38.0
        : 36.0;

    IconButton sideControl({
      required Key key,
      required String tooltip,
      required IconData icon,
      required VoidCallback onPressed,
    }) {
      return IconButton(
        key: key,
        tooltip: tooltip,
        icon: Icon(icon),
        iconSize: sideIconSize,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tight(Size.square(sideSize)),
        style: IconButton.styleFrom(
          minimumSize: Size.square(sideSize),
          maximumSize: Size.square(sideSize),
          foregroundColor: foreground,
          disabledForegroundColor: foreground.withValues(alpha: 0.38),
          backgroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
          shape: const CircleBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: hasTrack ? onPressed : null,
      );
    }

    return Transform.translate(
      offset: const Offset(0, -6),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              key: const ValueKey('lyrics-companion-transport-controls'),
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                sideControl(
                  key: const ValueKey('lyrics-companion-previous-control'),
                  tooltip: strings.previous,
                  icon: Icons.skip_previous_rounded,
                  onPressed: () => ref
                      .read(playerControllerProvider.notifier)
                      .playPrevious(),
                ),
                SizedBox.square(
                  dimension: primarySize,
                  child: IconButton(
                    key: const ValueKey('lyrics-companion-primary-control'),
                    tooltip: isPlaying ? strings.pause : strings.play,
                    icon: Transform.translate(
                      offset: isPlaying
                          ? Offset.zero
                          : Offset(mobileLayout ? 1.25 : 1.5, 0),
                      transformHitTests: false,
                      child: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                    iconSize: primaryIconSize,
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints.tight(Size.square(primarySize)),
                    style: IconButton.styleFrom(
                      minimumSize: Size.square(primarySize),
                      maximumSize: Size.square(primarySize),
                      foregroundColor: foreground,
                      disabledForegroundColor: foreground.withValues(
                        alpha: 0.38,
                      ),
                      backgroundColor: Colors.transparent,
                      disabledBackgroundColor: Colors.transparent,
                      shape: const CircleBorder(),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: hasTrack
                        ? () => ref
                              .read(playerControllerProvider.notifier)
                              .togglePlayPause()
                        : null,
                  ),
                ),
                sideControl(
                  key: const ValueKey('lyrics-companion-next-control'),
                  tooltip: strings.next,
                  icon: Icons.skip_next_rounded,
                  onPressed: () =>
                      ref.read(playerControllerProvider.notifier).playNext(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricsCompanionTimeline extends ConsumerWidget {
  const _LyricsCompanionTimeline({required this.mobileLayout});

  final bool mobileLayout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final timeline = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration,
        );
      }),
    );
    final totalMilliseconds = timeline.duration?.inMilliseconds ?? 0;
    final clampedPosition = totalMilliseconds > 0
        ? Duration(
            milliseconds: timeline.position.inMilliseconds.clamp(
              0,
              totalMilliseconds,
            ),
          )
        : timeline.position;
    final labelStyle = TextStyle(
      color: Colors.white.withValues(alpha: 0.68),
      fontSize: mobileLayout ? 10 : 11,
      fontWeight: FontWeight.w800,
    );

    return Column(
      key: const ValueKey('lyrics-companion-timeline-block'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                formatDuration(clampedPosition),
                key: const ValueKey('lyrics-companion-position-label'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: labelStyle,
              ),
            ),
            Expanded(
              child: Text(
                formatDuration(timeline.duration),
                key: const ValueKey('lyrics-companion-duration-label'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: labelStyle,
              ),
            ),
          ],
        ),
        KeyedSubtree(
          key: const ValueKey('lyrics-companion-linear-timeline'),
          child: UniformPlaybackSeekBar(
            key: const ValueKey('lyrics-companion-timeline'),
            sliderKey: const ValueKey('lyrics-companion-linear-seek'),
            sliderThemeKey: const ValueKey('lyrics-companion-slider-theme'),
            position: clampedPosition,
            duration: timeline.duration,
            activeTrackColor: Colors.white.withValues(alpha: 0.88),
            inactiveTrackColor: Colors.white.withValues(alpha: 0.28),
            disabledActiveTrackColor: Colors.white.withValues(alpha: 0.30),
            disabledInactiveTrackColor: Colors.white.withValues(alpha: 0.18),
            semanticsLabel: strings.choose(
              'Barra de reproducción',
              'Playback timeline',
            ),
            onSeek: (position) => unawaited(
              ref.read(playerControllerProvider.notifier).seek(position),
            ),
          ),
        ),
      ],
    );
  }
}

class _LyricsHeader extends ConsumerWidget {
  const _LyricsHeader({
    required this.lookup,
    this.onClose,
    this.onHeaderVerticalDragUpdate,
    this.onHeaderVerticalDragEnd,
  });

  final LyricsLookup? lookup;
  final VoidCallback? onClose;
  final GestureDragUpdateCallback? onHeaderVerticalDragUpdate;
  final GestureDragEndCallback? onHeaderVerticalDragEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final currentLookup = lookup;
    final mobileLayout = _usesMobileLyricsLayout(context);
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          status: snapshot?.status,
          thumbnailUrl: snapshot?.thumbnailUrl,
          hasTrack:
              snapshot?.title?.trim().isNotEmpty == true &&
              snapshot?.status != PlayerStatus.idle &&
              snapshot?.status != PlayerStatus.failed,
        );
      }),
    );
    final isPlaying = playback.status == PlayerStatus.playing;
    final closeAction = onClose ?? () => Navigator.of(context).maybePop();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate:
          onHeaderVerticalDragUpdate ??
          (details) {
            if (details.primaryDelta != null && details.primaryDelta! > 14) {
              closeAction();
            }
          },
      onVerticalDragEnd:
          onHeaderVerticalDragEnd ??
          (details) {
            if (details.primaryVelocity != null &&
                details.primaryVelocity! > 180) {
              closeAction();
            }
          },
      child: Column(
        key: const ValueKey('lyrics-header'),
        mainAxisSize: MainAxisSize.min,
        children: [
          // Handle pill para deslizar hacia abajo y compactar (estilo Spotify)
          Center(
            child: Container(
              width: 42,
              height: 4.5,
              margin: const EdgeInsets.only(top: 8, bottom: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 12, 6),
            child: Row(
              children: [
                if (!mobileLayout) ...[
                  IconButton(
                    key: const ValueKey('lyrics-back-button'),
                    tooltip: strings.back,
                    icon: const Icon(Icons.arrow_back_rounded),
                    color: AppColors.downloadAccentFor(context),
                    onPressed: closeAction,
                  ),
                  const SizedBox(width: 4),
                ],
                if (mobileLayout) ...[
                  _LyricsHeaderArtwork(
                    source: playback.thumbnailUrl,
                    onTap: closeAction,
                    semanticsLabel: currentLookup == null
                        ? strings.choose(
                            'Portada de la canción',
                            'Track artwork',
                          )
                        : strings.choose(
                            'Portada de ${currentLookup.title}',
                            'Artwork for ${currentLookup.title}',
                          ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MarqueeText(
                        strings.lyrics,
                        key: const ValueKey('lyrics-header-title'),
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      MarqueeText(
                        currentLookup == null
                            ? strings.noPlayback
                            : '${currentLookup.title} - ${currentLookup.artist}',
                        key: const ValueKey('lyrics-header-track-title'),
                        pause: const Duration(milliseconds: 1700),
                        travel: const Duration(milliseconds: 6200),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.68),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (mobileLayout)
                  SizedBox.square(
                    dimension: 48,
                    child: IconButton(
                      key: const ValueKey('lyrics-playback-control'),
                      tooltip: isPlaying ? strings.pause : strings.play,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      color: Colors.white,
                      disabledColor: Colors.white.withValues(alpha: 0.36),
                      iconSize: isPlaying ? 36 : 40,
                      onPressed: playback.hasTrack
                          ? () => ref
                                .read(playerControllerProvider.notifier)
                                .togglePlayPause()
                          : null,
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const _LyricsHeaderProgress(),
        ],
      ),
    );
  }
}

class _LyricsHeaderArtwork extends StatelessWidget {
  const _LyricsHeaderArtwork({
    required this.source,
    required this.onTap,
    required this.semanticsLabel,
  });

  final String? source;
  final VoidCallback? onTap;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      key: const ValueKey('lyrics-header-artwork-fallback'),
      color: Colors.white.withValues(alpha: 0.08),
      child: Icon(
        Icons.music_note_rounded,
        size: 22,
        color: Colors.white.withValues(alpha: 0.68),
      ),
    );
    return Semantics(
      image: true,
      button: onTap != null,
      label: semanticsLabel,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(appArtworkRadius),
        child: ClipRRect(
          key: const ValueKey('lyrics-header-artwork'),
          borderRadius: BorderRadius.circular(appArtworkRadius),
          child: SizedBox.square(
            dimension: 42,
            child: SourceImage(
              source: source,
              fallback: fallback,
              cacheWidth: 192,
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricsHeaderProgress extends ConsumerWidget {
  const _LyricsHeaderProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeline = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration,
          isPlaying: snapshot?.status == PlayerStatus.playing,
        );
      }),
    );
    final progressColor = AppColors.downloadAccentFor(context);
    final totalMilliseconds = timeline.duration?.inMilliseconds ?? 0;
    final progress = totalMilliseconds <= 0
        ? 0.0
        : (timeline.position.inMilliseconds / totalMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble();
    final strings = ref.watch(appStringsProvider);

    return PlaybackProgressLine(
      key: const ValueKey('lyrics-header-progress'),
      value: progress,
      color: progressColor,
      animateProgress: timeline.isPlaying,
      progressAnimationKey: const ValueKey('lyrics-header-progress-animation'),
      colorAnimationKey: const ValueKey(
        'lyrics-header-progress-color-animation',
      ),
      fillKey: const ValueKey('lyrics-header-progress-fill'),
      semanticsLabel: strings.choose(
        'Progreso de reproducción',
        'Playback progress',
      ),
    );
  }
}


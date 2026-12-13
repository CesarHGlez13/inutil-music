part of 'player_panel.dart';

class _AppleMusicTimeline extends ConsumerStatefulWidget {
  const _AppleMusicTimeline({
    required this.strings,
    this.compact = false,
    this.trackHeight = appleMusicSliderTrackHeight,
    this.sliderHeight,
    this.showThumb = false,
    this.sliderKey = const ValueKey('apple-player-linear-seek'),
  });

  final AppStrings strings;
  final bool compact;
  final double trackHeight;
  final double? sliderHeight;
  final bool showThumb;
  final Key sliderKey;

  @override
  ConsumerState<_AppleMusicTimeline> createState() =>
      _AppleMusicTimelineState();
}

class _AppleMusicTimelineState extends ConsumerState<_AppleMusicTimeline> {
  double? _dragMilliseconds;

  @override
  Widget build(BuildContext context) {
    final timelineVisible = TickerMode.valuesOf(context).enabled;
    final timeline = ref.watch(
      playerControllerProvider.select((player) {
        // The full player stays mounted behind other tabs. Do not rebuild its
        // slider four times a second while the page is invisible.
        if (!timelineVisible) {
          return (position: Duration.zero, duration: null);
        }
        final snapshot = player.value;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration,
        );
      }),
    );
    final duration = timeline.duration ?? Duration.zero;
    final durationMilliseconds = math.max(0, duration.inMilliseconds);
    final positionMilliseconds = timeline.position.inMilliseconds.clamp(
      0,
      durationMilliseconds,
    );
    final shownMilliseconds = (_dragMilliseconds ?? positionMilliseconds)
        .clamp(0.0, durationMilliseconds.toDouble())
        .toDouble();
    final shownPosition = Duration(milliseconds: shownMilliseconds.round());
    final increasedPosition = Duration(
      milliseconds: math.min(
        durationMilliseconds,
        shownPosition.inMilliseconds + 10000,
      ),
    );
    final decreasedPosition = Duration(
      milliseconds: math.max(0, shownPosition.inMilliseconds - 10000),
    );
    final canSeek = durationMilliseconds > 0;
    final foreground = AppColors.playbackControlForegroundFor(context);
    final secondary = AppColors.playbackSecondaryControlForegroundFor(context);
    final labelStyle = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: secondary,
      fontWeight: FontWeight.w700,
    );
    final positionLabel = formatDuration(shownPosition);
    final durationLabel = formatDuration(duration);

    void seekTo(double milliseconds) {
      final next = Duration(
        milliseconds: milliseconds
            .clamp(0.0, durationMilliseconds.toDouble())
            .round(),
      );
      ref.read(playerControllerProvider.notifier).seek(next);
    }

    void seekBy(Duration delta) {
      seekTo((shownPosition + delta).inMilliseconds.toDouble());
    }

    final slider = Semantics(
      slider: true,
      enabled: canSeek,
      label: widget.strings.nowPlaying,
      value: '${formatDuration(shownPosition)} / ${formatDuration(duration)}',
      increasedValue: formatDuration(increasedPosition),
      decreasedValue: formatDuration(decreasedPosition),
      onIncrease: canSeek ? () => seekBy(const Duration(seconds: 10)) : null,
      onDecrease: canSeek ? () => seekBy(const Duration(seconds: -10)) : null,
      child: ExcludeSemantics(
        child: SizedBox(
          height: widget.sliderHeight ?? (widget.compact ? 16 : 24),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: widget.trackHeight,
              trackShape: const UniformPlaybackSliderTrackShape(),
              activeTrackColor: foreground.withValues(alpha: 0.88),
              inactiveTrackColor: foreground.withValues(alpha: 0.28),
              disabledActiveTrackColor: foreground.withValues(alpha: 0.3),
              disabledInactiveTrackColor: foreground.withValues(alpha: 0.18),
              thumbShape: widget.showThumb
                  ? const RoundSliderThumbShape(
                      enabledThumbRadius: 3.5,
                      disabledThumbRadius: 3.5,
                      elevation: 0,
                      pressedElevation: 0,
                    )
                  : SliderComponentShape.noThumb,
              thumbColor: foreground,
              disabledThumbColor: foreground.withValues(alpha: 0.3),
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(
              key: widget.sliderKey,
              min: 0,
              max: math.max(1, durationMilliseconds).toDouble(),
              value: canSeek ? shownMilliseconds : 0.0,
              onChangeStart: canSeek
                  ? (value) => setState(() => _dragMilliseconds = value)
                  : null,
              onChanged: canSeek
                  ? (value) => setState(() => _dragMilliseconds = value)
                  : null,
              onChangeEnd: canSeek
                  ? (value) {
                      setState(() => _dragMilliseconds = null);
                      seekTo(value);
                    }
                  : null,
            ),
          ),
        ),
      ),
    );
    final labels = _PlaybackTimelineLabels(
      positionLabel: positionLabel,
      durationLabel: durationLabel,
      labelStyle: labelStyle,
      positionKey: const ValueKey('apple-player-position'),
      durationKey: const ValueKey('apple-player-duration'),
    );

    return Column(
      key: const ValueKey('apple-player-timeline'),
      mainAxisSize: MainAxisSize.min,
      children: [slider, labels],
    );
  }
}

/// Opens the same queue used by the player while keeping the current page visible.
Future<void> showDesktopPlaybackQueue(
  BuildContext context,
) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: Colors.black38,
  transitionDuration: const Duration(milliseconds: 220),
  pageBuilder: (context, animation, secondaryAnimation) => Align(
    alignment: Alignment.centerRight,
    child: SizedBox(
      key: const ValueKey('desktop-global-playback-queue'),
      width: math.min(MediaQuery.sizeOf(context).width, 400),
      height: double.infinity,
      child: Material(
        color: Colors.transparent,
        child: Consumer(
          builder: (context, ref, _) => _PlaybackQueuePanel(
            queue: ref.watch(playbackQueueProvider),
            strings: ref.watch(appStringsProvider),
            standaloneRail: true,
            onClose: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    ),
  ),
  transitionBuilder: (context, animation, secondaryAnimation, child) =>
      SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
);

class _QueueHeaderSurface extends StatelessWidget {
  const _QueueHeaderSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      key: const ValueKey('queue-header-surface'),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: PlaybackMenuArtworkBackground(
                key: ValueKey('queue-header-artwork-background'),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _PlaybackQueuePanel extends ConsumerStatefulWidget {
  const _PlaybackQueuePanel({
    required this.queue,
    required this.strings,
    required this.onClose,
    this.standaloneRail = false,
  });

  final PlaybackQueueState queue;
  final AppStrings strings;
  final VoidCallback onClose;
  final bool standaloneRail;

  @override
  ConsumerState<_PlaybackQueuePanel> createState() =>
      _PlaybackQueuePanelState();
}

class _PlaybackQueuePanelState extends ConsumerState<_PlaybackQueuePanel> {
  static const double _estimatedQueueItemExtent = 77;
  final ScrollController _queueScrollController = ScrollController();
  final Map<String, GlobalKey> _queueEntryKeys = <String, GlobalKey>{};

  @override
  void dispose() {
    _queueScrollController.dispose();
    super.dispose();
  }

  GlobalKey _keyForEntry(int index, PlaybackQueueEntry entry) {
    final identity = '$index:${entry.id}';
    return _queueEntryKeys.putIfAbsent(identity, GlobalKey.new);
  }

  void _scrollToCurrentEntry() {
    final queue = widget.queue;
    final index = queue.currentIndex;
    if (index < 0 || index >= queue.entries.length) return;

    final entryKey = _keyForEntry(index, queue.entries[index]);
    Future<void> revealEntry() async {
      final targetContext = entryKey.currentContext;
      if (targetContext == null || !mounted) return;
      await Scrollable.ensureVisible(
        targetContext,
        alignment: 0.35,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeInOutCubic,
      );
    }

    if (entryKey.currentContext != null) {
      unawaited(revealEntry());
      return;
    }
    if (!_queueScrollController.hasClients) return;

    final position = _queueScrollController.position;
    final estimatedOffset = 10 + index * _estimatedQueueItemExtent;
    final targetOffset = estimatedOffset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    unawaited(
      _queueScrollController
          .animateTo(
            targetOffset,
            duration: const Duration(milliseconds: 360),
            curve: Curves.easeInOutCubic,
          )
          .then((_) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (entryKey.currentContext != null) {
                unawaited(revealEntry());
              }
            });
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final queue = widget.queue;
    final strings = widget.strings;
    final onClose = widget.onClose;
    final standaloneRail = widget.standaloneRail;
    final colors = Theme.of(context).colorScheme;
    final playback = ref.watch(
      playerControllerProvider.select(
        (player) => (
          status:
              player.value?.status ??
              const PlayerSnapshot(status: PlayerStatus.idle).status,
          title: player.value?.title,
          artist: player.value?.artist,
          thumbnailUrl: player.value?.thumbnailUrl,
          trackId: player.value?.trackId,
          sourceUrl: player.value?.sourceUrl,
          isRemote: player.value?.isRemote ?? false,
          isExternal: player.value?.isExternal ?? false,
          album: player.value?.album,
          duration: player.value?.duration,
          shuffleEnabled: player.value?.shuffleEnabled ?? false,
          shuffleMode:
              player.value?.effectiveShuffleMode ?? PlaybackShuffleMode.off,
          repeatMode: player.value?.repeatMode ?? PlaybackRepeatMode.off,
        ),
      ),
    );
    final audioState = ref.watch(
      settingsControllerProvider.select((settingsAsync) {
        final s = settingsAsync.asData?.value;
        return (
          crossfadeEnabled: s?.crossfadeEnabled ?? false,
          crossfadeSeconds: (s?.crossfadeDuration ?? defaultCrossfadeDuration)
              .inSeconds,
          eqEnabled: s?.equalizer.enabled ?? false,
          loudnessEnabled: s?.equalizer.loudnessEnabled ?? false,
          playbackSpeed: s?.playbackSpeed ?? defaultPlaybackSpeed,
        );
      }),
    );
    final hasActiveAudioDsp =
        audioState.crossfadeEnabled ||
        audioState.eqEnabled ||
        audioState.loudnessEnabled ||
        (audioState.playbackSpeed - defaultPlaybackSpeed).abs() >= 0.005;
    final audioPillLabel = audioState.crossfadeEnabled
        ? 'Mix ${audioState.crossfadeSeconds}s'
        : audioState.eqEnabled
        ? 'EQ'
        : (audioState.playbackSpeed - defaultPlaybackSpeed).abs() >= 0.005
        ? formatPlaybackSpeedLabel(audioState.playbackSpeed)
        : strings.choose('Audio', 'Audio');
    final upcomingCount =
        queue.currentIndex >= 0 && queue.currentIndex < queue.entries.length - 1
        ? queue.entries.length - queue.currentIndex - 1
        : 0;
    final currentEntry =
        queue.currentIndex >= 0 && queue.currentIndex < queue.entries.length
        ? queue.entries[queue.currentIndex]
        : null;
    final currentTitle = currentEntry?.title ?? playback.title;
    final currentArtist = currentEntry?.artist ?? playback.artist;
    final currentThumbnail =
        currentEntry?.thumbnailUrl ?? playback.thumbnailUrl;
    final isPlaying = playback.status == PlayerStatus.playing;
    final hasCurrentTrack =
        currentEntry != null ||
        (playback.status != PlayerStatus.idle &&
            playback.status != PlayerStatus.failed &&
            currentTitle?.trim().isNotEmpty == true);
    final currentSnapshot = PlayerSnapshot(
      status: playback.status,
      trackId: playback.trackId,
      sourceUrl: playback.sourceUrl,
      title: playback.title,
      artist: playback.artist,
      album: playback.album,
      thumbnailUrl: playback.thumbnailUrl,
      duration: playback.duration,
      isRemote: playback.isRemote,
      isExternal: playback.isExternal,
    );
    final savedTrack = ref.watch(playbackLocalTrackProvider);
    final savedTrackId = savedTrack?.id;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select(
        (ids) =>
            ids.contains(playback.trackId) ||
            (savedTrackId != null && ids.contains(savedTrackId)),
      ),
    );
    final canFavorite =
        hasCurrentTrack &&
        !playback.isExternal &&
        (playback.trackId?.trim().isNotEmpty == true ||
            playback.sourceUrl?.trim().isNotEmpty == true);
    final queueActionTextStyle = Theme.of(
      context,
    ).textTheme.labelLarge?.copyWith(fontSize: 13, fontWeight: FontWeight.w800);
    final secondaryActionBg = colors.onSurface.withValues(alpha: 0.11);
    final secondaryActionFg = AppColors.contentHeadingFor(context);
    final secondaryActionSide = BorderSide(
      color: colors.onSurface.withValues(alpha: 0.14),
    );
    return ClipRRect(
      borderRadius: standaloneRail
          ? BorderRadius.zero
          : BorderRadius.circular(22),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.68),
            borderRadius: standaloneRail ? null : BorderRadius.circular(22),
            border: standaloneRail
                ? Border(
                    left: BorderSide(
                      color: colors.onSurface.withValues(alpha: 0.10),
                    ),
                  )
                : Border.all(color: colors.onSurface.withValues(alpha: 0.12)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _QueueHeaderSurface(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 10, 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          SizedBox.square(
                            dimension: 52,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                appArtworkRadius,
                              ),
                              child: ColoredBox(
                                color: colors.surfaceContainerHighest,
                                child: currentThumbnail == null
                                    ? Icon(
                                        Icons.music_note_rounded,
                                        size: 24,
                                        color: colors.onSurfaceVariant,
                                      )
                                    : SourceImage(
                                        source: currentThumbnail,
                                        fit: BoxFit.cover,
                                        cacheWidth: 256,
                                        fallback: Icon(
                                          Icons.music_note_rounded,
                                          size: 24,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                MarqueeText(
                                  currentTitle?.trim().isNotEmpty == true
                                      ? currentTitle!
                                      : strings.noPlayback,
                                  key: const ValueKey('queue-current-title'),
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w900,
                                        color: AppColors.contentHeadingFor(
                                          context,
                                        ),
                                      ),
                                ),
                                if (currentArtist?.trim().isNotEmpty ==
                                    true) ...[
                                  const SizedBox(height: 2),
                                  MarqueeText(
                                    currentArtist!,
                                    key: const ValueKey('queue-current-artist'),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          fontSize: 14,
                                          color: AppColors.contentSubtitleFor(
                                            context,
                                          ),
                                        ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          SizedBox.square(
                            dimension: 48,
                            child: IconButton(
                              key: const ValueKey('queue-favorite-toggle'),
                              tooltip: isFavorite
                                  ? strings.removeFromFavorites
                                  : strings.addToFavorites,
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                isFavorite
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 26,
                              ),
                              color: isFavorite
                                  ? colors.primary
                                  : AppColors.contentHeadingFor(context),
                              onPressed: !canFavorite
                                  ? null
                                  : () => unawaited(
                                      _toggleFavoriteForSnapshot(
                                        context: context,
                                        ref: ref,
                                        snapshot: currentSnapshot,
                                        isFavorite: isFavorite,
                                        savedTrackId: savedTrack?.id,
                                        strings: strings,
                                      ),
                                    ),
                            ),
                          ),
                          SizedBox.square(
                            dimension: 48,
                            child: IconButton(
                              key: const ValueKey('queue-close'),
                              tooltip: strings.close,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(
                                width: 48,
                                height: 48,
                              ),
                              icon: const Icon(Icons.close_rounded, size: 20),
                              onPressed: onClose,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              key: const ValueKey('queue-playback-toggle'),
                              onPressed: hasCurrentTrack
                                  ? () => unawaited(
                                      ref
                                          .read(
                                            playerControllerProvider.notifier,
                                          )
                                          .togglePlayPause(),
                                    )
                                  : null,
                              icon: Icon(
                                isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 19,
                              ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  isPlaying
                                      ? strings.pause
                                      : strings.playbackPaused,
                                  maxLines: 1,
                                ),
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                textStyle: queueActionTextStyle,
                                backgroundColor: colors.primary,
                                foregroundColor: colors.onPrimary,
                                disabledBackgroundColor: colors.primary
                                    .withValues(alpha: 0.35),
                                disabledForegroundColor: colors.onPrimary
                                    .withValues(alpha: 0.75),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              key: const ValueKey('queue-view-in-list'),
                              onPressed:
                                  queue.currentIndex >= 0 &&
                                      queue.currentIndex < queue.entries.length
                                  ? _scrollToCurrentEntry
                                  : null,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                textStyle: queueActionTextStyle?.copyWith(
                                  fontSize: 12,
                                ),
                                backgroundColor: secondaryActionBg,
                                foregroundColor: secondaryActionFg,
                                disabledBackgroundColor: secondaryActionBg
                                    .withValues(alpha: 0.45),
                                disabledForegroundColor: secondaryActionFg
                                    .withValues(alpha: 0.45),
                                side: secondaryActionSide,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(strings.viewInList, maxLines: 1),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              key: const ValueKey('queue-play-next'),
                              onPressed: hasCurrentTrack
                                  ? () => unawaited(
                                      ref
                                          .read(
                                            playerControllerProvider.notifier,
                                          )
                                          .playNext(),
                                    )
                                  : null,
                              icon: const Icon(
                                Icons.skip_next_rounded,
                                size: 19,
                              ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(strings.next, maxLines: 1),
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                textStyle: queueActionTextStyle,
                                backgroundColor: secondaryActionBg,
                                foregroundColor: secondaryActionFg,
                                disabledBackgroundColor: secondaryActionBg
                                    .withValues(alpha: 0.45),
                                disabledForegroundColor: secondaryActionFg
                                    .withValues(alpha: 0.45),
                                side: secondaryActionSide,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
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
              Divider(
                key: const ValueKey('queue-list-divider'),
                height: 1,
                color: colors.onSurface.withValues(alpha: 0.1),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            strings.playbackQueueSummary(queue.entries.length),
                            key: const ValueKey('queue-title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.contentHeadingFor(context),
                                ),
                          ),
                        ),
                        if (upcomingCount > 0) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: colors.primary.withValues(alpha: 0.28),
                              ),
                            ),
                            child: Text(
                              strings.choose(
                                '+$upcomingCount sig.',
                                '+$upcomingCount up next',
                              ),
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _QueueQuickControlChip(
                            key: const ValueKey('queue-quick-shuffle'),
                            icon:
                                playback.shuffleMode ==
                                    PlaybackShuffleMode.smart
                                ? Icons.auto_awesome_rounded
                                : playback.shuffleMode ==
                                      PlaybackShuffleMode.discovery
                                ? Icons.explore_rounded
                                : Icons.shuffle_rounded,
                            label: switch (playback.shuffleMode) {
                              PlaybackShuffleMode.smart => strings.choose(
                                'Inteligente',
                                'Smart',
                              ),
                              PlaybackShuffleMode.discovery => strings.choose(
                                'Sin repetir',
                                'Spread',
                              ),
                              _ => strings.choose('Aleatorio', 'Shuffle'),
                            },
                            active: playback.shuffleEnabled,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              final next = ref
                                  .read(playerControllerProvider.notifier)
                                  .cycleShuffleMode();
                              showShuffleModeFeedback(
                                context,
                                next,
                                spanish: strings.language != 'en',
                              );
                            },
                            onLongPress: () => unawaited(
                              showPlayerShuffleModeSheet(context, ref),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _QueueQuickControlChip(
                            key: const ValueKey('queue-quick-repeat'),
                            icon: playback.repeatMode == PlaybackRepeatMode.one
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                            label: switch (playback.repeatMode) {
                              PlaybackRepeatMode.one => strings.choose(
                                'Repetir 1',
                                'Repeat 1',
                              ),
                              PlaybackRepeatMode.all => strings.choose(
                                'Repetir todo',
                                'Repeat all',
                              ),
                              PlaybackRepeatMode.off => strings.choose(
                                'Repetir',
                                'Repeat',
                              ),
                            },
                            active:
                                playback.repeatMode != PlaybackRepeatMode.off,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .cycleRepeatMode();
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _QueueQuickControlChip(
                            key: const ValueKey('queue-quick-audio'),
                            icon: Icons.graphic_eq_rounded,
                            label: audioPillLabel,
                            active: hasActiveAudioDsp,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              unawaited(InutilAudioEffectsSheet.show(context));
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: queue.entries.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            strings.playbackQueueEmpty,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.contentSubtitleFor(context),
                            ),
                          ),
                        ),
                      )
                    : ReorderableListView.builder(
                        scrollController: _queueScrollController,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: queue.entries.length,
                        itemBuilder: (context, index) {
                          final entry = queue.entries[index];
                          final isCurrent = index == queue.currentIndex;
                          final isPlayed =
                              queue.currentIndex >= 0 &&
                              index < queue.currentIndex;
                          return Padding(
                            key: ValueKey('playback-queue-$index-${entry.id}'),
                            padding: EdgeInsets.only(
                              bottom: index == queue.entries.length - 1 ? 0 : 4,
                            ),
                            child: ReorderableDelayedDragStartListener(
                              index: index,
                              child: KeyedSubtree(
                                key: _keyForEntry(index, entry),
                                child: _PlaybackQueueTile(
                                  entry: entry,
                                  isCurrent: isCurrent,
                                  isPlayed: isPlayed,
                                  isPlaying: isCurrent && isPlaying,
                                  onTap: isCurrent
                                      ? null
                                      : () {
                                          unawaited(
                                            ref
                                                .read(
                                                  playerControllerProvider
                                                      .notifier,
                                                )
                                                .playQueueIndex(index),
                                          );
                                        },
                                ),
                              ),
                            ),
                          );
                        },
                        onReorderItem: (oldIndex, newIndex) {
                          unawaited(
                            ref
                                .read(playerControllerProvider.notifier)
                                .reorderQueue(oldIndex, newIndex),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueueQuickControlChip extends StatelessWidget {
  const _QueueQuickControlChip({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = active
        ? colors.primary
        : AppColors.contentHeadingFor(context).withValues(alpha: 0.86);
    return Material(
      color: active
          ? colors.primary.withValues(alpha: 0.16)
          : colors.onSurface.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? colors.primary.withValues(alpha: 0.42)
                  : colors.onSurface.withValues(alpha: 0.10),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w700,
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

class _PlaybackQueueTile extends StatefulWidget {
  const _PlaybackQueueTile({
    required this.entry,
    required this.isCurrent,
    this.isPlayed = false,
    required this.isPlaying,
    required this.onTap,
  });

  final PlaybackQueueEntry entry;
  final bool isCurrent;
  final bool isPlayed;
  final bool isPlaying;
  final VoidCallback? onTap;

  @override
  State<_PlaybackQueueTile> createState() => _PlaybackQueueTileState();
}

class _PlaybackQueueTileState extends State<_PlaybackQueueTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final isCurrent = widget.isCurrent;
    final isPlayed = widget.isPlayed;
    final isPlaying = widget.isPlaying;
    final colors = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Opacity(
          opacity: isPlayed ? 0.56 : 1.0,
          child: Material(
            color: isCurrent
                ? colors.primary.withValues(alpha: 0.15)
                : _hovered
                ? colors.onSurface.withValues(alpha: 0.09)
                : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: isCurrent
                  ? BorderSide(color: colors.primary.withValues(alpha: 0.34))
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    if (isCurrent) ...[
                      Container(
                        width: 3,
                        height: 34,
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ],
                    SizedBox.square(
                      dimension: 52,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(
                              appArtworkRadius,
                            ),
                            child: ColoredBox(
                              color: colors.surfaceContainerHighest,
                              child: entry.thumbnailUrl == null
                                  ? const Icon(
                                      Icons.music_note_rounded,
                                      size: 22,
                                    )
                                  : SourceImage(
                                      source: entry.thumbnailUrl,
                                      fit: BoxFit.cover,
                                      cacheWidth: 256,
                                      fallback: const Icon(
                                        Icons.music_note_rounded,
                                        size: 22,
                                      ),
                                    ),
                            ),
                          ),
                          if (isCurrent || _hovered)
                            NowPlayingEqualizerOverlay(
                              key: ValueKey('queue-now-playing-${entry.id}'),
                              isPlaying: isPlaying,
                              width: 52,
                              height: 20,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: isCurrent
                                  ? FontWeight.w900
                                  : FontWeight.w700,
                              color: isCurrent
                                  ? colors.primary
                                  : AppColors.contentTitleFor(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            entry.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontSize: 12.5,
                                  color: AppColors.contentSubtitleFor(context),
                                ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.drag_handle_rounded,
                      size: 18,
                      color: AppColors.contentSubtitleFor(
                        context,
                      ).withValues(alpha: 0.45),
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

class _MobilePlaybackQueuePage extends ConsumerWidget {
  const _MobilePlaybackQueuePage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playbackQueueProvider);
    final strings = ref.watch(appStringsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        systemStatusBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const PlayerPlaybackGradientBackground(),
            SafeArea(
              child: _PlaybackQueuePanel(
                queue: queue,
                strings: strings,
                standaloneRail: true,
                onClose: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


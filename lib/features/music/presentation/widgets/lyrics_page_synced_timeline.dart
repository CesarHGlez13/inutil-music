part of 'lyrics_page.dart';

class _SyncedLyricsTimeline extends ConsumerStatefulWidget {
  const _SyncedLyricsTimeline({
    required this.lines,
    required this.romanizedLines,
    required this.offset,
    required this.sourceFooter,
    required this.lyricsCentered,
    required this.animationStyle,
    required this.selectingLines,
    required this.selectedLines,
    required this.onSelectLine,
    this.monotonicClock,
    this.isTranslation = false,
  });

  final List<LyricLine> lines;
  final List<String>? romanizedLines;
  final bool isTranslation;
  final Duration offset;
  final String sourceFooter;
  final bool lyricsCentered;
  final LyricsAnimationStyle animationStyle;
  final bool selectingLines;
  final Set<int> selectedLines;
  final ValueChanged<int> onSelectLine;
  final Duration Function()? monotonicClock;

  @override
  ConsumerState<_SyncedLyricsTimeline> createState() =>
      _SyncedLyricsTimelineState();
}

const _minimumInferredInstrumentalIntro = Duration(seconds: 4);
const _minimumUnmarkedLyricGap = Duration(seconds: 12);
const _minimumInferredInstrumentalGap = Duration(seconds: 4);
const _instrumentalLyricsLineExtent = 72.0;

class _LyricsTimelineEntry {
  _LyricsTimelineEntry.lyric({
    required LyricLine line,
    required this.sourceIndex,
  }) : timestamp = line.timestamp,
       line = line,
       instrumentalEnd = null,
       inferred = false;

  const _LyricsTimelineEntry.instrumental({
    required this.timestamp,
    required this.instrumentalEnd,
    required this.sourceIndex,
    this.inferred = false,
  }) : line = null;

  final Duration timestamp;
  final Duration? instrumentalEnd;
  final LyricLine? line;
  final int sourceIndex;
  final bool inferred;

  bool get isInstrumental => line == null;
}

List<_LyricsTimelineEntry> _buildLyricsTimelineEntries(
  List<LyricLine> lines,
  Duration offset,
) {
  if (lines.isEmpty) {
    return const [];
  }

  final entries = <_LyricsTimelineEntry>[];
  var index = 0;
  while (index < lines.length) {
    final line = lines[index];
    if (line.text.trim().isNotEmpty) {
      final introDuration = line.timestamp - offset;
      if (entries.isEmpty &&
          introDuration >= _minimumInferredInstrumentalIntro) {
        entries.add(
          _LyricsTimelineEntry.instrumental(
            // Entries normally live in lyric time (playback + offset). Give a
            // synthetic intro the lyric-time equivalent of playback zero so
            // both its progress and tap target remain correct for any offset.
            timestamp: offset,
            instrumentalEnd: line.timestamp,
            sourceIndex: -1,
            inferred: true,
          ),
        );
      }
      entries.add(_LyricsTimelineEntry.lyric(line: line, sourceIndex: index));
      final nextIndex = index + 1;
      if (nextIndex < lines.length && lines[nextIndex].text.trim().isNotEmpty) {
        final inferredStart = _inferredInstrumentalStart(
          line,
          lines[nextIndex],
        );
        if (inferredStart != null) {
          entries.add(
            _LyricsTimelineEntry.instrumental(
              timestamp: inferredStart,
              instrumentalEnd: lines[nextIndex].timestamp,
              sourceIndex: index,
              inferred: true,
            ),
          );
        }
      }
      index += 1;
      continue;
    }

    // Timed empty LRC rows explicitly mark the point where vocals stop.
    // Collapse consecutive markers so the instrumental animation remains a
    // single continuous row instead of restarting at every empty timestamp.
    final firstBlankIndex = index;
    final start = line.timestamp;
    do {
      index += 1;
    } while (index < lines.length && lines[index].text.trim().isEmpty);
    final end = index < lines.length ? lines[index].timestamp : null;
    if (end == null || end > start) {
      entries.add(
        _LyricsTimelineEntry.instrumental(
          timestamp: start,
          instrumentalEnd: end,
          sourceIndex: firstBlankIndex,
        ),
      );
    }
  }
  return List.unmodifiable(entries);
}

Duration? _inferredInstrumentalStart(LyricLine current, LyricLine next) {
  if (current.hasWordTiming) {
    final end = current.words.fold<Duration>(
      current.timestamp,
      (latest, word) => word.end > latest ? word.end : latest,
    );
    return next.timestamp - end >= _minimumInferredInstrumentalGap ? end : null;
  }
  final distance = next.timestamp - current.timestamp;
  if (distance < _minimumUnmarkedLyricGap) {
    return null;
  }

  // Some providers omit the timed empty row used for instrumental sections.
  // Keep a generous, text-aware window for the sung line before inferring a
  // break, so sustained words and ordinary compositional pauses stay intact.
  final characterCount = current.text.runes.length;
  final holdMilliseconds = (5600 + (characterCount * 55)).clamp(6500, 8500);
  final start = current.timestamp + Duration(milliseconds: holdMilliseconds);
  if (next.timestamp - start < _minimumInferredInstrumentalGap) {
    return null;
  }
  return start;
}

typedef _LyricsPlaybackClockSample = ({
  Duration position,
  PlayerStatus status,
  String? identity,
});

String? _lyricsPlaybackIdentity(PlayerSnapshot snapshot) {
  final stableIdentity =
      snapshot.queueEntryId ?? snapshot.trackId ?? snapshot.sourceUrl;
  if (stableIdentity != null && stableIdentity.trim().isNotEmpty) {
    return stableIdentity;
  }
  final title = snapshot.title?.trim();
  if (title == null || title.isEmpty) {
    return null;
  }
  return '$title\u0000${snapshot.artist?.trim() ?? ''}';
}

class _SyncedLyricsTimelineState extends ConsumerState<_SyncedLyricsTimeline>
    with WidgetsBindingObserver {
  late int _activeIndex;
  late List<_LyricsTimelineEntry> _entries;
  final ScrollController _scrollController = ScrollController();
  ProviderSubscription<_LyricsPlaybackClockSample?>? _playbackSubscription;
  Stopwatch? _ownedMonotonicClock;
  late final Duration Function() _monotonicNow;
  late final ValueNotifier<LyricsWordPlaybackSample> _wordPlayback;
  _LyricsPlaybackClockSample? _playbackSample;
  Duration _playbackAnchor = Duration.zero;
  Duration _monotonicAnchor = Duration.zero;
  Timer? _lineBoundaryTimer;
  int _lineBoundaryGeneration = 0;
  Timer? _resumeAutoScrollTimer;
  bool _autoScrollSuspended = false;
  bool _tickerModeEnabled = true;
  bool _appActive = true;
  double? _activeScaledFontSize;
  double? _layoutWidth;
  double? _viewportHeight;
  List<double> _lineExtents = const [];
  List<double> _lineOffsets = const [0];
  double _linesStartOffset = 0;
  List<_LyricsTimelineEntry>? _measuredEntries;
  List<String>? _measuredRomanizedLines;
  double? _measuredContentWidth;
  double? _measuredActiveFontSize;
  double? _measuredInactiveFontSize;
  TextStyle? _measuredInheritedStyle;
  TextHeightBehavior? _measuredTextHeightBehavior;
  TextWidthBasis? _measuredTextWidthBasis;
  LyricsTextAccessibilityOverrides? _measuredAccessibility;
  TextScaler? _measuredTextScaler;
  TextDirection? _measuredTextDirection;
  Locale? _measuredLocale;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appActive = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    final injectedClock = widget.monotonicClock;
    if (injectedClock == null) {
      final clock = Stopwatch()..start();
      _ownedMonotonicClock = clock;
      _monotonicNow = () => clock.elapsed;
    } else {
      _monotonicNow = injectedClock;
    }
    _entries = _buildLyricsTimelineEntries(widget.lines, widget.offset);
    final initialSnapshot = ref.read(playerControllerProvider).value;
    final initialPosition =
        initialSnapshot?.position ??
        ref.read(currentPlaybackPositionProvider) ??
        Duration.zero;
    _activeIndex = _activeTimelineEntryIndex(
      _entries,
      initialPosition + widget.offset,
    );
    _wordPlayback = ValueNotifier(
      LyricsWordPlaybackSample(
        position: initialPosition + widget.offset,
        sampledAt: _monotonicNow(),
        isPlaying:
            _presentationActive &&
            initialSnapshot?.status == PlayerStatus.playing,
      ),
    );
    _playbackSubscription = ref.listenManual<_LyricsPlaybackClockSample?>(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        if (snapshot == null) {
          return null;
        }
        return (
          position: snapshot.position,
          status: snapshot.status,
          identity: _lyricsPlaybackIdentity(snapshot),
        );
      }),
      (_, sample) {
        if (sample != null) {
          _acceptPlaybackSample(sample);
        }
      },
      fireImmediately: true,
    );
    _scheduleAutoScroll();
  }

  @override
  void didUpdateWidget(covariant _SyncedLyricsTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectingLines != widget.selectingLines) {
      _resumeAutoScrollTimer?.cancel();
      if (widget.selectingLines && _scrollController.hasClients) {
        // Stop an in-flight follow animation at its current position.
        _scrollController.jumpTo(_scrollController.offset);
      } else if (!widget.selectingLines) {
        _autoScrollSuspended = false;
        _scheduleAutoScroll();
      }
    }
    final linesChanged = !identical(oldWidget.lines, widget.lines);
    final offsetChanged = oldWidget.offset != widget.offset;
    if (linesChanged || offsetChanged) {
      _entries = _buildLyricsTimelineEntries(widget.lines, widget.offset);
    }
    if (linesChanged || offsetChanged) {
      _updateActiveLine(_estimatedPlaybackPosition(), notify: false);
      _scheduleNextLineBoundary();
      _publishWordPlayback();
    }
    if (linesChanged ||
        offsetChanged ||
        !identical(oldWidget.romanizedLines, widget.romanizedLines)) {
      _invalidateLineMetrics();
      _scheduleAutoScroll();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerModeEnabled = TickerMode.valuesOf(context).enabled;
    if (_tickerModeEnabled != tickerModeEnabled) {
      _tickerModeEnabled = tickerModeEnabled;
      _publishWordPlayback();
      if (tickerModeEnabled) {
        _updateActiveLine(_estimatedPlaybackPosition(), notify: false);
        _scheduleNextLineBoundary();
        _scheduleAutoScroll();
      } else {
        _cancelLineBoundaryTimer();
      }
    }
    final nextActiveScaledFontSize = MediaQuery.textScalerOf(
      context,
    ).scale(_lyricsTypographyFor(context).active);
    final previousActiveScaledFontSize = _activeScaledFontSize;
    _activeScaledFontSize = nextActiveScaledFontSize;
    if (previousActiveScaledFontSize != null &&
        previousActiveScaledFontSize != nextActiveScaledFontSize) {
      _scheduleAutoScroll();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playbackSubscription?.close();
    _wordPlayback.dispose();
    _cancelLineBoundaryTimer();
    _resumeAutoScrollTimer?.cancel();
    _ownedMonotonicClock?.stop();
    _scrollController.dispose();
    super.dispose();
  }

  bool get _presentationActive => _tickerModeEnabled && _appActive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_appActive == active) return;
    _appActive = active;
    _publishWordPlayback();
    if (active) {
      _updateActiveLine(_estimatedPlaybackPosition());
      _scheduleNextLineBoundary();
      _scheduleAutoScroll();
    } else {
      _cancelLineBoundaryTimer();
      _resumeAutoScrollTimer?.cancel();
      _resumeAutoScrollTimer = null;
      _autoScrollSuspended = false;
      // Stop an outstanding scroll rather than carrying its ticker into the
      // background. Returning to Lyrics recenters from the current clock.
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.offset);
      }
    }
  }

  void _acceptPlaybackSample(_LyricsPlaybackClockSample sample) {
    _playbackSample = sample;
    _playbackAnchor = sample.position;
    _monotonicAnchor = _monotonicNow();
    _publishWordPlayback();
    if (_presentationActive) {
      _updateActiveLine(sample.position);
    }
    _scheduleNextLineBoundary();
  }

  Duration _estimatedPlaybackPosition() {
    final sample = _playbackSample;
    if (sample == null || sample.status != PlayerStatus.playing) {
      return _playbackAnchor;
    }
    final elapsed = _monotonicNow() - _monotonicAnchor;
    return elapsed.isNegative ? _playbackAnchor : _playbackAnchor + elapsed;
  }

  void _publishWordPlayback() {
    _wordPlayback.value = LyricsWordPlaybackSample(
      position: _estimatedPlaybackPosition() + widget.offset,
      sampledAt: _monotonicNow(),
      isPlaying:
          _presentationActive &&
          _playbackSample?.status == PlayerStatus.playing,
    );
  }

  bool _updateActiveLine(Duration position, {bool notify = true}) {
    final next = _activeTimelineEntryIndex(_entries, position + widget.offset);
    if (next == _activeIndex || !mounted) {
      return false;
    }
    if (notify) {
      setState(() {
        _activeIndex = next;
      });
    } else {
      _activeIndex = next;
    }
    if (_presentationActive) {
      _scheduleAutoScroll();
    }
    return true;
  }

  void _cancelLineBoundaryTimer() {
    _lineBoundaryGeneration += 1;
    _lineBoundaryTimer?.cancel();
    _lineBoundaryTimer = null;
  }

  void _scheduleNextLineBoundary() {
    _cancelLineBoundaryTimer();
    final sample = _playbackSample;
    if (!mounted ||
        !_presentationActive ||
        sample == null ||
        sample.status != PlayerStatus.playing ||
        _entries.isEmpty) {
      return;
    }

    final position = _estimatedPlaybackPosition();
    _updateActiveLine(position);
    final nextIndex = _activeIndex + 1;
    if (nextIndex < 0 || nextIndex >= _entries.length) {
      return;
    }
    final delay = _entries[nextIndex].timestamp - (position + widget.offset);
    final generation = _lineBoundaryGeneration;
    _lineBoundaryTimer = Timer(
      delay > Duration.zero ? delay : const Duration(milliseconds: 1),
      () {
        if (!mounted ||
            generation != _lineBoundaryGeneration ||
            !_presentationActive ||
            _playbackSample?.status != PlayerStatus.playing) {
          return;
        }
        _lineBoundaryTimer = null;
        // The monotonic sample decides whether the boundary was truly
        // reached. This protects against an early platform timer and keeps
        // fake-time pumpAndSettle calls from advancing real playback.
        _updateActiveLine(_estimatedPlaybackPosition());
        _scheduleNextLineBoundary();
      },
    );
  }

  void _scheduleAutoScroll() {
    if (!_presentationActive ||
        _activeIndex < 0 ||
        _autoScrollSuspended ||
        widget.selectingLines) {
      return;
    }
    final targetIndex = _activeIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_presentationActive ||
          widget.selectingLines ||
          _autoScrollSuspended ||
          targetIndex != _activeIndex) {
        return;
      }
      if (!_scrollController.hasClients ||
          targetIndex >= _lineExtents.length ||
          targetIndex >= _lineOffsets.length) {
        return;
      }
      final position = _scrollController.position;
      final lineExtent = _lineExtents[targetIndex];
      final target =
          (_linesStartOffset +
                  _lineOffsets[targetIndex] -
                  ((position.viewportDimension - lineExtent) * 0.43))
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble();
      final distance = (position.pixels - target).abs();
      if (distance < 0.5) {
        return;
      }
      if (AppPlatform.isFlutterTest &&
          MediaQuery.disableAnimationsOf(context)) {
        _scrollController.jumpTo(target);
        return;
      }
      final duration = Duration(
        milliseconds: (340 + (distance * 0.34)).round().clamp(395, 650).toInt(),
      );
      unawaited(
        _scrollController.animateTo(
          target,
          duration: duration,
          curve: Curves.easeInOutCubic,
        ),
      );
    });
  }

  void _syncLayoutMetrics({
    required double nextLayoutWidth,
    required double nextViewportHeight,
    required double linesStartOffset,
    required List<double> lineExtents,
    required List<double> lineOffsets,
    required bool metricsChanged,
  }) {
    final previousLayoutWidth = _layoutWidth;
    final previousViewportHeight = _viewportHeight;
    final previousLinesStartOffset = _linesStartOffset;
    _layoutWidth = nextLayoutWidth;
    _viewportHeight = nextViewportHeight;
    _linesStartOffset = linesStartOffset;
    _lineExtents = lineExtents;
    _lineOffsets = lineOffsets;
    if (previousLayoutWidth == null || previousViewportHeight == null) {
      return;
    }
    final geometryChanged =
        (previousLayoutWidth - nextLayoutWidth).abs() >= 0.5 ||
        (previousViewportHeight - nextViewportHeight).abs() >= 0.5 ||
        (previousLinesStartOffset - linesStartOffset).abs() >= 0.5;
    if (!metricsChanged && !geometryChanged) {
      return;
    }
    _resumeAutoScrollTimer?.cancel();
    _autoScrollSuspended = false;
    _scheduleAutoScroll();
  }

  void _invalidateLineMetrics() {
    _measuredEntries = null;
    _measuredRomanizedLines = null;
    _measuredContentWidth = null;
    _measuredActiveFontSize = null;
    _measuredInactiveFontSize = null;
    _measuredInheritedStyle = null;
    _measuredTextHeightBehavior = null;
    _measuredTextWidthBasis = null;
    _measuredAccessibility = null;
    _measuredTextScaler = null;
    _measuredTextDirection = null;
    _measuredLocale = null;
  }

  bool _ensureLineMetrics({
    required double contentWidth,
    required double activeFontSize,
    required double inactiveFontSize,
    required TextStyle inheritedStyle,
    required TextHeightBehavior? textHeightBehavior,
    required TextWidthBasis textWidthBasis,
    required LyricsTextAccessibilityOverrides accessibility,
    required TextScaler textScaler,
    required TextDirection textDirection,
    required Locale? locale,
  }) {
    final metricsAreCurrent =
        identical(_measuredEntries, _entries) &&
        identical(_measuredRomanizedLines, widget.romanizedLines) &&
        _measuredContentWidth == contentWidth &&
        _measuredActiveFontSize == activeFontSize &&
        _measuredInactiveFontSize == inactiveFontSize &&
        _measuredInheritedStyle == inheritedStyle &&
        _measuredTextHeightBehavior == textHeightBehavior &&
        _measuredTextWidthBasis == textWidthBasis &&
        _measuredAccessibility == accessibility &&
        _measuredTextScaler == textScaler &&
        _measuredTextDirection == textDirection &&
        _measuredLocale == locale;
    if (metricsAreCurrent) {
      return false;
    }

    final activeStyle = resolveLyricsOriginalStyle(
      inheritedStyle,
      fontSize: activeFontSize,
    );
    final inactiveStyle = resolveLyricsOriginalStyle(
      inheritedStyle,
      fontSize: inactiveFontSize,
    );
    final extents = <double>[
      for (final entry in _entries)
        entry.isInstrumental
            ? _instrumentalLyricsLineExtent
            : measureLyricsLineExtent(
                originalText: entry.line!.text,
                secondaryText: _displayedRomanization(
                  entry.line!.text,
                  widget.romanizedLines != null &&
                          entry.sourceIndex < widget.romanizedLines!.length
                      ? widget.romanizedLines![entry.sourceIndex]
                      : null,
                ),
                contentWidth: contentWidth,
                activeStyle: activeStyle,
                inactiveStyle: inactiveStyle,
                secondaryFontSize: romanizedLyricsFontSize(activeFontSize),
                textScaler: textScaler,
                textDirection: textDirection,
                locale: locale,
                textHeightBehavior: textHeightBehavior,
                textWidthBasis: textWidthBasis,
                accessibility: accessibility,
              ),
    ];
    final offsets = List<double>.filled(extents.length + 1, 0);
    for (var index = 0; index < extents.length; index++) {
      offsets[index + 1] = offsets[index] + extents[index];
    }

    _lineExtents = List<double>.unmodifiable(extents);
    _lineOffsets = List<double>.unmodifiable(offsets);
    _measuredEntries = _entries;
    _measuredRomanizedLines = widget.romanizedLines;
    _measuredContentWidth = contentWidth;
    _measuredActiveFontSize = activeFontSize;
    _measuredInactiveFontSize = inactiveFontSize;
    _measuredInheritedStyle = inheritedStyle;
    _measuredTextHeightBehavior = textHeightBehavior;
    _measuredTextWidthBasis = textWidthBasis;
    _measuredAccessibility = accessibility;
    _measuredTextScaler = textScaler;
    _measuredTextDirection = textDirection;
    _measuredLocale = locale;
    return true;
  }

  void _suspendAutoScroll() {
    _resumeAutoScrollTimer?.cancel();
    if (widget.selectingLines) return;
    _autoScrollSuspended = true;
    _resumeAutoScrollTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) {
        return;
      }
      _autoScrollSuspended = false;
      _scheduleAutoScroll();
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final typography = _lyricsTypographyFor(context);
    final isZoomStyle = widget.animationStyle == LyricsAnimationStyle.zoom;
    final effectiveActiveFontSize = isZoomStyle
        ? typography.active + 7.0
        : typography.active;
    final effectiveInactiveFontSize = isZoomStyle
        ? math.max(14.0, typography.inactive - 3.0)
        : typography.inactive;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final verticalPadding = (viewportHeight * 0.27).clamp(96.0, 260.0);
    final horizontalPadding =
        AppPlatform.isMobileTargetPlatform(Theme.of(context).platform)
        ? 12.0
        : 24.0;
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final defaultTextStyle = DefaultTextStyle.of(context);
    final fontFamily = defaultTextStyle.style.fontFamily;
    final textHeightBehavior =
        defaultTextStyle.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context);
    final accessibility = lyricsTextAccessibilityOverridesOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = math.max(
          1.0,
          constraints.maxWidth - (horizontalPadding * 2),
        );
        final metricsChanged = _ensureLineMetrics(
          contentWidth: contentWidth,
          activeFontSize: effectiveActiveFontSize,
          inactiveFontSize: effectiveInactiveFontSize,
          inheritedStyle: defaultTextStyle.style,
          textHeightBehavior: textHeightBehavior,
          textWidthBasis: defaultTextStyle.textWidthBasis,
          accessibility: accessibility,
          textScaler: textScaler,
          textDirection: textDirection,
          locale: locale,
        );
        final guidanceExtent = _measureSyncedLyricsGuidanceExtent(
          source: widget.sourceFooter,
          seekHint: strings.tapLyricsToSeek,
          contentWidth: contentWidth,
          fontFamily: fontFamily,
          textScaler: textScaler,
          textDirection: textDirection,
          locale: locale,
        );
        _syncLayoutMetrics(
          nextLayoutWidth: constraints.maxWidth,
          nextViewportHeight: constraints.maxHeight,
          linesStartOffset: verticalPadding + guidanceExtent + 12,
          lineExtents: _lineExtents,
          lineOffsets: _lineOffsets,
          metricsChanged: metricsChanged,
        );
        return NotificationListener<ScrollStartNotification>(
          onNotification: (notification) {
            if (notification.dragDetails != null) {
              _suspendAutoScroll();
            }
            return false;
          },
          child: CustomScrollView(
            key: const ValueKey('synced-lyrics-scroll'),
            controller: _scrollController,
            scrollCacheExtent: const ScrollCacheExtent.viewport(0.65),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  verticalPadding,
                  horizontalPadding,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: SizedBox(
                    height: guidanceExtent,
                    child: _SyncedLyricsGuidance(
                      source: widget.sourceFooter,
                      placement: 'top',
                      seekHint: strings.tapLyricsToSeek,
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                sliver: SliverVariedExtentList.builder(
                  key: const ValueKey('synced-lyrics-virtual-list'),
                  itemCount: _entries.length,
                  itemExtentBuilder: (index, _) => _lineExtents[index],
                  addAutomaticKeepAlives: false,
                  addRepaintBoundaries: true,
                  addSemanticIndexes: false,
                  itemBuilder: (context, index) {
                    final entry = _entries[index];
                    final active = index == _activeIndex;
                    final passed = index < _activeIndex;
                    if (entry.isInstrumental) {
                      final sourceKey = entry.sourceIndex < 0
                          ? 'intro'
                          : entry.inferred
                          ? 'inferred-${entry.sourceIndex}'
                          : '${entry.sourceIndex}';
                      return _InstrumentalLyricsTile(
                        key: ValueKey('lyrics-instrumental-tile-$sourceKey'),
                        progressKey: active
                            ? const ValueKey(
                                'active-lyrics-instrumental-progress',
                              )
                            : ValueKey(
                                'lyrics-instrumental-progress-$sourceKey',
                              ),
                        start: entry.timestamp,
                        end: entry.instrumentalEnd,
                        offset: widget.offset,
                        active: active,
                        passed: passed,
                        lyricsCentered: widget.lyricsCentered,
                        onTap: () => _seekToTimestamp(entry.timestamp),
                      );
                    }
                    final line = entry.line!;
                    final sourceIndex = entry.sourceIndex;
                    return _LyricLineTile(
                      key: ValueKey('lyrics-line-tile-$sourceIndex'),
                      contentKey: active
                          ? const ValueKey('active-lyric-line')
                          : ValueKey('lyric-line-$sourceIndex'),
                      originalText: line.text,
                      words: line.hasWordTiming ? line.words : const [],
                      wordPlayback: _wordPlayback,
                      monotonicClock: _monotonicNow,
                      romanizedText:
                          widget.romanizedLines != null &&
                              sourceIndex < widget.romanizedLines!.length
                          ? widget.romanizedLines![sourceIndex]
                          : null,
                      romanizationKey: ValueKey(
                        'lyrics-line-${widget.isTranslation ? 'translation' : 'romanization'}-$sourceIndex',
                      ),
                      active: active,
                      passed: passed,
                      selecting: widget.selectingLines,
                      selected: widget.selectedLines.contains(sourceIndex),
                      lyricsCentered: widget.lyricsCentered,
                      animationStyle: widget.animationStyle,
                      activeFontSize: effectiveActiveFontSize,
                      inactiveFontSize: effectiveInactiveFontSize,
                      onTap: widget.selectingLines
                          ? () => widget.onSelectLine(sourceIndex)
                          : () => _seekToTimestamp(line.timestamp),
                      onLongPress: () => widget.onSelectLine(sourceIndex),
                    );
                  },
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  0,
                  horizontalPadding,
                  verticalPadding,
                ),
                sliver: SliverToBoxAdapter(
                  child: SizedBox(
                    height: guidanceExtent,
                    child: _SyncedLyricsGuidance(
                      source: widget.sourceFooter,
                      placement: 'bottom',
                      seekHint: strings.tapLyricsToSeek,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _seekToTimestamp(Duration timestamp) {
    final targetMilliseconds = (timestamp - widget.offset).inMilliseconds
        .clamp(0, 1 << 31)
        .toInt();
    final target = Duration(milliseconds: targetMilliseconds);
    unawaited(ref.read(playerControllerProvider.notifier).seek(target));
  }
}

class _InstrumentalLyricsTile extends ConsumerWidget {
  const _InstrumentalLyricsTile({
    required this.progressKey,
    required this.start,
    required this.end,
    required this.offset,
    required this.active,
    required this.passed,
    required this.lyricsCentered,
    required this.onTap,
    super.key,
  });

  final Key progressKey;
  final Duration start;
  final Duration? end;
  final Duration offset;
  final bool active;
  final bool passed;
  final bool lyricsCentered;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(
      playerControllerProvider.select((player) {
        final snapshot = player.value;
        return (
          position: snapshot?.position ?? Duration.zero,
          duration: snapshot?.duration,
          isPlaying: snapshot?.status == PlayerStatus.playing,
        );
      }),
    );
    final effectivePosition = playback.position + offset;
    final effectiveEnd =
        end ?? (playback.duration == null ? null : playback.duration! + offset);
    final totalMilliseconds = effectiveEnd == null
        ? 0
        : (effectiveEnd - start).inMilliseconds;
    final elapsedMilliseconds = (effectivePosition - start).inMilliseconds;
    final enabled = totalMilliseconds > 0;
    final progress = enabled
        ? (elapsedMilliseconds / totalMilliseconds).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final reduceMotion =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final artworkColor = TickerMode.valuesOf(context).enabled
        ? ref.watch(playbackArtworkColorProvider)
        : null;
    final waveColor = playbackWaveColorFor(
      context,
      artworkColor,
      surfaceBrightness: Brightness.dark,
    );
    final strings = ref.watch(appStringsProvider);
    final opacity = active ? 1.0 : (passed ? 0.48 : 0.28);
    final alignment = lyricsCentered
        ? Alignment.center
        : AlignmentDirectional.centerStart;

    return Semantics(
      label: strings.choose('Interludio instrumental', 'Instrumental break'),
      value: enabled ? '${(progress * 100).round()}%' : null,
      selected: active,
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Align(
            alignment: alignment,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = (constraints.maxWidth * 0.64)
                    .clamp(
                      math.min(148.0, constraints.maxWidth),
                      math.min(340.0, constraints.maxWidth),
                    )
                    .toDouble();
                return AnimatedOpacity(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 560),
                  curve: Curves.easeInOutCubic,
                  opacity: opacity,
                  child: SizedBox(
                    width: width,
                    child: DecorativeProgressTransition(
                      value: progress,
                      animateProgress: active && playback.isPlaying,
                      duration: const Duration(milliseconds: 540),
                      curve: Curves.linear,
                      builder: (context, value, _) => WavyPlaybackProgressLine(
                        key: progressKey,
                        value: value,
                        isPlaying: active && playback.isPlaying && progress < 1,
                        waveColor: waveColor,
                        surfaceBrightness: Brightness.dark,
                        height: 48,
                        waveAmplitude: 12,
                        enabled: enabled,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricLineTile extends StatelessWidget {
  const _LyricLineTile({
    required this.contentKey,
    required this.originalText,
    required this.words,
    required this.wordPlayback,
    required this.monotonicClock,
    required this.romanizedText,
    required this.romanizationKey,
    required this.active,
    required this.passed,
    required this.lyricsCentered,
    required this.animationStyle,
    required this.activeFontSize,
    required this.inactiveFontSize,
    required this.onTap,
    required this.onLongPress,
    required this.selecting,
    required this.selected,
    super.key,
  });

  final Key contentKey;
  final String originalText;
  final List<LyricWord> words;
  final ValueListenable<LyricsWordPlaybackSample> wordPlayback;
  final Duration Function() monotonicClock;
  final String? romanizedText;
  final Key romanizationKey;
  final bool active;
  final bool passed;
  final bool lyricsCentered;
  final LyricsAnimationStyle animationStyle;
  final double activeFontSize;
  final double inactiveFontSize;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.downloadAccentFor(context);
    final mobileLayout = _usesMobileLyricsLayout(context);
    final halo = _lyricsHaloFor(context, accent);
    final activeStyle =
        resolveLyricsOriginalStyle(
          DefaultTextStyle.of(context).style,
          fontSize: activeFontSize,
        ).copyWith(
          color: mobileLayout
              ? Colors.white
              : Color.alphaBlend(accent.withValues(alpha: 0.08), Colors.white),
          shadows: [
            Shadow(
              color: halo.color.withValues(alpha: halo.innerAlpha),
              blurRadius: halo.innerBlur,
            ),
            Shadow(
              color: halo.color.withValues(alpha: halo.outerAlpha),
              blurRadius: halo.outerBlur,
            ),
            const Shadow(
              color: Color(0x7A000000),
              blurRadius: 10,
              offset: Offset(0, 2),
            ),
          ],
        );
    final trimmedRomanization = _displayedRomanization(
      originalText,
      romanizedText,
    );
    final showRomanization = trimmedRomanization != null;
    final styledLine = LyricsTextStyleTransition(
      contentKey: contentKey,
      active: active,
      originalText: originalText,
      words: words,
      wordPlayback: wordPlayback,
      monotonicClock: monotonicClock,
      secondaryText: trimmedRomanization,
      secondaryKey: romanizationKey,
      activeStyle: activeStyle,
      inactiveStyle: activeStyle.copyWith(
        color: Colors.white.withValues(alpha: passed ? 0.62 : 0.38),
        fontSize: inactiveFontSize,
        shadows: const [],
      ),
      secondaryFontSize: romanizedLyricsFontSize(activeFontSize),
      textAlign: lyricsCentered ? TextAlign.center : TextAlign.start,
    );
    return Semantics(
      label: showRomanization
          ? '$originalText\n$trimmedRomanization'
          : originalText,
      excludeSemantics: true,
      selected: selecting ? selected : active,
      button: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onLongPress,
        child: _LyricsLineSelectionDecoration(
          selecting: selecting,
          selected: selected,
          child: LyricsAnimationTransition(
            style: animationStyle,
            active: active,
            accent: accent,
            alignment: lyricsCentered ? Alignment.center : Alignment.centerLeft,
            child: styledLine,
          ),
        ),
      ),
    );
  }
}


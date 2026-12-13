part of 'player_panel.dart';

class _ExpandedArtworkHero extends StatefulWidget {
  const _ExpandedArtworkHero({
    required this.url,
    required this.fallbackUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.trackTransitionsEnabled,
    required this.animatedArtworkEnabled,
    required this.canvasUrl,
    required this.autoFitInsetArtwork,
  });

  final String? url;
  final String? fallbackUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool trackTransitionsEnabled;
  final bool animatedArtworkEnabled;
  final Uri? canvasUrl;
  final bool autoFitInsetArtwork;

  @override
  State<_ExpandedArtworkHero> createState() => _ExpandedArtworkHeroState();
}

class _ExpandedArtworkHeroState extends State<_ExpandedArtworkHero> {
  String? _lastSource;
  late String _lastIdentity;
  int _transitionId = 0;

  @override
  void initState() {
    super.initState();
    _lastSource = _normalizedSource(widget.url);
    _lastIdentity = widget.identity;
  }

  @override
  void didUpdateWidget(covariant _ExpandedArtworkHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSource = _normalizedSource(widget.url);
    if (_lastSource != nextSource || _lastIdentity != widget.identity) {
      final shouldAnimate =
          _lastIdentity != 'idle' && widget.identity != 'idle';
      _lastSource = nextSource;
      _lastIdentity = widget.identity;
      if (shouldAnimate) {
        _transitionId += 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _normalizedSource(widget.url);
    if (source == null) {
      return const SizedBox.shrink();
    }
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 420);
    final artwork = SizedBox.expand(
      key: ValueKey(_transitionId),
      child: _ExpandedArtworkHeroSurface(
        source: source,
        fallbackSource: widget.fallbackUrl,
        videoStartOffset: widget.videoStartOffset,
        videoDurationHint: widget.videoDurationHint,
        identity: widget.identity,
        isPlaying: widget.isPlaying,
        animatedArtworkEnabled: widget.animatedArtworkEnabled,
        canvasUrl: widget.canvasUrl,
        autoFitInsetArtwork: widget.autoFitInsetArtwork,
        cacheSource: widget.url,
      ),
    );

    return IgnorePointer(
      key: const ValueKey('player-expanded-artwork-hero'),
      child: ExcludeSemantics(
        child: widget.trackTransitionsEnabled
            ? AnimatedSwitcher(
                key: const ValueKey('player-artwork-track-transition'),
                duration: transitionDuration,
                reverseDuration: transitionDuration,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.hardEdge,
                  children: [...previousChildren, ?currentChild],
                ),
                transitionBuilder: smoothTrackChangeTransitionBuilder,
                child: artwork,
              )
            : artwork,
      ),
    );
  }

  String? _normalizedSource(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    return canonicalYouTubeThumbnailSource(normalized);
  }
}

class _ExpandedArtworkHeroSurface extends StatelessWidget {
  const _ExpandedArtworkHeroSurface({
    required this.source,
    required this.fallbackSource,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.animatedArtworkEnabled,
    required this.canvasUrl,
    required this.autoFitInsetArtwork,
    required this.cacheSource,
  });

  final String source;
  final String? fallbackSource;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool animatedArtworkEnabled;
  final Uri? canvasUrl;
  final bool autoFitInsetArtwork;
  final String? cacheSource;

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      key: const ValueKey('player-artwork-surface'),
      child: RepaintBoundary(
        key: const ValueKey('player-expanded-artwork'),
        // The focused image retains its fade inside AnimatedArtworkMotion.
        // Only its transform changes while the shared backdrop stays static.
        child: Stack(
          fit: StackFit.expand,
          children: [
            _ExpandedArtworkHeroImagery(
              source: source,
              fallbackSource: fallbackSource,
              identity: identity,
              isPlaying: isPlaying,
              animatedArtworkEnabled: animatedArtworkEnabled,
            ),
            if (canvasUrl != null)
              ShaderMask(
                key: const ValueKey('player-expanded-artwork-video-fade'),
                blendMode: BlendMode.dstIn,
                shaderCallback:
                    expandedArtworkHeroEdgeFadeGradient.createShader,
                child: ClipRect(
                  clipper: const _ArtworkVideoEdgeClipper(),
                  child: SpotifyCanvasVideo(
                    key: ValueKey('canvas-$identity'),
                    url: canvasUrl!,
                    isPlaying: isPlaying,
                    identity: identity,
                    startOffset: videoStartOffset,
                    durationHint: videoDurationHint,
                    autoFitInsetArtwork: autoFitInsetArtwork,
                    coverPath: cacheSource == null
                        ? null
                        : PlaybackArtworkCacheScope.maybeOf(
                                context,
                              )?.localPathFor(cacheSource!) ??
                              imageFileFromSource(cacheSource!)?.path,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Keep fractional native texture edges inside the shader's mask rectangle.
/// The clipped row is already transparent, so framing and video size stay put.
class _ArtworkVideoEdgeClipper extends CustomClipper<Rect> {
  const _ArtworkVideoEdgeClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, math.max(0.0, size.height - 1));

  @override
  bool shouldReclip(_ArtworkVideoEdgeClipper oldClipper) => false;
}

class _ExpandedArtworkHeroImagery extends StatelessWidget {
  const _ExpandedArtworkHeroImagery({
    required this.source,
    required this.fallbackSource,
    required this.identity,
    required this.isPlaying,
    required this.animatedArtworkEnabled,
  });

  final String source;
  final String? fallbackSource;
  final String identity;
  final bool isPlaying;
  final bool animatedArtworkEnabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    Widget fallback() {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: AppColors.downloadGradientFor(context),
          ),
        ),
        child: Icon(
          Icons.music_note_rounded,
          size: 108,
          color: colors.onPrimaryContainer,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final imageRect = _expandedArtworkHeroImageRect(width);
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              top: 0,
              left: imageRect.left,
              right: imageRect.left,
              height: imageRect.height,
              child: ClipRect(
                child: AnimatedArtworkMotion(
                  enabled: false,
                  isPlaying: isPlaying,
                  identity: identity,
                  borderRadius: BorderRadius.zero,
                  depthEnabled: false,
                  // The motion widget retains this masked image as a layer.
                  // Its transparent lower edge reveals the existing full
                  // player backdrop without a second local blur or color veil.
                  child: ShaderMask(
                    key: const ValueKey('player-expanded-artwork-focus-fade'),
                    blendMode: BlendMode.dstIn,
                    shaderCallback:
                        expandedArtworkHeroFocusFadeGradient.createShader,
                    child: ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: SourceImage(
                        key: const ValueKey(
                          'player-expanded-artwork-focused-image',
                        ),
                        source: source,
                        fallbackSource: fallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 1080,
                        fallback: fallback(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LargeArtwork extends StatefulWidget {
  const _LargeArtwork({
    required this.url,
    required this.fallbackUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.trackTransitionsEnabled,
    required this.artworkStyle,
    required this.expandedTargetWidth,
    required this.fullBleedExpanded,
    required this.animatedArtworkEnabled,
    required this.canvasUrl,
    required this.maxExtent,
    required this.isFavorite,
    required this.shadowCompactness,
    required this.shadowHorizontalClearance,
  });

  final String? url;
  final String? fallbackUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool trackTransitionsEnabled;
  final PlayerArtworkStyle artworkStyle;
  final double expandedTargetWidth;
  final bool fullBleedExpanded;
  final bool animatedArtworkEnabled;
  final Uri? canvasUrl;
  final double maxExtent;
  final bool isFavorite;
  final double shadowCompactness;
  final double shadowHorizontalClearance;

  @override
  State<_LargeArtwork> createState() => _LargeArtworkState();
}

class _LargeArtworkState extends State<_LargeArtwork> {
  String? _lastSource;
  late String _lastIdentity;
  int _transitionId = 0;

  @override
  void initState() {
    super.initState();
    _lastSource = _normalizedSource(widget.url);
    _lastIdentity = widget.identity;
  }

  @override
  void didUpdateWidget(covariant _LargeArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSource = _normalizedSource(widget.url);
    if (_lastSource != nextSource || _lastIdentity != widget.identity) {
      final shouldAnimate =
          _lastIdentity != 'idle' && widget.identity != 'idle';
      _lastSource = nextSource;
      _lastIdentity = widget.identity;
      if (shouldAnimate) {
        _transitionId += 1;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _normalizedSource(widget.url);
    final expanded =
        widget.artworkStyle == PlayerArtworkStyle.expanded && source != null;
    final borderRadius = expanded ? 0.0 : appArtworkRadius;
    final transitionDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 420);
    final artwork = SizedBox.expand(
      key: ValueKey(_transitionId),
      child: _PlayerArtworkSurface(
        url: source,
        fallbackUrl: widget.fallbackUrl,
        videoStartOffset: widget.videoStartOffset,
        videoDurationHint: widget.videoDurationHint,
        identity: widget.identity,
        isPlaying: widget.isPlaying,
        animatedArtworkEnabled: widget.animatedArtworkEnabled && source != null,
        artworkStyle: widget.artworkStyle,
        compactness: expanded ? 1.0 : widget.shadowCompactness,
        horizontalClearance: widget.shadowHorizontalClearance,
        borderRadius: borderRadius,
        canvasUrl: widget.canvasUrl,
      ),
    );
    final artworkStack = Stack(
      fit: StackFit.expand,
      clipBehavior: expanded ? Clip.none : Clip.hardEdge,
      children: [
        if (widget.trackTransitionsEnabled)
          AnimatedSwitcher(
            key: const ValueKey('player-artwork-track-transition'),
            duration: transitionDuration,
            reverseDuration: transitionDuration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: smoothTrackChangeTransitionBuilder,
            child: artwork,
          )
        else
          artwork,
        if (widget.isFavorite)
          const Positioned(
            top: 6,
            right: 6,
            child: FavoriteStarBadge(iconSize: 26),
          ),
      ],
    );
    return ConstrainedBox(
      key: const ValueKey('player-large-artwork'),
      constraints: BoxConstraints(
        maxWidth: widget.maxExtent,
        maxHeight: widget.maxExtent,
      ),
      child: AspectRatio(
        aspectRatio: 1,
        child: _ArtworkAudioQualityOverlay(
          child: expanded
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    final renderedExtent = constraints.biggest.shortestSide;
                    final requestedScale = renderedExtent <= 0
                        ? 1.0
                        : math.max(
                            1.0,
                            widget.expandedTargetWidth / renderedExtent,
                          );
                    final scale = widget.fullBleedExpanded
                        ? requestedScale
                        : math.min(requestedScale, 1.18);
                    return Transform.scale(
                      key: const ValueKey('player-artwork-presentation-scale'),
                      alignment: Alignment.topCenter,
                      scale: scale,
                      transformHitTests: false,
                      child: artworkStack,
                    );
                  },
                )
              : artworkStack,
        ),
      ),
    );
  }

  String? _normalizedSource(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    return canonicalYouTubeThumbnailSource(normalized);
  }
}

class _PlayerArtworkSurface extends StatelessWidget {
  const _PlayerArtworkSurface({
    required this.url,
    required this.fallbackUrl,
    required this.videoStartOffset,
    required this.videoDurationHint,
    required this.identity,
    required this.isPlaying,
    required this.animatedArtworkEnabled,
    required this.artworkStyle,
    required this.compactness,
    required this.horizontalClearance,
    required this.borderRadius,
    required this.canvasUrl,
  });

  final String? url;
  final String? fallbackUrl;
  final Duration videoStartOffset;
  final Duration videoDurationHint;
  final String identity;
  final bool isPlaying;
  final bool animatedArtworkEnabled;
  final PlayerArtworkStyle artworkStyle;
  final double compactness;
  final double horizontalClearance;
  final double borderRadius;
  final Uri? canvasUrl;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = colors.brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final artworkExtent = constraints.biggest.shortestSide;
        // Flutter's BoxShadow blur radius is converted to sigma before paint.
        // Three sigmas cover the visible Gaussian tail closely enough that a
        // compact scroll viewport cannot reveal a hard lateral cut. Ease into
        // this safety profile quickly on short frames, while a roomy player
        // (compactness == 0) keeps its original shadow exactly.
        const blurRadiusToSigma = 0.57735;
        const safeSigmaCount = 3.0;
        final safeCompactBlur = math.max(
          0.0,
          (horizontalClearance - (safeSigmaCount * 0.5)) /
              (safeSigmaCount * blurRadiusToSigma),
        );
        final compactBlurRadius = math.min(
          artworkExtent * 0.035,
          safeCompactBlur,
        );
        final shadowCompactness = Curves.easeOutCubic.transform(
          compactness.clamp(0.0, 1.0),
        );
        final shadowAlpha = lerpDouble(
          isDark ? 0.67 : 0.2,
          isDark ? 0.3 : 0.1,
          shadowCompactness,
        )!;
        final shadow = BoxShadow(
          color: Colors.black.withValues(alpha: shadowAlpha),
          // Keep the roomy-player shadow unchanged while scaling its visual
          // footprint with both the cover and the available frame height.
          // On short phones the smaller, lighter halo stays softly inside the
          // available breathing room instead of reaching the metadata or the
          // viewport edge after the cover itself has been compacted.
          blurRadius: lerpDouble(42, compactBlurRadius, shadowCompactness)!,
          spreadRadius: lerpDouble(6, 0, shadowCompactness)!,
          offset: Offset(
            0,
            lerpDouble(18, artworkExtent * 0.018, shadowCompactness)!,
          ),
        );
        final expanded =
            artworkStyle == PlayerArtworkStyle.expanded && url != null;
        final canvasOverscan = expanded
            ? _expandedSpotifyCanvasOverscan(context, artworkExtent)
            : 0.0;
        return DecoratedBox(
          key: const ValueKey('player-artwork-surface'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            boxShadow: expanded ? const [] : [shadow],
          ),
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              AnimatedArtworkMotion(
                enabled: false,
                isPlaying: isPlaying,
                identity: identity,
                borderRadius: BorderRadius.circular(borderRadius),
                child: expanded
                    ? _ExpandedPlayerArtworkVisual(
                        source: url!,
                        fallbackSource: fallbackUrl,
                      )
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: AppColors.downloadGradientFor(context),
                              ),
                            ),
                            child: url == null
                                ? Icon(
                                    Icons.music_note_rounded,
                                    size: 108,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onPrimaryContainer,
                                  )
                                : ColoredBox(
                                    color: colors.surfaceContainerHighest,
                                    child: ProportionalArtwork(
                                      source: url,
                                      fallbackSource: fallbackUrl,
                                      fallback: Icon(
                                        Icons.music_note_rounded,
                                        size: 108,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onPrimaryContainer,
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
              ),
              if (canvasUrl != null)
                Positioned(
                  top: -canvasOverscan,
                  left: -canvasOverscan,
                  right: -canvasOverscan,
                  bottom: -canvasOverscan,
                  child: ClipRRect(
                    key: const ValueKey('player-canvas-viewport'),
                    borderRadius: BorderRadius.circular(borderRadius),
                    child: expanded
                        ? ShaderMask(
                            key: const ValueKey(
                              'player-bounded-artwork-video-fade',
                            ),
                            blendMode: BlendMode.dstIn,
                            shaderCallback:
                                expandedArtworkBoundedVideoFadeGradient
                                    .createShader,
                            child: ClipRect(
                              clipper: const _ArtworkVideoEdgeClipper(),
                              child: SpotifyCanvasVideo(
                                key: ValueKey('canvas-$identity'),
                                url: canvasUrl!,
                                isPlaying: isPlaying,
                                identity: identity,
                                startOffset: videoStartOffset,
                                durationHint: videoDurationHint,
                              ),
                            ),
                          )
                        : SpotifyCanvasVideo(
                            key: ValueKey('canvas-$identity'),
                            url: canvasUrl!,
                            isPlaying: isPlaying,
                            identity: identity,
                            startOffset: videoStartOffset,
                            durationHint: videoDurationHint,
                          ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ExpandedPlayerArtworkVisual extends StatelessWidget {
  const _ExpandedPlayerArtworkVisual({
    required this.source,
    required this.fallbackSource,
  });

  final String source;
  final String? fallbackSource;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fadeColor = playerPlaybackOverlayColors(context).last;

    Widget cover({required Key key}) {
      return ColoredBox(
        key: key,
        color: colors.surfaceContainerHighest,
        child: ProportionalArtwork(
          source: source,
          fallbackSource: fallbackSource,
          fallback: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: AppColors.downloadGradientFor(context),
              ),
            ),
            child: Icon(
              Icons.music_note_rounded,
              size: 108,
              color: colors.onPrimaryContainer,
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      key: const ValueKey('player-expanded-artwork'),
      child: ShaderMask(
        key: const ValueKey('player-expanded-artwork-edge-fade'),
        blendMode: BlendMode.dstIn,
        shaderCallback: expandedArtworkBoundedEdgeFadeGradient.createShader,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              key: const ValueKey('player-expanded-artwork-blur'),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Transform.scale(
                  scale: 1.16,
                  child: cover(
                    key: const ValueKey(
                      'player-expanded-artwork-blurred-image',
                    ),
                  ),
                ),
              ),
            ),
            ShaderMask(
              key: const ValueKey('player-expanded-artwork-focus-fade'),
              blendMode: BlendMode.dstIn,
              shaderCallback:
                  expandedArtworkBoundedFocusFadeGradient.createShader,
              child: cover(
                key: const ValueKey('player-expanded-artwork-focused-image'),
              ),
            ),
            DecoratedBox(
              key: const ValueKey('player-expanded-artwork-tone'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.transparent, fadeColor],
                  stops: expandedArtworkBoundedToneFadeStops,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact error surface used by the full player.
///
/// Keeping it separate also makes the three-line Android error contract easy
/// to verify without constructing the complete player and its animations.
class PlayerErrorMessage extends StatelessWidget {
  const PlayerErrorMessage({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Theme.of(context).colorScheme.error,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

TrackInfo _shareTrackForSnapshot(
  PlayerSnapshot snapshot,
  WidgetRef ref,
  AppStrings strings, {
  required String? savedTrackId,
}) {
  final sourceUrl = snapshot.sourceUrl?.trim() ?? '';
  if (sourceUrl.isNotEmpty) {
    final canonical = ref
        .read(playerControllerProvider.notifier)
        .currentRemoteTrackFor(sourceUrl);
    if (canonical != null) {
      return canonical;
    }
  }

  final normalizedSavedTrackId = savedTrackId?.trim();
  if (normalizedSavedTrackId != null && normalizedSavedTrackId.isNotEmpty) {
    final localTracks =
        ref.read(libraryTracksProvider).value ?? const <LocalTrack>[];
    for (final localTrack in localTracks) {
      if (localTrack.id != normalizedSavedTrackId) {
        continue;
      }
      final sourceId = localTrack.sourceId?.trim();
      return TrackInfo(
        id: sourceId != null && sourceId.isNotEmpty ? sourceId : localTrack.id,
        title: localTrack.title,
        artist: localTrack.artist,
        url: localTrack.sourceUrl?.trim() ?? '',
        thumbnailUrl: localTrack.thumbnailUrl,
        catalogThumbnailUrl: localTrack.catalogThumbnailUrl,
        duration: localTrack.duration,
        album: localTrack.album,
        artists: localTrack.artists,
        artistBrowseIds: localTrack.artistBrowseIds,
        metadataSource: localTrack.metadataSource,
      );
    }
  }

  return TrackInfo(
    id: snapshot.trackId?.trim() ?? '',
    title: snapshot.title?.trim().isNotEmpty == true
        ? snapshot.title!.trim()
        : strings.noTitle,
    artist: snapshot.artist?.trim().isNotEmpty == true
        ? snapshot.artist!.trim()
        : strings.unknownArtist,
    url: sourceUrl,
    thumbnailUrl: snapshot.thumbnailUrl,
    duration: snapshot.duration,
    album: snapshot.album,
  );
}

typedef PlayerArtistNavigationTarget = ({
  String browseId,
  String name,
  String? seedVideoId,
});

typedef _ArtistNavigationTarget = PlayerArtistNavigationTarget;

/// Public artist-navigation resolver shared by both the native [PlayerPanel]
/// and all skinned Now Playing players (Glass, Studio, Pulse, Wave).
Future<PlayerArtistNavigationTarget?> resolvePlayerArtistTarget(
  PlayerSnapshot snapshot,
  WidgetRef ref,
  AppStrings strings, {
  required String? savedTrackId,
}) => _resolveArtistNavigationTarget(
  snapshot,
  ref,
  strings,
  savedTrackId: savedTrackId,
);

Future<_ArtistNavigationTarget?> _resolveArtistNavigationTarget(
  PlayerSnapshot snapshot,
  WidgetRef ref,
  AppStrings strings, {
  required String? savedTrackId,
}) async {
  final track = _shareTrackForSnapshot(
    snapshot,
    ref,
    strings,
    savedTrackId: savedTrackId,
  );
  final structuredArtists = track.artists
      .map((artist) => artist.trim())
      .where((artist) => artist.isNotEmpty)
      .toList(growable: false);
  final fallbackArtist = track.artist.split(',').first.trim();
  var artistName = structuredArtists.isNotEmpty
      ? structuredArtists.first
      : fallbackArtist;
  if (artistName.isEmpty) return null;
  var browseId = track.artistBrowseIds.isEmpty
      ? null
      : track.artistBrowseIds.first?.trim();
  final link = const InutilTrackLinkCodec().tryFromTrack(track);
  final seedVideoId = link?.videoId;
  final service = ref.read(youtubeMusicSearchProvider);

  if ((browseId == null || browseId.isEmpty) &&
      seedVideoId != null &&
      service is YouTubeMusicTrackLookup) {
    try {
      final song = await (service as YouTubeMusicTrackLookup).getSong(
        seedVideoId,
      );
      if (song != null && song.artists.isNotEmpty) {
        artistName = song.artists.first.trim().isEmpty
            ? artistName
            : song.artists.first.trim();
        browseId = song.artistBrowseIds.isEmpty
            ? null
            : song.artistBrowseIds.first?.trim();
      }
    } on Object {
      // A catalog lookup is best effort; the exact-name search below can
      // still recover browse metadata for older local tracks.
    }
  }

  final normalizedExpectedArtist = _normalizeCatalogText(artistName);
  if (browseId == null || browseId.isEmpty) {
    try {
      final candidates = await service.searchSongs(artistName, limit: 5);
      for (final candidate in candidates) {
        for (var index = 0; index < candidate.artists.length; index += 1) {
          if (_normalizeCatalogText(candidate.artists[index]) !=
              normalizedExpectedArtist) {
            continue;
          }
          final candidateBrowseId = index < candidate.artistBrowseIds.length
              ? candidate.artistBrowseIds[index]?.trim()
              : null;
          if (candidateBrowseId != null && candidateBrowseId.isNotEmpty) {
            browseId = candidateBrowseId;
            break;
          }
        }
        if (browseId?.isNotEmpty == true) break;
      }
    } on Object {
      // Fall through to direct artist catalog search below.
    }
  }

  if ((browseId == null || browseId.isEmpty) &&
      service is YouTubeMusicArtistSearch) {
    try {
      final artists = await (service as YouTubeMusicArtistSearch)
          .searchArtists(artistName, limit: 5);
      for (final candidate in artists) {
        final candId = candidate.browseId.trim();
        if (candId.isEmpty) continue;
        if (_normalizeCatalogText(candidate.name) == normalizedExpectedArtist) {
          browseId = candId;
          artistName = candidate.name.trim().isNotEmpty
              ? candidate.name.trim()
              : artistName;
          break;
        }
      }
      if ((browseId == null || browseId.isEmpty) && artists.isNotEmpty) {
        final first = artists.first;
        if (first.browseId.trim().isNotEmpty &&
            sameVisualArtist(artistName, first.name)) {
          browseId = first.browseId.trim();
          artistName = first.name.trim().isNotEmpty
              ? first.name.trim()
              : artistName;
        }
      }
    } on Object {
      return null;
    }
  }

  if (browseId == null || browseId.isEmpty) return null;
  return (browseId: browseId, name: artistName, seedVideoId: seedVideoId);
}

typedef PlayerAlbumNavigationTarget = ({
  String browseId,
  String title,
  String artist,
  String? thumbnailUrl,
  List<String> metadata,
});

typedef _AlbumNavigationTarget = PlayerAlbumNavigationTarget;

/// Public album-navigation resolver shared by [PlayerPanel] and all skinned
/// Now Playing players (Glass, Studio, Pulse, Wave).
Future<PlayerAlbumNavigationTarget?> resolvePlayerAlbumTarget(
  PlayerSnapshot snapshot,
  WidgetRef ref,
  AppStrings strings, {
  required String? savedTrackId,
}) async {
  if (snapshot.isExternal) return null;
  final track = _shareTrackForSnapshot(
    snapshot,
    ref,
    strings,
    savedTrackId: savedTrackId,
  );
  final albumTitle = _preferredAlbumTitle(track.album, snapshot.album);
  return _resolveAlbumNavigationTarget(
    track: track,
    albumTitle: albumTitle,
    service: ref.read(youtubeMusicSearchProvider),
  );
}

bool _hasYouTubeMusicCatalogMetadata(TrackInfo track) {
  return track.metadataSource == TrackMetadataSource.youtubeMusic ||
      track.artistBrowseIds.any(
        (browseId) => browseId?.trim().isNotEmpty == true,
      );
}

String? _preferredAlbumTitle(String? trackAlbum, String? snapshotAlbum) {
  for (final candidate in <String?>[trackAlbum, snapshotAlbum]) {
    final normalized = candidate?.trim();
    if (normalized != null && normalized.isNotEmpty) {
      return normalized;
    }
  }
  return null;
}

String _albumNavigationKey(TrackInfo track, String? albumTitle) {
  final artistBrowseId = track.artistBrowseIds
      .whereType<String>()
      .map((value) => value.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final artistIdentity = artistBrowseId.isNotEmpty
      ? 'id:$artistBrowseId'
      : 'name:${_normalizeCatalogText(track.artists.isNotEmpty ? track.artists.first : track.artist.split(',').first)}';
  final normalizedAlbum = _normalizeCatalogText(albumTitle ?? '');
  final albumIdentity = normalizedAlbum.isNotEmpty
      ? 'album:$normalizedAlbum'
      : 'track:${track.id.trim().isNotEmpty ? track.id.trim() : track.url.trim()}';
  return '$albumIdentity\u0000$artistIdentity';
}

Future<String?> _resolveAlbumTitleForTrack({
  required TrackInfo track,
  required String? albumTitle,
  required YouTubeMusicSearch service,
}) async {
  final knownAlbum = albumTitle?.trim();
  if (knownAlbum != null && knownAlbum.isNotEmpty) {
    return knownAlbum;
  }

  final primaryArtist = track.artists
      .map((artist) => artist.trim())
      .firstWhere(
        (artist) => artist.isNotEmpty,
        orElse: () => track.artist.split(',').first.trim(),
      );
  final queryParts = <String>[track.title.trim(), primaryArtist]
    ..removeWhere((part) => part.isEmpty);
  if (queryParts.isEmpty) return null;

  final candidates = await service.searchSongs(queryParts.join(' '), limit: 10);
  InnerTubeSong? selected;
  final videoId = track.id.trim();
  if (videoId.isNotEmpty) {
    for (final candidate in candidates) {
      if (candidate.videoId == videoId) {
        selected = candidate;
        break;
      }
    }
  }

  if (selected == null) {
    final expectedTitle = _normalizeCatalogText(track.title);
    final expectedArtists = <String>{
      for (final artist in track.artists) _normalizeCatalogText(artist),
      for (final artist in track.artist.split(','))
        _normalizeCatalogText(artist),
    }..removeWhere((artist) => artist.isEmpty);
    final exactMatches = candidates
        .where((candidate) {
          if (_normalizeCatalogText(candidate.title) != expectedTitle) {
            return false;
          }
          return candidate.artists.any(
            (artist) => expectedArtists.contains(_normalizeCatalogText(artist)),
          );
        })
        .toList(growable: false);
    if (exactMatches.length == 1) {
      selected = exactMatches.single;
    }
  }

  final resolvedAlbum = selected?.album?.trim();
  return resolvedAlbum == null || resolvedAlbum.isEmpty ? null : resolvedAlbum;
}

Future<_AlbumNavigationTarget?> _resolveAlbumNavigationTarget({
  required TrackInfo track,
  required String? albumTitle,
  required YouTubeMusicSearch service,
}) async {
  final directBrowseId = track.albumBrowseId?.trim();
  final directTitle = albumTitle?.trim();
  if (directBrowseId != null &&
      directTitle != null &&
      directTitle.isNotEmpty &&
      _isValidAlbumBrowseId(directBrowseId)) {
    return (
      browseId: directBrowseId,
      title: directTitle,
      artist: track.artist.trim(),
      thumbnailUrl: track.catalogThumbnailUrl ?? track.thumbnailUrl,
      metadata: const <String>[],
    );
  }

  var resolvedAlbumTitle = directTitle;
  final videoId = const InutilTrackLinkCodec().tryFromTrack(track)?.videoId;
  if (videoId != null && service is YouTubeMusicRelated) {
    final page = await (service as YouTubeMusicRelated).getNext(
      videoId,
      radio: false,
      limit: 20,
    );
    InnerTubeSong? exactSong;
    for (final song in page.songs) {
      if (song.videoId == videoId) {
        exactSong = song;
        break;
      }
    }
    if (exactSong != null) {
      final browseId = exactSong.albumBrowseId?.trim();
      final title = exactSong.album?.trim();
      if (browseId != null &&
          title != null &&
          title.isNotEmpty &&
          _isValidAlbumBrowseId(browseId)) {
        return (
          browseId: browseId,
          title: title,
          artist: exactSong.artist.trim().isNotEmpty
              ? exactSong.artist.trim()
              : track.artist.trim(),
          thumbnailUrl:
              exactSong.thumbnailUrl ??
              track.catalogThumbnailUrl ??
              track.thumbnailUrl,
          metadata: const <String>[],
        );
      }
      if (resolvedAlbumTitle == null || resolvedAlbumTitle.isEmpty) {
        resolvedAlbumTitle = title;
      }
    }
  }

  if (resolvedAlbumTitle == null || resolvedAlbumTitle.isEmpty) {
    final primaryArtist = track.artists
        .map((artist) => artist.trim())
        .firstWhere(
          (artist) => artist.isNotEmpty,
          orElse: () => track.artist.split(',').first.trim(),
        );
    final rawTitle = track.title.trim();
    final strippedTitle = primaryArtist.isNotEmpty &&
            rawTitle.toLowerCase().startsWith('${primaryArtist.toLowerCase()} - ')
        ? rawTitle.substring(primaryArtist.length + 3).trim()
        : rawTitle;
    final queryParts = <String>[strippedTitle, primaryArtist]
      ..removeWhere((part) => part.isEmpty);
    if (queryParts.isNotEmpty) {
      final candidates = await service.searchSongs(
        queryParts.join(' '),
        limit: 10,
      );
      InnerTubeSong? matchedSong;
      final trackId = track.id.trim();
      if (trackId.isNotEmpty) {
        for (final candidate in candidates) {
          if (candidate.videoId == trackId) {
            matchedSong = candidate;
            break;
          }
        }
      }
      if (matchedSong == null) {
        final expectedTitle = _normalizeCatalogText(strippedTitle);
        final expectedArtists = <String>{
          for (final artist in track.artists) _normalizeCatalogText(artist),
          for (final artist in track.artist.split(','))
            _normalizeCatalogText(artist),
        }..removeWhere((artist) => artist.isEmpty);
        for (final candidate in candidates) {
          final candTitle = _normalizeCatalogText(candidate.title);
          final titleMatches =
              candTitle == expectedTitle ||
              sameVisualTitle(strippedTitle, candidate.title);
          if (!titleMatches) continue;
          final artistMatches = candidate.artists.any(
            (a) =>
                expectedArtists.contains(_normalizeCatalogText(a)) ||
                sameVisualArtist(track.artist, a),
          );
          if (artistMatches) {
            matchedSong = candidate;
            break;
          }
        }
      }
      if (matchedSong != null) {
        final directId = matchedSong.albumBrowseId?.trim();
        final matchedAlbum = matchedSong.album?.trim();
        if (directId != null &&
            matchedAlbum != null &&
            matchedAlbum.isNotEmpty &&
            _isValidAlbumBrowseId(directId)) {
          return (
            browseId: directId,
            title: matchedAlbum,
            artist: matchedSong.artist.trim().isNotEmpty
                ? matchedSong.artist.trim()
                : track.artist.trim(),
            thumbnailUrl:
                matchedSong.thumbnailUrl ??
                track.catalogThumbnailUrl ??
                track.thumbnailUrl,
            metadata: const <String>[],
          );
        }
        if (matchedAlbum != null && matchedAlbum.isNotEmpty) {
          resolvedAlbumTitle = matchedAlbum;
        }
      }
    }
  }

  resolvedAlbumTitle ??= await _resolveAlbumTitleForTrack(
    track: track,
    albumTitle: albumTitle,
    service: service,
  );
  if (resolvedAlbumTitle == null) {
    return null;
  }
  if (service is! YouTubeMusicCatalogSearch) {
    return null;
  }
  final expectedTitle = _normalizeCatalogText(resolvedAlbumTitle);
  if (expectedTitle.isEmpty) {
    return null;
  }
  final expectedArtists = <String>{
    for (final artist in track.artists) _normalizeCatalogText(artist),
    for (final artist in track.artist.split(',')) _normalizeCatalogText(artist),
  }..removeWhere((artist) => artist.isEmpty);
  final primaryArtist = track.artists
      .map((artist) => artist.trim())
      .firstWhere(
        (artist) => artist.isNotEmpty,
        orElse: () => track.artist.split(',').first.trim(),
      );
  final query = primaryArtist.isEmpty
      ? resolvedAlbumTitle
      : '$resolvedAlbumTitle $primaryArtist';
  final results = await (service as YouTubeMusicCatalogSearch).searchAlbums(
    query,
    limit: 10,
  );
  final exactTitleMatches = results
      .where((album) {
        return _isValidAlbumBrowseId(album.browseId) &&
            _normalizeCatalogText(album.title) == expectedTitle;
      })
      .toList(growable: false);
  if (exactTitleMatches.isEmpty) {
    return null;
  }

  InnerTubeAlbum? selected;
  for (final album in exactTitleMatches) {
    if (album.artists.any(
      (artist) => expectedArtists.contains(_normalizeCatalogText(artist)),
    )) {
      selected = album;
      break;
    }
  }
  selected ??= exactTitleMatches.length == 1 ? exactTitleMatches.single : null;
  if (selected == null) {
    return null;
  }

  final resolvedArtist = selected.artist.trim().isNotEmpty
      ? selected.artist.trim()
      : track.artist.trim();
  final metadata = <String>[
    ?selected.type?.trim(),
    ?selected.year?.trim(),
  ].where((value) => value.isNotEmpty).toList(growable: false);
  return (
    browseId: selected.browseId.trim(),
    title: selected.title.trim(),
    artist: resolvedArtist,
    thumbnailUrl: selected.thumbnailUrl ?? track.thumbnailUrl,
    metadata: List<String>.unmodifiable(metadata),
  );
}

bool _isValidAlbumBrowseId(String value) =>
    RegExp(r'^MPRE[A-Za-z0-9_-]{1,200}$').hasMatch(value.trim());

String _normalizeCatalogText(String value) => normalVisualText(value);

Future<void> _shareTrack({
  required BuildContext context,
  required WidgetRef ref,
  required TrackInfo track,
  required AppStrings strings,
}) async {
  final origin = sharePositionOriginForContext(context);

  try {
    await ref
        .read(trackShareServiceProvider)
        .shareTrack(
          track,
          message: strings.shareSongMessage(track.title, track.artist),
          title: strings.shareSongTitle,
          sharePositionOrigin: origin,
        );
  } catch (_) {
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(strings.shareFailed)));
  }
}


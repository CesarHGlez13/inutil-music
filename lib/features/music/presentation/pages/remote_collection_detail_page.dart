import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/painted_glass_button_style.dart';
import '../../../../services/video_preview/video_preview_resolver.dart';
import '../../../../services/visual_track_identity.dart';
import '../../domain/entities/track_info.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/music_providers.dart';
import '../providers/track_selection_controller.dart';
import '../providers/video_preview_provider.dart';
import '../skins/apple_sf_icons.dart';
import '../skins/skin_data_bridge.dart';
import '../widgets/artwork_detail_scaffold.dart';
import '../widgets/artwork_gradient_header_background.dart';
import '../widgets/mini_player.dart';
import '../widgets/playlist_actions.dart';
import '../widgets/source_image.dart';
import '../widgets/spotify_canvas_video.dart';
import '../widgets/track_result_tile.dart';
import '../widgets/track_selection_toolbar.dart';
import '../widgets/video_preview_reel_sheet.dart';

typedef AddRemoteTracksToPlaylist =
    Future<void> Function(
      BuildContext context,
      List<TrackInfo> tracks, {
      String? initialPlaylistName,
    });

class RemoteCollectionDetailPage extends ConsumerStatefulWidget {
  const RemoteCollectionDetailPage({
    required this.title,
    required this.subtitle,
    required this.artworkSource,
    required this.queueSourceId,
    required this.tracksProvider,
    required this.emptyMessage,
    required this.errorMessage,
    required this.onOpenPlayer,
    this.onAddToPlaylist,
    this.detailsProvider,
    this.metadata = const [],
    this.fallbackIcon = Icons.queue_music_rounded,
    this.preferCollectionArtworkForTracks = false,
    this.songCountLabel,
    this.onRetry,
    super.key,
  });

  final String title;
  final String subtitle;
  final String? artworkSource;
  final String queueSourceId;
  final ProviderListenable<AsyncValue<List<TrackInfo>>> tracksProvider;
  final String emptyMessage;
  final String errorMessage;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist? onAddToPlaylist;
  final FutureProvider<RemoteCollectionData>? detailsProvider;
  final List<String> metadata;
  final IconData fallbackIcon;

  /// Album entries share the selected release's cover in rows and playback.
  /// Mixes and playlists retain each song's own artwork.
  final bool preferCollectionArtworkForTracks;
  final String? songCountLabel;
  final VoidCallback? onRetry;

  @override
  ConsumerState<RemoteCollectionDetailPage> createState() =>
      _RemoteCollectionDetailPageState();
}

class _RemoteCollectionDetailPageState
    extends ConsumerState<RemoteCollectionDetailPage> {
  bool _addingToPlaylist = false;
  final _selectionScope = Object();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showStickyHeader = ValueNotifier<bool>(false);

  final _appleDockScroll = AppleDockScrollTracker();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final next = _scrollController.offset > 240;
    if (next != _showStickyHeader.value) {
      _showStickyHeader.value = next;
    }
  }

  @override
  void dispose() {
    _appleDockScroll.dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _showStickyHeader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final selection = ref.watch(trackSelectionProvider(_selectionScope));
    final detailsState = widget.detailsProvider == null
        ? null
        : ref.watch(widget.detailsProvider!);
    final detail = switch (detailsState) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final AsyncValue<List<TrackInfo>> tracksState = detailsState == null
        ? ref.watch(widget.tracksProvider)
        : detailsState.whenData((value) => value.tracks);
    final tracks = switch (tracksState) {
      AsyncData(:final value) => value,
      _ => const <TrackInfo>[],
    };
    final resolvedTitle = detail?.title ?? widget.title;
    final resolvedSubtitle = detail?.subtitle ?? widget.subtitle;
    final collectionArtworkSource =
        detail?.artworkSource ?? widget.artworkSource;
    final resolvedArtworkSource =
        collectionArtworkSource ??
        (tracks.isEmpty ? null : tracks.first.thumbnailUrl);
    final visibleTracks = widget.preferCollectionArtworkForTracks
        ? _withCollectionArtwork(tracks, collectionArtworkSource)
        : tracks;
    final defaultMode = defaultMiniPlayerModeForPlatform(
      Theme.of(context).platform,
    );
    final miniPlayerAppearance = ref.watch(
      settingsControllerProvider.select(
        (settings) => (
          mode: settings.value?.miniPlayerMode ?? defaultMode,
          backgroundMode:
              settings.value?.miniPlayerBackgroundMode ??
              defaultMiniPlayerBackgroundMode,
        ),
      ),
    );
    final hasActivePlayback = ref.watch(
      playerControllerProvider.select(
        (player) => hasMiniPlayerPlayback(player.value),
      ),
    );
    final interfaceSkin = ref.watch(
      settingsControllerProvider.select(
        (settings) =>
            settings.value?.interfaceTheme ?? AppInterfaceTheme.original,
      ),
    );
    final miniPlayerMode = miniPlayerAppearance.mode;
    final underlayMiniPlayer =
        hasActivePlayback &&
        (miniPlayerMode == MiniPlayerMode.capsule ||
            miniPlayerAppearance.backgroundMode.usesBackdrop);
    final miniPlayerHeight = miniPlayerHeightFor(context, mode: miniPlayerMode);
    final isAppleSkin = interfaceSkin == AppInterfaceTheme.appleMusic;
    final isWaveSkin = interfaceSkin == AppInterfaceTheme.youtubeMusic;
    final bottomContentPadding = (isAppleSkin || isWaveSkin)
        ? skinnedDetailBottomPadding(
            skin: interfaceSkin,
            hasActivePlayback: hasActivePlayback,
            systemBottomInset: MediaQuery.viewPaddingOf(context).bottom,
          )
        : underlayMiniPlayer
        ? miniPlayerHeight + MediaQuery.viewPaddingOf(context).bottom
        : MediaQuery.viewPaddingOf(context).bottom;
    final animatedArtworkEnabled = ref.watch(
      settingsControllerProvider.select(
        (settings) =>
            settings.value?.animatedArtworkEnabled ??
            defaultAnimatedArtworkEnabled,
      ),
    );
    final videoPreviewAllowed =
        animatedArtworkEnabled &&
        AppPlatform.supportsRemoteArtworkVideo &&
        (resolvedSubtitle.trim().isNotEmpty || resolvedTitle.trim().isNotEmpty);
    final albumAnimatedUrl =
        videoPreviewAllowed &&
            widget.preferCollectionArtworkForTracks &&
            resolvedTitle.trim().isNotEmpty &&
            resolvedSubtitle.trim().isNotEmpty
        ? ref
              .watch(
                albumAnimatedArtworkUrlProvider((
                  album: resolvedTitle,
                  artist: resolvedSubtitle,
                )),
              )
              .value
        : null;
    final albumVideoClips = videoPreviewAllowed
        ? (ref
                  .watch(
                    albumVideoPreviewsProvider((
                      album: resolvedTitle,
                      artist: resolvedSubtitle,
                    )),
                  )
                  .value ??
              const <VideoPreviewClip>[])
        : const <VideoPreviewClip>[];
    void openVideoReel([int initialIndex = 0]) {
      unawaited(
        VideoPreviewReelSheet.show(
          context,
          clips: albumVideoClips,
          artistName: resolvedSubtitle.trim().isNotEmpty
              ? resolvedSubtitle
              : resolvedTitle,
          artistAvatarUrl: resolvedArtworkSource,
          artistSubtitle: resolvedTitle,
          initialIndex: initialIndex,
          onPlayClip: (clip) async {
            if (visibleTracks.isNotEmpty) {
              TrackInfo? matched;
              for (final t in visibleTracks) {
                if (sameVisualTitle(clip.title, t.title)) {
                  matched = t;
                  break;
                }
              }
              if (matched != null) {
                _play(context, matched, visibleTracks);
                return;
              }
            }

            try {
              final search = ref.read(searchTracksProvider);
              final cleanTitle = withoutFeaturedTitle(
                cleanVisualTrackTitle(clip.title),
              ).trim();
              final cleanArtist = primaryVisualArtist(clip.artist).trim();
              final query = cleanTitle.isNotEmpty && cleanArtist.isNotEmpty
                  ? '$cleanTitle $cleanArtist'
                  : '${clip.title} ${clip.artist}'.trim();

              final searchResults = await search(query);
              if (searchResults.isNotEmpty) {
                final bestMatch = searchResults.firstWhere(
                  (t) => sameVisualTitle(clip.title, t.title),
                  orElse: () => searchResults.first,
                );
                if (context.mounted) {
                  _play(context, bestMatch, searchResults);
                }
                return;
              }
            } catch (error) {
              debugPrint(
                'Error searching video preview track in collection ($clip): $error',
              );
            }

            if (visibleTracks.isNotEmpty && context.mounted) {
              _play(context, visibleTracks.first, visibleTracks);
            }
          },
        ),
      );
    }

    final scaffold = ArtworkDetailScaffold(
      key: const ValueKey('remote-collection-detail'),
      extendBody: underlayMiniPlayer || isAppleSkin,
      backButtonKey: ValueKey(
        selection.active
            ? 'collection-selection-close'
            : 'remote-collection-back',
      ),
      backTooltip: selection.active ? strings.cancel : null,
      onBack: selection.active ? selection.clear : null,
      closeButton: selection.active,
      selectionToolbar: selection.active
          ? TrackSelectionToolbar(
              scope: _selectionScope,
              tracks: visibleTracks,
              keyPrefix: 'collection-selection',
              initialPlaylistName: resolvedTitle,
              showCloseButton: false,
            )
          : null,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            key: const ValueKey('remote-collection-artwork-underlay'),
            child:
                isAppleSkin &&
                    Theme.brightnessOf(context) == Brightness.light
                ? const ColoredBox(color: Color(0xFFFFFFFF))
                : isWaveSkin
                ? const ColoredBox(color: Color(0xFF030303))
                : ArtworkColorPageBackground(
                    artworkSource: resolvedArtworkSource,
                    keyPrefix: 'remote-collection',
                  ),
          ),
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (isAppleSkin) {
                return _appleDockScroll.handleNotification(notification);
              }
              return false;
            },
            child: CustomScrollView(
              controller: _scrollController,
              scrollCacheExtent: const ScrollCacheExtent.pixels(800),
              slivers: [
                SliverToBoxAdapter(
                  child: isAppleSkin
                      ? _AppleCollectionHeader(
                          title: resolvedTitle,
                          subtitle: resolvedSubtitle,
                          artworkSource: resolvedArtworkSource,
                          headerVideoUrl:
                              albumAnimatedUrl ??
                              (albumVideoClips.isNotEmpty
                                  ? albumVideoClips.first.videoUrl
                                  : null),
                          onOpenVideoPreview: albumVideoClips.isNotEmpty
                              ? () => openVideoReel(0)
                              : null,
                          metadata: widget.metadata,
                          fallbackIcon: widget.fallbackIcon,
                          trackCount: tracksState is AsyncData<List<TrackInfo>>
                              ? visibleTracks.length
                              : null,
                          playLabel: strings.play,
                          shuffleLabel: strings.choose('Aleatorio', 'Shuffle'),
                          addToPlaylistLabel: strings.addToPlaylist,
                          songsLabel: strings.collectionSongCount,
                          songCountLabel: widget.songCountLabel,
                          canPlay: visibleTracks.isNotEmpty,
                          onPlay: () => _play(
                            context,
                            visibleTracks.first,
                            visibleTracks,
                          ),
                          onShufflePlay: visibleTracks.length >= 2
                              ? () => _playShuffled(context, visibleTracks)
                              : null,
                          addingToPlaylist: _addingToPlaylist,
                          onAddToPlaylist: visibleTracks.isEmpty
                              ? null
                              : () => _addToPlaylist(
                                  visibleTracks,
                                  resolvedTitle,
                                ),
                        )
                      : isWaveSkin
                      ? _WaveCollectionHeader(
                          title: resolvedTitle,
                          subtitle: resolvedSubtitle,
                          artworkSource: resolvedArtworkSource,
                          metadata: widget.metadata,
                          fallbackIcon: widget.fallbackIcon,
                          trackCount: tracksState is AsyncData<List<TrackInfo>>
                              ? visibleTracks.length
                              : null,
                          songsLabel: strings.collectionSongCount,
                          songCountLabel: widget.songCountLabel,
                          canPlay: visibleTracks.isNotEmpty,
                          onPlay: () => _play(
                            context,
                            visibleTracks.first,
                            visibleTracks,
                          ),
                          onShufflePlay: visibleTracks.length >= 2
                              ? () => _playShuffled(context, visibleTracks)
                              : null,
                          addingToPlaylist: _addingToPlaylist,
                          onAddToPlaylist: visibleTracks.isEmpty
                              ? null
                              : () => _addToPlaylist(
                                  visibleTracks,
                                  resolvedTitle,
                                ),
                          onOpenVideoPreview: albumVideoClips.isNotEmpty
                              ? () => openVideoReel(0)
                              : null,
                        )
                      : _CollectionHeader(
                          title: resolvedTitle,
                          subtitle: resolvedSubtitle,
                          artworkSource: resolvedArtworkSource,
                          headerVideoUrl:
                              albumAnimatedUrl ??
                              (albumVideoClips.isNotEmpty
                                  ? albumVideoClips.first.videoUrl
                                  : null),
                          onOpenVideoPreview: albumVideoClips.isNotEmpty
                              ? () => openVideoReel(0)
                              : null,
                          metadata: widget.metadata,
                          fallbackIcon: widget.fallbackIcon,
                          trackCount: tracksState is AsyncData<List<TrackInfo>>
                              ? visibleTracks.length
                              : null,
                          playLabel: strings.play,
                          shuffleLabel: strings.choose('Aleatorio', 'Shuffle'),
                          addToPlaylistLabel: strings.addToPlaylist,
                          songsLabel: strings.collectionSongCount,
                          songCountLabel: widget.songCountLabel,
                          canPlay: visibleTracks.isNotEmpty,
                          onPlay: () => _play(
                            context,
                            visibleTracks.first,
                            visibleTracks,
                          ),
                          onShufflePlay: visibleTracks.length >= 2
                              ? () => _playShuffled(context, visibleTracks)
                              : null,
                          addingToPlaylist: _addingToPlaylist,
                          onAddToPlaylist: visibleTracks.isEmpty
                              ? null
                              : () => _addToPlaylist(
                                  visibleTracks,
                                  resolvedTitle,
                                ),
                        ),
                ),
                if (!isAppleSkin && !isWaveSkin && albumVideoClips.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1080),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                                child: Text(
                                  strings.choose(
                                    'Avances en video',
                                    'Video previews',
                                  ),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        color: AppColors.contentTitleFor(
                                          context,
                                        ),
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                              ),
                              VideoPreviewClipsStrip(
                                clips: albumVideoClips,
                                onTapClip: openVideoReel,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                switch (tracksState) {
                  AsyncData() when visibleTracks.isEmpty => SliverToBoxAdapter(
                    child: _CollectionStatus(
                      key: const ValueKey('remote-collection-empty'),
                      icon: Icons.music_off_rounded,
                      message: widget.emptyMessage,
                    ),
                  ),
                  AsyncData() =>
                    isAppleSkin && !selection.active
                        ? () {
                            final lowerSub = resolvedSubtitle.toLowerCase();
                            final lowerMeta = widget.metadata
                                .join(' ')
                                .toLowerCase();
                            final isAlbumLike =
                                widget.preferCollectionArtworkForTracks ||
                                lowerSub.contains('álbum') ||
                                lowerSub.contains('album') ||
                                lowerSub.contains('sencillo') ||
                                lowerSub.contains('single') ||
                                lowerSub.contains('ep') ||
                                lowerMeta.contains('álbum') ||
                                lowerMeta.contains('album') ||
                                lowerMeta.contains('sencillo') ||
                                lowerMeta.contains('single');
                            final totalMinutes =
                                visibleTracks.fold<int>(
                                  0,
                                  (sum, t) =>
                                      sum + (t.duration?.inSeconds ?? 0),
                                ) ~/
                                60;
                            return SliverPadding(
                              padding: const EdgeInsets.fromLTRB(0, 6, 0, 0),
                              sliver: SliverList.separated(
                                itemCount: visibleTracks.length + 1,
                                separatorBuilder: (ctx, idx) =>
                                    idx < visibleTracks.length - 1
                                    ? Divider(
                                        height: 1,
                                        indent: isAlbumLike ? 50 : 74,
                                        endIndent: 20,
                                        color: AppleMusicPalette.of(ctx).divider,
                                      )
                                    : const SizedBox.shrink(),
                                itemBuilder: (context, index) {
                                  if (index == visibleTracks.length) {
                                    final applePalette =
                                        AppleMusicPalette.of(context);
                                    return Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        20,
                                        18,
                                        20,
                                        8,
                                      ),
                                      child: Text(
                                        totalMinutes > 0
                                            ? '${strings.collectionSongCount(visibleTracks.length)} · $totalMinutes min'
                                            : strings.collectionSongCount(
                                                visibleTracks.length,
                                              ),
                                        style: TextStyle(
                                          color: applePalette.secondaryText,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    );
                                  }
                                  final track = visibleTracks[index];
                                  final identity = track.id.trim().isEmpty
                                      ? track.url
                                      : track.id;
                                  return KeyedSubtree(
                                    key: ValueKey(
                                      'remote-collection-track-$identity',
                                    ),
                                    child: _AppleCollectionTrackRow(
                                      index: index + 1,
                                      track: track,
                                      showArtwork: !isAlbumLike,
                                      onTap: () =>
                                          _play(context, track, visibleTracks),
                                      onMore: () => _addToPlaylist(<TrackInfo>[
                                        track,
                                      ], track.title),
                                    ),
                                  );
                                },
                              ),
                            );
                          }()
                        : isWaveSkin && !selection.active
                        ? SliverPadding(
                            padding: const EdgeInsets.fromLTRB(0, 6, 0, 12),
                            sliver: SliverList.builder(
                              itemCount: visibleTracks.length,
                              itemBuilder: (context, index) {
                                final track = visibleTracks[index];
                                final identity = track.id.trim().isEmpty
                                    ? track.url
                                    : track.id;
                                return KeyedSubtree(
                                  key: ValueKey(
                                    'remote-collection-track-$identity',
                                  ),
                                  child: _WaveCollectionTrackRow(
                                    track: track,
                                    onTap: () =>
                                        _play(context, track, visibleTracks),
                                    onMore: () => _addToPlaylist(<TrackInfo>[
                                      track,
                                    ], track.title),
                                  ),
                                );
                              },
                            ),
                          )
                        : SliverPadding(
                            padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                            sliver: SliverList.separated(
                              itemCount: visibleTracks.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: appTrackRowGap),
                              itemBuilder: (context, index) {
                                final track = visibleTracks[index];
                                final identity = track.id.trim().isEmpty
                                    ? track.url
                                    : track.id;
                                return KeyedSubtree(
                                  key: ValueKey(
                                    'remote-collection-track-$identity',
                                  ),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 1080,
                                      ),
                                      child: TrackResultTile(
                                        track: track,
                                        selectionScope: _selectionScope,
                                        queue: visibleTracks,
                                        queueSourceId: widget.queueSourceId,
                                        onOpenPlayer: () =>
                                            _openPlayer(context),
                                        surfaceOpacity: 0.52,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  AsyncError() => SliverToBoxAdapter(
                    child: _CollectionStatus(
                      key: const ValueKey('remote-collection-error'),
                      icon: Icons.cloud_off_rounded,
                      message: widget.errorMessage,
                      action: FilledButton.tonalIcon(
                        key: const ValueKey('remote-collection-retry'),
                        onPressed: () {
                          if (widget.onRetry case final retry?) {
                            retry();
                            return;
                          }
                          final provider = widget.detailsProvider;
                          if (provider != null) {
                            ref.invalidate(provider);
                          } else if (widget.tracksProvider
                              case final ProviderOrFamily provider) {
                            ref.invalidate(provider);
                          }
                        },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(strings.retry),
                      ),
                    ),
                  ),
                  _ => const SliverToBoxAdapter(
                    child: _CollectionStatus(
                      key: ValueKey('remote-collection-loading'),
                      child: CircularProgressIndicator(),
                    ),
                  ),
                },
                if (isAppleSkin && albumVideoClips.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            strings.choose('Más para ver', 'More to Watch'),
                            style: TextStyle(
                              color: AppleMusicPalette.of(context).onSurface,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.35,
                            ),
                          ),
                          const SizedBox(height: 10),
                          VideoPreviewClipsStrip(
                            clips: albumVideoClips,
                            onTapClip: openVideoReel,
                          ),
                        ],
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    key: const ValueKey('remote-collection-bottom-spacer'),
                    height: bottomContentPadding + 24,
                  ),
                ),
              ],
            ),
          ),
          if (!selection.active && isAppleSkin)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<bool>(
                valueListenable: _showStickyHeader,
                builder: (context, visible, _) {
                  final topPad = MediaQuery.viewPaddingOf(context).top;
                  return IgnorePointer(
                    ignoring: !visible,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: visible ? 1.0 : 0.0,
                      child: ClipRect(
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                          child: Container(
                            height: topPad + 58,
                            padding: EdgeInsets.fromLTRB(68, topPad + 8, 68, 8),
                            decoration: BoxDecoration(
                              color:
                                  (Theme.brightnessOf(context) ==
                                              Brightness.dark
                                          ? const Color(0xFF141416)
                                          : const Color(0xFFFFFFFF))
                                      .withValues(alpha: 0.82),
                              border: Border(
                                bottom: BorderSide(
                                  color:
                                      (Theme.brightnessOf(context) ==
                                                  Brightness.dark
                                              ? Colors.white
                                              : Colors.black)
                                          .withValues(alpha: 0.12),
                                  width: 0.5,
                                ),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              resolvedTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color:
                                    Theme.brightnessOf(context) ==
                                        Brightness.dark
                                    ? Colors.white
                                    : const Color(0xFF000000),
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          if (!selection.active && !isAppleSkin)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 8,
              left: 60,
              right: 14,
              child: ValueListenableBuilder<bool>(
                valueListenable: _showStickyHeader,
                builder: (context, visible, _) {
                  final colors = Theme.of(context).colorScheme;
                  final isDark =
                      Theme.of(context).brightness == Brightness.dark;
                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, -0.25),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: !visible
                        ? const SizedBox.shrink()
                        : ClipRRect(
                            key: const ValueKey(
                              'remote-collection-sticky-header',
                            ),
                            borderRadius: BorderRadius.circular(999),
                            child: BackdropFilter(
                              enabled: !AppPlatform.isAndroid,
                              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                              child: Container(
                                height: 44,
                                padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? colors.surface.withValues(
                                          alpha: AppPlatform.isAndroid
                                              ? 0.92
                                              : 0.72,
                                        )
                                      : colors.surface.withValues(
                                          alpha: AppPlatform.isAndroid
                                              ? 0.95
                                              : 0.84,
                                        ),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.14)
                                        : colors.outlineVariant.withValues(
                                            alpha: 0.45,
                                          ),
                                    width: 0.9,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipOval(
                                      child: SizedBox.square(
                                        dimension: 32,
                                        child: SourceImage(
                                          source: resolvedArtworkSource,
                                          fit: BoxFit.cover,
                                          cacheWidth: 96,
                                          fallback: ColoredBox(
                                            color:
                                                colors.surfaceContainerHighest,
                                            child: Icon(
                                              widget.fallbackIcon,
                                              size: 16,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        resolvedTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.2,
                                            ),
                                      ),
                                    ),
                                    if (visibleTracks.isNotEmpty) ...[
                                      const SizedBox(width: 8),
                                      SizedBox.square(
                                        dimension: 34,
                                        child: Material(
                                          color: colors.primary,
                                          shape: const CircleBorder(),
                                          clipBehavior: Clip.antiAlias,
                                          child: InkWell(
                                            key: const ValueKey(
                                              'remote-collection-sticky-play',
                                            ),
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              _play(
                                                context,
                                                visibleTracks.first,
                                                visibleTracks,
                                              );
                                            },
                                            child: Icon(
                                              Icons.play_arrow_rounded,
                                              size: 20,
                                              color: colors.onPrimary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                  );
                },
              ),
            ),
        ],
      ),
      // This route has its own Scaffold, outside HomePage's shell. Reserve
      // the gesture/three-button navigation area here without duplicating it
      // while the keyboard is visible.
      bottomNavigationBar:
          // Under a cloned interface this route keeps the faithful per-app
          // mini player + tab bar instead of the native MiniPlayer (whose
          // user-configured particle effects leak into the clone).
          skinnedDetailBottomChrome(
            ref: ref,
            context: context,
            skin: interfaceSkin,
            hasActivePlayback: hasActivePlayback,
            collapsedListenable: isAppleSkin
                ? _appleDockScroll.collapsed
                : null,
            onExpandDock: _appleDockScroll.expand,
          ) ??
          (hasActivePlayback
              ? ColoredBox(
                  key: const ValueKey('remote-collection-mini-player'),
                  color: underlayMiniPlayer
                      ? Colors.transparent
                      : Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      height: miniPlayerHeight,
                      child: MiniPlayer(
                        mode: miniPlayerMode,
                        backgroundMode: miniPlayerAppearance.backgroundMode,
                        onOpenPlayer: () => _openPlayer(context),
                      ),
                    ),
                  ),
                )
              : null),
    );
    return PopScope(
      canPop: !selection.active,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) selection.clear();
      },
      child: scaffold,
    );
  }

  Future<void> _addToPlaylist(List<TrackInfo> tracks, String title) async {
    if (_addingToPlaylist) return;
    setState(() => _addingToPlaylist = true);
    try {
      final action = widget.onAddToPlaylist;
      if (action == null) {
        await addCollectionToPlaylist(
          context,
          ref,
          tracks,
          initialPlaylistName: title,
        );
      } else {
        await action(context, tracks, initialPlaylistName: title);
      }
    } catch (error) {
      debugPrint('Could not open collection playlist action: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ref.read(appStringsProvider).playlistAddFailed)),
      );
    } finally {
      if (mounted) setState(() => _addingToPlaylist = false);
    }
  }

  List<TrackInfo> _withCollectionArtwork(
    List<TrackInfo> tracks,
    String? collectionArtwork,
  ) {
    final normalizedArtwork = collectionArtwork?.trim();
    if (normalizedArtwork == null || normalizedArtwork.isEmpty) return tracks;
    var changed = false;
    final result = <TrackInfo>[];
    for (final track in tracks) {
      if (track.thumbnailUrl == normalizedArtwork &&
          track.catalogThumbnailUrl == normalizedArtwork &&
          track.metadataSource == TrackMetadataSource.youtubeMusic) {
        result.add(track);
        continue;
      }
      changed = true;
      // Both row artwork and the playback source must use the album cover.
      // Mark it as catalog metadata so stream extraction keeps this choice.
      result.add(
        track.copyWith(
          thumbnailUrl: normalizedArtwork,
          catalogThumbnailUrl: normalizedArtwork,
          metadataSource: TrackMetadataSource.youtubeMusic,
        ),
      );
    }
    return changed ? List<TrackInfo>.unmodifiable(result) : tracks;
  }

  void _play(BuildContext context, TrackInfo selected, List<TrackInfo> tracks) {
    if (tracks.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final playbackError = ref.read(appStringsProvider).playbackError;
    final playback = ref
        .read(playerControllerProvider.notifier)
        .playRemote(
          selected,
          queue: tracks,
          queueSourceId: widget.queueSourceId,
        );
    widget.onOpenPlayer();
    unawaited(
      playback.catchError((Object error, StackTrace stackTrace) {
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(playbackError)));
      }),
    );
  }

  void _playShuffled(BuildContext context, List<TrackInfo> tracks) {
    if (tracks.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final playbackError = ref.read(appStringsProvider).playbackError;
    final playback = ref
        .read(playerControllerProvider.notifier)
        .playRemoteShuffled(tracks, queueSourceId: widget.queueSourceId);
    widget.onOpenPlayer();
    unawaited(
      playback.catchError((Object error, StackTrace stackTrace) {
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(playbackError)));
      }),
    );
  }

  void _openPlayer(BuildContext context) {
    widget.onOpenPlayer();
  }
}

class _CollectionHeader extends StatelessWidget {
  const _CollectionHeader({
    required this.title,
    required this.subtitle,
    required this.artworkSource,
    required this.metadata,
    required this.fallbackIcon,
    required this.trackCount,
    required this.playLabel,
    required this.shuffleLabel,
    required this.addToPlaylistLabel,
    required this.songsLabel,
    required this.canPlay,
    required this.onPlay,
    this.onShufflePlay,
    required this.onAddToPlaylist,
    this.addingToPlaylist = false,
    this.songCountLabel,
    this.headerVideoUrl,
    this.onOpenVideoPreview,
  });

  final String title;
  final String subtitle;
  final String? artworkSource;
  final Uri? headerVideoUrl;
  final VoidCallback? onOpenVideoPreview;
  final List<String> metadata;
  final IconData fallbackIcon;
  final int? trackCount;
  final String playLabel;
  final String shuffleLabel;
  final String addToPlaylistLabel;
  final String Function(int count) songsLabel;
  final bool canPlay;
  final VoidCallback onPlay;
  final VoidCallback? onShufflePlay;
  final VoidCallback? onAddToPlaylist;
  final bool addingToPlaylist;
  final String? songCountLabel;

  @override
  Widget build(BuildContext context) {
    final actionStyle = paintedGlassButtonStyle(context);
    final validMetadata = metadata
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    final details = [
      ...validMetadata,
      if (songCountLabel != null)
        songCountLabel!
      else if (trackCount != null)
        songsLabel(trackCount!),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final artworkSize = wide ? 224.0 : 196.0;
        final artworkCacheWidth = wide ? 640 : 512;
        final colors = Theme.of(context).colorScheme;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final primaryPlayStyle = FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          disabledBackgroundColor: colors.primary.withValues(alpha: 0.35),
          disabledForegroundColor: colors.onPrimary.withValues(alpha: 0.7),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w800,
            letterSpacing: -0.1,
          ),
          elevation: 0,
        );
        final artwork = Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.44 : 0.20),
                blurRadius: 34,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            key: const ValueKey('remote-collection-artwork'),
            borderRadius: BorderRadius.circular(18),
            child: SizedBox.square(
              dimension: artworkSize,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ProportionalArtwork(
                    source: artworkSource,
                    cacheWidth: artworkCacheWidth,
                    fallback: ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: Icon(fallbackIcon, size: 64),
                    ),
                  ),
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: isDark ? 0.16 : 0.30,
                          ),
                          width: 0.9,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        final description = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: wide
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Text(
              key: const ValueKey('remote-collection-title'),
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: wide ? TextAlign.start : TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                color: AppColors.contentTitleFor(context),
                fontWeight: FontWeight.w900,
              ),
            ),
            if (subtitle.trim().isNotEmpty) ...[
              const SizedBox(height: 7),
              Text(
                subtitle.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: wide ? TextAlign.start : TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppColors.contentSubtitleFor(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (details.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                details.join(' \u2022 '),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: wide ? TextAlign.start : TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.contentSubtitleFor(context),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Wrap(
              alignment: wide ? WrapAlignment.start : WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('remote-collection-play'),
                  onPressed: canPlay ? onPlay : null,
                  style: primaryPlayStyle,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(playLabel),
                ),
                if (onShufflePlay != null)
                  FilledButton.tonalIcon(
                    key: const ValueKey('remote-collection-shuffle'),
                    onPressed: canPlay ? onShufflePlay : null,
                    style: actionStyle,
                    icon: const Icon(Icons.shuffle_rounded),
                    label: Text(shuffleLabel),
                  ),
                if (onAddToPlaylist != null)
                  FilledButton.tonalIcon(
                    key: const ValueKey('remote-collection-add-to-playlist'),
                    onPressed: addingToPlaylist ? null : onAddToPlaylist,
                    style: actionStyle,
                    icon: const Icon(Icons.playlist_add_rounded),
                    label: Text(addToPlaylistLabel),
                  ),
                if (onOpenVideoPreview != null)
                  FilledButton.tonalIcon(
                    key: const ValueKey('remote-collection-video-preview'),
                    onPressed: onOpenVideoPreview,
                    style: actionStyle,
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: const Text('Video Preview'),
                  ),
              ],
            ),
          ],
        );

        return RepaintBoundary(
          key: const ValueKey('remote-collection-header'),
          child: Stack(
            children: [
              Positioned.fill(
                child: ArtworkGradientHeaderBackground(
                  artworkSource: artworkSource,
                  cacheWidth: artworkCacheWidth,
                  keyPrefix: 'remote-collection',
                ),
              ),
              if (headerVideoUrl != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x99FFFFFF),
                          Color(0x66FFFFFF),
                          Color(0x00FFFFFF),
                        ],
                        stops: [0.0, 0.6, 1.0],
                      ).createShader(bounds),
                      child: SpotifyCanvasVideo(
                        key: ValueKey('collection-video-$title'),
                        url: headerVideoUrl!,
                        isPlaying: true,
                        identity: 'collection:$title',
                      ),
                    ),
                  ),
                ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 28 : 20,
                      MediaQuery.paddingOf(context).top + (wide ? 24 : 12),
                      wide ? 28 : 20,
                      20,
                    ),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              artwork,
                              const SizedBox(width: 28),
                              Expanded(child: description),
                            ],
                          )
                        : Column(
                            children: [
                              artwork,
                              const SizedBox(height: 18),
                              description,
                            ],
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
}

class _CollectionStatus extends StatelessWidget {
  const _CollectionStatus({
    super.key,
    this.icon,
    this.message,
    this.action,
    this.child,
  });

  final IconData? icon;
  final String? message;
  final Widget? action;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 220),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child:
              child ??
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null)
                    Icon(
                      icon,
                      size: 42,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  if (message != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      message!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: AppColors.contentSubtitleFor(context),
                      ),
                    ),
                  ],
                  if (action != null) ...[const SizedBox(height: 16), action!],
                ],
              ),
        ),
      ),
    );
  }
}

/// Official Apple Music iOS 26 Album / Playlist header: centered square cover
/// with deep soft shadow, bold centered title, crimson artist subtitle, and
/// two equal-width rounded-rectangle translucent action buttons (`Reproducir`
/// and `Aleatorio`).
class _AppleCollectionHeader extends StatelessWidget {
  const _AppleCollectionHeader({
    required this.title,
    required this.subtitle,
    required this.artworkSource,
    required this.metadata,
    required this.fallbackIcon,
    required this.trackCount,
    required this.playLabel,
    required this.shuffleLabel,
    required this.addToPlaylistLabel,
    required this.songsLabel,
    required this.canPlay,
    required this.onPlay,
    required this.addingToPlaylist,
    this.songCountLabel,
    this.onShufflePlay,
    this.onAddToPlaylist,
    this.headerVideoUrl,
    this.onOpenVideoPreview,
  });

  final String title;
  final String subtitle;
  final String? artworkSource;
  final Uri? headerVideoUrl;
  final VoidCallback? onOpenVideoPreview;
  final List<String> metadata;
  final IconData fallbackIcon;
  final int? trackCount;
  final String playLabel;
  final String shuffleLabel;
  final String addToPlaylistLabel;
  final String Function(int count) songsLabel;
  final bool canPlay;
  final VoidCallback onPlay;
  final VoidCallback? onShufflePlay;
  final VoidCallback? onAddToPlaylist;
  final bool addingToPlaylist;
  final String? songCountLabel;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final validMetadata = metadata
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    final details = [
      ...validMetadata,
      if (songCountLabel != null)
        songCountLabel!
      else if (trackCount != null)
        songsLabel(trackCount!),
    ];
    const crimson = Color(0xFFFA243C);

    return Stack(
      children: [
        // Official Apple Music iOS 26 top-right circular Liquid Glass buttons
        // (`[+]` and `[•••]`), symmetrically aligned with the circular `<` button.
        if (onAddToPlaylist != null || onOpenVideoPreview != null)
          Positioned(
            top: topInset + 10,
            right: 14,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onAddToPlaylist != null)
                  Tooltip(
                    message: addToPlaylistLabel,
                    child: GestureDetector(
                      key: const ValueKey('remote-collection-add-to-playlist'),
                      behavior: HitTestBehavior.opaque,
                      onTap: addingToPlaylist ? null : onAddToPlaylist,
                      child: AppleLiquidGlassSurface(
                        width: 38,
                        height: 38,
                        isCircle: true,
                        child: addingToPlaylist
                            ? SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppleMusicPalette.of(context).onSurface,
                                ),
                              )
                            : Icon(
                                Icons.add_rounded,
                                color: AppleMusicPalette.of(context).onSurface,
                                size: 22,
                              ),
                      ),
                    ),
                  ),
                const SizedBox(width: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap:
                      onOpenVideoPreview ??
                      (addingToPlaylist ? null : onAddToPlaylist),
                  child: AppleLiquidGlassSurface(
                    width: 38,
                    height: 38,
                    isCircle: true,
                    child: Icon(
                      Icons.more_horiz_rounded,
                      color: AppleMusicPalette.of(context).onSurface,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, topInset + 64, 20, 18),
          child: Column(
            children: [
              // Centered square artwork with deep soft Apple Music elevation shadow.
              Container(
                width: 236,
                height: 236,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 34,
                      offset: const Offset(0, 16),
                    ),
                  ],
                ),
                child: ClipRRect(
                  key: const ValueKey('remote-collection-artwork'),
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ProportionalArtwork(
                        source: artworkSource,
                        cacheWidth: 640,
                        fallback: ColoredBox(
                          color: const Color(0xFF242426),
                          child: Icon(
                            fallbackIcon,
                            size: 64,
                            color: Colors.white38,
                          ),
                        ),
                      ),
                      if (headerVideoUrl != null)
                        SpotifyCanvasVideo(
                          url: headerVideoUrl!,
                          isPlaying: true,
                          coverPath: artworkSource,
                          autoFitInsetArtwork: true,
                        ),
                      if (onOpenVideoPreview != null)
                        Positioned(
                          right: 10,
                          bottom: 10,
                          child: GestureDetector(
                            onTap: onOpenVideoPreview,
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.play_circle_outline_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppleMusicPalette.of(context).onSurface,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  height: 1.15,
                ),
              ),
              if (subtitle.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: crimson,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w500,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
              if (details.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(
                  details.join(' · '),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppleMusicPalette.of(context).secondaryText,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              const AppleLosslessBadge(),
              const SizedBox(height: 18),
              // Official Apple Music twin rounded-rectangle translucent buttons.
              Row(
                children: [
                  Expanded(
                    child: _AppleCollectionActionButton(
                      icon: Icons.play_arrow_rounded,
                      label: playLabel,
                      enabled: canPlay,
                      onTap: onPlay,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _AppleCollectionActionButton(
                      icon: Icons.shuffle_rounded,
                      label: shuffleLabel,
                      enabled: onShufflePlay != null,
                      onTap: onShufflePlay ?? () {},
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(height: 1, color: AppleMusicPalette.of(context).divider),
            ],
          ),
        ),
      ],
    );
  }
}

class _AppleCollectionActionButton extends StatelessWidget {
  const _AppleCollectionActionButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const crimson = Color(0xFFFA243C);
    final palette = AppleMusicPalette.of(context);
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: Material(
        color: palette.isDark
            ? Colors.white.withValues(alpha: 0.13)
            : const Color(0xFFEEEEF0),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: SizedBox(
            height: 48,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: crimson, size: 22),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: crimson,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Clean Apple Music iOS 26 track row: track number (album) or 46×46 square
/// cover (playlist), 1-line title + muted artist subtitle, subtle `...` menu.
class _AppleCollectionTrackRow extends StatelessWidget {
  const _AppleCollectionTrackRow({
    required this.index,
    required this.track,
    required this.showArtwork,
    required this.onTap,
    required this.onMore,
  });

  final int index;
  final TrackInfo track;
  final bool showArtwork;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 9, 10, 9),
        child: Row(
          children: [
            if (showArtwork) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 46,
                  height: 46,
                  child: ProportionalArtwork(
                    source: track.thumbnailUrl,
                    cacheWidth: 160,
                    fallback: ColoredBox(
                      color: palette.surface,
                      child: Icon(
                        Icons.music_note_rounded,
                        color: palette.secondaryText,
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ] else ...[
              SizedBox(
                width: 24,
                child: Text(
                  '$index',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.secondaryText,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.15,
                    ),
                  ),
                  if (track.artist.trim().isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.secondaryText,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              onPressed: onMore,
              icon: Icon(
                Icons.more_horiz_rounded,
                color: palette.secondaryText,
                size: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Official YouTube Music Mobile Album / Playlist header (`playstore_06.png`):
/// - Subtle artwork-tinted top wash melting smoothly into `#030303`
/// - Clean centered top metadata (`Álbum · 2026` / subtitle)
/// - Centered 224×224 rounded artwork with soft drop shadow
/// - Centered bold 25sp title
/// - Signature 5-circle action row (`[+] [🔀] [▶ white 64dp] [🎬/↗] [⋮]`)
class _WaveCollectionHeader extends StatelessWidget {
  const _WaveCollectionHeader({
    required this.title,
    required this.subtitle,
    required this.artworkSource,
    required this.metadata,
    required this.fallbackIcon,
    required this.trackCount,
    required this.songsLabel,
    required this.canPlay,
    required this.onPlay,
    required this.addingToPlaylist,
    this.songCountLabel,
    this.onShufflePlay,
    this.onAddToPlaylist,
    this.onOpenVideoPreview,
  });

  final String title;
  final String subtitle;
  final String? artworkSource;
  final List<String> metadata;
  final IconData fallbackIcon;
  final int? trackCount;
  final String Function(int count) songsLabel;
  final bool canPlay;
  final VoidCallback onPlay;
  final VoidCallback? onShufflePlay;
  final VoidCallback? onAddToPlaylist;
  final VoidCallback? onOpenVideoPreview;
  final bool addingToPlaylist;
  final String? songCountLabel;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final validMetadata = metadata
        .map((v) => v.trim())
        .where((v) => v.isNotEmpty)
        .toList(growable: false);
    final topLine = subtitle.trim().isNotEmpty
        ? subtitle.trim()
        : (validMetadata.isNotEmpty ? validMetadata.first : 'Colección');
    final subParts = <String>[
      ...validMetadata,
      if (songCountLabel != null)
        songCountLabel!
      else if (trackCount != null)
        songsLabel(trackCount!),
    ];
    final secondLine = subParts.join(' · ');

    Widget circleButton({
      Key? key,
      required IconData icon,
      required String tooltip,
      required VoidCallback? onTap,
      bool busy = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: Material(
          key: key,
          color: Colors.white.withValues(alpha: 0.11),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onTap();
                  },
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        icon,
                        color: onTap != null ? Colors.white : Colors.white38,
                        size: 21,
                      ),
              ),
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(
      key: const ValueKey('remote-collection-header'),
      child: Stack(
        children: [
          // Soft artwork-tinted top wash fading cleanly into pure #030303 black
          Positioned.fill(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xCCFFFFFF),
                  Color(0x66FFFFFF),
                  Color(0x00FFFFFF),
                ],
                stops: [0.0, 0.56, 1.0],
              ).createShader(bounds),
              child: ArtworkGradientHeaderBackground(
                artworkSource: artworkSource,
                cacheWidth: 320,
                keyPrefix: 'remote-collection',
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, topInset + 10, 20, 18),
            child: Column(
              children: [
                // Top metadata bar aligned with ArtworkDetailScaffold's `<` icon
                SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      const SizedBox(width: 40),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              topLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (secondLine.isNotEmpty)
                              Text(
                                secondLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.54),
                                  fontSize: 11.5,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 40),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                // Centered square artwork (224×224, 8dp radius)
                Container(
                  width: 224,
                  height: 224,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 28,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    key: const ValueKey('remote-collection-artwork'),
                    borderRadius: BorderRadius.circular(8),
                    child: ProportionalArtwork(
                      source: artworkSource,
                      cacheWidth: 640,
                      fallback: ColoredBox(
                        color: const Color(0xFF1F1F1F),
                        child: Icon(
                          fallbackIcon,
                          color: Colors.white38,
                          size: 64,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                // Bold centered collection title
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    height: 1.14,
                  ),
                ),
                const SizedBox(height: 20),
                // Official YTM signature 5-circle action row
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    circleButton(
                      key: const ValueKey('remote-collection-add-to-playlist'),
                      icon: Icons.library_add_outlined,
                      tooltip: 'Guardar en playlist',
                      busy: addingToPlaylist,
                      onTap: addingToPlaylist ? null : onAddToPlaylist,
                    ),
                    const SizedBox(width: 14),
                    circleButton(
                      key: const ValueKey('remote-collection-shuffle'),
                      icon: Icons.shuffle_rounded,
                      tooltip: 'Aleatorio',
                      onTap: canPlay ? (onShufflePlay ?? onPlay) : null,
                    ),
                    const SizedBox(width: 16),
                    // Center pure-white 64dp circular Play button with black icon
                    Material(
                      key: const ValueKey('remote-collection-play'),
                      color: canPlay ? Colors.white : Colors.white24,
                      shape: const CircleBorder(),
                      elevation: 4,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: canPlay
                            ? () {
                                HapticFeedback.lightImpact();
                                onPlay();
                              }
                            : null,
                        child: const SizedBox(
                          width: 64,
                          height: 64,
                          child: Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.black,
                            size: 36,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    circleButton(
                      icon: onOpenVideoPreview != null
                          ? Icons.smart_display_outlined
                          : Icons.reply_rounded,
                      tooltip: onOpenVideoPreview != null
                          ? 'Avances en video'
                          : 'Añadir a playlist',
                      onTap:
                          onOpenVideoPreview ??
                          (addingToPlaylist ? null : onAddToPlaylist),
                    ),
                    const SizedBox(width: 14),
                    circleButton(
                      icon: Icons.more_vert_rounded,
                      tooltip: 'Más opciones',
                      onTap: addingToPlaylist ? null : onAddToPlaylist,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Official YouTube Music Mobile flat dark track row (`playstore_06.png`):
/// 48×48 rounded artwork, 15sp w600 white title, `Artista · 3:59` muted subtitle,
/// and subtle `⋮` trailing button.
class _WaveCollectionTrackRow extends StatelessWidget {
  const _WaveCollectionTrackRow({
    required this.track,
    required this.onTap,
    required this.onMore,
  });

  final TrackInfo track;
  final VoidCallback onTap;
  final VoidCallback onMore;

  String _formatDuration(Duration? duration) {
    if (duration == null || duration.inSeconds <= 0) return '';
    final mins = duration.inMinutes;
    final secs = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final dur = _formatDuration(track.duration);
    final artist = track.artist.trim();
    final sub = [
      if (artist.isNotEmpty) artist,
      if (dur.isNotEmpty) dur,
    ].join(' · ');

    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 6, 9),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                width: 48,
                height: 48,
                child: ProportionalArtwork(
                  source: track.thumbnailUrl,
                  cacheWidth: 160,
                  fallback: const ColoredBox(
                    color: Color(0xFF1F1F1F),
                    child: Icon(
                      Icons.music_note_rounded,
                      color: Colors.white38,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFAAAAAA),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              onPressed: onMore,
              icon: const Icon(
                Icons.more_vert_rounded,
                color: Color(0xFFAAAAAA),
                size: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

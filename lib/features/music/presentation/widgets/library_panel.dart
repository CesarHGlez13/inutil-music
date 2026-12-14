import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/firebase/firebase_playback_sync_service.dart';
import '../../../../core/firebase/listening_room_service.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../core/utils/share_position_origin.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/youtube_music/account/youtube_music_account.dart';
import '../../domain/entities/catalog_playlist.dart';
import '../../domain/entities/download_result.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/playlist_entry.dart';
import '../../domain/entities/track_info.dart';
import '../providers/listening_room_providers.dart';
import '../providers/local_audio_availability.dart';
import '../providers/music_providers.dart';
import '../providers/playback_queue_selection_provider.dart';
import '../providers/subscribed_artists_controller.dart';
import '../providers/youtube_music_auth_controller.dart';
import '../pages/artist_profile_page.dart';
import '../skins/apple_library_view.dart';
import '../skins/wave_views.dart';
import 'favorite_star_badge.dart';
import 'artwork_gradient_header_background.dart';
import 'gradient_progress_bar.dart';
import 'glass_popup_menu_button.dart';
import 'library_subscribed_artists_shelf.dart';
import 'now_playing_equalizer.dart';
import 'playlist_artwork.dart';
import 'playlist_artwork_editor.dart';
import 'playlist_artwork_mosaic.dart';
import 'playlist_picker_dialog.dart';
import 'playlist_track_subtitle.dart';
import 'scrolled_under_tab_frame.dart';
import 'source_image.dart';
import 'track_play_button.dart';
import 'inutil_spotify_import_dialog.dart';

part 'library_live_and_bento_views.dart';
part 'library_track_lists.dart';
part 'library_playlist_menus_and_dialogs.dart';

enum _LibraryRouteType { root, downloads, live, playlist }

enum _DownloadsMenuAction { refreshMetadata }

enum _TrackMenuAction {
  addToRoomQueue,
  download,
  renameTrack,
  addToPlaylist,
  toggleFavorite,
  deleteTrack,
  removeFromPlaylist,
}

Future<void> _queueLibraryTrackToListeningRoom(
  BuildContext context,
  WidgetRef ref, {
  TrackInfo? remote,
  LocalTrack? local,
}) async {
  final roomService = ref.read(listeningRoomServiceProvider);
  if (!roomService.canCurrentUserQueue) return;
  final spanish = ref.read(appStringsProvider).language != 'en';

  ListeningRoomTrack? target;
  if (remote != null) {
    target = ListeningRoomTrack.fromTrackInfo(remote);
  } else if (local != null) {
    final src = (local.sourceUrl ?? '').trim();
    final ytMatch =
        RegExp(r'[?&]v=([A-Za-z0-9_-]{11})').firstMatch(src) ??
        RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})').firstMatch(src);
    if (ytMatch != null) {
      final vid = ytMatch.group(1)!;
      target = ListeningRoomTrack(
        trackId: vid,
        title: local.title,
        artist: local.artist,
        album: local.album,
        thumbnailUrl: local.catalogThumbnailUrl ?? local.thumbnailUrl,
        durationMs: local.duration?.inMilliseconds ?? 0,
        url: src.isNotEmpty ? src : 'https://music.youtube.com/watch?v=$vid',
      );
    } else {
      try {
        final query = '${local.title} ${local.artist}'.trim();
        final found = await ref
            .read(youtubeMusicSearchProvider)
            .searchSongs(query, limit: 1);
        if (found.isNotEmpty) {
          final song = found.first;
          target = ListeningRoomTrack(
            trackId: song.videoId,
            title: song.title,
            artist: song.artists.join(', '),
            album: song.album,
            thumbnailUrl: song.thumbnailUrl,
            durationMs: song.duration?.inMilliseconds ?? 0,
            url: 'https://music.youtube.com/watch?v=${song.videoId}',
          );
        }
      } catch (_) {}
    }
  }

  final ok = target != null && await roomService.addToQueue(target);
  if (!context.mounted) return;
  final title = target?.title ?? remote?.title ?? local?.title ?? '';
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        content: Text(
          ok
              ? (spanish
                    ? '«$title» añadida a la cola de la sala'
                    : '«$title» added to room queue')
              : (spanish
                    ? 'No se pudo añadir «$title» a la sala'
                    : 'Could not add «$title» to room queue'),
        ),
      ),
    );
}

enum _TrackSelectionAction { addToPlaylist, download, remove }

enum _PlaylistMenuAction {
  searchSongs,
  downloadAll,
  cancelDownloads,
  sharePlaylist,
  renamePlaylist,
  deletePlaylist,
}

enum _PlaylistShareFormat { csv, youtubeMusicUrl }

// Keep overview covers at the same visual size as artwork in downloaded-song
// and playlist detail rows. The shared card icon token is intentionally
// smaller and is better suited to settings/action icons than album artwork.
const double _libraryOverviewArtworkSize = 56;
const double _libraryArtworkRowMinHeight = 70;
const EdgeInsets _libraryOverviewContentPadding = EdgeInsets.only(
  left: 12,
  right: 4,
);

class _LibraryRoute {
  const _LibraryRoute.root() : type = _LibraryRouteType.root, playlistId = null;

  const _LibraryRoute.downloads()
    : type = _LibraryRouteType.downloads,
      playlistId = null;

  const _LibraryRoute.live() : type = _LibraryRouteType.live, playlistId = null;

  const _LibraryRoute.playlist(this.playlistId)
    : type = _LibraryRouteType.playlist;

  final _LibraryRouteType type;
  final String? playlistId;

  String get key => switch (type) {
    _LibraryRouteType.root => 'root',
    _LibraryRouteType.downloads => 'downloads',
    _LibraryRouteType.live => 'live',
    _LibraryRouteType.playlist => 'playlist-$playlistId',
  };
}

class LibraryPanel extends ConsumerStatefulWidget {
  const LibraryPanel({
    required this.onOpenPlayer,
    this.navigationController,
    this.bottomContentPadding = 0,
    this.onOpenSearch,
    this.onOpenSettings,
    super.key,
  });

  final VoidCallback onOpenPlayer;
  final LibraryNavigationController? navigationController;
  final double bottomContentPadding;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenSettings;

  @override
  ConsumerState<LibraryPanel> createState() => _LibraryPanelState();
}

class LibraryNavigationController extends ChangeNotifier {
  _LibraryPanelState? _state;
  _LibraryRoute _route = const _LibraryRoute.root();

  bool get canPop => _state?._canPop ?? _route.type != _LibraryRouteType.root;

  bool maybePop() {
    final state = _state;
    if (state != null) {
      return state._popRoute();
    }
    if (_route.type == _LibraryRouteType.root) {
      return false;
    }
    _route = const _LibraryRoute.root();
    notifyListeners();
    return true;
  }

  void openPlaylist(String playlistId) {
    _route = _LibraryRoute.playlist(playlistId);
    final state = _state;
    if (state != null) {
      state._openPlaylist(playlistId);
    } else {
      notifyListeners();
    }
  }

  void _attach(_LibraryPanelState state) {
    _state = state;
    notifyListeners();
  }

  void _detach(_LibraryPanelState state) {
    if (_state == state) {
      _state = null;
      notifyListeners();
    }
  }

  void _notifyRouteChanged(_LibraryRoute route) {
    _route = route;
    notifyListeners();
  }
}

class _LibraryPanelState extends ConsumerState<LibraryPanel> {
  final _filterController = TextEditingController();
  final _playlistSearchFocusNode = FocusNode();
  final Set<String> _selectedTrackIds = <String>{};
  late _LibraryRoute _route;
  String _filter = '';
  bool _selectionActionInProgress = false;
  bool _playlistSearchVisible = false;
  int _routeDirection = 1;
  int _artworkRotationSeed = DateTime.now().microsecondsSinceEpoch;
  bool? _artworkVisitActive;

  @override
  void initState() {
    super.initState();
    _route = widget.navigationController?._route ?? const _LibraryRoute.root();
    widget.navigationController?._attach(this);
    _filterController.addListener(() {
      setState(() {
        _filter = _filterController.text;
        _selectedTrackIds.clear();
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    if (active &&
        _artworkVisitActive == false &&
        _route.type == _LibraryRouteType.root) {
      _artworkRotationSeed++;
    }
    _artworkVisitActive = active;
  }

  @override
  void didUpdateWidget(covariant LibraryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigationController != widget.navigationController) {
      oldWidget.navigationController?._detach(this);
      _route = widget.navigationController?._route ?? _route;
      widget.navigationController?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.navigationController?._detach(this);
    _filterController.dispose();
    _playlistSearchFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracks = ref.watch(libraryTracksProvider);
    final playlists = ref.watch(playlistsControllerProvider);
    final catalogPlaylists = ref.watch(catalogPlaylistsProvider);
    final subscribedArtists = ref.watch(subscribedArtistsProvider);
    final strings = ref.watch(appStringsProvider);
    final enablesTrackSelection = AppPlatform.isMobileTargetPlatform(
      Theme.of(context).platform,
    );
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final transitionDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final currentRouteKey = ValueKey(_route.key);

    return AnimatedSwitcher(
      key: const ValueKey('library-route-switcher'),
      duration: transitionDuration,
      reverseDuration: transitionDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        final incoming = child.key == currentRouteKey;
        final horizontalOffset = incoming
            ? 0.04 * _routeDirection
            : -0.03 * _routeDirection;
        final offset = Tween<Offset>(
          begin: Offset(horizontalOffset, 0),
          end: Offset.zero,
        ).animate(animation);
        return ClipRect(
          child: FadeTransition(
            opacity: animation,
            child: SlideTransition(position: offset, child: child),
          ),
        );
      },
      child: RepaintBoundary(
        key: currentRouteKey,
        child: KeyedSubtree(
          child: switch (_route.type) {
            _LibraryRouteType.root => switch (ref.watch(
              settingsControllerProvider.select(
                (s) => s.value?.interfaceTheme,
              ),
            )) {
              AppInterfaceTheme.appleMusic => AppleLibraryRootView(
                bottomContentPadding: widget.bottomContentPadding,
                tracks: tracks,
                playlists: playlists,
                catalogPlaylists: catalogPlaylists,
                subscribedArtists: subscribedArtists,
                supportsTikTokLive: _supportsTikTokLive,
                onOpenDownloads: _openDownloads,
                onOpenLive: _openLive,
                onOpenPlaylist: _openPlaylist,
                onCreatePlaylist: () => _showCreateDialog(context),
                onOpenArtist: _openSubscribedArtist,
                onOpenPlayer: widget.onOpenPlayer,
                onOpenSettings: widget.onOpenSettings,
              ),
              AppInterfaceTheme.youtubeMusic => WaveLibraryRootView(
                bottomContentPadding: widget.bottomContentPadding,
                tracks: tracks,
                playlists: playlists,
                catalogPlaylists: catalogPlaylists,
                subscribedArtists: subscribedArtists,
                onOpenDownloads: _openDownloads,
                onOpenPlaylist: _openPlaylist,
                onCreatePlaylist: () => _showCreateDialog(context),
                onOpenArtist: _openSubscribedArtist,
                onOpenPlayer: widget.onOpenPlayer,
                onOpenSearch: widget.onOpenSearch,
                onOpenSettings: widget.onOpenSettings,
              ),
              _ => _LibraryRootView(
                      artworkRotationSeed: _artworkRotationSeed,
                      bottomContentPadding: widget.bottomContentPadding,
                      tracks: tracks,
                      playlists: playlists,
                      catalogPlaylists: catalogPlaylists,
                      subscribedArtists: subscribedArtists,
                      strings: strings,
                      onOpenDownloads: _openDownloads,
                      supportsTikTokLive: _supportsTikTokLive,
                      onOpenLive: _openLive,
                      onOpenPlaylist: _openPlaylist,
                      onCreatePlaylist: () => _showCreateDialog(context),
                      onOpenArtist: _openSubscribedArtist,
                    ),
            },
            _LibraryRouteType.downloads => tracks.when(
              data: (items) => _TrackListView(
                bottomContentPadding: widget.bottomContentPadding,
                title: strings.downloadedSongs,
                subtitle: strings.songCountWithDuration(
                  items.length,
                  sumKnownDurations(items.map((track) => track.duration)),
                ),
                tracks: _filteredTracks(items),
                queueTracks: items,
                filterController: _filterController,
                filterVisible: true,
                onBack: _goRoot,
                onOpenPlayer: widget.onOpenPlayer,
                mode: _TrackListMode.downloads,
                selectionEnabled: enablesTrackSelection,
                selectionBusy: _selectionActionInProgress,
                selectedTrackIds: _selectedTrackIds,
                onSelectTrack: _selectTrack,
                onToggleTrack: _toggleTrackSelection,
                onClearSelection: _clearTrackSelection,
                onAddSelected: (context) =>
                    _addSelectedTracksToPlaylist(context, allTracks: items),
                onDeleteSelected: (context) =>
                    _deleteSelectedLibraryTracks(context, items),
                onReorderTracks: _reorderDownloadedTracks,
              ),
              loading: () =>
                  const _PanelLoading(key: ValueKey('downloads-load')),
              error: (error, _) => _PanelError(
                error: error,
                onBack: _goRoot,
                title: strings.library,
              ),
            ),
            _LibraryRouteType.live => _LibraryLiveRoute(
              bottomContentPadding: widget.bottomContentPadding,
              supported: _supportsTikTokLive,
              strings: strings,
              onBack: _goRoot,
              onOpenPlayer: widget.onOpenPlayer,
            ),
            _LibraryRouteType.playlist => playlists.when(
              data: (items) {
                final playlist = items
                    .where((item) => item.id == _route.playlistId)
                    .firstOrNull;
                if (playlist == null) {
                  return _PanelError(
                    title: strings.playlist,
                    error: strings.playlistMissing,
                    onBack: _goRoot,
                  );
                }
                return ref
                    .watch(catalogPlaylistProvider(playlist.id))
                    .when(
                      data: (catalogPlaylist) {
                        if (catalogPlaylist == null) {
                          return _PanelError(
                            error: strings.playlistMissing,
                            onBack: _goRoot,
                            title: playlist.isFavorites
                                ? strings.favorites
                                : playlist.name,
                          );
                        }
                        return tracks.when(
                          data: (libraryTracks) {
                            final allItems = ref.watch(
                              _catalogDisplayItemsProvider((
                                playlist: catalogPlaylist,
                                libraryTracks: libraryTracks,
                              )),
                            );
                            // A legacy backup can briefly expose playlist.trackIds
                            // before its v8 catalog entries are repaired. Keep the
                            // old local-only view as a recovery path instead of
                            // presenting an empty playlist.
                            if (allItems.isEmpty &&
                                playlist.trackIds.isNotEmpty) {
                              final byId = <String, LocalTrack>{
                                for (final track in libraryTracks)
                                  track.id: track,
                              };
                              final playlistTracks = playlist.trackIds
                                  .map((id) => byId[id])
                                  .whereType<LocalTrack>()
                                  .toList(growable: false);
                              return _TrackListView(
                                artworkSources: playlistArtworkSourcesFor(
                                  ref,
                                  playlist,
                                  () => _playlistThumbnailSources(
                                    playlist,
                                    byId,
                                    rotationSeed: _artworkRotationSeed,
                                  ),
                                ),
                                bottomContentPadding:
                                    widget.bottomContentPadding,
                                title: playlist.isFavorites
                                    ? strings.favorites
                                    : playlist.name,
                                subtitle: strings.songCountWithDuration(
                                  playlistTracks.length,
                                  sumKnownDurations(
                                    playlistTracks.map(
                                      (track) => track.duration,
                                    ),
                                  ),
                                ),
                                tracks: _filteredTracks(playlistTracks),
                                queueTracks: playlistTracks,
                                filterController: _filterController,
                                filterVisible: _playlistSearchVisible,
                                searchFocusNode: _playlistSearchFocusNode,
                                onClearOrCloseSearch:
                                    _clearOrClosePlaylistSearch,
                                onSearchRequested: _showPlaylistSearch,
                                onPlayAll: () => _playLocalPlaylist(
                                  playlist,
                                  playlistTracks,
                                ),
                                onBack: _backFromPlaylistDetail,
                                onOpenPlayer: widget.onOpenPlayer,
                                mode: _TrackListMode.playlist,
                                playlist: playlist,
                                playlistId: playlist.id,
                                selectionEnabled: enablesTrackSelection,
                                selectionBusy: _selectionActionInProgress,
                                selectedTrackIds: _selectedTrackIds,
                                onSelectTrack: _selectTrack,
                                onToggleTrack: _toggleTrackSelection,
                                onClearSelection: _clearTrackSelection,
                                onAddSelected: (context) =>
                                    _addSelectedTracksToPlaylist(
                                      context,
                                      allTracks: libraryTracks,
                                      currentPlaylistId: playlist.id,
                                    ),
                                onDeleteSelected: (context) =>
                                    _removeSelectedTracksFromPlaylist(
                                      context,
                                      playlist,
                                      playlistTracks,
                                    ),
                              );
                            }
                            return _CatalogTrackListView(
                              artworkSources: playlistArtworkSourcesFor(
                                ref,
                                playlist,
                                () => _catalogPlaylistThumbnailSources(
                                  playlist.id,
                                  allItems,
                                  rotationSeed: _artworkRotationSeed,
                                ),
                              ),
                              bottomContentPadding: widget.bottomContentPadding,
                              title: playlist.isFavorites
                                  ? strings.favorites
                                  : playlist.name,
                              subtitle: strings.songCountWithDuration(
                                allItems.length,
                                sumKnownDurations(
                                  allItems.map((item) => item.duration),
                                ),
                              ),
                              items: _filteredCatalogItems(allItems),
                              queueItems: allItems,
                              filterController: _filterController,
                              filterVisible: _playlistSearchVisible,
                              searchFocusNode: _playlistSearchFocusNode,
                              onClearOrCloseSearch: _clearOrClosePlaylistSearch,
                              onSearchRequested: _showPlaylistSearch,
                              onPlayAll: () =>
                                  _playCatalogPlaylist(playlist, allItems),
                              onBack: _backFromPlaylistDetail,
                              onOpenPlayer: widget.onOpenPlayer,
                              playlist: playlist,
                              selectedEntryIds: _selectedTrackIds,
                              selectionBusy: _selectionActionInProgress,
                              onSelectEntry: _selectTrack,
                              onToggleEntry: _toggleTrackSelection,
                              onClearSelection: _clearTrackSelection,
                              onAddSelected: (context) =>
                                  _addSelectedCatalogItems(
                                    context,
                                    playlist,
                                    allItems,
                                  ),
                              onDownloadSelected: (context) =>
                                  _downloadSelectedCatalogItems(
                                    context,
                                    allItems,
                                  ),
                              onRemoveSelected: (context) =>
                                  _removeSelectedCatalogItems(
                                    context,
                                    playlist,
                                    allItems,
                                  ),
                              onReorderEntries: (entryIds) => ref
                                  .read(playlistsControllerProvider.notifier)
                                  .reorderCatalogPlaylist(
                                    playlist.id,
                                    entryIds,
                                  ),
                            );
                          },
                          loading: () => const _PanelLoading(
                            key: ValueKey('playlist-load'),
                          ),
                          error: (error, _) => _PanelError(
                            error: error,
                            onBack: _goRoot,
                            title: playlist.isFavorites
                                ? strings.favorites
                                : playlist.name,
                          ),
                        );
                      },
                      loading: () =>
                          const _PanelLoading(key: ValueKey('playlist-load')),
                      error: (error, _) => _PanelError(
                        error: error,
                        onBack: _goRoot,
                        title: playlist.isFavorites
                            ? strings.favorites
                            : playlist.name,
                      ),
                    );
              },
              loading: () =>
                  const _PanelLoading(key: ValueKey('playlists-load')),
              error: (error, _) => _PanelError(
                error: error,
                onBack: _goRoot,
                title: strings.playlist,
              ),
            ),
          },
        ),
      ),
    );
  }

  void _openDownloads() {
    _selectedTrackIds.clear();
    _closePlaylistSearch();
    _filterController.clear();
    setState(() {
      _routeDirection = 1;
      _route = const _LibraryRoute.downloads();
    });
    widget.navigationController?._notifyRouteChanged(_route);
  }

  void _openLive() {
    if (!_supportsTikTokLive) {
      return;
    }
    _closePlaylistSearch();
    _filterController.clear();
    setState(() {
      _routeDirection = 1;
      _route = const _LibraryRoute.live();
    });
    widget.navigationController?._notifyRouteChanged(_route);
  }

  bool get _supportsTikTokLive =>
      AppPlatform.supportsTikTokLive ||
      AppPlatform.isMobileTargetPlatform(Theme.of(context).platform);

  void _openPlaylist(String playlistId) {
    _selectedTrackIds.clear();
    _closePlaylistSearch();
    _filterController.clear();
    setState(() {
      _routeDirection = 1;
      _route = _LibraryRoute.playlist(playlistId);
    });
    widget.navigationController?._notifyRouteChanged(_route);
  }

  void _goRoot() {
    _selectedTrackIds.clear();
    _closePlaylistSearch();
    _filterController.clear();
    setState(() {
      _artworkRotationSeed++;
      _routeDirection = -1;
      _route = const _LibraryRoute.root();
    });
    widget.navigationController?._notifyRouteChanged(_route);
  }

  void _backFromPlaylistDetail() {
    if (_playlistSearchVisible) {
      _closePlaylistSearch();
      return;
    }
    _goRoot();
  }

  bool get _canPop =>
      _playlistSearchVisible ||
      _selectedTrackIds.isNotEmpty ||
      _route.type != _LibraryRouteType.root;

  bool _popRoute() {
    if (_playlistSearchVisible) {
      _closePlaylistSearch();
      return true;
    }
    if (_selectedTrackIds.isNotEmpty) {
      _clearTrackSelection();
      return true;
    }
    if (!_canPop) {
      return false;
    }
    _goRoot();
    return true;
  }

  void _showPlaylistSearch() {
    if (!_playlistSearchVisible) {
      setState(() => _playlistSearchVisible = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _playlistSearchVisible) {
        _playlistSearchFocusNode.requestFocus();
      }
    });
  }

  void _closePlaylistSearch() {
    _playlistSearchFocusNode.unfocus();
    if (_filterController.text.isNotEmpty) {
      _filterController.clear();
    }
    if (_playlistSearchVisible && mounted) {
      setState(() => _playlistSearchVisible = false);
    }
  }

  void _clearOrClosePlaylistSearch() {
    if (_filterController.text.isNotEmpty) {
      _filterController.clear();
      _playlistSearchFocusNode.requestFocus();
      return;
    }
    _closePlaylistSearch();
  }

  void _playLocalPlaylist(Playlist playlist, List<LocalTrack> tracks) {
    if (tracks.isEmpty) return;
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playLocal(
            tracks.first,
            queue: tracks,
            queueSourceId: PlayerController.playlistQueueSourceId(playlist.id),
          ),
    );
    widget.onOpenPlayer();
  }

  void _playCatalogPlaylist(
    Playlist playlist,
    List<_CatalogDisplayItem> items,
  ) {
    final queue = items
        .map((item) => item.playback)
        .whereType<CatalogPlaybackItem>()
        .toList(growable: false);
    if (queue.isEmpty) return;
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playCatalogPlaylist(
            queue.first,
            queue: queue,
            playlistId: playlist.id,
          ),
    );
    widget.onOpenPlayer();
  }

  void _selectTrack(String trackId) {
    if (trackId.trim().isEmpty || _selectedTrackIds.contains(trackId)) {
      return;
    }
    setState(() => _selectedTrackIds.add(trackId));
  }

  void _toggleTrackSelection(String trackId) {
    setState(() {
      if (!_selectedTrackIds.remove(trackId)) {
        _selectedTrackIds.add(trackId);
      }
    });
  }

  void _clearTrackSelection() {
    if (_selectedTrackIds.isEmpty) {
      return;
    }
    setState(_selectedTrackIds.clear);
  }

  List<LocalTrack> _selectedTracks(Iterable<LocalTrack> tracks) {
    return tracks
        .where((track) => _selectedTrackIds.contains(track.id))
        .toList(growable: false);
  }

  Future<void> _addSelectedTracksToPlaylist(
    BuildContext context, {
    required List<LocalTrack> allTracks,
    String? currentPlaylistId,
  }) async {
    if (_selectionActionInProgress) {
      return;
    }
    setState(() => _selectionActionInProgress = true);
    try {
      await _addSelectedTracksToPlaylistUnlocked(
        context,
        allTracks: allTracks,
        currentPlaylistId: currentPlaylistId,
      );
    } finally {
      if (mounted) {
        setState(() => _selectionActionInProgress = false);
      }
    }
  }

  Future<void> _addSelectedTracksToPlaylistUnlocked(
    BuildContext context, {
    required List<LocalTrack> allTracks,
    String? currentPlaylistId,
  }) async {
    final selectedTracks = _selectedTracks(allTracks);
    if (selectedTracks.isEmpty) {
      _clearTrackSelection();
      return;
    }

    final playlists = (await ref.read(playlistsControllerProvider.future))
        .where(
          (playlist) =>
              !playlist.isFavorites && playlist.id != currentPlaylistId,
        )
        .toList(growable: false);
    final catalogPlaylists = await ref.read(catalogPlaylistsProvider.future);
    if (!mounted) {
      return;
    }
    if (playlists.isEmpty) {
      ScaffoldMessenger.of(this.context).showSnackBar(
        SnackBar(
          content: Text(ref.read(appStringsProvider).createPlaylistFirst),
        ),
      );
      return;
    }

    final playlistId = await showAppDialog<String>(
      context: this.context,
      builder: (_) => PlaylistPickerDialog(
        title: ref.read(appStringsProvider).choosePlaylist,
        playlists: playlists,
        tracks: allTracks,
        catalogPlaylists: catalogPlaylists,
      ),
    );
    if (playlistId == null || !mounted) {
      return;
    }

    final added = await ref
        .read(playlistsControllerProvider.notifier)
        .addTracksToPlaylist(
          playlistId,
          selectedTracks.map((track) => track.id),
        );
    if (!mounted) {
      return;
    }
    _clearTrackSelection();
    final strings = ref.read(appStringsProvider);
    ScaffoldMessenger.of(this.context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            added == 0
                ? strings.songsAlreadyInPlaylist
                : strings.songsAddedToPlaylist(added),
          ),
        ),
      );
  }

  Future<void> _removeSelectedTracksFromPlaylist(
    BuildContext context,
    Playlist playlist,
    List<LocalTrack> playlistTracks,
  ) async {
    if (_selectionActionInProgress) {
      return;
    }
    setState(() => _selectionActionInProgress = true);
    try {
      await _removeSelectedTracksFromPlaylistUnlocked(
        context,
        playlist,
        playlistTracks,
      );
    } finally {
      if (mounted) {
        setState(() => _selectionActionInProgress = false);
      }
    }
  }

  Future<void> _removeSelectedTracksFromPlaylistUnlocked(
    BuildContext context,
    Playlist playlist,
    List<LocalTrack> playlistTracks,
  ) async {
    final selectedTracks = _selectedTracks(playlistTracks);
    if (selectedTracks.isEmpty) {
      _clearTrackSelection();
      return;
    }

    final strings = ref.read(appStringsProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: Text(
          playlist.isFavorites
              ? strings.removeFromFavorites
              : strings.removeFromPlaylist,
        ),
        content: Text(
          strings.removeSelectedSongs(
            selectedTracks.length,
            favorites: playlist.isFavorites,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.playlist_remove_rounded),
            label: Text(
              playlist.isFavorites
                  ? strings.removeFromFavorites
                  : strings.removeFromPlaylist,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final removed = await ref
        .read(playlistsControllerProvider.notifier)
        .removeTracksFromPlaylist(
          playlist.id,
          selectedTracks.map((track) => track.id),
        );
    if (!mounted) {
      return;
    }
    _clearTrackSelection();
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          strings.songsRemovedFromPlaylist(
            removed,
            favorites: playlist.isFavorites,
          ),
        ),
      ),
    );
  }

  Future<void> _deleteSelectedLibraryTracks(
    BuildContext context,
    List<LocalTrack> allTracks,
  ) async {
    if (_selectionActionInProgress) {
      return;
    }
    setState(() => _selectionActionInProgress = true);
    try {
      await _deleteSelectedLibraryTracksUnlocked(context, allTracks);
    } finally {
      if (mounted) {
        setState(() => _selectionActionInProgress = false);
      }
    }
  }

  Future<void> _deleteSelectedLibraryTracksUnlocked(
    BuildContext context,
    List<LocalTrack> allTracks,
  ) async {
    final selectedTracks = _selectedTracks(allTracks);
    if (selectedTracks.isEmpty) {
      _clearTrackSelection();
      return;
    }

    final strings = ref.read(appStringsProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: Text(strings.deleteSelectedSongs),
        content: Text(strings.confirmDeleteSongs(selectedTracks.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text(strings.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final deleted = await _deleteLibraryTracks(ref, selectedTracks);
    if (!mounted) {
      return;
    }
    _clearTrackSelection();
    ScaffoldMessenger.of(
      this.context,
    ).showSnackBar(SnackBar(content: Text(strings.songsDeleted(deleted))));
  }

  List<LocalTrack> _filteredTracks(List<LocalTrack> tracks) {
    final query = _filter.trim().toLowerCase();
    if (query.isEmpty) {
      return tracks;
    }
    return tracks
        .where((track) {
          return track.title.toLowerCase().contains(query) ||
              track.artist.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  List<_CatalogDisplayItem> _selectedCatalogItems(
    List<_CatalogDisplayItem> items,
  ) => items
      .where((item) => _selectedTrackIds.contains(item.entry.id))
      .toList(growable: false);

  Future<void> _runCatalogSelectionAction(
    Future<void> Function() action,
  ) async {
    if (_selectionActionInProgress) return;
    setState(() => _selectionActionInProgress = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _selectionActionInProgress = false);
    }
  }

  Future<void> _addSelectedCatalogItems(
    BuildContext context,
    Playlist playlist,
    List<_CatalogDisplayItem> items,
  ) => _runCatalogSelectionAction(() async {
    final selected = _selectedCatalogItems(items);
    final destination = await _pickDestinationPlaylist(
      context,
      ref,
      excludePlaylistId: playlist.id,
    );
    if (destination == null || !mounted) return;
    final controller = ref.read(playlistsControllerProvider.notifier);
    var added = await controller.addTracksToPlaylist(
      destination,
      selected.map((item) => item.localTrack?.id).whereType<String>(),
    );
    added += await controller.addRemoteTracksToPlaylist(
      destination,
      selected
          .where((item) => item.localTrack == null)
          .map((item) => item.playback?.remoteTrack)
          .whereType<TrackInfo>(),
    );
    if (!mounted) return;
    _clearTrackSelection();
    final strings = ref.read(appStringsProvider);
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          added == 0
              ? strings.songsAlreadyInPlaylist
              : strings.songsAddedToPlaylist(added),
        ),
      ),
    );
  });

  Future<void> _downloadSelectedCatalogItems(
    BuildContext context,
    List<_CatalogDisplayItem> items,
  ) => _runCatalogSelectionAction(() async {
    final selected = _selectedCatalogItems(items);
    // The shared queue checks local file availability, in-flight tasks and
    // video identity, so existing downloads and repeated occurrences are safe.
    final tracks = selected
        .map(
          (item) =>
              item.playback?.remoteTrack ??
              (item.localTrack == null
                  ? null
                  : _remoteTrackInfoForLocal(item.localTrack!)),
        )
        .whereType<TrackInfo>();
    final queued = await ref
        .read(downloadControllerProvider.notifier)
        .downloadTracks(tracks);
    if (!mounted) return;
    _clearTrackSelection();
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          ref.read(appStringsProvider).songsQueuedForDownload(queued),
        ),
      ),
    );
  });

  Future<void> _removeSelectedCatalogItems(
    BuildContext context,
    Playlist playlist,
    List<_CatalogDisplayItem> items,
  ) => _runCatalogSelectionAction(() async {
    final selected = _selectedCatalogItems(items);
    if (selected.isEmpty) return;
    final strings = ref.read(appStringsProvider);
    final label = playlist.isFavorites
        ? strings.removeFromFavorites
        : strings.removeFromPlaylist;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppAlertDialog(
        title: Text(label),
        content: Text(
          strings.removeSelectedSongs(
            selected.length,
            favorites: playlist.isFavorites,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton.icon(
            key: const ValueKey('library-selection-confirm-remove'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.playlist_remove_rounded),
            label: Text(label),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final removed = await ref
        .read(playlistsControllerProvider.notifier)
        .removeCatalogEntries(
          playlist.id,
          selected.map((item) => item.entry.id),
        );
    if (!mounted) return;
    _clearTrackSelection();
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          strings.songsRemovedFromPlaylist(
            removed,
            favorites: playlist.isFavorites,
          ),
        ),
      ),
    );
  });

  List<_CatalogDisplayItem> _filteredCatalogItems(
    List<_CatalogDisplayItem> items,
  ) {
    final query = _filter.trim().toLowerCase();
    if (query.isEmpty) {
      return items;
    }
    return items
        .where(
          (item) =>
              item.title.toLowerCase().contains(query) ||
              item.artist.toLowerCase().contains(query) ||
              (item.album?.toLowerCase().contains(query) ?? false),
        )
        .toList(growable: false);
  }

  Future<void> _reorderDownloadedTracks(List<String> orderedIds) async {
    final database = ref.read(databaseServiceProvider);
    await database.reorderLocalTracks(orderedIds);
    ref.invalidate(libraryTracksProvider);
    final orderedTracks = await database.getLocalTracks();
    await ref
        .read(playerControllerProvider.notifier)
        .syncLocalQueueSource(
          PlayerController.downloadedLibraryQueueSourceId,
          orderedTracks,
        );
  }

  Future<void> _showCreateDialog(BuildContext context) async {
    final strings = ref.read(appStringsProvider);
    final rawName = await showAppDialog<String>(
      context: context,
      builder: (_) => CreatePlaylistDialog(strings: strings),
    );
    final name = rawName?.trim();
    if (!mounted || name == null || name.isEmpty) {
      return;
    }
    await ref.read(playlistsControllerProvider.notifier).create(name);
  }

  void _openSubscribedArtist(RemoteSubscribedArtist artist) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArtistProfilePage(
          artistBrowseId: artist.browseId,
          artistName: artist.name,
          artistThumbnailUrl: artist.thumbnailUrl,
          onOpenPlayer: widget.onOpenPlayer,
        ),
      ),
    );
  }
}


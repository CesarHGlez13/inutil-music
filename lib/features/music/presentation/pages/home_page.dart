import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/firebase/firebase_auth_service.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/firebase/inutil_promo_popup_service.dart';
import '../../../../core/firebase/inutil_wrapped_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../core/widgets/horizontal_shelf_scroll_behavior.dart';
import '../../../../core/widgets/marquee_text.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../platform_channels/android_app_activation_channel.dart';
import '../../../../platform_channels/android_external_audio_channel.dart';
import '../../../../services/media_vault/inutix_media_vault_client.dart';
import '../../../../services/recommendations/personalized_releases_service.dart';
import '../../../../services/recommendations/recommendation_feed_models.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../../../../services/sharing/incoming_csv_file_service.dart';
import '../../../../services/sharing/youtube_music_link.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../data/datasources/remote_music_datasource.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/track_info.dart';
import '../../domain/usecases/get_track_info.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/listening_room_providers.dart';
import '../providers/music_providers.dart';
import '../providers/local_track_index_provider.dart';
import '../providers/personalized_releases_provider.dart';
import '../providers/smart_cache_provider.dart';
import '../providers/taste_profile_provider.dart';
import '../providers/track_selection_controller.dart';
import '../providers/video_preview_provider.dart';
import '../widgets/algorithm_control_settings.dart';
import '../widgets/animated_voice_search_button.dart';
import '../widgets/echo_memory_sheet.dart';
import '../widgets/experience_personalizing_screen.dart';
import '../widgets/hum_search_sheet.dart';
import '../widgets/taste_onboarding_sheet.dart';
import '../widgets/inutil_account_dialog.dart';
import '../widgets/inutil_spotify_import_dialog.dart';
import '../widgets/desktop_now_playing_rail.dart';
import '../widgets/inutil_connect_sheet.dart';
import '../widgets/inutil_support_popup.dart';
import '../widgets/inutil_wrapped_dialog.dart';
import '../widgets/listening_room_sheet.dart';
import '../widgets/time_machine_sheet.dart';
import '../providers/youtube_music_auth_controller.dart';
import '../providers/player/related_radio_queue_extender.dart';
import '../widgets/inutil_logo.dart';
import '../widgets/favorite_star_badge.dart';
import '../widgets/home_living_mixes_shelf.dart';
import '../widgets/home_loading_content.dart';
import '../widgets/home_mini_canvas_shelf.dart';
import '../widgets/inutil_onboarding_tour.dart';
import '../widgets/inutix_live_guide.dart';
import '../widgets/library_panel.dart';
import '../widgets/library_csv_import_dialog.dart';
import '../widgets/local_music_panel.dart';
import '../widgets/lyrics_page_route.dart';
import '../widgets/mini_player.dart';
import '../widgets/playback_gradient_background.dart';
import '../widgets/playback_page_transition.dart';
import '../widgets/player_panel.dart';
import '../widgets/playlist_actions.dart';
import '../widgets/scrolled_under_tab_frame.dart';
import '../widgets/settings_panel.dart';
import '../widgets/source_image.dart';
import '../widgets/surface_detail_app_bar.dart';
import 'artist_profile_page.dart';
import 'remote_collection_detail_page.dart';
import 'search_view.dart';

double _shellSystemBottomInset(BuildContext context) {
  // Chrome exits behind the keyboard. Retain its system inset so reopening
  // cannot animate the navigation padding after the short keyboard fade ends.
  return math.max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.paddingOf(context).bottom,
  );
}

/// The shell supplies a fallback status-bar style for browsing pages without
/// an AppBar. A player foreground uses the same region so its transparent bar
/// wins over any browsing AppBar retained beneath its entrance animation.
class _MobilePlaybackSystemBars extends StatelessWidget {
  const _MobilePlaybackSystemBars({
    required this.playerVisible,
    required this.child,
    this.regionKey,
  });

  final bool playerVisible;
  final Widget child;
  final Key? regionKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!AppPlatform.isMobileTargetPlatform(theme.platform)) return child;
    final lightIcons = playerVisible || theme.brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      key: regionKey,
      value: SystemUiOverlayStyle(
        statusBarColor: playerVisible
            ? Colors.transparent
            : theme.scaffoldBackgroundColor,
        statusBarIconBrightness: lightIcons
            ? Brightness.light
            : Brightness.dark,
        statusBarBrightness: lightIcons ? Brightness.dark : Brightness.light,
        systemStatusBarContrastEnforced: !playerVisible,
      ),
      child: child,
    );
  }
}

bool _supportsNavigationHover(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux => true,
      _ => false,
    };

enum HomeInitialDestination { home, player }

final androidExternalAudioRequestsProvider =
    Provider<Stream<ExternalAudioRequest>?>((ref) {
      if (!AppPlatform.isAndroid) {
        return null;
      }
      return androidExternalAudioChannel.requests;
    });

final androidAppActivationsProvider =
    Provider<Stream<AndroidAppActivationEvent>?>((ref) {
      if (!AppPlatform.isAndroid) {
        return null;
      }
      return androidAppActivationChannel.activations;
    });

class HomePage extends ConsumerStatefulWidget {
  const HomePage({
    super.key,
    this.initialDestination = HomeInitialDestination.home,
    this.checkForUpdatesOnStartup = false,
    this.enableFirstRunExperience = false,
  });

  final HomeInitialDestination initialDestination;
  final bool checkForUpdatesOnStartup;
  final bool enableFirstRunExperience;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with WidgetsBindingObserver {
  static const _liquidGlassKeyboardSettleDelay = Duration(milliseconds: 50);
  bool _appForeground = true;
  bool _activityUpdateScheduled = false;
  bool _rootRouteVisible = true;
  bool _firstRunExperienceInFlight = false;
  bool _firstRunExperienceSettled = false;
  static const _maxViewHistory = 2;
  static const _shellTransitionDuration = Duration(milliseconds: 320);
  static const _playerTransitionDuration = Duration(milliseconds: 320);
  static const _playerReverseTransitionDuration = Duration(milliseconds: 320);
  static const _bottomNavigationHideTravel = 24.0;
  static const _bottomNavigationShowTravel = 12.0;

  late int _selectedIndex;
  Timer? _promoPopupTimer;
  int _profileTabRequestId = 0;
  final List<int> _viewHistory = [];
  final LibraryNavigationController _libraryNavigationController =
      LibraryNavigationController();
  final LocalMusicNavigationController _localMusicNavigationController =
      LocalMusicNavigationController();
  final SettingsNavigationController _settingsNavigationController =
      SettingsNavigationController();
  final FocusNode _desktopPlaybackShortcutFocus = FocusNode(
    debugLabel: 'Desktop playback shortcut',
  );
  // The floating Liquid Glass sheets never overlap once laid out. Sharing
  // their backdrop input lets the engine blur the moving tab only once while
  // every sheet keeps its own wash, refraction rim and painted optics.
  final BackdropKey _liquidGlassChromeBackdropKey = BackdropKey();
  // The mini player crosses the navigation chrome while expanding/collapsing.
  // Keep it out of the sibling group during that transient overlap.
  final BackdropKey _liquidGlassMiniPlayerBackdropKey = BackdropKey();
  final ValueNotifier<bool> _liquidGlassChromeMoving = ValueNotifier(false);
  final GlassScrollMotionNotifier _liquidGlassBrowsingMotion =
      GlassScrollMotionNotifier();
  bool _liquidGlassGeometryMoving = false;
  Timer? _liquidGlassChromeSettleTimer;
  Timer? _playerTransitionSettleTimer;
  bool _playerTransitionActive = false;
  int _rootBackCount = 0;
  DateTime? _lastRootBackAt;
  StreamSubscription<ExternalAudioRequest>? _externalAudioSubscription;
  StreamSubscription<AndroidAppActivationEvent>? _appActivationSubscription;
  ProviderSubscription<AsyncValue<InutilTrackLink>>?
  _incomingTrackLinkSubscription;
  ProviderSubscription<AsyncValue<YouTubeMusicLink>>?
  _incomingYouTubeMusicLinkSubscription;
  ProviderSubscription<AsyncValue<String>>?
  _incomingListeningRoomLinkSubscription;
  ProviderSubscription<AsyncValue<IncomingCsvFile>>?
  _incomingCsvFileSubscription;
  Future<void> _externalAudioWork = Future<void>.value();
  Future<void> _incomingTrackLinkWork = Future<void>.value();
  Future<void> _incomingYouTubeMusicLinkWork = Future<void>.value();
  Future<void> _incomingCsvFileWork = Future<void>.value();
  final Map<String, String> _pendingIncomingCsvSources = {};
  final Set<String> _startedExternalAudioRequests = <String>{};
  final Set<String> _reportedIncompleteExternalFolders = <String>{};
  int _latestAppEntryGeneration = 0;
  LocalHistoryEntry? _playerHistoryEntry;
  bool _playerHistoryRegistrationScheduled = false;
  bool _ignorePlayerHistoryRemoval = false;
  bool _bottomNavigationRevealed = true;
  double _bottomNavigationScrollTravel = 0;
  int _bottomNavigationScrollDirection = 0;
  bool _bottomNavigationUserScrollActive = false;
  bool _bottomNavigationIgnoringOverscroll = false;
  bool _desktopNowPlayingRailOpen = !AppPlatform.isFlutterTest;
  FlutterView? _view;
  bool _keyboardVisible = false;
  double? _lastKeyboardInsetBottom;
  final ValueNotifier<bool> _keyboardGlassEffectsEnabled = ValueNotifier(true);
  Timer? _keyboardGlassSettleTimer;
  _PersistentCurrentViews? _retainedCurrentViews;

  Widget _retainCurrentViews(_PersistentCurrentViews next) {
    final previous = _retainedCurrentViews;
    if (previous != null && previous.configuration == next.configuration) {
      return previous;
    }
    return _retainedCurrentViews = next;
  }

  @override
  void initState() {
    super.initState();
    _liquidGlassBrowsingMotion.addListener(_updateLiquidGlassBackdropMotion);
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _selectedIndex = switch (widget.initialDestination) {
      HomeInitialDestination.home => _homeIndex,
      HomeInitialDestination.player => _playerIndex,
    };
    InutixLiveGuideController.instance.attachHost(
      onSelectSection: _navigateForGuide,
      readCurrentSection: () => _guideSectionForIndex(_selectedIndex),
      onScrollHomeToTop: () {
        final ctx = InutixGuideAnchors.timeMachineChip.currentContext;
        if (ctx != null) {
          unawaited(
            Scrollable.ensureVisible(
              ctx,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              alignment: 0.1,
            ),
          );
        }
      },
    );
    InutixLiveGuideController.instance.setTourTransitionObserver((busy) {
      if (mounted) {
        ref.read(wifiExperiencePreloaderProvider).setUiInteractionBusy(busy);
      }
    });
    unawaited(
      Future.wait([
        ref.read(downloaderWarmupProvider.future),
        ref.read(settingsControllerProvider.future),
      ]).catchError((_) => <Object?>[]),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _ensurePlayerHistoryEntry();
        if (!AppPlatform.isFlutterTest) {
          // Eagerly hydrate disk-only visual cache indexes (SQLite + tiny JSON
          // maps, 0 network bytes) right after Frame 1 so the very first track
          // hits local Canvas / animated artwork synchronously on Frame 0 while
          // audio retains 100% network priority.
          ref.read(inutixSmartCacheProvider);
          ref.read(appleAnimatedArtworkResolverProvider);
          ref.read(videoPreviewResolverProvider);
        }
        unawaited(_reconcileLocalLibrary());
        if (widget.checkForUpdatesOnStartup) {
          unawaited(_checkForAppUpdateAtStartup());
        }
        if (widget.enableFirstRunExperience) {
          _maybeResumeFirstRunExperience();
        }
      }
    });
    _externalAudioSubscription = ref
        .read(androidExternalAudioRequestsProvider)
        ?.listen(
          _queueExternalAudioRequest,
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('External audio channel failed: $error');
            debugPrintStack(stackTrace: stackTrace);
          },
        );
    _appActivationSubscription = ref
        .read(androidAppActivationsProvider)
        ?.listen(
          _handleAndroidAppActivation,
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('Android app activation channel failed: $error');
            debugPrintStack(stackTrace: stackTrace);
          },
        );
    _incomingTrackLinkSubscription = ref
        .listenManual<AsyncValue<InutilTrackLink>>(
          incomingTrackLinkProvider,
          (_, next) => next.whenData(_queueIncomingTrackLink),
          fireImmediately: true,
        );
    _incomingYouTubeMusicLinkSubscription = ref
        .listenManual<AsyncValue<YouTubeMusicLink>>(
          incomingYouTubeMusicLinkProvider,
          (_, next) => next.whenData(_queueIncomingYouTubeMusicLink),
          fireImmediately: true,
        );
    _incomingListeningRoomLinkSubscription = ref
        .listenManual<AsyncValue<String>>(
          incomingListeningRoomLinkProvider,
          (_, next) => next.whenData(_handleIncomingListeningRoomCode),
          fireImmediately: true,
        );
    _incomingCsvFileSubscription = ref
        .listenManual<AsyncValue<IncomingCsvFile>>(incomingCsvFileProvider, (
          _,
          next,
        ) {
          if (next is AsyncData<IncomingCsvFile>) {
            _queueIncomingCsvFile(next.value);
          } else if (next is AsyncError<IncomingCsvFile>) {
            _showIncomingCsvError(next.error);
          }
        }, fireImmediately: true);
  }

  void _queueIncomingCsvFile(IncomingCsvFile file) {
    final service = ref.read(incomingCsvFileServiceProvider);
    final pendingPath = _pendingIncomingCsvSources[file.source];
    if (pendingPath != null) {
      if (pendingPath != file.path) {
        unawaited(
          service.release(file).catchError((Object error) {
            debugPrint('Could not release duplicate CSV: $error');
          }),
        );
      }
      return;
    }
    _pendingIncomingCsvSources[file.source] = file.path;
    _incomingCsvFileWork = _incomingCsvFileWork.then((_) async {
      try {
        // Cold-start activations can arrive before the shell's first build.
        if (!mounted) return;
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        await showLibraryCsvImportFlow(
          context: context,
          ref: ref,
          path: file.path,
          fileName: file.name,
        );
      } catch (error) {
        _showIncomingCsvError(error);
      } finally {
        _pendingIncomingCsvSources.remove(file.source);
        try {
          await service.release(file);
        } catch (error) {
          debugPrint('Could not release imported CSV copy: $error');
        }
      }
    });
  }

  void _showIncomingCsvError(Object error) {
    debugPrint('Could not open incoming CSV: $error');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final strings = ref.read(appStringsProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${strings.csvImportFailed} ${readableCsvError(error)}',
            ),
          ),
        );
    });
  }

  void _handleIncomingListeningRoomCode(String roomCode) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ListeningRoomSheet.show(
          context,
          initialRoomCode: roomCode,
          autoJoin: true,
        ),
      );
    });
  }

  void _queueIncomingTrackLink(InutilTrackLink link) {
    _incomingTrackLinkWork = _incomingTrackLinkWork
        .then((_) => _handleIncomingTrackLink(link))
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('Could not open shared Inutil track: $error');
          debugPrintStack(stackTrace: stackTrace);
        });
  }

  Future<void> _handleIncomingTrackLink(InutilTrackLink link) async {
    if (!mounted) {
      return;
    }
    _openPlayerFromExternalEntry();

    final watchUrl = link.youtubeUri.toString();
    final strings = ref.read(appStringsProvider);
    final fallbackTrack = TrackInfo(
      id: link.videoId,
      title: strings.sharedSong,
      artist: 'YouTube',
      url: watchUrl,
      thumbnailUrl: youtubeThumbnailSourceForVideoId(link.videoId),
    );
    final search = ref.read(youtubeMusicSearchProvider);
    final getTrackInfo = ref.read(getTrackInfoProvider);

    if (!mounted) {
      return;
    }
    await ref.read(playerControllerProvider.future);
    if (!mounted) {
      return;
    }
    final controller = ref.read(playerControllerProvider.notifier);
    final playback = controller.playRemote(
      fallbackTrack,
      queueSourceId: 'shared-link:${link.videoId}',
    );
    unawaited(
      _enrichIncomingTrackMetadata(
        link: link,
        watchUrl: watchUrl,
        search: search,
        getTrackInfo: getTrackInfo,
        playback: playback,
      ),
    );
    await playback;
    if (mounted && link.startSeconds != null && link.startSeconds! > 0) {
      await controller.seek(Duration(seconds: link.startSeconds!));
    }
  }

  Future<void> _enrichIncomingTrackMetadata({
    required InutilTrackLink link,
    required String watchUrl,
    required YouTubeMusicSearch search,
    required GetTrackInfo getTrackInfo,
    required Future<void> playback,
  }) async {
    TrackInfo? resolved;
    if (search case final YouTubeMusicTrackLookup lookup) {
      try {
        final song = await lookup.getSong(link.videoId);
        if (song != null) {
          resolved = trackInfoFromInnerTubeSong(song);
        }
      } catch (error) {
        debugPrint('Shared track InnerTube player lookup failed: $error');
      }
    }

    if (resolved == null && search is YouTubeMusicRelated) {
      try {
        final page = await (search as YouTubeMusicRelated).getNext(
          link.videoId,
          limit: 8,
        );
        for (final song in page.songs) {
          if (song.videoId == link.videoId) {
            resolved = trackInfoFromInnerTubeSong(song);
            break;
          }
        }
      } catch (error) {
        debugPrint('Shared track InnerTube watch-next lookup failed: $error');
      }
    }

    // The playback lookup can fill the same canonical fields when watch-next
    // omits them. Run it only after the audio load settles so metadata work
    // does not compete with active InnerTube stream resolution.
    if (resolved == null) {
      try {
        await playback;
      } catch (_) {
        // Metadata remains useful even when playback itself failed.
      }
      if (!mounted) {
        return;
      }
      final controller = ref.read(playerControllerProvider.notifier);
      if (controller.currentRemoteTrackFor(watchUrl) == null) {
        return;
      }
      try {
        resolved = await getTrackInfo(
          watchUrl,
        ).timeout(const Duration(seconds: 20));
      } catch (error) {
        debugPrint('Shared track extractor metadata lookup failed: $error');
      }
    }

    if (!mounted || resolved == null) {
      return;
    }
    ref
        .read(playerControllerProvider.notifier)
        .enrichCurrentRemoteTrackMetadata(
          resolved.copyWith(id: link.videoId, url: watchUrl),
        );
  }

  void _queueIncomingYouTubeMusicLink(YouTubeMusicLink link) {
    _incomingYouTubeMusicLinkWork = _incomingYouTubeMusicLinkWork
        .then((_) => _handleIncomingYouTubeMusicLink(link))
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('Could not open YouTube Music link: $error');
          debugPrintStack(stackTrace: stackTrace);
        });
  }

  Future<void> _handleIncomingYouTubeMusicLink(YouTubeMusicLink link) async {
    if (!mounted) return;
    if (link.isTrack && link.videoId != null) {
      await _handleIncomingTrackLink(InutilTrackLink(videoId: link.videoId!));
      return;
    }
    final collectionId = link.collectionId;
    if (collectionId == null || collectionId.isEmpty) return;
    final strings = ref.read(appStringsProvider);
    final isAlbum = link.kind == YouTubeMusicLinkKind.album;
    final isPlaylist = link.kind == YouTubeMusicLinkKind.playlist;
    final title = switch (link.kind) {
      YouTubeMusicLinkKind.album => strings.album,
      YouTubeMusicLinkKind.mix => strings.mix,
      _ => strings.playlist,
    };
    final tracksProvider = isAlbum
        ? homeAlbumTracksProvider(collectionId)
        : isPlaylist
        ? incomingYouTubeMusicPlaylistTracksProvider(collectionId)
        : homeCollectionTracksProvider(collectionId);
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => RemoteCollectionDetailPage(
            title: title,
            subtitle: strings.youtubeMusic,
            artworkSource: null,
            metadata: const [],
            queueSourceId: 'incoming-youtube:${link.kind.name}:$collectionId',
            tracksProvider: tracksProvider,
            preferCollectionArtworkForTracks: isAlbum,
            detailsProvider: isAlbum
                ? null
                : isPlaylist
                ? incomingYouTubeMusicPlaylistDetailProvider(collectionId)
                : homeCollectionDetailProvider(collectionId),
            emptyMessage: strings.homeCollectionEmpty,
            errorMessage: strings.homeCollectionLoadError,
            onOpenPlayer: _openPlayer,
            onAddToPlaylist: _addRemoteTracksToPlaylist,
          ),
        ),
      ),
    );
  }

  Future<void> _checkForAppUpdateAtStartup() async {
    // Inutix Music uses independent release channels.
    return;
  }

  Future<void> _addRemoteTracksToPlaylist(
    BuildContext context,
    List<TrackInfo> tracks, {
    String? initialPlaylistName,
  }) async {
    await addCollectionToPlaylist(
      context,
      ref,
      tracks,
      initialPlaylistName: initialPlaylistName,
    );
  }

  void _queueExternalAudioRequest(ExternalAudioRequest request) {
    _externalAudioWork = _externalAudioWork
        .then((_) => _handleExternalAudioRequest(request))
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('Could not open external audio: $error');
          debugPrintStack(stackTrace: stackTrace);
        });
  }

  void _handleAndroidAppActivation(AndroidAppActivationEvent event) {
    if (!mounted) {
      return;
    }
    if (event.entryGeneration < _latestAppEntryGeneration) {
      return;
    }
    _latestAppEntryGeneration = event.entryGeneration;
    switch (event.activation) {
      case AndroidAppActivation.home:
        _openHomeFromExternalEntry();
        break;
      case AndroidAppActivation.player:
        _openPlayerFromExternalEntry();
        break;
    }
  }

  Future<void> _handleExternalAudioRequest(ExternalAudioRequest request) async {
    if (!mounted) {
      return;
    }
    final isLatestAppEntry =
        request.entryGeneration >= _latestAppEntryGeneration;
    if (request.entryGeneration > _latestAppEntryGeneration) {
      _latestAppEntryGeneration = request.entryGeneration;
    }
    final strings = ref.read(appStringsProvider);
    final tracks = request.toLocalTracks(unknownArtist: strings.unknownArtist);
    final player = ref.read(playerControllerProvider.notifier);

    if (_startedExternalAudioRequests.add(request.requestId)) {
      if (request.openPlayer && isLatestAppEntry) {
        _openPlayerFromExternalEntry();
      }
      await ref.read(playerControllerProvider.future);
      await player.playLocal(
        tracks[request.selectedIndex],
        queue: tracks,
        useNativeQueue: true,
        queueSourceId: request.queueSourceId,
      );
    } else if (player.isLocalQueueSourceActive(request.queueSourceId)) {
      await player.syncLocalQueueSource(request.queueSourceId, tracks);
    }

    if (!mounted ||
        request.permissionPending ||
        request.folderQueueComplete ||
        !_reportedIncompleteExternalFolders.add(request.requestId)) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(strings.externalAudioFolderUnavailable)),
      );
  }

  Future<void> _reconcileLocalLibrary() async {
    try {
      await ref.read(localLibraryReconciliationProvider.future);
    } catch (error, stackTrace) {
      // A background catalog cleanup must never prevent the app from opening.
      debugPrint('Local library reconciliation failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  bool get _usesMobileNavigation =>
      AppPlatform.isMobileTargetPlatform(defaultTargetPlatform);

  int get _homeIndex => 0;
  int get _searchIndex => 1;
  int get _localIndex => 2;
  int get _playerIndex => _usesMobileNavigation ? 5 : 3;
  int get _libraryIndex => _usesMobileNavigation ? 3 : 4;
  int get _settingsIndex => _usesMobileNavigation ? 4 : 5;

  bool get _isPlayerSelected => _selectedIndex == _playerIndex;

  void _selectIndex(int index) {
    _setSelectedIndex(index);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
    final keyboardInsetBottom = _view!.viewInsets.bottom;
    if (_lastKeyboardInsetBottom == null) {
      _lastKeyboardInsetBottom = keyboardInsetBottom;
      _keyboardVisible = keyboardInsetBottom > 0;
    } else {
      _handleKeyboardInsetChange(keyboardInsetBottom);
    }
    _resetChromeForViewportChange();
  }

  @override
  void didChangeMetrics() {
    final keyboardInsetBottom = _view?.viewInsets.bottom;
    if (keyboardInsetBottom == null) return;
    _handleKeyboardInsetChange(keyboardInsetBottom);
  }

  void _handleKeyboardInsetChange(double keyboardInsetBottom) {
    if (!mounted) return;
    final keyboardVisible = keyboardInsetBottom > 0;
    final insetChanged = keyboardInsetBottom != _lastKeyboardInsetBottom;
    final visibilityChanged = keyboardVisible != _keyboardVisible;
    if (!insetChanged && !visibilityChanged) return;

    _lastKeyboardInsetBottom = keyboardInsetBottom;
    if (insetChanged) {
      _keyboardGlassSettleTimer?.cancel();
      _keyboardGlassSettleTimer = Timer(_liquidGlassKeyboardSettleDelay, () {
        _keyboardGlassSettleTimer = null;
        if (!mounted) return;
        _keyboardGlassEffectsEnabled.value = true;
      });
    }

    // Notify only the glass surfaces. Pausing a filter does not change the
    // shell's layout or require rebuilding the retained tabs.
    if (insetChanged) _keyboardGlassEffectsEnabled.value = false;
    if (!visibilityChanged) return;
    // The Scaffold follows native IME insets for focused fields. The bottom
    // chrome stays mounted but does not paint while the keyboard is present.
    // Other glass surfaces resume after the inset settles; only a visibility
    // change needs to rebuild the retained shell.
    setState(() {
      _keyboardVisible = keyboardVisible;
      _resetChromeForViewportChange();
    });
  }

  void _resetChromeForViewportChange() {
    _resetBottomNavigationScrollIntent();
    _bottomNavigationUserScrollActive = false;
    _bottomNavigationIgnoringOverscroll = false;
    _liquidGlassChromeSettleTimer?.cancel();
    _liquidGlassChromeSettleTimer = null;
    _setLiquidGlassChromeMoving(false);
    if (_keyboardVisible) {
      // Restore expanded navigation after editing, including when the user
      // opened the keyboard from the compact search control.
      _bottomNavigationRevealed = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appForeground = state == AppLifecycleState.resumed;
    if (_appForeground) {
      unawaited(
        ref.read(youtubeMusicAuthControllerProvider.notifier).refreshProfile(),
      );
      unawaited(
        ref.read(inutixSmartCacheProvider).maybeRunBackgroundAutoPrefetch(),
      );
      _maybeResumeFirstRunExperience();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      ref.read(inutixSmartCacheProvider).cancelPendingPrefetch();
      unawaited(
        ref
            .read(playerControllerProvider.notifier)
            .persistPlaybackSessionNow(force: true),
      );
    }
    ref
        .read(homeFeedActivityProvider.notifier)
        .setVisible(
          _appForeground && _rootRouteVisible && _selectedIndex == _homeIndex,
        );
  }

  void _scheduleHomeFeedActivityUpdate() {
    _rootRouteVisible = ModalRoute.isCurrentOf(context) ?? true;
    if (_activityUpdateScheduled) return;
    _activityUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _activityUpdateScheduled = false;
      if (!mounted) return;
      ref
          .read(homeFeedActivityProvider.notifier)
          .setVisible(
            _appForeground && _rootRouteVisible && _selectedIndex == _homeIndex,
          );
      if (_appForeground && _rootRouteVisible) {
        _maybeResumeFirstRunExperience();
      }
    });
  }

  void _resetBottomNavigationScrollIntent() {
    _bottomNavigationScrollTravel = 0;
    _bottomNavigationScrollDirection = 0;
  }

  void _setLiquidGlassChromeMoving(bool moving) {
    _liquidGlassGeometryMoving = moving;
    _updateLiquidGlassBackdropMotion();
  }

  void _updateLiquidGlassBackdropMotion() {
    final moving =
        _liquidGlassGeometryMoving || _liquidGlassBrowsingMotion.value;
    if (_liquidGlassChromeMoving.value != moving) {
      _liquidGlassChromeMoving.value = moving;
    }
  }

  Duration _resolvedMotionDuration(Duration duration) =>
      AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : duration;

  void _beginLiquidGlassChromeMotion() {
    _liquidGlassChromeSettleTimer?.cancel();
    _liquidGlassChromeSettleTimer = null;
    _setLiquidGlassChromeMoving(true);
  }

  void _scheduleLiquidGlassChromeSettled(Duration transitionDuration) {
    _liquidGlassChromeSettleTimer?.cancel();
    _liquidGlassChromeSettleTimer = null;
    if (transitionDuration == Duration.zero) {
      _setLiquidGlassChromeMoving(false);
      return;
    }
    _liquidGlassChromeSettleTimer = Timer(transitionDuration, () {
      _liquidGlassChromeSettleTimer = null;
      if (mounted) {
        _setLiquidGlassChromeMoving(false);
      }
    });
  }

  void _beginPlayerTransition() {
    _playerTransitionSettleTimer?.cancel();
    _playerTransitionSettleTimer = null;
  }

  void _schedulePlayerTransitionSettled(Duration transitionDuration) {
    _playerTransitionSettleTimer?.cancel();
    _playerTransitionSettleTimer = null;
    if (transitionDuration == Duration.zero) {
      if (_playerTransitionActive && mounted) {
        setState(() => _playerTransitionActive = false);
      }
      return;
    }
    _playerTransitionSettleTimer = Timer(transitionDuration, () {
      _playerTransitionSettleTimer = null;
      if (mounted && _playerTransitionActive) {
        setState(() => _playerTransitionActive = false);
      }
    });
  }

  void _setBottomNavigationRevealed(bool revealed) {
    if (_bottomNavigationRevealed == revealed || !mounted) {
      return;
    }
    final transitionDuration = _resolvedMotionDuration(
      _shellTransitionDuration,
    );
    _beginLiquidGlassChromeMotion();
    setState(() => _bottomNavigationRevealed = revealed);
    _scheduleLiquidGlassChromeSettled(transitionDuration);
  }

  bool _handleBrowsingScroll(ScrollNotification notification) {
    // Scroll-driven chrome changes are part of the Liquid Glass interaction.
    // On mobile, every surface style (Solid Neutral, Translucent, and Liquid
    // Glass) shares the same floating dock collapse and centered mini-player
    // motion. Widget tests preserve legacy anchored behavior outside Liquid Glass.
    final configuredSurfaceMode = ref
        .read(settingsControllerProvider)
        .value
        ?.surfaceBackgroundMode;
    final surfaceMode =
        configuredSurfaceMode ?? AppColors.surfaceBackgroundModeFor(context);
    if (AppPlatform.isFlutterTest && !surfaceMode.isLiquidGlass) {
      return false;
    }
    final usesSideNavigation =
        MediaQuery.sizeOf(context).width >= 920 && !_usesMobileNavigation;
    if (_isPlayerSelected ||
        usesSideNavigation ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical ||
        _keyboardVisible) {
      return false;
    }

    _liquidGlassBrowsingMotion.handleNotification(notification);
    final metrics = notification.metrics;
    if (notification is ScrollStartNotification) {
      // Pointer-signal scrolling announces its UserScroll direction just
      // before a ScrollStart without dragDetails; retain that user intent.
      _bottomNavigationUserScrollActive =
          notification.dragDetails != null || _bottomNavigationUserScrollActive;
      _bottomNavigationIgnoringOverscroll = false;
      _resetBottomNavigationScrollIntent();
      if (_bottomNavigationUserScrollActive && metrics.extentBefore <= 1) {
        _setBottomNavigationRevealed(true);
      }
      return false;
    }
    if (notification is UserScrollNotification) {
      _bottomNavigationUserScrollActive =
          notification.direction != ScrollDirection.idle;
      if (!_bottomNavigationUserScrollActive) {
        _resetBottomNavigationScrollIntent();
      }
      if (_bottomNavigationUserScrollActive && metrics.extentBefore <= 1) {
        _setBottomNavigationRevealed(true);
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      _bottomNavigationUserScrollActive = false;
      _bottomNavigationIgnoringOverscroll = false;
      _resetBottomNavigationScrollIntent();
      return false;
    }
    if (metrics.maxScrollExtent <= 0) {
      _bottomNavigationUserScrollActive = false;
      _bottomNavigationIgnoringOverscroll = false;
      _resetBottomNavigationScrollIntent();
      _setBottomNavigationRevealed(true);
      return false;
    }
    if (notification is OverscrollNotification || metrics.outOfRange) {
      _bottomNavigationIgnoringOverscroll = true;
      _resetBottomNavigationScrollIntent();
      return false;
    }
    if (notification is! ScrollUpdateNotification ||
        _bottomNavigationIgnoringOverscroll ||
        (!_bottomNavigationUserScrollActive &&
            notification.dragDetails == null)) {
      return false;
    }
    if (metrics.extentBefore <= 1) {
      _resetBottomNavigationScrollIntent();
      _setBottomNavigationRevealed(true);
      return false;
    }

    final rawDelta = notification.scrollDelta ?? 0;
    if (rawDelta.abs() < 0.5) {
      return false;
    }
    final towardsEnd = switch (metrics.axisDirection) {
      AxisDirection.down => rawDelta > 0,
      AxisDirection.up => rawDelta < 0,
      AxisDirection.left || AxisDirection.right => false,
    };
    final direction = towardsEnd ? 1 : -1;
    if (_bottomNavigationScrollDirection != direction) {
      _bottomNavigationScrollDirection = direction;
      _bottomNavigationScrollTravel = 0;
    }
    _bottomNavigationScrollTravel += rawDelta.abs();
    final threshold = towardsEnd
        ? _bottomNavigationHideTravel
        : _bottomNavigationShowTravel;
    if (_bottomNavigationScrollTravel >= threshold) {
      _bottomNavigationScrollTravel = 0;
      _setBottomNavigationRevealed(!towardsEnd);
    }
    return false;
  }

  void _setSelectedIndex(
    int index, {
    bool recordHistory = true,
    bool revealBottomNavigation = true,
  }) {
    if (index == _selectedIndex) {
      if (index == _playerIndex) {
        _schedulePlayerHistoryEntry();
      }
      return;
    }

    // Profile-only markers distinguish the first newly built tab frame from
    // the end of the decorative lens animation. Release builds omit this.
    final profileRequestId = kProfileMode ? ++_profileTabRequestId : 0;
    if (kProfileMode) {
      developer.Timeline.instantSync(
        'Inutil.tab.request',
        arguments: {
          'requestId': profileRequestId,
          'from': _selectedIndex,
          'to': index,
        },
      );
    }

    _liquidGlassBrowsingMotion.reset();

    final leavingPlayer = _isPlayerSelected && index != _playerIndex;
    final enteringPlayer = !_isPlayerSelected && index == _playerIndex;
    final revealsBottomNavigation =
        index != _playerIndex &&
        revealBottomNavigation &&
        !_bottomNavigationRevealed;
    final chromeTransitionDuration = enteringPlayer
        ? _resolvedMotionDuration(_playerTransitionDuration)
        : leavingPlayer
        ? _resolvedMotionDuration(_playerReverseTransitionDuration)
        : revealsBottomNavigation
        ? _resolvedMotionDuration(_shellTransitionDuration)
        : null;
    final playerTransition = enteringPlayer || leavingPlayer;
    if (chromeTransitionDuration != null) {
      _beginLiquidGlassChromeMotion();
    }
    if (playerTransition) {
      _beginPlayerTransition();
    }
    if (leavingPlayer) {
      _removePlayerHistoryEntry();
    }
    _releaseFocusForViewChange();
    setState(() {
      _rootBackCount = 0;
      _lastRootBackAt = null;
      if (recordHistory) {
        _viewHistory.add(_selectedIndex);
        while (_viewHistory.length > _maxViewHistory) {
          _viewHistory.removeAt(0);
        }
      }
      _selectedIndex = index;
      if (playerTransition) {
        // Keep the complete player, including its decoded artwork, alive
        // until the shell finishes moving it out of view.
        _playerTransitionActive = true;
      }
      if (index != _playerIndex && revealBottomNavigation) {
        _bottomNavigationRevealed = true;
      }
      _resetBottomNavigationScrollIntent();
    });
    if (kProfileMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        developer.Timeline.instantSync(
          'Inutil.tab.firstBuildComplete',
          arguments: {
            'requestId': profileRequestId,
            'to': index,
            'stillSelected': _selectedIndex == index,
          },
        );
      });
    }
    if (chromeTransitionDuration != null) {
      _scheduleLiquidGlassChromeSettled(chromeTransitionDuration);
    }
    if (playerTransition && chromeTransitionDuration != null) {
      _schedulePlayerTransitionSettled(chromeTransitionDuration);
    }
    if (index == _playerIndex) {
      _schedulePlayerHistoryEntry();
    }
    if (widget.enableFirstRunExperience) {
      unawaited(
        InutixLiveGuideController.instance.notifySectionEntered(
          _guideSectionForIndex(index),
        ),
      );
    }
  }

  void _openPlayer() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      unawaited(
        openPlayerOverlayRoute(
          context,
          onOpenSearch: () {
            navigator.popUntil((route) => route.isFirst);
            _openSearch();
          },
        ),
      );
      return;
    }
    _setSelectedIndex(_playerIndex);
  }

  void _openPlayerFromExternalEntry() {
    Navigator.maybeOf(context)?.popUntil((route) => route.isFirst);
    _viewHistory.clear();
    _rootBackCount = 0;
    _lastRootBackAt = null;
    _setSelectedIndex(_playerIndex, recordHistory: false);
  }

  void _openHomeFromExternalEntry() {
    Navigator.maybeOf(context)?.popUntil((route) => route.isFirst);
    _viewHistory.clear();
    _rootBackCount = 0;
    _lastRootBackAt = null;
    _setSelectedIndex(_homeIndex, recordHistory: false);
    _setBottomNavigationRevealed(true);
  }

  void _openSearch() {
    _viewHistory.clear();
    _setSelectedIndex(_searchIndex, recordHistory: false);
  }

  void _openLyrics() {
    Navigator.of(context).push<void>(buildLyricsPageRoute(context));
  }

  void _releaseFocusForViewChange() {
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null &&
        !identical(primaryFocus, _desktopPlaybackShortcutFocus)) {
      primaryFocus.unfocus(disposition: UnfocusDisposition.scope);
    }
    if (AppPlatform.isDesktop &&
        _desktopPlaybackShortcutFocus.canRequestFocus) {
      _desktopPlaybackShortcutFocus.requestFocus();
    }
  }

  KeyEventResult _handleDesktopPlaybackKey(
    FocusNode shortcutFocus,
    KeyEvent event,
  ) {
    if (!AppPlatform.isDesktop || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_selectedIndex == _playerIndex) {
        _handleSystemBack();
        return KeyEventResult.handled;
      }
    }

    if (event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed ||
        !identical(FocusManager.instance.primaryFocus, shortcutFocus)) {
      return KeyEventResult.ignored;
    }

    unawaited(ref.read(playerControllerProvider.notifier).togglePlayPause());
    return KeyEventResult.handled;
  }

  void _handleSystemBack() {
    final strings = ref.read(appStringsProvider);
    if (_selectedIndex == _searchIndex &&
        ref.read(trackSelectionProvider(searchTrackSelectionScope)).clear()) {
      return;
    }
    if (_selectedIndex == _localIndex &&
        _localMusicNavigationController.maybePop()) {
      return;
    }
    if (_selectedIndex == _libraryIndex &&
        _libraryNavigationController.maybePop()) {
      return;
    }
    if (_selectedIndex == _settingsIndex &&
        _settingsNavigationController.maybePop()) {
      return;
    }
    // The player can be opened directly by a media notification, without a
    // previous in-app tab. Keep Back inside the app in that case.
    if (_selectedIndex == _playerIndex) {
      if (PlayerPanel.closeActiveInlineLyricsDrawer()) {
        _schedulePlayerHistoryEntry();
        return;
      }
      if (_restorePreviousView(fallback: _homeIndex)) {
        return;
      }
    }
    if (_restorePreviousView()) {
      return;
    }
    if (_selectedIndex != _homeIndex) {
      _setSelectedIndex(_homeIndex, recordHistory: false);
      return;
    }
    final now = DateTime.now();
    if (_lastRootBackAt == null ||
        now.difference(_lastRootBackAt!) > const Duration(seconds: 2)) {
      _rootBackCount = 0;
    }
    _lastRootBackAt = now;
    _rootBackCount += 1;

    if (_rootBackCount >= 3) {
      SystemNavigator.pop();
      return;
    }

    final remaining = 3 - _rootBackCount;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 900),
          content: Text(strings.exitPressesRemaining(remaining)),
        ),
      );
  }

  void _maybeResumeFirstRunExperience() {
    if (!mounted ||
        !widget.enableFirstRunExperience ||
        _firstRunExperienceInFlight ||
        _firstRunExperienceSettled ||
        !_appForeground ||
        !_rootRouteVisible) {
      return;
    }
    unawaited(_runFirstRunExperience());
  }

  Future<void> _runFirstRunExperience() async {
    if (_firstRunExperienceInFlight || _firstRunExperienceSettled) return;
    _firstRunExperienceInFlight = true;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      // If Google Sign-In, Password Autofill, or an Android runtime permission
      // dialog briefly pushed the activity to `inactive`, defer cleanly and let
      // `didChangeAppLifecycleState(resumed)` re-trigger this flow.
      if (!mounted || !_appForeground || !_rootRouteVisible) return;

      // 1. Visual Taste Picker (Genres -> Artists) on first launch in production
      //    so Home and Trends are already tailored BEFORE the interactive Tour.
      if (!AppPlatform.isFlutterTest) {
        final profile = await ref.read(tasteProfileProvider.notifier).loadNow();
        if (!mounted || !_appForeground) return;
        if (profile.shouldPromptOnboarding) {
          final saved = await TasteOnboardingSheet.show(context);
          if (!mounted || !_appForeground) return;
          if (saved) {
            // 2. Bounded <= 4 s personalization + Lote 1 preload (Wi-Fi) or
            //    Lite mode (< 2 s on cellular), handing Lote 2 silently to
            //    background during the Express Tour.
            await ExperiencePersonalizingScreen.show(context);
            if (!mounted || !_appForeground) return;
          }
          // Let the popped route settle so HomePage anchors measure cleanly
          // before spotlighting the Express Tour (do NOT bail out on a stale
          // `_rootRouteVisible == false` frame right after Navigator.pop).
          await Future<void>.delayed(const Duration(milliseconds: 280));
          if (!mounted || !_appForeground) return;
        }
      }

      // 3. Remodeled Express Interactive Tour (6 high-impact steps, 60 fps) over
      //    the already-populated Home while Lote 2 finishes silently at
      //    concurrency=1. Shown on fresh installs / cleared data AND once for
      //    upgraded users who have not seen the remodeled v2.6.4 Express Tour.
      final showTour = await InutilOnboardingTour.shouldShow() ||
          (!AppPlatform.isFlutterTest &&
              await InutilOnboardingTour.shouldShowExpressV264());
      if (!mounted || !_appForeground) return;
      if (showTour) {
        await InutilOnboardingTour.show(
          context,
          inactivityDays: InutilAuthService.instance.inactivityPolicyDays,
          express: true,
        );
        _firstRunExperienceSettled = true;
        return;
      }
      _firstRunExperienceSettled = true;
      _scheduleCreatorSupportPopup();
    } finally {
      _firstRunExperienceInFlight = false;
    }
  }

  void _scheduleCreatorSupportPopup() {
    _promoPopupTimer?.cancel();
    _promoPopupTimer = Timer(const Duration(seconds: 22), () async {
      if (!mounted || !_appForeground || !_rootRouteVisible) return;
      // 1. En temporada de fin de año (1 dic – 15 ene o campaña remota),
      //    prioriza la experiencia animada «Inutix Wrapped».
      final wrappedYear = await InutilWrappedService.instance
          .evaluateAutoWrappedYear();
      if (!mounted || !_appForeground || !_rootRouteVisible) return;
      if (wrappedYear != null) {
        final history = ref.read(historyProvider).value ?? const <LocalTrack>[];
        final playlists =
            ref.read(playlistsControllerProvider).value ?? const [];
        final summary = await InutilWrappedService.instance.buildSummary(
          year: wrappedYear,
          fallbackHistory: history,
        );
        if (!mounted || !_appForeground || !_rootRouteVisible) return;
        if (summary.hasListeningData) {
          final user = InutilAuthService.instance.currentUser;
          await InutilWrappedDialog.show(
            context,
            summary: summary,
            userName: user?.displayName ?? '',
            playlistCount: playlists.length,
          );
          return;
        }
      }
      // 2. El resto del año, evalúa los pop-ups creativos del creador / anuncios.
      final campaign = await InutilPromoPopupService.instance
          .evaluateScheduledPopup();
      if (!mounted ||
          !_appForeground ||
          !_rootRouteVisible ||
          campaign == null) {
        return;
      }
      await InutilSupportPopupDialog.show(context, campaign);
    });
  }

  InutixGuideSection _guideSectionForIndex(int index) {
    if (index == _searchIndex) return InutixGuideSection.search;
    if (index == _localIndex) return InutixGuideSection.local;
    if (index == _libraryIndex) return InutixGuideSection.library;
    if (index == _settingsIndex) return InutixGuideSection.settings;
    if (index == _playerIndex) return InutixGuideSection.player;
    return InutixGuideSection.home;
  }

  void _navigateForGuide(InutixGuideSection section) {
    if (!mounted) return;
    final target = switch (section) {
      InutixGuideSection.home => _homeIndex,
      InutixGuideSection.search => _searchIndex,
      InutixGuideSection.local => _localIndex,
      InutixGuideSection.library => _libraryIndex,
      InutixGuideSection.settings => _settingsIndex,
      InutixGuideSection.player => _playerIndex,
    };
    _setSelectedIndex(target, recordHistory: false);
  }

  @override
  void dispose() {
    InutixLiveGuideController.instance.setTourTransitionObserver(null);
    InutixLiveGuideController.instance.detachHost(_navigateForGuide);
    _promoPopupTimer?.cancel();
    _promoPopupTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    _removePlayerHistoryEntry();
    unawaited(_externalAudioSubscription?.cancel());
    unawaited(_appActivationSubscription?.cancel());
    _incomingTrackLinkSubscription?.close();
    _incomingYouTubeMusicLinkSubscription?.close();
    _incomingListeningRoomLinkSubscription?.close();
    _incomingCsvFileSubscription?.close();
    _localMusicNavigationController.dispose();
    _libraryNavigationController.dispose();
    _settingsNavigationController.dispose();
    _desktopPlaybackShortcutFocus.dispose();
    _liquidGlassChromeSettleTimer?.cancel();
    _keyboardGlassSettleTimer?.cancel();
    _playerTransitionSettleTimer?.cancel();
    _liquidGlassBrowsingMotion.removeListener(_updateLiquidGlassBackdropMotion);
    _liquidGlassBrowsingMotion.dispose();
    _liquidGlassChromeMoving.dispose();
    _keyboardGlassEffectsEnabled.dispose();
    super.dispose();
  }

  bool _restorePreviousView({int? fallback}) {
    int? previous;
    while (_viewHistory.isNotEmpty) {
      final candidate = _viewHistory.removeLast();
      if (candidate != _selectedIndex) {
        previous = candidate;
        break;
      }
    }
    previous ??= fallback;
    final target = previous;
    if (target == null || target == _selectedIndex) {
      return false;
    }

    final leavingPlayer = _isPlayerSelected && target != _playerIndex;
    final enteringPlayer = !_isPlayerSelected && target == _playerIndex;
    final playerTransition = leavingPlayer || enteringPlayer;
    final playerTransitionDuration = enteringPlayer
        ? _resolvedMotionDuration(_playerTransitionDuration)
        : leavingPlayer
        ? _resolvedMotionDuration(_playerReverseTransitionDuration)
        : null;
    if (playerTransition) {
      _beginPlayerTransition();
      _beginLiquidGlassChromeMotion();
    }
    if (leavingPlayer) {
      _removePlayerHistoryEntry();
    }
    _releaseFocusForViewChange();
    setState(() {
      _selectedIndex = target;
      if (playerTransition) {
        _playerTransitionActive = true;
      }
      if (target != _playerIndex) {
        _bottomNavigationRevealed = true;
      }
      _resetBottomNavigationScrollIntent();
    });
    if (target == _playerIndex) {
      _schedulePlayerHistoryEntry();
    }
    if (playerTransitionDuration != null) {
      _schedulePlayerTransitionSettled(playerTransitionDuration);
      _scheduleLiquidGlassChromeSettled(playerTransitionDuration);
    }
    return true;
  }

  void _schedulePlayerHistoryEntry() {
    if (_playerHistoryRegistrationScheduled ||
        _playerHistoryEntry != null ||
        !_isPlayerSelected) {
      return;
    }
    _playerHistoryRegistrationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _playerHistoryRegistrationScheduled = false;
      if (mounted) {
        _ensurePlayerHistoryEntry();
      }
    });
  }

  void _ensurePlayerHistoryEntry() {
    if (_playerHistoryEntry != null || !_isPlayerSelected) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route == null) {
      _schedulePlayerHistoryEntry();
      return;
    }

    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () => _handlePlayerHistoryRemoval(entry),
    );
    _playerHistoryEntry = entry;
    route.addLocalHistoryEntry(entry);
    // Rebuild PopScope with canPop enabled only after the route owns the local
    // entry. A Back event racing the first frame still uses the explicit Home
    // fallback in _handleSystemBack.
    setState(() {});
  }

  void _handlePlayerHistoryRemoval(LocalHistoryEntry entry) {
    if (identical(_playerHistoryEntry, entry)) {
      _playerHistoryEntry = null;
    }
    if (!mounted || _ignorePlayerHistoryRemoval || !_isPlayerSelected) {
      return;
    }
    _handleSystemBack();
  }

  void _removePlayerHistoryEntry() {
    final entry = _playerHistoryEntry;
    if (entry == null) {
      return;
    }
    _playerHistoryEntry = null;
    _ignorePlayerHistoryRemoval = true;
    try {
      entry.remove();
    } finally {
      _ignorePlayerHistoryRemoval = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(listeningRoomPlayerBridgeProvider);
    ref.listen<ListeningRoomGuestNotice?>(
      listeningRoomGuestNoticeProvider,
      (previous, next) {
        if (next == null || next.seq == previous?.seq || !mounted) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (messenger == null) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
              content: Text(next.message),
            ),
          );
      },
    );
    _scheduleHomeFeedActivityUpdate();
    final width = MediaQuery.sizeOf(context).width;
    final useSideNavigation = width >= 920 && !_usesMobileNavigation;
    final showBottomNavigation = !useSideNavigation && !_isPlayerSelected;
    final systemBottomInset = _shellSystemBottomInset(context);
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
          surfaceMode: settings.value?.surfaceBackgroundMode,
          playerStyle: settings.value?.playerStyle ?? defaultPlayerStyle,
          playerArtworkStyle:
              settings.value?.playerArtworkStyle ?? defaultPlayerArtworkStyle,
          animatedArtworkEnabled:
              settings.value?.animatedArtworkEnabled ??
              defaultAnimatedArtworkEnabled,
          spotifyCanvasEnabled: settings.value?.spotifyCanvasEnabled ?? false,
          appleAnimatedArtworkEnabled:
              settings.value?.appleAnimatedArtworkEnabled ?? false,
        ),
      ),
    );
    final miniPlayerMode = miniPlayerAppearance.mode;
    final playerStyle = miniPlayerAppearance.playerStyle;
    final playerArtworkStyle = miniPlayerAppearance.playerArtworkStyle;
    final animatedArtworkEnabled = miniPlayerAppearance.animatedArtworkEnabled;
    final spotifyCanvasEnabled = miniPlayerAppearance.spotifyCanvasEnabled;
    final appleAnimatedArtworkEnabled =
        miniPlayerAppearance.appleAnimatedArtworkEnabled;
    // ThemeExtension modes switch halfway through AnimatedTheme.lerp. Use the
    // persisted setting for structural shell behavior so a scroll gesture
    // cannot briefly choose the non-Liquid hide policy during that animation.
    final surfaceMode =
        miniPlayerAppearance.surfaceMode ??
        AppColors.surfaceBackgroundModeFor(context);
    final transparentSurfaces = surfaceMode.usesBackdrop;
    final hasActivePlayback = ref.watch(
      playerControllerProvider.select(
        (player) => hasMiniPlayerPlayback(player.value),
      ),
    );
    final miniPlayerVisible = !_isPlayerSelected && hasActivePlayback;
    final miniPlayerHeight = miniPlayerHeightFor(context, mode: miniPlayerMode);
    final bottomNavigationHeight = useSideNavigation
        ? 0.0
        : _BottomNavigation.baseHeight(glassyCompact: _usesMobileNavigation) +
              systemBottomInset;
    final bottomNavigationBaseHeight = useSideNavigation
        ? 0.0
        : _BottomNavigation.baseHeight(glassyCompact: _usesMobileNavigation);
    final useLiquidBottomNavigation =
        !useSideNavigation &&
        (!AppPlatform.isFlutterTest || surfaceMode.isLiquidGlass);
    final browsingViewportBottomPadding =
        _keyboardVisible || transparentSurfaces || useLiquidBottomNavigation
        ? 0.0
        : bottomNavigationHeight;
    final browsingContentBottomPadding = _keyboardVisible
        ? 0.0
        : (hasActivePlayback ? miniPlayerHeight : 0.0) +
              (transparentSurfaces ? bottomNavigationHeight : 0.0);
    final reduceShellMotion =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final shellTransitionDuration = reduceShellMotion
        ? Duration.zero
        : _shellTransitionDuration;
    final playerTransitionDuration = reduceShellMotion
        ? Duration.zero
        : _playerTransitionDuration;
    final playerReverseTransitionDuration = reduceShellMotion
        ? Duration.zero
        : _playerReverseTransitionDuration;
    final chromeVisibilityDuration = _playerTransitionActive
        ? _isPlayerSelected
              ? playerTransitionDuration
              : playerReverseTransitionDuration
        : shellTransitionDuration;
    final strings = ref.watch(appStringsProvider);
    final destinations = _usesMobileNavigation
        ? [
            _AppDestination(
              index: _homeIndex,
              icon: Icons.home_rounded,
              glyph: InutilGlyph.home,
              label: strings.home,
            ),
            _AppDestination(
              index: _searchIndex,
              icon: Icons.search_rounded,
              glyph: InutilGlyph.search,
              label: strings.search,
            ),
            _AppDestination(
              index: _localIndex,
              icon: Icons.folder_rounded,
              glyph: InutilGlyph.local,
              label: strings.localTab,
            ),
            _AppDestination(
              index: _libraryIndex,
              icon: Icons.library_music_rounded,
              glyph: InutilGlyph.library,
              label: strings.library,
            ),
            _AppDestination(
              index: _settingsIndex,
              icon: Icons.settings_rounded,
              glyph: InutilGlyph.settings,
              label: strings.settings,
            ),
          ]
        : [
            _AppDestination(
              index: _homeIndex,
              icon: Icons.home_rounded,
              glyph: InutilGlyph.home,
              label: strings.home,
            ),
            _AppDestination(
              index: _searchIndex,
              icon: Icons.search_rounded,
              glyph: InutilGlyph.search,
              label: strings.search,
            ),
            _AppDestination(
              index: _localIndex,
              icon: Icons.folder_rounded,
              glyph: InutilGlyph.local,
              label: strings.localTab,
            ),
            _AppDestination(
              index: _playerIndex,
              icon: Icons.graphic_eq_rounded,
              glyph: InutilGlyph.player,
              label: strings.player,
            ),
            _AppDestination(
              index: _libraryIndex,
              icon: Icons.library_music_rounded,
              glyph: InutilGlyph.library,
              label: strings.library,
            ),
            _AppDestination(
              index: _settingsIndex,
              icon: Icons.settings_rounded,
              glyph: InutilGlyph.settings,
              label: strings.settings,
            ),
          ];
    _AppDestination destinationAt(int destinationIndex) => destinations
        .firstWhere((destination) => destination.index == destinationIndex);
    final bottomNavigationDestinations = useLiquidBottomNavigation
        ? <_AppDestination>[
            destinationAt(_homeIndex),
            destinationAt(_localIndex),
            destinationAt(_libraryIndex),
            destinationAt(_settingsIndex),
          ]
        : destinations;
    final detachedSearchDestination = useLiquidBottomNavigation
        ? destinationAt(_searchIndex)
        : null;
    final liquidNavigationGeometryCompact = !_bottomNavigationRevealed;
    // Keep the offscreen filter allocation stable while the visible lens
    // morphs. Other mini-player materials retain their original shell clip.
    final stableMiniGlassEnvelope =
        useLiquidBottomNavigation &&
        miniPlayerAppearance.backgroundMode.isLiquidGlass &&
        !_playerTransitionActive &&
        !_isPlayerSelected &&
        miniPlayerMode == MiniPlayerMode.capsule &&
        Theme.of(context).platform == TargetPlatform.android;
    final liquidBottomNavigationCollapsed =
        showBottomNavigation &&
        useLiquidBottomNavigation &&
        liquidNavigationGeometryCompact;
    // Non-Liquid surfaces are always present. Liquid Glass keeps its shell
    // mounted as well; its content compacts around the mini player instead of
    // fading a flat menu in and out.
    final bottomNavigationVisible = showBottomNavigation;
    final miniPlayerNavigationOffset =
        useLiquidBottomNavigation &&
            !useSideNavigation &&
            liquidNavigationGeometryCompact
        ? bottomNavigationBaseHeight
        : 0.0;
    final liquidNavigationHeight = _BottomNavigation.liquidContentHeight(
      glassyCompact: _usesMobileNavigation,
    );
    // Capsule mini players already contribute an 8 px horizontal margin. Keep
    // that transparent margin beside the two navigation controls so the
    // actual glass surfaces retain an even 8 px gap at narrow widths.
    final collapsedMiniPlayerHorizontalInset = liquidBottomNavigationCollapsed
        ? 10.0 +
              liquidNavigationHeight +
              (miniPlayerMode == MiniPlayerMode.capsule ? 0.0 : 8.0)
        : 0.0;

    void selectBottomNavigationDestination(int index) {
      final keepLiquidNavigationCollapsed =
          liquidBottomNavigationCollapsed && index == _searchIndex;
      _setSelectedIndex(
        index,
        revealBottomNavigation: !keepLiquidNavigationCollapsed,
      );
    }

    return Focus(
      key: const ValueKey('desktop-playback-keyboard-shortcut'),
      focusNode: _desktopPlaybackShortcutFocus,
      autofocus: AppPlatform.isDesktop,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _handleDesktopPlaybackKey,
      child: PopScope(
        // The player is represented as local route history so native Android
        // Back (including predictive Back) cannot discard the app's root
        // route. Browsing roots keep the existing guarded exit behavior.
        canPop: _isPlayerSelected && _playerHistoryEntry != null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _handleSystemBack();
          }
        },
        child: LiquidGlassEffectsScope(
          enabled: _keyboardGlassEffectsEnabled,
          child: _MobilePlaybackSystemBars(
            playerVisible: _isPlayerSelected || _playerTransitionActive,
            regionKey: const ValueKey('shell-status-bar-style'),
            child: Scaffold(
              // Keep the body edge-to-edge on Android. The bottom chrome is hosted
              // inside the body so its animation cannot resize the Scaffold.
              extendBody: !useSideNavigation && _usesMobileNavigation,
              body: SafeArea(
                top: !AppPlatform.isMobileTargetPlatform(
                  Theme.of(context).platform,
                ),
                bottom: false,
                // BrowsingTabBackground always starts with its own opaque base,
                // including the photo path. Painting another full-window gradient
                // below it only adds overdraw and cannot affect the visible result.
                child: Stack(
                  key: const ValueKey('shell-content-stack'),
                  fit: StackFit.expand,
                  children: [
                    SizedBox.expand(
                      key: const ValueKey('shell-background-browsing'),
                      child: BrowsingTabBackground(
                        showCustomPhoto:
                            _selectedIndex == _homeIndex ||
                            _selectedIndex == _searchIndex ||
                            _selectedIndex == _localIndex ||
                            _selectedIndex == _libraryIndex ||
                            _selectedIndex == _settingsIndex,
                      ),
                    ),
                    PlaybackPageVisibilityTransition(
                      fadeKey: const ValueKey(
                        'shell-player-background-fade-transition',
                      ),
                      slideKey: const ValueKey(
                        'shell-player-background-slide-transition',
                      ),
                      repaintBoundaryKey: const ValueKey(
                        'shell-player-background-repaint-boundary',
                      ),
                      visible: _isPlayerSelected,
                      duration: playerTransitionDuration,
                      reverseDuration: playerReverseTransitionDuration,
                      animateInitialEntry: false,
                      // The browsing background below this layer already fills
                      // the shell. Keep only the transition marker here: a
                      // second identical gradient forced an unnecessary
                      // full-screen paint during every player entrance.
                      child: const SizedBox.expand(
                        key: ValueKey('shell-background-player'),
                      ),
                    ),
                    SafeArea(
                      top: false,
                      bottom: false,
                      child: Row(
                        children: [
                          if (useSideNavigation &&
                              !(_isPlayerSelected &&
                                  spotifyCanvasEnabled &&
                                  !AppPlatform.isFlutterTest))
                            KeyedSubtree(
                              key: InutixGuideAnchors.sideNav,
                              child: _SideNavigation(
                                selectedIndex: _selectedIndex,
                                dimPlaybackBackground: _isPlayerSelected,
                                transitionDuration: shellTransitionDuration,
                                onSelected: _selectIndex,
                                destinations: destinations,
                                showNowPlayingToggle:
                                    width >= 1120 &&
                                    hasActivePlayback &&
                                    !_isPlayerSelected,
                                nowPlayingRailOpen: _desktopNowPlayingRailOpen,
                                onToggleNowPlayingRail: () => setState(
                                  () => _desktopNowPlayingRailOpen =
                                      !_desktopNowPlayingRailOpen,
                                ),
                              ),
                            ),
                          Expanded(
                            child: ClipRect(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned.fill(
                                    child: NotificationListener<ScrollNotification>(
                                      onNotification: _handleBrowsingScroll,
                                      // Chrome compacts at the start of a
                                      // scroll gesture. Reuse the browsing
                                      // subtree when none of its inputs
                                      // changed: rebuilding every retained
                                      // tab here also rebuilt offscreen Home
                                      // shelves inside the scroll's layout.
                                      child: _retainCurrentViews(
                                        _PersistentCurrentViews(
                                          selectedIndex: _selectedIndex,
                                          homeIndex: _homeIndex,
                                          searchIndex: _searchIndex,
                                          localIndex: _localIndex,
                                          playerIndex: _playerIndex,
                                          libraryIndex: _libraryIndex,
                                          settingsIndex: _settingsIndex,
                                          viewportBottomPadding:
                                              browsingViewportBottomPadding,
                                          contentBottomPadding:
                                              browsingContentBottomPadding,
                                          playerTransitionDuration:
                                              playerTransitionDuration,
                                          playerReverseTransitionDuration:
                                              playerReverseTransitionDuration,
                                          playerTransitionActive:
                                              _playerTransitionActive,
                                          enablePlayerCapsuleMorph:
                                              !useSideNavigation,
                                          miniPlayerMorphHeight:
                                              miniPlayerHeight,
                                          miniPlayerMorphBottomOffset:
                                              (bottomNavigationHeight -
                                                      miniPlayerNavigationOffset)
                                                  .clamp(0.0, double.infinity),
                                          miniPlayerMorphHorizontalInset:
                                              collapsedMiniPlayerHorizontalInset +
                                              (miniPlayerMode ==
                                                      MiniPlayerMode.capsule
                                                  ? 8.0
                                                  : 0.0),
                                          miniPlayerMorphBorderRadius:
                                              miniPlayerMode ==
                                                  MiniPlayerMode.capsule
                                              ? 32.0
                                              : 18.0,
                                          libraryNavigationController:
                                              _libraryNavigationController,
                                          localMusicNavigationController:
                                              _localMusicNavigationController,
                                          settingsNavigationController:
                                              _settingsNavigationController,
                                          playerStyle: playerStyle,
                                          playerArtworkStyle:
                                              playerArtworkStyle,
                                          animatedArtworkEnabled:
                                              animatedArtworkEnabled,
                                          spotifyCanvasEnabled:
                                              spotifyCanvasEnabled,
                                          appleAnimatedArtworkEnabled:
                                              appleAnimatedArtworkEnabled,
                                          onOpenPlayer: _openPlayer,
                                          onCollapsePlayer: _handleSystemBack,
                                          onOpenSearch: _openSearch,
                                          onAddRemoteTracksToPlaylist:
                                              _addRemoteTracksToPlaylist,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (!useSideNavigation)
                                    Positioned(
                                      left: 0,
                                      right: 0,
                                      bottom: 0,
                                      child: _ShellVisibilityTransition(
                                        key: const ValueKey(
                                          'bottom-navigation-shell-transition',
                                        ),
                                        clipKey: const ValueKey(
                                          'bottom-navigation-shell-clip',
                                        ),
                                        opacityKey: const ValueKey(
                                          'bottom-navigation-shell-opacity',
                                        ),
                                        visible: bottomNavigationVisible,
                                        suspended: _keyboardVisible,
                                        duration: chromeVisibilityDuration,
                                        hiddenTranslation: Offset(
                                          0,
                                          useLiquidBottomNavigation ? 1.2 : 1,
                                        ),
                                        clipTopOutset: useLiquidBottomNavigation
                                            ? 10
                                            : 0,
                                        preserveBackdropMaterial:
                                            useLiquidBottomNavigation,
                                        child: KeyedSubtree(
                                          key: InutixGuideAnchors.bottomNav,
                                          child: _BottomNavigation(
                                            selectedIndex: _selectedIndex,
                                            onDestinationSelected:
                                                selectBottomNavigationDestination,
                                            onExpandLiquidNavigation: () =>
                                                _setBottomNavigationRevealed(
                                                  true,
                                                ),
                                            destinations:
                                                bottomNavigationDestinations,
                                            detachedSearchDestination:
                                                detachedSearchDestination,
                                            liquidGlass:
                                                useLiquidBottomNavigation,
                                            useGlassMaterial:
                                                surfaceMode.isLiquidGlass,
                                            liquidCollapsed:
                                                liquidBottomNavigationCollapsed,
                                            backdropGroupKey:
                                                _liquidGlassChromeBackdropKey,
                                            backdropMotion:
                                                _liquidGlassChromeMoving,
                                            transitionDuration:
                                                shellTransitionDuration,
                                            glassyCompact:
                                                _usesMobileNavigation,
                                            systemBottomInset:
                                                systemBottomInset,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (useSideNavigation &&
                              width >= 1120 &&
                              hasActivePlayback &&
                              !_isPlayerSelected &&
                              _desktopNowPlayingRailOpen)
                            Padding(
                              padding: EdgeInsets.only(
                                bottom: miniPlayerVisible
                                    ? miniPlayerHeight
                                    : 0,
                              ),
                              child: DesktopNowPlayingRail(
                                spotifyCanvasEnabled: spotifyCanvasEnabled,
                                animatedArtworkEnabled: animatedArtworkEnabled,
                                onOpenPlayer: _openPlayer,
                                onOpenLyrics: _openLyrics,
                                onClose: () => setState(
                                  () => _desktopNowPlayingRailOpen = false,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      // Keep the layout bounds around the complete vertical
                      // travel. A paint-only translation outside a box whose
                      // bottom stayed above the navigation looked correct, but
                      // taps on the compact mini player were rejected by that
                      // ancestor and reached the browsing content underneath.
                      bottom:
                          bottomNavigationHeight - bottomNavigationBaseHeight,
                      child: AnimatedPadding(
                        key: const ValueKey('mini-player-horizontal-inset'),
                        padding: EdgeInsets.symmetric(
                          horizontal: collapsedMiniPlayerHorizontalInset,
                        ),
                        duration: shellTransitionDuration,
                        curve: Curves.easeOutCubic,
                        child: SizedBox(
                          height: miniPlayerHeight + bottomNavigationBaseHeight,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: TweenAnimationBuilder<double>(
                              key: const ValueKey(
                                'mini-player-navigation-offset',
                              ),
                              tween: Tween<double>(
                                end: miniPlayerNavigationOffset,
                              ),
                              duration: shellTransitionDuration,
                              curve: Curves.easeOutCubic,
                              builder: (context, offset, child) =>
                                  Transform.translate(
                                    key: const ValueKey(
                                      'mini-player-shell-position',
                                    ),
                                    offset: Offset(0, offset),
                                    child: child,
                                  ),
                              child: _ShellVisibilityTransition(
                                key: const ValueKey(
                                  'mini-player-shell-transition',
                                ),
                                clipKey: const ValueKey(
                                  'mini-player-shell-clip',
                                ),
                                opacityKey: const ValueKey(
                                  'mini-player-shell-opacity',
                                ),
                                visible: miniPlayerVisible,
                                suspended: _keyboardVisible,
                                duration: chromeVisibilityDuration,
                                hiddenTranslation: const Offset(0, 1),
                                hiddenScale: 0.94,
                                preserveBackdropMaterial: miniPlayerAppearance
                                    .backgroundMode
                                    .isLiquidGlass,
                                fixedHorizontalClipWidth:
                                    stableMiniGlassEnvelope ? width : null,
                                translationKey: const ValueKey(
                                  'mini-player-shell-translation',
                                ),
                                scaleKey: const ValueKey(
                                  'mini-player-shell-scale',
                                ),
                                child: SizedBox(
                                  height: miniPlayerHeight,
                                  child: KeyedSubtree(
                                    key: InutixGuideAnchors.miniPlayer,
                                    child: MiniPlayer(
                                      mode: miniPlayerMode,
                                      backgroundMode:
                                          miniPlayerAppearance.backgroundMode,
                                      liquidGlassBackdropGroupKey:
                                          _liquidGlassMiniPlayerBackdropKey,
                                      liquidGlassBackdropMotion:
                                          _liquidGlassChromeMoving,
                                      liquidGlassBackdropEnvelopeWidth:
                                          stableMiniGlassEnvelope
                                              ? width
                                              : null,
                                      onOpenPlayer: _openPlayer,
                                      onOpenLyrics: _openLyrics,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.enableFirstRunExperience)
                      Positioned.fill(
                        child: InutixContextualCoachBanner(
                          topAligned: _isPlayerSelected,
                          bottomOffset:
                              bottomNavigationHeight +
                              (miniPlayerVisible ? miniPlayerHeight : 0) +
                              12,
                        ),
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

class _ShellVisibilityTransition extends StatefulWidget {
  const _ShellVisibilityTransition({
    required this.visible,
    required this.duration,
    required this.child,
    this.suspended = false,
    this.hiddenTranslation = const Offset(0, 0.08),
    this.hiddenScale = 1,
    this.clipKey,
    this.opacityKey,
    this.translationKey,
    this.scaleKey,
    this.preserveBackdropMaterial = false,
    this.fixedHorizontalClipWidth,
    this.clipTopOutset = 0,
    super.key,
  });

  final bool visible;
  final Duration duration;
  final Widget child;
  // Native IME resizing must not carry the chrome up the screen. Offstage
  // retains playback/navigation state without painting or ticking it.
  final bool suspended;
  final Offset hiddenTranslation;
  final double hiddenScale;
  final Key? clipKey;
  final Key? opacityKey;
  final Key? translationKey;
  final Key? scaleKey;
  final bool preserveBackdropMaterial;
  final double? fixedHorizontalClipWidth;
  final double clipTopOutset;

  @override
  State<_ShellVisibilityTransition> createState() =>
      _ShellVisibilityTransitionState();
}

class _ShellVisibilityTransitionState extends State<_ShellVisibilityTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.visible ? 1.0 : 0.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
  }

  @override
  void didUpdateWidget(covariant _ShellVisibilityTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _controller.duration = widget.duration;
    }
    if (widget.visible != oldWidget.visible) {
      if (widget.duration == Duration.zero) {
        _controller.value = widget.visible ? 1.0 : 0.0;
      } else {
        _controller.animateTo(
          widget.visible ? 1.0 : 0.0,
          duration: widget.duration,
          curve: widget.visible ? Curves.easeOutCubic : Curves.easeInCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _KeyboardChromeTransition(
      hidden: widget.suspended,
      disableAnimations: widget.duration == Duration.zero,
      child: ExcludeFocus(
        excluding: !widget.visible || widget.suspended,
        child: IgnorePointer(
          ignoring: !widget.visible || widget.suspended,
          child: ExcludeSemantics(
            excluding: !widget.visible || widget.suspended,
            child: AnimatedBuilder(
              animation: _controller,
              child: widget.child,
              builder: (context, child) {
                final value = _controller.value;
                final scale = lerpDouble(widget.hiddenScale, 1, value)!;
                final movingChild = FractionalTranslation(
                  key: widget.translationKey,
                  translation: Offset.lerp(
                    widget.hiddenTranslation,
                    Offset.zero,
                    value,
                  )!,
                  child: Transform.scale(
                    key: widget.scaleKey,
                    scaleX: scale,
                    // A live backdrop must keep its physical height. Scaling it
                    // vertically stretches the captured pixels and flattens the
                    // rim while the sheet is moving.
                    scaleY: widget.preserveBackdropMaterial ? 1 : scale,
                    alignment: Alignment.bottomCenter,
                    // Keep every visible exit frame (and the live material)
                    // unchanged. Once the sheet has completely left its clip,
                    // its retained marquee/progress clocks must not request
                    // frames behind the full player. This does not mute any
                    // browsing text that is visible underneath Liquid Glass.
                    child: TickerMode(
                      enabled: widget.visible || value > 0,
                      child: child!,
                    ),
                  ),
                );
                final isCompletelyHidden = !widget.visible && value <= 0.001;
                return Offstage(
                  offstage: isCompletelyHidden,
                  child: ClipRect(
                    key: widget.clipKey,
                    clipper:
                        widget.fixedHorizontalClipWidth == null &&
                            widget.clipTopOutset == 0
                        ? null
                        : _ShellBoundsClipper(
                            widget.fixedHorizontalClipWidth,
                            topOutset: widget.clipTopOutset,
                          ),
                    // Keep Liquid Glass out of an Opacity save layer: fading the
                    // complete BackdropFilter also fades its sampled background and
                    // makes the material look like a flat overlay. Its full-height
                    // translation exits through this clip instead. Other surface
                    // modes retain their established fade.
                    child: widget.preserveBackdropMaterial
                        ? KeyedSubtree(
                            key: widget.opacityKey,
                            child: movingChild,
                          )
                        : Opacity(
                            key: widget.opacityKey,
                            opacity:
                                1 -
                                math.pow(1 - value.clamp(0.0, 1.0), 3).toDouble(),
                            child: movingChild,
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

class _KeyboardChromeTransition extends StatelessWidget {
  const _KeyboardChromeTransition({
    required this.hidden,
    required this.disableAnimations,
    required this.child,
  });

  final bool hidden;
  final bool disableAnimations;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(end: hidden ? 0 : 1),
    duration: disableAnimations
        ? Duration.zero
        : Duration(milliseconds: hidden ? 80 : 100),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, value, child) => Offstage(
      offstage: hidden && value == 0,
      child: TickerMode(
        enabled: !hidden || value > 0,
        // Scaffold follows the IME insets. Keep the exiting chrome at the
        // screen bottom, behind the keyboard, during its short fade out.
        // Read the view directly: Scaffold removes the body's MediaQuery insets.
        child: Transform.translate(
          key: const ValueKey('keyboard-chrome-position'),
          offset: Offset(
            0,
            hidden
                ? View.of(context).viewInsets.bottom /
                      View.of(context).devicePixelRatio
                : 0,
          ),
          child: Opacity(
            key: const ValueKey('keyboard-chrome-opacity'),
            opacity: value,
            child: Transform.scale(
              key: const ValueKey('keyboard-chrome-scale'),
              scale: lerpDouble(0.98, 1, value)!,
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

class _ShellBoundsClipper extends CustomClipper<Rect> {
  const _ShellBoundsClipper(this.width, {this.topOutset = 0});

  final double? width;
  final double topOutset;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    (size.width - (width ?? size.width)) / 2,
    -topOutset,
    width ?? size.width,
    size.height + topOutset,
  );

  @override
  bool shouldReclip(_ShellBoundsClipper oldClipper) =>
      width != oldClipper.width || topOutset != oldClipper.topOutset;
}

class _AppDestination {
  const _AppDestination({
    required this.index,
    required this.icon,
    required this.glyph,
    required this.label,
  });

  final int index;
  final IconData icon;
  final InutilGlyph glyph;
  final String label;
}

class _BottomNavigation extends StatelessWidget {
  const _BottomNavigation({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.onExpandLiquidNavigation,
    required this.destinations,
    required this.detachedSearchDestination,
    required this.liquidGlass,
    required this.useGlassMaterial,
    required this.liquidCollapsed,
    required this.backdropGroupKey,
    required this.backdropMotion,
    required this.transitionDuration,
    required this.glassyCompact,
    required this.systemBottomInset,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onExpandLiquidNavigation;
  final List<_AppDestination> destinations;
  final _AppDestination? detachedSearchDestination;
  final bool liquidGlass;
  final bool useGlassMaterial;
  final bool liquidCollapsed;
  final BackdropKey backdropGroupKey;
  final ValueListenable<bool> backdropMotion;
  final Duration transitionDuration;
  final bool glassyCompact;
  final double systemBottomInset;

  static double baseHeight({required bool glassyCompact}) =>
      glassyCompact ? 72.0 : 78.0;

  static double liquidContentHeight({required bool glassyCompact}) =>
      baseHeight(glassyCompact: glassyCompact) - 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final transparent = surfaceMode.usesBackdrop;
    final navigationItems = Row(
      children: [
        for (final destination in destinations)
          Expanded(
            child: _BottomNavigationItem(
              destinationIndex: destination.index,
              glyph: destination.glyph,
              label: destination.label,
              selected: selectedIndex == destination.index,
              onTap: () => onDestinationSelected(destination.index),
              liquidGlass: liquidGlass,
            ),
          ),
      ],
    );
    if (liquidGlass) {
      final radius = BorderRadius.circular(34);
      final liquidHeight = liquidContentHeight(glassyCompact: glassyCompact);
      final homeDestination = destinations.first;
      final contentTransitionDuration = Duration(
        milliseconds: math.min(220, transitionDuration.inMilliseconds),
      );
      final mainContent = AnimatedSwitcher(
        duration: contentTransitionDuration,
        reverseDuration: contentTransitionDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: <Widget>[...previousChildren, ?currentChild],
        ),
        child: liquidCollapsed
            ? _LiquidNavigationSelectionLayer(
                key: const ValueKey('bottom-navigation-liquid-collapsed'),
                selectedOrdinal: selectedIndex == homeDestination.index
                    ? 0
                    : -1,
                itemCount: 1,
                transitionDuration: transitionDuration,
                useGlassMaterial: useGlassMaterial,
                child: SizedBox.expand(
                  child: _BottomNavigationItem(
                    semanticsKey: const ValueKey(
                      'bottom-navigation-collapsed-home',
                    ),
                    semanticsHint: MaterialLocalizations.of(
                      context,
                    ).showMenuTooltip,
                    semanticsExpanded: false,
                    destinationIndex: homeDestination.index,
                    glyph: homeDestination.glyph,
                    label: homeDestination.label,
                    selected: selectedIndex == homeDestination.index,
                    onTap: onExpandLiquidNavigation,
                    liquidGlass: true,
                    iconOnly: true,
                  ),
                ),
              )
            : _LiquidNavigationSelectionLayer(
                key: const ValueKey('bottom-navigation-liquid-expanded'),
                selectedOrdinal: destinations.indexWhere(
                  (destination) => destination.index == selectedIndex,
                ),
                itemCount: destinations.length,
                transitionDuration: transitionDuration,
                useGlassMaterial: useGlassMaterial,
                onOrdinalSelected: (ordinal) =>
                    onDestinationSelected(destinations[ordinal].index),
                child: navigationItems,
              ),
      );
      final isDark = theme.brightness == Brightness.dark;
      final visualTheme = appVisualThemeFor(context);
      final customAccent = theme.extension<AppAccentTheme>()?.accent;
      final solidBase = isDark
          ? visualTheme.dockSolidDark
          : theme.colorScheme.surfaceContainerHigh;
      final tintedSolid =
          (customAccent != null && customAccent != AppAccent.white)
          ? Color.alphaBlend(
              customAccent.seedColor.withValues(alpha: isDark ? 0.08 : 0.06),
              solidBase,
            )
          : solidBase;
      // Solid mode is 100% opaque (alpha 1.0) so scrolling content never bleeds
      // through behind the floating dock or search button.
      final neutralDockFill = transparent
          ? tintedSolid.withValues(alpha: isDark ? 0.78 : 0.84)
          : tintedSolid;
      final neutralDockBorder = isDark
          ? Colors.white.withValues(alpha: transparent ? 0.12 : 0.09)
          : Colors.black.withValues(alpha: 0.08);
      final mainGlassContent = DecoratedBox(
        key: const ValueKey('bottom-navigation-surface'),
        decoration: BoxDecoration(
          color: useGlassMaterial
              ? AppColors.surfaceChromeFor(context)
              : neutralDockFill,
          borderRadius: radius,
          border: useGlassMaterial
              ? null
              : Border.all(color: neutralDockBorder, width: 0.9),
          boxShadow: useGlassMaterial
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: SizedBox(
          key: const ValueKey('bottom-navigation-content'),
          child: mainContent,
        ),
      );
      return Padding(
        // Native safe-area changes follow the viewport immediately. Only the
        // compact/expanded navigation geometry uses the longer shell motion.
        padding: EdgeInsets.only(bottom: systemBottomInset),
        child: AnimatedPadding(
          duration: transitionDuration,
          curve: Curves.easeOutCubic,
          padding: liquidCollapsed
              ? const EdgeInsets.fromLTRB(10, 0, 10, 8)
              : const EdgeInsets.fromLTRB(10, 4, 10, 4),
          child: SizedBox(
            height: liquidHeight,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final searchExtent = detachedSearchDestination == null
                    ? 0.0
                    : liquidHeight + 8;
                final expandedMainWidth = math.max(
                  0.0,
                  constraints.maxWidth - searchExtent,
                );
                final collapsedMainWidth = math.min(
                  liquidHeight,
                  expandedMainWidth,
                );
                return TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: liquidCollapsed ? 0 : 1),
                  duration: transitionDuration,
                  curve: Curves.easeOutCubic,
                  child: mainGlassContent,
                  builder: (context, value, mainGlassContent) {
                    final mainWidth = lerpDouble(
                      collapsedMainWidth,
                      expandedMainWidth,
                      value,
                    )!;
                    final rtl = Directionality.of(context) == TextDirection.rtl;
                    final envelope =
                        useGlassMaterial &&
                            glassyCompact &&
                            theme.platform == TargetPlatform.android
                        ? Rect.fromLTWH(
                            rtl ? mainWidth - expandedMainWidth : 0,
                            0,
                            expandedMainWidth,
                            liquidHeight,
                          )
                        : null;
                    final Widget mainSurface = useGlassMaterial
                        ? ValueListenableBuilder<bool>(
                            valueListenable: backdropMotion,
                            child: mainGlassContent,
                            builder: (context, moving, child) =>
                                LiquidGlassSurface(
                                  key: const ValueKey('bottom-navigation-glass'),
                                  borderRadius: radius,
                                  blurSigma: 8,
                                  intensity: LiquidGlassSurface.chromeIntensity,
                                  materialOpacity:
                                      LiquidGlassSurface.chromeOpacity,
                                  backdropGroupKey: backdropGroupKey,
                                  backdropEnvelope: envelope,
                                  backdropMotion: moving,
                                  allowContentOverflow: true,
                                  child: child!,
                                ),
                          )
                        : transparent
                        ? (AppPlatform.isAndroid
                              ? ClipRRect(
                                  borderRadius: radius,
                                  child: mainGlassContent!,
                                )
                              : ClipRRect(
                                  borderRadius: radius,
                                  child: BackdropFilter(
                                    filter: ImageFilter.blur(
                                      sigmaX: 12,
                                      sigmaY: 12,
                                    ),
                                    child: mainGlassContent!,
                                  ),
                                ))
                        : mainGlassContent!;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: mainWidth,
                          child: mainSurface,
                        ),
                        const Spacer(),
                        if (detachedSearchDestination case final search?) ...[
                          const SizedBox(width: 8),
                          SizedBox.square(
                            dimension: liquidHeight,
                            child: useGlassMaterial
                                ? ValueListenableBuilder<bool>(
                                    valueListenable: backdropMotion,
                                    builder: (context, moving, child) =>
                                        LiquidGlassSurface(
                                          key: const ValueKey(
                                            'bottom-navigation-search-glass',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            liquidHeight / 2,
                                          ),
                                          blurSigma: 8,
                                          intensity: LiquidGlassSurface
                                              .chromeIntensity,
                                          materialOpacity:
                                              LiquidGlassSurface.chromeOpacity,
                                          backdropGroupKey: backdropGroupKey,
                                          backdropMotion: moving,
                                          child: child!,
                                        ),
                                    child: DecoratedBox(
                                      key: const ValueKey(
                                        'bottom-navigation-search-surface',
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.surfaceChromeFor(
                                          context,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: _DetachedSearchButton(
                                        destination: search,
                                        selected: selectedIndex == search.index,
                                        onTap: () => onDestinationSelected(
                                          search.index,
                                        ),
                                      ),
                                    ),
                                  )
                                : DecoratedBox(
                                    key: const ValueKey(
                                      'bottom-navigation-search-surface',
                                    ),
                                    decoration: BoxDecoration(
                                      color: neutralDockFill,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: neutralDockBorder,
                                        width: 0.9,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: isDark ? 0.45 : 0.12,
                                          ),
                                          blurRadius: 16,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                                    ),
                                    child: _DetachedSearchButton(
                                      destination: search,
                                      selected: selectedIndex == search.index,
                                      onTap: () =>
                                          onDestinationSelected(search.index),
                                    ),
                                  ),
                          ),
                        ],
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      );
    }
    final isDark = theme.brightness == Brightness.dark;
    final visualTheme = appVisualThemeFor(context);
    final isPureBlack = isDark && visualTheme.isPureBlack;
    final content = SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: systemBottomInset),
        child: ConstrainedBox(
          key: const ValueKey('bottom-navigation-content'),
          constraints: BoxConstraints(
            minHeight: baseHeight(glassyCompact: glassyCompact),
          ),
          child: navigationItems,
        ),
      ),
    );
    final navGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: isDark
          ? isPureBlack
                ? const [
                    Color(0x00000000),
                    Color(0xE6000000),
                    Color(0xFF000000),
                  ]
                : const [
                    Color(0x0008090C),
                    Color(0xCC07080B),
                    Color(0xF8040507),
                  ]
          : const [
              Color(0x00FFFFFF),
              Color(0xD8F5F6F8),
              Color(0xFAF0F2F5),
            ],
      stops: const [0.0, 0.42, 1.0],
    );
    if (!glassyCompact && !transparent) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: isPureBlack
              ? Colors.black
              : AppColors.surfaceChromeFor(context, accentTintAlpha: 0.06),
          border: Border(
            top: BorderSide(
              color: isPureBlack
                  ? const Color(0xFF141414)
                  : theme.colorScheme.outlineVariant,
            ),
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: navGradient),
          child: content,
        ),
      );
    }

    final surface = DecoratedBox(
      key: const ValueKey('bottom-navigation-surface'),
      decoration: BoxDecoration(
        color: isPureBlack
            ? Colors.black.withValues(alpha: transparent ? 0.65 : 0.94)
            : AppColors.surfaceChromeFor(
                context,
                accentModeAlpha: 0.86,
                transparentDarkAlpha: 0.42,
                transparentLightAlpha: 0.5,
                accentTintAlpha: transparent ? 0.05 : 0.06,
              ),
        border: Border(
          top: BorderSide(
            color: isPureBlack
                ? const Color(0xFF141414)
                : theme.colorScheme.outlineVariant,
          ),
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: navGradient),
        child: content,
      ),
    );
    if (AppPlatform.isAndroid) {
      return ClipRect(
        key: const ValueKey('bottom-navigation-glass'),
        child: surface,
      );
    }
    return ClipRect(
      key: const ValueKey('bottom-navigation-glass'),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: transparent ? 14 : 16,
          sigmaY: transparent ? 14 : 16,
        ),
        child: surface,
      ),
    );
  }
}

/// One persistent convex lens shared by the navigation items.
///
/// The painted highlights remain cached while a tightly clipped, real
/// refractive lens samples both the backdrop and navigation controls. Its fixed
/// maximum viewport avoids resizing a live texture during the growth animation.
class _LiquidNavigationSelectionLayer extends StatefulWidget {
  const _LiquidNavigationSelectionLayer({
    super.key,
    required this.selectedOrdinal,
    required this.itemCount,
    required this.transitionDuration,
    required this.child,
    this.useGlassMaterial = true,
    this.onOrdinalSelected,
  });

  final int selectedOrdinal;
  final int itemCount;
  final Duration transitionDuration;
  final Widget child;
  final bool useGlassMaterial;
  final ValueChanged<int>? onOrdinalSelected;

  @override
  State<_LiquidNavigationSelectionLayer> createState() =>
      _LiquidNavigationSelectionLayerState();
}

class _LiquidNavigationSelectionLayerState
    extends State<_LiquidNavigationSelectionLayer>
    with SingleTickerProviderStateMixin {
  static const _activeScale = 1.22;
  late int _lastVisibleOrdinal;
  late final AnimationController _pressGrowth;
  final _dragOrdinal = ValueNotifier<double?>(null);
  int? _pointer;
  bool _dragging = false;

  @override
  void dispose() {
    _pressGrowth.dispose();
    _dragOrdinal.dispose();
    super.dispose();
  }

  void _beginInteraction(PointerDownEvent event) {
    if (_pointer != null ||
        widget.onOrdinalSelected == null ||
        event.buttons != kPrimaryButton) {
      return;
    }
    _pointer = event.pointer;
  }

  void _updateDrag(Offset position, double slotWidth) {
    if (_pointer == null) return;
    if (!_dragging) {
      setState(() => _dragging = true);
      if (widget.transitionDuration != Duration.zero) _pressGrowth.forward();
    }
    // Only the small transform subtree observes pointer motion. The tabs,
    // labels, glass shader and retained lens paint do not rebuild per event.
    _dragOrdinal.value = (position.dx / slotWidth - 0.5).clamp(
      0.0,
      widget.itemCount - 1.0,
    );
  }

  void _endInteraction({bool commit = false}) {
    if (_pointer == null) return;
    _pointer = null;
    if (!_dragging) return;
    final ordinal = commit && _dragging ? _dragOrdinal.value?.round() : null;
    setState(() {
      _dragging = false;
      _dragOrdinal.value = null;
    });
    if (widget.transitionDuration == Duration.zero) {
      _pressGrowth.value = 0;
    } else {
      _pressGrowth.reverse();
    }
    if (ordinal != null) widget.onOrdinalSelected?.call(ordinal);
  }

  @override
  void initState() {
    super.initState();
    _lastVisibleOrdinal = math.max(0, widget.selectedOrdinal);
    _pressGrowth = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      reverseDuration: const Duration(milliseconds: 180),
    );
  }

  @override
  void didUpdateWidget(_LiquidNavigationSelectionLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedOrdinal >= 0) {
      _lastVisibleOrdinal = widget.selectedOrdinal;
    }
    if (widget.itemCount != oldWidget.itemCount ||
        widget.onOrdinalSelected == null) {
      _pointer = null;
      _dragging = false;
      _dragOrdinal.value = null;
      _pressGrowth.value = 0;
    }
    if (widget.transitionDuration == Duration.zero) _pressGrowth.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount <= 0) {
      return widget.child;
    }
    final reducedMotion = widget.transitionDuration == Duration.zero;
    final travelDuration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final fadeDuration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final colors = Theme.of(context).colorScheme;
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;

    return LayoutBuilder(
      builder: (context, constraints) {
        final slotWidth = constraints.maxWidth / widget.itemCount;
        final ordinal = _lastVisibleOrdinal.clamp(0, widget.itemCount - 1);
        final compatibleBlendMode = switch (Theme.of(context).platform) {
          TargetPlatform.android || TargetPlatform.windows => true,
          _ => false,
        };
        final paintedLens = widget.useGlassMaterial
            ? CustomPaint(
                key: const ValueKey('bottom-navigation-selection-lens'),
                painter: _LiquidNavigationSelectionPainter(
                  brightness: colors.brightness,
                  accent: colors.primary,
                  highContrast: highContrast,
                  useCompatibleBlendMode: compatibleBlendMode,
                ),
                child: const SizedBox.expand(),
              )
            : DecoratedBox(
                key: const ValueKey('bottom-navigation-selection-lens'),
                decoration: BoxDecoration(
                  color: colors.brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.11)
                      : Colors.black.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const SizedBox.expand(),
              );
        final lens = AnimatedOpacity(
          key: const ValueKey('bottom-navigation-selection-lens-opacity'),
          opacity: widget.selectedOrdinal >= 0 || _dragging ? 1 : 0,
          duration: fadeDuration,
          curve: Curves.easeOutCubic,
          child: IgnorePointer(
            // Src-over optics can retain the complete shadow and
            // gradients while only their composited position changes. Other
            // platforms retain direct paint: soft-light depends on the live
            // destination and must not be cached against transparent pixels.
            child: compatibleBlendMode
                ? RepaintBoundary(child: paintedLens)
                : paintedLens,
          ),
        );
        Widget refractedLens(Size base, double scale, Widget highlight) =>
            Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -base.width * (_activeScale - 1) / 2 - 1,
                  top: -base.height * (_activeScale - 1) * 0.7 - 1,
                  width: base.width * _activeScale + 2,
                  height: base.height * _activeScale + 2,
                  child: IgnorePointer(
                    child: LiquidGlassRefractiveLens(
                      baseSize: base,
                      scale: scale,
                      maxScale: _activeScale,
                      // Taps only translate the retained highlight. Capture
                      // and refract the backdrop while dragging and settling.
                      enabled:
                          !reducedMotion &&
                          (_dragging || _pressGrowth.value > 0),
                    ),
                  ),
                ),
                Transform.scale(
                  key: const ValueKey('bottom-navigation-selection-lens-scale'),
                  scale: scale,
                  alignment: const Alignment(0, 0.4),
                  child: highlight,
                ),
              ],
            );
        final selection = Stack(
          key: const ValueKey('bottom-navigation-selection-stack'),
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            // Paint the controls once, before the live lens, so its backdrop
            // includes their actual glyphs. Only pixels covered by the droplet
            // are refracted; the rest of the row and its hit targets stay put.
            // Do not repaint a second, undistorted copy above the filter.
            ClipRRect(
              key: const ValueKey('bottom-navigation-refracted-controls'),
              borderRadius: BorderRadius.circular(34),
              child: widget.child,
            ),
            if (widget.itemCount == 1)
              Positioned(
                key: const ValueKey(
                  'bottom-navigation-selection-lens-position',
                ),
                left: 3,
                top: 2,
                right: 3,
                bottom: 2,
                child: refractedLens(
                  Size(
                    math.max(0, constraints.maxWidth - 6),
                    math.max(0, constraints.maxHeight - 4),
                  ),
                  1,
                  lens,
                ),
              )
            else
              ValueListenableBuilder<double?>(
                valueListenable: _dragOrdinal,
                // Travel only changes this retained subtree's transform.
                // Growth and refraction have their own clock, active only
                // while dragging and during its release animation.
                child: AnimatedBuilder(
                  animation: _pressGrowth,
                  child: lens,
                  builder: (context, child) => refractedLens(
                    Size(
                      math.max(0, slotWidth - 6),
                      math.max(0, constraints.maxHeight - 4),
                    ),
                    1 +
                        Curves.easeOutCubic.transform(_pressGrowth.value) *
                            (_activeScale - 1),
                    child!,
                  ),
                ),
                builder: (context, dragOrdinal, child) =>
                    TweenAnimationBuilder<double>(
                      key: const ValueKey(
                        'bottom-navigation-selection-lens-position',
                      ),
                      tween: Tween<double>(
                        end: slotWidth * (dragOrdinal ?? ordinal) + 3,
                      ),
                      duration: dragOrdinal != null
                          ? Duration.zero
                          : travelDuration,
                      curve: Curves.easeOutQuart,
                      child: child,
                      builder: (context, left, child) => Positioned(
                        left: 0,
                        top: 2,
                        bottom: 2,
                        width: math.max(0, slotWidth - 6),
                        child: Transform.translate(
                          offset: Offset(left, 0),
                          child: child,
                        ),
                      ),
                    ),
              ),
          ],
        );
        if (widget.onOrdinalSelected == null || slotWidth <= 0) {
          return selection;
        }
        return Listener(
          onPointerDown: _beginInteraction,
          onPointerUp: (event) {
            if (event.pointer != _pointer) return;
            _endInteraction(
              commit:
                  event.localPosition.dy >= -12 &&
                  event.localPosition.dy <= constraints.maxHeight + 12,
            );
          },
          onPointerCancel: (event) {
            if (event.pointer == _pointer) _endInteraction();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (details) =>
                _updateDrag(details.localPosition, slotWidth),
            onHorizontalDragUpdate: (details) =>
                _updateDrag(details.localPosition, slotWidth),
            onHorizontalDragCancel: _endInteraction,
            child: selection,
          ),
        );
      },
    );
  }
}

class _LiquidNavigationSelectionPainter extends CustomPainter {
  const _LiquidNavigationSelectionPainter({
    required this.brightness,
    required this.accent,
    required this.highContrast,
    required this.useCompatibleBlendMode,
  });

  final Brightness brightness;
  final Color accent;
  final bool highContrast;
  final bool useCompatibleBlendMode;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dark = brightness == Brightness.dark;
    final contrast =
        (highContrast ? 1.25 : 1.0) *
        LiquidGlassSurface.chromeOpacity *
        LiquidGlassSurface.chromeIntensity;
    final opticalBlendMode = useCompatibleBlendMode
        ? BlendMode.srcOver
        : BlendMode.softLight;
    final bounds = (Offset.zero & size).deflate(0.75);
    final radius = BorderRadius.circular(bounds.height / 2);
    final shape = radius.toRSuperellipse(bounds);
    final shadowBounds = bounds.shift(const Offset(0, 1.5));

    canvas.drawRSuperellipse(
      radius.toRSuperellipse(shadowBounds),
      Paint()
        ..color = Colors.black.withValues(
          alpha: ((dark ? 0.19 : 0.11) * contrast).clamp(0.0, 0.26),
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 4.5),
    );
    canvas.drawRSuperellipse(
      shape,
      Paint()
        ..blendMode = opticalBlendMode
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.15 : 0.2),
            Colors.transparent,
            Colors.black.withValues(alpha: dark ? 0.11 : 0.065),
            Colors.white.withValues(alpha: dark ? 0.075 : 0.1),
          ],
          stops: const [0, 0.3, 0.72, 1],
        ).createShader(bounds),
    );
    canvas.drawRSuperellipse(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = highContrast ? 1.35 : 1.0
        ..blendMode = opticalBlendMode
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.66 : 0.74),
            accent.withValues(alpha: dark ? 0.14 : 0.1),
            Colors.white.withValues(alpha: dark ? 0.42 : 0.52),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(bounds),
    );
    final innerBounds = bounds.deflate(1.5);
    if (!innerBounds.isEmpty) {
      canvas.drawRSuperellipse(
        BorderRadius.circular(
          innerBounds.height / 2,
        ).toRSuperellipse(innerBounds),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.65
          ..blendMode = opticalBlendMode
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: dark ? 0.18 : 0.12),
              Colors.transparent,
              Colors.black.withValues(alpha: dark ? 0.13 : 0.08),
            ],
            stops: const [0, 0.56, 1],
          ).createShader(innerBounds),
      );
    }
  }

  @override
  bool shouldRepaint(_LiquidNavigationSelectionPainter oldDelegate) =>
      oldDelegate.brightness != brightness ||
      oldDelegate.accent != accent ||
      oldDelegate.highContrast != highContrast ||
      oldDelegate.useCompatibleBlendMode != useCompatibleBlendMode;
}

class _DetachedSearchButton extends StatelessWidget {
  const _DetachedSearchButton({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final _AppDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final animatedIcon = TweenAnimationBuilder<double>(
      key: ValueKey('bottom-navigation-selection-${destination.index}'),
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => Transform.scale(
        key: ValueKey('bottom-navigation-icon-scale-${destination.index}'),
        scale: lerpDouble(1, 1.12, value)!,
        child: InutilIcon(
          destination.glyph,
          size: 26,
          filled: selected,
          color: Color.lerp(colors.onSurfaceVariant, colors.primary, value),
        ),
      ),
    );
    final hoverTarget = LiquidGlassHoverTarget(
      key: ValueKey('bottom-navigation-hover-glass-${destination.index}'),
      borderRadius: BorderRadius.circular(32),
      intensity: 0.72,
      // An Android emulator reports the host cursor as a mouse and can leave
      // this droplet latched over a single item. That extra rim intersects the
      // parent capsule and makes one cap look thicker than the Search orb.
      enabled: _supportsNavigationHover(context),
      child: Center(child: animatedIcon),
    );
    return Tooltip(
      message: destination.label,
      excludeFromSemantics: true,
      child: Semantics(
        key: const ValueKey('bottom-navigation-detached-search'),
        label: destination.label,
        button: true,
        selected: selected,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('bottom-navigation-item-${destination.index}'),
          onTap: onTap,
          customBorder: const CircleBorder(),
          splashFactory: NoSplash.splashFactory,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return colors.primary.withValues(alpha: 0.12);
            }
            return Colors.transparent;
          }),
          child: hoverTarget,
        ),
      ),
    );
  }
}

class _BottomNavigationItem extends StatelessWidget {
  const _BottomNavigationItem({
    required this.destinationIndex,
    required this.glyph,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.liquidGlass,
    this.semanticsKey,
    this.semanticsHint,
    this.semanticsExpanded,
    this.iconOnly = false,
  });

  final int destinationIndex;
  final InutilGlyph glyph;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool liquidGlass;
  final Key? semanticsKey;
  final String? semanticsHint;
  final bool? semanticsExpanded;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = colors.primary;
    final inactive = colors.onSurfaceVariant.withValues(alpha: 0.72);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final animatedSelection = TweenAnimationBuilder<double>(
      key: ValueKey('bottom-navigation-selection-$destinationIndex'),
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        final foreground = Color.lerp(inactive, active, value)!;
        if (iconOnly) {
          return Center(
            child: Transform.scale(
              key: ValueKey('bottom-navigation-icon-scale-$destinationIndex'),
              scale: lerpDouble(1, 1.12, value)!,
              child: InutilIcon(
                glyph,
                color: foreground,
                size: 26,
                filled: selected,
              ),
            ),
          );
        }
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Colors.transparent,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.scale(
                key: ValueKey('bottom-navigation-icon-scale-$destinationIndex'),
                scale: lerpDouble(1, 1.12, value)!,
                child: InutilIcon(
                  glyph,
                  color: foreground,
                  size: 25,
                  filled: value > 0.5,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall!.copyWith(
                  color: foreground,
                  fontSize: 11.2,
                  letterSpacing: 0.1,
                  fontWeight: FontWeight.lerp(
                    FontWeight.w500,
                    FontWeight.w800,
                    value,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: lerpDouble(0, 16, value)!,
                height: 2.5,
                decoration: BoxDecoration(
                  color: active.withValues(alpha: value),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ],
          ),
        );
      },
    );
    final scaledSelection = liquidGlass
        ? MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.35,
            child: animatedSelection,
          )
        : animatedSelection;
    final item = liquidGlass
        ? LiquidGlassHoverTarget(
            key: ValueKey('bottom-navigation-hover-glass-$destinationIndex'),
            borderRadius: BorderRadius.circular(iconOnly ? 32 : 22),
            intensity: 0.72,
            // Bottom navigation is touch chrome on Android, including when it
            // is hosted by an emulator with a desktop mouse attached. Keeping
            // hover droplets desktop-only leaves every mobile edge on the
            // same single LiquidGlassSurface.
            enabled: _supportsNavigationHover(context),
            child: scaledSelection,
          )
        : scaledSelection;
    final control = InkWell(
      key: ValueKey('bottom-navigation-item-$destinationIndex'),
      onTap: onTap,
      borderRadius: iconOnly ? null : BorderRadius.circular(appNavItemRadius),
      customBorder: iconOnly ? const CircleBorder() : null,
      splashFactory: liquidGlass ? NoSplash.splashFactory : null,
      overlayColor: liquidGlass
          ? WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return active.withValues(alpha: 0.12);
              }
              return Colors.transparent;
            })
          : null,
      child: item,
    );
    if (!liquidGlass) {
      return control;
    }
    final semantics = Semantics(
      key:
          semanticsKey ??
          ValueKey('bottom-navigation-primary-destination-$destinationIndex'),
      label: label,
      hint: semanticsHint,
      button: true,
      selected: selected,
      expanded: semanticsExpanded,
      onTap: onTap,
      excludeSemantics: true,
      child: control,
    );
    if (!iconOnly) {
      return semantics;
    }
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: semantics,
    );
  }
}

class _SideNavigation extends StatelessWidget {
  const _SideNavigation({
    required this.selectedIndex,
    required this.dimPlaybackBackground,
    required this.transitionDuration,
    required this.onSelected,
    required this.destinations,
    this.showNowPlayingToggle = false,
    this.nowPlayingRailOpen = false,
    this.onToggleNowPlayingRail,
  });

  final int selectedIndex;
  final bool dimPlaybackBackground;
  final Duration transitionDuration;
  final ValueChanged<int> onSelected;
  final List<_AppDestination> destinations;
  final bool showNowPlayingToggle;
  final bool nowPlayingRailOpen;
  final VoidCallback? onToggleNowPlayingRail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final transparent = surfaceMode.usesBackdrop;
    final liquidGlass = surfaceMode.isLiquidGlass;
    const liquidRadius = BorderRadius.horizontal(right: Radius.circular(28));
    final surface = AnimatedContainer(
      key: const ValueKey('side-navigation-surface'),
      duration: transitionDuration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: AppColors.surfaceChromeFor(
          context,
          accentModeAlpha: dimPlaybackBackground ? 0.72 : 0.9,
          transparentDarkAlpha: dimPlaybackBackground ? 0.28 : 0.34,
          transparentLightAlpha: dimPlaybackBackground ? 0.34 : 0.42,
          accentTintAlpha: transparent ? 0.05 : 0.06,
        ),
        border: liquidGlass
            ? null
            : Border(
                right: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
        borderRadius: liquidGlass ? liquidRadius : null,
      ),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: 248,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 20, 18, 26),
                child: _SideNavigationBrand(),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: destinations.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final destination = destinations[index];
                    return _SideNavigationItem(
                      destinationIndex: destination.index,
                      glyph: destination.glyph,
                      label: destination.label,
                      selected: selectedIndex == destination.index,
                      onTap: () => onSelected(destination.index),
                    );
                  },
                ),
              ),
              if (showNowPlayingToggle && onToggleNowPlayingRail != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 92),
                  child: InkWell(
                    key: const ValueKey('side-navigation-now-playing-toggle'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: onToggleNowPlayingRail,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: nowPlayingRailOpen
                            ? const Color(0xFF1ED760).withValues(alpha: 0.14)
                            : AppColors.cardSurfaceFor(context),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: nowPlayingRailOpen
                              ? const Color(0xFF1ED760).withValues(alpha: 0.36)
                              : AppColors.cardBorderFor(context),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.movie_filter_rounded,
                            size: 18,
                            color: nowPlayingRailOpen
                                ? const Color(0xFF1ED760)
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Ahora suena · Canvas',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: nowPlayingRailOpen
                                    ? const Color(0xFF1ED760)
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (surfaceMode.isLiquidGlass) {
      return LiquidGlassSurface(
        key: const ValueKey('side-navigation-liquid-glass'),
        borderRadius: liquidRadius,
        blurSigma: 8,
        intensity: 1,
        edgeTreatment: LiquidGlassEdgeTreatment.none,
        child: surface,
      );
    }
    final blurSigma = !AppPlatform.isFlutterTest && AppPlatform.isLinux
        ? (transparent ? 9.0 : 12.0)
        : (transparent ? 18.0 : 32.0);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: surface,
      ),
    );
  }
}

class _SideNavigationItem extends StatelessWidget {
  const _SideNavigationItem({
    required this.destinationIndex,
    required this.glyph,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final int destinationIndex;
  final InutilGlyph glyph;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = Theme.of(context).colorScheme.primary;
    final inactive = Theme.of(context).colorScheme.onSurfaceVariant;
    final itemBorderRadius = BorderRadius.circular(10);
    final liquidGlass = AppColors.surfaceBackgroundModeFor(
      context,
    ).isLiquidGlass;
    final selectedSurface = liquidGlass
        ? Colors.transparent
        : AppColors.cardSurfaceFor(context);
    final selectedBorder = liquidGlass
        ? Colors.transparent
        : AppColors.cardBorderFor(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final animatedSelection = TweenAnimationBuilder<double>(
      key: ValueKey('side-navigation-selection-$destinationIndex'),
      tween: Tween<double>(end: selected ? 1 : 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        final foreground = Color.lerp(inactive, active, value)!;
        return Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: Color.lerp(Colors.transparent, selectedSurface, value),
            borderRadius: itemBorderRadius,
            border: Border.all(
              color: Color.lerp(Colors.transparent, selectedBorder, value)!,
            ),
          ),
          child: Row(
            children: [
              Transform.scale(
                key: ValueKey('side-navigation-icon-scale-$destinationIndex'),
                scale: lerpDouble(1, 1.12, value)!,
                child: InutilIcon(
                  glyph,
                  color: foreground,
                  size: 25,
                  filled: value > 0.5,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall!.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.lerp(
                      FontWeight.w700,
                      FontWeight.w900,
                      value,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    final item = liquidGlass
        ? LiquidGlassHoverTarget(
            key: ValueKey('side-navigation-hover-glass-$destinationIndex'),
            borderRadius: BorderRadius.circular(16),
            intensity: 0.7,
            child: animatedSelection,
          )
        : animatedSelection;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('side-navigation-item-$destinationIndex'),
        onTap: onTap,
        borderRadius: itemBorderRadius,
        hoverColor: liquidGlass ? Colors.transparent : const Color(0x12080A08),
        focusColor: const Color(0x18080A08),
        highlightColor: liquidGlass
            ? Colors.transparent
            : const Color(0x22080A08),
        splashFactory: liquidGlass ? NoSplash.splashFactory : null,
        child: item,
      ),
    );
  }
}

class _SideNavigationBrand extends StatelessWidget {
  const _SideNavigationBrand();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const InutilLogo(size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              AppConstants.appName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              strutStyle: const StrutStyle(
                fontSize: 14,
                height: 1.1,
                forceStrutHeight: true,
              ),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontSize: 15,
                height: 1.1,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersistentCurrentViews extends StatefulWidget {
  const _PersistentCurrentViews({
    required this.selectedIndex,
    required this.homeIndex,
    required this.searchIndex,
    required this.localIndex,
    required this.playerIndex,
    required this.libraryIndex,
    required this.settingsIndex,
    required this.viewportBottomPadding,
    required this.contentBottomPadding,
    required this.playerTransitionDuration,
    required this.playerReverseTransitionDuration,
    required this.playerTransitionActive,
    required this.enablePlayerCapsuleMorph,
    required this.miniPlayerMorphHeight,
    required this.miniPlayerMorphBottomOffset,
    required this.miniPlayerMorphHorizontalInset,
    required this.miniPlayerMorphBorderRadius,
    required this.libraryNavigationController,
    required this.localMusicNavigationController,
    required this.settingsNavigationController,
    required this.playerStyle,
    required this.playerArtworkStyle,
    required this.animatedArtworkEnabled,
    required this.spotifyCanvasEnabled,
    required this.appleAnimatedArtworkEnabled,
    required this.onOpenPlayer,
    required this.onCollapsePlayer,
    required this.onOpenSearch,
    required this.onAddRemoteTracksToPlaylist,
  });

  final int selectedIndex;
  final int homeIndex;
  final int searchIndex;
  final int localIndex;
  final int playerIndex;
  final int libraryIndex;
  final int settingsIndex;
  final double viewportBottomPadding;
  final double contentBottomPadding;
  final Duration playerTransitionDuration;
  final Duration playerReverseTransitionDuration;
  final bool playerTransitionActive;
  final bool enablePlayerCapsuleMorph;
  final double miniPlayerMorphHeight;
  final double miniPlayerMorphBottomOffset;
  final double miniPlayerMorphHorizontalInset;
  final double miniPlayerMorphBorderRadius;
  final LibraryNavigationController libraryNavigationController;
  final LocalMusicNavigationController localMusicNavigationController;
  final SettingsNavigationController settingsNavigationController;
  final PlayerStyle playerStyle;
  final PlayerArtworkStyle playerArtworkStyle;
  final bool animatedArtworkEnabled;
  final bool spotifyCanvasEnabled;
  final bool appleAnimatedArtworkEnabled;
  final VoidCallback onOpenPlayer;
  final VoidCallback onCollapsePlayer;
  final VoidCallback onOpenSearch;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  // Compare inputs, not widgets or descendants. Inherited themes/locales and
  // Riverpod updates still reach each page normally, while chrome-only shell
  // updates can keep the exact same child widget instance.
  Object get configuration => (
    selectedIndex,
    homeIndex,
    searchIndex,
    localIndex,
    playerIndex,
    libraryIndex,
    settingsIndex,
    viewportBottomPadding,
    contentBottomPadding,
    playerTransitionDuration,
    playerReverseTransitionDuration,
    playerTransitionActive,
    enablePlayerCapsuleMorph,
    libraryNavigationController,
    localMusicNavigationController,
    settingsNavigationController,
    playerStyle,
    playerArtworkStyle,
    animatedArtworkEnabled,
    spotifyCanvasEnabled,
    appleAnimatedArtworkEnabled,
    onOpenPlayer,
    onCollapsePlayer,
    onOpenSearch,
    onAddRemoteTracksToPlaylist,
  );

  @override
  State<_PersistentCurrentViews> createState() =>
      _PersistentCurrentViewsState();
}

class _PersistentCurrentViewsState extends State<_PersistentCurrentViews> {
  late final Set<int> _visitedIndexes = {widget.selectedIndex};
  final _homeContent = _PersistentViewContentCache();
  final _searchContent = _PersistentViewContentCache();
  final _localContent = _PersistentViewContentCache();
  final _libraryContent = _PersistentViewContentCache();
  final _settingsContent = _PersistentViewContentCache();
  late final bool _playerWasInitialDestination;
  late bool _playerVisuallyCoversBrowsing =
      widget.selectedIndex == widget.playerIndex;
  Timer? _playerTransitionMilestoneTimer;
  int? _playerTransitionOriginIndex;
  int _tabTransitionDirection = 1;

  @override
  void initState() {
    super.initState();
    _playerWasInitialDestination = widget.selectedIndex == widget.playerIndex;
    if (!_playerWasInitialDestination &&
        AppPlatform.isMobileTargetPlatform(defaultTargetPlatform)) {
      // Construct the full player after the first visible frame. Its artwork
      // can then decode while the user is still browsing instead of during
      // the first mini-player expansion.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _visitedIndexes.contains(widget.playerIndex)) {
          return;
        }
        setState(() => _visitedIndexes.add(widget.playerIndex));
      });
    }
  }

  @override
  void didUpdateWidget(covariant _PersistentCurrentViews oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visitedIndexes.add(widget.selectedIndex);
    if (widget.selectedIndex != oldWidget.selectedIndex &&
        widget.selectedIndex != widget.playerIndex &&
        oldWidget.selectedIndex != widget.playerIndex) {
      _tabTransitionDirection =
          widget.selectedIndex > oldWidget.selectedIndex ? 1 : -1;
    }
    if (widget.selectedIndex != oldWidget.selectedIndex &&
        (widget.selectedIndex == widget.playerIndex ||
            oldWidget.selectedIndex == widget.playerIndex)) {
      _playerTransitionOriginIndex = oldWidget.selectedIndex;
      _schedulePlayerTransitionMilestone();
    }
    if (!widget.playerTransitionActive) {
      _playerTransitionMilestoneTimer?.cancel();
      _playerTransitionMilestoneTimer = null;
      _playerVisuallyCoversBrowsing =
          widget.selectedIndex == widget.playerIndex;
      _playerTransitionOriginIndex = null;
    }
  }

  void _schedulePlayerTransitionMilestone() {
    _playerTransitionMilestoneTimer?.cancel();
    _playerTransitionMilestoneTimer = null;
    final enteringPlayer = widget.selectedIndex == widget.playerIndex;
    if (!widget.playerTransitionActive) {
      _playerVisuallyCoversBrowsing = enteringPlayer;
      return;
    }

    // Match a maintained route: browsing remains rendered beneath the full
    // player while it enters and is revealed immediately when it reverses.
    _playerVisuallyCoversBrowsing = !enteringPlayer;
    final delay = enteringPlayer
        ? widget.playerTransitionDuration
        : Duration.zero;
    if (delay == Duration.zero) {
      _playerVisuallyCoversBrowsing = enteringPlayer;
      return;
    }
    _playerTransitionMilestoneTimer = Timer(delay, () {
      _playerTransitionMilestoneTimer = null;
      if (mounted) {
        setState(() => _playerVisuallyCoversBrowsing = enteringPlayer);
      }
    });
  }

  @override
  void dispose() {
    _playerTransitionMilestoneTimer?.cancel();
    super.dispose();
  }

  bool _isBrowsingViewSelected(int index) {
    final awaitingExitFade =
        widget.playerTransitionActive &&
        _playerTransitionOriginIndex == widget.playerIndex &&
        _playerVisuallyCoversBrowsing;
    return widget.selectedIndex == index && !awaitingExitFade;
  }

  bool _keepBrowsingViewVisible(int index) {
    return widget.playerTransitionActive &&
        widget.selectedIndex == widget.playerIndex &&
        _playerTransitionOriginIndex == index &&
        !_playerVisuallyCoversBrowsing;
  }

  bool _switchBrowsingViewImmediately(int index) {
    return widget.selectedIndex == widget.playerIndex ||
        (widget.playerTransitionActive && widget.selectedIndex == index);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_visitedIndexes.contains(widget.homeIndex))
          _PersistentViewSlot(
            key: const ValueKey('home-view'),
            selected: _isBrowsingViewSelected(widget.homeIndex),
            keepVisible: _keepBrowsingViewVisible(widget.homeIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.homeIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _homeContent.resolve(
              (
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.onAddRemoteTracksToPlaylist,
              ),
              () => _HomeView(
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.searchIndex))
          _PersistentViewSlot(
            key: const ValueKey('search-view'),
            selected: _isBrowsingViewSelected(widget.searchIndex),
            keepVisible: _keepBrowsingViewVisible(widget.searchIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.searchIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _searchContent.resolve(
              (
                widget.selectedIndex == widget.searchIndex,
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.onAddRemoteTracksToPlaylist,
              ),
              () => SearchView(
                active: widget.selectedIndex == widget.searchIndex,
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                onAddToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.localIndex))
          _PersistentViewSlot(
            key: const ValueKey('local-view'),
            selected: _isBrowsingViewSelected(widget.localIndex),
            keepVisible: _keepBrowsingViewVisible(widget.localIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.localIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _localContent.resolve(
              (
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.localMusicNavigationController,
              ),
              () => LocalMusicPanel(
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                navigationController: widget.localMusicNavigationController,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.libraryIndex))
          _PersistentViewSlot(
            key: const ValueKey('library-view'),
            selected: _isBrowsingViewSelected(widget.libraryIndex),
            keepVisible: _keepBrowsingViewVisible(widget.libraryIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.libraryIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _libraryContent.resolve(
              (
                widget.contentBottomPadding,
                widget.onOpenPlayer,
                widget.libraryNavigationController,
              ),
              () => LibraryPanel(
                bottomContentPadding: widget.contentBottomPadding,
                onOpenPlayer: widget.onOpenPlayer,
                navigationController: widget.libraryNavigationController,
              ),
            ),
          ),
        if (_visitedIndexes.contains(widget.settingsIndex))
          _PersistentViewSlot(
            key: const ValueKey('settings-view'),
            selected: _isBrowsingViewSelected(widget.settingsIndex),
            keepVisible: _keepBrowsingViewVisible(widget.settingsIndex),
            instantVisibilityChange: _switchBrowsingViewImmediately(
              widget.settingsIndex,
            ),
            transitionDirection: _tabTransitionDirection,
            bottomPadding: widget.viewportBottomPadding,
            child: _settingsContent.resolve(
              (
                widget.contentBottomPadding,
                widget.selectedIndex == widget.settingsIndex,
                widget.settingsNavigationController,
              ),
              () => SettingsPanel(
                bottomContentPadding: widget.contentBottomPadding,
                active: widget.selectedIndex == widget.settingsIndex,
                navigationController: widget.settingsNavigationController,
              ),
            ),
          ),
        // The player is the transition foreground. Keeping it last lets the
        // outgoing browsing view remain perfectly still underneath, just as
        // it does while the Lyrics route enters and leaves.
        if (_visitedIndexes.contains(widget.playerIndex))
          _PersistentViewSlot(
            key: const ValueKey('player-view'),
            selected: widget.selectedIndex == widget.playerIndex,
            bottomPadding: 0,
            transitionStyle: _PersistentViewTransitionStyle.player,
            transitionDuration: widget.playerTransitionDuration,
            reverseTransitionDuration: widget.playerReverseTransitionDuration,
            keepTickerEnabled: widget.playerTransitionActive,
            animateInitialEntry: !_playerWasInitialDestination,
            enableCapsuleMorph: widget.enablePlayerCapsuleMorph,
            morphOriginHeight: widget.miniPlayerMorphHeight,
            morphOriginBottomOffset: widget.miniPlayerMorphBottomOffset,
            morphOriginHorizontalInset: widget.miniPlayerMorphHorizontalInset,
            morphOriginBorderRadius: widget.miniPlayerMorphBorderRadius,
            child: _MobilePlaybackSystemBars(
              playerVisible: true,
              regionKey: const ValueKey('player-status-bar-style'),
              child: PlayerPanel(
                active:
                    widget.selectedIndex == widget.playerIndex ||
                    widget.playerTransitionActive,
                transitioning: widget.playerTransitionActive,
                onOpenSearch: widget.onOpenSearch,
                onCollapse: widget.onCollapsePlayer,
                // Keep the dark artwork backdrop scoped to the player. The
                // navigation and queue remain on the surrounding app theme.
                drawBackground: true,
                style: widget.playerStyle,
                artworkStyle: widget.playerArtworkStyle,
                animatedArtworkEnabled: widget.animatedArtworkEnabled,
                spotifyCanvasEnabled: widget.spotifyCanvasEnabled,
                appleAnimatedArtworkEnabled: widget.appleAnimatedArtworkEnabled,
                trackTransitionsEnabled:
                    widget.selectedIndex == widget.playerIndex ||
                    widget.playerTransitionActive,
              ),
            ),
          ),
      ],
    );
  }
}

/// Retains only the latest constructor configuration for one browsing page.
/// Reusing its widget skips parent-driven rebuilds during a tab transition;
/// provider, Theme and MediaQuery dependencies still notify its Element.
class _PersistentViewContentCache {
  Object? _configuration;
  Widget? _content;

  Widget resolve(Object configuration, Widget Function() create) {
    if (_content == null || _configuration != configuration) {
      _configuration = configuration;
      _content = create();
    }
    return _content!;
  }
}

enum _PersistentViewTransitionStyle { tab, player }

class _PersistentViewSlot extends StatefulWidget {
  const _PersistentViewSlot({
    required this.selected,
    required this.bottomPadding,
    required this.child,
    this.transitionStyle = _PersistentViewTransitionStyle.tab,
    this.transitionDuration,
    this.reverseTransitionDuration,
    this.transitionDirection = 1,
    this.keepTickerEnabled = false,
    this.animateInitialEntry = true,
    this.keepVisible = false,
    this.instantVisibilityChange = false,
    this.enableCapsuleMorph = false,
    this.morphOriginHeight = 72.0,
    this.morphOriginBottomOffset = 82.0,
    this.morphOriginHorizontalInset = 8.0,
    this.morphOriginBorderRadius = 32.0,
    super.key,
  });

  final bool selected;
  final double bottomPadding;
  final Widget child;
  final _PersistentViewTransitionStyle transitionStyle;
  final Duration? transitionDuration;
  final Duration? reverseTransitionDuration;
  final int transitionDirection;
  final bool keepTickerEnabled;
  final bool animateInitialEntry;
  final bool keepVisible;
  final bool instantVisibilityChange;
  final bool enableCapsuleMorph;
  final double morphOriginHeight;
  final double morphOriginBottomOffset;
  final double morphOriginHorizontalInset;
  final double morphOriginBorderRadius;

  @override
  State<_PersistentViewSlot> createState() => _PersistentViewSlotState();
}

class _PersistentViewSlotState extends State<_PersistentViewSlot>
    with SingleTickerProviderStateMixin {
  bool _hasEntered = false;
  late final AnimationController _tabController;
  int _activeDirection = 1;

  bool get _isPlayerStyle =>
      widget.transitionStyle == _PersistentViewTransitionStyle.player;

  @override
  void initState() {
    super.initState();
    _activeDirection = widget.transitionDirection;
    _tabController = AnimationController(
      vsync: this,
      duration: widget.transitionDuration ?? const Duration(milliseconds: 280),
      reverseDuration:
          widget.reverseTransitionDuration ?? const Duration(milliseconds: 220),
      value: widget.selected && !widget.animateInitialEntry ? 1.0 : 0.0,
      animationBehavior: AppPlatform.isFlutterTest
          ? AnimationBehavior.normal
          : AnimationBehavior.preserve,
    );
    if (widget.selected) {
      // A player restored as the initial destination has no preceding shell
      // state to transition from. Mount it fully visible on its first frame.
      if (!widget.animateInitialEntry) {
        _hasEntered = true;
      } else {
        _scheduleEntryAnimation();
      }
    } else {
      _hasEntered = true;
    }
  }

  @override
  void didUpdateWidget(covariant _PersistentViewSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasVisible = oldWidget.selected || oldWidget.keepVisible;
    final nowVisible = widget.selected || widget.keepVisible;
    if (widget.selected && !oldWidget.selected) {
      _activeDirection = widget.transitionDirection;
      if (widget.instantVisibilityChange) {
        _hasEntered = true;
      } else if (!_hasEntered) {
        // Newly mounted destinations still need one hidden frame. A retained
        // destination is already resting at its hidden offset, so changing
        // its target immediately avoids adding a frame of input latency.
        _scheduleEntryAnimation();
      }
    } else if (!widget.selected && oldWidget.selected) {
      _activeDirection = widget.transitionDirection;
    }

    if (!_isPlayerStyle &&
        (wasVisible != nowVisible ||
            widget.instantVisibilityChange !=
                oldWidget.instantVisibilityChange)) {
      _syncTabAnimation(nowVisible);
    }
  }

  void _syncTabAnimation(bool visible) {
    if (_isPlayerStyle) return;
    final disableAnimations =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final enterDuration =
        widget.transitionDuration ?? const Duration(milliseconds: 280);
    final exitDuration =
        widget.reverseTransitionDuration ?? const Duration(milliseconds: 220);
    if (disableAnimations ||
        widget.instantVisibilityChange ||
        enterDuration == Duration.zero) {
      _tabController.value = visible ? 1.0 : 0.0;
    } else if (visible) {
      _tabController.animateTo(
        1.0,
        duration: enterDuration,
        curve: Curves.easeOutCubic,
      );
    } else {
      _tabController.animateTo(
        0.0,
        duration: exitDuration,
        curve: Curves.easeInOutCubic,
      );
    }
  }

  void _scheduleEntryAnimation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _hasEntered = true);
        if (!_isPlayerStyle && (widget.selected || widget.keepVisible)) {
          _syncTabAnimation(true);
        }
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations =
        AppPlatform.isFlutterTest && MediaQuery.disableAnimationsOf(context);
    final stableGlassTabGeometry =
        Theme.of(context).platform == TargetPlatform.android &&
        AppColors.surfaceBackgroundModeFor(context).isLiquidGlass;
    final duration = disableAnimations || widget.instantVisibilityChange
        ? Duration.zero
        : widget.transitionDuration ?? const Duration(milliseconds: 280);
    final reverseDuration = disableAnimations || widget.instantVisibilityChange
        ? Duration.zero
        : widget.reverseTransitionDuration ??
              const Duration(milliseconds: 220);
    final visible = widget.selected || widget.keepVisible;
    final entered = visible && (_hasEntered || disableAnimations);
    if (!_isPlayerStyle && disableAnimations) {
      _tabController.value = entered ? 1.0 : 0.0;
    }
    final playerTransition = _isPlayerStyle;
    final tickerContent = TickerMode(
      enabled: widget.selected || widget.keepTickerEnabled,
      // Browsing pages keep their original safe viewport throughout player
      // transitions. The full player owns only its controls' inset, allowing
      // its artwork background to paint behind the system status bar.
      child: SafeArea(
        top: !playerTransition,
        left: false,
        right: false,
        bottom: false,
        child: widget.child,
      ),
    );
    final transitionedContent = playerTransition
        // Use exactly the same maintained-page motion as Lyrics: the artwork,
        // metadata, bars, and controls travel and fade as one surface.
        ? PlaybackPageVisibilityTransition(
            fadeKey: const ValueKey('player-view-fade-transition'),
            visible: entered,
            duration: duration,
            reverseDuration: reverseDuration,
            animateInitialEntry: widget.animateInitialEntry,
            slideKey: const ValueKey('player-view-slide-transition'),
            repaintBoundaryKey: const ValueKey('player-view-repaint-boundary'),
            enableCapsuleMorph: widget.enableCapsuleMorph,
            morphOriginHeight: widget.morphOriginHeight,
            morphOriginBottomOffset: widget.morphOriginBottomOffset,
            morphOriginHorizontalInset: widget.morphOriginHorizontalInset,
            morphOriginBorderRadius: widget.morphOriginBorderRadius,
            child: tickerContent,
          )
        : AnimatedBuilder(
            animation: _tabController,
            child: RepaintBoundary(child: tickerContent),
            builder: (context, child) {
              final value = _tabController.value;
              final isHidden = !visible && value <= 0.001;
              final slideFactor = stableGlassTabGeometry
                  ? 0.0
                  : (1.0 - value) *
                        (widget.selected ? 0.032 : -0.022) *
                        _activeDirection;
              final scale = stableGlassTabGeometry
                  ? 1.0
                  : lerpDouble(widget.selected ? 0.986 : 0.992, 1.0, value)!;
              return Offstage(
                offstage: isHidden,
                child: Opacity(
                  opacity: value.clamp(0.0, 1.0),
                  child: FractionalTranslation(
                    translation: Offset(slideFactor, 0),
                    child: Transform.scale(scale: scale, child: child),
                  ),
                ),
              );
            },
          );

    return Positioned.fill(
      child: Padding(
        padding: EdgeInsets.only(bottom: widget.bottomPadding),
        child: IgnorePointer(
          ignoring: !widget.selected,
          child: ExcludeFocus(
            excluding: !widget.selected,
            child: ExcludeSemantics(
              excluding: !widget.selected,
              child: transitionedContent,
            ),
          ),
        ),
      ),
    );
  }
}

enum _HomeFeedFilter { all, releases, recent, collections, artists }

class _HomeView extends ConsumerStatefulWidget {
  const _HomeView({
    required this.bottomContentPadding,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final double bottomContentPadding;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  ConsumerState<_HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends ConsumerState<_HomeView> {
  _HomeFeedFilter _filter = _HomeFeedFilter.all;

  String? _resolveUserName() {
    final firebaseProfile = ref.watch(
      inutilAuthProvider.select((auth) {
        final user = auth.currentUser ?? InutilAuthService.instance.currentUser;
        return (
          displayName: user?.displayName.trim(),
          email: user?.email.trim(),
        );
      }),
    );
    final display = firebaseProfile.displayName;
    if (display != null && display.isNotEmpty) return display;
    final ytName = ref.watch(
      youtubeMusicAuthControllerProvider.select(
        (state) => state.profile?.displayName.trim(),
      ),
    );
    if (ytName != null && ytName.isNotEmpty) return ytName;
    final email = firebaseProfile.email;
    if (email != null && email.contains('@')) {
      final prefix = email
          .split('@')
          .first
          .replaceAll(RegExp(r'[0-9._-]+'), ' ')
          .trim();
      if (prefix.isNotEmpty) {
        return prefix[0].toUpperCase() + prefix.substring(1);
      }
    }
    return null;
  }

  Future<void> _openVoiceAndHumSearch() async {
    final track = await showHumSearchSheet(context);
    if (!mounted || track == null) return;
    final playFuture = ref
        .read(playerControllerProvider.notifier)
        .playRemote(
          track,
          queueSourceId: 'voice-search:${track.id}',
        );
    if (!ref.read(listeningRoomServiceProvider).isGuest) {
      widget.onOpenPlayer();
    }
    await playFuture;
  }

  List<HomeRecommendationSection> _applyFilter(
    List<HomeRecommendationSection> sections,
  ) {
    List<HomeRecommendationSection> projectItems(
      bool Function(HomeRecommendationItem item) predicate,
    ) {
      final out = <HomeRecommendationSection>[];
      for (final section in sections) {
        final kept = section.items.where(predicate).toList(growable: false);
        if (kept.isEmpty) continue;
        out.add(
          HomeRecommendationSection.items(
            title: section.title,
            queueSourceId: section.queueSourceId,
            personalizedKind: section.personalizedKind,
            items: kept,
          ),
        );
      }
      return out;
    }

    return switch (_filter) {
      _HomeFeedFilter.all => sections,
      _HomeFeedFilter.releases => const <HomeRecommendationSection>[],
      _HomeFeedFilter.recent =>
        sections.where((s) => s.isContinueListening).toList(growable: false),
      _HomeFeedFilter.collections => projectItems(
        (item) => item is HomeRecommendationCollectionItem,
      ),
      _HomeFeedFilter.artists => projectItems(
        (item) => item is HomeRecommendationArtistItem,
      ),
    };
  }

  Widget _headerActionPill({
    Key? key,
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    return SizedBox.square(
      dimension: 35,
      child: Material(
        color: isDark
            ? visual.chipDark
            : theme.colorScheme.onSurface.withValues(alpha: 0.065),
        shape: const CircleBorder(),
        child: IconButton(
          key: key,
          tooltip: tooltip,
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          iconSize: 18,
          icon: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compactViewport = MediaQuery.sizeOf(context).width < 700;
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visualTheme = appVisualThemeFor(context);
    final history = ref.watch(historyProvider);
    final historyTracks = history.value ?? const <LocalTrack>[];
    final hasHistory = historyTracks.isNotEmpty;
    final recommendationsState = ref.watch(homeRecommendationsProvider);
    final personalizedReleasesState = ref.watch(personalizedReleasesProvider);
    final personalizedReleasesFeed =
        personalizedReleasesState.asData?.value ?? PersonalizedReleasesFeed.empty;
    final showReleasesInAll =
        _filter == _HomeFeedFilter.all && personalizedReleasesFeed.isNotEmpty;
    final showReleasesOnly = _filter == _HomeFeedFilter.releases;
    final tasteSections =
        ref.watch(tasteSeededHomeSectionsProvider).value ??
        const <HomeRecommendationSection>[];
    final baseRecommendations =
        (recommendationsState.value ?? const <HomeRecommendationSection>[])
            .where((section) => !_isHomeMixSection(section, strings))
            .toList(growable: false);
    final recommendations = tasteSections.isEmpty
        ? baseRecommendations
        : <HomeRecommendationSection>[
            ...tasteSections,
            ...baseRecommendations,
          ];
    final filteredRecommendations = _applyFilter(recommendations);
    final currentlyPlayingKey = ref.watch(
      playerControllerProvider.select((state) {
        final snap = state.value;
        final title = snap?.title?.trim() ?? '';
        final artist = snap?.artist?.trim() ?? '';
        if (title.isEmpty || artist.isEmpty) return '';
        return canonicalVisualTrackKey(title, artist);
      }),
    );
    final hasPersonalizedContinue = recommendations.any(
      (section) => section.isContinueListening,
    );
    final quickGridTracks = _dedupeQuickAccessTracks(
      historyTracks,
      columns: compactViewport ? 2 : 3,
      maxItems: 6,
    );
    final showQuickGrid =
        quickGridTracks.length >= 2 &&
        (_filter == _HomeFeedFilter.all || _filter == _HomeFeedFilter.recent);
    final showLegacyHistory =
        hasHistory &&
        !hasPersonalizedContinue &&
        (_filter == _HomeFeedFilter.all || _filter == _HomeFeedFilter.recent);
    final showEmptyFilteredState =
        !recommendationsState.isLoading &&
        _filter != _HomeFeedFilter.all &&
        _filter != _HomeFeedFilter.releases &&
        filteredRecommendations.isEmpty &&
        !showQuickGrid &&
        !showLegacyHistory;
    final localTrackIndex = ref.watch(localTrackIndexProvider);
    final libraryTracks =
        ref.watch(
          libraryTracksProvider.select((library) => library.asData?.value),
        ) ??
        const <LocalTrack>[];
    final showOfflineReadyBanner =
        !recommendationsState.isLoading &&
        recommendations.isEmpty &&
        libraryTracks.length >= 3 &&
        _filter == _HomeFeedFilter.all;
    final showLivingMixes =
        (_filter == _HomeFeedFilter.all ||
            _filter == _HomeFeedFilter.collections) &&
        (historyTracks.isNotEmpty ||
            libraryTracks.isNotEmpty ||
            recommendations.isNotEmpty);
    final userName = _resolveUserName();
    final userInitial = (userName != null && userName.trim().isNotEmpty)
        ? userName.trim()[0].toUpperCase()
        : 'I';
    final effectiveBrandAccent = visualTheme.primaryAccent;
    final activeCoverUrl = ref.watch(
      playerControllerProvider.select((player) => player.value?.thumbnailUrl),
    );
    final ambientCoverColor =
        activeCoverUrl != null && activeCoverUrl.trim().isNotEmpty
        ? ref.watch(artworkProgressColorProvider(activeCoverUrl)).value
        : null;
    final ambientGlowColor = ambientCoverColor ?? effectiveBrandAccent;

    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 220,
          child: IgnorePointer(
            child: AnimatedContainer(
              key: const ValueKey('home-ambient-top-glow'),
              duration: const Duration(milliseconds: 550),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.45, -1.15),
                  radius: 1.35,
                  colors: [
                    ambientGlowColor.withValues(alpha: isDark ? 0.14 : 0.07),
                    ambientGlowColor.withValues(alpha: isDark ? 0.04 : 0.02),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        RefreshIndicator(
          onRefresh: () => Future.wait<void>([
            ref.read(homeRecommendationsProvider.notifier).refresh(),
            ref
                .read(personalizedReleasesProvider.notifier)
                .refresh(forceNetwork: true),
          ]),
          child: ScrolledUnderTabFrame(
            surfaceKey: const ValueKey('home-tab-header-surface'),
            header: Row(
              children: [
                GestureDetector(
                  onTap: () => InutilAccountDialog.show(context),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.alphaBlend(
                            effectiveBrandAccent.withValues(alpha: 0.22),
                            visualTheme.avatarFill,
                          ),
                          visualTheme.avatarFill,
                        ],
                      ),
                      border: Border.all(
                        color: effectiveBrandAccent.withValues(alpha: 0.42),
                        width: 1.0,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      userInitial,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                key: const ValueKey('home-tab-title'),
                AppConstants.appName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: appTabTitleStyle(context).copyWith(
                  fontSize: 22.0,
                  letterSpacing: -0.55,
                  height: 1.12,
                ),
              ),
            ),
            const SizedBox(width: 6),
            KeyedSubtree(
              key: InutixGuideAnchors.voiceSearchButton,
              child: AnimatedVoiceSearchButton(
                key: const ValueKey('home-voice-search-button'),
                tooltip: strings.choose(
                  'Escuchar canción o buscar por voz',
                  'Identify song or voice search',
                ),
                compact: true,
                accentColor: effectiveBrandAccent,
                onPressed: _openVoiceAndHumSearch,
              ),
            ),
            const SizedBox(width: 6),
            KeyedSubtree(
              key: InutixGuideAnchors.connectButton,
              child: _headerActionPill(
                tooltip: 'Dispositivos',
                onPressed: () => InutilConnectSheet.show(context),
                child: InutilIcon(
                  InutilGlyph.devices,
                  size: 17,
                  color: colors.onSurface.withValues(alpha: 0.90),
                ),
              ),
            ),
            const SizedBox(width: 6),
            const _HomeToolsHubButton(),
            const SizedBox(width: 6),
            KeyedSubtree(
              key: InutixGuideAnchors.accountButton,
              child: _headerActionPill(
                key: const ValueKey('home-themes-studio-button'),
                tooltip: strings.choose(
                  'Temas, formas y efectos',
                  'Themes, shapes & effects',
                ),
                onPressed: () => showInutixMiniPlayerStudioSheet(context),
                child: Icon(
                  Icons.palette_outlined,
                  size: 17,
                  color: colors.onSurface.withValues(alpha: 0.90),
                ),
              ),
            ),
          ],
        ),
        // A compact viewport only needs a few shelves ahead. Retaining almost
        // another full screen of offstage artwork multiplies image/row work
        // while music is playing and the user scrolls through recommendations.
        scrollCacheExtent: compactViewport
            ? const ScrollCacheExtent.pixels(600)
            : const ScrollCacheExtent.pixels(900),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
              child: _HomeFilterPills(
                selected: _filter,
                strings: strings,
                onSelected: (next) {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = next);
                },
              ),
            ),
          ),
          if (showOfflineReadyBanner)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  appTabTitleHorizontalPadding,
                  0,
                  appTabTitleHorizontalPadding,
                  14,
                ),
                child: _HomeOfflineReadyBanner(
                  trackCount: libraryTracks.length,
                  strings: strings,
                  onPlayOffline: () {
                    HapticFeedback.selectionClick();
                    final playable = libraryTracks
                        .where((t) => t.filePath.trim().isNotEmpty)
                        .toList(growable: false);
                    if (playable.isEmpty) return;
                    final player = ref.read(playerControllerProvider.notifier);
                    player.setShuffleEnabled(true);
                    final start =
                        playable[math.Random().nextInt(playable.length)];
                    final playFuture = player.playLocal(
                      start,
                      queue: playable,
                      useNativeQueue: false,
                      queueSourceId: 'living-mix:offline',
                    );
                    if (!ref.read(listeningRoomServiceProvider).isGuest) {
                      widget.onOpenPlayer();
                    }
                    unawaited(playFuture);
                  },
                ),
              ),
            ),
          if (showQuickGrid)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _HomeQuickAccessGrid(
                  tracks: quickGridTracks,
                  onTrackSelected: (track) {
                    final playFuture = ref
                        .read(playerControllerProvider.notifier)
                        .playFromHistory(track, fallbackQueue: historyTracks);
                    if (!ref.read(listeningRoomServiceProvider).isGuest) {
                      widget.onOpenPlayer();
                    }
                    unawaited(playFuture);
                  },
                ),
              ),
            ),
          if (_filter == _HomeFeedFilter.all &&
              !AppPlatform.isFlutterTest &&
              (historyTracks.isNotEmpty || recommendations.isNotEmpty))
            SliverToBoxAdapter(
              child: HomeMiniCanvasShelf(
                historyTracks: historyTracks,
                recommendations: recommendations,
                currentlyPlayingKey: currentlyPlayingKey,
                onOpenPlayer: widget.onOpenPlayer,
              ),
            ),
          if (_filter == _HomeFeedFilter.all && !AppPlatform.isFlutterTest)
            const SliverToBoxAdapter(
              child: _HomeSocialHubStrip(),
            ),
          if (showLivingMixes)
            SliverToBoxAdapter(
              child: HomeLivingMixesShelf(
                historyTracks: historyTracks,
                libraryTracks: libraryTracks,
                recommendations: recommendations,
                onOpenPlayer: widget.onOpenPlayer,
              ),
            ),
          if (showLegacyHistory && !showQuickGrid)
            SliverToBoxAdapter(
              child: _HomeRecentSection(
                history: history,
                strings: strings,
                onTrackSelected: (track, queue) {
                  final playFuture = ref
                      .read(playerControllerProvider.notifier)
                      .playFromHistory(track, fallbackQueue: queue);
                  if (!ref.read(listeningRoomServiceProvider).isGuest) {
                    widget.onOpenPlayer();
                  }
                  unawaited(playFuture);
                },
              ),
            ),
          if (showReleasesOnly)
            SliverToBoxAdapter(
              child: _HomePersonalizedReleasesSection(
                feed: personalizedReleasesFeed,
                isLoading: personalizedReleasesState.isLoading,
                gridMode: true,
                strings: strings,
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          if (showReleasesInAll && filteredRecommendations.isEmpty)
            SliverToBoxAdapter(
              child: _HomePersonalizedReleasesSection(
                feed: personalizedReleasesFeed,
                isLoading: false,
                gridMode: false,
                strings: strings,
                onSeeAll: () {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = _HomeFeedFilter.releases);
                },
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
          if (recommendationsState.isLoading &&
              recommendations.isEmpty &&
              !showReleasesOnly)
            SliverToBoxAdapter(
              child: HomeLoadingContent(
                key: const ValueKey('home-loading-content'),
                label: strings.loadingHomeRecommendations,
              ),
            ),
          for (var sectionIndex = 0;
              sectionIndex < filteredRecommendations.length;
              sectionIndex++) ...[
            SliverToBoxAdapter(
              child: _HomeRemoteRecommendationSection(
                section: filteredRecommendations[sectionIndex],
                localTrackIndex: localTrackIndex,
                onOpenPlayer: widget.onOpenPlayer,
                onAddRemoteTracksToPlaylist: widget.onAddRemoteTracksToPlaylist,
              ),
            ),
            if (sectionIndex == 0 && showReleasesInAll)
              SliverToBoxAdapter(
                child: _HomePersonalizedReleasesSection(
                  feed: personalizedReleasesFeed,
                  isLoading: false,
                  gridMode: false,
                  strings: strings,
                  onSeeAll: () {
                    HapticFeedback.selectionClick();
                    setState(() => _filter = _HomeFeedFilter.releases);
                  },
                  onOpenPlayer: widget.onOpenPlayer,
                  onAddRemoteTracksToPlaylist:
                      widget.onAddRemoteTracksToPlaylist,
                ),
              ),
            if (_filter == _HomeFeedFilter.all &&
                sectionIndex == 0 &&
                !AppPlatform.isFlutterTest &&
                (historyTracks.isNotEmpty ||
                    filteredRecommendations[0].items.isNotEmpty))
              SliverToBoxAdapter(
                child: _HomeFeaturedHeroCard(
                  historyTracks: historyTracks,
                  firstSection: filteredRecommendations[0],
                  onOpenPlayer: widget.onOpenPlayer,
                ),
              ),
          ],
          if (showEmptyFilteredState)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 28,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.library_music_outlined,
                        size: 36,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.72),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        strings.choose(
                          'Aún no hay elementos en esta sección',
                          'Nothing in this section yet',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        strings.choose(
                          'Escucha un par de canciones más para llenar esta vista personalizada.',
                          'Listen to a few more tracks to populate this personalized view.',
                        ),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.tonal(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setState(() => _filter = _HomeFeedFilter.all);
                        },
                        child: Text(strings.choose('Ver todo', 'Show all')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: SizedBox(
              key: const ValueKey('home-scroll-bottom-reserve'),
              height: math.max(96, widget.bottomContentPadding + 20),
            ),
          ),
        ],
      ),
        ),
      ],
    );
  }
}

/// Deduplicates local listening history by canonical `title|artist` identity
/// and trims to symmetrical rows (e.g. 2, 4, or 6 on 2-column mobile) just
/// like Spotify's top Quick Picks shortcut grid.
List<LocalTrack> _dedupeQuickAccessTracks(
  List<LocalTrack> historyTracks, {
  required int columns,
  int maxItems = 6,
}) {
  final unique = <LocalTrack>[];
  final seen = <String>{};
  for (final track in historyTracks) {
    final key = canonicalVisualTrackKey(track.title, track.artist);
    final dedupeKey = key.isNotEmpty ? key : track.id.trim();
    if (dedupeKey.isEmpty || !seen.add(dedupeKey)) continue;
    unique.add(track);
    if (unique.length >= maxItems) break;
  }
  if (unique.length < columns) return const <LocalTrack>[];
  final completeRowsCount = (unique.length ~/ columns) * columns;
  return unique.take(completeRowsCount).toList(growable: false);
}

class _HomeFilterPills extends StatelessWidget {
  const _HomeFilterPills({
    required this.selected,
    required this.strings,
    required this.onSelected,
  });

  final _HomeFeedFilter selected;
  final AppStrings strings;
  final ValueChanged<_HomeFeedFilter> onSelected;

  List<(_HomeFeedFilter, String)> _items() => <(_HomeFeedFilter, String)>[
    (_HomeFeedFilter.all, strings.choose('Todo', 'All')),
    (_HomeFeedFilter.releases, strings.choose('Estrenos', 'Releases')),
    (_HomeFeedFilter.recent, strings.choose('Recientes', 'Recent')),
    (
      _HomeFeedFilter.collections,
      strings.choose('Álbumes y Mixes', 'Albums & Mixes'),
    ),
    (_HomeFeedFilter.artists, strings.choose('Artistas', 'Artists')),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final chipRadius = appChipRadiusFor(context);
    final activePillColor = visual.primaryAccent;
    final activeTextColor = activePillColor.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final inactiveFill = isDark
        ? visual.chipDark
        : theme.colorScheme.surfaceContainerHighest;
    final inactiveText = isDark
        ? const Color(0xFFF2F2F5)
        : theme.colorScheme.onSurface;
    final items = _items();
    return SizedBox(
      height: 35,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (filter, label) = items[index];
          final active = filter == selected;
          return GestureDetector(
            key: ValueKey('home-filter-pill-${filter.name}'),
            onTap: () => onSelected(filter),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? activePillColor : inactiveFill,
                borderRadius: BorderRadius.circular(chipRadius),
                border: Border.all(
                  color: active
                      ? activePillColor
                      : isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.36,
                        ),
                  width: 0.85,
                ),
                boxShadow: active && isDark
                    ? [
                        BoxShadow(
                          color: activePillColor.withValues(alpha: 0.24),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13.0,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  letterSpacing: -0.1,
                  color: active ? activeTextColor : inactiveText,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Compact 1-tap header button replacing the former second chip row on Home
/// so music starts higher on screen (Spotify/Apple Music hierarchy) while
/// keeping Time Machine, Echo Memory, Algorithm Control, Listening Rooms, and
/// 1-tap Spotify playlist import immediately accessible.
class _HomeToolsHubButton extends ConsumerWidget {
  const _HomeToolsHubButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final algorithmControl = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.algorithmControl,
      ),
    );
    final activeRoomCode =
        ref.watch(
          listeningRoomStateProvider.select((s) => s.asData?.value?.code),
        ) ??
        ref.read(listeningRoomServiceProvider).room?.code;
    final isNoAlgorithm = algorithmControl?.algorithmDisabled == true;
    final hasActiveBadge = activeRoomCode != null || isNoAlgorithm;

    return KeyedSubtree(
      key: InutixGuideAnchors.timeMachineChip,
      child: SizedBox.square(
        dimension: 35,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Material(
              color: hasActiveBadge
                  ? visual.primaryAccent.withValues(alpha: 0.16)
                  : (isDark
                        ? visual.chipDark
                        : colors.onSurface.withValues(alpha: 0.065)),
              shape: const CircleBorder(),
              child: IconButton(
                key: const ValueKey('home-tools-hub-button'),
                tooltip: strings.choose(
                  'Explorar herramientas e importar',
                  'Tools & Spotify import',
                ),
                onPressed: () => _HomeToolsHubSheet.show(context, ref),
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(
                  Icons.auto_awesome_mosaic_outlined,
                  color: hasActiveBadge
                      ? visual.primaryAccent
                      : colors.onSurface.withValues(alpha: 0.90),
                ),
              ),
            ),
            if (hasActiveBadge)
              Positioned(
                top: 2,
                right: 2,
                child: IgnorePointer(
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: visual.primaryAccent,
                      shape: BoxShape.circle,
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

class _HomeToolsHubSheet extends ConsumerWidget {
  const _HomeToolsHubSheet({required this.hostRef});

  final WidgetRef hostRef;

  static Future<void> show(BuildContext context, WidgetRef ref) {
    HapticFeedback.selectionClick();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _HomeToolsHubSheet(hostRef: ref),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';
    final algorithmControl = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.algorithmControl,
      ),
    );
    final activeRoomCode =
        ref.watch(
          listeningRoomStateProvider.select((s) => s.asData?.value?.code),
        ) ??
        ref.read(listeningRoomServiceProvider).room?.code;
    final isNoAlgorithm = algorithmControl?.algorithmDisabled == true;

    Widget tile({
      required String keyName,
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      bool highlighted = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: highlighted
              ? visual.primaryAccent.withValues(alpha: 0.14)
              : (isDark
                    ? visual.surfaceElevatedDark
                    : colors.surfaceContainerHighest.withValues(alpha: 0.65)),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(keyName),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: highlighted
                          ? visual.primaryAccent.withValues(alpha: 0.22)
                          : colors.onSurface.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      icon,
                      size: 20,
                      color: highlighted
                          ? visual.primaryAccent
                          : colors.onSurface,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? visual.surfaceDark : colors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurface.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                spanish ? 'Tu universo Inutix' : 'Your Inutix hub',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              tile(
                keyName: 'home-hub-spotify-import',
                icon: Icons.download_for_offline_rounded,
                title: spanish
                    ? 'Importar playlist de Spotify'
                    : 'Import Spotify playlist',
                subtitle: spanish
                    ? 'Pega el enlace público de una playlist o álbum y tráelo en segundos'
                    : 'Paste a public playlist or album link and import in seconds',
                highlighted: true,
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(showInutilSpotifyImportDialog(parentCtx, hostRef));
                },
              ),
              tile(
                keyName: 'home-tool-time-machine',
                icon: Icons.history_toggle_off_rounded,
                title: spanish ? 'Máquina del Tiempo' : 'Time Machine',
                subtitle: spanish
                    ? 'Revive lo que escuchabas en otras fechas y momentos'
                    : 'Revisit what you played on past dates',
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(TimeMachineSheet.show(parentCtx));
                },
              ),
              tile(
                keyName: 'home-tool-echo-memory',
                icon: Icons.auto_stories_rounded,
                title: 'Echo Memory',
                subtitle: spanish
                    ? 'Tus notas y recuerdos guardados en cada canción'
                    : 'Your personal notes and memories saved on tracks',
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(EchoMemoriesGallerySheet.show(parentCtx));
                },
              ),
              tile(
                keyName: 'home-tool-algorithm',
                icon: Icons.tune_rounded,
                title: isNoAlgorithm
                    ? (spanish ? 'Sin algoritmo (activo)' : 'No algorithm (on)')
                    : (spanish ? 'Control del algoritmo' : 'Algorithm control'),
                subtitle: spanish
                    ? 'Ajusta cuánto descubres o apaga recomendaciones'
                    : 'Tune discovery or switch off recommendations',
                highlighted: isNoAlgorithm,
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(AlgorithmControlSettingsView.showSheet(parentCtx));
                },
              ),
              tile(
                keyName: 'home-tool-listening-rooms',
                icon: Icons.groups_rounded,
                title: activeRoomCode != null
                    ? '${spanish ? 'Sala en vivo' : 'Live room'} · $activeRoomCode'
                    : (spanish ? 'Salas en vivo' : 'Listening Rooms'),
                subtitle: spanish
                    ? 'Escucha música sincronizada con amigos en tiempo real'
                    : 'Listen together with friends in real time',
                highlighted: activeRoomCode != null,
                onTap: () {
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  unawaited(ListeningRoomSheet.show(parentCtx));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dedicated visual showcase for Inutix Music's social & memory differentiators
/// (Salas en vivo, Echo Memory, Máquina del Tiempo) — cleanly separated from
/// the top feed filters so each feature has its own clear home.
class _HomeSocialHubStrip extends ConsumerWidget {
  const _HomeSocialHubStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';
    final activeRoomCode =
        ref.watch(
          listeningRoomStateProvider.select((s) => s.asData?.value?.code),
        ) ??
        ref.read(listeningRoomServiceProvider).room?.code;

    final cards = <({
      String key,
      IconData icon,
      String title,
      String subtitle,
      Color accent,
      bool highlighted,
      VoidCallback onTap,
    })>[
      (
        key: 'home-social-rooms',
        icon: Icons.groups_rounded,
        title: activeRoomCode != null
            ? '${spanish ? 'Sala' : 'Room'} · $activeRoomCode'
            : (spanish ? 'Salas en vivo' : 'Listening Rooms'),
        subtitle: activeRoomCode != null
            ? (spanish ? 'Conectado ahora' : 'Live now')
            : (spanish ? 'Escucha en grupo' : 'Listen together'),
        accent: visual.primaryAccent,
        highlighted: activeRoomCode != null,
        onTap: () => unawaited(ListeningRoomSheet.show(context)),
      ),
      (
        key: 'home-social-echo-memory',
        icon: Icons.auto_stories_rounded,
        title: 'Echo Memory',
        subtitle: spanish ? 'Notas en tus temas' : 'Song memories',
        accent: const Color(0xFFE07A5F),
        highlighted: false,
        onTap: () => unawaited(EchoMemoriesGallerySheet.show(context)),
      ),
      (
        key: 'home-social-time-machine',
        icon: Icons.history_toggle_off_rounded,
        title: spanish ? 'Máquina del Tiempo' : 'Time Machine',
        subtitle: spanish ? 'Revive otras fechas' : 'Revisit past dates',
        accent: const Color(0xFF64B5F6),
        highlighted: false,
        onTap: () => unawaited(TimeMachineSheet.show(context)),
      ),
    ];

    return Padding(
      key: const ValueKey('home-social-hub-strip'),
      padding: const EdgeInsets.fromLTRB(0, 2, 0, 14),
      child: SizedBox(
        height: 68,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(
            horizontal: appTabTitleHorizontalPadding,
          ),
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (context, index) {
            final item = cards[index];
            final fill = isDark
                ? Color.alphaBlend(
                    item.accent.withValues(
                      alpha: item.highlighted ? 0.22 : 0.11,
                    ),
                    visual.surfaceDark,
                  )
                : theme.colorScheme.surfaceContainerLow;
            return Material(
              key: ValueKey(item.key),
              color: fill,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: item.onTap,
                child: Container(
                  width: 172,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: item.highlighted
                          ? item.accent.withValues(alpha: 0.65)
                          : (isDark
                                ? Colors.white.withValues(alpha: 0.10)
                                : theme.colorScheme.outlineVariant.withValues(
                                    alpha: 0.35,
                                  )),
                      width: item.highlighted ? 1.2 : 0.85,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: item.accent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(item.icon, size: 18, color: item.accent),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 10.8,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HomeQuickAccessGrid extends StatelessWidget {
  const _HomeQuickAccessGrid({
    required this.tracks,
    required this.onTrackSelected,
  });

  final List<LocalTrack> tracks;
  final ValueChanged<LocalTrack> onTrackSelected;

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final columns = MediaQuery.sizeOf(context).width >= 700 ? 3 : 2;
    final rowCount = (tracks.length / columns).ceil();
    final titleStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w700,
      height: 1.18,
      color: colors.onSurface,
    );

    final visual = appVisualThemeFor(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tileRadius = appArtworkRadiusFor(context).clamp(4.0, 12.0);
    Widget buildTile(LocalTrack track) {
      return RepaintBoundary(
        child: SizedBox(
          height: 56,
          child: Material(
            color: isDark
                ? visual.surfaceElevatedDark
                : colors.onSurface.withValues(alpha: 0.065),
            borderRadius: BorderRadius.circular(tileRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onTrackSelected(track),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 56,
                    child: SourceImage(
                      source: track.thumbnailPath,
                      fallbackSource: track.thumbnailUrl,
                      fit: BoxFit.cover,
                      cacheWidth: 160,
                      fallback: const _HomeImageFallback(
                        icon: Icons.music_note_rounded,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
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

    return Padding(
      key: const ValueKey('home-quick-access-grid'),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < rowCount; row++) ...[
            if (row > 0) const SizedBox(height: 8),
            Row(
              children: [
                for (var col = 0; col < columns; col++) ...[
                  if (col > 0) const SizedBox(width: 8),
                  Expanded(
                    child: (row * columns + col) < tracks.length
                        ? buildTile(tracks[row * columns + col])
                        : const SizedBox(height: 56),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _HomeRemoteRecommendationSection extends ConsumerWidget {
  const _HomeRemoteRecommendationSection({
    required this.section,
    required this.localTrackIndex,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final HomeRecommendationSection section;
  final LocalTrackIndex localTrackIndex;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expandedCards = MediaQuery.sizeOf(context).width >= 700;
    final strings = ref.watch(appStringsProvider);
    final artistOnly = section.items.every(
      (item) => item is HomeRecommendationArtistItem,
    );
    final cardWidth = artistOnly
        ? (expandedCards ? 156.0 : 132.0)
        : (expandedCards ? 196.0 : 164.0);
    return _HomeSection(
      key: ValueKey('home-recommendations-section-${section.title}'),
      title: section.title,
      child: SizedBox(
        key: ValueKey('home-recommendations-shelf-${section.title}'),
        height: _homeShelfHeight(
          context,
          cardWidth: cardWidth,
          minimumHeight: artistOnly
              ? (expandedCards ? 196 : 172)
              : (expandedCards ? 238 : 208),
        ),
        child: HorizontalShelfScroll(
          child: ListView.separated(
            // Keep several cards ready for a fling without mounting nearly an
            // entire twelve-item shelf on a narrow phone.
            scrollCacheExtent: expandedCards
                ? const ScrollCacheExtent.pixels(760)
                : const ScrollCacheExtent.pixels(480),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            scrollDirection: Axis.horizontal,
            itemCount: section.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final item = section.items[index];
              return switch (item) {
                HomeRecommendationTrackItem() => _trackCard(
                  item,
                  ref,
                  width: cardWidth,
                ),
                HomeRecommendationCollectionItem(:final collection) =>
                  _RecommendedCollectionCard(
                    collection: collection,
                    strings: strings,
                    width: cardWidth,
                    onOpenPlayer: onOpenPlayer,
                    onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
                  ),
                HomeRecommendationArtistItem(:final artist) =>
                  _RecommendedArtistCard(
                    artist: artist,
                    width: cardWidth,
                    onTap: () {
                      final request = (
                        artistBrowseId: artist.browseId,
                        artistName: artist.name,
                        artistThumbnailUrl: artist.thumbnailUrl,
                      );
                      // Start the browse request before the route transition;
                      // the short-lived provider cache lets the destination
                      // attach to the same in-flight operation.
                      unawaited(
                        ref
                            .read(artistProfileProvider(request).future)
                            .then<void>(
                              (_) {},
                              onError: (Object _, StackTrace _) {},
                            ),
                      );
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ArtistProfilePage(
                            artistBrowseId: artist.browseId,
                            artistName: artist.name,
                            artistThumbnailUrl: artist.thumbnailUrl,
                            seedVideoId: artist.seedVideoId,
                            onOpenPlayer: onOpenPlayer,
                          ),
                        ),
                      );
                    },
                  ),
              };
            },
          ),
        ),
      ),
    );
  }

  Widget _trackCard(
    HomeRecommendationTrackItem item,
    WidgetRef ref, {
    required double width,
  }) {
    // Resolve the local entry once per mounted card. The cover, fallback and
    // tap handler all refer to the same library snapshot.
    final localTrack = _localTrackForRecommendation(item);
    return _RecommendedTrackCard(
      track: item.track,
      localArtworkSource: _firstHomeArtworkSource([localTrack?.thumbnailPath]),
      fallbackArtworkSource: _fallbackArtworkSourceForRecommendation(
        item,
        localTrack,
      ),
      width: width,
      onTap: _trackTap(item, ref, localTrack: localTrack),
    );
  }

  VoidCallback? _trackTap(
    HomeRecommendationTrackItem selected,
    WidgetRef ref, {
    required LocalTrack? localTrack,
  }) {
    if (section.personalizedKind != null) {
      final selectedPlayback = RecommendationPlaybackItem(
        track: selected.track,
        localTrack: localTrack,
      );
      final sourceId =
          section.queueSourceId ??
          'personalized-home:${section.personalizedKind!.name}';
      return () {
        // Scrolling only needs artwork and a callback. Constructing this
        // complete queue per visible card repeatedly scanned every shelf item
        // and the local library even when no song was selected.
        final recommendationQueue = section.items
            .whereType<HomeRecommendationTrackItem>()
            .map(
              (item) => RecommendationPlaybackItem(
                track: item.track,
                localTrack: _localTrackForRecommendation(item),
              ),
            )
            .toList(growable: false);
        final player = ref.read(playerControllerProvider.notifier);
        RecommendationQueueExtender? queueExtender;
        final service = ref.read(youtubeMusicSearchProvider);
        final seedVideoId = _radioSeedVideoId(
          selectedPlayback,
          recommendationQueue,
        );
        if (service is YouTubeMusicRelated && seedVideoId != null) {
          queueExtender = buildRelatedRadioQueueExtender(
            related: service as YouTubeMusicRelated,
            seedVideoId: seedVideoId,
            initialQueue: recommendationQueue,
          );
        } else if (service is YouTubeMusicRelated &&
            section.isContinueListening) {
          queueExtender = buildMetadataRelatedRadioQueueExtender(
            search: service,
            related: service as YouTubeMusicRelated,
            selected: selectedPlayback,
            initialQueue: recommendationQueue,
          );
        }
        final playFuture = player.playRecommendation(
          selectedPlayback,
          queue: recommendationQueue,
          queueSourceId: sourceId,
          queueExtender: queueExtender,
        );
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      };
    }
    if (localTrack != null) {
      return () {
        final localQueue = section.items
            .whereType<HomeRecommendationTrackItem>()
            .map(_localTrackForRecommendation)
            .whereType<LocalTrack>()
            .toList(growable: false);
        final playFuture = ref
            .read(playerControllerProvider.notifier)
            .playLocal(
              localTrack,
              queue: localQueue,
              useNativeQueue: false,
              queueSourceId: section.queueSourceId,
            );
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      };
    }
    if (selected.track.url.trim().isEmpty) {
      return null;
    }
    return () {
      final remoteQueue = section.items
          .whereType<HomeRecommendationTrackItem>()
          .map((item) => item.track)
          .where((track) => track.url.trim().isNotEmpty)
          .toList(growable: false);
      final playFuture = ref
          .read(playerControllerProvider.notifier)
          .playRemote(
            selected.track,
            queue: remoteQueue,
            queueSourceId: section.queueSourceId,
          );
      if (!ref.read(listeningRoomServiceProvider).isGuest) {
        onOpenPlayer();
      }
      unawaited(playFuture);
    };
  }

  String? _radioSeedVideoId(
    RecommendationPlaybackItem selected,
    List<RecommendationPlaybackItem> queue,
  ) {
    final selectedSeed = relatedRadioVideoId(selected);
    if (selectedSeed != null || !section.isContinueListening) {
      return selectedSeed;
    }

    // Continue can mix imported local files and catalog songs. An imported
    // selection must not disable radio for the entire queue. Use the nearest
    // linked song, preferring the next one at the same distance, while the
    // selected local file remains the item that actually starts playback.
    final selectedIndex = queue.indexWhere(
      (item) => item.track.id == selected.track.id,
    );
    if (selectedIndex < 0) return null;
    for (var distance = 1; distance < queue.length; distance++) {
      for (final index in [
        selectedIndex + distance,
        selectedIndex - distance,
      ]) {
        if (index < 0 || index >= queue.length) continue;
        final seed = relatedRadioVideoId(queue[index]);
        if (seed != null) return seed;
      }
    }
    return null;
  }

  LocalTrack? _localTrackForRecommendation(HomeRecommendationTrackItem item) {
    return localTrackIndex.firstMatching(
      localId: item.localTrackId,
      sourceId: item.track.id,
    );
  }

  String? _fallbackArtworkSourceForRecommendation(
    HomeRecommendationTrackItem item,
    LocalTrack? localTrack,
  ) {
    return _firstHomeArtworkSource([
      localTrack?.thumbnailUrl,
      localTrack?.catalogThumbnailUrl,
      item.track.thumbnailUrl,
      item.track.catalogThumbnailUrl,
    ]);
  }
}

bool _isHomeMixSection(HomeRecommendationSection section, AppStrings strings) {
  if (section.personalizedKind == PersonalizedSectionKind.mixes) {
    return true;
  }
  final normalizedTitle = section.title.trim().toLowerCase();
  final yourMixesTitles = <String>{
    strings.yourMixes.trim().toLowerCase(),
    'tus mixes',
    'your mixes',
  };
  return yourMixesTitles.contains(normalizedTitle) &&
      section.items.isNotEmpty &&
      section.items.every(
        (item) =>
            item is HomeRecommendationCollectionItem && item.collection.isMix,
      );
}

class _HomeRecentSection extends StatelessWidget {
  const _HomeRecentSection({
    required this.history,
    required this.strings,
    required this.onTrackSelected,
  });

  final AsyncValue<List<LocalTrack>> history;
  final AppStrings strings;
  final void Function(LocalTrack track, List<LocalTrack> queue) onTrackSelected;

  @override
  Widget build(BuildContext context) {
    final expandedCards = MediaQuery.sizeOf(context).width >= 700;
    final cardWidth = expandedCards ? 196.0 : 164.0;
    return _HomeSection(
      title: strings.recentlyPlayed,
      child: history.when(
        data: (items) {
          final tracks = items.take(10).toList(growable: false);
          if (tracks.isEmpty) {
            return _HomeEmptyText(strings.noRecentSongs);
          }
          return SizedBox(
            key: const ValueKey('home-recent-shelf'),
            height: _homeShelfHeight(
              context,
              cardWidth: cardWidth,
              minimumHeight: expandedCards ? 238 : 208,
            ),
            child: HorizontalShelfScroll(
              child: ListView.separated(
                scrollCacheExtent: expandedCards
                    ? const ScrollCacheExtent.pixels(760)
                    : const ScrollCacheExtent.pixels(480),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                scrollDirection: Axis.horizontal,
                itemCount: tracks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final track = tracks[index];
                  return _RecentTrackCard(
                    track: track,
                    width: cardWidth,
                    onTap: () => onTrackSelected(track, tracks),
                  );
                },
              ),
            ),
          );
        },
        loading: () => const _HomeLoadingShelf(),
        error: (error, _) => _HomeEmptyText(error.toString()),
      ),
    );
  }
}

class _HomeSection extends StatelessWidget {
  const _HomeSection({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: appTabFirstSectionTopGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: appTabTitleHorizontalPadding,
            ),
            child: AppSectionTitle(
              title,
              key: ValueKey('home-section-title-$title'),
            ),
          ),
          const SizedBox(height: appSectionTitleGap),
          child,
        ],
      ),
    );
  }
}

class _HomeFeaturedHeroCard extends ConsumerWidget {
  const _HomeFeaturedHeroCard({
    required this.historyTracks,
    required this.firstSection,
    required this.onOpenPlayer,
  });

  final List<LocalTrack> historyTracks;
  final HomeRecommendationSection firstSection;
  final VoidCallback onOpenPlayer;

  /// Maps the real dominant color extracted from the cover art into a
  /// restrained, neutral-friendly dark card surface. Never invents bright
  /// AI neon colors.
  Color _editorialCardSurface(Color? extracted, AppVisualTheme visual) {
    if (extracted != null) {
      final hsl = HSLColor.fromColor(extracted);
      if (hsl.saturation >= 0.14 &&
          hsl.lightness > 0.05 &&
          hsl.lightness < 0.96) {
        final maxSat = visual.isNeutral ? 0.24 : 0.36;
        final minSat = visual.isNeutral ? 0.12 : 0.20;
        return HSLColor.fromAHSL(
          1.0,
          hsl.hue,
          hsl.saturation.clamp(minSat, maxSat),
          visual.isNeutral ? 0.16 : 0.21,
        ).toColor();
      }
    }
    return visual.surfaceElevatedDark;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visual = appVisualThemeFor(context);
    final heroRadius = appHeroRadiusFor(context);
    final artRadius = appArtworkRadiusFor(context);
    TrackInfo? featuredRemote;
    LocalTrack? featuredLocal;
    for (final item in firstSection.items) {
      if (item is HomeRecommendationTrackItem) {
        featuredRemote = item.track;
        break;
      }
    }
    if (featuredRemote == null && historyTracks.isNotEmpty) {
      featuredLocal = historyTracks.first;
    }
    final title =
        featuredRemote?.title ?? featuredLocal?.title ?? 'Radio Personalizada';
    final artist =
        featuredRemote?.artist ?? featuredLocal?.artist ?? 'Tus Artistas';
    final coverSource =
        featuredRemote?.thumbnailUrl ??
        featuredRemote?.catalogThumbnailUrl ??
        featuredLocal?.thumbnailPath ??
        featuredLocal?.thumbnailUrl;

    final extractedCoverColor = coverSource?.trim().isNotEmpty == true
        ? ref.watch(artworkProgressColorProvider(coverSource)).value
        : null;
    final cardSurface = _editorialCardSurface(extractedCoverColor, visual);
    final cardSurfaceDeep = Color.lerp(cardSurface, Colors.black, 0.16)!;

    final otherArtists = <String>{artist};
    for (final item in firstSection.items) {
      if (item is HomeRecommendationTrackItem &&
          item.track.artist.trim().isNotEmpty) {
        otherArtists.add(item.track.artist.trim());
        if (otherArtists.length >= 4) break;
      }
    }
    for (final h in historyTracks) {
      if (h.artist.trim().isNotEmpty) {
        otherArtists.add(h.artist.trim());
        if (otherArtists.length >= 4) break;
      }
    }
    final lineup = otherArtists.join(', ');

    void playFeatured() {
      HapticFeedback.lightImpact();
      if (featuredRemote != null) {
        final remoteQueue = firstSection.items
            .whereType<HomeRecommendationTrackItem>()
            .map((e) => e.track)
            .where((t) => t.url.trim().isNotEmpty)
            .toList(growable: false);
        final playFuture = ref
            .read(playerControllerProvider.notifier)
            .playRemote(
              featuredRemote,
              queue: remoteQueue.isEmpty ? [featuredRemote] : remoteQueue,
              queueSourceId: 'featured-hero:${featuredRemote.id}',
            );
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      } else if (featuredLocal != null) {
        final playFuture = ref
            .read(playerControllerProvider.notifier)
            .playFromHistory(featuredLocal, fallbackQueue: historyTracks);
        if (!ref.read(listeningRoomServiceProvider).isGuest) {
          onOpenPlayer();
        }
        unawaited(playFuture);
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 20, 6, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              'Similares a $artist',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(heroRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: playFeatured,
              borderRadius: BorderRadius.circular(heroRadius),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(heroRadius),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [cardSurface, cardSurfaceDeep],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(artRadius),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.30),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(artRadius),
                            child: SourceImage(
                              source: coverSource,
                              fit: BoxFit.cover,
                              cacheWidth: 256,
                              fallback: const _HomeImageFallback(
                                icon: Icons.radio_rounded,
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
                                'Radio de $artist',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                AppConstants.appName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.68),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.56),
                                  fontSize: 12.2,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Mix continuo • $lineup',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.80),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: 1.32,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.28),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.graphic_eq_rounded,
                                color: Colors.white.withValues(alpha: 0.84),
                                size: 15,
                              ),
                              const SizedBox(width: 7),
                              Text(
                                'Reproducir mix',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.90),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Container(
                          width: 42,
                          height: 42,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.black,
                            size: 27,
                          ),
                        ),
                      ],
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

class _RecommendedTrackCard extends StatelessWidget {
  const _RecommendedTrackCard({
    required this.track,
    required this.width,
    required this.onTap,
    this.localArtworkSource,
    this.fallbackArtworkSource,
  });

  final TrackInfo track;
  final String? localArtworkSource;
  final String? fallbackArtworkSource;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final track = this.track;
    final remoteArtworkSource =
        fallbackArtworkSource ??
        _firstHomeArtworkSource([
          track.thumbnailUrl,
          track.catalogThumbnailUrl,
        ]);
    // Editorial & Studio styles let the album art shine directly on the canvas
    // just like Spotify / Deezer; Organic adds a subtle neutral card lift.
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    return RepaintBoundary(
      child: SizedBox(
        key: ValueKey('home-recommendation-${track.id}'),
        width: width,
        child: Material(
          color: cardColor,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(cardRadius),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.all(
                shapeStyle == AppShapeStyle.organic ? 8 : 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HomeArtwork(
                    source: localArtworkSource ?? remoteArtworkSource,
                    fallbackSource: localArtworkSource == null
                        ? null
                        : remoteArtworkSource,
                    surfaceKey: ValueKey(
                      'home-recommendation-artwork-${track.id}',
                    ),
                  ),
                  const SizedBox(height: 8),
                  MarqueeText(
                    track.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artist,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark
                          ? const Color(0xFFA7A7B3)
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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

class _RecommendedArtistCard extends ConsumerWidget {
  const _RecommendedArtistCard({
    required this.artist,
    required this.width,
    required this.onTap,
  });

  final HomeRecommendationArtist artist;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final artworkExtent = width - 16;
    final suppliedThumbnail = artist.thumbnailUrl?.trim();
    final profileRequest = (
      artistBrowseId: artist.browseId,
      artistName: artist.name,
      artistThumbnailUrl: suppliedThumbnail == null || suppliedThumbnail.isEmpty
          ? null
          : suppliedThumbnail,
    );
    // A few fallback artists can arrive after Home's bounded enrichment
    // window. Resolve only visible missing portraits now; this same provider
    // response is reused if the user opens the artist profile.
    final progressiveThumbnail =
        suppliedThumbnail == null || suppliedThumbnail.isEmpty
        ? ref
              .watch(artistProfileProvider(profileRequest))
              .value
              ?.artist
              .thumbnailUrl
        : suppliedThumbnail;
    return RepaintBoundary(
      child: SizedBox(
        key: ValueKey('home-artist-${artist.browseId}'),
        width: width,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(appCardRadius),
          child: Semantics(
            button: true,
            label: artist.name,
            child: InkWell(
              key: ValueKey('home-artist-open-${artist.browseId}'),
              borderRadius: BorderRadius.circular(appCardRadius),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Column(
                  children: [
                    ClipOval(
                      key: ValueKey('home-artist-artwork-${artist.browseId}'),
                      child: SizedBox.square(
                        dimension: artworkExtent,
                        child: SourceImage(
                          source: progressiveThumbnail,
                          cacheWidth: 256,
                          fallback: ColoredBox(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.person_rounded,
                              size: artworkExtent * 0.42,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      artist.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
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

class _HomePersonalizedReleasesSection extends StatelessWidget {
  const _HomePersonalizedReleasesSection({
    required this.feed,
    required this.isLoading,
    required this.gridMode,
    required this.strings,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
    this.onSeeAll,
  });

  final PersonalizedReleasesFeed feed;
  final bool isLoading;
  final bool gridMode;
  final AppStrings strings;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final spanish = strings.language != 'en';
    final expandedCards = MediaQuery.sizeOf(context).width >= 700;
    final cardWidth = expandedCards ? 196.0 : 164.0;
    final title = spanish ? 'Estrenos para ti' : 'New releases for you';
    final tasteHint = feed.seedArtists.isEmpty
        ? null
        : (spanish
              ? 'Según tus gustos: ${feed.seedArtists.take(3).join(', ')}'
              : 'Based on your taste: ${feed.seedArtists.take(3).join(', ')}');

    if (gridMode && isLoading && feed.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(
                dimension: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(height: 14),
              Text(
                spanish
                    ? 'Buscando estrenos de tus artistas favoritos...'
                    : 'Finding new releases from your favorite artists...',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (feed.isEmpty) {
      if (!gridMode) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.new_releases_outlined,
                size: 42,
                color: colors.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 12),
              Text(
                spanish
                    ? 'Aún no hay estrenos para mostrar'
                    : 'No releases to show yet',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                spanish
                    ? 'Escucha algunas canciones o activa las recomendaciones en Algoritmo y aquí verás lo nuevo de tus artistas.'
                    : 'Play a few tracks or enable recommendations in Algorithm to see fresh drops from your artists.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (gridMode) {
      final columns = MediaQuery.sizeOf(context).width >= 820
          ? 4
          : (MediaQuery.sizeOf(context).width >= 560 ? 3 : 2);
      return Padding(
        key: const ValueKey('home-personalized-releases-grid'),
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
              child: Text(title, style: appSectionTitleStyle(context)),
            ),
            if (tasteHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                child: Text(
                  tasteHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 2),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 10,
                mainAxisSpacing: 14,
                childAspectRatio: 0.72,
              ),
              itemCount: feed.releases.length,
              itemBuilder: (context, index) => _PersonalizedReleaseCard(
                release: feed.releases[index],
                strings: strings,
                onOpenPlayer: onOpenPlayer,
                onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      key: const ValueKey('home-personalized-releases-section'),
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 6, 2),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: appSectionTitleStyle(context)),
                      if (tasteHint != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          tasteHint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onSeeAll != null && feed.releases.length > 3)
                  TextButton(
                    onPressed: onSeeAll,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      spanish ? 'Ver todos' : 'See all',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            key: const ValueKey('home-personalized-releases-shelf'),
            height: _homeShelfHeight(
              context,
              cardWidth: cardWidth,
              minimumHeight: expandedCards ? 242 : 214,
            ),
            child: HorizontalShelfScroll(
              child: ListView.separated(
                scrollCacheExtent: expandedCards
                    ? const ScrollCacheExtent.pixels(760)
                    : const ScrollCacheExtent.pixels(480),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                scrollDirection: Axis.horizontal,
                itemCount: feed.releases.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) => _PersonalizedReleaseCard(
                  release: feed.releases[index],
                  strings: strings,
                  width: cardWidth,
                  onOpenPlayer: onOpenPlayer,
                  onAddRemoteTracksToPlaylist: onAddRemoteTracksToPlaylist,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PersonalizedReleaseCard extends StatelessWidget {
  const _PersonalizedReleaseCard({
    required this.release,
    required this.strings,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
    this.width,
  });

  final PersonalizedReleaseItem release;
  final AppStrings strings;
  final double? width;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    final spanish = strings.language != 'en';
    final badgeBg = release.isBrandNew
        ? visual.primaryAccent
        : Colors.black.withValues(alpha: 0.72);
    final badgeFg = release.isBrandNew
        ? (visual.primaryAccent.computeLuminance() > 0.36
              ? const Color(0xFF0A0A0A)
              : Colors.white)
        : Colors.white.withValues(alpha: 0.92);
    final badgeLabel = release.isBrandNew
        ? (spanish ? 'NUEVO' : 'NEW')
        : (release.year ?? release.localizedTypeLabel(spanish: spanish));
    final subtitle = release.subtitleLabel(spanish: spanish);

    final content = Material(
      color: cardColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      child: InkWell(
        key: ValueKey('home-release-open-${release.browseId}'),
        borderRadius: BorderRadius.circular(cardRadius),
        onTap: () {
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => RemoteCollectionDetailPage(
                title: release.title,
                subtitle: release.artistName,
                artworkSource: release.thumbnailUrl,
                metadata: [
                  release.localizedTypeLabel(spanish: spanish),
                  if (release.year != null && release.year!.isNotEmpty)
                    release.year!,
                ],
                queueSourceId: 'home-release:${release.browseId}',
                tracksProvider: homeAlbumTracksProvider(release.browseId),
                preferCollectionArtworkForTracks: true,
                emptyMessage: strings.homeCollectionEmpty,
                errorMessage: strings.homeCollectionLoadError,
                onOpenPlayer: onOpenPlayer,
                onAddToPlaylist: onAddRemoteTracksToPlaylist,
              ),
            ),
          );
        },
        child: Padding(
          padding: EdgeInsets.all(shapeStyle == AppShapeStyle.organic ? 8 : 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  _HomeArtwork(
                    source: release.thumbnailUrl,
                    surfaceKey: ValueKey(
                      'home-release-artwork-${release.browseId}',
                    ),
                  ),
                  if (badgeLabel.isNotEmpty)
                    Positioned(
                      left: 7,
                      top: 7,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          badgeLabel,
                          style: TextStyle(
                            color: badgeFg,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              MarqueeText(
                release.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );

    if (width != null) {
      return RepaintBoundary(
        child: SizedBox(
          key: ValueKey('home-release-${release.browseId}'),
          width: width,
          child: content,
        ),
      );
    }
    return RepaintBoundary(
      key: ValueKey('home-release-${release.browseId}'),
      child: content,
    );
  }
}

class _RecommendedCollectionCard extends StatelessWidget {
  const _RecommendedCollectionCard({
    required this.collection,
    required this.strings,
    required this.width,
    required this.onOpenPlayer,
    required this.onAddRemoteTracksToPlaylist,
  });

  final HomeRecommendationCollection collection;
  final AppStrings strings;
  final double width;
  final VoidCallback onOpenPlayer;
  final AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist;

  @override
  Widget build(BuildContext context) {
    final collection = this.collection;
    final theme = Theme.of(context);
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    final rawSubtitle = collection.subtitle?.trim();
    final subtitle = rawSubtitle == null || rawSubtitle.isEmpty
        ? _collectionKindLabel(collection, strings)
        : rawSubtitle;
    return RepaintBoundary(
      child: SizedBox(
        key: ValueKey('home-collection-${collection.browseId}'),
        width: width,
        child: Material(
          color: cardColor,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: Semantics(
            button: true,
            label: strings.openCollection(collection.title),
            child: InkWell(
              key: ValueKey('home-collection-open-${collection.browseId}'),
              borderRadius: BorderRadius.circular(cardRadius),
              onTap: () => _openCollection(context, subtitle),
              child: Padding(
                padding: EdgeInsets.all(
                  shapeStyle == AppShapeStyle.organic ? 8 : 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        _HomeArtwork(
                          source: collection.thumbnailUrl,
                          surfaceKey: ValueKey(
                            'home-collection-artwork-${collection.browseId}',
                          ),
                        ),
                        Positioned(
                          right: 7,
                          bottom: 7,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.surface.withValues(alpha: 0.88),
                              shape: BoxShape.circle,
                            ),
                            child: const Padding(
                              padding: EdgeInsets.all(7),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    MarqueeText(
                      collection.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

  void _openCollection(BuildContext context, String subtitle) {
    final kind = _collectionKindLabel(collection, strings);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteCollectionDetailPage(
          title: collection.title,
          subtitle: subtitle,
          artworkSource: collection.thumbnailUrl,
          metadata: subtitle == kind ? const [] : [kind],
          queueSourceId: 'home-collection:${collection.browseId}',
          tracksProvider: collection.isAlbum
              ? homeAlbumTracksProvider(collection.browseId)
              : homeCollectionTracksProvider(collection.browseId),
          preferCollectionArtworkForTracks: collection.isAlbum,
          emptyMessage: strings.homeCollectionEmpty,
          errorMessage: strings.homeCollectionLoadError,
          onOpenPlayer: onOpenPlayer,
          onAddToPlaylist: onAddRemoteTracksToPlaylist,
        ),
      ),
    );
  }

  String _collectionKindLabel(
    HomeRecommendationCollection collection,
    AppStrings strings,
  ) {
    return switch (collection.kind) {
      HomeRecommendationCollectionKind.mix => strings.mix,
      HomeRecommendationCollectionKind.playlist => strings.playlist,
      HomeRecommendationCollectionKind.album => strings.album,
    };
  }
}

class _RecentTrackCard extends ConsumerWidget {
  const _RecentTrackCard({
    required this.track,
    required this.width,
    required this.onTap,
  });

  final LocalTrack track;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final shapeStyle =
        theme.extension<AppShapeTheme>()?.style ?? AppShapeStyle.editorial;
    final cardRadius = appCardRadiusFor(context);
    final cardColor = shapeStyle == AppShapeStyle.organic
        ? AppColors.homeCardSurfaceFor(context)
        : Colors.transparent;
    final isFavorite = ref.watch(
      favoriteTrackIdsProvider.select((ids) => ids.contains(track.id)),
    );
    return RepaintBoundary(
      child: SizedBox(
        key: const ValueKey('home-recent-card'),
        width: width,
        child: Material(
          color: cardColor,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(cardRadius),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(cardRadius),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.all(
                shapeStyle == AppShapeStyle.organic ? 8 : 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      _HomeArtwork(
                        source: track.thumbnailPath ?? track.thumbnailUrl,
                        surfaceKey: ValueKey('home-recent-artwork-${track.id}'),
                      ),
                      if (isFavorite)
                        const Positioned(
                          top: 2,
                          right: 2,
                          child: FavoriteStarBadge(iconSize: 18),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  MarqueeText(
                    track.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artist,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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

class _HomeArtwork extends StatelessWidget {
  const _HomeArtwork({
    required this.source,
    required this.surfaceKey,
    this.fallbackSource,
  });

  final String? source;
  final String? fallbackSource;
  final Key surfaceKey;

  @override
  Widget build(BuildContext context) {
    return _HomeArtworkFrame(
      surfaceKey: surfaceKey,
      child: ProportionalArtwork(
        source: source,
        fallbackSource: fallbackSource,
        cacheWidth: 320,
        fallback: const _HomeImageFallback(icon: Icons.music_note_rounded),
      ),
    );
  }
}

class _HomeArtworkFrame extends StatelessWidget {
  const _HomeArtworkFrame({required this.surfaceKey, required this.child});

  final Key surfaceKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      key: surfaceKey,
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(appArtworkRadiusFor(context)),
        child: child,
      ),
    );
  }
}

class _HomeImageFallback extends StatelessWidget {
  const _HomeImageFallback({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(
        icon,
        size: 28,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _HomeEmptyText extends StatelessWidget {
  const _HomeEmptyText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _HomeLoadingShelf extends StatelessWidget {
  const _HomeLoadingShelf();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 110,
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

String? _firstHomeArtworkSource(Iterable<String?> candidates) {
  for (final candidate in candidates) {
    final normalized = candidate?.trim();
    if (normalized != null && normalized.isNotEmpty) {
      return normalized;
    }
  }
  return null;
}

double _homeShelfHeight(
  BuildContext context, {
  required double cardWidth,
  required double minimumHeight,
}) {
  final theme = Theme.of(context);
  final textHeight =
      _singleLineTextHeight(
        context,
        theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800),
      ) +
      _singleLineTextHeight(context, theme.textTheme.bodySmall);
  final artworkExtent = cardWidth - 16;
  final requiredHeight = 16 + artworkExtent + 8 + 2 + textHeight;
  // Leave a little breathing room for Flutter's actual font metrics and
  // accessibility scaling. Fredoka's line box can be a few pixels taller than
  // TextPainter's measured glyph height, which otherwise clips the last row.
  return math.max(minimumHeight, requiredHeight.ceilToDouble() + 8);
}

double _singleLineTextHeight(BuildContext context, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: 'Ag', style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

class _HomeOfflineReadyBanner extends StatelessWidget {
  const _HomeOfflineReadyBanner({
    required this.trackCount,
    required this.strings,
    required this.onPlayOffline,
  });

  final int trackCount;
  final AppStrings strings;
  final VoidCallback onPlayOffline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final spanish = strings.language != 'en';

    return Container(
      key: const ValueKey('home-offline-ready-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            const Color(0xFF1565C0).withValues(alpha: 0.34),
            visual.primaryAccent.withValues(alpha: 0.14),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFF64B5F6).withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.offline_pin_rounded,
              color: Color(0xFF90CAF9),
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  spanish ? 'Listo sin conexión' : 'Ready offline',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  spanish
                      ? '$trackCount canciones guardadas para sonar al instante'
                      : '$trackCount saved tracks ready to play instantly',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            key: const ValueKey('home-offline-quick-play'),
            onPressed: onPlayOffline,
            icon: const Icon(Icons.shuffle_rounded, size: 17),
            label: Text(spanish ? 'Sonar' : 'Play'),
          ),
        ],
      ),
    );
  }
}

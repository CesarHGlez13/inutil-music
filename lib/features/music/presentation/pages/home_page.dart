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
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/theme/inutil_icons.dart';
import '../../../../core/theme/inutix_seasonal_theme.dart';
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
import '../widgets/free_hires_flac_shelf.dart';
import '../providers/music_providers.dart';
import '../providers/local_track_index_provider.dart';
import '../providers/personalized_releases_provider.dart';
import '../providers/smart_cache_provider.dart';
import '../providers/taste_profile_provider.dart';
import '../providers/track_selection_controller.dart';
import '../providers/video_preview_provider.dart';
import '../skins/skin_data_bridge.dart';
import '../skins/skin_shell.dart';
import '../widgets/algorithm_control_settings.dart';
import '../widgets/animated_voice_search_button.dart';
import '../widgets/echo_memory_sheet.dart';
import '../widgets/experience_personalizing_screen.dart';
import '../widgets/hum_search_sheet.dart';
import '../widgets/taste_onboarding_sheet.dart';
import '../widgets/inutil_account_dialog.dart';
import '../widgets/user_profile_avatar.dart';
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

part 'home_navigation_chrome.dart';
part 'home_feed_view.dart';
part 'home_feed_cards.dart';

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
      // Close an open inline-lyrics drawer first when one exists.
      if (PlayerPanel.closeActiveInlineLyricsDrawer()) {
        _schedulePlayerHistoryEntry();
        return;
      }
      // The explicit history restore is authoritative, but it can fail when
      // _viewHistory is empty or only contains the player itself (e.g. the
      // player was entered directly via notification). Fall back to the
      // previously selected tab so the player never traps the user.
      if (_restorePreviousView(fallback: _homeIndex)) {
        return;
      }
      _setSelectedIndex(_homeIndex, recordHistory: false);
      return;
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
      final showTour =
          await InutilOnboardingTour.shouldShow() ||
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
    ref.listen<ListeningRoomGuestNotice?>(listeningRoomGuestNoticeProvider, (
      previous,
      next,
    ) {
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
    });
    _scheduleHomeFeedActivityUpdate();
    // Clones de interfaz completa (Apple Music / TIDAL / Spotify / YouTube
    // Music). El shell nativo de abajo se conserva intacto como tema
    // "Original"; aquí sólo se cambia la presentación visual, nunca la
    // lógica de reproducción, feeds ni seguridad.
    // Detail routes pushed above the shell request a shell tab through the
    // bridge before popping back; honour that request here. ref.listen is
    // only valid inside build (Riverpod), hence its home here.
    ref.listen<int>(
      skinnedShellBridgeProvider.select((snapshot) => snapshot.seq),
      (_, _) {
        if (!mounted) return;
        final request = ref.read(skinnedShellBridgeProvider).request;
        if (request >= 0 && request != _selectedIndex) {
          _setSelectedIndex(request);
        }
      },
    );
    final interfaceSkin = ref.watch(
      settingsControllerProvider.select(
        (settings) =>
            settings.value?.interfaceTheme ?? AppInterfaceTheme.original,
      ),
    );
    // Publish the live shell indices so pushed detail routes (album, artist,
    // releases) can render the faithful skinned bottom chrome instead of the
    // native mini player with its user-configured particle effects.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(skinnedShellBridgeProvider.notifier)
          .publish(
            home: _homeIndex,
            search: _searchIndex,
            local: _localIndex,
            library: _libraryIndex,
            settings: _settingsIndex,
            player: _playerIndex,
            selected: _selectedIndex,
          );
    });
    if (interfaceSkin != AppInterfaceTheme.original) {
      return Focus(
        key: const ValueKey('skin-playback-keyboard-shortcut'),
        focusNode: _desktopPlaybackShortcutFocus,
        autofocus: AppPlatform.isDesktop,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _handleDesktopPlaybackKey,
        child: PopScope(
          canPop: _isPlayerSelected && _playerHistoryEntry != null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              _handleSystemBack();
            }
          },
          child: Scaffold(
            backgroundColor: interfaceSkin.canvasColor,
            resizeToAvoidBottomInset: true,
            body: _MobilePlaybackSystemBars(
              playerVisible: _isPlayerSelected,
              regionKey: const ValueKey('skin-shell-status-bar-style'),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 320),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: SkinnedInterfaceShell(
                  key: ValueKey('skinned-shell-${interfaceSkin.code}'),
                  skin: interfaceSkin,
                  selectedIndex: _selectedIndex,
                  homeIndex: _homeIndex,
                  searchIndex: _searchIndex,
                  localIndex: _localIndex,
                  libraryIndex: _libraryIndex,
                  settingsIndex: _settingsIndex,
                  playerIndex: _playerIndex,
                  systemBottomInset: _shellSystemBottomInset(context),
                  libraryNavigationController: _libraryNavigationController,
                  localMusicNavigationController:
                      _localMusicNavigationController,
                  settingsNavigationController: _settingsNavigationController,
                  onSelectIndex: _setSelectedIndex,
                  onOpenPlayer: () => _setSelectedIndex(_playerIndex),
                  onCollapsePlayer: _handleSystemBack,
                  onOpenSearch: _openSearch,
                  onAddRemoteTracksToPlaylist: _addRemoteTracksToPlaylist,
                ),
              ),
            ),
          ),
        ),
      );
    }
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
      if (index != _selectedIndex && !AppPlatform.isFlutterTest) {
        HapticFeedback.selectionClick();
      }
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

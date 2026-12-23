import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/errors/app_exception.dart';
import '../../../../core/firebase/firebase_auth_service.dart';
import '../../../../core/firebase/firebase_firestore_service.dart';
import '../../../../core/security/inutix_security_guard.dart';
import '../../../../core/firebase/firebase_playback_sync_service.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/firebase/listening_room_service.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../services/player/cast_aware_player_service.dart';
import '../../../../services/player/playback_preload_coordinator.dart';
import 'android_auto_media_browser.dart';
import 'audio_route_providers.dart';
import 'audio_source_providers.dart';
import 'listening_room_providers.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/inutix_seasonal_theme.dart';
import '../../../../core/utils/bounded_byte_stream.dart';
import '../../../../core/utils/cached_artwork_image_provider.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../core/utils/safe_file_name.dart';
import '../../../../services/downloader/audio_stream_resolver.dart';
import '../../../../services/downloader/downloader_service.dart';
import '../../../../services/downloader/download_audio_metadata_service.dart';
import '../../../../services/downloader/innertube_audio_resolver.dart';
import '../../../../services/downloader/innertube_download_service.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/smart_cache/smart_cache_service.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../../../services/audio_sources/audio_source_policy.dart';
import '../../../../services/audio_sources/audio_format_details.dart';
import '../../../../services/video_preview/video_preview_resolver.dart';
import '../../../../services/live/tiktok_live_command_service.dart';
import '../../../../services/downloader/fallback_audio_resolver.dart';
import '../../../../services/jiosaavn/jiosaavn_audio_resolver.dart';
import '../../../../services/lyrics/lyrics_service.dart';
import '../../../../services/search/secondary_catalog_search_service.dart';
import '../../../../services/soundcloud/soundcloud_audio_resolver.dart';
import '../../../../services/media_vault/inutix_media_vault_client.dart';
import '../../../../services/recommendations/session_skip_feedback.dart';
import '../../../../services/visual_track_identity.dart';
import '../../../../services/lyrics/better_lyrics_service.dart';
import '../../../../services/lyrics/fallback_lyrics_service.dart';
import '../../../../services/lyrics/youlyplus_lyrics_service.dart';
import '../../../../services/lyrics/lyrics_romanization_service.dart';
import '../../../../services/lyrics/lyrics_translation_service.dart';
import '../../../../services/media_session/desktop_media_session.dart';
import '../../../../services/media_session/desktop_media_session_binding.dart';
import '../../../../services/media_session/desktop_media_session_factory.dart';
import '../../../../services/notifications/android_media_notification_bridge.dart';
import '../../../../services/player/just_audio_player_service.dart';
import '../../../../services/player/media_kit_player_service.dart';
import '../../../../services/player/notification_artwork_service.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/recommendations/recommendations.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../../../../services/sharing/incoming_csv_file_service.dart';
import '../../../../services/sharing/incoming_track_link_service.dart';
import '../../../../services/sharing/lyrics_share_photo_service.dart';
import '../../../../services/sharing/track_share_service.dart';
import '../../../../services/sharing/playlist_csv_share_service.dart';
import '../../../../services/sharing/youtube_music_playlist_share_service.dart';
import '../../../../services/sharing/youtube_music_link.dart';
import '../../../../services/storage/backup_service.dart';
import '../../../../services/storage/app_background_image_service.dart';
import '../../../../services/storage/profile_avatar_service.dart';
import '../../../../services/storage/library_csv_import_service.dart';
import '../../../../services/storage/library_csv_service.dart';
import '../../../../services/storage/library_operation_coordinator.dart';
import '../../../../services/storage/local_database_service.dart';
import '../../../../services/storage/local_database_shutdown_coordinator.dart';
import '../../../../services/storage/local_library_reconciler.dart';
import '../../../../services/widgets/home_screen_widget_sync.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../../../services/youtube_music/search_browse_catalog_cache.dart';
import '../../../../services/youtube_music/search_browse_artwork_cache.dart';
import '../../../../services/youtube_music/shared_preferences_visitor_data_store.dart';
import '../../../../services/youtube_music/playback/playback.dart';
import '../../../../services/youtube_music/account/youtube_music_account.dart'
    as ytm_account;
import '../../../../services/youtube_music/playlist_sync/playlist_account_sync_coordinator.dart';
import '../../../../services/youtube_music/playlist_sync/playlist_sync_engine.dart';
import '../../../../services/youtube_music/playlist_sync/playlist_sync_consent_store.dart';
import '../../../../services/youtube_music/playlist_sync/playlist_sync_models.dart';
import '../../../../services/youtube_music/playlist_sync/playlist_sync_store.dart';
import '../../../../services/youtube_music/playlist_sync/playlist_three_way_merger.dart';
import '../../../../services/youtube_music/playlist_sync/sqlite_playlist_sync_store.dart';
import '../../../../services/youtube_music/playlist_sync/youtube_music_account_playlist_gateway.dart';
import '../../data/datasources/local_music_datasource.dart';
import '../../data/datasources/playback_resume_store.dart';
import '../../data/datasources/remote_music_datasource.dart';
import '../../data/models/track_info_model.dart';
import '../../data/repositories/catalog_playlist_repository_impl.dart';
import '../../data/repositories/library_repository_impl.dart';
import '../../data/repositories/music_repository_impl.dart';
import '../../domain/entities/download_options.dart';
import '../../domain/entities/download_result.dart';
import '../../domain/entities/catalog_playlist.dart';
import '../../domain/entities/catalog_track.dart';
import '../../domain/entities/playlist_entry.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/lyrics.dart';
import '../../domain/entities/lyrics_provider.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/track_info.dart';
import '../../domain/entities/search_result.dart';
import '../../domain/repositories/library_repository.dart';
import '../../domain/repositories/music_repository.dart';
import '../../domain/usecases/download_audio.dart';
import '../../domain/usecases/get_playback_info.dart';
import '../../domain/usecases/get_history.dart';
import '../../domain/usecases/get_library_tracks.dart';
import '../../domain/usecases/get_playlists.dart';
import '../../domain/usecases/get_track_info.dart';
import '../../domain/usecases/search_tracks.dart';
import 'app_strings.dart';
import 'home_feed_activity_provider.dart';
import 'local_audio_availability.dart';
import 'local_audio_quality_provider.dart';
import 'lyrics_animation_style.dart';
import 'live_widget_style.dart';
import 'mini_player_background_mode.dart';
import 'mini_player_mode.dart';
import 'player_artwork_style.dart';
import 'player_style.dart';
import 'player_font.dart';
import 'playlist_artwork_providers.dart';
import 'youtube_music_auth_controller.dart';
import 'player/catalog_playback_item.dart';
import 'player/catalog_playlist_playback.dart';
import 'player/playback_identity.dart';
import 'player/recommendation_playback_item.dart';
import 'player/recommendation_queue_extension_coordinator.dart';
import 'player/related_radio_queue_extender.dart';
import 'player/remote_playback_source_factory.dart';
import 'player/remote_prefetch_coordinator.dart';
import 'player/remote_playback_retry_coordinator.dart';

export 'app_strings.dart';
export 'home_feed_activity_provider.dart';
export 'lyrics_animation_style.dart';
export 'live_widget_style.dart';
export 'mini_player_background_mode.dart';
export 'mini_player_mode.dart';
export 'player_artwork_style.dart';
export 'player_style.dart';
export 'player_font.dart';
export 'player/catalog_playback_item.dart';
export 'player/catalog_playlist_playback.dart';
export 'player/playback_identity.dart';
export 'player/recommendation_playback_item.dart';
export 'player/recommendation_queue_extension_coordinator.dart';
export 'player/remote_playback_source_factory.dart';
export 'player/remote_prefetch_coordinator.dart';
export 'player/remote_playback_retry_coordinator.dart';
export '../../domain/entities/lyrics_romanization_language.dart';
export '../../domain/entities/lyrics_provider.dart';

part 'app_strings_provider.dart';
part 'download_controller.dart';
part 'audio_quality_upgrade_coordinator.dart';
part 'player/downloaded_audio_playback.dart';
part 'download_metadata_refresh_controller.dart';
part 'download_directory_migrator.dart';
part 'local_track_download_helper.dart';
part 'library_csv_transfer_controller.dart';
part 'lyrics_offset_controller.dart';
part 'playback_history_tracker.dart';
part 'player/player_queue_components.dart';
part 'player/player_playback_coordinators.dart';
part 'player/playback_history_track_factory.dart';
part 'player_controller.dart';
part 'player/player_session_and_live_extension.dart';
part 'player/player_remote_playback_extension.dart';
part 'player/player_remote_recovery_extension.dart';
part 'player/player_local_shuffle_and_prefetch_extension.dart';
part 'playlists_controller.dart';
part 'remote_playback_cache.dart';
part 'remote_track_resolver.dart';
part 'search_browse_controller.dart';
part 'search_controller.dart';
part 'settings_controller.dart';
part 'sleep_timer_controller.dart';
part 'tiktok_live_controller.dart';
part 'youtube_music_playlist_sync_controller.dart';
part 'home_recommendations_providers.dart';

final homeScreenWidgetSyncProvider = Provider<void>((ref) {
  if (!AppPlatform.isMobile) return;
  final supportsQueue = AppPlatform.isAndroid;
  final widgetSync = HomeScreenWidgetSync(
    supportsQueue: supportsQueue,
    onAction: (action) async {
      await ref.read(playerControllerProvider.future);
      final player = ref.read(playerControllerProvider.notifier);
      final queueSelection = RegExp(r'^queue:(\d+)$').firstMatch(action);
      if (queueSelection != null) {
        final index = int.tryParse(queueSelection.group(1)!);
        if (index != null) await player.playQueueIndex(index);
        return;
      }
      switch (action) {
        case 'toggle':
          await player.togglePlayPause();
        case 'next':
          await player.playNext();
        case 'previous':
          await player.playPrevious();
        case 'repeat':
          player.cycleRepeatMode();
        case 'favorite':
          await player.toggleCurrentFavorite();
      }
    },
  );

  void publish() {
    final snapshot = ref.read(playerControllerProvider).value;
    final accent =
        ref.read(settingsControllerProvider).value?.accent ?? AppAccent.white;
    final language =
        ref.read(settingsControllerProvider).value?.language ??
        AppLanguage.spanish;
    final hasTrack =
        snapshot?.trackId != null || (snapshot?.title?.isNotEmpty ?? false);
    final currentTrackId = snapshot?.trackId;
    final isFavorite =
        currentTrackId != null &&
        ref.read(favoriteTrackIdsProvider).contains(currentTrackId);
    final playbackQueue = supportsQueue
        ? ref.read(playbackQueueProvider)
        : null;
    var currentQueueIndex = playbackQueue?.currentIndex ?? -1;
    final focusedEntry =
        playbackQueue != null &&
            currentQueueIndex >= 0 &&
            currentQueueIndex < playbackQueue.entries.length
        ? playbackQueue.entries[currentQueueIndex]
        : null;
    if (playbackQueue != null &&
        currentTrackId != null &&
        focusedEntry?.id != currentTrackId) {
      final snapshotIndex = playbackQueue.entries.indexWhere(
        (entry) => entry.id == currentTrackId,
      );
      if (snapshotIndex >= 0) currentQueueIndex = snapshotIndex;
    }
    widgetSync.publish(
      trackId: hasTrack ? snapshot?.trackId : null,
      title: hasTrack ? snapshot?.title : null,
      artist: hasTrack ? snapshot?.artist : null,
      artworkUrl: hasTrack ? snapshot?.thumbnailUrl : null,
      isPlaying: snapshot?.status == PlayerStatus.playing,
      isFavorite: isFavorite,
      repeatMode: snapshot?.repeatMode.name ?? 'off',
      accentColor: accent.seedColor.toARGB32(),
      languageCode: language.code,
      queue: playbackQueue == null
          ? const []
          : playbackQueue.entries
                .asMap()
                .entries
                .map(
                  (queueItem) => <String, String>{
                    'queueIndex': '${queueItem.key}',
                    'id':
                        queueItem.value.logicalEntryId?.trim().isNotEmpty ==
                            true
                        ? queueItem.value.logicalEntryId!.trim()
                        : queueItem.value.id,
                    'title': queueItem.value.title,
                    'artist': queueItem.value.artist,
                    if (queueItem.value.thumbnailUrl?.trim().isNotEmpty == true)
                      'artworkUrl': queueItem.value.thumbnailUrl!.trim(),
                  },
                )
                .toList(growable: false),
      currentQueueIndex: currentQueueIndex,
    );
  }

  ref.listen(
    playerControllerProvider.select((value) {
      final snapshot = value.value;
      return (
        trackId: snapshot?.trackId,
        title: snapshot?.title,
        artist: snapshot?.artist,
        artworkUrl: snapshot?.thumbnailUrl,
        status: snapshot?.status,
        repeatMode: snapshot?.repeatMode,
      );
    }),
    (_, _) => publish(),
    fireImmediately: true,
  );
  ref.listen(
    settingsControllerProvider.select(
      (value) => (accent: value.value?.accent, language: value.value?.language),
    ),
    (_, _) => publish(),
  );
  ref.listen(favoriteTrackIdsProvider, (_, _) => publish());
  if (supportsQueue) {
    ref.listen(playbackQueueProvider, (_, _) => publish());
  }
  ref.onDispose(widgetSync.dispose);
});

String _innerTubeDeviceRegion() {
  final country = PlatformDispatcher.instance.locale.countryCode
      ?.trim()
      .toUpperCase();
  return country != null && RegExp(r'^[A-Z]{2}$').hasMatch(country)
      ? country
      : 'US';
}

final innerTubePlaybackServiceProvider = Provider<InnerTubePlaybackService>((
  ref,
) {
  final platform = AppPlatform.current;
  final supportsChallenges =
      HeadlessInAppWebViewJavaScriptRuntime.supportsPlatform(platform);
  final isMobile = AppPlatform.isMobile;
  final mobileTransport = isMobile
      ? IoInnerTubeTransport(connectionTimeout: const Duration(seconds: 4))
      : null;
  final service = InnerTubePlaybackService(
    transport: mobileTransport,
    validator: isMobile
        ? IoInnerTubeStreamValidator(timeout: const Duration(seconds: 4))
        : null,
    router: isMobile
        ? InnerTubeClientRouter(
            profiles: const <InnerTubeClientProfile>[
              InnerTubeClientRegistry.visionOS,
              InnerTubeClientRegistry.visionOS01,
              InnerTubeClientRegistry.webEmbedded,
              InnerTubeClientRegistry.mweb,
              InnerTubeClientRegistry.webMusic,
              InnerTubeClientRegistry.androidSdkless,
            ],
            primaryKey: InnerTubeClientRegistry.visionOS.key,
            failuresBeforeCooldown: 1,
            baseCooldown: const Duration(minutes: 5),
          )
        : null,
    firstAttemptTimeout: isMobile
        ? const Duration(milliseconds: 3500)
        : const Duration(seconds: 6),
    requestTimeout: isMobile
        ? const Duration(seconds: 6)
        : const Duration(seconds: 12),
    onDiagnostic: AppPlatform.isFlutterTest ? null : debugPrint,
    visitorDataStore: const SharedPreferencesInnerTubeVisitorDataStore(),
    ejsSolver: supportsChallenges
        ? EjsSolver(runtime: HeadlessInAppWebViewJavaScriptRuntime())
        : null,
    poTokenProvider: supportsChallenges ? BotGuardPoTokenProvider() : null,
    audioFormatPredicate: platform == AppPlatformType.ios
        ? isAvFoundationCompatibleInnerTubeAudio
        : null,
    language: PlatformDispatcher.instance.locale.languageCode,
    region: _innerTubeDeviceRegion(),
    bootstrapVisitorData: false,
  );
  ref.onDispose(() {
    mobileTransport?.close();
    unawaited(service.dispose());
  });
  return service;
});

final downloaderServiceProvider = Provider<DownloaderService>((ref) {
  late final InnerTubeDownloadService service;
  service = InnerTubeDownloadService(
    playback: ref.watch(innerTubePlaybackServiceProvider),
    catalog: ref.watch(youtubeMusicSearchProvider),
    audioUpgrade: (url, metadata, baseline, shouldContinue) async {
      final policy = ref.read(audioSourcePolicyProvider);
      final monitor = policy.useSingleProfile
          ? null
          : ref.read(audioNetworkMonitorProvider);
      final network = await monitor?.current() ?? AudioNetworkKind.unknown;
      if (!shouldContinue() || !policy.allowsUpgrade(network)) return null;
      final track = metadata ?? await service.getInfo(url);
      if (!shouldContinue()) return null;
      return ref.read(audioSourceUpgradeLookupProvider)(
        track,
        currentBitrate: baseline.bitrate,
        shouldContinue: () =>
            shouldContinue() &&
            ref
                .read(audioSourcePolicyProvider)
                .allowsUpgrade(
                  monitor?.lastKnownKind ?? AudioNetworkKind.unknown,
                ),
      );
    },
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

final downloaderWarmupProvider = FutureProvider<void>((ref) async {
  await ref.watch(downloaderServiceProvider).initialize();
});

final playerServiceProvider = Provider<PlayerService>((ref) {
  final PlayerService local = AppPlatform.isDesktop
      ? MediaKitPlayerService()
      : JustAudioPlayerService();
  // Preserve desktop's native queue/crossfade contract; mobile audio output
  // uses the OS, and Google Cast/DLNA take over only on explicit selection.
  final PlayerService service = AppPlatform.isMobile
      ? CastAwarePlayerService(
          local: local,
          cast: ref.watch(castCoordinatorProvider),
        )
      : local;
  ref.onDispose(service.dispose);
  return service;
});

final skipSilenceSupportedProvider = Provider<bool>(
  (ref) => AppPlatform.supportsSkipSilence,
);

final playbackSpeedSupportedProvider = Provider<bool>(
  (ref) => ref.watch(playerServiceProvider) is PlaybackSpeedCapablePlayer,
);

final audioEffectsSupportedProvider = Provider<bool>(
  (ref) {
    final service = ref.watch(playerServiceProvider);
    return service is AudioEffectsCapablePlayer &&
        (service as AudioEffectsCapablePlayer).supportsAudioEffects;
  },
);

final trackShareServiceProvider = Provider<TrackShareService>((ref) {
  return const SharePlusTrackShareService();
});

final youtubeMusicPlaylistShareServiceProvider =
    Provider<YouTubeMusicPlaylistShareService>((ref) {
      return const SharePlusYouTubeMusicPlaylistShareService();
    });

final playlistCsvShareServiceProvider = Provider<PlaylistCsvShareService>((
  ref,
) {
  return const SharePlusPlaylistCsvShareService();
});

final incomingTrackLinkServiceProvider = Provider<IncomingTrackLinkService>((
  ref,
) {
  return AppLinksIncomingTrackLinkService();
});

final incomingCsvFileServiceProvider = Provider<IncomingCsvFileService>((ref) {
  final service = NativeIncomingCsvFileService();
  ref.onDispose(service.dispose);
  return service;
});

final incomingCsvFileProvider = StreamProvider<IncomingCsvFile>((ref) {
  return ref.watch(incomingCsvFileServiceProvider).files;
});

final inutilTrackLinkCodecProvider = Provider<InutilTrackLinkCodec>((ref) {
  return const InutilTrackLinkCodec();
});

/// Valid Inutil activations, with the occasional cold/warm duplicate removed.
final incomingTrackLinkProvider = StreamProvider<InutilTrackLink>((ref) async* {
  final source = ref.watch(incomingTrackLinkServiceProvider);
  final codec = ref.watch(inutilTrackLinkCodecProvider);
  String? previousIdentity;
  DateTime? previousAt;

  await for (final uri in source.links) {
    final link = codec.tryDecode(uri);
    if (link == null) {
      continue;
    }
    final now = DateTime.now();
    final identity = '${link.videoId}:${link.startSeconds ?? 0}';
    if (identity == previousIdentity &&
        previousAt != null &&
        now.difference(previousAt) <= const Duration(seconds: 2)) {
      continue;
    }
    previousIdentity = identity;
    previousAt = now;
    yield link;
  }
});

/// Public YouTube/YouTube Music links received from Android intents.
///
/// This is deliberately separate from [incomingTrackLinkProvider] so app
/// `inutilmusic://` links keep their exact contract while
/// regular YouTube links can also be offered to Inutix Music by the operating
/// system.
final incomingYouTubeMusicLinkProvider = StreamProvider<YouTubeMusicLink>((
  ref,
) async* {
  final source = ref.watch(incomingTrackLinkServiceProvider);
  const codec = YouTubeMusicLinkCodec();
  String? previousIdentity;
  DateTime? previousAt;

  await for (final uri in source.links) {
    final link = codec.tryDecode(uri);
    if (link == null) continue;
    final identity = [
      link.kind.name,
      link.videoId ?? '',
      link.collectionId ?? '',
    ].join(':');
    final now = DateTime.now();
    if (identity == previousIdentity &&
        previousAt != null &&
        now.difference(previousAt) <= const Duration(seconds: 2)) {
      continue;
    }
    previousIdentity = identity;
    previousAt = now;
    yield link;
  }
});

/// Incoming Listening Room invite links (`inutilmusic://room/<CODE>` or
/// `https://.../room/<CODE>`).
final incomingListeningRoomLinkProvider = StreamProvider<String>((ref) async* {
  final source = ref.watch(incomingTrackLinkServiceProvider);
  String? previousCode;
  DateTime? previousAt;

  await for (final uri in source.links) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'inutilmusic' && scheme != 'http' && scheme != 'https') {
      continue;
    }
    final host = uri.host.toLowerCase();
    final isRoomHost = host == 'room' || host == 'r';
    final hasRoomSegment = uri.pathSegments.any(
      (s) {
        final lower = s.toLowerCase();
        return lower == 'room' || lower == 'r';
      },
    );
    final hasRoomQuery = uri.queryParameters.containsKey('room');
    if (!isRoomHost && !hasRoomSegment && !hasRoomQuery) continue;

    final code = ListeningRoomService.parseRoomCode(uri.toString());
    if (code == null) continue;
    final now = DateTime.now();
    if (code == previousCode &&
        previousAt != null &&
        now.difference(previousAt) <= const Duration(seconds: 2)) {
      continue;
    }
    previousCode = code;
    previousAt = now;
    yield code;
  }
});

final playbackResumeStoreProvider = Provider<PlaybackResumeStore>(
  (ref) => const PlaybackResumeStore(),
);

const _lyricsUserAgent =
    'InutixMusic/${AppConstants.appVersion} '
    '(https://inutilmusic.app)';

int _lyricsProviderMask(SettingsState settings) => settings
    .enabledLyricsProviders
    .fold<int>(0, (mask, value) => mask | (1 << value.index));

// Wait for persisted settings without querying defaults first. The selected
// Future stays stable when alignment, romanization or another setting changes.
final _lyricsProviderConfiguration = settingsControllerProvider.selectAsync(
  _lyricsProviderMask,
);

// A small value signature avoids restarting lyrics/network work when an
// unrelated setting (alignment, romanization, theme, etc.) changes.
final _enabledLyricsProvidersMaskProvider = Provider<int?>((ref) {
  return ref.watch(
    settingsControllerProvider.select((settings) {
      final value = settings.value;
      return value == null ? null : _lyricsProviderMask(value);
    }),
  );
});

final lrclibLyricsServiceProvider = Provider.autoDispose<LyricsService>((ref) {
  final service = LrclibLyricsService(
    userAgent: _lyricsUserAgent,
    // Recent documents remain in RAM while this provider is enabled. Disabling
    // it disposes its client and cancels pending network work too.
    cacheTtl: const Duration(minutes: 15),
    maxCacheEntries: 24,
  );
  ref.onDispose(service.dispose);
  return service;
});

final youLyPlusLyricsServiceProvider = Provider.autoDispose<LyricsService>((
  ref,
) {
  final service = YouLyPlusLyricsService(userAgent: _lyricsUserAgent);
  ref.onDispose(service.dispose);
  return service;
});

final betterLyricsServiceProvider = Provider.autoDispose<LyricsService>((ref) {
  final service = BetterLyricsService(userAgent: _lyricsUserAgent);
  ref.onDispose(service.dispose);
  return service;
});

final lyricsServiceProvider = Provider<LyricsService>((ref) {
  final mask = ref.watch(_enabledLyricsProvidersMaskProvider) ?? 0;
  final providers = <LyricsService>[];
  // Declaration order is the priority, not the order in which toggles were
  // selected. Inactive providers are neither constructed nor queried.
  for (final provider in LyricsProvider.values) {
    if (mask & (1 << provider.index) == 0) continue;
    providers.add(switch (provider) {
      LyricsProvider.lrclib => ref.watch(lrclibLyricsServiceProvider),
      LyricsProvider.youLyPlus => ref.watch(youLyPlusLyricsServiceProvider),
      LyricsProvider.betterLyrics => ref.watch(betterLyricsServiceProvider),
    });
  }
  final service = FallbackLyricsService(
    providers: providers,
    // Riverpod owns the clients, keeping enabled providers' small caches alive
    // across selection changes without retaining disabled clients.
    disposeProviders: false,
  );
  ref.onDispose(service.dispose);
  return service;
});

final lyricsRomanizationServiceProvider = Provider<LyricsRomanizationService>((
  ref,
) {
  final service = LyricsRomanizationService();
  ref.onDispose(service.dispose);
  return service;
});

final lyricsTranslationServiceProvider = Provider<LyricsTranslationService>((
  ref,
) {
  final service = LyricsTranslationService();
  ref.onDispose(service.dispose);
  return service;
});

final currentLyricsDocumentProvider = Provider.autoDispose<LyricsDocument?>((
  ref,
) {
  final selected = ref.watch(selectedLyricsControllerProvider);
  if (selected != null) return selected;
  final lookup = ref.watch(currentLyricsLookupProvider);
  return lookup == null
      ? null
      : ref.watch(lyricsProvider(lookup)).asData?.value;
});

final currentLyricsTranslationProvider =
    FutureProvider.autoDispose<TranslatedLyricsView?>((ref) {
      final mode = ref.watch(
        settingsControllerProvider.select(
          (settings) => (
            enabled: settings.value?.lyricsTranslationEnabled == true,
            language: settings.value?.language ?? AppLanguage.spanish,
          ),
        ),
      );
      if (!mode.enabled) return null;
      ref.watch(currentLyricsLookupProvider);
      final lyrics = ref.watch(currentLyricsDocumentProvider);
      if (lyrics == null || lyrics.instrumental || !lyrics.hasContent) {
        return null;
      }
      final request = ref
          .watch(lyricsTranslationServiceProvider)
          .translateDocument(lyrics, targetLanguage: mode.language.code);
      ref.onDispose(request.cancel);
      return request.result;
    }, retry: (_, _) => null);

final currentLyricsLookupProvider = playerControllerProvider.select((player) {
  final snapshot = player.value;
  final metadata = (
    title: snapshot?.title,
    artist: snapshot?.artist,
    album: snapshot?.album,
    duration: snapshot?.duration,
    // A track id is stable when a remote stream URL is refreshed.
    sourceId: snapshot?.trackId ?? snapshot?.sourceUrl,
  );
  final title = metadata.title?.trim();
  if (title == null || title.isEmpty) {
    return null;
  }
  return LyricsLookup(
    title: title,
    artist: metadata.artist?.trim() ?? '',
    album: metadata.album?.trim(),
    duration: metadata.duration,
    sourceId: metadata.sourceId,
  );
});

final currentPlaybackPositionProvider = playerControllerProvider.select(
  (player) => player.value?.position ?? Duration.zero,
);

final lyricsProvider = FutureProvider.autoDispose
    .family<LyricsDocument?, LyricsLookup>((ref, lookup) async {
      await ref.watch(_lyricsProviderConfiguration);
      if (!ref.mounted) return null;
      // On cellular data, wait briefly before firing external lyrics API calls
      // so rapid consecutive track skips don't flood the carrier uplink, and
      // yield while audio is actively loading or low on buffer so lyrics never
      // compete with the audio stream.
      if (!AppPlatform.isFlutterTest &&
          PlaybackNetworkPressure.instance.isMobileData) {
        Future<bool> waitCancellable(Duration duration) async {
          final completer = Completer<void>();
          final timer = Timer(duration, () {
            if (!completer.isCompleted) completer.complete();
          });
          ref.onDispose(() {
            timer.cancel();
            if (!completer.isCompleted) completer.complete();
          });
          await completer.future;
          return ref.mounted;
        }

        if (!await waitCancellable(const Duration(milliseconds: 1200))) {
          return null;
        }
        final pressure = PlaybackNetworkPressure.instance;
        for (var waits = 0;
            waits < 5 && (pressure.isAudioLoading || pressure.isAudioBufferLow);
            waits++) {
          if (!await waitCancellable(const Duration(milliseconds: 500))) {
            return null;
          }
        }
        if (pressure.isAudioLoading || pressure.isAudioBufferLow) {
          return null;
        }
      }
      return ref.watch(lyricsServiceProvider).findLyrics(lookup);
    }, retry: (_, _) => null);

final similarLyricsProvider = FutureProvider.autoDispose
    .family<List<LyricsCandidate>, LyricsLookup>((ref, lookup) async {
      await ref.watch(_lyricsProviderConfiguration);
      if (!ref.mounted) return const [];
      return ref.watch(lyricsServiceProvider).findSimilarLyrics(lookup);
    }, retry: (_, _) => null);

typedef ManualLyricsSearch = ({String title, LyricsLookup context});

final manualLyricsSearchProvider = FutureProvider.autoDispose
    .family<List<LyricsCandidate>, ManualLyricsSearch>((ref, request) async {
      await ref.watch(_lyricsProviderConfiguration);
      if (!ref.mounted) return const [];
      return ref
          .watch(lyricsServiceProvider)
          .searchLyricsByTitle(request.title, context: request.context);
    }, retry: (_, _) => null);

final _currentLyricsSelectionIdentityProvider = playerControllerProvider.select(
  (player) {
    final snapshot = player.value;
    final title = snapshot?.title?.trim();
    if (title == null || title.isEmpty) {
      return null;
    }
    final sourceId = (snapshot?.trackId ?? snapshot?.sourceUrl)?.trim();
    final artist = snapshot?.artist?.trim() ?? '';
    if (sourceId != null && sourceId.isNotEmpty) {
      return 'source:$sourceId';
    }
    return '${title.toLowerCase()}\u0000${artist.toLowerCase()}';
  },
);

/// Keeps an explicitly chosen provider result only for the current song and
/// only in memory. It survives closing/reopening the lyrics route, while a
/// track change immediately discards it.
final selectedLyricsControllerProvider =
    NotifierProvider<SelectedLyricsController, LyricsDocument?>(
      SelectedLyricsController.new,
    );

class SelectedLyricsController extends Notifier<LyricsDocument?> {
  String? _lastIdentity;

  @override
  LyricsDocument? build() {
    // Keep the identity provider alive even while the lyrics route is closed.
    // Rebuilding this notifier through ref.watch can otherwise invalidate it
    // lazily while LyricsPage itself is building, which Riverpod correctly
    // rejects as a build-phase state change.
    _lastIdentity = ref.read(_currentLyricsSelectionIdentityProvider);
    ref.listen<String?>(_currentLyricsSelectionIdentityProvider, (_, next) {
      // Loading/error snapshots may temporarily have no value while the same
      // remote song is being refreshed. They must not discard the listener's
      // manual choice; only another concrete track identity resets it.
      if (next == null) {
        return;
      }
      final previous = _lastIdentity;
      _lastIdentity = next;
      if (previous != next && state != null) {
        state = null;
      }
    });
    ref.listen<int?>(_enabledLyricsProvidersMaskProvider, (previous, next) {
      // A manual result must not bypass a newly disabled provider. Recompute
      // against the new selection, even when the current song stays the same.
      if (next != null && previous != next && state != null) state = null;
    });
    return null;
  }

  void select(LyricsDocument document) => state = document;

  void clear() => state = null;
}

typedef DesktopMediaSessionFactory = DesktopMediaSession? Function();

final desktopMediaSessionFactoryProvider = Provider<DesktopMediaSessionFactory>(
  (ref) =>
      () => AppPlatform.isDesktop || AppPlatform.isMobile
      ? createDesktopMediaSession()
      : null,
);

final desktopMediaSessionRetryBackoffProvider = Provider<List<Duration>>(
  (ref) => const <Duration>[Duration(milliseconds: 500), Duration(seconds: 2)],
);

final desktopMediaSessionProvider = Provider<DesktopMediaSession?>((ref) {
  final session = ref.watch(desktopMediaSessionFactoryProvider)();
  if (session == null) {
    return null;
  }

  PlayerSnapshot? latestSnapshot;
  var latestQueue = const PlaybackQueueState();
  var sessionQueue = DesktopMediaQueue(const <DesktopMediaQueueItem>[]);

  Duration relativeSeekPosition(Duration offset) {
    final snapshot = latestSnapshot;
    if (snapshot == null) {
      return Duration.zero;
    }
    final duration = snapshot.duration;
    final maximum = duration == null || duration <= Duration.zero
        ? snapshot.position + offset.abs()
        : duration;
    final milliseconds = (snapshot.position + offset).inMilliseconds.clamp(
      0,
      maximum.inMilliseconds,
    );
    return Duration(milliseconds: milliseconds.toInt());
  }

  final exploreCategoriesById = <String, SearchBrowseCategory>{};

  final mediaBrowser = AndroidAutoMediaBrowser(
    loadHistory: () => ref.read(databaseServiceProvider).getHistory(),
    loadPlaylists: () =>
        ref.read(databaseServiceProvider).getCatalogPlaylists(),
    loadCatalogPlaylist: (playlistId) =>
        ref.read(databaseServiceProvider).getCatalogPlaylist(playlistId),
    loadLocalTracks: () => ref.read(libraryRepositoryProvider).getLocalTracks(),
    searchSongs: (query, {limit = 15}) =>
        ref.read(youtubeMusicSearchProvider).searchSongs(query, limit: limit),
    loadHomeSections: () async {
      final cachedPersonal = ref.read(homeRecommendationsProvider).value;
      final personalFuture =
          (cachedPersonal != null && cachedPersonal.isNotEmpty)
          ? Future<List<HomeRecommendationSection>>.value(cachedPersonal)
          : ref
                .read(homeRecommendationsProvider.future)
                .timeout(
                  const Duration(milliseconds: 4500),
                  onTimeout: () => const <HomeRecommendationSection>[],
                )
                .catchError((_) => const <HomeRecommendationSection>[]);

      final cachedYtHome = ref
          .read(youtubeMusicHomeRecommendationsProvider)
          .value;
      final ytHomeFuture = (cachedYtHome != null && cachedYtHome.isNotEmpty)
          ? Future<List<HomeRecommendationSection>>.value(cachedYtHome)
          : ref
                .read(youtubeMusicHomeRecommendationsProvider.future)
                .timeout(
                  const Duration(milliseconds: 4500),
                  onTimeout: () => const <HomeRecommendationSection>[],
                )
                .catchError((_) => const <HomeRecommendationSection>[]);

      final fetched = await Future.wait<List<HomeRecommendationSection>>([
        personalFuture,
        ytHomeFuture,
      ]);
      final seenTitles = <String>{};
      final sections = <HomeRecommendationSection>[];
      for (final group in fetched) {
        for (final section in group) {
          final key = section.title.trim().toLowerCase();
          if (key.isEmpty || !seenTitles.add(key)) continue;
          sections.add(section);
        }
      }
      return sections
          .map(
            (section) => AndroidAutoHomeSection(
              title: section.title,
              items: section.items
                  .map<AndroidAutoHomeItem>((item) {
                    return switch (item) {
                      HomeRecommendationTrackItem(:final track) =>
                        AndroidAutoHomeTrack(track),
                      HomeRecommendationCollectionItem(:final collection) =>
                        AndroidAutoHomeCollection(
                          title: collection.title,
                          browseId: collection.browseId,
                          subtitle: collection.subtitle,
                          thumbnailUrl: collection.thumbnailUrl,
                        ),
                      HomeRecommendationArtistItem(:final artist) =>
                        AndroidAutoHomeArtist(
                          name: artist.name,
                          thumbnailUrl: artist.thumbnailUrl,
                        ),
                    };
                  })
                  .toList(growable: false),
            ),
          )
          .toList(growable: false);
    },
    loadCollectionTracks: (browseId) => ref
        .read(homeCollectionTracksProvider(browseId).future)
        .timeout(
          const Duration(seconds: 6),
          onTimeout: () => const <TrackInfo>[],
        ),
    loadExploreCategories: () async {
      final catalog = await ref
          .read(searchBrowseCatalogProvider.future)
          .timeout(
            const Duration(milliseconds: 4000),
            onTimeout: () => SearchBrowseCatalog(
              categories: const <SearchBrowseCategory>[],
              usesLiveYouTubeMusicCategories: false,
            ),
          );
      final artworkCache = ref.read(searchBrowseCategoryArtworkCacheProvider);
      exploreCategoriesById.clear();
      return Future.wait(
        catalog.categories.take(18).map((category) async {
          exploreCategoriesById[category.id] = category;
          final artwork = await artworkCache.read(category.id);
          return AndroidAutoExploreCategory(
            id: category.id,
            title: category.title,
            searchQuery: category.searchQuery,
            artworkUrl: artwork,
          );
        }),
      );
    },
    loadExploreCategoryPage: (autoCategory) async {
      final category = exploreCategoriesById[autoCategory.id];
      if (category == null) {
        return const AndroidAutoExplorePage();
      }
      final page = await ref
          .read(searchBrowseCategoryPageProvider(category).future)
          .timeout(
            const Duration(seconds: 6),
            onTimeout: () => InnerTubeMoodGenrePage(sections: const []),
          );
      final collections = <AndroidAutoHomeCollection>[];
      final tracks = <TrackInfo>[];
      for (final section in page.sections) {
        for (final item in section.items) {
          if (item is InnerTubeHomeCollection) {
            collections.add(
              AndroidAutoHomeCollection(
                title: item.title,
                browseId: item.browseId,
                subtitle: item.subtitle,
                thumbnailUrl: item.thumbnailUrl,
              ),
            );
          } else if (item is InnerTubeHomeSongItem) {
            tracks.add(trackInfoFromInnerTubeSong(item.song));
          }
        }
      }
      return AndroidAutoExplorePage(collections: collections, tracks: tracks);
    },
    playHistoryTrack: (track, {required fallbackQueue}) => ref
        .read(playerControllerProvider.notifier)
        .playFromHistory(track, fallbackQueue: fallbackQueue),
    playCatalogPlaylistItem:
        (selected, {required queue, required playlistId}) => ref
            .read(playerControllerProvider.notifier)
            .playCatalogPlaylist(
              selected,
              queue: queue,
              playlistId: playlistId,
            ),
    playLocalTrack: (track, {required queue}) => ref
        .read(playerControllerProvider.notifier)
        .playLocal(track, queue: queue),
    playRemoteTrack: (track, {queue}) => ref
        .read(playerControllerProvider.notifier)
        .playRemote(track, queue: queue),
    resumePlayback: () => ref.read(playerControllerProvider.notifier).resume(),
    hasActiveTrack: () {
      final snapshot = latestSnapshot;
      return snapshot != null &&
          ((snapshot.trackId?.isNotEmpty ?? false) ||
              (snapshot.title?.isNotEmpty ?? false));
    },
  );

  final callbacks = DesktopMediaSessionCallbacks(
    play: () => ref.read(playerControllerProvider.notifier).resume(),
    pause: () => ref.read(playerControllerProvider.notifier).pause(),
    togglePlayPause: () =>
        ref.read(playerControllerProvider.notifier).togglePlayPause(),
    next: () => ref.read(playerControllerProvider.notifier).playNext(),
    previous: () => ref.read(playerControllerProvider.notifier).playPrevious(),
    stop: () => ref.read(playerControllerProvider.notifier).stop(),
    taskRemoved: () async {
      final player = ref.read(playerControllerProvider.notifier);
      await player.persistPlaybackSessionNow(force: true);
      await player.stop();
    },
    seek: (position) =>
        ref.read(playerControllerProvider.notifier).seek(position),
    seekBy: (offset) => ref
        .read(playerControllerProvider.notifier)
        .seek(relativeSeekPosition(offset)),
    setShuffleEnabled: (enabled) async {
      ref.read(playerControllerProvider.notifier).setShuffleEnabled(enabled);
    },
    setRepeatMode: (mode) async {
      ref.read(playerControllerProvider.notifier).setRepeatMode(mode);
    },
    playQueueIndex: (index) =>
        ref.read(playerControllerProvider.notifier).playQueueIndex(index),
    toggleFavorite: () async {
      await ref.read(playerControllerProvider.notifier).toggleCurrentFavorite();
    },
    toggleShuffle: () async {
      ref.read(playerControllerProvider.notifier).toggleShuffle();
    },
    cycleRepeatMode: () async {
      ref.read(playerControllerProvider.notifier).cycleRepeatMode();
    },
    getBrowseChildren: mediaBrowser.getChildren,
    playFromMediaId: mediaBrowser.playFromMediaId,
    searchMedia: mediaBrowser.search,
    playFromSearch: mediaBrowser.playFromSearch,
    setRemoteVolume: (volume) =>
        ref.read(playerControllerProvider.notifier).setVolume(volume),
  );
  final binding = DesktopMediaSessionBinding(
    session,
    callbacks,
    retryBackoff: ref.watch(desktopMediaSessionRetryBackoffProvider),
  );

  void publishState() {
    final sync = InutilPlaybackSyncService.instance;
    final remoteSession = sync.remoteSession;
    final isRemoteOutput = !sync.isCurrentDeviceActive;

    PlayerSnapshot? snapshot = latestSnapshot;
    if (isRemoteOutput &&
        remoteSession != null &&
        remoteSession.trackId.isNotEmpty) {
      snapshot = PlayerSnapshot(
        status: remoteSession.isPlaying
            ? PlayerStatus.playing
            : PlayerStatus.paused,
        playWhenReady: remoteSession.isPlaying,
        trackId: remoteSession.trackId,
        title: remoteSession.title.isNotEmpty
            ? remoteSession.title
            : snapshot?.title,
        artist: remoteSession.artist.isNotEmpty
            ? remoteSession.artist
            : snapshot?.artist,
        album: remoteSession.album.isNotEmpty
            ? remoteSession.album
            : snapshot?.album,
        thumbnailUrl: remoteSession.thumbnailUrl.isNotEmpty
            ? remoteSession.thumbnailUrl
            : snapshot?.thumbnailUrl,
        position: Duration(milliseconds: remoteSession.estimatedPositionMs),
        duration: remoteSession.durationMs > 0
            ? Duration(milliseconds: remoteSession.durationMs)
            : snapshot?.duration,
        volume: remoteSession.volume.clamp(0.0, 1.0),
        shuffleEnabled: remoteSession.shuffleEnabled,
        repeatMode: switch (remoteSession.repeatMode.toLowerCase()) {
          'all' => PlaybackRepeatMode.all,
          'one' => PlaybackRepeatMode.one,
          _ => PlaybackRepeatMode.off,
        },
        isRemote: true,
      );
    }
    if (snapshot == null) {
      return;
    }
    final queue = latestQueue;
    final currentTrackId = snapshot.trackId;
    var isFavorite = false;
    if (currentTrackId != null && currentTrackId.isNotEmpty) {
      try {
        isFavorite = ref
            .read(favoriteTrackIdsProvider)
            .contains(currentTrackId);
      } catch (_) {
        isFavorite = false;
      }
    }
    final remoteVolume = (remoteSession?.volume ?? snapshot.volume).clamp(
      0.0,
      1.0,
    );
    unawaited(
      binding.update(
        DesktopMediaSessionState.withQueue(
          snapshot: snapshot,
          queue: sessionQueue,
          currentIndex: queue.currentIndex,
          isFavorite: isFavorite,
          isRemoteOutput: isRemoteOutput,
          remoteVolume: remoteVolume,
        ),
      ),
    );
  }

  ref.listen<Set<String>>(favoriteTrackIdsProvider, (_, _) {
    publishState();
  });

  final syncService = InutilPlaybackSyncService.instance;
  syncService.addListener(publishState);

  ref.listen<AsyncValue<PlayerSnapshot>>(playerControllerProvider, (_, next) {
    final snapshot = next.value;
    if (snapshot != null) {
      latestSnapshot = snapshot;
      publishState();
    }
  }, fireImmediately: true);
  ref.listen<PlaybackQueueState>(playbackQueueProvider, (_, next) {
    if (!identical(latestQueue.entries, next.entries)) {
      sessionQueue = DesktopMediaQueue(
        next.entries.map(
          (entry) => DesktopMediaQueueItem(
            id: entry.id,
            title: entry.title,
            artist: entry.artist,
            album: entry.album,
            thumbnailUrl: entry.thumbnailUrl,
          ),
        ),
      );
    }
    latestQueue = next;
    publishState();
  }, fireImmediately: true);

  final unregisterNotificationListeners = AndroidMediaNotificationBridge
      .instance
      .registerListeners(
        onNotificationsEnabled: () {
          unawaited(binding.reassert(force: true));
        },
        onEnsureMediaNotification: () {
          unawaited(binding.reassert(force: false));
        },
      );

  binding.start();
  ref.onDispose(() {
    unregisterNotificationListeners();
    syncService.removeListener(publishState);
    unawaited(() async {
      try {
        await binding.dispose();
      } catch (error, stackTrace) {
        debugPrint(
          'Desktop media session disposal failed: $error\n$stackTrace',
        );
      }
    }());
  });
  return session;
});

final databaseServiceFactoryProvider =
    Provider<LocalDatabaseService Function()>((ref) {
      return LocalDatabaseService.new;
    });

final localDatabaseShutdownCoordinatorProvider =
    Provider<LocalDatabaseShutdownCoordinator>((ref) {
      return LocalDatabaseShutdownCoordinator();
    });

final databaseServiceProvider = Provider<LocalDatabaseService>((ref) {
  final shutdownCoordinator = ref.watch(
    localDatabaseShutdownCoordinatorProvider,
  );
  final service = ref.watch(databaseServiceFactoryProvider)();
  ref.onDispose(() {
    unawaited(() async {
      try {
        await shutdownCoordinator.disposeDatabase(service);
      } catch (error, stackTrace) {
        debugPrint('Database disposal failed: $error\n$stackTrace');
      }
    }());
  });
  return service;
});

final catalogPlaylistsProvider = FutureProvider<List<CatalogPlaylist>>((
  ref,
) async {
  final database = ref.watch(databaseServiceProvider);
  final playlists = await database.getCatalogPlaylists();
  final resolved = await Future.wait(
    playlists.map((playlist) => database.getCatalogPlaylist(playlist.id)),
  );
  return List<CatalogPlaylist>.unmodifiable(
    resolved.whereType<CatalogPlaylist>(),
  );
});

final catalogPlaylistProvider = FutureProvider.family<CatalogPlaylist?, String>(
  (ref, playlistId) {
    return ref.watch(databaseServiceProvider).getCatalogPlaylist(playlistId);
  },
);

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(
    ref.watch(databaseServiceProvider),
    ref.watch(libraryOperationCoordinatorProvider),
  );
});

final libraryOperationCoordinatorProvider =
    Provider<LibraryOperationCoordinator>((ref) {
      final coordinator = LibraryOperationCoordinator();
      ref.onDispose(coordinator.dispose);
      return coordinator;
    });

final youtubeMusicSearchProvider = Provider<YouTubeMusicSearch>((ref) {
  final service = InnerTubeSearchService(
    visitorDataStore: const SharedPreferencesInnerTubeVisitorDataStore(),
    region: _innerTubeDeviceRegion(),
  );
  ref.onDispose(service.dispose);
  return service;
});

final youtubeMusicSearchSuggestionsProvider =
    Provider<YouTubeMusicSearchSuggestions?>((ref) {
      final search = ref.watch(youtubeMusicSearchProvider);
      return search is YouTubeMusicSearchSuggestions
          ? search as YouTubeMusicSearchSuggestions
          : null;
    });

/// Keeps a recently closed remote detail page warm long enough for normal
/// back-and-forth navigation, without retaining every collection opened during
/// the whole application session.
final remoteDetailTracksCacheDurationProvider = Provider<Duration>(
  (_) => const Duration(minutes: 5),
);

void _retainRemoteDetailTracks(Ref ref) {
  final duration = ref.watch(remoteDetailTracksCacheDurationProvider);
  final cacheLink = ref.keepAlive();
  final cacheTimer = Timer(duration, cacheLink.close);
  ref.onDispose(cacheTimer.cancel);
}

/// Presentation-ready metadata and tracks for a public YouTube Music
/// collection. Nullable header fields let the detail page retain its localized
/// fallback labels for private or changing playlist layouts.
class RemoteCollectionData {
  RemoteCollectionData({
    required List<TrackInfo> tracks,
    this.title,
    this.subtitle,
    this.artworkSource,
  }) : tracks = List<TrackInfo>.unmodifiable(tracks);

  final String? title;
  final String? subtitle;
  final String? artworkSource;
  final List<TrackInfo> tracks;
}

typedef YouTubeMusicAuthenticatedPlaylistLoader =
    Future<ytm_account.RemotePlaylistSnapshot> Function(String playlistId);

/// Authenticated playlist reader kept as a narrow, injectable boundary.
///
/// Public collection pages continue to use anonymous InnerTube first. This
/// loader is only consulted by incoming playlist links when that public read
/// cannot expose any tracks (for example, a private playlist created by the
/// active Inutil account).
final youtubeMusicAuthenticatedPlaylistLoaderProvider =
    Provider<YouTubeMusicAuthenticatedPlaylistLoader?>((ref) {
      final gateway = ref.watch(
        youtubeMusicAuthenticatedAccountGatewayProvider,
      );
      return gateway?.getPlaylist;
    });

String? _nonEmptyCollectionText(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

final homeCollectionDetailProvider = FutureProvider.autoDispose
    .family<RemoteCollectionData, String>((ref, browseId) async {
      _retainRemoteDetailTracks(ref);
      final normalizedBrowseId = browseId.trim();
      if (normalizedBrowseId.isEmpty) {
        throw ArgumentError.value(browseId, 'browseId', 'Must not be empty.');
      }
      final search = ref.watch(youtubeMusicSearchProvider);
      if (search is YouTubeMusicCollectionDetailLookup) {
        final detail = await (search as YouTubeMusicCollectionDetailLookup)
            .getCollectionDetail(
              normalizedBrowseId,
              limit: innerTubeDetailResultLimit,
            );
        final tracks = detail.songs
            .map(trackInfoFromInnerTubeSong)
            .toList(growable: false);
        return RemoteCollectionData(
          title: _nonEmptyCollectionText(detail.title),
          subtitle: _nonEmptyCollectionText(detail.subtitle),
          artworkSource:
              _nonEmptyCollectionText(detail.thumbnailUrl) ??
              (tracks.isEmpty ? null : tracks.first.thumbnailUrl),
          tracks: tracks,
        );
      }

      // Compatibility path for test doubles and alternate catalog adapters
      // that only implement the original songs-only contract.
      final tracks = await ref.watch(
        homeCollectionTracksProvider(normalizedBrowseId).future,
      );
      return RemoteCollectionData(
        artworkSource: tracks.isEmpty ? null : tracks.first.thumbnailUrl,
        tracks: tracks,
      );
    });

/// Resolves a playlist opened from a public link without penalizing public
/// playlists: anonymous InnerTube remains first and wins whenever it returns
/// tracks. An authenticated account read is a bounded fallback for private
/// synchronized playlists whose anonymous representation is empty.
final incomingYouTubeMusicPlaylistDetailProvider = FutureProvider.autoDispose
    .family<RemoteCollectionData, String>((ref, browseId) async {
      _retainRemoteDetailTracks(ref);
      final normalizedBrowseId = browseId.trim();
      if (normalizedBrowseId.isEmpty) {
        throw ArgumentError.value(browseId, 'browseId', 'Must not be empty.');
      }

      final anonymousFuture = ref.watch(
        homeCollectionDetailProvider(normalizedBrowseId).future,
      );
      final authenticatedLoader = ref.watch(
        youtubeMusicAuthenticatedPlaylistLoaderProvider,
      );

      RemoteCollectionData? anonymous;
      Object? anonymousError;
      StackTrace? anonymousStackTrace;
      try {
        anonymous = await anonymousFuture;
        if (anonymous.tracks.isNotEmpty) {
          return anonymous;
        }
      } catch (error, stackTrace) {
        anonymousError = error;
        anonymousStackTrace = stackTrace;
      }

      final playlistId = canonicalYouTubeMusicPlaylistId(normalizedBrowseId);
      if (authenticatedLoader != null && playlistId != null) {
        try {
          final snapshot = await authenticatedLoader(playlistId);
          // Detail pages can safely present a bounded partial snapshot. A
          // very large private playlist is still more useful than the empty
          // anonymous representation, while synchronization keeps requiring
          // complete snapshots in its own stricter path.
          return _remoteCollectionDataFromAuthenticatedPlaylist(snapshot);
        } catch (error) {
          debugPrint('Authenticated playlist link fallback failed: $error');
        }
      }

      if (anonymous != null) {
        return anonymous;
      }
      if (anonymousError != null && anonymousStackTrace != null) {
        Error.throwWithStackTrace(anonymousError, anonymousStackTrace);
      }
      throw StateError('The playlist could not be resolved.');
    });

final incomingYouTubeMusicPlaylistTracksProvider = FutureProvider.autoDispose
    .family<List<TrackInfo>, String>((ref, browseId) async {
      final detail = await ref.watch(
        incomingYouTubeMusicPlaylistDetailProvider(browseId).future,
      );
      return detail.tracks;
    });

RemoteCollectionData _remoteCollectionDataFromAuthenticatedPlaylist(
  ytm_account.RemotePlaylistSnapshot snapshot,
) {
  final tracks = <TrackInfo>[];
  for (final entry in snapshot.entries) {
    final videoId = entry.videoId?.trim();
    if (!entry.isAvailable || videoId == null || videoId.isEmpty) {
      continue;
    }
    tracks.add(
      TrackInfo(
        id: videoId,
        title: entry.title,
        artist: entry.artist.isEmpty ? 'Desconocido' : entry.artist,
        artists: entry.artists,
        artistBrowseIds: entry.artistBrowseIds,
        album: entry.album,
        duration: entry.duration,
        thumbnailUrl:
            youtubeThumbnailSourceForVideoId(videoId) ?? entry.thumbnailUrl,
        catalogThumbnailUrl: entry.thumbnailUrl,
        url: Uri.https('www.youtube.com', '/watch', <String, String>{
          'v': videoId,
        }).toString(),
        metadataSource: TrackMetadataSource.youtubeMusic,
      ),
    );
  }
  final summary = snapshot.summary;
  return RemoteCollectionData(
    title: _nonEmptyCollectionText(summary?.title),
    subtitle: _nonEmptyCollectionText(summary?.owner),
    artworkSource:
        _nonEmptyCollectionText(summary?.thumbnailUrl) ??
        (tracks.isEmpty ? null : tracks.first.thumbnailUrl),
    tracks: tracks,
  );
}

final homeCollectionTracksProvider = FutureProvider.autoDispose
    .family<List<TrackInfo>, String>((ref, browseId) async {
      _retainRemoteDetailTracks(ref);
      final normalizedBrowseId = browseId.trim();
      if (normalizedBrowseId.isEmpty) {
        throw ArgumentError.value(browseId, 'browseId', 'Must not be empty.');
      }
      final search = ref.watch(youtubeMusicSearchProvider);
      const automixBrowsePrefix = 'VLRDAMVM';
      if (normalizedBrowseId.startsWith(automixBrowsePrefix) &&
          search is YouTubeMusicRelated) {
        final rawSeed = normalizedBrowseId.substring(
          automixBrowsePrefix.length,
        );
        final seedVideoId = const InutilTrackLinkCodec().extractVideoId(
          rawSeed,
        );
        if (seedVideoId != null) {
          final page = await (search as YouTubeMusicRelated).getNext(
            seedVideoId,
            radio: true,
            limit: innerTubeDetailResultLimit,
          );
          return List.unmodifiable(page.songs.map(trackInfoFromInnerTubeSong));
        }
      }
      if (search is! YouTubeMusicCollectionLookup) {
        throw UnsupportedError(
          'The configured YouTube Music service cannot resolve collections.',
        );
      }
      final lookup = search as YouTubeMusicCollectionLookup;
      final songs = await lookup.getCollectionSongs(
        normalizedBrowseId,
        limit: innerTubeDetailResultLimit,
      );
      return List.unmodifiable(songs.map(trackInfoFromInnerTubeSong));
    });

final homeAlbumTracksProvider = FutureProvider.autoDispose
    .family<List<TrackInfo>, String>((ref, browseId) async {
      _retainRemoteDetailTracks(ref);
      final normalizedBrowseId = browseId.trim();
      if (normalizedBrowseId.isEmpty) {
        throw ArgumentError.value(browseId, 'browseId', 'Must not be empty.');
      }
      final search = ref.watch(youtubeMusicSearchProvider);
      if (search is! YouTubeMusicAlbumLookup) {
        throw UnsupportedError(
          'The configured YouTube Music service cannot resolve albums.',
        );
      }
      final lookup = search as YouTubeMusicAlbumLookup;
      final songs = await lookup.getAlbumSongs(
        normalizedBrowseId,
        limit: innerTubeDetailResultLimit,
      );
      return List.unmodifiable(songs.map(trackInfoFromInnerTubeSong));
    });

HomeRecommendationItem? _homeRecommendationItemFromInnerTube(
  InnerTubeHomeItem item,
) {
  if (item is InnerTubeHomeSongItem) {
    return HomeRecommendationTrackItem(trackInfoFromInnerTubeSong(item.song));
  }
  if (item is InnerTubeHomeCollection) {
    return HomeRecommendationCollectionItem(
      HomeRecommendationCollection(
        title: item.title,
        subtitle: item.subtitle,
        thumbnailUrl: item.thumbnailUrl,
        browseId: item.browseId,
        playlistId: item.playlistId,
        kind: switch (item.kind) {
          InnerTubeHomeCollectionKind.mix =>
            HomeRecommendationCollectionKind.mix,
          InnerTubeHomeCollectionKind.playlist =>
            HomeRecommendationCollectionKind.playlist,
        },
      ),
    );
  }
  if (item is InnerTubeHomeArtistItem) {
    final browseId = item.artist.browseId.trim();
    final name = item.artist.name.trim();
    if (!_isValidArtistBrowseId(browseId) || name.isEmpty) {
      return null;
    }
    return HomeRecommendationArtistItem(
      HomeRecommendationArtist(
        name: name,
        browseId: browseId,
        thumbnailUrl: item.artist.thumbnailUrl,
      ),
    );
  }
  return null;
}

bool _isHomeMixOnlySection(List<HomeRecommendationItem> items) {
  return items.isNotEmpty &&
      items.every(
        (item) =>
            item is HomeRecommendationCollectionItem && item.collection.isMix,
      );
}

bool _isSpecificYourMixesSection({
  required String title,
  required List<HomeRecommendationItem> items,
  required AppStrings strings,
}) {
  final normalizedTitle = title.trim().toLowerCase();
  final yourMixesTitles = <String>{
    strings.yourMixes.trim().toLowerCase(),
    'tus mixes',
    'your mixes',
  };
  return yourMixesTitles.contains(normalizedTitle) &&
      _isHomeMixOnlySection(items);
}

bool _isHomeArtistOnlySection(HomeRecommendationSection section) {
  return section.items.isNotEmpty &&
      section.items.every((item) => item is HomeRecommendationArtistItem);
}

final secondaryCatalogSearchProvider = Provider<SecondaryCatalogSearchService>((
  ref,
) {
  final service = SecondaryCatalogSearchService();
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

/// In-memory country simulator for QA preview while
/// [kShowSeasonalQaPreviewStudio] is enabled (`null` = real OS locale).
class SeasonalQaCountryNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setCountry(String? countryCode) {
    state = countryCode;
  }
}

final seasonalQaCountryOverrideProvider =
    NotifierProvider<SeasonalQaCountryNotifier, String?>(
      SeasonalQaCountryNotifier.new,
    );

/// Effective ISO-3166 country code used for seasonal holidays and regional
/// palettes (always falls back to the real OS locale when QA studio is hidden).
final effectiveSeasonalCountryCodeProvider = Provider<String>((ref) {
  final qaOverride = kShowSeasonalQaPreviewStudio
      ? ref.watch(seasonalQaCountryOverrideProvider)
      : null;
  return qaOverride ?? detectDeviceCountryCode();
});

/// Resolved active seasonal atmospheric theme derived from Settings, date,
/// and device locale region (zero GPS permissions).
///
/// When [kShowSeasonalQaPreviewStudio] is `false` (production), any persisted
/// manual preview preset silently collapses back to [SeasonalEffectMode.auto]
/// (preserving [SeasonalEffectMode.off]) so regional holidays only fire
/// automatically in their matching country.
final activeSeasonalThemeProvider = Provider<ActiveSeasonalTheme>((ref) {
  final rawMode = ref.watch(
    settingsControllerProvider.select(
      (s) => s.value?.seasonalEffectMode ?? SeasonalEffectMode.auto,
    ),
  );
  final effectiveMode = kShowSeasonalQaPreviewStudio
      ? rawMode
      : (rawMode == SeasonalEffectMode.off
            ? SeasonalEffectMode.off
            : SeasonalEffectMode.auto);
  final language = ref.watch(
    settingsControllerProvider.select(
      (s) => s.value?.language ?? AppLanguage.spanish,
    ),
  );
  final countryCode = ref.watch(effectiveSeasonalCountryCodeProvider);
  return resolveActiveSeasonalTheme(
    effectiveMode,
    countryCode: countryCode,
    languageCode: language.code,
  );
});

final remoteMusicDataSourceProvider = Provider<RemoteMusicDataSource>((ref) {
  return RemoteMusicDataSource(
    ref.watch(downloaderServiceProvider),
    youtubeMusicSearch: ref.watch(youtubeMusicSearchProvider),
    secondaryCatalogSearch: AppPlatform.isFlutterTest
        ? null
        : ref.watch(secondaryCatalogSearchProvider),
  );
});

final searchAlbumTracksProvider = FutureProvider.autoDispose
    .family<List<TrackInfo>, String>((ref, browseId) async {
      _retainRemoteDetailTracks(ref);
      final normalizedBrowseId = browseId.trim();
      if (normalizedBrowseId.isEmpty) {
        throw ArgumentError.value(browseId, 'browseId', 'Must not be empty.');
      }
      final search = ref
          .watch(remoteMusicDataSourceProvider)
          .youtubeMusicSearch;
      if (search is! YouTubeMusicAlbumLookup) {
        throw UnsupportedError(
          'The configured YouTube Music service cannot resolve albums.',
        );
      }
      final songs = await (search as YouTubeMusicAlbumLookup).getAlbumSongs(
        normalizedBrowseId,
        limit: innerTubeDetailResultLimit,
      );
      return List.unmodifiable(songs.map(trackInfoFromInnerTubeSong));
    });

final localMusicDataSourceProvider = Provider<LocalMusicDataSource>((ref) {
  return LocalMusicDataSource(ref.watch(databaseServiceProvider));
});

final musicRepositoryProvider = Provider<MusicRepository>((ref) {
  return MusicRepositoryImpl(ref.watch(remoteMusicDataSourceProvider));
});

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LibraryRepositoryImpl(ref.watch(localMusicDataSourceProvider));
});

final localTrackFileProbeProvider = Provider<LocalTrackFileProbe>((ref) {
  return probeLocalTrackFile;
});

final localLibraryReconcilerProvider = Provider<LocalLibraryReconciler>((ref) {
  return LocalLibraryReconciler(
    ref.read(libraryRepositoryProvider),
    ref.read(localTrackFileProbeProvider),
  );
});

final localLibraryReconciliationProvider =
    FutureProvider<LocalLibraryReconciliationResult>((ref) async {
      // Android may migrate the managed media folder and rewrite stored paths
      // while settings initialize. Never inspect the old paths before it ends.
      await ref.read(settingsControllerProvider.future);
      final result = await ref.read(localLibraryReconcilerProvider).reconcile();
      if (result.changed) {
        ref
          ..invalidate(libraryTracksProvider)
          ..invalidate(historyProvider)
          ..invalidate(playlistsControllerProvider);
      }
      return result;
    });

final getTrackInfoProvider = Provider<GetTrackInfo>((ref) {
  return GetTrackInfo(ref.watch(musicRepositoryProvider));
});

final getPlaybackInfoProvider = Provider<GetPlaybackInfo>((ref) {
  return GetPlaybackInfo(ref.watch(musicRepositoryProvider));
});

final searchTracksProvider = Provider<SearchTracks>((ref) {
  return SearchTracks(ref.watch(musicRepositoryProvider));
});

final downloadAudioMetadataServiceProvider =
    Provider<DownloadAudioMetadataService>((ref) {
      return DownloadAudioMetadataService();
    });

final downloadAudioProvider = Provider<DownloadAudio>((ref) {
  return DownloadAudio(ref.watch(musicRepositoryProvider));
});

final audioStreamResolverProvider = Provider<AudioStreamResolver>((ref) {
  final primary = InnerTubeAudioResolver(
    ref.watch(innerTubePlaybackServiceProvider),
  );
  if (AppPlatform.isFlutterTest) {
    ref.onDispose(() => unawaited(primary.dispose()));
    return primary;
  }

  bool preferLowBitrate() {
    final pressure = PlaybackNetworkPressure.instance;
    return pressure.preferLowBandwidth;
  }

  bool preferHighQuality() {
    final pressure = PlaybackNetworkPressure.instance;
    if (pressure.preferLowBandwidth) return false;
    if (pressure.preferSuperiorQuality) return true;
    final settings = ref.read(settingsControllerProvider).value;
    final onWifi = pressure.currentTransport == AudioNetworkKind.wifi ||
        pressure.currentTransport == AudioNetworkKind.unknown;
    if (onWifi) {
      return (settings?.wifiAudioQuality ?? AudioQualityProfile.high) ==
          AudioQualityProfile.high;
    }
    return (settings?.mobileAudioQuality ?? AudioQualityProfile.standard) ==
        AudioQualityProfile.high;
  }

  final jioFallback = JioSaavnFallbackAudioResolver(
    ref.watch(jioSaavnAudioResolverProvider),
    preferLowBitrate: preferLowBitrate,
    preferHighQuality: preferHighQuality,
  );
  final soundCloudFallback = SoundCloudAudioResolver(
    preferLowBitrate: preferLowBitrate,
  );

  final resolver = FallbackAudioResolver(
    [
      primary,
      jioFallback,
      soundCloudFallback,
    ],
    isAuthorized: () =>
        InutixSecurityGuard.instance.verifyStreamResolutionAccess() &&
        InutilAuthService.instance.canStreamOnline,
    tryPrimaryInternalFallbackFirst: true,
    allowPrimaryRescueOnFallbackMiss: true,
    onSlowNetworkDetected: () =>
        PlaybackNetworkPressure.instance.setSlowNetwork(true),
  );
  ref.onDispose(() => unawaited(resolver.dispose()));
  return resolver;
});

/// Delay used between complete retries of the active remote playback chain.
///
/// Keeping it injectable makes cancellation and retry limits deterministic in
/// tests without changing the resolver used by background prefetches.
typedef RemotePlaybackRetryDelay = Future<void> Function(Duration duration);

final remotePlaybackRetryDelayProvider = Provider<RemotePlaybackRetryDelay>(
  (ref) =>
      (duration) => Future<void>.delayed(duration),
);

/// Mobile wake protection must be bounded while a source is being recovered.
/// Desktop has no audio foreground service and retains its existing policy.
/// Successful playback cancels it; another retry notice does not extend it.
final playbackRecoveryTimeoutProvider = Provider<Duration?>(
  (ref) => AppPlatform.isMobile ? const Duration(minutes: 3) : null,
);

final getLibraryTracksProvider = Provider<GetLibraryTracks>((ref) {
  return GetLibraryTracks(ref.watch(libraryRepositoryProvider));
});

final getPlaylistsProvider = Provider<GetPlaylists>((ref) {
  return GetPlaylists(ref.watch(libraryRepositoryProvider));
});

final getHistoryProvider = Provider<GetHistory>((ref) {
  return GetHistory(ref.watch(libraryRepositoryProvider));
});

final libraryTracksProvider = FutureProvider<List<LocalTrack>>((ref) {
  return ref.watch(getLibraryTracksProvider).call();
});

final historyProvider = FutureProvider<List<LocalTrack>>((ref) {
  return ref.watch(getHistoryProvider).call();
});

final tiktokLiveCommandServiceProvider = Provider<TikTokLiveCommandService>((
  ref,
) {
  final service = TikTokLiveCommandService();
  ref.onDispose(service.dispose);
  return service;
});

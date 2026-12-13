import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/horizontal_shelf_scroll_behavior.dart';
import '../../../../core/widgets/painted_glass_button_style.dart';
import '../../../../services/video_preview/video_preview_resolver.dart';
import '../../../../services/visual_track_identity.dart';
import '../../../../services/youtube_music/account/youtube_music_account.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../data/datasources/remote_music_datasource.dart';
import '../../domain/entities/track_info.dart';
import '../providers/music_providers.dart';
import '../providers/subscribed_artists_controller.dart';
import '../providers/video_preview_provider.dart';
import '../providers/youtube_music_auth_controller.dart';
import '../skins/apple_sf_icons.dart';
import '../skins/skin_data_bridge.dart';
import '../widgets/artwork_detail_scaffold.dart';
import '../widgets/artwork_gradient_header_background.dart';
import '../widgets/expanded_artwork_header_background.dart';
import '../widgets/mini_player.dart';
import '../widgets/source_image.dart';
import '../widgets/spotify_canvas_video.dart';
import '../widgets/track_result_tile.dart';
import '../widgets/video_preview_reel_sheet.dart';
import 'artist_releases_page.dart';
import 'artist_songs_page.dart';
import 'remote_collection_detail_page.dart';

const _artistContentMaxWidth = 1080.0;
const _artistContentHorizontalInset = 6.0;
const _artistSectionTitleInset = 6.0;
const _artistReleaseShelfInset = 2.0;

typedef ArtistProfileRequest = ({
  String artistBrowseId,
  String artistName,
  String? artistThumbnailUrl,
});

final artistProfileProvider = FutureProvider.autoDispose
    .family<InnerTubeArtistProfile, ArtistProfileRequest>((ref, request) async {
      // Opening a profile again (or prefetching it during navigation) should
      // reuse the same browse response for a short period without retaining
      // an unbounded artist catalog for the whole application session.
      final cacheLink = ref.keepAlive();
      final cacheTimer = Timer(const Duration(minutes: 5), cacheLink.close);
      ref.onDispose(cacheTimer.cancel);
      final service = ref.watch(youtubeMusicSearchProvider);
      if (service is YouTubeMusicArtistProfileLookup) {
        return (service as YouTubeMusicArtistProfileLookup).getArtistProfile(
          request.artistBrowseId,
          fallbackName: request.artistName,
          fallbackThumbnailUrl: request.artistThumbnailUrl,
        );
      }
      if (service is YouTubeMusicArtistLookup) {
        final releases = await (service as YouTubeMusicArtistLookup)
            .getArtistReleases(request.artistBrowseId);
        return InnerTubeArtistProfile(
          artist: InnerTubeArtist(
            browseId: request.artistBrowseId,
            name: request.artistName,
            thumbnailUrl: request.artistThumbnailUrl,
          ),
          popularSongs: const <InnerTubeSong>[],
          albums: releases
              .where((release) => !_isSingleRelease(release))
              .toList(growable: false),
          singles: releases.where(_isSingleRelease).toList(growable: false),
        );
      }
      throw UnsupportedError('Artist profiles are not available.');
    });

final youtubeMusicArtistAccountProvider = Provider<YouTubeMusicArtistAccount?>((
  ref,
) {
  return ref.watch(youtubeMusicAuthenticatedAccountGatewayProvider);
});

final artistSubscriptionStateProvider = FutureProvider.autoDispose
    .family<RemoteArtistSubscriptionState?, String>((ref, artistBrowseId) {
      final account = ref.watch(youtubeMusicArtistAccountProvider);
      if (account == null) return Future.value(null);
      return account.getArtistSubscriptionState(artistBrowseId);
    });

class ArtistProfilePage extends ConsumerStatefulWidget {
  const ArtistProfilePage({
    required this.artistBrowseId,
    required this.artistName,
    required this.onOpenPlayer,
    this.artistThumbnailUrl,
    this.seedVideoId,
    super.key,
  });

  final String artistBrowseId;
  final String artistName;
  final String? artistThumbnailUrl;
  final String? seedVideoId;
  final VoidCallback onOpenPlayer;

  @override
  ConsumerState<ArtistProfilePage> createState() => _ArtistProfilePageState();
}

class _ArtistProfilePageState extends ConsumerState<ArtistProfilePage> {
  bool _subscriptionBusy = false;
  bool _radioBusy = false;
  bool _popularPlaybackBusy = false;
  bool? _subscriptionOverride;
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showStickyHeader = ValueNotifier<bool>(false);
  final AppleDockScrollTracker _appleDockScroll = AppleDockScrollTracker();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final next = _scrollController.offset > 260;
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

  ArtistProfileRequest get _request => (
    artistBrowseId: widget.artistBrowseId,
    artistName: widget.artistName,
    artistThumbnailUrl: widget.artistThumbnailUrl,
  );

  @override
  Widget build(BuildContext context) {
    final profileState = ref.watch(artistProfileProvider(_request));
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
    final profile =
        profileState.value ??
        InnerTubeArtistProfile(
          artist: InnerTubeArtist(
            browseId: widget.artistBrowseId,
            name: widget.artistName,
            thumbnailUrl: widget.artistThumbnailUrl,
          ),
          popularSongs: const <InnerTubeSong>[],
          albums: const <InnerTubeAlbum>[],
          singles: const <InnerTubeAlbum>[],
        );

    return ArtworkDetailScaffold(
      key: const ValueKey('artist-profile-page'),
      extendBody: underlayMiniPlayer || isAppleSkin || isWaveSkin,
      backButtonKey: const ValueKey('artist-profile-back'),
      statusBarFadeExtent: 0,
      // Render the identity and artwork immediately. Mix pages feel faster
      // because their header metadata is already known before tracks load;
      // artist pages now follow the same progressive pattern.
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            key: const ValueKey('artist-profile-artwork-underlay'),
            child: isWaveSkin
                ? const ColoredBox(color: Color(0xFF030303))
                : ArtworkColorPageBackground(
                    artworkSource: profile.artist.thumbnailUrl,
                    keyPrefix: 'artist-profile',
                  ),
          ),
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (isAppleSkin) {
                return _appleDockScroll.handleNotification(notification);
              }
              return false;
            },
            child: _buildProfile(
              context,
              profile,
              profileLoaded: profileState.hasValue,
              profileLoading: profileState.isLoading,
              profileFailed: profileState.hasError && !profileState.hasValue,
              bottomContentPadding: bottomContentPadding,
            ),
          ),
        ],
      ),
      bottomNavigationBar:
          // Under a cloned interface this route keeps the faithful per-app
          // mini player + tab bar instead of the native MiniPlayer.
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
                        onOpenPlayer: _returnToPlayer,
                      ),
                    ),
                  ),
                )
              : null),
    );
  }

  Widget _buildProfile(
    BuildContext context,
    InnerTubeArtistProfile profile, {
    required bool profileLoaded,
    required bool profileLoading,
    required bool profileFailed,
    required double bottomContentPadding,
  }) {
    final strings = ref.watch(appStringsProvider);
    final tracks = profile.popularSongs
        .map(trackInfoFromInnerTubeSong)
        .toList(growable: false);
    final account = ref.watch(youtubeMusicArtistAccountProvider);
    final subscription = account == null || !profileLoaded
        ? const AsyncValue<RemoteArtistSubscriptionState?>.data(null)
        : ref.watch(artistSubscriptionStateProvider(widget.artistBrowseId));
    final remoteSubscription = subscription.value;
    final subscriptionChannelId = _firstYouTubeChannelId(<String?>[
      remoteSubscription?.channelId,
      profile.channelId,
      // Most artist browse IDs are already the concrete channel ID. Some
      // artist responses omit it from the subscription renderer, so retain
      // that safe fallback without ever treating an MPLA browse ID as a
      // channel accepted by the mutation endpoint.
      widget.artistBrowseId,
    ]);
    final subscribed =
        _subscriptionOverride ??
        remoteSubscription?.isSubscribed ??
        profile.isSubscribed ??
        false;
    final animatedArtworkEnabled = ref.watch(
      settingsControllerProvider.select(
        (settings) =>
            settings.value?.animatedArtworkEnabled ??
            defaultAnimatedArtworkEnabled,
      ),
    );
    final videoPreviewAllowed =
        animatedArtworkEnabled && AppPlatform.supportsRemoteArtworkVideo;
    final videoClips = videoPreviewAllowed
        ? (ref.watch(artistVideoPreviewsProvider(profile.artist.name)).value ??
              const <VideoPreviewClip>[])
        : const <VideoPreviewClip>[];
    void openVideoReel([int initialIndex = 0]) {
      unawaited(
        VideoPreviewReelSheet.show(
          context,
          clips: videoClips,
          artistName: profile.artist.name,
          artistAvatarUrl: profile.artist.thumbnailUrl,
          artistSubtitle:
              profile.monthlyListenerCount ?? profile.subscriberCount,
          initialIndex: initialIndex,
          onPlayClip: (clip) async {
            // 1. Try local match in tracks
            TrackInfo? matched;
            for (final t in tracks) {
              if (sameVisualTitle(clip.title, t.title)) {
                matched = t;
                break;
              }
            }

            if (matched != null) {
              unawaited(
                ref
                    .read(playerControllerProvider.notifier)
                    .playRemote(
                      matched,
                      queue: tracks,
                      queueSourceId: 'artist:${widget.artistBrowseId}:preview',
                    ),
              );
              _returnToPlayer();
              return;
            }

            // 2. If not found in popular songs, search for the song on YouTube Music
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
                unawaited(
                  ref
                      .read(playerControllerProvider.notifier)
                      .playRemote(
                        bestMatch,
                        queue: searchResults,
                        queueSourceId:
                            'artist:${widget.artistBrowseId}:preview:${bestMatch.id}',
                      ),
                );
                if (mounted) {
                  _returnToPlayer();
                }
                return;
              }
            } catch (error) {
              debugPrint('Error searching video preview track ($clip): $error');
            }

            // 3. Fallback only if search failed completely and tracks are present
            if (tracks.isNotEmpty) {
              unawaited(
                ref
                    .read(playerControllerProvider.notifier)
                    .playRemote(
                      tracks.first,
                      queue: tracks,
                      queueSourceId: 'artist:${widget.artistBrowseId}:preview',
                    ),
              );
              if (mounted) {
                _returnToPlayer();
              }
            }
          },
        ),
      );
    }

    final canPlaySticky =
        profileLoaded &&
        !_radioBusy &&
        !_popularPlaybackBusy &&
        (profile.playPlaylistId?.trim().isNotEmpty == true ||
            tracks.isNotEmpty);

    // Cloned interface heroes (Apple Music & Wave / YouTube Music).
    final interfaceSkin = ref.watch(
      settingsControllerProvider.select(
        (settings) => settings.value?.interfaceTheme,
      ),
    );
    final appleHero = interfaceSkin == AppInterfaceTheme.appleMusic;
    final waveHero = interfaceSkin == AppInterfaceTheme.youtubeMusic;

    void handleSubscription() {
      if (account == null || subscriptionChannelId == null) {
        _showMessage(strings.artistSubscriptionUnavailable);
        return;
      }
      _toggleSubscription(account, subscriptionChannelId, subscribed, profile);
    }

    final canStartRadio =
        !_popularPlaybackBusy &&
        ((profile.radioPlaylistId?.trim().isNotEmpty == true &&
                (profile.radioSeedVideoId?.trim().isNotEmpty == true ||
                    tracks.isNotEmpty ||
                    widget.seedVideoId?.trim().isNotEmpty == true)) ||
            tracks.isNotEmpty ||
            widget.seedVideoId?.trim().isNotEmpty == true);

    return Stack(
      children: [
        CustomScrollView(
          controller: _scrollController,
          key: const ValueKey('artist-profile-scroll'),
          scrollCacheExtent: const ScrollCacheExtent.pixels(800),
          slivers: [
            SliverToBoxAdapter(
              child: RepaintBoundary(
                key: const ValueKey('artist-profile-header'),
                child: appleHero
                    ? _AppleArtistHero(
                        name: profile.artist.name,
                        avatarUrl: profile.artist.thumbnailUrl,
                        listenersLabel:
                            profile.monthlyListenerCount ??
                            profile.subscriberCount,
                        canPlay: canPlaySticky,
                        canRadio: canStartRadio,
                        subscribed: subscribed,
                        busy: _popularPlaybackBusy || _radioBusy,
                        onRadio: () => _startRadio(profile, tracks),
                        onPlayAll: () => _playArtistQueue(profile, tracks),
                        onSubscription: handleSubscription,
                        onMore: videoClips.isNotEmpty
                            ? () => openVideoReel(0)
                            : null,
                      )
                    : waveHero
                    ? _WaveArtistHero(
                        name: profile.artist.name,
                        avatarUrl: profile.artist.thumbnailUrl,
                        listenersLabel:
                            profile.monthlyListenerCount ??
                            profile.subscriberCount,
                        canPlay: canPlaySticky,
                        canRadio: canStartRadio,
                        showSubscription: account != null,
                        subscribed: subscribed,
                        busy: _popularPlaybackBusy || _radioBusy,
                        subscriptionBusy:
                            _subscriptionBusy ||
                            profileLoading ||
                            (account != null && subscription.isLoading),
                        onRadio: () => _startRadio(profile, tracks),
                        onPlayAll: () => _playArtistQueue(profile, tracks),
                        onSubscription: handleSubscription,
                      )
                    : _ArtistHeader(
                        profile: profile,
                        headerVideoUrl: videoClips.isNotEmpty
                            ? videoClips.first.videoUrl
                            : null,
                        onOpenVideoPreview: videoClips.isNotEmpty
                            ? () => openVideoReel(0)
                            : null,
                        radioLabel: strings.artistMix,
                        subscribeLabel: subscribed
                            ? strings.unsubscribe
                            : strings.subscribe,
                        playLabel: strings.play,
                        showSubscription: account != null,
                        subscriptionTooltip:
                            profileLoaded && subscriptionChannelId == null
                            ? strings.artistSubscriptionUnavailable
                            : null,
                        subscriptionBusy:
                            _subscriptionBusy ||
                            profileLoading ||
                            (account != null && subscription.isLoading),
                        radioBusy: _radioBusy,
                        canStartRadio: canStartRadio,
                        canPlayAll:
                            profileLoaded &&
                            !_radioBusy &&
                            (profile.playPlaylistId?.trim().isNotEmpty ==
                                    true ||
                                tracks.isNotEmpty),
                        subscribed: subscribed,
                        playAllBusy: _popularPlaybackBusy,
                        onRadio: () => _startRadio(profile, tracks),
                        onPlayAll: () => _playArtistQueue(profile, tracks),
                        onSubscription: () {
                          if (account == null ||
                              subscriptionChannelId == null) {
                            _showMessage(strings.artistSubscriptionUnavailable);
                            return;
                          }
                          _toggleSubscription(
                            account,
                            subscriptionChannelId,
                            subscribed,
                            profile,
                          );
                        },
                      ),
              ),
            ),
            if (profileLoading && !profileLoaded)
              const SliverToBoxAdapter(
                child: _ArtistStatus(
                  key: ValueKey('artist-profile-loading'),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (profileFailed)
              SliverToBoxAdapter(
                child: _ArtistStatus(
                  key: const ValueKey('artist-profile-error'),
                  icon: Icons.cloud_off_rounded,
                  message: strings.artistProfileLoadError,
                  action: FilledButton.tonalIcon(
                    onPressed: () =>
                        ref.invalidate(artistProfileProvider(_request)),
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(strings.retry),
                  ),
                ),
              )
            else if (tracks.isNotEmpty) ...[
              if (appleHero &&
                  (profile.singles.isNotEmpty || profile.albums.isNotEmpty))
                SliverToBoxAdapter(
                  child: _AppleLatestReleaseCard(
                    release: profile.singles.isNotEmpty
                        ? profile.singles.first
                        : profile.albums.first,
                    kindLabel: profile.singles.isNotEmpty
                        ? 'Sencillo'
                        : 'Álbum',
                    onOpen: () => _openRelease(
                      profile.singles.isNotEmpty
                          ? profile.singles.first
                          : profile.albums.first,
                    ),
                  ),
                ),
              if (!appleHero && !waveHero && videoClips.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _SectionTitle(
                    key: const ValueKey('artist-video-previews-title'),
                    title: strings.choose('Avances en video', 'Video previews'),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _ArtistContent(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: VideoPreviewClipsStrip(
                        clips: videoClips,
                        onTapClip: openVideoReel,
                      ),
                    ),
                  ),
                ),
              ],
              if (appleHero) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                    child: GestureDetector(
                      key: profile.songsBrowseTarget != null
                          ? const ValueKey('artist-view-all-songs')
                          : null,
                      behavior: HitTestBehavior.opaque,
                      onTap: profile.songsBrowseTarget != null
                          ? () => _openAllSongs(profile)
                          : null,
                      child: Row(
                        children: [
                          Text(
                            key: const ValueKey('artist-popular-title'),
                            strings.choose('Top canciones', 'Top Songs'),
                            style: TextStyle(
                              color: AppleMusicPalette.of(context).onSurface,
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: AppleMusicPalette.of(context).secondaryText,
                            size: 22,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 258,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      itemCount: (tracks.length / 4).ceil(),
                      separatorBuilder: (_, _) => const SizedBox(width: 14),
                      itemBuilder: (context, colIndex) {
                        final start = colIndex * 4;
                        final end = (start + 4).clamp(0, tracks.length);
                        final colTracks = tracks.sublist(start, end);
                        return SizedBox(
                          width: 318,
                          child: Column(
                            children: [
                              for (var i = 0; i < colTracks.length; i++) ...[
                                InkWell(
                                  key: ValueKey(
                                    'artist-popular-${colTracks[i].id}',
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () {
                                    final queue = tracks
                                        .map(
                                          (t) => RecommendationPlaybackItem(
                                            track: t,
                                          ),
                                        )
                                        .toList(growable: false);
                                    unawaited(
                                      ref
                                          .read(
                                            playerControllerProvider.notifier,
                                          )
                                          .playRecommendation(
                                            queue[start + i],
                                            queue: queue,
                                            queueSourceId:
                                                'artist:${widget.artistBrowseId}:popular',
                                          ),
                                    );
                                    _returnToPlayer();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            7,
                                          ),
                                          child: SizedBox(
                                            width: 48,
                                            height: 48,
                                            child: ProportionalArtwork(
                                              source: colTracks[i].thumbnailUrl,
                                              cacheWidth: 160,
                                              fallback: const ColoredBox(
                                                color: Color(0xFF242426),
                                                child: Icon(
                                                  Icons.music_note_rounded,
                                                  color: Colors.white38,
                                                  size: 20,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                colTracks[i].title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: AppleMusicPalette.of(
                                                    context,
                                                  ).onSurface,
                                                  fontSize: 15.5,
                                                  fontWeight: FontWeight.w500,
                                                  letterSpacing: -0.15,
                                                ),
                                              ),
                                              if (colTracks[i].album
                                                          ?.trim()
                                                          .isNotEmpty ==
                                                      true ||
                                                  colTracks[i].artist
                                                      .trim()
                                                      .isNotEmpty) ...[
                                                const SizedBox(height: 1),
                                                Text(
                                                  colTracks[i].album
                                                              ?.trim()
                                                              .isNotEmpty ==
                                                          true
                                                      ? colTracks[i].album!
                                                      : colTracks[i].artist,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: AppleMusicPalette.of(
                                                      context,
                                                    ).secondaryText,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.more_horiz_rounded,
                                          color: AppleMusicPalette.of(
                                            context,
                                          ).secondaryText,
                                          size: 20,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (i < colTracks.length - 1)
                                  Divider(
                                    height: 1,
                                    indent: 60,
                                    color: AppleMusicPalette.of(
                                      context,
                                    ).divider,
                                  ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ] else if (waveHero) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            key: const ValueKey('artist-popular-title'),
                            strings.choose('Canciones principales', 'Top songs'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ),
                        if (profile.songsBrowseTarget != null)
                          GestureDetector(
                            key: const ValueKey('artist-view-all-songs'),
                            onTap: () => _openAllSongs(profile),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.24),
                                ),
                              ),
                              child: const Text(
                                'Más',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverList.builder(
                  itemCount: tracks.length,
                  itemBuilder: (context, index) {
                    final track = tracks[index];
                    return InkWell(
                      key: ValueKey('artist-popular-${track.id}'),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        final queue = tracks
                            .map((t) => RecommendationPlaybackItem(track: t))
                            .toList(growable: false);
                        unawaited(
                          ref
                              .read(playerControllerProvider.notifier)
                              .playRecommendation(
                                queue[index],
                                queue: queue,
                                queueSourceId:
                                    'artist:${widget.artistBrowseId}:popular',
                              ),
                        );
                        _returnToPlayer();
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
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
                                  const SizedBox(height: 2),
                                  Text(
                                    track.album?.trim().isNotEmpty == true
                                        ? '${track.artist} · ${track.album}'
                                        : track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFAAAAAA),
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(
                                Icons.more_vert_rounded,
                                color: Color(0xFFAAAAAA),
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ] else ...[
                SliverToBoxAdapter(
                  child: _SectionTitle(
                    key: const ValueKey('artist-popular-title'),
                    title: strings.popularSongs,
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    _artistContentHorizontalInset,
                    0,
                    _artistContentHorizontalInset,
                    10,
                  ),
                  sliver: SliverList.separated(
                    itemCount: tracks.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: appTrackRowGap),
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: _artistContentMaxWidth,
                          ),
                          child: TrackResultTile(
                            key: ValueKey('artist-popular-${track.id}'),
                            track: track,
                            queue: tracks,
                            queueSourceId:
                                'artist:${widget.artistBrowseId}:popular',
                            onOpenPlayer: _returnToPlayer,
                            surfaceOpacity: 0.52,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (profile.songsBrowseTarget != null)
                  SliverToBoxAdapter(
                    child: Center(
                      child: TextButton(
                        key: const ValueKey('artist-view-all-songs'),
                        onPressed: () => _openAllSongs(profile),
                        child: Text(strings.viewAll),
                      ),
                    ),
                  ),
              ],
            ],
            if (profile.albums.isNotEmpty)
              SliverToBoxAdapter(
                child: _ReleaseShelf(
                  key: const ValueKey('artist-albums-shelf'),
                  title: strings.albums,
                  releases: profile.albums,
                  onOpen: _openRelease,
                  viewAllLabel: strings.viewAll,
                  onViewAll: () => _openAllReleases(
                    profile,
                    profile.albumsBrowseTarget,
                    strings.albums,
                    profile.albums,
                  ),
                ),
              ),
            if (profile.singles.isNotEmpty)
              SliverToBoxAdapter(
                child: _ReleaseShelf(
                  key: const ValueKey('artist-singles-shelf'),
                  title: strings.singles,
                  releases: profile.singles,
                  onOpen: _openRelease,
                  viewAllLabel: strings.viewAll,
                  onViewAll: () => _openAllReleases(
                    profile,
                    profile.singlesBrowseTarget,
                    strings.singles,
                    profile.singles,
                  ),
                ),
              ),
            if (appleHero && videoClips.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _SectionTitle(
                  key: const ValueKey('artist-video-previews-title'),
                  title: strings.choose('Más para ver', 'More to Watch'),
                ),
              ),
              SliverToBoxAdapter(
                child: _ArtistContent(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: VideoPreviewClipsStrip(
                      clips: videoClips,
                      onTapClip: openVideoReel,
                    ),
                  ),
                ),
              ),
            ],
            SliverToBoxAdapter(
              child: SizedBox(
                key: const ValueKey('artist-profile-bottom-spacer'),
                height: bottomContentPadding + 24,
              ),
            ),
          ],
        ),
        if (appleHero)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ValueListenableBuilder<bool>(
              valueListenable: _showStickyHeader,
              builder: (context, visible, _) {
                final topInset = MediaQuery.paddingOf(context).top;
                return IgnorePointer(
                  ignoring: !visible,
                  child: AnimatedOpacity(
                    opacity: visible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: ClipRect(
                      key: const ValueKey('artist-profile-sticky-header'),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Container(
                          height: topInset + 54,
                          padding: EdgeInsets.fromLTRB(60, topInset, 14, 0),
                          decoration: BoxDecoration(
                            color: AppleMusicPalette.of(context).isDark
                                ? const Color(0xCC121214)
                                : const Color(0xD9FFFFFF),
                            border: Border(
                              bottom: BorderSide(
                                color: AppleMusicPalette.of(context).divider,
                                width: 0.5,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  profile.artist.name,
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppleMusicPalette.of(
                                      context,
                                    ).onSurface,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.35,
                                  ),
                                ),
                              ),
                              if (canPlaySticky)
                                GestureDetector(
                                  key: const ValueKey(
                                    'artist-profile-sticky-play',
                                  ),
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    unawaited(
                                      _playArtistQueue(profile, tracks),
                                    );
                                  },
                                  child: const AppleLiquidGlassSurface(
                                    width: 36,
                                    height: 36,
                                    isCircle: true,
                                    child: Icon(
                                      Icons.play_arrow_rounded,
                                      size: 20,
                                      color: Color(0xFFFA243C),
                                    ),
                                  ),
                                )
                              else
                                const SizedBox(width: 36),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          )
        else
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: 60,
            right: 14,
            child: ValueListenableBuilder<bool>(
              valueListenable: _showStickyHeader,
              builder: (context, visible, _) {
                final colors = Theme.of(context).colorScheme;
                final isDark = Theme.of(context).brightness == Brightness.dark;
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
                          key: const ValueKey('artist-profile-sticky-header'),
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
                                        source: profile.artist.thumbnailUrl,
                                        fit: BoxFit.cover,
                                        cacheWidth: 96,
                                        fallback: ColoredBox(
                                          color: colors.surfaceContainerHighest,
                                          child: const Icon(
                                            Icons.person_rounded,
                                            size: 16,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      profile.artist.name,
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
                                  if (canPlaySticky) ...[
                                    const SizedBox(width: 8),
                                    SizedBox.square(
                                      dimension: 34,
                                      child: Material(
                                        color: colors.primary,
                                        shape: const CircleBorder(),
                                        clipBehavior: Clip.antiAlias,
                                        child: InkWell(
                                          key: const ValueKey(
                                            'artist-profile-sticky-play',
                                          ),
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            unawaited(
                                              _playArtistQueue(profile, tracks),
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
    );
  }

  Future<void> _toggleSubscription(
    YouTubeMusicArtistAccount account,
    String channelId,
    bool currentlySubscribed,
    InnerTubeArtistProfile profile,
  ) async {
    if (_subscriptionBusy) return;
    setState(() => _subscriptionBusy = true);
    try {
      final result = currentlySubscribed
          ? await account.unsubscribeArtist(channelId)
          : await account.subscribeArtist(channelId);
      if (!mounted) return;
      if (result.isSuccess) {
        setState(() => _subscriptionOverride = !currentlySubscribed);
        final subscribedArtists = ref.read(subscribedArtistsProvider.notifier);
        if (currentlySubscribed) {
          subscribedArtists.recordUnsubscribed(
            artistBrowseId: widget.artistBrowseId,
            channelId: channelId,
          );
        } else {
          subscribedArtists.recordSubscribed(
            RemoteSubscribedArtist(
              browseId: widget.artistBrowseId,
              channelId: channelId,
              name: profile.artist.name,
              thumbnailUrl: profile.artist.thumbnailUrl,
            ),
          );
        }
        ref.invalidate(artistSubscriptionStateProvider(widget.artistBrowseId));
        return;
      }
      _showSubscriptionError();
    } on Object {
      if (mounted) _showSubscriptionError();
    } finally {
      if (mounted) setState(() => _subscriptionBusy = false);
    }
  }

  void _showSubscriptionError() {
    _showMessage(ref.read(appStringsProvider).artistSubscriptionFailed);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _playArtistQueue(
    InnerTubeArtistProfile profile,
    List<TrackInfo> visibleTracks,
  ) async {
    if (_popularPlaybackBusy || _radioBusy) return;
    setState(() => _popularPlaybackBusy = true);
    try {
      var queue = <TrackInfo>[];
      final playlistId = profile.playPlaylistId?.trim();
      final service = ref.read(youtubeMusicSearchProvider);
      if (playlistId?.isNotEmpty == true &&
          service is YouTubeMusicPlaylistQueueLookup) {
        try {
          final page = await (service as YouTubeMusicPlaylistQueueLookup)
              .getPlaylistNext(playlistId!, limit: 50);
          queue = _uniqueTracks(page.songs.map(trackInfoFromInnerTubeSong));
        } on Object catch (error) {
          // The advertised RDAO queue is the source used by YouTube Music's
          // artist Play action. Some regional/temporary responses can still
          // reject it, so keep the visible popular songs as a safe fallback.
          debugPrint(
            'Artist Play queue could not be loaded; using visible songs: '
            '$error',
          );
        }
      }
      if (queue.isEmpty) queue = _uniqueTracks(visibleTracks);
      if (queue.isEmpty || !mounted) {
        if (mounted) {
          _showMessage(ref.read(appStringsProvider).playbackError);
        }
        return;
      }
      final playback = ref
          .read(playerControllerProvider.notifier)
          .playRemote(
            queue.first,
            queue: queue,
            queueSourceId: 'artist:${widget.artistBrowseId}:play',
          );
      _returnToPlayer();
      await playback;
    } on Object {
      if (mounted) {
        _showMessage(ref.read(appStringsProvider).playbackError);
      }
    } finally {
      if (mounted) setState(() => _popularPlaybackBusy = false);
    }
  }

  Future<void> _startRadio(
    InnerTubeArtistProfile profile,
    List<TrackInfo> visibleTracks,
  ) async {
    if (_radioBusy || _popularPlaybackBusy) return;
    final fallbackSeed = widget.seedVideoId?.trim();
    final advertisedSeed = profile.radioSeedVideoId?.trim();
    final seedVideoId = advertisedSeed?.isNotEmpty == true
        ? advertisedSeed
        : visibleTracks.isNotEmpty
        ? visibleTracks.first.id
        : fallbackSeed;
    if (seedVideoId == null || seedVideoId.isEmpty) return;
    setState(() => _radioBusy = true);
    try {
      final service = ref.read(youtubeMusicSearchProvider);
      if (service is! YouTubeMusicRelated) {
        throw UnsupportedError('Artist radio is not available.');
      }
      final playlistId = profile.radioPlaylistId?.trim();
      final page =
          playlistId?.isNotEmpty == true &&
              service is YouTubeMusicPlaylistQueueLookup
          ? await (service as YouTubeMusicPlaylistQueueLookup).getPlaylistNext(
              playlistId!,
              videoId: seedVideoId,
              limit: 50,
            )
          : await (service as YouTubeMusicRelated).getNext(
              seedVideoId,
              radio: true,
              limit: 50,
            );
      final queue = page.songs
          .map(trackInfoFromInnerTubeSong)
          .toList(growable: false);
      if (queue.isEmpty) throw StateError('Artist radio is empty.');
      if (!mounted) return;
      final playback = ref
          .read(playerControllerProvider.notifier)
          .playRemote(
            queue.first,
            queue: queue,
            queueSourceId: 'artist:${widget.artistBrowseId}:radio',
          );
      _returnToPlayer();
      unawaited(playback);
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(ref.read(appStringsProvider).artistMixLoadError),
          ),
        );
    } finally {
      if (mounted) setState(() => _radioBusy = false);
    }
  }

  List<TrackInfo> _uniqueTracks(Iterable<TrackInfo> tracks) {
    final seenIds = <String>{};
    return <TrackInfo>[
      for (final track in tracks)
        if (track.id.trim().isNotEmpty && seenIds.add(track.id)) track,
    ];
  }

  void _openRelease(InnerTubeAlbum release) {
    final strings = ref.read(appStringsProvider);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteCollectionDetailPage(
          title: release.title,
          subtitle: release.artist.trim().isEmpty
              ? widget.artistName
              : release.artist,
          artworkSource: release.thumbnailUrl,
          metadata: <String>[
            ?release.type?.trim().isEmpty == false ? release.type : null,
            ?release.year?.trim().isEmpty == false ? release.year : null,
          ],
          fallbackIcon: Icons.album_rounded,
          preferCollectionArtworkForTracks: true,
          queueSourceId: 'artist:${widget.artistBrowseId}:${release.browseId}',
          tracksProvider: homeAlbumTracksProvider(release.browseId),
          emptyMessage: strings.albumWithoutSongs,
          errorMessage: strings.albumLoadError,
          onOpenPlayer: _returnToPlayer,
        ),
      ),
    );
  }

  void _openAllSongs(InnerTubeArtistProfile profile) {
    final target = profile.songsBrowseTarget;
    if (target == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ArtistSongsPage(
          artistBrowseId: widget.artistBrowseId,
          artistName: profile.artist.name,
          artistThumbnailUrl: profile.artist.thumbnailUrl,
          target: target,
          onOpenPlayer: _returnToPlayer,
        ),
      ),
    );
  }

  void _openAllReleases(
    InnerTubeArtistProfile profile,
    InnerTubeBrowseTarget? target,
    String categoryTitle,
    List<InnerTubeAlbum> initialReleases,
  ) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ArtistReleasesPage(
          artistBrowseId: widget.artistBrowseId,
          artistName: profile.artist.name,
          artistThumbnailUrl: profile.artist.thumbnailUrl,
          categoryTitle: categoryTitle,
          target: target,
          initialReleases: initialReleases,
          onOpenPlayer: _returnToPlayer,
        ),
      ),
    );
  }

  void _returnToPlayer() {
    widget.onOpenPlayer();
  }
}

class _ArtistContent extends StatelessWidget {
  const _ArtistContent({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _artistContentHorizontalInset,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _artistContentMaxWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }
}

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({
    required this.profile,
    required this.radioLabel,
    required this.subscribeLabel,
    required this.playLabel,
    required this.showSubscription,
    required this.subscriptionBusy,
    required this.radioBusy,
    required this.playAllBusy,
    required this.canStartRadio,
    required this.canPlayAll,
    required this.subscribed,
    required this.onRadio,
    required this.onPlayAll,
    required this.onSubscription,
    this.subscriptionTooltip,
    this.headerVideoUrl,
    this.onOpenVideoPreview,
  });

  final InnerTubeArtistProfile profile;
  final String radioLabel;
  final String subscribeLabel;
  final String playLabel;
  final String? subscriptionTooltip;
  final Uri? headerVideoUrl;
  final VoidCallback? onOpenVideoPreview;
  final bool showSubscription;
  final bool subscriptionBusy;
  final bool radioBusy;
  final bool playAllBusy;
  final bool canStartRadio;
  final bool canPlayAll;
  final bool subscribed;
  final VoidCallback onRadio;
  final VoidCallback onPlayAll;
  final VoidCallback onSubscription;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actionStyle = paintedGlassButtonStyle(context);
    final description = profile.description?.trim();
    final subscriberCount = profile.subscriberCount?.trim();
    final monthlyListenerCount = profile.monthlyListenerCount?.trim();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _artistContentMaxWidth),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 700;
            final desktop = !AppPlatform.isMobileTargetPlatform(theme.platform);
            final hasArtwork =
                profile.artist.thumbnailUrl?.trim().isNotEmpty == true;
            final artworkHeight = hasArtwork
                ? constraints.maxWidth.clamp(240.0, wide ? 440.0 : 480.0)
                : (wide ? 216.0 : 176.0);
            final details = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: wide
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Text(
                  key: const ValueKey('artist-profile-name'),
                  profile.artist.name,
                  textAlign: wide ? TextAlign.start : TextAlign.center,
                  style: theme.textTheme.headlineLarge?.copyWith(
                    color: AppColors.contentTitleFor(context),
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.75,
                    height: 1.05,
                  ),
                ),
                if (subscriberCount?.isNotEmpty == true ||
                    monthlyListenerCount?.isNotEmpty == true) ...[
                  const SizedBox(height: 5),
                  Column(
                    crossAxisAlignment: wide
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      if (subscriberCount?.isNotEmpty == true)
                        Text(
                          key: const ValueKey('artist-subscriber-count'),
                          subscriberCount!,
                          textAlign: wide ? TextAlign.start : TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: AppColors.contentSubtitleFor(context),
                          ),
                        ),
                      if (subscriberCount?.isNotEmpty == true &&
                          monthlyListenerCount?.isNotEmpty == true)
                        const SizedBox(height: 2),
                      if (monthlyListenerCount?.isNotEmpty == true)
                        Text(
                          key: const ValueKey('artist-monthly-listener-count'),
                          monthlyListenerCount!,
                          textAlign: wide ? TextAlign.start : TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: AppColors.contentSubtitleFor(context),
                          ),
                        ),
                    ],
                  ),
                ],
                if (description != null && description.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _ArtistDescription(
                    description: description,
                    textAlign: wide ? TextAlign.start : TextAlign.center,
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Wrap(
                        alignment: wide
                            ? WrapAlignment.start
                            : WrapAlignment.center,
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            key: const ValueKey('artist-mix'),
                            style: actionStyle,
                            onPressed: canStartRadio && !radioBusy
                                ? onRadio
                                : null,
                            icon: radioBusy
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.radio_rounded),
                            label: Text(radioLabel),
                          ),
                          if (showSubscription)
                            Tooltip(
                              message: subscriptionTooltip ?? '',
                              child: FilledButton.tonalIcon(
                                key: const ValueKey('artist-subscription'),
                                style: actionStyle,
                                onPressed: subscriptionBusy
                                    ? null
                                    : onSubscription,
                                icon: subscriptionBusy
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Icon(
                                        subscribed
                                            ? Icons.notifications_active_rounded
                                            : Icons.add_rounded,
                                      ),
                                label: Text(subscribeLabel),
                              ),
                            ),
                          if (onOpenVideoPreview != null)
                            FilledButton.tonalIcon(
                              key: const ValueKey('artist-video-preview'),
                              style: actionStyle,
                              onPressed: onOpenVideoPreview,
                              icon: const Icon(
                                Icons.play_circle_outline_rounded,
                              ),
                              label: const Text('Video Preview'),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox.square(
                      dimension: 54,
                      child: IconButton.filled(
                        key: const ValueKey('artist-play-all'),
                        style: paintedGlassButtonStyle(context, circular: true),
                        tooltip: playLabel,
                        onPressed: canPlayAll && !playAllBusy
                            ? onPlayAll
                            : null,
                        icon: playAllBusy
                            ? const SizedBox.square(
                                dimension: 21,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                ),
                              )
                            : const Icon(Icons.play_arrow_rounded, size: 30),
                      ),
                    ),
                  ],
                ),
              ],
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: ExpandedArtworkHeaderBackground(
                    artworkSource: profile.artist.thumbnailUrl,
                    artworkHeight: artworkHeight,
                    // Artist sources range from wide banners to portraits.
                    // Enlarge smaller photos with a limited crop; the shared
                    // reflection continues into the remaining background.
                    preserveArtworkAspectRatio: desktop,
                    keyPrefix: 'artist-profile',
                  ),
                ),
                if (headerVideoUrl != null)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: artworkHeight,
                    child: IgnorePointer(
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0xE0FFFFFF),
                            Color(0xD8FFFFFF),
                            Color(0x00FFFFFF),
                          ],
                          stops: [0.0, 0.65, 1.0],
                        ).createShader(bounds),
                        child: SpotifyCanvasVideo(
                          key: ValueKey(
                            'artist-video-${profile.artist.browseId}',
                          ),
                          url: headerVideoUrl!,
                          isPlaying: true,
                          identity: 'artist:${profile.artist.browseId}',
                        ),
                      ),
                    ),
                  ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      key: const ValueKey('artist-profile-artwork'),
                      height: artworkHeight * 0.90,
                      width: double.infinity,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
                      child: details,
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ArtistDescription extends ConsumerStatefulWidget {
  const _ArtistDescription({
    required this.description,
    required this.textAlign,
  });

  final String description;
  final TextAlign textAlign;

  @override
  ConsumerState<_ArtistDescription> createState() => _ArtistDescriptionState();
}

class _ArtistDescriptionState extends ConsumerState<_ArtistDescription> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant _ArtistDescription oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.description != widget.description) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final style = DefaultTextStyle.of(context).style.merge(
      Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: AppColors.contentSubtitleFor(context),
        height: 1.4,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.textAlign == TextAlign.center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _expanded
              ? Text(
                  key: const ValueKey('artist-profile-description'),
                  widget.description,
                  textAlign: widget.textAlign,
                  style: style,
                )
              : const SizedBox.shrink(),
        ),
        Semantics(
          expanded: _expanded,
          child: TextButton(
            key: const ValueKey('artist-description-toggle'),
            onPressed: () => setState(() => _expanded = !_expanded),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: Theme.of(context).textTheme.labelSmall,
            ),
            child: Text(_expanded ? strings.showLess : strings.showMore),
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    this.viewAllLabel,
    this.onViewAll,
    super.key,
  });

  final String title;
  final String? viewAllLabel;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    return _ArtistContent(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 22, 0, 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: _artistSectionTitleInset,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: AppColors.contentHeadingFor(context),
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (onViewAll != null)
                  TextButton(
                    key: ValueKey('artist-view-all-$title'),
                    onPressed: onViewAll,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(viewAllLabel ?? title),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReleaseShelf extends StatelessWidget {
  const _ReleaseShelf({
    required this.title,
    required this.releases,
    required this.onOpen,
    required this.viewAllLabel,
    this.onViewAll,
    super.key,
  });

  final String title;
  final List<InnerTubeAlbum> releases;
  final ValueChanged<InnerTubeAlbum> onOpen;
  final String viewAllLabel;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final cardWidth = wide ? 186.0 : 156.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          title: title,
          viewAllLabel: viewAllLabel,
          onViewAll: onViewAll,
        ),
        _ArtistContent(
          child: SizedBox(
            height: wide ? 248 : 218,
            child: HorizontalShelfScroll(
              child: ListView.separated(
                scrollCacheExtent: const ScrollCacheExtent.pixels(760),
                padding: const EdgeInsets.symmetric(
                  horizontal: _artistReleaseShelfInset,
                ),
                scrollDirection: Axis.horizontal,
                itemCount: releases.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final release = releases[index];
                  return _ReleaseCard(
                    release: release,
                    width: cardWidth,
                    onTap: () => onOpen(release),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({
    required this.release,
    required this.width,
    required this.onTap,
  });

  final InnerTubeAlbum release;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      key: ValueKey('artist-release-${release.browseId}'),
      width: width,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(appCardRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 4, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(appArtworkRadius),
                  child: SizedBox.square(
                    dimension: width - 8,
                    child: SourceImage(
                      source: release.thumbnailUrl,
                      cacheWidth: 512,
                      fit: BoxFit.cover,
                      fallback: ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.album_rounded, size: 46),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  release.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  <String>[
                    ?release.type?.trim().isEmpty == false
                        ? release.type!.trim()
                        : null,
                    ?release.year?.trim().isEmpty == false
                        ? release.year!.trim()
                        : null,
                  ].join(' \u2022 '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.contentSubtitleFor(context),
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

class _ArtistStatus extends StatelessWidget {
  const _ArtistStatus({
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child:
            child ??
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 54),
                const SizedBox(height: 14),
                Text(message ?? '', textAlign: TextAlign.center),
                if (action != null) ...[const SizedBox(height: 16), action!],
              ],
            ),
      ),
    );
  }
}

bool _isSingleRelease(InnerTubeAlbum release) {
  final type = release.type?.trim().toLowerCase() ?? '';
  return type == 'single' || type == 'sencillo' || type == 'ep';
}

final RegExp _youtubeChannelIdPattern = RegExp(r'^UC[A-Za-z0-9_-]+$');

String? _firstYouTubeChannelId(Iterable<String?> candidates) {
  for (final candidate in candidates) {
    final normalized = candidate?.trim();
    if (normalized != null && _youtubeChannelIdPattern.hasMatch(normalized)) {
      return normalized;
    }
  }
  return null;
}

/// Official Apple Music iOS 26 artist hero: full-bleed edge-to-edge artist
/// photo fading smoothly into the dynamic `ArtworkColorPageBackground` wash,
/// centered artist name over the lower fade, and the signature 3-button glass
/// row (`Radio` / large white `Play` / `★`), matching the real iPhone captures.
class _AppleArtistHero extends StatelessWidget {
  const _AppleArtistHero({
    required this.name,
    required this.avatarUrl,
    required this.listenersLabel,
    required this.canPlay,
    required this.canRadio,
    required this.subscribed,
    required this.busy,
    required this.onRadio,
    required this.onPlayAll,
    required this.onSubscription,
    this.onMore,
  });

  final String name;
  final String? avatarUrl;
  final String? listenersLabel;
  final bool canPlay;
  final bool canRadio;
  final bool subscribed;
  final bool busy;
  final VoidCallback onRadio;
  final VoidCallback onPlayAll;
  final VoidCallback onSubscription;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final heroHeight = 360.0 + topInset;
    final hasArtwork = avatarUrl != null && avatarUrl!.trim().isNotEmpty;
    final listeners = listenersLabel?.trim();
    final showListeners =
        listeners != null &&
        listeners.isNotEmpty &&
        !listeners.startsWith('0 ');

    return SizedBox(
      height: heroHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Full-bleed artist photo masked smoothly into the dynamic color wash
          // painted underneath by ArtworkColorPageBackground.
          ShaderMask(
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.white,
                Colors.white,
                Color(0xBBFFFFFF),
                Colors.transparent,
              ],
              stops: [0.0, 0.48, 0.72, 1.0],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: hasArtwork
                ? Image.network(
                    avatarUrl!,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.25),
                    cacheWidth: 900,
                    errorBuilder: (_, _, _) =>
                        const ColoredBox(color: Color(0xFF1F1F22)),
                  )
                : const ColoredBox(color: Color(0xFF1F1F22)),
          ),
          // Gentle legibility gradient behind the centered name + action row.
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.28),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.26),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.22, 0.68, 1.0],
                ),
              ),
            ),
          ),
          if (onMore != null)
            Positioned(
              top: topInset + 8,
              right: 14,
              child: GestureDetector(
                onTap: onMore,
                child: const AppleLiquidGlassSurface(
                  width: 38,
                  height: 38,
                  isCircle: true,
                  child: Icon(
                    Icons.more_horiz_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          // Centered artist title + official 3-button row (Radio / Play / ★).
          Positioned(
            left: 20,
            right: 20,
            bottom: 22,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.7,
                    height: 1.08,
                    shadows: [
                      Shadow(
                        color: Color(0x66000000),
                        blurRadius: 16,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                ),
                if (showListeners) ...[
                  const SizedBox(height: 4),
                  Text(
                    listeners,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _AppleHeroAction(
                      icon: Icons.sensors_rounded,
                      label: 'Radio',
                      enabled: canRadio && !busy,
                      onTap: onRadio,
                    ),
                    const SizedBox(width: 20),
                    Opacity(
                      opacity: canPlay && !busy ? 1.0 : 0.45,
                      child: GestureDetector(
                        onTap: canPlay && !busy ? onPlayAll : null,
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.92),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.28),
                                blurRadius: 20,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Color(0xFF141416),
                            size: 34,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                    _AppleHeroAction(
                      icon: subscribed
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      label: 'Favorito',
                      active: subscribed,
                      enabled: true,
                      onTap: onSubscription,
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

/// Circular translucent glass button flanking the central Play button on the
/// Apple Music iOS 26 artist page.
class _AppleHeroAction extends StatelessWidget {
  const _AppleHeroAction({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: GestureDetector(
          onTap: enabled ? onTap : null,
          child: AppleLiquidGlassSurface(
            width: 44,
            height: 44,
            isCircle: true,
            child: Icon(
              icon,
              size: 21,
              color: active ? const Color(0xFFFA243C) : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Official Apple Music iOS 26 Artist "Latest Release" translucent glass card
/// shown directly under the hero action buttons (`[Cover] Date · Title · Meta [+]`).
class _AppleLatestReleaseCard extends StatelessWidget {
  const _AppleLatestReleaseCard({
    required this.release,
    required this.kindLabel,
    required this.onOpen,
  });

  final InnerTubeAlbum release;
  final String kindLabel;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = AppleMusicPalette.of(context);
    final yearText = release.year?.trim() ?? '';
    final subtitleText = kindLabel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
      child: GestureDetector(
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.isDark
                ? Colors.white.withValues(alpha: 0.11)
                : const Color(0xFFF2F2F7),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: palette.isDark
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.black.withValues(alpha: 0.06),
              width: 0.7,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox.square(
                  dimension: 72,
                  child: ProportionalArtwork(
                    source: release.thumbnailUrl,
                    cacheWidth: 220,
                    fallback: ColoredBox(
                      color: palette.surface,
                      child: Icon(
                        Icons.album_rounded,
                        color: palette.secondaryText,
                        size: 28,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      yearText.isNotEmpty
                          ? yearText.toUpperCase()
                          : 'ÚLTIMO LANZAMIENTO',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.secondaryText,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      release.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        height: 1.18,
                      ),
                    ),
                    if (subtitleText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.secondaryText,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.black.withValues(alpha: 0.08),
                ),
                child: Icon(
                  Icons.add_rounded,
                  color: palette.onSurface,
                  size: 19,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Official YouTube Music Mobile Artist Hero:
/// - Full-bleed edge-to-edge artist photography fading cleanly into `#030303`
/// - Left-aligned bold artist name (`34sp w900`) + monthly listeners subtitle
/// - Clean action bar: `Suscribirse` pill + white `Aleatorio` pill + dark outlined `Radio` pill
class _WaveArtistHero extends StatelessWidget {
  const _WaveArtistHero({
    required this.name,
    required this.avatarUrl,
    required this.listenersLabel,
    required this.canPlay,
    required this.canRadio,
    required this.showSubscription,
    required this.subscribed,
    required this.busy,
    required this.subscriptionBusy,
    required this.onRadio,
    required this.onPlayAll,
    required this.onSubscription,
  });

  final String name;
  final String? avatarUrl;
  final String? listenersLabel;
  final bool canPlay;
  final bool canRadio;
  final bool showSubscription;
  final bool subscribed;
  final bool busy;
  final bool subscriptionBusy;
  final VoidCallback onRadio;
  final VoidCallback onPlayAll;
  final VoidCallback onSubscription;

  @override
  Widget build(BuildContext context) {
    final heroHeight = (MediaQuery.sizeOf(context).height * 0.44).clamp(
      320.0,
      410.0,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: heroHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Full-bleed artist photo
              KeyedSubtree(
                key: const ValueKey('artist-profile-artwork'),
                child: ProportionalArtwork(
                  source: avatarUrl,
                  cacheWidth: 960,
                  fallback: const ColoredBox(
                    color: Color(0xFF181818),
                    child: Center(
                      child: Icon(
                        Icons.person_rounded,
                        color: Colors.white24,
                        size: 96,
                      ),
                    ),
                  ),
                ),
              ),
              // Smooth YTM top & bottom vignette melting seamlessly into #030303
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x66000000),
                      Color(0x00000000),
                      Color(0x66030303),
                      Color(0xE8030303),
                      Color(0xFF030303),
                    ],
                    stops: [0.0, 0.28, 0.62, 0.86, 1.0],
                  ),
                ),
              ),
              // Left-aligned bold artist name + listeners + Subscribe pill
              Positioned(
                left: 16,
                right: 16,
                bottom: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 34,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.9,
                        height: 1.05,
                      ),
                    ),
                    if (listenersLabel != null &&
                        listenersLabel!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        listenersLabel!.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        // Official YTM Artist Action Row: Aleatorio (solid white) + Radio (outlined) + Suscribirse
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: Material(
                  key: const ValueKey('artist-play-all'),
                  color: canPlay ? Colors.white : Colors.white24,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: canPlay && !busy
                        ? () {
                            HapticFeedback.lightImpact();
                            onPlayAll();
                          }
                        : null,
                    child: SizedBox(
                      height: 40,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (busy)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          else
                            const Icon(
                              Icons.shuffle_rounded,
                              color: Colors.black,
                              size: 19,
                            ),
                          const SizedBox(width: 7),
                          const Text(
                            'Aleatorio',
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Material(
                  key: const ValueKey('artist-radio'),
                  color: Colors.white.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: canRadio && !busy
                        ? () {
                            HapticFeedback.selectionClick();
                            onRadio();
                          }
                        : null,
                    child: Container(
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.22),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.sensors_rounded,
                            color: Colors.white,
                            size: 19,
                          ),
                          SizedBox(width: 7),
                          Text(
                            'Radio',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (showSubscription) ...[
                const SizedBox(width: 10),
                Material(
                  key: const ValueKey('artist-subscribe'),
                  color: subscribed
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: subscriptionBusy
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            onSubscription();
                          },
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: subscribed ? 0.14 : 0.34,
                          ),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        subscribed ? 'Suscrito' : 'Suscribirse',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

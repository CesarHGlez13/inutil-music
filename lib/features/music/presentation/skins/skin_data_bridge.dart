import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/firebase/firebase_auth_service.dart';
import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/theme/app_interface_theme.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/recommendations/personalized_releases_service.dart';
import '../../domain/entities/local_track.dart';
import '../../domain/entities/track_info.dart';
import '../pages/artist_profile_page.dart';
import '../pages/remote_collection_detail_page.dart';
import '../providers/app_strings.dart';
import '../providers/artwork_progress_color_provider.dart';
import '../providers/listening_room_providers.dart';
import '../providers/music_providers.dart';
import '../providers/personalized_releases_provider.dart';
import '../providers/playback_artwork_provider.dart';
import '../providers/subscribed_artists_controller.dart';
import '../providers/taste_profile_provider.dart';
import '../providers/youtube_music_auth_controller.dart';
import '../widgets/inutil_logo.dart';
import '../widgets/lyrics_page_route.dart';
import '../widgets/source_image.dart';
import 'skin_bottom_navs.dart';
import 'skin_mini_players.dart';
import 'skin_strings.dart';

export 'skin_strings.dart';

/// Snapshot the skinned shell publishes so pushed detail routes (album,
/// artist, releases) can render a faithful bottom chrome: the shell's tab
/// indices for highlighting and the index a detail route asked the shell to
/// select after popping back to it.
typedef SkinnedShellNavSnapshot = ({
  int home,
  int search,
  int local,
  int library,
  int settings,
  int player,
  int selected,
  int request,
  int seq,
});

/// Bridge between pushed detail routes and the skinned shell's bottom nav.
/// The shell publishes its live indices; detail routes read them and emit
/// tab requests (seq increments so repeated taps on the same index still
/// notify).
class SkinnedShellBridge extends Notifier<SkinnedShellNavSnapshot> {
  @override
  SkinnedShellNavSnapshot build() => (
    home: 0,
    search: 1,
    local: 2,
    library: 3,
    settings: 4,
    player: 5,
    selected: 0,
    request: -1,
    seq: 0,
  );

  void publish({
    required int home,
    required int search,
    required int local,
    required int library,
    required int settings,
    required int player,
    required int selected,
  }) {
    final next = (
      home: home,
      search: search,
      local: local,
      library: library,
      settings: settings,
      player: player,
      selected: selected,
      request: state.request,
      seq: state.seq,
    );
    if (next != state) {
      state = next;
    }
  }

  void requestTab(int index) {
    state = (
      home: state.home,
      search: state.search,
      local: state.local,
      library: state.library,
      settings: state.settings,
      player: state.player,
      selected: state.selected,
      request: index,
      seq: state.seq + 1,
    );
  }
}

final skinnedShellBridgeProvider =
    NotifierProvider<SkinnedShellBridge, SkinnedShellNavSnapshot>(
      SkinnedShellBridge.new,
    );

/// Continuous scroll tracker for Apple Music iOS 26 dock collapse:
/// responds immediately on the FIRST upward swipe (scrolling content down)
/// and expands immediately on the FIRST downward swipe (scrolling content up),
/// ignoring horizontal carousels and overscroll bounce.
class AppleDockScrollTracker {
  final ValueNotifier<bool> collapsed = ValueNotifier<bool>(false);
  double _deltaAccum = 0;

  bool handleNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta;
      if (delta == null || delta == 0) {
        return false;
      }
      final metrics = notification.metrics;
      if (metrics.outOfRange) {
        return false;
      }
      if (metrics.pixels <= 2) {
        _deltaAccum = 0;
        if (collapsed.value) {
          collapsed.value = false;
        }
        return false;
      }
      if (delta > 0) {
        _deltaAccum = _deltaAccum < 0 ? delta : _deltaAccum + delta;
        if (!collapsed.value && _deltaAccum >= 14 && metrics.pixels > 6) {
          collapsed.value = true;
          _deltaAccum = 0;
        }
      } else {
        _deltaAccum = _deltaAccum > 0 ? delta : _deltaAccum + delta;
        if (collapsed.value && _deltaAccum <= -12) {
          collapsed.value = false;
          _deltaAccum = 0;
        }
      }
    }
    return false;
  }

  void expand() {
    _deltaAccum = 0;
    if (collapsed.value) {
      collapsed.value = false;
    }
  }

  void dispose() {
    collapsed.dispose();
  }
}

/// Faithful skinned bottom chrome for pushed detail routes (album, artist,
/// releases, browse category): stacks the per-app mini player — never the
/// native one carrying the user's particle effects — above the per-app tab
/// bar, mirroring how the real apps keep their navigation visible under detail
/// pages. Returns null for the Original theme so callers keep their native
/// bottomNavigationBar.
Widget? skinnedDetailBottomChrome({
  required WidgetRef ref,
  required BuildContext context,
  required AppInterfaceTheme skin,
  required bool hasActivePlayback,
  ValueListenable<bool>? collapsedListenable,
  VoidCallback? onExpandDock,
}) {
  if (skin == AppInterfaceTheme.original) {
    return null;
  }
  // Exclude request/seq from the watch: they only change on tab requests
  // emitted by this very route, so watching them would rebuild the detail
  // one extra frame right before popUntil.
  final bridge = ref.watch(
    skinnedShellBridgeProvider.select(
      (snapshot) => (
        home: snapshot.home,
        search: snapshot.search,
        local: snapshot.local,
        library: snapshot.library,
        settings: snapshot.settings,
        player: snapshot.player,
        selected: snapshot.selected,
      ),
    ),
  );
  final bottomInset = max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.paddingOf(context).bottom,
  );
  void selectTab(int index) {
    if (index >= 0) {
      ref.read(skinnedShellBridgeProvider.notifier).requestTab(index);
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void openPlayer() =>
      selectTab(bridge.player >= 0 ? bridge.player : bridge.selected);

  final isApple = skin == AppInterfaceTheme.appleMusic;
  if (isApple) {
    final isDark = Theme.brightnessOf(context) == Brightness.dark;
    Widget buildAppleChrome(bool collapsed) {
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              isDark
                  ? Colors.black.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.72),
            ],
            stops: const [0.0, 1.0],
          ),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.bottomCenter,
            children: <Widget>[...previousChildren, ?currentChild],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.12),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: collapsed
              ? AppleCollapsedLiquidDock(
                  key: const ValueKey('detail-apple-dock-collapsed'),
                  activeIcon: SkinnedBottomNav.appleTabIcon(
                    selectedIndex: bridge.selected,
                    homeIndex: bridge.home,
                    localIndex: bridge.local,
                    libraryIndex: bridge.library,
                    searchIndex: bridge.search,
                    appleNewSelected: false,
                  ),
                  systemBottomInset: bottomInset,
                  miniPlayer: hasActivePlayback
                      ? SkinnedMiniPlayer(
                          skin: skin,
                          compactApple: true,
                          onTapOpenPlayer: openPlayer,
                        )
                      : const SizedBox.shrink(),
                  onExpandTabs: onExpandDock ?? () {},
                  onOpenSearch: () => selectTab(bridge.search),
                )
              : Column(
                  key: const ValueKey('detail-apple-dock-expanded'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasActivePlayback)
                      SkinnedMiniPlayer(
                        skin: skin,
                        onTapOpenPlayer: openPlayer,
                      ),
                    SkinnedBottomNav(
                      skin: skin,
                      selectedIndex: bridge.selected,
                      homeIndex: bridge.home,
                      searchIndex: bridge.search,
                      localIndex: bridge.local,
                      libraryIndex: bridge.library,
                      settingsIndex: bridge.settings,
                      systemBottomInset: bottomInset,
                      onSelectIndex: selectTab,
                    ),
                  ],
                ),
        ),
      );
    }

    if (collapsedListenable != null) {
      return ValueListenableBuilder<bool>(
        valueListenable: collapsedListenable,
        builder: (context, collapsed, _) => buildAppleChrome(collapsed),
      );
    }
    return buildAppleChrome(false);
  }

  return ColoredBox(
    color: skin.canvasColor,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasActivePlayback)
          SkinnedMiniPlayer(skin: skin, onTapOpenPlayer: openPlayer),
        SkinnedBottomNav(
          skin: skin,
          selectedIndex: bridge.selected,
          homeIndex: bridge.home,
          searchIndex: bridge.search,
          localIndex: bridge.local,
          libraryIndex: bridge.library,
          settingsIndex: bridge.settings,
          systemBottomInset: bottomInset,
          onSelectIndex: selectTab,
        ),
      ],
    ),
  );
}

/// Extra scroll bottom reserve needed when a detail route uses `extendBody`
/// beneath floating Apple Music Liquid Glass capsules.
double skinnedDetailBottomPadding({
  required AppInterfaceTheme skin,
  required bool hasActivePlayback,
  required double systemBottomInset,
}) {
  if (skin != AppInterfaceTheme.appleMusic) {
    return systemBottomInset;
  }
  return SkinnedBottomNav.barHeightFor(skin) +
      (hasActivePlayback ? SkinnedMiniPlayer.heightFor(skin) + 12 : 0) +
      systemBottomInset +
      16;
}

/// Unified playable / navigable item used across all cloned app Home skins.
class SkinMediaEntry {
  const SkinMediaEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    this.artworkUrl,
    this.fallbackArtworkUrl,
    this.eyebrow,
    this.localTrack,
    this.remoteTrack,
    this.remoteQueue = const <TrackInfo>[],
    this.queueSourceId,
    this.collection,
    this.artist,
    this.release,
  });

  final String id;
  final String title;
  final String subtitle;
  final String? artworkUrl;
  final String? fallbackArtworkUrl;
  final String? eyebrow;
  final LocalTrack? localTrack;
  final TrackInfo? remoteTrack;
  final List<TrackInfo> remoteQueue;
  final String? queueSourceId;
  final HomeRecommendationCollection? collection;
  final HomeRecommendationArtist? artist;
  final PersonalizedReleaseItem? release;

  bool get isArtist => artist != null;
  bool get isCollection => collection != null || release != null;
}

/// Snapshot of real Inutix Music feed data consumed by every Home skin without
/// duplicating any business or playback logic.
class SkinHomeFeedData {
  const SkinHomeFeedData({
    required this.userName,
    required this.userInitial,
    required this.heroItems,
    required this.quickPickTracks,
    required this.recentTracks,
    required this.collections,
    required this.artists,
    required this.releases,
    required this.libraryTracks,
    required this.sections,
    required this.dynamicShelves,
    required this.isLoading,
    required this.snapshot,
    required this.activeArtworkUrl,
    required this.activeCoverAccent,
  });

  final String userName;
  final String userInitial;
  final List<SkinMediaEntry> heroItems;
  final List<SkinMediaEntry> quickPickTracks;
  final List<SkinMediaEntry> recentTracks;
  final List<SkinMediaEntry> collections;
  final List<SkinMediaEntry> artists;
  final List<SkinMediaEntry> releases;
  final List<LocalTrack> libraryTracks;
  final List<HomeRecommendationSection> sections;
  final List<({String title, List<SkinMediaEntry> entries})> dynamicShelves;
  final bool isLoading;
  final PlayerSnapshot? snapshot;
  final String? activeArtworkUrl;
  final Color? activeCoverAccent;

  /// Best featured entry for Hero cards (current playing track -> recent ->
  /// first recommendation -> first library track).
  SkinMediaEntry? get continueListeningHero {
    final snap = snapshot;
    if (snap != null && (snap.title?.trim().isNotEmpty ?? false)) {
      return SkinMediaEntry(
        id: snap.trackId ?? 'active-track',
        title: snap.title!.trim(),
        subtitle: (snap.artist?.trim().isNotEmpty ?? false)
            ? snap.artist!.trim()
            : 'Inutix Music',
        artworkUrl: activeArtworkUrl ?? snap.thumbnailUrl,
        eyebrow: snap.album?.trim().isNotEmpty == true
            ? snap.album!.trim()
            : null,
      );
    }
    if (recentTracks.isNotEmpty) return recentTracks.first;
    if (quickPickTracks.isNotEmpty) return quickPickTracks.first;
    if (heroItems.isNotEmpty) return heroItems.first;
    return null;
  }
}

/// Lightweight watcher returning only the user's uppercase avatar initial
/// without subscribing to home recommendations.
String watchSkinUserInitial(WidgetRef ref) {
  final firebaseProfile = ref.watch(
    inutilAuthProvider.select((auth) {
      final user = auth.currentUser ?? InutilAuthService.instance.currentUser;
      return (displayName: user?.displayName.trim(), email: user?.email.trim());
    }),
  );
  final ytName = ref.watch(
    youtubeMusicAuthControllerProvider.select(
      (state) => state.profile?.displayName.trim(),
    ),
  );
  var userName = firebaseProfile.displayName ?? '';
  if (userName.isEmpty) userName = ytName ?? '';
  if (userName.isEmpty && (firebaseProfile.email?.contains('@') ?? false)) {
    final prefix = firebaseProfile.email!
        .split('@')
        .first
        .replaceAll(RegExp(r'[0-9._-]+'), ' ')
        .trim();
    if (prefix.isNotEmpty) {
      userName = prefix[0].toUpperCase() + prefix.substring(1);
    }
  }
  if (userName.isEmpty) return 'M';
  return userName.trim().characters.first.toUpperCase();
}

/// Collects live recommendations, taste sections, releases, history, library,
/// and playback state for any Home skin.
SkinHomeFeedData watchSkinHomeFeed(WidgetRef ref) {
  final firebaseProfile = ref.watch(
    inutilAuthProvider.select((auth) {
      final user = auth.currentUser ?? InutilAuthService.instance.currentUser;
      return (displayName: user?.displayName.trim(), email: user?.email.trim());
    }),
  );
  final ytName = ref.watch(
    youtubeMusicAuthControllerProvider.select(
      (state) => state.profile?.displayName.trim(),
    ),
  );
  var userName = firebaseProfile.displayName ?? '';
  if (userName.isEmpty) userName = ytName ?? '';
  if (userName.isEmpty && (firebaseProfile.email?.contains('@') ?? false)) {
    final prefix = firebaseProfile.email!
        .split('@')
        .first
        .replaceAll(RegExp(r'[0-9._-]+'), ' ')
        .trim();
    if (prefix.isNotEmpty) {
      userName = prefix[0].toUpperCase() + prefix.substring(1);
    }
  }
  if (userName.isEmpty) userName = 'Música';
  final userInitial = userName.trim().isNotEmpty
      ? userName.trim().characters.first.toUpperCase()
      : 'M';

  final history =
      ref.watch(historyProvider).asData?.value ?? const <LocalTrack>[];
  final library =
      ref.watch(libraryTracksProvider).asData?.value ?? const <LocalTrack>[];
  final recsAsync = ref.watch(homeRecommendationsProvider);
  final tasteSections =
      ref.watch(tasteSeededHomeSectionsProvider).asData?.value ??
      const <HomeRecommendationSection>[];
  final baseSections =
      recsAsync.asData?.value ?? const <HomeRecommendationSection>[];
  final sections = <HomeRecommendationSection>[
    ...tasteSections,
    ...baseSections,
  ];
  final releasesFeed =
      ref.watch(personalizedReleasesProvider).asData?.value ??
      PersonalizedReleasesFeed.empty;
  final subscribedArtists =
      ref.watch(subscribedArtistsProvider).asData?.value ?? const [];
  // Watch only track identity / play intent — NEVER playback position ticks —
  // so Glass, Studio, and Wave Home screens stay silky smooth during playback.
  final fallbackThumbnailUrl = ref.watch(
    playerControllerProvider.select((s) {
      final snap = s.asData?.value;
      return (
        snap?.trackId,
        snap?.title,
        snap?.thumbnailUrl,
        snap?.wantsToPlay,
      );
    }),
  ).$3;
  final snapshot = ref.read(playerControllerProvider).asData?.value;
  final artwork = ref.watch(playbackArtworkProvider);
  final activeCover = artwork.source ?? fallbackThumbnailUrl;
  final activeCoverAccent = activeCover != null && activeCover.trim().isNotEmpty
      ? ref.watch(artworkProgressColorProvider(activeCover)).asData?.value
      : null;

  final seenTrackIds = <String>{};
  final quickPickTracks = <SkinMediaEntry>[];
  final collections = <SkinMediaEntry>[];
  final seenCollectionIds = <String>{};
  final artists = <SkinMediaEntry>[];
  final seenArtistIds = <String>{};
  final dynamicShelves = <({String title, List<SkinMediaEntry> entries})>[];
  final seenShelfTitles = <String>{};

  for (final section in sections) {
    final sectionTracks = section.items
        .whereType<HomeRecommendationTrackItem>()
        .map((e) => e.track)
        .toList(growable: false);
    final shelfEntries = <SkinMediaEntry>[];
    for (final item in section.items) {
      switch (item) {
        case HomeRecommendationTrackItem(:final track):
          final entry = SkinMediaEntry(
            id: track.id,
            title: track.title,
            subtitle: track.artist,
            artworkUrl: track.thumbnailUrl ?? track.catalogThumbnailUrl,
            fallbackArtworkUrl: track.catalogThumbnailUrl,
            eyebrow: section.title,
            remoteTrack: track,
            remoteQueue: sectionTracks,
            queueSourceId:
                section.queueSourceId ?? 'skin-home:${section.title}',
          );
          shelfEntries.add(entry);
          if (seenTrackIds.add(track.id)) {
            quickPickTracks.add(entry);
          }
        case HomeRecommendationCollectionItem(:final collection):
          final strings = ref.watch(appStringsProvider);
          final entry = SkinMediaEntry(
            id: collection.browseId,
            title: collection.title,
            subtitle: collection.subtitle?.trim().isNotEmpty == true
                ? collection.subtitle!.trim()
                : switch (collection.kind) {
                    HomeRecommendationCollectionKind.mix => 'Mix',
                    HomeRecommendationCollectionKind.album =>
                      strings.choose('Álbum', 'Album'),
                    HomeRecommendationCollectionKind.playlist => 'Playlist',
                  },
            artworkUrl: collection.thumbnailUrl,
            eyebrow: section.title,
            collection: collection,
          );
          shelfEntries.add(entry);
          if (seenCollectionIds.add(collection.browseId)) {
            collections.add(entry);
          }
        case HomeRecommendationArtistItem(:final artist):
          final strings = ref.watch(appStringsProvider);
          final entry = SkinMediaEntry(
            id: artist.browseId,
            title: artist.name,
            subtitle: strings.choose('Artista', 'Artist'),
            artworkUrl: artist.thumbnailUrl,
            eyebrow: section.title,
            artist: artist,
          );
          shelfEntries.add(entry);
          if (seenArtistIds.add(artist.browseId)) {
            artists.add(entry);
          }
      }
    }
    final cleanTitle = section.title.trim();
    final isArtistsOnlyShelf =
        shelfEntries.isNotEmpty && shelfEntries.every((e) => e.artist != null);
    if (cleanTitle.isNotEmpty &&
        !isArtistsOnlyShelf &&
        shelfEntries.length >= 2 &&
        seenShelfTitles.add(cleanTitle.toLowerCase())) {
      dynamicShelves.add((title: cleanTitle, entries: shelfEntries));
    }
  }

  final feedStrings = ref.watch(appStringsProvider);
  for (final sub in subscribedArtists) {
    if (seenArtistIds.add(sub.browseId)) {
      artists.add(
        SkinMediaEntry(
          id: sub.browseId,
          title: sub.name,
          subtitle: feedStrings.choose('Artista', 'Artist'),
          artworkUrl: sub.thumbnailUrl,
          eyebrow: feedStrings.choose('Siguiendo', 'Following'),
          artist: HomeRecommendationArtist(
            name: sub.name,
            browseId: sub.browseId,
            thumbnailUrl: sub.thumbnailUrl,
          ),
        ),
      );
    }
  }

  final recentTracks = <SkinMediaEntry>[
    for (final track in history.take(18))
      SkinMediaEntry(
        id: 'hist:${track.id}',
        title: track.title,
        subtitle: track.artist,
        artworkUrl: track.thumbnailPath ?? track.thumbnailUrl,
        fallbackArtworkUrl: track.thumbnailUrl,
        eyebrow: feedStrings.choose('Reciente', 'Recent'),
        localTrack: track,
      ),
  ];

  // Fallback to library tracks if remote feed is offline/empty so skins always
  // render rich, playable cards immediately.
  if (quickPickTracks.isEmpty && library.isNotEmpty) {
    for (final track in library.take(24)) {
      quickPickTracks.add(
        SkinMediaEntry(
          id: 'lib:${track.id}',
          title: track.title,
          subtitle: track.artist,
          artworkUrl: track.thumbnailPath ?? track.thumbnailUrl,
          fallbackArtworkUrl: track.thumbnailUrl,
          eyebrow: feedStrings.choose('Tu biblioteca', 'Your Library'),
          localTrack: track,
        ),
      );
    }
  }

  final releases = <SkinMediaEntry>[
    for (final release in releasesFeed.releases.take(14))
      SkinMediaEntry(
        id: 'rel:${release.browseId}',
        title: release.title,
        subtitle: release.artistName,
        artworkUrl: release.thumbnailUrl,
        eyebrow: release.year ?? feedStrings.choose('Estreno', 'New Release'),
        release: release,
      ),
  ];

  final heroItems = <SkinMediaEntry>[
    ...collections.take(4),
    ...releases.take(3),
    ...quickPickTracks.take(6),
    ...recentTracks.take(4),
  ];

  return SkinHomeFeedData(
    userName: userName,
    userInitial: userInitial,
    heroItems: heroItems,
    quickPickTracks: quickPickTracks,
    recentTracks: recentTracks,
    collections: collections,
    artists: artists,
    releases: releases,
    libraryTracks: library,
    sections: sections,
    dynamicShelves: dynamicShelves,
    isLoading:
        recsAsync.isLoading && quickPickTracks.isEmpty && recentTracks.isEmpty,
    snapshot: snapshot,
    activeArtworkUrl: activeCover,
    activeCoverAccent: activeCoverAccent,
  );
}

/// Executes the real playback or navigation action for any [SkinMediaEntry].
Future<void> activateSkinMediaEntry({
  required BuildContext context,
  required WidgetRef ref,
  required SkinMediaEntry entry,
  required List<LocalTrack> libraryQueue,
  required VoidCallback onOpenPlayer,
  required AddRemoteTracksToPlaylist onAddRemoteTracksToPlaylist,
}) async {
  HapticFeedback.selectionClick();
  final strings = ref.read(appStringsProvider);
  final player = ref.read(playerControllerProvider.notifier);

  if (entry.artist != null) {
    final artist = entry.artist!;
    final request = (
      artistBrowseId: artist.browseId,
      artistName: artist.name,
      artistThumbnailUrl: artist.thumbnailUrl,
    );
    unawaited(
      ref
          .read(artistProfileProvider(request).future)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    await Navigator.of(context).push<void>(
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
    return;
  }

  if (entry.collection != null) {
    final collection = entry.collection!;
    final kindLabel = switch (collection.kind) {
      HomeRecommendationCollectionKind.mix => strings.mix,
      HomeRecommendationCollectionKind.playlist => strings.playlist,
      HomeRecommendationCollectionKind.album => strings.album,
    };
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteCollectionDetailPage(
          title: collection.title,
          subtitle: entry.subtitle,
          artworkSource: collection.thumbnailUrl,
          metadata: entry.subtitle == kindLabel ? const [] : [kindLabel],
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
    return;
  }

  if (entry.release != null) {
    final release = entry.release!;
    final spanish =
        ref.read(settingsControllerProvider).asData?.value.language ==
        AppLanguage.spanish;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RemoteCollectionDetailPage(
          title: release.title,
          subtitle: release.artistName,
          artworkSource: release.thumbnailUrl,
          metadata: [
            release.localizedTypeLabel(spanish: spanish),
            if (release.year != null && release.year!.isNotEmpty) release.year!,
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
    return;
  }

  if (entry.remoteTrack != null) {
    final queue = entry.remoteQueue.isNotEmpty
        ? entry.remoteQueue
        : <TrackInfo>[entry.remoteTrack!];
    final playFuture = player.playRemote(
      entry.remoteTrack!,
      queue: queue,
      queueSourceId:
          entry.queueSourceId ?? 'skin-home:${entry.remoteTrack!.id}',
    );
    if (!ref.read(listeningRoomServiceProvider).isGuest) {
      onOpenPlayer();
    }
    await playFuture;
    return;
  }

  if (entry.localTrack != null) {
    final queue = libraryQueue.isNotEmpty
        ? libraryQueue
        : <LocalTrack>[entry.localTrack!];
    final playFuture = player.playLocal(entry.localTrack!, queue: queue);
    if (!ref.read(listeningRoomServiceProvider).isGuest) {
      onOpenPlayer();
    }
    await playFuture;
    return;
  }

  // Hero pointing at the currently playing track -> simply open player.
  onOpenPlayer();
}

/// Shared artwork widget backed by [SourceImage] (supports local files,
/// cached artwork, HTTP URLs, and deterministic fallback).
class SkinArtwork extends StatelessWidget {
  const SkinArtwork({
    required this.source,
    this.fallbackSource,
    this.width,
    this.height,
    this.borderRadius = 10,
    this.isCircle = false,
    this.placeholderColor = const Color(0xFF242428),
    this.iconSize = 28,
    this.cacheWidth = 420,
    super.key,
  });

  final String? source;
  final String? fallbackSource;
  final double? width;
  final double? height;
  final double borderRadius;
  final bool isCircle;
  final Color placeholderColor;
  final double iconSize;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: width,
      height: height,
      color: placeholderColor,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: iconSize,
        color: Colors.white38,
      ),
    );
    final img = SourceImage(
      source: source,
      fallbackSource: fallbackSource,
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      fallback: fallback,
    );
    final sized = SizedBox(width: width, height: height, child: img);
    if (isCircle) {
      return ClipOval(child: sized);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: sized,
    );
  }
}

/// Formats playback durations cleanly (`m:ss` or `h:mm:ss`).
String formatSkinDuration(Duration duration) {
  final totalSeconds = duration.inSeconds.clamp(0, 86400 * 7);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final mm = minutes.toString().padLeft(2, '0');
    return '$hours:$mm:$ss';
  }
  return '$minutes:$ss';
}

/// Opens a skin-styled bottom sheet listing the active playback queue.
Future<void> showSkinQueueSheet(
  BuildContext context, {
  required AppInterfaceTheme skin,
}) async {
  final isLight =
      skin == AppInterfaceTheme.appleMusic &&
      Theme.brightnessOf(context) == Brightness.light;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: isLight ? const Color(0xFFF2F2F7) : skin.surfaceColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _SkinQueueBottomSheet(skin: skin),
  );
}

class _SkinQueueBottomSheet extends ConsumerWidget {
  const _SkinQueueBottomSheet({required this.skin});

  final AppInterfaceTheme skin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playbackQueueProvider);
    final entries = queue.entries;
    final currentIdx = queue.currentIndex;
    final isLight =
        skin == AppInterfaceTheme.appleMusic &&
        Theme.brightnessOf(context) == Brightness.light;
    final onSurface = isLight ? const Color(0xFF111116) : skin.onSurfaceColor;
    final mutedText = isLight ? const Color(0xFF5C5C66) : skin.mutedTextColor;
    final borderCol = isLight
        ? Colors.black.withValues(alpha: 0.08)
        : skin.borderColor;
    final handleCol = isLight ? Colors.black26 : Colors.white24;

    return DraggableScrollableSheet(
      initialChildSize: 0.62,
      minChildSize: 0.35,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: handleCol,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
            child: Row(
              children: [
                Text(
                  skinStringsOf(context, ref).choose(
                    'Cola de reproducción',
                    'Playing Queue',
                  ),
                  style: TextStyle(
                    color: onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    fontFamily: skin.displayFontFamily,
                  ),
                ),
                const Spacer(),
                Text(
                  skinStringsOf(context, ref).choose(
                    '${entries.length} pistas',
                    '${entries.length} tracks',
                  ),
                  style: TextStyle(color: mutedText, fontSize: 13),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: borderCol),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Text(
                      skinStringsOf(context, ref).choose(
                        'No hay canciones en la cola',
                        'No songs in queue',
                      ),
                      style: TextStyle(color: mutedText),
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final active = index == currentIdx;
                      return ListTile(
                        leading: SkinArtwork(
                          source: entry.thumbnailUrl,
                          width: 46,
                          height: 46,
                          borderRadius: skin == AppInterfaceTheme.tidal ? 4 : 8,
                        ),
                        title: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: active
                                ? skin.primaryAccent
                                : skin.onSurfaceColor,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          entry.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: skin.mutedTextColor,
                            fontSize: 12.5,
                          ),
                        ),
                        trailing: active
                            ? Icon(
                                Icons.graphic_eq_rounded,
                                color: skin.primaryAccent,
                                size: 20,
                              )
                            : null,
                        onTap: () {
                          unawaited(
                            ref
                                .read(playerControllerProvider.notifier)
                                .playQueueIndex(index),
                          );
                          Navigator.of(context).pop();
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Opens the native full-screen Lyrics route cleanly from any skin.
Future<void> openSkinLyrics(BuildContext context) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await Navigator.of(context).push<void>(buildLyricsPageRoute(context));
}

/// Honest audio quality descriptor derived from the active [PlayerSnapshot]
/// and its real underlying [LocalTrack] or [TrackInfo] source. Never claims
/// `Lossless`, `Hi-Res`, or `Dolby Atmos` when playing standard lossy streams.
class SkinAudioQualityInfo {
  const SkinAudioQualityInfo({
    required this.isLossless,
    required this.studioBadge,
    required this.appleSubtitle,
    this.isHiRes = false,
    this.isDolbyAtmos = false,
  });

  final bool isLossless;
  final bool isHiRes;
  final bool isDolbyAtmos;
  final String studioBadge;
  final String? appleSubtitle;
}

const Set<String> _kLosslessAudioCodecs = <String>{
  'FLAC',
  'ALAC',
  'WAV',
  'PCM',
  'AIFF',
  'AIF',
  'DSD',
  'DSF',
  'DFF',
  'APE',
  'WV',
  'WAVPACK',
};

SkinAudioQualityInfo resolveSkinAudioQuality({
  required PlayerController controller,
  required PlayerSnapshot? snapshot,
}) {
  if (snapshot == null) {
    return const SkinAudioQualityInfo(
      isLossless: false,
      studioBadge: 'AUDIO',
      appleSubtitle: null,
    );
  }
  if (!snapshot.isRemote) {
    final local = controller.currentLocalTrackFor(snapshot.trackId);
    final fmt = local?.audioFormat;
    if (fmt != null) {
      if (fmt.hasVerifiedDolbyAtmos) {
        return const SkinAudioQualityInfo(
          isLossless: true,
          isDolbyAtmos: true,
          studioBadge: 'DOLBY ATMOS',
          appleSubtitle: 'Dolby Atmos',
        );
      }
      final codec = (fmt.codec ?? '').trim().toUpperCase();
      final isLossless = _kLosslessAudioCodecs.contains(codec);
      final isHiRes = fmt.isHiRes;
      final bitStr = fmt.bitDepth != null && fmt.bitDepth! > 0
          ? '${fmt.bitDepth}-bit'
          : null;
      final srKhz = fmt.sampleRate != null && fmt.sampleRate! > 0
          ? '${(fmt.sampleRate! / 1000).toStringAsFixed(fmt.sampleRate! % 1000 == 0 ? 0 : 1)} kHz'
          : null;
      final kbps = fmt.bitrate != null && fmt.bitrate! > 0
          ? '${(fmt.bitrate! / 1000).round()} kbps'
          : null;
      final parts = <String>[
        if (isHiRes) 'HI-RES',
        if (codec.isNotEmpty) codec,
        ?bitStr,
        if (bitStr == null) ?kbps,
        ?srKhz,
      ];
      final badge = parts.isNotEmpty ? parts.join(' · ') : 'AUDIO LOCAL';
      final appleSub = isHiRes
          ? 'Hi-Res Lossless'
          : (isLossless
                ? null
                : (codec.isNotEmpty && kbps != null
                      ? '$codec · $kbps'
                      : (codec.isNotEmpty ? codec : 'LOCAL')));
      return SkinAudioQualityInfo(
        isLossless: isLossless,
        isHiRes: isHiRes,
        studioBadge: badge,
        appleSubtitle: appleSub,
      );
    }
    return const SkinAudioQualityInfo(
      isLossless: false,
      studioBadge: 'AUDIO LOCAL',
      appleSubtitle: 'LOCAL',
    );
  }

  final sourceUrl = snapshot.sourceUrl ?? '';
  final remote = sourceUrl.isNotEmpty
      ? controller.currentRemoteTrackFor(sourceUrl)
      : null;
  final streamSrc = (remote?.streamSource ?? '').trim().toLowerCase();
  if (streamSrc == 'hires_radio') {
    return const SkinAudioQualityInfo(
      isLossless: true,
      studioBadge: 'LOSSLESS · FLAC 16/44.1',
      appleSubtitle: null,
    );
  }
  if (streamSrc == 'archive_flac') {
    final profile = (remote?.streamClientProfileKey ?? '').toLowerCase();
    final is24Bit = profile.contains('24bit') || profile.contains('24-bit');
    return SkinAudioQualityInfo(
      isLossless: true,
      isHiRes: is24Bit,
      studioBadge: is24Bit ? 'HI-RES · FLAC 24-bit' : 'LOSSLESS · FLAC',
      appleSubtitle: is24Bit ? 'Hi-Res Lossless' : null,
    );
  }
  if (streamSrc == 'hifi') {
    return const SkinAudioQualityInfo(
      isLossless: true,
      studioBadge: 'LOSSLESS · HI-FI',
      appleSubtitle: null,
    );
  }
  if (streamSrc == 'jiosaavn') {
    return const SkinAudioQualityInfo(
      isLossless: false,
      studioBadge: 'AAC · 320 kbps',
      appleSubtitle: 'AAC · 320 kbps',
    );
  }
  if (streamSrc == 'soundcloud') {
    return const SkinAudioQualityInfo(
      isLossless: false,
      studioBadge: 'STREAM · SC',
      appleSubtitle: 'STREAM',
    );
  }
  return const SkinAudioQualityInfo(
    isLossless: false,
    studioBadge: 'HD · OPUS',
    appleSubtitle: 'HD · OPUS',
  );
}

/// Inutix Music brand mark (logo + wordmark) styled per cloned theme,
/// mirroring the original app's side-navigation brand (logo + "Inutix
/// Music"). Kept subtle so each clone keeps its own identity while the
/// Inutix signature is always visible.
class InutixBrandMark extends StatelessWidget {
  const InutixBrandMark({
    required this.logoSize,
    required this.textColor,
    this.fontSize = 13,
    this.fontWeight = FontWeight.w800,
    this.letterSpacing = 0.2,
    this.opacity = 1.0,
    this.wordmark = 'Inutix',
    super.key,
  });

  final double logoSize;
  final Color textColor;
  final double fontSize;
  final FontWeight fontWeight;
  final double letterSpacing;
  final double opacity;
  final String wordmark;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InutilLogo(size: logoSize),
          const SizedBox(width: 6),
          Text(
            wordmark,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: textColor,
              fontSize: fontSize,
              fontWeight: fontWeight,
              letterSpacing: letterSpacing,
            ),
          ),
        ],
      ),
    );
  }
}

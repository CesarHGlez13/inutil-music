import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/theme/app_theme.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/pages/artist_profile_page.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/video_preview_provider.dart';
import 'package:inutil_music/features/music/presentation/providers/youtube_music_auth_controller.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_panel.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_visual_backdrop_engines.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:inutil_music/services/recommendations/recommendations.dart';
import 'package:inutil_music/services/youtube_music/innertube_search_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestSettingsController extends SettingsController {
  _TestSettingsController({
    this.initialCanvas = true,
    this.initialApple = false,
  });

  final bool initialCanvas;
  final bool initialApple;

  @override
  Future<SettingsState> build() async => SettingsState(
    downloadDirectory: '/tmp/Inutil-Music',
    language: AppLanguage.spanish,
    animatedArtworkEnabled: true,
    spotifyCanvasEnabled: initialCanvas,
    appleAnimatedArtworkEnabled: initialApple,
  );
}

class _FakePlayerController extends PlayerController {
  _FakePlayerController(this._snapshot);

  PlayerSnapshot _snapshot;
  final List<TrackInfo> playedRemote = [];

  @override
  Future<PlayerSnapshot> build() async => _snapshot;

  @override
  Future<void> playRemote(
    TrackInfo track, {
    Duration? initialPosition,
    List<TrackInfo>? queue,
    int? initialQueueIndex,
    String? queueSourceId,
  }) async {
    playedRemote.add(track);
    _snapshot = PlayerSnapshot(
      status: PlayerStatus.playing,
      trackId: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      thumbnailUrl: track.thumbnailUrl,
      duration: const Duration(minutes: 3),
    );
    state = AsyncData(_snapshot);
  }
}

class _FakeArtistSearchService
    implements YouTubeMusicSearch, YouTubeMusicArtistProfileLookup {
  @override
  Future<List<InnerTubeSong>> searchSongs(String query, {int limit = 15}) async =>
      const [];

  @override
  Future<InnerTubeArtistProfile> getArtistProfile(
    String browseId, {
    String? fallbackName,
    String? fallbackThumbnailUrl,
    int songLimit = 20,
    int releaseLimit = 20,
  }) async {
    return InnerTubeArtistProfile(
      artist: InnerTubeArtist(
        browseId: browseId,
        name: fallbackName ?? 'Natanael Cano',
        thumbnailUrl: fallbackThumbnailUrl,
      ),
      popularSongs: [
        InnerTubeSong(
          videoId: 'vid-nata-1',
          title: 'PRC',
          artists: const ['Natanael Cano'],
        ),
      ],
      albums: const [],
      singles: const [],
    );
  }
}

class _MutableAuthController extends YouTubeMusicAuthController {
  _MutableAuthController(this._initial);

  final YouTubeMusicAuthState _initial;

  @override
  YouTubeMusicAuthState build() => _initial;
}

class _StaticPersonalizedSource implements PersonalizedHomeFeedSource {
  _StaticPersonalizedSource(this._feed);

  final PersonalizedRecommendationFeed _feed;

  @override
  Future<CachedPersonalizedRecommendationFeed?> loadCachedFeed() async =>
      CachedPersonalizedRecommendationFeed(feed: _feed, isExpired: false);

  @override
  Future<PersonalizedRecommendationFeed> refresh({
    bool forceNetwork = false,
  }) async => _feed;
}

class _StaticArtistRecSource implements HomeArtistRecommendationSource {
  _StaticArtistRecSource(this._artists);

  final List<HomeRecommendationArtist> _artists;
  int loadCalls = 0;

  @override
  Future<HomeArtistRecommendationResult> load({
    bool refresh = false,
    bool forceNetwork = false,
  }) async {
    loadCalls += 1;
    return HomeArtistRecommendationResult(
      artists: _artists,
      hasQualifiedHistory: true,
    );
  }
}

ThemeData _testTheme() {
  const accent = AppAccent.white;
  const visual = AppVisualTheme.pureBlackNeutral;
  final scheme = ColorScheme.fromSeed(
    seedColor: accent.seedColor,
    brightness: Brightness.dark,
  ).copyWith(
    primary: visual.primaryAccent,
    surface: visual.surfaceDark,
    surfaceContainerHighest: visual.surfaceElevatedDark,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: visual.scaffoldDark,
    extensions: [
      AppAccentTheme.fromAccent(accent),
      const AppSurfaceTheme(backgroundMode: SurfaceBackgroundMode.accent),
      const AppVisualThemeData(theme: visual),
      const AppShapeTheme(style: AppShapeStyle.editorial),
    ],
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'player 3-dots menu switches cleanly between Canvas, Animated Cover, and HD Cover engines without top floating pill',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var videoPreviewLookups = 0;
      const playingSnapshot = PlayerSnapshot(
        status: PlayerStatus.playing,
        trackId: 'track-1',
        title: 'PRC',
        artist: 'Natanael Cano',
        album: 'Nata Montana',
        duration: Duration(minutes: 3),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              () => _TestSettingsController(
                initialCanvas: true,
                initialApple: false,
              ),
            ),
            playerControllerProvider.overrideWith(
              () => _FakePlayerController(playingSnapshot),
            ),
            appStringsProvider.overrideWithValue(
              const AppStrings(AppLanguage.spanish),
            ),
            trackVideoPreviewProvider.overrideWith((ref, query) async {
              videoPreviewLookups += 1;
              return null;
            }),
          ],
          child: MaterialApp(
            theme: _testTheme(),
            home: Consumer(
              builder: (context, ref, _) {
                final settings = ref.watch(settingsControllerProvider).value;
                return Scaffold(
                  body: PlayerPanel(
                    active: true,
                    animatedArtworkEnabled:
                        settings?.animatedArtworkEnabled ?? true,
                    spotifyCanvasEnabled:
                        settings?.spotifyCanvasEnabled ?? true,
                    appleAnimatedArtworkEnabled:
                        settings?.appleAnimatedArtworkEnabled ?? false,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final container = ProviderScope.containerOf(
        tester.element(find.byType(PlayerPanel)),
      );

      // Top of the player is completely clean (no floating toggle pill).
      expect(
        find.byKey(const ValueKey('player-visual-mode-toggle')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('player-visual-backdrop-stage')),
        findsOneWidget,
      );

      // Open 3-dots menu -> open visual mode selector -> pick Animada.
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final visualStrip = find.byKey(
        const ValueKey('player-menu-visual-mode-strip'),
      );
      expect(visualStrip, findsOneWidget);
      await tester.ensureVisible(visualStrip);
      await tester.pump();
      await tester.tap(
        find.descendant(of: visualStrip, matching: find.byType(Text)).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('player-menu-visual-canvas')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-menu-visual-animated')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-menu-visual-hd')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player-menu-visual-animated')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final afterApple =
          container.read(settingsControllerProvider).requireValue;
      expect(afterApple.appleAnimatedArtworkEnabled, isTrue);
      expect(afterApple.spotifyCanvasEnabled, isFalse);
      expect(
        afterApple.visualBackdropMode,
        PlayerVisualBackdropMode.appleAnimatedArtwork,
      );

      final lookupsAfterSwitchToApple = videoPreviewLookups;
      await tester.pump(const Duration(milliseconds: 50));
      expect(videoPreviewLookups, lookupsAfterSwitchToApple);

      // Open 3-dots menu -> pick Carátula HD (zero-video HD cover engine).
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.ensureVisible(visualStrip);
      await tester.pump();
      await tester.tap(
        find.descendant(of: visualStrip, matching: find.byType(Text)).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const ValueKey('player-menu-visual-hd')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final afterHd = container.read(settingsControllerProvider).requireValue;
      expect(afterHd.preferAnimatedCover, isFalse);
      expect(afterHd.appleAnimatedArtworkEnabled, isFalse);
      expect(afterHd.spotifyCanvasEnabled, isFalse);
      expect(
        afterHd.visualBackdropMode,
        PlayerVisualBackdropMode.staticCover,
      );

      // Open 3-dots menu -> switch back to Canvas engine.
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.ensureVisible(visualStrip);
      await tester.pump();
      await tester.tap(
        find.descendant(of: visualStrip, matching: find.byType(Text)).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const ValueKey('player-menu-visual-canvas')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final afterCanvas =
          container.read(settingsControllerProvider).requireValue;
      expect(afterCanvas.spotifyCanvasEnabled, isTrue);
      expect(afterCanvas.appleAnimatedArtworkEnabled, isFalse);
      expect(
        afterCanvas.visualBackdropMode,
        PlayerVisualBackdropMode.videoCanvas,
      );

      // Transition style preference switches cleanly from default Deck Lift to Directional Slide.
      expect(
        afterCanvas.playerVisualTransitionStyle,
        PlayerVisualTransitionStyle.deckLift,
      );
      await container
          .read(settingsControllerProvider.notifier)
          .setPlayerVisualTransitionStyle(
            PlayerVisualTransitionStyle.directionalSlide,
          );
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .playerVisualTransitionStyle,
        PlayerVisualTransitionStyle.directionalSlide,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('3 dedicated visual engines isolate pending states and preserve same-album animated cover continuity', () {
    final appleUri = Uri.parse('file:///tmp/genesis_repaired.mp4');
    final prc = PlayerVisualBackdropRequest(
      engineKind: PlayerVisualEngineKind.animatedCover,
      trackIdentity: 'prc',
      artworkSource: 'https://lh3.googleusercontent.com/genesis=w1280',
      artworkFallbackSource: null,
      isResolvingArtwork: false,
      videoUrl: appleUri,
      isResolvingVideo: false,
      videoStartOffset: Duration.zero,
      videoDurationHint: const Duration(minutes: 3),
      isPlaying: true,
      isLoadingAudio: false,
      motionAllowed: true,
      accentColor: Colors.white,
      secondaryAccentColor: Colors.white,
      transitionStyle: PlayerVisualTransitionStyle.blurMorph,
      trackTransitionsEnabled: true,
      disableAnimations: false,
    );
    final lasMorras = PlayerVisualBackdropRequest(
      engineKind: PlayerVisualEngineKind.animatedCover,
      trackIdentity: 'las-morras',
      artworkSource: 'https://lh3.googleusercontent.com/genesis=w1280',
      artworkFallbackSource: null,
      isResolvingArtwork: false,
      videoUrl: appleUri,
      isResolvingVideo: false,
      videoStartOffset: Duration.zero,
      videoDurationHint: const Duration(minutes: 3),
      isPlaying: true,
      isLoadingAudio: false,
      motionAllowed: true,
      accentColor: Colors.white,
      secondaryAccentColor: Colors.white,
      transitionStyle: PlayerVisualTransitionStyle.blurMorph,
      trackTransitionsEnabled: true,
      disableAnimations: false,
    );
    final prcPlan = AnimatedCoverVisualEngine.plan(prc);
    final lasMorrasPlan = AnimatedCoverVisualEngine.plan(lasMorras);
    expect(prcPlan.sceneKey, lasMorrasPlan.sceneKey);
    // Official animated cover exists -> ZERO synthetic still-cover animation
    // interfering behind the 30 FPS Apple video.
    expect(prcPlan.animateStillArtwork, isFalse);
    expect(prcPlan.depthEnabled, isFalse);
    expect(prcPlan.showAmbientAura, isFalse);

    // No official Apple animated cover exists -> AnimatedCoverVisualEngine
    // brings the HD cover to life with breathing zoom + pan + 3D depth.
    final noOfficialAnimated = PlayerVisualBackdropRequest(
      engineKind: PlayerVisualEngineKind.animatedCover,
      trackIdentity: 'desde-morro',
      artworkSource: 'https://lh3.googleusercontent.com/desde-morro=w1280',
      artworkFallbackSource: null,
      isResolvingArtwork: false,
      videoUrl: null,
      isResolvingVideo: false,
      videoStartOffset: Duration.zero,
      videoDurationHint: const Duration(minutes: 2, seconds: 27),
      isPlaying: true,
      isLoadingAudio: false,
      motionAllowed: true,
      accentColor: Colors.white,
      secondaryAccentColor: Colors.white,
      transitionStyle: PlayerVisualTransitionStyle.blurMorph,
      trackTransitionsEnabled: true,
      disableAnimations: false,
    );
    final hdFallbackPlan = AnimatedCoverVisualEngine.plan(noOfficialAnimated);
    expect(hdFallbackPlan.isPendingResolution, isFalse);
    // Synthetic Ken Burns motion is disabled: tracks without an official Apple
    // or Media Vault animated video stay on crisp static HD cover art + aura.
    expect(hdFallbackPlan.animateStillArtwork, isFalse);
    expect(hdFallbackPlan.depthEnabled, isFalse);
    expect(hdFallbackPlan.showAmbientAura, isTrue);

    final pendingHd = PlayerVisualBackdropRequest(
      engineKind: PlayerVisualEngineKind.hdCover,
      trackIdentity: 'hollywood',
      artworkSource: 'https://i.ytimg.com/vi/abc/hq720.jpg',
      artworkFallbackSource: null,
      isResolvingArtwork: true,
      videoUrl: null,
      isResolvingVideo: false,
      videoStartOffset: Duration.zero,
      videoDurationHint: Duration.zero,
      isPlaying: true,
      isLoadingAudio: false,
      motionAllowed: true,
      accentColor: Colors.white,
      secondaryAccentColor: Colors.white,
      transitionStyle: PlayerVisualTransitionStyle.directionalSlide,
      trackTransitionsEnabled: true,
      disableAnimations: false,
    );
    expect(HdCoverVisualEngine.plan(pendingHd).isPendingResolution, isTrue);

    final resolvedHd = PlayerVisualBackdropRequest(
      engineKind: PlayerVisualEngineKind.hdCover,
      trackIdentity: 'hollywood',
      artworkSource: 'https://is1-ssl.mzstatic.com/1200x1200bb.jpg',
      artworkFallbackSource: null,
      isResolvingArtwork: false,
      videoUrl: null,
      isResolvingVideo: false,
      videoStartOffset: Duration.zero,
      videoDurationHint: Duration.zero,
      isPlaying: true,
      isLoadingAudio: false,
      motionAllowed: true,
      accentColor: Colors.white,
      secondaryAccentColor: Colors.white,
      transitionStyle: PlayerVisualTransitionStyle.directionalSlide,
      trackTransitionsEnabled: true,
      disableAnimations: false,
    );
    final hdPlan = HdCoverVisualEngine.plan(resolvedHd);
    expect(hdPlan.isPendingResolution, isFalse);
    expect(hdPlan.animateStillArtwork, isFalse);
    expect(hdPlan.depthEnabled, isFalse);
    expect(hdPlan.showAmbientAura, isFalse);

    final pendingCanvas = PlayerVisualBackdropRequest(
      engineKind: PlayerVisualEngineKind.canvas,
      trackIdentity: 'hollywood',
      artworkSource: 'https://is1-ssl.mzstatic.com/1200x1200bb.jpg',
      artworkFallbackSource: null,
      isResolvingArtwork: false,
      videoUrl: null,
      isResolvingVideo: true,
      videoStartOffset: Duration.zero,
      videoDurationHint: Duration.zero,
      isPlaying: true,
      isLoadingAudio: false,
      motionAllowed: true,
      accentColor: Colors.white,
      secondaryAccentColor: Colors.white,
      transitionStyle: PlayerVisualTransitionStyle.blurMorph,
      trackTransitionsEnabled: true,
      disableAnimations: false,
    );
    expect(CanvasVisualEngine.plan(pendingCanvas).isPendingResolution, isTrue);
  });

  testWidgets(
    'playing a song from ArtistProfilePage opens player overlay and returning keeps ArtistProfilePage intact',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakePlayer = _FakePlayerController(
        const PlayerSnapshot(status: PlayerStatus.idle),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith(
              () => _TestSettingsController(
                initialCanvas: true,
                initialApple: false,
              ),
            ),
            playerControllerProvider.overrideWith(() => fakePlayer),
            youtubeMusicSearchProvider.overrideWithValue(
              _FakeArtistSearchService(),
            ),
            youtubeMusicArtistAccountProvider.overrideWithValue(null),
            appStringsProvider.overrideWithValue(
              const AppStrings(AppLanguage.spanish),
            ),
          ],
          child: MaterialApp(
            theme: _testTheme(),
            home: Builder(
              builder: (homeContext) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const ValueKey('open-recommended-artist'),
                    onPressed: () {
                      Navigator.of(homeContext).push<void>(
                        MaterialPageRoute<void>(
                          builder: (artistContext) => ArtistProfilePage(
                            artistBrowseId: 'UC-nata',
                            artistName: 'Natanael Cano',
                            onOpenPlayer: () =>
                                unawaited(openPlayerOverlayRoute(artistContext)),
                          ),
                        ),
                      );
                    },
                    child: const Text('Natanael Cano'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open artist from recommended shelf.
      await tester.tap(find.byKey(const ValueKey('open-recommended-artist')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ArtistProfilePage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('artist-popular-vid-nata-1')),
        findsOneWidget,
      );

      // 2. Tap a song on the artist page -> player opens over the artist page.
      await tester.tap(find.byKey(const ValueKey('artist-popular-vid-nata-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PlayerPanel), findsOneWidget);
      expect(fakePlayer.playedRemote, hasLength(1));

      // 3. Collapse / go back from player -> must return directly to ArtistProfilePage, NOT home!
      await tester.tap(find.byKey(const ValueKey('spotify-canvas-collapse')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PlayerPanel), findsNothing);
      expect(find.byType(ArtistProfilePage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('artist-popular-vid-nata-1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'HomeRecommendationsController retains recommended artists and YouTube Home shelves when invalidated while hidden',
    () async {
      final personalizedFeed = PersonalizedRecommendationFeed(
        generatedAt: DateTime.utc(2026),
        sections: const [],
      );
      final artistRecSource = _StaticArtistRecSource(const [
        HomeRecommendationArtist(
          name: 'Natanael Cano',
          browseId: 'UC-nata',
        ),
      ]);
      final container = ProviderContainer(
        overrides: [
          appStringsProvider.overrideWithValue(
            const AppStrings(AppLanguage.spanish),
          ),
          youtubeMusicAuthControllerProvider.overrideWith(
            () => _MutableAuthController(
              const YouTubeMusicAuthState(
                phase: YouTubeMusicAuthPhase.anonymous,
                generation: 0,
              ),
            ),
          ),
          personalizedHomeFeedSourceProvider.overrideWithValue(
            _StaticPersonalizedSource(personalizedFeed),
          ),
          homeArtistRecommendationSourceProvider.overrideWithValue(
            artistRecSource,
          ),
          youtubeMusicHomeRecommendationsProvider.overrideWith(
            (ref) async => [
              HomeRecommendationSection.items(
                title: 'Éxitos del momento',
                items: const [
                  HomeRecommendationTrackItem(
                    TrackInfo(
                      id: 'yt1',
                      title: 'Canción Top',
                      artist: 'Artista Top',
                      url: 'https://www.youtube.com/watch?v=yt1',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);

      // Initial load on visible Home.
      container.read(homeFeedActivityProvider.notifier).setVisible(true);
      await container.read(homeRecommendationsProvider.future);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final loadedTitles = container
          .read(homeRecommendationsProvider)
          .requireValue
          .map((s) => s.title)
          .toList();
      expect(loadedTitles, contains('Artistas recomendados'));
      expect(loadedTitles, contains('Éxitos del momento'));

      final callsBeforeHide = artistRecSource.loadCalls;

      // User navigates to Artist / Player (Home becomes hidden) and a song play
      // triggers invalidation of homeRecommendationsProvider.
      container.read(homeFeedActivityProvider.notifier).setVisible(false);
      container.invalidate(homeRecommendationsProvider);
      final rebuiltWhileHidden = await container.read(
        homeRecommendationsProvider.future,
      );
      final hiddenTitles = rebuiltWhileHidden.map((s) => s.title).toList();

      // Already-loaded sections must NOT vanish while hidden, and no cold
      // reload should be triggered while Home is invisible.
      expect(hiddenTitles, contains('Artistas recomendados'));
      expect(hiddenTitles, contains('Éxitos del momento'));
      expect(artistRecSource.loadCalls, callsBeforeHide);
    },
  );
}

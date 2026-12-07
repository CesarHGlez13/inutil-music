import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/features/music/domain/entities/local_track.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/mini_player.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _IdleDeckPlayerService implements PlayerService {
  PlayerSnapshot _snapshot = const PlayerSnapshot(status: PlayerStatus.idle);
  int resumeCalls = 0;
  int playLocalCalls = 0;

  @override
  bool get supportsLocalQueueReplacement => false;

  @override
  PlayerSnapshot get currentSnapshot => _snapshot;

  @override
  Stream<PlayerSnapshot> get snapshotStream => const Stream.empty();

  void forceNativeIdle() {
    _snapshot = const PlayerSnapshot(status: PlayerStatus.idle);
  }

  @override
  Future<void> playLocal(LocalTrack track) async {
    playLocalCalls++;
    _snapshot = PlayerSnapshot(
      status: PlayerStatus.playing,
      playWhenReady: true,
      trackId: track.id,
      title: track.title,
      artist: track.artist,
      duration: track.duration,
      isRemote: false,
    );
  }

  @override
  Future<void> playLocalQueue(List<LocalTrack> tracks, int initialIndex) async {
    if (tracks.isNotEmpty) {
      await playLocal(tracks[initialIndex.clamp(0, tracks.length - 1)]);
    }
  }

  @override
  Future<void> replaceLocalQueue(
    List<LocalTrack> tracks,
    int preferredIndex,
  ) async {}

  @override
  Future<void> playRemote(TrackInfo track) async {}

  @override
  Future<void> pause() async {
    _snapshot = _snapshot.copyWith(
      status: PlayerStatus.paused,
      playWhenReady: false,
    );
  }

  @override
  Future<void> resume() async {
    resumeCalls++;
    _snapshot = _snapshot.copyWith(
      status: PlayerStatus.playing,
      playWhenReady: true,
    );
  }

  @override
  Future<void> stop() async {
    _snapshot = const PlayerSnapshot(status: PlayerStatus.idle);
  }

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setShuffleEnabled(bool enabled) async {}

  @override
  Future<void> setRepeatMode(PlaybackRepeatMode mode) async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  Future<void> dispose() async {}
}

class _LoadingMiniPlayerController extends PlayerController {
  @override
  Future<PlayerSnapshot> build() async {
    return const PlayerSnapshot(
      status: PlayerStatus.loading,
      playWhenReady: true,
      trackId: 'track-1',
      title: 'Devil in Disguise',
      artist: 'Marino',
      duration: Duration(seconds: 105),
      isRemote: true,
    );
  }
}

void main() {
  test(
    'PlayerController.resume reloads active track if native service fell back to idle',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fakeService = _IdleDeckPlayerService();
      final container = ProviderContainer(
        overrides: [playerServiceProvider.overrideWithValue(fakeService)],
      );
      addTearDown(container.dispose);

      final controller = container.read(playerControllerProvider.notifier);
      await container.read(playerControllerProvider.future);

      final track = LocalTrack(
        id: 'local-1',
        title: 'Devil in Disguise',
        artist: 'Marino',
        album: 'Single',
        filePath: '/tmp/devil.mp3',
        duration: const Duration(seconds: 105),
        addedAt: DateTime(2026),
      );

      await controller.playLocal(track);
      expect(fakeService.playLocalCalls, 1);

      await controller.pause();
      // Simulate Android OS reclaiming / idling the native ExoPlayer deck
      // while the UI still shows the paused track at 0:00.
      fakeService.forceNativeIdle();

      await controller.resume();
      // Must reload the track instead of sending a dead resume() to an idle deck!
      expect(fakeService.playLocalCalls, 2);
      expect(fakeService.resumeCalls, 0);
    },
  );

  testWidgets(
    'MiniPlayer switches instantly to Pause icon (zero spinner) when wantsToPlay is true during loading',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith(
              _LoadingMiniPlayerController.new,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: MiniPlayer(onOpenPlayer: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final primaryBtn = find.byKey(
        const ValueKey('mini-player-primary-control'),
      );
      expect(primaryBtn, findsOneWidget);
      expect(
        find.descendant(
          of: primaryBtn,
          matching: find.byIcon(Icons.pause_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: primaryBtn,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: primaryBtn,
          matching: find.byIcon(Icons.play_arrow_rounded),
        ),
        findsNothing,
      );
    },
  );
}

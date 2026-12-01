import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:inutil_music/core/errors/app_exception.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/services/downloader/audio_stream_resolver.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('QueueNavigationState', () {
    test('keeps current item stable while reordering around it', () {
      final state = QueueNavigationState<String>()
        ..replaceItems(const ['a', 'b', 'c'])
        ..currentIndex = 1;

      expect(state.reorder(0, 2), isTrue);

      expect(state.items, const ['b', 'c', 'a']);
      expect(state.currentIndex, 0);
      expect(state.items[state.currentIndex], 'b');
    });

    test('shuffle visits each item once before automatic stop', () {
      final state =
          QueueNavigationState<String>(
              random: math.Random(7),
              lookAheadDepth: 3,
            )
            ..replaceItems(const ['a', 'b', 'c', 'd'])
            ..currentIndex = 0
            ..shuffleEnabled = true
            ..repeatMode = PlaybackRepeatMode.off
            ..resetShuffleHistory();
      final visited = <int>{0};

      while (true) {
        final next = state.nextIndex(automatic: true);
        if (next < 0) {
          break;
        }
        expect(visited.add(next), isTrue);
        state
          ..currentIndex = next
          ..markCurrentIndexPlayed();
      }

      expect(visited, {0, 1, 2, 3});
    });

    test(
      'shuffle previousIndex walks back along the exact played trail and next replays forward',
      () {
        final state =
            QueueNavigationState<String>(
                random: math.Random(42),
                lookAheadDepth: 3,
              )
              ..replaceItems(const ['t0', 't1', 't2', 't3', 't4', 't5'])
              ..currentIndex = 0
              ..shuffleEnabled = true
              ..repeatMode = PlaybackRepeatMode.off
              ..resetShuffleHistory();

        final forward = <int>[0];
        for (var i = 0; i < 3; i++) {
          final next = state.nextIndex(automatic: false);
          expect(next, greaterThanOrEqualTo(0));
          state
            ..currentIndex = next
            ..markCurrentIndexPlayed();
          forward.add(next);
        }
        // forward = [0, a, b, c]
        expect(state.peekPreviousIndex(), forward[2]);

        // Step backwards twice: c -> b -> a
        final back1 = state.previousIndex();
        expect(back1, forward[2]);
        state
          ..currentIndex = back1
          ..markCurrentIndexPlayed();
        // Prefetch shufflePlan must expose the forward trail first (c).
        expect(state.shufflePlan.first, forward[3]);

        final back2 = state.previousIndex();
        expect(back2, forward[1]);
        state
          ..currentIndex = back2
          ..markCurrentIndexPlayed();
        expect(state.shufflePlan.take(2).toList(), [forward[2], forward[3]]);

        // Step back to start (0), and one extra Previous stays at 0 (restart).
        final back3 = state.previousIndex();
        expect(back3, forward[0]);
        state
          ..currentIndex = back3
          ..markCurrentIndexPlayed();
        expect(state.previousIndex(), forward[0]);

        // Stepping forward replays exact trail a -> b -> c before drawing new.
        final replay1 = state.nextIndex(automatic: false);
        expect(replay1, forward[1]);
        state
          ..currentIndex = replay1
          ..markCurrentIndexPlayed();

        final replay2 = state.nextIndex(automatic: false);
        expect(replay2, forward[2]);
        state
          ..currentIndex = replay2
          ..markCurrentIndexPlayed();

        final replay3 = state.nextIndex(automatic: false);
        expect(replay3, forward[3]);
        state
          ..currentIndex = replay3
          ..markCurrentIndexPlayed();

        final fresh = state.nextIndex(automatic: false);
        expect(forward.contains(fresh), isFalse);
      },
    );

    test(
      'balanced shuffle avoids consecutive tracks from the same artist when alternatives exist',
      () {
        final items = const [
          ('A', 'a1'),
          ('A', 'a2'),
          ('A', 'a3'),
          ('B', 'b1'),
          ('B', 'b2'),
          ('B', 'b3'),
          ('C', 'c1'),
          ('C', 'c2'),
          ('C', 'c3'),
        ];
        final state =
            QueueNavigationState<(String, String)>(
                random: math.Random(19),
                lookAheadDepth: 3,
                artistKeyOf: (item) => item.$1,
              )
              ..replaceItems(items)
              ..currentIndex = 0
              ..shuffleEnabled = true
              ..repeatMode = PlaybackRepeatMode.off
              ..resetShuffleHistory();

        final order = <int>[0];
        while (true) {
          final next = state.nextIndex(automatic: true);
          if (next < 0) break;
          state
            ..currentIndex = next
            ..markCurrentIndexPlayed();
          order.add(next);
        }

        expect(order.toSet().length, items.length);
        for (var i = 1; i < order.length; i++) {
          expect(
            items[order[i]].$1,
            isNot(items[order[i - 1]].$1),
            reason:
                'Track ${order[i]} repeated artist ${items[order[i]].$1} consecutively in $order',
          );
        }
      },
    );

    test(
      'shuffle repeat-all wrap keeps previous history intact across cycle boundary',
      () {
        final state =
            QueueNavigationState<String>(
                random: math.Random(5),
                lookAheadDepth: 2,
              )
              ..replaceItems(const ['a', 'b', 'c'])
              ..currentIndex = 0
              ..shuffleEnabled = true
              ..repeatMode = PlaybackRepeatMode.all
              ..resetShuffleHistory();

        var lastBeforeWrap = 0;
        for (var i = 0; i < 3; i++) {
          final next = state.nextIndex(automatic: false);
          if (i == 1) lastBeforeWrap = next;
          state
            ..currentIndex = next
            ..markCurrentIndexPlayed();
        }
        // After wrapping into cycle 2 (step i == 2), Previous must return to
        // the last song played in cycle 1.
        expect(state.previousIndex(), lastBeforeWrap);
      },
    );
  });

  group('RemotePrefetchPlanner', () {
    test(
      'builds a bounded sequential window and retains the previous track',
      () {
        final tracks = List<TrackInfo>.generate(5, _track);

        final plan = RemotePrefetchPlanner.build(
          queue: tracks,
          currentIndex: 1,
          queueGeneration: 4,
          shuffleEnabled: false,
          shufflePlan: const [],
          repeatMode: PlaybackRepeatMode.off,
          actualPreviousTrack: tracks.first,
          depth: 2,
        );

        expect(plan, isNotNull);
        expect(plan!.currentQueueEntryId, 'remote:4:1');
        expect(plan.upcoming.map((entry) => entry.index), [2, 3]);
        expect(plan.cacheWindow, [tracks[1], tracks[2], tracks[3], tracks[0]]);
      },
    );

    test('does not create a native window across a downloaded queue item', () {
      final first = _track(0);
      final third = _track(2);

      final plan = RemotePrefetchPlanner.build(
        queue: [first, null, third],
        currentIndex: 0,
        queueGeneration: 1,
        shuffleEnabled: false,
        shufflePlan: const [],
        repeatMode: PlaybackRepeatMode.all,
        actualPreviousTrack: null,
      );

      expect(plan, isNotNull);
      expect(plan!.upcoming, isEmpty);
      expect(plan.cacheWindow, [first, third]);
    });

    test('keeps the safe remote prefix before a downloaded queue item', () {
      final first = _track(0);
      final second = _track(1);
      final fourth = _track(3);

      final plan = RemotePrefetchPlanner.build(
        queue: [first, second, null, fourth],
        currentIndex: 0,
        queueGeneration: 1,
        shuffleEnabled: false,
        shufflePlan: const [],
        repeatMode: PlaybackRepeatMode.off,
        actualPreviousTrack: null,
      );

      expect(plan, isNotNull);
      expect(plan!.upcoming.map((entry) => entry.track), [second]);
      expect(plan.cacheWindow, [first, second, fourth]);
    });
  });

  group('PlaybackIdentity', () {
    test('uses a canonical video id from common YouTube URLs', () {
      expect(
        PlaybackIdentity.canonicalYoutubeVideoId(
          url: 'https://youtu.be/abcdefghijk?t=2',
        ),
        'abcdefghijk',
      );
      expect(
        PlaybackIdentity.canonicalYoutubeVideoId(
          url: 'https://music.youtube.com/watch?v=12345678901',
        ),
        '12345678901',
      );
    });

    test('keeps the exact catalog frame for a video search result', () {
      const exact =
          'https://i.ytimg.com/vi/abcdefghijk/mqdefault.jpg?catalog=1';
      const track = TrackInfo(
        id: 'abcdefghijk',
        title: 'Video',
        artist: 'Artist',
        url: 'https://www.youtube.com/watch?v=abcdefghijk',
        thumbnailUrl: 'https://i.ytimg.com/vi/abcdefghijk/hq720.jpg',
        catalogThumbnailUrl: exact,
      );

      expect(PlaybackIdentity.stableRemoteThumbnail(track), exact);
    });

    test('prefers queue identity when matching a pending snapshot', () {
      const pending = PlayerSnapshot(
        status: PlayerStatus.loading,
        queueEntryId: 'remote:1:2',
        trackId: 'track',
      );
      const matching = PlayerSnapshot(
        status: PlayerStatus.playing,
        queueEntryId: 'remote:1:2',
        trackId: 'different-backend-id',
      );
      const stale = PlayerSnapshot(
        status: PlayerStatus.playing,
        queueEntryId: 'remote:1:1',
        trackId: 'track',
      );

      expect(
        PlaybackIdentity.snapshotMatchesPending(matching, pending),
        isTrue,
      );
      expect(PlaybackIdentity.snapshotMatchesPending(stale, pending), isFalse);
    });
  });

  group('RemotePlaybackRetryCoordinator', () {
    test(
      'coalesces duplicate retries for the same logical selection',
      () async {
        final gate = Completer<void>();
        final coordinator = RemotePlaybackRetryCoordinator(
          backoffs: const [Duration.zero],
        );
        var cycles = 0;

        Future<void> start() => coordinator.run(
          key: 'selection',
          initialError: StateError('offline'),
          initialStackTrace: StackTrace.current,
          isCurrent: () => true,
          isCancellation: (_) => false,
          shouldRetry: (_) => true,
          delay: (_) => gate.future,
          onAttempt: (_, _) {},
          runCycle: () async {
            cycles++;
          },
          onCancelled: () {},
          onTerminal: (_, _) {},
          onStale: () {},
        );

        final first = start();
        final duplicate = start();
        expect(identical(first, duplicate), isTrue);

        gate.complete();
        await first;
        expect(cycles, 1);
      },
    );

    test('publishes non-refreshable failures without delaying', () async {
      final coordinator = RemotePlaybackRetryCoordinator();
      Object? terminalError;
      var delayCalls = 0;

      await coordinator.run(
        key: 'terminal',
        initialError: ArgumentError('invalid'),
        initialStackTrace: StackTrace.current,
        isCurrent: () => true,
        isCancellation: (_) => false,
        shouldRetry: (_) => false,
        delay: (_) async {
          delayCalls++;
        },
        onAttempt: (_, _) {},
        runCycle: () async {},
        onCancelled: () {},
        onTerminal: (error, _) {
          terminalError = error;
        },
        onStale: () {},
      );

      expect(terminalError, isA<ArgumentError>());
      expect(delayCalls, 0);
    });

    test('does not invoke a failing terminal callback twice', () async {
      final coordinator = RemotePlaybackRetryCoordinator();
      var terminalCalls = 0;

      await expectLater(
        coordinator.run(
          key: 'terminal-callback',
          initialError: ArgumentError('invalid'),
          initialStackTrace: StackTrace.current,
          isCurrent: () => true,
          isCancellation: (_) => false,
          shouldRetry: (_) => false,
          delay: (_) async {},
          onAttempt: (_, _) {},
          runCycle: () async {},
          onCancelled: () {},
          onTerminal: (_, _) {
            terminalCalls++;
            throw StateError('terminal publication failed');
          },
          onStale: () {},
        ),
        throwsStateError,
      );

      expect(terminalCalls, 1);
    });
  });

  group('RemotePlaybackFailureClassifier', () {
    test('rejects programming and malformed-data failures', () {
      final typeError = _captureTypeError();

      expect(typeError, isA<TypeError>());
      expect(RemotePlaybackFailureClassifier.shouldRefresh(typeError), isFalse);
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          StateError('HTTP 503 must not turn a programming error transient'),
        ),
        isFalse,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          ArgumentError('connection reset'),
        ),
        isFalse,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const FormatException('HTTP 503'),
        ),
        isFalse,
      );
    });

    test('accepts typed transient transport failures and wrapped causes', () {
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const SocketException('offline'),
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          TimeoutException('manifest timed out'),
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const HttpException('service unavailable'),
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const AudioStreamResolverException(
            'all resolvers failed',
            cause: SocketException('connection reset'),
          ),
        ),
        isTrue,
      );
    });

    test('requires an explicit transient application error taxonomy', () {
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const PlayerException(
            'native source failed',
            code: 'playback_source_error',
          ),
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          PlayerException(
            'HTTP 503',
            code: 'playback_source_error',
            details: StateError('programming failure'),
          ),
        ),
        isFalse,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const AppException('HTTP 503', code: 'unknown_error'),
        ),
        isFalse,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const DownloaderException(
            'connection reset by peer',
            code: 'playback_source_error',
          ),
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefresh(
          const DownloaderException(
            'Private video',
            code: 'playback_source_error',
          ),
        ),
        isFalse,
      );
    });

    test('uses a positive taxonomy for untyped backend messages', () {
      expect(
        RemotePlaybackFailureClassifier.shouldRefreshMessage('HTTP 503'),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefreshMessage(
          'HTTP 403 from an expired signed stream URL',
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRefreshMessage('random error'),
        isFalse,
      );
      expect(RemotePlaybackFailureClassifier.shouldRefreshMessage(''), isFalse);
      expect(
        RemotePlaybackFailureClassifier.shouldRefreshMessage(
          'Source error: format is not supported',
        ),
        isFalse,
      );
    });

    test('treats a superseded InnerTube resolution as cancellation', () {
      expect(
        RemotePlaybackFailureClassifier.isCancellation(
          Exception('Playback resolution was superseded.'),
        ),
        isTrue,
      );
    });

    test('allows a known primary format rejection to use fallback once', () {
      final primary = _track(
        7,
      ).copyWith(streamSource: AudioStreamSource.innerTube.name);
      final fallback = primary.copyWith(
        streamSource: AudioStreamSource.innerTubeFallback.name,
      );

      expect(
        RemotePlaybackFailureClassifier.isPrimaryInnerTubeStream(primary),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.isFallbackInnerTubeStream(fallback),
        isTrue,
      );

      expect(
        RemotePlaybackFailureClassifier.shouldRecover(
          primary,
          Exception('Source error: format is not supported'),
        ),
        isTrue,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRecover(
          primary,
          StateError('Source error: format is not supported'),
        ),
        isFalse,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRecover(
          fallback,
          Exception('Source error: format is not supported'),
        ),
        isFalse,
      );
      expect(
        RemotePlaybackFailureClassifier.shouldRecover(
          primary,
          PlayerException(
            'Source error',
            code: 'playback_source_error',
            details: StateError('programming failure'),
          ),
        ),
        isFalse,
      );
    });
  });

  group('RecommendationQueueExtensionCoordinator', () {
    test('rejects a late continuation after the source changes', () async {
      final firstResult = Completer<List<RecommendationPlaybackItem>>();
      final coordinator = RecommendationQueueExtensionCoordinator()
        ..configure(sourceId: 'first', extender: () => firstResult.future);
      var syncCalls = 0;
      final operation = coordinator.maybeExtend(
        sourceIsActive: true,
        atQueueEnd: true,
        remaining: 0,
        threshold: 3,
        currentLength: () => 1,
        isDisposed: () => false,
        synchronize: (_, _) async {
          syncCalls++;
          return true;
        },
        onError: (_) {},
      );

      coordinator.configure(
        sourceId: 'second',
        extender: () async => const <RecommendationPlaybackItem>[],
      );
      firstResult.complete([
        RecommendationPlaybackItem(track: _track(0)),
        RecommendationPlaybackItem(track: _track(1)),
      ]);

      expect(await operation, isFalse);
      expect(syncCalls, 0);
      expect(coordinator.sourceId, 'second');
    });
  });
}

TrackInfo _track(int index) {
  final id = index.toString().padLeft(11, '0');
  return TrackInfo(
    id: id,
    title: 'Track $index',
    artist: 'Artist',
    url: 'https://music.youtube.com/watch?v=$id',
  );
}

Object _captureTypeError() {
  try {
    final Object value = 'not an int';
    value as int;
  } catch (error) {
    return error;
  }
  throw StateError('The invalid cast unexpectedly succeeded.');
}

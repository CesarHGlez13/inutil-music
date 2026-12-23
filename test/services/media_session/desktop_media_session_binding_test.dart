import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/services/media_session/desktop_media_session.dart';
import 'package:inutil_music/services/media_session/desktop_media_session_binding.dart';
import 'package:inutil_music/services/notifications/android_media_notification_bridge.dart';
import 'package:inutil_music/services/player/player_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DesktopMediaSessionBinding', () {
    test(
      'recovers after cold-start retry exhaustion when active playback starts',
      () async {
        final session = _FakeReassertableSession(failFirstInitCalls: 2);
        final binding = DesktopMediaSessionBinding(
          session,
          _noopCallbacks(),
          retryBackoff: const <Duration>[Duration.zero],
          recoveryCooldown: Duration.zero,
        );
        addTearDown(binding.dispose);

        binding.start();
        await _pumpUntil(() => session.initCalls == 2);
        expect(binding.isInitialized, isFalse);

        // Paused state does not retry while exhausted.
        await binding.update(_sessionState(PlayerStatus.paused));
        expect(session.initCalls, 2);
        expect(binding.isInitialized, isFalse);

        // Active playback intent (wantsToPlay=true) triggers recovery after
        // cooldown and publishes the retained playing track.
        await binding.update(_sessionState(PlayerStatus.playing));
        await _pumpUntil(() => binding.isInitialized);

        expect(session.initCalls, 3);
        expect(session.updates, isNotEmpty);
        expect(session.updates.last.snapshot.status, PlayerStatus.playing);
      },
    );

    test(
      'reassert retries initialization when uninitialized and forwards once ready',
      () async {
        final session = _FakeReassertableSession(failFirstInitCalls: 1);
        final binding = DesktopMediaSessionBinding(
          session,
          _noopCallbacks(),
          retryBackoff: const <Duration>[],
          recoveryCooldown: const Duration(minutes: 5),
        );
        addTearDown(binding.dispose);

        binding.start();
        await _pumpUntil(() => session.initCalls == 1);
        expect(binding.isInitialized, isFalse);

        await binding.update(_sessionState(PlayerStatus.playing));
        // Permission grant / leave-hint reassert bypasses cooldown to recover.
        await binding.reassert(force: true);
        expect(binding.isInitialized, isTrue);
        expect(session.initCalls, 2);
        expect(session.updates, hasLength(1));

        // Once initialized, reassert delegates directly to the session.
        await binding.reassert(force: false);
        await binding.reassert(force: true);
        expect(session.reassertCalls, const <bool>[false, true]);
      },
    );
  });

  group('AndroidMediaNotificationBridge', () {
    test('routes native callbacks and queries channel cleanly', () async {
      const channel = MethodChannel('test/inutil_music/media_notification');
      final recordedCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recordedCalls.add('${call.method}:${call.arguments}');
            return switch (call.method) {
              'hasPermission' => true,
              'isMediaNotificationActive' => false,
              'requestPermissionIfNeeded' => true,
              'openNotificationSettings' => true,
              'getDiagnosticStatus' => <String, bool>{
                'notificationsEnabled': true,
                'channelMuted': false,
                'audioServiceRunning': true,
              },
              _ => null,
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = AndroidMediaNotificationBridge(
        channel: channel,
        isAndroidOverride: true,
      );
      var enabledCount = 0;
      var ensureCount = 0;
      final dispose = bridge.registerListeners(
        onNotificationsEnabled: () => enabledCount++,
        onEnsureMediaNotification: () => ensureCount++,
      );

      expect(await bridge.hasPermission(), isTrue);
      expect(await bridge.isMediaNotificationActive(), isFalse);
      expect(await bridge.requestPermissionIfNeeded(onPlayback: true), isTrue);
      expect(await bridge.openNotificationSettings(), isTrue);
      expect(await bridge.getDiagnosticStatus(), const <String, bool>{
        'notificationsEnabled': true,
        'channelMuted': false,
        'audioServiceRunning': true,
      });
      expect(recordedCalls, const <String>[
        'hasPermission:null',
        'isMediaNotificationActive:null',
        'requestPermissionIfNeeded:true',
        'openNotificationSettings:null',
        'getDiagnosticStatus:null',
      ]);

      await _simulateNativeCall(channel.name, 'onNotificationsEnabled');
      await _simulateNativeCall(channel.name, 'ensureMediaNotification');
      expect(enabledCount, 1);
      expect(ensureCount, 1);

      dispose();
      await _simulateNativeCall(channel.name, 'onNotificationsEnabled');
      await _simulateNativeCall(channel.name, 'ensureMediaNotification');
      expect(enabledCount, 1);
      expect(ensureCount, 1);
    });
  });
}

Future<void> _simulateNativeCall(String channelName, String method) async {
  const codec = StandardMethodCodec();
  final data = codec.encodeMethodCall(MethodCall(method));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(channelName, data, (_) {});
}

Future<void> _pumpUntil(bool Function() predicate) async {
  for (var i = 0; i < 60; i++) {
    if (predicate()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for async condition.');
}

DesktopMediaSessionState _sessionState(PlayerStatus status) {
  return DesktopMediaSessionState(
    snapshot: PlayerSnapshot(
      status: status,
      trackId: 'track-1',
      title: 'Track 1',
      artist: 'Artist',
      position: const Duration(seconds: 12),
      duration: const Duration(minutes: 3),
    ),
    queue: const <DesktopMediaQueueItem>[
      DesktopMediaQueueItem(id: 'track-1', title: 'Track 1', artist: 'Artist'),
    ],
    currentIndex: 0,
  );
}

DesktopMediaSessionCallbacks _noopCallbacks() {
  return DesktopMediaSessionCallbacks(
    play: () async {},
    pause: () async {},
    togglePlayPause: () async {},
    next: () async {},
    previous: () async {},
    stop: () async {},
    taskRemoved: () async {},
    seek: (_) async {},
    seekBy: (_) async {},
    setShuffleEnabled: (_) async {},
    setRepeatMode: (_) async {},
    playQueueIndex: (_) async {},
  );
}

class _FakeReassertableSession
    implements DesktopMediaSession, ReassertableDesktopMediaSession {
  _FakeReassertableSession({this.failFirstInitCalls = 0});

  final int failFirstInitCalls;
  int initCalls = 0;
  final List<DesktopMediaSessionState> updates = <DesktopMediaSessionState>[];
  final List<bool> reassertCalls = <bool>[];
  bool disposed = false;

  @override
  Future<void> initialize(DesktopMediaSessionCallbacks callbacks) async {
    initCalls++;
    if (initCalls <= failFirstInitCalls) {
      throw StateError('Transient AudioService bind failure');
    }
  }

  @override
  Future<void> update(DesktopMediaSessionState state) async {
    updates.add(state);
  }

  @override
  Future<void> reassert({bool force = false}) async {
    reassertCalls.add(force);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

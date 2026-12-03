import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/firebase/firebase_playback_sync_service.dart';

void main() {
  group('Inutix Connect — autoridad local y toma de control', () {
    PlaybackSyncSession sessionFromPc({
      required bool isPlaying,
      required DateTime updatedAt,
    }) {
      return PlaybackSyncSession(
        activeDeviceId: 'pc_huawei',
        activeDeviceName: 'Huawei MateBook',
        activeDevicePlatform: 'linux',
        trackId: 'vid_123',
        title: 'Canción',
        artist: 'Artista',
        positionMs: 42000,
        durationMs: 210000,
        isPlaying: isPlaying,
        updatedAt: updatedAt,
      );
    }

    test('ignora sesión de la PC durante la ventana de toma de control local', () {
      final takeoverAt = DateTime(2026, 12, 3, 14, 20, 0);
      final guardUntil = takeoverAt.add(const Duration(seconds: 12));
      final now = takeoverAt.add(const Duration(seconds: 2));

      // PC pausada o todavía reportando un tick viejo tras pulsar "Este teléfono"
      expect(
        InutilPlaybackSyncService.shouldIgnoreRemoteSessionForLocalAuthority(
          incoming: sessionFromPc(isPlaying: false, updatedAt: now),
          myDeviceId: 'phone_xiaomi',
          isCurrentDeviceActive: true,
          localIsPlaying: true,
          now: now,
          localTakeoverAt: takeoverAt,
          localTakeoverGuardUntil: guardUntil,
        ),
        isTrue,
      );
      expect(
        InutilPlaybackSyncService.shouldIgnoreRemoteSessionForLocalAuthority(
          incoming: sessionFromPc(
            isPlaying: true,
            updatedAt: takeoverAt.add(const Duration(seconds: 1)),
          ),
          myDeviceId: 'phone_xiaomi',
          isCurrentDeviceActive: true,
          localIsPlaying: true,
          now: now,
          localTakeoverAt: takeoverAt,
          localTakeoverGuardUntil: guardUntil,
        ),
        isTrue,
      );
    });

    test('una PC en pausa jamás secuestra un teléfono reproduciendo activamente', () {
      final old = DateTime(2026, 12, 3, 14, 0, 0);
      final now = DateTime(2026, 12, 3, 14, 25, 0);

      expect(
        InutilPlaybackSyncService.shouldIgnoreRemoteSessionForLocalAuthority(
          incoming: sessionFromPc(isPlaying: false, updatedAt: now),
          myDeviceId: 'phone_xiaomi',
          isCurrentDeviceActive: true,
          localIsPlaying: true,
          now: now,
          localTakeoverAt: old,
          localTakeoverGuardUntil: old,
        ),
        isTrue,
      );
    });

    test('si el usuario realmente da Play en la PC después, sí se cede el control', () {
      final takeoverAt = DateTime(2026, 12, 3, 14, 20, 0);
      final guardUntil = takeoverAt.add(const Duration(seconds: 12));
      final later = takeoverAt.add(const Duration(seconds: 5));

      expect(
        InutilPlaybackSyncService.shouldIgnoreRemoteSessionForLocalAuthority(
          incoming: sessionFromPc(isPlaying: true, updatedAt: later),
          myDeviceId: 'phone_xiaomi',
          isCurrentDeviceActive: true,
          localIsPlaying: true,
          now: later,
          localTakeoverAt: takeoverAt,
          localTakeoverGuardUntil: guardUntil,
        ),
        isFalse,
      );
    });
  });
}

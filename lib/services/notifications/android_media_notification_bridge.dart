import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/app_platform.dart';

typedef AndroidMediaNotificationCallback = void Function();

/// Bridges Android's native notification permission and active media
/// notification health checks in `MainActivity.kt` with Dart's media session.
///
/// Why this exists:
/// * On Android 13+ (API 33+), `POST_NOTIFICATIONS` must be granted while the
///   activity is resumed/focused — requesting it inside `onCreate()` right
///   after `LauncherActivity`'s `Theme.NoDisplay` trampoline gets dropped on
///   several OEM skins (Xiaomi HyperOS/MIUI, HONOR MagicOS, Samsung, Motorola).
/// * If playback began before `POST_NOTIFICATIONS` was granted (or an earlier
///   `startForeground()` was suppressed/failed), `audio_service` keeps
///   `this.playing == true` and never calls `enterPlayingState()` again.
/// * `MainActivity.onUserLeaveHint()` checks `NotificationManager.activeNotifications`
///   for notification ID `1124` while the app is still foreground-eligible and
///   signals Dart to reassert the media notification before backgrounding.
class AndroidMediaNotificationBridge {
  AndroidMediaNotificationBridge({
    MethodChannel? channel,
    this.isAndroidOverride,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'inutil_music/media_notification';

  static final AndroidMediaNotificationBridge instance =
      AndroidMediaNotificationBridge();

  final MethodChannel _channel;
  @visibleForTesting
  final bool? isAndroidOverride;
  final Set<AndroidMediaNotificationCallback> _onNotificationsEnabledListeners =
      <AndroidMediaNotificationCallback>{};
  final Set<AndroidMediaNotificationCallback> _onEnsureNotificationListeners =
      <AndroidMediaNotificationCallback>{};

  bool _handlerInstalled = false;

  bool get _isAndroid => isAndroidOverride ?? AppPlatform.isAndroid;

  void _ensureMethodCallHandler() {
    if (_handlerInstalled || !_isAndroid) {
      return;
    }
    _handlerInstalled = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      switch (call.method) {
        case 'onNotificationsEnabled':
          for (final listener in List<AndroidMediaNotificationCallback>.of(
            _onNotificationsEnabledListeners,
          )) {
            try {
              listener();
            } catch (error, stackTrace) {
              debugPrint(
                'AndroidMediaNotificationBridge enabled listener failed: '
                '$error\n$stackTrace',
              );
            }
          }
          return null;
        case 'ensureMediaNotification':
          for (final listener in List<AndroidMediaNotificationCallback>.of(
            _onEnsureNotificationListeners,
          )) {
            try {
              listener();
            } catch (error, stackTrace) {
              debugPrint(
                'AndroidMediaNotificationBridge ensure listener failed: '
                '$error\n$stackTrace',
              );
            }
          }
          return null;
        default:
          return null;
      }
    });
  }

  /// Registers listeners for native notification lifecycle events and returns
  /// a disposer to unregister them.
  VoidCallback registerListeners({
    AndroidMediaNotificationCallback? onNotificationsEnabled,
    AndroidMediaNotificationCallback? onEnsureMediaNotification,
  }) {
    if (_isAndroid) {
      _ensureMethodCallHandler();
    }
    if (onNotificationsEnabled != null) {
      _onNotificationsEnabledListeners.add(onNotificationsEnabled);
    }
    if (onEnsureMediaNotification != null) {
      _onEnsureNotificationListeners.add(onEnsureMediaNotification);
    }
    return () {
      if (onNotificationsEnabled != null) {
        _onNotificationsEnabledListeners.remove(onNotificationsEnabled);
      }
      if (onEnsureMediaNotification != null) {
        _onEnsureNotificationListeners.remove(onEnsureMediaNotification);
      }
    };
  }

  /// Returns whether notifications (including `POST_NOTIFICATIONS` on
  /// Android 13+) are currently enabled for the app.
  Future<bool> hasPermission() async {
    if (!_isAndroid) {
      return true;
    }
    try {
      final result = await _channel.invokeMethod<bool>('hasPermission');
      return result ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Returns whether `AudioService`'s media notification (`id == 1124`) is
  /// currently posted in Android's `NotificationManager.activeNotifications`.
  Future<bool> isMediaNotificationActive() async {
    if (!_isAndroid) {
      return true;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'isMediaNotificationActive',
      );
      return result ?? false;
    } catch (_) {
      return true;
    }
  }

  /// Requests `POST_NOTIFICATIONS` on Android 13+ if it has not been prompted
  /// yet, without competing with other native permission dialogs.
  Future<bool> requestPermissionIfNeeded({bool onPlayback = false}) async {
    if (!_isAndroid) {
      return true;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'requestPermissionIfNeeded',
        onPlayback,
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens Android's app/channel notification settings directly so the user
  /// can re-enable the playback notification if the OS or OEM disabled it.
  Future<bool> openNotificationSettings() async {
    if (!_isAndroid) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'openNotificationSettings',
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Returns a compact diagnostic map of Android's notification & audio
  /// service state for Settings UI and troubleshooting.
  Future<Map<String, bool>> getDiagnosticStatus() async {
    if (!_isAndroid) {
      return const <String, bool>{};
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getDiagnosticStatus',
      );
      if (raw == null) {
        return const <String, bool>{};
      }
      return <String, bool>{
        for (final entry in raw.entries)
          if (entry.key is String && entry.value is bool)
            entry.key! as String: entry.value! as bool,
      };
    } catch (_) {
      return const <String, bool>{};
    }
  }
}

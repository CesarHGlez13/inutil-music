import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/platform/app_platform.dart';

/// Bridges Android hardware volume buttons (`KEYCODE_VOLUME_UP` /
/// `KEYCODE_VOLUME_DOWN`) to Dart while Inutix Connect is controlling a remote
/// speaker (e.g., PC/Laptop), matching Spotify Connect's physical volume UX.
class RemoteVolumeChannel {
  RemoteVolumeChannel._();

  static const MethodChannel _channel = MethodChannel(
    'com.inutilmusic.app/remote_volume',
  );

  static bool _handlerRegistered = false;
  static bool _lastActiveSent = false;
  static void Function(double delta)? _stepHandler;

  static bool get _isSupported =>
      !AppPlatform.isFlutterTest &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  static void setVolumeStepHandler(void Function(double delta)? handler) {
    _stepHandler = handler;
    if (!_isSupported || _handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'volumeKeyStep') {
        final args = call.arguments;
        double? delta;
        if (args is Map && args['delta'] is num) {
          delta = (args['delta'] as num).toDouble();
        } else if (args is num) {
          delta = args.toDouble();
        }
        if (delta != null && delta != 0) {
          _stepHandler?.call(delta);
        }
      }
    });
  }

  static void setRemoteControlActive(bool active) {
    if (!_isSupported || active == _lastActiveSent) return;
    _lastActiveSent = active;
    unawaited(
      _channel
          .invokeMethod<void>('setRemoteControlActive', active)
          .catchError((Object _) {}),
    );
  }
}

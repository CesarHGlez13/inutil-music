import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/firebase/firebase_sync_providers.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../services/storage/profile_avatar_service.dart';

/// Immutable representation of the user's chosen profile avatar.
class UserProfileAvatarState {
  const UserProfileAvatarState({
    this.preset,
    this.customFileName,
    this.customFilePath,
  });

  final DefaultProfileAvatar? preset;
  final String? customFileName;
  final String? customFilePath;

  bool get hasCustomPhoto =>
      customFilePath != null && customFilePath!.isNotEmpty;
  bool get hasPreset => preset != null;
  bool get hasAvatar => hasCustomPhoto || hasPreset;

  static const empty = UserProfileAvatarState();
}

final profileAvatarServiceProvider = Provider<ProfileAvatarService>(
  (ref) => ProfileAvatarService(),
);

final profileAvatarControllerProvider =
    AsyncNotifierProvider<ProfileAvatarController, UserProfileAvatarState>(
      ProfileAvatarController.new,
    );

class ProfileAvatarController extends AsyncNotifier<UserProfileAvatarState> {
  @override
  Future<UserProfileAvatarState> build() async {
    final prefs = await SharedPreferences.getInstance();
    final service = ref.read(profileAvatarServiceProvider);

    var preset = DefaultProfileAvatar.fromId(
      prefs.getString(profileAvatarPresetIdKey),
    );
    var fileName = prefs.getString(profileAvatarFileNameKey);
    var filePath = await service.resolve(fileName);
    if (fileName != null && filePath == null) {
      await prefs.remove(profileAvatarFileNameKey);
      fileName = null;
    }

    // Recover Android photo-picker result if the OS reclaimed the Activity
    // while the user was selecting their profile picture.
    if (!AppPlatform.isFlutterTest && Platform.isAndroid) {
      final pending = prefs.getBool(profileAvatarPhotoPendingKey) ?? false;
      if (pending) {
        await prefs.remove(profileAvatarPhotoPendingKey);
        try {
          final lost = await ImagePicker().retrieveLostData();
          final files = lost.files;
          if (files != null && files.isNotEmpty) {
            final savedName = await service.saveFile(File(files.first.path));
            if (await prefs.setString(profileAvatarFileNameKey, savedName)) {
              final oldName = fileName;
              await prefs.remove(profileAvatarPresetIdKey);
              await _stampUpdatedAt(prefs);
              preset = null;
              fileName = savedName;
              filePath = await service.resolve(savedName);
              await _safeDelete(service, oldName);
              _scheduleCloudAvatarSync();
            } else {
              await _safeDelete(service, savedName);
            }
          }
        } catch (error) {
          debugPrint('Could not recover pending profile avatar: $error');
        }
      }
    }

    return UserProfileAvatarState(
      preset: filePath != null ? null : preset,
      customFileName: fileName,
      customFilePath: filePath,
    );
  }

  Future<void> selectPreset(DefaultProfileAvatar preset) async {
    final prefs = await SharedPreferences.getInstance();
    final service = ref.read(profileAvatarServiceProvider);
    final oldFileName = state.value?.customFileName;

    await prefs.setString(profileAvatarPresetIdKey, preset.id);
    await prefs.remove(profileAvatarFileNameKey);
    await _stampUpdatedAt(prefs);
    state = AsyncData(UserProfileAvatarState(preset: preset));

    await _safeDelete(service, oldFileName);
    _scheduleCloudAvatarSync();
  }

  Future<void> setCustomPhotoFile(File file) async {
    final prefs = await SharedPreferences.getInstance();
    final service = ref.read(profileAvatarServiceProvider);
    final oldFileName = state.value?.customFileName;

    final savedName = await service.saveFile(file);
    final resolvedPath = await service.resolve(savedName);
    if (resolvedPath == null) {
      throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
    }

    await prefs.setString(profileAvatarFileNameKey, savedName);
    await prefs.remove(profileAvatarPresetIdKey);
    await _stampUpdatedAt(prefs);
    state = AsyncData(
      UserProfileAvatarState(
        customFileName: savedName,
        customFilePath: resolvedPath,
      ),
    );
    await _safeDelete(service, oldFileName);
    _scheduleCloudAvatarSync();
  }

  Future<void> setCustomPhotoStream(Stream<Uint8List> stream) async {
    final prefs = await SharedPreferences.getInstance();
    final service = ref.read(profileAvatarServiceProvider);
    final oldFileName = state.value?.customFileName;

    final savedName = await service.saveStream(stream);
    final resolvedPath = await service.resolve(savedName);
    if (resolvedPath == null) {
      throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
    }

    await prefs.setString(profileAvatarFileNameKey, savedName);
    await prefs.remove(profileAvatarPresetIdKey);
    await _stampUpdatedAt(prefs);
    state = AsyncData(
      UserProfileAvatarState(
        customFileName: savedName,
        customFilePath: resolvedPath,
      ),
    );
    await _safeDelete(service, oldFileName);
    _scheduleCloudAvatarSync();
  }

  Future<void> setCustomPhotoBytes(Uint8List bytes) async {
    final prefs = await SharedPreferences.getInstance();
    final service = ref.read(profileAvatarServiceProvider);
    final oldFileName = state.value?.customFileName;

    final savedName = await service.saveBytes(bytes);
    final resolvedPath = await service.resolve(savedName);
    if (resolvedPath == null) {
      throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
    }

    await prefs.setString(profileAvatarFileNameKey, savedName);
    await prefs.remove(profileAvatarPresetIdKey);
    await _stampUpdatedAt(prefs);
    state = AsyncData(
      UserProfileAvatarState(
        customFileName: savedName,
        customFilePath: resolvedPath,
      ),
    );
    await _safeDelete(service, oldFileName);
    _scheduleCloudAvatarSync();
  }

  Future<void> clearAvatar() async {
    final prefs = await SharedPreferences.getInstance();
    final service = ref.read(profileAvatarServiceProvider);
    final oldFileName = state.value?.customFileName;

    await prefs.remove(profileAvatarPresetIdKey);
    await prefs.remove(profileAvatarFileNameKey);
    await _stampUpdatedAt(prefs);
    state = const AsyncData(UserProfileAvatarState.empty);
    await _safeDelete(service, oldFileName);
    _scheduleCloudAvatarSync();
  }

  Future<void> _stampUpdatedAt(SharedPreferences prefs) async {
    await prefs.setString(
      profileAvatarUpdatedAtKey,
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  void _scheduleCloudAvatarSync() {
    if (AppPlatform.isFlutterTest) return;
    try {
      final backup = ref.read(inutilCloudBackupProvider);
      unawaited(backup.pushProfileAvatarNow());
    } catch (error) {
      debugPrint('Profile avatar cloud backup deferred: $error');
    }
  }

  Future<void> _safeDelete(
    ProfileAvatarService service,
    String? fileName,
  ) async {
    if (fileName == null) return;
    try {
      await service.delete(fileName);
    } catch (error) {
      debugPrint('Could not delete previous profile avatar: $error');
    }
  }
}

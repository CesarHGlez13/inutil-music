import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:inutil_music/core/firebase/inutil_cloud_backup_service.dart';
import 'package:inutil_music/services/storage/local_database_service.dart';
import 'package:inutil_music/services/storage/profile_avatar_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List _createSampleJpeg({int width = 400, int height = 300}) {
  final picture = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      picture.setPixelRgba(x, y, (x * 255) ~/ width, (y * 255) ~/ height, 180, 255);
    }
  }
  return Uint8List.fromList(img.encodeJpg(picture, quality: 92));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory mockSupportDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    mockSupportDir = await Directory.systemTemp.createTemp('avatar_cloud_sup_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => mockSupportDir.path,
        );
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await mockSupportDir.exists()) {
      await mockSupportDir.delete(recursive: true);
    }
  });

  test(
    'Custom profile photo backs up to cloud and restores cleanly on a fresh device',
    () async {
      final tempDirA = await Directory.systemTemp.createTemp('avatar_dev_a_');
      final tempDirB = await Directory.systemTemp.createTemp('avatar_dev_b_');
      final dbDir = await Directory.systemTemp.createTemp('avatar_db_');
      addTearDown(() async {
        await tempDirA.delete(recursive: true);
        await tempDirB.delete(recursive: true);
        await dbDir.delete(recursive: true);
      });

      final cloudDocs = <String, Map<String, dynamic>>{};
      final hooks = InutilCloudBackupHooks(
        currentUid: () => 'uid_test_123',
        canSync: () => true,
        ensureFreshSession: () async => true,
        getDocument: (path) async => cloudDocs[path],
        setDocument: (path, data) async {
          cloudDocs[path] = Map<String, dynamic>.from(data);
          return true;
        },
        deleteDocument: (path) async {
          cloudDocs.remove(path);
          return true;
        },
        onPersistWrapped: () async {},
        onPullWrapped: () async {},
      );

      await databaseFactory.setDatabasesPath(dbDir.path);
      final db = LocalDatabaseService();
      addTearDown(db.close);

      // Device A: user picks a custom gallery photo.
      SharedPreferences.setMockInitialValues({});
      final avatarServiceA = ProfileAvatarService(
        supportDirectoryProvider: () async => tempDirA,
      );
      final savedFileName = await avatarServiceA.saveBytes(_createSampleJpeg());
      final prefsA = await SharedPreferences.getInstance();
      await prefsA.setString(profileAvatarFileNameKey, savedFileName);
      await prefsA.setString(
        profileAvatarUpdatedAtKey,
        '2026-12-13T10:00:00.000Z',
      );

      final backupA = InutilCloudBackupService(
        database: db,
        hooks: hooks,
        avatarService: avatarServiceA,
      );
      final pushed = await backupA.pushProfileAvatarNow();
      expect(pushed, isTrue);

      final cloudDoc = cloudDocs['users/uid_test_123/data/backup_profile_avatar'];
      expect(cloudDoc, isNotNull);
      expect(cloudDoc!['kind'], 'custom');
      final b64 = cloudDoc['imageBase64'] as String;
      expect(b64, isNotEmpty);
      expect(base64Decode(b64).length, lessThanOrEqualTo(ProfileAvatarService.maxCloudBackupBytes));

      // Device B (fresh install): empty prefs + empty avatar folder -> pull restores photo!
      SharedPreferences.setMockInitialValues({});
      final avatarServiceB = ProfileAvatarService(
        supportDirectoryProvider: () async => tempDirB,
      );
      final backupB = InutilCloudBackupService(
        database: db,
        hooks: hooks,
        avatarService: avatarServiceB,
      );

      await backupB.pullAndRestoreIfEmpty();
      expect(backupB.lastRestoreHadChanges, isTrue);

      final prefsB = await SharedPreferences.getInstance();
      final restoredFileName = prefsB.getString(profileAvatarFileNameKey);
      expect(restoredFileName, isNotNull);
      final restoredPath = await avatarServiceB.resolve(restoredFileName);
      expect(restoredPath, isNotNull);
      expect(await File(restoredPath!).exists(), isTrue);
      expect(
        prefsB.getString(profileAvatarUpdatedAtKey),
        '2026-12-13T10:00:00.000Z',
      );
    },
  );

  test(
    'Preset avatar syncs to cloud and respects newer timestamp conflict resolution',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('avatar_preset_');
      final dbDir = await Directory.systemTemp.createTemp('avatar_preset_db_');
      addTearDown(() async {
        await tempDir.delete(recursive: true);
        await dbDir.delete(recursive: true);
      });

      final cloudDocs = <String, Map<String, dynamic>>{};
      final hooks = InutilCloudBackupHooks(
        currentUid: () => 'uid_preset_456',
        canSync: () => true,
        ensureFreshSession: () async => true,
        getDocument: (path) async => cloudDocs[path],
        setDocument: (path, data) async {
          cloudDocs[path] = Map<String, dynamic>.from(data);
          return true;
        },
        deleteDocument: (path) async {
          cloudDocs.remove(path);
          return true;
        },
        onPersistWrapped: () async {},
        onPullWrapped: () async {},
      );

      await databaseFactory.setDatabasesPath(dbDir.path);
      final db = LocalDatabaseService();
      addTearDown(db.close);
      final avatarService = ProfileAvatarService(
        supportDirectoryProvider: () async => tempDir,
      );

      // Cloud has an older preset, local has a newer preset -> pull must NOT overwrite local.
      cloudDocs['users/uid_preset_456/data/backup_profile_avatar'] = {
        'kind': 'preset',
        'presetId': DefaultProfileAvatar.vinylAstronaut.id,
        'updatedAt': '2026-12-12T08:00:00.000Z',
      };
      SharedPreferences.setMockInitialValues({
        profileAvatarPresetIdKey: DefaultProfileAvatar.neonFoxDj.id,
        profileAvatarUpdatedAtKey: '2026-12-13T09:00:00.000Z',
      });

      final backup = InutilCloudBackupService(
        database: db,
        hooks: hooks,
        avatarService: avatarService,
      );
      await backup.pullAndRestoreIfEmpty();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(profileAvatarPresetIdKey),
        DefaultProfileAvatar.neonFoxDj.id,
      );

      // Cloud gets updated to a newer preset -> pull MUST update local.
      cloudDocs['users/uid_preset_456/data/backup_profile_avatar'] = {
        'kind': 'preset',
        'presetId': DefaultProfileAvatar.auroraHeadphones.id,
        'updatedAt': '2026-12-13T12:00:00.000Z',
      };
      await backup.pullAndRestoreIfEmpty();
      expect(
        prefs.getString(profileAvatarPresetIdKey),
        DefaultProfileAvatar.auroraHeadphones.id,
      );

      // Empty device must not clobber cloud avatar before restore.
      SharedPreferences.setMockInitialValues({});
      final pushedEmpty = await backup.pushProfileAvatarNow();
      expect(pushedEmpty, isFalse);
      expect(
        cloudDocs['users/uid_preset_456/data/backup_profile_avatar']!['presetId'],
        DefaultProfileAvatar.auroraHeadphones.id,
      );
    },
  );
}

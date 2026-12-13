import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// SharedPreferences flag set right before launching Android's system image
/// picker for profile avatars so [SettingsController] never misattributes
/// recovered `ImagePicker.retrieveLostData()` results to the app wallpaper.
const String profileAvatarPhotoPendingKey = 'settings.profileAvatarPhotoPending';
const String profileAvatarPresetIdKey = 'settings.profileAvatarPresetId';
const String profileAvatarFileNameKey = 'settings.profileAvatarFileName';
const String profileAvatarUpdatedAtKey = 'settings.profileAvatarUpdatedAt';

/// Curated high-resolution default creative avatars bundled with Inutix Music.
enum DefaultProfileAvatar {
  vinylAstronaut(
    id: 'vinyl_astronaut',
    labelEs: 'Astronauta',
    labelEn: 'Astronaut',
    assetPath: 'assets/avatars/vinyl_astronaut.jpg',
  ),
  neonFoxDj(
    id: 'neon_fox_dj',
    labelEs: 'Zorro Neón',
    labelEn: 'Neon Fox',
    assetPath: 'assets/avatars/neon_fox_dj.jpg',
  ),
  cyberCatLofi(
    id: 'cyber_cat_lofi',
    labelEs: 'Gato Lo-Fi',
    labelEn: 'Lo-Fi Cat',
    assetPath: 'assets/avatars/cyber_cat_lofi.jpg',
  ),
  crystalOwl(
    id: 'crystal_owl',
    labelEs: 'Búho Cristal',
    labelEn: 'Crystal Owl',
    assetPath: 'assets/avatars/crystal_owl.jpg',
  ),
  liquidChromeOrb(
    id: 'liquid_chrome_orb',
    labelEs: 'Esfera Hi-Fi',
    labelEn: 'Liquid Orb',
    assetPath: 'assets/avatars/liquid_chrome_orb.jpg',
  ),
  retroCassetteBot(
    id: 'retro_cassette_bot',
    labelEs: 'Bot Retro',
    labelEn: 'Retro Bot',
    assetPath: 'assets/avatars/retro_cassette_bot.jpg',
  ),
  synthwaveWolf(
    id: 'synthwave_wolf',
    labelEs: 'Lobo Synth',
    labelEn: 'Synth Wolf',
    assetPath: 'assets/avatars/synthwave_wolf.jpg',
  ),
  auroraHeadphones(
    id: 'aurora_headphones',
    labelEs: 'Aurora',
    labelEn: 'Aurora',
    assetPath: 'assets/avatars/aurora_headphones.jpg',
  );

  const DefaultProfileAvatar({
    required this.id,
    required this.labelEs,
    required this.labelEn,
    required this.assetPath,
  });

  final String id;
  final String labelEs;
  final String labelEn;
  final String assetPath;

  static DefaultProfileAvatar? fromId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final preset in values) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}

enum ProfileAvatarError { tooLarge, tooManyPixels, invalidImage }

class ProfileAvatarException implements Exception {
  const ProfileAvatarException(this.error);

  final ProfileAvatarError error;

  @override
  String toString() => 'ProfileAvatarException($error)';
}

/// Copies and center-crops a user's selected profile photo into private app
/// storage as a crisp 512x512 JPEG with EXIF metadata stripped.
///
/// Only the returned relative *file name* is persisted so container relocations
/// never break the avatar.
class ProfileAvatarService {
  ProfileAvatarService({
    Future<Directory> Function()? supportDirectoryProvider,
    this.maxSourceBytes = 25 * 1024 * 1024,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const int avatarSizePixels = 512;
  static const int cloudBackupSizePixels = 320;
  static const int maxSourcePixels = 36 * 1024 * 1024;
  static const int jpegQuality = 90;
  static const int cloudBackupJpegQuality = 82;
  static const int maxCloudBackupBytes = 180 * 1024;

  final Future<Directory> Function() _supportDirectoryProvider;
  final int maxSourceBytes;
  static final RegExp _validFileName = RegExp(
    r'^avatar_[0-9]+_[0-9]+\.jpg$',
  );

  Future<String> saveFile(File file) async {
    if (await file.length() > maxSourceBytes) {
      throw const ProfileAvatarException(ProfileAvatarError.tooLarge);
    }
    return saveStream(file.openRead().map(Uint8List.fromList));
  }

  Future<String> saveBytes(Uint8List bytes) async {
    if (bytes.length > maxSourceBytes) {
      throw const ProfileAvatarException(ProfileAvatarError.tooLarge);
    }
    return _persistOptimized(bytes);
  }

  Future<String> saveStream(Stream<Uint8List> source) async {
    final input = BytesBuilder(copy: false);
    var length = 0;
    await for (final chunk in source) {
      length += chunk.length;
      if (length > maxSourceBytes) {
        throw const ProfileAvatarException(ProfileAvatarError.tooLarge);
      }
      input.add(chunk);
    }
    return _persistOptimized(input.takeBytes());
  }

  Future<String> _persistOptimized(Uint8List rawBytes) async {
    final optimized = await compute(_optimizeAvatarPhoto, rawBytes);
    final directory = await _avatarDirectory();
    await directory.create(recursive: true);
    final fileName =
        'avatar_${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(1 << 32)}.jpg';
    final temporary = File(path.join(directory.path, '$fileName.tmp'));
    final destination = File(path.join(directory.path, fileName));
    try {
      await temporary.writeAsBytes(optimized, flush: true);
      await temporary.rename(destination.path);
      return fileName;
    } finally {
      if (await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  Future<String?> resolve(String? fileName) async {
    if (fileName == null || !_validFileName.hasMatch(fileName)) return null;
    final directory = await _avatarDirectory();
    final file = File(path.join(directory.path, fileName));
    return await file.exists() ? file.path : null;
  }

  /// Reads the stored avatar photo and encodes a compact 320x320 JPEG (~15–35 KB)
  /// suitable for cloud account backup without EXIF metadata.
  Future<Uint8List?> readCloudBackupBytes(String? fileName) async {
    final resolvedPath = await resolve(fileName);
    if (resolvedPath == null) return null;
    final file = File(resolvedPath);
    if (!await file.exists()) return null;
    try {
      final raw = await file.readAsBytes();
      if (raw.isEmpty) return null;
      final compact = await compute(_encodeAvatarForCloudBackup, raw);
      if (compact.isEmpty || compact.length > maxCloudBackupBytes) {
        return null;
      }
      return compact;
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String? fileName) async {
    if (fileName == null || !_validFileName.hasMatch(fileName)) return;
    final directory = await _avatarDirectory();
    final file = File(path.join(directory.path, fileName));
    if (await file.exists()) await file.delete();
  }

  Future<Directory> _avatarDirectory() async {
    final support = await _supportDirectoryProvider();
    return Directory(path.join(support.path, 'profile_avatars'));
  }
}

Uint8List _optimizeAvatarPhoto(Uint8List bytes) {
  if (bytes.isEmpty) {
    throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
  }
  try {
    final decoder = image.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (decoder == null ||
        info == null ||
        info.width <= 0 ||
        info.height <= 0) {
      throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
    }
    if (info.width * info.height > ProfileAvatarService.maxSourcePixels) {
      throw const ProfileAvatarException(ProfileAvatarError.tooManyPixels);
    }
    final decoded = decoder.decode(bytes, frame: 0);
    if (decoded == null) {
      throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
    }
    var normalized = decoded.exif.imageIfd.hasOrientation
        ? image.bakeOrientation(decoded)
        : decoded;
    // Center-crop to square and resize cleanly to 512x512 for crisp retina avatars
    final targetEdge = min(
      ProfileAvatarService.avatarSizePixels,
      min(normalized.width, normalized.height),
    );
    normalized = image.copyResizeCropSquare(
      normalized,
      size: max(targetEdge, 256),
      interpolation: image.Interpolation.cubic,
    );
    // Strip all EXIF/GPS metadata before persisting
    normalized.exif = image.ExifData();
    return Uint8List.fromList(
      image.encodeJpg(normalized, quality: ProfileAvatarService.jpegQuality),
    );
  } on ProfileAvatarException {
    rethrow;
  } catch (_) {
    throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
  }
}

Uint8List _encodeAvatarForCloudBackup(Uint8List bytes) {
  final decoded = image.decodeImage(bytes);
  if (decoded == null) {
    throw const ProfileAvatarException(ProfileAvatarError.invalidImage);
  }
  final target = min(
    ProfileAvatarService.cloudBackupSizePixels,
    min(decoded.width, decoded.height),
  );
  final resized = image.copyResizeCropSquare(
    decoded,
    size: max(target, 128),
    interpolation: image.Interpolation.cubic,
  );
  resized.exif = image.ExifData();
  var quality = ProfileAvatarService.cloudBackupJpegQuality;
  var encoded = Uint8List.fromList(image.encodeJpg(resized, quality: quality));
  while (encoded.length > ProfileAvatarService.maxCloudBackupBytes &&
      quality > 55) {
    quality -= 10;
    encoded = Uint8List.fromList(image.encodeJpg(resized, quality: quality));
  }
  return encoded;
}

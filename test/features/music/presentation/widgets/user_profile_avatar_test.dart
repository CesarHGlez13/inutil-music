import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:inutil_music/features/music/presentation/providers/profile_avatar_provider.dart';
import 'package:inutil_music/features/music/presentation/widgets/user_profile_avatar.dart';
import 'package:inutil_music/services/storage/profile_avatar_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('All 8 creative DefaultProfileAvatar presets round-trip and exist on disk', () {
    expect(DefaultProfileAvatar.values.length, 8);
    for (final preset in DefaultProfileAvatar.values) {
      expect(DefaultProfileAvatar.fromId(preset.id), preset);
      final file = File(preset.assetPath);
      expect(file.existsSync(), isTrue, reason: 'Missing ${preset.assetPath}');
      expect(file.lengthSync(), greaterThan(10 * 1024));
    }
    expect(DefaultProfileAvatar.fromId('non_existent'), isNull);
  });

  test('ProfileAvatarService crops, resizes, persists, resolves, and deletes custom photos', () async {
    final tempDir = await Directory.systemTemp.createTemp('inutix_avatar_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final service = ProfileAvatarService(
      supportDirectoryProvider: () async => tempDir,
    );

    // Create a rectangular 800x500 PNG in memory
    final sample = img.Image(width: 800, height: 500);
    img.fill(sample, color: img.ColorRgb8(40, 120, 220));
    final pngBytes = Uint8List.fromList(img.encodePng(sample));

    final fileName = await service.saveBytes(pngBytes);
    expect(fileName, startsWith('avatar_'));
    expect(fileName, endsWith('.jpg'));

    final resolved = await service.resolve(fileName);
    expect(resolved, isNotNull);
    final savedBytes = await File(resolved!).readAsBytes();
    final decoded = img.decodeJpg(savedBytes);
    expect(decoded, isNotNull);
    expect(decoded!.width, decoded.height); // strictly center-cropped square
    expect(decoded.width, 500); // clamped <= 512 without upscaling

    await service.delete(fileName);
    expect(await service.resolve(fileName), isNull);

    // Reject corrupt bytes cleanly
    await expectLater(
      service.saveBytes(Uint8List.fromList([1, 2, 3, 4])),
      throwsA(isA<ProfileAvatarException>()),
    );
  });

  testWidgets('ProfileAvatarPickerSheet selects a preset and persists it cleanly', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: ProfileAvatarPickerSheet(initial: 'H'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('profile-avatar-pick-gallery')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-avatar-presets-grid')), findsOneWidget);

    final foxOption = find.byKey(const ValueKey('profile-avatar-option-neon_fox_dj'));
    expect(foxOption, findsOneWidget);
    await tester.tap(foxOption);
    await tester.pumpAndSettle();

    final state = container.read(profileAvatarControllerProvider).value;
    expect(state?.preset, DefaultProfileAvatar.neonFoxDj);
    expect(state?.hasCustomPhoto, isFalse);
    expect(find.byKey(const ValueKey('profile-avatar-reset-initial')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('profile-avatar-reset-initial')));
    await tester.pumpAndSettle();
    expect(container.read(profileAvatarControllerProvider).value?.hasAvatar, isFalse);
  });
}

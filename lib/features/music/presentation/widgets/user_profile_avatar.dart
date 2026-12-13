import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../services/storage/profile_avatar_service.dart';
import '../providers/music_providers.dart';
import '../providers/profile_avatar_provider.dart';

/// Circular user profile avatar that automatically renders the user's chosen
/// gallery/camera photo, one of the 8 curated high-resolution creative
/// avatars, or a refined monogram fallback with the user's initial.
class UserProfileAvatar extends ConsumerWidget {
  const UserProfileAvatar({
    super.key,
    required this.size,
    required this.initial,
    this.accentColor,
    this.showEditBadge = false,
    this.onTap,
  });

  final double size;
  final String initial;
  final Color? accentColor;
  final bool showEditBadge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visual = appVisualThemeFor(context);
    final accent = accentColor ?? visual.primaryAccent;
    final avatarState =
        ref.watch(profileAvatarControllerProvider).value ??
        UserProfileAvatarState.empty;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    final decodePx = (size * dpr).round().clamp(64, 512);

    Widget inner;
    if (avatarState.hasCustomPhoto) {
      inner = Image.file(
        File(avatarState.customFilePath!),
        key: ValueKey('profile-avatar-file-${avatarState.customFileName}'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodePx,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _monogramFallback(visual, accent),
      );
    } else if (avatarState.hasPreset) {
      final preset = avatarState.preset!;
      inner = Image.asset(
        preset.assetPath,
        key: ValueKey('profile-avatar-preset-${preset.id}'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodePx,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _monogramFallback(visual, accent),
      );
    } else {
      inner = _monogramFallback(visual, accent);
    }

    final badgeSize = (size * 0.34).clamp(18.0, 26.0);

    Widget avatar = SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: accent.withValues(alpha: avatarState.hasAvatar ? 0.52 : 0.42),
                width: size >= 52 ? 1.5 : 1.0,
              ),
              boxShadow: size >= 52
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            child: ClipOval(child: inner),
          ),
          if (showEditBadge)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: visual.isNeutral ? Colors.white : accent,
                  border: Border.all(
                    color: visual.surfaceDark,
                    width: 2.0,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.camera_alt_rounded,
                  size: badgeSize * 0.56,
                  color: visual.isNeutral || accent.computeLuminance() > 0.42
                      ? const Color(0xFF0A0A0C)
                      : Colors.white,
                ),
              ),
            ),
        ],
      ),
    );

    if (onTap != null) {
      avatar = Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: avatar,
        ),
      );
    }
    return avatar;
  }

  Widget _monogramFallback(AppVisualTheme visual, Color accent) {
    final letter = initial.trim().isNotEmpty
        ? initial.trim()[0].toUpperCase()
        : 'I';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              accent.withValues(alpha: 0.24),
              visual.avatarFill,
            ),
            visual.avatarFill,
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: (size * 0.43).clamp(13.0, 34.0),
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Interactive profile photo & curated creative avatar selector sheet.
class ProfileAvatarPickerSheet extends ConsumerStatefulWidget {
  const ProfileAvatarPickerSheet({super.key, required this.initial});

  final String initial;

  static Future<void> show(BuildContext context, {required String initial}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final isCompactMobile =
        AppPlatform.isMobileTargetPlatform(theme.platform) &&
        MediaQuery.sizeOf(context).width < 700;

    if (isCompactMobile) {
      return showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: isDark
            ? visual.surfaceDark
            : theme.colorScheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        builder: (context) => ProfileAvatarPickerSheet(initial: initial),
      );
    }

    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: isDark
            ? visual.surfaceDark
            : theme.colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(
            color: (isDark ? Colors.white : Colors.black).withValues(
              alpha: 0.08,
            ),
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: ProfileAvatarPickerSheet(initial: initial),
        ),
      ),
    );
  }

  @override
  ConsumerState<ProfileAvatarPickerSheet> createState() =>
      _ProfileAvatarPickerSheetState();
}

class _ProfileAvatarPickerSheetState
    extends ConsumerState<ProfileAvatarPickerSheet> {
  bool _busy = false;
  String? _error;

  bool get _isMobilePlatform =>
      !AppPlatform.isFlutterTest && (Platform.isAndroid || Platform.isIOS);

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final strings = ref.read(appStringsProvider);
    try {
      if (_isMobilePlatform) {
        final prefs = await SharedPreferences.getInstance();
        if (Platform.isAndroid) {
          await prefs.setBool(profileAvatarPhotoPendingKey, true);
        }
        try {
          final picked = await ImagePicker().pickImage(
            source: ImageSource.gallery,
            maxWidth: 1600,
            maxHeight: 1600,
            imageQuality: 92,
          );
          if (Platform.isAndroid) {
            await prefs.remove(profileAvatarPhotoPendingKey);
          }
          if (picked == null) return;
          await ref
              .read(profileAvatarControllerProvider.notifier)
              .setCustomPhotoFile(File(picked.path));
        } finally {
          if (Platform.isAndroid) {
            await prefs.remove(profileAvatarPhotoPendingKey);
          }
        }
      } else {
        final file = await FilePicker.pickFile(type: FileType.image);
        if (file == null) return;
        await ref
            .read(profileAvatarControllerProvider.notifier)
            .setCustomPhotoStream(file.readAsByteStream());
      }
      HapticFeedback.mediumImpact();
    } on ProfileAvatarException catch (e) {
      if (mounted) {
        setState(() {
          _error = switch (e.error) {
            ProfileAvatarError.tooLarge => strings.choose(
              'La imagen supera el límite permitido (25 MB).',
              'The image exceeds the maximum size (25 MB).',
            ),
            ProfileAvatarError.tooManyPixels => strings.choose(
              'La resolución de la imagen es demasiado alta.',
              'Image resolution is too large.',
            ),
            ProfileAvatarError.invalidImage => strings.choose(
              'No se pudo leer esa foto. Prueba con otra imagen.',
              'Could not read that photo. Try another image.',
            ),
          };
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = strings.choose(
            'No se pudo abrir la galería. Inténtalo de nuevo.',
            'Could not open gallery. Please try again.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFromCamera() async {
    if (_busy || !_isMobilePlatform) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final strings = ref.read(appStringsProvider);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (Platform.isAndroid) {
        await prefs.setBool(profileAvatarPhotoPendingKey, true);
      }
      try {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.camera,
          preferredCameraDevice: CameraDevice.front,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 92,
        );
        if (Platform.isAndroid) {
          await prefs.remove(profileAvatarPhotoPendingKey);
        }
        if (picked == null) return;
        await ref
            .read(profileAvatarControllerProvider.notifier)
            .setCustomPhotoFile(File(picked.path));
        HapticFeedback.mediumImpact();
      } finally {
        if (Platform.isAndroid) {
          await prefs.remove(profileAvatarPhotoPendingKey);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = strings.choose(
            'No se pudo tomar la foto. Verifica los permisos de cámara.',
            'Could not take photo. Check camera permissions.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final avatarState =
        ref.watch(profileAvatarControllerProvider).value ??
        UserProfileAvatarState.empty;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final accent = visual.primaryAccent;
    final fg = isDark ? Colors.white : theme.colorScheme.onSurface;
    final muted = isDark
        ? Colors.white.withValues(alpha: 0.58)
        : theme.colorScheme.onSurfaceVariant;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    final currentCaption = avatarState.hasCustomPhoto
        ? strings.choose('Foto personalizada', 'Custom photo')
        : avatarState.hasPreset
        ? (strings.isEnglish
              ? avatarState.preset!.labelEn
              : avatarState.preset!.labelEs)
        : strings.choose('Inicial de tu perfil', 'Profile initial');

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: fg.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.choose('Foto de perfil', 'Profile picture'),
                          style: TextStyle(
                            color: fg,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          strings.choose(
                            'Elige una foto tuya o un avatar exclusivo en HD',
                            'Choose your own photo or an exclusive HD avatar',
                          ),
                          style: TextStyle(color: muted, fontSize: 12.2),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: muted),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Live centered large preview
              Center(
                child: Column(
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 108,
                          height: 108,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                accent.withValues(alpha: 0.24),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                        UserProfileAvatar(
                          size: 92,
                          initial: widget.initial,
                          accentColor: accent,
                        ),
                        if (_busy)
                          Container(
                            width: 92,
                            height: 92,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.black.withValues(alpha: 0.48),
                            ),
                            alignment: Alignment.center,
                            child: const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      currentCaption,
                      style: TextStyle(
                        color: muted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.cloud_done_outlined,
                          size: 13,
                          color: muted.withValues(alpha: 0.85),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          strings.choose(
                            'Respaldo automático en tu cuenta',
                            'Auto-backed up to your cloud account',
                          ),
                          style: TextStyle(
                            color: muted.withValues(alpha: 0.85),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Primary actions: Gallery, Camera (mobile), Reset to Initial
              Row(
                children: [
                  Expanded(
                    child: _AvatarActionPill(
                      key: const ValueKey('profile-avatar-pick-gallery'),
                      icon: Icons.photo_library_rounded,
                      label: strings.choose('Galería', 'Gallery'),
                      accent: accent,
                      primary: true,
                      enabled: !_busy,
                      onTap: _pickFromGallery,
                    ),
                  ),
                  if (_isMobilePlatform) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: _AvatarActionPill(
                        key: const ValueKey('profile-avatar-pick-camera'),
                        icon: Icons.photo_camera_rounded,
                        label: strings.choose('Cámara', 'Camera'),
                        accent: accent,
                        primary: false,
                        enabled: !_busy,
                        onTap: _pickFromCamera,
                      ),
                    ),
                  ],
                  if (avatarState.hasAvatar) ...[
                    const SizedBox(width: 10),
                    _AvatarActionPill(
                      key: const ValueKey('profile-avatar-reset-initial'),
                      icon: Icons.person_outline_rounded,
                      label: strings.choose('Inicial', 'Initial'),
                      accent: accent,
                      primary: false,
                      enabled: !_busy,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        unawaited(
                          ref
                              .read(profileAvatarControllerProvider.notifier)
                              .clearAvatar(),
                        );
                      },
                    ),
                  ],
                ],
              ),

              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF5C5C).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFFF5C5C).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: Color(0xFFFF8A8A),
                      fontSize: 12.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 20),
              Text(
                strings.choose(
                  'AVATARES CREATIVOS INUTIX (HD)',
                  'INUTIX CREATIVE AVATARS (HD)',
                ),
                style: TextStyle(
                  color: muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.85,
                ),
              ),
              const SizedBox(height: 12),

              // 4 x 2 Grid of curated high-resolution avatars
              GridView.builder(
                key: const ValueKey('profile-avatar-presets-grid'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: DefaultProfileAvatar.values.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.78,
                ),
                itemBuilder: (context, index) {
                  final preset = DefaultProfileAvatar.values[index];
                  final selected =
                      !avatarState.hasCustomPhoto &&
                      avatarState.preset == preset;
                  final label = strings.isEnglish
                      ? preset.labelEn
                      : preset.labelEs;

                  return GestureDetector(
                    key: ValueKey('profile-avatar-option-${preset.id}'),
                    onTap: _busy
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() => _error = null);
                            unawaited(
                              ref
                                  .read(
                                    profileAvatarControllerProvider.notifier,
                                  )
                                  .selectPreset(preset),
                            );
                          },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.all(2.5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected
                                  ? accent
                                  : fg.withValues(alpha: 0.10),
                              width: selected ? 2.4 : 1.0,
                            ),
                            boxShadow: selected
                                ? [
                                    BoxShadow(
                                      color: accent.withValues(alpha: 0.34),
                                      blurRadius: 10,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Stack(
                            children: [
                              AspectRatio(
                                aspectRatio: 1,
                                child: ClipOval(
                                  child: Image.asset(
                                    preset.assetPath,
                                    fit: BoxFit.cover,
                                    cacheWidth: 256,
                                    filterQuality: FilterQuality.medium,
                                  ),
                                ),
                              ),
                              if (selected)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: accent,
                                      border: Border.all(
                                        color: visual.surfaceDark,
                                        width: 1.8,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.check_rounded,
                                      size: 12,
                                      color: accent.computeLuminance() > 0.42
                                          ? const Color(0xFF0A0A0C)
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: selected ? fg : muted,
                            fontSize: 11,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AvatarActionPill extends StatelessWidget {
  const _AvatarActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.accent,
    required this.primary,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final bool primary;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final bg = primary
        ? accent.withValues(alpha: 0.22)
        : fg.withValues(alpha: 0.07);
    final borderColor = primary
        ? accent.withValues(alpha: 0.65)
        : fg.withValues(alpha: 0.12);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 17,
                color: primary ? accent : fg.withValues(alpha: 0.88),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12.8,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

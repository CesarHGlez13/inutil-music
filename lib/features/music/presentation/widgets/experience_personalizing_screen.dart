import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/utils/cached_artwork_image_provider.dart';
import '../../../../services/player/unified_visual_resolver.dart';
import '../../../../services/smart_cache/wifi_experience_preloader.dart';
import '../../domain/entities/track_info.dart';
import '../providers/music_providers.dart';
import '../providers/smart_cache_provider.dart';
import '../providers/taste_profile_provider.dart';

/// Shared singleton-style provider for the Wi-Fi Experience Preloader so the
/// interactive Tour and Player can pause/yield Lote 2 during animations or
/// playback without duplicating HTTP clients.
final wifiExperiencePreloaderProvider = Provider<WifiExperiencePreloader>((ref) {
  final preloader = WifiExperiencePreloader(
    smartCache: ref.read(inutixSmartCacheProvider),
    mediaVault: ref.read(inutixMediaVaultClientProvider),
    visualResolver: ref.read(unifiedVisualResolverProvider),
  );
  ref.onDispose(preloader.cancelAll);
  return preloader;
});

/// Editorial personalization screen shown right after [TasteOnboardingSheet].
///
/// Bounded to <= 4 s on unmetered Wi-Fi (< 2 s on cellular/slow links) with an
/// always-available «Entrar ahora» button so the user is never blocked. Remaining
/// Lote 2 preloading continues silently at concurrency = 1 while the user views
/// the interactive Tour or browses Home.
class ExperiencePersonalizingScreen extends ConsumerStatefulWidget {
  const ExperiencePersonalizingScreen({super.key});

  static Future<void> show(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => const ExperiencePersonalizingScreen(),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  ConsumerState<ExperiencePersonalizingScreen> createState() =>
      _ExperiencePersonalizingScreenState();
}

class _ExperiencePersonalizingScreenState
    extends ConsumerState<ExperiencePersonalizingScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  ExperiencePreloadProgress _progress = const ExperiencePreloadProgress(
    fraction: 0.12,
    labelEs: 'Inutix está personalizando tu experiencia...',
    labelEn: 'Inutix is personalizing your experience...',
    unmeteredWifi: false,
  );
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runFlow());
    });
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _runFlow() async {
    // 1. Seed Home sections from the newly saved TasteProfile (bounded 2.2s).
    List<HomeRecommendationSection> seeded = const [];
    try {
      seeded = await ref
          .read(tasteSeededHomeSectionsProvider.future)
          .timeout(const Duration(milliseconds: 2200));
    } catch (_) {}
    if (!mounted || _dismissed) return;

    final tracks = <TrackInfo>[];
    final seen = <String>{};
    for (final section in seeded) {
      for (final track in section.tracks) {
        if (seen.add(track.id)) tracks.add(track);
      }
    }
    // Also include any already-cached Home recommendation tracks.
    final existingHome =
        ref.read(homeRecommendationsProvider).value ?? const [];
    for (final section in existingHome) {
      for (final track in section.tracks) {
        if (seen.add(track.id)) tracks.add(track);
        if (tracks.length >= 18) break;
      }
      if (tracks.length >= 18) break;
    }

    // Determine user's active visual mode from Settings.
    final settings = ref.read(settingsControllerProvider).value;
    final visualMode = (settings?.spotifyCanvasEnabled ?? true)
        ? UnifiedVisualMode.canvas
        : (settings?.appleAnimatedArtworkEnabled ?? false)
        ? UnifiedVisualMode.animatedCover
        : UnifiedVisualMode.hdCover;

    final preloader = ref.read(wifiExperiencePreloaderProvider);
    final audioResolver = ref.read(audioStreamResolverProvider);
    final audioCache = ref.read(remotePlaybackCacheProvider);

    await preloader.runPersonalization(
      seedTracks: tracks,
      visualMode: visualMode,
      visibleDeadline: const Duration(milliseconds: 3600),
      warmCoverOverride: (url) async {
        if (!mounted) return;
        try {
          await precacheImage(
            ResizeImage(CachedArtworkImageProvider(url), width: 320),
            context,
          );
        } catch (_) {}
      },
      warmAudioOverride: (track, {required bool lightHeadOnly}) async {
        try {
          final resolved = await audioResolver.resolve(track);
          if (!lightHeadOnly && resolved.streamUrl.trim().isNotEmpty) {
            final hydrated = track.copyWith(
              streamUrl: resolved.streamUrl,
              streamExtension: resolved.streamExtension,
              streamMimeType: resolved.streamMimeType,
              streamSource: resolved.source.name,
              streamFormatId: resolved.formatId,
              streamCodec: resolved.codec,
              streamBitrate: resolved.bitrate,
              streamSampleRate: resolved.sampleRate,
              streamChannels: resolved.channels,
              streamClientProfileKey: resolved.clientProfileKey,
              httpHeaders: resolved.httpHeaders,
            );
            await audioCache.warmResolved(hydrated);
          }
        } catch (_) {}
      },
      onProgress: (next) {
        if (!mounted || _dismissed) return;
        setState(() => _progress = next);
      },
    );

    if (!mounted || _dismissed) return;
    await Future<void>.delayed(const Duration(milliseconds: 380));
    _close();
  }

  void _close() {
    if (_dismissed || !mounted) return;
    _dismissed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final spanish = ref.watch(appStringsProvider).language != 'en';

    final bgColor = isDark ? visual.scaffoldDark : colors.surface;
    final surface = isDark ? visual.surfaceDark : colors.surfaceContainerLow;
    final accent = visual.primaryAccent;
    final chipRadius = appChipRadiusFor(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        key: const ValueKey('experience-personalizing-screen'),
        backgroundColor: bgColor,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: Column(
              children: [
                const Spacer(flex: 2),
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (context, child) {
                    final scale = 0.96 + _pulseCtrl.value * 0.08;
                    return Transform.scale(scale: scale, child: child);
                  },
                  child: Container(
                    width: 82,
                    height: 82,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: surface,
                      border: Border.all(
                        color: accent.withValues(alpha: 0.45),
                        width: 1.5,
                      ),
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      size: 38,
                      color: accent,
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  spanish
                      ? 'Inutix está personalizando\ntu experiencia'
                      : 'Inutix is personalizing\nyour experience',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                    height: 1.15,
                    color: AppColors.contentTitleFor(context),
                  ),
                ),
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: Text(
                    _progress.label(spanish: spanish),
                    key: ValueKey(_progress.labelEs),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: _progress.fraction.clamp(0.05, 1.0)),
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    builder: (_, value, _) => LinearProgressIndicator(
                      value: value,
                      minHeight: 5,
                      backgroundColor: colors.onSurface.withValues(alpha: 0.12),
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(chipRadius),
                    border: Border.all(
                      color: colors.outlineVariant.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _progress.unmeteredWifi
                            ? Icons.wifi_rounded
                            : Icons.bolt_rounded,
                        size: 15,
                        color: accent,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _progress.unmeteredWifi
                            ? (spanish
                                  ? 'Wi-Fi detectado · precargando Canvas y pistas'
                                  : 'Wi-Fi detected · preloading Canvas & tracks')
                            : (spanish
                                  ? 'Modo ligero · cuidando tus datos móviles'
                                  : 'Lite mode · protecting your mobile data'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(flex: 3),
                TextButton(
                  key: const ValueKey('experience-personalizing-enter-now'),
                  onPressed: _close,
                  child: Text(
                    spanish
                        ? 'Entrar ahora (seguir en segundo plano)'
                        : 'Enter now (continue in background)',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

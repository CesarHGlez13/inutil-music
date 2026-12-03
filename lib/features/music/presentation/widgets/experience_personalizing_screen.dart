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
    final profile = ref.watch(tasteProfileProvider);

    final bgColor = isDark ? const Color(0xFF08090C) : colors.surface;
    final surface = isDark ? const Color(0xFF141519) : colors.surfaceContainerLow;
    final accent = visual.isNeutral
        ? const Color(0xFFD4B483)
        : visual.primaryAccent;
    final chipRadius = appChipRadiusFor(context);

    // Muestra hasta 4 etiquetas elegidas (artistas primero, luego géneros) para dar
    // continuidad tangible entre el selector de gustos y la app.
    final previewTags = <String>[
      ...profile.artists.take(3),
      if (profile.artists.length < 4)
        ...kInutixTasteGenres
            .where((g) => profile.genres.contains(g.id))
            .map((g) => g.label(spanish: spanish))
            .take(4 - profile.artists.length),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        key: const ValueKey('experience-personalizing-screen'),
        backgroundColor: bgColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (isDark)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _pulseCtrl,
                    builder: (_, _) {
                      final p = _pulseCtrl.value;
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0, -0.35),
                            radius: 0.95 + p * 0.10,
                            colors: [
                              accent.withValues(alpha: 0.18 + p * 0.06),
                              const Color(0xFF12131A).withValues(alpha: 0.45),
                              bgColor,
                            ],
                            stops: const [0.0, 0.48, 1.0],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 26,
                  vertical: 22,
                ),
                child: Column(
                  children: [
                    // Misma barra segmentada de 2 pasos (100% completa) para continuidad
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 3.5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              color: accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            height: 3.5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(flex: 2),
                    // Mismo emblema orbital de InutixAuthScreen e InutixLiveGuide
                    AnimatedBuilder(
                      animation: _pulseCtrl,
                      builder: (context, child) {
                        final p = _pulseCtrl.value;
                        return SizedBox(
                          width: 124,
                          height: 124,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Transform.scale(
                                scale: 0.94 + p * 0.14,
                                child: Container(
                                  width: 118,
                                  height: 118,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: accent.withValues(
                                        alpha: 0.28 * (1 - p * 0.4),
                                      ),
                                      width: 1.2,
                                    ),
                                  ),
                                ),
                              ),
                              Transform.scale(
                                scale: 0.97 + p * 0.06,
                                child: Container(
                                  width: 98,
                                  height: 98,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        accent.withValues(alpha: 0.20),
                                        Colors.transparent,
                                      ],
                                    ),
                                    border: Border.all(
                                      color: accent.withValues(alpha: 0.42),
                                      width: 1.3,
                                    ),
                                  ),
                                ),
                              ),
                              child!,
                            ],
                          ),
                        );
                      },
                      child: Container(
                        width: 78,
                        height: 78,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: surface,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.24),
                              blurRadius: 24,
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            'assets/icons/inutil_icon.png',
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.graphic_eq_rounded,
                              size: 36,
                              color: accent,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 26),
                    Text(
                      spanish
                          ? 'Inutix está personalizando\ntu experiencia'
                          : 'Inutix is personalizing\nyour experience',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.6,
                        height: 1.14,
                        color: AppColors.contentTitleFor(context),
                      ),
                    ),
                    const SizedBox(height: 10),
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
                    const SizedBox(height: 22),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(
                            end: _progress.fraction.clamp(0.05, 1.0),
                          ),
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          builder: (_, value, _) => LinearProgressIndicator(
                            value: value,
                            minHeight: 5.5,
                            backgroundColor: colors.onSurface.withValues(
                              alpha: 0.12,
                            ),
                            valueColor: AlwaysStoppedAnimation<Color>(accent),
                          ),
                        ),
                      ),
                    ),
                    if (previewTags.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        alignment: WrapAlignment.center,
                        children: [
                          for (final tag in previewTags)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                color: accent.withValues(alpha: 0.14),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.34),
                                ),
                              ),
                              child: Text(
                                tag,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.90)
                                      : AppColors.contentTitleFor(context),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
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
                          color: Colors.white.withValues(
                            alpha: isDark ? 0.12 : 0.25,
                          ),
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
                          Flexible(
                            child: Text(
                              _progress.unmeteredWifi
                                  ? (spanish
                                        ? 'Wi-Fi detectado · precargando Canvas y pistas'
                                        : 'Wi-Fi detected · preloading Canvas & tracks')
                                  : (spanish
                                        ? 'Modo ligero · cuidando tus datos móviles'
                                        : 'Lite mode · protecting your mobile data'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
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
          ],
        ),
      ),
    );
  }
}

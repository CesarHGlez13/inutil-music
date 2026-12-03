import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/utils/image_source.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../providers/music_providers.dart';
import '../providers/taste_profile_provider.dart';
import 'source_image.dart';

class _ArtistCandidate {
  const _ArtistCandidate({
    required this.name,
    this.thumbnailUrl,
    this.accentColor,
  });

  final String name;
  final String? thumbnailUrl;
  final Color? accentColor;
}

/// Visual two-step musical taste picker (Genres -> Artists) aligned with
/// Inutix Music's active [AppVisualTheme] (Carbón, OLED, Spotify, Claro).
///
/// Returns `true` when the user confirmed selections, or `false` if skipped.
class TasteOnboardingSheet extends ConsumerStatefulWidget {
  const TasteOnboardingSheet({
    this.isEditingExisting = false,
    super.key,
  });

  @visibleForTesting
  static bool allowPhotoHydrationInTests = false;

  @visibleForTesting
  static void clearArtistPhotoCacheForTesting() {
    _TasteOnboardingSheetState._artistPhotoCache.clear();
    _TasteOnboardingSheetState._inFlightPhotoKeys.clear();
  }

  final bool isEditingExisting;

  static Future<bool> show(
    BuildContext context, {
    bool isEditingExisting = false,
  }) async {
    final result = await Navigator.of(context, rootNavigator: true).push<bool>(
      PageRouteBuilder<bool>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 340),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => TasteOnboardingSheet(
          isEditingExisting: isEditingExisting,
        ),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.04),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
    return result == true;
  }

  @override
  ConsumerState<TasteOnboardingSheet> createState() =>
      _TasteOnboardingSheetState();
}

class _TasteOnboardingSheetState extends ConsumerState<TasteOnboardingSheet>
    with SingleTickerProviderStateMixin {
  static const int _minGenrePicks = 3;
  static const int _maxConcurrentPhotoLookups = 4;

  /// Session-wide cache of resolved artist photo URLs (`lowercase name -> url`).
  static final Map<String, String?> _artistPhotoCache = <String, String?>{};
  static final Set<String> _inFlightPhotoKeys = <String>{};

  late final AnimationController _floatCtrl;
  int _step = 0; // 0 = Genres, 1 = Artists
  final Set<String> _selectedGenres = <String>{};
  final Set<String> _selectedArtists = <String>{};
  final TextEditingController _artistSearchCtrl = TextEditingController();
  Timer? _searchDebounce;
  int _searchSeq = 0;
  int _photoHydrationGen = 0;
  bool _searchingArtists = false;
  bool _saving = false;
  Color? _ambientGenreTint;
  List<_ArtistCandidate> _liveArtistResults = const <_ArtistCandidate>[];

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 7600),
    );
    if (!AppPlatform.isFlutterTest) {
      _floatCtrl.repeat();
    }
    final existing = ref.read(tasteProfileProvider);
    _selectedGenres.addAll(existing.genres);
    _selectedArtists.addAll(existing.artists);
    if (_selectedGenres.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_hydrateSuggestedArtistPhotos());
      });
    }
  }

  @override
  void dispose() {
    _photoHydrationGen++;
    _searchDebounce?.cancel();
    _artistSearchCtrl.dispose();
    _floatCtrl.dispose();
    super.dispose();
  }

  static String? _upgradeArtistThumb(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return sizedGoogleArtworkSource(trimmed, 320) ??
        highResolutionGoogleArtworkSource(trimmed) ??
        trimmed;
  }

  List<_ArtistCandidate> _suggestedArtistsForSelectedGenres() {
    final seen = <String>{};
    final out = <_ArtistCandidate>[];
    final sourceGenres = _selectedGenres.isNotEmpty
        ? kInutixTasteGenres.where((g) => _selectedGenres.contains(g.id))
        : kInutixTasteGenres.take(4);
    for (final g in sourceGenres) {
      for (final name in g.suggestedArtists) {
        final key = name.toLowerCase();
        if (seen.add(key)) {
          out.add(
            _ArtistCandidate(
              name: name,
              thumbnailUrl: _artistPhotoCache[key],
              accentColor: g.accentColor,
            ),
          );
        }
      }
    }
    return out;
  }

  /// Resolves real artist profile photos in bounded parallel batches (`4` at a
  /// time) so Step 2 bubbles display crisp artist portraits instead of plain
  /// initials. Triggered early when genres are picked in Step 1.
  Future<void> _hydrateSuggestedArtistPhotos() async {
    if (AppPlatform.isFlutterTest &&
        !TasteOnboardingSheet.allowPhotoHydrationInTests) {
      return;
    }
    final gen = ++_photoHydrationGen;
    final search = ref.read(youtubeMusicSearchProvider);
    final artistSearch = search is YouTubeMusicArtistSearch
        ? search as YouTubeMusicArtistSearch
        : null;

    final pending = _suggestedArtistsForSelectedGenres()
        .map((a) => a.name)
        .where((name) {
          final key = name.toLowerCase();
          return !_artistPhotoCache.containsKey(key) &&
              !_inFlightPhotoKeys.contains(key);
        })
        .toList(growable: false);
    if (pending.isEmpty) return;

    var cursor = 0;
    Future<void> worker() async {
      while (mounted && gen == _photoHydrationGen) {
        if (cursor >= pending.length) return;
        final name = pending[cursor++];
        final key = name.toLowerCase();
        if (_artistPhotoCache.containsKey(key) ||
            !_inFlightPhotoKeys.add(key)) {
          continue;
        }
        String? resolvedUrl;
        try {
          if (artistSearch != null) {
            final artists = await artistSearch
                .searchArtists(name, limit: 3)
                .timeout(const Duration(seconds: 4));
            if (artists.isNotEmpty) {
              // Prefer exact name match with a valid thumbnail.
              final exact = artists.where(
                (a) =>
                    a.name.trim().toLowerCase() == key &&
                    (a.thumbnailUrl?.trim().isNotEmpty ?? false),
              );
              final candidate = exact.isNotEmpty
                  ? exact.first
                  : artists.firstWhere(
                      (a) => a.thumbnailUrl?.trim().isNotEmpty ?? false,
                      orElse: () => artists.first,
                    );
              resolvedUrl = _upgradeArtistThumb(candidate.thumbnailUrl);
            }
          }
          if (resolvedUrl == null) {
            final songs = await search
                .searchSongs(name, limit: 1)
                .timeout(const Duration(seconds: 3));
            if (songs.isNotEmpty) {
              resolvedUrl = _upgradeArtistThumb(songs.first.thumbnailUrl);
            }
          }
        } catch (_) {
          // Best-effort photo lookup: keep initial fallback on offline/error.
        } finally {
          _inFlightPhotoKeys.remove(key);
        }

        if (resolvedUrl != null && resolvedUrl.isNotEmpty) {
          _artistPhotoCache[key] = resolvedUrl;
          if (mounted) {
            setState(() {});
          }
        }
      }
    }

    final workers = List<Future<void>>.generate(
      math.min(_maxConcurrentPhotoLookups, pending.length),
      (_) => worker(),
    );
    await Future.wait<void>(workers);
  }

  void _onArtistQueryChanged(String raw) {
    _searchDebounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.length < 2) {
      _searchSeq++;
      setState(() {
        _searchingArtists = false;
        _liveArtistResults = const <_ArtistCandidate>[];
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 320), () {
      unawaited(_searchArtists(trimmed));
    });
  }

  Future<void> _searchArtists(String query) async {
    final seq = ++_searchSeq;
    final search = ref.read(youtubeMusicSearchProvider);
    if (search is! YouTubeMusicArtistSearch) return;
    setState(() => _searchingArtists = true);
    try {
      final results = await (search as YouTubeMusicArtistSearch).searchArtists(
        query,
        limit: 10,
      );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _liveArtistResults = results
            .map((a) {
              final upgraded = _upgradeArtistThumb(a.thumbnailUrl);
              if (upgraded != null) {
                _artistPhotoCache[a.name.trim().toLowerCase()] = upgraded;
              }
              return _ArtistCandidate(
                name: a.name,
                thumbnailUrl: upgraded,
              );
            })
            .toList(growable: false);
      });
    } catch (_) {
      // Offline / slow network: curated suggestions remain selectable.
    } finally {
      if (mounted && seq == _searchSeq) {
        setState(() => _searchingArtists = false);
      }
    }
  }

  Future<void> _skip() async {
    if (_saving) return;
    HapticFeedback.lightImpact();
    if (!widget.isEditingExisting) {
      await ref.read(tasteProfileProvider.notifier).markSkipped();
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    HapticFeedback.mediumImpact();
    try {
      await ref.read(tasteProfileProvider.notifier).saveSelection(
        genres: _selectedGenres.toList(growable: false),
        artists: _selectedArtists.toList(growable: false),
      );
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final spanish = ref.watch(appStringsProvider).language != 'en';

    final bgColor = isDark
        ? (visual.isNeutral ? const Color(0xFF08090C) : visual.scaffoldDark)
        : colors.surface;
    final cardSurface = isDark
        ? (visual.isNeutral ? const Color(0xFF141519) : visual.surfaceDark)
        : colors.surfaceContainerLow;
    final accent = visual.primaryAccent;
    final liveAmbient = _ambientGenreTint ??
        (visual.isNeutral ? const Color(0xFFD4B483) : accent);
    final ctaFg = accent.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final cardRadius = math.max(appCardRadiusFor(context), 16.0);
    final chipRadius = appChipRadiusFor(context);

    final canAdvanceGenres = _selectedGenres.length >= _minGenrePicks;
    final canConfirm =
        _selectedGenres.isNotEmpty || _selectedArtists.isNotEmpty;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_step == 1) {
          setState(() => _step = 0);
        } else {
          unawaited(_skip());
        }
      },
      child: Scaffold(
        key: const ValueKey('taste-onboarding-sheet'),
        backgroundColor: bgColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Atmósfera superior dinámica que responde al último género elegido
            if (isDark)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 520),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0.0, -0.88),
                        radius: 1.05,
                        colors: [
                          liveAmbient.withValues(alpha: 0.20),
                          const Color(0xFF121319).withValues(alpha: 0.45),
                          bgColor,
                        ],
                        stops: const [0.0, 0.45, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top bar: segmented progress + Back/Crest + Skip
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 16, 8),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 280),
                                height: 3.5,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: liveAmbient,
                                  boxShadow: isDark
                                      ? [
                                          BoxShadow(
                                            color: liveAmbient.withValues(
                                              alpha: 0.45,
                                            ),
                                            blurRadius: 8,
                                          ),
                                        ]
                                      : null,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 280),
                                height: 3.5,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: _step >= 1
                                      ? liveAmbient
                                      : colors.onSurface.withValues(alpha: 0.14),
                                  boxShadow: isDark && _step >= 1
                                      ? [
                                          BoxShadow(
                                            color: liveAmbient.withValues(
                                              alpha: 0.45,
                                            ),
                                            blurRadius: 8,
                                          ),
                                        ]
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            if (_step == 1)
                              IconButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _step = 0);
                                },
                                icon: const Icon(Icons.arrow_back_rounded),
                                tooltip: spanish ? 'Atrás' : 'Back',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 36,
                                  height: 36,
                                ),
                              )
                            else
                              Container(
                                width: 30,
                                height: 30,
                                margin: const EdgeInsets.only(right: 9),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: cardSurface,
                                  border: Border.all(
                                    color: liveAmbient.withValues(alpha: 0.40),
                                  ),
                                ),
                                child: ClipOval(
                                  child: Image.asset(
                                    'assets/icons/inutil_icon.png',
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Icon(
                                      Icons.graphic_eq_rounded,
                                      size: 16,
                                      color: liveAmbient,
                                    ),
                                  ),
                                ),
                              ),
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: liveAmbient.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: liveAmbient.withValues(alpha: 0.30),
                                  ),
                                ),
                                child: Text(
                                  _step == 0
                                      ? (spanish
                                            ? 'PASO 1 DE 2 · TU PERFIL MUSICAL'
                                            : 'STEP 1 OF 2 · YOUR TASTE')
                                      : (spanish
                                            ? 'PASO 2 DE 2 · TUS ARTISTAS'
                                            : 'STEP 2 OF 2 · YOUR ARTISTS'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isDark
                                        ? liveAmbient
                                        : AppColors.contentTitleFor(context),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Spacer(),
                            TextButton(
                              key: const ValueKey('taste-onboarding-skip'),
                              onPressed: _saving ? null : _skip,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                widget.isEditingExisting
                                    ? (spanish ? 'Cancelar' : 'Cancel')
                                    : (spanish ? 'Omitir' : 'Skip'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Editorial headline
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _step == 0
                              ? (spanish
                                    ? '¿Qué música te mueve?'
                                    : 'What music moves you?')
                              : (spanish
                                    ? 'Elige algunos artistas'
                                    : 'Pick a few artists'),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontSize: 27,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.7,
                            height: 1.12,
                            color: AppColors.contentTitleFor(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _step == 0
                              ? (spanish
                                    ? 'Elige al menos $_minGenrePicks géneros para afinar tu inicio y precargar tus tendencias.'
                                    : 'Pick at least $_minGenrePicks genres to tailor your Home and preload trends.')
                              : (spanish
                                    ? 'Toca las burbujas que más escuchas o busca cualquier artista. Puedes cambiarlo en Ajustes.'
                                    : 'Tap your favorite bubbles or search any artist. You can edit this anytime in Settings.'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.38,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Body content
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      switchInCurve: Curves.easeOutCubic,
                      child: _step == 0
                          ? _buildGenreGrid(
                              context: context,
                              spanish: spanish,
                              cardSurface: cardSurface,
                              cardRadius: cardRadius,
                              isDark: isDark,
                              colors: colors,
                            )
                          : _buildArtistStep(
                              context: context,
                              spanish: spanish,
                              cardSurface: cardSurface,
                              cardRadius: cardRadius,
                              chipRadius: chipRadius,
                              accent: accent,
                              isDark: isDark,
                              colors: colors,
                            ),
                    ),
                  ),

                  // Elevated Obsidian Bottom CTA bar
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0E1014) : bgColor,
                      border: Border(
                        top: BorderSide(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.10)
                              : colors.outlineVariant.withValues(alpha: 0.35),
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_step == 0)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: List<Widget>.generate(
                                      _minGenrePicks,
                                      (i) {
                                        final lit = i < _selectedGenres.length;
                                        return AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          width: lit ? 16 : 6,
                                          height: 5,
                                          margin: const EdgeInsets.only(
                                            right: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            color: lit
                                                ? liveAmbient
                                                : colors.onSurface.withValues(
                                                    alpha: 0.18,
                                                  ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              Text(
                                _step == 0
                                    ? (canAdvanceGenres
                                          ? (spanish
                                                ? '${_selectedGenres.length} géneros elegidos'
                                                : '${_selectedGenres.length} genres picked')
                                          : (spanish
                                                ? '${_selectedGenres.length} de $_minGenrePicks mínimos'
                                                : '${_selectedGenres.length} of $_minGenrePicks minimum'))
                                    : (spanish
                                          ? '${_selectedArtists.length} artistas · ${_selectedGenres.length} géneros'
                                          : '${_selectedArtists.length} artists · ${_selectedGenres.length} genres'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: canAdvanceGenres || _step == 1
                                      ? AppColors.contentTitleFor(context)
                                      : colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          flex: 0,
                          child: FilledButton(
                            key: ValueKey(
                              _step == 0
                                  ? 'taste-onboarding-next'
                                  : 'taste-onboarding-finish',
                            ),
                            onPressed: _saving
                                ? null
                                : (_step == 0
                                      ? (canAdvanceGenres
                                            ? () {
                                                HapticFeedback.selectionClick();
                                                setState(() => _step = 1);
                                                unawaited(
                                                  _hydrateSuggestedArtistPhotos(),
                                                );
                                              }
                                            : null)
                                      : (canConfirm ? _finish : null)),
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: ctaFg,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 13,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _saving
                                ? SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: ctaFg,
                                    ),
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _step == 0
                                            ? (spanish
                                                  ? 'Continuar'
                                                  : 'Continue')
                                            : (widget.isEditingExisting
                                                  ? (spanish
                                                        ? 'Guardar gustos'
                                                        : 'Save taste')
                                                  : (spanish
                                                        ? 'Personalizar Inutix'
                                                        : 'Personalize Inutix')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Icon(
                                        _step == 0
                                            ? Icons.arrow_forward_rounded
                                            : Icons.auto_awesome_rounded,
                                        size: 15,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGenreGrid({
    required BuildContext context,
    required bool spanish,
    required Color cardSurface,
    required double cardRadius,
    required bool isDark,
    required ColorScheme colors,
  }) {
    return GridView.builder(
      key: const ValueKey('taste-genre-grid'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 11,
        crossAxisSpacing: 11,
        childAspectRatio: 1.88,
      ),
      itemCount: kInutixTasteGenres.length,
      itemBuilder: (context, index) {
        final genre = kInutixTasteGenres[index];
        final selected = _selectedGenres.contains(genre.id);
        final borderColor = selected
            ? genre.accentColor.withValues(alpha: 0.92)
            : (isDark
                  ? Colors.white.withValues(alpha: 0.09)
                  : colors.outlineVariant.withValues(alpha: 0.45));
        return AnimatedScale(
          scale: selected ? 0.975 : 1.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutBack,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(cardRadius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: selected
                    ? <Color>[
                        Color.alphaBlend(
                          genre.accentColor.withValues(
                            alpha: isDark ? 0.34 : 0.22,
                          ),
                          cardSurface,
                        ),
                        Color.alphaBlend(
                          genre.accentColor.withValues(
                            alpha: isDark ? 0.14 : 0.08,
                          ),
                          cardSurface,
                        ),
                      ]
                    : <Color>[
                        Color.alphaBlend(
                          genre.accentColor.withValues(
                            alpha: isDark ? 0.08 : 0.05,
                          ),
                          cardSurface,
                        ),
                        cardSurface,
                      ],
              ),
              border: Border.all(
                color: borderColor,
                width: selected ? 1.7 : 1.0,
              ),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: genre.accentColor.withValues(
                          alpha: isDark ? 0.24 : 0.18,
                        ),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(cardRadius),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey('taste-genre-${genre.id}'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      if (selected) {
                        _selectedGenres.remove(genre.id);
                      } else {
                        _selectedGenres.add(genre.id);
                        _ambientGenreTint = genre.accentColor;
                      }
                    });
                    if (!selected) {
                      unawaited(_hydrateSuggestedArtistPhotos());
                    }
                  },
                  child: Stack(
                    children: [
                      // Sutil marca de agua editorial en la esquina inferior derecha
                      Positioned(
                        right: -8,
                        bottom: -10,
                        child: IgnorePointer(
                          child: Icon(
                            genre.icon,
                            size: 52,
                            color: genre.accentColor.withValues(
                              alpha: selected ? 0.16 : 0.07,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: selected
                                    ? genre.accentColor
                                    : genre.accentColor.withValues(alpha: 0.16),
                                border: Border.all(
                                  color: genre.accentColor.withValues(
                                    alpha: selected ? 0.9 : 0.35,
                                  ),
                                ),
                              ),
                              child: Icon(
                                selected ? Icons.check_rounded : genre.icon,
                                size: 18,
                                color: selected
                                    ? (genre.accentColor.computeLuminance() >
                                              0.38
                                          ? const Color(0xFF0A0A0A)
                                          : Colors.white)
                                    : genre.accentColor,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                genre.label(spanish: spanish),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      fontSize: 13.5,
                                      fontWeight: selected
                                          ? FontWeight.w800
                                          : FontWeight.w700,
                                      height: 1.15,
                                      color: AppColors.contentTitleFor(context),
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildArtistStep({
    required BuildContext context,
    required bool spanish,
    required Color cardSurface,
    required double cardRadius,
    required double chipRadius,
    required Color accent,
    required bool isDark,
    required ColorScheme colors,
  }) {
    final candidates = _liveArtistResults.isNotEmpty
        ? _liveArtistResults
        : _suggestedArtistsForSelectedGenres();

    return Column(
      key: const ValueKey('taste-artist-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: TextField(
            controller: _artistSearchCtrl,
            onChanged: _onArtistQueryChanged,
            decoration: InputDecoration(
              hintText: spanish
                  ? 'Buscar tu artista favorito...'
                  : 'Search your favorite artist...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _searchingArtists
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : (_artistSearchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _artistSearchCtrl.clear();
                              _onArtistQueryChanged('');
                            },
                          )
                        : null),
              filled: true,
              fillColor: cardSurface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(cardRadius),
                borderSide: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(cardRadius),
                borderSide: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
            ),
          ),
        ),
        if (_selectedArtists.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: _selectedArtists
                  .map(
                    (name) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InputChip(
                        label: Text(
                          name,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: true,
                        selectedColor: accent.withValues(alpha: 0.22),
                        checkmarkColor: accent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(chipRadius),
                        ),
                        onDeleted: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedArtists.remove(name));
                        },
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),
          ),
        const SizedBox(height: 6),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 28),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 6,
              mainAxisExtent: 158,
            ),
            itemCount: candidates.length,
            itemBuilder: (context, index) {
              final artist = candidates[index];
              final selected = _selectedArtists.contains(artist.name);
              return _FloatingArtistBubble(
                key: ValueKey('taste-artist-${artist.name}'),
                artist: artist,
                index: index,
                selected: selected,
                floatAnimation: _floatCtrl,
                cardSurface: cardSurface,
                accent: accent,
                isDark: isDark,
                colors: colors,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    if (selected) {
                      _selectedArtists.remove(artist.name);
                    } else {
                      _selectedArtists.add(artist.name);
                    }
                  });
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Editorial floating artist bubble inspired by Apple Music's onboarding:
/// displays the artist's real portrait inside a circular bubble with subtle,
/// staggered organic drift driven by a single shared [AnimationController]
/// (`child:` memoized so image widgets never rebuild per frame).
class _FloatingArtistBubble extends StatelessWidget {
  const _FloatingArtistBubble({
    super.key,
    required this.artist,
    required this.index,
    required this.selected,
    required this.floatAnimation,
    required this.cardSurface,
    required this.accent,
    required this.isDark,
    required this.colors,
    required this.onTap,
  });

  final _ArtistCandidate artist;
  final int index;
  final bool selected;
  final Animation<double> floatAnimation;
  final Color cardSurface;
  final Color accent;
  final bool isDark;
  final ColorScheme colors;
  final VoidCallback onTap;

  static const List<double> _diameterPattern = <double>[
    80,
    88,
    76,
    86,
    78,
    84,
  ];

  @override
  Widget build(BuildContext context) {
    final initial = artist.name.isNotEmpty
        ? artist.name[0].toUpperCase()
        : '♪';
    final bubbleTone = artist.accentColor ?? accent;
    final diameter = _diameterPattern[index % _diameterPattern.length];
    final col = index % 3;
    // Gentle honeycomb stagger: center column sits slightly lower.
    final baseTopOffset = col == 1 ? 14.0 : (col == 2 ? 4.0 : 0.0);
    final phase = (index * 1.17) % (math.pi * 2);
    final ampX = 2.2 + (index % 3) * 0.5;
    final ampY = 3.2 + (index % 2) * 0.9;
    final hasPhoto =
        artist.thumbnailUrl != null && artist.thumbnailUrl!.trim().isNotEmpty;

    final staticContent = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.only(top: baseTopOffset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: selected ? 1.08 : 1.0,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutBack,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? accent
                        : colors.outlineVariant.withValues(
                            alpha: isDark ? 0.30 : 0.45,
                          ),
                    width: selected ? 2.5 : 1.0,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: (selected ? accent : Colors.black).withValues(
                        alpha: selected
                            ? (isDark ? 0.30 : 0.24)
                            : (isDark ? 0.34 : 0.12),
                      ),
                      blurRadius: selected ? 16 : 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    ClipOval(
                      child: SizedBox.square(
                        dimension: diameter,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 280),
                          switchInCurve: Curves.easeOut,
                          child: hasPhoto
                              ? SourceImage(
                                  key: ValueKey(artist.thumbnailUrl),
                                  source: artist.thumbnailUrl,
                                  fit: BoxFit.cover,
                                  cacheWidth: 240,
                                  fallback: _ArtistInitialCircle(
                                    initial: initial,
                                    surface: cardSurface,
                                    accent: bubbleTone,
                                    isDark: isDark,
                                  ),
                                )
                              : _ArtistInitialCircle(
                                  key: ValueKey('init-$initial'),
                                  initial: initial,
                                  surface: cardSurface,
                                  accent: bubbleTone,
                                  isDark: isDark,
                                ),
                        ),
                      ),
                    ),
                    if (selected)
                      Positioned(
                        right: 1,
                        bottom: 1,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accent,
                            border: Border.all(
                              color: isDark ? Colors.black : Colors.white,
                              width: 1.8,
                            ),
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: accent.computeLuminance() > 0.36
                                ? const Color(0xFF0A0A0A)
                                : Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                artist.name,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? accent : AppColors.contentTitleFor(context),
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: floatAnimation,
        builder: (_, child) {
          final angle = floatAnimation.value * math.pi * 2;
          final dx = math.cos(angle + phase) * ampX;
          final dy = math.sin(angle + phase * 1.15) * ampY;
          return Transform.translate(offset: Offset(dx, dy), child: child);
        },
        child: staticContent,
      ),
    );
  }
}

class _ArtistInitialCircle extends StatelessWidget {
  const _ArtistInitialCircle({
    super.key,
    required this.initial,
    required this.surface,
    required this.accent,
    required this.isDark,
  });

  final String initial;
  final Color surface;
  final Color accent;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color.alphaBlend(
              accent.withValues(alpha: isDark ? 0.26 : 0.20),
              surface,
            ),
            surface,
          ],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            color: isDark
                ? Colors.white.withValues(alpha: 0.92)
                : accent.withValues(alpha: 0.95),
            fontSize: 26,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

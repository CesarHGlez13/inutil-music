import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../providers/music_providers.dart';
import '../providers/taste_profile_provider.dart';
import 'source_image.dart';

class _ArtistCandidate {
  const _ArtistCandidate({
    required this.name,
    this.thumbnailUrl,
  });

  final String name;
  final String? thumbnailUrl;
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

class _TasteOnboardingSheetState extends ConsumerState<TasteOnboardingSheet> {
  static const int _minGenrePicks = 3;

  int _step = 0; // 0 = Genres, 1 = Artists
  final Set<String> _selectedGenres = <String>{};
  final Set<String> _selectedArtists = <String>{};
  final TextEditingController _artistSearchCtrl = TextEditingController();
  Timer? _searchDebounce;
  int _searchSeq = 0;
  bool _searchingArtists = false;
  bool _saving = false;
  List<_ArtistCandidate> _liveArtistResults = const <_ArtistCandidate>[];

  @override
  void initState() {
    super.initState();
    final existing = ref.read(tasteProfileProvider);
    _selectedGenres.addAll(existing.genres);
    _selectedArtists.addAll(existing.artists);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _artistSearchCtrl.dispose();
    super.dispose();
  }

  List<_ArtistCandidate> _suggestedArtistsForSelectedGenres() {
    final seen = <String>{};
    final out = <_ArtistCandidate>[];
    final sourceGenres = _selectedGenres.isNotEmpty
        ? kInutixTasteGenres.where((g) => _selectedGenres.contains(g.id))
        : kInutixTasteGenres.take(4);
    for (final g in sourceGenres) {
      for (final name in g.suggestedArtists) {
        if (seen.add(name.toLowerCase())) {
          out.add(_ArtistCandidate(name: name));
        }
      }
    }
    return out;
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
            .map(
              (a) => _ArtistCandidate(
                name: a.name,
                thumbnailUrl: a.thumbnailUrl,
              ),
            )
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

    final bgColor = isDark ? visual.scaffoldDark : colors.surface;
    final cardSurface = isDark ? visual.surfaceDark : colors.surfaceContainerLow;
    final accent = visual.primaryAccent;
    final ctaFg = accent.computeLuminance() > 0.36
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final cardRadius = appCardRadiusFor(context);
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
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top bar: segmented progress + Back + Skip
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 260),
                            height: 3.5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              color: accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 260),
                            height: 3.5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              color: _step >= 1
                                  ? accent
                                  : colors.onSurface.withValues(alpha: 0.14),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (_step == 1)
                          IconButton(
                            onPressed: () => setState(() => _step = 0),
                            icon: const Icon(Icons.arrow_back_rounded),
                            tooltip: spanish ? 'Atrás' : 'Back',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 36,
                              height: 36,
                            ),
                          )
                        else
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(chipRadius),
                              ),
                              child: Text(
                                spanish ? 'TU PERFIL MUSICAL' : 'YOUR TASTE',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 11,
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
                              fontWeight: FontWeight.w600,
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
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                        color: AppColors.contentTitleFor(context),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _step == 0
                          ? (spanish
                                ? 'Selecciona al menos $_minGenrePicks géneros para armar tu inicio y precargar tus tendencias.'
                                : 'Pick at least $_minGenrePicks genres to tailor your Home and preload trends.')
                          : (spanish
                                ? 'Toca los que más escuchas o busca cualquiera. Puedes cambiarlo después en Ajustes.'
                                : 'Tap your favorites or search any artist. You can edit this anytime in Settings.'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),

              // Body content
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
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

              // Bottom CTA bar
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: BoxDecoration(
                  color: bgColor,
                  border: Border(
                    top: BorderSide(
                      color: colors.outlineVariant.withValues(
                        alpha: isDark ? 0.20 : 0.35,
                      ),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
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
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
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
                                        }
                                      : null)
                                : (canConfirm ? _finish : null)),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: ctaFg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(chipRadius),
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
                          : Text(
                              _step == 0
                                  ? (spanish ? 'Continuar' : 'Continue')
                                  : (widget.isEditingExisting
                                        ? (spanish
                                              ? 'Guardar gustos'
                                              : 'Save taste')
                                        : (spanish
                                              ? 'Personalizar Inutix'
                                              : 'Personalize Inutix')),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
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
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 2.05,
      ),
      itemCount: kInutixTasteGenres.length,
      itemBuilder: (context, index) {
        final genre = kInutixTasteGenres[index];
        final selected = _selectedGenres.contains(genre.id);
        final fill = selected
            ? Color.alphaBlend(
                genre.accentColor.withValues(alpha: isDark ? 0.24 : 0.18),
                cardSurface,
              )
            : cardSurface;
        final borderColor = selected
            ? genre.accentColor
            : colors.outlineVariant.withValues(alpha: isDark ? 0.25 : 0.45);
        return AnimatedScale(
          scale: selected ? 0.985 : 1.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: Material(
            color: fill,
            borderRadius: BorderRadius.circular(cardRadius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('taste-genre-${genre.id}'),
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  if (selected) {
                    _selectedGenres.remove(genre.id);
                  } else {
                    _selectedGenres.add(genre.id);
                  }
                });
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(cardRadius),
                  border: Border.all(
                    color: borderColor,
                    width: selected ? 1.6 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: genre.accentColor.withValues(
                          alpha: selected ? 0.28 : 0.14,
                        ),
                      ),
                      child: Icon(
                        selected ? Icons.check_rounded : genre.icon,
                        size: 18,
                        color: genre.accentColor,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        genre.label(spanish: spanish),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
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
        const SizedBox(height: 8),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 12,
              crossAxisSpacing: 10,
              childAspectRatio: 0.88,
            ),
            itemCount: candidates.length,
            itemBuilder: (context, index) {
              final artist = candidates[index];
              final selected = _selectedArtists.contains(artist.name);
              final initial = artist.name.isNotEmpty
                  ? artist.name[0].toUpperCase()
                  : '♪';
              return GestureDetector(
                key: ValueKey('taste-artist-${artist.name}'),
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
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? accent
                              : colors.outlineVariant.withValues(
                                  alpha: isDark ? 0.28 : 0.45,
                                ),
                          width: selected ? 2.4 : 1.0,
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          ClipOval(
                            child: SizedBox.square(
                              dimension: 68,
                              child: artist.thumbnailUrl != null &&
                                      artist.thumbnailUrl!.trim().isNotEmpty
                                  ? SourceImage(
                                      source: artist.thumbnailUrl,
                                      fit: BoxFit.cover,
                                      cacheWidth: 180,
                                      fallback: _ArtistInitialCircle(
                                        initial: initial,
                                        surface: cardSurface,
                                        accent: accent,
                                      ),
                                    )
                                  : _ArtistInitialCircle(
                                      initial: initial,
                                      surface: cardSurface,
                                      accent: accent,
                                    ),
                            ),
                          ),
                          if (selected)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: accent,
                                  border: Border.all(
                                    color: isDark
                                        ? Colors.black
                                        : Colors.white,
                                    width: 1.6,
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
                    const SizedBox(height: 6),
                    Text(
                      artist.name,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: selected
                            ? accent
                            : AppColors.contentTitleFor(context),
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ArtistInitialCircle extends StatelessWidget {
  const _ArtistInitialCircle({
    required this.initial,
    required this.surface,
    required this.accent,
  });

  final String initial;
  final Color surface;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: surface,
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            color: accent,
            fontSize: 24,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}

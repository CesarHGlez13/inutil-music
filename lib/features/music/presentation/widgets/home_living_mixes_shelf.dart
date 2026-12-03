import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/app_shared_widgets.dart';
import '../../../../core/widgets/horizontal_shelf_scroll_behavior.dart';
import '../../../../services/recommendations/inutix_living_mixes.dart';
import '../../../../services/youtube_music/innertube_search_service.dart';
import '../../domain/entities/local_track.dart';
import '../providers/music_providers.dart';
import '../providers/player/related_radio_queue_extender.dart';
import 'source_image.dart';

/// Editorial "Hecho para ti" living mixes shelf on Home:
/// - **En repetición** (On Repeat)
/// - **Descubrimiento semanal** (Discover Weekly)
/// - **Tu Mix Diario** (Daily Blend)
/// - **Mix Sin Conexión** (Offline Mixtape)
///
/// Each card supports 1-tap instant Play or opening the full mix preview sheet
/// with ordered Play, Shuffle Play, and per-track selection.
class HomeLivingMixesShelf extends ConsumerWidget {
  const HomeLivingMixesShelf({
    super.key,
    required this.historyTracks,
    required this.libraryTracks,
    required this.recommendations,
    required this.onOpenPlayer,
    this.titleOverride,
  });

  final List<LocalTrack> historyTracks;
  final List<LocalTrack> libraryTracks;
  final List<HomeRecommendationSection> recommendations;
  final VoidCallback onOpenPlayer;
  final String? titleOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';
    final mixes = buildInutixLivingMixes(
      historyTracks: historyTracks,
      libraryTracks: libraryTracks,
      recommendations: recommendations,
      spanish: spanish,
    );
    if (mixes.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      key: const ValueKey('home-living-mixes-shelf'),
      padding: const EdgeInsets.only(top: appTabFirstSectionTopGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: appTabTitleHorizontalPadding,
            ),
            child: AppSectionTitle(
              titleOverride ?? (spanish ? 'Hecho para ti' : 'Made for you'),
              key: const ValueKey('home-section-title-living-mixes'),
            ),
          ),
          const SizedBox(height: appSectionTitleGap),
          SizedBox(
            height: 214,
            child: HorizontalShelfScroll(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: appTabTitleHorizontalPadding,
                ),
                itemCount: mixes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final mix = mixes[index];
                  return _LivingMixCard(
                    mix: mix,
                    onTap: () => _LivingMixDetailSheet.show(
                      context,
                      mix: mix,
                      onPlayTrack: (item, {bool shuffled = false}) =>
                          _startLivingMixPlayback(
                            ref,
                            mix: mix,
                            selected: item,
                            shuffled: shuffled,
                            onOpenPlayer: onOpenPlayer,
                          ),
                    ),
                    onQuickPlay: () {
                      HapticFeedback.selectionClick();
                      _startLivingMixPlayback(
                        ref,
                        mix: mix,
                        selected: mix.items.first,
                        shuffled: false,
                        onOpenPlayer: onOpenPlayer,
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _startLivingMixPlayback(
  WidgetRef ref, {
  required InutixLivingMix mix,
  required RecommendationPlaybackItem selected,
  required bool shuffled,
  required VoidCallback onOpenPlayer,
}) {
  if (mix.items.isEmpty) return;
  final player = ref.read(playerControllerProvider.notifier);

  if (mix.isOfflineOnly) {
    final localQueue = mix.items
        .map((e) => e.localTrack)
        .whereType<LocalTrack>()
        .toList(growable: false);
    if (localQueue.isEmpty) return;
    final startTrack = shuffled
        ? localQueue[math.Random().nextInt(localQueue.length)]
        : (selected.localTrack ?? localQueue.first);
    if (shuffled) {
      player.setShuffleEnabled(true);
    }
    final future = player.playLocal(
      startTrack,
      queue: localQueue,
      useNativeQueue: false,
      queueSourceId: mix.id,
    );
    onOpenPlayer();
    unawaited(future);
    return;
  }

  final startItem = shuffled
      ? mix.items[math.Random().nextInt(mix.items.length)]
      : selected;
  if (shuffled) {
    player.setShuffleEnabled(true);
  }

  RecommendationQueueExtender? queueExtender;
  final service = ref.read(youtubeMusicSearchProvider);
  if (service is YouTubeMusicRelated) {
    String? seedVideoId = relatedRadioVideoId(startItem);
    if (seedVideoId == null) {
      for (final entry in mix.items) {
        final candidate = relatedRadioVideoId(entry);
        if (candidate != null) {
          seedVideoId = candidate;
          break;
        }
      }
    }
    if (seedVideoId != null) {
      queueExtender = buildRelatedRadioQueueExtender(
        related: service as YouTubeMusicRelated,
        seedVideoId: seedVideoId,
        initialQueue: mix.items,
      );
    } else {
      queueExtender = buildMetadataRelatedRadioQueueExtender(
        search: service,
        related: service as YouTubeMusicRelated,
        selected: startItem,
        initialQueue: mix.items,
      );
    }
  }

  final future = player.playRecommendation(
    startItem,
    queue: mix.items,
    queueSourceId: 'home-${mix.id}',
    queueExtender: queueExtender,
  );
  onOpenPlayer();
  unawaited(future);
}

({List<Color> gradient, Color badgeColor, IconData icon}) _mixStyle(
  InutixLivingMixKind kind,
  Color primaryAccent,
) => switch (kind) {
  InutixLivingMixKind.onRepeat => (
    gradient: const <Color>[Color(0xFF7B1FA2), Color(0xFF1F1033)],
    badgeColor: const Color(0xFFE040FB),
    icon: Icons.repeat_rounded,
  ),
  InutixLivingMixKind.discoverWeekly => (
    gradient: const <Color>[Color(0xFF00796B), Color(0xFF0A2422)],
    badgeColor: const Color(0xFF1DE9B6),
    icon: Icons.auto_awesome_rounded,
  ),
  InutixLivingMixKind.dailyBlend => (
    gradient: <Color>[
      Color.lerp(primaryAccent, const Color(0xFFFF6D00), 0.35)!,
      const Color(0xFF1A1412),
    ],
    badgeColor: primaryAccent,
    icon: Icons.bolt_rounded,
  ),
  InutixLivingMixKind.offlineMixtape => (
    gradient: const <Color>[Color(0xFF1565C0), Color(0xFF0B1C33)],
    badgeColor: const Color(0xFF64B5F6),
    icon: Icons.offline_pin_rounded,
  ),
};

class _LivingMixCard extends StatelessWidget {
  const _LivingMixCard({
    required this.mix,
    required this.onTap,
    required this.onQuickPlay,
  });

  final InutixLivingMix mix;
  final VoidCallback onTap;
  final VoidCallback onQuickPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = appVisualThemeFor(context);
    final style = _mixStyle(mix.kind, visual.primaryAccent);
    final radius = appArtworkRadiusFor(context).clamp(14.0, 22.0);

    return SizedBox(
      width: 168,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('living-mix-card-${mix.kind.name}'),
          onTap: onTap,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: style.gradient,
              ),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
                width: 0.8,
              ),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.all(11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 2x2 collage or hero cover
                      SizedBox(
                        height: 112,
                        width: double.infinity,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(11),
                          child: _MixCollageArtwork(
                            covers: mix.collageCovers,
                            fallbackIcon: style.icon,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: style.badgeColor.withValues(alpha: 0.24),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  style.icon,
                                  size: 11,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  mix.badge,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        mix.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        mix.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white.withValues(alpha: 0.76),
                          fontSize: 11,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  right: 16,
                  top: 86,
                  child: Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    elevation: 4,
                    child: InkWell(
                      key: ValueKey('living-mix-play-${mix.kind.name}'),
                      customBorder: const CircleBorder(),
                      onTap: onQuickPlay,
                      child: const SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.black,
                          size: 21,
                        ),
                      ),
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

class _MixCollageArtwork extends StatelessWidget {
  const _MixCollageArtwork({
    required this.covers,
    required this.fallbackIcon,
  });

  final List<String> covers;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: Colors.black.withValues(alpha: 0.25),
      child: Center(
        child: Icon(fallbackIcon, color: Colors.white70, size: 28),
      ),
    );
    if (covers.isEmpty) {
      return placeholder;
    }
    if (covers.length < 4) {
      return SourceImage(
        source: covers.first,
        fit: BoxFit.cover,
        cacheWidth: 320,
        fallback: placeholder,
      );
    }
    final tileFallback = ColoredBox(
      color: Colors.black.withValues(alpha: 0.2),
    );
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: SourceImage(
                  source: covers[0],
                  fit: BoxFit.cover,
                  cacheWidth: 180,
                  fallback: tileFallback,
                ),
              ),
              Expanded(
                child: SourceImage(
                  source: covers[1],
                  fit: BoxFit.cover,
                  cacheWidth: 180,
                  fallback: tileFallback,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: SourceImage(
                  source: covers[2],
                  fit: BoxFit.cover,
                  cacheWidth: 180,
                  fallback: tileFallback,
                ),
              ),
              Expanded(
                child: SourceImage(
                  source: covers[3],
                  fit: BoxFit.cover,
                  cacheWidth: 180,
                  fallback: tileFallback,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LivingMixDetailSheet extends ConsumerWidget {
  const _LivingMixDetailSheet({
    required this.mix,
    required this.onPlayTrack,
  });

  final InutixLivingMix mix;
  final void Function(RecommendationPlaybackItem item, {bool shuffled})
  onPlayTrack;

  static Future<void> show(
    BuildContext context, {
    required InutixLivingMix mix,
    required void Function(RecommendationPlaybackItem item, {bool shuffled})
    onPlayTrack,
  }) {
    HapticFeedback.selectionClick();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          _LivingMixDetailSheet(mix: mix, onPlayTrack: onPlayTrack),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    final visual = appVisualThemeFor(context);
    final strings = ref.watch(appStringsProvider);
    final spanish = strings.language != 'en';
    final style = _mixStyle(mix.kind, visual.primaryAccent);

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.48,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Material(
          color: isDark ? visual.surfaceDark : colors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: style.gradient,
                  ),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(26),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        SizedBox(
                          width: 74,
                          height: 74,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: _MixCollageArtwork(
                              covers: mix.collageCovers,
                              fallbackIcon: style.icon,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mix.badge,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                mix.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${mix.subtitle} · ${mix.items.length} ${spanish ? 'canciones' : 'tracks'}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            key: const ValueKey('living-mix-sheet-play'),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                            ),
                            onPressed: () {
                              Navigator.of(context).pop();
                              onPlayTrack(mix.items.first, shuffled: false);
                            },
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(strings.play),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            key: const ValueKey('living-mix-sheet-shuffle'),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.16,
                              ),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () {
                              Navigator.of(context).pop();
                              onPlayTrack(mix.items.first, shuffled: true);
                            },
                            icon: const Icon(Icons.shuffle_rounded),
                            label: Text(spanish ? 'Aleatorio' : 'Shuffle'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  itemCount: mix.items.length,
                  itemBuilder: (context, index) {
                    final item = mix.items[index];
                    final cover =
                        item.localTrack?.thumbnailPath ??
                        item.track.thumbnailUrl ??
                        item.track.catalogThumbnailUrl;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 46,
                          height: 46,
                          child: cover != null && cover.isNotEmpty
                              ? SourceImage(
                                  source: cover,
                                  fit: BoxFit.cover,
                                  cacheWidth: 120,
                                  fallback: ColoredBox(
                                    color: colors.surfaceContainerHighest,
                                    child: const Icon(Icons.music_note_rounded),
                                  ),
                                )
                              : ColoredBox(
                                  color: colors.surfaceContainerHighest,
                                  child: const Icon(Icons.music_note_rounded),
                                ),
                        ),
                      ),
                      title: Text(
                        item.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        item.track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      trailing: item.localTrack != null
                          ? Icon(
                              Icons.offline_pin_rounded,
                              size: 16,
                              color: visual.primaryAccent,
                            )
                          : null,
                      onTap: () {
                        Navigator.of(context).pop();
                        onPlayTrack(item, shuffled: false);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

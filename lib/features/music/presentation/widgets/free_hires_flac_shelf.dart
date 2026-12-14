import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/hires/free_hires_audio_service.dart';
import '../providers/music_providers.dart';

final freeHiResAudioServiceProvider = Provider<FreeHiResAudioService>(
  (ref) => FreeHiResAudioService(),
);

/// Sleek horizontal shelf of verified, free, legal Lossless FLAC radio channels
/// (Radio Paradise 16-bit/44.1 kHz) plus 1-tap access to the public Internet
/// Archive 16-bit/24-bit FLAC explorer.
class FreeHiResFlacRadioShelf extends ConsumerStatefulWidget {
  const FreeHiResFlacRadioShelf({
    super.key,
    required this.onOpenPlayer,
    this.isLight = false,
    this.accentColor = const Color(0xFF00D1B2),
  });

  final VoidCallback onOpenPlayer;
  final bool isLight;
  final Color accentColor;

  @override
  ConsumerState<FreeHiResFlacRadioShelf> createState() =>
      _FreeHiResFlacRadioShelfState();
}

class _FreeHiResFlacRadioShelfState
    extends ConsumerState<FreeHiResFlacRadioShelf> {
  String? _loadingStationId;

  Future<void> _playStation(FreeHiResStation station) async {
    if (_loadingStationId != null) return;
    HapticFeedback.selectionClick();
    setState(() => _loadingStationId = station.id);
    try {
      final service = ref.read(freeHiResAudioServiceProvider);
      final nowPlaying = await service
          .fetchRadioParadiseNowPlaying(station.channelId)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      final track = service.buildStationTrack(station, nowPlaying: nowPlaying);
      await ref
          .read(playerControllerProvider.notifier)
          .playRemote(
            track,
            queue: [track],
            initialQueueIndex: 0,
            queueSourceId: 'hires-radio:${station.id}',
          );
      if (mounted) widget.onOpenPlayer();
    } finally {
      if (mounted) setState(() => _loadingStationId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final ink = widget.isLight ? const Color(0xFF111116) : Colors.white;
    final subInk = widget.isLight
        ? const Color(0xFF636366)
        : Colors.white.withValues(alpha: 0.62);
    final cardBg = widget.isLight
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF141418);
    final border = widget.isLight
        ? Colors.black.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.09);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.choose(
                        'Audio Lossless FLAC Gratis',
                        'Free Lossless FLAC Audio',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.choose(
                        'Streams FLAC verificados 16/44.1 y archivo abierto 24-bit',
                        'Verified 16/44.1 FLAC streams & open 24-bit archive',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: subInk, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                key: const ValueKey('free-hires-archive-button'),
                onPressed: () => showFreeArchiveFlacExplorerSheet(
                  context,
                  ref,
                  onOpenPlayer: widget.onOpenPlayer,
                  isLight: widget.isLight,
                ),
                icon: Icon(
                  Icons.graphic_eq_rounded,
                  size: 16,
                  color: widget.accentColor,
                ),
                label: Text(
                  strings.choose('Archivo 24-bit', '24-bit Archive'),
                  style: TextStyle(
                    color: widget.accentColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 112,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            itemCount: FreeHiResAudioService.radioParadiseStations.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final station =
                  FreeHiResAudioService.radioParadiseStations[index];
              final busy = _loadingStationId == station.id;
              final stationColor = Color(station.accentHex);
              return Material(
                key: ValueKey('hires-station-${station.id}'),
                color: cardBg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => unawaited(_playStation(station)),
                  child: SizedBox(
                    width: 210,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: stationColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  station.formatBadge,
                                  style: TextStyle(
                                    color: stationColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (busy)
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: stationColor,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.play_circle_fill_rounded,
                                  size: 22,
                                  color: stationColor,
                                ),
                            ],
                          ),
                          const Spacer(),
                          Text(
                            station.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            station.tagline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: subInk, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

Future<void> showFreeArchiveFlacExplorerSheet(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback onOpenPlayer,
  bool isLight = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => _FreeArchiveFlacExplorerSheet(
      onOpenPlayer: onOpenPlayer,
      isLight: isLight,
    ),
  );
}

class _FreeArchiveFlacExplorerSheet extends ConsumerStatefulWidget {
  const _FreeArchiveFlacExplorerSheet({
    required this.onOpenPlayer,
    required this.isLight,
  });

  final VoidCallback onOpenPlayer;
  final bool isLight;

  @override
  ConsumerState<_FreeArchiveFlacExplorerSheet> createState() =>
      _FreeArchiveFlacExplorerSheetState();
}

class _FreeArchiveFlacExplorerSheetState
    extends ConsumerState<_FreeArchiveFlacExplorerSheet> {
  final _queryCtrl = TextEditingController();
  List<ArchiveFlacRelease> _results = const [];
  bool _searching = true;
  String? _loadingReleaseId;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_search('jazz OR acoustic OR symphony'));
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    setState(() {
      _searching = true;
      _error = null;
    });
    final items = await ref
        .read(freeHiResAudioServiceProvider)
        .searchArchiveFlac(query);
    if (!mounted) return;
    setState(() {
      _results = items;
      _searching = false;
      if (items.isEmpty) {
        _error = ref
            .read(appStringsProvider)
            .choose(
              'Sin resultados FLAC públicos para esa búsqueda.',
              'No public FLAC results for that query.',
            );
      }
    });
  }

  Future<void> _playRelease(ArchiveFlacRelease release) async {
    if (_loadingReleaseId != null) return;
    setState(() => _loadingReleaseId = release.identifier);
    try {
      final tracks = await ref
          .read(freeHiResAudioServiceProvider)
          .loadArchiveFlacTracks(release);
      if (!mounted) return;
      if (tracks.isEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              ref
                  .read(appStringsProvider)
                  .choose(
                    'Este lanzamiento no expone archivos .flac directos.',
                    'This release does not expose direct .flac files.',
                  ),
            ),
          ),
        );
        return;
      }
      await ref
          .read(playerControllerProvider.notifier)
          .playRemote(
            tracks.first,
            queue: tracks,
            initialQueueIndex: 0,
            queueSourceId: 'archive-flac:${release.identifier}',
          );
      if (mounted) {
        Navigator.of(context).pop();
        widget.onOpenPlayer();
      }
    } finally {
      if (mounted) setState(() => _loadingReleaseId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final bg = widget.isLight
        ? const Color(0xFFF2F2F7)
        : const Color(0xFF141418);
    final card = widget.isLight
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF1D1D24);
    final ink = widget.isLight ? const Color(0xFF111116) : Colors.white;
    final sub = widget.isLight
        ? const Color(0xFF636366)
        : Colors.white.withValues(alpha: 0.65);

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.82,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: sub.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.choose(
                          'Archivo Público Hi-Res FLAC',
                          'Public Hi-Res FLAC Archive',
                        ),
                        style: TextStyle(
                          color: ink,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        strings.choose(
                          'Internet Archive · Grabaciones legales 16-bit y 24-bit FLAC',
                          'Internet Archive · Legal 16-bit & 24-bit FLAC recordings',
                        ),
                        style: TextStyle(color: sub, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: sub),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: TextField(
              controller: _queryCtrl,
              style: TextStyle(color: ink),
              textInputAction: TextInputAction.search,
              onSubmitted: _search,
              decoration: InputDecoration(
                hintText: strings.choose(
                  'Buscar conciertos o álbumes FLAC (ej. jazz, classical, rock)',
                  'Search FLAC concerts or albums (e.g. jazz, classical, rock)',
                ),
                hintStyle: TextStyle(color: sub, fontSize: 13),
                filled: true,
                fillColor: card,
                prefixIcon: Icon(Icons.search_rounded, color: sub),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: _searching
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: sub),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    itemCount: _results.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final release = _results[index];
                      final busy = _loadingReleaseId == release.identifier;
                      return Material(
                        color: card,
                        borderRadius: BorderRadius.circular(14),
                        child: ListTile(
                          onTap: () => unawaited(_playRelease(release)),
                          leading: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF00D1B2,
                              ).withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.album_rounded,
                              color: Color(0xFF00D1B2),
                            ),
                          ),
                          title: Text(
                            release.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            '${release.creator} · FLAC',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: sub, fontSize: 12),
                          ),
                          trailing: busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  Icons.play_arrow_rounded,
                                  color: ink.withValues(alpha: 0.8),
                                ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

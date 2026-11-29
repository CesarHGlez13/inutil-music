import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dialog.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../core/widgets/liquid_glass_surface.dart';
import '../../../../services/storage/library_csv_import_service.dart';
import '../../../../services/storage/library_csv_service.dart';
import '../providers/music_providers.dart';
import 'library_csv_import_dialog.dart';

/// Hook opcional para pruebas de widget que reemplaza la descarga HTTP de Spotify
/// con HTML local determinista sin tocar el código de análisis real.
@visibleForTesting
Future<String> Function(Uri embedUri)? debugSpotifyEmbedHtmlOverride;

/// Muestra el diálogo modal de importación de playlists de Spotify, archivos CSV
/// (Exportify / Soundiiz) y listas en texto libre, integrado con el tema,
/// acento, formas y modo de superficie activo de Inutix Music.
Future<void> showInutilSpotifyImportDialog(
  BuildContext context,
  WidgetRef ref,
) {
  final theme = Theme.of(context);
  final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cerrar importador de Spotify',
    barrierColor: AppColors.dialogBarrierForTheme(
      theme.colorScheme,
      backgroundMode: surfaceMode,
    ),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _InutilSpotifyImportModal(
        parentContext: context,
        parentRef: ref,
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _ImportModalTheme {
  const _ImportModalTheme({
    required this.theme,
    required this.colors,
    required this.isDark,
    required this.isMonochromeWhite,
    required this.visual,
    required this.surfaceMode,
    required this.accent,
    required this.onAccent,
    required this.dialogSurface,
    required this.headerSurface,
    required this.cardSurface,
    required this.inputFill,
    required this.listSurface,
    required this.badgeFill,
    required this.badgeBorder,
    required this.chipFill,
    required this.dialogBorder,
    required this.borderColor,
    required this.dialogElevation,
    required this.dialogShadowColor,
    required this.dialogRadius,
    required this.cardRadius,
    required this.artworkRadius,
    required this.chipRadius,
  });

  factory _ImportModalTheme.of(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final surfaceMode = AppColors.surfaceBackgroundModeFor(context);
    final rawAccent =
        theme.extension<AppAccentTheme>()?.accent ?? visual.matchingAccent;
    final accentEnum =
        rawAccent == AppAccent.white && visual == AppVisualTheme.spotifyOled
        ? AppAccent.green
        : rawAccent;
    final isMonochromeWhite =
        isDark &&
        rawAccent == AppAccent.white &&
        visual != AppVisualTheme.spotifyOled;
    final accentColor = colors.primary;

    final cardRadius = appCardRadiusFor(context);
    final dialogRadius = (cardRadius + 8).clamp(16.0, 28.0);
    final artworkRadius = appArtworkRadiusFor(context);
    final chipRadius = appChipRadiusFor(context);

    final baseDialog = isDark ? visual.surfaceDark : colors.surface;
    final baseCard = isDark
        ? Color.lerp(visual.surfaceDark, visual.surfaceElevatedDark, 0.55)!
        : colors.surfaceContainerLow;
    final baseRecessed = isDark
        ? visual.scaffoldDark
        : colors.surfaceContainerLowest;

    final Color dialogSurface;
    final Color dialogBorder;
    final Color cardSurface;
    final Color inputFill;
    final Color listSurface;
    final Color borderColor;

    if (surfaceMode.isLiquidGlass) {
      dialogSurface = AppColors.dialogSurfaceForTheme(
        accentEnum,
        colors,
        backgroundMode: surfaceMode,
      );
      dialogBorder = AppColors.dialogBorderForTheme(
        accentEnum,
        colors,
        backgroundMode: surfaceMode,
      );
      cardSurface = AppColors.cardSurfaceFor(context);
      inputFill = AppColors.inputSurfaceFor(context);
      listSurface = baseRecessed.withValues(alpha: 0.68);
      borderColor = dialogBorder;
    } else if (surfaceMode == SurfaceBackgroundMode.transparent) {
      dialogSurface =
          (isMonochromeWhite
                  ? baseDialog
                  : Color.alphaBlend(
                      accentColor.withValues(alpha: isDark ? 0.06 : 0.05),
                      baseDialog,
                    ))
              .withValues(alpha: isDark ? 0.78 : 0.84);
      dialogBorder = isMonochromeWhite
          ? Colors.white.withValues(alpha: 0.12)
          : AppColors.dialogBorderForTheme(
              accentEnum,
              colors,
              backgroundMode: surfaceMode,
            );
      cardSurface = isMonochromeWhite
          ? visual.surfaceElevatedDark.withValues(alpha: 0.72)
          : AppColors.cardSurfaceFor(context);
      inputFill = isMonochromeWhite
          ? visual.scaffoldDark.withValues(alpha: 0.78)
          : AppColors.inputSurfaceFor(context);
      listSurface =
          (isMonochromeWhite
                  ? baseRecessed
                  : Color.alphaBlend(
                      accentColor.withValues(alpha: isDark ? 0.04 : 0.03),
                      baseRecessed,
                    ))
              .withValues(alpha: 0.68);
      borderColor = isMonochromeWhite
          ? Colors.white.withValues(alpha: 0.08)
          : dialogBorder;
    } else {
      dialogSurface = isMonochromeWhite
          ? baseDialog
          : Color.alphaBlend(
              accentColor.withValues(alpha: isDark ? 0.045 : 0.04),
              baseDialog,
            );
      dialogBorder = isMonochromeWhite
          ? Colors.white.withValues(alpha: visual.isPureBlack ? 0.10 : 0.08)
          : AppColors.dialogBorderForTheme(
              accentEnum,
              colors,
              backgroundMode: surfaceMode,
            );
      cardSurface = isMonochromeWhite
          ? baseCard
          : Color.alphaBlend(
              accentColor.withValues(alpha: isDark ? 0.055 : 0.045),
              baseCard,
            );
      inputFill = isDark
          ? (isMonochromeWhite
                ? baseRecessed
                : Color.alphaBlend(
                    accentColor.withValues(alpha: 0.04),
                    baseRecessed,
                  ))
          : AppColors.inputSurfaceFor(context);
      listSurface = isMonochromeWhite
          ? baseRecessed
          : Color.alphaBlend(
              accentColor.withValues(alpha: isDark ? 0.03 : 0.03),
              baseRecessed,
            );
      borderColor = isMonochromeWhite
          ? Colors.white.withValues(alpha: visual.isPureBlack ? 0.07 : 0.06)
          : AppColors.cardBorderFor(context);
    }

    final badgeFill = isMonochromeWhite
        ? visual.surfaceElevatedDark.withValues(
            alpha: surfaceMode.usesBackdrop ? 0.78 : 1.0,
          )
        : Color.alphaBlend(
            accentColor.withValues(alpha: isDark ? 0.16 : 0.11),
            cardSurface,
          );
    final badgeBorder = isMonochromeWhite
        ? Colors.white.withValues(alpha: 0.18)
        : accentColor.withValues(alpha: 0.42);
    final chipFill = isMonochromeWhite
        ? visual.chipDark.withValues(alpha: 0.82)
        : Color.alphaBlend(
            accentColor.withValues(alpha: isDark ? 0.08 : 0.06),
            colors.surfaceContainerHighest,
          ).withValues(alpha: isDark ? 0.65 : 0.75);

    final onAccent =
        ThemeData.estimateBrightnessForColor(accentColor) == Brightness.dark
        ? Colors.white
        : const Color(0xFF111214);

    return _ImportModalTheme(
      theme: theme,
      colors: colors,
      isDark: isDark,
      isMonochromeWhite: isMonochromeWhite,
      visual: visual,
      surfaceMode: surfaceMode,
      accent: accentColor,
      onAccent: onAccent,
      dialogSurface: dialogSurface,
      headerSurface: Colors.transparent,
      cardSurface: cardSurface,
      inputFill: inputFill,
      listSurface: listSurface,
      badgeFill: badgeFill,
      badgeBorder: badgeBorder,
      chipFill: chipFill,
      dialogBorder: dialogBorder,
      borderColor: borderColor,
      dialogElevation: surfaceMode.usesBackdrop
          ? 0
          : (theme.dialogTheme.elevation ?? (isDark ? 18 : 8)),
      dialogShadowColor: surfaceMode.usesBackdrop
          ? Colors.transparent
          : (theme.dialogTheme.shadowColor ??
                Colors.black.withValues(alpha: isDark ? 0.45 : 0.25)),
      dialogRadius: dialogRadius,
      cardRadius: cardRadius,
      artworkRadius: artworkRadius,
      chipRadius: chipRadius,
    );
  }

  final ThemeData theme;
  final ColorScheme colors;
  final bool isDark;
  final bool isMonochromeWhite;
  final AppVisualTheme visual;
  final SurfaceBackgroundMode surfaceMode;
  final Color accent;
  final Color onAccent;
  final Color dialogSurface;
  final Color headerSurface;
  final Color cardSurface;
  final Color inputFill;
  final Color listSurface;
  final Color badgeFill;
  final Color badgeBorder;
  final Color chipFill;
  final Color dialogBorder;
  final Color borderColor;
  final double dialogElevation;
  final Color dialogShadowColor;
  final double dialogRadius;
  final double cardRadius;
  final double artworkRadius;
  final double chipRadius;

  Color get textPrimary => colors.onSurface;
  Color get textSecondary => colors.onSurfaceVariant;
  Color get errorColor => colors.error;

  BoxDecoration cardDecoration({Color? accentBorder}) {
    return BoxDecoration(
      color: cardSurface,
      borderRadius: BorderRadius.circular(cardRadius),
      border: Border.all(
        color: accentBorder ?? borderColor,
        width: accentBorder != null ? 1.2 : 1.0,
      ),
    );
  }

  InputDecoration inputDecoration({
    String? hintText,
    String? labelText,
    Widget? prefixIcon,
    Widget? suffixIcon,
    bool isDense = false,
    EdgeInsetsGeometry? contentPadding,
    double? radius,
  }) {
    final borderRadius = BorderRadius.circular(radius ?? cardRadius);
    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      isDense: isDense,
      hintStyle: theme.textTheme.bodyMedium?.copyWith(
        color: textSecondary.withValues(alpha: 0.72),
        fontSize: 13,
      ),
      labelStyle: theme.textTheme.bodySmall?.copyWith(
        color: textSecondary,
        fontSize: 12.5,
      ),
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: inputFill,
      contentPadding:
          contentPadding ??
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: borderRadius,
        borderSide: BorderSide(color: borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: borderRadius,
        borderSide: BorderSide(color: accent, width: 1.5),
      ),
    );
  }
}

class _SpotifyParsedTrack {
  const _SpotifyParsedTrack({
    required this.title,
    required this.artist,
    required this.artists,
    required this.durationMs,
    required this.uri,
  });

  final String title;
  final String artist;
  final List<String> artists;
  final int durationMs;
  final String uri;

  String get formattedDuration {
    if (durationMs <= 0) return '--:--';
    final totalSeconds = durationMs ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _SpotifyParsedEntity {
  const _SpotifyParsedEntity({
    required this.id,
    required this.type,
    required this.title,
    required this.coverUrl,
    required this.tracks,
  });

  final String id;
  final String type;
  final String title;
  final String? coverUrl;
  final List<_SpotifyParsedTrack> tracks;
}

class _InutilSpotifyImportModal extends ConsumerStatefulWidget {
  const _InutilSpotifyImportModal({
    required this.parentContext,
    required this.parentRef,
  });

  final BuildContext parentContext;
  final WidgetRef parentRef;

  @override
  ConsumerState<_InutilSpotifyImportModal> createState() =>
      _InutilSpotifyImportModalState();
}

class _InutilSpotifyImportModalState
    extends ConsumerState<_InutilSpotifyImportModal> {
  int _selectedTab = 0;

  // Tab 0: Enlace de Spotify
  final TextEditingController _spotifyUrlController = TextEditingController();
  final TextEditingController _spotifyPlaylistNameController =
      TextEditingController();
  bool _analyzingSpotify = false;
  bool _clipboardDetected = false;
  String? _spotifyError;
  _SpotifyParsedEntity? _parsedSpotify;
  final Set<int> _deselectedTracks = <int>{};

  // Tab 1: Archivo CSV
  bool _pickingCsv = false;
  String? _csvError;

  // Tab 2: Texto Libre
  final TextEditingController _freeTextPlaylistController =
      TextEditingController(text: 'Mi Playlist Importada');
  final TextEditingController _freeTextLinesController =
      TextEditingController();
  String? _freeTextError;

  // Estado compartido de importación activa en este diálogo
  bool _importStartedHere = false;

  @override
  void initState() {
    super.initState();
    unawaited(_prefillSpotifyFromClipboard());
  }

  Future<void> _prefillSpotifyFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim();
      if (!mounted || text == null || text.isEmpty) return;
      if (_spotifyUrlController.text.trim().isNotEmpty) return;
      if (_extractSpotifyResource(text) == null) return;
      setState(() {
        _spotifyUrlController.text = text;
        _clipboardDetected = true;
      });
    } catch (_) {
      // Ignora fallos del canal de portapapeles en plataformas/tests sin foco.
    }
  }

  @override
  void dispose() {
    _spotifyUrlController.dispose();
    _spotifyPlaylistNameController.dispose();
    _freeTextPlaylistController.dispose();
    _freeTextLinesController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // PARSER Y EXTRACTOR DE SPOTIFY EMBED (__NEXT_DATA__)
  // ---------------------------------------------------------------------------
  ({String type, String id})? _extractSpotifyResource(String rawInput) {
    final input = rawInput.trim();
    if (input.isEmpty) return null;

    // Formato URI: spotify:playlist:37i9dQZF1DXcBWIGoYBM5M o spotify:album:...
    final uriMatch = RegExp(
      r'spotify:(playlist|album):([A-Za-z0-9]{15,32})',
      caseSensitive: false,
    ).firstMatch(input);
    if (uriMatch != null) {
      return (type: uriMatch.group(1)!.toLowerCase(), id: uriMatch.group(2)!);
    }

    // Formato URL: https://open.spotify.com/(intl-xx/)?(embed/)?(playlist|album)/{id}
    final urlMatch = RegExp(
      r'open\.spotify\.com/(?:intl-[a-zA-Z-]+/)?(?:embed/)?(playlist|album)/([A-Za-z0-9]{15,32})',
      caseSensitive: false,
    ).firstMatch(input);
    if (urlMatch != null) {
      return (type: urlMatch.group(1)!.toLowerCase(), id: urlMatch.group(2)!);
    }

    return null;
  }

  Future<void> _analyzeSpotifyUrl() async {
    final resource = _extractSpotifyResource(_spotifyUrlController.text);
    if (resource == null) {
      setState(() {
        _spotifyError =
            'Ingresa un enlace válido de playlist o álbum público de Spotify '
            '(ej. https://open.spotify.com/playlist/...).';
      });
      return;
    }

    setState(() {
      _analyzingSpotify = true;
      _spotifyError = null;
      _parsedSpotify = null;
      _deselectedTracks.clear();
    });

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final embedUri = Uri.parse(
        'https://open.spotify.com/embed/${resource.type}/${resource.id}',
      );
      final String html;
      final testOverride = debugSpotifyEmbedHtmlOverride;
      if (testOverride != null) {
        html = await testOverride(embedUri);
      } else {
        final request = await client.getUrl(embedUri);
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36',
        );
        request.headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        );
        request.headers.set(
          HttpHeaders.acceptLanguageHeader,
          'es-ES,es;q=0.9,en;q=0.8',
        );

        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        if (response.statusCode != 200) {
          throw FormatException(
            'Spotify respondió con código HTTP ${response.statusCode}. '
            'Verifica que la ${resource.type == 'album' ? 'álbum' : 'playlist'} sea pública.',
          );
        }

        html = await response.transform(utf8.decoder).join();
      }
      final scriptMatch = RegExp(
        r'<script\s+id="__NEXT_DATA__"\s+type="application/json"[^>]*>([\s\S]*?)</script>',
        caseSensitive: false,
      ).firstMatch(html);

      if (scriptMatch == null || scriptMatch.group(1) == null) {
        throw const FormatException(
          'No se encontró el bloque __NEXT_DATA__ en la respuesta de Spotify.',
        );
      }

      final decoded = jsonDecode(scriptMatch.group(1)!) as Map<String, dynamic>;
      final props = decoded['props'] as Map<String, dynamic>?;
      final pageProps = props?['pageProps'] as Map<String, dynamic>?;
      final state = pageProps?['state'] as Map<String, dynamic>?;
      final data = state?['data'] as Map<String, dynamic>?;
      final entity = data?['entity'] as Map<String, dynamic>?;

      if (entity == null) {
        throw const FormatException(
          'No se pudo extraer la información de la entidad desde Spotify.',
        );
      }

      final rawTitle = (entity['title'] ?? entity['name'] ?? 'Spotify Playlist')
          .toString()
          .replaceAll('\u00a0', ' ')
          .trim();

      String? coverUrl;
      final coverArt = entity['coverArt'] as Map<String, dynamic>?;
      final sources = coverArt?['sources'] as List?;
      if (sources != null && sources.isNotEmpty) {
        for (final source in sources) {
          if (source is Map<String, dynamic>) {
            final url = source['url']?.toString().trim();
            if (url != null && url.isNotEmpty) {
              coverUrl = url;
              break;
            }
          }
        }
      }

      final rawTrackList = entity['trackList'] as List?;
      if (rawTrackList == null || rawTrackList.isEmpty) {
        throw const FormatException(
          'La playlist o álbum no contiene pistas públicas disponibles.',
        );
      }

      final parsedTracks = <_SpotifyParsedTrack>[];
      for (final item in rawTrackList) {
        if (item is! Map<String, dynamic>) continue;
        final trackTitle = (item['title'] ?? '')
            .toString()
            .replaceAll('\u00a0', ' ')
            .trim();
        if (trackTitle.isEmpty) continue;

        final rawSubtitle = (item['subtitle'] ?? '')
            .toString()
            .replaceAll('\u00a0', ' ')
            .trim();
        final artists = rawSubtitle
            .split(',')
            .map((a) => a.trim())
            .where((a) => a.isNotEmpty)
            .toList(growable: false);
        final primaryArtist = artists.isNotEmpty ? artists.first : rawSubtitle;

        final rawDuration = item['duration'];
        final durationMs = switch (rawDuration) {
          final int ms => ms,
          final num ms => ms.toInt(),
          final String s => int.tryParse(s) ?? 0,
          _ => 0,
        };

        final uri = (item['uri'] ?? '').toString().trim();

        parsedTracks.add(
          _SpotifyParsedTrack(
            title: trackTitle,
            artist: primaryArtist,
            artists: artists,
            durationMs: durationMs,
            uri: uri,
          ),
        );
      }

      if (parsedTracks.isEmpty) {
        throw const FormatException(
          'No se pudieron extraer canciones válidas del enlace de Spotify.',
        );
      }

      if (!mounted) return;
      setState(() {
        _parsedSpotify = _SpotifyParsedEntity(
          id: resource.id,
          type: resource.type,
          title: rawTitle.isEmpty ? 'Playlist de Spotify' : rawTitle,
          coverUrl: coverUrl,
          tracks: parsedTracks,
        );
        _spotifyPlaylistNameController.text = rawTitle.isEmpty
            ? 'Playlist de Spotify'
            : rawTitle;
        _analyzingSpotify = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _analyzingSpotify = false;
        _spotifyError = e.toString().replaceFirst(
          RegExp(r'^(FormatException|Exception):\s*'),
          '',
        );
      });
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _importSpotifyEntity() async {
    final parsed = _parsedSpotify;
    if (parsed == null || parsed.tracks.isEmpty) return;

    final playlistName = _spotifyPlaylistNameController.text.trim().isEmpty
        ? parsed.title
        : _spotifyPlaylistNameController.text.trim();

    final csvTracks = <LibraryCsvTrack>[];
    for (var i = 0; i < parsed.tracks.length; i++) {
      if (_deselectedTracks.contains(i)) continue;
      final t = parsed.tracks[i];
      final position = csvTracks.length;
      csvTracks.add(
        LibraryCsvTrack(
          rowNumber: position + 1,
          title: t.title,
          artist: t.artist,
          artists: t.artists,
          duration: t.durationMs > 0
              ? Duration(milliseconds: t.durationMs)
              : null,
          thumbnailUrl: parsed.coverUrl,
          sourceUri: t.uri.isEmpty ? null : t.uri,
          memberships: [
            LibraryCsvMembership(name: playlistName, position: position),
          ],
        ),
      );
    }

    if (csvTracks.isEmpty) return;

    final document = LibraryCsvDocument(
      tracks: List.unmodifiable(csvTracks),
      detectedFormat: LibraryCsvDetectedFormat.exportify,
      defaultPlaylistName: playlistName,
      hasPlaylistColumn: true,
    );

    await _startDocumentImport(document);
  }

  void _toggleSpotifyTrackSelection(int index) {
    setState(() {
      if (!_deselectedTracks.remove(index)) {
        _deselectedTracks.add(index);
      }
    });
  }

  void _toggleAllSpotifyTracks(int totalTracks) {
    setState(() {
      if (_deselectedTracks.isEmpty) {
        _deselectedTracks.addAll(List<int>.generate(totalTracks, (i) => i));
      } else {
        _deselectedTracks.clear();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // IMPORTADOR DE TEXTO LIBRE (Artista - Canción)
  // ---------------------------------------------------------------------------
  Future<void> _importFreeText() async {
    final rawName = _freeTextPlaylistController.text.trim();
    final playlistName = rawName.isEmpty ? 'Mi Playlist Importada' : rawName;
    final rawLines = _freeTextLinesController.text
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (rawLines.isEmpty) {
      setState(() {
        _freeTextError =
            'Pega al menos una línea con el formato "Artista - Canción".';
      });
      return;
    }

    final tracks = <LibraryCsvTrack>[];
    for (var i = 0; i < rawLines.length; i++) {
      var line = rawLines[i];
      // Limpia numeración inicial común: "1. ", "01 - ", "1) "
      line = line.replaceFirst(RegExp(r'^\d+\s*[\.\)\-]\s*'), '').trim();
      if (line.isEmpty) continue;

      String artist = '';
      String title = line;

      final dashParts = line.split(RegExp(r'\s+[\-–—]\s+'));
      if (dashParts.length >= 2) {
        artist = dashParts.first.trim();
        title = dashParts.sublist(1).join(' - ').trim();
      } else if (line.contains(' - ')) {
        final idx = line.indexOf(' - ');
        artist = line.substring(0, idx).trim();
        title = line.substring(idx + 3).trim();
      } else if (line.contains('-')) {
        final idx = line.indexOf('-');
        artist = line.substring(0, idx).trim();
        title = line.substring(idx + 1).trim();
      }

      if (title.isEmpty) {
        title = line;
      }

      final artists = artist
          .split(RegExp(r'[,;&/]'))
          .map((a) => a.trim())
          .where((a) => a.isNotEmpty)
          .toList(growable: false);

      tracks.add(
        LibraryCsvTrack(
          rowNumber: i + 1,
          title: title,
          artist: artists.isNotEmpty ? artists.first : artist,
          artists: artists,
          memberships: [LibraryCsvMembership(name: playlistName, position: i)],
        ),
      );
    }

    if (tracks.isEmpty) {
      setState(() {
        _freeTextError = 'No se detectaron canciones válidas en el texto.';
      });
      return;
    }

    setState(() => _freeTextError = null);

    final document = LibraryCsvDocument(
      tracks: List.unmodifiable(tracks),
      detectedFormat: LibraryCsvDetectedFormat.generic,
      defaultPlaylistName: playlistName,
      hasPlaylistColumn: true,
    );

    await _startDocumentImport(document);
  }

  Future<void> _startDocumentImport(LibraryCsvDocument document) async {
    final notifier = ref.read(libraryCsvTransferControllerProvider.notifier);
    if (ref.read(libraryCsvTransferControllerProvider).isBusy) {
      return;
    }
    notifier.reset();
    setState(() => _importStartedHere = true);
    try {
      await notifier.importDocument(document);
    } catch (_) {
      // El estado de error ya es publicado por LibraryCsvTransferController
    }
  }

  // ---------------------------------------------------------------------------
  // SELECTOR DE ARCHIVO CSV
  // ---------------------------------------------------------------------------
  Future<void> _pickAndImportCsvFile() async {
    if (_pickingCsv) return;
    setState(() {
      _pickingCsv = true;
      _csvError = null;
    });

    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Seleccionar Archivo CSV de Playlist',
        type: FileType.custom,
        allowedExtensions: const ['csv'],
        windowsOptions: const WindowsOptions(lockParentWindow: true),
        linuxOptions: const LinuxOptions(lockParentWindow: true),
      );

      if (!mounted) return;
      setState(() => _pickingCsv = false);

      final path = picked?.path;
      if (path == null || path.trim().isEmpty) {
        return;
      }

      final fileName = picked?.name;
      final parentCtx = widget.parentContext;
      final parentWidgetRef = widget.parentRef;

      Navigator.of(context).pop();
      if (parentCtx.mounted) {
        await showLibraryCsvImportFlow(
          context: parentCtx,
          ref: parentWidgetRef,
          path: path,
          fileName: fileName,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pickingCsv = false;
        _csvError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final uiTheme = _ImportModalTheme.of(context);
    final transferState = ref.watch(libraryCsvTransferControllerProvider);
    final isImporting =
        _importStartedHere &&
        transferState.phase == LibraryCsvTransferPhase.importing;
    final isCompletedOrFailed =
        _importStartedHere &&
        (transferState.phase == LibraryCsvTransferPhase.completed ||
            transferState.phase == LibraryCsvTransferPhase.failed);

    final borderRadius = BorderRadius.circular(uiTheme.dialogRadius);
    final shape = RoundedRectangleBorder(
      borderRadius: borderRadius,
      side: BorderSide(color: uiTheme.dialogBorder),
    );

    final materialBody = Material(
      color: uiTheme.dialogSurface,
      elevation: uiTheme.dialogElevation,
      shadowColor: uiTheme.dialogShadowColor,
      surfaceTintColor: Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          if (uiTheme.surfaceMode.usesBackdrop)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: AppColors.glassSurfaceGradientFor(
                    context,
                    baseColor: Colors.transparent,
                    intensity: 0.82,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildHeader(uiTheme, isImporting: isImporting),
              if (!isImporting && !isCompletedOrFailed) _buildModeTabs(uiTheme),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: _buildBody(
                    uiTheme,
                    transferState: transferState,
                    isImporting: isImporting,
                    isCompletedOrFailed: isCompletedOrFailed,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    final Widget panel;
    if (uiTheme.surfaceMode.isLiquidGlass) {
      panel = LiquidGlassSurface(
        borderRadius: borderRadius,
        blurSigma: appDialogBlurSigma,
        intensity: 1,
        child: materialBody,
      );
    } else if (uiTheme.surfaceMode.usesBackdrop) {
      panel = ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(
            sigmaX: appDialogBlurSigma,
            sigmaY: appDialogBlurSigma,
          ),
          child: materialBody,
        ),
      );
    } else {
      panel = materialBody;
    }

    return PopScope(
      canPop: !isImporting,
      child: SafeArea(
        child: AnimatedPadding(
          padding:
              MediaQuery.viewInsetsOf(context) +
              const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 620,
                maxHeight: MediaQuery.sizeOf(context).height * 0.84,
              ),
              child: panel,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    _ImportModalTheme uiTheme, {
    required bool isImporting,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 14),
      decoration: BoxDecoration(
        color: uiTheme.headerSurface,
        border: Border(bottom: BorderSide(color: uiTheme.borderColor)),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: uiTheme.badgeFill,
              border: Border.all(
                color: uiTheme.badgeBorder,
              ),
            ),
            child: Icon(
              Icons.queue_music_rounded,
              color: uiTheme.accent,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Importador de Playlists',
                  style: uiTheme.theme.textTheme.titleMedium?.copyWith(
                    color: uiTheme.textPrimary,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Spotify directo • Exportify / Soundiiz CSV • Texto libre',
                  style: uiTheme.theme.textTheme.bodySmall?.copyWith(
                    color: uiTheme.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          if (!isImporting)
            IconButton(
              onPressed: () {
                ref.read(libraryCsvTransferControllerProvider.notifier).reset();
                Navigator.of(context).pop();
              },
              icon: Icon(
                Icons.close_rounded,
                color: uiTheme.textSecondary,
              ),
              tooltip: 'Cerrar',
            ),
        ],
      ),
    );
  }

  Widget _buildModeTabs(_ImportModalTheme uiTheme) {
    final tabs = [
      (icon: Icons.link_rounded, label: 'Spotify'),
      (icon: Icons.table_chart_rounded, label: 'Archivo CSV'),
      (icon: Icons.notes_rounded, label: 'Texto libre'),
    ];
    final tabPillRadius = uiTheme.chipRadius.clamp(6.0, uiTheme.cardRadius);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.transparent,
        border: Border(bottom: BorderSide(color: uiTheme.borderColor)),
      ),
      child: Row(
        children: List.generate(tabs.length, (index) {
          final selected = _selectedTab == index;
          final item = tabs[index];
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: InkWell(
                borderRadius: BorderRadius.circular(tabPillRadius),
                onTap: () => setState(() => _selectedTab = index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeInOutCubic,
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 8,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? uiTheme.badgeFill : Colors.transparent,
                    borderRadius: BorderRadius.circular(tabPillRadius),
                    border: Border.all(
                      color: selected
                          ? uiTheme.badgeBorder
                          : Colors.transparent,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        item.icon,
                        size: 16,
                        color: selected
                            ? uiTheme.accent
                            : uiTheme.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected
                                ? uiTheme.textPrimary
                                : uiTheme.textSecondary,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildBody(
    _ImportModalTheme uiTheme, {
    required LibraryCsvTransferState transferState,
    required bool isImporting,
    required bool isCompletedOrFailed,
  }) {
    if (isImporting) {
      return _buildImportingProgressView(uiTheme, transferState);
    }
    if (isCompletedOrFailed) {
      return _buildImportResultView(uiTheme, transferState);
    }

    return switch (_selectedTab) {
      0 => _buildSpotifyLinkTab(uiTheme),
      1 => _buildCsvPickerTab(uiTheme),
      _ => _buildFreeTextTab(uiTheme),
    };
  }

  // ---------------------------------------------------------------------------
  // PESTAÑA 1: ENLACE DE SPOTIFY
  // ---------------------------------------------------------------------------
  Widget _buildSpotifyLinkTab(_ImportModalTheme uiTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: uiTheme.cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    color: uiTheme.accent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Importación directa sin API Key ni cuenta de Spotify',
                      style: TextStyle(
                        color: uiTheme.textPrimary,
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Pega el enlace de cualquier playlist o álbum público de Spotify. '
                'Inutix Music extraerá las canciones y las vinculará automáticamente en tu biblioteca.',
                style: TextStyle(
                  color: uiTheme.textSecondary,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              if (_clipboardDetected) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: uiTheme.badgeFill,
                    borderRadius: BorderRadius.circular(uiTheme.chipRadius),
                    border: Border.all(color: uiTheme.badgeBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.content_paste_go_rounded,
                        size: 16,
                        color: uiTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Enlace detectado en portapapeles',
                          style: TextStyle(
                            color: uiTheme.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              TextField(
                controller: _spotifyUrlController,
                style: TextStyle(color: uiTheme.textPrimary, fontSize: 13.5),
                onChanged: (_) {
                  if (_clipboardDetected) {
                    setState(() => _clipboardDetected = false);
                  }
                },
                decoration: uiTheme.inputDecoration(
                  hintText:
                      'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M',
                  prefixIcon: Icon(Icons.link_rounded, color: uiTheme.accent),
                  suffixIcon: IconButton(
                    tooltip: 'Pegar del portapapeles',
                    icon: Icon(
                      Icons.content_paste_rounded,
                      color: uiTheme.textSecondary,
                      size: 18,
                    ),
                    onPressed: () async {
                      final data = await Clipboard.getData(
                        Clipboard.kTextPlain,
                      );
                      final text = data?.text?.trim();
                      if (text != null && text.isNotEmpty) {
                        setState(() {
                          _spotifyUrlController.text = text;
                          _clipboardDetected =
                              _extractSpotifyResource(text) != null;
                        });
                      }
                    },
                  ),
                ),
                onSubmitted: (_) => _analyzeSpotifyUrl(),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _analyzingSpotify ? null : _analyzeSpotifyUrl,
                  style: FilledButton.styleFrom(
                    backgroundColor: uiTheme.accent,
                    foregroundColor: uiTheme.onAccent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(uiTheme.cardRadius),
                    ),
                  ),
                  icon: _analyzingSpotify
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: uiTheme.onAccent,
                          ),
                        )
                      : const Icon(Icons.radar_rounded, size: 20),
                  label: Text(
                    _analyzingSpotify
                        ? 'Analizando enlace de Spotify...'
                        : 'Analizar Enlace de Spotify',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_spotifyError != null) ...[
          const SizedBox(height: 14),
          _buildErrorBanner(uiTheme, _spotifyError!),
        ],
        if (_parsedSpotify != null) ...[
          const SizedBox(height: 14),
          _buildSpotifyPreviewCard(uiTheme, _parsedSpotify!),
        ],
      ],
    );
  }

  Widget _buildSpotifyPreviewCard(
    _ImportModalTheme uiTheme,
    _SpotifyParsedEntity entity,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: uiTheme.cardDecoration(accentBorder: uiTheme.badgeBorder),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(uiTheme.artworkRadius),
                child: entity.coverUrl != null && entity.coverUrl!.isNotEmpty
                    ? Image.network(
                        entity.coverUrl!,
                        width: 84,
                        height: 84,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            _buildFallbackArtwork(uiTheme),
                      )
                    : _buildFallbackArtwork(uiTheme),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: uiTheme.badgeFill,
                        borderRadius: BorderRadius.circular(uiTheme.chipRadius),
                        border: Border.all(color: uiTheme.badgeBorder),
                      ),
                      child: Text(
                        '${entity.tracks.length} CANCIONES DETECTADAS',
                        style: TextStyle(
                          color: uiTheme.accent,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _spotifyPlaylistNameController,
                      style: TextStyle(
                        color: uiTheme.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: uiTheme.inputDecoration(
                        labelText: 'Nombre de la playlist en Inutix Music',
                        isDense: true,
                        radius: (uiTheme.cardRadius - 2).clamp(6.0, 14.0),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final selectedCount =
                  entity.tracks.length - _deselectedTracks.length;
              final allSelected = _deselectedTracks.isEmpty;
              return Row(
                children: [
                  Expanded(
                    child: Text(
                      '$selectedCount de ${entity.tracks.length} seleccionadas',
                      style: TextStyle(
                        color: uiTheme.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: entity.tracks.isEmpty
                        ? null
                        : () => _toggleAllSpotifyTracks(entity.tracks.length),
                    style: TextButton.styleFrom(
                      foregroundColor: uiTheme.accent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      allSelected ? 'Deseleccionar todo' : 'Seleccionar todo',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          Container(
            constraints: const BoxConstraints(maxHeight: 210),
            decoration: BoxDecoration(
              color: uiTheme.listSurface,
              borderRadius: BorderRadius.circular(uiTheme.cardRadius),
              border: Border.all(color: uiTheme.borderColor),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: entity.tracks.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: uiTheme.borderColor),
              itemBuilder: (context, index) {
                final track = entity.tracks[index];
                final isSelected = !_deselectedTracks.contains(index);
                final rowOpacity = isSelected ? 1.0 : 0.45;
                return InkWell(
                  onTap: () => _toggleSpotifyTrackSelection(index),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    child: Opacity(
                      opacity: rowOpacity,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 30,
                            height: 24,
                            child: Checkbox(
                              value: isSelected,
                              activeColor: uiTheme.accent,
                              checkColor: uiTheme.onAccent,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                              onChanged: (_) =>
                                  _toggleSpotifyTrackSelection(index),
                            ),
                          ),
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${index + 1}',
                              style: TextStyle(
                                color: uiTheme.textSecondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: uiTheme.textPrimary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (track.artist.isNotEmpty)
                                  Text(
                                    track.artists.join(', '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: uiTheme.textSecondary,
                                      fontSize: 11.5,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            track.formattedDuration,
                            style: TextStyle(
                              color: uiTheme.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          Builder(
            builder: (context) {
              final selectedCount =
                  entity.tracks.length - _deselectedTracks.length;
              return FilledButton.icon(
                onPressed: selectedCount == 0 ? null : _importSpotifyEntity,
                style: FilledButton.styleFrom(
                  backgroundColor: uiTheme.accent,
                  foregroundColor: uiTheme.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(uiTheme.cardRadius),
                  ),
                ),
                icon: const Icon(Icons.bolt_rounded, size: 20),
                label: Text(
                  'Importar Playlist Ahora ($selectedCount ${selectedCount == 1 ? 'canción' : 'canciones'})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackArtwork(_ImportModalTheme uiTheme) {
    return Container(
      width: 84,
      height: 84,
      decoration: BoxDecoration(
        color: uiTheme.badgeFill,
        borderRadius: BorderRadius.circular(uiTheme.artworkRadius),
        border: Border.all(color: uiTheme.borderColor),
      ),
      child: Icon(Icons.album_rounded, color: uiTheme.accent, size: 38),
    );
  }

  // ---------------------------------------------------------------------------
  // PESTAÑA 2: ARCHIVO CSV (EXPORTIFY / SOUNDIIZ)
  // ---------------------------------------------------------------------------
  Widget _buildCsvPickerTab(_ImportModalTheme uiTheme) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: uiTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: uiTheme.badgeFill,
                  borderRadius: BorderRadius.circular(uiTheme.artworkRadius),
                ),
                child: Icon(
                  Icons.table_view_rounded,
                  color: uiTheme.accent,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Importación de Archivos .CSV',
                      style: TextStyle(
                        color: uiTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Compatible con Exportify, Soundiiz, TuneMyMusic y respaldos de Inutix Music',
                      style: TextStyle(
                        color: uiTheme.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Si tienes playlists privadas grandes (+100 canciones) o colecciones exportadas desde '
            'Exportify (Spotify CSV), Soundiiz o TuneMyMusic, selecciona tu archivo .CSV para '
            'previsualizar e importar todas tus listas conservando su orden.',
            style: TextStyle(
              color: uiTheme.textSecondary,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildFormatBadge(uiTheme, 'Exportify (Spotify CSV)'),
              _buildFormatBadge(uiTheme, 'Soundiiz / TuneMyMusic'),
              _buildFormatBadge(uiTheme, 'Inutix Music Backup'),
              _buildFormatBadge(uiTheme, 'Harmony / MetroList'),
            ],
          ),
          if (_csvError != null) ...[
            const SizedBox(height: 14),
            _buildErrorBanner(uiTheme, _csvError!),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _pickingCsv ? null : _pickAndImportCsvFile,
            style: FilledButton.styleFrom(
              backgroundColor: uiTheme.accent,
              foregroundColor: uiTheme.onAccent,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(uiTheme.cardRadius),
              ),
            ),
            icon: _pickingCsv
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: uiTheme.onAccent,
                    ),
                  )
                : const Icon(Icons.upload_file_rounded, size: 20),
            label: const Text(
              'Seleccionar Archivo .CSV',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormatBadge(_ImportModalTheme uiTheme, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: uiTheme.chipFill,
        borderRadius: BorderRadius.circular(uiTheme.chipRadius),
        border: Border.all(color: uiTheme.borderColor),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: uiTheme.textPrimary,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // PESTAÑA 3: TEXTO LIBRE (ARTISTA - CANCIÓN)
  // ---------------------------------------------------------------------------
  Widget _buildFreeTextTab(_ImportModalTheme uiTheme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: uiTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Crea una playlist pegando una lista de canciones (una por línea):',
            style: TextStyle(
              color: uiTheme.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _freeTextPlaylistController,
            style: TextStyle(color: uiTheme.textPrimary, fontSize: 13.5),
            decoration: uiTheme.inputDecoration(
              labelText: 'Nombre de la nueva Playlist',
              prefixIcon: Icon(
                Icons.playlist_add_check_rounded,
                color: uiTheme.accent,
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _freeTextLinesController,
            maxLines: 8,
            minLines: 6,
            style: TextStyle(
              color: uiTheme.textPrimary,
              fontSize: 13,
              height: 1.4,
            ),
            decoration: uiTheme.inputDecoration(
              hintText:
                  'Daft Punk - Instant Crush\n'
                  'The Weeknd - Blinding Lights\n'
                  'Gorillaz - Feel Good Inc.\n'
                  'Soda Stereo - De Música Ligera',
            ),
          ),
          if (_freeTextError != null) ...[
            const SizedBox(height: 14),
            _buildErrorBanner(uiTheme, _freeTextError!),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _importFreeText,
            style: FilledButton.styleFrom(
              backgroundColor: uiTheme.accent,
              foregroundColor: uiTheme.onAccent,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(uiTheme.cardRadius),
              ),
            ),
            icon: const Icon(Icons.rocket_launch_rounded, size: 19),
            label: const Text(
              'Importar Lista de Canciones',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // PROGRESO EN TIEMPO REAL Y RESUMEN FINAL
  // ---------------------------------------------------------------------------
  Widget _buildImportingProgressView(
    _ImportModalTheme uiTheme,
    LibraryCsvTransferState state,
  ) {
    final progress = state.progress;
    final processed = progress?.processed ?? 0;
    final total = progress?.total ?? state.document?.uniqueTrackCount ?? 1;
    final fraction = (total > 0 ? processed / total : 0.0).clamp(0.0, 1.0);
    final percent = (fraction * 100).round();
    final currentTitle = progress?.currentTitle.trim() ?? '';

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: uiTheme.cardDecoration(
        accentBorder: uiTheme.accent.withValues(alpha: 0.4),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 6),
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 76,
                height: 76,
                child: CircularProgressIndicator(
                  value: fraction > 0 ? fraction : null,
                  strokeWidth: 6,
                  backgroundColor: uiTheme.borderColor,
                  valueColor: AlwaysStoppedAnimation<Color>(uiTheme.accent),
                ),
              ),
              Text(
                '$percent%',
                style: TextStyle(
                  color: uiTheme.textPrimary,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            state.cancelRequested
                ? 'Deteniendo después de la canción actual...'
                : 'Sincronizando canciones en tu biblioteca...',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: uiTheme.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$processed de $total canciones procesadas',
            style: TextStyle(
              color: uiTheme.accent,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(uiTheme.chipRadius),
            child: LinearProgressIndicator(
              minHeight: 8,
              value: fraction > 0 ? fraction : null,
              backgroundColor: uiTheme.inputFill,
              valueColor: AlwaysStoppedAnimation<Color>(uiTheme.accent),
            ),
          ),
          if (currentTitle.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.music_note_rounded,
                  color: uiTheme.textSecondary,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    currentTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: uiTheme.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: state.cancelRequested
                ? null
                : () => ref
                      .read(libraryCsvTransferControllerProvider.notifier)
                      .requestCancel(),
            style: OutlinedButton.styleFrom(
              foregroundColor: uiTheme.errorColor,
              side: BorderSide(
                color: uiTheme.errorColor.withValues(alpha: 0.55),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(uiTheme.cardRadius),
              ),
            ),
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: Text(
              state.cancelRequested
                  ? 'Cancelación solicitada...'
                  : 'Detener importación',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImportResultView(
    _ImportModalTheme uiTheme,
    LibraryCsvTransferState state,
  ) {
    final LibraryCsvImportResult? result = state.result;
    final failedPhase = state.phase == LibraryCsvTransferPhase.failed;

    if (failedPhase && result == null) {
      return Container(
        padding: const EdgeInsets.all(22),
        decoration: uiTheme.cardDecoration(
          accentBorder: uiTheme.errorColor.withValues(alpha: 0.45),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: uiTheme.errorColor,
              size: 48,
            ),
            const SizedBox(height: 14),
            Text(
              'Error durante la importación',
              style: TextStyle(
                color: uiTheme.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              readableCsvError(state.error),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: uiTheme.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: uiTheme.accent,
                foregroundColor: uiTheme.onAccent,
              ),
              onPressed: () {
                ref.read(libraryCsvTransferControllerProvider.notifier).reset();
                Navigator.of(context).pop();
              },
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    }

    final imported = result?.imported ?? 0;
    final reused = result?.reused ?? 0;
    final failed = result?.failed ?? 0;

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: uiTheme.cardDecoration(accentBorder: uiTheme.badgeBorder),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: uiTheme.badgeFill,
              border: Border.all(color: uiTheme.accent, width: 1.5),
            ),
            child: Icon(Icons.check_rounded, color: uiTheme.accent, size: 34),
          ),
          const SizedBox(height: 14),
          Text(
            result?.cancelled == true
                ? 'Importación parcial completada'
                : '¡Playlist importada con éxito!',
            style: TextStyle(
              color: uiTheme.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildStatMetric(
                  uiTheme,
                  label: 'Nuevas',
                  value: '$imported',
                  color: uiTheme.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildStatMetric(
                  uiTheme,
                  label: 'Existentes',
                  value: '$reused',
                  color: uiTheme.colors.secondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildStatMetric(
                  uiTheme,
                  label: 'No encontradas',
                  value: '$failed',
                  color: failed > 0 ? uiTheme.errorColor : uiTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (result != null && result.failures.isNotEmpty) ...[
            Container(
              constraints: const BoxConstraints(maxHeight: 150),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: uiTheme.listSurface,
                borderRadius: BorderRadius.circular(uiTheme.cardRadius),
                border: Border.all(
                  color: uiTheme.errorColor.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Canciones no encontradas (${result.failures.length}):',
                    style: TextStyle(
                      color: uiTheme.errorColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: result.failures.length,
                      itemBuilder: (context, index) {
                        final failure = result.failures[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• ${failure.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: uiTheme.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () {
                ref.read(libraryCsvTransferControllerProvider.notifier).reset();
                Navigator.of(context).pop();
              },
              style: FilledButton.styleFrom(
                backgroundColor: uiTheme.accent,
                foregroundColor: uiTheme.onAccent,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(uiTheme.cardRadius),
                ),
              ),
              icon: const Icon(Icons.done_all_rounded, size: 20),
              label: const Text(
                'Listo, ir a mis Playlists',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatMetric(
    _ImportModalTheme uiTheme, {
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: uiTheme.listSurface,
        borderRadius: BorderRadius.circular(uiTheme.cardRadius),
        border: Border.all(color: uiTheme.borderColor),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: uiTheme.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(_ImportModalTheme uiTheme, String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: uiTheme.errorColor.withValues(alpha: uiTheme.isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(uiTheme.cardRadius),
        border: Border.all(color: uiTheme.errorColor.withValues(alpha: 0.42)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: uiTheme.errorColor,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: uiTheme.textPrimary, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

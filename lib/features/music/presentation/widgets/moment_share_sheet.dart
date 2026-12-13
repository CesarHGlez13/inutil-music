import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/utils/duration_formatter.dart';
import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import '../../../../services/memories/echo_memory.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/sharing/desktop_moment_exporter.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../../../../services/sharing/lyrics_share_photo_service.dart';
import '../../../../services/sharing/moment_clip_export_service.dart';
import '../../../../services/sharing/moment_clip_models.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import '../../domain/entities/lyrics.dart';
import '../../domain/entities/track_info.dart';
import '../providers/app_strings.dart';
import '../providers/apple_animated_artwork_provider.dart';
import '../providers/echo_memory_providers.dart';
import '../providers/moment_clip_providers.dart';
import '../providers/music_providers.dart';
import '../providers/playback_artwork_provider.dart';
import '../providers/playback_visual_cache_provider.dart';
import '../providers/spotify_canvas_provider.dart';
import '../providers/video_preview_provider.dart';
import 'source_image.dart';
import 'spotify_canvas_video.dart';

/// Opens the fullscreen "Compartir momento" clip studio modal where the user
/// chooses the moment window (5–30s), previews Lyrics or Player visual style
/// with the translucent Inutix Music watermark, and exports a high-quality MP4
/// ready for WhatsApp HD, Instagram, and TikTok without screen recording.
Future<void> showMomentShareSheet({
  required BuildContext context,
  required MomentClipMode initialMode,
  MomentVisualStyle visualStyle = MomentVisualStyle.canvas,
  Uri? videoUri,
  Duration videoStartOffset = Duration.zero,
  String? artworkSource,
  String? artworkFallbackSource,
  Color? accentColor,
  Duration? initialStart,
  Duration? initialDuration,
}) async {
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => MomentShareSheet(
        initialMode: initialMode,
        visualStyle: visualStyle,
        videoUri: videoUri,
        videoStartOffset: videoStartOffset,
        artworkSource: artworkSource,
        artworkFallbackSource: artworkFallbackSource,
        accentColor: accentColor,
        initialStart: initialStart,
        initialDuration: initialDuration,
      ),
    ),
  );
}

class MomentShareSheet extends ConsumerStatefulWidget {
  const MomentShareSheet({
    required this.initialMode,
    this.visualStyle = MomentVisualStyle.canvas,
    this.videoUri,
    this.videoStartOffset = Duration.zero,
    this.artworkSource,
    this.artworkFallbackSource,
    this.accentColor,
    this.initialStart,
    this.initialDuration,
    this.photoPickerOverride,
    super.key,
  });

  final MomentClipMode initialMode;
  final MomentVisualStyle visualStyle;
  final Uri? videoUri;
  final Duration videoStartOffset;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final Color? accentColor;
  final Duration? initialStart;
  final Duration? initialDuration;
  final Future<String?> Function(ImageSource source)? photoPickerOverride;

  @override
  ConsumerState<MomentShareSheet> createState() => _MomentShareSheetState();
}

enum _MomentEditorTool { backdrop, filters, lyrics, trim }

class _MomentShareSheetState extends ConsumerState<MomentShareSheet> {
  final _shareButtonKey = GlobalKey();
  final _previewCaptureKey = GlobalKey();

  late MomentClipMode _mode;
  late MomentVisualStyle _visualStyle;
  late MomentClipWindow _window;
  MomentClipCapabilities _capabilities = const MomentClipCapabilities(
    width: 1080,
    height: 1920,
    fps: 60,
  );

  String? _customPhotoPath;
  double _customPhotoAspect = 9 / 16;
  MomentPhotoPreset _photoPreset = MomentPhotoPreset.gymMoody;
  double _photoFilterIntensity = 0.85;
  double _photoDimAmount = 0.36;
  double _photoScale = 1.0;
  double _photoOffsetX = 0.0;
  double _photoOffsetY = 0.0;
  double _gestureStartScale = 1.0;
  Offset _gestureStartFocal = Offset.zero;
  double _gestureStartOffsetX = 0.0;
  double _gestureStartOffsetY = 0.0;
  bool _pickingPhoto = false;
  _MomentEditorTool? _activeTool;

  void _toggleEditorTool(_MomentEditorTool tool) {
    if (_exporting) return;
    HapticFeedback.selectionClick();
    setState(() {
      _activeTool = _activeTool == tool ? null : tool;
      _errorMessage = null;
    });
  }

  Uri? _resolvedCanvasUri;
  Uri? _resolvedAnimatedUri;
  bool _loadingCanvas = false;
  bool _canvasUnavailable = false;
  bool _loadingAnimated = false;
  bool _animatedUnavailable = false;

  bool get _isCustomPhoto => _visualStyle == MomentVisualStyle.customPhoto;
  bool get _hasCustomPhoto =>
      _customPhotoPath != null && _customPhotoPath!.trim().isNotEmpty;
  bool get _hasPhotoFramingAdjusted =>
      _photoScale > 1.01 ||
      _photoOffsetX.abs() > 0.01 ||
      _photoOffsetY.abs() > 0.01;

  /// Active playable video URI for the currently selected backdrop style.
  Uri? get _activeVideoUri => switch (_visualStyle) {
    MomentVisualStyle.canvas => _resolvedCanvasUri,
    MomentVisualStyle.animatedCover => _resolvedAnimatedUri,
    MomentVisualStyle.hdCover || MomentVisualStyle.customPhoto => null,
  };

  Uri? _pendingAnimatedRepairUri;

  void _seedResolvedVideosFromWidget() {
    final uri = widget.videoUri;
    if (uri != null) {
      if (widget.visualStyle == MomentVisualStyle.canvas) {
        if (uri.host == 'mvod.itunes.apple.com') {
          _pendingAnimatedRepairUri = uri;
        } else {
          _resolvedCanvasUri = uri;
        }
      } else if (widget.visualStyle == MomentVisualStyle.animatedCover) {
        if (uri.host == 'mvod.itunes.apple.com') {
          // Apple mvod fMP4 streams require local timeline repair before
          // ExoPlayer / native MediaExtractor can play them as a looping video.
          _pendingAnimatedRepairUri = uri;
        } else {
          _resolvedAnimatedUri = uri;
        }
      }
    }
  }

  Future<void> _repairPendingAnimatedUri(Uri remoteUri) async {
    if (_loadingAnimated) return;
    final snapshot =
        _frozenSnapshot ??
        ref.read(playerControllerProvider).value ??
        const PlayerSnapshot(status: PlayerStatus.idle);
    final title = (snapshot.title ?? '').trim();
    final artist = (snapshot.artist ?? '').trim();
    final visualIdentity =
        snapshot.trackId ?? snapshot.sourceUrl ?? '$title|$artist';
    setState(() {
      _loadingAnimated = true;
      _animatedUnavailable = false;
    });
    try {
      final repaired = await ref
          .read(playbackVisualCacheProvider)
          .ensurePlayableLocalVideo(
            trackKey: visualIdentity,
            url: remoteUri,
          );
      if (!mounted) return;
      if (repaired != null) {
        setState(() {
          _resolvedAnimatedUri = repaired;
          _visualStyle = MomentVisualStyle.animatedCover;
          _loadingAnimated = false;
          _animatedUnavailable = false;
        });
      } else {
        setState(() {
          _loadingAnimated = false;
          _animatedUnavailable = true;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingAnimated = false;
        _animatedUnavailable = true;
      });
    }
  }

  MomentVisualStyle get _defaultNonPhotoStyle {
    if (widget.visualStyle == MomentVisualStyle.customPhoto) {
      return MomentVisualStyle.hdCover;
    }
    if (widget.visualStyle == MomentVisualStyle.canvas &&
        _resolvedCanvasUri == null) {
      return MomentVisualStyle.hdCover;
    }
    if (widget.visualStyle == MomentVisualStyle.animatedCover &&
        _resolvedAnimatedUri == null) {
      return MomentVisualStyle.hdCover;
    }
    return widget.visualStyle;
  }

  Future<void> _selectOrFetchCanvas() async {
    if (_exporting || _loadingCanvas) return;
    if (_resolvedCanvasUri != null) {
      setState(() {
        _visualStyle = MomentVisualStyle.canvas;
        _errorMessage = null;
      });
      return;
    }
    final snapshot =
        _frozenSnapshot ??
        ref.read(playerControllerProvider).value ??
        const PlayerSnapshot(status: PlayerStatus.idle);
    final title = (snapshot.title ?? '').trim();
    final artist = (snapshot.artist ?? '').trim();
    if (title.isEmpty) {
      setState(() => _canvasUnavailable = true);
      return;
    }
    setState(() {
      _loadingCanvas = true;
      _canvasUnavailable = false;
      _errorMessage = null;
    });
    try {
      Uri? found = await ref
          .read(spotifyCanvasResolverProvider)
          .resolve(
            SpotifyCanvasTrack(
              title,
              artist,
              snapshot.duration ?? Duration.zero,
            ),
          );
      found ??= (await ref
              .read(videoPreviewResolverProvider)
              .resolveForTrack(
                title: title,
                artist: artist,
                videoId: snapshot.trackId,
              ))
          ?.videoUrl;
      if (!mounted) return;
      if (found != null) {
        final visualIdentity =
            snapshot.trackId ?? snapshot.sourceUrl ?? '$title|$artist';
        final cachedFile = ref
            .read(playbackVisualCacheProvider)
            .videoFileFor(visualIdentity, found);
        setState(() {
          _resolvedCanvasUri = cachedFile ?? found;
          _visualStyle = MomentVisualStyle.canvas;
          _loadingCanvas = false;
          _canvasUnavailable = false;
        });
      } else {
        setState(() {
          _loadingCanvas = false;
          _canvasUnavailable = true;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingCanvas = false;
        _canvasUnavailable = true;
      });
    }
  }

  Future<void> _selectOrFetchAnimatedCover() async {
    if (_exporting || _loadingAnimated) return;
    if (_resolvedAnimatedUri != null) {
      setState(() {
        _visualStyle = MomentVisualStyle.animatedCover;
        _errorMessage = null;
      });
      return;
    }
    final snapshot =
        _frozenSnapshot ??
        ref.read(playerControllerProvider).value ??
        const PlayerSnapshot(status: PlayerStatus.idle);
    final title = (snapshot.title ?? '').trim();
    final artist = (snapshot.artist ?? '').trim();
    final album = (snapshot.album ?? '').trim();
    if (title.isEmpty) {
      setState(() => _animatedUnavailable = true);
      return;
    }
    setState(() {
      _loadingAnimated = true;
      _animatedUnavailable = false;
      _errorMessage = null;
    });
    try {
      final resolver = ref.read(appleAnimatedArtworkResolverProvider);
      var found = await resolver.resolve(
        AppleAnimatedArtworkTrack(
          title: title,
          artist: artist,
          album: album,
          duration: snapshot.duration ?? Duration.zero,
          preferVertical: true,
        ),
      );
      found ??= await resolver.resolve(
        AppleAnimatedArtworkTrack(
          title: title,
          artist: artist,
          album: album,
          duration: snapshot.duration ?? Duration.zero,
          preferVertical: false,
        ),
      );
      if (!mounted) return;
      if (found != null) {
        final visualIdentity =
            snapshot.trackId ?? snapshot.sourceUrl ?? '$title|$artist';
        final visualCache = ref.read(playbackVisualCacheProvider);
        Uri? playable = visualCache.cachedVideoFileSync(visualIdentity, found);
        if (playable == null && found.host == 'mvod.itunes.apple.com') {
          playable = await visualCache.ensurePlayableLocalVideo(
            trackKey: visualIdentity,
            url: found,
          );
        } else {
          playable ??= found;
        }
        if (!mounted) return;
        if (playable != null) {
          setState(() {
            _resolvedAnimatedUri = playable;
            _visualStyle = MomentVisualStyle.animatedCover;
            _loadingAnimated = false;
            _animatedUnavailable = false;
          });
        } else {
          setState(() {
            _loadingAnimated = false;
            _animatedUnavailable = true;
          });
        }
      } else {
        setState(() {
          _loadingAnimated = false;
          _animatedUnavailable = true;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingAnimated = false;
        _animatedUnavailable = true;
      });
    }
  }

  bool _auditioning = false;
  Timer? _auditionTimer;
  Timer? _visualLoopTimer;
  DateTime _visualLoopLastTick = DateTime.now();
  Duration _previewPlayheadOffset = Duration.zero;
  bool _wasPlayingBeforeAudition = false;

  bool _exporting = false;
  String? _activeJobId;
  MomentExportStage _exportStage = MomentExportStage.preparing;
  double _exportProgress = 0.0;
  String? _errorMessage;

  bool _userAdjustedWindow = false;

  // Frozen snapshot captured when the sheet opens so background auto-advance
  // never swaps the song or lyrics while the user is trimming/exporting.
  PlayerSnapshot? _frozenSnapshot;
  LyricsDocument? _frozenLyrics;
  Duration _frozenLyricsOffset = Duration.zero;
  String? _frozenArtworkSource;
  String? _frozenArtworkFallback;
  Color? _frozenAccentColor;
  EchoMemory? _frozenEchoMemory;
  bool _includeEchoMemory = false;

  // Reuse an already-rendered clip if user shares and then taps Save without
  // changing the mode or selected moment window.
  String? _cachedSignature;
  MomentClipExportResult? _cachedResult;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _seedResolvedVideosFromWidget();
    _visualStyle = widget.visualStyle == MomentVisualStyle.customPhoto
        ? MomentVisualStyle.customPhoto
        : _defaultNonPhotoStyle;
    final initialSnapshot = ref.read(playerControllerProvider).value;
    _captureFrozenContext(initialSnapshot);
    final snapshot =
        _frozenSnapshot ?? const PlayerSnapshot(status: PlayerStatus.idle);
    final trackDuration = _resolveTrackDuration(snapshot);
    final initialStart =
        widget.initialStart ??
        _initialWindowStart(snapshot.position, trackDuration);
    final initialDuration =
        widget.initialDuration ?? MomentClipWindow.defaultDuration;
    if (widget.initialStart != null || widget.initialDuration != null) {
      _userAdjustedWindow = true;
    }
    _window = MomentClipWindow.resolve(
      requestedStart: initialStart,
      requestedDuration: initialDuration,
      trackDuration: trackDuration,
    );
    if (initialSnapshot == null) {
      ref.listenManual<AsyncValue<PlayerSnapshot>>(
        playerControllerProvider,
        (_, next) {
          final resolved = next.value;
          if (!mounted || _frozenSnapshot != null || resolved == null) return;
          _captureFrozenContext(resolved);
          if (_userAdjustedWindow) return;
          final dur = _resolveTrackDuration(resolved);
          final start = _initialWindowStart(resolved.position, dur);
          setState(() {
            _window = MomentClipWindow.resolve(
              requestedStart: start,
              requestedDuration: _window.duration,
              trackDuration: dur,
            );
          });
        },
      );
    }
    unawaited(_loadCapabilities());
    if (_pendingAnimatedRepairUri != null) {
      final pending = _pendingAnimatedRepairUri!;
      _pendingAnimatedRepairUri = null;
      unawaited(_repairPendingAnimatedUri(pending));
    }
    _startVisualPreviewLoop();
  }

  void _startVisualPreviewLoop() {
    if (AppPlatform.isFlutterTest) return;
    _visualLoopTimer?.cancel();
    _visualLoopLastTick = DateTime.now();
    _visualLoopTimer = Timer.periodic(const Duration(milliseconds: 66), (_) {
      final now = DateTime.now();
      final elapsed = now.difference(_visualLoopLastTick);
      _visualLoopLastTick = now;
      if (!mounted || _exporting || _auditioning) return;
      final clipDur = _window.duration;
      if (clipDur <= Duration.zero) return;
      final nextMs =
          (_previewPlayheadOffset.inMilliseconds + elapsed.inMilliseconds) %
          clipDur.inMilliseconds;
      setState(() {
        _previewPlayheadOffset = Duration(milliseconds: nextMs);
      });
    });
  }

  @override
  void didUpdateWidget(covariant MomentShareSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visualStyle != widget.visualStyle ||
        oldWidget.videoUri != widget.videoUri) {
      _resolvedCanvasUri = null;
      _resolvedAnimatedUri = null;
      _canvasUnavailable = false;
      _animatedUnavailable = false;
      _seedResolvedVideosFromWidget();
      _visualStyle = widget.visualStyle == MomentVisualStyle.customPhoto
          ? MomentVisualStyle.customPhoto
          : _defaultNonPhotoStyle;
    }
  }

  IconData _defaultVisualStyleIcon() => switch (_visualStyle) {
    MomentVisualStyle.canvas => Icons.movie_filter_rounded,
    MomentVisualStyle.animatedCover => Icons.motion_photos_on_rounded,
    MomentVisualStyle.hdCover => Icons.album_rounded,
    MomentVisualStyle.customPhoto => Icons.photo_camera_rounded,
  };

  Future<void> _pickCustomPhoto(ImageSource source) async {
    if (_exporting || _pickingPhoto) return;
    final strings = ref.read(appStringsProvider);
    setState(() {
      _pickingPhoto = true;
      _errorMessage = null;
    });
    try {
      String? selectedPath;
      if (widget.photoPickerOverride != null) {
        selectedPath = await widget.photoPickerOverride!(source);
      } else if (AppPlatform.isMobile) {
        SharedPreferences? prefs;
        if (AppPlatform.isAndroid) {
          prefs = await SharedPreferences.getInstance();
          await prefs.setBool(lyricsSharePhotoPendingKey, true);
        }
        try {
          final picked = await ImagePicker().pickImage(
            source: source,
            maxWidth: 2160,
            maxHeight: 2160,
            imageQuality: 95,
            requestFullMetadata: false,
          );
          selectedPath = picked?.path;
        } finally {
          await prefs?.remove(lyricsSharePhotoPendingKey);
        }
      } else {
        final picked = await FilePicker.pickFile(
          type: FileType.image,
          windowsOptions: const WindowsOptions(lockParentWindow: true),
          linuxOptions: const LinuxOptions(lockParentWindow: true),
        );
        selectedPath = picked?.path;
      }

      if (!mounted) return;
      if (selectedPath == null || selectedPath.trim().isEmpty) {
        return;
      }
      setState(() {
        _customPhotoPath = selectedPath;
        _customPhotoAspect = 9 / 16;
        _visualStyle = MomentVisualStyle.customPhoto;
        _photoScale = 1.0;
        _photoOffsetX = 0.0;
        _photoOffsetY = 0.0;
        _errorMessage = null;
      });
      unawaited(_updatePhotoAspect(selectedPath));
    } catch (e) {
      debugPrint('Moment photo pick failed: $e');
      if (mounted) {
        setState(() => _errorMessage = strings.shareMomentPhotoError);
      }
    } finally {
      if (mounted) {
        setState(() => _pickingPhoto = false);
      }
    }
  }

  Future<void> _updatePhotoAspect(String path) async {
    final aspect = await _probePhotoAspect(path);
    if (!mounted || _customPhotoPath != path) return;
    if ((_customPhotoAspect - aspect).abs() > 0.01) {
      setState(() => _customPhotoAspect = aspect);
    }
  }

  Future<double> _probePhotoAspect(String path) async {
    try {
      // Read image dimensions directly from file descriptor without copying
      // multi-megabyte photo bytes into the Dart heap.
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      ui.ImageDescriptor? descriptor;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        if (descriptor.width > 0 && descriptor.height > 0) {
          return descriptor.width / descriptor.height;
        }
      } finally {
        descriptor?.dispose();
        buffer.dispose();
      }
    } catch (_) {}
    return 9 / 16;
  }

  void _resetPhotoFraming() {
    setState(() {
      _photoScale = 1.0;
      _photoOffsetX = 0.0;
      _photoOffsetY = 0.0;
    });
  }

  void _handlePhotoScaleStart(ScaleStartDetails details) {
    _gestureStartScale = _photoScale;
    _gestureStartFocal = details.localFocalPoint;
    _gestureStartOffsetX = _photoOffsetX;
    _gestureStartOffsetY = _photoOffsetY;
  }

  void _handlePhotoScaleUpdate(
    ScaleUpdateDetails details,
    Size viewportSize,
  ) {
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return;
    final nextScale = (_gestureStartScale * details.scale).clamp(1.0, 2.8);
    final vpAspect = viewportSize.width / viewportSize.height;
    final coverWFrac = math.max(1.0, _customPhotoAspect / vpAspect);
    final coverHFrac = math.max(1.0, vpAspect / _customPhotoAspect);
    final maxOffsetX = math.max(0.0, (coverWFrac * nextScale - 1.0) * 0.5);
    final maxOffsetY = math.max(0.0, (coverHFrac * nextScale - 1.0) * 0.5);

    final delta = details.localFocalPoint - _gestureStartFocal;
    final rawOffsetX = _gestureStartOffsetX + (delta.dx / viewportSize.width);
    final rawOffsetY = _gestureStartOffsetY + (delta.dy / viewportSize.height);

    setState(() {
      _photoScale = nextScale;
      _photoOffsetX = rawOffsetX.clamp(-maxOffsetX, maxOffsetX);
      _photoOffsetY = rawOffsetY.clamp(-maxOffsetY, maxOffsetY);
    });
  }

  void _captureFrozenContext(PlayerSnapshot? snapshot) {
    if (snapshot == null) return;
    _frozenSnapshot = snapshot;
    _frozenLyrics = ref.read(currentLyricsDocumentProvider);
    _frozenLyricsOffset = ref.read(lyricsOffsetControllerProvider);
    final artwork = ref.read(playbackArtworkProvider);
    _frozenArtworkSource = widget.artworkSource ?? artwork.source ?? snapshot.thumbnailUrl;
    _frozenArtworkFallback = widget.artworkFallbackSource ?? artwork.fallback;
    _frozenAccentColor = widget.accentColor ?? ref.read(playbackArtworkColorProvider);
    _frozenEchoMemory = ref.read(activeTrackEchoMemoryProvider);
  }

  String _effectiveArtistCaption(String baseArtist) {
    final memory = _frozenEchoMemory;
    if (!_includeEchoMemory || memory == null) return baseArtist;
    final cleanNote = memory.note.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleanNote.isEmpty) return baseArtist;
    final shortNote = cleanNote.length > 42
        ? '${cleanNote.substring(0, 41)}…'
        : cleanNote;
    return '$baseArtist · “$shortNote”';
  }

  @override
  void dispose() {
    _visualLoopTimer?.cancel();
    _visualLoopTimer = null;
    _stopAudition(restorePlayback: false);
    if (_exporting) {
      unawaited(
        ref
            .read(momentClipExportServiceProvider)
            .cancelExport(jobId: _activeJobId),
      );
    }
    super.dispose();
  }

  Future<void> _loadCapabilities() async {
    final caps = await ref
        .read(momentClipExportServiceProvider)
        .probeCapabilities();
    if (!mounted || caps == null) return;
    setState(() => _capabilities = caps);
  }

  Duration _resolveTrackDuration(PlayerSnapshot snapshot) {
    final d = snapshot.duration;
    if (d != null && d > Duration.zero) return d;
    final lyrics = ref.read(currentLyricsDocumentProvider);
    if (lyrics != null && lyrics.lines.isNotEmpty) {
      return lyrics.lines.last.timestamp + const Duration(seconds: 12);
    }
    return const Duration(minutes: 3);
  }

  Duration _initialWindowStart(Duration currentPosition, Duration trackDuration) {
    // Anchor slightly before current position if lyrics exist so the active
    // phrase starts naturally instead of mid-word.
    final lyrics = ref.read(currentLyricsDocumentProvider);
    if (lyrics != null && lyrics.lines.isNotEmpty) {
      LyricLine? matched;
      for (final line in lyrics.lines) {
        if (line.timestamp <= currentPosition + const Duration(milliseconds: 400)) {
          matched = line;
        } else {
          break;
        }
      }
      if (matched != null) {
        return matched.timestamp;
      }
    }
    final maxStart = trackDuration - MomentClipWindow.defaultDuration;
    if (maxStart <= Duration.zero) return Duration.zero;
    if (currentPosition > maxStart) return maxStart;
    return currentPosition;
  }

  void _updateWindow(MomentClipWindow next) {
    if (next == _window) return;
    _userAdjustedWindow = true;
    setState(() {
      _window = next;
      _previewPlayheadOffset = Duration.zero;
      _errorMessage = null;
    });
    if (_auditioning) {
      unawaited(_seekForAudition(next.start));
    }
  }

  Future<void> _seekForAudition(Duration position) async {
    try {
      await ref.read(playerControllerProvider.notifier).seek(position);
    } catch (_) {}
  }

  Future<void> _toggleAudition() async {
    if (_auditioning) {
      _stopAudition(restorePlayback: false);
      try {
        await ref.read(playerControllerProvider.notifier).pause();
      } catch (_) {}
      return;
    }

    final snapshot =
        ref.read(playerControllerProvider).value ??
        const PlayerSnapshot(status: PlayerStatus.idle);
    _wasPlayingBeforeAudition = snapshot.status == PlayerStatus.playing;
    final controller = ref.read(playerControllerProvider.notifier);
    final resumeOffset = _previewPlayheadOffset < _window.duration
        ? _previewPlayheadOffset
        : Duration.zero;
    setState(() {
      _auditioning = true;
      _previewPlayheadOffset = resumeOffset;
    });

    try {
      await controller.seek(_window.start + resumeOffset);
      if (!_wasPlayingBeforeAudition) {
        await controller.resume();
      }
    } catch (_) {}

    _auditionTimer?.cancel();
    _auditionTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (!mounted || !_auditioning) return;
      final currentPos =
          ref.read(playerControllerProvider).value?.position ?? Duration.zero;
      if (currentPos >= _window.end) {
        unawaited(_seekForAudition(_window.start));
        setState(() => _previewPlayheadOffset = Duration.zero);
        return;
      }
      final offset = currentPos - _window.start;
      setState(() {
        _previewPlayheadOffset = offset < Duration.zero
            ? Duration.zero
            : offset > _window.duration
            ? _window.duration
            : offset;
      });
    });
  }

  void _stopAudition({required bool restorePlayback}) {
    _auditionTimer?.cancel();
    _auditionTimer = null;
    _visualLoopLastTick = DateTime.now();
    if (_auditioning && mounted) {
      setState(() {
        _auditioning = false;
      });
    } else {
      _auditioning = false;
    }
    if (restorePlayback && !_wasPlayingBeforeAudition) {
      unawaited(ref.read(playerControllerProvider.notifier).pause());
    }
  }

  Future<MomentExportableAudioSource?> _resolveAudioSource(
    PlayerSnapshot snapshot,
  ) async {
    final controller = ref.read(playerControllerProvider.notifier);
    final sourceUrl = snapshot.sourceUrl?.trim();

    if (sourceUrl != null && sourceUrl.isNotEmpty) {
      final prepared = controller.preparedAudioSourceFor(sourceUrl);
      if (prepared != null && prepared.uri.toString().trim().isNotEmpty) {
        return MomentExportableAudioSource(
          uri: prepared.uri.toString(),
          httpHeaders: prepared.httpHeaders ?? const <String, String>{},
        );
      }
      final remoteTrack = controller.currentRemoteTrackFor(sourceUrl);
      final streamUrl = remoteTrack?.streamUrl?.trim();
      if (streamUrl != null && streamUrl.isNotEmpty) {
        return MomentExportableAudioSource(
          uri: streamUrl,
          httpHeaders: remoteTrack?.httpHeaders ?? const <String, String>{},
        );
      }
    }

    final localTrack = controller.currentLocalTrackFor(snapshot.trackId);
    if (localTrack != null && localTrack.filePath.trim().isNotEmpty) {
      return MomentExportableAudioSource(uri: localTrack.filePath.trim());
    }

    if (sourceUrl != null &&
        sourceUrl.isNotEmpty &&
        (sourceUrl.startsWith('/') ||
            sourceUrl.startsWith('file://') ||
            sourceUrl.startsWith('content://'))) {
      return MomentExportableAudioSource(uri: sourceUrl);
    }

    // Build candidate TrackInfo for disk-cache lookup or on-demand stream
    // resolution (covers restored sessions, Spotify-Connect / remote sync, and
    // streams whose resolved URL wasn't cached in PlayerController memory).
    final trackUrl = _resolveTrackWatchUrl(snapshot);
    if (trackUrl != null) {
      final candidate =
          controller.currentRemoteTrackFor(trackUrl) ??
          TrackInfo(
            id: snapshot.trackId ?? trackUrl,
            title: snapshot.title ?? 'Inutix Music',
            artist: snapshot.artist ?? 'Inutix Music',
            url: trackUrl,
            thumbnailUrl: snapshot.thumbnailUrl,
            duration: snapshot.duration,
            album: snapshot.album,
          );

      // 1. Check disk audio cache first (instant, zero network).
      try {
        final cachedFile = await ref
            .read(remotePlaybackCacheProvider)
            .cachedFile(candidate);
        if (cachedFile != null && await cachedFile.exists()) {
          return MomentExportableAudioSource(uri: cachedFile.path);
        }
      } catch (_) {}

      // 2. Resolve direct audio stream URL + headers on-demand.
      try {
        final resolved = await ref
            .read(audioStreamResolverProvider)
            .resolve(candidate);
        final uri = resolved.streamUrl.trim();
        if (uri.isNotEmpty) {
          return MomentExportableAudioSource(
            uri: uri,
            httpHeaders: resolved.httpHeaders ?? const <String, String>{},
          );
        }
      } catch (e) {
        debugPrint('Moment audio stream resolution failed: $e');
      }
    }
    return null;
  }

  String? _resolveTrackWatchUrl(PlayerSnapshot snapshot) {
    final sourceUrl = snapshot.sourceUrl?.trim();
    if (sourceUrl != null &&
        (sourceUrl.startsWith('http://') || sourceUrl.startsWith('https://'))) {
      return sourceUrl;
    }
    final trackId = snapshot.trackId?.trim();
    if (trackId != null &&
        RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(trackId)) {
      return 'https://music.youtube.com/watch?v=$trackId';
    }
    return null;
  }

  String _currentExportSignature(
    PlayerSnapshot snapshot,
    Duration lyricsOffset,
    bool lyricsCentered,
  ) =>
      '${snapshot.trackId}|${_mode.wireValue}|${_visualStyle.wireValue}|${_window.start.inMilliseconds}|${_window.end.inMilliseconds}|${lyricsOffset.inMilliseconds}|$lyricsCentered|$_activeVideoUri|$_customPhotoPath|${_photoPreset.wireValue}|${_photoFilterIntensity.toStringAsFixed(2)}|${_photoDimAmount.toStringAsFixed(2)}|${_photoScale.toStringAsFixed(2)}|${_photoOffsetX.toStringAsFixed(3)}|${_photoOffsetY.toStringAsFixed(3)}';

  Future<void> _exportAndDeliver({required bool share}) async {
    if (_exporting) return;
    final strings = ref.read(appStringsProvider);
    if (_isCustomPhoto && !_hasCustomPhoto) {
      setState(() => _errorMessage = strings.shareMomentPhotoRequired);
      return;
    }
    final snapshot =
        _frozenSnapshot ??
        ref.read(playerControllerProvider).value ??
        const PlayerSnapshot(status: PlayerStatus.idle);
    final service = ref.read(momentClipExportServiceProvider);

    _stopAudition(restorePlayback: false);
    if (ref.read(playerControllerProvider).value?.status == PlayerStatus.playing) {
      unawaited(ref.read(playerControllerProvider.notifier).pause());
    }

    final lyricsDoc = _frozenLyrics ?? ref.read(currentLyricsDocumentProvider);
    final lyricsOffset = _frozenLyrics != null
        ? _frozenLyricsOffset
        : ref.read(lyricsOffsetControllerProvider);
    final settings = ref.read(settingsControllerProvider).value;
    final lyricsCentered =
        settings?.lyricsTextAlignment == LyricsTextAlignment.centered;
    final artwork = ref.read(playbackArtworkProvider);
    final visualCache = ref.read(playbackVisualCacheProvider);
    final preferredArt = _frozenArtworkSource ?? widget.artworkSource ?? artwork.source;
    final resolvedArtwork = preferredArt == null
        ? null
        : (visualCache.coverPathFor(preferredArt) ?? preferredArt);
    final accentColor =
        _frozenAccentColor ??
        widget.accentColor ??
        ref.read(playbackArtworkColorProvider) ??
        Theme.of(context).colorScheme.primary;

    final signature = _currentExportSignature(
      snapshot,
      lyricsOffset,
      lyricsCentered,
    );

    final title = (snapshot.title ?? '').trim().isNotEmpty
        ? snapshot.title!.trim()
        : 'Inutix Music';
    final baseArtist = (snapshot.artist ?? '').trim().isNotEmpty
        ? snapshot.artist!.trim()
        : 'Inutix Music';
    final artist = _effectiveArtistCaption(baseArtist);
    final effectiveSignature = '$signature|mem:$_includeEchoMemory';

    MomentClipExportResult? result;
    if (_cachedSignature == effectiveSignature && _cachedResult != null) {
      result = _cachedResult;
    } else {
      final jobId = 'moment_${DateTime.now().microsecondsSinceEpoch}';
      setState(() {
        _exporting = true;
        _activeJobId = jobId;
        _exportStage = MomentExportStage.preparing;
        _exportProgress = 0.02;
        _errorMessage = null;
      });

      final audioSource = await _resolveAudioSource(snapshot);
      if (!mounted) return;
      if (audioSource == null || !audioSource.isValid) {
        setState(() {
          _exporting = false;
          _activeJobId = null;
          _errorMessage = strings.shareMomentNoAudio;
        });
        return;
      }

      final effectiveVideoUri = _activeVideoUri;
      final request = MomentClipExportRequest(
        jobId: jobId,
        mode: _mode,
        title: title,
        artist: artist,
        album: snapshot.album,
        audioSource: audioSource,
        videoUri: effectiveVideoUri,
        videoStartOffset: widget.videoStartOffset,
        artworkSource: resolvedArtwork ?? widget.artworkFallbackSource,
        visualStyle: _visualStyle,
        customPhotoPath: _isCustomPhoto ? _customPhotoPath : null,
        photoPreset: _photoPreset,
        photoFilterIntensity: _photoFilterIntensity,
        photoDimAmount: _photoDimAmount,
        photoScale: _photoScale,
        photoOffsetX: _photoOffsetX,
        photoOffsetY: _photoOffsetY,
        accentColorArgb: accentColor.toARGB32(),
        start: _window.start,
        end: _window.end,
        trackDuration: _window.trackDuration,
        lyricsOffset: lyricsOffset,
        lyricsCentered: lyricsCentered,
        lyricsProviderLabel: lyricsDoc?.provider,
        lyrics: lyricsDoc?.lines ?? const <LyricLine>[],
      );

      try {
        result = await service.exportMoment(
          request,
          onProgress: (p) {
            if (!mounted) return;
            setState(() {
              _exportStage = p.stage;
              _exportProgress = p.progress;
            });
          },
        );
        _cachedSignature = effectiveSignature;
        _cachedResult = result;
      } on MomentExportCancelledException {
        if (mounted) {
          setState(() {
            _exporting = false;
            _activeJobId = null;
          });
        }
        return;
      } catch (e) {
        debugPrint('Moment clip export failed: $e');
        if (mounted) {
          setState(() {
            _exporting = false;
            _activeJobId = null;
            _errorMessage = strings.shareMomentFailed;
          });
        }
        return;
      } finally {
        if (mounted) {
          setState(() {
            _exporting = false;
            _activeJobId = null;
          });
        }
      }
    }

    if (!mounted || result == null) return;

    try {
      if (share) {
        final origin = _shareOriginRect();
        const linkCodec = InutilTrackLinkCodec();
        final startSec = _window.start.inSeconds;
        final momentLink =
            linkCodec.tryShareUriFromCandidate(
              snapshot.sourceUrl ?? '',
              startSeconds: startSec,
            ) ??
            linkCodec.tryShareUriFromCandidate(
              snapshot.trackId ?? '',
              startSeconds: startSec,
            );
        final isSpanish = strings.language != 'en';
        final shareCaption = momentLink != null
            ? (isSpanish
                  ? '🎧 $title — $baseArtist\nEscucha este momento en Inutix Music:\n$momentLink'
                  : '🎧 $title — $baseArtist\nListen to this moment on Inutix Music:\n$momentLink')
            : (isSpanish
                  ? '🎧 $title — $baseArtist · Por Inutix Music'
                  : '🎧 $title — $baseArtist · By Inutix Music');
        await service.shareClip(
          filePath: result.outputPath,
          title: '$title - $artist',
          sharePositionOrigin: origin,
          text: shareCaption,
        );
      } else {
        final saved = await service.saveClip(
          filePath: result.outputPath,
          title: '$title - $artist',
        );
        if (mounted && saved != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(strings.shareMomentSaved)),
          );
        }
      }
    } catch (e) {
      debugPrint('Moment clip delivery failed: $e');
      if (mounted) {
        setState(() => _errorMessage = strings.shareMomentFailed);
      }
    }
  }

  Future<void> _exportDesktopMoment() async {
    if (_exporting) return;
    final strings = ref.read(appStringsProvider);
    if (_isCustomPhoto && !_hasCustomPhoto) {
      setState(() => _errorMessage = strings.shareMomentPhotoRequired);
      return;
    }
    final boundary =
        _previewCaptureKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) {
      setState(() => _errorMessage = strings.shareMomentFailed);
      return;
    }

    _stopAudition(restorePlayback: false);
    final snapshot =
        _frozenSnapshot ??
        ref.read(playerControllerProvider).value ??
        const PlayerSnapshot(status: PlayerStatus.idle);
    final title = (snapshot.title ?? '').trim().isNotEmpty
        ? snapshot.title!.trim()
        : 'Inutix Music';

    setState(() {
      _exporting = true;
      _exportStage = MomentExportStage.video;
      _exportProgress = 0.35;
      _errorMessage = null;
    });

    try {
      final width = boundary.size.width > 0 ? boundary.size.width : 360.0;
      final pixelRatio = (1080.0 / width).clamp(1.5, 4.5);
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final pngBytes = byteData?.buffer.asUint8List();
      if (pngBytes == null || pngBytes.isEmpty) {
        throw StateError('Unable to encode Moment preview PNG.');
      }

      if (mounted) {
        setState(() => _exportProgress = 0.65);
      }
      final audioSource = await _resolveAudioSource(snapshot);
      const exporter = DesktopMomentExporter();
      final exported = await exporter.export(
        cardPngBytes: pngBytes,
        title: title,
        audioUri: audioSource?.uri,
        audioHeaders: audioSource?.httpHeaders ?? const <String, String>{},
        start: _window.start,
        duration: _window.duration,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            exported.isVideoMp4
                ? strings.choose(
                    'Clip MP4 HD guardado: ${exported.outputPath}',
                    'HD MP4 clip saved: ${exported.outputPath}',
                  )
                : strings.choose(
                    'Tarjeta HD 1080p guardada: ${exported.outputPath}',
                    'HD 1080p card saved: ${exported.outputPath}',
                  ),
          ),
        ),
      );
    } catch (e) {
      debugPrint('Desktop moment export failed: $e');
      if (mounted) {
        setState(() => _errorMessage = strings.shareMomentFailed);
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _exportProgress = 0.0;
        });
      }
    }
  }

  Rect _shareOriginRect() {
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return const Rect.fromLTWH(0, 0, 1, 1);
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _cancelActiveExport() async {
    final jobId = _activeJobId;
    await ref.read(momentClipExportServiceProvider).cancelExport(jobId: jobId);
  }

  String _stageLabel(AppStrings strings) => switch (_exportStage) {
    MomentExportStage.preparing => strings.shareMomentStagePreparing,
    MomentExportStage.audio => strings.shareMomentStageAudio,
    MomentExportStage.video =>
      _exportProgress > 0.90
          ? strings.shareMomentStageFinalizing
          : strings.shareMomentStageVideo,
    MomentExportStage.done => strings.shareMomentStageFinalizing,
  };

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final liveMeta = _frozenSnapshot != null
        ? null
        : ref.watch(
            playerControllerProvider.select((p) {
              final s = p.value;
              if (s == null) return null;
              return (
                status: s.status,
                trackId: s.trackId,
                title: s.title,
                artist: s.artist,
                album: s.album,
                thumbnailUrl: s.thumbnailUrl,
                duration: s.duration,
              );
            }),
          );
    final snapshot =
        _frozenSnapshot ??
        (liveMeta != null
            ? PlayerSnapshot(
                status: liveMeta.status,
                trackId: liveMeta.trackId,
                title: liveMeta.title,
                artist: liveMeta.artist,
                album: liveMeta.album,
                thumbnailUrl: liveMeta.thumbnailUrl,
                duration: liveMeta.duration,
              )
            : const PlayerSnapshot(status: PlayerStatus.idle));
    final lyricsDoc = _frozenLyrics ?? ref.watch(currentLyricsDocumentProvider);
    final lyricsOffset = _frozenLyrics != null
        ? _frozenLyricsOffset
        : ref.watch(lyricsOffsetControllerProvider);
    final artwork = ref.watch(playbackArtworkProvider);
    final accent =
        _frozenAccentColor ??
        widget.accentColor ??
        ref.watch(playbackArtworkColorProvider) ??
        Theme.of(context).colorScheme.primary;
    final title = (snapshot.title ?? '').trim().isNotEmpty
        ? snapshot.title!.trim()
        : 'Inutix Music';
    final baseArtist = (snapshot.artist ?? '').trim().isNotEmpty
        ? snapshot.artist!.trim()
        : 'Inutix Music';
    final artist = _effectiveArtistCaption(baseArtist);
    final artworkSource =
        _frozenArtworkSource ?? widget.artworkSource ?? artwork.source;
    final artworkFallback =
        _frozenArtworkFallback ?? widget.artworkFallbackSource ?? artwork.fallback;
    final lyrics = lyricsDoc?.lines ?? const <LyricLine>[];
    final previewSongTime = _window.start + _previewPlayheadOffset;

    final spanish = strings.language != 'en';

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. CLEAN TOP BAR (OUTSIDE preview — zero overlap over Story header,
              //    generous room so "Letras" / "Reproductor" never clips).
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                child: Row(
                  children: [
                    _PreviewCircleButton(
                      key: const ValueKey('moment-share-close'),
                      icon: Icons.close_rounded,
                      tooltip: strings.close,
                      onTap: _exporting
                          ? null
                          : () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        child: Row(
                          children: [
                            _ModePill(
                              key: const ValueKey('moment-mode-lyrics'),
                              label: strings.shareMomentModeLyrics,
                              icon: Icons.lyrics_rounded,
                              selected: _mode == MomentClipMode.lyrics,
                              onTap: _exporting
                                  ? null
                                  : () => setState(() {
                                      _mode = MomentClipMode.lyrics;
                                      _errorMessage = null;
                                    }),
                            ),
                            _ModePill(
                              key: const ValueKey('moment-mode-player'),
                              label: strings.shareMomentModePlayer,
                              icon: Icons.play_circle_outline_rounded,
                              selected: _mode == MomentClipMode.player,
                              onTap: _exporting
                                  ? null
                                  : () => setState(() {
                                      _mode = MomentClipMode.player;
                                      _errorMessage = null;
                                    }),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _PreviewCircleButton(
                      icon: _auditioning
                          ? Icons.pause_rounded
                          : Icons.volume_up_rounded,
                      tooltip: _auditioning
                          ? strings.shareMomentPauseAudition
                          : strings.shareMomentPreviewAudition,
                      onTap: _exporting ? null : _toggleAudition,
                    ),
                  ],
                ),
              ),

              // 2. FULL-HEIGHT 9:16 LIVE STORY PREVIEW + OVERLAY TOOL DRAWER
              //    Zero overlap at top or bottom; drawers overlay cleanly from
              //    the bottom without shrinking or shifting the 9:16 canvas.
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: 9 / 16,
                          child: LayoutBuilder(
                            builder: (context, previewConstraints) {
                              final canPanZoom =
                                  _isCustomPhoto &&
                                  _hasCustomPhoto &&
                                  !_exporting &&
                                  _activeTool == null;
                              return GestureDetector(
                                onTap: _exporting
                                    ? null
                                    : () {
                                        if (_activeTool != null) {
                                          setState(() => _activeTool = null);
                                        } else {
                                          _toggleAudition();
                                        }
                                      },
                                onScaleStart: canPanZoom
                                    ? _handlePhotoScaleStart
                                    : null,
                                onScaleUpdate: canPanZoom
                                    ? (details) => _handlePhotoScaleUpdate(
                                        details,
                                        previewConstraints.biggest,
                                      )
                                    : null,
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(24),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.24),
                                        blurRadius: 32,
                                        spreadRadius: 1,
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(24),
                                    child: RepaintBoundary(
                                      key: _previewCaptureKey,
                                      child: _MomentLivePreviewCard(
                                        mode: _mode,
                                        visualStyle: _visualStyle,
                                        title: title,
                                        artist: artist,
                                        album: snapshot.album,
                                        artworkSource: artworkSource,
                                        artworkFallbackSource: artworkFallback,
                                        videoUri: _activeVideoUri,
                                        videoStartOffset:
                                            widget.videoStartOffset,
                                        accentColor: accent,
                                        lyrics: lyrics,
                                        lyricsOffset: lyricsOffset,
                                        songTime: previewSongTime,
                                        trackDuration: _window.trackDuration,
                                        isPlayingVideo: !_exporting,
                                        customPhotoPath: _customPhotoPath,
                                        customPhotoAspect: _customPhotoAspect,
                                        photoPreset: _photoPreset,
                                        photoFilterIntensity:
                                            _photoFilterIntensity,
                                        photoDimAmount: _photoDimAmount,
                                        photoScale: _photoScale,
                                        photoOffsetX: _photoOffsetX,
                                        photoOffsetY: _photoOffsetY,
                                        pickingPhoto: _pickingPhoto,
                                        strings: strings,
                                        onPickCamera: () => unawaited(
                                          _pickCustomPhoto(ImageSource.camera),
                                        ),
                                        onPickGallery: () => unawaited(
                                          _pickCustomPhoto(ImageSource.gallery),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                    if (_activeTool != null)
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => setState(() => _activeTool = null),
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.36),
                          ),
                        ),
                      ),

                    // Spacious full-size editing drawer overlaying from bottom
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => SizeTransition(
                          sizeFactor: anim,
                          axisAlignment: -1,
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: _activeTool == null
                            ? const SizedBox.shrink(
                                key: ValueKey('moment-drawer-closed'),
                              )
                            : _buildActiveToolDrawer(
                                context: context,
                                tool: _activeTool!,
                                strings: strings,
                                spanish: spanish,
                                accent: accent,
                                lyrics: lyrics,
                              ),
                      ),
                    ),
                  ],
                ),
              ),

              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 2),
                  child: Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFFF8A80),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),

              // 3. CLEAN BOTTOM STUDIO DOCK (OUTSIDE preview — zero overlap
              //    over the Inutix Music watermark).
              if (!_exporting)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: _StudioDockButton(
                          key: const ValueKey('moment-tool-backdrop'),
                          icon: _isCustomPhoto
                              ? Icons.photo_camera_rounded
                              : _defaultVisualStyleIcon(),
                          label: spanish ? 'Fondo' : 'Backdrop',
                          badge: _isCustomPhoto
                              ? (spanish ? 'Foto' : 'Photo')
                              : null,
                          selected:
                              _activeTool == _MomentEditorTool.backdrop,
                          accent: accent,
                          onTap: () =>
                              _toggleEditorTool(_MomentEditorTool.backdrop),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _StudioDockButton(
                          key: const ValueKey('moment-tool-filters'),
                          icon: Icons.auto_fix_high_rounded,
                          label: spanish ? 'Filtros' : 'Filters',
                          badge: _isCustomPhoto && _hasCustomPhoto
                              ? _photoPreset.label.split(' ').first
                              : null,
                          selected:
                              _activeTool == _MomentEditorTool.filters,
                          accent: accent,
                          onTap: () {
                            if (!_isCustomPhoto) {
                              setState(() {
                                _visualStyle = MomentVisualStyle.customPhoto;
                                _activeTool = _hasCustomPhoto
                                    ? _MomentEditorTool.filters
                                    : _MomentEditorTool.backdrop;
                                _errorMessage = null;
                              });
                            } else {
                              _toggleEditorTool(_MomentEditorTool.filters);
                            }
                          },
                        ),
                      ),
                      if (lyrics.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: _StudioDockButton(
                            key: const ValueKey('moment-tool-lyrics'),
                            icon: Icons.format_quote_rounded,
                            label: spanish ? 'Letra' : 'Lyrics',
                            selected:
                                _activeTool == _MomentEditorTool.lyrics,
                            accent: accent,
                            onTap: () =>
                                _toggleEditorTool(_MomentEditorTool.lyrics),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Expanded(
                        child: _StudioDockButton(
                          key: const ValueKey('moment-tool-trim'),
                          icon: Icons.content_cut_rounded,
                          label: spanish ? 'Recorte' : 'Trim',
                          badge: '${_window.duration.inSeconds}s',
                          selected: _activeTool == _MomentEditorTool.trim,
                          accent: accent,
                          onTap: () =>
                              _toggleEditorTool(_MomentEditorTool.trim),
                        ),
                      ),
                    ],
                  ),
                ),

              // Primary export CTA bar (Guardar + Compartir / Exportar HD)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: _exporting
                    ? _ExportProgressBar(
                        label: _stageLabel(strings),
                        progress: _exportProgress,
                        accentColor: accent,
                        cancelLabel: strings.cancel,
                        onCancel: _cancelActiveExport,
                      )
                    : !ref.watch(momentClipExportServiceProvider).isSupported
                    ? Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const ValueKey('moment-copy-link-button'),
                              onPressed: () {
                                const linkCodec = InutilTrackLinkCodec();
                                final startSec = _window.start.inSeconds;
                                final link =
                                    linkCodec.tryShareUriFromCandidate(
                                      snapshot.sourceUrl ?? '',
                                      startSeconds: startSec,
                                    ) ??
                                    linkCodec.tryShareUriFromCandidate(
                                      snapshot.trackId ?? '',
                                      startSeconds: startSec,
                                    );
                                final text = link != null
                                    ? '🎧 $title — $baseArtist\n$link'
                                    : '🎧 $title — $baseArtist (${formatDuration(_window.start)})';
                                unawaited(
                                  Clipboard.setData(ClipboardData(text: text)),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      strings.choose(
                                        'Enlace del momento copiado',
                                        'Moment link copied',
                                      ),
                                    ),
                                  ),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.24),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              icon: const Icon(Icons.link_rounded, size: 19),
                              label: Text(
                                strings.choose('Enlace', 'Link'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: FilledButton.icon(
                              key: const ValueKey(
                                'moment-desktop-export-button',
                              ),
                              onPressed: () =>
                                  unawaited(_exportDesktopMoment()),
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              icon: const Icon(
                                Icons.movie_creation_outlined,
                                size: 20,
                              ),
                              label: Text(
                                strings.choose(
                                  'Exportar HD (MP4)',
                                  'Export HD (MP4)',
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const ValueKey('moment-save-button'),
                              onPressed: () =>
                                  unawaited(_exportAndDeliver(share: false)),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.08,
                                ),
                                side: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.22),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 20,
                              ),
                              label: Text(
                                strings.shareMomentSaveAction,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: FilledButton.icon(
                              key: _shareButtonKey,
                              onPressed: () =>
                                  unawaited(_exportAndDeliver(share: true)),
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              icon: const Icon(
                                Icons.ios_share_rounded,
                                size: 20,
                              ),
                              label: Text(
                                strings.shareMomentShareAction,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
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

  Widget _buildActiveToolDrawer({
    required BuildContext context,
    required _MomentEditorTool tool,
    required AppStrings strings,
    required bool spanish,
    required Color accent,
    required List<LyricLine> lyrics,
  }) {
    final drawerTitle = switch (tool) {
      _MomentEditorTool.backdrop => spanish ? 'Fondo del momento' : 'Backdrop',
      _MomentEditorTool.filters =>
        spanish ? 'Filtros y balance' : 'Filters & balance',
      _MomentEditorTool.lyrics =>
        spanish ? 'Elegir frase de la letra' : 'Pick lyric line',
      _MomentEditorTool.trim =>
        spanish ? 'Recorte y duración' : 'Trim & duration',
    };

    return Container(
      key: ValueKey('moment-drawer-${tool.name}'),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: const Color(0xEE111418),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 28,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        drawerTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    if (tool == _MomentEditorTool.trim) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${_capabilities.height >= 1920 ? '1080p' : '720p'}·${_capabilities.fps}',
                          style: TextStyle(
                            color: accent,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              TextButton(
                key: const ValueKey('moment-drawer-done'),
                onPressed: () => setState(() => _activeTool = null),
                style: TextButton.styleFrom(
                  foregroundColor: accent,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                child: Text(
                  spanish ? 'Listo' : 'Done',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          switch (tool) {
            _MomentEditorTool.backdrop => _buildBackdropDrawerBody(
              strings: strings,
              spanish: spanish,
              accent: accent,
            ),
            _MomentEditorTool.filters => _buildFiltersDrawerBody(
              strings: strings,
              spanish: spanish,
              accent: accent,
            ),
            _MomentEditorTool.lyrics => _buildLyricsDrawerBody(
              lyrics: lyrics,
              accent: accent,
            ),
            _MomentEditorTool.trim => _buildTrimDrawerBody(accent: accent),
          },
        ],
      ),
    );
  }

  Widget _buildBackdropDrawerBody({
    required AppStrings strings,
    required bool spanish,
    required Color accent,
  }) {
    final supportsVideo =
        AppPlatform.supportsRemoteArtworkVideo || AppPlatform.isFlutterTest;
    final canvasSubtitle = _loadingCanvas
        ? (spanish ? 'Buscando…' : 'Loading…')
        : _resolvedCanvasUri != null
        ? (spanish ? 'Listo' : 'Ready')
        : _canvasUnavailable
        ? (spanish ? 'No disp.' : 'N/A')
        : (spanish ? 'Cargar' : 'Fetch');
    final animatedSubtitle = _loadingAnimated
        ? (spanish ? 'Buscando…' : 'Loading…')
        : _resolvedAnimatedUri != null
        ? (spanish ? 'Listo' : 'Ready')
        : _animatedUnavailable
        ? (spanish ? 'No disp.' : 'N/A')
        : (spanish ? 'Cargar' : 'Fetch');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (supportsVideo) ...[
              Expanded(
                child: _BigOptionCard(
                  key: const ValueKey('moment-visual-canvas'),
                  icon: Icons.movie_filter_rounded,
                  title: 'Canvas',
                  subtitle: canvasSubtitle,
                  selected: _visualStyle == MomentVisualStyle.canvas,
                  loading: _loadingCanvas,
                  disabled: _canvasUnavailable,
                  accent: accent,
                  onTap: () => unawaited(_selectOrFetchCanvas()),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: _BigOptionCard(
                  key: const ValueKey('moment-visual-animated'),
                  icon: Icons.auto_awesome_rounded,
                  title: spanish ? 'Animada' : 'Animated',
                  subtitle: animatedSubtitle,
                  selected: _visualStyle == MomentVisualStyle.animatedCover,
                  loading: _loadingAnimated,
                  disabled: _animatedUnavailable,
                  accent: accent,
                  onTap: () => unawaited(_selectOrFetchAnimatedCover()),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: _BigOptionCard(
                key: const ValueKey('moment-visual-hd-cover'),
                icon: Icons.album_rounded,
                title: strings.choose('Portada', 'Cover'),
                subtitle: 'HD',
                selected: _visualStyle == MomentVisualStyle.hdCover,
                accent: accent,
                onTap: () => setState(() {
                  _visualStyle = MomentVisualStyle.hdCover;
                  _errorMessage = null;
                }),
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: _BigOptionCard(
                key: const ValueKey('moment-visual-photo'),
                icon: Icons.photo_camera_rounded,
                title: strings.shareMomentBgPhoto,
                subtitle: spanish ? 'Cámara' : 'Camera',
                selected: _isCustomPhoto,
                accent: accent,
                onTap: () => setState(() {
                  _visualStyle = MomentVisualStyle.customPhoto;
                  _errorMessage = null;
                }),
              ),
            ),
          ],
        ),
        if (_canvasUnavailable && _visualStyle == MomentVisualStyle.hdCover) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: Colors.white.withValues(alpha: 0.62),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  spanish
                      ? 'Esta pista no tiene Canvas oficial · puedes probar Animada, Portada HD o Tu foto.'
                      : 'No official Canvas found · try Animated, HD Cover, or Your photo.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.66),
                    fontSize: 11.5,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (_isCustomPhoto) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('moment-photo-retake-camera'),
                  onPressed: _pickingPhoto
                      ? null
                      : () => unawaited(_pickCustomPhoto(ImageSource.camera)),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.camera_alt_rounded, size: 19),
                  label: Text(
                    strings.shareMomentTakePhoto,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('moment-photo-retake-gallery'),
                  onPressed: _pickingPhoto
                      ? null
                      : () => unawaited(_pickCustomPhoto(ImageSource.gallery)),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.12),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.photo_library_rounded, size: 19),
                  label: Text(
                    strings.shareMomentChooseGallery,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_hasCustomPhoto) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.pinch_rounded,
                  size: 15,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    spanish
                        ? 'Cierra este panel para mover o hacer zoom directo en tu foto.'
                        : 'Close this panel to pinch & drag directly on your photo.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.68),
                      fontSize: 11.8,
                    ),
                  ),
                ),
                if (_hasPhotoFramingAdjusted)
                  TextButton.icon(
                    key: const ValueKey('moment-photo-reset'),
                    onPressed: _resetPhotoFraming,
                    style: TextButton.styleFrom(
                      foregroundColor: accent,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(
                      Icons.center_focus_strong_rounded,
                      size: 16,
                    ),
                    label: Text(
                      strings.shareMomentPhotoReset,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
        if (_frozenEchoMemory != null) ...[
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            key: const ValueKey('moment-include-echo-memory'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            dense: true,
            activeTrackColor: accent,
            title: const Text(
              'Echo Memory',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              spanish
                  ? 'Mostrar tu nota personal en la tarjeta'
                  : 'Show your personal note on the card',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 11.5,
              ),
            ),
            value: _includeEchoMemory,
            onChanged: (v) => setState(() => _includeEchoMemory = v),
          ),
        ],
      ],
    );
  }

  Widget _buildFiltersDrawerBody({
    required AppStrings strings,
    required bool spanish,
    required Color accent,
  }) {
    if (!_hasCustomPhoto) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            spanish
                ? 'Primero elige o toma una foto para aplicar los filtros editoriales y de gym.'
                : 'Take or choose a photo first to apply editorial & gym presets.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () =>
                      unawaited(_pickCustomPhoto(ImageSource.camera)),
                  icon: const Icon(Icons.camera_alt_rounded, size: 18),
                  label: Text(strings.shareMomentTakePhoto),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () =>
                      unawaited(_pickCustomPhoto(ImageSource.gallery)),
                  icon: const Icon(Icons.photo_library_rounded, size: 18),
                  label: Text(strings.shareMomentChooseGallery),
                ),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 68,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: MomentPhotoPreset.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final preset = MomentPhotoPreset.values[index];
              final selected = _photoPreset == preset;
              final swatchColor = preset == MomentPhotoPreset.nightPulse
                  ? accent
                  : Color(preset.swatchArgb);
              return GestureDetector(
                key: ValueKey('moment-photo-preset-${preset.wireValue}'),
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _photoPreset = preset;
                    _errorMessage = null;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 96,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: selected
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.16),
                      width: selected ? 1.5 : 0.9,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: swatchColor,
                          border: Border.all(
                            color: selected ? Colors.black26 : Colors.white54,
                            width: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        preset.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected
                              ? Colors.black
                              : Colors.white.withValues(alpha: 0.92),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        // Full-width comfortable sliders (zero tiny squished 2-col controls)
        _FullSizePhotoSlider(
          sliderKey: const ValueKey('moment-photo-intensity-slider'),
          icon: Icons.auto_fix_high_rounded,
          label: strings.shareMomentFilterIntensity,
          value: _photoFilterIntensity,
          accentColor: accent,
          enabled: !_exporting,
          onChanged: (v) => setState(() => _photoFilterIntensity = v),
        ),
        const SizedBox(height: 8),
        _FullSizePhotoSlider(
          sliderKey: const ValueKey('moment-photo-dim-slider'),
          icon: Icons.contrast_rounded,
          label: strings.shareMomentPhotoDim,
          value: _photoDimAmount,
          accentColor: accent,
          enabled: !_exporting,
          onChanged: (v) => setState(() => _photoDimAmount = v),
        ),
      ],
    );
  }

  Widget _buildLyricsDrawerBody({
    required List<LyricLine> lyrics,
    required Color accent,
  }) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: lyrics.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final line = lyrics[index];
          final isAnchor =
              (line.timestamp - _window.start).abs() <
              const Duration(milliseconds: 650);
          return Material(
            key: ValueKey('moment-lyric-anchor-$index'),
            color: isAnchor
                ? accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _exporting
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      _updateWindow(_window.withStart(line.timestamp));
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Text(
                      formatDuration(line.timestamp),
                      style: TextStyle(
                        color: isAnchor
                            ? accent
                            : Colors.white.withValues(alpha: 0.55),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        line.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(
                            alpha: isAnchor ? 1.0 : 0.85,
                          ),
                          fontSize: 14,
                          fontWeight: isAnchor
                              ? FontWeight.w800
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (isAnchor)
                      Icon(Icons.check_circle_rounded, size: 18, color: accent),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTrimDrawerBody({required Color accent}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '${formatDuration(_window.start)} – ${formatDuration(_window.end)}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            ...MomentClipWindow.durationPresets.map((preset) {
              final disabled = _exporting || preset > _window.trackDuration;
              final selected = _window.duration == preset;
              return Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  key: ValueKey('moment-duration-${preset.inSeconds}s'),
                  label: Text('${preset.inSeconds}s'),
                  selected: selected,
                  labelStyle: TextStyle(
                    color: selected
                        ? Colors.black
                        : Colors.white.withValues(alpha: disabled ? 0.35 : 0.9),
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                  selectedColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  side: BorderSide.none,
                  showCheckmark: false,
                  onSelected: disabled
                      ? null
                      : (_) => _updateWindow(_window.withDuration(preset)),
                ),
              );
            }),
          ],
        ),
        const SizedBox(height: 14),
        _MomentTimelineTrimmer(
          window: _window,
          playheadOffset: _previewPlayheadOffset,
          accentColor: accent,
          enabled: !_exporting,
          onStartChanged: (start) => _updateWindow(_window.withStart(start)),
        ),
      ],
    );
  }
}

class _StudioDockButton extends StatelessWidget {
  const _StudioDockButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final String? badge;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.24)
          : Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.78)
                  : Colors.white.withValues(alpha: 0.12),
              width: selected ? 1.2 : 0.8,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: selected ? Colors.white : Colors.white.withValues(alpha: 0.88),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.26),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.84),
                  fontSize: 11.2,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigOptionCard extends StatelessWidget {
  const _BigOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.loading = false,
    this.disabled = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool loading;
  final bool disabled;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Material(
        color: selected
            ? accent.withValues(alpha: 0.22)
            : Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (disabled || loading) ? null : onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: 0.82)
                    : Colors.white.withValues(alpha: 0.12),
                width: selected ? 1.4 : 0.9,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: selected
                        ? accent.withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(icon, size: 18, color: Colors.white),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: selected
                        ? accent
                        : Colors.white.withValues(alpha: 0.65),
                    fontSize: 10.2,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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

class _FullSizePhotoSlider extends StatelessWidget {
  const _FullSizePhotoSlider({
    required this.sliderKey,
    required this.icon,
    required this.label,
    required this.value,
    required this.accentColor,
    required this.enabled,
    required this.onChanged,
  });

  final Key sliderKey;
  final IconData icon;
  final String label;
  final double value;
  final Color accentColor;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final pct = (value * 100).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: Colors.white70),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              '$pct%',
              style: TextStyle(
                color: accentColor,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4.5,
            activeTrackColor: accentColor,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
            thumbColor: Colors.white,
            overlayColor: accentColor.withValues(alpha: 0.22),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
          ),
          child: Slider(
            key: sliderKey,
            value: value.clamp(0.0, 1.0),
            onChanged: enabled ? onChanged : null,
          ),
        ),
      ],
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? Colors.black : Colors.white70,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: selected ? Colors.black : Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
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

class _MomentLivePreviewCard extends StatelessWidget {
  const _MomentLivePreviewCard({
    required this.mode,
    required this.visualStyle,
    required this.title,
    required this.artist,
    required this.album,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.videoUri,
    required this.videoStartOffset,
    required this.accentColor,
    required this.lyrics,
    required this.lyricsOffset,
    required this.songTime,
    required this.trackDuration,
    required this.isPlayingVideo,
    required this.strings,
    this.customPhotoPath,
    this.customPhotoAspect = 9 / 16,
    this.photoPreset = MomentPhotoPreset.gymMoody,
    this.photoFilterIntensity = 0.85,
    this.photoDimAmount = 0.36,
    this.photoScale = 1.0,
    this.photoOffsetX = 0.0,
    this.photoOffsetY = 0.0,
    this.pickingPhoto = false,
    this.onPickCamera,
    this.onPickGallery,
  });

  final MomentClipMode mode;
  final MomentVisualStyle visualStyle;
  final String title;
  final String artist;
  final String? album;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final Uri? videoUri;
  final Duration videoStartOffset;
  final Color accentColor;
  final List<LyricLine> lyrics;
  final Duration lyricsOffset;
  final Duration songTime;
  final Duration trackDuration;
  final bool isPlayingVideo;
  final AppStrings strings;
  final String? customPhotoPath;
  final double customPhotoAspect;
  final MomentPhotoPreset photoPreset;
  final double photoFilterIntensity;
  final double photoDimAmount;
  final double photoScale;
  final double photoOffsetX;
  final double photoOffsetY;
  final bool pickingPhoto;
  final VoidCallback? onPickCamera;
  final VoidCallback? onPickGallery;

  bool get _hasCustomPhoto =>
      visualStyle == MomentVisualStyle.customPhoto &&
      customPhotoPath != null &&
      customPhotoPath!.trim().isNotEmpty;

  int _activeLyricIndex() {
    if (lyrics.isEmpty) return -1;
    final clock = songTime + lyricsOffset;
    var active = 0;
    for (var i = 0; i < lyrics.length; i++) {
      if (lyrics[i].timestamp <= clock) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  @override
  Widget build(BuildContext context) {
    final activeIdx = _activeLyricIndex();
    final progress = trackDuration > Duration.zero
        ? (songTime.inMilliseconds / trackDuration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final isPhotoMode = visualStyle == MomentVisualStyle.customPhoto;
    final intensity = photoFilterIntensity.clamp(0.0, 1.0);
    final photoDim = (mode == MomentClipMode.lyrics
            ? (0.16 + photoDimAmount * 0.56)
            : (photoDimAmount * 0.48))
        .clamp(0.0, 0.80);

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Blurred artwork backdrop (always underneath).
        ColoredBox(
          color: const Color(0xFF0A0C10),
          child: artworkSource != null
              ? ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: SourceImage(
                    source: artworkSource,
                    fallbackSource: artworkFallbackSource,
                    fit: BoxFit.cover,
                    cacheWidth: 160,
                    fallback: const ColoredBox(color: Color(0xFF0A0C10)),
                  ),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        accentColor.withValues(alpha: 0.45),
                        const Color(0xFF0A0C10),
                      ],
                    ),
                  ),
                ),
        ),

        // 2. Active player visual layer matching the user's current selection:
        //    - Tu foto: user photo with interactive pan/zoom framing + 5x4
        //      Gym/Editorial color grading + vignette + dim (1:1 with native MP4).
        //    - Canvas: untouched full-bleed Canvas / video preview.
        //    - Animación: official Apple animated cover video when available,
        //      or crisp HD cover over the ambient backdrop.
        //    - Portada: crisp static HD cover framed over the ambient backdrop
        //      with zero video and zero motion.
        if (_hasCustomPhoto)
          LayoutBuilder(
            key: const ValueKey('moment-custom-photo'),
            builder: (context, constraints) {
              final vpW = constraints.maxWidth;
              final vpH = constraints.maxHeight;
              final vpAspect = vpH > 0 ? vpW / vpH : (9 / 16);
              final safeAspect = customPhotoAspect > 0
                  ? customPhotoAspect
                  : (9 / 16);
              final coverWFrac = math.max(1.0, safeAspect / vpAspect);
              final coverHFrac = math.max(1.0, vpAspect / safeAspect);
              final scale = photoScale.clamp(1.0, 2.8);
              final drawW = vpW * coverWFrac * scale;
              final drawH = vpH * coverHFrac * scale;
              final maxShiftX = math.max(0.0, (drawW - vpW) * 0.5);
              final maxShiftY = math.max(0.0, (drawH - vpH) * 0.5);
              final shiftX = (photoOffsetX * vpW).clamp(-maxShiftX, maxShiftX);
              final shiftY = (photoOffsetY * vpH).clamp(-maxShiftY, maxShiftY);
              final left = (vpW - drawW) * 0.5 + shiftX;
              final top = (vpH - drawH) * 0.5 + shiftY;
              final matrix = photoPreset.colorMatrix(
                intensity,
                accentColorArgb: accentColor.toARGB32(),
              );
              final auraAlpha = (photoPreset.accentAuraStrength * intensity)
                  .clamp(0.0, 0.55);
              final vignetteAlpha =
                  (photoPreset.vignetteStrength * (0.35 + 0.65 * intensity))
                      .clamp(0.0, 0.82);

              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: left,
                    top: top,
                    width: drawW,
                    height: drawH,
                    child: ColorFiltered(
                      colorFilter: ColorFilter.matrix(matrix),
                      child: Image.file(
                        File(customPhotoPath!),
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) => const ColoredBox(
                          color: Color(0xFF10131A),
                        ),
                      ),
                    ),
                  ),
                  if (auraAlpha > 0.01)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.0, -0.44),
                          radius: 0.95,
                          colors: [
                            accentColor.withValues(alpha: auraAlpha),
                            accentColor.withValues(alpha: auraAlpha * 0.35),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.48, 1.0],
                        ),
                      ),
                    ),
                  if (vignetteAlpha > 0.01)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.0, -0.12),
                          radius: 1.05,
                          colors: [
                            Colors.transparent,
                            const Color(
                              0xFF04060A,
                            ).withValues(alpha: vignetteAlpha * 0.38),
                            const Color(
                              0xFF04060A,
                            ).withValues(alpha: vignetteAlpha),
                          ],
                          stops: const [0.32, 0.72, 1.0],
                        ),
                      ),
                    ),
                  ColoredBox(
                    color: Colors.black.withValues(alpha: photoDim),
                  ),
                ],
              );
            },
          ),
        // Crisp framed HD cover in Player mode whenever we are not in Tu foto:
        // - Renders immediately as the primary visual when no video exists or
        //   Portada is selected.
        // - Also sits underneath SpotifyCanvasVideo while the video buffers
        //   its first frame (or if decode fails), eliminating any blurry void!
        if (!isPhotoMode &&
            mode == MomentClipMode.player &&
            artworkSource != null)
          LayoutBuilder(
            key: ValueKey('moment-player-cover-${visualStyle.wireValue}'),
            builder: (context, constraints) {
              final vpW = constraints.maxWidth;
              final vpH = constraints.maxHeight;
              final framing = computePortraitVisualFraming(
                viewportWidth: vpW,
                viewportHeight: vpH,
                topInset: 0,
                videoAspect: 1.0,
              );
              final coverHeight = framing.height;
              final topOffset = framing.topOffset;
              final coverImage = SourceImage(
                source: artworkSource,
                fallbackSource: artworkFallbackSource,
                fit: BoxFit.cover,
                cacheWidth: 960,
                fallback: const SizedBox.shrink(),
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: topOffset,
                    left: 0,
                    right: 0,
                    height: coverHeight,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.07, 0.83, 1.0],
                      ).createShader(bounds),
                      child: ClipRect(
                        child: KeyedSubtree(
                          key: const ValueKey('moment-static-cover'),
                          child: coverImage,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),

        // Official Canvas / Apple Animated video smoothly crossfades over the
        // crisp HD cover once its first frame decodes.
        if (!isPhotoMode &&
            videoUri != null &&
            visualStyle != MomentVisualStyle.hdCover)
          SpotifyCanvasVideo(
            key: ValueKey('moment-video-$videoUri'),
            url: videoUri!,
            isPlaying: isPlayingVideo,
            startOffset: videoStartOffset,
            durationHint: trackDuration,
            portraitFitWidth: visualStyle == MomentVisualStyle.animatedCover,
            revealDuration: const Duration(milliseconds: 300),
          ),

        // 3. Atmospheric readability scrim.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: mode == MomentClipMode.lyrics
                  ? [
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.44 : 0.56,
                      ),
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.14 : 0.42,
                      ),
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.56 : 0.62,
                      ),
                    ]
                  : [
                      Colors.black.withValues(alpha: 0.36),
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.04 : 0.12,
                      ),
                      Colors.black.withValues(alpha: 0.82),
                    ],
            ),
          ),
        ),

        // 4. Mode-specific foreground preview.
        if (mode == MomentClipMode.lyrics)
          _buildLyricsPreview(activeIdx, progress)
        else
          _buildPlayerPreview(activeIdx, progress),

        // 4b. Empty-photo interactive chooser overlay when "Tu foto" is active
        //     but no image has been picked yet.
        if (isPhotoMode && !_hasCustomPhoto)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0C0E14).withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 22,
                      color: accentColor,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      strings.shareMomentPhotoPrompt,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (pickingPhoto)
                      const Padding(
                        padding: EdgeInsets.all(6),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      )
                    else
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _PhotoSourceButton(
                            key: const ValueKey('moment-photo-camera'),
                            icon: Icons.camera_alt_rounded,
                            label: strings.shareMomentTakePhoto,
                            primary: true,
                            onTap: onPickCamera,
                          ),
                          _PhotoSourceButton(
                            key: const ValueKey('moment-photo-gallery'),
                            icon: Icons.photo_library_rounded,
                            label: strings.shareMomentChooseGallery,
                            primary: false,
                            onTap: onPickGallery,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),

        // 5. Subtle translucent Inutix Music watermark pill at bottom-center.
        Positioned(
          left: 8,
          right: 8,
          bottom: 10,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF0C0E14).withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      opacity: 0.62,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.asset(
                          'assets/icons/inutil_icon.png',
                          width: 14,
                          height: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Inutix Music',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLyricsPreview(int activeIdx, double progress) {
    final visibleLines = <({int idx, String text, bool active, bool past})>[];
    if (lyrics.isNotEmpty && activeIdx >= 0) {
      final start = math.max(0, activeIdx - 1);
      final end = math.min(lyrics.length - 1, activeIdx + 3);
      for (var i = start; i <= end; i++) {
        visibleLines.add((
          idx: i,
          text: lyrics[i].text,
          active: i == activeIdx,
          past: i < activeIdx,
        ));
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final s = (constraints.maxWidth / 340.0).clamp(0.58, 1.45);
        return Padding(
          padding: EdgeInsets.fromLTRB(20 * s, 20 * s, 20 * s, 52 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9 * s),
                    child: SizedBox(
                      width: 40 * s,
                      height: 40 * s,
                      child: SourceImage(
                        source: artworkSource,
                        fallbackSource: artworkFallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        fallback: const ColoredBox(color: Colors.white12),
                      ),
                    ),
                  ),
                  SizedBox(width: 11 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15.5 * s,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        SizedBox(height: 1.5 * s),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.80),
                            fontSize: 12.2 * s,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12 * s),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 3 * s,
                  backgroundColor: Colors.white.withValues(alpha: 0.24),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              const Spacer(),
              if (visibleLines.isNotEmpty)
                ...visibleLines.map(
                  (line) => Padding(
                    key: ValueKey('preview-lyric-${line.idx}'),
                    padding: EdgeInsets.only(bottom: 13 * s),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      style: TextStyle(
                        color: line.active
                            ? Colors.white
                            : Colors.white.withValues(
                                alpha: line.past ? 0.32 : 0.48,
                              ),
                        fontSize: (line.active ? 25.0 : 19.5) * s,
                        fontWeight: line.active
                            ? FontWeight.w900
                            : FontWeight.w700,
                        height: 1.16,
                        letterSpacing: -0.35 * s,
                        shadows: line.active
                            ? [
                                Shadow(
                                  color: accentColor.withValues(alpha: 0.72),
                                  blurRadius: 16 * s,
                                ),
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  blurRadius: 10 * s,
                                ),
                              ]
                            : [
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 6 * s,
                                ),
                              ],
                      ),
                      child: Text(
                        line.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                )
              else if (!_hasCustomPhoto)
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18 * s),
                    child: SizedBox(
                      width: 150 * s,
                      height: 150 * s,
                      child: SourceImage(
                        source: artworkSource,
                        fallbackSource: artworkFallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 420,
                        fallback: const ColoredBox(color: Colors.white12),
                      ),
                    ),
                  ),
                ),
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPlayerPreview(int activeIdx, double progress) {
    final activeText = (activeIdx >= 0 && activeIdx < lyrics.length)
        ? lyrics[activeIdx].text
        : '';
    return LayoutBuilder(
      builder: (context, constraints) {
        final s = (constraints.maxWidth / 340.0).clamp(0.58, 1.45);
        return Padding(
          padding: EdgeInsets.fromLTRB(20 * s, 20 * s, 20 * s, 54 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Column(
                  children: [
                    Text(
                      album?.trim().isNotEmpty == true
                          ? album!.toUpperCase()
                          : 'REPRODUCIENDO',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.74),
                        fontSize: 10.8 * s,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8 * s,
                      ),
                    ),
                    SizedBox(height: 2 * s),
                    Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13.8 * s,
                        fontWeight: FontWeight.w800,
                        shadows: const [
                          Shadow(color: Colors.black54, blurRadius: 8),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (activeText.isNotEmpty) ...[
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.14),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: Align(
                    key: ValueKey('player-lyric-$activeIdx'),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      activeText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19.5 * s,
                        fontWeight: FontWeight.w800,
                        height: 1.18,
                        letterSpacing: -0.25 * s,
                        shadows: [
                          Shadow(
                            color: Colors.black.withValues(alpha: 0.72),
                            blurRadius: 12 * s,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 14 * s),
              ],
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11 * s),
                    child: SizedBox(
                      width: 52 * s,
                      height: 52 * s,
                      child: SourceImage(
                        source: artworkSource,
                        fallbackSource: artworkFallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                        fallback: const ColoredBox(color: Colors.white12),
                      ),
                    ),
                  ),
                  SizedBox(width: 12 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18.5 * s,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3 * s,
                            shadows: const [
                              Shadow(color: Colors.black54, blurRadius: 8),
                            ],
                          ),
                        ),
                        SizedBox(height: 2 * s),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.84),
                            fontSize: 13.5 * s,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 14 * s),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4.2 * s,
                  backgroundColor: Colors.white.withValues(alpha: 0.25),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              SizedBox(height: 6 * s),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatDuration(songTime),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.80),
                      fontSize: 11.2 * s,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    formatDuration(trackDuration),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.80),
                      fontSize: 11.2 * s,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Interactive Reels/WhatsApp-style draggable timeline window bar.
class _MomentTimelineTrimmer extends StatelessWidget {
  const _MomentTimelineTrimmer({
    required this.window,
    required this.playheadOffset,
    required this.accentColor,
    required this.enabled,
    required this.onStartChanged,
  });

  final MomentClipWindow window;
  final Duration? playheadOffset;
  final Color accentColor;
  final bool enabled;
  final ValueChanged<Duration> onStartChanged;

  void _updateFromLocalX(double dx, double width) {
    if (!enabled || width <= 0) return;
    final totalMs = window.trackDuration.inMilliseconds;
    final winMs = window.duration.inMilliseconds;
    if (totalMs <= winMs) return;
    final fraction = (dx / width).clamp(0.0, 1.0);
    // Center the window around the user's touch point.
    final centerMs = (fraction * totalMs).round();
    final newStartMs = (centerMs - winMs ~/ 2).clamp(0, totalMs - winMs);
    onStartChanged(Duration(milliseconds: newStartMs));
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = window.trackDuration.inMilliseconds.clamp(1, 1 << 30);
    final startFrac = (window.start.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final widthFrac = (window.duration.inMilliseconds / totalMs).clamp(
      0.06,
      1.0,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final barW = constraints.maxWidth;
        final winLeft = (startFrac * barW).clamp(0.0, barW);
        final winW = (widthFrac * barW).clamp(24.0, barW);
        final clampedLeft = math.min(winLeft, math.max(0.0, barW - winW));

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _updateFromLocalX(d.localPosition.dx, barW),
          onHorizontalDragUpdate: (d) =>
              _updateFromLocalX(d.localPosition.dx, barW),
          child: SizedBox(
            height: 46,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                // Waveform bars background.
                Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(38, (i) {
                      final norm = 0.25 +
                          0.65 *
                              (0.5 +
                                  0.5 *
                                      math.sin(i * 0.72) *
                                      math.cos(i * 0.31));
                      return Container(
                        width: 3,
                        height: 28 * norm,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.24),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      );
                    }),
                  ),
                ),

                // Highlighted draggable clip window.
                Positioned(
                  left: clampedLeft,
                  width: winW,
                  top: 3,
                  bottom: 3,
                  child: Container(
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.26),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white, width: 2.2),
                      boxShadow: [
                        BoxShadow(
                          color: accentColor.withValues(alpha: 0.35),
                          blurRadius: 12,
                        ),
                      ],
                    ),
                    child: Stack(
                      children: [
                        if (playheadOffset != null)
                          Positioned(
                            left:
                                ((playheadOffset!.inMilliseconds /
                                            window.duration.inMilliseconds
                                                .clamp(1, 1 << 30))
                                        .clamp(0.0, 1.0)) *
                                    math.max(0.0, winW - 6),
                            top: 2,
                            bottom: 2,
                            child: Container(
                              width: 2.5,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(2),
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
      },
    );
  }
}

class _ExportProgressBar extends StatelessWidget {
  const _ExportProgressBar({
    required this.label,
    required this.progress,
    required this.accentColor,
    required this.cancelLabel,
    required this.onCancel,
  });

  final String label;
  final double progress;
  final Color accentColor;
  final String cancelLabel;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final pct = (progress * 100).round().clamp(0, 100);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '$pct%',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.02, 1.0),
                    minHeight: 6,
                    backgroundColor: Colors.white.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      accentColor.computeLuminance() < 0.25
                          ? Colors.white
                          : accentColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const ValueKey('moment-export-cancel'),
            onPressed: onCancel,
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: Text(cancelLabel),
          ),
        ],
      ),
    );
  }
}

class _PreviewCircleButton extends StatelessWidget {
  const _PreviewCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.52),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(icon, size: 15, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _PhotoSourceButton extends StatelessWidget {
  const _PhotoSourceButton({
    required this.icon,
    required this.label,
    required this.primary,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary ? Colors.white : Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13.5,
                  color: primary ? Colors.black : Colors.white,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: primary ? Colors.black : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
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

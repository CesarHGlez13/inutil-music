import 'package:flutter/foundation.dart';

import '../../features/music/domain/entities/lyrics.dart';

enum MomentClipMode {
  lyrics,
  player;

  String get wireValue => switch (this) {
    MomentClipMode.lyrics => 'lyrics',
    MomentClipMode.player => 'player',
  };
}

/// Visual backdrop style selected by the user in the full-screen player
/// (`Canvas`, `Animación`, or `Portada`) or a custom graded user photo
/// (`Tu foto`) so "Compartir momento" mirrors the exact look active on screen.
enum MomentVisualStyle {
  canvas,
  animatedCover,
  hdCover,
  customPhoto;

  String get wireValue => switch (this) {
    MomentVisualStyle.canvas => 'canvas',
    MomentVisualStyle.animatedCover => 'animatedCover',
    MomentVisualStyle.hdCover => 'hdCover',
    MomentVisualStyle.customPhoto => 'customPhoto',
  };
}

/// Curated 1-tap editorial & gym color-grading presets applied identically in
/// the Flutter live preview (`ColorFilter.matrix`) and the native Android MP4
/// exporter (`android.graphics.ColorMatrix`).
enum MomentPhotoPreset {
  gymMoody,
  noirGym,
  cineWarm,
  nightPulse,
  naturalPlus;

  String get wireValue => switch (this) {
    MomentPhotoPreset.gymMoody => 'gymMoody',
    MomentPhotoPreset.noirGym => 'noirGym',
    MomentPhotoPreset.cineWarm => 'cineWarm',
    MomentPhotoPreset.nightPulse => 'nightPulse',
    MomentPhotoPreset.naturalPlus => 'naturalPlus',
  };

  String get label => switch (this) {
    MomentPhotoPreset.gymMoody => 'Gym Moody',
    MomentPhotoPreset.noirGym => 'Noir Gym',
    MomentPhotoPreset.cineWarm => 'Cine Warm',
    MomentPhotoPreset.nightPulse => 'Night Pulse',
    MomentPhotoPreset.naturalPlus => 'Natural+',
  };

  /// Representative preview swatch ARGB for preset chips.
  int get swatchArgb => switch (this) {
    MomentPhotoPreset.gymMoody => 0xFF4F6680,
    MomentPhotoPreset.noirGym => 0xFF3A3D45,
    MomentPhotoPreset.cineWarm => 0xFFC98B47,
    MomentPhotoPreset.nightPulse => 0xFF6A58C9,
    MomentPhotoPreset.naturalPlus => 0xFF56A07B,
  };

  /// Perimeter vignette alpha multiplier at full preset intensity.
  double get vignetteStrength => switch (this) {
    MomentPhotoPreset.gymMoody => 0.56,
    MomentPhotoPreset.noirGym => 0.62,
    MomentPhotoPreset.cineWarm => 0.48,
    MomentPhotoPreset.nightPulse => 0.58,
    MomentPhotoPreset.naturalPlus => 0.34,
  };

  /// Subtle ambient accent aura strength (used by `nightPulse`).
  double get accentAuraStrength => switch (this) {
    MomentPhotoPreset.nightPulse => 0.22,
    _ => 0.0,
  };

  /// Returns a 20-element 5x4 color matrix linearly blended from identity by
  /// [intensity] (`0.0` = untouched photo, `1.0` = full preset grade).
  /// Mirrors `MomentPhotoPreset.colorMatrix` in Kotlin 1:1.
  List<double> colorMatrix(
    double intensity, {
    int accentColorArgb = 0xFF6C8CFF,
  }) {
    final t = intensity.clamp(0.0, 1.0);
    final accentR = ((accentColorArgb >> 16) & 0xFF) / 255.0;
    final accentG = ((accentColorArgb >> 8) & 0xFF) / 255.0;
    final accentB = (accentColorArgb & 0xFF) / 255.0;

    final target = switch (this) {
      MomentPhotoPreset.gymMoody => _composeMatrix(
        contrast: 1.24,
        saturation: 0.78,
        rGain: 0.99,
        gGain: 1.00,
        bGain: 1.04,
        rOffset: -10.0,
        gOffset: -8.0,
        bOffset: -3.0,
      ),
      MomentPhotoPreset.noirGym => _composeMatrix(
        contrast: 1.36,
        saturation: 0.0,
        rGain: 1.02,
        gGain: 1.00,
        bGain: 0.98,
        rOffset: -12.0,
        gOffset: -12.0,
        bOffset: -10.0,
      ),
      MomentPhotoPreset.cineWarm => _composeMatrix(
        contrast: 1.18,
        saturation: 0.92,
        rGain: 1.06,
        gGain: 1.01,
        bGain: 0.91,
        rOffset: -4.0,
        gOffset: -6.0,
        bOffset: -10.0,
      ),
      MomentPhotoPreset.nightPulse => _composeMatrix(
        contrast: 1.26,
        saturation: 0.80,
        rGain: 0.96 + 0.10 * accentR,
        gGain: 0.96 + 0.10 * accentG,
        bGain: 0.96 + 0.10 * accentB,
        rOffset: -14.0 + 10.0 * accentR,
        gOffset: -14.0 + 10.0 * accentG,
        bOffset: -12.0 + 10.0 * accentB,
      ),
      MomentPhotoPreset.naturalPlus => _composeMatrix(
        contrast: 1.11,
        saturation: 1.06,
        rGain: 1.01,
        gGain: 1.00,
        bGain: 0.99,
        rOffset: -3.0,
        gOffset: -3.0,
        bOffset: -2.0,
      ),
    };

    const identity = <double>[
      1, 0, 0, 0, 0,
      0, 1, 0, 0, 0,
      0, 0, 1, 0, 0,
      0, 0, 0, 1, 0,
    ];
    return List<double>.generate(
      20,
      (i) => identity[i] + (target[i] - identity[i]) * t,
      growable: false,
    );
  }

  static List<double> _composeMatrix({
    required double contrast,
    required double saturation,
    required double rGain,
    required double gGain,
    required double bGain,
    required double rOffset,
    required double gOffset,
    required double bOffset,
  }) {
    const lr = 0.2126;
    const lg = 0.7152;
    const lb = 0.0722;
    final invSat = 1.0 - saturation;
    final sr = invSat * lr;
    final sg = invSat * lg;
    final sb = invSat * lb;
    final cOff = 128.0 * (1.0 - contrast);

    return <double>[
      (sr + saturation) * contrast * rGain,
      sg * contrast * rGain,
      sb * contrast * rGain,
      0.0,
      cOff * rGain + rOffset,
      sr * contrast * gGain,
      (sg + saturation) * contrast * gGain,
      sb * contrast * gGain,
      0.0,
      cOff * gGain + gOffset,
      sr * contrast * bGain,
      sg * contrast * bGain,
      (sb + saturation) * contrast * bGain,
      0.0,
      cOff * bGain + bOffset,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
    ];
  }
}

enum MomentExportStage {
  preparing,
  audio,
  video,
  done;

  static MomentExportStage parse(String? raw) => switch (raw?.trim()) {
    'audio' => MomentExportStage.audio,
    'video' => MomentExportStage.video,
    'done' => MomentExportStage.done,
    _ => MomentExportStage.preparing,
  };
}

@immutable
class MomentExportableAudioSource {
  const MomentExportableAudioSource({
    required this.uri,
    this.httpHeaders = const <String, String>{},
  });

  final String uri;
  final Map<String, String> httpHeaders;

  bool get isValid => uri.trim().isNotEmpty;
}

@immutable
class MomentClipCapabilities {
  const MomentClipCapabilities({
    required this.width,
    required this.height,
    required this.fps,
  });

  final int width;
  final int height;
  final int fps;

  String get badgeLabel => '${height >= 1920 ? '1080p' : '720p'} · ${fps}fps';
}

@immutable
class MomentClipProgress {
  const MomentClipProgress({
    required this.jobId,
    required this.stage,
    required this.progress,
  });

  final String jobId;
  final MomentExportStage stage;
  final double progress;
}

@immutable
class MomentClipExportResult {
  const MomentClipExportResult({
    required this.outputPath,
    required this.width,
    required this.height,
    required this.fps,
    required this.sizeBytes,
    required this.duration,
  });

  final String outputPath;
  final int width;
  final int height;
  final int fps;
  final int sizeBytes;
  final Duration duration;
}

/// Pure, clamped clip time window (`[start, end]`) inside a track timeline.
@immutable
class MomentClipWindow {
  const MomentClipWindow({
    required this.start,
    required this.duration,
    required this.trackDuration,
  });

  static const minDuration = Duration(seconds: 5);
  static const maxDuration = Duration(seconds: 30);
  static const defaultDuration = Duration(seconds: 15);
  static const durationPresets = <Duration>[
    Duration(seconds: 10),
    Duration(seconds: 15),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  final Duration start;
  final Duration duration;
  final Duration trackDuration;

  Duration get end => start + duration;

  /// Resolves a valid window clamped to `[0, trackDuration]` with duration in
  /// `[5s, 30s]` (or full track if the track itself is shorter than 5s).
  factory MomentClipWindow.resolve({
    required Duration requestedStart,
    required Duration requestedDuration,
    required Duration trackDuration,
  }) {
    final safeTrack = trackDuration > Duration.zero
        ? trackDuration
        : defaultDuration;
    final effectiveMin = safeTrack < minDuration ? safeTrack : minDuration;
    final effectiveMax = safeTrack < maxDuration ? safeTrack : maxDuration;
    final clampedDuration = _clampDuration(
      requestedDuration,
      effectiveMin,
      effectiveMax,
    );
    final maxStart = safeTrack - clampedDuration;
    final clampedStart = _clampDuration(
      requestedStart,
      Duration.zero,
      maxStart < Duration.zero ? Duration.zero : maxStart,
    );
    return MomentClipWindow(
      start: clampedStart,
      duration: clampedDuration,
      trackDuration: safeTrack,
    );
  }

  MomentClipWindow withStart(Duration newStart) => MomentClipWindow.resolve(
    requestedStart: newStart,
    requestedDuration: duration,
    trackDuration: trackDuration,
  );

  MomentClipWindow withDuration(Duration newDuration) => MomentClipWindow.resolve(
    requestedStart: start,
    requestedDuration: newDuration,
    trackDuration: trackDuration,
  );

  static Duration _clampDuration(Duration value, Duration min, Duration max) {
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MomentClipWindow &&
          start == other.start &&
          duration == other.duration &&
          trackDuration == other.trackDuration;

  @override
  int get hashCode => Object.hash(start, duration, trackDuration);
}

@immutable
class MomentClipExportRequest {
  const MomentClipExportRequest({
    required this.jobId,
    required this.mode,
    required this.title,
    required this.artist,
    required this.audioSource,
    required this.start,
    required this.end,
    required this.trackDuration,
    required this.accentColorArgb,
    this.album,
    this.videoUri,
    this.videoStartOffset = Duration.zero,
    this.artworkSource,
    this.visualStyle = MomentVisualStyle.canvas,
    this.customPhotoPath,
    this.photoPreset = MomentPhotoPreset.gymMoody,
    this.photoFilterIntensity = 0.85,
    this.photoDimAmount = 0.36,
    this.photoScale = 1.0,
    this.photoOffsetX = 0.0,
    this.photoOffsetY = 0.0,
    this.lyricsOffset = Duration.zero,
    this.lyricsCentered = false,
    this.lyricsProviderLabel,
    this.lyrics = const <LyricLine>[],
  });

  final String jobId;
  final MomentClipMode mode;
  final String title;
  final String artist;
  final String? album;
  final MomentExportableAudioSource audioSource;
  final Uri? videoUri;
  final Duration videoStartOffset;
  final String? artworkSource;
  final MomentVisualStyle visualStyle;
  final String? customPhotoPath;
  final MomentPhotoPreset photoPreset;
  final double photoFilterIntensity;
  final double photoDimAmount;
  final double photoScale;
  final double photoOffsetX;
  final double photoOffsetY;
  final int accentColorArgb;
  final Duration start;
  final Duration end;
  final Duration trackDuration;
  final Duration lyricsOffset;
  final bool lyricsCentered;
  final String? lyricsProviderLabel;
  final List<LyricLine> lyrics;

  Map<String, Object?> toChannelMap({required String outputPath}) {
    return <String, Object?>{
      'jobId': jobId,
      'mode': mode.wireValue,
      'visualStyle': visualStyle.wireValue,
      'customPhotoPath': customPhotoPath,
      'photoPreset': photoPreset.wireValue,
      'photoFilterIntensity': photoFilterIntensity.clamp(0.0, 1.0),
      'photoDimAmount': photoDimAmount.clamp(0.0, 1.0),
      'photoScale': photoScale.clamp(1.0, 2.8),
      'photoOffsetX': photoOffsetX.clamp(-1.5, 1.5),
      'photoOffsetY': photoOffsetY.clamp(-1.5, 1.5),
      'title': title,
      'artist': artist,
      'album': album,
      'audioUri': audioSource.uri,
      'audioHeaders': audioSource.httpHeaders,
      'videoUri': videoUri?.toString(),
      'videoStartOffsetMs': videoStartOffset.inMilliseconds,
      'artworkSource': artworkSource,
      'accentColorArgb': accentColorArgb,
      'startMs': start.inMilliseconds,
      'endMs': end.inMilliseconds,
      'trackDurationMs': trackDuration.inMilliseconds,
      'lyricsOffsetMs': lyricsOffset.inMilliseconds,
      'lyricsCentered': lyricsCentered,
      'lyricsProviderLabel': lyricsProviderLabel,
      'lyrics': lyrics
          .where((line) => line.text.trim().isNotEmpty)
          .map(
            (line) => <String, Object?>{
              'timestampMs': line.timestamp.inMilliseconds,
              'text': line.text,
              'words': line.hasWordTiming
                  ? line.words
                        .map(
                          (word) => <String, Object?>{
                            'text': word.text,
                            'startMs': word.start.inMilliseconds,
                            'endMs': word.end.inMilliseconds,
                            'startOffset': word.startOffset,
                            'endOffset': word.endOffset,
                          },
                        )
                        .toList(growable: false)
                  : const <Map<String, Object?>>[],
            },
          )
          .toList(growable: false),
      'outputPath': outputPath,
    };
  }
}

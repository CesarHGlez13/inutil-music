import 'dart:convert';

import '../../features/music/domain/entities/local_track.dart';
import '../../features/music/domain/entities/track_info.dart';

enum PlayerStatus { idle, loading, playing, paused, completed, stopped, failed }

enum PlaybackRepeatMode { off, all, one }

/// Spotify-inspired shuffle modes:
/// - [off]: sequential queue order.
/// - [standard]: classic Fisher-Yates shuffle on the current queue.
/// - [smart]: shuffles the queue AND interleaves curated related tracks matching
///   the current vibe (Spotify Smart Shuffle).
/// - [discovery]: anti-artist-clustering shuffle that spreads repeated artists
///   apart and surfaces lesser-played tracks first.
enum PlaybackShuffleMode { off, standard, smart, discovery }

const _unsetPlayerSnapshotValue = Object();

class PlayerSnapshot {
  const PlayerSnapshot({
    required this.status,
    this.playWhenReady,
    this.title,
    this.artist,
    this.album,
    this.trackId,
    this.queueEntryId,
    this.sourceUrl,
    this.thumbnailUrl,
    this.position = Duration.zero,
    this.duration,
    this.volume = 1,
    this.errorMessage,
    this.isRemote = false,
    this.isExternal = false,
    this.shuffleEnabled = false,
    this.shuffleMode,
    this.repeatMode = PlaybackRepeatMode.off,
  });

  final PlayerStatus status;

  /// Playback intent is independent of whether a source is currently audible.
  /// A bounded automatic load/recovery can still be playing from the system
  /// media session's perspective. Null keeps legacy backends compatible.
  final bool? playWhenReady;

  bool get wantsToPlay => playWhenReady ?? status == PlayerStatus.playing;
  final String? title;
  final String? artist;
  final String? album;
  final String? trackId;
  final String? queueEntryId;
  final String? sourceUrl;
  final String? thumbnailUrl;
  final Duration position;
  final Duration? duration;
  final double volume;
  final String? errorMessage;
  final bool isRemote;
  final bool isExternal;
  final bool shuffleEnabled;
  final PlaybackShuffleMode? shuffleMode;
  final PlaybackRepeatMode repeatMode;

  /// Effective shuffle mode, always consistent with [shuffleEnabled].
  PlaybackShuffleMode get effectiveShuffleMode =>
      shuffleMode ??
      (shuffleEnabled
          ? PlaybackShuffleMode.standard
          : PlaybackShuffleMode.off);

  PlayerSnapshot copyWith({
    PlayerStatus? status,
    Object? playWhenReady = _unsetPlayerSnapshotValue,
    Object? title = _unsetPlayerSnapshotValue,
    Object? artist = _unsetPlayerSnapshotValue,
    Object? album = _unsetPlayerSnapshotValue,
    Object? trackId = _unsetPlayerSnapshotValue,
    Object? queueEntryId = _unsetPlayerSnapshotValue,
    Object? sourceUrl = _unsetPlayerSnapshotValue,
    Object? thumbnailUrl = _unsetPlayerSnapshotValue,
    Duration? position,
    Object? duration = _unsetPlayerSnapshotValue,
    double? volume,
    Object? errorMessage = _unsetPlayerSnapshotValue,
    bool? isRemote,
    bool? isExternal,
    bool? shuffleEnabled,
    PlaybackShuffleMode? shuffleMode,
    PlaybackRepeatMode? repeatMode,
  }) {
    final resolvedShuffleEnabled =
        shuffleEnabled ??
        (shuffleMode != null
            ? shuffleMode != PlaybackShuffleMode.off
            : this.shuffleEnabled);
    final resolvedShuffleMode =
        shuffleMode ??
        (shuffleEnabled != null
            ? (shuffleEnabled
                  ? (this.shuffleMode != null &&
                            this.shuffleMode != PlaybackShuffleMode.off
                        ? this.shuffleMode
                        : PlaybackShuffleMode.standard)
                  : PlaybackShuffleMode.off)
            : this.shuffleMode);
    return PlayerSnapshot(
      status: status ?? this.status,
      playWhenReady: identical(playWhenReady, _unsetPlayerSnapshotValue)
          ? this.playWhenReady
          : playWhenReady as bool?,
      title: identical(title, _unsetPlayerSnapshotValue)
          ? this.title
          : title as String?,
      artist: identical(artist, _unsetPlayerSnapshotValue)
          ? this.artist
          : artist as String?,
      album: identical(album, _unsetPlayerSnapshotValue)
          ? this.album
          : album as String?,
      trackId: identical(trackId, _unsetPlayerSnapshotValue)
          ? this.trackId
          : trackId as String?,
      queueEntryId: identical(queueEntryId, _unsetPlayerSnapshotValue)
          ? this.queueEntryId
          : queueEntryId as String?,
      sourceUrl: identical(sourceUrl, _unsetPlayerSnapshotValue)
          ? this.sourceUrl
          : sourceUrl as String?,
      thumbnailUrl: identical(thumbnailUrl, _unsetPlayerSnapshotValue)
          ? this.thumbnailUrl
          : thumbnailUrl as String?,
      position: position ?? this.position,
      duration: identical(duration, _unsetPlayerSnapshotValue)
          ? this.duration
          : duration as Duration?,
      volume: volume ?? this.volume,
      errorMessage: identical(errorMessage, _unsetPlayerSnapshotValue)
          ? this.errorMessage
          : errorMessage as String?,
      isRemote: isRemote ?? this.isRemote,
      isExternal: isExternal ?? this.isExternal,
      shuffleEnabled: resolvedShuffleEnabled,
      shuffleMode: resolvedShuffleMode,
      repeatMode: repeatMode ?? this.repeatMode,
    );
  }
}

class RemotePlaybackSource {
  const RemotePlaybackSource({
    required this.track,
    required this.uri,
    required this.queueEntryId,
    this.httpHeaders,
    this.isOnlyLogicalQueueItem = false,
  });

  final TrackInfo track;
  final Uri uri;
  final String queueEntryId;
  final Map<String, String>? httpHeaders;
  final bool isOnlyLogicalQueueItem;

  String get sourceKey => '$queueEntryId\u0000$uri';
}

sealed class CrossfadePlaybackSource {
  const CrossfadePlaybackSource();

  String get logicalKey;
}

final class LocalCrossfadePlaybackSource extends CrossfadePlaybackSource {
  const LocalCrossfadePlaybackSource(this.track);

  final LocalTrack track;

  @override
  String get logicalKey => 'local:${track.id}\u0000${track.filePath}';
}

final class RemoteCrossfadePlaybackSource extends CrossfadePlaybackSource {
  const RemoteCrossfadePlaybackSource(this.source);

  final RemotePlaybackSource source;

  @override
  String get logicalKey => 'remote:${source.queueEntryId}';
}

/// Optional dual-deck capability. The regular [PlayerService] remains the only
/// logical player observed by the UI, queue and system media session.
abstract interface class CrossfadeCapablePlayer {
  bool get crossfadeEnabled;

  Future<void> configureCrossfade({
    required bool enabled,
    required Duration duration,
  });

  /// Prepares the exact logical successor selected by the controller. Passing
  /// null invalidates any preparation without changing current playback.
  Future<void> prepareCrossfade(CrossfadePlaybackSource? source);
}

/// Optional native capability that shortens decoded silent audio without
/// seeking or replacing the current source.
///
/// Implementations with two physical playback decks must keep both decks on
/// the same value so a crossfade promotion cannot change this setting.
abstract interface class SkipSilenceCapablePlayer {
  bool get supportsSkipSilence;
  bool get skipSilenceEnabled;

  Future<void> configureSkipSilence({required bool enabled});
}

const double minPlaybackSpeed = 0.5;
const double maxPlaybackSpeed = 2.0;
const double defaultPlaybackSpeed = 1.0;

const List<double> supportedPlaybackSpeeds = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  1.75,
  2.0,
];

/// Clamps [speed] into the supported playback range (`0.5×` – `2.0×`).
double clampPlaybackSpeed(double speed) =>
    speed.isFinite
        ? speed.clamp(minPlaybackSpeed, maxPlaybackSpeed).toDouble()
        : defaultPlaybackSpeed;

/// Formats a playback multiplier compactly (e.g. `1×`, `1.25×`, `1.5×`).
String formatPlaybackSpeedLabel(double speed) {
  final normalized = clampPlaybackSpeed(speed);
  if ((normalized - normalized.roundToDouble()).abs() < 0.005) {
    return '${normalized.round()}×';
  }
  final twoDecimals = normalized.toStringAsFixed(2);
  if (twoDecimals.endsWith('0')) {
    return '${twoDecimals.substring(0, twoDecimals.length - 1)}×';
  }
  return '$twoDecimals×';
}

/// Optional capability for backends that support variable playback speed.
///
/// Dual-deck backends must synchronize both physical decks so crossfades
/// never reset playback speed back to `1.0×`.
abstract interface class PlaybackSpeedCapablePlayer {
  double get playbackSpeed;

  Future<void> setPlaybackSpeed(double speed);
}

class AudioEqualizerBandSpec {
  const AudioEqualizerBandSpec({
    required this.index,
    required this.frequencyHz,
    required this.label,
  });

  final int index;
  final int frequencyHz;
  final String label;
}

class AudioEqualizerPreset {
  const AudioEqualizerPreset({required this.id, required this.gainsDb});

  final String id;
  final List<double> gainsDb;
}

const List<AudioEqualizerBandSpec> audioEqualizerBands =
    <AudioEqualizerBandSpec>[
      AudioEqualizerBandSpec(index: 0, frequencyHz: 60, label: '60 Hz'),
      AudioEqualizerBandSpec(index: 1, frequencyHz: 230, label: '230 Hz'),
      AudioEqualizerBandSpec(index: 2, frequencyHz: 910, label: '910 Hz'),
      AudioEqualizerBandSpec(index: 3, frequencyHz: 3600, label: '3.6 kHz'),
      AudioEqualizerBandSpec(index: 4, frequencyHz: 12000, label: '12 kHz'),
    ];

const String flatAudioEqualizerPresetId = 'flat';
const String customAudioEqualizerPresetId = 'custom';

const List<AudioEqualizerPreset> audioEqualizerPresets = <AudioEqualizerPreset>[
  AudioEqualizerPreset(id: flatAudioEqualizerPresetId, gainsDb: [0, 0, 0, 0, 0]),
  AudioEqualizerPreset(id: 'bass_boost', gainsDb: [6, 4, 0, -1, 1]),
  AudioEqualizerPreset(id: 'pop', gainsDb: [1, 3, 4, 3, 1]),
  AudioEqualizerPreset(id: 'rock', gainsDb: [4, 2, -1, 2, 4]),
  AudioEqualizerPreset(id: 'regional', gainsDb: [3, 1, 0, 2, 4]),
  AudioEqualizerPreset(id: 'electronic', gainsDb: [5, 3, 0, 2, 4]),
  AudioEqualizerPreset(id: 'vocal', gainsDb: [-2, 0, 3, 3, 1]),
];

const double audioEqualizerMinGainDb = -12.0;
const double audioEqualizerMaxGainDb = 12.0;
const double defaultLoudnessEnhancerGainDb = 4.0;

/// Immutable 5-band graphic equalizer and loudness normalization state.
class EqualizerSettings {
  EqualizerSettings({
    this.enabled = false,
    String presetId = flatAudioEqualizerPresetId,
    List<double> bandGainsDb = const [0, 0, 0, 0, 0],
    this.loudnessEnabled = false,
    double loudnessGainDb = defaultLoudnessEnhancerGainDb,
  }) : presetId = normalizePresetId(presetId),
       bandGainsDb = List<double>.unmodifiable(normalizeGains(bandGainsDb)),
       loudnessGainDb = loudnessGainDb.isFinite
           ? loudnessGainDb.clamp(0.0, 12.0).toDouble()
           : defaultLoudnessEnhancerGainDb;

  const EqualizerSettings._default()
    : enabled = false,
      presetId = flatAudioEqualizerPresetId,
      bandGainsDb = const [0, 0, 0, 0, 0],
      loudnessEnabled = false,
      loudnessGainDb = defaultLoudnessEnhancerGainDb;

  static const EqualizerSettings defaults = EqualizerSettings._default();

  final bool enabled;
  final String presetId;
  final List<double> bandGainsDb;
  final bool loudnessEnabled;
  final double loudnessGainDb;

  bool get hasActiveProcessing =>
      (enabled && bandGainsDb.any((g) => g.abs() >= 0.05)) || loudnessEnabled;

  static String normalizePresetId(String? candidate) {
    final normalized = candidate?.trim();
    if (normalized == customAudioEqualizerPresetId) {
      return customAudioEqualizerPresetId;
    }
    for (final preset in audioEqualizerPresets) {
      if (preset.id == normalized) {
        return preset.id;
      }
    }
    return flatAudioEqualizerPresetId;
  }

  static List<double> normalizeGains(List<double> raw) {
    final result = List<double>.filled(audioEqualizerBands.length, 0.0);
    for (var i = 0; i < result.length && i < raw.length; i++) {
      final value = raw[i];
      if (value.isFinite) {
        result[i] = value
            .clamp(audioEqualizerMinGainDb, audioEqualizerMaxGainDb)
            .toDouble();
      }
    }
    return result;
  }

  static AudioEqualizerPreset? presetById(String id) {
    for (final preset in audioEqualizerPresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  EqualizerSettings copyWith({
    bool? enabled,
    String? presetId,
    List<double>? bandGainsDb,
    bool? loudnessEnabled,
    double? loudnessGainDb,
  }) {
    return EqualizerSettings(
      enabled: enabled ?? this.enabled,
      presetId: presetId ?? this.presetId,
      bandGainsDb: bandGainsDb ?? this.bandGainsDb,
      loudnessEnabled: loudnessEnabled ?? this.loudnessEnabled,
      loudnessGainDb: loudnessGainDb ?? this.loudnessGainDb,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'presetId': presetId,
    'bandGainsDb': bandGainsDb,
    'loudnessEnabled': loudnessEnabled,
    'loudnessGainDb': loudnessGainDb,
  };

  String toJsonString() => jsonEncode(toJson());

  static EqualizerSettings fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return defaults;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return defaults;
      }
      final rawGains = decoded['bandGainsDb'];
      final gains = <double>[
        if (rawGains is List)
          for (final item in rawGains)
            if (item is num) item.toDouble() else 0.0,
      ];
      return EqualizerSettings(
        enabled: decoded['enabled'] == true,
        presetId: decoded['presetId']?.toString() ?? flatAudioEqualizerPresetId,
        bandGainsDb: gains,
        loudnessEnabled: decoded['loudnessEnabled'] == true,
        loudnessGainDb: (decoded['loudnessGainDb'] as num?)?.toDouble() ??
            defaultLoudnessEnhancerGainDb,
      );
    } catch (_) {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EqualizerSettings ||
        other.enabled != enabled ||
        other.presetId != presetId ||
        other.loudnessEnabled != loudnessEnabled ||
        other.loudnessGainDb != loudnessGainDb ||
        other.bandGainsDb.length != bandGainsDb.length) {
      return false;
    }
    for (var i = 0; i < bandGainsDb.length; i++) {
      if (other.bandGainsDb[i] != bandGainsDb[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    enabled,
    presetId,
    Object.hashAll(bandGainsDb),
    loudnessEnabled,
    loudnessGainDb,
  );
}

/// Optional capability for backends supporting a 5-band graphic equalizer and
/// loudness normalization across all active playback decks.
abstract interface class AudioEffectsCapablePlayer {
  bool get supportsAudioEffects;
  EqualizerSettings get audioEffects;

  Future<void> configureAudioEffects(EqualizerSettings settings);
}

/// Optional capability implemented by Android's native player. It keeps
/// prepared remote sources inside ExoPlayer so track boundaries do not depend
/// on a Dart completion callback.
abstract interface class NativeRemoteQueuePlayer {
  Future<void> playRemoteSource(RemotePlaybackSource source);

  /// Reconciles only the sources after the currently playing remote item.
  /// Previously played sources remain available for native Previous controls.
  Future<void> updateRemoteQueue(
    List<RemotePlaybackSource> upcoming, {
    bool finalize = true,
  });
}

/// Optional same-recording upgrade. Preparation happens on a muted second
/// deck while the current source remains audible. A failed or stale upgrade
/// leaves that source and its logical queue item untouched.
abstract interface class AudioSourceUpgradePlayer {
  Future<bool> upgradeRemoteSource(
    RemotePlaybackSource source, {
    bool Function()? shouldContinue,
  });
}

/// Optional capability for backends that can open the next track directly at
/// an exact starting offset (e.g. `libmpv` `start=` option on Inutix Connect
/// handoff) without briefly playing from `0:00`.
abstract interface class InitialPositionPlayer {
  void armInitialPosition(Duration? position);
}

abstract class PlayerService {
  Stream<PlayerSnapshot> get snapshotStream;
  PlayerSnapshot get currentSnapshot;

  /// Whether this backend can update an already loaded local playlist without
  /// reopening the current track.
  bool get supportsLocalQueueReplacement;

  Future<void> playRemote(TrackInfo track);
  Future<void> playLocal(LocalTrack track);
  Future<void> playLocalQueue(List<LocalTrack> tracks, int initialIndex);

  /// Replaces the loaded local queue while retaining the current item when it
  /// is still present. [preferredIndex] is used if that item was removed.
  Future<void> replaceLocalQueue(List<LocalTrack> tracks, int preferredIndex);
  Future<void> pause();
  Future<void> resume();
  Future<void> togglePlayPause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setShuffleEnabled(bool enabled);
  Future<void> setRepeatMode(PlaybackRepeatMode mode);
  Future<void> dispose();
}

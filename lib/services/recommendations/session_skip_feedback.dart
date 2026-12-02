import 'package:flutter/foundation.dart';

import '../media_vault/inutix_media_vault_client.dart';
import '../visual_track_identity.dart';

/// Session-scoped negative-feedback tracker inspired by Spotify's real-time
/// skip signal loop:
/// - Skipping a track manually between 1.5 s and 15 s (when the song is >= 45 s)
///   marks that track as skipped for the current session (45 min) so radio /
///   autoplay does not re-queue it.
/// - Two quick-skips of the same primary artist within a session cool down that
///   artist in autoplay for 30 min so the queue adapts immediately to the user's
///   current mood.
/// - Voluntarily listening to a track by that artist (>= 45 s or completion)
///   clears the artist cooldown immediately.
class SessionSkipFeedbackTracker {
  SessionSkipFeedbackTracker({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const Duration minQuickSkipPosition = Duration(milliseconds: 1500);
  static const Duration maxQuickSkipPosition = Duration(seconds: 15);
  static const Duration minEligibleTrackDuration = Duration(seconds: 45);
  static const Duration trackSuppressTtl = Duration(minutes: 45);
  static const Duration artistCooldownTtl = Duration(minutes: 30);
  static const int artistQuickSkipsToCooldown = 2;

  final DateTime Function() _clock;
  final Map<String, DateTime> _suppressedTracks = <String, DateTime>{};
  final Map<String, int> _artistQuickSkipCounts = <String, int>{};
  final Map<String, DateTime> _artistCooldownUntil = <String, DateTime>{};

  /// Records a manual Next/skip action. Returns `true` when it qualifies as a
  /// real quick-skip signal.
  bool recordManualSkip({
    required String title,
    required String artist,
    required Duration position,
    Duration? duration,
  }) {
    if (position < minQuickSkipPosition || position >= maxQuickSkipPosition) {
      return false;
    }
    if (duration != null &&
        duration > Duration.zero &&
        duration < minEligibleTrackDuration) {
      return false;
    }

    final now = _clock();
    _purgeExpired(now);

    final trackKey = canonicalVisualTrackKey(title, artist);
    final artistKey = normalVisualText(primaryVisualArtist(artist));
    if (trackKey.isEmpty && artistKey.isEmpty) return false;

    if (trackKey.isNotEmpty) {
      _suppressedTracks[trackKey] = now.add(trackSuppressTtl);
    }
    if (artistKey.isNotEmpty) {
      final count = (_artistQuickSkipCounts[artistKey] ?? 0) + 1;
      _artistQuickSkipCounts[artistKey] = count;
      if (count >= artistQuickSkipsToCooldown) {
        _artistCooldownUntil[artistKey] = now.add(artistCooldownTtl);
      }
    }
    return true;
  }

  /// Forgives an artist cooldown when the user actively listens to one of
  /// their tracks (e.g. selects it deliberately or completes it).
  void recordEngagedListen({required String title, required String artist}) {
    final trackKey = canonicalVisualTrackKey(title, artist);
    final artistKey = normalVisualText(primaryVisualArtist(artist));
    if (trackKey.isNotEmpty) {
      _suppressedTracks.remove(trackKey);
    }
    if (artistKey.isNotEmpty) {
      _artistQuickSkipCounts.remove(artistKey);
      _artistCooldownUntil.remove(artistKey);
    }
  }

  bool shouldSuppressInAutoplay({
    required String title,
    required String artist,
  }) {
    final now = _clock();
    _purgeExpired(now);

    final trackKey = canonicalVisualTrackKey(title, artist);
    if (trackKey.isNotEmpty) {
      final exp = _suppressedTracks[trackKey];
      if (exp != null && exp.isAfter(now)) return true;
    }
    final artistKey = normalVisualText(primaryVisualArtist(artist));
    if (artistKey.isNotEmpty) {
      final exp = _artistCooldownUntil[artistKey];
      if (exp != null && exp.isAfter(now)) return true;
    }
    return false;
  }

  /// Filters upcoming autoplay candidates while guaranteeing the queue never
  /// collapses below [minRemainingToFilter] tracks.
  List<T> filterUpcomingCandidates<T>(
    List<T> upcoming, {
    required String Function(T item) titleOf,
    required String Function(T item) artistOf,
    int minRemainingToFilter = 2,
  }) {
    if (upcoming.length <= minRemainingToFilter) return upcoming;
    final kept = upcoming
        .where(
          (item) => !shouldSuppressInAutoplay(
            title: titleOf(item),
            artist: artistOf(item),
          ),
        )
        .toList(growable: false);
    return kept.length >= minRemainingToFilter ? kept : upcoming;
  }

  @visibleForTesting
  void clear() {
    _suppressedTracks.clear();
    _artistQuickSkipCounts.clear();
    _artistCooldownUntil.clear();
  }

  void _purgeExpired(DateTime now) {
    _suppressedTracks.removeWhere((_, exp) => !exp.isAfter(now));
    _artistCooldownUntil.removeWhere((artist, exp) {
      if (!exp.isAfter(now)) {
        _artistQuickSkipCounts.remove(artist);
        return true;
      }
      return false;
    });
  }
}

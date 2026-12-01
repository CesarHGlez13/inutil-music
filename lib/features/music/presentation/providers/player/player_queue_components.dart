// The public setters are the deliberate mutation boundary around the queue
// state machine; keeping the fields private prevents bypassing its helpers.
// ignore_for_file: unnecessary_getters_setters

part of '../music_providers.dart';

final playerControllerProvider =
    AsyncNotifierProvider<PlayerController, PlayerSnapshot>(
      PlayerController.new,
    );

final playbackQueueProvider =
    NotifierProvider<PlaybackQueueNotifier, PlaybackQueueState>(
      PlaybackQueueNotifier.new,
    );

final playerActionFailureProvider =
    NotifierProvider<PlayerActionFailureNotifier, PlayerActionFailure?>(
      PlayerActionFailureNotifier.new,
    );

class PlayerActionFailure {
  const PlayerActionFailure({
    required this.action,
    required this.error,
    required this.stackTrace,
  });

  final String action;
  final Object error;
  final StackTrace stackTrace;
}

class PlayerActionFailureNotifier extends Notifier<PlayerActionFailure?> {
  @override
  PlayerActionFailure? build() => null;

  void report(PlayerActionFailure failure) {
    state = failure;
  }

  void clear() {
    state = null;
  }
}

class PlaybackQueueEntry {
  const PlaybackQueueEntry({
    required this.id,
    required this.title,
    required this.artist,
    required this.isRemote,
    this.logicalEntryId,
    this.album,
    this.thumbnailUrl,
  });

  final String id;
  final String title;
  final String artist;
  final String? album;
  final String? thumbnailUrl;
  final bool isRemote;
  final String? logicalEntryId;
}

class PlaybackQueueState {
  const PlaybackQueueState({
    this.entries = const [],
    this.currentIndex = -1,
    this.upcomingIndices = const [],
    this.previousIndex = -1,
  });

  final List<PlaybackQueueEntry> entries;
  final int currentIndex;
  final List<int> upcomingIndices;
  final int previousIndex;
}

class PlaybackQueueNotifier extends Notifier<PlaybackQueueState> {
  @override
  PlaybackQueueState build() => const PlaybackQueueState();

  void replace(
    List<PlaybackQueueEntry> entries,
    int currentIndex, {
    List<int> upcomingIndices = const [],
    int previousIndex = -1,
  }) {
    state = PlaybackQueueState(
      entries: List.unmodifiable(entries),
      currentIndex: currentIndex,
      upcomingIndices: List.unmodifiable(upcomingIndices),
      previousIndex: previousIndex,
    );
  }
}

class _QueueItem {
  const _QueueItem.remote(
    this.remote, {
    this.remoteQueueEntryId,
    this.logicalEntryId,
  }) : local = null;

  const _QueueItem.local(this.local, {this.logicalEntryId})
    : remote = null,
      remoteQueueEntryId = null;

  const _QueueItem.hybrid({
    required this.local,
    required this.remote,
    this.remoteQueueEntryId,
    this.logicalEntryId,
  }) : assert(local != null),
       assert(remote != null);

  final TrackInfo? remote;
  final LocalTrack? local;
  final String? remoteQueueEntryId;
  final String? logicalEntryId;

  String get id {
    final stableId = logicalEntryId?.trim();
    if (stableId != null && stableId.isNotEmpty) {
      return stableId;
    }
    final remoteTrack = remote;
    if (remoteTrack != null) {
      return remoteTrack.id.isEmpty ? remoteTrack.url : remoteTrack.id;
    }
    return local?.id ?? '';
  }

  PlaybackQueueEntry get presentation {
    final localTrack = local;
    if (localTrack != null) {
      return PlaybackQueueEntry(
        id: localTrack.id,
        title: localTrack.title,
        artist: localTrack.artist,
        album: localTrack.album,
        thumbnailUrl: localTrack.thumbnailPath ?? localTrack.thumbnailUrl,
        isRemote: false,
        logicalEntryId: logicalEntryId,
      );
    }

    final remoteTrack = remote!;
    return PlaybackQueueEntry(
      id: remoteTrack.id.isEmpty ? remoteTrack.url : remoteTrack.id,
      title: remoteTrack.title,
      artist: remoteTrack.artist,
      album: remoteTrack.album,
      thumbnailUrl: remoteTrack.thumbnailUrl,
      isRemote: true,
      logicalEntryId: logicalEntryId,
    );
  }

  _QueueItem withRemoteQueueEntryId(String entryId) {
    final localTrack = local;
    final remoteTrack = remote;
    if (localTrack != null && remoteTrack != null) {
      return _QueueItem.hybrid(
        local: localTrack,
        remote: remoteTrack,
        remoteQueueEntryId: entryId,
        logicalEntryId: logicalEntryId,
      );
    }
    if (remoteTrack != null) {
      return _QueueItem.remote(
        remoteTrack,
        remoteQueueEntryId: entryId,
        logicalEntryId: logicalEntryId,
      );
    }
    return this;
  }

  _QueueItem withRemoteTrack(TrackInfo track) {
    final localTrack = local;
    if (localTrack != null) {
      return _QueueItem.hybrid(
        local: localTrack,
        remote: track,
        remoteQueueEntryId: remoteQueueEntryId,
        logicalEntryId: logicalEntryId,
      );
    }
    return _QueueItem.remote(
      track,
      remoteQueueEntryId: remoteQueueEntryId,
      logicalEntryId: logicalEntryId,
    );
  }

  _QueueItem withoutLocal() {
    final remoteTrack = remote;
    if (remoteTrack == null) {
      return this;
    }
    return _QueueItem.remote(
      remoteTrack,
      remoteQueueEntryId: remoteQueueEntryId,
      logicalEntryId: logicalEntryId,
    );
  }
}

/// Owns the mutable logical queue and the shuffle navigation state.
///
/// This class deliberately knows nothing about Riverpod or an audio backend.
/// A controller can replace/reorder items and ask for the next logical index;
/// the component guarantees that shuffle history and its rolling look-ahead
/// plan remain consistent with the current queue.
class QueueNavigationState<T> {
  QueueNavigationState({
    math.Random? random,
    this.lookAheadDepth = 3,
    String Function(T item)? artistKeyOf,
  }) : _random = random ?? math.Random(),
       _artistKeyOf = artistKeyOf;

  static const int _maxShuffleHistory = 250;

  final math.Random _random;
  final int lookAheadDepth;
  final String Function(T item)? _artistKeyOf;

  List<T> _items = <T>[];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  PlaybackRepeatMode _repeatMode = PlaybackRepeatMode.off;
  Set<int> _playedIndices = <int>{};
  List<int> _shufflePlan = <int>[];
  List<int> _shuffleHistory = <int>[];
  int _shuffleHistoryCursor = -1;

  List<T> get items => _items;
  int get currentIndex => _currentIndex;
  bool get shuffleEnabled => _shuffleEnabled;
  PlaybackRepeatMode get repeatMode => _repeatMode;
  Set<int> get playedIndices => Set<int>.unmodifiable(_playedIndices);
  List<int> get shuffleHistory => List<int>.unmodifiable(_shuffleHistory);
  int get shuffleHistoryCursor => _shuffleHistoryCursor;

  /// Effective upcoming indices in shuffle mode: any forward trail preserved
  /// after stepping backwards via [previousIndex], followed by [_shufflePlan].
  List<int> get shufflePlan {
    final forward = _forwardShuffleHistory();
    if (forward.isEmpty) {
      return List<int>.unmodifiable(_shufflePlan);
    }
    final combined = <int>[...forward];
    for (final index in _shufflePlan) {
      if (!combined.contains(index)) {
        combined.add(index);
      }
    }
    return List<int>.unmodifiable(combined);
  }

  // These setters are the mutation boundary used by PlayerController while
  // the corresponding fields remain private to this state machine.
  set currentIndex(int value) => _currentIndex = value;
  set shuffleEnabled(bool value) => _shuffleEnabled = value;
  set repeatMode(PlaybackRepeatMode value) => _repeatMode = value;

  void replaceItems(List<T> items) {
    _items = List<T>.unmodifiable(items);
  }

  void restoreShuffleState({
    required Iterable<int> playedIndices,
    required Iterable<int> plan,
    Iterable<int>? history,
    int? historyCursor,
  }) {
    _playedIndices = Set<int>.of(playedIndices);
    _shufflePlan = List<int>.of(plan);
    if (history != null) {
      _shuffleHistory = history
          .where((i) => i >= 0 && i < _items.length)
          .toList();
      if (_shuffleHistory.isEmpty) {
        _shuffleHistoryCursor = -1;
      } else {
        final targetCursor = historyCursor ?? (_shuffleHistory.length - 1);
        _shuffleHistoryCursor = targetCursor
            .clamp(0, _shuffleHistory.length - 1)
            .toInt();
      }
    } else if (_currentIndex >= 0 && _currentIndex < _items.length) {
      _shuffleHistory = <int>[_currentIndex];
      _shuffleHistoryCursor = 0;
    } else {
      _shuffleHistory = <int>[];
      _shuffleHistoryCursor = -1;
    }
  }

  bool reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _items.length ||
        newIndex < 0 ||
        newIndex >= _items.length ||
        oldIndex == newIndex ||
        _items.length < 2) {
      return false;
    }

    final nextItems = List<T>.of(_items);
    final moved = nextItems.removeAt(oldIndex);
    nextItems.insert(newIndex, moved);
    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }
    _items = List<T>.unmodifiable(nextItems);
    resetShuffleHistory();
    return true;
  }

  /// Read-only lookup of the track that [previousIndex] would jump to, without
  /// mutating the shuffle history cursor (used by prefetch/UI lookahead).
  int peekPreviousIndex() {
    if (_items.isEmpty) {
      return -1;
    }
    if (_shuffleEnabled) {
      var cursor = _shuffleHistoryCursor - 1;
      while (cursor >= 0 && cursor < _shuffleHistory.length) {
        final candidate = _shuffleHistory[cursor];
        if (candidate >= 0 && candidate < _items.length) {
          return candidate;
        }
        cursor--;
      }
      return -1;
    }
    return _currentIndex <= 0 ? _items.length - 1 : _currentIndex - 1;
  }

  int previousIndex() {
    if (_items.isEmpty) {
      return -1;
    }
    if (_shuffleEnabled) {
      var cursor = _shuffleHistoryCursor - 1;
      while (cursor >= 0 && cursor < _shuffleHistory.length) {
        final candidate = _shuffleHistory[cursor];
        if (candidate >= 0 && candidate < _items.length) {
          _shuffleHistoryCursor = cursor;
          return candidate;
        }
        cursor--;
      }
      // Already at the first track of the shuffle session: keep the current
      // track so the controller restarts it cleanly from 0:00 instead of
      // jumping to an unrelated song in the unshuffled order.
      return (_currentIndex >= 0 && _currentIndex < _items.length)
          ? _currentIndex
          : 0;
    }
    return _currentIndex <= 0 ? _items.length - 1 : _currentIndex - 1;
  }

  int nextIndex({required bool automatic}) {
    if (_items.length <= 1) {
      if (automatic && _repeatMode == PlaybackRepeatMode.off) {
        return -1;
      }
      return _items.isEmpty ? -1 : 0;
    }

    if (_shuffleEnabled) {
      return _nextShuffleIndex(automatic: automatic);
    }
    if (_currentIndex >= _items.length - 1) {
      if (automatic && _repeatMode == PlaybackRepeatMode.off) {
        return -1;
      }
      return 0;
    }
    return _currentIndex + 1;
  }

  int _nextShuffleIndex({required bool automatic}) {
    // If the user stepped backwards in shuffle history, replay the exact
    // forward trail first before drawing new random tracks.
    if (_shuffleHistoryCursor >= 0) {
      var nextCursor = _shuffleHistoryCursor + 1;
      while (nextCursor < _shuffleHistory.length) {
        final candidate = _shuffleHistory[nextCursor];
        if (candidate >= 0 && candidate < _items.length) {
          _shuffleHistoryCursor = nextCursor;
          return candidate;
        }
        _shuffleHistory.removeAt(nextCursor);
      }
    }

    ensureShufflePlan();
    if (_shufflePlan.isNotEmpty) {
      return _shufflePlan.removeAt(0);
    }
    if (automatic && _repeatMode == PlaybackRepeatMode.off) {
      return -1;
    }

    // Start a fresh shuffle cycle without wiping the ordered playback history,
    // so pressing Previous right across a repeat boundary still works.
    _playedIndices = <int>{
      if (_currentIndex >= 0 && _currentIndex < _items.length) _currentIndex,
    };
    _shufflePlan = <int>[];
    ensureShufflePlan();
    return _shufflePlan.isEmpty ? _currentIndex : _shufflePlan.removeAt(0);
  }

  List<int> _forwardShuffleHistory() {
    if (_shuffleHistoryCursor < 0 ||
        _shuffleHistoryCursor + 1 >= _shuffleHistory.length) {
      return const <int>[];
    }
    final out = <int>[];
    for (var i = _shuffleHistoryCursor + 1; i < _shuffleHistory.length; i++) {
      final idx = _shuffleHistory[i];
      if (idx >= 0 && idx < _items.length) {
        out.add(idx);
      }
    }
    return out;
  }

  String _artistKeyAt(int index) {
    final extractor = _artistKeyOf;
    if (extractor == null || index < 0 || index >= _items.length) {
      return '';
    }
    return extractor(_items[index]).trim().toLowerCase();
  }

  int _pickBalancedShuffleCandidate(List<int> candidates) {
    if (candidates.length <= 1 || _artistKeyOf == null) {
      return candidates[_random.nextInt(candidates.length)];
    }
    // Anchor on the immediately preceding track in the upcoming plan (or
    // current track) and also track the last 2 artists to avoid clustering.
    final anchorIndices = <int>[];
    if (_shufflePlan.isNotEmpty) {
      anchorIndices.add(_shufflePlan.last);
      if (_shufflePlan.length >= 2) {
        anchorIndices.add(_shufflePlan[_shufflePlan.length - 2]);
      } else if (_currentIndex >= 0) {
        anchorIndices.add(_currentIndex);
      }
    } else if (_currentIndex >= 0) {
      anchorIndices.add(_currentIndex);
      if (_shuffleHistoryCursor > 0 &&
          _shuffleHistoryCursor < _shuffleHistory.length) {
        anchorIndices.add(_shuffleHistory[_shuffleHistoryCursor - 1]);
      }
    }

    final immediateArtist = anchorIndices.isNotEmpty
        ? _artistKeyAt(anchorIndices.first)
        : '';
    final recentArtists = <String>{
      for (final idx in anchorIndices)
        if (_artistKeyAt(idx).isNotEmpty) _artistKeyAt(idx),
    };

    if (recentArtists.isNotEmpty) {
      final widelySpaced = [
        for (final idx in candidates)
          if (!recentArtists.contains(_artistKeyAt(idx))) idx,
      ];
      if (widelySpaced.isNotEmpty) {
        return widelySpaced[_random.nextInt(widelySpaced.length)];
      }
    }
    if (immediateArtist.isNotEmpty) {
      final nonConsecutive = [
        for (final idx in candidates)
          if (_artistKeyAt(idx) != immediateArtist) idx,
      ];
      if (nonConsecutive.isNotEmpty) {
        return nonConsecutive[_random.nextInt(nonConsecutive.length)];
      }
    }
    return candidates[_random.nextInt(candidates.length)];
  }

  void ensureShufflePlan() {
    if (!_shuffleEnabled || _items.length < 2) {
      _shufflePlan = <int>[];
      return;
    }
    _shufflePlan.removeWhere(
      (index) =>
          index < 0 ||
          index >= _items.length ||
          index == _currentIndex ||
          _playedIndices.contains(index),
    );

    final targetDepth = math.min(lookAheadDepth, _items.length - 1);
    while (_shufflePlan.length < targetDepth) {
      final candidates = [
        for (var index = 0; index < _items.length; index++)
          if (index != _currentIndex &&
              !_playedIndices.contains(index) &&
              !_shufflePlan.contains(index))
            index,
      ];
      if (candidates.isEmpty) {
        if (_repeatMode != PlaybackRepeatMode.all) {
          return;
        }
        _playedIndices = {_currentIndex};
        continue;
      }
      _shufflePlan.add(_pickBalancedShuffleCandidate(candidates));
    }
  }

  void resetShuffleHistory() {
    _playedIndices = <int>{};
    _shufflePlan = <int>[];
    _shuffleHistory = <int>[];
    _shuffleHistoryCursor = -1;
    markCurrentIndexPlayed();
  }

  void markCurrentIndexPlayed() {
    if (_currentIndex >= 0 && _currentIndex < _items.length) {
      _playedIndices.add(_currentIndex);
      if (_shuffleHistoryCursor >= 0 &&
          _shuffleHistoryCursor < _shuffleHistory.length &&
          _shuffleHistory[_shuffleHistoryCursor] == _currentIndex) {
        // Cursor already points at _currentIndex (e.g. previousIndex/nextIndex
        // moved along the existing shuffle trail).
      } else {
        if (_shuffleHistoryCursor >= 0 &&
            _shuffleHistoryCursor + 1 < _shuffleHistory.length) {
          _shuffleHistory.removeRange(
            _shuffleHistoryCursor + 1,
            _shuffleHistory.length,
          );
        }
        _shuffleHistory.add(_currentIndex);
        if (_shuffleHistory.length > _maxShuffleHistory) {
          final excess = _shuffleHistory.length - _maxShuffleHistory;
          _shuffleHistory.removeRange(0, excess);
        }
        _shuffleHistoryCursor = _shuffleHistory.length - 1;
      }
    }
    _shufflePlan.removeWhere((index) => index == _currentIndex);
  }
}

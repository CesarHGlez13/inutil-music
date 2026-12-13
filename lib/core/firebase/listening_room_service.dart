import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../features/music/domain/entities/track_info.dart';
import '../../services/sharing/inutix_encrypted_link.dart';
import 'firebase_auth_service.dart';
import 'firebase_firestore_service.dart';

typedef RoomDocGetter = Future<Map<String, dynamic>?> Function(String path);
typedef RoomDocSetter =
    Future<bool> Function(String path, Map<String, dynamic> data);
typedef RoomDocDeleter = Future<bool> Function(String path);

@immutable
class ListeningRoomTrack {
  const ListeningRoomTrack({
    required this.trackId,
    required this.title,
    required this.artist,
    this.album,
    this.thumbnailUrl,
    this.durationMs = 0,
    this.url = '',
  });

  final String trackId;
  final String title;
  final String artist;
  final String? album;
  final String? thumbnailUrl;
  final int durationMs;
  final String url;

  bool get isValid => trackId.trim().isNotEmpty && title.trim().isNotEmpty;

  String get resolvedUrl => url.trim().isNotEmpty
      ? url.trim()
      : 'https://music.youtube.com/watch?v=${trackId.trim()}';

  TrackInfo toTrackInfo() => TrackInfo(
    id: trackId,
    title: title,
    artist: artist,
    album: album,
    thumbnailUrl: thumbnailUrl,
    url: resolvedUrl,
    duration: durationMs > 0 ? Duration(milliseconds: durationMs) : null,
  );

  static ListeningRoomTrack fromTrackInfo(TrackInfo track) {
    final rawUrl = track.url.trim();
    var id = track.id.trim();
    final urlMatch = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})').firstMatch(rawUrl) ??
        RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})').firstMatch(rawUrl);
    if (urlMatch != null) {
      id = urlMatch.group(1)!;
    }
    return ListeningRoomTrack(
      trackId: id,
      title: track.title.trim().isNotEmpty ? track.title.trim() : 'Canción',
      artist: track.artist.trim().isNotEmpty
          ? track.artist.trim()
          : 'Inutix Music',
      album: track.album,
      thumbnailUrl: track.thumbnailUrl,
      durationMs: track.duration?.inMilliseconds ?? 0,
      url: rawUrl.isNotEmpty
          ? rawUrl
          : 'https://music.youtube.com/watch?v=$id',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'trackId': trackId,
    'title': title,
    'artist': artist,
    if (album != null && album!.isNotEmpty) 'album': album,
    if (thumbnailUrl != null && thumbnailUrl!.isNotEmpty)
      'thumbnailUrl': thumbnailUrl,
    'durationMs': durationMs,
    'url': resolvedUrl,
  };

  static ListeningRoomTrack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = (map['trackId'] ?? '').toString().trim();
    final title = (map['title'] ?? '').toString().trim();
    if (id.isEmpty || title.isEmpty) return null;
    return ListeningRoomTrack(
      trackId: id,
      title: title,
      artist: (map['artist'] ?? 'Inutix Music').toString().trim(),
      album: map['album']?.toString(),
      thumbnailUrl: map['thumbnailUrl']?.toString(),
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      url: (map['url'] ?? '').toString(),
    );
  }
}

@immutable
class ListeningRoomMember {
  const ListeningRoomMember({
    required this.uid,
    required this.displayName,
    required this.lastSeenMs,
    required this.isHost,
  });

  final String uid;
  final String displayName;
  final int lastSeenMs;
  final bool isHost;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'uid': uid,
    'displayName': displayName,
    'lastSeenMs': lastSeenMs,
    'isHost': isHost,
  };

  static ListeningRoomMember? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final uid = (map['uid'] ?? '').toString().trim();
    if (uid.isEmpty) return null;
    return ListeningRoomMember(
      uid: uid,
      displayName: (map['displayName'] ?? 'Invitado').toString(),
      lastSeenMs: (map['lastSeenMs'] as num?)?.toInt() ?? 0,
      isHost: map['isHost'] == true,
    );
  }
}

@immutable
class ListeningRoomQueueItem {
  const ListeningRoomQueueItem({
    required this.id,
    required this.track,
    required this.addedByUid,
    required this.addedByName,
    required this.addedAtMs,
    this.upvoterUids = const <String>[],
  });

  final String id;
  final ListeningRoomTrack track;
  final String addedByUid;
  final String addedByName;
  final int addedAtMs;
  final List<String> upvoterUids;

  int get votes => upvoterUids.length;

  bool hasVoted(String uid) => upvoterUids.contains(uid);

  ListeningRoomQueueItem withToggledVote(String uid) {
    final next = List<String>.of(upvoterUids);
    if (next.contains(uid)) {
      next.remove(uid);
    } else {
      next.add(uid);
    }
    return ListeningRoomQueueItem(
      id: id,
      track: track,
      addedByUid: addedByUid,
      addedByName: addedByName,
      addedAtMs: addedAtMs,
      upvoterUids: List<String>.unmodifiable(next),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'track': track.toJson(),
    'addedByUid': addedByUid,
    'addedByName': addedByName,
    'addedAtMs': addedAtMs,
    'upvoterUids': upvoterUids,
  };

  static ListeningRoomQueueItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = (map['id'] ?? '').toString().trim();
    final track = ListeningRoomTrack.fromJson(map['track']);
    if (id.isEmpty || track == null) return null;
    final voters = (map['upvoterUids'] as List? ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false);
    return ListeningRoomQueueItem(
      id: id,
      track: track,
      addedByUid: (map['addedByUid'] ?? '').toString(),
      addedByName: (map['addedByName'] ?? 'Invitado').toString(),
      addedAtMs: (map['addedAtMs'] as num?)?.toInt() ?? 0,
      upvoterUids: List<String>.unmodifiable(voters),
    );
  }
}

@immutable
class ListeningRoomReaction {
  const ListeningRoomReaction({
    required this.id,
    required this.emoji,
    required this.senderName,
    required this.createdAtMs,
  });

  final String id;
  final String emoji;
  final String senderName;
  final int createdAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'emoji': emoji,
    'senderName': senderName,
    'createdAtMs': createdAtMs,
  };

  static ListeningRoomReaction? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = (map['id'] ?? '').toString().trim();
    final emoji = (map['emoji'] ?? '').toString().trim();
    if (id.isEmpty || emoji.isEmpty) return null;
    return ListeningRoomReaction(
      id: id,
      emoji: emoji,
      senderName: (map['senderName'] ?? '').toString(),
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class ListeningRoomMessage {
  const ListeningRoomMessage({
    required this.id,
    required this.senderUid,
    required this.senderName,
    required this.text,
    required this.createdAtMs,
  });

  final String id;
  final String senderUid;
  final String senderName;
  final String text;
  final int createdAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'senderUid': senderUid,
    'senderName': senderName,
    'text': text,
    'createdAtMs': createdAtMs,
  };

  static ListeningRoomMessage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = (map['id'] ?? '').toString().trim();
    final text = (map['text'] ?? '').toString().trim();
    if (id.isEmpty || text.isEmpty) return null;
    return ListeningRoomMessage(
      id: id,
      senderUid: (map['senderUid'] ?? '').toString(),
      senderName: (map['senderName'] ?? 'Invitado').toString(),
      text: text,
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class ListeningRoomState {
  const ListeningRoomState({
    required this.code,
    required this.name,
    required this.hostUid,
    required this.hostName,
    this.allowGuestQueue = true,
    this.currentTrack,
    this.nextTrack,
    this.positionMs = 0,
    this.isPlaying = false,
    this.playbackUpdatedAtMs = 0,
    this.seekVersion = 0,
    this.members = const <ListeningRoomMember>[],
    this.queue = const <ListeningRoomQueueItem>[],
    this.reactions = const <ListeningRoomReaction>[],
    this.messages = const <ListeningRoomMessage>[],
    required this.createdAtMs,
  });

  final String code;
  final String name;
  final String hostUid;
  final String hostName;
  final bool allowGuestQueue;
  final ListeningRoomTrack? currentTrack;
  final ListeningRoomTrack? nextTrack;
  final int positionMs;
  final bool isPlaying;
  final int playbackUpdatedAtMs;
  final int seekVersion;
  final List<ListeningRoomMember> members;
  final List<ListeningRoomQueueItem> queue;
  final List<ListeningRoomReaction> reactions;
  final List<ListeningRoomMessage> messages;
  final int createdAtMs;

  String get shareUri => 'inutilmusic://room/$code';
  String get webShareUrl =>
      const InutixEncryptedLinkCodec().encodeRoomUri(code).toString();

  /// Collaborative queue sorted by upvotes descending, then oldest first.
  List<ListeningRoomQueueItem> get sortedQueue {
    final copy = List<ListeningRoomQueueItem>.of(queue);
    copy.sort((a, b) {
      final voteCmp = b.votes.compareTo(a.votes);
      if (voteCmp != 0) return voteCmp;
      return a.addedAtMs.compareTo(b.addedAtMs);
    });
    return List<ListeningRoomQueueItem>.unmodifiable(copy);
  }

  /// Host inactivity timeout after which a room with no host heartbeat or
  /// playback update is treated as abandoned/expired.
  static const int staleHostTtlMs = 10 * 60 * 1000;

  /// Active listeners seen within the last 90 seconds.
  List<ListeningRoomMember> activeMembersAt(DateTime now) {
    final cutoff = now.millisecondsSinceEpoch - 90000;
    return members
        .where((m) => m.isHost || m.lastSeenMs >= cutoff)
        .toList(growable: false);
  }

  /// True when the host has stopped sending heartbeats/updates for longer than
  /// [staleHostTtlMs] (e.g., host force-closed the app without tapping "End").
  bool isHostStaleAt(DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    var latestHostSignalMs = playbackUpdatedAtMs > createdAtMs
        ? playbackUpdatedAtMs
        : createdAtMs;
    for (final member in members) {
      if (member.isHost && member.lastSeenMs > latestHostSignalMs) {
        latestHostSignalMs = member.lastSeenMs;
      }
    }
    if (latestHostSignalMs <= 0) return false;
    final delta = nowMs - latestHostSignalMs;
    if (delta < 0) return false;
    return delta > staleHostTtlMs;
  }

  /// Drift-compensated target playback position for guests.
  int estimatedPositionMsAt(DateTime now) {
    if (!isPlaying || playbackUpdatedAtMs <= 0) {
      return positionMs.clamp(0, 1 << 30);
    }
    final elapsed = now.millisecondsSinceEpoch - playbackUpdatedAtMs;
    final validElapsed = elapsed > 0 ? elapsed : 0;
    final raw = positionMs + validElapsed;
    final durationMs = currentTrack?.durationMs ?? 0;
    if (durationMs > 0 && raw > durationMs) return durationMs;
    return raw.clamp(0, 1 << 30);
  }

  static bool shouldResyncPosition({
    required int localMs,
    required int targetMs,
    int thresholdMs = 2200,
  }) => (localMs - targetMs).abs() >= thresholdMs;

  Map<String, dynamic> toFirestoreJson() => <String, dynamic>{
    'code': code,
    'name': name,
    'hostUid': hostUid,
    'hostName': hostName,
    'allowGuestQueue': allowGuestQueue,
    if (currentTrack != null) 'currentTrack': currentTrack!.toJson(),
    if (nextTrack != null) 'nextTrack': nextTrack!.toJson(),
    'positionMs': positionMs,
    'isPlaying': isPlaying,
    'playbackUpdatedAtMs': playbackUpdatedAtMs,
    'seekVersion': seekVersion,
    'members': members.map((m) => m.toJson()).toList(growable: false),
    'queue': queue.map((q) => q.toJson()).toList(growable: false),
    'reactions': reactions.map((r) => r.toJson()).toList(growable: false),
    'messages': messages.map((m) => m.toJson()).toList(growable: false),
    'createdAtMs': createdAtMs,
  };

  static ListeningRoomState? fromFirestoreJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final code = (json['code'] ?? '').toString().trim().toUpperCase();
    final hostUid = (json['hostUid'] ?? '').toString().trim();
    if (code.isEmpty || hostUid.isEmpty) return null;
    final parsedMembers = (json['members'] as List? ?? const [])
        .map(ListeningRoomMember.fromJson)
        .whereType<ListeningRoomMember>()
        .toList(growable: false);
    final rawHostName = (json['hostName'] ?? '').toString().trim();
    String resolvedHostName = rawHostName;
    if (resolvedHostName.isEmpty) {
      for (final m in parsedMembers) {
        if (m.uid == hostUid || m.isHost) {
          if (m.displayName.trim().isNotEmpty) {
            resolvedHostName = m.displayName.trim();
            break;
          }
        }
      }
    }
    if (resolvedHostName.isEmpty) resolvedHostName = 'Anfitrión';
    final rawName = (json['name'] ?? '').toString().trim();
    final resolvedName = rawName.isNotEmpty
        ? rawName
        : 'Sala de $resolvedHostName';
    return ListeningRoomState(
      code: code,
      name: resolvedName,
      hostUid: hostUid,
      hostName: resolvedHostName,
      allowGuestQueue: json['allowGuestQueue'] != false,
      currentTrack: ListeningRoomTrack.fromJson(json['currentTrack']),
      nextTrack: ListeningRoomTrack.fromJson(json['nextTrack']),
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      isPlaying: json['isPlaying'] == true,
      playbackUpdatedAtMs: (json['playbackUpdatedAtMs'] as num?)?.toInt() ?? 0,
      seekVersion: (json['seekVersion'] as num?)?.toInt() ?? 0,
      members: parsedMembers,
      queue: (json['queue'] as List? ?? const [])
          .map(ListeningRoomQueueItem.fromJson)
          .whereType<ListeningRoomQueueItem>()
          .toList(growable: false),
      reactions: (json['reactions'] as List? ?? const [])
          .map(ListeningRoomReaction.fromJson)
          .whereType<ListeningRoomReaction>()
          .toList(growable: false),
      messages: (json['messages'] as List? ?? const [])
          .map(ListeningRoomMessage.fromJson)
          .whereType<ListeningRoomMessage>()
          .toList(growable: false),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Manages real-time Firestore Listening Rooms (Host & Guest roles, drift-compensated
/// playback sync, collaborative upvoted queue, live emoji reactions, and chat).
class ListeningRoomService extends ChangeNotifier {
  ListeningRoomService({
    RoomDocGetter? getDocument,
    RoomDocSetter? setDocument,
    RoomDocDeleter? deleteDocument,
    String? Function()? currentUid,
    String Function()? currentDisplayName,
    DateTime Function()? clock,
  }) : _getDocument = getDocument ?? InutilFirestoreService.instance.getDocument,
       _setDocument = setDocument ?? InutilFirestoreService.instance.setDocument,
       _deleteDocument =
           deleteDocument ?? InutilFirestoreService.instance.deleteDocument,
       _currentUidProvider = currentUid,
       _currentDisplayNameProvider = currentDisplayName,
       _clock = clock ?? (() => InutilFirestoreService.instance.serverNow());

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const Duration _steadyPollInterval = Duration(milliseconds: 1200);
  static const Duration _transitionPollInterval = Duration(milliseconds: 450);
  static const int _maxReactions = 20;
  static const int _maxMessages = 40;
  static const int _maxMissingPollsBeforeClose = 3;

  final RoomDocGetter _getDocument;
  final RoomDocSetter _setDocument;
  final RoomDocDeleter _deleteDocument;
  final String? Function()? _currentUidProvider;
  final String Function()? _currentDisplayNameProvider;
  final DateTime Function() _clock;
  final Random _random = Random.secure();

  ListeningRoomState? _room;
  bool _joinedAsGuestLocally = false;
  String? _lastError;
  bool _busy = false;
  Timer? _pollTimer;
  Duration _activePollInterval = _steadyPollInterval;
  bool _pollInFlight = false;
  int _lastHeartbeatMs = 0;
  int _consecutiveMissingPolls = 0;
  Future<void> _queueMutationTail = Future<void>.value();
  final Set<String> _seenReactionIds = <String>{};
  final List<ListeningRoomReaction> _recentBurstReactions =
      <ListeningRoomReaction>[];

  ListeningRoomState? get room => _room;
  bool get isInRoom => _room != null;
  bool get isBusy => _busy;
  String? get lastError => _lastError;
  DateTime serverNow() => _clock();
  List<ListeningRoomReaction> get recentBurstReactions =>
      List<ListeningRoomReaction>.unmodifiable(_recentBurstReactions);

  /// Chooses fast 450 ms polling for guests around track transitions (last 8 s
  /// of a song, first 6 s of a new song, or while paused/buffering) and steady
  /// 1200 ms polling mid-song to balance near-WebSocket responsiveness with
  /// minimal Firestore read load.
  @visibleForTesting
  static Duration recommendedPollIntervalFor(
    ListeningRoomState? state, {
    required bool isGuest,
    required DateTime now,
  }) {
    if (!isGuest || state == null || state.currentTrack == null) {
      return _steadyPollInterval;
    }
    if (!state.isPlaying) {
      return _transitionPollInterval;
    }
    final estPosMs = state.estimatedPositionMsAt(now);
    final durationMs = state.currentTrack!.durationMs;
    if (estPosMs < 6000) {
      return _transitionPollInterval;
    }
    if (durationMs > 12000 && durationMs - estPosMs <= 8000) {
      return _transitionPollInterval;
    }
    return _steadyPollInterval;
  }

  String? get myUid {
    final override = _currentUidProvider?.call();
    if (override != null && override.isNotEmpty) return override;
    return InutilAuthService.instance.currentUser?.uid;
  }

  String get myDisplayName {
    final override = _currentDisplayNameProvider?.call();
    if (override != null && override.trim().isNotEmpty) return override.trim();
    final user = InutilAuthService.instance.currentUser;
    if (user != null && user.displayName.trim().isNotEmpty) {
      return user.displayName.trim();
    }
    if (user != null && user.email.contains('@')) {
      return user.email.split('@').first;
    }
    return 'Oyente';
  }

  bool get isHost =>
      _room != null &&
      !_joinedAsGuestLocally &&
      myUid != null &&
      _room!.hostUid == myUid;
  bool get isGuest => _room != null && !isHost;
  bool get canCurrentUserQueue =>
      _room != null && (isHost || _room!.allowGuestQueue);

  /// Parses a raw 6-char room code, a share/QR link
  /// (`inutilmusic://room/K7M9P2` or `https://.../room/K7M9P2`), or a full
  /// pasted WhatsApp/chat invite message containing the link or code.
  static String? parseRoomCode(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    // 0. Encrypted room links (`https://go.inutix.com/r/<TOKEN>` or `inutilmusic://r/<TOKEN>`).
    final encryptedCode =
        const InutixEncryptedLinkCodec().tryDecodeRoomFromText(trimmed);
    if (encryptedCode != null) {
      return encryptedCode;
    }

    // 1. Extract an embedded deep link / URL even inside a multi-line chat invite.
    final embeddedLink = RegExp(
      r'(?:inutilmusic://room/|https?://\S+/room/)([A-Za-z0-9_-]{4,12})',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (embeddedLink != null) {
      final candidate = _cleanCode(embeddedLink.group(1)!);
      if (candidate != null) return candidate;
    }

    // 2. Direct URI parsing (covers query params like ?room=... or ?code=...).
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        (uri.scheme == 'inutilmusic' ||
            uri.scheme == 'http' ||
            uri.scheme == 'https')) {
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (uri.host.toLowerCase() == 'room' && segments.isNotEmpty) {
        return _cleanCode(segments.first);
      }
      final roomIdx = segments.indexWhere((s) => s.toLowerCase() == 'room');
      if (roomIdx >= 0 && roomIdx + 1 < segments.length) {
        return _cleanCode(segments[roomIdx + 1]);
      }
      final queryCode = uri.queryParameters['room'] ?? uri.queryParameters['code'];
      if (queryCode != null) return _cleanCode(queryCode);
    }

    // 3. Extract "Código: XXXXXX" or "Code: XXXXXX" inside a pasted invite.
    final labeledCode = RegExp(
      r'(?:c[oó]digo|code|sala|room)\s*[:#-]?\s*([A-Za-z0-9]{4,10})\b',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (labeledCode != null) {
      final candidate = _cleanCode(labeledCode.group(1)!);
      if (candidate != null) return candidate;
    }

    return _cleanCode(trimmed);
  }

  static String? _cleanCode(String raw) {
    final cleaned = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (cleaned.length < 4 || cleaned.length > 10) return null;
    return cleaned;
  }

  String _generateCode() {
    return List<String>.generate(
      6,
      (_) => _alphabet[_random.nextInt(_alphabet.length)],
    ).join();
  }

  String _docPath(String code) => 'listening_rooms/$code';

  Future<bool> createRoom({
    required String name,
    bool allowGuestQueue = true,
    ListeningRoomTrack? initialTrack,
    int positionMs = 0,
    bool isPlaying = false,
  }) async {
    final uid = myUid;
    if (uid == null || uid.isEmpty) {
      _lastError = 'Inicia sesión para crear una sala sincronizada.';
      notifyListeners();
      return false;
    }
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await _ensureFreshSessionBestEffort();
      final code = _generateCode();
      final nowMs = _clock().millisecondsSinceEpoch;
      final roomName = name.trim().isEmpty
          ? 'Sala de $myDisplayName'
          : name.trim();
      final state = ListeningRoomState(
        code: code,
        name: roomName,
        hostUid: uid,
        hostName: myDisplayName,
        allowGuestQueue: allowGuestQueue,
        currentTrack: initialTrack,
        positionMs: positionMs,
        isPlaying: isPlaying,
        playbackUpdatedAtMs: nowMs,
        members: <ListeningRoomMember>[
          ListeningRoomMember(
            uid: uid,
            displayName: myDisplayName,
            lastSeenMs: nowMs,
            isHost: true,
          ),
        ],
        createdAtMs: nowMs,
      );
      final ok = await _setDocument(_docPath(code), state.toFirestoreJson());
      if (!ok) {
        _lastError = 'No se pudo crear la sala. Verifica tu conexión.';
        return false;
      }
      _room = state;
      _joinedAsGuestLocally = false;
      _consecutiveMissingPolls = 0;
      _seenReactionIds.clear();
      _recentBurstReactions.clear();
      _lastHeartbeatMs = nowMs;
      _startPolling();
      return true;
    } catch (error) {
      _lastError = 'Error al crear sala: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> joinRoom(String rawCodeOrLink) async {
    final uid = myUid;
    if (uid == null || uid.isEmpty) {
      _lastError = 'Inicia sesión para unirte a una sala.';
      notifyListeners();
      return false;
    }
    final code = parseRoomCode(rawCodeOrLink);
    if (code == null) {
      _lastError = 'Código de sala inválido.';
      notifyListeners();
      return false;
    }
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      await _ensureFreshSessionBestEffort();
      final doc = await _getDocument(_docPath(code));
      final parsed = ListeningRoomState.fromFirestoreJson(doc);
      if (parsed == null) {
        _lastError = 'No existe ninguna sala activa con el código $code.';
        return false;
      }
      final now = _clock();
      if (parsed.hostUid != uid && parsed.isHostStaleAt(now)) {
        _lastError = 'Esta sala ya finalizó por inactividad del anfitrión.';
        return false;
      }
      final nowMs = now.millisecondsSinceEpoch;
      final updatedMembers = _upsertMember(
        parsed.members,
        ListeningRoomMember(
          uid: uid,
          displayName: myDisplayName,
          lastSeenMs: nowMs,
          isHost: parsed.hostUid == uid,
        ),
        nowMs: nowMs,
      );
      final ok = await _setDocument(_docPath(code), <String, dynamic>{
        'code': parsed.code,
        'hostUid': parsed.hostUid,
        'members': updatedMembers.map((m) => m.toJson()).toList(growable: false),
      });
      if (!ok) {
        _lastError =
            'El servidor rechazó la entrada a la sala $code. Verifica que tu cuenta esté activa e intenta de nuevo.';
        return false;
      }
      _room = ListeningRoomState(
        code: parsed.code,
        name: parsed.name,
        hostUid: parsed.hostUid,
        hostName: parsed.hostName,
        allowGuestQueue: parsed.allowGuestQueue,
        currentTrack: parsed.currentTrack,
        nextTrack: parsed.nextTrack,
        positionMs: parsed.positionMs,
        isPlaying: parsed.isPlaying,
        playbackUpdatedAtMs: parsed.playbackUpdatedAtMs,
        seekVersion: parsed.seekVersion,
        members: updatedMembers,
        queue: parsed.queue,
        reactions: parsed.reactions,
        messages: parsed.messages,
        createdAtMs: parsed.createdAtMs,
      );
      _joinedAsGuestLocally = true;
      _consecutiveMissingPolls = 0;
      _seenReactionIds
        ..clear()
        ..addAll(parsed.reactions.map((r) => r.id));
      _recentBurstReactions.clear();
      _lastHeartbeatMs = nowMs;
      _startPolling();
      return true;
    } catch (error) {
      _lastError = 'No se pudo unir a la sala: $error';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> publishHostPlayback({
    required ListeningRoomTrack? track,
    required int positionMs,
    required bool isPlaying,
    ListeningRoomTrack? nextTrack,
    bool isExplicitSeek = false,
  }) async {
    final current = _room;
    if (current == null || !isHost) return;
    final nowMs = _clock().millisecondsSinceEpoch;
    final nextSeekVersion = isExplicitSeek
        ? current.seekVersion + 1
        : current.seekVersion;
    final payload = <String, dynamic>{
      'code': current.code,
      'hostUid': current.hostUid,
      if (track != null) 'currentTrack': track.toJson(),
      if (nextTrack != null) 'nextTrack': nextTrack.toJson(),
      'positionMs': positionMs.clamp(0, 1 << 30),
      'isPlaying': isPlaying,
      'playbackUpdatedAtMs': nowMs,
      'seekVersion': nextSeekVersion,
    };
    final ok = await _setDocument(_docPath(current.code), payload);
    if (ok && _room != null && _room!.code == current.code) {
      _room = ListeningRoomState(
        code: _room!.code,
        name: _room!.name,
        hostUid: _room!.hostUid,
        hostName: _room!.hostName,
        allowGuestQueue: _room!.allowGuestQueue,
        currentTrack: track ?? _room!.currentTrack,
        nextTrack: nextTrack ?? _room!.nextTrack,
        positionMs: positionMs.clamp(0, 1 << 30),
        isPlaying: isPlaying,
        playbackUpdatedAtMs: nowMs,
        seekVersion: nextSeekVersion,
        members: _room!.members,
        queue: _room!.queue,
        reactions: _room!.reactions,
        messages: _room!.messages,
        createdAtMs: _room!.createdAtMs,
      );
      notifyListeners();
    }
  }

  Future<T> _serializeQueueMutation<T>(
    Future<T> Function() action, {
    required T fallback,
  }) {
    final completer = Completer<T>();
    final previous = _queueMutationTail;
    _queueMutationTail = previous.whenComplete(() async {
      try {
        final result = await action();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } catch (error) {
        debugPrint('ListeningRoom queue mutation error: $error');
        if (!completer.isCompleted) {
          completer.complete(fallback);
        }
      }
    });
    return completer.future;
  }

  void _applyLocalQueueUpdate(
    ListeningRoomState base,
    List<ListeningRoomQueueItem> updatedQueue,
  ) {
    if (_room == null || _room!.code != base.code) return;
    _room = ListeningRoomState(
      code: base.code,
      name: base.name,
      hostUid: base.hostUid,
      hostName: base.hostName,
      allowGuestQueue: base.allowGuestQueue,
      currentTrack: base.currentTrack,
      positionMs: base.positionMs,
      isPlaying: base.isPlaying,
      playbackUpdatedAtMs: base.playbackUpdatedAtMs,
      members: base.members,
      queue: List<ListeningRoomQueueItem>.unmodifiable(updatedQueue),
      reactions: base.reactions,
      messages: base.messages,
      createdAtMs: base.createdAtMs,
    );
    notifyListeners();
  }

  Future<bool> addToQueue(ListeningRoomTrack track) {
    return _serializeQueueMutation<bool>(() async {
      final current = _room;
      final uid = myUid;
      if (current == null || uid == null) return false;
      if (!isHost && !current.allowGuestQueue) return false;
      final fresh = await _fetchLatestState(current.code) ?? current;
      final nowMs = _clock().millisecondsSinceEpoch;
      final item = ListeningRoomQueueItem(
        id: '${nowMs}_${_random.nextInt(99999)}',
        track: track,
        addedByUid: uid,
        addedByName: myDisplayName,
        addedAtMs: nowMs,
        upvoterUids: <String>[uid],
      );
      final updatedQueue = <ListeningRoomQueueItem>[...fresh.queue, item];
      final ok = await _setDocument(_docPath(fresh.code), <String, dynamic>{
        'code': fresh.code,
        'hostUid': fresh.hostUid,
        'queue': updatedQueue.map((q) => q.toJson()).toList(growable: false),
      });
      if (ok) {
        _applyLocalQueueUpdate(fresh, updatedQueue);
      }
      return ok;
    }, fallback: false);
  }

  Future<bool> toggleVote(String queueItemId) {
    return _serializeQueueMutation<bool>(() async {
      final current = _room;
      final uid = myUid;
      if (current == null || uid == null) return false;
      final fresh = await _fetchLatestState(current.code) ?? current;
      final updatedQueue = fresh.queue
          .map(
            (item) =>
                item.id == queueItemId ? item.withToggledVote(uid) : item,
          )
          .toList(growable: false);
      final ok = await _setDocument(_docPath(fresh.code), <String, dynamic>{
        'code': fresh.code,
        'hostUid': fresh.hostUid,
        'queue': updatedQueue.map((q) => q.toJson()).toList(growable: false),
      });
      if (ok) {
        _applyLocalQueueUpdate(fresh, updatedQueue);
      }
      return ok;
    }, fallback: false);
  }

  Future<ListeningRoomQueueItem?> popNextQueuedTrack() {
    return _serializeQueueMutation<ListeningRoomQueueItem?>(() async {
      final current = _room;
      if (current == null || !isHost) return null;
      final fresh = await _fetchLatestState(current.code) ?? current;
      final sorted = fresh.sortedQueue;
      if (sorted.isEmpty) return null;
      final next = sorted.first;
      final remaining = fresh.queue
          .where((item) => item.id != next.id)
          .toList(growable: false);
      final ok = await _setDocument(_docPath(fresh.code), <String, dynamic>{
        'code': fresh.code,
        'hostUid': fresh.hostUid,
        'queue': remaining.map((q) => q.toJson()).toList(growable: false),
      });
      if (ok) {
        _applyLocalQueueUpdate(fresh, remaining);
      }
      return next;
    }, fallback: null);
  }

  Future<bool> sendReaction(String emoji) async {
    final cleanEmoji = emoji.trim();
    if (_room == null || cleanEmoji.isEmpty) return false;
    return _serializeQueueMutation<bool>(() async {
      final current = _room;
      if (current == null) return false;
      final fresh = await _fetchLatestState(current.code) ?? current;
      final nowMs = _clock().millisecondsSinceEpoch;
      final reaction = ListeningRoomReaction(
        id: '${nowMs}_${_random.nextInt(99999)}',
        emoji: cleanEmoji,
        senderName: myDisplayName,
        createdAtMs: nowMs,
      );
      final nextReactions = <ListeningRoomReaction>[
        ...fresh.reactions,
        reaction,
      ];
      final trimmed = nextReactions.length > _maxReactions
          ? nextReactions.sublist(nextReactions.length - _maxReactions)
          : nextReactions;
      final ok = await _setDocument(_docPath(fresh.code), <String, dynamic>{
        'code': fresh.code,
        'hostUid': fresh.hostUid,
        'reactions': trimmed.map((r) => r.toJson()).toList(growable: false),
      });
      if (ok) {
        _ingestReactions(trimmed);
        notifyListeners();
      }
      return ok;
    }, fallback: false);
  }

  Future<bool> sendMessage(String rawText) async {
    final text = rawText.trim();
    if (_room == null || myUid == null || text.isEmpty) return false;
    return _serializeQueueMutation<bool>(() async {
      final current = _room;
      final uid = myUid;
      if (current == null || uid == null) return false;
      final fresh = await _fetchLatestState(current.code) ?? current;
      final nowMs = _clock().millisecondsSinceEpoch;
      final message = ListeningRoomMessage(
        id: '${nowMs}_${_random.nextInt(99999)}',
        senderUid: uid,
        senderName: myDisplayName,
        text: text.length > 240 ? text.substring(0, 240) : text,
        createdAtMs: nowMs,
      );
      final nextMessages = <ListeningRoomMessage>[...fresh.messages, message];
      final trimmed = nextMessages.length > _maxMessages
          ? nextMessages.sublist(nextMessages.length - _maxMessages)
          : nextMessages;
      final ok = await _setDocument(_docPath(fresh.code), <String, dynamic>{
        'code': fresh.code,
        'hostUid': fresh.hostUid,
        'messages': trimmed.map((m) => m.toJson()).toList(growable: false),
      });
      if (ok) {
        await pollNow();
      }
      return ok;
    }, fallback: false);
  }

  Future<void> leaveRoom() async {
    final current = _room;
    final uid = myUid;
    final wasHost = isHost;
    _stopPolling();
    _room = null;
    _joinedAsGuestLocally = false;
    _recentBurstReactions.clear();
    _seenReactionIds.clear();
    notifyListeners();
    if (current == null || uid == null) return;
    try {
      if (wasHost) {
        await _deleteDocument(_docPath(current.code));
      } else if (current.hostUid != uid) {
        final fresh = await _fetchLatestState(current.code);
        if (fresh != null) {
          final remaining = fresh.members
              .where((m) => m.uid != uid)
              .toList(growable: false);
          await _setDocument(_docPath(current.code), <String, dynamic>{
            'code': fresh.code,
            'hostUid': fresh.hostUid,
            'members': remaining.map((m) => m.toJson()).toList(growable: false),
          });
        }
      }
    } catch (_) {}
  }

  Future<void> pollNow() async {
    final current = _room;
    if (current == null || _pollInFlight) return;
    _pollInFlight = true;
    try {
      final fetched = await _fetchLatestState(current.code);
      if (fetched == null) {
        // Tolerate brief transient network blips before assuming the host
        // closed the room.
        _consecutiveMissingPolls++;
        if (_consecutiveMissingPolls < _maxMissingPollsBeforeClose) {
          return;
        }
        _stopPolling();
        _room = null;
        _joinedAsGuestLocally = false;
        _consecutiveMissingPolls = 0;
        _lastError = 'El anfitrión cerró la sala.';
        notifyListeners();
        return;
      }
      _consecutiveMissingPolls = 0;
      final now = _clock();
      final uid = myUid;
      if (uid != null && fetched.hostUid != uid && fetched.isHostStaleAt(now)) {
        _stopPolling();
        _room = null;
        _joinedAsGuestLocally = false;
        _lastError = 'La sala finalizó por inactividad del anfitrión.';
        notifyListeners();
        return;
      }
      _room = fetched;
      _ingestReactions(fetched.reactions);
      _refreshAdaptivePollInterval(now);

      final nowMs = now.millisecondsSinceEpoch;
      if (uid != null &&
          !(_joinedAsGuestLocally && fetched.hostUid == uid) &&
          nowMs - _lastHeartbeatMs >= 30000) {
        _lastHeartbeatMs = nowMs;
        final updatedMembers = _upsertMember(
          fetched.members,
          ListeningRoomMember(
            uid: uid,
            displayName: myDisplayName,
            lastSeenMs: nowMs,
            isHost: fetched.hostUid == uid,
          ),
          nowMs: nowMs,
        );
        unawaited(
          _setDocument(_docPath(fetched.code), <String, dynamic>{
            'code': fetched.code,
            'hostUid': fetched.hostUid,
            'members': updatedMembers
                .map((m) => m.toJson())
                .toList(growable: false),
          }),
        );
      }
      notifyListeners();
    } catch (error) {
      debugPrint('ListeningRoom poll error: $error');
    } finally {
      _pollInFlight = false;
    }
  }

  Future<ListeningRoomState?> _fetchLatestState(String code) async {
    final doc = await _getDocument(_docPath(code));
    return ListeningRoomState.fromFirestoreJson(doc);
  }

  void _ingestReactions(List<ListeningRoomReaction> incoming) {
    final nowMs = _clock().millisecondsSinceEpoch;
    _recentBurstReactions.removeWhere((r) => nowMs - r.createdAtMs > 8000);
    for (final reaction in incoming) {
      if (_seenReactionIds.add(reaction.id) &&
          nowMs - reaction.createdAtMs <= 12000) {
        _recentBurstReactions.add(reaction);
      }
    }
    if (_recentBurstReactions.length > 6) {
      _recentBurstReactions.removeRange(0, _recentBurstReactions.length - 6);
    }
  }

  List<ListeningRoomMember> _upsertMember(
    List<ListeningRoomMember> members,
    ListeningRoomMember self, {
    required int nowMs,
  }) {
    final cutoff = nowMs - 120000;
    final result = <ListeningRoomMember>[
      for (final m in members)
        if (m.uid != self.uid && (m.isHost || m.lastSeenMs >= cutoff)) m,
      self,
    ];
    return List<ListeningRoomMember>.unmodifiable(result);
  }

  Future<void> _ensureFreshSessionBestEffort() async {
    if (_currentUidProvider != null) return;
    try {
      await InutilAuthService.instance.ensureFreshSession();
    } catch (_) {}
  }

  void _startPolling() {
    _stopPolling();
    _activePollInterval = recommendedPollIntervalFor(
      _room,
      isGuest: isGuest,
      now: _clock(),
    );
    _pollTimer = Timer.periodic(
      _activePollInterval,
      (_) => unawaited(pollNow()),
    );
  }

  void _refreshAdaptivePollInterval(DateTime now) {
    if (_pollTimer == null) return;
    final desired = recommendedPollIntervalFor(
      _room,
      isGuest: isGuest,
      now: now,
    );
    if (desired == _activePollInterval) return;
    _activePollInterval = desired;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      _activePollInterval,
      (_) => unawaited(pollNow()),
    );
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _activePollInterval = _steadyPollInterval;
  }

  @override
  void dispose() {
    _stopPolling();
    super.dispose();
  }
}

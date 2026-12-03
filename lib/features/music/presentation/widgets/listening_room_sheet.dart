import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/firebase/listening_room_service.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/theme/app_ui.dart';
import '../../../../services/player/player_service.dart';
import '../../../../services/sharing/inutil_track_link.dart';
import '../providers/listening_room_providers.dart';
import '../providers/music_providers.dart';
import 'live_floating_reactions_overlay.dart';
import 'source_image.dart';

/// Interactive modal for Listening Rooms (create, join by code/QR, share invite,
/// live synchronized playback, collaborative upvoted queue, reactions & chat).
class ListeningRoomSheet extends ConsumerStatefulWidget {
  const ListeningRoomSheet({
    this.initialRoomCode,
    this.autoJoin = false,
    super.key,
  });

  final String? initialRoomCode;
  final bool autoJoin;

  static Future<void> show(
    BuildContext context, {
    String? initialRoomCode,
    bool autoJoin = false,
  }) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ListeningRoomSheet(
          initialRoomCode: initialRoomCode,
          autoJoin: autoJoin,
        ),
      ),
    );
  }

  @override
  ConsumerState<ListeningRoomSheet> createState() => _ListeningRoomSheetState();
}

class _ListeningRoomSheetState extends ConsumerState<ListeningRoomSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _roomNameController = TextEditingController();
  final _joinCodeController = TextEditingController();
  final _chatController = TextEditingController();
  final _chatFocusNode = FocusNode();
  final _chatScrollController = ScrollController();
  final _queueSearchController = TextEditingController();
  final _reactionsController = LiveFloatingReactionsController();
  bool _allowGuestQueue = true;
  bool _searchingQueue = false;
  bool _sendingMessage = false;
  int _activeTabIndex = 0;
  int _lastSeenMessageCount = 0;
  int _searchSeq = 0;
  final Set<String> _addingQueueTrackIds = <String>{};
  List<ListeningRoomTrack> _searchResults = const <ListeningRoomTrack>[];

  static const _quickEmojis = <String>[
    '🔥',
    '❤️',
    '🎵',
    '👏',
    '🤯',
    '🚀',
    '✨',
    '😭',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!mounted) return;
      if (_tabController.index != _activeTabIndex) {
        setState(() => _activeTabIndex = _tabController.index);
        if (_activeTabIndex == 1) {
          _scrollChatToBottom();
        }
      }
    });
    if (widget.initialRoomCode != null &&
        widget.initialRoomCode!.trim().isNotEmpty) {
      _joinCodeController.text = widget.initialRoomCode!.trim();
      if (widget.autoJoin) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final service = ref.read(listeningRoomServiceProvider);
          if (!service.isInRoom && !service.isBusy) {
            unawaited(_joinRoom(widget.initialRoomCode));
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _roomNameController.dispose();
    _joinCodeController.dispose();
    _chatController.dispose();
    _chatFocusNode.dispose();
    _chatScrollController.dispose();
    _queueSearchController.dispose();
    super.dispose();
  }

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_chatScrollController.hasClients) return;
      _chatScrollController.animateTo(
        _chatScrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _sendChatMessage(
    ListeningRoomService service, [
    String? overrideText,
  ]) async {
    final text = (overrideText ?? _chatController.text).trim();
    if (text.isEmpty || _sendingMessage) return;
    // Drop keyboard immediately for snappy chat UX
    _chatFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    if (overrideText == null) {
      _chatController.clear();
    }
    setState(() => _sendingMessage = true);
    try {
      final ok = await service.sendMessage(text);
      if (ok) {
        _scrollChatToBottom();
      } else if (mounted && overrideText == null) {
        _chatController.text = text;
      }
    } finally {
      if (mounted) setState(() => _sendingMessage = false);
    }
  }

  ListeningRoomTrack? _currentPlayerTrack() {
    final snap = ref.read(playerControllerProvider).asData?.value;
    final rawId = snap?.trackId?.trim() ?? '';
    if (snap == null || rawId.isEmpty) return null;
    const codec = InutilTrackLinkCodec();
    final canonicalId =
        codec.extractVideoId(snap.sourceUrl ?? '') ??
        codec.extractVideoId(rawId) ??
        rawId;
    return ListeningRoomTrack(
      trackId: canonicalId,
      title: (snap.title ?? '').trim().isNotEmpty ? snap.title!.trim() : 'Canción',
      artist: (snap.artist ?? '').trim().isNotEmpty
          ? snap.artist!.trim()
          : 'Inutix Music',
      album: snap.album,
      thumbnailUrl: snap.thumbnailUrl,
      durationMs: snap.duration?.inMilliseconds ?? 0,
      url: snap.sourceUrl?.trim().isNotEmpty == true
          ? snap.sourceUrl!.trim()
          : 'https://music.youtube.com/watch?v=$canonicalId',
    );
  }

  Future<void> _createRoom() async {
    final service = ref.read(listeningRoomServiceProvider);
    final snap = ref.read(playerControllerProvider).asData?.value;
    final ok = await service.createRoom(
      name: _roomNameController.text,
      allowGuestQueue: _allowGuestQueue,
      initialTrack: _currentPlayerTrack(),
      positionMs: snap?.position.inMilliseconds ?? 0,
      isPlaying: snap?.status == PlayerStatus.playing,
    );
    if (!ok && mounted && service.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(service.lastError!)),
      );
    }
  }

  Future<void> _joinRoom([String? overrideCode]) async {
    final service = ref.read(listeningRoomServiceProvider);
    final input = overrideCode ?? _joinCodeController.text;
    final ok = await service.joinRoom(input);
    if (!ok && mounted && service.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(service.lastError!)),
      );
    }
  }

  Future<void> _scanQrAndJoin() async {
    final scanned = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        var popped = false;
        return Dialog(
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: SizedBox(
            height: 360,
            child: Stack(
              children: [
                MobileScanner(
                  onDetect: (capture) {
                    if (popped) return;
                    for (final barcode in capture.barcodes) {
                      final raw = barcode.rawValue?.trim();
                      if (raw != null && raw.isNotEmpty) {
                        popped = true;
                        Navigator.of(dialogContext).pop(raw);
                        break;
                      }
                    }
                  },
                ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: Material(
                    color: Colors.black54,
                    shape: const CircleBorder(),
                    child: IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () => Navigator.of(dialogContext).pop(),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 14,
                  left: 16,
                  right: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'Apunta al código QR de una sala de Inutix Music',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (scanned != null && scanned.isNotEmpty) {
      _joinCodeController.text =
          ListeningRoomService.parseRoomCode(scanned) ?? scanned;
      await _joinRoom(scanned);
    }
  }

  Future<void> _searchSongsForQueue(String query) async {
    final trimmed = query.trim();
    final seq = ++_searchSeq;
    if (trimmed.isEmpty) {
      setState(() {
        _searchingQueue = false;
        _searchResults = const <ListeningRoomTrack>[];
      });
      return;
    }
    setState(() => _searchingQueue = true);
    try {
      final results = await ref
          .read(youtubeMusicSearchProvider)
          .searchSongs(trimmed, limit: 8);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searchResults = results
            .map(
              (song) => ListeningRoomTrack(
                trackId: song.videoId,
                title: song.title,
                artist: song.artists.join(', '),
                album: song.album,
                thumbnailUrl: song.thumbnailUrl,
                durationMs: song.duration?.inMilliseconds ?? 0,
                url: 'https://music.youtube.com/watch?v=${song.videoId}',
              ),
            )
            .toList(growable: false);
      });
    } catch (_) {
      if (!mounted || seq != _searchSeq) return;
      final spanish = ref.read(appStringsProvider).language != 'en';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
            content: Text(
              spanish
                  ? 'No se pudo buscar canciones. Intenta de nuevo.'
                  : 'Could not search songs. Please try again.',
            ),
          ),
        );
    } finally {
      if (mounted && seq == _searchSeq) {
        setState(() => _searchingQueue = false);
      }
    }
  }

  Future<void> _addSearchResultToRoomQueue(
    ListeningRoomService service,
    ListeningRoomTrack track,
    bool spanish,
  ) async {
    if (_addingQueueTrackIds.contains(track.trackId)) return;
    HapticFeedback.lightImpact();
    setState(() => _addingQueueTrackIds.add(track.trackId));
    try {
      final ok = await service.addToQueue(track);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
            content: Text(
              ok
                  ? (spanish
                        ? '«${track.title}» añadida a la cola de la sala'
                        : '«${track.title}» added to room queue')
                  : (spanish
                        ? 'No se pudo añadir «${track.title}» a la sala'
                        : 'Could not add «${track.title}» to room queue'),
            ),
          ),
        );
      if (ok) {
        setState(() {
          _searchResults = const [];
          _queueSearchController.clear();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _addingQueueTrackIds.remove(track.trackId));
      }
    }
  }

  void _showQrDialog(ListeningRoomState room, bool spanish) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          title: Text(room.name, textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: QrImageView(
                  data: room.webShareUrl,
                  size: 210,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              SelectableText(
                room.code,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                spanish
                    ? 'Tus amigos pueden escanear este QR o escribir el código en Listening Rooms.'
                    : 'Friends can scan this QR or type the code in Listening Rooms.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(spanish ? 'Cerrar' : 'Close'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Ensure player<->room bridge is active whenever ListeningRoomSheet is opened.
    ref.watch(listeningRoomPlayerBridgeProvider);
    final service = ref.watch(listeningRoomServiceProvider);
    final room = ref.watch(listeningRoomStateProvider).asData?.value ?? service.room;
    final spanish = ref.watch(appStringsProvider).language != 'en';
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final visual = appVisualThemeFor(context);
    final bgColor = isDark ? visual.surfaceDark : colors.surface;

    return Scaffold(
      backgroundColor: bgColor,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: bgColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        toolbarHeight: 68,
        leading: IconButton(
          tooltip: spanish ? 'Cerrar' : 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded, size: 26),
        ),
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              room?.name ?? (spanish ? 'Salas en vivo' : 'Listening Rooms'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              room == null
                  ? (spanish
                        ? 'Escucha música sincronizada con amigos'
                        : 'Listen in sync with friends')
                  : (spanish
                        ? 'Código ${room.code} · ${room.activeMembersAt(DateTime.now()).length} en sala'
                        : 'Code ${room.code} · ${room.activeMembersAt(DateTime.now()).length} listening'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ],
        ),
        actions: [
          if (room != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: colors.error,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () async {
                  await service.leaveRoom();
                },
                icon: const Icon(Icons.exit_to_app_rounded, size: 20),
                label: Text(
                  service.isHost
                      ? (spanish ? 'Cerrar' : 'End')
                      : (spanish ? 'Salir' : 'Leave'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(
            height: 1,
            color: colors.outlineVariant.withValues(alpha: 0.28),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: room == null
            ? _buildLobby(
                context,
                service: service,
                spanish: spanish,
              )
            : _buildActiveRoom(
                context,
                room: room,
                service: service,
                spanish: spanish,
              ),
      ),
    );
  }

  Widget _buildErrorBanner(
    BuildContext context,
    String errorText,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.errorContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.error.withValues(alpha: 0.65)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: colors.error, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              errorText,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLobby(
    BuildContext context, {
    required ListeningRoomService service,
    required bool spanish,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cardRadius = appCardRadiusFor(context);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(
        color: colors.outlineVariant.withValues(alpha: 0.55),
        width: 1.2,
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 36),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (service.lastError != null && service.lastError!.trim().isNotEmpty)
          _buildErrorBanner(context, service.lastError!),

        // Join Room card FIRST for instant access when invited
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(cardRadius),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.42),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.login_rounded, color: colors.primary, size: 24),
                  const SizedBox(width: 10),
                  Text(
                    spanish ? 'Unirse a una sala' : 'Join a room',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                spanish
                    ? 'Escribe el código de 6 letras o pega la invitación completa de WhatsApp.'
                    : 'Enter the 6-letter code or paste the full invite message.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('listening-room-code-field'),
                controller: _joinCodeController,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => _joinRoom(),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: 2.2,
                ),
                decoration: InputDecoration(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  labelText: spanish
                      ? 'Código de sala o enlace'
                      : 'Room code or invite link',
                  hintText: '3F6B45',
                  filled: true,
                  fillColor: colors.surface,
                  border: fieldBorder,
                  enabledBorder: fieldBorder,
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colors.primary, width: 1.6),
                  ),
                  suffixIcon: TextButton(
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      final pasted = data?.text?.trim() ?? '';
                      if (pasted.isEmpty || !mounted) return;
                      final parsed =
                          ListeningRoomService.parseRoomCode(pasted) ?? pasted;
                      setState(() => _joinCodeController.text = parsed);
                    },
                    child: Text(spanish ? 'Pegar' : 'Paste'),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        key: const ValueKey('listening-room-join-btn'),
                        onPressed: service.isBusy ? null : () => _joinRoom(),
                        icon: service.isBusy
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.2),
                              )
                            : const Icon(Icons.login_rounded, size: 22),
                        label: Text(
                          spanish ? 'Entrar a la sala' : 'Join room',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (AppPlatform.isMobile) ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 52,
                      child: OutlinedButton.icon(
                        onPressed: service.isBusy ? null : _scanQrAndJoin,
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
                        label: const Text(
                          'QR',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        // Create Room card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(cardRadius),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.42),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.podcasts_rounded, color: colors.primary, size: 24),
                  const SizedBox(width: 10),
                  Text(
                    spanish ? 'Crear una sala' : 'Create a room',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                spanish
                    ? 'Tú eres el anfitrión: lo que reproduzcas sonará sincronizado en el teléfono de tus amigos.'
                    : 'You host playback: whatever you play syncs live on your friends’ devices.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('listening-room-name-field'),
                controller: _roomNameController,
                decoration: InputDecoration(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  labelText: spanish ? 'Nombre de la sala (opcional)' : 'Room name (optional)',
                  hintText: spanish
                      ? 'Ej. Noche de clásicos, Viaje en carretera...'
                      : 'E.g. Late night classics, Road trip...',
                  filled: true,
                  fillColor: colors.surface,
                  border: fieldBorder,
                  enabledBorder: fieldBorder,
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colors.primary, width: 1.6),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  spanish ? 'Cola colaborativa' : 'Collaborative queue',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  spanish
                      ? 'Permite que los invitados agreguen y voten canciones.'
                      : 'Allow guests to add and upvote songs.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                value: _allowGuestQueue,
                onChanged: (value) => setState(() => _allowGuestQueue = value),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('listening-room-create-btn'),
                  onPressed: service.isBusy ? null : _createRoom,
                  icon: service.isBusy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        )
                      : const Icon(Icons.podcasts_rounded, size: 22),
                  label: Text(
                    spanish ? 'Crear sala en vivo' : 'Start live room',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActiveRoom(
    BuildContext context, {
    required ListeningRoomState room,
    required ListeningRoomService service,
    required bool spanish,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final members = room.activeMembersAt(DateTime.now());
    final sortedQueue = room.sortedQueue;
    final myUid = service.myUid ?? '';
    final burstReactions = service.recentBurstReactions;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 80;
    final compactHeader = _activeTabIndex == 1 || keyboardOpen;
    if (room.messages.length != _lastSeenMessageCount) {
      _lastSeenMessageCount = room.messages.length;
      if (_activeTabIndex == 1) {
        _scrollChatToBottom();
      }
    }

    return LiveFloatingReactionsOverlay(
      controller: _reactionsController,
      bottomOffset: 76,
      maxTravelHeight: 480,
      autoListenRoom: true,
      child: Column(
        children: [
          if (compactHeader && room.currentTrack != null)
            // Compact 1-line live bar on Chat tab / keyboard open so Chat stays huge
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              decoration: BoxDecoration(
                color: theme.brightness == Brightness.dark
                    ? appVisualThemeFor(context).surfaceElevatedDark
                    : colors.surfaceContainerLow,
                border: Border(
                  bottom: BorderSide(
                    color: colors.outlineVariant.withValues(alpha: 0.22),
                  ),
                ),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 38,
                      height: 38,
                      child: SourceImage(
                        source: room.currentTrack!.thumbnailUrl,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        fallback: ColoredBox(
                          color: colors.surfaceContainerHighest,
                          child: const Icon(Icons.music_note_rounded, size: 18),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          room.currentTrack!.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${room.currentTrack!.artist} · DJ ${room.hostName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _LiveEqualizerBars(
                    isPlaying: room.isPlaying,
                    color: colors.primary,
                  ),
                ],
              ),
            ),
          if (!compactHeader) ...[
          // VIP Invite Pass bar (1-tap code copy + share + QR)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Container(
              key: const ValueKey('listening-room-invite-pass'),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: theme.brightness == Brightness.dark
                    ? appVisualThemeFor(context).surfaceElevatedDark
                    : colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: colors.outlineVariant.withValues(alpha: 0.36),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        Clipboard.setData(ClipboardData(text: room.code));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              spanish
                                  ? 'Código ${room.code} copiado'
                                  : 'Code ${room.code} copied',
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.copy_rounded,
                                size: 16,
                                color: colors.primary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    spanish ? 'CÓDIGO DE SALA' : 'ROOM CODE',
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.7,
                                    ),
                                  ),
                                  Text(
                                    room.code,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 2.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      SharePlus.instance.share(
                        ShareParams(
                          text: spanish
                              ? 'Únete a mi sala «${room.name}» en Inutix Music 🎧\nEntra directo aquí: ${room.webShareUrl}\nCódigo: ${room.code}'
                              : 'Join my Listening Room «${room.name}» on Inutix Music 🎧\nJoin here: ${room.webShareUrl}\nCode: ${room.code}',
                        ),
                      );
                    },
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.share_rounded, size: 16),
                    label: Text(
                      spanish ? 'Invitar' : 'Share',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: 'QR',
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      _showQrDialog(room, spanish);
                    },
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.qr_code_rounded, size: 19),
                  ),
                ],
              ),
            ),
          ),

          // Atmospheric Hero card: Now Playing with Live Sync badge & DJ
          if (room.currentTrack != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: theme.brightness == Brightness.dark
                      ? appVisualThemeFor(context).surfaceElevatedDark
                      : colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.40),
                    width: 1.1,
                  ),
                  boxShadow: theme.brightness == Brightness.dark
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.30),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ]
                      : null,
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: theme.brightness == Brightness.dark
                              ? 0.20
                              : 0.10,
                          child: SourceImage(
                            source: room.currentTrack!.thumbnailUrl,
                            fit: BoxFit.cover,
                            cacheWidth: 200,
                            fallback: const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                (theme.brightness == Brightness.dark
                                        ? appVisualThemeFor(
                                            context,
                                          ).surfaceElevatedDark
                                        : colors.surfaceContainerLow)
                                    .withValues(alpha: 0.76),
                                (theme.brightness == Brightness.dark
                                        ? appVisualThemeFor(
                                            context,
                                          ).surfaceDark
                                        : colors.surfaceContainerLow)
                                    .withValues(alpha: 0.92),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(13),
                      child: Row(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: SizedBox(
                                width: 56,
                                height: 56,
                                child: SourceImage(
                                  source: room.currentTrack!.thumbnailUrl,
                                  fit: BoxFit.cover,
                                  cacheWidth: 192,
                                  fallback: ColoredBox(
                                    color: colors.surfaceContainerHighest,
                                    child: const Icon(Icons.music_note_rounded),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      key: const ValueKey(
                                        'listening-room-sync-badge',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.primary.withValues(
                                          alpha: 0.18,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: colors.primary.withValues(
                                            alpha: 0.35,
                                          ),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            width: 5.5,
                                            height: 5.5,
                                            decoration: BoxDecoration(
                                              color: colors.primary,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            spanish
                                                ? 'EN VIVO · SYNC'
                                                : 'LIVE · SYNC',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w900,
                                              color: colors.primary,
                                              letterSpacing: 0.6,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        'DJ ${room.hostName}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  room.currentTrack!.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                Text(
                                  room.currentTrack!.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          _LiveEqualizerBars(
                            isPlaying: room.isPlaying,
                            color: colors.primary,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Presence-ring members strip + live reaction bursts
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final member in members)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(4, 4, 11, 4),
                      decoration: BoxDecoration(
                        color: member.isHost
                            ? colors.primary.withValues(alpha: 0.14)
                            : colors.surfaceContainerHighest.withValues(
                                alpha: 0.50,
                              ),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: member.isHost
                              ? colors.primary.withValues(alpha: 0.45)
                              : colors.outlineVariant.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: member.isHost
                                  ? colors.primary
                                  : colors.primary.withValues(alpha: 0.20),
                              border: Border.all(
                                color: member.isHost
                                    ? colors.primary
                                    : colors.primary.withValues(alpha: 0.55),
                                width: 1.4,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: member.isHost
                                ? Icon(
                                    Icons.headphones_rounded,
                                    size: 13,
                                    color: colors.onPrimary,
                                  )
                                : Text(
                                    member.displayName.trim().isNotEmpty
                                        ? member.displayName
                                              .trim()[0]
                                              .toUpperCase()
                                        : '?',
                                    style: TextStyle(
                                      color: colors.primary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            member.displayName,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: member.isHost
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                for (final burst in burstReactions)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: colors.primary.withValues(alpha: 0.30),
                        ),
                      ),
                      child: Text(
                        '${burst.emoji} ${burst.senderName}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // Quick emoji reactions bar (TikTok / Stories style with physics bursts)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final emoji in _quickEmojis)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _ReactionBurstButton(
                        emoji: emoji,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          _reactionsController.spawnBurst(
                            emoji,
                            senderName: 'Tú',
                            count: 6,
                          );
                          unawaited(service.sendReaction(emoji));
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          ],

        TabBar(
          controller: _tabController,
          tabs: [
            Tab(
              text: spanish
                  ? 'Cola (${sortedQueue.length})'
                  : 'Queue (${sortedQueue.length})',
            ),
            Tab(
              text: spanish
                  ? 'Chat (${room.messages.length})'
                  : 'Chat (${room.messages.length})',
            ),
          ],
        ),

        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              // Tab 1: Collaborative Queue
              Column(
                children: [
                  if (service.isHost || room.allowGuestQueue)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _queueSearchController,
                              onSubmitted: _searchSongsForQueue,
                              decoration: InputDecoration(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 14,
                                ),
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  size: 22,
                                ),
                                hintText: spanish
                                    ? 'Buscar canción para la cola...'
                                    : 'Search song for queue...',
                                filled: true,
                                fillColor: colors.surfaceContainerLow,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(
                                    color: colors.outlineVariant.withValues(alpha: 0.45),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(
                                    color: colors.outlineVariant.withValues(alpha: 0.45),
                                  ),
                                ),
                                suffixIcon: _searchingQueue
                                    ? const Padding(
                                        padding: EdgeInsets.all(10),
                                        child: SizedBox.square(
                                          dimension: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                      )
                                    : IconButton(
                                        icon: const Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 18,
                                        ),
                                        onPressed: () => _searchSongsForQueue(
                                          _queueSearchController.text,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          if (service.isHost && sortedQueue.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: () async {
                                final next = await service.popNextQueuedTrack();
                                if (next != null) {
                                  await ref
                                      .read(playerControllerProvider.notifier)
                                      .playInsertedNextRemote(
                                        next.track.toTrackInfo(),
                                      );
                                }
                              },
                              child: Text(
                                spanish ? 'Siguiente' : 'Play next',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (_searchResults.isNotEmpty)
                    SizedBox(
                      height: 220,
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: _searchResults.length,
                        itemBuilder: (context, index) {
                          final track = _searchResults[index];
                          final adding = _addingQueueTrackIds.contains(
                            track.trackId,
                          );
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(vertical: 4),
                            onTap: adding
                                ? null
                                : () => unawaited(
                                    _addSearchResultToRoomQueue(
                                      service,
                                      track,
                                      spanish,
                                    ),
                                  ),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 48,
                                height: 48,
                                child: SourceImage(
                                  source: track.thumbnailUrl,
                                  fit: BoxFit.cover,
                                  cacheWidth: 160,
                                  fallback: const Icon(Icons.music_note_rounded),
                                ),
                              ),
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              icon: adding
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.add_circle_outline_rounded),
                              onPressed: adding
                                  ? null
                                  : () => unawaited(
                                      _addSearchResultToRoomQueue(
                                        service,
                                        track,
                                        spanish,
                                      ),
                                    ),
                            ),
                          );
                        },
                      ),
                    ),
                  Expanded(
                    child: sortedQueue.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Text(
                                spanish
                                    ? 'La cola colaborativa está vacía.\nBusca una canción arriba o minimiza con ← para añadir canciones desde Buscar o tus playlists (deslizando o en ⋮).'
                                    : 'Collaborative queue is empty.\nSearch above or minimize with ← to add songs from Search or your playlists (swipe or ⋮).',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                            itemCount: sortedQueue.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 6),
                            itemBuilder: (context, index) {
                              final item = sortedQueue[index];
                              final voted = item.hasVoted(myUid);
                              final isTop1 = index == 0;
                              return Container(
                                decoration: BoxDecoration(
                                  color: colors.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(14),
                                  border: isTop1
                                      ? Border.all(
                                          color: const Color(0xFFFFD700)
                                              .withValues(alpha: 0.45),
                                          width: 1.2,
                                        )
                                      : null,
                                ),
                                child: ListTile(
                                  dense: true,
                                  leading: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _buildRankBadge(index + 1),
                                      const SizedBox(width: 8),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: SizedBox(
                                          width: 42,
                                          height: 42,
                                          child: SourceImage(
                                            source: item.track.thumbnailUrl,
                                            fit: BoxFit.cover,
                                            cacheWidth: 160,
                                            fallback: const Icon(
                                              Icons.music_note_rounded,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  title: Text(
                                    item.track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${item.track.artist} · +${item.addedByName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: ActionChip(
                                    avatar: Icon(
                                      voted
                                          ? Icons.thumb_up_rounded
                                          : Icons.thumb_up_outlined,
                                      size: 15,
                                      color: voted ? colors.primary : null,
                                    ),
                                    label: Text('${item.votes}'),
                                    onPressed: () =>
                                        unawaited(service.toggleVote(item.id)),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),

              // Tab 2: Spacious Live Chat
              Column(
                children: [
                  Expanded(
                    child: room.messages.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 20,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 58,
                                    height: 58,
                                    decoration: BoxDecoration(
                                      color: colors.primary.withValues(alpha: 0.14),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.chat_bubble_outline_rounded,
                                      size: 28,
                                      color: colors.primary,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    spanish
                                        ? 'Chat de la sala'
                                        : 'Room chat',
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    spanish
                                        ? 'Saluda a todos, comenta la canción actual o pide la siguiente.'
                                        : 'Say hi, react to the current track, or request the next song.',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      for (final starter in (spanish
                                          ? const [
                                              '¡Hola a todos! 👋',
                                              '¡Temazo! 🔥',
                                              '¿Qué sigue? 🎵',
                                            ]
                                          : const [
                                              'Hey everyone! 👋',
                                              'Banger! 🔥',
                                              'What’s next? 🎵',
                                            ]))
                                        ActionChip(
                                          label: Text(
                                            starter,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          onPressed: () => unawaited(
                                            _sendChatMessage(service, starter),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          )
                        : GestureDetector(
                            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                            behavior: HitTestBehavior.translucent,
                            child: ListView.builder(
                              controller: _chatScrollController,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                              itemCount: room.messages.length,
                              itemBuilder: (context, index) {
                                final msg = room.messages[index];
                                final mine = msg.senderUid == myUid;
                                final isDj = msg.senderUid == room.hostUid;
                                final prevSameSender =
                                    index > 0 &&
                                    room.messages[index - 1].senderUid ==
                                        msg.senderUid;
                                final ts = DateTime.fromMillisecondsSinceEpoch(
                                  msg.createdAtMs,
                                ).toLocal();
                                final timeLabel =
                                    '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}';
                                final initial = msg.senderName.trim().isNotEmpty
                                    ? msg.senderName.trim().substring(0, 1).toUpperCase()
                                    : '?';
                                final maxBubbleWidth =
                                    MediaQuery.sizeOf(context).width * 0.78;

                                return Padding(
                                  padding: EdgeInsets.only(
                                    top: prevSameSender ? 3 : 10,
                                    bottom: 2,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: mine
                                        ? MainAxisAlignment.end
                                        : MainAxisAlignment.start,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      if (!mine) ...[
                                        if (!prevSameSender)
                                          CircleAvatar(
                                            radius: 15,
                                            backgroundColor: isDj
                                                ? const Color(0xFFFFD700)
                                                    .withValues(alpha: 0.22)
                                                : colors.primary
                                                    .withValues(alpha: 0.16),
                                            child: Text(
                                              initial,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: isDj
                                                    ? const Color(0xFFFFD700)
                                                    : colors.primary,
                                              ),
                                            ),
                                          )
                                        else
                                          const SizedBox(width: 30),
                                        const SizedBox(width: 8),
                                      ],
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth: maxBubbleWidth,
                                          minWidth: 72,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.fromLTRB(
                                            14,
                                            10,
                                            14,
                                            8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: mine
                                                ? colors.primary
                                                    .withValues(alpha: 0.20)
                                                : (theme.brightness ==
                                                          Brightness.dark
                                                      ? appVisualThemeFor(context)
                                                          .surfaceElevatedDark
                                                      : colors
                                                          .surfaceContainerLow),
                                            borderRadius: BorderRadius.only(
                                              topLeft: const Radius.circular(18),
                                              topRight: const Radius.circular(18),
                                              bottomLeft: Radius.circular(
                                                mine ? 18 : 5,
                                              ),
                                              bottomRight: Radius.circular(
                                                mine ? 5 : 18,
                                              ),
                                            ),
                                            border: Border.all(
                                              color: isDj
                                                  ? const Color(0xFFFFD700)
                                                      .withValues(alpha: 0.40)
                                                  : (mine
                                                        ? colors.primary
                                                            .withValues(alpha: 0.30)
                                                        : colors.outlineVariant
                                                            .withValues(
                                                              alpha: 0.28,
                                                            )),
                                              width: 1,
                                            ),
                                          ),
                                          child: IntrinsicWidth(
                                            child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (!prevSameSender && !mine)
                                                Padding(
                                                  padding: const EdgeInsets.only(
                                                    bottom: 4,
                                                  ),
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      if (isDj)
                                                        Container(
                                                          margin:
                                                              const EdgeInsets.only(
                                                                right: 6,
                                                              ),
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 6,
                                                                vertical: 1.5,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: const Color(
                                                              0xFFFFD700,
                                                            ).withValues(alpha: 0.20),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  5,
                                                                ),
                                                          ),
                                                          child: const Text(
                                                            'DJ',
                                                            style: TextStyle(
                                                              fontSize: 9.5,
                                                              fontWeight:
                                                                  FontWeight.w900,
                                                              color: Color(
                                                                0xFFFFD700,
                                                              ),
                                                              letterSpacing: 0.6,
                                                            ),
                                                          ),
                                                        ),
                                                      Flexible(
                                                        child: Text(
                                                          msg.senderName,
                                                          maxLines: 1,
                                                          overflow:
                                                              TextOverflow.ellipsis,
                                                          style: theme
                                                              .textTheme
                                                              .labelMedium
                                                              ?.copyWith(
                                                                fontWeight:
                                                                    FontWeight.w800,
                                                                color: isDj
                                                                    ? const Color(
                                                                        0xFFFFD700,
                                                                      )
                                                                    : colors.primary,
                                                              ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              Text(
                                                msg.text,
                                                style: theme.textTheme.bodyLarge
                                                    ?.copyWith(
                                                      fontSize: 15,
                                                      height: 1.32,
                                                    ),
                                              ),
                                              const SizedBox(height: 4),
                                              Align(
                                                alignment: Alignment.bottomRight,
                                                child: Text(
                                                  timeLabel,
                                                  style: theme.textTheme.labelSmall
                                                      ?.copyWith(
                                                        fontSize: 10.5,
                                                        color: colors
                                                            .onSurfaceVariant
                                                            .withValues(
                                                              alpha: 0.72,
                                                            ),
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                  if (!keyboardOpen)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final emoji in _quickEmojis)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _ReactionBurstButton(
                                  emoji: emoji,
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    _reactionsController.spawnBurst(
                                      emoji,
                                      senderName: 'Tú',
                                      count: 6,
                                    );
                                    unawaited(service.sendReaction(emoji));
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                    decoration: BoxDecoration(
                      color: theme.brightness == Brightness.dark
                          ? appVisualThemeFor(context).surfaceDark
                          : colors.surface,
                      border: Border(
                        top: BorderSide(
                          color: colors.outlineVariant.withValues(alpha: 0.25),
                        ),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _chatController,
                            focusNode: _chatFocusNode,
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.send,
                            minLines: 1,
                            maxLines: 4,
                            onSubmitted: (_) => unawaited(_sendChatMessage(service)),
                            style: const TextStyle(fontSize: 15.5),
                            decoration: InputDecoration(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 13,
                              ),
                              hintText: spanish
                                  ? 'Escribe un mensaje...'
                                  : 'Write a message...',
                              filled: true,
                              fillColor: colors.surfaceContainerLow,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(26),
                                borderSide: BorderSide(
                                  color: colors.outlineVariant.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(26),
                                borderSide: BorderSide(
                                  color: colors.outlineVariant.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(26),
                                borderSide: BorderSide(
                                  color: colors.primary,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 48,
                          height: 48,
                          child: IconButton.filled(
                            tooltip: spanish ? 'Enviar' : 'Send',
                            onPressed: _sendingMessage
                                ? null
                                : () => unawaited(_sendChatMessage(service)),
                            icon: _sendingMessage
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.send_rounded, size: 21),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
    );
  }
}

Widget _buildRankBadge(int rank) {
  final Color bg;
  final Color fg;
  final String label;
  if (rank == 1) {
    bg = const Color(0xFFFFD700).withValues(alpha: 0.22);
    fg = const Color(0xFFFFD700);
    label = '👑 #1';
  } else if (rank == 2) {
    bg = const Color(0xFFC0C0C0).withValues(alpha: 0.20);
    fg = const Color(0xFFE0E0E0);
    label = '#2';
  } else if (rank == 3) {
    bg = const Color(0xFFCD7F32).withValues(alpha: 0.20);
    fg = const Color(0xFFE29B58);
    label = '#3';
  } else {
    bg = Colors.white.withValues(alpha: 0.06);
    fg = Colors.white70;
    label = '#$rank';
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: fg.withValues(alpha: 0.35), width: 1),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w900,
        color: fg,
        letterSpacing: 0.5,
      ),
    ),
  );
}

class _LiveEqualizerBars extends StatefulWidget {
  const _LiveEqualizerBars({
    this.isPlaying = true,
    this.color = Colors.white,
  });

  final bool isPlaying;
  final Color color;

  @override
  State<_LiveEqualizerBars> createState() => _LiveEqualizerBarsState();
}

class _LiveEqualizerBarsState extends State<_LiveEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _LiveEqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value * 2 * math.pi;
        final h1 = widget.isPlaying ? (0.35 + 0.65 * math.sin(t).abs()) : 0.25;
        final h2 = widget.isPlaying ? (0.25 + 0.75 * math.sin(t + 1.2).abs()) : 0.25;
        final h3 = widget.isPlaying ? (0.40 + 0.60 * math.sin(t + 2.4).abs()) : 0.25;
        final h4 = widget.isPlaying ? (0.30 + 0.70 * math.sin(t + 3.6).abs()) : 0.25;

        return SizedBox(
          width: 24,
          height: 20,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _buildBar(h1),
              _buildBar(h2),
              _buildBar(h3),
              _buildBar(h4),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBar(double heightFraction) {
    return Container(
      width: 3.5,
      height: 20 * heightFraction.clamp(0.2, 1.0),
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(2),
        boxShadow: widget.isPlaying
            ? [
                BoxShadow(
                  color: widget.color.withValues(alpha: 0.5),
                  blurRadius: 4,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
    );
  }
}

class _ReactionBurstButton extends StatefulWidget {
  const _ReactionBurstButton({
    required this.emoji,
    required this.onTap,
  });

  final String emoji;
  final VoidCallback onTap;

  @override
  State<_ReactionBurstButton> createState() => _ReactionBurstButtonState();
}

class _ReactionBurstButtonState extends State<_ReactionBurstButton> {
  double _scale = 1.0;

  void _onTapDown(TapDownDetails _) {
    setState(() => _scale = 0.82);
  }

  void _onTapUp(TapUpDetails _) {
    setState(() => _scale = 1.15);
    widget.onTap();
    Future.delayed(const Duration(milliseconds: 140), () {
      if (mounted) setState(() => _scale = 1.0);
    });
  }

  void _onTapCancel() {
    setState(() => _scale = 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GestureDetector(
      onTapDown: _onTapDown,
      onTapUp: _onTapUp,
      onTapCancel: _onTapCancel,
      behavior: HitTestBehavior.opaque,
      child: AnimatedScale(
        scale: _scale,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.25),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            widget.emoji,
            style: const TextStyle(fontSize: 20),
          ),
        ),
      ),
    );
  }
}

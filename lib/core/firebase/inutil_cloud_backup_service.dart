import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/music/domain/entities/catalog_track.dart';
import '../../features/music/domain/entities/local_track.dart';
import '../../features/music/domain/entities/playlist.dart';
import '../../features/music/domain/entities/playlist_entry.dart';
import '../../services/memories/echo_memory.dart';
import '../../services/recommendations/recommendation_storage_models.dart';
import '../../services/storage/local_database_service.dart';
import '../../services/storage/profile_avatar_service.dart';
import '../constants/app_constants.dart';
import '../security/inutix_security_guard.dart';
import 'firebase_auth_service.dart';
import 'firebase_firestore_service.dart';
import 'firebase_playback_sync_service.dart';
import 'daily_usage_report_service.dart';
import 'inutil_wrapped_service.dart';
import 'legacy_data_cleanup.dart';

typedef CloudDocumentGetter =
    Future<Map<String, dynamic>?> Function(String path);
typedef CloudDocumentSetter =
    Future<bool> Function(String path, Map<String, dynamic> data);
typedef CloudDocumentDeleter = Future<bool> Function(String path);
typedef CloudWrappedHook = Future<void> Function();

@visibleForTesting
class InutilCloudBackupHooks {
  const InutilCloudBackupHooks({
    this.getDocument,
    this.setDocument,
    this.deleteDocument,
    this.currentUid,
    this.canSync,
    this.ensureFreshSession,
    this.onPersistWrapped,
    this.onPullWrapped,
  });

  final CloudDocumentGetter? getDocument;
  final CloudDocumentSetter? setDocument;
  final CloudDocumentDeleter? deleteDocument;
  final String? Function()? currentUid;
  final bool Function()? canSync;
  final Future<bool> Function()? ensureFreshSession;
  final CloudWrappedHook? onPersistWrapped;
  final CloudWrappedHook? onPullWrapped;
}

/// Respaldo en la nube del usuario (perfil, playlists, entradas de catálogo,
/// biblioteca descargada y ajustes).
///
/// Sin este servicio, borrar los datos o desinstalar la app dejaba al usuario
/// sin sus playlists. Cada cuenta guarda su biblioteca en `users/{uid}/data/*`:
///   * `backup_meta`            → playlists (con `trackIds`) + ajustes
///   * `backup_entries_0..n`    → entradas de `CatalogPlaylist` (`playlist_items`
///                                + `catalog_tracks`) para listas importadas de
///                                Spotify/CSV, YouTube y añadidas desde buscar
///   * `backup_tracks_0..n`     → metadatos de `local_tracks` en bloques <700 KB
class InutilCloudBackupService {
  InutilCloudBackupService({
    required LocalDatabaseService database,
    @visibleForTesting this.hooks,
    this.dailyReport,
    this.onAfterRestore,
    ProfileAvatarService? avatarService,
  }) : _db = database,
       _avatarService = avatarService ?? ProfileAvatarService();

  final LocalDatabaseService _db;
  final ProfileAvatarService _avatarService;
  @visibleForTesting
  final InutilCloudBackupHooks? hooks;

  /// Reporte diario de telemetría al relay. `null` = no se manda (los builds de
  /// prueba y las cuentas sin relay siguen exactamente como antes).
  final DailyUsageReportService? dailyReport;

  /// Hook opcional ejecutado después de una restauración exitosa (por ejemplo,
  /// para recargar la configuración de Smart Cache y precalentar en Wi-Fi).
  final Future<void> Function()? onAfterRestore;

  CloudDocumentGetter get _getDocument =>
      hooks?.getDocument ?? InutilFirestoreService.instance.getDocument;
  CloudDocumentSetter get _setDocument =>
      hooks?.setDocument ?? InutilFirestoreService.instance.setDocument;
  CloudDocumentDeleter get _deleteDocument =>
      hooks?.deleteDocument ?? InutilFirestoreService.instance.deleteDocument;

  static const int _chunkSoftLimitBytes = 700 * 1024;
  static const int _maxChunks = 64;
  static const Duration _pushDebounce = Duration(seconds: 5);
  static const Duration _autoPushInterval = Duration(minutes: 30);

  Timer? _debounce;
  Timer? _interval;
  bool _pushing = false;
  bool _pulling = false;
  bool _initialPullCompleted = false;
  bool _lastRestoreHadChanges = false;
  String? _lastUid;
  DateTime? _lastPushAt;
  String _lastError = '';

  DateTime? get lastPushAt => _lastPushAt;
  String get lastError => _lastError;
  bool get lastRestoreHadChanges => _lastRestoreHadChanges;

  /// Claves de prefs que NUNCA se respaldan: identidad de sesión/dispositivo
  /// (cada instalación genera la suya) y cachés que se reconstruyen solos.
  static const Set<String> _volatilePrefKeys = {
    'inutil_music_auth_user_v2',
    'inutil_music_auth_user_v3',
    'inutil_music_auth_session_v3',
    'inutil_music_users_registry_v2',
    'inutil_music_users_cache_v3',
    'inutil_music_device_id_v2',
    'inutil_music_cached_release_v2',
    'inutil_release_manifest_url',
    // Contadores locales de Smart Cache por dispositivo/día (la configuración
    // `inutix_smart_cache_config_v1` SÍ se respalda y restaura entre equipos).
    'inutix_smart_cache_mobile_day_v1',
    'inutix_smart_cache_mobile_bytes_v1',
    'inutix_smart_cache_last_sync_ms_v1',
    // El nombre local del archivo de avatar es específico de cada dispositivo;
    // la imagen y el preset se respaldan en `users/{uid}/data/backup_profile_avatar`.
    profileAvatarFileNameKey,
    profileAvatarPhotoPendingKey,
  };

  String? get _activeUid =>
      hooks?.currentUid?.call() ?? InutilAuthService.instance.currentUser?.uid;

  /// true si la cuenta puede respaldar (autenticada, vigente y con sesión).
  bool get canSync {
    final override = hooks?.canSync;
    if (override != null) return override();
    final auth = InutilAuthService.instance;
    return auth.currentUser?.idToken.isNotEmpty == true && auth.isAccessAllowed;
  }

  Future<bool> _refreshAuthIfNeeded() async {
    final hook = hooks?.ensureFreshSession;
    if (hook != null) return hook();
    return InutilAuthService.instance.ensureFreshSession();
  }

  Future<void> _syncWrappedToCloud() async {
    final hook = hooks?.onPersistWrapped;
    if (hook != null) {
      await hook();
      return;
    }
    await InutilWrappedService.instance.persistNow();
    await InutilWrappedService.instance.syncCurrentYearToCloud();
  }

  Future<void> _pullWrappedFromCloud() async {
    final hook = hooks?.onPullWrapped;
    if (hook != null) {
      await hook();
      return;
    }
    await InutilWrappedService.instance.pullYearFromCloud();
  }

  /// Reinicia el estado de sesión al cerrar sesión o cambiar de cuenta.
  void resetSessionState() {
    _initialPullCompleted = false;
    _lastRestoreHadChanges = false;
    _lastUid = null;
    _lastPushAt = null;
    _lastError = '';
  }

  void _syncAccountBoundary(String? uid) {
    if (uid != _lastUid) {
      _initialPullCompleted = false;
      _lastUid = uid;
    }
  }

  // ---------------------------------------------------------------------------
  // PUSH — local → nube
  // ---------------------------------------------------------------------------

  /// Empuja con debounce corto: cambios consecutivos (importar playlists,
  /// mover pistas, renombrar) generan un solo viaje rápido a Firestore.
  void schedulePush() {
    if (!canSync) return;
    _debounce?.cancel();
    _debounce = Timer(_pushDebounce, () => unawaited(pushNow()));
  }

  /// Inicia la sincronización periódica (llamada por la UI al montar la app).
  void startAutoSync() {
    _interval?.cancel();
    _interval = Timer.periodic(_autoPushInterval, (_) {
      if (canSync) unawaited(pushNow());
    });
  }

  void stopAutoSync() {
    _interval?.cancel();
    _interval = null;
    _debounce?.cancel();
    _debounce = null;
  }

  Future<void> pushNow() async {
    if (_pushing) return;
    if (!InutixSecurityGuard.instance.verifyCloudSyncAccess()) return;
    if (!canSync) {
      await _refreshAuthIfNeeded();
      if (!canSync) return;
    } else {
      await _refreshAuthIfNeeded();
    }
    final uid = _activeUid;
    if (uid == null || uid.isEmpty) return;
    _syncAccountBoundary(uid);

    // Protección anti-sobrescritura: si esta instalación aún no completa su
    // pull inicial (p. ej. tras reinstalar y crear o importar algo enseguida),
    // primero fusionamos el respaldo remoto sin sobrescribir lo nuevo local.
    if (!_initialPullCompleted) {
      await pullAndRestoreIfEmpty();
      if (!_initialPullCompleted) {
        await _syncWrappedToCloud();
        return;
      }
    }

    _pushing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final playlists = await _db.getPlaylists();
      final tracks = await _db.getLocalTracks();

      final catalogEntries = <Map<String, dynamic>>[];
      for (final playlist in playlists) {
        if (playlist.deletedAt != null) continue;
        final catalog = await _db.getCatalogPlaylist(playlist.id);
        if (catalog == null) continue;
        for (final entry in catalog.entries) {
          if (entry.isDeleted) continue;
          catalogEntries.add(_entryToMap(entry));
        }
      }

      final meta = <String, dynamic>{
        'playlists': playlists
            .map(
              (p) => <String, dynamic>{
                'id': p.id,
                'name': p.name,
                'trackIds': p.trackIds,
                'createdAt': p.createdAt.toIso8601String(),
                'updatedAt': p.updatedAt.toIso8601String(),
                if (p.deletedAt != null)
                  'deletedAt': p.deletedAt!.toIso8601String(),
                if (p.customArtworkFileName != null)
                  'customArtworkFileName': p.customArtworkFileName,
              },
            )
            .toList(growable: false),
        'catalogEntriesCount': catalogEntries.length,
        'settings': _collectSettings(prefs),
        'updatedAt': DateTime.now().toIso8601String(),
        'appVersion': AppConstants.appVersion,
        'osVersion': Platform.operatingSystemVersion,
      };
      final metaOk = await _setDocument('users/$uid/data/backup_meta', meta);

      final tracksOk = await _writeChunkedCollection(
        uid: uid,
        prefix: 'backup_tracks_',
        fieldName: 'tracks',
        items: tracks.map(_trackToMap).toList(growable: false),
      );

      final entriesOk = await _writeChunkedCollection(
        uid: uid,
        prefix: 'backup_entries_',
        fieldName: 'entries',
        items: catalogEntries,
      );

      final echoMemories = await _db.getEchoMemories();
      if (echoMemories.isNotEmpty) {
        await _setDocument('users/$uid/data/backup_echo_memories', {
          'memories': echoMemories
              .map((m) => m.toCloudJson())
              .toList(growable: false),
          'updatedAt': DateTime.now().toIso8601String(),
        });
      }

      // Respaldo de estado de reproducción actual / último ("dónde se quedó")
      final activeSession = InutilPlaybackSyncService.instance.remoteSession ??
          InutilPlaybackSyncService.instance.localSession;
      if (activeSession != null && activeSession.trackId.isNotEmpty) {
        final sessionMap = activeSession.toCloudJson();
        meta['lastPlaybackState'] = sessionMap;
        await _setDocument('users/$uid/data/backup_playback_state', {
          'session': sessionMap,
          'updatedAt': DateTime.now().toIso8601String(),
        });
      }

      // Respaldo de canciones recientes (eventos de reproducción)
      try {
        final recentEvents =
            await _db.getPlaybackEventsForTimeMachine(limit: 200);
        if (recentEvents.isNotEmpty) {
          await _setDocument('users/$uid/data/backup_playback_events', {
            'events': recentEvents
                .map(_playbackEventToMap)
                .toList(growable: false),
            'updatedAt': DateTime.now().toIso8601String(),
          });
        }
      } catch (e) {
        debugPrint('Cloud backup: no se pudieron respaldar recientes: $e');
      }

      // Respaldo de feeds de recomendaciones personalizadas
      try {
        final feeds = await _db.getAllRecommendationFeeds();
        if (feeds.isNotEmpty) {
          await _setDocument('users/$uid/data/backup_recommendations', {
            'feeds': feeds,
            'updatedAt': DateTime.now().toIso8601String(),
          });
        }
      } catch (e) {
        debugPrint('Cloud backup: no se pudieron respaldar recomendaciones: $e');
      }

      await _syncWrappedToCloud();
      await _pushProfileAvatar(uid, prefs);

      // Reporte diario de telemetría al relay, en el momento de cierre que ya
      // existe (el flush diferido del respaldo). Máximo 1 escritura por día: el
      // servicio ya lleva el marker en prefs, y si la escritura falla por red el
      // día queda pendiente y se reintenta en el siguiente cierre. Sin relay
      // horneado (`dailyReport == null`) este paso es un no-op y el
      // comportamiento queda byte a byte como antes.
      await dailyReport?.reportNow();

      _lastPushAt = DateTime.now();
      _lastError = metaOk && tracksOk && entriesOk
          ? ''
          : 'El respaldo parcial falló; se reintentará automáticamente.';
    } catch (e) {
      _lastError = 'Respaldo no completado: $e';
      debugPrint('Cloud backup push falló: $e');
    } finally {
      _pushing = false;
    }
  }

  Future<bool> _writeChunkedCollection({
    required String uid,
    required String prefix,
    required String fieldName,
    required List<Map<String, dynamic>> items,
  }) async {
    final chunks = <List<Map<String, dynamic>>>[];
    var current = <Map<String, dynamic>>[];
    var currentBytes = 2;
    for (final item in items) {
      final size = utf8.encode(jsonEncode(item)).length + 1;
      if (currentBytes + size > _chunkSoftLimitBytes && current.isNotEmpty) {
        chunks.add(current);
        current = <Map<String, dynamic>>[];
        currentBytes = 2;
      }
      current.add(item);
      currentBytes += size;
    }
    if (current.isNotEmpty) chunks.add(current);

    var okAll = true;
    final nowIso = DateTime.now().toIso8601String();
    for (var i = 0; i < chunks.length; i++) {
      final ok = await _setDocument('users/$uid/data/$prefix$i', {
        fieldName: chunks[i],
        'updatedAt': nowIso,
      });
      okAll = okAll && ok;
    }
    for (var i = chunks.length; i < chunks.length + 4; i++) {
      final probe = await _getDocument('users/$uid/data/$prefix$i');
      if (probe == null) break;
      await _deleteDocument('users/$uid/data/$prefix$i');
    }
    return okAll;
  }

  Map<String, dynamic> _trackToMap(LocalTrack t) => <String, dynamic>{
    'id': t.id,
    'title': t.title,
    'artist': t.artist,
    'filePath': t.filePath,
    'addedAt': t.addedAt.toIso8601String(),
    if (t.sourceUrl != null) 'sourceUrl': t.sourceUrl,
    if (t.thumbnailUrl != null) 'thumbnailUrl': t.thumbnailUrl,
    if (t.catalogThumbnailUrl != null)
      'catalogThumbnailUrl': t.catalogThumbnailUrl,
    if (t.duration != null) 'durationMs': t.duration!.inMilliseconds,
    if (t.album != null) 'album': t.album,
    'artists': t.artists,
    'artistBrowseIds': t.artistBrowseIds.map((e) => e ?? '').toList(),
    'metadataSource': t.metadataSource.name,
    if (t.sourceId != null) 'sourceId': t.sourceId,
  };

  Map<String, dynamic> _entryToMap(PlaylistEntry entry) => <String, dynamic>{
    'id': entry.id,
    'playlistId': entry.playlistId,
    'position': entry.position,
    'origin': entry.origin.name,
    'createdAt': entry.createdAt.toIso8601String(),
    'updatedAt': entry.updatedAt.toIso8601String(),
    if (entry.localTrackId != null) 'localTrackId': entry.localTrackId,
    if (entry.remoteVideoId != null) 'remoteVideoId': entry.remoteVideoId,
    if (entry.setVideoId != null) 'setVideoId': entry.setVideoId,
    'track': <String, dynamic>{
      'key': entry.track.key,
      'provider': entry.track.provider.name,
      'providerId': entry.track.providerId,
      'title': entry.track.title,
      'artists': entry.track.artists,
      'artistBrowseIds': entry.track.artistBrowseIds
          .map((e) => e ?? '')
          .toList(growable: false),
      if (entry.track.album != null) 'album': entry.track.album,
      if (entry.track.duration != null)
        'durationMs': entry.track.duration!.inMilliseconds,
      if (entry.track.thumbnailUrl != null)
        'thumbnailUrl': entry.track.thumbnailUrl,
      if (entry.track.sourceUrl != null) 'sourceUrl': entry.track.sourceUrl,
    },
  };

  /// Claves que NO se respaldan ni se restauran: son estado **local por
  /// dispositivo/cuenta**, y restaurarlas desde la nube era justo el camino por el
  /// que la contaminación de un teléfono compartido saltaba de una cuenta a otra
  /// (medido el 2026-11-28, ver `legacy_data_cleanup.dart`). El cubo del Wrapped
  /// se reconstruye desde el documento `users/<uid>/data/wrapped_<año>` de cada
  /// cuenta, y el marker del reporte diario y el «año ya mostrado» se vuelven a
  /// calcular solos.
  static const Set<String> _nonBackupPrefKeys = <String>{
    DailyUsageReportService.reportedDayPrefKey,
    InutilWrappedService.prefsShownYearKey,
    InutilLegacyDataCleanup.cleanupFlagKey,
    'inutix_l2_signed_ticket_v1',
    'inutix_l2_last_server_now_v1',
    // Rutas de almacenamiento locales dependientes del SO (Android vs Linux/Windows):
    // nunca deben sincronizarse entre plataformas ni sobrescribir el root local.
    'settings.downloadDirectory',
    'settings.appBackgroundPath',
  };
  static const String _nonBackupPrefPrefix = InutilWrappedService.prefsPrefix;

  Map<String, dynamic> _collectSettings(SharedPreferences prefs) {
    final result = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (_volatilePrefKeys.contains(key)) continue;
      if (_nonBackupPrefKeys.contains(key)) continue;
      if (key.startsWith(_nonBackupPrefPrefix)) continue;
      if (key.contains('token') || key.contains('secret')) continue;
      final value = prefs.get(key);
      if (value == null) continue;
      result[key] = value;
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // PULL — nube → local (instalación nueva o inicio de sesión)
  // ---------------------------------------------------------------------------

  /// Restaura playlists, entradas de catálogo, biblioteca y ajustes desde la
  /// nube. Solo escribe datos que aún NO existen localmente: tras reinstalar o
  /// iniciar sesión recupera todo; en un dispositivo con playlists activas no
  /// sobrescribe las canciones existentes.
  Future<String> pullAndRestoreIfEmpty() async {
    if (_pulling) return 'Respaldo en curso…';
    if (!canSync) {
      await _refreshAuthIfNeeded();
      if (!canSync) return 'Inicia sesión para restaurar tu respaldo.';
    } else {
      await _refreshAuthIfNeeded();
    }
    final uid = _activeUid;
    if (uid == null || uid.isEmpty) {
      return 'Inicia sesión para restaurar tu respaldo.';
    }
    _syncAccountBoundary(uid);

    _pulling = true;
    _lastRestoreHadChanges = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _pullWrappedFromCloud();

      final meta = await _getDocument('users/$uid/data/backup_meta');

      var restoredPlaylists = 0;
      if (meta != null) {
        final localPlaylists = await _db.getPlaylists();
        final remote = meta['playlists'];
        if (remote is List) {
          final localById = <String, Playlist>{
            for (final p in localPlaylists) p.id: p,
          };
          for (final raw in remote) {
            if (raw is! Map) continue;
            final playlist = _playlistFromMap(raw.cast<String, dynamic>());
            if (playlist == null) continue;
            final existingLocal = localById[playlist.id];
            // Restaura si la playlist no existe localmente (típico tras
            // reinstalar), o si existe localmente vacía (p. ej. Favoritos
            // recién creada en frío) y la nube sí trae tracks.
            final shouldRestore =
                existingLocal == null ||
                (existingLocal.deletedAt == null &&
                    playlist.deletedAt == null &&
                    existingLocal.trackIds.isEmpty &&
                    playlist.trackIds.isNotEmpty);
            if (!shouldRestore) continue;
            await _db.savePlaylist(playlist);
            restoredPlaylists += 1;
          }
        }

        final settings = meta['settings'];
        if (settings is Map) {
          settings.cast<String, dynamic>().forEach((key, value) {
            if (_volatilePrefKeys.contains(key)) return;
            // Un respaldo viejo (de la versión anterior) todavía trae el cubo
            // compartido del Wrapped y las claves por dispositivo; restaurarlas
            // aquí sería volver a meter la contaminación justo después de la
            // limpieza (`legacy_data_cleanup.dart`).
            if (_nonBackupPrefKeys.contains(key)) return;
            if (key.startsWith(_nonBackupPrefPrefix)) return;
            if (value is String) {
              prefs.setString(key, value);
            } else if (value is bool) {
              prefs.setBool(key, value);
            } else if (value is int) {
              prefs.setInt(key, value);
            } else if (value is double) {
              prefs.setDouble(key, value);
            } else if (value is List) {
              final strings = value.map((e) => e.toString()).toList();
              prefs.setStringList(key, strings);
            }
          });
        }

        final rawSession = meta['lastPlaybackState'];
        if (rawSession is Map) {
          try {
            final session = PlaybackSyncSession.fromJson(
              rawSession.cast<String, dynamic>(),
            );
            if (session.trackId.isNotEmpty) {
              InutilPlaybackSyncService.instance.restoreSessionFromBackup(session);
              await prefs.setString(
                'inutil_music_last_playback_session',
                jsonEncode(rawSession),
              );
              _lastRestoreHadChanges = true;
            }
          } catch (_) {}
        }
      }

      final existingLocalTracks = await _db.getLocalTracks();
      final knownLocalIds = existingLocalTracks.map((t) => t.id).toSet();
      final localIdByVideoId = <String, String>{
        for (final t in existingLocalTracks)
          if (t.sourceId != null && t.sourceId!.trim().isNotEmpty)
            t.sourceId!.trim(): t.id,
      };

      var restoredTracks = 0;
      for (var i = 0; i < _maxChunks; i++) {
        final doc = await _getDocument('users/$uid/data/backup_tracks_$i');
        if (doc == null) break;
        final tracks = doc['tracks'];
        if (tracks is! List) continue;
        for (final raw in tracks) {
          if (raw is! Map) continue;
          final track = _trackFromMap(raw.cast<String, dynamic>());
          if (track == null || knownLocalIds.contains(track.id)) continue;
          await _db.saveLocalTrack(track);
          knownLocalIds.add(track.id);
          final sourceId = track.sourceId?.trim();
          if (sourceId != null && sourceId.isNotEmpty) {
            localIdByVideoId.putIfAbsent(sourceId, () => track.id);
          }
          restoredTracks += 1;
        }
      }

      // Restaurar entradas de catálogo (Spotify/CSV, YouTube, añadidas a
      // playlists sin descargar): si la playlist existe y no tiene entradas
      // activas locales, restauramos todas sus canciones en orden exacto.
      final remoteEntriesByPlaylist = <String, List<PlaylistEntry>>{};
      for (var i = 0; i < _maxChunks; i++) {
        final doc = await _getDocument('users/$uid/data/backup_entries_$i');
        if (doc == null) break;
        final rawEntries = doc['entries'];
        if (rawEntries is! List) continue;
        for (final raw in rawEntries) {
          if (raw is! Map) continue;
          final entry = _entryFromMap(raw.cast<String, dynamic>());
          if (entry == null) continue;
          remoteEntriesByPlaylist
              .putIfAbsent(entry.playlistId, () => <PlaylistEntry>[])
              .add(entry);
        }
      }

      var restoredEntries = 0;
      final now = DateTime.now();
      for (final mapEntry in remoteEntriesByPlaylist.entries) {
        final playlistId = mapEntry.key;
        final existingCatalog = await _db.getCatalogPlaylist(playlistId);
        if (existingCatalog == null ||
            existingCatalog.playlist.deletedAt != null) {
          continue;
        }
        final hasActiveEntries = existingCatalog.entries.any(
          (e) => !e.isDeleted,
        );
        if (hasActiveEntries) continue;

        final sorted = mapEntry.value.toList()
          ..sort((a, b) => a.position.compareTo(b.position));
        final normalized = <PlaylistEntry>[];
        for (var idx = 0; idx < sorted.length; idx++) {
          final item = sorted[idx];
          final safeLocalId =
              item.localTrackId != null &&
                  knownLocalIds.contains(item.localTrackId)
              ? item.localTrackId
              : (item.videoId != null ? localIdByVideoId[item.videoId!] : null);
          normalized.add(
            item.copyWith(
              position: idx,
              localTrackId: safeLocalId,
              deletedAt: null,
            ),
          );
        }
        if (normalized.isEmpty) continue;
        await _db.replaceCatalogEntries(
          playlistId: playlistId,
          entries: normalized,
          now: now,
        );
        restoredEntries += normalized.length;
      }

      // Restaurar Echo Memories (solo agrega los que no existen localmente o
      // tienen updatedAt más reciente).
      var restoredMemories = 0;
      try {
        final memoriesDoc = await _getDocument(
          'users/$uid/data/backup_echo_memories',
        );
        final rawMemories = memoriesDoc?['memories'];
        if (rawMemories is List) {
          final existing = await _db.getEchoMemories();
          final existingById = {for (final m in existing) m.id: m};
          for (final item in rawMemories) {
            if (item is! Map) continue;
            final remote = EchoMemory.fromCloudJson(
              Map<String, dynamic>.from(item),
            );
            if (remote == null) continue;
            final local = existingById[remote.id];
            if (local == null || remote.updatedAt.isAfter(local.updatedAt)) {
              await _db.upsertEchoMemory(remote);
              restoredMemories += 1;
            }
          }
        }
      } catch (e) {
        debugPrint('No se pudieron restaurar Echo Memories: $e');
      }

      // Restaurar estado de reproducción ("dónde se quedó") si existe documento separado
      try {
        final playbackDoc =
            await _getDocument('users/$uid/data/backup_playback_state');
        final rawSession = playbackDoc?['session'];
        if (rawSession is Map) {
          final session = PlaybackSyncSession.fromJson(
            rawSession.cast<String, dynamic>(),
          );
          if (session.trackId.isNotEmpty) {
            InutilPlaybackSyncService.instance.restoreSessionFromBackup(session);
            await prefs.setString(
              'inutil_music_last_playback_session',
              jsonEncode(rawSession),
            );
            _lastRestoreHadChanges = true;
          }
        }
      } catch (e) {
        debugPrint('Cloud backup: no se pudo restaurar estado de reproducción: $e');
      }

      // Restaurar canciones recientes (historial de reproducción)
      var restoredRecentEvents = 0;
      try {
        final eventsDoc =
            await _getDocument('users/$uid/data/backup_playback_events');
        final rawEvents = eventsDoc?['events'];
        if (rawEvents is List) {
          final events = <PlaybackEvent>[];
          for (final raw in rawEvents) {
            if (raw is Map) {
              final ev = _playbackEventFromMap(raw.cast<String, dynamic>());
              if (ev != null) events.add(ev);
            }
          }
          if (events.isNotEmpty) {
            restoredRecentEvents = await _db.restorePlaybackEvents(events);
          }
        }
      } catch (e) {
        debugPrint(
          'Cloud backup: no se pudieron restaurar eventos de reproducción: $e',
        );
      }

      // Restaurar feeds de recomendaciones personalizadas
      var restoredFeeds = 0;
      try {
        final recsDoc =
            await _getDocument('users/$uid/data/backup_recommendations');
        final rawFeeds = recsDoc?['feeds'];
        if (rawFeeds is List) {
          final feeds = rawFeeds
              .whereType<Map>()
              .map((f) => f.cast<String, dynamic>())
              .toList();
          if (feeds.isNotEmpty) {
            await _db.restoreRecommendationFeeds(feeds);
            restoredFeeds = feeds.length;
          }
        }
      } catch (e) {
        debugPrint(
          'Cloud backup: no se pudieron restaurar recomendaciones: $e',
        );
      }

      // Restaurar foto/avatar de perfil desde la nube
      final restoredAvatar = await _pullProfileAvatar(uid, prefs);

      _initialPullCompleted = true;
      _lastRestoreHadChanges =
          restoredPlaylists > 0 ||
          restoredTracks > 0 ||
          restoredEntries > 0 ||
          restoredMemories > 0 ||
          restoredRecentEvents > 0 ||
          restoredFeeds > 0 ||
          restoredAvatar;
      _lastError = '';
      if (!_lastRestoreHadChanges && meta == null) {
        return 'Aún no hay respaldo en la nube para esta cuenta.';
      }
      final afterRestore = onAfterRestore;
      if (afterRestore != null) {
        unawaited(
          Future<void>.sync(afterRestore).catchError((Object _) {}),
        );
      }
      return 'Respaldo restaurado: $restoredPlaylists playlists, '
          '$restoredEntries canciones en listas, $restoredTracks pistas locales.';
    } catch (e) {
      _lastError = 'Restauración no completada: $e';
      debugPrint('Cloud backup pull falló: $e');
      return 'No se pudo restaurar (¿sin conexión?). Reintenta más tarde.';
    } finally {
      _pulling = false;
    }
  }

  // ---------------------------------------------------------------------------
  // PERFIL — respaldo y restauración en la nube de la foto/avatar del usuario
  // ---------------------------------------------------------------------------

  static const String _profileAvatarDocSuffix = 'data/backup_profile_avatar';

  /// Sube inmediatamente la foto o preset de perfil del usuario a la nube
  /// (`users/{uid}/data/backup_profile_avatar`). Seguro offline: si no hay
  /// sesión o falla la red, el siguiente [pushNow] reintentará automáticamente.
  Future<bool> pushProfileAvatarNow() async {
    if (!InutixSecurityGuard.instance.verifyCloudSyncAccess()) return false;
    if (!canSync) {
      await _refreshAuthIfNeeded();
      if (!canSync) return false;
    }
    final uid = _activeUid;
    if (uid == null || uid.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    return _pushProfileAvatar(uid, prefs);
  }

  Future<bool> _pushProfileAvatar(String uid, SharedPreferences prefs) async {
    try {
      final fileName = prefs.getString(profileAvatarFileNameKey)?.trim();
      final presetId = prefs.getString(profileAvatarPresetIdKey)?.trim();
      final updatedAt = prefs.getString(profileAvatarUpdatedAtKey)?.trim();

      if (fileName != null && fileName.isNotEmpty) {
        final bytes = await _avatarService.readCloudBackupBytes(fileName);
        if (bytes != null && bytes.isNotEmpty) {
          final stamp = (updatedAt != null && updatedAt.isNotEmpty)
              ? updatedAt
              : DateTime.now().toUtc().toIso8601String();
          if (updatedAt == null || updatedAt.isEmpty) {
            await prefs.setString(profileAvatarUpdatedAtKey, stamp);
          }
          return await _setDocument('users/$uid/$_profileAvatarDocSuffix', {
            'kind': 'custom',
            'imageBase64': base64Encode(bytes),
            'mimeType': 'image/jpeg',
            'byteLength': bytes.length,
            'updatedAt': stamp,
          });
        }
      }

      if (presetId != null &&
          presetId.isNotEmpty &&
          DefaultProfileAvatar.fromId(presetId) != null) {
        final stamp = (updatedAt != null && updatedAt.isNotEmpty)
            ? updatedAt
            : DateTime.now().toUtc().toIso8601String();
        if (updatedAt == null || updatedAt.isEmpty) {
          await prefs.setString(profileAvatarUpdatedAtKey, stamp);
        }
        return await _setDocument('users/$uid/$_profileAvatarDocSuffix', {
          'kind': 'preset',
          'presetId': presetId,
          'updatedAt': stamp,
        });
      }

      // Solo escribir 'none' si el usuario borró explícitamente su avatar local
      // (tiene timestamp), evitando sobrescribir un respaldo existente en un
      // dispositivo recién instalado sin foto local.
      if (updatedAt != null && updatedAt.isNotEmpty) {
        return await _setDocument('users/$uid/$_profileAvatarDocSuffix', {
          'kind': 'none',
          'updatedAt': updatedAt,
        });
      }
      return false;
    } catch (e) {
      debugPrint('Cloud backup: no se pudo respaldar la foto de perfil: $e');
      return false;
    }
  }

  Future<bool> _pullProfileAvatar(String uid, SharedPreferences prefs) async {
    try {
      final doc = await _getDocument('users/$uid/$_profileAvatarDocSuffix');
      if (doc == null) return false;
      final kind = (doc['kind'] ?? '').toString().trim();
      final remoteUpdatedRaw = (doc['updatedAt'] ?? '').toString().trim();
      final remoteUpdatedAt = DateTime.tryParse(remoteUpdatedRaw)?.toUtc();
      final localUpdatedRaw =
          prefs.getString(profileAvatarUpdatedAtKey)?.trim() ?? '';
      final localUpdatedAt = DateTime.tryParse(localUpdatedRaw)?.toUtc();

      final localFileName = prefs.getString(profileAvatarFileNameKey)?.trim();
      final localFilePath = await _avatarService.resolve(localFileName);
      final localPreset = DefaultProfileAvatar.fromId(
        prefs.getString(profileAvatarPresetIdKey),
      );
      final hasLocalAvatar = localFilePath != null || localPreset != null;

      final remoteIsNewer =
          remoteUpdatedAt != null &&
          (localUpdatedAt == null || remoteUpdatedAt.isAfter(localUpdatedAt));

      if (kind == 'custom') {
        if (hasLocalAvatar && !remoteIsNewer) return false;
        final b64 = (doc['imageBase64'] ?? '').toString().trim();
        if (b64.isEmpty) return false;
        final bytes = base64Decode(b64);
        if (bytes.isEmpty) return false;
        final savedName = await _avatarService.saveBytes(bytes);
        final resolved = await _avatarService.resolve(savedName);
        if (resolved == null) return false;
        await prefs.setString(profileAvatarFileNameKey, savedName);
        await prefs.remove(profileAvatarPresetIdKey);
        if (remoteUpdatedRaw.isNotEmpty) {
          await prefs.setString(profileAvatarUpdatedAtKey, remoteUpdatedRaw);
        }
        if (localFileName != null && localFileName != savedName) {
          await _avatarService.delete(localFileName);
        }
        return true;
      }

      if (kind == 'preset') {
        if (hasLocalAvatar && !remoteIsNewer) return false;
        final presetId = (doc['presetId'] ?? '').toString().trim();
        if (DefaultProfileAvatar.fromId(presetId) == null) return false;
        await prefs.setString(profileAvatarPresetIdKey, presetId);
        await prefs.remove(profileAvatarFileNameKey);
        if (remoteUpdatedRaw.isNotEmpty) {
          await prefs.setString(profileAvatarUpdatedAtKey, remoteUpdatedRaw);
        }
        if (localFileName != null) {
          await _avatarService.delete(localFileName);
        }
        return true;
      }

      if (kind == 'none' && hasLocalAvatar && remoteIsNewer) {
        await prefs.remove(profileAvatarPresetIdKey);
        await prefs.remove(profileAvatarFileNameKey);
        if (remoteUpdatedRaw.isNotEmpty) {
          await prefs.setString(profileAvatarUpdatedAtKey, remoteUpdatedRaw);
        }
        if (localFileName != null) {
          await _avatarService.delete(localFileName);
        }
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Cloud backup: no se pudo restaurar la foto de perfil: $e');
      return false;
    }
  }

  Map<String, dynamic> _playbackEventToMap(PlaybackEvent e) => {
        'sessionId': e.sessionId,
        'trackKey': e.trackKey,
        'trackId': e.trackId,
        'videoId': e.videoId,
        'title': e.title,
        'artists': e.artists,
        'artistBrowseIds': e.artistBrowseIds,
        'album': e.album,
        'thumbnailUrl': e.thumbnailUrl,
        'durationMs': e.durationMs,
        'source': e.source.name,
        'startedAt': e.startedAt.toIso8601String(),
        'playedAt': e.playedAt.toIso8601String(),
        'listenedMs': e.listenedMs,
        'completed': e.completed ? 1 : 0,
        'isFavorite': e.isFavorite == true
            ? 1
            : (e.isFavorite == false ? 0 : null),
        'isLiked': e.isLiked == true ? 1 : (e.isLiked == false ? 0 : null),
      };

  PlaybackEvent? _playbackEventFromMap(Map<String, dynamic> map) {
    final sessionId = map['sessionId']?.toString() ?? '';
    final trackId = map['trackId']?.toString() ?? '';
    final title = map['title']?.toString() ?? '';
    if (sessionId.isEmpty || trackId.isEmpty || title.isEmpty) return null;
    final sourceName = map['source']?.toString() ?? 'unknown';
    final source = PlaybackEventSource.values.firstWhere(
      (s) => s.name == sourceName,
      orElse: () => PlaybackEventSource.unknown,
    );
    return PlaybackEvent(
      sessionId: sessionId,
      trackId: trackId,
      videoId: map['videoId']?.toString(),
      title: title,
      artists: (map['artists'] as List?)
              ?.map((e) => e.toString())
              .toList(growable: false) ??
          const <String>[],
      artistBrowseIds: (map['artistBrowseIds'] as List?)
              ?.map((e) => e?.toString())
              .toList(growable: false) ??
          const <String?>[],
      album: map['album']?.toString(),
      thumbnailUrl: map['thumbnailUrl']?.toString(),
      durationMs: (map['durationMs'] as num?)?.toInt(),
      source: source,
      startedAt: DateTime.tryParse(map['startedAt']?.toString() ?? '') ??
          DateTime.now(),
      playedAt: DateTime.tryParse(map['playedAt']?.toString() ?? '') ??
          DateTime.now(),
      listenedMs: (map['listenedMs'] as num?)?.toInt() ?? 0,
      completed: map['completed'] == 1 || map['completed'] == true,
      isFavorite: map['isFavorite'] == 1 || map['isFavorite'] == true
          ? true
          : (map['isFavorite'] == 0 || map['isFavorite'] == false
              ? false
              : null),
      isLiked: map['isLiked'] == 1 || map['isLiked'] == true
          ? true
          : (map['isLiked'] == 0 || map['isLiked'] == false ? false : null),
    );
  }

  Playlist? _playlistFromMap(Map<String, dynamic> map) {
    final rawId = map['id'] as String? ?? '';
    final id = rawId.endsWith(':favorites') ? Playlist.favoritesId : rawId;
    final name = map['name'] as String? ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    final trackIds =
        (map['trackIds'] as List?)?.map((e) => e.toString()).toList() ??
        const <String>[];
    return Playlist(
      id: id,
      name: name,
      trackIds: trackIds,
      createdAt:
          DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt:
          DateTime.tryParse(map['updatedAt']?.toString() ?? '') ??
          DateTime.now(),
      deletedAt: DateTime.tryParse(map['deletedAt']?.toString() ?? ''),
      customArtworkFileName: map['customArtworkFileName'] as String?,
    );
  }

  PlaylistEntry? _entryFromMap(Map<String, dynamic> map) {
    final id = map['id'] as String? ?? '';
    final rawPlaylistId = map['playlistId'] as String? ?? '';
    final playlistId = rawPlaylistId.endsWith(':favorites')
        ? Playlist.favoritesId
        : rawPlaylistId;
    final rawTrack = map['track'];
    if (id.isEmpty || playlistId.isEmpty || rawTrack is! Map) return null;
    final trackMap = rawTrack.cast<String, dynamic>();
    final key = trackMap['key'] as String? ?? '';
    final providerId = trackMap['providerId'] as String? ?? '';
    if (key.isEmpty || providerId.isEmpty) return null;
    final providerName = trackMap['provider'] as String? ?? 'youtube';
    final provider = CatalogProvider.values.firstWhere(
      (candidate) => candidate.name == providerName,
      orElse: () => CatalogProvider.youtube,
    );
    final durationMs = (trackMap['durationMs'] as num?)?.toInt();
    final originName = map['origin'] as String? ?? 'local';
    final origin = PlaylistEntryOrigin.values.firstWhere(
      (candidate) => candidate.name == originName,
      orElse: () => PlaylistEntryOrigin.local,
    );
    final browseRaw = (trackMap['artistBrowseIds'] as List?)
        ?.map((e) {
          final s = e?.toString() ?? '';
          return s.isEmpty ? null : s;
        })
        .toList(growable: false);
    return PlaylistEntry(
      id: id,
      playlistId: playlistId,
      track: CatalogTrack(
        key: key,
        provider: provider,
        providerId: providerId,
        title: trackMap['title'] as String? ?? 'Canción',
        artists:
            (trackMap['artists'] as List?)
                ?.map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toList(growable: false) ??
            const <String>[],
        artistBrowseIds: browseRaw ?? const <String?>[],
        album: trackMap['album'] as String?,
        duration: durationMs != null
            ? Duration(milliseconds: durationMs)
            : null,
        thumbnailUrl: trackMap['thumbnailUrl'] as String?,
        sourceUrl: trackMap['sourceUrl'] as String?,
      ),
      localTrackId: map['localTrackId'] as String?,
      remoteVideoId: map['remoteVideoId'] as String?,
      setVideoId: map['setVideoId'] as String?,
      position: (map['position'] as num?)?.toInt() ?? 0,
      origin: origin,
      createdAt:
          DateTime.tryParse(map['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt:
          DateTime.tryParse(map['updatedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  LocalTrack? _trackFromMap(Map<String, dynamic> map) {
    final id = map['id'] as String? ?? '';
    if (id.isEmpty) return null;
    final durationMs = (map['durationMs'] as num?)?.toInt();
    return LocalTrack(
      id: id,
      title: map['title'] as String? ?? 'Canción',
      artist: map['artist'] as String? ?? 'Inutix Music',
      filePath: map['filePath'] as String? ?? '',
      addedAt:
          DateTime.tryParse(map['addedAt']?.toString() ?? '') ?? DateTime.now(),
      sourceUrl: map['sourceUrl'] as String?,
      thumbnailUrl: map['thumbnailUrl'] as String?,
      catalogThumbnailUrl: map['catalogThumbnailUrl'] as String?,
      duration: durationMs != null ? Duration(milliseconds: durationMs) : null,
      album: map['album'] as String?,
      artists:
          (map['artists'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      artistBrowseIds:
          (map['artistBrowseIds'] as List?)
              ?.map((e) => e?.toString())
              .toList() ??
          const [],
      sourceId: map['sourceId'] as String?,
    );
  }
}

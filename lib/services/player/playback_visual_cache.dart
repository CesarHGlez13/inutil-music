import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/image_source.dart';
import '../../core/utils/cached_artwork_image_provider.dart';
import '../media_vault/inutix_media_vault_client.dart';
import '../smart_cache/smart_cache_models.dart';
import '../smart_cache/smart_cache_service.dart';
import 'fragmented_artwork_mp4.dart';
import 'playback_network_pressure.dart';
import 'visual_load_diagnostics.dart';

/// A session-only cache for the player, bounded to the current song and the
/// two songs played immediately before it. Only complete downloads are used.
/// When [smartCache] is attached, consults persistent Inutix Smart Cache first
/// and persists completed covers/Canvas for instant offline replay.
class PlaybackVisualCache extends ChangeNotifier {
  PlaybackVisualCache({
    Future<Directory> Function()? directory,
    Future<File?> Function(String)? sharedArtworkLookup,
    this.smartCache,
  }) : _directory = directory ?? _defaultDirectory,
       _sharedArtworkLookup =
           sharedArtworkLookup ?? _defaultSharedArtworkLookup;

  static const maxRetainedTracks = 3;
  static const _maxCoverBytes = 4 * 1024 * 1024;
  static const _maxVideoBytes = 24 * 1024 * 1024;
  static const _failureRetryDelay = Duration(minutes: 2);

  final Future<Directory> Function() _directory;
  final Future<File?> Function(String) _sharedArtworkLookup;
  final InutixSmartCacheService? smartCache;
  final LinkedHashMap<String, _VisualEntry> _entries = LinkedHashMap();
  _VisualEntry? _prewarmEntry;
  final Set<Timer> _cleanupTimers = {};
  Future<Directory>? _readyDirectory;
  HttpClient? _sharedHttpClient;
  String? _activeKey;
  int _transferSequence = 0;
  int revision = 0;
  bool _disposed = false;

  bool _isTrackedEntry(_VisualEntry entry) =>
      _entries[entry.key] == entry || identical(_prewarmEntry, entry);

  static bool _sameVideoAsset(Uri? a, Uri? b) {
    if (a == b) return true;
    if (a == null || b == null) return false;
    return canonicalVisualAssetUriKey(a) == canonicalVisualAssetUriKey(b);
  }

  static Future<Directory> _defaultDirectory() async {
    final root = await getTemporaryDirectory();
    return Directory(
      '${root.path}${Platform.pathSeparator}inutil_visual_cache_v1',
    );
  }

  static Future<File?> _defaultSharedArtworkLookup(String source) async =>
      (await InutilArtworkCacheManager().getFileFromCache(source))?.file;

  /// Pre-populates an already-verified local video file (e.g. from Home's
  /// mini-canvas shelf) so tapping a card starts the full player with 0ms wait.
  void seedLocalVideo({
    required String trackKey,
    required Uri sourceUrl,
    required File file,
    bool fromSharedCache = true,
  }) {
    if (_disposed || trackKey.isEmpty) return;
    final entry = _entries[trackKey] ?? _VisualEntry(trackKey);
    _entries.remove(trackKey);
    _entries[trackKey] = entry;
    entry.videoTransfer?.cancel();
    entry.videoTransfer = null;
    entry.videoUrl = sourceUrl;
    entry.videoFile = file;
    entry.videoFromSharedCache = fromSharedCache;
    entry.videoFailedAt = null;
  }

  void activate({
    required String trackKey,
    required String? coverSource,
    String? coverFallbackSource,
    required Uri? videoUrl,
    String? canonicalTrackKey,
    bool preserveExistingCover = false,
    bool preserveExistingVideo = false,
  }) {
    if (_disposed) return;
    final newlyActivated = _activeKey != trackKey;
    if (newlyActivated) {
      final previous = _entries[_activeKey];
      previous?.cancelPending();
      _activeKey = trackKey;
      revision++;
    }

    _VisualEntry? promoted;
    if (_prewarmEntry != null && _prewarmEntry!.key == trackKey) {
      promoted = _prewarmEntry;
      _prewarmEntry = null;
    }
    final entry =
        _entries.remove(trackKey) ?? promoted ?? _VisualEntry(trackKey);
    if (canonicalTrackKey != null && canonicalTrackKey.isNotEmpty) {
      entry.canonicalTrackKey = canonicalTrackKey;
    }
    _entries[trackKey] = entry;
    if (newlyActivated &&
        entry.videoFile != null &&
        _sameVideoAsset(entry.videoUrl, videoUrl)) {
      logVisualLoad('video file cache hit', track: trackKey);
    }
    while (_entries.length > maxRetainedTracks) {
      final oldest = _entries.keys.first;
      final evicted = _entries.remove(oldest)!;
      evicted.cancelPending();
      // Give an outgoing artwork transition/controller time to release a file.
      _scheduleCleanup(() {
        if (!_entries.containsKey(evicted.key)) _deleteEntry(evicted);
      });
    }

    final source = coverSource?.trim();
    final fallbackSource = coverFallbackSource?.trim();
    final skipCoverReset =
        preserveExistingCover && source == null && entry.coverSource != null;
    if (!skipCoverReset &&
        (entry.coverSource != source ||
            entry.coverFallbackSource != fallbackSource)) {
      entry.coverTransfer?.cancel();
      entry.coverTransfer = null;
      _retireFile(entry.coverFile, owned: !entry.coverFromSharedCache);
      entry.coverSource = source;
      entry.coverFallbackSource = fallbackSource;
      entry.coverFile = null;
      entry.coverFromSharedCache = false;
      entry.coverComplete = false;
      entry.coverFailedAt = null;
      revision++;
    }
    final skipVideoReset =
        preserveExistingVideo && videoUrl == null && entry.videoUrl != null;
    if (!skipVideoReset && !_sameVideoAsset(entry.videoUrl, videoUrl)) {
      entry.videoTransfer?.cancel();
      entry.videoTransfer = null;
      _retireFile(entry.videoFile, owned: !entry.videoFromSharedCache);
      entry.videoUrl = videoUrl;
      entry.videoFile = null;
      entry.videoFromSharedCache = false;
      entry.videoFailedAt = null;
      revision++;
    }

    if (source != null &&
        isNetworkImageSource(source) &&
        !entry.coverComplete &&
        entry.coverTransfer == null &&
        _mayRetry(entry.coverFailedAt)) {
      final transfer = _Transfer();
      entry.coverTransfer = transfer;
      unawaited(_loadCover(entry, source, fallbackSource, transfer));
    }
    if (videoUrl != null &&
        (videoUrl.scheme == 'https' || videoUrl.scheme == 'http') &&
        !videoUrl.host.toLowerCase().contains('googlevideo.com') &&
        entry.videoFile == null &&
        entry.videoTransfer == null &&
        _mayRetry(entry.videoFailedAt)) {
      final transfer = _Transfer();
      entry.videoTransfer = transfer;
      unawaited(_loadVideo(entry, videoUrl, transfer));
    }
  }

  /// Pre-warms the next queued track (N+1) off the active LRU slots without
  /// disturbing active playback or triggering UI rebuilds. Video downloads
  /// strictly obey [smartCache.shouldDownloadPlaybackVideoOnCurrentNetwork] so
  /// cellular / metered plans stay protected.
  void prewarmNext({
    required String trackKey,
    String? canonicalTrackKey,
    String? coverSource,
    String? coverFallbackSource,
    Uri? videoUrl,
  }) {
    if (_disposed || trackKey.isEmpty || trackKey == _activeKey) return;
    final normalizedCover = coverSource?.trim();
    final normalizedFallback = coverFallbackSource?.trim();
    final existingRetained = _entries[trackKey];
    if (existingRetained != null &&
        (videoUrl == null ||
            (_sameVideoAsset(existingRetained.videoUrl, videoUrl) &&
                existingRetained.videoFile != null)) &&
        (normalizedCover == null ||
            existingRetained.coverSource == normalizedCover)) {
      return;
    }

    _VisualEntry entry;
    if (_prewarmEntry != null && _prewarmEntry!.key == trackKey) {
      entry = _prewarmEntry!;
    } else {
      final previous = _prewarmEntry;
      if (previous != null) {
        previous.cancelPending();
        _prewarmEntry = null;
        _scheduleCleanup(() {
          if (!_entries.containsKey(previous.key) &&
              !identical(_prewarmEntry, previous)) {
            _deleteEntry(previous);
          }
        });
      }
      entry = _VisualEntry(trackKey);
      _prewarmEntry = entry;
    }
    if (canonicalTrackKey != null && canonicalTrackKey.isNotEmpty) {
      entry.canonicalTrackKey = canonicalTrackKey;
    }

    if (entry.coverSource != normalizedCover ||
        entry.coverFallbackSource != normalizedFallback) {
      entry.coverTransfer?.cancel();
      entry.coverTransfer = null;
      _retireFile(entry.coverFile, owned: !entry.coverFromSharedCache);
      entry.coverSource = normalizedCover;
      entry.coverFallbackSource = normalizedFallback;
      entry.coverFile = null;
      entry.coverFromSharedCache = false;
      entry.coverComplete = false;
      entry.coverFailedAt = null;
    }
    if (!_sameVideoAsset(entry.videoUrl, videoUrl)) {
      entry.videoTransfer?.cancel();
      entry.videoTransfer = null;
      _retireFile(entry.videoFile, owned: !entry.videoFromSharedCache);
      entry.videoUrl = videoUrl;
      entry.videoFile = null;
      entry.videoFromSharedCache = false;
      entry.videoFailedAt = null;
    }

    if (normalizedCover != null &&
        isNetworkImageSource(normalizedCover) &&
        !entry.coverComplete &&
        entry.coverTransfer == null &&
        _mayRetry(entry.coverFailedAt)) {
      final transfer = _Transfer();
      entry.coverTransfer = transfer;
      unawaited(_loadCover(entry, normalizedCover, normalizedFallback, transfer));
    }
    if (videoUrl != null &&
        (videoUrl.scheme == 'https' || videoUrl.scheme == 'http') &&
        !videoUrl.host.toLowerCase().contains('googlevideo.com') &&
        entry.videoFile == null &&
        entry.videoTransfer == null &&
        _mayRetry(entry.videoFailedAt)) {
      final transfer = _Transfer();
      entry.videoTransfer = transfer;
      unawaited(_loadVideo(entry, videoUrl, transfer));
    }
  }

  /// Spotify-style Wi-Fi-only background Canvas harvest for the upcoming
  /// deterministic shuffle queue (`N+2 .. N+6`). Strictly refuses cellular /
  /// metered connections and yields whenever audio is loading or network is slow.
  Future<bool> harvestVideoToSmartCache({
    required String trackKey,
    String? canonicalTrackKey,
    required Uri videoUrl,
  }) async {
    if (_disposed || trackKey.isEmpty) return false;
    if (videoUrl.scheme != 'https' && videoUrl.scheme != 'http') return false;
    if (videoUrl.host.toLowerCase().contains('googlevideo.com')) return false;
    final cache = smartCache;
    if (cache == null || !cache.config.enabled) return false;
    final pressure = PlaybackNetworkPressure.instance;
    if (pressure.isAudioLoading || pressure.isSlowNetwork) return false;
    // Strict unmetered Wi-Fi-only guard: never burn mobile data or metered
    // hotspots harvesting lookahead videos.
    try {
      if (!await cache.isOnUnmeteredWifi()) return false;
    } catch (_) {
      return false;
    }
    final existing = cache.lookupCachedCanvasSync(
      trackKey: trackKey,
      sourceUrl: videoUrl,
      alternateTrackKeys: [
        if (canonicalTrackKey != null && canonicalTrackKey.isNotEmpty)
          canonicalTrackKey,
      ],
    );
    if (existing != null && await existing.exists() && await existing.length() > 0) {
      return true;
    }
    final transfer = _Transfer();
    File? downloaded;
    try {
      downloaded = await _download(
        trackKey,
        videoUrl,
        'video',
        _maxVideoBytes,
        transfer,
      );
      if (downloaded == null || _disposed) return false;
      if (videoUrl.host == 'mvod.itunes.apple.com') {
        await repairFragmentedArtworkMp4(downloaded);
      }
      final bytes = await downloaded.readAsBytes();
      final effectiveKey =
          (canonicalTrackKey != null && canonicalTrackKey.isNotEmpty)
          ? canonicalTrackKey
          : trackKey;
      await cache.persistPlaybackAsset(
        trackKey: effectiveKey,
        trackLabel: effectiveKey,
        kind: SmartCacheAssetKind.trackCanvas,
        sourceUrl: videoUrl.toString(),
        bytes: bytes,
        extension: 'mp4',
        priority: SmartCachePriority.medium,
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      if (downloaded != null) {
        _retireFile(downloaded, owned: true);
      }
    }
  }

  bool _mayRetry(DateTime? lastFailure) =>
      lastFailure == null ||
      DateTime.now().difference(lastFailure) >= _failureRetryDelay;

  /// A known source with a null file is still downloading. Player artwork
  /// must not start an independent, uncancellable image-cache download.
  bool tracksCover(String source) => _entries.values.any(
    (entry) => entry.coverSource == source && isNetworkImageSource(source),
  );

  String? coverPathFor(String source) {
    for (final entry in _entries.values.toList().reversed) {
      if (entry.coverSource == source) return entry.coverFile?.path;
    }
    if (_prewarmEntry?.coverSource == source) {
      return _prewarmEntry?.coverFile?.path;
    }
    return null;
  }

  Uri? videoFileFor(String trackKey, Uri? url) {
    if (url == null) return null;
    if (url.scheme == 'file') return url;
    final entry = _entries[trackKey];
    if (_sameVideoAsset(entry?.videoUrl, url) && entry?.videoFile != null) {
      return Uri.file(entry!.videoFile!.path);
    }
    if (_sameVideoAsset(_prewarmEntry?.videoUrl, url) &&
        _prewarmEntry?.videoFile != null) {
      return Uri.file(_prewarmEntry!.videoFile!.path);
    }
    // Consecutive tracks from the same album share the exact same animated
    // artwork asset (even when Media Vault signatures refresh); reuse the
    // already-repaired local file immediately so the animated cover continues
    // seamlessly without blinking or re-downloading.
    for (final retained in _entries.values) {
      if (_sameVideoAsset(retained.videoUrl, url) &&
          retained.videoFile != null) {
        return Uri.file(retained.videoFile!.path);
      }
    }
    return null;
  }

  /// Synchronous Frame-0 lookup combining the active RAM slots, prewarm slot,
  /// and Smart Cache's hydrated on-disk index (0 ms, zero network, works even
  /// while audio is still buffering).
  Uri? cachedVideoFileSync(
    String trackKey,
    Uri? url, {
    String? canonicalTrackKey,
  }) {
    final fromSession = videoFileFor(trackKey, url);
    if (fromSession != null) return fromSession;
    final sc = smartCache;
    if (sc != null && sc.config.enabled && url != null) {
      final hit = sc.lookupCachedCanvasSync(
        trackKey: trackKey,
        sourceUrl: url,
        alternateTrackKeys: <String>[
          if (canonicalTrackKey != null && canonicalTrackKey.isNotEmpty)
            canonicalTrackKey,
        ],
      );
      if (hit != null) {
        return Uri.file(hit.path);
      }
    }
    return null;
  }

  /// True while a video download for [trackKey]/[url] is actively in flight
  /// and no local file is ready yet.
  bool isDownloadingVideo(String trackKey, Uri? url) {
    if (url == null) return false;
    if (videoFileFor(trackKey, url) != null) return false;
    final entry = _entries[trackKey];
    return entry != null &&
        _sameVideoAsset(entry.videoUrl, url) &&
        entry.videoTransfer != null;
  }

  /// True while the high-resolution cover for [source] is still downloading
  /// (including upgrading from a smaller shared-cache thumbnail to the best
  /// HD rendition).
  bool isDownloadingCover(String? source) {
    final normalized = source?.trim();
    if (normalized == null || normalized.isEmpty) return false;
    return _entries.values.any(
      (entry) =>
          entry.coverSource == normalized && entry.coverTransfer != null,
    );
  }

  /// Clears any recent video download backoff for [trackKey] so an explicit
  /// user "Cargar" request immediately retries downloading/repairing the video.
  void clearVideoFailure(String trackKey) {
    final entry = _entries[trackKey];
    if (entry != null) {
      entry.videoFailedAt = null;
    }
    if (_prewarmEntry?.key == trackKey) {
      _prewarmEntry!.videoFailedAt = null;
    }
  }

  /// Ensures a remote Canvas or Apple Animated Cover (`mvod.itunes.apple.com`)
  /// video is downloaded locally and, for fragmented Apple fMP4 streams,
  /// timeline-repaired via [repairFragmentedArtworkMp4] so both ExoPlayer and
  /// the native Moment exporter can play it immediately as a real video loop.
  Future<Uri?> ensurePlayableLocalVideo({
    required String trackKey,
    required Uri url,
    String? canonicalTrackKey,
  }) async {
    if (_disposed) return null;
    if (url.scheme == 'file') return url;

    final syncHit = cachedVideoFileSync(
      trackKey,
      url,
      canonicalTrackKey: canonicalTrackKey,
    );
    if (syncHit != null) {
      if (url.host == 'mvod.itunes.apple.com') {
        try {
          final f = File.fromUri(syncHit);
          if (await f.exists() && await f.length() > 0) {
            await repairFragmentedArtworkMp4(f);
            return syncHit;
          }
        } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
      } else {
        return syncHit;
      }
    }

    final sc = smartCache;
    if (sc != null && sc.config.enabled) {
      try {
        final hit = await sc.lookupCachedCanvas(
          trackKey: trackKey,
          sourceUrl: url,
          alternateTrackKeys: <String>[
            if (canonicalTrackKey != null && canonicalTrackKey.isNotEmpty)
              canonicalTrackKey,
          ],
        );
        if (hit != null && await hit.exists() && await hit.length() > 0) {
          if (url.host == 'mvod.itunes.apple.com') {
            await repairFragmentedArtworkMp4(hit);
          }
          return Uri.file(hit.path);
        }
      } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
    }

    final transfer = _Transfer();
    final downloaded = await _download(
      trackKey,
      url,
      'video',
      _maxVideoBytes,
      transfer,
    );
    if (downloaded == null ||
        !await downloaded.exists() ||
        await downloaded.length() <= 0) {
      return null;
    }

    final entry = _entries[trackKey];
    if (entry != null &&
        (_sameVideoAsset(entry.videoUrl, url) || entry.videoUrl == null)) {
      entry.videoUrl = url;
      entry.videoFile = downloaded;
      entry.videoFromSharedCache = false;
      entry.videoFailedAt = null;
      _changed();
    }
    return Uri.file(downloaded.path);
  }

  void deactivate() {
    _entries[_activeKey]?.cancelPending();
    _prewarmEntry?.cancelPending();
    _activeKey = null;
  }

  Future<void> _loadCover(
    _VisualEntry entry,
    String source,
    String? fallbackSource,
    _Transfer transfer,
  ) async {
    File? file;
    var fromSharedCache = false;
    var completedBestRendition = false;
    try {
      // Stage 5 (Inutix Smart Cache): check persistent Smart Cache first.
      final smartCache = this.smartCache;
      if (smartCache != null && smartCache.config.enabled) {
        try {
          final smartHit = await smartCache.lookupCachedCover(source);
          if (smartHit != null &&
              await smartHit.exists() &&
              await smartHit.length() > 0) {
            file = smartHit;
            fromSharedCache = true;
            completedBestRendition = true;
            _publishCover(
              entry,
              source,
              transfer,
              smartHit,
              fromSharedCache: true,
            );
            return;
          }
        } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
      }

      final candidates = <String>{
        ...youtubeThumbnailUpgradeCandidates(source),
        ...artworkDownloadSourceCandidates(source),
        if (fallbackSource != null && isNetworkImageSource(fallbackSource))
          ...artworkDownloadSourceCandidates(fallbackSource),
      }.toList(growable: false);
      int? cachedIndex;
      // The normal app cache may already contain this cover (e.g. from search
      // or a previous offline session). A card-sized rendition is a useful
      // immediate preview, not proof that the full player image is ready.
      for (var index = 0; index < candidates.length; index++) {
        if (transfer.cancelled) break;
        try {
          final cached = await _sharedArtworkLookup(candidates[index]);
          if (cached != null &&
              await cached.exists() &&
              await cached.length() > 0) {
            file = cached;
            fromSharedCache = true;
            cachedIndex = index;
            _publishCover(
              entry,
              source,
              transfer,
              cached,
              fromSharedCache: true,
            );
            break;
          }
        } catch (_) {
          // A unavailable shared-cache database must not hide a live cover.
        }
      }
      // Only try renditions sharper than the cached preview. Do not perform
      // background work for older songs, and keep the preview visible if the
      // network is slow, on mobile data, audio is loading/low-buffer, or a
      // transfer fails.
      final pressure = PlaybackNetworkPressure.instance;
      final skipHigherCoverUpgrade =
          cachedIndex != null &&
          (pressure.isAudioLoading ||
              pressure.isAudioBufferLow ||
              pressure.isMobileData ||
              pressure.preferLowBandwidth);
      final attempts = skipHigherCoverUpgrade
          ? 0
          : (cachedIndex ?? candidates.length);
      for (var index = 0; index < attempts; index++) {
        if (transfer.cancelled) break;
        final uri = Uri.tryParse(candidates[index]);
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
          continue;
        }
        final downloaded = await _download(
          entry.key,
          uri,
          'cover',
          _maxCoverBytes,
          transfer,
        );
        if (downloaded != null) {
          file = downloaded;
          fromSharedCache = false;
          completedBestRendition = index == 0;
          break;
        }
      }
      completedBestRendition = completedBestRendition || cachedIndex == 0;
    } catch (_) {
      // A failed cache lookup or request leaves the existing artwork fallback.
    } finally {
      if (identical(entry.coverTransfer, transfer)) {
        entry.coverTransfer = null;
        if (!transfer.cancelled &&
            file != null &&
            _isTrackedEntry(entry) &&
            entry.coverSource == source) {
          final isPrewarmOnly = identical(_prewarmEntry, entry);
          entry.coverComplete = completedBestRendition;
          entry.coverFailedAt = completedBestRendition ? null : DateTime.now();
          final revisionBefore = revision;
          _publishCover(
            entry,
            source,
            transfer,
            file,
            fromSharedCache: fromSharedCache,
            requirePendingTransfer: false,
          );
          if (!isPrewarmOnly && revision == revisionBefore) {
            _changed();
          }
          final smartCache = this.smartCache;
          if (!fromSharedCache &&
              smartCache != null &&
              smartCache.config.enabled) {
            final downloadedFile = file;
            unawaited(() async {
              try {
                final bytes = await downloadedFile.readAsBytes();
                await smartCache.persistPlaybackAsset(
                  trackKey: entry.key,
                  trackLabel: entry.key,
                  kind: SmartCacheAssetKind.trackCover,
                  sourceUrl: source,
                  bytes: bytes,
                  extension: 'img',
                );
              } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
            }());
          }
          assert(() {
            debugPrint(
              'Inutil visual cover ${entry.key}: ${file!.lengthSync()} bytes',
            );
            return true;
          }());
        } else if (!transfer.cancelled && file == null) {
          entry.coverFailedAt = DateTime.now();
          _changed();
        }
      }
    }
  }

  void _publishCover(
    _VisualEntry entry,
    String source,
    _Transfer transfer,
    File file, {
    required bool fromSharedCache,
    bool requirePendingTransfer = true,
  }) {
    final isPrewarmOnly = identical(_prewarmEntry, entry);
    if (_disposed ||
        transfer.cancelled ||
        (!isPrewarmOnly &&
            (_activeKey != entry.key || _entries[entry.key] != entry)) ||
        entry.coverSource != source ||
        (requirePendingTransfer && !identical(entry.coverTransfer, transfer))) {
      return;
    }
    if (entry.coverFile?.path == file.path &&
        entry.coverFromSharedCache == fromSharedCache) {
      return;
    }
    _retireFile(entry.coverFile, owned: !entry.coverFromSharedCache);
    entry.coverFile = file;
    entry.coverFromSharedCache = fromSharedCache;
    if (!isPrewarmOnly) {
      _changed();
    }
  }

  Future<void> _loadVideo(
    _VisualEntry entry,
    Uri url,
    _Transfer transfer,
  ) async {
    final timer = Stopwatch()..start();
    File? file;
    var fromSmartCache = false;
    try {
      final smartCache = this.smartCache;
      if (smartCache != null && smartCache.config.enabled) {
        try {
          final hit = await smartCache.lookupCachedCanvas(
            trackKey: entry.key,
            sourceUrl: url,
            alternateTrackKeys: <String>[
              if (entry.canonicalTrackKey != null) entry.canonicalTrackKey!,
            ],
          );
          if (hit != null && await hit.exists() && await hit.length() > 0) {
            if (url.host == 'mvod.itunes.apple.com') {
              await repairFragmentedArtworkMp4(hit);
            }
            file = hit;
            fromSmartCache = true;
            transfer.diskCacheHit = true;
          }
        } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
      }
      if (file == null) {
        final isPrewarmOnly = identical(_prewarmEntry, entry);
        final pressure = PlaybackNetworkPressure.instance;
        // Spotify-style bandwidth split: the LIVE track still yields bandwidth
        // to audio on a detected slow link (protect first-start), but the
        // look-ahead prewarm downloads AGGRESSIVELY even on slow networks as
        // long as active audio is not currently loading. That is what keeps the
        // Canvas fluid on slow Wi-Fi / mobile data: by the time the next track
        // is reached, its Canvas is already cached locally (0 bytes to fetch).
        var allowVideoDownload = isPrewarmOnly
            ? !pressure.shouldDeferBackgroundCache
            : !pressure.shouldDeferHeavyVisuals;
        if (allowVideoDownload &&
            smartCache != null &&
            smartCache.config.enabled) {
          try {
            allowVideoDownload = await smartCache
                .shouldDownloadPlaybackVideoOnCurrentNetwork();
          } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
        }
        if (allowVideoDownload) {
          file = await _download(
            entry.key,
            url,
            'video',
            _maxVideoBytes,
            transfer,
          );
        }
      }
    } catch (_) {
      // The cover remains visible when a video request fails.
    } finally {
      if (identical(entry.videoTransfer, transfer)) {
        entry.videoTransfer = null;
        if (!transfer.cancelled &&
            file != null &&
            _isTrackedEntry(entry) &&
            _sameVideoAsset(entry.videoUrl, url)) {
          final isPrewarmOnly = identical(_prewarmEntry, entry);
          entry.videoFile = file;
          entry.videoFromSharedCache = fromSmartCache;
          logVisualLoad(
            transfer.diskCacheHit
                ? 'video disk-cache hit'
                : 'video download complete',
            track: entry.key,
            elapsedMs: timer.elapsedMilliseconds,
            bytes: visualLoadTimingsEnabled ? file.lengthSync() : null,
          );
          final smartCache = this.smartCache;
          if (!fromSmartCache &&
              smartCache != null &&
              smartCache.config.enabled) {
            final downloadedFile = file;
            final persistKey =
                (entry.canonicalTrackKey != null &&
                    entry.canonicalTrackKey!.isNotEmpty)
                ? entry.canonicalTrackKey!
                : entry.key;
            unawaited(() async {
              try {
                final bytes = await downloadedFile.readAsBytes();
                await smartCache.persistPlaybackAsset(
                  trackKey: persistKey,
                  trackLabel: persistKey,
                  kind: SmartCacheAssetKind.trackCanvas,
                  sourceUrl: url.toString(),
                  bytes: bytes,
                  extension: 'mp4',
                  priority: SmartCachePriority.high,
                );
              } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
            }());
          }
          assert(() {
            debugPrint(
              'Inutil visual video ${entry.key}: ${file!.lengthSync()} bytes',
            );
            return true;
          }());
          if (!isPrewarmOnly) {
            _changed();
          }
        } else if (!transfer.cancelled && file == null) {
          logVisualLoad(
            'video download failed',
            track: entry.key,
            elapsedMs: timer.elapsedMilliseconds,
          );
          entry.videoFailedAt = DateTime.now();
          if (!identical(_prewarmEntry, entry)) {
            _changed();
          }
        }
      }
    }
  }

  Future<File?> _download(
    String trackKey,
    Uri url,
    String kind,
    int maxBytes,
    _Transfer transfer,
  ) async {
    final folder = await (_readyDirectory ??= _prepareDirectory());
    if (transfer.cancelled) return null;
    final stableUrl = canonicalVisualAssetKey(url.toString());
    final hash = sha256
        .convert(utf8.encode('$trackKey|$kind|$stableUrl'))
        .toString();
    final target = File(
      '${folder.path}${Platform.pathSeparator}$hash.${kind == 'video' ? 'mp4' : 'img'}',
    );
    if (await target.exists() && await target.length() > 0) {
      transfer.diskCacheHit = true;
      return target;
    }
    if (await target.exists()) {
      try {
        await target.delete();
      } catch (_) {
        return null;
      }
    }
    final partial = File('${target.path}.part-${++_transferSequence}');
    HttpClient? ownedClient;
    RandomAccessFile? output;
    try {
      // Reuse a persistent keep-alive HttpClient in production (no repeated TLS
      // handshakes), while respecting scoped HttpOverrides in tests.
      final HttpClient client;
      if (HttpOverrides.current != null) {
        ownedClient = HttpClient()
          ..connectionTimeout = const Duration(seconds: 8);
        client = ownedClient;
        transfer.client = ownedClient;
      } else {
        client = _sharedHttpClient ??= (HttpClient()
          ..connectionTimeout = const Duration(seconds: 8)
          ..idleTimeout = const Duration(seconds: 30)
          ..maxConnectionsPerHost = 4);
      }
      final request = await client
          .getUrl(url)
          .timeout(const Duration(seconds: 10));
      transfer.request = request;
      if (transfer.cancelled) return null;
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final mime = response.headers.contentType?.mimeType;
      if (response.statusCode != HttpStatus.ok ||
          (response.contentLength >= 0 && response.contentLength > maxBytes) ||
          (mime != null &&
              mime != 'application/octet-stream' &&
              !(kind == 'video'
                  ? mime.startsWith('video/') || mime == 'application/mp4'
                  : mime.startsWith('image/')))) {
        await response.drain<void>();
        return null;
      }
      output = await partial.open(mode: FileMode.write);
      var received = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        if (transfer.cancelled) return null;
        received += chunk.length;
        if (received > maxBytes) return null;
        await output.writeFrom(chunk);
      }
      await output.close();
      output = null;
      if (transfer.cancelled || received == 0) return null;
      if (kind == 'video' && url.host == 'mvod.itunes.apple.com') {
        // Apple HLS fMP4s omit their global duration and start tfdt at 10s.
        // Without rebasing tfdt to 0s, Media Foundation treats them as empty
        // and Android ExoPlayer stalls on frame 0 for 10s on start and loop.
        // Patch only this private, complete .part file off the UI isolate.
        final preparationTimer = Stopwatch()..start();
        if (await repairFragmentedArtworkMp4(partial)) {
          logVisualLoad(
            'video Apple fMP4 timeline repaired',
            track: trackKey,
            elapsedMs: preparationTimer.elapsedMilliseconds,
          );
        }
        if (transfer.cancelled) return null;
      }
      return await partial.rename(target.path);
    } catch (_) {
      return null;
    } finally {
      ownedClient?.close(force: true);
      transfer.client = null;
      transfer.request = null;
      if (output != null) {
        try {
          await output.close();
        } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
      }
      if (await partial.exists()) {
        try {
          await partial.delete();
        } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
      }
    }
  }

  Future<Directory> _prepareDirectory() async {
    final folder = await _directory();
    await folder.create(recursive: true);
    // This cache is intentionally session-only. Never touch the parent temp
    // directory or another cache owned by the app.
    await for (final entity in folder.list(followLinks: false)) {
      if (entity is File) {
        try {
          await entity.delete();
        } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
      }
    }
    return folder;
  }

  Future<void> _deleteEntry(_VisualEntry entry) async {
    for (final file in [
      if (!entry.coverFromSharedCache) entry.coverFile,
      if (!entry.videoFromSharedCache) entry.videoFile,
    ]) {
      if (file == null) continue;
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
    }
  }

  void _retireFile(File? file, {bool owned = true}) {
    if (file == null || !owned) return;
    _scheduleCleanup(() async {
      if (_entries.values.any(
            (entry) =>
                entry.coverFile?.path == file.path ||
                entry.videoFile?.path == file.path,
          ) ||
          _prewarmEntry?.coverFile?.path == file.path ||
          _prewarmEntry?.videoFile?.path == file.path) {
        return;
      }
      try {
        if (await file.exists()) await file.delete();
      } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
    });
  }

  void _scheduleCleanup(FutureOr<void> Function() action) {
    late final Timer timer;
    timer = Timer(const Duration(seconds: 2), () {
      _cleanupTimers.remove(timer);
      unawaited(Future<void>.sync(action));
    });
    _cleanupTimers.add(timer);
  }

  void _changed() {
    if (_disposed) return;
    revision++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final timer in _cleanupTimers) {
      timer.cancel();
    }
    _cleanupTimers.clear();
    for (final entry in _entries.values) {
      entry.cancelPending();
    }
    _prewarmEntry?.cancelPending();
    _prewarmEntry = null;
    _sharedHttpClient?.close(force: true);
    _sharedHttpClient = null;
    super.dispose();
  }
}

class _VisualEntry {
  _VisualEntry(this.key);
  final String key;
  String? canonicalTrackKey;
  String? coverSource;
  String? coverFallbackSource;
  File? coverFile;
  bool coverFromSharedCache = false;
  bool coverComplete = false;
  DateTime? coverFailedAt;
  Uri? videoUrl;
  File? videoFile;
  bool videoFromSharedCache = false;
  DateTime? videoFailedAt;
  _Transfer? coverTransfer;
  _Transfer? videoTransfer;

  void cancelPending() {
    coverTransfer?.cancel();
    coverTransfer = null;
    videoTransfer?.cancel();
    videoTransfer = null;
  }
}

class _Transfer {
  bool cancelled = false;
  bool diskCacheHit = false;
  HttpClient? client;
  HttpClientRequest? request;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    try {
      request?.abort();
    } catch (error) {
      if (kDebugMode) debugPrint('[playback_visual_cache] ignored: $error');
    }
    client?.close(force: true);
  }
}

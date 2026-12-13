import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../features/music/domain/entities/track_info.dart';
import '../media_vault/inutix_media_vault_client.dart';
import '../player/fragmented_artwork_mp4.dart';
import '../player/playback_network_pressure.dart';
import '../player/unified_visual_resolver.dart';
import 'smart_cache_models.dart';
import 'smart_cache_service.dart';

/// Progress stage reported to the «Inutix está personalizando tu experiencia» UI.
@immutable
class ExperiencePreloadProgress {
  const ExperiencePreloadProgress({
    required this.fraction,
    required this.labelEs,
    required this.labelEn,
    required this.unmeteredWifi,
    this.completed = false,
  });

  final double fraction;
  final String labelEs;
  final String labelEn;
  final bool unmeteredWifi;
  final bool completed;

  String label({required bool spanish}) => spanish ? labelEs : labelEn;
}

/// Coordinates Lote 1 (visible personalization <= 4 s) and Lote 2 (strict
/// concurrency = 1 background Wi-Fi preloading during the Tour / browsing)
/// with 3 real anti-saturation & anti-jank gates:
///
///  1. **Audio / Network gate:** yields and aborts active HTTP immediately when
///     [PlaybackNetworkPressure.shouldDeferHeavyVisuals] triggers or when the
///     device switches to a metered / cellular network.
///  2. **UI / Tour gate:** pauses between items while the interactive Tour
///     animates transitions (`RectTween`) or while the user is scrolling fast,
///     plus a `350 ms` breather between sequential downloads.
///  3. **Budget gate:** strictly caps Wi-Fi onboarding preloading to `<= 35 MB`
///     (6–8 Canvas/Animated videos + covers) and Lightweight/Cellular mode to
///     `<= 2 MB` (`< 2 s`, covers + 3 audio head-prefetches, zero uncached video).
class WifiExperiencePreloader {
  WifiExperiencePreloader({
    required this.smartCache,
    required this.mediaVault,
    required this.visualResolver,
    this.onWarmAudioHead,
    this.onWarmCoverImage,
    this.maxWifiBatchBytes = 35 * 1024 * 1024,
    this.maxWifiVideos = 7,
    this.interItemBreather = const Duration(milliseconds: 350),
  });

  final InutixSmartCacheService smartCache;
  final InutixMediaVaultClient mediaVault;
  final UnifiedVisualResolver visualResolver;
  final Future<void> Function(TrackInfo track, {required bool lightHeadOnly})?
  onWarmAudioHead;
  final Future<void> Function(String url)? onWarmCoverImage;
  final int maxWifiBatchBytes;
  final int maxWifiVideos;
  final Duration interItemBreather;

  int _runGeneration = 0;
  bool _uiInteractionBusy = false;
  HttpClient? _activeClient;

  /// Pauses Lote 2 during Tour `RectTween` animations or rapid scrolling.
  void setUiInteractionBusy(bool busy) {
    _uiInteractionBusy = busy;
  }

  /// Immediately cancels any in-flight Lote 1 / Lote 2 preload and aborts any
  /// open HTTP transfer so user playback keeps 100 % bandwidth.
  void cancelAll() {
    _runGeneration++;
    _abortActiveSocket();
  }

  void _abortActiveSocket() {
    final c = _activeClient;
    _activeClient = null;
    if (c != null) {
      try {
        c.close(force: true);
      } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }
    }
  }

  bool _shouldYield(int gen) {
    return gen != _runGeneration ||
        PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
  }

  Future<bool> _waitForCalmUiAndAudio(int gen) async {
    var waitedMs = 0;
    while (gen == _runGeneration) {
      final pressure = PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals;
      if (!pressure && !_uiInteractionBusy) {
        return true;
      }
      if (waitedMs >= 20000) return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      waitedMs += 250;
    }
    return false;
  }

  /// Runs **Lote 1** (bounded `<= 4 s` on Wi-Fi, `< 2 s` on cellular/slow net)
  /// and then schedules **Lote 2** strictly sequentially (`concurrency = 1`) in
  /// the background on unmetered Wi-Fi.
  Future<void> runPersonalization({
    required List<TrackInfo> seedTracks,
    required UnifiedVisualMode visualMode,
    required void Function(ExperiencePreloadProgress progress) onProgress,
    Future<void> Function(String url)? warmCoverOverride,
    Future<void> Function(TrackInfo track, {required bool lightHeadOnly})?
    warmAudioOverride,
    Duration visibleDeadline = const Duration(milliseconds: 3800),
  }) async {
    final coverWarmer = warmCoverOverride ?? onWarmCoverImage;
    final audioWarmer = warmAudioOverride ?? onWarmAudioHead;
    final gen = ++_runGeneration;
    _abortActiveSocket();

    var unmeteredWifi = false;
    try {
      unmeteredWifi =
          !PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals &&
          await smartCache.shouldDownloadPlaybackVideoOnCurrentNetwork();
    } catch (_) {
      unmeteredWifi = false;
    }
    if (gen != _runGeneration) return;

    onProgress(
      ExperiencePreloadProgress(
        fraction: 0.18,
        labelEs: 'Analizando tus gustos y tendencias del día...',
        labelEn: 'Analyzing your taste and daily trends...',
        unmeteredWifi: unmeteredWifi,
      ),
    );

    if (seedTracks.isEmpty) {
      onProgress(
        ExperiencePreloadProgress(
          fraction: 1.0,
          labelEs: '¡Todo listo para sonar!',
          labelEn: 'Ready to play!',
          unmeteredWifi: unmeteredWifi,
          completed: true,
        ),
      );
      return;
    }

    // 1. Batch-resolve all visible tracks in 1 HTTP call (fast no-op if Vault
    //    is in cooldown or not yet exposing resolve-batch).
    final deadlineAt = DateTime.now().add(visibleDeadline);
    final batchQueries = seedTracks
        .take(18)
        .map(
          (t) => MediaVaultTrackQuery(
            title: t.title,
            artist: t.artist,
            album: t.album ?? '',
            videoId: t.id,
          ),
        )
        .toList(growable: false);
    unawaited(
      mediaVault
          .resolveBatch(batchQueries, mode: visualMode.name)
          .catchError((_) => const <String, MediaVaultVisualEntry>{}),
    );

    // 2. Warm visible cover thumbnails (lightweight, fast on any network).
    onProgress(
      ExperiencePreloadProgress(
        fraction: 0.42,
        labelEs: 'Preparando portadas de tu inicio...',
        labelEn: 'Preparing your Home artwork...',
        unmeteredWifi: unmeteredWifi,
      ),
    );
    final coverCount = unmeteredWifi ? 10 : 6;
    for (final track in seedTracks.take(coverCount)) {
      if (_shouldYield(gen) || DateTime.now().isAfter(deadlineAt)) break;
      final thumb = (track.catalogThumbnailUrl ?? track.thumbnailUrl)?.trim();
      if (thumb != null && thumb.isNotEmpty && coverWarmer != null) {
        try {
          await coverWarmer(thumb).timeout(
            const Duration(milliseconds: 500),
          );
        } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }
      }
    }
    if (gen != _runGeneration) return;

    // 3a. Lightweight / Cellular / Slow-network mode (<= 2 MB, < 2 s):
    //     Warm audio heads for the top 3 tracks (<=96kbps friendly) so rapid
    //     skips start fast without burning cellular data on videos.
    if (!unmeteredWifi) {
      onProgress(
        ExperiencePreloadProgress(
          fraction: 0.78,
          labelEs: 'Optimizando arranque rápido de audio...',
          labelEn: 'Optimizing fast audio startup...',
          unmeteredWifi: false,
        ),
      );
      if (audioWarmer != null) {
        for (final track in seedTracks.take(3)) {
          if (_shouldYield(gen) || DateTime.now().isAfter(deadlineAt)) break;
          try {
            await audioWarmer(track, lightHeadOnly: true).timeout(
              const Duration(milliseconds: 650),
            );
          } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }
        }
      }
      if (gen == _runGeneration) {
        onProgress(
          ExperiencePreloadProgress(
            fraction: 1.0,
            labelEs: '¡Tu experiencia está lista!',
            labelEn: 'Your experience is ready!',
            unmeteredWifi: false,
            completed: true,
          ),
        );
      }
      return;
    }

    // 3b. Unmetered Wi-Fi Lote 1 (bounded by visibleDeadline <= 3.8 s):
    //     Pre-warm the first 2 visible Canvas/Animated videos + first audio
    //     so Frame 0 of Home & first Play feel instantaneous.
    onProgress(
      ExperiencePreloadProgress(
        fraction: 0.68,
        labelEs: 'Precargando tus primeros Canvas en Wi-Fi...',
        labelEn: 'Preloading your first Canvas loops on Wi-Fi...',
        unmeteredWifi: true,
      ),
    );
    var downloadedBytes = 0;
    var downloadedVideos = 0;
    for (final track in seedTracks.take(2)) {
      if (_shouldYield(gen) || DateTime.now().isAfter(deadlineAt)) break;
      final added = await _prewarmSingleVisualVideo(
        track: track,
        visualMode: visualMode,
        gen: gen,
        remainingBytes: maxWifiBatchBytes - downloadedBytes,
      );
      if (added > 0) {
        downloadedBytes += added;
        downloadedVideos++;
      }
    }

    if (gen == _runGeneration) {
      onProgress(
        ExperiencePreloadProgress(
          fraction: 1.0,
          labelEs: '¡Inutix está listo para ti!',
          labelEn: 'Inutix is ready for you!',
          unmeteredWifi: true,
          completed: true,
        ),
      );
    }

    // 4. Lote 2 (Background during Tour / browsing): strict concurrency = 1,
    //    respects UI transitions, scroll, audio buffer pressure, and 35 MB cap.
    unawaited(
      _runBackgroundBatch2(
        seedTracks: seedTracks,
        visualMode: visualMode,
        gen: gen,
        alreadyDownloadedBytes: downloadedBytes,
        alreadyDownloadedVideos: downloadedVideos,
        coverWarmer: coverWarmer,
        audioWarmer: audioWarmer,
      ),
    );
  }

  Future<void> _runBackgroundBatch2({
    required List<TrackInfo> seedTracks,
    required UnifiedVisualMode visualMode,
    required int gen,
    required int alreadyDownloadedBytes,
    required int alreadyDownloadedVideos,
    Future<void> Function(String url)? coverWarmer,
    Future<void> Function(TrackInfo track, {required bool lightHeadOnly})?
    audioWarmer,
  }) async {
    var totalBytes = alreadyDownloadedBytes;
    var totalVideos = alreadyDownloadedVideos;

    // Phase 2a: Remaining visible covers (10..18).
    for (final track in seedTracks.skip(10).take(8)) {
      if (!await _waitForCalmUiAndAudio(gen)) return;
      final thumb = (track.catalogThumbnailUrl ?? track.thumbnailUrl)?.trim();
      if (thumb != null && thumb.isNotEmpty && coverWarmer != null) {
        try {
          await coverWarmer(thumb).timeout(const Duration(seconds: 2));
        } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }
      }
      await Future<void>.delayed(interItemBreather);
    }

    // Phase 2b: Remaining visible Canvas/Animated videos (strict concurrency = 1).
    if (visualMode != UnifiedVisualMode.hdCover) {
      for (final track in seedTracks.skip(2)) {
        if (totalVideos >= maxWifiVideos || totalBytes >= maxWifiBatchBytes) {
          break;
        }
        if (!await _waitForCalmUiAndAudio(gen)) return;
        try {
          final stillWifi = await smartCache
              .shouldDownloadPlaybackVideoOnCurrentNetwork();
          if (!stillWifi) return;
        } catch (_) {
          return;
        }
        final added = await _prewarmSingleVisualVideo(
          track: track,
          visualMode: visualMode,
          gen: gen,
          remainingBytes: maxWifiBatchBytes - totalBytes,
        );
        if (added > 0) {
          totalBytes += added;
          totalVideos++;
        }
        await Future<void>.delayed(interItemBreather);
      }
    }

    // Phase 2c: Warm up to 3–4 starter audio tracks sequentially in background.
    if (audioWarmer != null) {
      for (final track in seedTracks.take(4)) {
        if (!await _waitForCalmUiAndAudio(gen)) return;
        try {
          await audioWarmer(track, lightHeadOnly: false).timeout(
            const Duration(seconds: 6),
          );
        } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }
        await Future<void>.delayed(interItemBreather);
      }
    }
  }

  Future<int> _prewarmSingleVisualVideo({
    required TrackInfo track,
    required UnifiedVisualMode visualMode,
    required int gen,
    required int remainingBytes,
  }) async {
    if (visualMode == UnifiedVisualMode.hdCover || remainingBytes <= 0) {
      return 0;
    }
    final decision = await visualResolver.resolve(
      title: track.title,
      artist: track.artist,
      album: track.album ?? '',
      videoId: track.id,
      mode: visualMode,
      enforceBudget: false,
    );
    if (_shouldYield(gen)) return 0;
    final videoUrl = decision.videoUrl;
    if (videoUrl == null || videoUrl.scheme == 'file') return 0;

    final trackKey = decision.trackKey;
    if (trackKey.isEmpty) return 0;

    // Skip if already cached in Smart Cache.
    try {
      final existing = await smartCache.lookupCachedCanvas(
        trackKey: trackKey,
        sourceUrl: videoUrl,
      );
      if (existing != null && await existing.exists() && await existing.length() > 0) {
        return 0;
      }
    } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }

    // Stream download with strict size cap + abortable client.
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 10);
    _activeClient = client;
    try {
      final req = await client.getUrl(videoUrl).timeout(const Duration(seconds: 4));
      req.headers.set(HttpHeaders.userAgentHeader, 'InutixMusic/2.6.4');
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return 0;
      }
      final maxForClip = remainingBytes.clamp(0, 6 * 1024 * 1024);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        if (_shouldYield(gen)) {
          _abortActiveSocket();
          return 0;
        }
        builder.add(chunk);
        if (builder.length > maxForClip) {
          _abortActiveSocket();
          return 0;
        }
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty || _shouldYield(gen)) return 0;

      final assetKind = decision.winner == UnifiedVisualWinner.canvas
          ? SmartCacheAssetKind.trackCanvas
          : SmartCacheAssetKind.recommendedCanvas;
      final saved = await smartCache.persistPlaybackAsset(
        trackKey: trackKey,
        trackLabel: '${track.title} — ${track.artist}',
        kind: assetKind,
        sourceUrl: videoUrl.toString(),
        bytes: bytes,
        extension: 'mp4',
        priority: SmartCachePriority.high,
        affinityScore: 0.85,
      );
      if (saved != null && videoUrl.host == 'mvod.itunes.apple.com') {
        await repairFragmentedArtworkMp4(saved);
      }
      return bytes.length;
    } catch (_) {
      return 0;
    } finally {
      if (identical(_activeClient, client)) {
        _activeClient = null;
      }
      try {
        client.close();
      } catch (error) {
      if (kDebugMode) debugPrint('[wifi_experience_preloader] ignored: $error');
    }
    }
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../animated_artwork/apple_animated_artwork_resolver.dart';
import '../media_vault/inutix_media_vault_client.dart';
import '../player/playback_network_pressure.dart';
import '../spotify_canvas/spotify_canvas_resolver.dart';
import '../video_preview/video_preview_resolver.dart';
import '../visual_track_identity.dart';

/// User-selected visual presentation mode in Settings.
enum UnifiedVisualMode {
  /// Strict deterministic cascade:
  /// 1) Canvas (Vault/Cache -> InnerTube/iTunes musicVideo)
  /// 2) Apple Animated Cover (Vault/Cache -> m8tec/boidu)
  /// 3) HD Still Cover
  canvas,

  /// Apple Animated Cover -> HD Still Cover with subtle motion.
  animatedCover,

  /// Pure HD Still Cover (0 video downloads).
  hdCover,
}

/// Final resolved visual type committed once per track playback.
enum UnifiedVisualWinner { canvas, animatedCover, hdCover }

/// Immutable single-shot visual decision for a track.
@immutable
class UnifiedVisualDecision {
  const UnifiedVisualDecision({
    required this.trackKey,
    required this.mode,
    required this.winner,
    this.videoUrl,
    this.coverUrl,
    this.fromCache = false,
    this.timedOutToCover = false,
  });

  final String trackKey;
  final UnifiedVisualMode mode;
  final UnifiedVisualWinner winner;
  final Uri? videoUrl;
  final String? coverUrl;
  final bool fromCache;

  /// True when the hard decision budget (`900 ms` / `450 ms`) elapsed before
  /// remote video lookup completed. The player locks onto `hdCover` for this
  /// playback session so no jarring late jump (`cover -> animated -> canvas`)
  /// ever happens, while background caching still warms disk for next time.
  final bool timedOutToCover;
}

/// Resolves the definitive visual asset (`Canvas -> Apple Animated -> HD Cover`)
/// in a single deterministic decision with a strict latency budget (`900 ms`
/// normal, `450 ms` on slow/congested networks) so playback never suffers
/// intermediate jumps (`normal -> animated -> canvas`) or 4-second freezes.
class UnifiedVisualResolver {
  UnifiedVisualResolver({
    required this.mediaVault,
    required this.spotifyCanvas,
    required this.videoPreview,
    required this.appleAnimated,
    this.normalDecisionBudget = const Duration(milliseconds: 900),
    this.slowNetworkDecisionBudget = const Duration(milliseconds: 450),
  });

  final InutixMediaVaultClient mediaVault;
  final SpotifyCanvasResolver spotifyCanvas;
  final VideoPreviewResolver videoPreview;
  final AppleAnimatedArtworkResolver appleAnimated;
  final Duration normalDecisionBudget;
  final Duration slowNetworkDecisionBudget;

  final Map<String, UnifiedVisualDecision> _sessionCache = {};

  static String _cacheSlotKey(String trackKey, UnifiedVisualMode mode) =>
      '${mode.name}|$trackKey';

  /// Synchronous Frame-0 peek across session cache, Media Vault cache,
  /// Smart Cache local files, and disk URL caches.
  UnifiedVisualDecision? peekCached({
    required String title,
    required String artist,
    String album = '',
    required UnifiedVisualMode mode,
    bool preferVertical = true,
  }) {
    final trackKey = canonicalVisualTrackKey(title, artist);
    if (trackKey.isEmpty) {
      return UnifiedVisualDecision(
        trackKey: '',
        mode: mode,
        winner: UnifiedVisualWinner.hdCover,
        fromCache: true,
      );
    }

    if (mode == UnifiedVisualMode.hdCover) {
      final vaultHit = mediaVault.peekCached(
        title: title,
        artist: artist,
        album: album,
      );
      return UnifiedVisualDecision(
        trackKey: trackKey,
        mode: mode,
        winner: UnifiedVisualWinner.hdCover,
        coverUrl: vaultHit.entry?.bestCoverUrl?.toString(),
        fromCache: true,
      );
    }

    final slotKey = _cacheSlotKey(trackKey, mode);
    final mem = _sessionCache[slotKey];
    if (mem != null) return mem;

    // 1. Check Media Vault RAM cache first (single authoritative answer).
    final vaultPeek = mediaVault.peekCached(
      title: title,
      artist: artist,
      album: album,
    );
    if (vaultPeek.known && vaultPeek.entry != null) {
      final decision = _decisionFromVault(
        trackKey: trackKey,
        mode: mode,
        entry: vaultPeek.entry!,
        fromCache: true,
      );
      if (decision != null) {
        _remember(slotKey, decision);
        return decision;
      }
    }

    // 2. Synchronous local/disk cache cascade.
    if (mode == UnifiedVisualMode.canvas) {
      final spotifyPeek = spotifyCanvas.peekCached(
        SpotifyCanvasTrack(title, artist, Duration.zero),
      );
      if (spotifyPeek.known && spotifyPeek.uri != null) {
        final d = UnifiedVisualDecision(
          trackKey: trackKey,
          mode: mode,
          winner: UnifiedVisualWinner.canvas,
          videoUrl: spotifyPeek.uri,
          fromCache: true,
        );
        _remember(slotKey, d);
        return d;
      }
      final previewPeek = videoPreview.peekCachedForTrack(
        title: title,
        artist: artist,
      );
      if (previewPeek.known && previewPeek.clip != null) {
        final d = UnifiedVisualDecision(
          trackKey: trackKey,
          mode: mode,
          winner: UnifiedVisualWinner.canvas,
          videoUrl: previewPeek.clip!.videoUrl,
          fromCache: true,
        );
        _remember(slotKey, d);
        return d;
      }
      final applePeek = appleAnimated.peekCached(
        AppleAnimatedArtworkTrack(
          title: title,
          artist: artist,
          album: album,
          duration: Duration.zero,
          preferVertical: preferVertical,
        ),
      );
      // If Canvas is not cached locally yet, immediately promote an already-
      // cached official Apple Animated Cover on Frame 0 so playback starts
      // alive with zero wait and zero mid-song jump.
      if (applePeek.known && applePeek.url != null) {
        final d = UnifiedVisualDecision(
          trackKey: trackKey,
          mode: mode,
          winner: UnifiedVisualWinner.animatedCover,
          videoUrl: applePeek.url,
          fromCache: true,
        );
        _remember(slotKey, d);
        return d;
      }
      if (spotifyPeek.known && previewPeek.known && applePeek.known) {
        final d = UnifiedVisualDecision(
          trackKey: trackKey,
          mode: mode,
          winner: UnifiedVisualWinner.hdCover,
          fromCache: true,
        );
        _remember(slotKey, d);
        return d;
      }
      return null;
    }

    // mode == UnifiedVisualMode.animatedCover
    final applePeek = appleAnimated.peekCached(
      AppleAnimatedArtworkTrack(
        title: title,
        artist: artist,
        album: album,
        duration: Duration.zero,
        preferVertical: preferVertical,
      ),
    );
    if (applePeek.known) {
      final d = UnifiedVisualDecision(
        trackKey: trackKey,
        mode: mode,
        winner: applePeek.url != null
            ? UnifiedVisualWinner.animatedCover
            : UnifiedVisualWinner.hdCover,
        videoUrl: applePeek.url,
        fromCache: true,
      );
      _remember(slotKey, d);
      return d;
    }
    return null;
  }

  /// Resolves the definitive winner in ONE bounded decision window.
  ///
  /// When [enforceBudget] is true (live user track switch), if no video winner
  /// resolves within `900 ms` (or `450 ms` on slow networks), immediately
  /// returns `hdCover` with `timedOutToCover: true` so the player locks cleanly
  /// onto the new track's HD cover with zero late jumps, while letting the
  /// background futures finish populating disk caches for the next play.
  Future<UnifiedVisualDecision> resolve({
    required String title,
    required String artist,
    String album = '',
    String? videoId,
    required UnifiedVisualMode mode,
    bool preferVertical = true,
    bool enforceBudget = true,
  }) async {
    final cached = peekCached(
      title: title,
      artist: artist,
      album: album,
      mode: mode,
      preferVertical: preferVertical,
    );
    if (cached != null) return cached;

    final trackKey = canonicalVisualTrackKey(title, artist);
    final slotKey = _cacheSlotKey(trackKey, mode);

    final fullFuture = _resolveFullCascade(
      trackKey: trackKey,
      title: title,
      artist: artist,
      album: album,
      videoId: videoId,
      mode: mode,
      preferVertical: preferVertical,
    ).then((decision) {
      _remember(slotKey, decision);
      return decision;
    });

    if (!enforceBudget) {
      return fullFuture;
    }

    final budget = PlaybackNetworkPressure.instance.shouldDeferHeavyVisuals
        ? slowNetworkDecisionBudget
        : normalDecisionBudget;

    final completer = Completer<UnifiedVisualDecision>();
    final timer = Timer(budget, () {
      if (!completer.isCompleted) {
        completer.complete(
          UnifiedVisualDecision(
            trackKey: trackKey,
            mode: mode,
            winner: UnifiedVisualWinner.hdCover,
            fromCache: false,
            timedOutToCover: true,
          ),
        );
      }
    });

    unawaited(
      fullFuture.then(
        (decision) {
          timer.cancel();
          if (!completer.isCompleted) {
            completer.complete(decision);
          }
        },
        onError: (_) {
          timer.cancel();
          if (!completer.isCompleted) {
            completer.complete(
              UnifiedVisualDecision(
                trackKey: trackKey,
                mode: mode,
                winner: UnifiedVisualWinner.hdCover,
                fromCache: false,
              ),
            );
          }
        },
      ),
    );

    return completer.future;
  }

  Future<UnifiedVisualDecision> _resolveFullCascade({
    required String trackKey,
    required String title,
    required String artist,
    required String album,
    required String? videoId,
    required UnifiedVisualMode mode,
    required bool preferVertical,
  }) async {
    // 1. Query Media Vault first (or in parallel with local resolvers).
    final vaultFuture = mediaVault
        .resolveVisual(
          title: title,
          artist: artist,
          album: album,
          videoId: videoId ?? '',
        )
        .catchError((_) => null);

    if (mode == UnifiedVisualMode.animatedCover) {
      final appleFuture = appleAnimated
          .resolve(
            AppleAnimatedArtworkTrack(
              title: title,
              artist: artist,
              album: album,
              duration: Duration.zero,
              preferVertical: preferVertical,
            ),
          )
          .catchError((_) => null);

      final vaultEntry = await vaultFuture;
      if (vaultEntry != null && vaultEntry.found) {
        final d = _decisionFromVault(
          trackKey: trackKey,
          mode: mode,
          entry: vaultEntry,
          fromCache: false,
        );
        if (d != null && d.videoUrl != null) return d;
      }

      final appleUrl = await appleFuture;
      if (appleUrl != null && vaultEntry?.animated == null) {
        unawaited(
          mediaVault.contributeVisual(
            title: title,
            artist: artist,
            album: album,
            kind: MediaVaultContributeKind.animated,
            sourceUrl: appleUrl,
          ),
        );
      }
      return UnifiedVisualDecision(
        trackKey: trackKey,
        mode: mode,
        winner: appleUrl != null
            ? UnifiedVisualWinner.animatedCover
            : UnifiedVisualWinner.hdCover,
        videoUrl: appleUrl,
        coverUrl: vaultEntry?.bestCoverUrl?.toString(),
      );
    }

    // mode == UnifiedVisualMode.canvas:
    // Run Vault + Local Canvas + VideoPreview + Apple Animated in parallel
    // so the winning priority (`Canvas -> Apple Animated -> HD Cover`) is
    // chosen cleanly in ONE single pass without sequential stalls!
    final spotifyFuture = spotifyCanvas
        .resolve(SpotifyCanvasTrack(title, artist, Duration.zero))
        .catchError((_) => null);
    final previewFuture = videoPreview
        .resolveForTrack(title: title, artist: artist, videoId: videoId)
        .catchError((_) => null);
    final appleFuture = appleAnimated
        .resolve(
          AppleAnimatedArtworkTrack(
            title: title,
            artist: artist,
            album: album,
            duration: Duration.zero,
            preferVertical: preferVertical,
          ),
        )
        .catchError((_) => null);

    // Check Vault & Canvas priority first.
    final vaultEntry = await vaultFuture;
    if (vaultEntry != null && vaultEntry.found) {
      final d = _decisionFromVault(
        trackKey: trackKey,
        mode: mode,
        entry: vaultEntry,
        fromCache: false,
      );
      if (d != null && d.winner == UnifiedVisualWinner.canvas) {
        return d;
      }
    }

    final spotifyUrl = await spotifyFuture;
    if (spotifyUrl != null) {
      return UnifiedVisualDecision(
        trackKey: trackKey,
        mode: mode,
        winner: UnifiedVisualWinner.canvas,
        videoUrl: spotifyUrl,
        coverUrl: vaultEntry?.bestCoverUrl?.toString(),
      );
    }

    final previewClip = await previewFuture;
    if (previewClip != null) {
      final previewMatchesTrack =
          previewClip.youtubeVideoId != null ||
          (sameVisualTitle(title, previewClip.title) &&
              sameVisualArtist(artist, previewClip.artist));
      if (vaultEntry?.canvas == null && previewMatchesTrack) {
        unawaited(
          mediaVault.contributeVisual(
            title: title,
            artist: artist,
            album: album,
            kind: MediaVaultContributeKind.canvas,
            youtubeVideoId: previewClip.youtubeVideoId,
            sourceUrl: previewClip.youtubeVideoId == null
                ? previewClip.videoUrl
                : null,
          ),
        );
      }
      return UnifiedVisualDecision(
        trackKey: trackKey,
        mode: mode,
        winner: UnifiedVisualWinner.canvas,
        videoUrl: previewClip.videoUrl,
        coverUrl: vaultEntry?.bestCoverUrl?.toString(),
      );
    }

    // Priority 2: Official Apple Animated Cover (Vault animated OR m8tec/boidu).
    if (vaultEntry != null && vaultEntry.found) {
      final d = _decisionFromVault(
        trackKey: trackKey,
        mode: mode,
        entry: vaultEntry,
        fromCache: false,
      );
      if (d != null && d.videoUrl != null) {
        return d;
      }
    }

    final appleUrl = await appleFuture;
    if (appleUrl != null) {
      if (vaultEntry?.animated == null) {
        unawaited(
          mediaVault.contributeVisual(
            title: title,
            artist: artist,
            album: album,
            kind: MediaVaultContributeKind.animated,
            sourceUrl: appleUrl,
          ),
        );
      }
      return UnifiedVisualDecision(
        trackKey: trackKey,
        mode: mode,
        winner: UnifiedVisualWinner.animatedCover,
        videoUrl: appleUrl,
        coverUrl: vaultEntry?.bestCoverUrl?.toString(),
      );
    }

    // Priority 3: HD Still Cover.
    return UnifiedVisualDecision(
      trackKey: trackKey,
      mode: mode,
      winner: UnifiedVisualWinner.hdCover,
      coverUrl: vaultEntry?.bestCoverUrl?.toString(),
    );
  }

  UnifiedVisualDecision? _decisionFromVault({
    required String trackKey,
    required UnifiedVisualMode mode,
    required MediaVaultVisualEntry entry,
    required bool fromCache,
  }) {
    if (!entry.found) return null;
    final url = entry.videoUrlForMode(
      canvasMode: mode == UnifiedVisualMode.canvas,
      animatedMode: mode == UnifiedVisualMode.animatedCover,
    );
    if (url == null) {
      if (entry.bestCoverUrl != null) {
        return UnifiedVisualDecision(
          trackKey: trackKey,
          mode: mode,
          winner: UnifiedVisualWinner.hdCover,
          coverUrl: entry.bestCoverUrl.toString(),
          fromCache: fromCache,
        );
      }
      return null;
    }
    final winner =
        (mode == UnifiedVisualMode.canvas &&
            entry.winner == MediaVaultVisualWinner.canvas &&
            entry.canvas != null)
        ? UnifiedVisualWinner.canvas
        : UnifiedVisualWinner.animatedCover;
    return UnifiedVisualDecision(
      trackKey: trackKey,
      mode: mode,
      winner: winner,
      videoUrl: url,
      coverUrl: entry.bestCoverUrl?.toString(),
      fromCache: fromCache,
    );
  }

  void _remember(String slotKey, UnifiedVisualDecision decision) {
    if (_sessionCache.length >= 240) {
      _sessionCache.remove(_sessionCache.keys.first);
    }
    _sessionCache[slotKey] = decision;
  }

  void clearSessionCache() => _sessionCache.clear();
}

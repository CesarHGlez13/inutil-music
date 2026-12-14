import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../services/player/playback_network_pressure.dart';
import '../../../../services/spotify_canvas/spotify_canvas_resolver.dart';
import 'smart_cache_provider.dart';
import 'taste_profile_provider.dart';

final spotifyCanvasResolverProvider = Provider<SpotifyCanvasResolver>(
  (ref) => SpotifyCanvasResolver(
    smartCache: ref.read(inutixSmartCacheProvider),
  ),
);

final spotifyCanvasUrlProvider = FutureProvider.autoDispose
    .family<Uri?, SpotifyCanvasTrack>((ref, track) async {
      if (track.duration <= Duration.zero) {
        // Native desktop decoders may publish title/artist before duration,
        // or never report duration for some streams. Allow the latter too,
        // while avoiding two requests when metadata arrives during startup.
        final ready = Completer<void>();
        final timer = Timer(const Duration(milliseconds: 400), ready.complete);
        ref.onDispose(() {
          timer.cancel();
          if (!ready.isCompleted) ready.complete();
        });
        await ready.future;
        if (!ref.mounted) return null;
      }

      // 1. Try local Smart Cache first via SpotifyCanvasResolver, then cached
      //    Inutix Media Vault (`canvas` blob), preserving zero-latency hits.
      final resolver = ref.read(spotifyCanvasResolverProvider);
      final localPeek = resolver.peekCached(track);
      if (localPeek.known && localPeek.uri != null) {
        return localPeek.uri;
      }

      final vault = ref.read(inutixMediaVaultClientProvider);
      final vaultPeek = vault.peekCached(
        title: track.title,
        artist: track.artist,
      );
      if (vaultPeek.entry?.canvas?.url != null) {
        return vaultPeek.entry!.canvas!.url;
      }

      // On cellular data, wait briefly so rapid skips never fire Canvas /
      // Media Vault HTTP requests for songs the user immediately skips past.
      if (!AppPlatform.isFlutterTest &&
          PlaybackNetworkPressure.instance.isMobileData) {
        final settle = Completer<void>();
        final settleTimer = Timer(const Duration(milliseconds: 1400), () {
          if (!settle.isCompleted) settle.complete();
        });
        ref.onDispose(() {
          settleTimer.cancel();
          if (!settle.isCompleted) settle.complete();
        });
        await settle.future;
        if (!ref.mounted) return null;
      }

      try {
        final vaultEntry = await vault.resolveVisual(
          title: track.title,
          artist: track.artist,
        );
        if (vaultEntry?.canvas?.url != null) {
          return vaultEntry!.canvas!.url;
        }
      } catch (_) {}
      if (!ref.mounted) return null;

      return resolver.resolve(track);
    });

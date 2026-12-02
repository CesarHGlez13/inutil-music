import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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

      // 1. Try local Smart Cache first via SpotifyCanvasResolver, then private
      //    Inutix Media Vault (`canvas` blob), preserving zero-latency offline hits.
      final resolver = ref.read(spotifyCanvasResolverProvider);
      final localPeek = resolver.peekCached(track);
      if (localPeek.known && localPeek.uri != null) {
        return localPeek.uri;
      }

      final vault = ref.read(inutixMediaVaultClientProvider);
      try {
        final vaultEntry = await vault.resolveVisual(
          title: track.title,
          artist: track.artist,
        );
        if (vaultEntry?.canvas?.url != null) {
          return vaultEntry!.canvas!.url;
        }
      } catch (_) {}

      return resolver.resolve(track);
    });

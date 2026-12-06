import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';
import 'taste_profile_provider.dart';

/// Shared singleton [AppleAnimatedArtworkResolver] across PlayerPanel,
/// HomeMiniCanvasShelf, and InutixSmartCache so all three share the exact same
/// in-memory cache, in-flight deduplication, keep-alive connection pool, and
/// persistent disk URL cache.
final appleAnimatedArtworkResolverProvider =
    Provider<AppleAnimatedArtworkResolver>(
      (ref) => AppleAnimatedArtworkResolver()..warmupDiskCache(),
    );

/// Duration-free lookup key for Apple Music animated artwork so arrival of the
/// real audio duration (0ms -> 2:56) never invalidates the Riverpod family
/// provider or flashes `AsyncLoading()`.
typedef AppleAnimatedArtworkQuery = ({
  String title,
  String artist,
  String album,
  bool preferVertical,
});

/// Lookup key for album-level animated artwork (shared across all tracks of an
/// album and rendered directly on album detail headers).
typedef AlbumAnimatedArtworkQuery = ({String album, String artist});

/// Duration-free, album-free lookup key for Apple/iTunes 1200x1200 high-res
/// cover upgrades.
typedef AppleHighResCoverQuery = ({String title, String artist});

final appleAnimatedArtworkUrlProvider = FutureProvider.autoDispose
    .family<Uri?, AppleAnimatedArtworkQuery>((ref, query) async {
      // 1. Private Inutix Media Vault first (supports track_key + album_key).
      //    Fast 0 ms no-op when unauthenticated or circuit-open.
      final vault = ref.read(inutixMediaVaultClientProvider);
      try {
        final vaultEntry = await vault.resolveVisual(
          title: query.title,
          artist: query.artist,
          album: query.album,
        );
        final vaultUrl = vaultEntry?.videoUrlForMode(
          canvasMode: false,
          animatedMode: true,
        );
        if (vaultUrl != null) return vaultUrl;
      } catch (_) {}

      // 2. Fallback to live Apple Music animated artwork resolver (m8tec/boidu).
      return ref
          .read(appleAnimatedArtworkResolverProvider)
          .resolve(
            AppleAnimatedArtworkTrack(
              title: query.title,
              artist: query.artist,
              album: query.album,
              duration: Duration.zero,
              preferVertical: query.preferVertical,
            ),
          );
    });

/// Resolves an album's animated cover: queries Inutix Media Vault by
/// `album_key` (`album|primary_artist`) first, falling back to live Apple
/// Music animated artwork when the Vault has no entry yet.
final albumAnimatedArtworkUrlProvider = FutureProvider.autoDispose
    .family<Uri?, AlbumAnimatedArtworkQuery>((ref, query) async {
      final album = query.album.trim();
      final artist = query.artist.trim();
      if (album.isEmpty || artist.isEmpty) return null;

      final vault = ref.read(inutixMediaVaultClientProvider);
      try {
        final vaultEntry = await vault.resolveAlbumVisual(
          album: album,
          artist: artist,
        );
        final vaultUrl = vaultEntry?.videoUrlForMode(
          canvasMode: false,
          animatedMode: true,
        );
        if (vaultUrl != null) return vaultUrl;
      } catch (_) {}

      return ref
          .read(appleAnimatedArtworkResolverProvider)
          .resolve(
            AppleAnimatedArtworkTrack(
              title: album,
              artist: artist,
              album: album,
              duration: Duration.zero,
              preferVertical: false,
            ),
          );
    });

final appleHighResCoverUrlProvider = FutureProvider.autoDispose
    .family<String?, AppleHighResCoverQuery>((ref, query) async {
      final vault = ref.read(inutixMediaVaultClientProvider);
      final cachedVault = vault.peekCached(
        title: query.title,
        artist: query.artist,
      );
      final vaultCover = cachedVault.entry?.bestCoverUrl?.toString();
      if (vaultCover != null && vaultCover.isNotEmpty) return vaultCover;

      return ref
          .read(appleAnimatedArtworkResolverProvider)
          .resolveHighResCover(
            AppleAnimatedArtworkTrack(
              title: query.title,
              artist: query.artist,
              album: '',
              duration: Duration.zero,
              preferVertical: false,
            ),
          );
    });

/// Monotonic counter incremented whenever the user explicitly taps "Cargar"
/// in the player visual menu to unlock any previous cover-fallback lock and
/// retry fetching/downloading Canvas or official Apple Animated Cover videos.
class PlayerVisualForceReloadNonce extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final playerVisualForceReloadNonceProvider =
    NotifierProvider<PlayerVisualForceReloadNonce, int>(
      PlayerVisualForceReloadNonce.new,
    );

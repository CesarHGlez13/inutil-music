import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/animated_artwork/apple_animated_artwork_resolver.dart';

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

/// Duration-free, album-free lookup key for Apple/iTunes 1200x1200 high-res
/// cover upgrades.
typedef AppleHighResCoverQuery = ({String title, String artist});

final appleAnimatedArtworkUrlProvider = FutureProvider.autoDispose
    .family<Uri?, AppleAnimatedArtworkQuery>(
      (ref, query) => ref
          .read(appleAnimatedArtworkResolverProvider)
          .resolve(
            AppleAnimatedArtworkTrack(
              title: query.title,
              artist: query.artist,
              album: query.album,
              duration: Duration.zero,
              preferVertical: query.preferVertical,
            ),
          ),
    );

final appleHighResCoverUrlProvider = FutureProvider.autoDispose
    .family<String?, AppleHighResCoverQuery>(
      (ref, query) => ref
          .read(appleAnimatedArtworkResolverProvider)
          .resolveHighResCover(
            AppleAnimatedArtworkTrack(
              title: query.title,
              artist: query.artist,
              album: '',
              duration: Duration.zero,
              preferVertical: false,
            ),
          ),
    );

import 'package:flutter_riverpod/legacy.dart';

import '../../../../services/player/playback_visual_cache.dart';
import 'smart_cache_provider.dart';

final playbackVisualCacheProvider = ChangeNotifierProvider<PlaybackVisualCache>(
  (ref) {
    final smartCache = ref.read(inutixSmartCacheProvider);
    return PlaybackVisualCache(smartCache: smartCache);
  },
);

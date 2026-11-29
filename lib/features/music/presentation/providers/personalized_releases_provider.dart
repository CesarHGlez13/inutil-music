import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../services/recommendations/algorithm_control_settings.dart';
import '../../../../services/recommendations/personalized_releases_service.dart';
import 'music_providers.dart';
import 'subscribed_artists_controller.dart';

final personalizedReleasesServiceProvider = Provider<PersonalizedReleasesService>(
  (ref) {
    final search = ref.watch(youtubeMusicSearchProvider);
    return PersonalizedReleasesService(
      catalog: InnerTubePersonalizedReleasesCatalog(search: search),
    );
  },
);

final personalizedReleasesProvider =
    AsyncNotifierProvider<
      PersonalizedReleasesController,
      PersonalizedReleasesFeed
    >(PersonalizedReleasesController.new);

class PersonalizedReleasesController
    extends AsyncNotifier<PersonalizedReleasesFeed> {
  @override
  Future<PersonalizedReleasesFeed> build() async {
    if (AppPlatform.isFlutterTest) {
      return PersonalizedReleasesFeed.empty;
    }
    final algorithmControl = ref.watch(
      settingsControllerProvider.select(
        (s) => s.asData?.value.algorithmControl ?? AlgorithmControlSettings.defaults,
      ),
    );
    if (algorithmControl.algorithmDisabled) {
      return PersonalizedReleasesFeed.empty;
    }
    return _fetch(algorithmControl: algorithmControl, forceNetwork: false);
  }

  Future<void> refresh({bool forceNetwork = true}) async {
    if (AppPlatform.isFlutterTest) return;
    final algorithmControl =
        ref.read(settingsControllerProvider).asData?.value.algorithmControl ??
        AlgorithmControlSettings.defaults;
    if (algorithmControl.algorithmDisabled) {
      state = AsyncData(PersonalizedReleasesFeed.empty);
      return;
    }
    final previous = state.asData?.value;
    try {
      final fresh = await _fetch(
        algorithmControl: algorithmControl,
        forceNetwork: forceNetwork,
      );
      state = AsyncData(fresh.isNotEmpty ? fresh : (previous ?? fresh));
    } catch (_) {
      if (previous != null) {
        state = AsyncData(previous);
      }
    }
  }

  Future<PersonalizedReleasesFeed> _fetch({
    required AlgorithmControlSettings algorithmControl,
    required bool forceNetwork,
  }) async {
    final service = ref.read(personalizedReleasesServiceProvider);
    final db = ref.read(databaseServiceProvider);
    final subscribed =
        ref.read(subscribedArtistsProvider).asData?.value ?? const [];
    final subscribedTuples = subscribed
        .map((a) => (name: a.name, browseId: a.browseId as String?))
        .toList(growable: false);
    return service.loadFromDatabase(
      database: db,
      subscribedArtists: subscribedTuples,
      algorithmControl: algorithmControl,
      forceNetwork: forceNetwork,
    );
  }
}

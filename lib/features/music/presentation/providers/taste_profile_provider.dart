import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/firebase/firebase_auth_service.dart';
import '../../../../services/media_vault/inutix_media_vault_client.dart';
import '../../../../services/player/unified_visual_resolver.dart';
import '../../domain/entities/track_info.dart';
import 'apple_animated_artwork_provider.dart';
import 'music_providers.dart';
import 'spotify_canvas_provider.dart';
import 'video_preview_provider.dart';

/// Curated editorial music genre option shown in the visual Taste Picker.
@immutable
class TasteGenreOption {
  const TasteGenreOption({
    required this.id,
    required this.labelEs,
    required this.labelEn,
    required this.icon,
    required this.accentColor,
    required this.searchQuery,
    required this.suggestedArtists,
  });

  final String id;
  final String labelEs;
  final String labelEn;
  final IconData icon;
  final Color accentColor;
  final String searchQuery;
  final List<String> suggestedArtists;

  String label({required bool spanish}) => spanish ? labelEs : labelEn;
}

/// Curated Latin + Global genre catalog with starter artists so the taste
/// picker works instantaneously even on slow networks.
const List<TasteGenreOption> kInutixTasteGenres = <TasteGenreOption>[
  TasteGenreOption(
    id: 'regional_mx',
    labelEs: 'Regional Mexicano',
    labelEn: 'Regional Mexican',
    icon: Icons.music_note_rounded,
    accentColor: Color(0xFFC8A97E),
    searchQuery: 'regional mexicano exitos',
    suggestedArtists: <String>[
      'Peso Pluma',
      'Fuerza Regida',
      'Junior H',
      'Natanael Cano',
      'Carín León',
      'Christian Nodal',
    ],
  ),
  TasteGenreOption(
    id: 'urbano',
    labelEs: 'Urbano & Reggaetón',
    labelEn: 'Urban & Reggaeton',
    icon: Icons.local_fire_department_rounded,
    accentColor: Color(0xFFE07A5F),
    searchQuery: 'reggaeton urbano exitos',
    suggestedArtists: <String>[
      'Bad Bunny',
      'Feid',
      'Karol G',
      'Rauw Alejandro',
      'Myke Towers',
      'Mora',
    ],
  ),
  TasteGenreOption(
    id: 'pop',
    labelEs: 'Pop',
    labelEn: 'Pop',
    icon: Icons.auto_awesome_rounded,
    accentColor: Color(0xFF81B29A),
    searchQuery: 'pop hits top',
    suggestedArtists: <String>[
      'The Weeknd',
      'Dua Lipa',
      'Taylor Swift',
      'Billie Eilish',
      'Bruno Mars',
      'Sabrina Carpenter',
    ],
  ),
  TasteGenreOption(
    id: 'pop_latino',
    labelEs: 'Pop en Español',
    labelEn: 'Latin Pop',
    icon: Icons.favorite_rounded,
    accentColor: Color(0xFFD49A89),
    searchQuery: 'pop en espanol exitos',
    suggestedArtists: <String>[
      'Shakira',
      'Morat',
      'Sebastián Yatra',
      'Humbe',
      'Kenia OS',
      'Aitana',
    ],
  ),
  TasteGenreOption(
    id: 'rock_alt',
    labelEs: 'Rock & Alternativo',
    labelEn: 'Rock & Alternative',
    icon: Icons.electric_bolt_rounded,
    accentColor: Color(0xFFB5838D),
    searchQuery: 'rock en espanol alternativo',
    suggestedArtists: <String>[
      'José Madero',
      'Zoé',
      'Enjambre',
      'Arctic Monkeys',
      'Coldplay',
      'La La Love You',
    ],
  ),
  TasteGenreOption(
    id: 'indie',
    labelEs: 'Indie & Dream',
    labelEn: 'Indie & Dream',
    icon: Icons.wb_twilight_rounded,
    accentColor: Color(0xFF7D9EB5),
    searchQuery: 'indie rock pop mexicano',
    suggestedArtists: <String>[
      'Kevin Kaarl',
      'Ed Maverick',
      'Siddhartha',
      'Tame Impala',
      'Cigarettes After Sex',
      'Lana Del Rey',
    ],
  ),
  TasteGenreOption(
    id: 'hiphop',
    labelEs: 'Hip-Hop & Trap',
    labelEn: 'Hip-Hop & Trap',
    icon: Icons.headphones_rounded,
    accentColor: Color(0xFF9C89B8),
    searchQuery: 'hip hop trap top hits',
    suggestedArtists: <String>[
      'Kendrick Lamar',
      'Travis Scott',
      'Drake',
      'Duki',
      'Bizarrap',
      'Eladio Carrión',
    ],
  ),
  TasteGenreOption(
    id: 'electronica',
    labelEs: 'Electrónica & House',
    labelEn: 'Electronic & House',
    icon: Icons.graphic_eq_rounded,
    accentColor: Color(0xFF6BA3BE),
    searchQuery: 'electronic house dance hits',
    suggestedArtists: <String>[
      'Daft Punk',
      'Fred again..',
      'Calvin Harris',
      'RÜFÜS DU SOL',
      'Kygo',
      'David Guetta',
    ],
  ),
  TasteGenreOption(
    id: 'rnb_soul',
    labelEs: 'R&B & Soul',
    labelEn: 'R&B & Soul',
    icon: Icons.nightlight_round,
    accentColor: Color(0xFFA98467),
    searchQuery: 'rnb soul chill hits',
    suggestedArtists: <String>[
      'SZA',
      'Frank Ocean',
      'Daniel Caesar',
      'Brent Faiyaz',
      'Kali Uchis',
      'The Marías',
    ],
  ),
  TasteGenreOption(
    id: 'baladas',
    labelEs: 'Baladas & Clásicos',
    labelEn: 'Ballads & Classics',
    icon: Icons.album_rounded,
    accentColor: Color(0xFFC9ADA7),
    searchQuery: 'baladas clasicos en espanol',
    suggestedArtists: <String>[
      'Luis Miguel',
      'José José',
      'Juan Gabriel',
      'Mon Laferte',
      'Natalia Lafourcade',
      'Adele',
    ],
  ),
  TasteGenreOption(
    id: 'lofi_focus',
    labelEs: 'Lo-Fi & Estudio',
    labelEn: 'Lo-Fi & Focus',
    icon: Icons.coffee_rounded,
    accentColor: Color(0xFF8E9AAF),
    searchQuery: 'lofi chill beats study',
    suggestedArtists: <String>[
      'Lofi Girl',
      'Nujabes',
      'Joji',
      'Clairo',
      'Men I Trust',
      'Mac DeMarco',
    ],
  ),
  TasteGenreOption(
    id: 'cumbia_salsa',
    labelEs: 'Cumbia & Salsa',
    labelEn: 'Cumbia & Salsa',
    icon: Icons.celebration_rounded,
    accentColor: Color(0xFFD9AE61),
    searchQuery: 'cumbia salsa fiesta exitos',
    suggestedArtists: <String>[
      'Los Ángeles Azules',
      'Grupo Frontera',
      'Marc Anthony',
      'Rubén Blades',
      'Selena',
      'Sonora Dinamita',
    ],
  ),
];

/// Persisted user musical taste profile (account-scoped).
@immutable
class TasteProfile {
  const TasteProfile({
    this.genres = const <String>[],
    this.artists = const <String>[],
    this.completed = false,
    this.skipped = false,
    this.updatedAtMs = 0,
  });

  static const TasteProfile empty = TasteProfile();

  final List<String> genres;
  final List<String> artists;
  final bool completed;
  final bool skipped;
  final int updatedAtMs;

  bool get hasPreferences => genres.isNotEmpty || artists.isNotEmpty;
  bool get shouldPromptOnboarding => !completed && !skipped;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'genres': genres,
    'artists': artists,
    'completed': completed,
    'skipped': skipped,
    'updatedAtMs': updatedAtMs,
  };

  factory TasteProfile.fromJson(Map<String, dynamic> json) {
    final rawGenres = (json['genres'] as List? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    final rawArtists = (json['artists'] as List? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    return TasteProfile(
      genres: rawGenres,
      artists: rawArtists,
      completed: json['completed'] == true,
      skipped: json['skipped'] == true,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Shared Media Vault HTTP client provider.
final inutixMediaVaultClientProvider = Provider<InutixMediaVaultClient>(
  (ref) => InutixMediaVaultClient(),
);

/// Shared Unified Visual Resolver (`Canvas -> Apple Animated -> HD Cover`).
final unifiedVisualResolverProvider = Provider<UnifiedVisualResolver>(
  (ref) => UnifiedVisualResolver(
    mediaVault: ref.read(inutixMediaVaultClientProvider),
    spotifyCanvas: ref.read(spotifyCanvasResolverProvider),
    videoPreview: ref.read(videoPreviewResolverProvider),
    appleAnimated: ref.read(appleAnimatedArtworkResolverProvider),
  ),
);

/// Account-isolated musical taste profile controller.
final tasteProfileProvider =
    NotifierProvider<TasteProfileController, TasteProfile>(
      TasteProfileController.new,
    );

class TasteProfileController extends Notifier<TasteProfile> {
  static const String _prefsKeyPrefix = 'inutix_taste_profile_v1_';
  int _mutationVersion = 0;

  String _storageKey() {
    try {
      final uid = InutilAuthService.instance.currentUser?.uid.trim() ?? 'guest';
      return '$_prefsKeyPrefix${uid.isEmpty ? 'guest' : uid}';
    } catch (_) {
      return '${_prefsKeyPrefix}guest';
    }
  }

  @override
  TasteProfile build() {
    final versionAtBuild = _mutationVersion;
    unawaited(_hydrate(versionAtBuild));
    return TasteProfile.empty;
  }

  Future<TasteProfile> loadNow() async {
    final versionAtCall = _mutationVersion;
    final loaded = await _readFromPrefs();
    if (ref.mounted && _mutationVersion == versionAtCall) {
      state = loaded;
    }
    return ref.mounted ? state : loaded;
  }

  Future<void> _hydrate(int versionAtBuild) async {
    final loaded = await _readFromPrefs();
    if (ref.mounted && _mutationVersion == versionAtBuild) {
      state = loaded;
    }
  }

  Future<TasteProfile> _readFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey());
      if (raw == null || raw.trim().isEmpty) return TasteProfile.empty;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return TasteProfile.fromJson(decoded);
      }
      if (decoded is Map) {
        return TasteProfile.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return TasteProfile.empty;
  }

  Future<void> _writeToPrefs(TasteProfile profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey(), jsonEncode(profile.toJson()));
    } catch (_) {}
  }

  Future<void> saveSelection({
    required List<String> genres,
    required List<String> artists,
  }) async {
    _mutationVersion++;
    final cleanGenres = genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final cleanArtists = artists
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final updated = TasteProfile(
      genres: cleanGenres,
      artists: cleanArtists,
      completed: true,
      skipped: false,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    state = updated;
    await _writeToPrefs(updated);
    ref.invalidate(tasteSeededHomeSectionsProvider);
  }

  Future<void> markSkipped() async {
    _mutationVersion++;
    final updated = TasteProfile(
      genres: state.genres,
      artists: state.artists,
      completed: state.completed,
      skipped: true,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    state = updated;
    await _writeToPrefs(updated);
  }

  Future<void> clear() async {
    _mutationVersion++;
    state = TasteProfile.empty;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey());
    } catch (_) {}
    ref.invalidate(tasteSeededHomeSectionsProvider);
  }
}

/// Builds up to 2 real Home recommendation sections (*«Según tus gustos»* and
/// *«Tendencias para ti»*) seeded from the user's [TasteProfile].
///
/// Automatically yields an empty list when the user enables «Sin algoritmo».
final tasteSeededHomeSectionsProvider =
    FutureProvider<List<HomeRecommendationSection>>((ref) async {
      final algorithmDisabled = ref.watch(
        settingsControllerProvider.select(
          (s) => s.asData?.value.algorithmControl.algorithmDisabled ?? false,
        ),
      );
      if (algorithmDisabled) return const <HomeRecommendationSection>[];

      final profile = ref.watch(tasteProfileProvider);
      if (!profile.hasPreferences) return const <HomeRecommendationSection>[];

      final strings = ref.watch(appStringsProvider);
      final spanish = strings.language != 'en';
      final search = ref.read(youtubeMusicSearchProvider);
      final vault = ref.read(inutixMediaVaultClientProvider);

      final sections = <HomeRecommendationSection>[];
      final seenIds = <String>{};

      // 1. «Según tus gustos»: top songs from up to 4 selected artists or genres.
      final tasteTracks = <TrackInfo>[];
      final artistSeeds = profile.artists.take(4).toList(growable: false);
      final queries = artistSeeds.isNotEmpty
          ? artistSeeds
          : profile.genres
                .map(
                  (id) => kInutixTasteGenres
                      .where((g) => g.id == id)
                      .map((g) => g.searchQuery)
                      .firstOrNull,
                )
                .whereType<String>()
                .take(3)
                .toList(growable: false);

      for (final q in queries) {
        try {
          final songs = await search.searchSongs(q, limit: 4);
          for (final song in songs) {
            if (song.videoId.isEmpty || !seenIds.add(song.videoId)) continue;
            tasteTracks.add(
              TrackInfo(
                id: song.videoId,
                title: song.title,
                artist: song.artists.join(', '),
                album: song.album,
                thumbnailUrl: song.thumbnailUrl,
                duration: song.duration,
                url: 'https://music.youtube.com/watch?v=${song.videoId}',
              ),
            );
            if (tasteTracks.length >= 12) break;
          }
        } catch (_) {}
        if (tasteTracks.length >= 12) break;
      }

      if (tasteTracks.isNotEmpty) {
        sections.add(
          HomeRecommendationSection(
            title: spanish ? 'Según tus gustos' : 'Picked for your taste',
            tracks: tasteTracks,
            queueSourceId: 'taste-profile:picks',
          ),
        );
      }

      // 2. «Tendencias para ti»: Media Vault Hot SSD trends (if live) or
      //    genre-filtered trending search fallback.
      final trendTracks = <TrackInfo>[];
      try {
        final vaultTrends = await vault.fetchTrends(
          window: 'daily',
          genres: profile.genres,
          limit: 12,
        );
        for (final entry in vaultTrends) {
          final id = entry.videoId.isNotEmpty
              ? entry.videoId
              : entry.canonicalKey;
          if (id.isEmpty || !seenIds.add(id)) continue;
          trendTracks.add(
            TrackInfo(
              id: id,
              title: entry.title,
              artist: entry.artist,
              album: entry.album.isNotEmpty ? entry.album : null,
              thumbnailUrl: entry.bestCoverUrl?.toString(),
              duration: entry.durationMs > 0
                  ? Duration(milliseconds: entry.durationMs)
                  : null,
              url: entry.videoId.isNotEmpty
                  ? 'https://music.youtube.com/watch?v=${entry.videoId}'
                  : '',
            ),
          );
        }
      } catch (_) {}

      if (trendTracks.isEmpty && profile.genres.isNotEmpty) {
        final primaryGenre = kInutixTasteGenres
            .where((g) => g.id == profile.genres.first)
            .firstOrNull;
        if (primaryGenre != null) {
          try {
            final songs = await search.searchSongs(
              '${primaryGenre.searchQuery} 2026',
              limit: 8,
            );
            for (final song in songs) {
              if (song.videoId.isEmpty || !seenIds.add(song.videoId)) continue;
              trendTracks.add(
                TrackInfo(
                  id: song.videoId,
                  title: song.title,
                  artist: song.artists.join(', '),
                  album: song.album,
                  thumbnailUrl: song.thumbnailUrl,
                  duration: song.duration,
                  url: 'https://music.youtube.com/watch?v=${song.videoId}',
                ),
              );
            }
          } catch (_) {}
        }
      }

      if (trendTracks.isNotEmpty) {
        sections.add(
          HomeRecommendationSection(
            title: spanish ? 'Tendencias para ti' : 'Trending for you',
            tracks: trendTracks,
            queueSourceId: 'taste-profile:trends',
          ),
        );
      }

      return sections;
    });

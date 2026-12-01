import 'package:flutter/material.dart' hide SearchController;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/firebase/listening_room_service.dart';
import 'package:inutil_music/features/music/domain/entities/search_result.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/pages/search_view.dart';
import 'package:inutil_music/features/music/presentation/providers/listening_room_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';

class _StaticSearchController extends SearchController {
  _StaticSearchController(this._initial);

  final SearchState _initial;

  @override
  Future<SearchState> build() async => _initial;
}

void main() {
  testWidgets(
    'el primer resultado de búsqueda (Hero Card) permite añadirse a la cola de la sala',
    (tester) async {
      final store = <String, Map<String, dynamic>>{};
      final roomService = ListeningRoomService(
        getDocument: (path) async => store[path],
        setDocument: (path, data) async {
          final existing = Map<String, dynamic>.from(store[path] ?? const {});
          existing.addAll(data);
          store[path] = existing;
          return true;
        },
        deleteDocument: (path) async => store.remove(path) != null,
        currentUid: () => 'uid_host',
        currentDisplayName: () => 'Cesar',
      );
      addTearDown(roomService.dispose);
      expect(await roomService.createRoom(name: 'Sala Test'), isTrue);

      const firstTrack = TrackInfo(
        id: 'top_vid_01',
        title: 'Primer Resultado',
        artist: 'Artista Top',
        url: 'https://music.youtube.com/watch?v=top_vid_01',
        duration: Duration(minutes: 3, seconds: 20),
      );
      const secondTrack = TrackInfo(
        id: 'second_vid_02',
        title: 'Segundo Resultado',
        artist: 'Otro Artista',
        url: 'https://music.youtube.com/watch?v=second_vid_02',
        duration: Duration(minutes: 2, seconds: 50),
      );

      final searchState = SearchState(
        query: 'primer resultado',
        selectedCategory: SearchCategory.songs,
        pages: {
          SearchCategory.songs: SearchPage(
            category: SearchCategory.songs,
            backend: SearchBackend.innerTube,
            tracks: const [firstTrack, secondTrack],
          ),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            listeningRoomServiceProvider.overrideWithValue(roomService),
            searchControllerProvider.overrideWith(
              () => _StaticSearchController(searchState),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Scaffold(
              body: SearchView(onOpenPlayer: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // El primer resultado renderiza la Hero Card con el botón directo a sala y menú ⋮.
      expect(find.byKey(const ValueKey('search-top-result-card')), findsOneWidget);
      final roomQueueBtn = find.byKey(
        const ValueKey('search-top-result-room-queue-button'),
      );
      expect(roomQueueBtn, findsOneWidget);
      expect(
        find.byKey(const ValueKey('search-top-result-menu-top_vid_01')),
        findsOneWidget,
      );

      // Tocar el botón añade el primer resultado a la cola colaborativa de la sala.
      await tester.tap(roomQueueBtn);
      await tester.pumpAndSettle();

      expect(roomService.room!.queue, hasLength(1));
      expect(roomService.room!.queue.first.track.trackId, 'top_vid_01');
      expect(roomService.room!.queue.first.track.title, 'Primer Resultado');
    },
  );
}

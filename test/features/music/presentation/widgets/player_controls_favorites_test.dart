import 'dart:async';
import 'dart:io';

import 'package:inutil_music/core/theme/app_colors.dart';
import 'package:inutil_music/core/theme/app_theme.dart';
import 'package:inutil_music/core/widgets/marquee_text.dart';
import 'package:inutil_music/features/music/domain/entities/local_track.dart';
import 'package:inutil_music/features/music/domain/entities/playlist.dart';
import 'package:inutil_music/features/music/domain/entities/track_info.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/providers/video_preview_provider.dart';
import 'package:inutil_music/features/music/presentation/providers/local_audio_quality_provider.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_panel.dart';
import 'package:inutil_music/features/music/presentation/providers/artwork_progress_color_provider.dart';
import 'package:inutil_music/features/music/presentation/widgets/source_image.dart';
import 'package:inutil_music/services/player/player_service.dart';
import 'package:inutil_music/services/player/local_audio_quality_service.dart';
import 'package:inutil_music/services/sharing/track_share_service.dart';
import 'package:inutil_music/services/youtube_music/innertube_search_service.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const trackId = 'player-controls-track';
  final localTrack = LocalTrack(
    id: trackId,
    title: 'Cancion de prueba',
    artist: 'Inútil Music',
    filePath: '/tmp/player-controls-track.m4a',
    addedAt: DateTime(2026),
  );
  const snapshot = PlayerSnapshot(
    status: PlayerStatus.paused,
    title: 'Cancion de prueba',
    artist: 'Inútil Music',
    trackId: trackId,
    duration: Duration(minutes: 3),
    volume: 0.72,
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Spotify seek thumb stays visible and commits a drag once in $brightness',
      (tester) async {
        _configureView(tester, const Size(390, 820));
        final controller = _TestPlayerController(snapshot);
        await tester.pumpWidget(
          _playerHarness(
            platform: TargetPlatform.android,
            snapshot: snapshot,
            localTrack: localTrack,
            playlists: _TestPlaylistsController(),
            playerController: controller,
            style: PlayerStyle.spotifyMusic,
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        final seek = find.byKey(const ValueKey('spotify-player-linear-seek'));
        final theme = SliderTheme.of(tester.element(seek));
        final thumb = theme.thumbShape! as RoundSliderThumbShape;
        expect(thumb.enabledThumbRadius, greaterThan(0));
        expect(theme.thumbColor!.a, 1);
        final rect = tester.getRect(seek);
        final gesture = await tester.startGesture(
          Offset(rect.left + 12, rect.center.dy),
        );
        await gesture.moveTo(Offset(rect.center.dx, rect.center.dy));
        await tester.pump();
        expect(controller.seekCalls, 0);
        await gesture.up();
        await tester.pump();
        expect(controller.seekCalls, 1);
        expect(controller.lastSeek, isNotNull);
        expect(controller.lastSeek!, greaterThan(Duration.zero));
        expect(tester.takeException(), isNull);
      },
    );
  }

  const qualityTrack = TrackInfo(
    id: 'quality0001',
    title: 'Calidad de audio',
    artist: 'Artista de prueba',
    url: 'https://www.youtube.com/watch?v=quality0001',
    streamUrl: 'https://example.invalid/quality.webm',
    streamCodec: 'opus',
    streamMimeType: 'audio/webm',
    streamExtension: 'webm',
    streamBitrate: 141000,
    streamSampleRate: 48000,
    streamChannels: 2,
  );
  const qualitySnapshot = PlayerSnapshot(
    status: PlayerStatus.paused,
    title: 'Calidad de audio',
    artist: 'Artista de prueba',
    trackId: 'quality0001',
    sourceUrl: 'https://www.youtube.com/watch?v=quality0001',
    duration: Duration(minutes: 3),
    isRemote: true,
  );
  const stereoQuality = 'Opus \u00b7 48 kHz \u00b7 141 kbps - Est\u00e9reo';

  testWidgets(
    'audio quality is hidden by default and toggles without reopening the player',
    (tester) async {
      _configureView(tester, const Size(390, 820));
      final settings = _PlayerFontSettingsController(PlayerFont.lora);
      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: qualitySnapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          canonicalRemoteTrack: qualityTrack,
          settingsController: settings,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final quality = find.byKey(const ValueKey('player-audio-quality'));
      expect(quality, findsNothing);
      expect(
        find.byKey(const ValueKey('player-audio-quality-overlay')),
        findsNothing,
      );

      await settings.setShowAudioQuality(true);
      await tester.pump();
      expect(find.text(stereoQuality), findsOneWidget);
      expect(
        tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey('player-track-title')),
            )
            .style
            ?.fontFamily,
        'Lora',
      );
      await settings.setShowAudioQuality(false);
      await tester.pump();
      expect(quality, findsNothing);
      expect(find.byType(PlayerPanel), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final bitrate in [128000, 320000]) {
    testWidgets(
      'downloaded quality uses stored $bitrate format without file reads',
      (tester) async {
        _configureView(tester, const Size(960, 720));
        final downloaded = localTrack.copyWith(
          sourceUrl: qualityTrack.url,
          filePath: '/tmp/downloaded.webm',
          audioFormat: LocalAudioQuality(
            codec: 'opus',
            mimeType: 'audio/webm',
            bitrate: bitrate,
            sampleRate: 48000,
            channels: 2,
          ),
        );
        var reads = 0;
        final service = LocalAudioQualityService(
          fingerprintLoader: (_) async {
            reads++;
            return 'unused';
          },
          loader: (_) async {
            reads++;
            return null;
          },
        );
        addTearDown(service.dispose);
        final active = snapshot.copyWith(sourceUrl: downloaded.filePath);
        await tester.pumpWidget(
          _playerHarness(
            platform: TargetPlatform.windows,
            snapshot: active,
            localTrack: downloaded,
            playerController: _TestPlayerController(
              active,
              localTrack: downloaded,
            ),
            playlists: _TestPlaylistsController(),
            showAudioQuality: true,
            localAudioQualityService: service,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.text(
            'Opus \u00b7 48 kHz \u00b7 ${bitrate ~/ 1000} kbps - Est\u00e9reo',
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            bitrate == 320000 ? 'Alta calidad' : 'Calidad est\u00e1ndar',
          ),
          findsOneWidget,
        );
        expect(reads, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final downloaded in [false, true]) {
    testWidgets(
      '${downloaded ? 'downloaded' : 'local'} artwork quality reads actual file metadata once',
      (tester) async {
        _configureView(tester, const Size(390, 820));
        final fileTrack = localTrack.copyWith(
          id: 'local-quality-${downloaded ? 'download' : 'import'}',
          filePath: '/tmp/local-quality.m4a',
          sourceUrl: downloaded
              ? 'https://www.youtube.com/watch?v=quality0001'
              : null,
          isExternal: !downloaded,
        );
        final fileSnapshot = snapshot.copyWith(
          trackId: fileTrack.id,
          sourceUrl: fileTrack.filePath,
          isRemote: false,
          isExternal: !downloaded,
        );
        final player = _TestPlayerController(
          fileSnapshot,
          localTrack: fileTrack,
        );
        final calls = <String>[];
        var fingerprints = 0;
        final service = LocalAudioQualityService(
          fingerprintLoader: (_) async {
            fingerprints++;
            return 'stable';
          },
          loader: (source) async {
            calls.add(source);
            return const LocalAudioQuality(
              codec: 'aac',
              mimeType: 'audio/mp4',
              sampleRate: 44100,
              bitrate: 256000,
              channels: 2,
            );
          },
        );
        addTearDown(service.dispose);
        await tester.pumpWidget(
          _playerHarness(
            platform: TargetPlatform.android,
            snapshot: fileSnapshot,
            localTrack: fileTrack,
            playlists: _TestPlaylistsController(),
            playerController: player,
            showAudioQuality: true,
            localAudioQualityService: service,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(
          find.text('AAC · 44.1 kHz · 256 kbps - Estéreo'),
          findsOneWidget,
        );
        expect(
          calls.map((source) => source.replaceAll('\\', '/').split('/').last),
          ['local-quality.m4a'],
        );
        final originalFingerprints = fingerprints;
        final initialTextElement = tester.element(
          find.byKey(const ValueKey('player-audio-quality')),
        );
        for (var second = 1; second <= 12; second++) {
          player.emit(
            fileSnapshot.copyWith(position: Duration(seconds: second)),
          );
          await tester.pump(const Duration(milliseconds: 80));
        }
        expect(calls, hasLength(1));
        expect(fingerprints, originalFingerprints);
        expect(
          tester.element(find.byKey(const ValueKey('player-audio-quality'))),
          same(initialTextElement),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('disabled local quality does not start metadata requests', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));
    final fileSnapshot = snapshot.copyWith(sourceUrl: localTrack.filePath);
    final player = _TestPlayerController(fileSnapshot, localTrack: localTrack);
    final settings = _PlayerFontSettingsController(defaultPlayerFont);
    final pending = Completer<LocalAudioQuality?>();
    var calls = 0;
    var fingerprints = 0;
    final service = LocalAudioQualityService(
      fingerprintLoader: (_) async {
        fingerprints++;
        return 'stable';
      },
      loader: (_) {
        calls++;
        return pending.future;
      },
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: fileSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playerController: player,
        settingsController: settings,
        localAudioQualityService: service,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, 0);
    expect(fingerprints, 0);
    await settings.setShowAudioQuality(true);
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
    await settings.setShowAudioQuality(false);
    await tester.pump();
    pending.complete(
      const LocalAudioQuality(
        codec: 'aac',
        sampleRate: 44100,
        bitrate: 256000,
        channels: 2,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('player-audio-quality')), findsNothing);
    expect(calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late local metadata never replaces the newly selected track', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));
    final first = localTrack.copyWith(filePath: '/tmp/first-quality.m4a');
    final second = localTrack.copyWith(
      id: 'second-quality',
      title: 'Segunda canción',
      filePath: '/tmp/second-quality.flac',
    );
    final firstSnapshot = snapshot.copyWith(sourceUrl: first.filePath);
    final secondSnapshot = snapshot.copyWith(
      title: second.title,
      trackId: second.id,
      sourceUrl: second.filePath,
    );
    final firstPending = Completer<LocalAudioQuality?>();
    final secondPending = Completer<LocalAudioQuality?>();
    final calls = <String>[];
    final service = LocalAudioQualityService(
      fingerprintLoader: (_) async => 'stable',
      loader: (source) {
        calls.add(source);
        return source.replaceAll('\\', '/').endsWith('/first-quality.m4a')
            ? firstPending.future
            : secondPending.future;
      },
    );
    addTearDown(service.dispose);
    final player = _TestPlayerController(firstSnapshot, localTrack: first);
    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: firstSnapshot,
        localTrack: first,
        playlists: _TestPlaylistsController(),
        playerController: player,
        showAudioQuality: true,
        localAudioQualityService: service,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(
      calls.map((source) => source.replaceAll('\\', '/').split('/').last),
      ['first-quality.m4a'],
    );
    player.localTrack = second;
    player.emit(secondSnapshot);
    await tester.pump();
    await tester.pump();
    expect(
      calls.map((source) => source.replaceAll('\\', '/').split('/').last),
      ['first-quality.m4a', 'second-quality.flac'],
    );
    firstPending.complete(
      const LocalAudioQuality(
        codec: 'aac',
        sampleRate: 44100,
        bitrate: 256000,
        channels: 2,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('AAC · 44.1 kHz · 256 kbps - Estéreo'), findsNothing);
    secondPending.complete(
      const LocalAudioQuality(
        codec: 'flac',
        sampleRate: 96000,
        bitrate: 1500000,
        channels: 2,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('FLAC · 96 kHz · 1500 kbps - Estéreo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable local metadata keeps an honest container fallback', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));
    final fileSnapshot = snapshot.copyWith(sourceUrl: localTrack.filePath);
    final service = LocalAudioQualityService(
      fingerprintLoader: (_) async => 'stable',
      loader: (_) async => null,
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: fileSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playerController: _TestPlayerController(
          fileSnapshot,
          localTrack: localTrack,
        ),
        showAudioQuality: true,
        localAudioQualityService: service,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    final quality = tester.widget<Text>(
      find.byKey(const ValueKey('player-audio-quality')),
    );
    expect(quality.data, 'M4A');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'audio quality follows the active source and omits unknown or loading details',
    (tester) async {
      _configureView(tester, const Size(390, 820));
      final controller = _TestPlayerController(
        qualitySnapshot,
        canonicalRemoteTrack: qualityTrack,
      );
      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: qualitySnapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          playerController: controller,
          showAudioQuality: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(stereoQuality), findsOneWidget);

      controller.emit(qualitySnapshot.copyWith(status: PlayerStatus.loading));
      await tester.pump();
      expect(find.byKey(const ValueKey('player-audio-quality')), findsNothing);

      final nextSnapshot = qualitySnapshot.copyWith(
        title: 'Segunda fuente',
        trackId: 'quality0002',
        sourceUrl: 'https://www.youtube.com/watch?v=quality0002',
      );
      controller.emit(nextSnapshot);
      await tester.pump();
      expect(find.text(stereoQuality), findsNothing);
      expect(find.byKey(const ValueKey('player-audio-quality')), findsNothing);

      controller.canonicalRemoteTrack = qualityTrack.copyWith(
        id: 'quality0002',
        title: 'Segunda fuente',
        url: 'https://www.youtube.com/watch?v=quality0002',
        streamCodec: 'aac',
        streamSampleRate: 44100,
        streamBitrate: 256000,
        streamChannels: 1,
      );
      controller.emit(
        nextSnapshot.copyWith(position: const Duration(seconds: 1)),
      );
      await tester.pump();
      expect(
        find.text('AAC \u00b7 44.1 kHz \u00b7 256 kbps - Mono'),
        findsOneWidget,
      );
      expect(find.text(stereoQuality), findsNothing);

      controller.canonicalRemoteTrack = const TrackInfo(
        id: 'quality0002',
        title: 'Segunda fuente',
        artist: 'Artista de prueba',
        url: 'https://www.youtube.com/watch?v=quality0002',
      );
      controller.emit(
        nextSnapshot.copyWith(position: const Duration(seconds: 2)),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('player-audio-quality')), findsNothing);
      expect(find.textContaining('48 kHz'), findsNothing);
      expect(find.textContaining('Est\u00e9reo'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'audio quality uses the prepared source of a native queued track',
    (tester) async {
      _configureView(tester, const Size(390, 820));
      const catalogTrack = TrackInfo(
        id: 'quality0001',
        title: 'Calidad de audio',
        artist: 'Artista de prueba',
        url: 'https://www.youtube.com/watch?v=quality0001',
      );
      final controller = _TestPlayerController(
        qualitySnapshot,
        canonicalRemoteTrack: catalogTrack,
        preparedAudioSource: RemotePlaybackSource(
          track: qualityTrack,
          uri: Uri.parse(qualityTrack.streamUrl!),
          queueEntryId: 'quality-prepared-entry',
        ),
      );
      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: qualitySnapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          playerController: controller,
          showAudioQuality: true,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text(stereoQuality), findsOneWidget);
      controller.emit(
        qualitySnapshot.copyWith(
          trackId: 'another-source',
          sourceUrl: 'https://www.youtube.com/watch?v=other-source',
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('player-audio-quality')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('catalog playback of a downloaded file uses its stored format', (
    tester,
  ) async {
    _configureView(tester, const Size(960, 720));
    final downloaded = qualityTrack.copyWith(
      streamUrl: File('/tmp/offline.m4a').uri.toString(),
      streamCodec: 'aac',
      streamMimeType: 'audio/mp4',
      streamExtension: 'm4a',
      streamBitrate: 320000,
      streamSampleRate: 44100,
      streamChannels: 2,
    );
    final player = _TestPlayerController(
      qualitySnapshot,
      canonicalRemoteTrack: qualityTrack,
      preparedAudioSource: RemotePlaybackSource(
        track: downloaded,
        uri: Uri.parse(downloaded.streamUrl!),
        queueEntryId: 'downloaded-quality',
      ),
    );
    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.windows,
        snapshot: qualitySnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playerController: player,
        showAudioQuality: true,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text('AAC \u00b7 44.1 kHz \u00b7 320 kbps - Est\u00e9reo'),
      findsOneWidget,
    );
    expect(find.text('Alta calidad'), findsOneWidget);
    expect(find.text(stereoQuality), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'audio quality never guesses between conflicting current and prepared formats',
    (tester) async {
      _configureView(tester, const Size(390, 820));
      final aac = qualityTrack.copyWith(
        streamUrl: 'https://example.invalid/new-source.m4a',
        streamCodec: 'aac',
        streamMimeType: 'audio/mp4',
        streamExtension: 'm4a',
        streamSampleRate: 44100,
        streamBitrate: 256000,
        streamChannels: 1,
      );
      final sameFacts = qualityTrack.copyWith(
        streamUrl: 'https://example.invalid/refreshed-source.webm',
      );
      final cases = [
        (current: qualityTrack, prepared: aac, visible: false),
        (current: aac, prepared: qualityTrack, visible: false),
        (current: qualityTrack, prepared: sameFacts, visible: true),
      ];
      for (final (index, sample) in cases.indexed) {
        final controller = _TestPlayerController(
          qualitySnapshot,
          canonicalRemoteTrack: sample.current,
          preparedAudioSource: RemotePlaybackSource(
            track: sample.prepared,
            uri: Uri.parse(sample.prepared.streamUrl!),
            queueEntryId: 'quality-prepared-entry',
          ),
        );
        await tester.pumpWidget(
          _playerHarness(
            key: ValueKey('conflicting-quality-$index'),
            platform: TargetPlatform.android,
            snapshot: qualitySnapshot,
            localTrack: localTrack,
            playlists: _TestPlaylistsController(),
            playerController: controller,
            showAudioQuality: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.byKey(const ValueKey('player-audio-quality')),
          sample.visible ? findsOneWidget : findsNothing,
        );
        if (sample.visible) expect(find.text(stereoQuality), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  // Artwork presentation modes belong to the two cover-based layouts. The
  // Classic Vinyl layout renders the cover as the record label and has its
  // own responsive/animation contract below.
  testWidgets('desktop player menu exposes app audio output without Cast', (
    tester,
  ) async {
    _configureView(tester, const Size(1200, 820));
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      await tester.pumpWidget(
        _playerHarness(
          key: ValueKey('desktop-audio-menu-$platform'),
          platform: platform,
          snapshot: snapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.ensureVisible(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byKey(const ValueKey('player-menu-audio-output')),
        findsOneWidget,
      );
      expect(find.text('Salida de audio'), findsOneWidget);
      expect(find.byKey(const ValueKey('player-menu-cast')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('desktop player uses the dark playback theme for every style', (
    tester,
  ) async {
    _configureView(tester, const Size(1200, 820));
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      for (final style in PlayerStyle.values) {
        for (final brightness in Brightness.values) {
          await tester.pumpWidget(
            _playerHarness(
              key: ValueKey('desktop-theme-$platform-$style-$brightness'),
              platform: platform,
              snapshot: snapshot,
              localTrack: localTrack,
              playlists: _TestPlaylistsController(),
              style: style,
              brightness: brightness,
              playerFont: PlayerFont.lora,
            ),
          );
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          final title = find.byKey(const ValueKey('player-track-title'));
          final context = tester.element(title);
          // The desktop player surface always uses the isolated dark playback
          // theme so controls look right over PlaybackArtworkBackdrop,
          // regardless of the surrounding app brightness.
          expect(Theme.of(context).brightness, Brightness.dark);
          expect(Theme.of(context).colorScheme.brightness, Brightness.dark);
          expect(tester.widget<MarqueeText>(title).style?.fontFamily, 'Lora');
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('the chosen font reaches all full player styles', (tester) async {
    _configureView(tester, const Size(390, 820));

    for (final style in PlayerStyle.values) {
      Future<(String?, String?)> render(PlayerFont font) async {
        await tester.pumpWidget(
          _playerHarness(
            key: ValueKey('player-font-${style.name}-${font.code}'),
            platform: TargetPlatform.android,
            snapshot: snapshot,
            localTrack: localTrack,
            playlists: _TestPlaylistsController(),
            style: style,
            playerFont: font,
            brightness: Brightness.light,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();

        final title = find.byKey(const ValueKey('player-track-title'));
        final artist = find.byKey(const ValueKey('player-track-artist'));
        expect(title, findsOneWidget, reason: '$style title');
        expect(artist, findsOneWidget, reason: '$style artist');
        expect(
          Theme.of(tester.element(title)).brightness,
          Brightness.dark,
          reason: '$style player theme',
        );
        expect(
          Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
          Brightness.light,
          reason: '$style surrounding app theme',
        );
        return (
          tester.widget<MarqueeText>(title).style?.fontFamily,
          tester.widget<Text>(artist).style?.fontFamily,
        );
      }

      final platformFonts = await render(PlayerFont.current);
      expect(platformFonts.$1, isNot('Lora'));
      expect(platformFonts.$2, isNot('Lora'));
      expect(await render(PlayerFont.lora), ('Lora', 'Lora'));
      expect(await render(PlayerFont.current), platformFonts);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('player overflow menus retain the light app theme', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));

    for (final style in PlayerStyle.values) {
      await tester.pumpWidget(
        _playerHarness(
          key: ValueKey('light-player-menu-${style.name}'),
          platform: TargetPlatform.android,
          snapshot: snapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          style: style,
          brightness: Brightness.light,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      await tester.ensureVisible(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final menuAction = find.byKey(const ValueKey('player-menu-share'));
      expect(menuAction, findsOneWidget, reason: '$style overflow menu');
      expect(
        Theme.of(tester.element(menuAction)).brightness,
        Brightness.light,
        reason: '$style popup route must use the surrounding app theme',
      );
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('player-track-title'))),
        ).brightness,
        Brightness.dark,
        reason: '$style player keeps its dark palette behind the light menu',
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  for (final style in PlayerStyle.values) {
    for (final mode in SurfaceBackgroundMode.values) {
      for (final brightness in Brightness.values) {
        testWidgets(
          '${style.name} options use the cover despite ${mode.name} in $brightness',
          (tester) async {
            _configureView(tester, const Size(390, 820));
            await tester.pumpWidget(
              _playerHarness(
                platform: TargetPlatform.android,
                snapshot: snapshot,
                localTrack: localTrack,
                playlists: _TestPlaylistsController(),
                style: style,
                backgroundMode: mode,
                brightness: brightness,
              ),
            );
            await tester.pump(const Duration(milliseconds: 500));
            await tester.ensureVisible(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            final sheet = find.byKey(const ValueKey('player-options-menu'));
            expect(sheet, findsOneWidget);
            expect(Theme.of(tester.element(sheet)).brightness, brightness);
            expect(
              AppColors.surfaceBackgroundModeFor(tester.element(sheet)),
              SurfaceBackgroundMode.accent,
            );
            expect(
              find.byKey(const ValueKey('app-menu-sheet-liquid-glass')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('app-menu-sheet-transparent-backdrop')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('player-menu-playlist')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('player-menu-favorite')),
              findsOneWidget,
            );
            await tester.tap(
              find.byKey(const ValueKey('player-options-close')),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            expect(sheet, findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('desktop playback queue rail retains the light app theme', (
    tester,
  ) async {
    _configureView(tester, const Size(1280, 720));

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.windows,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        style: PlayerStyle.appleMusic,
        brightness: Brightness.light,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(
      Theme.of(
        tester.element(find.byKey(const ValueKey('player-mode-canvas'))),
      ).brightness,
      // The player surface always uses the dark playback theme on desktop
      // so controls look right over PlaybackArtworkBackdrop.
      Brightness.dark,
    );

    final queueRail = find.byKey(const ValueKey('desktop-playback-queue-rail'));
    expect(queueRail, findsOneWidget);
    expect(
      Theme.of(tester.element(queueRail)).brightness,
      Brightness.light,
      reason: 'the queue rail is outside the player theme and keeps the app brightness',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('downloaded playback replaces a soft file with catalog artwork', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));
    final sharpLocalTrack = LocalTrack(
      id: trackId,
      title: 'Cancion de prueba',
      artist: 'Inútil Music',
      filePath: '/tmp/player-controls-track.m4a',
      thumbnailPath: '/tmp/soft-player-cover.jpg',
      catalogThumbnailUrl:
          'https://lh3.googleusercontent.com/player-cover=w120-h120-l90-rj',
      addedAt: DateTime(2026),
    );

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot,
        localTrack: sharpLocalTrack,
        playlists: _TestPlaylistsController(),
      ),
    );
    await tester.pump();

    final canvas = find.byKey(const ValueKey('spotify-fullscreen-canvas-player'));
    expect(canvas, findsOneWidget);
    final images = tester
        .widgetList<SourceImage>(
          find.descendant(of: canvas, matching: find.byType(SourceImage)),
        )
        .toList();
    expect(
      images.any(
        (image) =>
            image.source ==
                'https://lh3.googleusercontent.com/player-cover=w1280-h1280-l90-rj' &&
            image.fallbackSource == sharpLocalTrack.thumbnailPath,
      ),
      isTrue,
    );
  });

  testWidgets('playback queue header toggles pause and advances the queue', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));
    final controller = _TestPlayerController(
      snapshot.copyWith(status: PlayerStatus.playing),
    );

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playerController: controller,
        style: PlayerStyle.appleMusic,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Cancion de prueba'), findsWidgets);
    expect(find.text('Inútil Music'), findsWidgets);
    final queueTitle = find.byKey(const ValueKey('queue-title'));
    final queueDivider = find.byKey(const ValueKey('queue-list-divider'));
    expect(tester.widget<Text>(queueTitle).textAlign, TextAlign.center);
    expect(
      tester.getTopLeft(queueTitle).dy,
      greaterThan(tester.getBottomRight(queueDivider).dy),
      reason:
          'the queue summary belongs below the divider, apart from the current track card',
    );
    expect(find.text('Pausar'), findsOneWidget);
    expect(find.text('Ver en la lista'), findsOneWidget);
    expect(find.text('Siguiente'), findsOneWidget);
    expect(find.text('Cola de Reproducción - 0 Canciones'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('queue-playback-toggle')));
    await tester.pump();
    expect(controller.togglePlayPauseCalls, 1);
    expect(find.text('Pausado'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('queue-play-next')));
    await tester.pump();
    expect(controller.playNextCalls, 1);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      '$platform queue metadata scrolls long titles and artists on one line',
      (tester) async {
        _configureView(
          tester,
          platform == TargetPlatform.windows
              ? const Size(1000, 700)
              : const Size(320, 568),
        );
        const title =
            'A long song title with several versions and additional featured performers';
        const artist =
            'First artist, Second artist, Third artist and Fourth featured artist';
        await tester.pumpWidget(
          _playerHarness(
            platform: platform,
            snapshot: snapshot.copyWith(title: title, artist: artist),
            localTrack: localTrack,
            playlists: _TestPlaylistsController(),
            style: PlayerStyle.appleMusic,
            playbackQueue: const PlaybackQueueState(
              entries: [
                PlaybackQueueEntry(
                  id: trackId,
                  title: title,
                  artist: artist,
                  isRemote: false,
                ),
              ],
              currentIndex: 0,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        if (platform != TargetPlatform.windows) {
          await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        final titleFinder = find.byKey(const ValueKey('queue-current-title'));
        final artistFinder = find.byKey(const ValueKey('queue-current-artist'));
        final heart = find.byKey(const ValueKey('queue-favorite-toggle'));
        for (final label in [titleFinder, artistFinder]) {
          final marquee = tester.widget<MarqueeText>(label);
          expect(
            find.descendant(of: label, matching: find.byType(Flow)),
            findsOneWidget,
          );
          expect(
            tester
                .widget<Text>(
                  find.descendant(of: label, matching: find.byType(Text)),
                )
                .maxLines,
            1,
          );
          expect(
            tester.getSize(label).height,
            lessThan(marquee.style!.fontSize! * 1.8),
            reason: 'long metadata must not increase the header to two lines',
          );
          expect(
            tester.getRect(label).right,
            lessThanOrEqualTo(tester.getRect(heart).left),
          );
        }
        final titleText = find.descendant(
          of: titleFinder,
          matching: find.byType(Text),
        );
        final artistText = find.descendant(
          of: artistFinder,
          matching: find.byType(Text),
        );
        final titleStart = tester.getTopLeft(titleText).dx;
        final artistStart = tester.getTopLeft(artistText).dx;
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.getTopLeft(titleText).dx, lessThan(titleStart));
        expect(tester.getTopLeft(artistText).dx, lessThan(artistStart));
        expect(tester.getSize(heart), const Size(48, 48));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$platform queue heart toggles the current track and metadata is larger',
      (tester) async {
        _configureView(
          tester,
          platform == TargetPlatform.windows
              ? const Size(1280, 720)
              : const Size(320, 568),
        );
        final playlists = _TestPlaylistsController();
        await tester.pumpWidget(
          _playerHarness(
            platform: platform,
            snapshot: snapshot,
            localTrack: localTrack,
            playlists: playlists,
            style: PlayerStyle.appleMusic,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        if (platform != TargetPlatform.windows) {
          await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final heart = find.byKey(const ValueKey('queue-favorite-toggle'));
        final close = find.byKey(const ValueKey('queue-close'));
        expect(tester.getSize(heart), const Size(48, 48));
        expect(
          tester.getCenter(heart).dx,
          lessThan(tester.getCenter(close).dx),
        );
        expect(
          tester.getCenter(heart).dy,
          closeTo(tester.getCenter(close).dy, .1),
        );
        expect(
          tester
              .widget<MarqueeText>(
                find.byKey(const ValueKey('queue-current-title')),
              )
              .style
              ?.fontSize,
          16,
        );
        expect(
          tester
              .widget<MarqueeText>(
                find.byKey(const ValueKey('queue-current-artist')),
              )
              .style
              ?.fontSize,
          14,
        );
        expect(
          find.descendant(
            of: heart,
            matching: find.byIcon(Icons.favorite_border_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(heart);
        await tester.pump();
        expect(playlists.favoriteIds, contains(trackId));
        expect(
          find.descendant(
            of: heart,
            matching: find.byIcon(Icons.favorite_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(heart);
        await tester.pump();
        expect(playlists.favoriteIds, isNot(contains(trackId)));
        expect(
          find.descendant(
            of: heart,
            matching: find.byIcon(Icons.favorite_border_rounded),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'queue heart reuses the canonical streamed-track favorite action',
    (tester) async {
      _configureView(tester, const Size(390, 820));
      const remote = TrackInfo(
        id: 'dQw4w9WgXcQ',
        title: 'Cancion remota',
        artist: 'Artista remoto',
        url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        album: 'Album canonico',
      );
      final playlists = _TestPlaylistsController();
      final remoteSnapshot = snapshot.copyWith(
        trackId: remote.id,
        title: remote.title,
        artist: remote.artist,
        sourceUrl: remote.url,
        isRemote: true,
      );
      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: remoteSnapshot,
          localTrack: localTrack,
          playlists: playlists,
          canonicalRemoteTrack: remote,
          style: PlayerStyle.appleMusic,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const ValueKey('queue-favorite-toggle')));
      await tester.pump();
      expect(playlists.remoteFavoriteCalls, 1);
      expect(playlists.remoteFavoriteTrack, same(remote));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'queue metadata and heart fit compact landscape with enlarged text',
    (tester) async {
      _configureView(tester, const Size(568, 320), textScaleFactor: 2);
      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: snapshot.copyWith(
            title: 'Un titulo largo para comprobar los margenes de la cola',
            artist: 'Un artista con nombre largo',
          ),
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          style: PlayerStyle.appleMusic,
          playbackQueue: const PlaybackQueueState(
            entries: [
              PlaybackQueueEntry(
                id: trackId,
                title: 'Un titulo largo para comprobar los margenes de la cola',
                artist: 'Un artista con nombre largo',
                isRemote: false,
              ),
            ],
            currentIndex: 0,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.ensureVisible(
        find.byKey(const ValueKey('player-queue-toggle')),
      );
      await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      for (final key in [
        'queue-favorite-toggle',
        'queue-close',
        'queue-current-title',
        'queue-current-artist',
      ]) {
        expect(
          tester.getRect(find.byKey(ValueKey(key))).right,
          lessThanOrEqualTo(568),
        );
      }
      expect(
        tester.getSize(find.byType(ReorderableListView)).height,
        greaterThan(0),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('playback queue actions fit a compact mobile width', (
    tester,
  ) async {
    _configureView(tester, const Size(320, 568));
    final controller = _TestPlayerController(
      snapshot.copyWith(status: PlayerStatus.playing),
    );

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playerController: controller,
        style: PlayerStyle.appleMusic,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Pausar'), findsOneWidget);
    expect(find.text('Ver en la lista'), findsOneWidget);
    expect(find.text('Siguiente'), findsOneWidget);
    for (final key in const [
      ValueKey('queue-playback-toggle'),
      ValueKey('queue-view-in-list'),
      ValueKey('queue-play-next'),
    ]) {
      final buttonRect = tester.getRect(find.byKey(key));
      final label = switch (key.value) {
        'queue-playback-toggle' => find.text('Pausar'),
        'queue-view-in-list' => find.text('Ver en la lista'),
        _ => find.text('Siguiente'),
      };
      final labelRect = tester.getRect(label);
      expect(labelRect.left, greaterThanOrEqualTo(buttonRect.left));
      expect(labelRect.right, lessThanOrEqualTo(buttonRect.right));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback queue header scrolls to the current song', (
    tester,
  ) async {
    _configureView(tester, const Size(390, 820));
    final entries = List<PlaybackQueueEntry>.generate(
      20,
      (index) => PlaybackQueueEntry(
        id: 'queue-$index',
        title: 'Canción $index',
        artist: 'Artista $index',
        isRemote: false,
      ),
    );

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot.copyWith(status: PlayerStatus.playing),
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playbackQueue: PlaybackQueueState(entries: entries, currentIndex: 16),
        style: PlayerStyle.appleMusic,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('player-queue-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Cola de Reproducción - 20 Canciones'), findsOneWidget);
    final viewButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('queue-view-in-list')),
    );
    expect(viewButton.onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('queue-view-in-list')));
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final currentSong = find.byKey(
      const ValueKey('playback-queue-16-queue-16'),
    );
    expect(currentSong, findsOneWidget);
    final listRect = tester.getRect(find.byType(ReorderableListView));
    final songRect = tester.getRect(currentSong);
    expect(songRect.top, greaterThanOrEqualTo(listRect.top));
    expect(songRect.bottom, lessThanOrEqualTo(listRect.bottom));
    expect(tester.takeException(), isNull);
  });

  for (final style in PlayerStyle.values) {
    testWidgets(
      '$style gently reduces compact metadata and preserves accessibility scaling',
      (tester) async {
        _configureView(tester, const Size(480, 900));
        Widget harness() => _playerHarness(
          platform: TargetPlatform.android,
          snapshot: snapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          style: style,
        );
        double titleSize() => tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey('player-track-title')),
            )
            .style!
            .fontSize!;
        double artistSize() => tester
            .widget<Text>(find.byKey(const ValueKey('player-track-artist')))
            .style!
            .fontSize!;
        await tester.pumpWidget(harness());
        await tester.pump(const Duration(milliseconds: 500));
        final roomyTitle = titleSize();
        final roomyArtist = artistSize();
        tester.view.physicalSize = const Size(320, 568);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final compactTitle = titleSize();
        final compactArtist = artistSize();
        expect(compactTitle, lessThan(roomyTitle));
        expect(compactArtist, lessThan(roomyArtist));
        expect(compactTitle, greaterThanOrEqualTo(18));
        expect(compactArtist, greaterThanOrEqualTo(13));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final title = find.byKey(const ValueKey('player-track-title'));
        expect(MediaQuery.textScalerOf(tester.element(title)).scale(16), 32);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'full player updates metadata cleanly across track transitions',
    (tester) async {
      _configureView(tester, const Size(960, 600));
      const first = PlayerSnapshot(
        status: PlayerStatus.playing,
        title: 'Primera transicion',
        artist: 'Primer artista',
        trackId: 'player-transition-first',
        duration: Duration(minutes: 3),
      );
      const second = PlayerSnapshot(
        status: PlayerStatus.playing,
        title: 'Segunda transicion',
        artist: 'Segundo artista',
        trackId: 'player-transition-second',
        duration: Duration(minutes: 4),
      );
      final controller = _TestPlayerController(first);

      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.windows,
          snapshot: first,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          playerController: controller,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(
        tester
            .widget<MarqueeText>(find.byKey(const ValueKey('player-track-title')))
            .text,
        first.title,
      );

      controller.emit(second);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        tester
            .widget<MarqueeText>(find.byKey(const ValueKey('player-track-title')))
            .text,
        second.title,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('player-track-artist')))
            .data,
        second.artist,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('full player track transitions honor reduced motion', (
    tester,
  ) async {
    _configureView(tester, const Size(960, 600));
    const first = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Primera sin movimiento',
      trackId: 'player-reduced-first',
    );
    const second = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Segunda sin movimiento',
      trackId: 'player-reduced-second',
    );
    final controller = _TestPlayerController(first);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.windows,
        snapshot: first,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        playerController: controller,
        disableAnimations: true,
      ),
    );
    await tester.pump();
    await tester.pump();

    controller.emit(second);
    await tester.pump();
    await tester.pump();

    final title = tester.widget<MarqueeText>(
      find.byKey(const ValueKey('player-track-title')),
    );
    expect(title.text, second.title);
    expect(
      find.byKey(const ValueKey('spotify-fullscreen-canvas-player')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'hidden full player updates cleanly across rapid track changes',
    (tester) async {
      _configureView(tester, const Size(960, 600));
      const first = PlayerSnapshot(
        status: PlayerStatus.playing,
        title: 'Cancion visible inicial',
        artist: 'Artista inicial',
        trackId: 'hidden-transition-0',
      );
      final controller = _TestPlayerController(first);
      final transitionsEnabled = ValueNotifier<bool>(true);
      addTearDown(transitionsEnabled.dispose);

      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.windows,
          snapshot: first,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          playerController: controller,
          trackTransitionsEnabledListenable: transitionsEnabled,
        ),
      );
      await tester.pump();
      await tester.pump();

      transitionsEnabled.value = false;
      await tester.pump();

      for (var index = 1; index <= 12; index++) {
        controller.emit(
          PlayerSnapshot(
            status: PlayerStatus.playing,
            title: 'Cancion oculta $index',
            artist: 'Artista oculto $index',
            trackId: 'hidden-transition-$index',
          ),
        );
        await tester.pump();
      }

      expect(
        tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey('player-track-title')),
            )
            .text,
        'Cancion oculta 12',
      );

      transitionsEnabled.value = true;
      await tester.pump();
      final playerSurface = find.byKey(
        const ValueKey('desktop-player-surface'),
      );
      expect(
        find.descendant(
          of: playerSurface,
          matching: find.text('Cancion oculta 12'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('player errors stay visible without breaking layout', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 720), bottomPadding: 24);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot.copyWith(
          status: PlayerStatus.failed,
          errorMessage: 'No se pudo abrir la pista.',
        ),
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.byKey(const ValueKey('player-error-message')), findsOneWidget);
    expect(find.text('No se pudo abrir la pista.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('960x600 desktop player fits text scale 2', (tester) async {
    _configureView(tester, const Size(960, 600), textScaleFactor: 2);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.windows,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('player-primary-control')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('spotify-player-linear-seek')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('share stays in the overflow menu for every player style', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const shareSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Titulo resumido del reproductor',
      artist: 'Artista resumido',
      trackId: 'dQw4w9WgXcQ',
      sourceUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      duration: Duration(minutes: 3),
    );
    const canonicalTrack = TrackInfo(
      id: 'dQw4w9WgXcQ',
      title: 'Cancion para compartir',
      artist: 'Artista de prueba',
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      album: 'Album canonico',
    );

    for (final style in PlayerStyle.values) {
      final shareService = _TestTrackShareService();
      await tester.pumpWidget(
        _playerHarness(
          key: ValueKey('share-menu-$style'),
          platform: TargetPlatform.android,
          snapshot: shareSnapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          shareService: shareService,
          canonicalRemoteTrack: canonicalTrack,
          style: style,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      final directShare = find.byKey(const ValueKey('player-share-control'));
      expect(directShare, findsNothing);
      final menu = find.byKey(const ValueKey('player-menu-control'));
      expect(menu, findsOneWidget);

      await tester.tap(menu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        shareService.shareCalls,
        0,
        reason: 'opening the $style menu must not start sharing',
      );
      final popupSurface = find.byKey(const ValueKey('app-menu-sheet-surface'));
      expect(popupSurface, findsOneWidget);
      expect(tester.getSize(popupSurface).width, greaterThan(48));
      expect(tester.getSize(popupSurface).height, greaterThan(48));
      expect(
        find.byKey(const ValueKey('player-menu-go-to-artist')),
        findsOneWidget,
      );
      final shareAction = find.byKey(const ValueKey('player-menu-share'));
      expect(shareAction, findsOneWidget);

      await tester.ensureVisible(shareAction);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(shareAction);
      await tester.pump();

      expect(shareService.shareCalls, 1);
      expect(shareService.sharedTrack, canonicalTrack);
      expect(shareService.sharedTrack!.album, 'Album canonico');
      expect(shareService.title, 'Compartir canción');
      expect(
        shareService.message,
        'Escucha "Cancion para compartir" de Artista de prueba.',
      );
      expect(shareService.sharePositionOrigin, isNotNull);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets(
    'downloaded track shares its YouTube origin, not its local path',
    (tester) async {
      _configureView(tester, const Size(360, 800));
      final shareService = _TestTrackShareService();
      final downloadedTrack = LocalTrack(
        id: 'local-download',
        title: 'Cancion descargada',
        artist: 'Artista local',
        filePath: r'C:\music\private-track.m4a',
        sourceUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        sourceId: 'dQw4w9WgXcQ',
        addedAt: DateTime(2026),
      );
      const localSnapshot = PlayerSnapshot(
        status: PlayerStatus.paused,
        title: 'Cancion descargada',
        artist: 'Artista local',
        trackId: 'local-download',
        sourceUrl: r'C:\music\private-track.m4a',
      );

      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: localSnapshot,
          localTrack: downloadedTrack,
          playlists: _TestPlaylistsController(),
          shareService: shareService,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      await tester.ensureVisible(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.byKey(const ValueKey('player-menu-share')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-share')));
      await tester.pump();

      expect(shareService.shareCalls, 1);
      expect(shareService.sharedTrack?.id, 'dQw4w9WgXcQ');
      expect(
        shareService.sharedTrack?.url,
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );
      expect(shareService.sharedTrack?.url, isNot(contains('private-track')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('external playback exposes transport but no library actions', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    final shareService = _TestTrackShareService();
    final artistService = _TestArtistService();

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot.copyWith(
          sourceUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
          isExternal: true,
        ),
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        shareService: shareService,
        youtubeMusicSearch: artistService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.byKey(const ValueKey('player-share-control')), findsNothing);
    expect(find.byKey(const ValueKey('player-menu-control')), findsNothing);
    expect(find.byKey(const ValueKey('player-favorite-control')), findsNothing);
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
    expect(
      find.byKey(const ValueKey('player-menu-go-to-artist')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('player-menu-go-to-album')), findsNothing);

    final trackArtist = tester.widget<InkWell>(
      find.byKey(const ValueKey('player-track-artist-action')),
    );
    expect(trackArtist.onTap, isNull);
    expect(artistService.profileCalls, 0);

    expect(find.byKey(const ValueKey('player-lyrics-control')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-queue-toggle')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('player-primary-control')),
      findsOneWidget,
    );
    expect(shareService.shareCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unshareable playback keeps the menu share action disabled', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    final shareService = _TestTrackShareService(canShareResult: false);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        shareService: shareService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const ValueKey('player-share-control')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final share = find.byKey(const ValueKey('player-menu-share'));
    expect(tester.widget<ListTile>(share).enabled, isFalse);
    await tester.tap(share);
    await tester.pump();
    expect(shareService.shareCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('share failure is reported with the localized message', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    final shareService = _TestTrackShareService(throwsOnShare: true);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        shareService: shareService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-control')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-control')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-share')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-share')));
    await tester.pump();

    expect(find.text('No se pudo compartir la canción.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('download from player stays open and confirms the queue', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const remoteSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Canción remota',
      artist: 'Artista remoto',
      trackId: 'remote-download-1',
      sourceUrl: 'https://www.youtube.com/watch?v=remote-download-1',
      duration: Duration(minutes: 3),
      isRemote: true,
    );
    const canonicalTrack = TrackInfo(
      id: 'remote-download-1',
      title: 'Canción remota',
      artist: 'Artista remoto',
      url: 'https://www.youtube.com/watch?v=remote-download-1',
    );
    final downloads = _RecordingDownloadController();
    var searchOpenCalls = 0;

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: remoteSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        canonicalRemoteTrack: canonicalTrack,
        downloadController: downloads,
        onOpenSearch: () => searchOpenCalls += 1,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-download')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-download')));
    await tester.pump(const Duration(milliseconds: 600));

    expect(downloads.downloadCalls, 1);
    expect(downloads.downloadedTrack?.id, 'remote-download-1');
    expect(searchOpenCalls, 0);
    expect(find.byType(PlayerPanel), findsOneWidget);
    expect(
      find.text('Canción añadida a la cola de descargas.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('download enqueue failure is reported without leaving player', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const remoteSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Canción remota',
      artist: 'Artista remoto',
      trackId: 'remote-download-error',
      sourceUrl: 'https://www.youtube.com/watch?v=remote-download-error',
      duration: Duration(minutes: 3),
      isRemote: true,
    );
    final downloads = _RecordingDownloadController(fail: true);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: remoteSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        downloadController: downloads,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-download')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-download')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(downloads.downloadCalls, 1);
    expect(find.byType(PlayerPanel), findsOneWidget);
    expect(
      find.text('No se pudo añadir la canción a la cola de descargas.'),
      findsOneWidget,
    );
    expect(find.text('Canción añadida a la cola de descargas.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final entryPoint in <String>['artist-name', 'menu']) {
    testWidgets('$entryPoint opens the first artist profile', (tester) async {
      _configureView(tester, const Size(360, 800));
      const remoteSnapshot = PlayerSnapshot(
        status: PlayerStatus.paused,
        title: 'Colaboración',
        artist: 'Artista Primero, Artista Segundo',
        trackId: 'popular0001',
        sourceUrl: 'https://www.youtube.com/watch?v=popular0001',
        duration: Duration(minutes: 3),
        isRemote: true,
      );
      const canonicalTrack = TrackInfo(
        id: 'popular0001',
        title: 'Colaboración',
        artist: 'Artista Primero, Artista Segundo',
        artists: <String>['Artista Primero', 'Artista Segundo'],
        artistBrowseIds: <String?>['UCartistFirst', 'UCartistSecond'],
        url: 'https://www.youtube.com/watch?v=popular0001',
      );
      final artistService = _TestArtistService();

      await tester.pumpWidget(
        _playerHarness(
          platform: TargetPlatform.android,
          snapshot: remoteSnapshot,
          localTrack: localTrack,
          playlists: _TestPlaylistsController(),
          canonicalRemoteTrack: canonicalTrack,
          youtubeMusicSearch: artistService,
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      if (entryPoint == 'artist-name') {
        final artistAction = tester.widget<InkWell>(
          find.byKey(const ValueKey('player-track-artist-action')),
        );
        artistAction.onTap!();
        artistAction.onTap!();
      } else {
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Ir al artista'), findsOneWidget);
        await tester.ensureVisible(find.text('Ir al artista'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('Ir al artista'));
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('artist-profile-page')), findsOneWidget);
      expect(find.text('Artista Primero'), findsOneWidget);
      expect(artistService.lastBrowseId, 'UCartistFirst');
      expect(artistService.profileCalls, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('player menu opens the resolved YouTube Music album', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const remoteSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Canción del álbum',
      artist: 'Artista del álbum',
      album: 'Álbum correcto',
      trackId: 'albumtrk001',
      sourceUrl: 'https://www.youtube.com/watch?v=albumtrk001',
      duration: Duration(minutes: 3),
      isRemote: true,
    );
    const canonicalTrack = TrackInfo(
      id: 'albumtrk001',
      title: 'Canción del álbum',
      artist: 'Artista del álbum',
      artists: <String>['Artista del álbum'],
      artistBrowseIds: <String?>['UCalbumArtist'],
      album: 'Álbum correcto',
      url: 'https://www.youtube.com/watch?v=albumtrk001',
      metadataSource: TrackMetadataSource.youtubeMusic,
    );
    final albumService = _TestAlbumService();

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: remoteSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        canonicalRemoteTrack: canonicalTrack,
        youtubeMusicSearch: albumService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(albumService.searchCalls, 0);
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('player-menu-go-to-album')),
      findsOneWidget,
    );
    expect(find.text('Ir al álbum'), findsOneWidget);
    await tester.ensureVisible(find.text('Ir al álbum'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Ir al álbum'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('remote-collection-detail')),
      findsOneWidget,
    );
    expect(find.text('Álbum correcto'), findsWidgets);
    expect(albumService.lastAlbumBrowseId, 'MPREalbumCorrect');
    expect(albumService.searchCalls, 1);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ir al álbum'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Ir al álbum'));
    await tester.pumpAndSettle();
    expect(albumService.searchCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('player resolves a missing album name from the song catalog', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const remoteSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Cancion sin album',
      artist: 'Artista del album',
      trackId: 'songalbum01',
      sourceUrl: 'https://www.youtube.com/watch?v=songalbum01',
      duration: Duration(minutes: 3),
      isRemote: true,
    );
    const canonicalTrack = TrackInfo(
      id: 'songalbum01',
      title: 'Cancion sin album',
      artist: 'Artista del album',
      artists: <String>['Artista del album'],
      artistBrowseIds: <String?>['UCalbumArtist'],
      url: 'https://www.youtube.com/watch?v=songalbum01',
      metadataSource: TrackMetadataSource.youtubeMusic,
    );
    final albumService = _TestRelatedAlbumService(
      nextSongs: <InnerTubeSong>[
        InnerTubeSong(
          videoId: 'different01',
          title: 'Otro resultado',
          artists: const <String>['Otro artista'],
          album: 'Álbum incorrecto',
          albumBrowseId: 'MPREalbumWrong',
        ),
        InnerTubeSong(
          videoId: 'songalbum01',
          title: 'Cancion sin album',
          artists: const <String>['Artista del album'],
          album: 'Álbum correcto',
          albumBrowseId: 'MPREalbumCorrect',
        ),
      ],
    );

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: remoteSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        canonicalRemoteTrack: canonicalTrack,
        youtubeMusicSearch: albumService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(albumService.nextCalls, 0);
    expect(albumService.searchCalls, 0);
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('player-menu-go-to-album')),
      findsOneWidget,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-go-to-album')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-go-to-album')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('remote-collection-detail')),
      findsOneWidget,
    );
    expect(albumService.nextCalls, 1);
    expect(albumService.searchCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid album lookup reports unavailable without navigating', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const remoteSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Canción del álbum',
      artist: 'Artista del álbum',
      album: 'Álbum correcto',
      trackId: 'albumtrk001',
      sourceUrl: 'https://www.youtube.com/watch?v=albumtrk001',
      duration: Duration(minutes: 3),
      isRemote: true,
    );
    const canonicalTrack = TrackInfo(
      id: 'albumtrk001',
      title: 'Canción del álbum',
      artist: 'Artista del álbum',
      artists: <String>['Artista del álbum'],
      album: 'Álbum correcto',
      url: 'https://www.youtube.com/watch?v=albumtrk001',
      metadataSource: TrackMetadataSource.youtubeMusic,
    );
    final albumService = _TestAlbumService(albumBrowseId: 'VLnot-an-album');

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: remoteSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        canonicalRemoteTrack: canonicalTrack,
        youtubeMusicSearch: albumService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.pump();

    expect(albumService.searchCalls, 0);
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('player-menu-go-to-album')),
      findsOneWidget,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-go-to-album')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-go-to-album')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('remote-collection-detail')),
      findsNothing,
    );
    expect(
      find.text('No se pudo encontrar el álbum de esta canción.'),
      findsOneWidget,
    );
    expect(albumService.searchCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('album lookup failure does not block the normal player menu', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    const remoteSnapshot = PlayerSnapshot(
      status: PlayerStatus.paused,
      title: 'Canción del álbum',
      artist: 'Artista del álbum',
      album: 'Álbum correcto',
      trackId: 'albumtrk001',
      sourceUrl: 'https://www.youtube.com/watch?v=albumtrk001',
      duration: Duration(minutes: 3),
      isRemote: true,
    );
    const canonicalTrack = TrackInfo(
      id: 'albumtrk001',
      title: 'Canción del álbum',
      artist: 'Artista del álbum',
      artists: <String>['Artista del álbum'],
      album: 'Álbum correcto',
      url: 'https://www.youtube.com/watch?v=albumtrk001',
      metadataSource: TrackMetadataSource.youtubeMusic,
    );
    final albumService = _TestAlbumService(throwOnSearch: true);

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: remoteSnapshot,
        localTrack: localTrack,
        playlists: _TestPlaylistsController(),
        canonicalRemoteTrack: canonicalTrack,
        youtubeMusicSearch: albumService,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Añadir a playlist'), findsOneWidget);
    expect(find.text('Añadir a favoritos'), findsOneWidget);
    expect(find.text('Ir al álbum'), findsOneWidget);
    expect(albumService.searchCalls, 0);
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-go-to-album')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-go-to-album')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('No se pudo encontrar el álbum de esta canción.'),
      findsOneWidget,
    );
    expect(albumService.searchCalls, 1);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('player-menu-go-to-album')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('player-menu-go-to-album')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(albumService.searchCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('title heart toggles Favorites and uses the app accent', (
    tester,
  ) async {
    _configureView(tester, const Size(360, 800));
    final playlists = _TestPlaylistsController();

    await tester.pumpWidget(
      _playerHarness(
        platform: TargetPlatform.android,
        snapshot: snapshot,
        localTrack: localTrack,
        playlists: playlists,
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    final favorite = find.byKey(const ValueKey('player-direct-favorite-heart'));
    final title = find.byKey(const ValueKey('player-track-title'));
    expect(favorite, findsOneWidget);
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    expect(
      tester.getCenter(favorite).dx,
      greaterThan(tester.getCenter(title).dx),
    );

    await tester.tap(favorite);
    await tester.pump();

    expect(playlists.favoriteIds, contains(trackId));
    final filledHeart = tester.widget<Icon>(
      find.descendant(
        of: favorite,
        matching: find.byIcon(Icons.favorite_rounded),
      ),
    );
    expect(filledHeart.color, const Color(0xFFFF3B5C));
    expect(filledHeart.icon, Icons.favorite_rounded);

    await tester.tap(favorite);
    await tester.pump();

    expect(playlists.favoriteIds, isNot(contains(trackId)));
    expect(
      find.descendant(
        of: favorite,
        matching: find.byIcon(Icons.favorite_border_rounded),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

void _configureView(
  WidgetTester tester,
  Size size, {
  double textScaleFactor = 1,
  double topPadding = 0,
  double bottomPadding = 0,
}) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1
    ..padding = FakeViewPadding(top: topPadding, bottom: bottomPadding)
    ..viewPadding = FakeViewPadding(top: topPadding, bottom: bottomPadding);
  tester.platformDispatcher.textScaleFactorTestValue = textScaleFactor;
  addTearDown(() {
    tester.view
      ..resetPhysicalSize()
      ..resetDevicePixelRatio()
      ..resetPadding()
      ..resetViewPadding();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

Widget _playerHarness({
  Key? key,
  required TargetPlatform platform,
  required PlayerSnapshot snapshot,
  required LocalTrack localTrack,
  required _TestPlaylistsController playlists,
  TrackShareService? shareService,
  ArtworkProgressColorService? menuColorService,
  TrackInfo? canonicalRemoteTrack,
  _TestPlayerController? playerController,
  YouTubeMusicSearch? youtubeMusicSearch,
  DownloadController? downloadController,
  VoidCallback? onOpenSearch,
  VoidCallback? onCollapse,
  bool drawBackground = false,
  bool disableAnimations = false,
  ValueListenable<bool>? trackTransitionsEnabledListenable,
  PlayerStyle style = defaultPlayerStyle,
  PlayerFont? playerFont,
  bool showAudioQuality = false,
  _PlayerFontSettingsController? settingsController,
  PlayerArtworkStyle artworkStyle = defaultPlayerArtworkStyle,
  bool animatedArtworkEnabled = false,
  SurfaceBackgroundMode backgroundMode = SurfaceBackgroundMode.accent,
  Brightness brightness = Brightness.dark,
  AppAccent accent = AppAccent.blue,
  LocalAudioQualityService? localAudioQualityService,
  PlaybackQueueState? playbackQueue,
}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: accent.seedColor,
    brightness: brightness,
  ).copyWith(primary: accent.seedColor);

  return ProviderScope(
    key: key,
    overrides: [
      if (localAudioQualityService != null)
        localPlaybackAudioQualityServiceProvider.overrideWithValue(
          localAudioQualityService,
        ),
      playerControllerProvider.overrideWith(
        () =>
            playerController ??
            _TestPlayerController(
              snapshot,
              canonicalRemoteTrack: canonicalRemoteTrack,
            ),
      ),
      playlistsControllerProvider.overrideWith(() => playlists),
      if (playerFont != null || showAudioQuality || settingsController != null)
        settingsControllerProvider.overrideWith(
          () =>
              settingsController ??
              _PlayerFontSettingsController(
                playerFont ?? defaultPlayerFont,
                showAudioQuality: showAudioQuality,
              ),
        ),
      if (playbackQueue != null)
        playbackQueueProvider.overrideWith(
          () => _TestPlaybackQueueNotifier(playbackQueue),
        ),
      libraryTracksProvider.overrideWith((ref) async => [localTrack]),
      trackShareServiceProvider.overrideWithValue(
        shareService ?? _TestTrackShareService(),
      ),
      if (menuColorService != null)
        artworkSurfaceColorServiceProvider.overrideWithValue(menuColorService),
      appStringsProvider.overrideWithValue(
        const AppStrings(AppLanguage.spanish),
      ),
      youtubeMusicSearchProvider.overrideWithValue(
        youtubeMusicSearch ?? _TestAlbumService(),
      ),
      trackVideoPreviewProvider.overrideWith((ref, request) async => null),
      if (downloadController != null)
        downloadControllerProvider.overrideWith(() => downloadController),
    ],
    child: MaterialApp(
      theme: ThemeData(
        platform: platform,
        colorScheme: scheme,
        extensions: <ThemeExtension<dynamic>>[
          AppAccentTheme(accent: accent),
          AppSurfaceTheme(backgroundMode: backgroundMode),
        ],
      ),
      builder: disableAnimations
          ? (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            )
          : null,
      home: Scaffold(
        body: trackTransitionsEnabledListenable == null
            ? PlayerPanel(
                drawBackground: drawBackground,
                onOpenSearch: onOpenSearch,
                onCollapse: onCollapse,
                style: style,
                artworkStyle: artworkStyle,
                animatedArtworkEnabled: animatedArtworkEnabled,
              )
            : ValueListenableBuilder<bool>(
                valueListenable: trackTransitionsEnabledListenable,
                builder: (context, enabled, _) => PlayerPanel(
                  drawBackground: drawBackground,
                  onOpenSearch: onOpenSearch,
                  onCollapse: onCollapse,
                  trackTransitionsEnabled: enabled,
                  style: style,
                  artworkStyle: artworkStyle,
                  animatedArtworkEnabled: animatedArtworkEnabled,
                ),
              ),
      ),
    ),
  );
}

class _PlayerFontSettingsController extends SettingsController {
  _PlayerFontSettingsController(this.font, {this.showAudioQuality = false});

  final PlayerFont font;
  final bool showAudioQuality;

  @override
  Future<SettingsState> build() async => SettingsState(
    downloadDirectory: '/tmp/Inutil-Music',
    language: AppLanguage.spanish,
    playerFont: font,
    showAudioQuality: showAudioQuality,
  );

  @override
  Future<void> setShowAudioQuality(bool enabled) async {
    final current = state.asData?.value ?? await future;
    state = AsyncData(current.copyWith(showAudioQuality: enabled));
  }
}

class _TestPlaybackQueueNotifier extends PlaybackQueueNotifier {
  _TestPlaybackQueueNotifier(this.initial);

  final PlaybackQueueState initial;

  @override
  PlaybackQueueState build() => initial;
}

class _RecordingDownloadController extends DownloadController {
  _RecordingDownloadController({this.fail = false});

  final bool fail;
  int downloadCalls = 0;
  TrackInfo? downloadedTrack;

  @override
  Map<String, DownloadTaskState> build() => const {};

  @override
  Future<void> downloadAudio(TrackInfo track) async {
    downloadCalls += 1;
    downloadedTrack = track;
    if (fail) {
      throw StateError('enqueue failed');
    }
  }
}

class _TestArtistService
    implements YouTubeMusicSearch, YouTubeMusicArtistProfileLookup {
  String? lastBrowseId;
  int profileCalls = 0;

  @override
  Future<List<InnerTubeSong>> searchSongs(
    String query, {
    int limit = 20,
  }) async => const <InnerTubeSong>[];

  @override
  Future<InnerTubeArtistProfile> getArtistProfile(
    String artistBrowseId, {
    String? fallbackName,
    String? fallbackThumbnailUrl,
    int songLimit = 20,
    int releaseLimit = 20,
  }) async {
    profileCalls += 1;
    lastBrowseId = artistBrowseId;
    return InnerTubeArtistProfile(
      artist: InnerTubeArtist(
        browseId: artistBrowseId,
        name: fallbackName ?? 'Artista',
        thumbnailUrl: fallbackThumbnailUrl,
      ),
      popularSongs: const <InnerTubeSong>[],
      albums: const <InnerTubeAlbum>[],
      singles: const <InnerTubeAlbum>[],
    );
  }
}

class _TestAlbumService
    implements
        YouTubeMusicSearch,
        YouTubeMusicCatalogSearch,
        YouTubeMusicAlbumLookup {
  _TestAlbumService({
    this.albumBrowseId = 'MPREalbumCorrect',
    this.throwOnSearch = false,
  });

  final String albumBrowseId;
  final bool throwOnSearch;
  int searchCalls = 0;
  int songSearchCalls = 0;
  String? lastAlbumBrowseId;

  @override
  Future<List<InnerTubeSong>> searchSongs(
    String query, {
    int limit = 20,
  }) async {
    songSearchCalls += 1;
    return const <InnerTubeSong>[];
  }

  @override
  Future<List<InnerTubeSong>> searchVideos(
    String query, {
    int limit = 20,
  }) async => const <InnerTubeSong>[];

  @override
  Future<List<InnerTubeAlbum>> searchAlbums(
    String query, {
    int limit = 20,
  }) async {
    searchCalls += 1;
    if (throwOnSearch) {
      throw StateError('album search failed');
    }
    return <InnerTubeAlbum>[
      InnerTubeAlbum(
        browseId: albumBrowseId,
        title: 'Álbum correcto',
        artists: const <String>['Artista del álbum'],
        year: '2026',
        type: 'Álbum',
        thumbnailUrl: 'https://example.invalid/album.jpg',
      ),
    ];
  }

  @override
  Future<List<InnerTubeSong>> getAlbumSongs(
    String browseId, {
    int limit = innerTubeDetailResultLimit,
  }) async {
    lastAlbumBrowseId = browseId;
    return <InnerTubeSong>[
      InnerTubeSong(
        videoId: 'albumtrk001',
        title: 'Canción del álbum',
        artists: const <String>['Artista del álbum'],
        album: 'Álbum correcto',
      ),
    ];
  }
}

class _TestRelatedAlbumService extends _TestAlbumService
    implements YouTubeMusicRelated {
  _TestRelatedAlbumService({required this.nextSongs});

  final List<InnerTubeSong> nextSongs;
  int nextCalls = 0;

  @override
  Future<InnerTubeNextPage> getNext(
    String videoId, {
    bool radio = false,
    int limit = innerTubeDetailResultLimit,
  }) async {
    nextCalls += 1;
    return InnerTubeNextPage(songs: nextSongs.take(limit).toList());
  }

  @override
  Future<InnerTubeNextPage> getNextContinuation(
    String continuation, {
    int limit = innerTubeDetailResultLimit,
  }) async => InnerTubeNextPage(songs: const <InnerTubeSong>[]);

  @override
  Future<InnerTubeRelatedPage> getRelated(
    String browseId, {
    int limit = 20,
  }) async => InnerTubeRelatedPage(
    songs: const <InnerTubeSong>[],
    albums: const <InnerTubeAlbum>[],
    artists: const <InnerTubeArtist>[],
    collections: const <InnerTubeHomeCollection>[],
  );

  @override
  Future<InnerTubeRelatedPage> getRelatedContinuation(
    String continuation, {
    int limit = 20,
  }) => getRelated(continuation, limit: limit);
}

class _TestTrackShareService implements TrackShareService {
  _TestTrackShareService({
    this.canShareResult = true,
    this.throwsOnShare = false,
  });

  final bool canShareResult;
  final bool throwsOnShare;
  int shareCalls = 0;
  TrackInfo? sharedTrack;
  String? message;
  String? title;
  String? subject;
  Rect? sharePositionOrigin;

  @override
  bool canShare(TrackInfo track) => canShareResult;

  @override
  Future<void> shareTrack(
    TrackInfo track, {
    required String message,
    required String title,
    String? subject,
    Rect? sharePositionOrigin,
  }) async {
    shareCalls += 1;
    sharedTrack = track;
    this.message = message;
    this.title = title;
    this.subject = subject;
    this.sharePositionOrigin = sharePositionOrigin;
    if (throwsOnShare) {
      throw StateError('share failed');
    }
  }
}

class _TestPlayerController extends PlayerController {
  _TestPlayerController(
    this.snapshot, {
    this.canonicalRemoteTrack,
    this.preparedAudioSource,
    this.localTrack,
  });

  final PlayerSnapshot snapshot;
  TrackInfo? canonicalRemoteTrack;
  final RemotePlaybackSource? preparedAudioSource;
  LocalTrack? localTrack;
  int seekCalls = 0;
  Duration? lastSeek;
  int volumeCalls = 0;
  double? lastVolume;
  int togglePlayPauseCalls = 0;
  int playNextCalls = 0;

  @override
  Future<PlayerSnapshot> build() async => snapshot;

  void emit(PlayerSnapshot nextSnapshot) {
    state = AsyncData(nextSnapshot);
  }

  @override
  Future<void> seek(Duration position) async {
    seekCalls++;
    lastSeek = position;
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls++;
    lastVolume = volume;
  }

  @override
  Future<void> togglePlayPause() async {
    togglePlayPauseCalls++;
    final current = state.value ?? snapshot;
    emit(
      current.copyWith(
        status: current.status == PlayerStatus.playing
            ? PlayerStatus.paused
            : PlayerStatus.playing,
      ),
    );
  }

  @override
  Future<void> playNext({
    bool automatic = false,
    bool fromRemoteSpeaker = false,
  }) async {
    playNextCalls++;
  }

  @override
  TrackInfo? currentRemoteTrackFor(String sourceUrl) {
    final track = canonicalRemoteTrack;
    return track?.url == sourceUrl ? track : null;
  }

  @override
  LocalTrack? currentLocalTrackFor(String? trackId) {
    final track = localTrack;
    return track?.id == trackId ? track : null;
  }

  @override
  RemotePlaybackSource? preparedAudioSourceFor(String sourceUrl) {
    final source = preparedAudioSource;
    return source?.track.url == sourceUrl ? source : null;
  }
}

class _TestPlaylistsController extends PlaylistsController {
  final now = DateTime(2026);
  int remoteFavoriteCalls = 0;
  TrackInfo? remoteFavoriteTrack;

  @override
  Future<bool> toggleFavoriteRemote(
    TrackInfo track, {
    bool download = true,
  }) async {
    remoteFavoriteCalls++;
    remoteFavoriteTrack = track;
    return true;
  }

  Set<String> get favoriteIds {
    final playlists = state.value ?? const <Playlist>[];
    return playlists
        .where((playlist) => playlist.isFavorites)
        .expand((playlist) => playlist.trackIds)
        .toSet();
  }

  @override
  Future<List<Playlist>> build() async => const <Playlist>[];

  @override
  Future<bool> toggleFavorite(String trackId) async {
    final normalized = trackId.trim();
    final playlists = state.value ?? await future;
    final index = playlists.indexWhere((playlist) => playlist.isFavorites);
    final current = index < 0
        ? Playlist(
            id: Playlist.favoritesId,
            name: 'Favoritos',
            trackIds: const [],
            createdAt: now,
            updatedAt: now,
          )
        : playlists[index];
    final wasFavorite = current.trackIds.contains(normalized);
    final updated = current.copyWith(
      trackIds: wasFavorite
          ? current.trackIds.where((id) => id != normalized).toList()
          : [...current.trackIds, normalized],
      updatedAt: now,
    );
    final next = [...playlists];
    if (index < 0) {
      next.add(updated);
    } else {
      next[index] = updated;
    }
    state = AsyncData(next);
    return !wasFavorite;
  }
}

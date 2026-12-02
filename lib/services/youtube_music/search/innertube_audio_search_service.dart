import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../../features/music/domain/entities/track_info.dart';
import '../../audio_recognition/shazam_acoustic_recognizer.dart';
import '../innertube_search_service.dart';

/// Structured error thrown when microphone/speech setup cannot start.
class AudioSearchException implements Exception {
  const AudioSearchException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Result of a voice or acoustic music recognition attempt.
class AudioSearchOutcome {
  const AudioSearchOutcome({
    required this.tracks,
    this.recognizedLabel,
    this.matchedVia,
  });

  final List<TrackInfo> tracks;
  final String? recognizedLabel;
  final String? matchedVia;
}

/// Servicio de reconocimiento acústico y búsqueda por voz/letra 100 % in-app:
/// 1) **Escuchar canción (Shazam acústico nativo):** captura PCM 16 kHz mono
///    real con `AudioRecord` (sin supresión de ruido vocal), realiza sondeos
///    progresivos en vivo sin cortar la grabación y resuelve el track en
///    InnerTube sin salir de Inutix Music.
/// 2) **Cantar o decir:** `SpeechRecognizer` nativo con transcripción parcial
///    en tiempo real combinado con búsqueda de letras en `lrclib.net` +
///    InnerTube.
class InnertubeAudioSearchService {
  InnertubeAudioSearchService({
    InnerTubeSearchService? searchService,
    ShazamAcousticRecognizer? acousticRecognizer,
    MethodChannel? channel,
    EventChannel? amplitudeChannel,
  }) : _searchService = searchService ?? InnerTubeSearchService(),
       _acousticRecognizer = acousticRecognizer ?? ShazamAcousticRecognizer(),
       _channel = channel ?? const MethodChannel('inutil_music/audio_recorder'),
       _amplitudeChannel =
           amplitudeChannel ??
           const EventChannel('inutil_music/audio_amplitude');

  final InnerTubeSearchService _searchService;
  final ShazamAcousticRecognizer _acousticRecognizer;
  final MethodChannel _channel;
  final EventChannel _amplitudeChannel;

  String? _lastRecognizedQuery;
  String? get lastRecognizedQuery => _lastRecognizedQuery;

  /// Inicia captura real de audio PCM 16 kHz mono para identificación acústica
  /// estilo Shazam (canción sonando en bocina/radio/TV).
  Future<bool> startMusicListening() async {
    _lastRecognizedQuery = null;
    try {
      final res = await _channel.invokeMethod<bool>('startAudioCapture');
      return res ?? false;
    } on PlatformException catch (e) {
      throw AudioSearchException(
        e.code,
        e.message ?? 'No se pudo acceder al micrófono.',
      );
    } on MissingPluginException {
      throw const AudioSearchException(
        'unsupported_platform',
        'El reconocimiento por micrófono solo está disponible en Android.',
      );
    }
  }

  /// Toma una instantánea del PCM acumulado SIN detener el micrófono y ejecuta
  /// un sondeo progresivo contra Shazam. Retorna `null` si aún no hay
  /// coincidencia (para que el sheet siga escuchando sin cortes).
  Future<AudioSearchOutcome?> peekMusicListeningAndRecognize() async {
    Uint8List pcmBytes;
    try {
      final raw = await _channel.invokeMethod<Uint8List>('peekAudioCapturePcm');
      pcmBytes = raw ?? Uint8List(0);
    } catch (_) {
      return null;
    }
    if (pcmBytes.length < 48000) {
      return null;
    }
    final match = await _acousticRecognizer.recognizePcm16k(pcmBytes);
    if (match == null) {
      return null;
    }
    return _resolveShazamMatch(match);
  }

  /// Detiene la captura PCM, calcula la huella acústica Shazam en isolate y
  /// resuelve la canción en InnerTube para reproducirla dentro de Inutix Music.
  Future<AudioSearchOutcome> stopMusicListeningAndRecognize() async {
    Uint8List pcmBytes;
    try {
      final raw = await _channel.invokeMethod<Uint8List>(
        'stopAudioCaptureAndGetPcm',
      );
      pcmBytes = raw ?? Uint8List(0);
    } catch (_) {
      return const AudioSearchOutcome(tracks: []);
    }
    if (pcmBytes.length < 32000) {
      return const AudioSearchOutcome(tracks: []);
    }

    final match = await _acousticRecognizer.recognizePcm16k(pcmBytes);
    if (match == null) {
      return const AudioSearchOutcome(tracks: []);
    }
    return _resolveShazamMatch(match);
  }

  Future<AudioSearchOutcome> _resolveShazamMatch(
    ShazamRecognitionMatch match,
  ) async {
    final label = match.artist.isNotEmpty
        ? '${match.title} — ${match.artist}'
        : match.title;
    _lastRecognizedQuery = label;

    final query = match.artist.isNotEmpty
        ? '${match.title} ${match.artist}'
        : match.title;
    final tracks = await _searchInnerTube(query, limit: 8);
    return AudioSearchOutcome(
      tracks: tracks,
      recognizedLabel: label,
      matchedVia: 'shazam',
    );
  }

  /// Inicia el reconocimiento nativo de voz/canto (`SpeechRecognizer`).
  Future<bool> startListening() async {
    _lastRecognizedQuery = null;
    try {
      final res = await _channel.invokeMethod<bool>('startListening');
      return res ?? false;
    } on PlatformException catch (e) {
      throw AudioSearchException(
        e.code,
        e.message ?? 'No se pudo iniciar el reconocimiento de voz.',
      );
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Obtiene la transcripción parcial más reciente sin detener la escucha.
  Future<String> peekVoicePartial() async {
    try {
      final partial = await _channel.invokeMethod<String>('peekVoicePartial');
      return (partial ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  /// Detiene el reconocimiento de voz y busca tanto por texto directo en
  /// InnerTube como por fragmentos de letra cantada en `lrclib.net`.
  Future<List<TrackInfo>> stopListeningAndSearch() async {
    try {
      final query = await _channel.invokeMethod<String>(
        'stopListeningAndGetQuery',
      );
      if (query != null && query.trim().isNotEmpty) {
        _lastRecognizedQuery = query.trim();
        return await searchByVoiceQuery(query.trim());
      }
    } catch (_) {}
    return const [];
  }

  /// Cancela cualquier grabación o escucha activa y libera el micrófono.
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<bool>('cancelAudioSearch');
    } catch (_) {}
  }

  /// Stream de amplitud real del micrófono (0.0 a 1.0) vía EventChannel nativo,
  /// con respaldo seguro para tests o plataformas sin plugin nativo.
  Stream<double> get amplitudeStream {
    try {
      return _amplitudeChannel
          .receiveBroadcastStream()
          .map((event) => (event is num) ? event.toDouble().clamp(0.05, 1.0) : 0.2)
          .handleError((_) {});
    } catch (_) {
      return Stream.periodic(
        const Duration(milliseconds: 120),
        (i) => (0.18 + (0.45 * ((i % 5) / 5.0))),
      );
    }
  }

  /// Resuelve canciones a partir de texto dicho o un fragmento de letra cantada.
  /// Combina búsqueda de letras en `lrclib.net` + búsqueda directa en InnerTube.
  Future<List<TrackInfo>> searchByVoiceQuery(
    String query, {
    int limit = 10,
  }) async {
    final clean = query.trim();
    if (clean.isEmpty) return const [];

    final wordCount = clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final lyricsFuture = wordCount >= 3
        ? _lookupLyricsCandidates(clean)
        : Future<List<({String title, String artist})>>.value(const []);
    final directFuture = _searchInnerTube(clean, limit: limit);

    final results = await Future.wait([lyricsFuture, directFuture]);
    final lyricCandidates =
        results[0] as List<({String title, String artist})>;
    final directTracks = results[1] as List<TrackInfo>;

    if (lyricCandidates.isEmpty) {
      return directTracks;
    }

    // Resolve top 2 lyric-matched songs into playable InnerTube tracks first.
    final resolvedFromLyrics = <TrackInfo>[];
    final seenIds = <String>{};
    for (final cand in lyricCandidates.take(2)) {
      final q = '${cand.title} ${cand.artist}'.trim();
      final found = await _searchInnerTube(q, limit: 2);
      for (final t in found) {
        if (seenIds.add(t.id)) {
          resolvedFromLyrics.add(t);
        }
      }
    }

    final merged = <TrackInfo>[...resolvedFromLyrics];
    for (final t in directTracks) {
      if (seenIds.add(t.id)) {
        merged.add(t);
      }
    }
    return merged.take(limit).toList(growable: false);
  }

  /// Búsqueda directa por bytes PCM 16 kHz mono 16-bit LE.
  Future<List<TrackInfo>> searchByAudio(List<int> audioBytes) async {
    if (audioBytes.length < 32000) return const [];
    final bytes = audioBytes is Uint8List
        ? audioBytes
        : Uint8List.fromList(audioBytes);
    final match = await _acousticRecognizer.recognizePcm16k(bytes);
    if (match == null) return const [];
    final q = match.artist.isNotEmpty
        ? '${match.title} ${match.artist}'
        : match.title;
    return _searchInnerTube(q, limit: 8);
  }

  Future<List<TrackInfo>> _searchInnerTube(String query, {int limit = 8}) async {
    try {
      final songs = await _searchService.searchSongs(query, limit: limit);
      return songs
          .map(
            (s) => TrackInfo(
              id: s.videoId,
              title: s.title,
              artist: s.artists.join(', '),
              url: 'https://youtube.com/watch?v=${s.videoId}',
              thumbnailUrl: s.thumbnailUrl,
              duration: s.duration,
              album: s.album,
            ),
          )
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<List<({String title, String artist})>> _lookupLyricsCandidates(
    String phrase,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {'q': phrase});
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'InutixMusic/2.6');
      final resp = await req.close().timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) return const [];
      final text = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(text);
      if (decoded is! List) return const [];
      final out = <({String title, String artist})>[];
      final seen = <String>{};
      for (final item in decoded) {
        if (item is! Map) continue;
        final title = (item['trackName'] ?? item['name'] ?? '').toString().trim();
        final artist = (item['artistName'] ?? '').toString().trim();
        if (title.isEmpty || artist.isEmpty) continue;
        final key = '${title.toLowerCase()}|${artist.toLowerCase()}';
        if (seen.add(key)) {
          out.add((title: title, artist: artist));
          if (out.length >= 3) break;
        }
      }
      return out;
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
  }
}

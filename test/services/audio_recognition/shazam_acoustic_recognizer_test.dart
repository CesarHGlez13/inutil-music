import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/services/audio_recognition/shazam_acoustic_recognizer.dart';

void main() {
  group('ShazamAcousticRecognizer', () {
    test('returns empty signature for audio shorter than 1 second', () {
      final tiny = Uint8List(16000); // 0.5s
      final res = ShazamAcousticRecognizer.buildSignatureFromPcm16k(tiny);
      expect(res.uri, isEmpty);
      expect(res.sampleMs, 0);
    });

    test('produces valid 56-byte header + CRC32 on multi-tone 4s signal', () {
      const sampleRate = 16000;
      const seconds = 4;
      const n = sampleRate * seconds;
      final pcm = ByteData(n * 2);
      // Multi-band harmonic burst so peaks trigger across Shazam bands.
      for (var i = 0; i < n; i++) {
        final t = i / sampleRate;
        final burst = ((t * 2.0).floor() % 2 == 0) ? 1.0 : 0.08;
        final v =
            burst *
            (math.sin(2 * math.pi * 440.0 * t) * 9000 +
                math.sin(2 * math.pi * 1020.0 * t) * 8500 +
                math.sin(2 * math.pi * 2300.0 * t) * 7500 +
                math.sin(2 * math.pi * 4100.0 * t) * 6500);
        pcm.setInt16(i * 2, v.round().clamp(-32768, 32767), Endian.little);
      }

      final sig = ShazamAcousticRecognizer.buildSignatureFromPcm16k(
        pcm.buffer.asUint8List(),
      );
      // Lead 0.35s finger-tap noise is trimmed for clips > 2.5s.
      expect(sig.sampleMs, 3650);
      expect(sig.uri, startsWith('data:audio/vnd.shazam.sig;base64,'));

      final raw = base64Decode(sig.uri.split(',').last);
      expect(raw.length, greaterThan(56));
      final hdr = ByteData.sublistView(raw);
      expect(hdr.getUint32(0, Endian.little), 0xCAFE2580);
      expect(hdr.getUint32(12, Endian.little), 0x94119C00);
      expect(hdr.getUint32(48, Endian.little), 0x40000000);
      final sizeMinusHeader = hdr.getUint32(8, Endian.little);
      expect(sizeMinusHeader, raw.length - 48);
      expect(hdr.getUint32(52, Endian.little), sizeMinusHeader);
    });

    test('normalizes quiet -24dB phone-mic signal and rejects pure silence', () {
      const sampleRate = 16000;
      const n = sampleRate * 4;
      final silence = Uint8List(n * 2);
      expect(
        ShazamAcousticRecognizer.buildSignatureFromPcm16k(silence).uri,
        isEmpty,
      );

      final quietPcm = ByteData(n * 2);
      for (var i = 0; i < n; i++) {
        final t = i / sampleRate;
        final burst = ((t * 2.0).floor() % 2 == 0) ? 1.0 : 0.08;
        final v =
            burst *
            (math.sin(2 * math.pi * 440.0 * t) * 450 +
                math.sin(2 * math.pi * 1020.0 * t) * 420 +
                math.sin(2 * math.pi * 2300.0 * t) * 380 +
                math.sin(2 * math.pi * 4100.0 * t) * 320);
        quietPcm.setInt16(i * 2, v.round().clamp(-32768, 32767), Endian.little);
      }
      final sig = ShazamAcousticRecognizer.buildSignatureFromPcm16k(
        quietPcm.buffer.asUint8List(),
      );
      expect(sig.uri, startsWith('data:audio/vnd.shazam.sig;base64,'));
    });

    test('matches quiet -22dB simulated phone-mic fixture when present', () async {
      final fixture = File('/tmp/test_mic_quiet.raw');
      if (!fixture.existsSync()) return;
      final bytes = await fixture.readAsBytes();
      final recognizer = ShazamAcousticRecognizer();
      final match = await recognizer.recognizePcm16k(bytes);
      expect(match, isNotNull);
      expect(match!.title.toLowerCase(), contains('x100to'));
      final artistLower = match.artist.toLowerCase();
      expect(
        artistLower.contains('grupo frontera') ||
            artistLower.contains('bad bunny'),
        isTrue,
      );
    });

    test('matches real 16kHz PCM audio fixture when present on dev machine', () async {
      final fixture = File('/tmp/test_shazam.raw');
      if (!fixture.existsSync()) return;
      final bytes = await fixture.readAsBytes();
      final recognizer = ShazamAcousticRecognizer();
      final match = await recognizer.recognizePcm16k(bytes);
      expect(match, isNotNull);
      expect(match!.title.toLowerCase(), contains('instant crush'));
      expect(match.artist.toLowerCase(), contains('daft punk'));
    });
  });
}

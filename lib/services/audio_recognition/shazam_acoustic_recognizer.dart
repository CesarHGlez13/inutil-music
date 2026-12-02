import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Match returned by Shazam's acoustic landmark discovery endpoint.
class ShazamRecognitionMatch {
  const ShazamRecognitionMatch({
    required this.title,
    required this.artist,
    this.coverUrl,
    this.shazamId,
  });

  final String title;
  final String artist;
  final String? coverUrl;
  final String? shazamId;
}

/// Pure-Dart zero-dependency Shazam acoustic landmark fingerprinter & client.
///
/// Consumes 16 kHz mono 16-bit signed little-endian PCM bytes captured from
/// the device microphone (`AudioRecord`), extracts 4-band spectral peaks using
/// the exact SongRec/Shazam ring-buffer algorithm inside a background isolate,
/// packs the 56-byte CRC32-verified binary signature, and queries
/// `amp.shazam.com/discovery/v5/...` (no API key required).
class ShazamAcousticRecognizer {
  ShazamAcousticRecognizer({HttpClient? httpClient})
      : _externalClient = httpClient;

  final HttpClient? _externalClient;

  /// Computes the DC-removed RMS amplitude of 16 kHz mono s16le PCM bytes.
  static double computeRms(Uint8List pcmBytes) {
    final totalSamples = pcmBytes.length ~/ 2;
    if (totalSamples == 0) return 0.0;
    final bd = ByteData.sublistView(pcmBytes);
    var sum = 0.0;
    for (var i = 0; i < totalSamples; i++) {
      sum += bd.getInt16(i * 2, Endian.little).toDouble();
    }
    final mean = sum / totalSamples;
    var sumSq = 0.0;
    for (var i = 0; i < totalSamples; i++) {
      final d = bd.getInt16(i * 2, Endian.little).toDouble() - mean;
      sumSq += d * d;
    }
    return math.sqrt(sumSq / totalSamples);
  }

  /// Generates a Shazam `data:audio/vnd.shazam.sig;base64,...` URI from raw
  /// 16 kHz mono s16le PCM bytes. Runs synchronously (call via [Isolate.run]).
  ///
  /// Applies real-world phone-microphone conditioning before FFT:
  /// - Trims the initial 0.35 s finger-tap transient when audio exceeds 2.5 s.
  /// - Caps analysis to the latest 9.0 s window so payloads stay compact.
  /// - Removes DC offset and applies automatic RMS gain normalization
  ///   (up to 24x, targeting RMS 6000) so quiet distant speakers match reliably.
  static ({String uri, int sampleMs}) buildSignatureFromPcm16k(
    Uint8List pcmBytes,
  ) {
    final totalSamples = pcmBytes.length ~/ 2;
    if (totalSamples < 16000) {
      return (uri: '', sampleMs: 0);
    }

    const trimLeadSamples = 5600; // 0.35 s @ 16 kHz
    const maxWindowSamples = 144000; // 9.0 s @ 16 kHz

    var startSample = 0;
    if (totalSamples > maxWindowSamples) {
      startSample = totalSamples - maxWindowSamples;
    } else if (totalSamples > 40000) {
      startSample = trimLeadSamples;
    }
    final sampleCount = totalSamples - startSample;
    if (sampleCount < 16000) {
      return (uri: '', sampleMs: 0);
    }

    final bd = ByteData.sublistView(pcmBytes);
    final samples = Float64List(sampleCount);
    var sum = 0.0;
    for (var i = 0; i < sampleCount; i++) {
      final v = bd.getInt16((startSample + i) * 2, Endian.little).toDouble();
      samples[i] = v;
      sum += v;
    }

    // DC offset removal + RMS measurement.
    final mean = sum / sampleCount;
    var sumSq = 0.0;
    for (var i = 0; i < sampleCount; i++) {
      final centered = samples[i] - mean;
      samples[i] = centered;
      sumSq += centered * centered;
    }
    final rms = math.sqrt(sumSq / sampleCount);
    if (rms < 25.0) {
      // Pure silence / muted mic — avoid wasting a network call.
      return (uri: '', sampleMs: sampleCount ~/ 16);
    }

    // Automatic gain normalization for quiet phone-mic captures (-24 dB to 0 dB).
    const targetRms = 6000.0;
    final gain = (targetRms / rms).clamp(1.0, 24.0);
    if (gain > 1.01) {
      for (var i = 0; i < sampleCount; i++) {
        final scaled = samples[i] * gain;
        samples[i] = scaled > 32767.0
            ? 32767.0
            : (scaled < -32768.0 ? -32768.0 : scaled);
      }
    }

    // Hanning window matching numpy.hanning(2050)[1:-1]
    final hanning = Float64List(2048);
    for (var i = 0; i < 2048; i++) {
      final idx = i + 1;
      hanning[i] = 0.5 - 0.5 * math.cos((2.0 * math.pi * idx) / 2049.0);
    }

    final ringInput = Float64List(2048);
    var inputPos = 0;
    final fftRing = List<Float64List>.generate(256, (_) => Float64List(1025));
    var fftPos = 0;
    final spreadRing = List<Float64List>.generate(
      256,
      (_) => Float64List(1025),
    );
    var spreadPos = 0;
    var numSpread = 0;

    final bands = <int, List<({int passNum, int mag, int bin})>>{
      0: [],
      1: [],
      2: [],
      3: [],
    };

    final re = Float64List(2048);
    final im = Float64List(2048);
    final nChunks = sampleCount ~/ 128;

    const nbOffsets = [-10, -7, -4, -3, 1, 2, 5, 8];
    const timeSpreadOffsets = [-2, -4, -7];
    const timeCheckOffsets = [
      -53,
      -45,
      165,
      172,
      179,
      186,
      193,
      200,
      214,
      221,
      228,
      235,
      242,
      249,
    ];

    for (var chunkIdx = 0; chunkIdx < nChunks; chunkIdx++) {
      final base = chunkIdx * 128;
      for (var k = 0; k < 128; k++) {
        ringInput[inputPos + k] = samples[base + k];
      }
      inputPos = (inputPos + 128) & 2047;

      // Windowed ordered 2048 samples ending at inputPos
      for (var i = 0; i < 2048; i++) {
        re[i] = ringInput[(inputPos + i) & 2047] * hanning[i];
        im[i] = 0.0;
      }
      _fft2048(re, im);

      final mag = fftRing[fftPos];
      for (var b = 0; b < 1025; b++) {
        final v = (re[b] * re[b] + im[b] * im[b]) / 131072.0; // (1 << 17)
        mag[b] = v > 1e-10 ? v : 1e-10;
      }

      // 1) Frequency spread: max(mag[b], mag[b-1], mag[b-2])
      final curSpread = spreadRing[spreadPos];
      curSpread[0] = mag[0];
      curSpread[1] = mag[1];
      for (var b = 2; b < 1025; b++) {
        var m = mag[b];
        if (mag[b - 1] > m) m = mag[b - 1];
        if (mag[b - 2] > m) m = mag[b - 2];
        curSpread[b] = m;
      }

      // 2) Time spread backward (-2, -4, -7)
      for (final off in timeSpreadOffsets) {
        final target = spreadRing[(spreadPos + off) & 255];
        for (var b = 0; b < 1025; b++) {
          if (curSpread[b] > target[b]) {
            target[b] = curSpread[b];
          }
        }
      }

      numSpread++;
      if (numSpread >= 47) {
        final fftM46 = fftRing[(fftPos - 46) & 255];
        final spM49 = spreadRing[(spreadPos - 49) & 255];
        for (var binI = 10; binI < 1015; binI++) {
          final val = fftM46[binI];
          if (val >= 0.015625 && val >= spM49[binI - 1]) {
            var maxNb = 0.0;
            for (final bo in nbOffsets) {
              final v0 = spM49[binI + bo];
              if (v0 > maxNb) maxNb = v0;
            }
            if (val > maxNb) {
              var maxT = maxNb;
              for (final toff in timeCheckOffsets) {
                final v1 = spreadRing[(spreadPos + toff) & 255][binI - 1];
                if (v1 > maxT) maxT = v1;
              }
              if (val > maxT) {
                final magV = math.log(math.max(0.015625, val)) * 1477.3 + 6144.0;
                final bef =
                    math.log(math.max(0.015625, fftM46[binI - 1])) * 1477.3 +
                    6144.0;
                final aft =
                    math.log(math.max(0.015625, fftM46[binI + 1])) * 1477.3 +
                    6144.0;
                final denom = 2.0 * magV - bef - aft;
                final pv = denom.abs() > 1e-6 ? (aft - bef) / denom : 0.0;
                final cb = (binI * 64 + pv * 64).toInt();
                final hz = cb * (16000.0 / 2.0 / 1024.0 / 64.0);
                int band;
                if (hz >= 250.0 && hz < 520.0) {
                  band = 0;
                } else if (hz >= 520.0 && hz < 1450.0) {
                  band = 1;
                } else if (hz >= 1450.0 && hz < 3500.0) {
                  band = 2;
                } else if (hz >= 3500.0 && hz <= 5500.0) {
                  band = 3;
                } else {
                  continue;
                }
                final magInt = magV.toInt().clamp(0, 65535);
                bands[band]!.add((
                  passNum: numSpread - 46,
                  mag: magInt,
                  bin: cb.clamp(0, 65535),
                ));
              }
            }
          }
        }
      }

      fftPos = (fftPos + 1) & 255;
      spreadPos = (spreadPos + 1) & 255;
    }

    final body = BytesBuilder(copy: false);
    var totalPeaks = 0;
    for (var bandId = 0; bandId < 4; bandId++) {
      final peaks = bands[bandId]!;
      if (peaks.isEmpty) continue;
      totalPeaks += peaks.length;
      final bBuf = BytesBuilder(copy: false);
      var lastPass = 0;
      for (final p in peaks) {
        var diff = p.passNum - lastPass;
        if (diff >= 255) {
          bBuf.addByte(255);
          bBuf.add(_u32le(p.passNum));
          lastPass = p.passNum;
          diff = 0;
        }
        bBuf.addByte(diff & 0xFF);
        bBuf.add(_u16le(p.mag));
        bBuf.add(_u16le(p.bin));
        lastPass = p.passNum;
      }
      final rawBytes = bBuf.toBytes();
      final rawLen = rawBytes.length;
      body.add(_u32le(0x60030040 + bandId));
      body.add(_u32le(rawLen));
      body.add(rawBytes);
      final pad = (4 - (rawLen % 4)) % 4;
      for (var p = 0; p < pad; p++) {
        body.addByte(0);
      }
    }

    if (totalPeaks < 8) {
      return (uri: '', sampleMs: sampleCount ~/ 16);
    }

    final bodyBytes = body.toBytes();
    final nSamples16k = (sampleCount + 16000 * 0.24).toInt();
    final afterCrc = BytesBuilder(copy: false)
      ..add(_u32le(bodyBytes.length + 8))
      ..add(_u32le(0x94119C00))
      ..add(_u32le(0))
      ..add(_u32le(0))
      ..add(_u32le(0))
      ..add(_u32le(3 << 27))
      ..add(_u32le(0))
      ..add(_u32le(0))
      ..add(_u32le(nSamples16k))
      ..add(_u32le((15 << 19) + 0x40000))
      ..add(_u32le(0x40000000))
      ..add(_u32le(bodyBytes.length + 8))
      ..add(bodyBytes);
    final afterCrcBytes = afterCrc.toBytes();
    final crc = _crc32(afterCrcBytes);

    final full = BytesBuilder(copy: false)
      ..add(_u32le(0xCAFE2580))
      ..add(_u32le(crc))
      ..add(afterCrcBytes);

    final uri =
        'data:audio/vnd.shazam.sig;base64,${base64Encode(full.toBytes())}';
    return (uri: uri, sampleMs: sampleCount ~/ 16);
  }

  /// Identifies a song from raw 16 kHz mono s16le PCM audio bytes.
  Future<ShazamRecognitionMatch?> recognizePcm16k(Uint8List pcmBytes) async {
    if (pcmBytes.length < 32000) return null;
    final sig = await Isolate.run(() => buildSignatureFromPcm16k(pcmBytes));
    if (sig.uri.isEmpty) return null;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final u1 = _randomUuidUpper();
    final u2 = _randomUuidUpper();
    final uri = Uri.parse(
      'https://amp.shazam.com/discovery/v5/es/MX/android/-/tag/$u1/$u2'
      '?sync=true&webv3=true&sampling=true&connected='
      '&shazamapiversion=v3&sharehub=true&hubv5minorversion=v5.1'
      '&hidelb=true&video=v3',
    );
    final body = jsonEncode({
      'geolocation': {
        'altitude': 300,
        'latitude': 19.43,
        'longitude': -99.13,
      },
      'signature': {
        'samplems': sig.sampleMs,
        'timestamp': nowMs,
        'uri': sig.uri,
      },
      'timestamp': nowMs,
      'timezone': 'America/Mexico_City',
    });

    final client = _externalClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Dalvik/2.1.0 (Linux; U; Android 13; Pixel 7 Build/TQ3A.230901.001)',
      );
      req.headers.set('Content-Language', 'es-MX');
      req.add(utf8.encode(body));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final text = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return null;
      final track = decoded['track'];
      if (track is! Map<String, dynamic>) return null;
      final title = (track['title'] as String?)?.trim() ?? '';
      final artist = (track['subtitle'] as String?)?.trim() ?? '';
      if (title.isEmpty) return null;
      final images = track['images'];
      final coverUrl = images is Map
          ? (images['coverarthq'] ?? images['coverart'])?.toString()
          : null;
      return ShazamRecognitionMatch(
        title: title,
        artist: artist,
        coverUrl: coverUrl,
        shazamId: track['key']?.toString(),
      );
    } catch (_) {
      return null;
    } finally {
      if (_externalClient == null) {
        client.close(force: true);
      }
    }
  }

  /// In-place iterative radix-2 Cooley-Tukey FFT for N = 2048.
  static void _fft2048(Float64List re, Float64List im) {
    const n = 2048;
    // Bit-reversal permutation
    var j = 0;
    for (var i = 1; i < n; i++) {
      var bit = n >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }

    for (var len = 2; len <= n; len <<= 1) {
      final half = len >> 1;
      final ang = -2.0 * math.pi / len;
      final wLenRe = math.cos(ang);
      final wLenIm = math.sin(ang);
      for (var i = 0; i < n; i += len) {
        var wRe = 1.0;
        var wIm = 0.0;
        for (var k = 0; k < half; k++) {
          final uRe = re[i + k];
          final uIm = im[i + k];
          final vRe = re[i + k + half] * wRe - im[i + k + half] * wIm;
          final vIm = re[i + k + half] * wIm + im[i + k + half] * wRe;
          re[i + k] = uRe + vRe;
          im[i + k] = uIm + vIm;
          re[i + k + half] = uRe - vRe;
          im[i + k + half] = uIm - vIm;
          final nextRe = wRe * wLenRe - wIm * wLenIm;
          wIm = wRe * wLenIm + wIm * wLenRe;
          wRe = nextRe;
        }
      }
    }
  }

  static Uint8List _u32le(int v) {
    final b = ByteData(4)..setUint32(0, v & 0xFFFFFFFF, Endian.little);
    return b.buffer.asUint8List();
  }

  static Uint8List _u16le(int v) {
    final b = ByteData(2)..setUint16(0, v & 0xFFFF, Endian.little);
    return b.buffer.asUint8List();
  }

  static final Uint32List _crcTable = _buildCrcTable();

  static Uint32List _buildCrcTable() {
    final t = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      t[i] = c;
    }
    return t;
  }

  static int _crc32(Uint8List data) {
    var c = 0xFFFFFFFF;
    for (var i = 0; i < data.length; i++) {
      c = _crcTable[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static String _randomUuidUpper() {
    final rng = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}

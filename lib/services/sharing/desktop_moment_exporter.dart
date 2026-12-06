import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Result of a desktop (Linux/Windows/macOS) Moment export.
/// Produces a real 1080x1920 H.264 + AAC MP4 via system `ffmpeg` when
/// available, or falls back cleanly to a 1080x1920 HD PNG story card.
class DesktopMomentExportResult {
  const DesktopMomentExportResult({
    required this.outputPath,
    required this.isVideoMp4,
    required this.sizeBytes,
  });

  final String outputPath;
  final bool isVideoMp4;
  final int sizeBytes;
}

/// Real desktop Moment exporter delivering Linux/Windows parity with Android.
class DesktopMomentExporter {
  const DesktopMomentExporter({
    this.ffmpegBinaryOverride,
    this.outputDirectoryFactory,
  });

  final String? ffmpegBinaryOverride;
  final Future<Directory> Function()? outputDirectoryFactory;

  /// Resolves a usable `ffmpeg` executable on Linux/Windows/macOS, or `null`.
  Future<String?> resolveFfmpegBinary() async {
    if (ffmpegBinaryOverride != null && ffmpegBinaryOverride!.isNotEmpty) {
      return ffmpegBinaryOverride;
    }
    final home = Platform.environment['HOME'] ?? '';
    final candidates = <String>[
      if (Platform.isWindows) 'ffmpeg.exe' else 'ffmpeg',
      if (home.isNotEmpty) p.join(home, '.local', 'bin', 'ffmpeg'),
      '/usr/bin/ffmpeg',
      '/usr/local/bin/ffmpeg',
      '/opt/homebrew/bin/ffmpeg',
    ];
    for (final candidate in candidates) {
      try {
        final probe = await Process.run(
          candidate,
          const ['-version'],
          runInShell: Platform.isWindows,
        ).timeout(const Duration(seconds: 3));
        if (probe.exitCode == 0) {
          return candidate;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Exports a 1080x1920 Moment clip on desktop:
  /// - If [audioUri] is valid and `ffmpeg` is available, muxes a faststart
  ///   1080x1920 H.264 + AAC MP4 (`InutixMusic_<title>.mp4`).
  /// - Otherwise saves the crisp 1080x1920 PNG story card (`InutixMusic_<title>.png`).
  Future<DesktopMomentExportResult> export({
    required Uint8List cardPngBytes,
    required String title,
    String? audioUri,
    Map<String, String> audioHeaders = const <String, String>{},
    Duration start = Duration.zero,
    Duration duration = const Duration(seconds: 15),
  }) async {
    if (cardPngBytes.isEmpty) {
      throw StateError('Captured Moment card image is empty.');
    }
    final outDir = await _resolveOutputDirectory();
    await outDir.create(recursive: true);

    final safeTitle = sanitizeFileStem(title);
    final stamp = DateTime.now().millisecondsSinceEpoch % 100000;
    final trimmedAudio = audioUri?.trim() ?? '';
    final ffmpeg = trimmedAudio.isNotEmpty
        ? await resolveFfmpegBinary()
        : null;

    if (ffmpeg != null && trimmedAudio.isNotEmpty) {
      final tempDir = await Directory.systemTemp.createTemp(
        'inutix_desktop_moment_',
      );
      try {
        final pngFile = File(p.join(tempDir.path, 'card.png'));
        await pngFile.writeAsBytes(cardPngBytes, flush: true);

        final mp4Path = p.join(
          outDir.path,
          'InutixMusic_${safeTitle}_$stamp.mp4',
        );
        final startSec = (start.inMilliseconds / 1000.0).clamp(0.0, 86400.0);
        final durSec = (duration.inMilliseconds / 1000.0).clamp(3.0, 30.0);

        final args = <String>[
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-loop',
          '1',
          '-framerate',
          '30',
          '-t',
          durSec.toStringAsFixed(2),
          '-i',
          pngFile.path,
        ];

        final isRemoteAudio =
            trimmedAudio.startsWith('http://') ||
            trimmedAudio.startsWith('https://');
        if (isRemoteAudio && audioHeaders.isNotEmpty) {
          final headerLines = audioHeaders.entries
              .where((e) => e.key.trim().isNotEmpty && e.value.trim().isNotEmpty)
              .map((e) => '${e.key.trim()}: ${e.value.trim()}')
              .join('\r\n');
          if (headerLines.isNotEmpty) {
            args.addAll(['-headers', '$headerLines\r\n']);
          }
        }

        args.addAll([
          '-ss',
          startSec.toStringAsFixed(2),
          '-t',
          durSec.toStringAsFixed(2),
          '-i',
          trimmedAudio,
          '-map',
          '0:v:0',
          '-map',
          '1:a:0',
          '-vf',
          'scale=1080:1920:force_original_aspect_ratio=decrease,pad=1080:1920:(ow-iw)/2:(oh-ih)/2:color=0x0A0C10,format=yuv420p',
          '-c:v',
          'libx264',
          '-preset',
          'veryfast',
          '-crf',
          '20',
          '-pix_fmt',
          'yuv420p',
          '-c:a',
          'aac',
          '-b:a',
          '192k',
          '-shortest',
          '-movflags',
          '+faststart',
          mp4Path,
        ]);

        final result = await Process.run(
          ffmpeg,
          args,
          runInShell: Platform.isWindows,
        ).timeout(const Duration(seconds: 90));

        final outFile = File(mp4Path);
        if (result.exitCode == 0 &&
            await outFile.exists() &&
            await outFile.length() > 2048) {
          return DesktopMomentExportResult(
            outputPath: outFile.path,
            isVideoMp4: true,
            sizeBytes: await outFile.length(),
          );
        }
      } catch (_) {
        // Fall through to guaranteed 1080x1920 PNG card export.
      } finally {
        try {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {}
      }
    }

    final pngPath = p.join(
      outDir.path,
      'InutixMusic_${safeTitle}_$stamp.png',
    );
    final pngFile = File(pngPath);
    await pngFile.writeAsBytes(cardPngBytes, flush: true);
    return DesktopMomentExportResult(
      outputPath: pngFile.path,
      isVideoMp4: false,
      sizeBytes: await pngFile.length(),
    );
  }

  Future<Directory> _resolveOutputDirectory() async {
    if (outputDirectoryFactory != null) {
      return outputDirectoryFactory!();
    }
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) {
        return Directory(p.join(downloads.path, 'Inutix Music'));
      }
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'Inutix Music'));
  }

  static String sanitizeFileStem(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[^\w\s-]+', unicode: true), '')
        .replaceAll(RegExp(r'\s+'), '_');
    if (cleaned.isEmpty) return 'Momento';
    return cleaned.length > 48 ? cleaned.substring(0, 48) : cleaned;
  }
}

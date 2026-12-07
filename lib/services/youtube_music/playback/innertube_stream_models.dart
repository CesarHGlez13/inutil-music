enum InnerTubePlayability {
  playable,
  loginRequired,
  ageRestricted,
  regionRestricted,
  privateVideo,
  membersOnly,
  liveStreamOffline,
  drmProtected,
  unavailable,
  unplayable,
  error,
  unknown,
}

final class InnerTubePlayabilityStatus {
  const InnerTubePlayabilityStatus({
    required this.value,
    required this.rawStatus,
    this.reason,
    this.subreason,
  });

  final InnerTubePlayability value;
  final String rawStatus;
  final String? reason;
  final String? subreason;

  bool get isPlayable => value == InnerTubePlayability.playable;

  bool get maySucceedWithAnotherClient {
    return switch (value) {
      InnerTubePlayability.playable => false,
      InnerTubePlayability.privateVideo => false,
      InnerTubePlayability.membersOnly => false,
      InnerTubePlayability.drmProtected => false,
      InnerTubePlayability.loginRequired => true,
      InnerTubePlayability.ageRestricted => true,
      InnerTubePlayability.regionRestricted => true,
      InnerTubePlayability.liveStreamOffline => true,
      InnerTubePlayability.unavailable => true,
      InnerTubePlayability.unplayable => true,
      InnerTubePlayability.error => true,
      InnerTubePlayability.unknown => true,
    };
  }
}

enum InnerTubeFormatSource { formats, adaptiveFormats }

final class InnerTubeAudioTrack {
  const InnerTubeAudioTrack({this.id, this.displayName, this.isDefault});

  final String? id;
  final String? displayName;
  final bool? isDefault;
}

/// The URL and signature metadata from signatureCipher or cipher.
final class InnerTubeStreamCipher {
  const InnerTubeStreamCipher({
    required this.uri,
    this.encryptedSignature,
    this.signature,
    this.signatureParameter = 'signature',
  });

  final Uri? uri;

  /// The encrypted s parameter that still needs player-JavaScript deciphering.
  final String? encryptedSignature;

  /// An already usable sig/signature value, when supplied by the response.
  final String? signature;
  final String signatureParameter;

  bool get requiresSignatureDecipher {
    return encryptedSignature != null && encryptedSignature!.isNotEmpty;
  }

  Uri? get resolvedUri {
    final baseUri = uri;
    if (baseUri == null || requiresSignatureDecipher) {
      return null;
    }
    final plainSignature = signature;
    if (plainSignature == null || plainSignature.isEmpty) {
      return baseUri;
    }
    return baseUri.replace(
      queryParameters: <String, dynamic>{
        ...baseUri.queryParametersAll,
        signatureParameter: plainSignature,
      },
    );
  }
}

/// A format carrying audio, from either formats or adaptiveFormats.
final class InnerTubeAudioFormat {
  InnerTubeAudioFormat({
    required this.source,
    required this.itag,
    required this.mimeType,
    required this.container,
    required List<String> codecs,
    this.uri,
    this.cipher,
    this.bitrate,
    this.averageBitrate,
    this.contentLength,
    this.approxDuration,
    this.audioSampleRate,
    this.audioChannels,
    this.audioQuality,
    this.qualityLabel,
    this.videoWidth,
    this.videoHeight,
    this.audioTrack,
    this.isDrc = false,
    this.isDrm = false,
  }) : codecs = List<String>.unmodifiable(codecs);

  final InnerTubeFormatSource source;
  final int itag;
  final Uri? uri;
  final InnerTubeStreamCipher? cipher;
  final String mimeType;
  final String container;
  final List<String> codecs;
  final int? bitrate;
  final int? averageBitrate;
  final int? contentLength;
  final Duration? approxDuration;
  final int? audioSampleRate;
  final int? audioChannels;
  final String? audioQuality;
  final String? qualityLabel;
  final int? videoWidth;
  final int? videoHeight;
  final InnerTubeAudioTrack? audioTrack;
  final bool isDrc;
  final bool isDrm;

  String get mime => mimeType;

  Uri? get sourceUri => uri ?? cipher?.uri;

  Uri? get resolvedUri => uri ?? cipher?.resolvedUri;

  bool get hasResolvedUri => resolvedUri != null;

  bool get requiresSignatureDecipher {
    return cipher?.requiresSignatureDecipher ?? false;
  }

  bool get isDefaultAudio => audioTrack?.isDefault ?? true;

  bool get hasDrm => isDrm;

  bool get isAudioOnly => mimeType.toLowerCase().startsWith('audio/');

  bool get isVideoFormat => mimeType.toLowerCase().startsWith('video/');

  bool get isH264Mp4Video =>
      isVideoFormat &&
      container.toLowerCase() == 'mp4' &&
      codecs.any((c) => c.toLowerCase().startsWith('avc1'));

  int get videoLongestSide {
    final w = videoWidth ?? 0;
    final h = videoHeight ?? 0;
    return w > h ? w : h;
  }

  bool get hasAudio => isAudioOnly || audioCodec != null;

  String? get audioCodec {
    if (codecs.isEmpty) {
      return null;
    }
    if (isAudioOnly && codecs.length == 1) {
      return codecs.first;
    }
    for (final codec in codecs.reversed) {
      if (_isKnownAudioCodec(codec)) {
        return codec;
      }
    }
    return isAudioOnly ? codecs.last : null;
  }

  bool get isMp4Aac {
    final codec = audioCodec?.toLowerCase();
    return container == 'mp4' &&
        codec != null &&
        (codec.startsWith('mp4a') || codec.startsWith('aac'));
  }

  int get effectiveBitrate => averageBitrate ?? bitrate ?? 0;
}

/// Whether AVFoundation can consume this direct YouTube representation.
///
/// iOS playback is backed by AVPlayer through just_audio. Keep the accepted
/// set deliberately narrow: MP4/M4A carrying AAC works for both audio-only and
/// muxed fallback representations, while WebM/Opus is not a portable
/// AVFoundation input format. The application enables this predicate only on
/// iOS; Android and desktop keep their existing broader decoder support.
bool isAvFoundationCompatibleInnerTubeAudio(InnerTubeAudioFormat format) {
  final container = format.container.trim().toLowerCase();
  final codec = format.audioCodec?.trim().toLowerCase();
  final declaresAac =
      codec?.startsWith('mp4a') == true || codec?.startsWith('aac') == true;
  if (container == 'aac') {
    return declaresAac ||
        (codec == null &&
            format.mimeType.trim().toLowerCase().startsWith('audio/aac'));
  }
  if (!declaresAac) {
    return false;
  }
  return container == 'mp4' || container == 'm4a';
}

final class InnerTubeParsedPlayerResponse {
  InnerTubeParsedPlayerResponse({
    required this.clientId,
    required this.playability,
    required List<InnerTubeAudioFormat> formats,
    required List<InnerTubeAudioFormat> adaptiveFormats,
    List<InnerTubeAudioFormat> videoFormats = const <InnerTubeAudioFormat>[],
    this.videoId,
    this.title,
    this.author,
    this.duration,
    this.expiresIn,
    this.hlsManifestUri,
    this.dashManifestUri,
    this.loudnessDb,
    this.hasDrm = false,
    this.isLive = false,
  }) : formats = List<InnerTubeAudioFormat>.unmodifiable(formats),
       adaptiveFormats = List<InnerTubeAudioFormat>.unmodifiable(
         adaptiveFormats,
       ),
       audioFormats = List<InnerTubeAudioFormat>.unmodifiable(
         <InnerTubeAudioFormat>[...formats, ...adaptiveFormats],
       ),
       videoFormats = List<InnerTubeAudioFormat>.unmodifiable(videoFormats);

  final String clientId;
  final InnerTubePlayabilityStatus playability;
  final String? videoId;
  final String? title;
  final String? author;
  final Duration? duration;
  final Duration? expiresIn;
  final List<InnerTubeAudioFormat> formats;
  final List<InnerTubeAudioFormat> adaptiveFormats;
  final List<InnerTubeAudioFormat> audioFormats;
  final List<InnerTubeAudioFormat> videoFormats;
  final Uri? hlsManifestUri;
  final Uri? dashManifestUri;
  /// Loudness relative to -14 LUFS reported by InnerTube
  /// (`playerConfig.audioConfig.loudnessDb`), used for Spotify/YTM-style
  /// per-track volume normalization.
  final double? loudnessDb;
  final bool hasDrm;
  final bool isLive;

  bool get isPlayable => playability.isPlayable;

  InnerTubeAudioFormat? selectPreferredAudio({
    bool allowDrm = false,
    bool requireResolvedUri = false,
    bool preferAudioOnly = true,
    int? maxPreferredBitrate,
  }) {
    return selectPreferredInnerTubeAudio(
      audioFormats,
      allowDrm: allowDrm,
      requireResolvedUri: requireResolvedUri,
      preferAudioOnly: preferAudioOnly,
      maxPreferredBitrate: maxPreferredBitrate,
    );
  }
}

/// Selects an audio stream deterministically.
///
/// Explicit default-language tracks win first, then unknown-language tracks,
/// non-DRC variants and audio-only formats. Within that compatible group the
/// highest effective bitrate wins (capped by [maxPreferredBitrate] when the
/// connection is slow so playback stays smooth without stalling); MP4/AAC is
/// only a tie-breaker.
InnerTubeAudioFormat? selectPreferredInnerTubeAudio(
  Iterable<InnerTubeAudioFormat> formats, {
  bool allowDrm = false,
  bool requireResolvedUri = false,
  bool preferAudioOnly = true,
  int? maxPreferredBitrate,
}) {
  var candidates = formats
      .where(
        (format) =>
            format.hasAudio &&
            (requireResolvedUri
                ? format.hasResolvedUri
                : format.sourceUri != null),
      )
      .toList(growable: false);

  if (!allowDrm) {
    candidates = candidates
        .where((format) => !format.isDrm)
        .toList(growable: false);
  }
  if (candidates.isEmpty) {
    return null;
  }

  candidates = _preferWhere(
    candidates,
    (format) => format.audioTrack?.isDefault == true,
  );
  if (!candidates.any((format) => format.audioTrack?.isDefault == true)) {
    candidates = _preferWhere(
      candidates,
      (format) => format.audioTrack?.isDefault != false,
    );
  }
  candidates = _preferWhere(candidates, (format) => !format.isDrc);
  if (preferAudioOnly) {
    candidates = _preferWhere(candidates, (format) => format.isAudioOnly);
  }

  if (maxPreferredBitrate != null && maxPreferredBitrate > 0) {
    final withinBudget = candidates
        .where(
          (format) =>
              format.effectiveBitrate > 0 &&
              format.effectiveBitrate <= maxPreferredBitrate,
        )
        .toList(growable: false);
    if (withinBudget.isNotEmpty) {
      withinBudget.sort(_comparePreferredFormats);
      return withinBudget.first;
    }
    // Every available stream exceeds the budget: pick the lightest one so slow
    // networks download the smallest payload possible.
    final lightest = candidates.toList(growable: false)
      ..sort((left, right) {
        final leftBps = left.effectiveBitrate;
        final rightBps = right.effectiveBitrate;
        if (leftBps > 0 && rightBps > 0) {
          final cmp = leftBps.compareTo(rightBps);
          if (cmp != 0) return cmp;
        }
        return _comparePreferredFormats(left, right);
      });
    return lightest.first;
  }

  candidates.sort(_comparePreferredFormats);
  return candidates.first;
}

/// Orders playable H.264 MP4 video formats for muted Canvas playback.
///
/// Prefers adaptive video-only H.264 MP4 streams (zero audio overhead,
/// available on ~99.9% of YouTube music videos even when progressive `itag 18`
/// is missing) around [targetHeight] (720p on Wi-Fi, 480p on slow networks),
/// capping resolution at 1080p so mobile MediaCodec decoders stay fluid.
List<InnerTubeAudioFormat> orderPreferredInnerTubeVideos(
  Iterable<InnerTubeAudioFormat> formats, {
  int targetHeight = 720,
  int maxLongestSide = 1920,
}) {
  final candidates = formats
      .where(
        (format) =>
            format.sourceUri != null &&
            !format.hasDrm &&
            format.isVideoFormat &&
            (format.videoLongestSide == 0 ||
                format.videoLongestSide <= maxLongestSide),
      )
      .toList(growable: true);
  if (candidates.isEmpty) return const <InnerTubeAudioFormat>[];

  int inferredHeight(InnerTubeAudioFormat format) {
    if (format.videoHeight != null && format.videoHeight! > 0) {
      return format.videoHeight!;
    }
    final label = format.qualityLabel ?? '';
    final match = RegExp(r'(\d{3,4})p').firstMatch(label);
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 360;
    }
    return switch (format.itag) {
      137 || 299 => 1080,
      136 || 22 || 298 => 720,
      135 => 480,
      134 || 18 => 360,
      _ => 360,
    };
  }

  candidates.sort((a, b) {
    // Prefer H.264 MP4 (hardware-decoded on every Android/iOS GPU).
    final h264Cmp = (b.isH264Mp4Video ? 1 : 0).compareTo(
      a.isH264Mp4Video ? 1 : 0,
    );
    if (h264Cmp != 0) return h264Cmp;

    final aHeight = inferredHeight(a);
    final bHeight = inferredHeight(b);
    final distCmp = (aHeight - targetHeight).abs().compareTo(
      (bHeight - targetHeight).abs(),
    );
    if (distCmp != 0) return distCmp;

    // On equal distance from targetHeight, prefer the sharper stream.
    final heightCmp = bHeight.compareTo(aHeight);
    if (heightCmp != 0) return heightCmp;

    // Prefer clean video-only adaptive MP4 (lighter than muxed audio+video).
    final videoOnlyCmp = (!b.hasAudio ? 1 : 0).compareTo(!a.hasAudio ? 1 : 0);
    if (videoOnlyCmp != 0) return videoOnlyCmp;

    return b.effectiveBitrate.compareTo(a.effectiveBitrate);
  });
  return List<InnerTubeAudioFormat>.unmodifiable(candidates);
}

List<InnerTubeAudioFormat> _preferWhere(
  List<InnerTubeAudioFormat> formats,
  bool Function(InnerTubeAudioFormat format) predicate,
) {
  final preferred = formats.where(predicate).toList(growable: false);
  return preferred.isEmpty ? formats : preferred;
}

int _comparePreferredFormats(
  InnerTubeAudioFormat left,
  InnerTubeAudioFormat right,
) {
  var comparison = right.effectiveBitrate.compareTo(left.effectiveBitrate);
  if (comparison != 0) {
    return comparison;
  }
  comparison = (right.isMp4Aac ? 1 : 0).compareTo(left.isMp4Aac ? 1 : 0);
  if (comparison != 0) {
    return comparison;
  }
  comparison = (right.audioSampleRate ?? 0).compareTo(
    left.audioSampleRate ?? 0,
  );
  if (comparison != 0) {
    return comparison;
  }
  comparison = (right.audioChannels ?? 0).compareTo(left.audioChannels ?? 0);
  if (comparison != 0) {
    return comparison;
  }
  comparison = (right.contentLength ?? 0).compareTo(left.contentLength ?? 0);
  if (comparison != 0) {
    return comparison;
  }
  comparison = (right.hasResolvedUri ? 1 : 0).compareTo(
    left.hasResolvedUri ? 1 : 0,
  );
  if (comparison != 0) {
    return comparison;
  }
  return right.itag.compareTo(left.itag);
}

bool _isKnownAudioCodec(String value) {
  final codec = value.trim().toLowerCase();
  return codec.startsWith('mp4a') ||
      codec.startsWith('aac') ||
      codec.startsWith('opus') ||
      codec.startsWith('vorbis') ||
      codec.startsWith('ac-3') ||
      codec.startsWith('ec-3') ||
      codec.startsWith('dts') ||
      codec.startsWith('flac');
}

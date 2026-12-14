part of 'moment_share_sheet.dart';

class _StudioDockButton extends StatelessWidget {
  const _StudioDockButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final String? badge;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.24)
          : Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.78)
                  : Colors.white.withValues(alpha: 0.12),
              width: selected ? 1.2 : 0.8,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: selected ? Colors.white : Colors.white.withValues(alpha: 0.88),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.26),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.84),
                  fontSize: 11.2,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigOptionCard extends StatelessWidget {
  const _BigOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.loading = false,
    this.disabled = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool loading;
  final bool disabled;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Material(
        color: selected
            ? accent.withValues(alpha: 0.22)
            : Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (disabled || loading) ? null : onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: 0.82)
                    : Colors.white.withValues(alpha: 0.12),
                width: selected ? 1.4 : 0.9,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: selected
                        ? accent.withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(icon, size: 18, color: Colors.white),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: selected
                        ? accent
                        : Colors.white.withValues(alpha: 0.65),
                    fontSize: 10.2,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FullSizePhotoSlider extends StatelessWidget {
  const _FullSizePhotoSlider({
    required this.sliderKey,
    required this.icon,
    required this.label,
    required this.value,
    required this.accentColor,
    required this.enabled,
    required this.onChanged,
  });

  final Key sliderKey;
  final IconData icon;
  final String label;
  final double value;
  final Color accentColor;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final pct = (value * 100).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: Colors.white70),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              '$pct%',
              style: TextStyle(
                color: accentColor,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4.5,
            activeTrackColor: accentColor,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
            thumbColor: Colors.white,
            overlayColor: accentColor.withValues(alpha: 0.22),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
          ),
          child: Slider(
            key: sliderKey,
            value: value.clamp(0.0, 1.0),
            onChanged: enabled ? onChanged : null,
          ),
        ),
      ],
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? Colors.black : Colors.white70,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: selected ? Colors.black : Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MomentLivePreviewCard extends StatelessWidget {
  const _MomentLivePreviewCard({
    required this.mode,
    required this.visualStyle,
    required this.title,
    required this.artist,
    required this.album,
    required this.artworkSource,
    required this.artworkFallbackSource,
    required this.videoUri,
    required this.videoStartOffset,
    required this.accentColor,
    required this.lyrics,
    required this.lyricsOffset,
    required this.songTime,
    required this.trackDuration,
    required this.isPlayingVideo,
    required this.strings,
    this.customPhotoPath,
    this.customPhotoAspect = 9 / 16,
    this.photoPreset = MomentPhotoPreset.gymMoody,
    this.photoFilterIntensity = 0.85,
    this.photoDimAmount = 0.36,
    this.photoScale = 1.0,
    this.photoOffsetX = 0.0,
    this.photoOffsetY = 0.0,
    this.pickingPhoto = false,
    this.onPickCamera,
    this.onPickGallery,
  });

  final MomentClipMode mode;
  final MomentVisualStyle visualStyle;
  final String title;
  final String artist;
  final String? album;
  final String? artworkSource;
  final String? artworkFallbackSource;
  final Uri? videoUri;
  final Duration videoStartOffset;
  final Color accentColor;
  final List<LyricLine> lyrics;
  final Duration lyricsOffset;
  final Duration songTime;
  final Duration trackDuration;
  final bool isPlayingVideo;
  final AppStrings strings;
  final String? customPhotoPath;
  final double customPhotoAspect;
  final MomentPhotoPreset photoPreset;
  final double photoFilterIntensity;
  final double photoDimAmount;
  final double photoScale;
  final double photoOffsetX;
  final double photoOffsetY;
  final bool pickingPhoto;
  final VoidCallback? onPickCamera;
  final VoidCallback? onPickGallery;

  bool get _hasCustomPhoto =>
      visualStyle == MomentVisualStyle.customPhoto &&
      customPhotoPath != null &&
      customPhotoPath!.trim().isNotEmpty;

  int _activeLyricIndex() {
    if (lyrics.isEmpty) return -1;
    final clock = songTime + lyricsOffset;
    var active = 0;
    for (var i = 0; i < lyrics.length; i++) {
      if (lyrics[i].timestamp <= clock) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  @override
  Widget build(BuildContext context) {
    final activeIdx = _activeLyricIndex();
    final progress = trackDuration > Duration.zero
        ? (songTime.inMilliseconds / trackDuration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final isPhotoMode = visualStyle == MomentVisualStyle.customPhoto;
    final intensity = photoFilterIntensity.clamp(0.0, 1.0);
    final photoDim = (mode == MomentClipMode.lyrics
            ? (0.16 + photoDimAmount * 0.56)
            : (photoDimAmount * 0.48))
        .clamp(0.0, 0.80);

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Blurred artwork backdrop (always underneath).
        ColoredBox(
          color: const Color(0xFF0A0C10),
          child: artworkSource != null
              ? ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: SourceImage(
                    source: artworkSource,
                    fallbackSource: artworkFallbackSource,
                    fit: BoxFit.cover,
                    cacheWidth: 160,
                    fallback: const ColoredBox(color: Color(0xFF0A0C10)),
                  ),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        accentColor.withValues(alpha: 0.45),
                        const Color(0xFF0A0C10),
                      ],
                    ),
                  ),
                ),
        ),

        // 2. Active player visual layer matching the user's current selection:
        //    - Tu foto: user photo with interactive pan/zoom framing + 5x4
        //      Gym/Editorial color grading + vignette + dim (1:1 with native MP4).
        //    - Canvas: untouched full-bleed Canvas / video preview.
        //    - Animación: official Apple animated cover video when available,
        //      or crisp HD cover over the ambient backdrop.
        //    - Portada: crisp static HD cover framed over the ambient backdrop
        //      with zero video and zero motion.
        if (_hasCustomPhoto)
          LayoutBuilder(
            key: const ValueKey('moment-custom-photo'),
            builder: (context, constraints) {
              final vpW = constraints.maxWidth;
              final vpH = constraints.maxHeight;
              final vpAspect = vpH > 0 ? vpW / vpH : (9 / 16);
              final safeAspect = customPhotoAspect > 0
                  ? customPhotoAspect
                  : (9 / 16);
              final coverWFrac = math.max(1.0, safeAspect / vpAspect);
              final coverHFrac = math.max(1.0, vpAspect / safeAspect);
              final scale = photoScale.clamp(1.0, 2.8);
              final drawW = vpW * coverWFrac * scale;
              final drawH = vpH * coverHFrac * scale;
              final maxShiftX = math.max(0.0, (drawW - vpW) * 0.5);
              final maxShiftY = math.max(0.0, (drawH - vpH) * 0.5);
              final shiftX = (photoOffsetX * vpW).clamp(-maxShiftX, maxShiftX);
              final shiftY = (photoOffsetY * vpH).clamp(-maxShiftY, maxShiftY);
              final left = (vpW - drawW) * 0.5 + shiftX;
              final top = (vpH - drawH) * 0.5 + shiftY;
              final matrix = photoPreset.colorMatrix(
                intensity,
                accentColorArgb: accentColor.toARGB32(),
              );
              final auraAlpha = (photoPreset.accentAuraStrength * intensity)
                  .clamp(0.0, 0.55);
              final vignetteAlpha =
                  (photoPreset.vignetteStrength * (0.35 + 0.65 * intensity))
                      .clamp(0.0, 0.82);

              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: left,
                    top: top,
                    width: drawW,
                    height: drawH,
                    child: ColorFiltered(
                      colorFilter: ColorFilter.matrix(matrix),
                      child: Image.file(
                        File(customPhotoPath!),
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) => const ColoredBox(
                          color: Color(0xFF10131A),
                        ),
                      ),
                    ),
                  ),
                  if (auraAlpha > 0.01)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.0, -0.44),
                          radius: 0.95,
                          colors: [
                            accentColor.withValues(alpha: auraAlpha),
                            accentColor.withValues(alpha: auraAlpha * 0.35),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.48, 1.0],
                        ),
                      ),
                    ),
                  if (vignetteAlpha > 0.01)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.0, -0.12),
                          radius: 1.05,
                          colors: [
                            Colors.transparent,
                            const Color(
                              0xFF04060A,
                            ).withValues(alpha: vignetteAlpha * 0.38),
                            const Color(
                              0xFF04060A,
                            ).withValues(alpha: vignetteAlpha),
                          ],
                          stops: const [0.32, 0.72, 1.0],
                        ),
                      ),
                    ),
                  ColoredBox(
                    color: Colors.black.withValues(alpha: photoDim),
                  ),
                ],
              );
            },
          ),
        // Crisp framed HD cover in Player mode whenever we are not in Tu foto:
        // - Renders immediately as the primary visual when no video exists or
        //   Portada is selected.
        // - Also sits underneath SpotifyCanvasVideo while the video buffers
        //   its first frame (or if decode fails), eliminating any blurry void!
        if (!isPhotoMode &&
            mode == MomentClipMode.player &&
            artworkSource != null)
          LayoutBuilder(
            key: ValueKey('moment-player-cover-${visualStyle.wireValue}'),
            builder: (context, constraints) {
              final vpW = constraints.maxWidth;
              final vpH = constraints.maxHeight;
              final framing = computePortraitVisualFraming(
                viewportWidth: vpW,
                viewportHeight: vpH,
                topInset: 0,
                videoAspect: 1.0,
              );
              final coverHeight = framing.height;
              final topOffset = framing.topOffset;
              final coverImage = SourceImage(
                source: artworkSource,
                fallbackSource: artworkFallbackSource,
                fit: BoxFit.cover,
                cacheWidth: 960,
                fallback: const SizedBox.shrink(),
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: topOffset,
                    left: 0,
                    right: 0,
                    height: coverHeight,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.07, 0.83, 1.0],
                      ).createShader(bounds),
                      child: ClipRect(
                        child: KeyedSubtree(
                          key: const ValueKey('moment-static-cover'),
                          child: coverImage,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),

        // Official Canvas / Apple Animated video smoothly crossfades over the
        // crisp HD cover once its first frame decodes.
        if (!isPhotoMode &&
            videoUri != null &&
            visualStyle != MomentVisualStyle.hdCover)
          SpotifyCanvasVideo(
            key: ValueKey('moment-video-$videoUri'),
            url: videoUri!,
            isPlaying: isPlayingVideo,
            startOffset: videoStartOffset,
            durationHint: trackDuration,
            portraitFitWidth: visualStyle == MomentVisualStyle.animatedCover,
            revealDuration: const Duration(milliseconds: 300),
          ),

        // 3. Atmospheric readability scrim.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: mode == MomentClipMode.lyrics
                  ? [
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.44 : 0.56,
                      ),
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.14 : 0.42,
                      ),
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.56 : 0.62,
                      ),
                    ]
                  : [
                      Colors.black.withValues(alpha: 0.36),
                      Colors.black.withValues(
                        alpha: _hasCustomPhoto ? 0.04 : 0.12,
                      ),
                      Colors.black.withValues(alpha: 0.82),
                    ],
            ),
          ),
        ),

        // 4. Mode-specific foreground preview.
        if (mode == MomentClipMode.lyrics)
          _buildLyricsPreview(activeIdx, progress)
        else
          _buildPlayerPreview(activeIdx, progress),

        // 4b. Empty-photo interactive chooser overlay when "Tu foto" is active
        //     but no image has been picked yet.
        if (isPhotoMode && !_hasCustomPhoto)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0C0E14).withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 22,
                      color: accentColor,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      strings.shareMomentPhotoPrompt,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (pickingPhoto)
                      const Padding(
                        padding: EdgeInsets.all(6),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      )
                    else
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _PhotoSourceButton(
                            key: const ValueKey('moment-photo-camera'),
                            icon: Icons.camera_alt_rounded,
                            label: strings.shareMomentTakePhoto,
                            primary: true,
                            onTap: onPickCamera,
                          ),
                          _PhotoSourceButton(
                            key: const ValueKey('moment-photo-gallery'),
                            icon: Icons.photo_library_rounded,
                            label: strings.shareMomentChooseGallery,
                            primary: false,
                            onTap: onPickGallery,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),

        // 5. Subtle translucent Inutix Music watermark pill at bottom-center.
        Positioned(
          left: 8,
          right: 8,
          bottom: 10,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF0C0E14).withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      opacity: 0.62,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.asset(
                          'assets/icons/inutil_icon.png',
                          width: 14,
                          height: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Inutix Music',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLyricsPreview(int activeIdx, double progress) {
    final visibleLines = <({int idx, String text, bool active, bool past})>[];
    if (lyrics.isNotEmpty && activeIdx >= 0) {
      final start = math.max(0, activeIdx - 1);
      final end = math.min(lyrics.length - 1, activeIdx + 3);
      for (var i = start; i <= end; i++) {
        visibleLines.add((
          idx: i,
          text: lyrics[i].text,
          active: i == activeIdx,
          past: i < activeIdx,
        ));
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final s = (constraints.maxWidth / 340.0).clamp(0.58, 1.45);
        return Padding(
          padding: EdgeInsets.fromLTRB(20 * s, 20 * s, 20 * s, 52 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9 * s),
                    child: SizedBox(
                      width: 40 * s,
                      height: 40 * s,
                      child: SourceImage(
                        source: artworkSource,
                        fallbackSource: artworkFallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        fallback: const ColoredBox(color: Colors.white12),
                      ),
                    ),
                  ),
                  SizedBox(width: 11 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15.5 * s,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        SizedBox(height: 1.5 * s),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.80),
                            fontSize: 12.2 * s,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12 * s),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 3 * s,
                  backgroundColor: Colors.white.withValues(alpha: 0.24),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              const Spacer(),
              if (visibleLines.isNotEmpty)
                ...visibleLines.map(
                  (line) => Padding(
                    key: ValueKey('preview-lyric-${line.idx}'),
                    padding: EdgeInsets.only(bottom: 13 * s),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      style: TextStyle(
                        color: line.active
                            ? Colors.white
                            : Colors.white.withValues(
                                alpha: line.past ? 0.32 : 0.48,
                              ),
                        fontSize: (line.active ? 25.0 : 19.5) * s,
                        fontWeight: line.active
                            ? FontWeight.w900
                            : FontWeight.w700,
                        height: 1.16,
                        letterSpacing: -0.35 * s,
                        shadows: line.active
                            ? [
                                Shadow(
                                  color: accentColor.withValues(alpha: 0.72),
                                  blurRadius: 16 * s,
                                ),
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  blurRadius: 10 * s,
                                ),
                              ]
                            : [
                                Shadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 6 * s,
                                ),
                              ],
                      ),
                      child: Text(
                        line.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                )
              else if (!_hasCustomPhoto)
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18 * s),
                    child: SizedBox(
                      width: 150 * s,
                      height: 150 * s,
                      child: SourceImage(
                        source: artworkSource,
                        fallbackSource: artworkFallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 420,
                        fallback: const ColoredBox(color: Colors.white12),
                      ),
                    ),
                  ),
                ),
              const Spacer(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPlayerPreview(int activeIdx, double progress) {
    final activeText = (activeIdx >= 0 && activeIdx < lyrics.length)
        ? lyrics[activeIdx].text
        : '';
    return LayoutBuilder(
      builder: (context, constraints) {
        final s = (constraints.maxWidth / 340.0).clamp(0.58, 1.45);
        return Padding(
          padding: EdgeInsets.fromLTRB(20 * s, 20 * s, 20 * s, 54 * s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Column(
                  children: [
                    Text(
                      album?.trim().isNotEmpty == true
                          ? album!.toUpperCase()
                          : 'REPRODUCIENDO',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.74),
                        fontSize: 10.8 * s,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8 * s,
                      ),
                    ),
                    SizedBox(height: 2 * s),
                    Text(
                      artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13.8 * s,
                        fontWeight: FontWeight.w800,
                        shadows: const [
                          Shadow(color: Colors.black54, blurRadius: 8),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (activeText.isNotEmpty) ...[
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.14),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: Align(
                    key: ValueKey('player-lyric-$activeIdx'),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      activeText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19.5 * s,
                        fontWeight: FontWeight.w800,
                        height: 1.18,
                        letterSpacing: -0.25 * s,
                        shadows: [
                          Shadow(
                            color: Colors.black.withValues(alpha: 0.72),
                            blurRadius: 12 * s,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 14 * s),
              ],
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11 * s),
                    child: SizedBox(
                      width: 52 * s,
                      height: 52 * s,
                      child: SourceImage(
                        source: artworkSource,
                        fallbackSource: artworkFallbackSource,
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                        fallback: const ColoredBox(color: Colors.white12),
                      ),
                    ),
                  ),
                  SizedBox(width: 12 * s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18.5 * s,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3 * s,
                            shadows: const [
                              Shadow(color: Colors.black54, blurRadius: 8),
                            ],
                          ),
                        ),
                        SizedBox(height: 2 * s),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.84),
                            fontSize: 13.5 * s,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 14 * s),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4.2 * s,
                  backgroundColor: Colors.white.withValues(alpha: 0.25),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              SizedBox(height: 6 * s),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    formatDuration(songTime),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.80),
                      fontSize: 11.2 * s,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    formatDuration(trackDuration),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.80),
                      fontSize: 11.2 * s,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Interactive Reels/WhatsApp-style draggable timeline window bar.
class _MomentTimelineTrimmer extends StatelessWidget {
  const _MomentTimelineTrimmer({
    required this.window,
    required this.playheadOffset,
    required this.accentColor,
    required this.enabled,
    required this.onStartChanged,
  });

  final MomentClipWindow window;
  final Duration? playheadOffset;
  final Color accentColor;
  final bool enabled;
  final ValueChanged<Duration> onStartChanged;

  void _updateFromLocalX(double dx, double width) {
    if (!enabled || width <= 0) return;
    final totalMs = window.trackDuration.inMilliseconds;
    final winMs = window.duration.inMilliseconds;
    if (totalMs <= winMs) return;
    final fraction = (dx / width).clamp(0.0, 1.0);
    // Center the window around the user's touch point.
    final centerMs = (fraction * totalMs).round();
    final newStartMs = (centerMs - winMs ~/ 2).clamp(0, totalMs - winMs);
    onStartChanged(Duration(milliseconds: newStartMs));
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = window.trackDuration.inMilliseconds.clamp(1, 1 << 30);
    final startFrac = (window.start.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final widthFrac = (window.duration.inMilliseconds / totalMs).clamp(
      0.06,
      1.0,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final barW = constraints.maxWidth;
        final winLeft = (startFrac * barW).clamp(0.0, barW);
        final winW = (widthFrac * barW).clamp(24.0, barW);
        final clampedLeft = math.min(winLeft, math.max(0.0, barW - winW));

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _updateFromLocalX(d.localPosition.dx, barW),
          onHorizontalDragUpdate: (d) =>
              _updateFromLocalX(d.localPosition.dx, barW),
          child: SizedBox(
            height: 46,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                // Waveform bars background.
                Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(38, (i) {
                      final norm = 0.25 +
                          0.65 *
                              (0.5 +
                                  0.5 *
                                      math.sin(i * 0.72) *
                                      math.cos(i * 0.31));
                      return Container(
                        width: 3,
                        height: 28 * norm,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.24),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      );
                    }),
                  ),
                ),

                // Highlighted draggable clip window.
                Positioned(
                  left: clampedLeft,
                  width: winW,
                  top: 3,
                  bottom: 3,
                  child: Container(
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.26),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white, width: 2.2),
                      boxShadow: [
                        BoxShadow(
                          color: accentColor.withValues(alpha: 0.35),
                          blurRadius: 12,
                        ),
                      ],
                    ),
                    child: Stack(
                      children: [
                        if (playheadOffset != null)
                          Positioned(
                            left:
                                ((playheadOffset!.inMilliseconds /
                                            window.duration.inMilliseconds
                                                .clamp(1, 1 << 30))
                                        .clamp(0.0, 1.0)) *
                                    math.max(0.0, winW - 6),
                            top: 2,
                            bottom: 2,
                            child: Container(
                              width: 2.5,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ExportProgressBar extends StatelessWidget {
  const _ExportProgressBar({
    required this.label,
    required this.progress,
    required this.accentColor,
    required this.cancelLabel,
    required this.onCancel,
  });

  final String label;
  final double progress;
  final Color accentColor;
  final String cancelLabel;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final pct = (progress * 100).round().clamp(0, 100);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '$pct%',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.02, 1.0),
                    minHeight: 6,
                    backgroundColor: Colors.white.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      accentColor.computeLuminance() < 0.25
                          ? Colors.white
                          : accentColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const ValueKey('moment-export-cancel'),
            onPressed: onCancel,
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: Text(cancelLabel),
          ),
        ],
      ),
    );
  }
}

class _PreviewCircleButton extends StatelessWidget {
  const _PreviewCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.52),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Icon(icon, size: 15, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _PhotoSourceButton extends StatelessWidget {
  const _PhotoSourceButton({
    required this.icon,
    required this.label,
    required this.primary,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary ? Colors.white : Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13.5,
                  color: primary ? Colors.black : Colors.white,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: primary ? Colors.black : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

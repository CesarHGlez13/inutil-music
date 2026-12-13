import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/liquid_glass_surface.dart';
import '../providers/profile_avatar_provider.dart';
import '../providers/youtube_music_auth_controller.dart';

/// Official Apple Music iOS 26 adaptive Light/Dark color tokens.
@immutable
class AppleMusicPalette {
  const AppleMusicPalette._({required this.isDark});

  factory AppleMusicPalette.of(BuildContext context) {
    return AppleMusicPalette._(
      isDark: Theme.brightnessOf(context) == Brightness.dark,
    );
  }

  final bool isDark;

  Color get canvas => isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  Color get surface =>
      isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
  Color get onSurface =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  Color get secondaryText =>
      isDark ? const Color(0xFF98989F) : const Color(0xFF6C6C70);
  Color get mutedIcon =>
      isDark ? const Color(0xFF8E8E93) : const Color(0xFF8E8E93);
  Color get chevron =>
      isDark ? const Color(0xFF636366) : const Color(0xFFC7C7CC);
  Color get divider =>
      isDark ? const Color(0x1FFFFFFF) : const Color(0xFFE5E5EA);
  Color get libraryRowIcon =>
      isDark ? const Color(0xFFFA243C) : const Color(0xFF000000);
  Color get accent => const Color(0xFFFA243C);
}

/// Authentic iOS 26 Liquid Glass surface powered directly by the app's native
/// GLSL optical refraction shader (`shaders/liquid_glass_refraction.frag` via
/// [LiquidGlassSurface]):
/// - Real perimeter lens refraction & chromatic dispersion
/// - Hue-preserving Fresnel bevel (no synthetic flat grey box)
/// - Automatic Light/Dark material adaptation.
class AppleLiquidGlassSurface extends StatelessWidget {
  const AppleLiquidGlassSurface({
    required this.child,
    this.width,
    this.height,
    this.borderRadius = 32,
    this.isCircle = false,
    this.padding,
    this.allowContentOverflow = false,
    super.key,
  });

  final Widget child;
  final double? width;
  final double? height;
  final double borderRadius;
  final bool isCircle;
  final EdgeInsetsGeometry? padding;
  final bool allowContentOverflow;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.brightnessOf(context) == Brightness.dark;
    final effectiveRadius = isCircle
        ? ((width ?? height ?? 52) / 2)
        : borderRadius;
    final content = padding != null
        ? Padding(padding: padding!, child: child)
        : child;
    // Always powered by the real GPU GLSL optical refraction shader
    // (`LiquidGlassSurface`). Light Mode uses airy materialOpacity (0.50) and
    // zero extra wrapper shadow so the live perimeter refraction stays crystal
    // clear without any muddy grey double-ring.
    final glass = LiquidGlassSurface(
      borderRadius: BorderRadius.circular(effectiveRadius),
      blurSigma: isDark ? 8 : 7,
      intensity: isDark ? LiquidGlassSurface.chromeIntensity : 1.08,
      materialOpacity: isDark ? LiquidGlassSurface.chromeOpacity : 0.50,
      allowContentOverflow: allowContentOverflow,
      child: content,
    );
    if (width != null || height != null) {
      return SizedBox(width: width, height: height, child: glass);
    }
    return glass;
  }
}

/// Official Apple Music SF Symbol `quote.bubble` (lyrics button).
class AppleQuoteBubbleIcon extends StatelessWidget {
  const AppleQuoteBubbleIcon({
    required this.color,
    this.size = 22,
    this.filled = false,
    this.quoteColor,
    super.key,
  });

  final Color color;
  final double size;
  final bool filled;
  final Color? quoteColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _QuoteBubblePainter(
        color: color,
        filled: filled,
        quoteColor: quoteColor,
      ),
    );
  }
}

class _QuoteBubblePainter extends CustomPainter {
  const _QuoteBubblePainter({
    required this.color,
    required this.filled,
    this.quoteColor,
  });

  final Color color;
  final bool filled;
  final Color? quoteColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final strokeW = w * 0.085;
    final bubbleRect = Rect.fromLTWH(w * 0.08, h * 0.10, w * 0.84, h * 0.66);
    final r = w * 0.18;

    final path = Path()
      ..moveTo(bubbleRect.left + r, bubbleRect.top)
      ..lineTo(bubbleRect.right - r, bubbleRect.top)
      ..quadraticBezierTo(
        bubbleRect.right,
        bubbleRect.top,
        bubbleRect.right,
        bubbleRect.top + r,
      )
      ..lineTo(bubbleRect.right, bubbleRect.bottom - r)
      ..quadraticBezierTo(
        bubbleRect.right,
        bubbleRect.bottom,
        bubbleRect.right - r,
        bubbleRect.bottom,
      )
      ..lineTo(bubbleRect.left + w * 0.34, bubbleRect.bottom)
      ..lineTo(bubbleRect.left + w * 0.15, h * 0.92)
      ..lineTo(bubbleRect.left + w * 0.17, bubbleRect.bottom)
      ..lineTo(bubbleRect.left + r * 0.8, bubbleRect.bottom)
      ..quadraticBezierTo(
        bubbleRect.left,
        bubbleRect.bottom,
        bubbleRect.left,
        bubbleRect.bottom - r,
      )
      ..lineTo(bubbleRect.left, bubbleRect.top + r)
      ..quadraticBezierTo(
        bubbleRect.left,
        bubbleRect.top,
        bubbleRect.left + r,
        bubbleRect.top,
      )
      ..close();

    if (filled) {
      canvas.drawPath(path, Paint()..color = color);
    } else {
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Twin quotation marks inside the speech bubble.
    // Auto-contrast when filled so dark filled bubbles show crisp white marks
    // and white filled bubbles show crisp dark marks (iOS 26 Lyrics active icon).
    final effectiveQuoteColor =
        quoteColor ??
        (filled
            ? (color.computeLuminance() < 0.35
                  ? Colors.white
                  : const Color(0xFF1C1C1E))
            : color);
    final qPaint = Paint()..color = effectiveQuoteColor;
    final dotR = w * 0.068;
    for (final cx in [w * 0.40, w * 0.60]) {
      final cy = h * 0.41;
      canvas.drawCircle(Offset(cx, cy), dotR, qPaint);
      final tail = Path()
        ..moveTo(cx + dotR * 0.9, cy)
        ..quadraticBezierTo(
          cx + dotR * 0.95,
          cy + dotR * 1.9,
          cx - dotR * 0.25,
          cy + dotR * 2.1,
        );
      canvas.drawPath(
        tail,
        Paint()
          ..color = effectiveQuoteColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.055
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _QuoteBubblePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.filled != filled ||
      oldDelegate.quoteColor != quoteColor;
}

/// Official Apple Music SF Symbol `airplayaudio` (3 concentric audio arcs +
/// solid bottom triangle).
class AppleAirPlayAudioIcon extends StatelessWidget {
  const AppleAirPlayAudioIcon({required this.color, this.size = 23, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AirPlayAudioPainter(color: color),
    );
  }
}

class _AirPlayAudioPainter extends CustomPainter {
  const _AirPlayAudioPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.5, h * 0.47);
    final strokeW = w * 0.075;
    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round;

    // 3 concentric arcs opening downwards (~240 deg sweep from 150° to 390°).
    const startAngle = 148 * math.pi / 180;
    const sweepAngle = 244 * math.pi / 180;
    for (final factor in [0.42, 0.28, 0.14]) {
      final r = w * factor;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        startAngle,
        sweepAngle,
        false,
        arcPaint,
      );
    }

    // Solid bottom triangle.
    final tri = Path()
      ..moveTo(w * 0.50, h * 0.62)
      ..lineTo(w * 0.72, h * 0.90)
      ..lineTo(w * 0.28, h * 0.90)
      ..close();
    canvas.drawPath(tri, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _AirPlayAudioPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music Library `Artists` angled microphone SF Symbol.
class AppleMicIcon extends StatelessWidget {
  const AppleMicIcon({required this.color, this.size = 24, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleMicPainter(color: color),
    );
  }
}

class _AppleMicPainter extends CustomPainter {
  const _AppleMicPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.save();
    canvas.translate(w * 0.5, h * 0.5);
    canvas.rotate(math.pi / 4);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.078
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Rounded microphone head capsule.
    final headRect = Rect.fromCenter(
      center: Offset(0, -h * 0.20),
      width: w * 0.28,
      height: h * 0.30,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(headRect, Radius.circular(w * 0.14)),
      stroke,
    );
    // Collar ring across head.
    canvas.drawLine(
      Offset(-w * 0.14, -h * 0.18),
      Offset(w * 0.14, -h * 0.18),
      stroke,
    );
    // Tapered handle.
    final handle = Path()
      ..moveTo(-w * 0.09, -h * 0.04)
      ..lineTo(-w * 0.055, h * 0.34)
      ..lineTo(w * 0.055, h * 0.34)
      ..lineTo(w * 0.09, -h * 0.04);
    canvas.drawPath(handle, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppleMicPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music Library `Albums` stacked square sleeve SF Symbol.
class AppleAlbumsIcon extends StatelessWidget {
  const AppleAlbumsIcon({required this.color, this.size = 24, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleAlbumsPainter(color: color),
    );
  }
}

class _AppleAlbumsPainter extends CustomPainter {
  const _AppleAlbumsPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.078
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Back stacked top edge 1 (topmost).
    canvas.drawLine(
      Offset(w * 0.28, h * 0.13),
      Offset(w * 0.72, h * 0.13),
      stroke,
    );
    // Back stacked top edge 2.
    canvas.drawLine(
      Offset(w * 0.20, h * 0.23),
      Offset(w * 0.80, h * 0.23),
      stroke,
    );
    // Main front square sleeve.
    final front = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.14, h * 0.33, w * 0.72, h * 0.56),
      Radius.circular(w * 0.10),
    );
    canvas.drawRRect(front, stroke);
  }

  @override
  bool shouldRepaint(covariant _AppleAlbumsPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music Library `Playlists` SF Symbol (`music.note.list`).
class ApplePlaylistsIcon extends StatelessWidget {
  const ApplePlaylistsIcon({required this.color, this.size = 24, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ApplePlaylistsPainter(color: color),
    );
  }
}

class _ApplePlaylistsPainter extends CustomPainter {
  const _ApplePlaylistsPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.078
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;

    // Three clean horizontal list lines on the left.
    canvas.drawLine(
      Offset(w * 0.12, h * 0.26),
      Offset(w * 0.56, h * 0.26),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.12, h * 0.48),
      Offset(w * 0.50, h * 0.48),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.12, h * 0.70),
      Offset(w * 0.44, h * 0.70),
      stroke,
    );

    // Eighth note stem + flag + tilted notehead on the right.
    final stemX = w * 0.72;
    canvas.drawLine(Offset(stemX, h * 0.22), Offset(stemX, h * 0.70), stroke);
    final flag = Path()
      ..moveTo(stemX, h * 0.22)
      ..quadraticBezierTo(w * 0.88, h * 0.26, w * 0.88, h * 0.40);
    canvas.drawPath(flag, stroke);

    canvas.save();
    canvas.translate(w * 0.64, h * 0.72);
    canvas.rotate(-0.32);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: w * 0.22, height: h * 0.15),
      fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ApplePlaylistsPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music Library `Downloaded` SF Symbol (`arrow.down.circle`,
/// crisp thin uniform stroke matching iOS 26 Library icons).
class AppleDownloadedIcon extends StatelessWidget {
  const AppleDownloadedIcon({required this.color, this.size = 24, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleDownloadedPainter(color: color),
    );
  }
}

class _AppleDownloadedPainter extends CustomPainter {
  const _AppleDownloadedPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.075
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawCircle(Offset(w * 0.5, h * 0.5), w * 0.38, stroke);
    canvas.drawLine(
      Offset(w * 0.5, h * 0.30),
      Offset(w * 0.5, h * 0.68),
      stroke,
    );
    final chevron = Path()
      ..moveTo(w * 0.35, h * 0.55)
      ..lineTo(w * 0.50, h * 0.70)
      ..lineTo(w * 0.65, h * 0.55);
    canvas.drawPath(chevron, stroke);
  }

  @override
  bool shouldRepaint(covariant _AppleDownloadedPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Profile avatar button shared across all interface themes (Glass, Studio,
/// Pulse, Wave). Displays the user's real custom photo, chosen preset avatar,
/// or signed-in account avatar URL, falling back cleanly to a refined monogram.
class AppleProfileAvatarButton extends ConsumerWidget {
  const AppleProfileAvatarButton({
    required this.initial,
    required this.onTap,
    this.size = 36,
    this.borderColor,
    super.key,
  });

  final String initial;
  final VoidCallback onTap;
  final double size;
  final Color? borderColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.brightnessOf(context) == Brightness.dark;
    final avatarState =
        ref.watch(profileAvatarControllerProvider).value ??
        UserProfileAvatarState.empty;
    final remoteAvatarUrl = ref.watch(
      youtubeMusicAuthControllerProvider.select(
        (state) => state.profile?.avatarUrl?.toString().trim(),
      ),
    );
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    final decodePx = (size * dpr).round().clamp(64, 256);

    Widget fallbackMonogram() => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF3A3A3E), Color(0xFF232326)]
              : const [Color(0xFFE8E8ED), Color(0xFFD2D2D8)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: isDark
              ? Colors.white.withValues(alpha: 0.94)
              : const Color(0xFF1C1C1E),
          fontWeight: FontWeight.w600,
          fontSize: size * 0.40,
          letterSpacing: -0.2,
        ),
      ),
    );

    Widget content;
    if (avatarState.hasCustomPhoto) {
      content = Image.file(
        File(avatarState.customFilePath!),
        key: ValueKey('skin-avatar-file-${avatarState.customFileName}'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodePx,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => fallbackMonogram(),
      );
    } else if (avatarState.hasPreset) {
      content = Image.asset(
        avatarState.preset!.assetPath,
        key: ValueKey('skin-avatar-preset-${avatarState.preset!.id}'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodePx,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => fallbackMonogram(),
      );
    } else if (remoteAvatarUrl != null && remoteAvatarUrl.isNotEmpty) {
      content = Image.network(
        remoteAvatarUrl,
        key: ValueKey('skin-avatar-remote-$remoteAvatarUrl'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: decodePx,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => fallbackMonogram(),
      );
    } else {
      content = fallbackMonogram();
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color:
                borderColor ??
                (isDark
                    ? Colors.white.withValues(alpha: 0.24)
                    : Colors.black.withValues(alpha: 0.12)),
            width: borderColor != null ? 1.4 : 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.10),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: ClipOval(child: content),
      ),
    );
  }
}

/// Official Apple Music `Lossless` subtle twin-wave badge pill shown under the
/// seekbar on Now Playing and in Album metadata.
class AppleLosslessBadge extends StatelessWidget {
  const AppleLosslessBadge({
    this.label = 'Lossless',
    this.frameless = false,
    this.color,
    super.key,
  });

  final String label;
  final bool frameless;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.brightnessOf(context) == Brightness.dark;
    final baseColor =
        color ?? (frameless || isDark ? Colors.white : const Color(0xFF000000));
    final fg = baseColor.withValues(
      alpha: frameless ? 0.56 : (isDark ? 0.78 : 0.62),
    );
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size(13, 9),
          painter: _LosslessWavesPainter(color: fg),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            color: fg,
            fontSize: frameless ? 11 : 10,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
      ],
    );
    if (frameless) return row;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: baseColor.withValues(alpha: isDark ? 0.12 : 0.07),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: baseColor.withValues(alpha: isDark ? 0.14 : 0.10),
          width: 0.5,
        ),
      ),
      child: row,
    );
  }
}

/// Official Apple Music iOS 26 solid filled Tab Bar `Home` SF Symbol:
/// clean pentagon house (no overhanging eaves) with rounded corners and
/// centered bottom doorway cutout.
class AppleTabHomeIcon extends StatelessWidget {
  const AppleTabHomeIcon({required this.color, this.size = 25, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleTabHomePainter(color: color),
    );
  }
}

class _AppleTabHomePainter extends CustomPainter {
  const _AppleTabHomePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final bounds = Offset.zero & size;
    canvas.saveLayer(bounds, Paint());

    // Pentagon house silhouette with smooth SF rounded vertices.
    final pTop = Offset(w * 0.50, h * 0.08);
    final pRightShoulder = Offset(w * 0.87, h * 0.40);
    final pRightBottom = Offset(w * 0.87, h * 0.90);
    final pLeftBottom = Offset(w * 0.13, h * 0.90);
    final pLeftShoulder = Offset(w * 0.13, h * 0.40);

    final pts = [
      pTop,
      pRightShoulder,
      pRightBottom,
      pLeftBottom,
      pLeftShoulder,
    ];
    final radii = [w * 0.09, w * 0.08, w * 0.11, w * 0.11, w * 0.08];
    final path = _roundedPolygonPath(pts, radii);
    canvas.drawPath(path, Paint()..color = color);

    // Cutout bottom centered door notch.
    final door = RRect.fromRectAndCorners(
      Rect.fromLTRB(w * 0.395, h * 0.60, w * 0.605, h * 0.93),
      topLeft: Radius.circular(w * 0.065),
      topRight: Radius.circular(w * 0.065),
    );
    canvas.drawRRect(door, Paint()..blendMode = BlendMode.clear);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppleTabHomePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music iOS 26 solid filled Tab Bar `New` SF Symbol
/// (`square.grid.2x2.fill`): 4 crisp large tightly spaced rounded squares.
class AppleTabNewIcon extends StatelessWidget {
  const AppleTabNewIcon({required this.color, this.size = 25, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleTabNewPainter(color: color),
    );
  }
}

class _AppleTabNewPainter extends CustomPainter {
  const _AppleTabNewPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cell = w * 0.375;
    final gap = w * 0.085;
    final margin = (w - (cell * 2 + gap)) / 2;
    final r = Radius.circular(w * 0.09);
    final paint = Paint()..color = color;

    for (var row = 0; row < 2; row++) {
      for (var col = 0; col < 2; col++) {
        final left = margin + col * (cell + gap);
        final top = margin + row * (cell + gap) + h * 0.02;
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(left, top, cell, cell), r),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AppleTabNewPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music iOS 26 Tab Bar `Radio` SF Symbol
/// (`dot.radiowaves.left.and.right`): center solid dot + 3 symmetrical wave
/// arcs on each side.
class AppleTabRadioIcon extends StatelessWidget {
  const AppleTabRadioIcon({required this.color, this.size = 25, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size * 1.18, size),
      painter: _AppleTabRadioPainter(color: color),
    );
  }
}

class _AppleTabRadioPainter extends CustomPainter {
  const _AppleTabRadioPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.50, h * 0.52);

    // Center dot.
    canvas.drawCircle(center, h * 0.088, Paint()..color = color);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = h * 0.072
      ..strokeCap = StrokeCap.round;

    // 3 concentric symmetrical wave pairs (inner, mid, outer).
    const specs = [
      (radiusFactor: 0.21, halfAngleDeg: 36.0),
      (radiusFactor: 0.34, halfAngleDeg: 40.0),
      (radiusFactor: 0.47, halfAngleDeg: 43.0),
    ];
    for (final s in specs) {
      final r = h * s.radiusFactor;
      final halfRad = s.halfAngleDeg * math.pi / 180;
      final rect = Rect.fromCircle(center: center, radius: r);
      // Right arc.
      canvas.drawArc(rect, -halfRad, halfRad * 2, false, stroke);
      // Left arc.
      canvas.drawArc(rect, math.pi - halfRad, halfRad * 2, false, stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _AppleTabRadioPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music iOS 26 Tab Bar `Search` SF Symbol (`magnifyingglass`):
/// large refined circular lens + crisp diagonal handle.
class AppleTabSearchIcon extends StatelessWidget {
  const AppleTabSearchIcon({required this.color, this.size = 25, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleTabSearchPainter(color: color),
    );
  }
}

class _AppleTabSearchPainter extends CustomPainter {
  const _AppleTabSearchPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.088
      ..strokeCap = StrokeCap.round;

    final lensCenter = Offset(w * 0.43, h * 0.44);
    final lensRadius = w * 0.305;
    canvas.drawCircle(lensCenter, lensRadius, stroke);

    final handleStart = Offset(
      lensCenter.dx + lensRadius * math.cos(math.pi / 4),
      lensCenter.dy + lensRadius * math.sin(math.pi / 4),
    );
    final handleEnd = Offset(w * 0.87, h * 0.88);
    canvas.drawLine(
      handleStart,
      handleEnd,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.098
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _AppleTabSearchPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music iOS 26 solid filled Tab Bar `Library` SF Symbol:
/// 2 stacked top album ridges + solid rounded square with crisp cutout beamed
/// double eighth note (`♫`).
class AppleTabLibraryIcon extends StatelessWidget {
  const AppleTabLibraryIcon({required this.color, this.size = 25, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AppleTabLibraryPainter(color: color),
    );
  }
}

class _AppleTabLibraryPainter extends CustomPainter {
  const _AppleTabLibraryPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.068
      ..strokeCap = StrokeCap.round;

    // Two subtle top stacked sleeve ridges.
    canvas.drawLine(
      Offset(w * 0.32, h * 0.10),
      Offset(w * 0.68, h * 0.10),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.23, h * 0.20),
      Offset(w * 0.77, h * 0.20),
      stroke,
    );

    // Solid rounded front sleeve with cutout beamed double eighth note.
    final bounds = Offset.zero & size;
    canvas.saveLayer(bounds, Paint());
    final sleeve = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.14, h * 0.30, w * 0.72, h * 0.62),
      Radius.circular(w * 0.15),
    );
    canvas.drawRRect(sleeve, Paint()..color = color);

    final clearStroke = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.068
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final clearFill = Paint()..blendMode = BlendMode.clear;

    // Slanted top beam connecting the two stems.
    final beam = Path()
      ..moveTo(w * 0.41, h * 0.47)
      ..lineTo(w * 0.66, h * 0.42)
      ..lineTo(w * 0.66, h * 0.50)
      ..lineTo(w * 0.41, h * 0.55)
      ..close();
    canvas.drawPath(beam, clearFill);

    // Left & right vertical stems.
    canvas.drawLine(
      Offset(w * 0.425, h * 0.51),
      Offset(w * 0.425, h * 0.75),
      clearStroke,
    );
    canvas.drawLine(
      Offset(w * 0.645, h * 0.46),
      Offset(w * 0.645, h * 0.70),
      clearStroke,
    );

    // Left & right tilted oval noteheads.
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.365, h * 0.76),
        width: w * 0.165,
        height: h * 0.12,
      ),
      clearFill,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.585, h * 0.71),
        width: w * 0.165,
        height: h * 0.12,
      ),
      clearFill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppleTabLibraryPainter oldDelegate) =>
      oldDelegate.color != color;
}

Path _roundedPolygonPath(List<Offset> points, List<double> radii) {
  final n = points.length;
  final path = Path();
  Offset lerpDist(Offset from, Offset to, double d) {
    final delta = to - from;
    final len = delta.distance;
    if (len <= 0.001) return from;
    return from + delta * (d / len).clamp(0.0, 0.45);
  }

  for (var i = 0; i < n; i++) {
    final prev = points[(i - 1 + n) % n];
    final curr = points[i];
    final next = points[(i + 1) % n];
    final r = radii[i];
    final start = lerpDist(curr, prev, r);
    final end = lerpDist(curr, next, r);
    if (i == 0) {
      path.moveTo(start.dx, start.dy);
    } else {
      path.lineTo(start.dx, start.dy);
    }
    path.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
  }
  path.close();
  return path;
}

class _LosslessWavesPainter extends CustomPainter {
  const _LosslessWavesPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round;

    final p1 = Path()
      ..moveTo(0, h * 0.55)
      ..cubicTo(w * 0.25, 0, w * 0.45, h, w * 0.70, h * 0.45)
      ..quadraticBezierTo(w * 0.85, h * 0.15, w, h * 0.55);
    final p2 = Path()
      ..moveTo(0, h * 0.45)
      ..cubicTo(w * 0.25, h, w * 0.45, 0, w * 0.70, h * 0.55)
      ..quadraticBezierTo(w * 0.85, h * 0.85, w, h * 0.45);

    canvas.drawPath(p1, paint);
    canvas.drawPath(p2, paint);
  }

  @override
  bool shouldRepaint(covariant _LosslessWavesPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music SF Symbol `pause.fill`: twin crisp vertical rounded
/// bars matching the exact proportions in iOS 26 MiniPlayer and Now Playing.
class ApplePauseFillIcon extends StatelessWidget {
  const ApplePauseFillIcon({
    required this.color,
    this.size = 22,
    super.key,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ApplePauseFillPainter(color: color),
    );
  }
}

class _ApplePauseFillPainter extends CustomPainter {
  const _ApplePauseFillPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final barW = w * 0.255;
    final barH = h * 0.80;
    final gap = w * 0.19;
    final top = (h - barH) / 2;
    final leftStart = (w - (barW * 2 + gap)) / 2;
    final radius = Radius.circular(w * 0.085);
    final paint = Paint()..color = color;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(leftStart, top, barW, barH),
        radius,
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(leftStart + barW + gap, top, barW, barH),
        radius,
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ApplePauseFillPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music SF Symbol `play.fill`: chunky optically-centered
/// rounded right-pointing triangle.
class ApplePlayFillIcon extends StatelessWidget {
  const ApplePlayFillIcon({
    required this.color,
    this.size = 22,
    super.key,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ApplePlayFillPainter(color: color),
    );
  }
}

class _ApplePlayFillPainter extends CustomPainter {
  const _ApplePlayFillPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = _roundedRightTriangle(
      left: w * 0.18,
      right: w * 0.88,
      top: h * 0.11,
      bottom: h * 0.89,
      cornerRadius: w * 0.11,
    );
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _ApplePlayFillPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Official Apple Music SF Symbol `forward.fill`: bold twin touching rounded
/// triangles with authentic wide Apple proportions (1.52 : 1 aspect).
class AppleForwardFillIcon extends StatelessWidget {
  const AppleForwardFillIcon({
    required this.color,
    this.height = 18,
    super.key,
  });

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(height * 1.54, height),
      painter: _AppleDoubleArrowPainter(color: color, backward: false),
    );
  }
}

/// Official Apple Music SF Symbol `backward.fill`: mirrored twin touching
/// rounded triangles matching iOS 26 Now Playing transport.
class AppleBackwardFillIcon extends StatelessWidget {
  const AppleBackwardFillIcon({
    required this.color,
    this.height = 18,
    super.key,
  });

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(height * 1.54, height),
      painter: _AppleDoubleArrowPainter(color: color, backward: true),
    );
  }
}

class _AppleDoubleArrowPainter extends CustomPainter {
  const _AppleDoubleArrowPainter({
    required this.color,
    required this.backward,
  });

  final Color color;
  final bool backward;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..color = color;
    canvas.save();
    if (backward) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }
    final r = h * 0.125;
    // Left triangle: touches/slightly overlaps right triangle's base like SF forward.fill.
    final t1 = _roundedRightTriangle(
      left: w * 0.03,
      right: w * 0.54,
      top: h * 0.08,
      bottom: h * 0.92,
      cornerRadius: r,
    );
    // Right triangle.
    final t2 = _roundedRightTriangle(
      left: w * 0.48,
      right: w * 0.98,
      top: h * 0.08,
      bottom: h * 0.92,
      cornerRadius: r,
    );
    canvas.drawPath(t1, paint);
    canvas.drawPath(t2, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AppleDoubleArrowPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.backward != backward;
}

Path _roundedRightTriangle({
  required double left,
  required double right,
  required double top,
  required double bottom,
  required double cornerRadius,
}) {
  final midY = (top + bottom) / 2;
  final p0 = Offset(left, top);
  final p1 = Offset(right, midY);
  final p2 = Offset(left, bottom);

  Offset lerpTowards(Offset from, Offset to, double dist) {
    final delta = to - from;
    final len = delta.distance;
    if (len <= 0.001) return from;
    final t = (dist / len).clamp(0.0, 0.45);
    return from + delta * t;
  }

  final p0Start = lerpTowards(p0, p2, cornerRadius);
  final p0End = lerpTowards(p0, p1, cornerRadius);
  final p1Start = lerpTowards(p1, p0, cornerRadius);
  final p1End = lerpTowards(p1, p2, cornerRadius);
  final p2Start = lerpTowards(p2, p1, cornerRadius);
  final p2End = lerpTowards(p2, p0, cornerRadius);

  return Path()
    ..moveTo(p0End.dx, p0End.dy)
    ..lineTo(p1Start.dx, p1Start.dy)
    ..quadraticBezierTo(p1.dx, p1.dy, p1End.dx, p1End.dy)
    ..lineTo(p2Start.dx, p2Start.dy)
    ..quadraticBezierTo(p2.dx, p2.dy, p2End.dx, p2End.dy)
    ..lineTo(p0Start.dx, p0Start.dy)
    ..quadraticBezierTo(p0.dx, p0.dy, p0End.dx, p0End.dy)
    ..close();
}

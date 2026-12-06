import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../animation/frame_rate_ticker_provider.dart';
import '../platform/app_platform.dart';

/// User-configurable seasonal atmospheric mode persisted in Settings.
enum SeasonalEffectMode {
  /// Automatically activates matching global & regional holiday atmospherics
  /// by calendar date and device locale country code (zero GPS permissions).
  auto('auto'),

  /// Completely disables seasonal overlays and holiday greetings everywhere.
  off('off'),

  /// Manual preview / always-on Christmas & Winter snowfall.
  christmas('christmas'),

  /// Manual preview / always-on New Year champagne stardust.
  newYear('new_year'),

  /// Manual preview / always-on Halloween & Día de Muertos cempasúchil petals.
  halloweenDiaMuertos('halloween_dia_muertos'),

  /// Manual preview / always-on Valentine rose-gold bokeh.
  valentine('valentine'),

  /// Manual preview / always-on Regional Independence / Fiestas Patrias sparks.
  patriotic('patriotic'),

  /// Manual preview / always-on Autumn / Thanksgiving tumbling leaves.
  autumn('autumn');

  const SeasonalEffectMode(this.code);
  final String code;

  static SeasonalEffectMode fromCode(String? code) => switch (code) {
    'off' => SeasonalEffectMode.off,
    'christmas' => SeasonalEffectMode.christmas,
    'new_year' => SeasonalEffectMode.newYear,
    'halloween_dia_muertos' => SeasonalEffectMode.halloweenDiaMuertos,
    'valentine' => SeasonalEffectMode.valentine,
    'patriotic' => SeasonalEffectMode.patriotic,
    'autumn' => SeasonalEffectMode.autumn,
    _ => SeasonalEffectMode.auto,
  };
}

/// Resolved seasonal event currently active on screen.
enum ActiveSeasonalTheme {
  none,
  christmas,
  newYear,
  halloweenDiaMuertos,
  halloweenMist,
  valentine,
  patriotic,
  autumn,
}

/// Detects the user's ISO-3166 country code from the OS locale with zero
/// permissions or network calls (e.g. `MX`, `US`, `CO`, `AR`, `CL`, `PE`, `BR`).
String detectDeviceCountryCode({Locale? localeOverride}) {
  try {
    final locale =
        localeOverride ?? WidgetsBinding.instance.platformDispatcher.locale;
    final cc = locale.countryCode?.trim().toUpperCase() ?? '';
    if (cc.length == 2) return cc;
    return locale.languageCode.toLowerCase() == 'en' ? 'US' : 'MX';
  } catch (_) {
    return 'MX';
  }
}

/// Returns a refined, jewel-toned 3-color palette for regional patriotic
/// sparkles across Mexico, the United States, and Latin America.
List<Color> regionalPatrioticPalette(String? countryCode) {
  final cc = (countryCode ?? '').trim().toUpperCase();
  return switch (cc) {
    'MX' => const <Color>[
      Color(0xFF10B981), // Emerald green
      Color(0xFFF8FAFC), // Pearl white
      Color(0xFFE11D48), // Jewel crimson
    ],
    'US' => const <Color>[
      Color(0xFF3B82F6), // Sapphire blue
      Color(0xFFF1F5F9), // Silver starlight
      Color(0xFFEF4444), // Ruby red
    ],
    'CO' || 'EC' || 'VE' => const <Color>[
      Color(0xFFFACC15), // Warm gold
      Color(0xFF3B82F6), // Royal blue
      Color(0xFFEF4444), // Crimson
    ],
    'AR' || 'UY' => const <Color>[
      Color(0xFF38BDF8), // Sky celeste
      Color(0xFFF8FAFC), // Pearl white
      Color(0xFFFBBF24), // Sun gold
    ],
    'CL' || 'PR' || 'PA' || 'DO' || 'PY' => const <Color>[
      Color(0xFF3B82F6), // Azure blue
      Color(0xFFF8FAFC), // Pearl white
      Color(0xFFEF4444), // Vivid red
    ],
    'PE' => const <Color>[
      Color(0xFFE11D48), // Deep crimson
      Color(0xFFF8FAFC), // Pearl white
      Color(0xFFFDA4AF), // Soft rose glint
    ],
    'BR' => const <Color>[
      Color(0xFF22C55E), // Emerald green
      Color(0xFFFACC15), // Golden yellow
      Color(0xFF38BDF8), // Celestial blue
    ],
    'BO' => const <Color>[
      Color(0xFFEF4444), // Crimson
      Color(0xFFFACC15), // Gold
      Color(0xFF22C55E), // Emerald
    ],
    'GT' || 'SV' || 'HN' || 'NI' || 'CR' => const <Color>[
      Color(0xFF38BDF8), // Central-American sky blue
      Color(0xFFF8FAFC), // Pearl white
      Color(0xFF60A5FA), // Soft cobalt
    ],
    _ => const <Color>[
      Color(0xFF10B981),
      Color(0xFFF8FAFC),
      Color(0xFFE11D48),
    ],
  };
}

/// Computes the day of the month for the 4th Thursday of November (US
/// Thanksgiving) for any given [year].
int usThanksgivingDay(int year) {
  final nov1 = DateTime(year, 11, 1);
  // DateTime.thursday == 4
  final offsetToFirstThu = (DateTime.thursday - nov1.weekday + 7) % 7;
  return 1 + offsetToFirstThu + 21;
}

bool _isRegionalPatrioticDay(String cc, int month, int day) {
  return switch (cc) {
    'MX' => month == 9 && (day == 15 || day == 16),
    'US' => month == 7 && day == 4,
    'CO' => month == 7 && day == 20,
    'AR' => (month == 5 && day == 25) || (month == 7 && day == 9),
    'CL' => month == 9 && (day == 18 || day == 19),
    'PE' => month == 7 && (day == 28 || day == 29),
    'BR' => month == 9 && day == 7,
    'EC' => month == 8 && day == 10,
    'VE' => month == 7 && day == 5,
    'UY' => month == 8 && day == 25,
    'PY' => month == 5 && (day == 14 || day == 15),
    'BO' => month == 8 && day == 6,
    'DO' => month == 2 && day == 27,
    'GT' || 'SV' || 'HN' || 'NI' || 'CR' => month == 9 && day == 15,
    'PA' => month == 11 && (day == 3 || day == 28),
    _ => false,
  };
}

/// Resolves which seasonal atmospheric theme should be active for [mode],
/// calendar date [now], and device region [countryCode].
ActiveSeasonalTheme resolveActiveSeasonalTheme(
  SeasonalEffectMode mode, {
  DateTime? now,
  String? countryCode,
  String? languageCode,
}) {
  switch (mode) {
    case SeasonalEffectMode.off:
      return ActiveSeasonalTheme.none;
    case SeasonalEffectMode.christmas:
      return ActiveSeasonalTheme.christmas;
    case SeasonalEffectMode.newYear:
      return ActiveSeasonalTheme.newYear;
    case SeasonalEffectMode.halloweenDiaMuertos:
      return ActiveSeasonalTheme.halloweenDiaMuertos;
    case SeasonalEffectMode.valentine:
      return ActiveSeasonalTheme.valentine;
    case SeasonalEffectMode.patriotic:
      return ActiveSeasonalTheme.patriotic;
    case SeasonalEffectMode.autumn:
      return ActiveSeasonalTheme.autumn;
    case SeasonalEffectMode.auto:
      final date = now ?? DateTime.now();
      final m = date.month;
      final d = date.day;
      final cc = (countryCode ?? detectDeviceCountryCode()).toUpperCase();
      final lang = (languageCode ?? '').toLowerCase();

      // 1. New Year Eve & New Year (Dec 31 – Jan 2) — global
      if ((m == 12 && d >= 31) || (m == 1 && d <= 2)) {
        return ActiveSeasonalTheme.newYear;
      }
      // 2. Christmas & Winter Season (Dec 1 – Jan 6) — global
      if (m == 12 || (m == 1 && d <= 6)) {
        return ActiveSeasonalTheme.christmas;
      }
      // 3. Regional Independence / Fiestas Patrias (MX, US, LATAM)
      if (_isRegionalPatrioticDay(cc, m, d)) {
        return ActiveSeasonalTheme.patriotic;
      }
      // 4. US Thanksgiving window (Wed–Fri around 4th Thursday of Nov)
      if (cc == 'US' && m == 11) {
        final tg = usThanksgivingDay(date.year);
        if (d >= tg - 1 && d <= tg + 1) {
          return ActiveSeasonalTheme.autumn;
        }
      }
      // 5. Halloween & Día de Muertos (Oct 24 – Nov 3)
      //    English-US gets moody violet/amber Halloween mist Oct 24–31;
      //    Mexico, LATAM, and Spanish-US get cempasúchil petals Oct 24–Nov 3.
      if (cc == 'US' && lang == 'en') {
        if (m == 10 && d >= 24) return ActiveSeasonalTheme.halloweenMist;
      } else if ((m == 10 && d >= 24) || (m == 11 && d <= 3)) {
        return ActiveSeasonalTheme.halloweenDiaMuertos;
      }
      // 6. Valentine's (Feb 12 – Feb 15) — global
      if (m == 2 && d >= 12 && d <= 15) {
        return ActiveSeasonalTheme.valentine;
      }
      return ActiveSeasonalTheme.none;
  }
}

/// Returns an optional celebratory Home greeting on iconic global & regional
/// holidays; returns `null` on normal days so the standard time-of-day
/// greeting ("Buenos días, nombre") displays cleanly.
String? resolveSeasonalGreeting({
  required DateTime now,
  required String? countryCode,
  required bool spanish,
  String? firstName,
}) {
  final m = now.month;
  final d = now.day;
  final cc = (countryCode ?? detectDeviceCountryCode()).toUpperCase();
  final name = (firstName ?? '').trim();
  String withName(String baseEs, String baseEn) {
    final base = spanish ? baseEs : baseEn;
    final hasExclamation = base.startsWith('¡');
    final suffix = hasExclamation ? '!' : '';
    return name.isNotEmpty ? '$base, $name$suffix' : '$base$suffix';
  }

  // Global peak holiday days
  if (m == 12 && (d == 24 || d == 25)) {
    return withName('¡Feliz Navidad', 'Merry Christmas');
  }
  if ((m == 12 && d == 31) || (m == 1 && d == 1)) {
    return withName('¡Feliz Año Nuevo', 'Happy New Year');
  }

  // Mexico
  if (cc == 'MX') {
    if (m == 9 && (d == 15 || d == 16)) {
      return withName('¡Viva México', 'Happy Independence Day');
    }
    if (m == 11 && d == 2) {
      return name.isNotEmpty ? 'Día de Muertos · $name' : 'Día de Muertos';
    }
  }

  // United States
  if (cc == 'US') {
    if (m == 7 && d == 4) {
      return withName('¡Feliz 4 de Julio', 'Happy 4th of July');
    }
    if (m == 11 && d == usThanksgivingDay(now.year)) {
      return withName('Feliz Día de Gracias', 'Happy Thanksgiving');
    }
  }

  // LATAM Fiestas Patrias
  if (_isRegionalPatrioticDay(cc, m, d)) {
    return switch (cc) {
      'CL' || 'PE' => withName('¡Felices Fiestas Patrias', 'Happy National Day'),
      'CO' => withName('¡Feliz 20 de Julio', 'Happy Independence Day'),
      'AR' => withName('¡Feliz Día de la Patria', 'Happy National Day'),
      'BR' => withName('¡Feliz 7 de Septiembre', 'Happy Independence Day'),
      _ => withName('¡Feliz Independencia', 'Happy Independence Day'),
    };
  }
  return null;
}

/// Surface placement preset governing particle density, scale, and fade zones.
enum SeasonalSurfaceVariant {
  /// Top ~175px ambient glow strip behind Home header & greeting.
  homeHeader,

  /// Full-screen serene background behind Login / Register card.
  authScreen,

  /// Ultra-subtle top-third atmosphere on Fullscreen Player (HD Cover only).
  playerTop,
}

/// Lightweight, 60fps continuous-phase vector seasonal overlay.
///
/// Uses an unbounded [Ticker] phase clock (zero loop reset seams), zero
/// `saveLayer` / `ShaderMask` FBO allocations, and automatically pauses when
/// offscreen, when system animations are disabled, or in Flutter widget tests.
class InutixSeasonalOverlay extends StatefulWidget {
  const InutixSeasonalOverlay({
    super.key,
    required this.theme,
    required this.variant,
    this.countryCode,
    this.enabled = true,
  });

  final ActiveSeasonalTheme theme;
  final SeasonalSurfaceVariant variant;
  final String? countryCode;
  final bool enabled;

  @override
  State<InutixSeasonalOverlay> createState() => _InutixSeasonalOverlayState();
}

class _InutixSeasonalOverlayState extends State<InutixSeasonalOverlay> {
  final _vsync = FrameRateTickerProvider();
  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  double _elapsedSeconds = 2.4;

  bool get _shouldAnimate =>
      widget.enabled &&
      widget.theme != ActiveSeasonalTheme.none &&
      !AppPlatform.isFlutterTest;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppPlatform.isFlutterTest) {
      _vsync.setDisplayRefreshRate(View.of(context).display.refreshRate);
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant InutixSeasonalOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.theme != widget.theme) {
      _syncTicker();
    }
  }

  void _syncTicker() {
    final disableAnimations =
        mounted && MediaQuery.disableAnimationsOf(context);
    final tickerEnabled = mounted && TickerMode.valuesOf(context).enabled;
    final run = _shouldAnimate && !disableAnimations && tickerEnabled;
    if (run) {
      _ticker ??= _vsync.createTicker(_onTick);
      if (!_ticker!.isActive) {
        _lastTick = Duration.zero;
        _ticker!.start();
      }
    } else {
      _ticker?.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dt = (elapsed - _lastTick).inMicroseconds / 1000000.0;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.25) return;
    setState(() {
      _elapsedSeconds += dt;
    });
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _vsync.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.theme == ActiveSeasonalTheme.none) {
      return const SizedBox.shrink();
    }
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) return const SizedBox.shrink();

    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SeasonalOverlayPainter(
            theme: widget.theme,
            variant: widget.variant,
            countryCode: widget.countryCode ?? detectDeviceCountryCode(),
            elapsedSeconds: _elapsedSeconds,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _SeasonalOverlayPainter extends CustomPainter {
  const _SeasonalOverlayPainter({
    required this.theme,
    required this.variant,
    required this.countryCode,
    required this.elapsedSeconds,
  });

  final ActiveSeasonalTheme theme;
  final SeasonalSurfaceVariant variant;
  final String countryCode;
  final double elapsedSeconds;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final (int count, double opacityScale, bool topFrostRim) = switch (variant) {
      SeasonalSurfaceVariant.homeHeader => (26, 0.86, true),
      SeasonalSurfaceVariant.authScreen => (36, 0.92, true),
      SeasonalSurfaceVariant.playerTop => (16, 0.62, false),
    };
    paintSeasonalParticles(
      canvas: canvas,
      size: size,
      theme: theme,
      elapsedSeconds: elapsedSeconds,
      particleCount: count,
      countryCode: countryCode,
      opacityScale: opacityScale,
      drawTopFrostRim: topFrostRim,
      compactStrip: false,
    );
  }

  @override
  bool shouldRepaint(covariant _SeasonalOverlayPainter oldDelegate) =>
      oldDelegate.elapsedSeconds != elapsedSeconds ||
      oldDelegate.theme != theme ||
      oldDelegate.variant != variant ||
      oldDelegate.countryCode != countryCode;
}

/// Shared, zero-allocation-friendly continuous seasonal vector renderer used by
/// both [InutixSeasonalOverlay] (Home header, Auth screen, Player HD header)
/// and the Mini-Player background (`MiniPlayerEffectStyle.snowfall` + subtle
/// auto-seasonal shimmer).
void paintSeasonalParticles({
  required Canvas canvas,
  required Size size,
  required ActiveSeasonalTheme theme,
  required double elapsedSeconds,
  required int particleCount,
  String? countryCode,
  double opacityScale = 1.0,
  bool drawTopFrostRim = true,
  bool compactStrip = false,
}) {
  if (theme == ActiveSeasonalTheme.none || size.isEmpty) return;

  switch (theme) {
    case ActiveSeasonalTheme.christmas:
      _paintChristmasSnow(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        drawTopFrostRim: drawTopFrostRim,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.newYear:
      _paintNewYearStardust(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.halloweenDiaMuertos:
      _paintDiaMuertosPetals(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.halloweenMist:
      _paintHalloweenMist(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.valentine:
      _paintValentineBokeh(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.patriotic:
      _paintPatrioticSparks(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        regionalPatrioticPalette(countryCode ?? detectDeviceCountryCode()),
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.autumn:
      _paintAutumnLeaves(
        canvas,
        size,
        elapsedSeconds,
        particleCount,
        opacityScale,
        compactStrip: compactStrip,
      );
    case ActiveSeasonalTheme.none:
      break;
  }
}

void _paintChristmasSnow(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool drawTopFrostRim,
  required bool compactStrip,
}) {
  if (drawTopFrostRim) {
    final rimHeight = compactStrip ? size.height * 0.34 : 42.0;
    final rimRect = Rect.fromLTWH(0, 0, size.width, rimHeight);
    final rimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFFDDF4FF).withValues(alpha: 0.14 * opacityScale),
          const Color(0xFFAAD8FF).withValues(alpha: 0.04 * opacityScale),
          Colors.transparent,
        ],
      ).createShader(rimRect);
    canvas.drawRect(rimRect, rimPaint);
  }

  final fillPaint = Paint()..style = PaintingStyle.fill;
  final crystalPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 37 + 11);
    final seedY = _hash(i * 53 + 29);
    final seedPhase = _hash(i * 71 + 7) * math.pi * 2.0;

    final speed = (compactStrip ? 0.16 : 0.065) * (0.55 + depth * 0.85);
    final yNorm = (seedY + t * speed) % 1.0;
    final swayAmp = (compactStrip ? 10.0 : 18.0) * (0.5 + depth * 0.6);
    final swayFreq = 0.45 + depth * 0.4;
    final x =
        ((seedX * size.width) +
            math.sin(t * swayFreq + seedPhase) * swayAmp +
            size.width) %
        size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.14).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / (compactStrip ? 0.22 : 0.30)).clamp(
      0.0,
      1.0,
    );
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final twinkle = 0.72 + 0.28 * math.sin(t * 1.4 + seedPhase * 1.7);
    final baseAlpha = (0.24 + depth * 0.44) * edgeFade * twinkle * opacityScale;
    final radius =
        (compactStrip ? 1.25 : 1.5) + depth * (compactStrip ? 1.85 : 2.6);

    fillPaint.color = const Color(0xFFE6F6FF).withValues(alpha: baseAlpha * 0.30);
    canvas.drawCircle(Offset(x, y), radius * 2.1, fillPaint);

    if (depth >= 0.9 && i % 2 == 0) {
      final rot = t * 0.35 + seedPhase;
      crystalPaint
        ..color = Colors.white.withValues(
          alpha: (baseAlpha * 0.92).clamp(0.0, 1.0),
        )
        ..strokeWidth = compactStrip ? 0.75 : 0.95;
      final arm = radius * 1.35;
      for (var k = 0; k < 3; k++) {
        final angle = rot + k * (math.pi / 3.0);
        final dx = math.cos(angle) * arm;
        final dy = math.sin(angle) * arm;
        canvas.drawLine(
          Offset(x - dx, y - dy),
          Offset(x + dx, y + dy),
          crystalPaint,
        );
      }
    } else {
      fillPaint.color = Colors.white.withValues(alpha: baseAlpha.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(x, y), radius, fillPaint);
    }
  }
}

void _paintNewYearStardust(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  const palette = <Color>[
    Color(0xFFFFE599),
    Color(0xFFFFD166),
    Color(0xFFFFF6D6),
    Color(0xFFE8C5FF),
  ];
  _paintPatrioticSparks(
    canvas,
    size,
    t,
    count,
    opacityScale,
    palette,
    compactStrip: compactStrip,
  );
}

void _paintPatrioticSparks(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale,
  List<Color> palette, {
  required bool compactStrip,
}) {
  final fillPaint = Paint()..style = PaintingStyle.fill;
  final glintPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 41 + 3);
    final seedY = _hash(i * 67 + 19);
    final seedPhase = _hash(i * 89 + 5) * math.pi * 2.0;

    final speed = (compactStrip ? 0.14 : 0.055) * (0.6 + depth * 0.8);
    final yNorm = 1.0 - ((seedY + t * speed) % 1.0);
    final sway = math.sin(t * (0.55 + depth * 0.35) + seedPhase) * 12.0;
    final x = ((seedX * size.width) + sway + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.18).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / 0.22).clamp(0.0, 1.0);
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final twinkle = 0.48 + 0.52 * (0.5 + 0.5 * math.sin(t * 2.5 + seedPhase));
    final alpha = (0.28 + depth * 0.46) * edgeFade * twinkle * opacityScale;
    final color = palette[i % palette.length];
    final r = (compactStrip ? 1.1 : 1.45) + depth * 2.0;

    fillPaint.color = color.withValues(alpha: alpha * 0.28);
    canvas.drawCircle(Offset(x, y), r * 2.5, fillPaint);

    if (depth >= 0.9 && i % 2 == 0) {
      final arm = r * 2.25 * twinkle;
      glintPaint
        ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0))
        ..strokeWidth = 0.95;
      canvas.drawLine(Offset(x - arm, y), Offset(x + arm, y), glintPaint);
      canvas.drawLine(Offset(x, y - arm), Offset(x, y + arm), glintPaint);
    } else {
      fillPaint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(x, y), r, fillPaint);
    }
  }
}

void _paintDiaMuertosPetals(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final paint = Paint()..style = PaintingStyle.fill;
  const petalColors = <Color>[
    Color(0xFFFF9F1C),
    Color(0xFFFFB703),
    Color(0xFFFB5607),
    Color(0xFFA855F7),
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 47 + 13);
    final seedY = _hash(i * 59 + 31);
    final seedPhase = _hash(i * 79 + 17) * math.pi * 2.0;
    final isCandleMote = i % 4 == 3;

    final speed = (compactStrip ? 0.13 : 0.052) * (0.55 + depth * 0.75);
    final yNorm = isCandleMote
        ? 1.0 - ((seedY + t * speed * 0.85) % 1.0)
        : (seedY + t * speed) % 1.0;
    final drift =
        math.sin(t * (0.65 + depth * 0.3) + seedPhase) *
        (compactStrip ? 14.0 : 24.0);
    final x = ((seedX * size.width) + drift + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.14).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / (compactStrip ? 0.22 : 0.28)).clamp(
      0.0,
      1.0,
    );
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final color = petalColors[i % petalColors.length];
    final alpha = (0.28 + depth * 0.42) * edgeFade * opacityScale;

    if (isCandleMote) {
      final glowR = (compactStrip ? 2.2 : 3.2) + depth * 2.6;
      final flicker = 0.65 + 0.35 * math.sin(t * 2.8 + seedPhase);
      paint.color = color.withValues(alpha: alpha * 0.26 * flicker);
      canvas.drawCircle(Offset(x, y), glowR * 2.2, paint);
      paint.color = color.withValues(alpha: alpha * 0.82 * flicker);
      canvas.drawCircle(Offset(x, y), glowR * 0.75, paint);
    } else {
      final rx = (compactStrip ? 2.6 : 3.6) + depth * 2.6;
      final ry = rx * (0.48 + 0.22 * math.sin(t * 1.6 + seedPhase));
      final angle = t * (0.7 + depth * 0.5) + seedPhase;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle);
      paint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
        paint,
      );
      canvas.restore();
    }
  }
}

void _paintHalloweenMist(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final paint = Paint()..style = PaintingStyle.fill;
  const palette = <Color>[
    Color(0xFFA855F7), // Mystical violet
    Color(0xFF7C3AED), // Deep amethyst
    Color(0xFFF97316), // Lantern ember orange
    Color(0xFFC084FC), // Soft wisp lilac
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 31 + 19);
    final seedY = _hash(i * 61 + 11);
    final seedPhase = _hash(i * 73 + 23) * math.pi * 2.0;

    final speed = (compactStrip ? 0.11 : 0.044) * (0.55 + depth * 0.75);
    final yNorm = 1.0 - ((seedY + t * speed) % 1.0);
    final sway = math.sin(t * 0.5 + seedPhase) * (compactStrip ? 14.0 : 22.0);
    final x = ((seedX * size.width) + sway + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.18).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / 0.24).clamp(0.0, 1.0);
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final pulse = 0.62 + 0.38 * math.sin(t * 1.9 + seedPhase);
    final alpha = (0.24 + depth * 0.36) * edgeFade * pulse * opacityScale;
    final color = palette[i % palette.length];
    final r = (compactStrip ? 2.2 : 3.4) + depth * 4.0;

    paint.color = color.withValues(alpha: alpha * 0.28);
    canvas.drawCircle(Offset(x, y), r * 2.5, paint);
    paint.color = color.withValues(alpha: alpha * 0.78);
    canvas.drawCircle(Offset(x, y), r * 0.7, paint);
  }
}

void _paintAutumnLeaves(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final paint = Paint()..style = PaintingStyle.fill;
  const leafColors = <Color>[
    Color(0xFFD97706), // Warm amber
    Color(0xFFEA580C), // Burnt copper
    Color(0xFFB91C1C), // Maple crimson
    Color(0xFFF59E0B), // Golden ochre
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 53 + 7);
    final seedY = _hash(i * 43 + 29);
    final seedPhase = _hash(i * 83 + 13) * math.pi * 2.0;

    final speed = (compactStrip ? 0.13 : 0.048) * (0.55 + depth * 0.75);
    final yNorm = (seedY + t * speed) % 1.0;
    final drift =
        math.sin(t * (0.55 + depth * 0.3) + seedPhase) *
            (compactStrip ? 16.0 : 28.0) +
        t * (compactStrip ? 8.0 : 12.0);
    final x = ((seedX * size.width) + drift) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.14).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / (compactStrip ? 0.22 : 0.28)).clamp(
      0.0,
      1.0,
    );
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final color = leafColors[i % leafColors.length];
    final alpha = (0.28 + depth * 0.44) * edgeFade * opacityScale;
    final len = (compactStrip ? 3.2 : 4.6) + depth * 3.2;
    final width = len * (0.44 + 0.18 * math.sin(t * 1.4 + seedPhase));
    final angle = t * (0.65 + depth * 0.4) + seedPhase;

    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(angle);
    paint.color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
    final leafPath = Path()
      ..moveTo(-len, 0)
      ..quadraticBezierTo(0, -width * 1.25, len, 0)
      ..quadraticBezierTo(0, width * 1.25, -len, 0)
      ..close();
    canvas.drawPath(leafPath, paint);
    canvas.restore();
  }
}

void _paintValentineBokeh(
  Canvas canvas,
  Size size,
  double t,
  int count,
  double opacityScale, {
  required bool compactStrip,
}) {
  final paint = Paint()..style = PaintingStyle.fill;
  const palette = <Color>[
    Color(0xFFFF6B9D),
    Color(0xFFFF9EBB),
    Color(0xFFF43F5E),
    Color(0xFFFFD6E0),
  ];

  for (var i = 0; i < count; i++) {
    final depth = (i % 3) / 2.0;
    final seedX = _hash(i * 43 + 9);
    final seedY = _hash(i * 61 + 23);
    final seedPhase = _hash(i * 83 + 11) * math.pi * 2.0;

    final speed = (compactStrip ? 0.11 : 0.042) * (0.55 + depth * 0.7);
    final yNorm = 1.0 - ((seedY + t * speed) % 1.0);
    final sway = math.sin(t * 0.45 + seedPhase) * 14.0;
    final x = ((seedX * size.width) + sway + size.width) % size.width;
    final y = yNorm * size.height;

    final topFade = (yNorm / 0.18).clamp(0.0, 1.0);
    final bottomFade = ((1.0 - yNorm) / 0.24).clamp(0.0, 1.0);
    final edgeFade = topFade * bottomFade;
    if (edgeFade <= 0.01) continue;

    final pulse = 0.72 + 0.28 * math.sin(t * 1.2 + seedPhase);
    final alpha = (0.20 + depth * 0.30) * edgeFade * pulse * opacityScale;
    final color = palette[i % palette.length];
    final r = (compactStrip ? 2.4 : 3.8) + depth * (compactStrip ? 2.8 : 5.2);

    paint.color = color.withValues(alpha: alpha * 0.32);
    canvas.drawCircle(Offset(x, y), r * 2.1, paint);
    paint.color = color.withValues(alpha: alpha * 0.85);
    canvas.drawCircle(Offset(x, y), r * 0.82, paint);
  }
}

double _hash(int n) {
  final x = math.sin(n * 12.9898 + 78.233) * 43758.5453;
  return x - x.floorToDouble();
}

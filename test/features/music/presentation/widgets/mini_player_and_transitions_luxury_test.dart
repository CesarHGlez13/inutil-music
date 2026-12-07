import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inutil_music/core/theme/inutix_seasonal_theme.dart';
import 'package:inutil_music/features/music/presentation/providers/music_providers.dart';
import 'package:inutil_music/features/music/presentation/widgets/player_visual_backdrop_engines.dart';

PlayerVisualBackdropRequest _buildBackdropRequest({
  required String trackIdentity,
  required PlayerVisualTransitionStyle style,
  int direction = 1,
}) {
  return PlayerVisualBackdropRequest(
    engineKind: PlayerVisualEngineKind.hdCover,
    trackIdentity: trackIdentity,
    artworkSource: null,
    artworkFallbackSource: null,
    isResolvingArtwork: false,
    videoUrl: null,
    isResolvingVideo: false,
    videoStartOffset: Duration.zero,
    videoDurationHint: const Duration(seconds: 8),
    isPlaying: true,
    isLoadingAudio: false,
    motionAllowed: true,
    accentColor: const Color(0xFF4FC3F7),
    secondaryAccentColor: const Color(0xFFE040FB),
    transitionStyle: style,
    trackTransitionsEnabled: true,
    disableAnimations: false,
    transitionDirection: direction,
  );
}

void main() {
  test('MiniPlayerEffectStyle round-trips all 10 styles via code/fromCode', () {
    expect(MiniPlayerEffectStyle.values.length, 10);
    for (final style in MiniPlayerEffectStyle.values) {
      expect(MiniPlayerEffectStyle.fromCode(style.code), style);
    }
    expect(MiniPlayerEffectStyle.fromCode('liquidSilk'), MiniPlayerEffectStyle.liquidSilk);
    expect(MiniPlayerEffectStyle.fromCode('starlight'), MiniPlayerEffectStyle.starlight);
    expect(MiniPlayerEffectStyle.fromCode('prismGlow'), MiniPlayerEffectStyle.prismGlow);
    expect(MiniPlayerEffectStyle.fromCode('heartbeat'), MiniPlayerEffectStyle.heartbeat);
    expect(MiniPlayerEffectStyle.fromCode('snowfall'), MiniPlayerEffectStyle.snowfall);
    expect(MiniPlayerEffectStyle.fromCode('unknown_code'), MiniPlayerEffectStyle.starlight);
  });

  test('SeasonalEffectMode resolves global and regional MX/US/LATAM calendar dates accurately', () {
    expect(SeasonalEffectMode.values.length, 19);
    for (final mode in SeasonalEffectMode.values) {
      expect(SeasonalEffectMode.fromCode(mode.code), mode);
    }
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.halloween, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.halloweenMist,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.usIndependence, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.usIndependence,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.usMemorial, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.usMemorial,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.juneteenth, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.juneteenth,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.easter, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.easter,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.threeKings, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.threeKings,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.carnival, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.carnival,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.stPatricks, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.stPatricks,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.spring, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.spring,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.mothersDay, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.mothersDay,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.velitas, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.velitas,
    );

    // Global dates
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 6), countryCode: 'MX'),
      ActiveSeasonalTheme.christmas,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 31), countryCode: 'US'),
      ActiveSeasonalTheme.newYear,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2027, 1, 1), countryCode: 'CO'),
      ActiveSeasonalTheme.newYear,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 14), countryCode: 'MX'),
      ActiveSeasonalTheme.valentine,
    );

    // Strict country exclusivity checks:
    // 1. Día de Reyes (Jan 6): MX & Hispanic LATAM only, NOT US/BR
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 1, 6), countryCode: 'MX'), ActiveSeasonalTheme.threeKings);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 1, 6), countryCode: 'CO'), ActiveSeasonalTheme.threeKings);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 1, 6), countryCode: 'US'), ActiveSeasonalTheme.christmas);

    // 2. St. Patrick's Day (Mar 17): US ONLY
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 3, 17), countryCode: 'US'), ActiveSeasonalTheme.stPatricks);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 3, 17), countryCode: 'MX'), ActiveSeasonalTheme.none);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 3, 17), countryCode: 'CO'), ActiveSeasonalTheme.none);

    // 3. Movable Carnival (Easter 2026 = Apr 5 -> Carnival Sat..Tue = Feb 14..17)
    expect(easterSunday(2026), DateTime(2026, 4, 5));
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 16), countryCode: 'BR'), ActiveSeasonalTheme.carnival);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 16), countryCode: 'AR'), ActiveSeasonalTheme.carnival);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 16), countryCode: 'CO'), ActiveSeasonalTheme.carnival);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 16), countryCode: 'US'), ActiveSeasonalTheme.none);

    // 4. Brazil Dia dos Namorados (Jun 12) vs Colombia Amor y Amistad (3rd Sat Sep)
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 6, 12), countryCode: 'BR'), ActiveSeasonalTheme.valentine);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 6, 12), countryCode: 'MX'), ActiveSeasonalTheme.none);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 19), countryCode: 'CO'), ActiveSeasonalTheme.valentine);

    // 5. Mother's Day exact official dates per country
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 5, 10), countryCode: 'MX'), ActiveSeasonalTheme.mothersDay);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 5, 10), countryCode: 'US'), ActiveSeasonalTheme.mothersDay); // 2nd Sun May 2026 = May 10
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 10, 18), countryCode: 'AR'), ActiveSeasonalTheme.mothersDay); // 3rd Sun Oct 2026 = Oct 18
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 10, 18), countryCode: 'MX'), ActiveSeasonalTheme.none);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 8, 15), countryCode: 'CR'), ActiveSeasonalTheme.mothersDay);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 8), countryCode: 'PA'), ActiveSeasonalTheme.mothersDay);

    // 6. Colombia Día de las Velitas (Dec 7–8): CO ONLY
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 7), countryCode: 'CO'), ActiveSeasonalTheme.velitas);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 7), countryCode: 'MX'), ActiveSeasonalTheme.christmas);

    // 7. Spring Equinox: Northern Hemisphere Mar 21 vs Southern Hemisphere Sep 21
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 3, 21), countryCode: 'MX'), ActiveSeasonalTheme.spring);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 3, 21), countryCode: 'US'), ActiveSeasonalTheme.spring);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 3, 21), countryCode: 'AR'), ActiveSeasonalTheme.none);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 21), countryCode: 'AR'), ActiveSeasonalTheme.spring);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 21), countryCode: 'MX'), ActiveSeasonalTheme.none);

    // Mexico regional civic & cultural holidays
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 24), countryCode: 'MX'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 5, 5), countryCode: 'MX'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 15), countryCode: 'MX'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 16), countryCode: 'MX'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 20), countryCode: 'MX'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 2), countryCode: 'MX'), ActiveSeasonalTheme.halloweenDiaMuertos);

    // Cinco de Mayo in US uses Mexico's tricolor palette!
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 5, 5), countryCode: 'US'), ActiveSeasonalTheme.patriotic);
    expect(resolvePatrioticPaletteCountryCode(countryCode: 'US', now: DateTime(2026, 5, 5)), 'MX');
    expect(resolvePatrioticPaletteCountryCode(countryCode: 'US', now: DateTime(2026, 7, 4)), 'US');

    // United States regional holidays (4th of July Statue of Liberty, Memorial/Veterans, Juneteenth, Easter, Thanksgiving, en_US Halloween vs es_US Día de Muertos)
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 4), countryCode: 'US', languageCode: 'en'),
      ActiveSeasonalTheme.usIndependence,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 4), countryCode: 'MX'),
      ActiveSeasonalTheme.none,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 5, 25), countryCode: 'US'),
      ActiveSeasonalTheme.usMemorial,
    ); // Last Monday of May 2026 = May 25
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 11), countryCode: 'US'),
      ActiveSeasonalTheme.usMemorial,
    ); // Veterans Day
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 11), countryCode: 'MX'),
      ActiveSeasonalTheme.none,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 6, 19), countryCode: 'US'),
      ActiveSeasonalTheme.juneteenth,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 6, 19), countryCode: 'MX'),
      ActiveSeasonalTheme.none,
    );
    expect(kShowSeasonalQaPreviewStudio, isFalse);
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 4, 5), countryCode: 'US'),
      ActiveSeasonalTheme.easter,
    ); // Easter Sunday 2026 = Apr 5
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 4, 5), countryCode: 'MX'),
      ActiveSeasonalTheme.easter,
    ); // Easter Sunday also triggers across MX & LATAM
    expect(usThanksgivingDay(2026), 26); // 4th Thursday of Nov 2026 = Nov 26
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 26), countryCode: 'US', languageCode: 'en'),
      ActiveSeasonalTheme.autumn,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 10, 31), countryCode: 'US', languageCode: 'en'),
      ActiveSeasonalTheme.halloweenMist,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 2), countryCode: 'US', languageCode: 'en'),
      ActiveSeasonalTheme.none,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 2), countryCode: 'US', languageCode: 'es'),
      ActiveSeasonalTheme.halloweenDiaMuertos,
    );

    // LATAM regional Independence / Fiestas Patrias
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 20), countryCode: 'CO'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 8, 7), countryCode: 'CO'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 6, 20), countryCode: 'AR'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 9), countryCode: 'AR'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 18), countryCode: 'CL'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 28), countryCode: 'PE'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 7), countryCode: 'BR'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 9, 15), countryCode: 'GT'), ActiveSeasonalTheme.patriotic);
    expect(resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 3), countryCode: 'PA'), ActiveSeasonalTheme.patriotic);

    // Manual overrides and off
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 15), countryCode: 'MX'),
      ActiveSeasonalTheme.none,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.off, now: DateTime(2026, 12, 25), countryCode: 'MX'),
      ActiveSeasonalTheme.none,
    );

    // Celebratory Home greetings on iconic dates only
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 9, 15), countryCode: 'MX', spanish: true, firstName: 'Humberto'),
      '¡Viva México, Humberto!',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 1, 6), countryCode: 'MX', spanish: true, firstName: 'Humberto'),
      '¡Feliz Día de Reyes, Humberto!',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 12, 7), countryCode: 'CO', spanish: true, firstName: 'Humberto'),
      '¡Feliz Día de las Velitas, Humberto!',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 3, 17), countryCode: 'US', spanish: false, firstName: 'Humberto'),
      "Happy St. Patrick's Day, Humberto",
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 5, 10), countryCode: 'MX', spanish: true, firstName: 'Humberto'),
      'Día de las Madres · Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 11, 2), countryCode: 'MX', spanish: true, firstName: 'Humberto'),
      'Día de Muertos · Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 6, 19), countryCode: 'US', spanish: false, firstName: 'Humberto'),
      'Happy Juneteenth, Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 5, 25), countryCode: 'US', spanish: false, firstName: 'Humberto'),
      'Memorial Day · Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 4, 5), countryCode: 'US', spanish: false, firstName: 'Humberto'),
      'Happy Easter, Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 7, 4), countryCode: 'US', spanish: false, firstName: 'Humberto'),
      'Happy 4th of July, Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 11, 26), countryCode: 'US', spanish: false, firstName: 'Humberto'),
      'Happy Thanksgiving, Humberto',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 12, 25), countryCode: 'MX', spanish: true, firstName: 'Humberto'),
      '¡Feliz Navidad, Humberto!',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 7, 20), countryCode: 'CO', spanish: true, firstName: 'Humberto'),
      '¡Feliz 20 de Julio, Humberto!',
    );
    expect(
      resolveSeasonalGreeting(now: DateTime(2026, 7, 15), countryCode: 'MX', spanish: true, firstName: 'Humberto'),
      isNull,
    );
    // Country palettes always return 3 refined colors
    for (final cc in ['MX', 'US', 'CO', 'AR', 'CL', 'PE', 'BR', 'GT', 'BO', 'ZZ']) {
      expect(regionalPatrioticPalette(cc).length, 3);
    }
  });

  testWidgets('InutixSeasonalOverlay paints all 17 active themes across all 3 surface variants cleanly', (tester) async {
    final activeThemes = ActiveSeasonalTheme.values
        .where((t) => t != ActiveSeasonalTheme.none)
        .toList();
    expect(activeThemes.length, 17);
    for (final theme in activeThemes) {
      for (final variant in SeasonalSurfaceVariant.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 390,
              height: 200,
              child: InutixSeasonalOverlay(
                theme: theme,
                variant: variant,
                countryCode: 'MX',
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
    'InutixSeasonalOverlay still renders when OS reports disableAnimations=true (Xiaomi 0x scale)',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(390, 200),
              disableAnimations: true,
            ),
            child: SizedBox(
              width: 390,
              height: 175,
              child: InutixSeasonalOverlay(
                theme: ActiveSeasonalTheme.christmas,
                variant: SeasonalSurfaceVariant.homeHeader,
                countryCode: 'MX',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(InutixSeasonalOverlay),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('paintSeasonalParticles renders multi-phase physics and landmarks cleanly for all 17 active themes', () {
    final activeThemes = ActiveSeasonalTheme.values
        .where((t) => t != ActiveSeasonalTheme.none)
        .toList();
    for (final theme in activeThemes) {
      for (final compact in [false, true]) {
        final size = compact ? const Size(360, 56) : const Size(390, 175);
        for (final cc in ['MX', 'US', 'BR', 'AR', 'PE', 'CO']) {
          for (final t in [0.0, 0.35, 1.1, 2.4, 3.9]) {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder);
            paintSeasonalParticles(
              canvas: canvas,
              size: size,
              theme: theme,
              elapsedSeconds: t,
              particleCount: compact ? 14 : 26,
              countryCode: cc,
              compactStrip: compact,
            );
            final picture = recorder.endRecording();
            picture.dispose();
          }
        }
      }
    }
  });

  test('PlayerVisualTransitionStyle round-trips all 6 styles via code/fromCode', () {
    expect(PlayerVisualTransitionStyle.values.length, 6);
    for (final style in PlayerVisualTransitionStyle.values) {
      expect(PlayerVisualTransitionStyle.fromCode(style.code), style);
    }
    expect(PlayerVisualTransitionStyle.fromCode('spatial_flip'), PlayerVisualTransitionStyle.spatialFlip);
    expect(PlayerVisualTransitionStyle.fromCode('cinematic_zoom'), PlayerVisualTransitionStyle.cinematicZoom);
    expect(PlayerVisualTransitionStyle.fromCode('deck_lift'), PlayerVisualTransitionStyle.deckLift);
    expect(PlayerVisualTransitionStyle.fromCode('prism_sweep'), PlayerVisualTransitionStyle.prismSweep);
    expect(PlayerVisualTransitionStyle.fromCode('unknown_code'), PlayerVisualTransitionStyle.deckLift);
  });

  testWidgets(
    'PlayerVisualBackdropStage animates smoothly across all 6 transition styles forward and reverse',
    (tester) async {
      for (final style in PlayerVisualTransitionStyle.values) {
        for (final direction in [1, -1]) {
          await tester.pumpWidget(
            MaterialApp(
              home: SizedBox(
                width: 390,
                height: 844,
                child: PlayerVisualBackdropStage(
                  request: _buildBackdropRequest(
                    trackIdentity: 'track-a-${style.code}-$direction',
                    style: style,
                    direction: direction,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));

          // Trigger track transition A -> B
          await tester.pumpWidget(
            MaterialApp(
              home: SizedBox(
                width: 390,
                height: 844,
                child: PlayerVisualBackdropStage(
                  request: _buildBackdropRequest(
                    trackIdentity: 'track-b-${style.code}-$direction',
                    style: style,
                    direction: direction,
                  ),
                ),
              ),
            ),
          );

          // Sample mid-transition and settled frames without layout or matrix errors
          await tester.pump(const Duration(milliseconds: 60));
          await tester.pump(const Duration(milliseconds: 140));
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}

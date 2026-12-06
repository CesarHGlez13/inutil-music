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
    expect(MiniPlayerEffectStyle.fromCode('unknown_code'), MiniPlayerEffectStyle.spectrum);
  });

  test('SeasonalEffectMode resolves calendar dates and manual overrides accurately', () {
    for (final mode in SeasonalEffectMode.values) {
      expect(SeasonalEffectMode.fromCode(mode.code), mode);
    }
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 6)),
      ActiveSeasonalTheme.christmas,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 12, 31)),
      ActiveSeasonalTheme.newYear,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2027, 1, 1)),
      ActiveSeasonalTheme.newYear,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 10, 31)),
      ActiveSeasonalTheme.halloweenDiaMuertos,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 11, 2)),
      ActiveSeasonalTheme.halloweenDiaMuertos,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 2, 14)),
      ActiveSeasonalTheme.valentine,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.auto, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.none,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.off, now: DateTime(2026, 12, 25)),
      ActiveSeasonalTheme.none,
    );
    expect(
      resolveActiveSeasonalTheme(SeasonalEffectMode.halloweenDiaMuertos, now: DateTime(2026, 7, 15)),
      ActiveSeasonalTheme.halloweenDiaMuertos,
    );
  });

  testWidgets('InutixSeasonalOverlay paints all 4 themes across all 3 surface variants cleanly', (tester) async {
    for (final theme in [
      ActiveSeasonalTheme.christmas,
      ActiveSeasonalTheme.newYear,
      ActiveSeasonalTheme.halloweenDiaMuertos,
      ActiveSeasonalTheme.valentine,
    ]) {
      for (final variant in SeasonalSurfaceVariant.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 390,
              height: 200,
              child: InutixSeasonalOverlay(
                theme: theme,
                variant: variant,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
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
    expect(PlayerVisualTransitionStyle.fromCode('unknown_code'), PlayerVisualTransitionStyle.blurMorph);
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

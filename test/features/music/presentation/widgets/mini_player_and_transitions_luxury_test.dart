import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  test('MiniPlayerEffectStyle round-trips all 9 styles via code/fromCode', () {
    expect(MiniPlayerEffectStyle.values.length, 9);
    for (final style in MiniPlayerEffectStyle.values) {
      expect(MiniPlayerEffectStyle.fromCode(style.code), style);
    }
    expect(MiniPlayerEffectStyle.fromCode('liquidSilk'), MiniPlayerEffectStyle.liquidSilk);
    expect(MiniPlayerEffectStyle.fromCode('starlight'), MiniPlayerEffectStyle.starlight);
    expect(MiniPlayerEffectStyle.fromCode('prismGlow'), MiniPlayerEffectStyle.prismGlow);
    expect(MiniPlayerEffectStyle.fromCode('heartbeat'), MiniPlayerEffectStyle.heartbeat);
    expect(MiniPlayerEffectStyle.fromCode('unknown_code'), MiniPlayerEffectStyle.spectrum);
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

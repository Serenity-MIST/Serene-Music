// R7: playlist, mix and collection pages get the same collapsing top bar as albums, so
// Back and More never float over song rows with nothing behind them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/motion/collapsing_header.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';

import 'fakes.dart';

void main() {
  final many = [for (var i = 0; i < 40; i++) track('t$i', 'Song number $i')];

  Finder bar() => find.byKey(const ValueKey('collapsing-bar'));
  Finder titleInBar() => find.descendant(of: bar(), matching: find.text('Low tide mornings'));
  LinearGradient fill(WidgetTester t) =>
      (t.widget<DecoratedBox>(find.byKey(const ValueKey('collapsing-bar-fill'))).decoration as BoxDecoration).gradient as LinearGradient;
  double washAlpha(WidgetTester t) => fill(t).colors.first.a;
  double circleAlpha(WidgetTester t) =>
      t.widget<PressableSurface>(find.descendant(of: bar(), matching: find.byType(PressableSurface)).first).color.a;

  group('collapsing top bar on collection pages', () {
    testWidgets('playlist: clear and untitled at the top, solid with the title after scrolling', (tester) async {
      await pumpBrowse(tester, const PlaylistPageView('p1'), data: FakeData(tracks: many));
      expect(find.byType(CollapsingBar), findsOneWidget);
      expect(titleInBar(), findsNothing); // the big title is on the page, the bar's copy not built yet
      expect(washAlpha(tester), 0);
      expect(circleAlpha(tester), SereneColors.fill.a);
      for (var i = 0; i < 5; i++) {
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(titleInBar(), findsOneWidget);
      expect(washAlpha(tester), 1); // a solid bar behind the buttons
      // The page's own colour (not the ground), a soft lower edge, icons without circles.
      expect(fill(tester).colors.first, isNot(SereneColors.ground));
      expect(fill(tester).colors.last.a, 0);
      expect(circleAlpha(tester), 0);
    });

    testWidgets('Liked songs: solid bar with the title after scrolling', (tester) async {
      await pumpBrowse(tester, const LikedSongsPage(), data: FakeData(tracks: many));
      expect(find.byType(CollapsingBar), findsOneWidget);
      expect(washAlpha(tester), 0);
      for (var i = 0; i < 5; i++) {
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.descendant(of: bar(), matching: find.text('Liked Songs')), findsOneWidget);
      expect(washAlpha(tester), 1);
    });

    testWidgets('mix page has the bar too', (tester) async {
      await pumpBrowse(tester, const MixPageView('m1'), data: FakeData(tracks: many, mixes: [mix('m1', 'Daily Mix 1', MixKind.daily)]));
      expect(find.byType(CollapsingBar), findsOneWidget);
    });
  });
}

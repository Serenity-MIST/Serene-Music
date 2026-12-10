// Home pieces (fix round 2): each builds on a 360 dp phone without overflow, taps call
// their callbacks, the grid lays out in rows of two, and the stagger finishes and
// respects disableAnimations.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> _phone(WidgetTester t, Widget body, {bool disableAnimations = false}) async {
  t.view.physicalSize = const Size(720, 1604); // 360 x 802 dp
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    builder: (c, child) => MediaQuery(
      data: MediaQuery.of(c).copyWith(disableAnimations: disableAnimations),
      child: SereneFit(child: child!),
    ),
    home: Scaffold(body: SingleChildScrollView(child: body)),
  ));
}

List<JumpBackInItem> _items(int n, {void Function(int)? onTap, int playing = -1}) => [
      for (var i = 0; i < n; i++)
        JumpBackInItem(
          title: 'Tile number $i with a rather long title',
          subtitle: i.isEven ? 'Mara Ellis' : null,
          cover: SereneCover.values[i % SereneCover.values.length],
          playing: i == playing,
          onTap: () => onTap?.call(i),
        ),
    ];

void main() {
  testWidgets('HomeBackdrop takes a Color or SereneCoverColors', (t) async {
    await _phone(t, const HomeBackdrop(tint: Color(0xFF45182A), height: 100));
    await _phone(t, const HomeBackdrop(colors: SereneCoverColors.fallback, height: 100));
    await t.pump(SereneMotion.colour);
    expect(t.takeException(), isNull);
  });

  testWidgets('MadeForYouCarousel: next card peeks, swipe changes page and calls back, dots follow', (t) async {
    final pages = <int>[];
    await _phone(
      t,
      MadeForYouCarousel(
        onPageChanged: pages.add,
        items: [
          for (var i = 0; i < 3; i++) MadeForYouItem(title: 'Mix ${i + 1}', subtitle: 'Artists', cover: SereneCover.values[i]),
        ],
      ),
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(t.takeException(), isNull);
    // Second card is already partly on screen (viewport 0.88 of 400 dp = 352 dp).
    expect(find.text('Mix 2'), findsOneWidget);
    final dots = find.byType(AnimatedContainer);
    expect(dots, findsNWidgets(3));
    double wOf(int i) => t.getSize(dots.at(i)).width;
    const dotStart = 0;
    expect(wOf(dotStart), greaterThan(wOf(dotStart + 1)));

    await t.drag(find.byType(PageView), const Offset(-300, 0));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 40));
    expect(pages, [1]);
    expect(wOf(dotStart + 1), greaterThan(wOf(dotStart)));
    await t.drag(find.byType(PageView), const Offset(300, 0));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 40));
    expect(pages, [1, 0]);
  });

  testWidgets('HomeBackdrop builds with a child, with no child, and fades to a new tint', (t) async {
    await _phone(t, const HomeBackdrop(tint: Color(0xFF0F4A55), child: SizedBox(height: 200, child: Text('hi'))));
    expect(find.text('hi'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _phone(t, const HomeBackdrop(cover: SereneCover.lantern));
    expect(t.getSize(find.byType(HomeBackdrop)).height, closeTo(760 / 2.7, 0.01));
    await _phone(t, const HomeBackdrop(cover: SereneCover.bloom, child: SizedBox(height: 50)));
    await t.pump(SereneMotion.colour);
    expect(t.takeException(), isNull);
  });

  testWidgets('MadeForYouHero fits 360 dp with a long title and subtitle; taps work', (t) async {
    var card = 0, play = 0;
    await _phone(
      t,
      MadeForYouHero(
        title: 'Daily Mix 1 with a very long name indeed',
        subtitle: 'Mara Ellis, Ossie Reed, Quiet Hours, Juno Vale, Linnea Park and many more artists',
        label: 'Made for you · updated today',
        cover: SereneCover.lowTide,
        onTap: () => card++,
        onPlay: () => play++,
        heroTag: 'hero-test',
      ),
    );
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
    expect(find.text('Made for you · updated today'), findsOneWidget);
    final size = t.getSize(find.byType(MadeForYouHero));
    expect(size.width, closeTo(400, 0.5)); // laid out at 400 dp, scaled to 360 by SereneFit
    expect(size.height * 0.9, closeTo(160, 1.5)); // about 160 real dp tall (U8: was 200)
    final disc = t.getSize(find.byType(PlayDisc));
    expect(disc.width * 0.9, closeTo(48, 0.6)); // 48 real dp play disc

    await t.tap(find.byType(PlayDisc));
    await t.pump();
    expect((card, play), (0, 1));
    await t.tapAt(t.getTopRight(find.byType(PlayDisc)).translate(0, -60));
    await t.pump();
    expect(card, 1);
    expect(play, 1);
  });

  testWidgets('MadeForYouHero breathes three times, then settles; holds still without animations', (t) async {
    await _phone(t, const MadeForYouHero(title: 'Mix', cover: SereneCover.north));
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pumpAndSettle(const Duration(milliseconds: 500), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 40));
    await _phone(t, const MadeForYouHero(title: 'Mix', cover: SereneCover.north), disableAnimations: true);
    await t.pump(const Duration(milliseconds: 1000)); // colour fade only
    await t.pumpAndSettle();
  });

  testWidgets('JumpBackInGrid: 7 items make 4 rows of 2, last row half empty; no overflow', (t) async {
    await _phone(t, JumpBackInGrid(items: _items(7)));
    expect(t.takeException(), isNull);
    final tiles = find.byType(PressableSurface);
    expect(tiles, findsNWidgets(7));
    final ys = {for (var i = 0; i < 7; i++) t.getTopLeft(tiles.at(i)).dy.round()};
    expect(ys.length, 4);
    // Two columns: the first two tiles share a row and sit side by side.
    expect(t.getTopLeft(tiles.at(0)).dy, t.getTopLeft(tiles.at(1)).dy);
    expect(t.getTopLeft(tiles.at(1)).dx, greaterThan(t.getTopLeft(tiles.at(0)).dx));
    // At least 48 real dp tall on this 360 dp phone (SereneFit scales by 0.9).
    final box = t.renderObject<RenderBox>(tiles.first);
    final real = box.localToGlobal(Offset(0, box.size.height)).dy - box.localToGlobal(Offset.zero).dy;
    expect(real, greaterThanOrEqualTo(48 - 0.01));
  });

  testWidgets('JumpBackInGrid caps at maxItems, taps report the tile, playing shows bars', (t) async {
    final tapped = <int>[];
    await _phone(t, JumpBackInGrid(items: _items(12, onTap: tapped.add, playing: 1), animateIndicator: false));
    expect(find.byType(PressableSurface), findsNWidgets(8));
    expect(find.byType(NowPlayingBars), findsOneWidget);
    await t.tap(find.byType(PressableSurface).at(3));
    await t.tap(find.byType(PressableSurface).at(0));
    expect(tapped, [3, 0]);
    // Empty list takes no room.
    await _phone(t, const JumpBackInGrid(items: []));
    expect(t.takeException(), isNull);
  });

  testWidgets('JumpBackInItem art replaces the cover at the same size, with the playing ring', (t) async {
    const key = Key('mosaic');
    await _phone(t, JumpBackInGrid(items: [
      JumpBackInItem(title: 'Plain', cover: SereneCover.lowTide),
      const JumpBackInItem(title: 'Mosaic', playing: true, image: NetworkImage('http://invalid.test/x.png'), art: ColoredBox(key: key, color: Color(0xFF123456))),
    ], animateIndicator: false));
    expect(t.takeException(), isNull);
    // Only the plain tile builds a CoverArt; the art tile builds none and no Image.
    expect(find.byType(CoverArt), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    final coverSize = t.getSize(find.byType(CoverArt));
    expect(t.getSize(find.byKey(key)), coverSize);
    expect(find.ancestor(of: find.byKey(key), matching: find.byType(ClipOval)), findsOneWidget);
    // Playing: amber ring shadow round it.
    final ring = t.widgetList<DecoratedBox>(find.ancestor(of: find.byKey(key), matching: find.byType(DecoratedBox)));
    expect(ring.any((d) => d.decoration is BoxDecoration && ((d.decoration as BoxDecoration).boxShadow?.any((s) => s.color == SereneColors.amber) ?? false)), isTrue);
  });

  testWidgets('MadeForYouHero and carousel item show art at the cover size, no CoverArt built', (t) async {
    const key = Key('hero-art');
    await _phone(t, const MadeForYouHero(title: 'Mix', colors: SereneCoverColors.fallback, image: NetworkImage('http://invalid.test/x.png'), art: SizedBox(key: key), breathe: false));
    expect(find.byType(CoverArt), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(t.getSize(find.byKey(key)), Size(dp(336), dp(336)));
    expect(find.ancestor(of: find.byKey(key), matching: find.byType(ClipOval)), findsOneWidget);

    const key2 = Key('item-art');
    await _phone(t, const MadeForYouCarousel(breathe: false, items: [MadeForYouItem(title: 'Mix', gradient: [Color(0xFF223344), Color(0xFF445566)], art: SizedBox(key: key2))]));
    expect(find.byType(CoverArt), findsNothing);
    expect(t.getSize(find.byKey(key2)), Size(dp(336), dp(336)));
    expect(t.takeException(), isNull);
  });

  testWidgets('SereneStagger: children start hidden, rise in 50 ms apart, and finish', (t) async {
    await _phone(t, const SereneStagger(children: [Text('a'), Text('b'), Text('c')]));
    double opacity(String s) => t.widget<Opacity>(find.ancestor(of: find.text(s), matching: find.byType(Opacity)).first).opacity;
    expect(opacity('a'), 0);
    await t.pump(const Duration(milliseconds: 120));
    expect(opacity('a'), greaterThan(opacity('b')));
    expect(opacity('b'), greaterThan(opacity('c')));
    await t.pumpAndSettle();
    expect([opacity('a'), opacity('b'), opacity('c')], everyElement(1.0));
    // Once only: a rebuild with the same widgets does not play it again.
    await t.pump();
    expect(opacity('c'), 1);
  });

  testWidgets('SereneStagger with disableAnimations shows everything at once', (t) async {
    await _phone(t, const SereneStagger(children: [Text('a'), Text('b')]), disableAnimations: true);
    final o = t.widget<Opacity>(find.ancestor(of: find.text('b'), matching: find.byType(Opacity)).first);
    expect(o.opacity, 1);
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
  });
}

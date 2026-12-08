import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/design/gallery.dart';

Widget _wrap(Widget child) => MaterialApp(theme: sereneTheme(), home: Scaffold(body: Center(child: child)));

void main() {
  testWidgets('gallery pumps and scrolls without errors', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: DesignGallery(animate: false)));
    await t.pump();
    for (var i = 0; i < 30; i++) {
      await t.drag(find.byType(ListView).first, const Offset(0, -500));
      await t.pump();
    }
    expect(t.takeException(), isNull);
  });

  group('TrackRow', () {
    testWidgets('plain shows title, artist, duration', (t) async {
      await t.pumpWidget(_wrap(const TrackRow(title: 'First Light', artist: 'Mara Ellis', duration: '3:48')));
      expect(find.text('First Light'), findsOneWidget);
      expect(find.text('Mara Ellis'), findsOneWidget);
      expect(find.text('3:48'), findsOneWidget);
      expect(find.byType(SereneDownloadMark), findsNothing);
      expect(find.byType(NowPlayingBars), findsNothing);
    });

    testWidgets('downloaded + liked show marks', (t) async {
      await t.pumpWidget(_wrap(const TrackRow(title: 'A', artist: 'B', downloaded: true, liked: true)));
      expect(find.byType(SereneDownloadMark), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.heartFilled), findsOneWidget);
    });

    testWidgets('now playing shows bars and amber title', (t) async {
      await t.pumpWidget(_wrap(const TrackRow(title: 'Drift Line', artist: 'B', duration: '4:12', nowPlaying: true, isPlayingAnimation: false)));
      expect(find.byType(NowPlayingBars), findsOneWidget);
      expect(find.text('4:12'), findsNothing);
      expect(t.widget<Text>(find.text('Drift Line')).style!.color, SereneColors.amber);
    });

    testWidgets('unavailable offline is dimmed to 35% and ignores taps', (t) async {
      var taps = 0;
      await t.pumpWidget(_wrap(TrackRow(title: 'Gone', artist: 'B', unavailableOffline: true, onTap: () => taps++)));
      final o = t.widget<Opacity>(find.ancestor(of: find.text('Gone'), matching: find.byType(Opacity)).first);
      expect(o.opacity, 0.35);
      await t.tap(find.text('Gone'));
      expect(taps, 0);
    });

    testWidgets('tap and more callbacks fire', (t) async {
      var taps = 0, more = 0;
      await t.pumpWidget(_wrap(TrackRow(title: 'Song', artist: 'B', onTap: () => taps++, onMore: () => more++)));
      await t.tap(find.text('Song'));
      await t.tap(find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.moreHorizontal));
      expect([taps, more], [1, 1]);
    });
  });

  testWidgets('old Material icons passed to shared widgets draw the mockup SVG', (t) async {
    await t.pumpWidget(_wrap(IconCircleButton(icon: Icons.search_rounded, onPressed: () {})));
    expect(find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.search), findsOneWidget);
    // The search icon is now a Lucide glyph (an Icon inside SereneIcon), not a Material one.
    expect(find.descendant(of: find.byType(SereneIcon), matching: find.byType(Icon)), findsOneWidget);
  });

  testWidgets('old cover gradients draw the exact painted cover', (t) async {
    expect(coverForGradient(SereneCovers.lantern), SereneCover.lantern);
    await t.pumpWidget(_wrap(const CoverArt(gradient: SereneCovers.bloom)));
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CoverPainter && (w.painter! as CoverPainter).cover == SereneCover.bloom), findsOneWidget);
    expect(find.byType(Icon), findsNothing, reason: 'no music-note placeholder on covers');
  });

  testWidgets('SereneFit lays the app out 400 dp wide on any phone', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3; // a 360 dp wide phone
    addTearDown(t.view.reset);
    late Size seen;
    await t.pumpWidget(MaterialApp(builder: (c, child) => SereneFit(child: child!), home: Builder(builder: (c) {
      seen = MediaQuery.sizeOf(c);
      return const SizedBox.expand();
    })));
    expect(seen.width, closeTo(400, 0.01));
    expect(seen.height, closeTo(780 / 0.9, 0.01));
  });

  test('px() keeps tracking in em', () {
    final s = SereneType.hero.px(72);
    expect(s.fontSize, closeTo(72 / 2.7, 1e-9));
    expect(s.letterSpacing, closeTo(72 / 2.7 * -0.03, 1e-9));
  });

  testWidgets('theme uses Inter and dark ground', (t) async {
    final th = sereneTheme();
    expect(th.brightness, Brightness.dark);
    expect(th.textTheme.bodyLarge!.fontFamily, 'Inter');
    expect(th.scaffoldBackgroundColor, SereneColors.ground);
    expect(th.colorScheme.primary, isNot(SereneColors.amber), reason: 'amber is never the Material primary');
  });

  testWidgets('settings widgets respond', (t) async {
    var on = false;
    await t.pumpWidget(_wrap(StatefulBuilder(builder: (c, set) => ToggleRow(title: 'Mono', value: on, onChanged: (v) => set(() => on = v)))));
    await t.tap(find.text('Mono'));
    expect(on, isTrue);
  });
}


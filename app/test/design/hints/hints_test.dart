// First-time hints: shows once, waits for the bloom and for holds, skips covered or
// off-screen targets, queues three at a time, skip all, semantics, layout, motion.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show RingSeek;

const _big = Size(360, 800);

Widget _app(Widget body, {double textScale = 1, bool reduced = false}) => MaterialApp(
      theme: sereneTheme(),
      builder: (c, w) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale), disableAnimations: reduced),
        child: SereneFit(child: w!),
      ),
      home: Scaffold(backgroundColor: SereneColors.ground, body: body),
    );

/// A tappable target of a known size.
Widget _btn(String id, {String? text, Key? key, double size = 56, HintSide side = HintSide.auto}) => SereneHintTarget(
      id: id,
      text: text ?? 'Tip for $id.',
      side: side,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: SizedBox(width: size, height: size, child: const ColoredBox(color: SereneColors.surface2)),
      ),
    );

Future<void> _settle(WidgetTester t) async {
  await t.pump(); // build
  await t.pump(SereneHints.settle + const Duration(milliseconds: 100)); // the calm wait, then it shows
  await t.pump(const Duration(milliseconds: 30));
  await t.pump(const Duration(milliseconds: 400)); // fade in
}

Future<void> _gotIt(WidgetTester t) async {
  await t.tap(find.text('Got it'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400)); // leave
}

void main() {
  late MemoryHintStore store;
  setUp(() {
    SereneHints.debugReset();
    store = MemoryHintStore();
    SereneHints.store = store;
    SereneBoot.finished.value = true;
  });
  tearDown(() {
    SereneHints.debugReset();
    SereneBoot.finished.value = true;
  });

  testWidgets('shows once: after "Got it" a rebuilt screen shows nothing; a fresh store shows it again', (t) async {
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    expect(find.text('Tip A.'), findsNothing); // not at once: a calm wait first
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    expect(await store.seen(), {'a'}); // marked at once, before "Got it"
    await _gotIt(t);
    expect(find.text('Tip A.'), findsNothing);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    expect(find.text('Tip A.'), findsNothing);

    // A fresh phone: it shows again.
    await t.pumpWidget(const SizedBox());
    SereneHints.store = MemoryHintStore();
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await _gotIt(t);
  });

  testWidgets('tapping the dim, the spotlight or going Back all count as "Got it"', (t) async {
    t.view.physicalSize = _big;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(Center(child: _btn('a', key: const Key('real'), text: 'Tip A.'))));
    await _settle(t);
    await t.tapAt(t.getCenter(find.byKey(const Key('real')), warnIfMissed: false)); // the spotlight
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Tip A.'), findsNothing);

    await t.pumpWidget(const SizedBox());
    SereneHints.store = MemoryHintStore();
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    await t.tapAt(const Offset(5, 5)); // the dim
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Tip A.'), findsNothing);

    await t.pumpWidget(const SizedBox());
    SereneHints.store = MemoryHintStore();
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await t.binding.handlePopRoute(); // system Back
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Tip A.'), findsNothing);
  });

  testWidgets('Back closes the hint, not the page under it', (t) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      theme: sereneTheme(),
      home: const Scaffold(body: Text('first')),
    ));
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: Center(child: _btn('a', text: 'Tip A.')))));
    await t.pumpAndSettle();
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Tip A.'), findsNothing);
    expect(find.text('first'), findsNothing); // still on the second page
    expect(find.byType(GestureDetector), findsWidgets);
  });

  testWidgets('not during the bloom: waits for SereneBoot.finished', (t) async {
    SereneBoot.finished.value = false;
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Tip A.'), findsNothing);
    expect(await store.seen(), isEmpty);
    SereneBoot.finished.value = true;
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await _gotIt(t);
  });

  testWidgets('held by onboarding: nothing while held, shows after release', (t) async {
    SereneHints.hold('onboarding');
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Tip A.'), findsNothing);
    SereneHints.release('onboarding');
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await _gotIt(t);
  });

  testWidgets('an off-screen or covered target is skipped and not marked seen', (t) async {
    t.view.physicalSize = _big;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(Stack(children: [
      Positioned(left: -40, top: 100, child: _btn('off', text: 'Off.')),
      Positioned(left: 100, top: 300, child: _btn('covered', text: 'Covered.')),
      Positioned.fill(top: 250, bottom: 250, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}, child: const ColoredBox(color: Colors.black26))),
    ])));
    await _settle(t);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Off.'), findsNothing);
    expect(find.text('Covered.'), findsNothing);
    expect(await store.seen(), isEmpty);
  });

  testWidgets('a target on a page that is not in front waits, then shows when it comes forward', (t) async {
    final hidden = ValueNotifier(true);
    await t.pumpWidget(_app(ValueListenableBuilder<bool>(
      valueListenable: hidden,
      builder: (_, h, _) => TickerMode(enabled: !h, child: Center(child: _btn('a', text: 'Tip A.'))),
    )));
    await _settle(t);
    expect(find.text('Tip A.'), findsNothing);
    expect(await store.seen(), isEmpty);
    hidden.value = false;
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await _gotIt(t);
  });

  testWidgets('the same id on many widgets: one hint, once', (t) async {
    await t.pumpWidget(_app(Column(children: [for (var i = 0; i < 4; i++) _btn('row', text: 'Row tip.')])));
    await _settle(t);
    expect(find.text('Row tip.'), findsOneWidget);
    await _gotIt(t);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Row tip.'), findsNothing);
  });

  testWidgets('queue: three in a row, the fourth waits for the next open', (t) async {
    Widget screen() => _app(Column(children: [for (final id in ['a', 'b', 'c', 'd']) _btn(id, text: 'Tip $id.')]));
    await t.pumpWidget(screen());
    await _settle(t);
    for (final id in ['a', 'b', 'c']) {
      expect(find.text('Tip $id.'), findsOneWidget, reason: id);
      expect(find.textContaining('Tip '), findsOneWidget); // one at a time
      await _gotIt(t);
      await t.pump(SereneHints.betweenHints + const Duration(milliseconds: 600));
    }
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Tip d.'), findsNothing);
    expect(await store.seen(), {'a', 'b', 'c'});

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(screen());
    await _settle(t);
    expect(find.text('Tip d.'), findsOneWidget);
    await _gotIt(t);
  });

  testWidgets('skip all: nothing more, even on new screens', (t) async {
    await t.pumpWidget(_app(Column(children: [_btn('a', text: 'Tip A.'), _btn('b', text: 'Tip B.')])));
    await _settle(t);
    await t.tap(find.text('Skip all tips'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(seconds: 3));
    expect(find.textContaining('Tip '), findsNothing);
    expect(await store.allOff(), isTrue);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(Center(child: _btn('z', text: 'Tip Z.'))));
    await _settle(t);
    await t.pump(const Duration(seconds: 3));
    expect(find.text('Tip Z.'), findsNothing);
  });

  testWidgets('resetAll brings the hints back', (t) async {
    SereneHints.store = MemoryHintStore(seen: {'a'}, off: true);
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    expect(find.text('Tip A.'), findsNothing);
    await SereneHints.resetAll();
    await _settle(t);
    expect(find.text('Tip A.'), findsOneWidget);
    await _gotIt(t);
  });

  testWidgets('a target adds no size', (t) async {
    await t.pumpWidget(_app(const Center(child: SizedBox(width: 50, height: 40, child: ColoredBox(color: Colors.red)))));
    final plain = t.getSize(find.byType(ColoredBox).last);
    await t.pumpWidget(_app(Center(child: SereneHintTarget(id: 'x', text: 'x', child: const SizedBox(width: 50, height: 40, child: ColoredBox(color: Colors.red))))));
    expect(t.getSize(find.byType(ColoredBox).last), plain);
    expect(t.getSize(find.byType(SereneHintTarget)), plain);
  });

  testWidgets('semantics: the bubble is a modal live region and the buttons have names', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.'))));
    await _settle(t);
    final bubble = t.getSemantics(find.bySemanticsLabel('Tip A.'));
    expect(bubble.label, 'Tip A.');
    expect(bubble.flagsCollection.scopesRoute, isTrue);
    expect(bubble.flagsCollection.namesRoute, isTrue);
    expect(bubble.flagsCollection.isLiveRegion, isTrue);
    final got = t.getSemantics(find.bySemanticsLabel('Got it, close this tip'));
    expect(got.flagsCollection.isButton, isTrue);
    final skip = t.getSemantics(find.bySemanticsLabel('Skip all tips'));
    expect(skip.flagsCollection.isButton, isTrue);
    await _gotIt(t);
    handle.dispose();
  });

  group('layout at 360 x 800', () {
    for (final scale in [1.0, 1.3]) {
      for (final (name, align) in [('top', Alignment.topCenter), ('middle', Alignment.center), ('bottom', Alignment.bottomCenter), ('top-left', Alignment.topLeft), ('bottom-right', Alignment.bottomRight)]) {
        testWidgets('$name target, text x$scale: bubble on screen, off the target, nothing overflows, 48 dp buttons', (t) async {
          t.view.physicalSize = _big;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          await t.pumpWidget(_app(
            Align(alignment: align, child: Padding(padding: const EdgeInsets.all(12), child: _btn('a', key: const Key('real'), text: 'Bookmarks, sleep timer and more live here. And a few more words so it wraps over lines.'))),
            textScale: scale,
          ));
          await _settle(t);
          expect(find.byKey(SereneHints.bubbleKey), findsOneWidget);
          final bubble = t.getRect(find.byKey(SereneHints.bubbleKey));
          final target = t.getRect(find.byKey(const Key('real')));
          expect(const Rect.fromLTWH(0, 0, 360, 800).contains(bubble.topLeft) && const Rect.fromLTWH(0, 0, 360, 800).contains(bubble.bottomRight - const Offset(.01, .01)), isTrue, reason: '$bubble');
          expect(bubble.overlaps(target), isFalse, reason: '$bubble vs $target');
          expect(t.takeException(), isNull);
          final got = t.getRect(find.byType(SerenePillButton));
          expect(got.height, greaterThanOrEqualTo(47.9));
          final skip = t.getRect(find.byType(SereneTextButton));
          expect(skip.height, greaterThanOrEqualTo(47.9));
          expect(bubble.width, lessThanOrEqualTo(260.5));
          await _gotIt(t);
        });
      }
    }
  });

  testWidgets('the bubble keeps clear of the target even when the text is very long', (t) async {
    t.view.physicalSize = _big;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(Center(child: _btn('a', key: const Key('real'), text: List.filled(40, 'word').join(' '))), textScale: 1.3));
    await _settle(t);
    final bubble = t.getRect(find.byKey(SereneHints.bubbleKey));
    expect(bubble.overlaps(t.getRect(find.byKey(const Key('real')))), isFalse);
    expect(bubble.top, greaterThanOrEqualTo(0));
    expect(bubble.bottom, lessThanOrEqualTo(800));
    expect(t.takeException(), isNull);
    await _gotIt(t);
  });

  ringTests();

  testWidgets('motion: the bubble rises 8 dp; reduced motion only fades', (t) async {
    Future<(double, double)> run(bool reduced) async {
      SereneHints.debugReset();
      SereneHints.store = MemoryHintStore();
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_app(Center(child: _btn('a', text: 'Tip A.')), reduced: reduced));
      await t.pump();
      await t.pump(SereneHints.settle + const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 16));
      final first = t.getRect(find.byKey(SereneHints.bubbleKey)).top;
      await t.pump(const Duration(milliseconds: 500));
      final last = t.getRect(find.byKey(SereneHints.bubbleKey)).top;
      return (first, last);
    }

    final (f1, l1) = await run(false);
    expect(f1 - l1, greaterThan(2)); // it moved up as it arrived
    expect(f1 - l1, lessThanOrEqualTo(8.01));
    final (f2, l2) = await run(true);
    expect((f2 - l2).abs(), lessThan(0.01)); // no rise at all
  });
}

// The real seek ring only takes touches on its band, so its hint asks about a point on it.
void ringTests() {
  testWidgets('a ring target is visible by its hitPoint, but not by its hollow middle', (t) async {
    Widget ring(Alignment at) => _app(Center(
          child: SizedBox.square(
            dimension: 300,
            child: SereneHintTarget(
              id: 'np.seek',
              text: 'Ring tip.',
              hitPoint: at,
              child: RingSeek(radius: 140, band: (20, 20), onChanged: (_) {}, onEnd: (_) {}),
            ),
          ),
        ));
    await t.pumpWidget(ring(Alignment.center));
    await _settle(t);
    expect(find.text('Ring tip.'), findsNothing); // the middle is hollow: not "reachable"
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(ring(const Alignment(0, -0.93)));
    await _settle(t);
    expect(find.text('Ring tip.'), findsOneWidget);
    await _gotIt(t);
  });
}

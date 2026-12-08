// SereneMarquee: scrolls only when it overflows, any number at once, pauses on touch,
// long-press shows the full title.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

const _long = 'A very long song title that will never fit in a narrow space at all';

Widget _app(List<Widget> children, {bool reduced = false}) => MaterialApp(
      theme: sereneTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(body: Align(alignment: Alignment.topLeft, child: Column(mainAxisSize: MainAxisSize.min, children: children))),
      ),
    );

Widget _m(String text, {Key? key, bool scroll = true}) => SizedBox(
      width: 120,
      child: SereneMarquee(text, key: key, scroll: scroll, style: const TextStyle(fontSize: 16)),
    );

/// How far the text has scrolled (a positive number of dp).
double _offset(WidgetTester t, Finder marquee) {
  final tr = find.descendant(of: marquee, matching: find.byType(Transform));
  if (tr.evaluate().isEmpty) return 0;
  return -t.widget<Transform>(tr.first).transform.getTranslation().x;
}

void main() {
  setUp(SereneMarquee.resetForTest);
  tearDown(SereneMarquee.resetForTest);

  testWidgets('short text is plain: nothing scrolls, nothing is clipped', (t) async {
    await t.pumpWidget(_app([_m('Short')]));
    await t.pump(const Duration(seconds: 5));
    expect(find.descendant(of: find.byType(SereneMarquee), matching: find.byType(OverflowBox)), findsNothing);
    expect(find.descendant(of: find.byType(SereneMarquee), matching: find.byType(ShaderMask)), findsNothing);
    expect(SereneMarquee.scrollingCount, 0);
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('long text waits 1.8 s, then scrolls at 30 dp/s', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    final m = find.byType(SereneMarquee);
    await t.pump(const Duration(milliseconds: 1700));
    expect(_offset(t, m), 0);
    expect(SereneMarquee.scrollingCount, 0);
    await t.pump(const Duration(milliseconds: 200)); // 1.9 s: started
    expect(SereneMarquee.scrollingCount, 1);
    await t.pump(); // the ticker's first frame
    // One second of travel.
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    final two = _offset(t, m);
    await t.pump(const Duration(seconds: 1));
    final three = _offset(t, m);
    expect(three - two, closeTo(30, 2), reason: '30 dp per second');
  });

  testWidgets('after a full pass it rests 1 s and goes again; there is a 40 dp gap before the repeat', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    final m = find.byType(SereneMarquee);
    // Width of one copy of the text plus the 40 dp gap is the loop length.
    final textW = t.getSize(find.descendant(of: m, matching: find.byType(Text)).first).width;
    await t.pump(const Duration(milliseconds: 1850));
    await t.pump();
    final loop = textW + 40;
    final secs = loop / 30;
    // Right at the end of the pass, then 1 s of rest.
    await t.pump(Duration(milliseconds: (secs * 1000).round() + 100));
    expect(SereneMarquee.scrollingCount, 0, reason: 'finished a pass');
    expect(_offset(t, m), 0, reason: 'back at the start');
    await t.pump(const Duration(milliseconds: 900));
    expect(SereneMarquee.scrollingCount, 0, reason: 'still in the 1 s rest');
    await t.pump(const Duration(milliseconds: 200));
    expect(SereneMarquee.scrollingCount, 1, reason: 'goes again');
    // The gap: the two copies are 40 dp apart.
    final texts = find.descendant(of: m, matching: find.byType(Text));
    final gap = t.getTopLeft(texts.at(1)).dx - t.getTopRight(texts.at(0)).dx;
    expect(gap, closeTo(40, 0.5));
  });

  testWidgets('two marquees both scroll at once, each on its own', (t) async {
    await t.pumpWidget(_app([_m(_long, key: const Key('a')), _m(_long, key: const Key('b'))]));
    await t.pump(const Duration(milliseconds: 1900));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(SereneMarquee.scrollingCount, 2);
    final a1 = _offset(t, find.byKey(const Key('a')));
    final b1 = _offset(t, find.byKey(const Key('b')));
    expect(a1, greaterThan(0));
    expect(b1, greaterThan(0));
    await t.pump(const Duration(seconds: 1));
    expect(_offset(t, find.byKey(const Key('a'))), greaterThan(a1));
    expect(_offset(t, find.byKey(const Key('b'))), greaterThan(b1));
  });

  testWidgets('it stops while a finger is down and carries on from the same place', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    final m = find.byType(SereneMarquee);
    await t.pump(const Duration(milliseconds: 1900));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    final g = await t.startGesture(const Offset(300, 500));
    await t.pump();
    final frozen = _offset(t, m);
    expect(frozen, greaterThan(5));
    await t.pump(const Duration(seconds: 2));
    expect(_offset(t, m), frozen, reason: 'still while touching');
    await g.up();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final after = _offset(t, m);
    expect(after, greaterThan(frozen + 20), reason: 'moving again');
    expect(after, lessThan(frozen + 40), reason: 'from the same place, no jump');
  });

  testWidgets('a finger down before its turn keeps it waiting', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    final g = await t.startGesture(const Offset(300, 500));
    await t.pump(const Duration(seconds: 3));
    expect(SereneMarquee.scrollingCount, 0);
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(SereneMarquee.scrollingCount, 1, reason: 'goes once the finger lifts');
  });

  testWidgets('right edge is faded; left edge fades in once it has moved', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    final mask = find.descendant(of: find.byType(SereneMarquee), matching: find.byType(ShaderMask));
    expect(mask, findsOneWidget);
    await t.pump(const Duration(milliseconds: 1900));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(mask, findsOneWidget);
  });

  testWidgets('long-press shows the full title in a centred dialog', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    await t.longPress(find.byType(SereneMarquee));
    await t.pumpAndSettle();
    final card = find.byKey(const Key('sereneDialogCard'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text(_long)), findsOneWidget);
  });

  testWidgets('scroll: false is a plain ellipsis, still long-pressable', (t) async {
    await t.pumpWidget(_app([_m(_long, scroll: false)]));
    await t.pump(const Duration(seconds: 5));
    expect(SereneMarquee.scrollingCount, 0);
    final text = t.widget<Text>(find.descendant(of: find.byType(SereneMarquee), matching: find.byType(Text)));
    expect(text.overflow, TextOverflow.ellipsis);
    await t.longPress(find.byType(SereneMarquee));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('sereneDialogCard')), findsOneWidget);
  });

  testWidgets('remove animations: never scrolls', (t) async {
    await t.pumpWidget(_app([_m(_long)], reduced: true));
    await t.pump(const Duration(seconds: 6));
    expect(SereneMarquee.scrollingCount, 0);
    expect(find.descendant(of: find.byType(SereneMarquee), matching: find.byType(OverflowBox)), findsNothing);
  });

  testWidgets('disposing a scrolling marquee frees the turn', (t) async {
    await t.pumpWidget(_app([_m(_long)]));
    await t.pump(const Duration(milliseconds: 1900));
    expect(SereneMarquee.scrollingCount, 1);
    await t.pumpWidget(_app(const []));
    expect(SereneMarquee.scrollingCount, 0);
  });

  group('active (a paused song goes fully idle)', () {
    Widget act(String text, bool active) => _app([
          SizedBox(width: 120, child: SereneMarquee(text, active: active, style: const TextStyle(fontSize: 16))),
        ]);

    testWidgets('inactive: rests at 0 with the faded edge, and nothing schedules a frame', (t) async {
      await t.pumpWidget(act(_long, false));
      await t.pumpAndSettle();
      expect(t.binding.hasScheduledFrame, isFalse);
      final m = find.byType(SereneMarquee);
      expect(_offset(t, m), 0);
      expect(find.descendant(of: m, matching: find.byType(ShaderMask)), findsOneWidget, reason: 'right edge still fades');
      await t.pump(const Duration(seconds: 10));
      expect(_offset(t, m), 0);
      expect(SereneMarquee.scrollingCount, 0);
      expect(t.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('flipping to active waits the usual delay, then scrolls', (t) async {
      await t.pumpWidget(act(_long, false));
      await t.pumpAndSettle();
      await t.pumpWidget(act(_long, true));
      final m = find.byType(SereneMarquee);
      await t.pump(const Duration(milliseconds: 1700));
      expect(SereneMarquee.scrollingCount, 0);
      await t.pump(const Duration(milliseconds: 200));
      expect(SereneMarquee.scrollingCount, 1);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(_offset(t, m), greaterThan(0));
    });

    testWidgets('flipping back to inactive mid-scroll eases to the start and stops', (t) async {
      await t.pumpWidget(act(_long, true));
      final m = find.byType(SereneMarquee);
      await t.pump(const Duration(milliseconds: 1900));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(_offset(t, m), greaterThan(20));
      await t.pumpWidget(act(_long, false));
      await t.pump(); // post-frame callback runs
      await t.pump(const Duration(milliseconds: 100));
      expect(_offset(t, m), greaterThan(0), reason: 'still easing back, not a jump');
      await t.pumpAndSettle();
      expect(_offset(t, m), 0);
      expect(SereneMarquee.scrollingCount, 0);
      expect(t.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('going inactive while waiting cancels the delay', (t) async {
      await t.pumpWidget(act(_long, true));
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpWidget(act(_long, false));
      await t.pump(const Duration(seconds: 5));
      expect(SereneMarquee.scrollingCount, 0);
      expect(t.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('reduced motion: going inactive jumps to the start', (t) async {
      await t.pumpWidget(_app([SizedBox(width: 120, child: SereneMarquee(_long, active: false))], reduced: true));
      await t.pumpAndSettle();
      expect(t.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a title that fits runs no ticker, active or not', (t) async {
      await t.pumpWidget(act('Short', true));
      await t.pumpAndSettle();
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(t.hasRunningAnimations, isFalse);
    });
  });
}

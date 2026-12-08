import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import 'support.dart';

PlayPausePainter _p(WidgetTester t) => t.widget<CustomPaint>(find.byKey(const Key('serenePlayPausePaint'))).painter! as PlayPausePainter;
final _arc = find.byKey(const Key('sereneBufferingArc'));

Widget _icon(bool playing, {bool reduced = false}) => pieceApp(SerenePlayPauseIcon(playing: playing, size: 48), reduced: reduced);

Widget _button({bool playing = false, bool buffering = false, bool reduced = false, VoidCallback? onPressed}) =>
    pieceApp(SerenePlayPauseButton(playing: playing, buffering: buffering, onPressed: onPressed), reduced: reduced);

void main() {
  const box = Size(24, 24);

  test('the path is the play triangle at 0 and the pause bars at 1', () {
    final play = PlayPausePainter.pathFor(0, box);
    final b0 = play.getBounds();
    expect([b0.left, b0.top, b0.right, b0.bottom], [7, 4, 20, 20].map((e) => closeTo(e.toDouble(), 0.01)).toList());
    expect(play.contains(const Offset(12, 12)), isTrue);
    expect(play.contains(const Offset(18, 5)), isFalse, reason: 'outside the triangle');
    final pause = PlayPausePainter.pathFor(1, box);
    final b1 = pause.getBounds();
    expect([b1.left, b1.top, b1.right, b1.bottom], [7, 4, 17, 20].map((e) => closeTo(e.toDouble(), 0.01)).toList());
    expect(pause.contains(const Offset(8, 12)), isTrue);
    expect(pause.contains(const Offset(15, 6)), isTrue);
    expect(pause.contains(const Offset(12, 12)), isFalse, reason: 'the gap between the bars');
  });

  test('the path scales with the size', () {
    final b = PlayPausePainter.pathFor(1, const Size(48, 48)).getBounds();
    expect(b.right, closeTo(34, 0.01));
    expect(b.bottom, closeTo(40, 0.01));
  });

  testWidgets('icon builds in both states', (t) async {
    usePhone(t);
    await t.pumpWidget(_icon(false));
    expect(_p(t).t, 0);
    await t.pumpWidget(_icon(true));
    await t.pumpAndSettle();
    expect(_p(t).t, 1);
  });

  testWidgets('icon morphs over 200 ms on the move curve', (t) async {
    usePhone(t);
    await t.pumpWidget(_icon(false));
    await t.pumpWidget(_icon(true));
    expect(_p(t).t, 0);
    await t.pump(const Duration(milliseconds: 100));
    expect(_p(t).t, closeTo(SereneMotion.move.transform(0.5), 0.001));
    await t.pump(const Duration(milliseconds: 99));
    expect(_p(t).t, lessThan(1));
    await t.pump(const Duration(milliseconds: 1));
    expect(_p(t).t, closeTo(1, 0.0001));
    // and back
    await t.pumpWidget(_icon(false));
    await t.pump(const Duration(milliseconds: 100));
    expect(_p(t).t, closeTo(SereneMotion.move.transform(0.5), 0.001));
    await t.pump(const Duration(milliseconds: 100));
    expect(_p(t).t, 0);
  });

  testWidgets('icon: remove animations swaps at once', (t) async {
    usePhone(t);
    await t.pumpWidget(_icon(false, reduced: true));
    await t.pumpWidget(_icon(true, reduced: true));
    expect(_p(t).t, 1);
  });

  testWidgets('button: tap fires, target is at least 48 real dp, label follows state', (t) async {
    usePhone(t);
    var taps = 0;
    await t.pumpWidget(_button(onPressed: () => taps++));
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    await t.tap(find.byType(SerenePlayPauseButton));
    expect(taps, 1);
    final s = t.getSize(find.byType(SerenePressable));
    expect(s.width, greaterThanOrEqualTo(minTapLayout - 0.01));
    await t.pumpWidget(_button(playing: true, onPressed: () => taps++));
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
  });

  testWidgets('button: default disc is 56 real dp and takes a size', (t) async {
    usePhone(t);
    await t.pumpWidget(_button());
    final disc = find.descendant(of: find.byType(SerenePlayPauseButton), matching: find.byType(SerenePlayPauseIcon));
    expect(t.getSize(disc).width * fitScale, closeTo(56 * 0.46, 0.05));
    await t.pumpWidget(pieceApp(const SerenePlayPauseButton(playing: false, size: 100)));
    expect(t.getSize(find.descendant(of: find.byType(SerenePlayPauseButton), matching: find.byType(SerenePlayPauseIcon))).width, closeTo(46, 0.01));
  });

  testWidgets('buffering: arc shows only after 300 ms, turns, and fades away when done', (t) async {
    usePhone(t);
    await t.pumpWidget(_button());
    await t.pumpWidget(_button(buffering: true));
    await t.pump(const Duration(milliseconds: 299));
    expect(_arc, findsNothing);
    await t.pump(const Duration(milliseconds: 2));
    await t.pump(const Duration(milliseconds: 100));
    expect(_arc, findsOneWidget);
    final a = t.widget<CustomPaint>(_arc).painter!;
    await t.pump(const Duration(milliseconds: 250));
    final b = t.widget<CustomPaint>(_arc).painter!;
    expect(b.shouldRepaint(a), isTrue, reason: 'the arc has turned');
    await t.pumpWidget(_button(buffering: false));
    await t.pump(const Duration(milliseconds: 80));
    expect(_arc, findsNothing);
    await t.pump(const Duration(milliseconds: 20));
    await t.pumpAndSettle(); // would time out if the arc kept turning
  });

  testWidgets('buffering that ends inside 300 ms never shows', (t) async {
    usePhone(t);
    await t.pumpWidget(_button(buffering: true));
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpWidget(_button(buffering: false));
    await t.pump(const Duration(milliseconds: 400));
    expect(_arc, findsNothing);
  });

  testWidgets('buffering with remove animations: still arc, no turning', (t) async {
    usePhone(t);
    await t.pumpWidget(_button(buffering: true, reduced: true));
    await t.pump(const Duration(milliseconds: 301));
    await t.pump();
    expect(_arc, findsOneWidget);
    final a = t.widget<CustomPaint>(_arc).painter!;
    await t.pump(const Duration(milliseconds: 500));
    expect(t.widget<CustomPaint>(_arc).painter!.shouldRepaint(a), isFalse);
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('button morph uses the same 200 ms', (t) async {
    usePhone(t);
    await t.pumpWidget(_button());
    await t.pumpWidget(_button(playing: true));
    await t.pump(const Duration(milliseconds: 100));
    expect(_p(t).t, closeTo(SereneMotion.move.transform(0.5), 0.001));
  });
}

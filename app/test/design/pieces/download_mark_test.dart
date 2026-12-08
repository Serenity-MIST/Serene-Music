import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import 'support.dart';

final _paint = find.byKey(const Key('sereneDownloadPaint'));
DownloadMarkPainter _p(WidgetTester t) => t.widget<CustomPaint>(_paint).painter! as DownloadMarkPainter;

Widget _mark(SereneDownloadStatus s, {double progress = 0, bool reduced = false, SereneDownloadMarkSize size = SereneDownloadMarkSize.small}) =>
    pieceApp(SereneDownloadMark(status: s, progress: progress, markSize: size), reduced: reduced);

void main() {
  testWidgets('none draws nothing; the other states build', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.none));
    expect(_paint, findsNothing);
    await t.pumpWidget(_mark(SereneDownloadStatus.queued));
    expect(_p(t).status, SereneDownloadStatus.queued);
    expect(_p(t).ring, 0);
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.4));
    expect(_p(t).ring, 0.4);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_mark(SereneDownloadStatus.done));
    expect(_p(t).ring, 1);
    expect(_p(t).arrowScale, 1);
  });

  testWidgets('states switch', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.queued));
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.25));
    expect(_p(t).ring, 0.25);
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.75));
    expect(_p(t).ring, 0.75, reason: 'follows progress directly');
    await t.pumpWidget(_mark(SereneDownloadStatus.none));
    expect(_paint, findsNothing);
  });

  testWidgets('sizes: header mark is bigger than the row mark', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.done));
    final small = t.getSize(find.byType(SereneDownloadMark));
    await t.pumpWidget(_mark(SereneDownloadStatus.done, size: SereneDownloadMarkSize.big));
    final big = t.getSize(find.byType(SereneDownloadMark));
    expect(big.width, greaterThan(small.width));
    expect(small.width * fitScale, closeTo(24, 0.01));
    expect(big.width * fitScale, closeTo(40, 0.01));
  });

  testWidgets('done: ring completes in 100 ms, then the arrow pops 100 > 115 > 100% over 250 ms, no haptic', (t) async {
    usePhone(t);
    final haptics = recordHaptics(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.5));
    await t.pumpWidget(_mark(SereneDownloadStatus.done));
    expect(_p(t).ring, 0.5, reason: 'starts from where the ring was');
    await t.pump(const Duration(milliseconds: 50));
    expect(_p(t).ring, closeTo(0.5 + 0.5 * SereneMotion.enter.transform(0.5), 0.001));
    expect(_p(t).arrowScale, 1, reason: 'no pop while the ring is filling');
    await t.pump(const Duration(milliseconds: 50));
    expect(_p(t).ring, closeTo(1, 0.001));
    expect(_p(t).arrowScale, closeTo(1, 0.001));
    await t.pump(const Duration(milliseconds: 125));
    expect(_p(t).arrowScale, closeTo(1.15, 0.002), reason: 'peak of the pop, 125 ms in');
    await t.pump(const Duration(milliseconds: 125));
    expect(_p(t).arrowScale, closeTo(1, 0.001), reason: 'back to 100% at 250 ms of pop');
    await t.pump(const Duration(milliseconds: 100));
    expect(_p(t).arrowScale, 1);
    expect(_p(t).ring, 1);
    expect(haptics, isEmpty, reason: 'a finished download never vibrates');
  });

  testWidgets('pop stays between 100 and 115 percent', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.9));
    await t.pumpWidget(_mark(SereneDownloadStatus.done));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 10));
      expect(_p(t).arrowScale, inInclusiveRange(1, 1.1501));
    }
  });

  testWidgets('already done on first build: no animation', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.done));
    await t.pump(const Duration(milliseconds: 100));
    expect(_p(t).ring, 1);
    expect(_p(t).arrowScale, 1);
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('remove animations: done is instant', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.3, reduced: true));
    await t.pumpWidget(_mark(SereneDownloadStatus.done, reduced: true));
    expect(_p(t).ring, 1);
    expect(_p(t).arrowScale, 1);
    await t.pump(const Duration(milliseconds: 125));
    expect(_p(t).arrowScale, 1);
  });

  testWidgets('says what it is to a screen reader', (t) async {
    usePhone(t);
    await t.pumpWidget(_mark(SereneDownloadStatus.downloading, progress: 0.4));
    expect(find.bySemanticsLabel('Downloading, 40%'), findsOneWidget);
    await t.pumpWidget(_mark(SereneDownloadStatus.done));
    expect(find.bySemanticsLabel('Downloaded'), findsOneWidget);
  });
}

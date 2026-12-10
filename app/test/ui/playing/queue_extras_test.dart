import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show ModeToggle;
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';

import 'fixtures.dart';

Future<void> _open(WidgetTester t, FakeBackend f) async {
  useMockupView(t);
  await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
  await t.pump();
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('queue shows a Suggested preview and tapping a row adds it', (t) async {
    final f = FakeBackend()..suggested = [mkTrack('t-new', 'Afterglow', 'Mara Ellis', 'mist', 200000)];
    await _open(t, f);
    await t.scrollUntilVisible(find.text('Afterglow'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Suggested'), findsOneWidget);
    expect(t.getSize(find.byKey(const ValueKey('suggested-t-new'))).height, greaterThanOrEqualTo(48)); // a 48 dp touch target
    expect(t.widget<Opacity>(find.byKey(const ValueKey('suggested-t-new'))).opacity, 0.6);
    await t.tap(find.text('Afterglow'));
    await t.pump();
    expect(f.calls, contains('add t-new'));
  });

  testWidgets('no Suggested section when the core has nothing to suggest', (t) async {
    await _open(t, FakeBackend());
    expect(find.text('Suggested'), findsNothing);
  });

  testWidgets('songs already in the queue are not suggested again', (t) async {
    final f = FakeBackend()..suggested = [saltAir];
    await _open(t, f);
    expect(find.text('Suggested'), findsNothing);
  });

  testWidgets('a radio group in the queue replaces the preview', (t) async {
    final f = FakeBackend()
      ..suggested = [mkTrack('t-new', 'Afterglow', 'Mara Ellis', 'mist', 200000)]
      ..view = QueueView(
        state: qstate(),
        current: entry('q0', driftLine),
        upcoming: [entry('q1', saltAir), entry('q2', greenHour, QueueOrigin.radio)],
      );
    await _open(t, f);
    expect(find.text('Suggested'), findsOneWidget);
    expect(find.text('Afterglow'), findsNothing);
  });

  testWidgets('long-press on repeat asks for a count; tap still cycles', (t) async {
    final f = FakeBackend();
    await _open(t, f);
    await t.tap(find.byType(ModeToggle).at(1));
    await t.pump();
    expect(f.calls, contains('repeat RepeatMode.one'));
    await t.longPress(find.byType(ModeToggle).at(1));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Repeat this song'), findsOneWidget);
    await t.tap(find.text('3 times'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(f.calls, contains('repeatCount 3'));
    expect(t.widget<Text>(find.byKey(const ValueKey('mode-inside'))).data, '3');
    // Off clears it.
    await t.longPress(find.byType(ModeToggle).at(1));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Off'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(f.calls, contains('repeatCount null'));
    expect(find.byKey(const ValueKey('mode-inside')), findsNothing);
  });

  testWidgets('Calm builds and animates its colour fields without errors', (t) async {
    useMockupView(t);
    await t.pumpWidget(app(const CalmModePage(), FakeBackend()..lyricsResult = calmLyrics(), nowPlayingSnap(positionSec: 21), scaffold: false));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(find.byType(CalmModePage), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}

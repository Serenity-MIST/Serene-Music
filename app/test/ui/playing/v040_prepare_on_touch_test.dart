import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show QueueView;
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';

import 'fixtures.dart';
import 'v030_support.dart';

void main() {
  setUpAll(() async {
    await loadInter();
    await loadLucide();
  });

  testWidgets('a finger down on a Suggested row asks for the song to be prepared', (t) async {
    final f = phoneBackend()
      ..view = QueueView(state: qstate(), current: entry('q0', muchinnchi), upcoming: const [])
      ..suggested = [longNext];
    a33View(t);
    await t.pumpWidget(phoneApp(const QueuePage(), f, phoneSnap()));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    final row = find.byKey(ValueKey('suggested-${longNext.id}'));
    expect(row, findsOneWidget);
    expect(f.calls.where((c) => c.startsWith('prepare:')), isEmpty);
    final g = await t.startGesture(t.getCenter(row), kind: PointerDeviceKind.touch);
    expect(f.calls, contains('prepare:${longNext.id}'));
    await g.up();
    await t.pump(const Duration(milliseconds: 400));
  });
}

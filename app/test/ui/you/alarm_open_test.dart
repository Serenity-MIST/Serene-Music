// Now Playing's menu opens the same alarm page as Settings: seven day circles in two
// rows, each 56 real dp on a 360 dp wide phone.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/alarm_page.dart' show openAlarm;
import 'package:serene_music/ui/mobile/you/alarm_page.dart' as you;
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'mockup_b.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  testWidgets('openAlarm opens the one alarm page: 7 circles, two rows, 56 dp, on a 360 dp phone', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3; // 360 dp wide
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: mockupOverrides(MockupBackend()),
      child: MaterialApp(
        theme: sereneTheme(),
        builder: (context, child) => SereneFit(child: child!),
        home: Builder(
          builder: (context) => Scaffold(body: Center(child: TextButton(onPressed: () => openAlarm(context), child: const Text('open')))),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(you.AlarmPage), findsOneWidget);
    final circles = find.byType(DayCircle);
    expect(circles, findsNWidgets(7));
    final rects = [for (var i = 0; i < 7; i++) t.getRect(circles.at(i))];
    for (final r in rects) {
      expect(r.width, closeTo(SereneSizes.pillButton, 0.5), reason: 'real dp width');
      expect(r.height, closeTo(SereneSizes.pillButton, 0.5));
    }
    final tops = {for (final r in rects) r.top.round()};
    expect(tops.length, 2, reason: 'two rows');
    expect(rects[0].top, rects[3].top);
    expect(rects[4].top, rects[6].top);
    expect(rects[4].top, greaterThan(rects[0].bottom));
    expect(circles.hitTestable(), findsNWidgets(7));
    // Every circle is on the 360 dp screen.
    for (final r in rects) {
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(360));
    }
    // The Stop label is the shrinking kind.
    expect(find.byType(SereneFitLabel), findsWidgets);
  });
}

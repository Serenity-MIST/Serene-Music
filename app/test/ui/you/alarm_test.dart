import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart' show MkSwitch;
import 'package:serene_music/ui/mobile/you/alarm_page.dart';
import 'package:serene_music/ui/mobile/you/alarm_settings.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'mockup_b.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  test('nextRing skips days that are off and never rings in the past', () {
    const s = AlarmSettings(minutes: 7 * 60, days: {1, 2, 3, 4, 5});
    // Monday 21:14 -> Tuesday 07:00.
    expect(nextRing(DateTime(2026, 12, 7, 21, 14), s), DateTime(2026, 12, 8, 7));
    // Friday 21:14 -> Monday 07:00.
    expect(nextRing(DateTime(2026, 12, 11, 21, 14), s), DateTime(2026, 12, 14, 7));
    // Monday 05:00 -> same morning.
    expect(nextRing(DateTime(2026, 12, 7, 5), s), DateTime(2026, 12, 7, 7));
    // No days: next 07:00, once.
    expect(nextRing(DateTime(2026, 12, 7, 8), const AlarmSettings(minutes: 420, days: {})), DateTime(2026, 12, 8, 7));
  });

  test('texts', () {
    expect(ringsInText(const Duration(hours: 9, minutes: 46)), '9 h 46 min');
    expect(ringsInText(const Duration(minutes: 5)), '5 min');
    expect(ringsInText(const Duration(hours: 51)), '2 d 3 h');
    expect(daysText({1, 2, 3, 4, 5}), 'weekdays');
    expect(daysText({6, 7}), 'weekends');
    expect(daysText({1, 3}), 'Mon, Wed');
    expect(clockText(425), '07:05');
  });

  testWidgets('alarm page shows the saved alarm and saves changes on this phone', (t) async {
    tall(t);
    final b = MockupBackend();
    await t.pumpWidget(_host(b));
    await settle(t);
    expect(find.text('07:00'), findsWidgets);
    expect(find.text('Rings in 9 h 46 min · weekdays'), findsOneWidget);
    expect(find.text('First Light'), findsWidgets);
    expect(find.text('Mara Ellis · Low Tide'), findsOneWidget);
    expect(find.text("Alarms stay on this phone and don't sync"), findsOneWidget);
    // Turn Saturday on: saved as a device setting, the text follows.
    await t.tap(find.text('S').first);
    await settle(t);
    expect(b.settings['alarm_days'], '[1,2,3,4,5,6]');
    // Fade in off.
    await t.tap(find.text('Fade in'));
    await settle(t);
    expect(b.settings['alarm_fade'], 'false');
  });

  testWidgets('turning the alarm off saves it off', (t) async {
    tall(t);
    final b = MockupBackend();
    await t.pumpWidget(_host(b));
    await settle(t);
    await t.tap(find.byType(MkSwitch).first);
    await settle(t);
    expect(b.settings['alarm_on'], 'false');
    expect(find.textContaining('Off · weekdays'), findsOneWidget);
  });
}

Widget _host(MockupBackend b) => ProviderScope(
  overrides: mockupOverrides(b),
  child: MaterialApp(theme: sereneTheme(), home: const AlarmPage()),
);

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
}

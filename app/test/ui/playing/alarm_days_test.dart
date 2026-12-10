import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/alarm_page.dart';

import 'fixtures.dart';
import 'v030_support.dart';

List<bool> _chips(WidgetTester t) => [for (final w in t.widgetList<DayCircle>(find.byType(DayCircle))) w.on];

Future<FakeBackend> _pump(WidgetTester t, String? days) async {
  final f = phoneBackend();
  if (days != null) f.settings['alarm_days'] = days;
  a33View(t);
  await t.pumpWidget(phoneApp(const AlarmPage(), f, phoneSnap()));
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
  return f;
}

void main() {
  setUpAll(() async {
    await loadInter();
    await loadLucide();
  });

  group('normaliseAlarmDays', () {
    test('old weekdays (Mon = 0 ... Fri = 4) become 1..5', () {
      expect(normaliseAlarmDays([0, 1, 2, 3, 4]), {1, 2, 3, 4, 5});
    });
    test('old list with Sunday (6) gives weekday 7', () {
      expect(normaliseAlarmDays([0, 5, 6]), {1, 6, 7});
    });
    test('a new 1..7 list is unchanged', () {
      expect(normaliseAlarmDays([1, 2, 3, 4, 5]), {1, 2, 3, 4, 5});
      expect(normaliseAlarmDays([3, 6, 7]), {3, 6, 7});
    });
    test('junk is dropped', () {
      expect(normaliseAlarmDays([1, 'x', null, 9, -2, 3.0, 7]), {1, 3, 7});
      expect(normaliseAlarmDays([0, 7, 99, 'a']), {1}, reason: '7 can not exist in an old list');
      expect(normaliseAlarmDays(const []), <int>{});
    });
    test('old format is spotted by the 0', () {
      expect(alarmDaysAreOldFormat([0, 1]), isTrue);
      expect(alarmDaysAreOldFormat([1, 2, 7]), isFalse);
    });
  });

  testWidgets('a list saved by Settings (1..7) shows the same days', (t) async {
    await _pump(t, '[1,3,6,7]');
    expect(_chips(t), [true, false, true, false, false, true, true]);
  });

  testWidgets('an old 0..6 list shows the right days and is saved back as 1..7 once', (t) async {
    final f = await _pump(t, '[0,1,2,3,4]');
    expect(_chips(t), [true, true, true, true, true, false, false]);
    expect(f.settings['alarm_days'], '[1,2,3,4,5]');
  });

  testWidgets('a new list is not rewritten on load', (t) async {
    final f = await _pump(t, '[2,4]');
    expect(_chips(t), [false, true, false, true, false, false, false]);
    expect(f.settings['alarm_days'], '[2,4]');
  });

  testWidgets('a tap saves 1..7 (Saturday = 6) and Sunday = 7', (t) async {
    final f = await _pump(t, '[1,2,3,4,5]');
    await t.tap(find.byType(DayCircle).at(5));
    await t.pump();
    expect(f.settings['alarm_days'], '[1,2,3,4,5,6]');
    await t.tap(find.byType(DayCircle).at(6));
    await t.pump();
    expect(f.settings['alarm_days'], '[1,2,3,4,5,6,7]');
    await t.tap(find.byType(DayCircle).at(0));
    await t.pump();
    expect(f.settings['alarm_days'], '[2,3,4,5,6,7]');
    expect(_chips(t), [false, true, true, true, true, true, true]);
  });

  test('nextAlarmTime uses weekday numbers (1 = Monday)', () {
    final monday = DateTime(2026, 12, 7, 12); // a Monday, after 07:00
    expect(nextAlarmTime(monday, 7, 0, {1}), DateTime(2026, 12, 14, 7));
    expect(nextAlarmTime(monday, 7, 0, {2}), DateTime(2026, 12, 8, 7));
    expect(nextAlarmTime(monday, 7, 0, {7}), DateTime(2026, 12, 13, 7));
  });
}

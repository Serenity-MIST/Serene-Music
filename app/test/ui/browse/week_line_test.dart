// Home "This week" card at 360 dp wide, 1.0 text, with real Inter. "Phone" means all your
// phones together, so the caption never splits per phone. Writes build/screens/week-line/*.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts;

DeviceTotal _total(String id, String name, int ms, String text) =>
    DeviceTotal(deviceId: id, deviceName: name, time: DurationText(ms: ms, text: text, exactMinutes: ms ~/ 60000));

Device _device(String id, String name, DevicePlatform p) =>
    Device(id: id, name: name, platform: p, firstSeenAt: 0, lastSeenAt: 0);

final _key = GlobalKey();

/// The card Home draws for a week: label, total, caption and the seven bars.
Future<void> _shot(WidgetTester t, String name, WeekListening week) async {
  await loadSereneFonts();
  t.view.physicalSize = const Size(720, 420);
  t.view.devicePixelRatio = 2; // 360 dp wide
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    home: Scaffold(
      backgroundColor: SereneColors.ground,
      body: RepaintBoundary(
        key: _key,
        child: ColoredBox(color: SereneColors.ground, child: Padding(
          padding: const EdgeInsets.all(SereneSpace.gutter),
          child: Align(
            alignment: Alignment.topCenter,
            child: StatPill(
              label: 'This week',
              value: week.total,
              caption: week.split.isNotEmpty ? week.split : null,
              trailing: HomeWeekBars(minutes: week.days),
            ),
          ),
          ),),
      ),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 150));
  }
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 2)))!;
  final bytes = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
  final f = File('build/screens/week-line/$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

const _days = [30, 45, 0, 120, 60, 20, 90];

void main() {
  final phones = [_total('p1', 'Phone A', 7200000, '2 h'), _total('p2', 'Phone B', 3180000, '53 min')];

  testWidgets('BEFORE: two phones were split per device', (t) async {
    // The old caption, built the old way (per device).
    final old = [for (final d in phones) '${d.deviceName} ${d.time.text}'].join(' · ');
    await _shot(t, 'before', WeekListening(total: '2 h 53 min', split: old, days: _days));
    expect(find.text('Phone A 2 h · Phone B 53 min'), findsOneWidget);
  });

  testWidgets('AFTER: two phones show no caption line at all', (t) async {
    final devices = [_device('p1', 'Phone A', DevicePlatform.android), _device('p2', 'Phone B', DevicePlatform.android)];
    final split = weekSplitText(phones, devices);
    expect(split, '');
    await _shot(t, 'after', WeekListening(total: '2 h 53 min', split: split, days: _days));
    expect(find.text('On this phone'), findsNothing);
    expect(find.textContaining('Phone'), findsNothing);
    // No caption line: only the label and the total are text in the card.
    expect(find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().toSet(), {'This week', '2 h 53 min'});
    expect(find.textContaining('Phone A'), findsNothing);
    expect(find.textContaining('Phone B'), findsNothing);
    expect(find.textContaining('·'), findsNothing);
  });

  testWidgets('AFTER: a phone and a PC show "Phone … · PC …"', (t) async {
    final perDevice = [_total('p1', 'Phone A', 7200000, '2 h'), _total('pc', 'Desktop', 3180000, '53 min')];
    final devices = [_device('p1', 'Phone A', DevicePlatform.android), _device('pc', 'Desktop', DevicePlatform.windows)];
    final split = weekSplitText(perDevice, devices);
    expect(split, 'Phone 2 h · PC 53 min');
    await _shot(t, 'after-phone-pc', WeekListening(total: '2 h 53 min', split: split, days: _days));
    expect(find.text('Phone 2 h · PC 53 min'), findsOneWidget);
  });

  test('three phones and one PC: phones are added together', () {
    final perDevice = [_total('a', 'A', 3600000, '1 h'), _total('b', 'B', 1800000, '30 min'), _total('c', 'C', 1800000, '30 min'), _total('pc', 'PC', 600000, '10 min')];
    final devices = [
      _device('a', 'A', DevicePlatform.android),
      _device('b', 'B', DevicePlatform.android),
      _device('c', 'C', DevicePlatform.android),
      _device('pc', 'PC', DevicePlatform.windows),
    ];
    expect(weekSplitText(perDevice, devices), 'Phone 2 h · PC 10 min');
  });
}

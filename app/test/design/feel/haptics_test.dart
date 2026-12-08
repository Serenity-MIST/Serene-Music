// SereneHaptics: one vibration per meaning, thinned ticks, off switch.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  final calls = <String>[];

  setUp(() {
    calls.clear();
    SereneHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'HapticFeedback.vibrate') calls.add(c.arguments as String);
      return null;
    });
  });
  tearDown(() {
    SereneHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('each meaning maps to its Android constant', (t) async {
    SereneHaptics.confirm();
    SereneHaptics.reject();
    SereneHaptics.dragStart();
    SereneHaptics.toggle();
    SereneHaptics.tick();
    await t.pump();
    expect(calls, [
      'HapticFeedbackType.lightImpact', // confirm: one vibration only
      'HapticFeedbackType.heavyImpact', // reject: one vibration only
      'HapticFeedbackType.mediumImpact', // dragStart
      'HapticFeedbackType.lightImpact', // toggle
      'HapticFeedbackType.selectionClick', // tick
    ]);
  });

  testWidgets('nothing vibrates when disabled', (t) async {
    SereneHaptics.enabled = false;
    SereneHaptics.confirm();
    SereneHaptics.reject();
    SereneHaptics.dragStart();
    SereneHaptics.toggle();
    SereneHaptics.tick();
    await t.pump();
    expect(calls, isEmpty);
  });

  testWidgets('tick drops calls faster than one per 50 ms', (t) async {
    var now = DateTime(2026, 12, 8);
    SereneHaptics.now = () => now;
    SereneHaptics.tick(); // 0 ms: fires
    now = now.add(const Duration(milliseconds: 20));
    SereneHaptics.tick(); // 20 ms: dropped
    now = now.add(const Duration(milliseconds: 20));
    SereneHaptics.tick(); // 40 ms: dropped
    now = now.add(const Duration(milliseconds: 15));
    SereneHaptics.tick(); // 55 ms after the first: fires
    now = now.add(const Duration(milliseconds: 49));
    SereneHaptics.tick(); // 49 ms after that: dropped
    now = now.add(const Duration(milliseconds: 1));
    SereneHaptics.tick(); // 50 ms: fires
    await t.pump();
    expect(calls.where((c) => c == 'HapticFeedbackType.selectionClick').length, 3);
  });

  testWidgets('a dropped tick does not push the next one back', (t) async {
    var now = DateTime(2026, 12, 8);
    SereneHaptics.now = () => now;
    SereneHaptics.tick();
    now = now.add(const Duration(milliseconds: 30));
    SereneHaptics.tick(); // dropped; must not reset the clock
    now = now.add(const Duration(milliseconds: 30));
    SereneHaptics.tick(); // 60 ms after the first that fired: fires
    await t.pump();
    expect(calls.length, 2);
  });
}

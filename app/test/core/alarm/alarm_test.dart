import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/alarm/alarm.dart';
import 'package:serene_music/core/device/device_info.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mock(MethodChannel c, Future<Object?>? Function(MethodCall) h) =>
      messenger.setMockMethodCallHandler(c, h);

  tearDown(() {
    mock(SereneAlarm.channel, (_) async => null);
    mock(SereneDevice.channel, (_) async => null);
  });

  test('schedule sends atMs and label', () async {
    MethodCall? seen;
    mock(SereneAlarm.channel, (c) async {
      seen = c;
      return null;
    });
    final at = DateTime.fromMillisecondsSinceEpoch(1800000000000);
    await const SereneAlarm().schedule(at, label: 'Wake');
    expect(seen!.method, 'schedule');
    expect(seen!.arguments, {'atMs': 1800000000000, 'label': 'Wake'});
  });

  test('schedule throws AlarmPermissionException on no_exact_permission', () {
    mock(SereneAlarm.channel, (c) async {
      throw PlatformException(code: 'no_exact_permission');
    });
    expect(
      const SereneAlarm().schedule(DateTime.now()),
      throwsA(isA<AlarmPermissionException>()),
    );
  });

  test('other platform errors are rethrown', () {
    mock(SereneAlarm.channel, (c) async {
      throw PlatformException(code: 'bad_args');
    });
    expect(
      const SereneAlarm().schedule(DateTime.now()),
      throwsA(isA<PlatformException>()),
    );
  });

  test('next decodes a map and null', () async {
    mock(
      SereneAlarm.channel,
      (c) async => {'atMs': 1800000000000, 'label': 'X'},
    );
    final n = await const SereneAlarm().next();
    expect(n!.at.millisecondsSinceEpoch, 1800000000000);
    expect(n.label, 'X');
    mock(SereneAlarm.channel, (c) async => null);
    expect(await const SereneAlarm().next(), isNull);
  });

  test('consumeAlarmLaunch and notification permission', () async {
    mock(SereneAlarm.channel, (c) async => c.method == 'consumeAlarmLaunch');
    expect(await const SereneAlarm().consumeAlarmLaunch(), isTrue);
    mock(SereneAlarm.channel, (c) async => null);
    expect(await const SereneAlarm().requestNotificationPermission(), isFalse);
  });

  test('device info decodes', () async {
    mock(SereneDevice.channel, (c) async {
      return c.method == 'isCharging' ? true : 123456789012;
    });
    expect(await const SereneDevice().isCharging(), isTrue);
    expect(await const SereneDevice().freeBytes(), 123456789012);
  });
}

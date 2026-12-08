import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/device_types.dart';

import 'fakes.dart';

api.Device dev(String id, api.DevicePlatform p) => api.Device(id: id, name: 'x', platform: p, firstSeenAt: 0, lastSeenAt: 0);
api.DeviceTotal tot(String id, String name, int ms) => api.DeviceTotal(deviceId: id, deviceName: name, time: dur(listeningText(ms), ms));

void main() {
  final phones = [dev('a', api.DevicePlatform.android), dev('b', api.DevicePlatform.android)];

  test('two phones are added up into one Phone total', () {
    final c = combineByDeviceType([tot('a', 'Phone', 9480000), tot('b', 'Phone', 3180000)], phones);
    expect(c, hasLength(1));
    expect(c.single.type, DeviceType.phone);
    expect(c.single.ms, 12660000);
    expect(c.single.text, '3 h 31 min');
  });

  test('only phones: no breakdown line', () {
    final per = [tot('a', 'Phone', 9480000), tot('b', 'Phone', 3180000)];
    expect(typeBreakdown(per, phones), isNull);
    expect(typeBreakdownText(per, phones), isNull);
  });

  test('a phone and a PC give a Phone and PC breakdown, phones first', () {
    final devices = [...phones, dev('c', api.DevicePlatform.windows)];
    final per = [tot('c', 'Desk', 1200000), tot('a', 'Phone', 3600000), tot('b', 'Phone', 3600000)];
    expect(typeBreakdownText(per, devices), 'Phone 2 h · PC 20 min');
  });

  test('a device missing from the list is a PC only when its name says so', () {
    final c = combineByDeviceType([tot('?', 'PC', 60000), tot('??', 'Pixel', 60000)], const []);
    expect([for (final t in c) t.type], [DeviceType.phone, DeviceType.pc]);
  });

  test('no listening at all gives nothing', () {
    expect(combineByDeviceType(const [], phones), isEmpty);
    expect(typeBreakdownText(const [], phones), isNull);
  });

  test('listeningText shapes', () {
    expect(listeningText(53 * 60000), '53 min');
    expect(listeningText(9 * 3600000), '9 h');
    expect(listeningText((18 * 24 + 6) * 3600000), '18 d 6 h');
  });
}

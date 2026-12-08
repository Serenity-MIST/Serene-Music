import '../../../core/bridge/bridge.dart' as api;

/// What kind of device listened. "Phone" means all your phones together, so the
/// totals are shown per kind, never per device.
enum DeviceType {
  phone('Phone'),
  pc('PC');

  const DeviceType(this.label);
  final String label;
}

DeviceType deviceTypeOf(api.DevicePlatform p) => switch (p) {
  api.DevicePlatform.android => DeviceType.phone,
  api.DevicePlatform.windows || api.DevicePlatform.cli => DeviceType.pc,
};

/// Listening time for one device kind, with every device of that kind added up.
class TypeTotal {
  const TypeTotal(this.type, this.ms, {this.coreText});
  final DeviceType type;
  final int ms;
  final String? coreText;

  /// The core's own words when a single device made up the total, else worked out from [ms].
  String get text => coreText ?? listeningText(ms);
  String get label => type.label;
}

/// "53 min", "2 h 38 min", "9 h", "18 d 6 h": the same shapes the core writes.
String listeningText(int ms) {
  final mins = ms ~/ 60000;
  if (mins < 60) return '$mins min';
  final h = mins ~/ 60;
  if (h < 24) return mins % 60 == 0 ? '$h h' : '$h h ${mins % 60} min';
  final d = h ~/ 24;
  return h % 24 == 0 ? '$d d' : '$d d ${h % 24} h';
}

/// Merges the per-device totals into one total per device kind (phones together, PCs
/// together). The core's [api.DeviceTotal] has no kind, so it comes from [devices];
/// an id that is not in the list counts as a PC only when its name says so, else a phone.
/// Phones come first, then PCs; kinds nobody listened on are left out.
List<TypeTotal> combineByDeviceType(List<api.DeviceTotal> perDevice, List<api.Device> devices) {
  final byId = {for (final d in devices) d.id: deviceTypeOf(d.platform)};
  final sums = <DeviceType, int>{};
  final parts = <DeviceType, List<api.DeviceTotal>>{};
  for (final t in perDevice) {
    final type = byId[t.deviceId] ?? _guessFromName(t.deviceName);
    sums[type] = (sums[type] ?? 0) + t.time.ms.toInt();
    (parts[type] ??= []).add(t);
  }
  return [
    for (final type in DeviceType.values)
      if (parts[type] != null) TypeTotal(type, sums[type]!, coreText: parts[type]!.length == 1 ? parts[type]!.single.time.text : null),
  ];
}

DeviceType _guessFromName(String name) {
  final n = name.toLowerCase();
  return (n.contains('pc') || n.contains('windows') || n.contains('desktop') || n.contains('laptop')) ? DeviceType.pc : DeviceType.phone;
}

/// The breakdown to show: only when more than one kind listened. All phones: null.
List<TypeTotal>? typeBreakdown(List<api.DeviceTotal> perDevice, List<api.Device> devices) {
  final c = combineByDeviceType(perDevice, devices);
  return c.length > 1 ? c : null;
}

/// "Phone 3 h · PC 20 min", or null when there is nothing to break down.
String? typeBreakdownText(List<api.DeviceTotal> perDevice, List<api.Device> devices) {
  final b = typeBreakdown(perDevice, devices);
  return b?.map((t) => '${t.label} ${t.text}').join(' · ');
}

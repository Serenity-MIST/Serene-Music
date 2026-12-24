/// Tells the core what network / charging / storage we have, so it can pick
/// Wi-Fi or mobile quality and decide on smart downloads.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../device/screen_up.dart';
import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show DeviceConditions, NetworkKind;
import '../device/device_info.dart';

/// Pure mapping from connectivity_plus results to the core's network kind.
/// Wi-Fi (or ethernet) wins over mobile; VPN/bluetooth/other count as other.
/// Anything Android calls [metered] (a phone's hotspot, a VPN over mobile
/// data) counts as mobile data.
NetworkKind networkKindFrom(List<ConnectivityResult> results, {bool metered = false}) {
  if (results.isEmpty || results.every((r) => r == ConnectivityResult.none)) {
    return NetworkKind.none;
  }
  if (metered) return NetworkKind.mobile;
  if (results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet)) {
    return NetworkKind.wifi;
  }
  if (results.contains(ConnectivityResult.mobile)) return NetworkKind.mobile;
  return NetworkKind.other;
}

class ConditionsReporter {
  ConditionsReporter({
    required this.device,
    Connectivity? connectivity,
    this.interval = const Duration(minutes: 5),
    Future<void> Function(DeviceConditions)? sink,
  }) : _connectivity = connectivity ?? Connectivity(),
       _sink = sink ?? ((c) => api.setDeviceConditions(conditions: c));

  final SereneDevice device;
  final Duration interval;
  final Connectivity _connectivity;
  final Future<void> Function(DeviceConditions) _sink;

  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _timer;
  List<ConnectivityResult> _last = const [];

  /// Reports once now, then on every connectivity change and on a timer.
  Future<void> start() async {
    _sub = _connectivity.onConnectivityChanged.listen((r) {
      _last = r;
      report(ask: false);
    }, onError: (Object e) => debugPrint('connectivity stream: $e'));
    _timer = Timer.periodic(interval, (_) => report());
    await report();
  }

  /// [ask] Android for the network again: a change it never told of (the app
  /// was asleep) would otherwise leave the core thinking there is none.
  Future<void> report({bool ask = true}) async {
    if (ask) {
      try {
        _last = await _connectivity.checkConnectivity();
      } catch (e) {
        debugPrint('checkConnectivity failed: $e');
      }
    }
    try {
      bool charging = false;
      int? free;
      try {
        charging = await askScreen('battery and storage', device.isCharging, later: (_) => report()) ?? false;
      } catch (e) {
        debugPrint('isCharging failed: $e');
      }
      try {
        free = await device.freeBytes();
      } catch (e) {
        debugPrint('freeBytes failed: $e');
      }
      await _sink(
        DeviceConditions(
          network: networkKindFrom(_last, metered: await device.isMetered()),
          charging: charging,
          freeBytes: free,
        ),
      );
    } catch (e) {
      debugPrint('report conditions failed: $e');
    }
  }

  void stop() {
    _sub?.cancel();
    _timer?.cancel();
    _sub = null;
    _timer = null;
  }
}

final conditionsReporterProvider = Provider<ConditionsReporter>((ref) {
  final r = ConditionsReporter(device: ref.watch(sereneDeviceProvider));
  ref.onDispose(r.stop);
  return r;
});

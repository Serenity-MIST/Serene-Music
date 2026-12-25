/// The wake-up alarm of the PC app. Windows rings nothing for a closed app, so
/// Serene watches the clock itself while it is open (or beside the clock).
library;

import 'dart:async';

import '../alarm/alarm.dart';

class DesktopAlarm extends SereneAlarm {
  DesktopAlarm({this.now = DateTime.now, this.every = const Duration(seconds: 10)});
  final DateTime Function() now;
  final Duration every;

  /// A PC that slept through the alarm does not start music hours later.
  static const late = Duration(minutes: 10);

  ({DateTime at, String label})? _next;
  Timer? _clock;
  bool _fired = false;
  Future<void> Function()? _handler;

  /// The next of its [days] is set by `setPcAlarm` when it rang.
  @override
  Future<void> schedule(DateTime at, {String label = 'Serene alarm', int? minutes, Set<int> days = const {}}) async {
    _next = (at: at, label: label);
    _clock?.cancel();
    // Not one long timer: those stand still while the PC sleeps.
    _clock = Timer.periodic(every, (_) => check());
  }

  void check() {
    final n = _next;
    if (n == null || now().isBefore(n.at)) return;
    unawaited(cancel());
    // Called even when it is too late to ring, so the next day is set.
    _fired = now().difference(n.at) <= late;
    unawaited(_handler?.call() ?? Future<void>.value());
  }

  @override
  Future<void> cancel() async {
    _clock?.cancel();
    _clock = null;
    _next = null;
  }

  @override
  Future<({DateTime at, String label})?> next() async => _next;

  @override
  Future<bool> consumeAlarmLaunch() async {
    final f = _fired;
    _fired = false;
    return f;
  }

  @override
  void onAlarmFired(Future<void> Function() handler, {Future<void> Function()? onStop}) => _handler = handler;

  @override
  Future<void> openExactAlarmSettings() async {}
  @override
  Future<bool> requestNotificationPermission() async => true;
  @override
  Future<bool> canUseFullScreenIntent() async => true;
  @override
  Future<void> openFullScreenIntentSettings() async {}
}

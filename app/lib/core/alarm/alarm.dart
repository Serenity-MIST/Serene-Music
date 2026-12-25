import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/desktop.dart';
import '../desktop/desktop_alarm.dart';

/// Thrown when Android refuses exact alarms (Android 12+ setting is off).
class AlarmPermissionException implements Exception {
  const AlarmPermissionException([
    this.message = 'Exact alarms are not allowed. Turn on "Alarms & reminders" for Serene in system settings.',
  ]);

  final String message;

  @override
  String toString() => 'AlarmPermissionException: $message';
}

/// Wake-up alarm on Android, over the `music.serene/alarm` channel.
class SereneAlarm {
  const SereneAlarm();

  static const channel = MethodChannel('music.serene/alarm');

  /// With [days] (1 = Monday ... 7 = Sunday) and [minutes] after midnight, Android sets the
  /// next ring itself each time it rings, so the app needn't be opened in between.
  Future<void> schedule(DateTime at, {String label = 'Serene alarm', int? minutes, Set<int> days = const {}}) async {
    try {
      await channel.invokeMethod<void>('schedule', {
        'atMs': at.millisecondsSinceEpoch,
        'label': label,
        'minutes': ?minutes,
        if (days.isNotEmpty) 'days': days.toList()..sort(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'no_exact_permission') {
        throw const AlarmPermissionException();
      }
      rethrow;
    }
  }

  Future<void> cancel() => channel.invokeMethod<void>('cancel');

  Future<({DateTime at, String label})?> next() async {
    final m = await channel.invokeMapMethod<String, Object?>('next');
    if (m == null) return null;
    return (
      at: DateTime.fromMillisecondsSinceEpoch((m['atMs']! as num).toInt()),
      label: (m['label'] as String?) ?? 'Serene alarm',
    );
  }

  /// True once if the app was opened by the alarm, then false.
  Future<bool> consumeAlarmLaunch() async =>
      await channel.invokeMethod<bool>('consumeAlarmLaunch') ?? false;

  Future<void> openExactAlarmSettings() =>
      channel.invokeMethod<void>('openExactAlarmSettings');

  Future<bool> requestNotificationPermission() async =>
      await channel.invokeMethod<bool>('requestNotificationPermission') ??
      false;

  /// Android 14+: whether the alarm may open the app over the lock screen
  /// (the user grants "full-screen notifications" by hand). True on older
  /// versions.
  Future<bool> canUseFullScreenIntent() async =>
      await channel.invokeMethod<bool>('canUseFullScreenIntent') ?? true;

  /// Opens the system page where the user allows full-screen notifications.
  Future<void> openFullScreenIntentSettings() =>
      channel.invokeMethod<void>('openFullScreenIntentSettings');

  /// Runs [handler] when the alarm fires while the app is already open
  /// (Android calls `alarmFired` on this channel), and [onStop] when Stop is tapped on
  /// the alarm's notification.
  void onAlarmFired(Future<void> Function() handler, {Future<void> Function()? onStop}) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'alarmFired') await handler();
      if (call.method == 'alarmStop') await onStop?.call();
      return null;
    });
  }
}

final sereneAlarmProvider = Provider<SereneAlarm>((ref) => isDesktop ? DesktopAlarm() : const SereneAlarm());

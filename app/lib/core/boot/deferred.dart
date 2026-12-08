/// Runs the work Home doesn't need, only after the first frame.
library;

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Waits for [trigger] (the first frame), then runs [soon] at once (not
/// delayed by more than the frame wait), then after [idle] runs [later].
/// Each task is guarded: one failure never stops the others.
/// [onStarted] fires when the trigger has fired, [onDone] when all finished.
Future<void> runDeferred({
  required Future<void> trigger,
  required List<Future<void> Function()> soon,
  required List<Future<void> Function()> later,
  Duration idle = const Duration(milliseconds: 1500),
  void Function()? onStarted,
  void Function()? onDone,
}) async {
  await trigger;
  onStarted?.call();
  final soonRuns = [for (final t in soon) _guarded(t)];
  await Future<void>.delayed(idle);
  await Future.wait([...soonRuns, for (final t in later) _guarded(t)]);
  onDone?.call();
}

Future<void> _guarded(Future<void> Function() task) async {
  try {
    await task();
  } catch (e, s) {
    debugPrint('deferred task failed: $e\n$s');
  }
}

/// Schedules [after] for the next frame callback (used to mark `app_built`).
void afterThisFrame(VoidCallback after) =>
    SchedulerBinding.instance.addPostFrameCallback((_) => after());

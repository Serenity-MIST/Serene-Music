/// Start-up timing: one log line per boot step, in milliseconds since
/// `main()` began. Read on the phone with `adb logcat -s serene.boot flutter`
/// or in `files/core-log.txt` (lines start with `[app] [boot]`).
///
/// Line format: `[boot] step=<name> ms=<since main start> dt=<since previous step>`
/// Summary (written at `home_data_ready`):
/// `[boot] summary core_ready=<ms> first_frame=<ms> home_data_ready=<ms>`
library;

import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

import '../device/device_links.dart' show appLog;

/// The boot steps, in the order they happen.
abstract final class BootStep {
  static const main = 'main';
  static const rustLibLoaded = 'rust_lib_loaded';
  static const coreReady = 'core_ready';
  static const playerReady = 'player_ready';
  static const appBuilt = 'app_built';
  static const firstFrame = 'first_frame';
  static const homeDataReady = 'home_data_ready';
  static const deferredStarted = 'deferred_started';
  static const deferredDone = 'deferred_done';
}

/// One recorded step.
class BootMark {
  const BootMark(this.name, this.ms, this.dt, this.wall);

  final String name;

  /// Milliseconds since the stopwatch started (first thing in `main()`).
  final int ms;

  /// Milliseconds since the previous step (0 for the first).
  final int dt;

  /// Wall-clock time of the step.
  final DateTime wall;

  String get line => 'step=$name ms=$ms dt=$dt';
}

class BootTiming {
  BootTiming({
    Stopwatch? stopwatch,
    DateTime Function()? clock,
    void Function(String line)? consoleSink,
    void Function(String line)? fileSink,
  }) : _watch = (stopwatch ?? Stopwatch())..start(),
       _clock = clock ?? DateTime.now,
       _console = consoleSink ?? _defaultConsole,
       _file = fileSink;

  /// The one used by the app. Created (and its stopwatch started) the first
  /// time it is touched, which is the first line of `main()`.
  static final BootTiming instance = BootTiming();

  final Stopwatch _watch;
  final DateTime Function() _clock;
  final void Function(String line) _console;
  void Function(String line)? _file;
  final List<String> _pendingFile = [];
  final List<BootMark> _marks = [];

  List<BootMark> get marks => List.unmodifiable(_marks);

  /// Milliseconds recorded for [step], or null if it hasn't happened.
  int? msOf(String step) {
    for (final m in _marks) {
      if (m.name == step) return m.ms;
    }
    return null;
  }

  /// Sends lines to the core log file too. Lines written before this is
  /// called (the file needs the platform channels) are written now.
  void attachFileSink(void Function(String line) sink) {
    _file = sink;
    for (final l in _pendingFile) {
      sink(l);
    }
    _pendingFile.clear();
  }

  /// Records [step] once; a repeat of the same step is ignored.
  void mark(String step) {
    if (_marks.any((m) => m.name == step)) return;
    final ms = _watch.elapsedMilliseconds;
    final dt = _marks.isEmpty ? 0 : ms - _marks.last.ms;
    final m = BootMark(step, ms, dt, _clock());
    _marks.add(m);
    _emit(formatLine(m));
    if (step == BootStep.homeDataReady) _emit(summaryLine());
  }

  /// `[boot] step=<name> ms=<ms> dt=<dt>`
  static String formatLine(BootMark m) => '[boot] ${m.line}';

  /// `[boot] summary core_ready=… first_frame=… home_data_ready=…`
  String summaryLine() {
    String v(String s) => msOf(s)?.toString() ?? '?';
    return '[boot] summary core_ready=${v(BootStep.coreReady)} '
        'first_frame=${v(BootStep.firstFrame)} '
        'home_data_ready=${v(BootStep.homeDataReady)}';
  }

  void _emit(String line) {
    try {
      _console(line);
    } catch (_) {
      /* logging never breaks the app */
    }
    final f = _file;
    if (f == null) {
      _pendingFile.add(line);
      return;
    }
    try {
      f(line);
    } catch (_) {}
  }

  static void _defaultConsole(String line) {
    developer.log(line, name: 'serene.boot');
    debugPrint(line);
  }
}

/// Shortcut for the app-wide timer.
BootTiming get bootTiming => BootTiming.instance;

/// Wires the app-wide timer to `files/core-log.txt` (needs the binding).
void attachBootFileLog() => BootTiming.instance.attachFileSink(appLog);

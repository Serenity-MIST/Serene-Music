/// Everything the app asks the core for passes here, so the log can say what
/// failed, what took long, and once a minute how much was asked. Names and
/// times only, never what was asked for.
library;

import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../core/player/log_safe.dart';
import 'app_log.dart';
import 'slow_watch.dart';

class CoreCalls {
  CoreCalls({void Function(String line)? log, this.every = const Duration(minutes: 1)}) : _log = log ?? ((l) => AppLog.line('core-call', l));

  final void Function(String line) _log;
  final Duration every;

  static const slow = Duration(seconds: 1);

  /// A call the screen waits for is felt much sooner.
  static const slowOnScreen = Duration(milliseconds: 50);

  final _calls = <String, (int, int, int)>{}; // times, failed, longest ms
  final _said = <String, DateTime>{};
  Timer? _timer;

  void done(String name, Duration took, {Object? error, bool onScreen = false}) {
    final (n, bad, worst) = _calls[name] ?? (0, 0, 0);
    final ms = took.inMilliseconds;
    _calls[name] = (n + 1, bad + (error == null ? 0 : 1), ms > worst ? ms : worst);
    _timer ??= Timer(every, _tally);
    if (error != null) {
      _once('$name failed after $ms ms on ${ScreenNow.name}: ${logReason(error)}', '$name ${logReason(error)}');
    } else if (took >= (onScreen ? slowOnScreen : slow)) {
      _once('$name took $ms ms${onScreen ? ', and the screen waited for it' : ''}, on ${ScreenNow.name}', '$name slow');
    }
  }

  /// The same thing at most every 10 seconds; the tally counts them all.
  void _once(String line, String key) {
    final now = DateTime.now();
    final last = _said[key];
    if (last != null && now.difference(last) < const Duration(seconds: 10)) return;
    if (_said.length > 200) _said.clear();
    _said[key] = now;
    _log(line);
  }

  void _tally() {
    _timer = null;
    final all = _calls.entries.toList()..sort((a, b) => b.value.$3.compareTo(a.value.$3));
    final n = all.fold(0, (s, e) => s + e.value.$1);
    _calls.clear();
    // Longest first; a few names say enough.
    final names = [
      for (final e in all.take(12)) '${e.key} ${e.value.$1}x up to ${e.value.$3} ms${e.value.$2 > 0 ? ' (${e.value.$2} did not work)' : ''}',
    ];
    _log('last minute: $n calls; ${names.join(', ')}${all.length > 12 ? ', and ${all.length - 12} other kinds' : ''}');
  }

  void stop() => _timer?.cancel();
}

/// flutter_rust_bridge's own handler, with [CoreCalls] listening.
class LoggedCoreHandler extends BaseHandler {
  LoggedCoreHandler([CoreCalls? calls]) : calls = calls ?? CoreCalls();
  final CoreCalls calls;

  @override
  Future<S> executeNormal<S, E extends Object>(NormalTask<S, E> task) {
    final answer = super.executeNormal(task);
    // A stream's call lasts as long as the stream: no length to speak of.
    if (task.argValues.any((a) => a is RustStreamSink)) return answer;
    final name = task.constMeta.debugName;
    final clock = Stopwatch()..start();
    unawaited(answer.then<void>((_) => calls.done(name, clock.elapsed), onError: (Object e) => calls.done(name, clock.elapsed, error: e)));
    return answer;
  }

  @override
  S executeSync<S, E extends Object, WireSyncType>(SyncTask<S, E, WireSyncType> task) {
    final name = task.constMeta.debugName;
    final clock = Stopwatch()..start();
    try {
      final v = super.executeSync(task);
      calls.done(name, clock.elapsed, onScreen: true);
      return v;
    } catch (e) {
      calls.done(name, clock.elapsed, error: e, onScreen: true);
      rethrow;
    }
  }
}

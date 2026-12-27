/// The app's own log file, `logs/app-log.txt`, kept next to the core's log so
/// one "Share logs" bundle can carry both. Nothing is sent anywhere.
///
/// Line format matches the core's (`HH:MM:SS.mmm <text>`, local time):
/// `12:00:00.123 [tag] message`. Every line is redacted first (tokens, cookies,
/// emails, URL queries, long secrets). Lines are queued in memory and written
/// in short batches; errors and app pause flush at once.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

const appLogFileName = 'app-log.txt';
const coreLogFileName = 'core-log.txt';

/// `<external files>/logs` (falls back to the app support folder when there is
/// no external one, e.g. tests and PC), created. Null if unavailable.
Future<Directory?> serenelogsDir() async {
  try {
    Directory? base;
    try {
      base = await getExternalStorageDirectory();
    } catch (_) {}
    base ??= await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}logs');
    await dir.create(recursive: true);
    return dir;
  } catch (_) {
    return null;
  }
}

/// Pass as `runZonedGuarded(..., zoneSpecification: appLogZoneSpec)` so plain
/// `print` lines are logged too.
final ZoneSpecification appLogZoneSpec = ZoneSpecification(
  print: (self, parent, zone, line) {
    AppLog._onZonePrint(line);
    parent.print(zone, line);
  },
);

class AppLog {
  AppLog._();

  /// Size cap before the file is moved to `app-log.txt.1`.
  @visibleForTesting
  static int maxBytes = 5 * 1024 * 1024;

  static const _batch = Duration(milliseconds: 250);
  static const _maxPending = 4000; // lines kept before the file is open
  static const _maxLine = 8000;
  static const _maxError = 16000;

  static bool _started = false;
  static File? _file;
  static Directory? _dir;
  static int _size = 0;
  static final List<String> _buf = [];
  static Timer? _timer;
  static Future<void> _chain = Future.value();
  static int _writeFailures = 0;

  static DebugPrintCallback? _origDebugPrint;
  static FlutterExceptionHandler? _prevFlutter;
  static bool Function(Object, StackTrace)? _prevPlatform;
  static _Lifecycle? _lifecycle;

  // debugPrint lines about to reach `print` again; the zone skips them once.
  static final Map<String, int> _viaDebugPrint = {};
  // Recently captured debugPrint lines, so "[app] <same text>" is dropped.
  static const _dupWindow = Duration(seconds: 2);
  static const _recentMax = 64;
  static final List<(String, DateTime)> _recent = [];

  /// Clock for the duplicate window (tests replace it).
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static void _remember(String m) {
    if (_recent.length >= _recentMax) _recent.removeAt(0);
    _recent.add((m, clock()));
  }

  /// True for an "[app] " line whose remainder was captured within the last 2 seconds.
  static bool _isRecentDuplicate(String m) {
    const prefix = '[app] ';
    if (!m.startsWith(prefix)) return false;
    final rest = m.substring(prefix.length);
    final now = clock();
    for (final (text, at) in _recent) {
      if (text == rest && now.difference(at) < _dupWindow) return true;
    }
    return false;
  }

  static Object? _lastError;
  static DateTime _lastErrorAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// The folder of the log files, once started (null if none was available).
  static Directory? get directory => _dir;

  /// The current log file, once started.
  static File? get file => _file;

  /// Opens the file and installs the hooks. Safe to call twice.
  static Future<void> start({Directory? dir}) async {
    if (_started) return;
    _started = true;
    try {
      final d = dir ?? await serenelogsDir();
      if (d != null) {
        _dir = d;
        final f = File('${d.path}${Platform.pathSeparator}$appLogFileName');
        try {
          _size = await f.exists() ? await f.length() : 0;
        } catch (_) {
          _size = 0;
        }
        _file = f;
      }
    } catch (_) {}
    _installHooks();
    line('app', 'log started');
  }

  static void _installHooks() {
    try {
      final orig = debugPrint;
      _origDebugPrint = orig;
      debugPrint = (String? message, {int? wrapWidth}) {
        try {
          final m = message ?? '';
          for (final l in m.split('\n')) {
            if (_viaDebugPrint.length > 500) _viaDebugPrint.clear();
            _viaDebugPrint[l] = (_viaDebugPrint[l] ?? 0) + 1;
          }
          if (!_isRecentDuplicate(m)) line('dart', m);
          _remember(m);
        } catch (_) {}
        orig(message, wrapWidth: wrapWidth);
      };
    } catch (_) {}
    try {
      final prev = FlutterError.onError;
      _prevFlutter = prev;
      FlutterError.onError = (details) {
        error(details.exception, details.stack, tag: 'flutter-error');
        (prev ?? FlutterError.presentError)(details);
      };
    } catch (_) {}
    try {
      final prev = PlatformDispatcher.instance.onError;
      _prevPlatform = prev;
      PlatformDispatcher.instance.onError = (e, s) {
        error(e, s, tag: 'platform-error');
        return prev?.call(e, s) ?? false;
      };
    } catch (_) {}
    try {
      final o = _Lifecycle();
      WidgetsBinding.instance.addObserver(o);
      _lifecycle = o;
    } catch (_) {
      // No binding yet: the file still works, only the pause flush is lost.
    }
  }

  /// Adds one line. Safe from anywhere; never throws.
  static void line(String tag, String message) {
    try {
      _add('[$tag] ${_clip(redact(message), _maxLine)}');
    } catch (_) {}
  }

  /// Logs an error with its stack and writes it out at once. The same error
  /// object logged twice within 2 seconds (e.g. by the crash log as well) is
  /// written once.
  static void error(Object error, StackTrace? stack, {String tag = 'error'}) {
    try {
      final now = DateTime.now();
      if (identical(error, _lastError) &&
          now.difference(_lastErrorAt) < const Duration(seconds: 2)) {
        return;
      }
      _lastError = error;
      _lastErrorAt = now;
      final text = '$error\n${stack ?? StackTrace.empty}';
      _add('[$tag] ${_clip(redact(text), _maxError)}');
      unawaited(flush());
    } catch (_) {}
  }

  static void _onZonePrint(String text) {
    try {
      final n = _viaDebugPrint[text];
      if (n != null && n > 0) {
        if (n == 1) {
          _viaDebugPrint.remove(text);
        } else {
          _viaDebugPrint[text] = n - 1;
        }
        return;
      }
      line('print', text);
    } catch (_) {}
  }

  static const _atOnce = ['[player]', '[dj]', '[eq]', '[app] lifecycle', '[app-exit]'];

  /// Writes what is queued before returning: for the moment the Dart side ends.
  static void flushNow() {
    final f = _file;
    if (f == null || _buf.isEmpty) return;
    final bytes = utf8.encode(_buf.join());
    _buf.clear();
    try {
      f.writeAsBytesSync(bytes, mode: FileMode.append);
      _size += bytes.length;
    } catch (_) {
      _writeFailures++;
    }
  }

  static String? _day;

  static void _add(String body) {
    final now = DateTime.now();
    final stamp = _stamp(now);
    // A date line first thing each day (and at start), so lines from different days are told apart.
    final day = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    if (day != _day) {
      _day = day;
      if (_buf.length >= _maxPending) _buf.removeAt(0);
      _buf.add('$stamp [day] $day\n');
    }
    // Continuation lines (stacks, multi-line messages) are indented.
    final text = body.trimRight().replaceAll('\n', '\n    ');
    if (_buf.length >= _maxPending) _buf.removeAt(0);
    _buf.add('$stamp $text\n');
    if (_file != null && _atOnce.any(text.contains)) {
      // The lines that matter most when the app dies a moment later.
      unawaited(flush());
      return;
    }
    if (_file != null && _timer == null) _timer = Timer(_batch, () => unawaited(flush()));
  }

  /// `HH:MM:SS.mmm`, local time, like the core's `%H:%M:%S%.3f`.
  static String _stamp(DateTime t) {
    String p(int v, int w) => v.toString().padLeft(w, '0');
    return '${p(t.hour, 2)}:${p(t.minute, 2)}:${p(t.second, 2)}.${p(t.millisecond, 3)}';
  }

  /// Writes everything queued so far. Never throws.
  static Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    _chain = _chain.then((_) => _drain()).catchError((Object _) {});
    return _chain;
  }

  static Future<void> _drain() async {
    final f = _file;
    if (f == null || _buf.isEmpty) return;
    final bytes = utf8.encode(_buf.join());
    _buf.clear();
    try {
      if (_size > 0 && _size + bytes.length > maxBytes) {
        final old = File('${f.path}.1');
        if (await old.exists()) await old.delete();
        await f.rename(old.path);
        _size = 0;
      }
      await f.writeAsBytes(bytes, mode: FileMode.append, flush: true);
      _size += bytes.length;
    } catch (_) {
      // Never log from here (it would loop): count it and drop the batch.
      _writeFailures++;
    }
  }

  /// Lines not written yet; all of them while no file is open (for tests).
  @visibleForTesting
  static List<String> get waiting => List.of(_buf);

  /// How many batches could not be written (for tests).
  @visibleForTesting
  static int get writeFailures => _writeFailures;

  /// Takes every hook off and forgets the file (tests only).
  @visibleForTesting
  static Future<void> resetForTests() async {
    await flush();
    _day = null;
    if (_origDebugPrint != null) debugPrint = _origDebugPrint!;
    if (_started) {
      FlutterError.onError = _prevFlutter;
      PlatformDispatcher.instance.onError = _prevPlatform;
    }
    final o = _lifecycle;
    if (o != null) {
      try {
        WidgetsBinding.instance.removeObserver(o);
      } catch (_) {}
    }
    _lifecycle = null;
    _origDebugPrint = null;
    _prevFlutter = null;
    _prevPlatform = null;
    _started = false;
    _file = null;
    _dir = null;
    _size = 0;
    _buf.clear();
    _viaDebugPrint.clear();
    _recent.clear();
    clock = DateTime.now;
    _lastError = null;
    _writeFailures = 0;
    maxBytes = 5 * 1024 * 1024;
  }

  static String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}...';

  // ---------------------------------------------------------------- redaction

  static final _jwt = RegExp(r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*');
  static final _bearer = RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false);
  static final _cookie = RegExp(r'\b(Set-Cookie|Cookie)\s*:[^\r\n]*', caseSensitive: false);
  static final _sbKey = RegExp(r'\bsb_(?:publishable|secret)_[A-Za-z0-9_-]+');
  static final _url = RegExp(r'\b[a-z][a-z0-9+.-]*://[^\s"<>)\]]+', caseSensitive: false);
  static final _jsonSecret = RegExp(
    r'("(?:access_token|refresh_token|id_token|apikey|api_key|anon_key|key|token|password|secret|authorization)"\s*:\s*)"[^"]*"',
    caseSensitive: false,
  );
  static final _kvLong = RegExp(
    r'\b((?:access_token|refresh_token|id_token|apikey|api_key|anon_key|password|secret)\s*[=:]\s*)[^\s&"\x27,;]+',
    caseSensitive: false,
  );
  static final _kvShort = RegExp(
    r'\b((?:key|token)\s*=\s*)[^\s&"\x27,;]+',
    caseSensitive: false,
  );
  /// The person's name in a Windows path.
  static final _home = RegExp(r'([A-Za-z]:[\\/]+Users[\\/]+)[^\\/\s"\x27]+(?: [^\\/\s"\x27]+)*(?=[\\/])');
  static final _email = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');
  static final _hex = RegExp(r'\b[0-9a-fA-F]{32,}\b');
  static final _blob = RegExp(r'[A-Za-z0-9+_]{32,}={0,2}');

  /// Removes secrets and personal bits from one line. Ordinary words, song
  /// titles and track ids stay readable.
  static String redact(String s) {
    var o = s;
    o = o.replaceAll(_jwt, '[redacted]');
    o = o.replaceAllMapped(_bearer, (_) => 'Bearer [redacted]');
    o = o.replaceAllMapped(_cookie, (m) => '${m[1]}: [redacted]');
    o = o.replaceAll(_sbKey, '[redacted]');
    o = o.replaceAllMapped(_url, (m) {
      final u = m[0]!;
      final cut = u.indexOf(RegExp('[?#]'));
      return cut < 0 ? u : '${u.substring(0, cut)}?…';
    });
    o = o.replaceAllMapped(_jsonSecret, (m) => '${m[1]}"[redacted]"');
    o = o.replaceAllMapped(_kvLong, (m) => '${m[1]}[redacted]');
    o = o.replaceAllMapped(_kvShort, (m) => '${m[1]}[redacted]');
    o = o.replaceAllMapped(_home, (m) => '${m[1]}[me]');
    o = o.replaceAll(_email, '[email]');
    o = o.replaceAll(_hex, '[redacted]');
    o = o.replaceAllMapped(_blob, (m) {
      final t = m[0]!;
      // Long snake_case names have no digits; a secret mixes letters and digits.
      return RegExp('[0-9]').hasMatch(t) && RegExp('[A-Za-z]').hasMatch(t) ? '[redacted]' : t;
    });
    return o;
  }
}

class _Lifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    AppLog.line('app', 'lifecycle ${state.name}');
    if (state == AppLifecycleState.detached) AppLog.flushNow();
  }
}

/// What the log calls a page: the route's settings name, else its class.
String routeLogName(Route<dynamic> r) => r.settings.name ?? '${r.runtimeType}';

/// One line per navigation: `route push <name>`, `route pop <name>`,
/// `route replace <new> (was <old>)`. The name is the route's settings name,
/// else its class (give routes a `RouteSettings(name: ...)` for useful names).
class AppLogRouteObserver extends NavigatorObserver {
  AppLogRouteObserver({this.skipFirst = false});

  /// Leaves out the first page (a tab's own, which is always there).
  final bool skipFirst;

  static String _name(Route<dynamic>? r) => r == null ? 'none' : routeLogName(r);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (skipFirst && previousRoute == null) return;
    AppLog.line('nav', 'route push ${_name(route)}');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      AppLog.line('nav', 'route pop ${_name(route)}');

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      AppLog.line('nav', 'route replace ${_name(newRoute)} (was ${_name(oldRoute)})');

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      AppLog.line('nav', 'route remove ${_name(route)}');
}

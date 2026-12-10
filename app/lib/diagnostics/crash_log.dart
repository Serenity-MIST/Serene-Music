/// A small crash log kept only on this device. Nothing is sent anywhere.
///
/// Files in [dir]: `crash.log` (current), `crash.1.log`, `crash.2.log` (older).
/// Each entry is one line of JSON: time, app version, error, stack.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_log.dart';
import 'app_version.dart';

class CrashEntry {
  const CrashEntry({
    required this.time,
    required this.version,
    required this.error,
    required this.stack,
  });
  final DateTime time;
  final String version;
  final String error;
  final String stack;

  Map<String, Object?> toJson() => {
    't': time.toUtc().toIso8601String(),
    'v': version,
    'e': error,
    's': stack,
  };

  static CrashEntry? tryParse(String line) {
    try {
      final m = jsonDecode(line);
      if (m is! Map) return null;
      return CrashEntry(
        time: DateTime.parse(m['t'] as String),
        version: (m['v'] ?? '') as String,
        error: (m['e'] ?? '') as String,
        stack: (m['s'] ?? '') as String,
      );
    } catch (_) {
      return null;
    }
  }

  /// Plain text for copying and sharing.
  String toText() =>
      '${time.toUtc().toIso8601String()}  Serene $version\n$error\n$stack';
}

class CrashLog {
  CrashLog(
    this.dir, {
    this.maxFileBytes = 256 * 1024,
    this.oldFiles = 2,
    String? version,
  }) : _version = version; // ignore: prefer_initializing_formals

  /// Set once at start-up; null before that (and in tests).
  static CrashLog? instance;

  final Directory dir;
  final int maxFileBytes;
  final int oldFiles;
  final String? _version;

  /// Written on each entry: the one given, else the running app's version.
  String get version => _version ?? runningAppVersion;

  Future<void> _queue = Future.value();

  File _file(int n) => File('${dir.path}/${n == 0 ? 'crash.log' : 'crash.$n.log'}');

  /// Records one error. Never throws.
  Future<void> record(Object error, StackTrace? stack, {DateTime? at}) {
    // Every crash entry also goes to the app log (whichever handler order
    // main.dart installs in).
    AppLog.error(error, stack, tag: 'crash');
    final next = _queue.then((_) => _write(error, stack, at ?? DateTime.now()));
    _queue = next.catchError((Object _) {});
    return _queue;
  }

  Future<void> _write(Object error, StackTrace? stack, DateTime at) async {
    try {
      await dir.create(recursive: true);
      var line = jsonEncode(CrashEntry(
        time: at,
        version: version,
        error: error.toString(),
        stack: (stack ?? StackTrace.empty).toString(),
      ).toJson());
      // A single huge entry must still fit in one file.
      if (line.length + 1 > maxFileBytes) {
        line = jsonEncode(CrashEntry(
          time: at,
          version: version,
          error: _clip(error.toString(), maxFileBytes ~/ 4),
          stack: _clip((stack ?? StackTrace.empty).toString(), maxFileBytes ~/ 4),
        ).toJson());
      }
      final bytes = utf8.encode('$line\n');
      final cur = _file(0);
      if (await cur.exists() && await cur.length() + bytes.length > maxFileBytes) {
        await _rotate();
      }
      await cur.writeAsBytes(bytes, mode: FileMode.append, flush: true);
    } catch (_) {
      // The crash log must never cause a crash.
    }
  }

  static String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}...';

  Future<void> _rotate() async {
    final last = _file(oldFiles);
    if (await last.exists()) await last.delete();
    for (var i = oldFiles - 1; i >= 0; i--) {
      final f = _file(i);
      if (await f.exists()) await f.rename(_file(i + 1).path);
    }
  }

  /// All entries, newest first.
  Future<List<CrashEntry>> read() async {
    final out = <CrashEntry>[];
    try {
      // Oldest file first, so reversing the whole list gives newest first.
      for (var i = oldFiles; i >= 0; i--) {
        final f = _file(i);
        if (!await f.exists()) continue;
        for (final line in const LineSplitter().convert(await f.readAsString())) {
          if (line.trim().isEmpty) continue;
          final e = CrashEntry.tryParse(line);
          if (e != null) out.add(e);
        }
      }
    } catch (_) {}
    return out.reversed.toList();
  }

  Future<void> clear() async {
    await _queue;
    for (var i = 0; i <= oldFiles; i++) {
      try {
        final f = _file(i);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// Everything as plain text, newest first.
  Future<String> asText() async =>
      (await read()).map((e) => e.toText()).join('\n\n----\n\n');

  /// Writes the text to a file that can be shared; null if the log is empty.
  Future<File?> exportFile() async {
    final entries = await read();
    if (entries.isEmpty) return null;
    final f = File('${dir.path}/serene-crash-log.txt');
    await f.writeAsString(entries.map((e) => e.toText()).join('\n\n----\n\n'));
    return f;
  }
}

/// Records [error] in the device crash log if one is set up. Never throws.
void reportCrash(Object error, StackTrace? stack) {
  final log = CrashLog.instance;
  if (log != null) {
    unawaited(log.record(error, stack));
  } else {
    AppLog.error(error, stack, tag: 'crash');
  }
}

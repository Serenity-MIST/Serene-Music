import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/desktop/desktop.dart';
import 'app_log.dart';
import 'device_events.dart' show deviceModelLine;
import 'log_markdown.dart';

/// The most of each log file that goes into the bundle (its newest end), so sharing stays small.
const logBundleMaxBytesPerFile = 8 * 1024 * 1024;

/// What the core (logging.rs) calls its older half.
const _oldCoreLog = 'core-log.1.txt';

/// What Android's side writes (PhoneLog.kt).
const _phoneLog = 'phone-log.txt';

/// Android's own reports of native crashes and freezes (CrashTrace.kt).
const crashTracePrefix = 'native-crash-';
const _maxTraces = 5;

/// The files in a bundle, oldest first: the core's log, then the app's. A file that is missing
/// says "(not found)"; a missing rotated copy is left out, since most phones never have one.
const logBundleFileNames = <String>[
  _oldCoreLog,
  coreLogFileName,
  '$appLogFileName.1',
  appLogFileName,
  '$_phoneLog.1',
  _phoneLog,
];

/// Reads the last [maxBytes] of [name] in the logs folder, or null if it is missing.
typedef LogFileReader = Future<List<int>?> Function(String name, int maxBytes);

/// What the phone can say about itself when Android's side doesn't answer ([deviceModelLine]).
String defaultDeviceLine() {
  try {
    return '${Platform.operatingSystem} · ${Platform.operatingSystemVersion}';
  } catch (_) {
    return 'unknown';
  }
}

/// The last [maxBytes] of the file at [path], or null if it is not there.
Future<List<int>?> readLogTail(String path, int maxBytes) async {
  final f = File(path);
  if (!await f.exists()) return null;
  final raf = await f.open();
  try {
    final len = await raf.length();
    final start = math.max(0, len - maxBytes);
    await raf.setPosition(start);
    return await raf.read(len - start);
  } finally {
    await raf.close();
  }
}

/// Makes one file of the app's logs to share. By default it is Markdown (see log_markdown.dart):
/// a summary, closes and crashes, grouped problems, then lines by category ([markdown] false gives the
/// old plain text). Every header value goes through [AppLog.redact].
/// Nothing leaves the phone here; the caller decides what to do with the file.
///
/// Injectable for tests: [logsDir] (else the app's logs folder), [readFile], [outDir] (else the
/// temp folder), [now], [flush] and [redact].
Future<File> buildLogBundle({
  required String appVersion,
  required String coreVersion,
  required List<String> sources,
  String? device,
  Directory? logsDir,
  Directory? supportDir,
  LogFileReader? readFile,
  Directory? outDir,
  DateTime? now,
  Future<void> Function()? flush,
  String Function(String)? redact,
  int maxBytesPerFile = logBundleMaxBytesPerFile,
  bool markdown = true,
}) async {
  final red = redact ?? AppLog.redact;
  try {
    await (flush ?? AppLog.flush)();
  } catch (_) {}
  final when = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp = '${when.year}${two(when.month)}${two(when.day)}-${two(when.hour)}${two(when.minute)}';

  var dir = logsDir;
  if (dir == null && readFile == null) {
    try {
      dir = await serenelogsDir();
    } catch (_) {}
  }
  final read = readFile ?? (dir == null ? (String n, int m) async => null : (String n, int m) => readLogTail('${dir!.path}/$n', m));
  Directory? support = supportDir;
  if (support == null && readFile == null) {
    try {
      support = await getApplicationSupportDirectory();
    } catch (_) {}
  }
  final logsLabel = dir?.path ?? 'logs folder';

  var phone = device;
  if (phone == null && readFile == null) phone = await deviceModelLine();
  final texts = <String, String>{};
  final out = StringBuffer()
    ..writeln('Serene logs')
    ..writeln('Made: ${when.toIso8601String()}')
    ..writeln('App version: ${red(appVersion)}')
    ..writeln('Core version: ${red(coreVersion)}')
    ..writeln('Phone: ${red(phone ?? defaultDeviceLine())}')
    ..writeln('Sources (${sources.length}):');
  if (sources.isEmpty) out.writeln('  (none installed)');
  for (final s in sources) {
    out.writeln('  ${red(s)}');
  }

  for (final name in logBundleFileNames) {
    List<int>? bytes;
    var from = logsLabel;
    try {
      bytes = await read(name, maxBytesPerFile);
    } catch (_) {}
    // Core still writes its log to the app support folder until it moves to the logs folder.
    final isCore = name == coreLogFileName || name == _oldCoreLog;
    if (bytes == null && isCore && support != null) {
      try {
        bytes = await readLogTail('${support.path}/$name', maxBytesPerFile);
        from = support.path;
      } catch (_) {}
    }
    final rotated = name == _oldCoreLog || name.endsWith('.1');
    final isPhone = name.startsWith(_phoneLog);
    if (bytes == null && (rotated || isPhone)) continue;
    out
      ..writeln()
      ..writeln('===== $name${bytes == null ? '' : ' (from $from)'} =====');
    if (bytes == null) {
      out.writeln('(not found)');
      continue;
    }
    var text = utf8.decode(bytes, allowMalformed: true);
    if (bytes.length >= maxBytesPerFile) {
      // Started part way through a line: say so and start at the next full line.
      final nl = text.indexOf('\n');
      text = '(earlier lines left out to keep this small)\n${nl >= 0 ? text.substring(nl + 1) : text}';
    }
    // The other files are blanked as they are written.
    if (isPhone) text = red(text);
    out.write(text);
    if (!text.endsWith('\n')) out.writeln();
    final key = isCore ? 'core' : (isPhone ? 'phone' : 'app');
    texts[key] = '${texts[key] ?? ''}$text\n';
  }

  final traces = await _crashTraces(dir);
  for (final (name, text) in traces) {
    out
      ..writeln()
      ..writeln('===== $name =====')
      ..writeln(red(text));
  }

  final target = outDir ?? await getTemporaryDirectory();
  await target.create(recursive: true);
  if (!markdown) {
    final file = File('${target.path}/serene-logs-$stamp.txt');
    await file.writeAsString(out.toString(), flush: true);
    return file;
  }
  final md = formatLogMarkdown(
    header: {
      'Made': when.toIso8601String(),
      'App version': red(appVersion),
      'Core version': red(coreVersion),
      isDesktop ? 'PC' : 'Phone': red(phone ?? defaultDeviceLine()),
    },
    sources: [for (final s in sources) red(s)],
    core: parseLog(texts['core'] ?? '', 'core'),
    app: mergeByTime(parseLog(texts['app'] ?? '', 'app'), parseLog(texts['phone'] ?? '', 'app')),
  );
  final reports = StringBuffer(md);
  if (traces.isNotEmpty) reports.writeln("\n## Android's crash reports");
  for (final (name, text) in traces) {
    reports.writeln('\n### $name\n\n```\n${red(text).trimRight()}\n```');
  }
  final file = File('${target.path}/serene-logs-$stamp.md');
  await file.writeAsString(reports.toString(), flush: true);
  return file;
}

/// The newest crash reports, newest first: file name (with its time) and text.
Future<List<(String, String)>> _crashTraces(Directory? dir) async {
  if (dir == null) return const [];
  try {
    final files = [
      await for (final f in dir.list())
        if (f is File && f.uri.pathSegments.last.startsWith(crashTracePrefix)) f,
    ]..sort((a, b) => b.path.compareTo(a.path));
    return [
      for (final f in files.take(_maxTraces)) (f.uri.pathSegments.last, await f.readAsString()),
    ];
  } catch (_) {
    return const [];
  }
}

/// Opens the Android share sheet for [file]. Tests swap it.
final shareLogFileProvider = Provider<Future<void> Function(File file)>(
  (ref) => (file) async {
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], subject: 'Serene logs'));
  },
);

/// Asks where to keep [file] on the phone (Downloads by default) and saves it
/// there; false when the person backed out. Tests swap it.
final saveLogFileProvider = Provider<Future<bool> Function(File file)>(
  (ref) => (file) async {
    final at = await FilePicker.saveFile(
      dialogTitle: 'Save logs',
      fileName: file.uri.pathSegments.last,
      bytes: await file.readAsBytes(),
      mimeType: 'text/plain',
    );
    return at != null;
  },
);

/// The folder the bundle is written to (the app cache, so Android may clear it). Tests swap it.
final logBundleDirProvider = Provider<Future<Directory> Function()>((ref) => getTemporaryDirectory);

/// The folder the logs are read from; null means the default. Tests swap it.
final logsDirOverrideProvider = Provider<Directory?>((ref) => null);

/// The app support folder (where today's core log is); null means the default. Tests swap it.
final logSupportDirOverrideProvider = Provider<Directory?>((ref) => null);

/// Writes pending app log lines to disk before the bundle is read. Tests swap it.
final logFlushProvider = Provider<Future<void> Function()>((ref) => AppLog.flush);

/// The phone line for the header. Tests swap it.
final logDeviceLineProvider = Provider<Future<String?> Function()>((ref) => deviceModelLine);

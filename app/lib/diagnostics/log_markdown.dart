/// Turns the raw log files into one Markdown file that is easy to read: a summary, every
/// time the app closed or crashed (with what happened just before), the problems grouped
/// with how often each happened, then every line sorted into categories.
library;

/// One log entry (a line and any indented lines under it, such as a stack).
class LogEntry {
  LogEntry({required this.time, required this.day, required this.file, required this.level, required this.category, required this.text, required this.index});

  /// `HH:MM:SS.mmm` as written.
  final String time;

  /// `YYYY-MM-DD` when the log said so (the app log writes the day), else ''.
  final String day;

  /// `core` or `app`.
  final String file;

  /// ERROR, WARN or INFO.
  final String level;
  final String category;
  final String text;

  /// Position in its file, to keep the order.
  final int index;

  String get stamp => time.isEmpty ? '-' : (day.isEmpty ? '(no date) $time' : '$day $time');
}

/// The categories, in the order they are shown.
const logCategories = <String>[
  'Crashes and app closes',
  'Memory on this PC',
  'Taps and messages',
  'Playback',
  'Bluetooth and car',
  'Network',
  'Sync and account',
  'Music sources',
  'Downloads',
  'Import',
  'App screens',
  'Slow moments',
  'Themes',
  'Calls to the core',
  'Settings',
  'Other',
];

final _coreLine = RegExp(r'^(?:(\d{4}-\d\d-\d\d) )?(\d\d:\d\d:\d\d\.\d{3})\s+(TRACE|DEBUG|INFO|WARN|ERROR)\s+(\S+?):?\s(.*)$');
final _appLine = RegExp(r'^(\d\d:\d\d:\d\d\.\d{3}) \[([^\]]+)\] ?(.*)$');
final _innerTags = RegExp(r'^(?:\[([^\]]+)\] ?)+');

/// Which category a line belongs to, from its tags or source and its words.
String categoryOf(String source, String text) {
  final s = '$source $text'.toLowerCase();
  if (s.contains('[pc-memory]') || s.contains('[pc]') || s.contains('[window]') || const ['pc-memory', 'pc', 'window'].contains(source)) return 'Memory on this PC';
  // By their own tag, whatever words are on the button.
  if (s.startsWith('[tap]') || s.startsWith('[message]')) return 'Taps and messages';
  if (s.startsWith('[core-call]')) return 'Calls to the core';
  if (s.startsWith('[settings]')) return 'Settings';
  if (s.startsWith('[page-error]')) return 'App screens';
  if (s.startsWith('[theme]') || source == 'theme') return 'Themes';
  bool has(List<String> words) => words.any(s.contains);
  if (has(['app-exit', 'memory', 'flutter-error', 'platform-error', 'crash', 'log started', 'lifecycle', 'core started', 'panicked', 'in the same process', '[phone', '[windows]', 'mpv_guard'])) {
    return 'Crashes and app closes';
  }
  if (source.contains('slow')) return 'Slow moments';
  // Before Bluetooth: these lines name the speaker the song plays on.
  if (has(['[sound]', '[volume]', 'loudness of the song'])) return 'Playback';
  if (has(['[bluetooth]', 'bluetooth', 'media-button', 'headset', '[audio]', '[focus]', 'unplugged', 'becoming noisy'])) {
    return 'Bluetooth and car';
  }
  if (has(['history import', 'history_import', 'import', 'library_tools'])) return 'Import';
  if (has(['serene_downloads', 'download'])) return 'Downloads';
  if (has(['serene_api::player', '[player]', 'matcher::resolve', 'stream', 'playback', 'queue', 'now playing', 'audio_handler', 'mpv'])) {
    return 'Playback';
  }
  if (has(['[network]', 'connectivity', 'offline', 'no connection'])) return 'Network';
  if (has(['serene_sync', '[auth]', 'sign-in', 'signed in', 'sync'])) return 'Sync and account';
  if (has(['serene_plugin_host', 'serene_catalog', 'serene_sources', 'plugin', 'serene_matcher'])) return 'Music sources';
  if (has(['[nav]', '[home]', '[boot]', 'flutter', '[dart]', '[print]', 'route'])) return 'App screens';
  return 'Other';
}

String _levelOf(String tagChain, String text) {
  if (tagChain == 'tap' || tagChain == 'settings') return 'INFO';
  final t = '$tagChain $text'.toLowerCase();
  if (tagChain.contains('error') || tagChain == 'app-exit' || t.contains('exception') || t.contains('panicked')) return 'ERROR';
  if (t.contains('failed') || t.contains('error') || t.contains("couldn't") || t.contains('could not') || t.contains('timed out')) return 'WARN';
  return 'INFO';
}

/// Reads one log file's text into entries. [file] is `core` or `app`.
List<LogEntry> parseLog(String text, String file) {
  final out = <LogEntry>[];
  var day = '';
  String? time, level, cat, body;
  void push() {
    if (time == null) return;
    out.add(LogEntry(time: time!, day: day, file: file, level: level!, category: cat!, text: body!, index: out.length));
    time = null;
  }

  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.isEmpty) continue;
    final c = _coreLine.firstMatch(line);
    final a = c == null ? _appLine.firstMatch(line) : null;
    if (c != null) {
      push();
      // Lines from before 1.0.8 have no date: say so, never guess the day.
      day = c.group(1) ?? '';
      time = c.group(2);
      final target = c.group(4)!;
      final msg = c.group(5)!;
      level = c.group(3) == 'TRACE' || c.group(3) == 'DEBUG' ? 'INFO' : c.group(3);
      cat = categoryOf(target, msg);
      body = '$target: $msg';
    } else if (a != null) {
      push();
      final tag = a.group(2)!;
      var msg = a.group(3)!;
      if (tag == 'day') {
        day = msg.trim();
        continue;
      }
      // "[dart] [app] [player] text": the inner tags say more than "dart".
      final inner = _innerTags.firstMatch(msg);
      final chain = inner == null ? tag : '$tag ${inner.group(0)!.trim()}';
      time = a.group(1);
      level = _levelOf(tag, msg);
      cat = categoryOf('[${chain.replaceAll(' ', '] [')}]', msg);
      body = '[$tag] $msg';
    } else if (time != null && (raw.startsWith(' ') || raw.startsWith('\t') || !raw.contains(':'))) {
      // An indented line (stack, long message) belongs to the entry above.
      body = '${body!}\n${line.trimLeft()}';
      if (level == 'INFO' && (line.contains('Exception') || line.contains('Error:'))) level = 'ERROR';
    } else {
      // A line in no known shape is kept as it is.
      push();
      out.add(LogEntry(time: '', day: day, file: file, level: 'INFO', category: categoryOf('', line), text: line, index: out.length));
    }
  }
  push();
  return out;
}

/// Puts what Android's side wrote between the app's own lines, by time. Lines
/// without a day stay where they are.
List<LogEntry> mergeByTime(List<LogEntry> app, List<LogEntry> phone) {
  final out = <LogEntry>[];
  var p = 0;
  for (final e in app) {
    while (e.day.isNotEmpty && p < phone.length && phone[p].stamp.compareTo(e.stamp) <= 0) {
      out.add(phone[p++]);
    }
    out.add(e);
  }
  return out..addAll(phone.skip(p));
}

/// The same problem with its numbers and ids taken out, to count repeats.
String problemKey(String text) => text
    .split('\n')
    .first
    .replaceAll(RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27,}'), '<id>')
    .replaceAll(RegExp(r'\d+(\.\d+)?'), 'N')
    .replaceAll(RegExp(r'track=\S+'), 'track=…');

String _md(String s) => s.replaceAll('|', '\\|');

String _fence(Iterable<String> lines) => '```text\n${lines.join('\n')}\n```\n';

/// The whole Markdown file. [header] is shown as a table (name, value); [crashes] are
/// lines from the crash log.
String formatLogMarkdown({
  required Map<String, String> header,
  required List<String> sources,
  required List<LogEntry> core,
  required List<LogEntry> app,
  List<String> crashes = const [],
}) {
  final all = [...core, ...app];
  final pc = app.any((e) => _pcMemory.hasMatch(e.text));
  final b = StringBuffer()
    ..writeln('# Serene logs')
    ..writeln()
    ..writeln('| | |')
    ..writeln('|---|---|');
  header.forEach((k, v) => b.writeln('| $k | ${_md(v)} |'));
  b.writeln('| Sources | ${_md(sources.isEmpty ? '(none installed)' : sources.join(', '))} |');

  // Summary.
  b
    ..writeln()
    ..writeln('## At a glance')
    ..writeln()
    ..writeln('| Category | Lines | Warnings | Errors |')
    ..writeln('|---|---:|---:|---:|');
  for (final c in logCategories) {
    final xs = all.where((e) => e.category == c);
    if (xs.isEmpty) continue;
    b.writeln('| [$c](#${_anchor(c)}) | ${xs.length} | ${xs.where((e) => e.level == 'WARN').length} | ${xs.where((e) => e.level == 'ERROR').length} |');
  }

  _writePcMemory(b, app);

  // App starts, closes and crashes, each with the app lines just before it.
  b
    ..writeln()
    ..writeln('## App closes and crashes')
    ..writeln()
    ..writeln('Each time the app started again, why ${pc ? 'it' : 'Android says it'} closed, and every crash. '
        'Under each start: the last app lines before it (what you were doing).')
    ..writeln();
  var any = false;
  for (var i = 0; i < app.length; i++) {
    final e = app[i];
    final t = e.text.toLowerCase();
    final start = t.contains('[app] log started');
    final exit = t.startsWith('[app-exit]');
    final crash = e.level == 'ERROR' && e.category == 'Crashes and app closes';
    if (!start && !exit && !crash) continue;
    any = true;
    final again = start && app.skip(i + 1).take(8).any((x) => x.text.contains('in the same process'));
    final title = again ? 'App started again inside the same process' : start ? 'App started' : (exit ? (pc ? 'Not closed properly' : 'Android closed the app') : 'Crash');
    b.writeln('- **${e.stamp}: $title** ${start ? '' : '— ${_md(e.text.split('\n').first)}'}');
    if (start && i > 0) {
      final before = app.sublist((i - 6).clamp(0, i), i).where((x) => !x.text.startsWith('[day]'));
      if (before.isNotEmpty) b.write(_indent(_fence(before.map((x) => '${x.stamp} ${x.text.split('\n').first}'))));
    }
    if (crash && e.text.contains('\n')) b.write(_indent(_fence(e.text.split('\n').take(12))));
  }
  for (final c in crashes) {
    any = true;
    b.writeln('- **Crash log:** ${_md(c.split('\n').first)}');
  }
  if (!any) b.writeln('No closes or crashes in these logs.');

  // The end of the story in one piece: the sections below take it apart.
  final last = mergeByTime(app, core.where((e) => e.day.isNotEmpty).toList());
  if (last.isNotEmpty) {
    final some = last.skip(last.length > _lastLines ? last.length - _lastLines : 0);
    b
      ..writeln()
      ..writeln('## What happened last, in order')
      ..writeln()
      ..writeln('The newest ${some.length} lines of the app, the core and the device together.')
      ..writeln()
      ..write(_fence(some.map((e) => '${e.stamp} ${e.file} ${e.level == 'INFO' ? '' : '${e.level} '}${_clip(e.text.split('\n').first, 300)}')));
  }

  // Problems, grouped with counts.
  final problems = <String, (int, LogEntry)>{};
  for (final e in all.where((e) => e.level != 'INFO')) {
    final k = '${e.level} ${problemKey(e.text)}';
    final had = problems[k];
    problems[k] = (had == null ? 1 : had.$1 + 1, e);
  }
  final sorted = problems.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
  b
    ..writeln()
    ..writeln('## Problems')
    ..writeln()
    ..writeln('Every warning and error, the same one counted together, most frequent first (the time is the last time it happened).')
    ..writeln();
  if (sorted.isEmpty) {
    b.writeln('None.');
  } else {
    b
      ..writeln('| Times | Level | Category | Last | What |')
      ..writeln('|---:|---|---|---|---|');
    for (final (n, e) in sorted.take(80)) {
      b.writeln('| $n | ${e.level} | ${e.category} | ${e.stamp} | ${_md(_clip(e.text.split('\n').first, 220))} |');
    }
    if (sorted.length > 80) b.writeln('\n…and ${sorted.length - 80} more kinds (in the sections below).');
  }

  // Every line, by category: core first, then the app, each in time order.
  for (final c in logCategories) {
    final xs = all.where((e) => e.category == c).toList();
    if (xs.isEmpty) continue;
    b
      ..writeln()
      ..writeln('## $c')
      ..writeln();
    for (final f in ['core', 'app']) {
      final ys = xs.where((e) => e.file == f).toList();
      if (ys.isEmpty) continue;
      b
        ..writeln('### ${f == 'core' ? 'Core' : 'App'} (${ys.length})')
        ..writeln()
        ..write(_fence(ys.map((e) => '${e.stamp} ${e.level == 'INFO' ? '' : '${e.level} '}${e.text.replaceAll('\n', '\n    ')}')))
        ..writeln();
    }
  }
  return b.toString();
}

const _lastLines = 400;

final _pcMemory = RegExp(r'\[pc-memory\] (.*?): (\d+) MB(?: \(([+-]\d+)\))?; on ([^;]+)');

/// The PC's memory at a glance: where it was highest, page by page, and the biggest jumps.
void _writePcMemory(StringBuffer b, List<LogEntry> app) {
  final all = [
    for (final e in app)
      if (_pcMemory.firstMatch(e.text) case final RegExpMatch m)
        (e: e, why: m[1]!, mb: int.parse(m[2]!), change: int.parse(m[3] ?? '0'), page: m[4]!.replaceFirst(', playing', '')),
  ];
  if (all.isEmpty) return;
  final top = all.reduce((a, b) => b.mb > a.mb ? b : a);
  b
    ..writeln()
    ..writeln('## Memory in short')
    ..writeln()
    ..writeln('Highest: **${top.mb} MB** at ${top.e.stamp}, on ${top.page}. Last: ${all.last.mb} MB at ${all.last.e.stamp}.')
    ..writeln()
    ..writeln('| Page | Times looked | Lowest MB | Highest MB | Growth here, added up |')
    ..writeln('|---|---:|---:|---:|---:|');
  final pages = <String, List<({LogEntry e, String why, int mb, int change, String page})>>{};
  for (final x in all) {
    pages.putIfAbsent(x.page, () => []).add(x);
  }
  int up(List<({LogEntry e, String why, int mb, int change, String page})> xs) => xs.fold(0, (n, x) => n + x.change);
  for (final p in pages.entries.toList()..sort((a, b) => up(b.value).compareTo(up(a.value)))) {
    final mbs = [for (final x in p.value) x.mb]..sort();
    b.writeln('| ${_md(p.key)} | ${mbs.length} | ${mbs.first} | ${mbs.last} | ${up(p.value)} |');
  }
  final jumps = all.where((x) => x.change >= 40).toList()..sort((a, b) => b.change.compareTo(a.change));
  if (jumps.isEmpty) return;
  b
    ..writeln()
    ..writeln('Biggest jumps:')
    ..writeln();
  for (final x in jumps.take(8)) {
    b.writeln('- ${x.e.stamp}: +${x.change} MB to ${x.mb} MB, on ${x.page} (${x.why})');
  }
}

String _anchor(String heading) => heading.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 -]'), '').replaceAll(' ', '-');

String _indent(String s) => s.split('\n').map((l) => l.isEmpty ? l : '  $l').join('\n');

String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';

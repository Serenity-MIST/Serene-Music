/// The PC's own part of the log: what the PC is, and what Serene holds of its memory,
/// graphics card and processor, minute by minute and page by page, so the log itself says
/// where the memory went. Numbers and page names only. Nothing is sent anywhere.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/images/cover_image.dart' show coverLoads;
import 'app_log.dart';
import 'device_events.dart';
import 'slow_watch.dart';

const _device = MethodChannel('music.serene/device');

/// Asks Windows (runner/serene_native.cpp); null when it doesn't answer.
Future<Map<Object?, Object?>?> askPc(String method) async {
  try {
    return await _device.invokeMapMethod<Object?, Object?>(method);
  } catch (_) {
    return null; // the Linux copy made to look at the PC screens
  }
}

int _mb(Object? bytes) => ((bytes as num?) ?? 0) ~/ (1024 * 1024);

/// "PC: 16 GB of memory (7.2 GB free), graphics: Intel Iris Xe (128 MB of its own)".
String pcFactsText(Map<Object?, Object?> m) {
  String gb(Object? b) => (((b as num?) ?? 0) / (1 << 30)).toStringAsFixed(1);
  final cards = [
    for (final c in (m['graphics'] as List?) ?? const [])
      if (c is Map) '${c['name']} (${c['software'] == true ? 'drawn by the processor' : '${_mb(c['own'])} MB of its own'})',
  ];
  return 'PC: ${gb(m['ram'])} GB of memory (${gb(m['ramFree'])} GB free), '
      'graphics: ${cards.isEmpty ? 'unknown' : cards.join(' and ')}';
}

/// "Dell Inc. XPS 13 9310 · 11th Gen Intel(R) Core(TM) i7 · Windows 11 ... · 8 processors".
String pcModelText(Map<Object?, Object?> m, String windows) {
  final made = ['${m['maker'] ?? ''}'.trim(), '${m['model'] ?? ''}'.trim()].where((s) => s.isNotEmpty).join(' ');
  return [made, '${m['processor'] ?? ''}'.trim(), windows].where((s) => s.isNotEmpty).join(' · ');
}

/// "speakers: Headphones (WH-1000XM4), volume 40%, 48000 Hz, 2 channels".
String pcSoundText(Map<Object?, Object?> m) => m['name'] == null
    ? 'no speakers or headphones'
    : 'speakers: ${m['name']}, volume ${m['volume'] ?? '?'}%${m['muted'] == true ? ' (MUTED)' : ''}, ${m['hz'] ?? '?'} Hz, ${m['channels'] ?? '?'} channels';

/// Everything Windows knows about Serene's memory, in one line. [cpu] is the share of the
/// whole PC's processor since the last line, in percent.
String pcMemoryText(Map<Object?, Object?> m, {double? cpu}) {
  final own = _mb(m['own']), used = _mb(m['heapUsed']), held = _mb(m['heapHeld']);
  final rest = own - held;
  return [
    'in RAM ${_mb(m['inRam'])} MB (most so far ${_mb(m['peak'])})',
    'held by Serene $own MB: player, core and drawing $used, kept but unused ${held > used ? held - used : 0}, '
        'screens and the rest ${rest > 0 ? rest : 0}',
    'graphics ${_mb(m['graphics'])} MB + ${_mb(m['graphicsShared'])} MB shared',
    '${m['threads']} threads, ${m['handles']} handles, ${m['drawing']} drawing objects',
    if (cpu != null) 'processor ${cpu.toStringAsFixed(1)}%',
    '${_mb(m['ramFree'])} MB of the PC free',
  ].join('; ');
}

/// Writes the lines: at start, every minute, after each page, on a jump, and when the
/// window changes.
class PcWatch {
  PcWatch({int Function()? memory, Future<Map<Object?, Object?>?> Function()? ask, Future<Map<Object?, Object?>?> Function()? sound, void Function(String tag, String line)? log})
    : _memory = memory ?? memoryMb,
      _askMemory = ask ?? (() => askPc('pcMemory')),
      _askSound = sound ?? (() => askPc('pcSound')),
      _log = log ?? AppLog.line;

  static PcWatch? instance;

  final int Function() _memory;
  final Future<Map<Object?, Object?>?> Function() _askMemory, _askSound;
  final void Function(String tag, String line) _log;

  /// Growth in ten seconds, or since the last line, that gets its own line.
  static const jumpMb = 40;

  /// The pages behind the open one, and how many hold memory. Set by the PC screens.
  static (int, int) Function()? pages;

  /// Is a song playing. Set once the player is up.
  static bool Function()? playing;

  Timer? _tick, _afterPage;
  int _ticks = 0;
  int? _said;
  int? _cpuMs;
  final _since = Stopwatch()..start();
  final _seen = <String>[];

  void start() {
    // Windows' own side writes too, from here on (runner/pc_log.cpp).
    final folder = AppLog.directory?.path;
    if (folder != null) unawaited(_device.invokeMethod<void>('logFolder', folder).catchError((Object _) {}));
    unawaited(_facts());
    unawaited(_sound());
    unawaited(_lastTime());
    unawaited(say('at start'));
    _tick = Timer.periodic(const Duration(seconds: 10), (_) => unawaited(tick()));
  }

  void stop() {
    _tick?.cancel();
    _afterPage?.cancel();
  }

  Future<void> _facts() async {
    final m = await askPc('pcFacts');
    if (m != null) _log('pc', pcFactsText(m));
  }

  String? _soundSaid;

  /// Other headphones, another volume or a mute: said when it changes.
  Future<void> _sound() async {
    final m = await _askSound();
    if (m == null) return;
    final now = pcSoundText(m);
    if (now == _soundSaid) return;
    _soundSaid = now;
    _log('sound', now);
  }

  @visibleForTesting
  Future<void> tick() async {
    _ticks++;
    unawaited(_sound());
    final up = _memory() - (_said ?? _memory());
    if (up.abs() >= jumpMb) {
      await say('${up > 0 ? 'went up' : 'came down'} ${up.abs()} MB');
    } else if (_ticks % 6 == 0) {
      await say('each minute');
    }
    if (_ticks % 6 == 0) unawaited(_mark());
  }

  /// A page opened: what it cost, once it has loaded.
  void page(String name) {
    ScreenNow.pc = name;
    if (_seen.length < 12) _seen.add(name);
    _afterPage?.cancel();
    _afterPage = Timer(const Duration(seconds: 3), () => unawaited(say('3 s on $name')));
  }

  /// The window was made small, hidden, shown and so on.
  void window(String what) {
    _log('window', what);
    unawaited(say(what));
  }

  Future<void> say(String why) async {
    final now = _memory();
    final change = _said == null ? null : now - _said!;
    _said = now;
    final asked = Stopwatch()..start();
    final m = await _askMemory();
    final took = asked.elapsedMilliseconds;
    double? cpu;
    final ms = (m?['cpuMs'] as num?)?.toInt();
    if (ms != null) {
      final gone = _since.elapsedMilliseconds;
      if (_cpuMs != null && gone > 0) cpu = (ms - _cpuMs!) * 100 / gone / Platform.numberOfProcessors;
      _cpuMs = ms;
      _since.reset();
    }
    final c = PaintingBinding.instance.imageCache;
    final (all, held) = pages?.call() ?? (0, 0);
    final loads = coverLoads();
    _log(
      'pc-memory',
      [
        '$why: $now MB${change == null || change == 0 ? '' : ' (${change > 0 ? '+' : ''}$change)'}',
        'on ${ScreenNow.name}${playing?.call() ?? false ? ', playing' : ''}',
        m == null ? memorySplit(readProcStatus()) : pcMemoryText(m, cpu: cpu),
        'pictures ${_mb(c.currentSizeBytes)} MB in ${c.currentSize}, on pages ${c.liveImageCount}, loading ${c.pendingImageCount}',
        if (loads.$1 > 0) '${loads.$1} picture files read (${_mb(loads.$2)} MB, biggest ${loads.$3 ~/ 1024} KB)',
        '$all pages open, $held kept ready',
        if (took > 16) 'asking Windows took $took ms',
        if (_seen.isNotEmpty) 'opened since: ${_seen.join(' > ')}',
      ].join('; '),
    );
    _seen.clear();
  }

  // --- was Serene closed properly last time? Windows does not tell, so a small file does.

  static File? get _open => AppLog.directory == null ? null : File('${AppLog.directory!.path}/pc-open.txt');

  Future<void> _lastTime() async {
    try {
      final f = _open;
      if (f == null) return;
      if (await f.exists()) {
        _log('app-exit', 'Serene did not close properly last time (a crash, a forced close, or the PC went off). Last seen: ${(await f.readAsString()).trim()}');
      }
      await _mark();
    } catch (_) {}
  }

  Future<void> _mark() async {
    try {
      await _open?.writeAsString('${DateTime.now().toString().split('.').first}, ${_memory()} MB, on ${ScreenNow.name}');
    } catch (_) {}
  }

  /// Quit by the person.
  static Future<void> closed() async {
    instance?.stop();
    AppLog.line('app', 'closed by you, ${memoryMb()} MB');
    try {
      await _open?.delete();
    } catch (_) {}
    await AppLog.flush();
  }
}

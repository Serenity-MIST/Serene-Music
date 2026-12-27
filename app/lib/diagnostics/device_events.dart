/// Records what happens around the app into the log, even small things, so a problem in
/// the car can be traced afterwards: Bluetooth and other sound devices coming and going,
/// other apps taking the sound, headphones or the car unplugged, the network changing,
/// and why Android closed the app last time. Nothing is sent anywhere.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/desktop/desktop.dart';
import '../core/desktop/device_word.dart';
import 'app_log.dart';
import 'pc_watch.dart';

const _device = MethodChannel('music.serene/device');

/// "Samsung SM-A336E · Android 15 (SDK 35)", or null when the phone does not say.
Future<String?> deviceModelLine() async {
  if (Platform.isWindows) {
    final m = await askPc('pcFacts');
    return m == null ? null : pcModelText(m, Platform.operatingSystemVersion);
  }
  try {
    return await _device.invokeMethod<String>('deviceModel');
  } catch (_) {
    return null;
  }
}

/// Says when this is not a fresh start: Android closed the app's Dart side and
/// started it again inside the same process. [stat] is `/proc/self/stat`,
/// [before] what the last start kept; returns the line (null for a fresh
/// process) and what to keep now.
(String?, String) sameProcessNote(String stat, String before) {
  // The name in brackets may hold spaces; the start time is field 22.
  final rest = stat.substring(stat.lastIndexOf(')') + 1).trim().split(RegExp(r'\s+'));
  final process = '${stat.split(' ').first} ${rest[19]}';
  final had = before.trim().split('/');
  final n = had.first == process && had.length == 2 ? (int.tryParse(had[1]) ?? 1) + 1 : 1;
  return (
    n == 1 ? null : 'start $n in the same process: Android had closed the app but not its process',
    '$process/$n',
  );
}

Future<void> _logSameProcess() async {
  final dir = AppLog.directory;
  if (dir == null) return;
  try {
    final kept = File('${dir.path}/last-start.txt');
    final before = await kept.exists() ? await kept.readAsString() : '';
    final (note, now) = sameProcessNote(await File('/proc/self/stat').readAsString(), before);
    AppLog.line('app', 'process ${now.split(' ').first}');
    if (note != null) AppLog.line('app', note);
    await kept.writeAsString(now, flush: true);
  } catch (_) {}
}

Future<void> _logPhoneState() async {
  if (!Platform.isAndroid) return;
  try {
    final said = await _device.invokeMethod<String>('phoneState');
    if (said != null) AppLog.line('phone-state', said);
  } catch (_) {} // no screen open: it is asked again
}

/// Logs the phone model and every app close Android remembers that is newer than the
/// last one logged. Run once at start.
Future<void> logPhoneAndExitReasons() async {
  await _logSameProcess();
  final model = await deviceModelLine();
  if (model != null) AppLog.line('app', '$deviceWord $model');
  await _logPhoneState();
  try {
    final raw = await _device.invokeListMethod<Object?>('exitReasons') ?? const [];
    final seenFile = AppLog.directory == null ? null : File('${AppLog.directory!.path}/exit-seen.txt');
    var seen = 0;
    try {
      if (seenFile != null && await seenFile.exists()) seen = int.tryParse((await seenFile.readAsString()).trim()) ?? 0;
    } catch (_) {}
    var newest = seen;
    for (final e in raw.reversed) {
      if (e is! Map) continue;
      final at = (e['time'] as num?)?.toInt() ?? 0;
      if (at <= seen) continue;
      if (at > newest) newest = at;
      AppLog.line('app-exit', exitReasonText(e));
    }
    if (seenFile != null && newest != seen) await seenFile.writeAsString('$newest');
  } catch (_) {}
}

/// One readable line for an Android exit record.
String exitReasonText(Map<Object?, Object?> e) {
  final at = DateTime.fromMillisecondsSinceEpoch((e['time'] as num?)?.toInt() ?? 0);
  String two(int n) => n.toString().padLeft(2, '0');
  final when = '${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  final desc = (e['description'] as String?)?.trim() ?? '';
  final kb = (e['memoryKb'] as num?)?.toInt() ?? 0;
  final importance = switch ((e['importance'] as num?)?.toInt()) {
    100 => 'on screen',
    125 => 'playing in the background',
    200 => 'visible',
    300 => 'service',
    325 => 'top sleeping',
    400 => 'in the background',
    _ => 'state ${e['importance']}',
  };
  return [
    'app was closed at $when: ${e['reason'] ?? 'unknown'}',
    'while $importance',
    if (kb > 0) 'memory ${(kb / 1024).round()} MB',
    if (desc.isNotEmpty) '($desc)',
    if (e['trace'] is String) 'Android\'s report is in ${e['trace']}',
  ].join(', ');
}

/// Logs sound devices, sound interruptions, unplugging and network changes for as long as
/// the app runs.
void watchAudioSession(AudioSession session) {
  session.devicesChangedEventStream.listen((e) {
    for (final d in e.devicesAdded) {
      if (d.isOutput) AppLog.line('bluetooth', 'connected: ${audioDeviceText(d)}');
    }
    for (final d in e.devicesRemoved) {
      if (d.isOutput) AppLog.line('bluetooth', 'disconnected: ${audioDeviceText(d)}');
    }
  }, onError: (Object _) {});
  session.interruptionEventStream.listen((e) {
    final kind = switch (e.type) {
      AudioInterruptionType.duck => 'lower the volume (a notification or sat-nav voice)',
      AudioInterruptionType.pause => 'pause for a moment (a call or voice message)',
      AudioInterruptionType.unknown => 'stop for good (another music app)',
    };
    AppLog.line('audio', e.begin ? 'another app asked us to $kind' : 'the other app gave the sound back ($kind)');
  }, onError: (Object _) {});
  session.becomingNoisyEventStream.listen((_) {
    AppLog.line('bluetooth', 'sound device unplugged or disconnected: pausing');
  }, onError: (Object _) {});
}

String audioDeviceText(AudioDevice d) => '${d.name.isEmpty ? 'unnamed' : d.name} (${d.type.name})';

/// Logs each network change (Wi-Fi, mobile data, none).
void watchNetwork() {
  try {
    Connectivity().onConnectivityChanged.listen((r) {
      final names = r.map((c) => c.name).toSet().toList()..sort();
      AppLog.line('network', 'now ${names.isEmpty ? 'none' : names.join(' + ')}');
    }, onError: (Object _) {});
  } catch (_) {}
}

/// Memory used by the whole app process, in MB (Dart, Rust core and player).
int memoryMb() => ProcessInfo.currentRss ~/ (1024 * 1024);

/// The memory line: the whole app, then what pictures and the Dart side
/// hold, so the rest (the player and the core) can be told apart.
String memoryLine() {
  final c = PaintingBinding.instance.imageCache;
  final pics = c.currentSizeBytes ~/ (1024 * 1024);
  return '${memoryMb()} MB (pictures $pics MB in ${c.currentSize}, '
      'live ${c.liveImageCount}; ${memorySplit(readProcStatus())})';
}

String readProcStatus() {
  try {
    return File('/proc/self/status').readAsStringSync();
  } catch (_) {
    return '';
  }
}

/// From /proc/self/status: what the app itself holds, and app code and files
/// mapped from storage (Android takes those back by itself when it needs to).
String memorySplit(String status) {
  int? mb(String name) {
    final m = RegExp('^$name:\\s+(\\d+) kB', multiLine: true).firstMatch(status);
    return m == null ? null : int.parse(m.group(1)!) ~/ 1024;
  }

  final own = mb('RssAnon');
  final files = mb('RssFile');
  if (own == null || files == null) return 'player and core the rest';
  return 'held by the app $own MB, app code and files $files MB';
}

/// Hands memory the player and the core have finished with back to Android or Windows.
/// Android's allocator keeps freed memory for later use until told to let go.
void releaseFreedMemory() {
  if (isDesktop) return unawaited(_device.invokeMethod<void>('releaseMemory').catchError((Object _) {}));
  if (!Platform.isAndroid) return;
  try {
    const purge = -101; // M_PURGE in bionic's malloc.h (Android 9+)
    DynamicLibrary.process()
        .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>('mallopt')(purge, 0);
  } catch (e) {
    AppLog.line('memory', 'could not hand memory back: $e');
  }
}

/// Frees the pictures held in memory (covers, artwork). They load again from
/// the disk cache when a screen needs them. Returns the MB freed.
int freePictureMemory() {
  final before = memoryMb();
  final cache = PaintingBinding.instance.imageCache;
  cache.clear(); // not the live ones: a screen still shows those
  releaseFreedMemory();
  return before - memoryMb();
}

MemoryWatch? _memoryWatch;

/// Writes `[memory]` lines: every 5 minutes, when the app goes to the
/// background, and when Android warns that memory is low. A low-memory warning, or
/// two minutes away from the app, also frees the pictures held in memory, so Android is
/// less likely to close Serene while music plays in the background. A shorter look
/// elsewhere keeps them, so the covers are still there on coming back.
void watchMemory() {
  if (_memoryWatch != null) return;
  final w = _memoryWatch = MemoryWatch();
  WidgetsBinding.instance.addObserver(w);
  // Pictures: at most 60 MB and 300 decoded covers kept (Flutter's default is
  // 100 MB and 1000).
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 60 << 20
    ..maximumSize = 300;
  if (isDesktop) return (PcWatch.instance = PcWatch()).start(); // says more, each minute
  AppLog.line('memory', 'at start ${memoryLine()}');
  w.timer = Timer.periodic(const Duration(minutes: 5), (_) {
    // In the background nothing on screen needs speed: hand back what is free.
    final hidden = WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused;
    final before = memoryMb();
    if (hidden) releaseFreedMemory();
    unawaited(_logPhoneState());
    AppLog.line('memory', '${hidden ? 'in the background: $before MB, handed back what was free, ' : ''}now ${memoryLine()}');
  });
}

@visibleForTesting
class MemoryWatch with WidgetsBindingObserver {
  Timer? timer;
  Timer? _away;

  static const keepPictures = Duration(minutes: 2);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A PC window made small or hidden is never paused, only hidden.
    if (state == (isDesktop ? AppLifecycleState.hidden : AppLifecycleState.paused)) {
      releaseFreedMemory();
      AppLog.line('memory', 'left the app: ${memoryLine()}');
      final since = DateTime.now();
      _away ??= Timer(keepPictures, () {
        // Android froze the app meanwhile and woke it now: the person is coming back.
        if (DateTime.now().difference(since) > keepPictures * 1.25) return;
        final before = memoryMb();
        freePictureMemory();
        AppLog.line('memory', 'away for 2 minutes: $before MB, freed pictures, now ${memoryLine()}');
      });
    } else if (state == AppLifecycleState.resumed) {
      _away?.cancel();
      _away = null;
    }
  }

  @override
  void didHaveMemoryPressure() {
    final before = memoryMb();
    freePictureMemory();
    AppLog.line('memory', '${isDesktop ? 'Windows' : 'Android'} says memory is low: $before MB, freed pictures, now ${memoryLine()}');
  }
}

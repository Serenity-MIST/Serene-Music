/// Records what happens around the app into the log, even small things, so a problem in
/// the car can be traced afterwards: Bluetooth and other sound devices coming and going,
/// other apps taking the sound, headphones or the car unplugged, the network changing,
/// and why Android closed the app last time. Nothing is sent anywhere.
library;

import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_log.dart';

const _device = MethodChannel('music.serene/device');

/// "Samsung SM-A336E · Android 15 (SDK 35)", or null when the phone does not say.
Future<String?> deviceModelLine() async {
  try {
    return await _device.invokeMethod<String>('deviceModel');
  } catch (_) {
    return null;
  }
}

/// Logs the phone model and every app close Android remembers that is newer than the
/// last one logged. Run once at start.
Future<void> logPhoneAndExitReasons() async {
  final model = await deviceModelLine();
  if (model != null) AppLog.line('app', 'phone $model');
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
      AudioInterruptionType.unknown => 'took the sound for good (another music app)',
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
      'live ${c.liveImageCount}; player and core the rest)';
}

/// Frees the pictures held in memory (covers, artwork). They load again from
/// the disk cache when a screen needs them. Returns the MB freed.
int freePictureMemory() {
  final before = memoryMb();
  final cache = PaintingBinding.instance.imageCache;
  cache.clear();
  cache.clearLiveImages();
  return before - memoryMb();
}

_MemoryWatch? _memoryWatch;

/// Writes `[memory]` lines: every 5 minutes, when the app goes to the
/// background, and when Android warns that memory is low. Leaving the app or
/// a low-memory warning also frees the pictures held in memory, so Android is
/// less likely to close Serene while music plays in the background.
void watchMemory() {
  if (_memoryWatch != null) return;
  final w = _memoryWatch = _MemoryWatch();
  WidgetsBinding.instance.addObserver(w);
  // Pictures: at most 60 MB and 300 decoded covers kept (Flutter's default is
  // 100 MB and 1000).
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 60 << 20
    ..maximumSize = 300;
  AppLog.line('memory', 'at start ${memoryLine()}');
  w.timer = Timer.periodic(const Duration(minutes: 5), (_) {
    AppLog.line('memory', 'now ${memoryLine()}');
  });
}

class _MemoryWatch with WidgetsBindingObserver {
  Timer? timer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final before = memoryMb();
      freePictureMemory();
      AppLog.line('memory', 'left the app: $before MB, freed pictures, now ${memoryLine()}');
    }
  }

  @override
  void didHaveMemoryPressure() {
    final before = memoryMb();
    freePictureMemory();
    AppLog.line('memory', 'Android says memory is low: $before MB, freed pictures, now ${memoryLine()}');
  }
}

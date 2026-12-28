/// The night work: Android's job (NightJob.kt) wakes Serene on Wi-Fi and the
/// charger, and this lets the core do its work, once a night at most.
/// Device setting `nightly_enabled` (default true) turns it off.
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../device/app_icons.dart' show AppIcons;
import '../device/native_bridge.dart';
import '../player/player_prefs.dart' show parseBoolSetting;

const nightlyKey = 'nightly_enabled';

class Nightly {
  Nightly({required this.read, required this.run, required this.log, this.call});

  final Future<String?> Function(String key) read;

  /// The core's night work; the text is for the log.
  final Future<String> Function() run;
  final void Function(String line) log;

  /// A call to Android (tests).
  final Future<void> Function(String method, [Object? args])? call;

  Future<void> _android(String method, [Object? args]) => call?.call(method, args) ?? const SereneNative().call<void>(method, args);

  bool _running = false;

  /// Says to Android whether to wake Serene at night, and that work can come.
  Future<void> start() async {
    if (call == null && !SereneNative.onAndroid) return;
    try {
      SereneNative.channel.setMethodCallHandler(onCall);
      await _android('nightSchedule', {'on': parseBoolSetting(await read(nightlyKey), true)});
      await _android('nightReady');
    } catch (e) {
      log('[night] not set up: ${e.runtimeType}');
    }
  }

  Future<Object?> onCall(MethodCall c) async {
    switch (c.method) {
      case 'runNightly':
        return _run();
      case 'stopNightly':
        log('[night] Android asked to stop (charger or Wi-Fi gone)');
        return null;
      case 'mediaVolumeChanged':
        SereneNative.volumeKeys.add(null);
        return null;
      case 'shortcutAdded':
        AppIcons.shortcutAdded.add('${c.arguments}');
        return null;
      default:
        throw MissingPluginException();
    }
  }

  /// True when the night's work was done.
  Future<bool> _run() async {
    if (_running) return false;
    _running = true;
    try {
      if (!parseBoolSetting(await read(nightlyKey), true)) return false;
      await _android('nightWorking');
      log('[night] working');
      log('[night] done: ${await run()}');
      return true;
    } catch (e) {
      log('[night] failed: ${e.runtimeType}');
      return false;
    } finally {
      _running = false;
    }
  }
}

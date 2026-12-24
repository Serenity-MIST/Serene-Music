/// Android cuts the network of a hidden app. When Serene comes back after more
/// than a moment, tell the core what network there is now and sync once.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show SyncPhase;
import 'device_links.dart' show appLog;

class ResumeWatch with WidgetsBindingObserver {
  ResumeWatch({
    required this.checkNetwork,
    this.onResumed,
    Future<bool> Function()? syncOn,
    Future<void> Function()? sync,
    DateTime Function()? now,
    this.log = appLog,
  }) : _syncOn = syncOn ?? _signedIn,
       _sync = sync ?? (() async => api.syncNow()),
       _now = now ?? DateTime.now;

  /// Looks at the network again and tells the core.
  final Future<void> Function() checkNetwork;

  /// Every return to the screen, however short.
  final void Function()? onResumed;
  final Future<bool> Function() _syncOn;
  final Future<void> Function() _sync;
  final DateTime Function() _now;
  final void Function(String line) log;

  static const longEnough = Duration(seconds: 5);

  DateTime? _hiddenAt;

  static Future<bool> _signedIn() async {
    final p = (await api.syncStatus()).phase;
    return p != SyncPhase.notConfigured && p != SyncPhase.signedOut;
  }

  void start() => WidgetsBinding.instance.addObserver(this);
  void stop() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _hiddenAt ??= _now();
    } else if (state == AppLifecycleState.resumed) {
      final at = _hiddenAt;
      _hiddenAt = null;
      onResumed?.call();
      if (at != null && _now().difference(at) > longEnough) unawaited(_back());
    }
  }

  Future<void> _back() async {
    try {
      // First the network: the core may still think there is none.
      await checkNetwork();
    } catch (_) {}
    try {
      if (!await _syncOn()) return;
      log('[app] back on screen: syncing');
      await _sync();
    } catch (_) {
      // The core's own sync round tries again later.
    }
  }
}

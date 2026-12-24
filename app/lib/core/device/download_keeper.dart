/// Keeps song downloads going while Serene is hidden: Android cuts a hidden
/// app's network after about 5 seconds unless it runs a foreground service
/// (SongDownloadService.kt). This starts it while songs are being saved and
/// stops it when nothing is left, or everything is paused or waits for Wi-Fi.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show DownloadEvent, DownloadEventKind, DownloadStatus;
import 'device_links.dart' show appLog;
import 'native_bridge.dart';

class DownloadKeeper {
  DownloadKeeper({
    required this.events,
    required this.countLeft,
    required this.show,
    required this.stop,
    required this.onScreen,
    this.log = appLog,
    this.every = const Duration(seconds: 1),
  });

  /// The real one: the core's downloads and Android's service.
  factory DownloadKeeper.real() => DownloadKeeper(
    events: api.downloadEvents,
    countLeft: () async {
      final l = await Future.wait([
        api.listDownloads(status: DownloadStatus.queued),
        api.listDownloads(status: DownloadStatus.downloading),
      ]);
      return l[0].length + l[1].length;
    },
    show: (n) async => await const SereneNative().call<bool>('songSavingShow', {'left': n}) ?? false,
    stop: () => const SereneNative().call<void>('songSavingStop'),
    onScreen: () => WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused && WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden && WidgetsBinding.instance.lifecycleState != AppLifecycleState.detached,
  );

  final Stream<DownloadEvent> Function() events;

  /// Songs being saved or next in line. Paused songs and songs waiting for
  /// Wi-Fi are not counted: nothing happens for them now.
  final Future<int> Function() countLeft;
  final Future<bool> Function(int left) show;
  final Future<void> Function() stop;

  /// Android only lets the service start while the app is on screen.
  final bool Function() onScreen;
  final void Function(String line) log;

  /// Several events close together are one look.
  final Duration every;

  StreamSubscription<DownloadEvent>? _sub;
  Timer? _timer;
  Timer? _again;
  int _shown = 0;
  bool _busy = false;
  bool _refusedLogged = false;

  void start() {
    try {
      _sub ??= events().listen((e) {
        // Progress comes many times a second and changes the number of songs
        // never; it only matters when nothing is shown yet.
        if (e.kind == DownloadEventKind.storage) return;
        if (e.kind == DownloadEventKind.progress && _shown > 0) return;
        look();
      }, onError: (Object _) {});
    } catch (e) {
      log('[downloads] not watched: ${e.runtimeType}');
    }
    look();
  }

  /// Checks soon. Also called when the app comes back on screen.
  void look() => _timer ??= Timer(every, () {
    _timer = null;
    unawaited(_check());
  });

  Future<void> _check() async {
    if (_busy) return look();
    _busy = true;
    try {
      final left = await countLeft();
      if (left == 0) {
        if (_shown > 0) await stop();
        if (_shown > 0) log('[downloads] nothing left to save now, letting the phone rest');
        _shown = 0;
      } else if (left != _shown && (_shown > 0 || onScreen())) {
        final ok = await show(left);
        if (ok && _shown == 0) log('[downloads] saving $left songs, kept going while hidden');
        if (!ok && !_refusedLogged) log('[downloads] Android refused to keep saving while hidden');
        _refusedLogged = !ok;
        _shown = ok ? left : 0;
      }
    } catch (e) {
      log('[downloads] could not keep saving while hidden: ${e.runtimeType}');
    } finally {
      _busy = false;
    }
    _again?.cancel();
    // Pausing all downloads sends no event, so look again now and then.
    if (_shown > 0) _again = Timer(const Duration(seconds: 15), look);
  }

  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    _again?.cancel();
  }
}

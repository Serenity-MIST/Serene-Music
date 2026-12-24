/// The window itself: its size and place are kept, and closing it quits, or
/// hides it beside the clock when "Keep playing in the tray" is on.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../bridge/bridge.dart' as api;
import '../device/device_links.dart' show appLog;
import '../player/serene_player.dart';

const trayKey = 'pc_keep_in_tray';
const _boundsKey = 'pc_window';

/// The saved window, or null when nothing usable is saved.
({Rect bounds, bool maximised})? readWindow(String? raw) {
  if (raw == null) return null;
  try {
    final m = jsonDecode(raw) as Map<String, Object?>;
    double n(String k) => (m[k]! as num).toDouble();
    final r = Rect.fromLTWH(n('x'), n('y'), n('w'), n('h'));
    if (!r.isFinite || r.width < 400 || r.height < 300) return null;
    return (bounds: r, maximised: m['max'] == true);
  } catch (_) {
    return null;
  }
}

String writeWindow(Rect r, {required bool maximised}) => jsonEncode({'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height, 'max': maximised});

class DesktopWindow with WindowListener, TrayListener {
  DesktopWindow._(this._player);
  final SerenePlayer _player;
  static DesktopWindow? _it;

  bool _tray = false;
  Rect? _normal;
  Timer? _save;

  /// Before the first screen: nothing here may stop Serene from starting.
  static Future<void> prepare() async {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setMinimumSize(const Size(800, 560));
      await windowManager.setTitle('Serene Music');
    } catch (e) {
      appLog('[window] not prepared: ${e.runtimeType}');
    }
  }

  /// Once the core is up (it keeps the settings).
  static Future<void> start(SerenePlayer player) async {
    final w = _it = DesktopWindow._(player);
    try {
      final saved = readWindow(await api.getDeviceSetting(key: _boundsKey));
      if (saved != null) {
        // A screen that is no longer there would leave the window out of sight:
        // only the size is taken when its place can't be checked.
        await windowManager.setSize(saved.bounds.size);
        if (saved.maximised) await windowManager.maximize();
      }
      windowManager.addListener(w);
      await windowManager.setPreventClose(true);
      await w._setTray(jsonDecode(await api.getDeviceSetting(key: trayKey) ?? 'false') == true);
    } catch (e) {
      appLog('[window] not started: ${e.runtimeType}');
    }
  }

  static bool get keepsInTray => _it?._tray ?? false;

  static Future<void> keepInTray(bool on) async {
    await api.setDeviceSetting(key: trayKey, valueJson: jsonEncode(on));
    await _it?._setTray(on);
  }

  Future<void> _setTray(bool on) async {
    if (on == _tray) return;
    if (on) {
      await trayManager.setIcon('assets/logo/tray.ico');
      if (Platform.isWindows) await trayManager.setToolTip('Serene Music');
      await trayManager.setContextMenu(Menu(items: [
        MenuItem(key: 'open', label: 'Open Serene Music'),
        MenuItem.separator(),
        MenuItem(key: 'play', label: 'Play or pause'),
        MenuItem(key: 'next', label: 'Next song'),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quit'),
      ]));
      trayManager.addListener(this);
    } else {
      trayManager.removeListener(this);
      await trayManager.destroy();
    }
    _tray = on;
  }

  Future<void> _show() async {
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _quit() async {
    appLog('[window] quit');
    // Quitting must work even if one of these does not answer.
    try {
      await _keep().timeout(const Duration(seconds: 1));
      if (_player.snapshot.playing) await _player.pause().timeout(const Duration(seconds: 1));
      if (_tray) await trayManager.destroy().timeout(const Duration(seconds: 1));
    } catch (_) {}
    await windowManager.destroy();
  }

  Future<void> _keep() async {
    final max = await windowManager.isMaximized();
    if (!max) _normal = await windowManager.getBounds();
    final r = _normal;
    if (r != null) await api.setDeviceSetting(key: _boundsKey, valueJson: writeWindow(r, maximised: max));
  }

  void _soon() {
    _save?.cancel();
    _save = Timer(const Duration(seconds: 1), () => unawaited(_keep().catchError((Object _) {})));
  }

  @override
  void onWindowResized() => _soon();
  @override
  void onWindowMaximize() => _soon();
  @override
  void onWindowUnmaximize() => _soon();

  @override
  void onWindowClose() => unawaited(_tray ? windowManager.hide() : _quit());

  @override
  void onTrayIconMouseDown() => unawaited(_show());
  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());
  @override
  void onTrayMenuItemClick(MenuItem menuItem) => switch (menuItem.key) {
    'open' => unawaited(_show()),
    'play' => unawaited(_player.playPause()),
    'next' => unawaited(_player.next()),
    'quit' => unawaited(_quit()),
    _ => null,
  };
}

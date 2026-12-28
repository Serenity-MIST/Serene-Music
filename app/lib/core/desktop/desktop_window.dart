/// The window itself: its size and place are kept, and closing it quits, or
/// hides it beside the clock when "Keep playing in the tray" is on. It can also
/// shrink to a small player that stays above other windows.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../bridge/bridge.dart' as api;
import '../../diagnostics/app_log.dart';
import '../../diagnostics/pc_watch.dart';
import '../device/device_links.dart' show appLog;
import '../player/player_types.dart' show PlayerSnapshot;
import '../player/serene_player.dart';
import 'pc_app_icon.dart';
import 'taskbar_progress.dart';

const trayKey = 'pc_keep_in_tray';
/// How Windows opens Serene when the PC starts.
const hiddenArgument = '--hidden';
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

  /// Opened with the PC: the window stays away until it is asked for.
  static bool hidden = false;
  bool _maximiseLater = false;

  static const _device = MethodChannel('music.serene/device');

  /// Does Windows open Serene when the PC starts?
  static Future<bool> opensWithPc() async => await _device.invokeMethod<bool>('opensWithPc') ?? false;

  /// Needs the tray: a hidden Serene without it could not be found again.
  static Future<void> setOpensWithPc(bool on) async {
    if (on) await keepInTray(true);
    await _device.invokeMethod<void>('setOpensWithPc', on);
  }

  /// Something is wrong or there is no tray: never stay out of sight.
  static void showNow() {
    if (!hidden) return;
    hidden = false;
    unawaited(_try(windowManager.show));
  }

  bool _tray = false;
  Rect? _normal;
  Timer? _save;
  StreamSubscription<PlayerSnapshot>? _watch;
  bool? _menuPlaying;

  static const _taskbar = MethodChannel('music.serene/taskbar');

  /// Previous, Play or Pause and Next under Serene's picture on the taskbar.
  void _startTaskbar() {
    if (!Platform.isWindows) return;
    _taskbar.setMethodCallHandler((call) async => switch (call.method) {
      'previous' => _player.previous(),
      'playPause' => _player.playPause(),
      'next' => _player.next(),
      _ => null,
    });
    (bool, bool)? told;
    void tell(PlayerSnapshot p) {
      final now = (p.track != null, p.playing);
      if (now == told) return;
      told = now;
      unawaited(_try(() => _taskbar.invokeMethod<void>('set', {'song': now.$1, 'playing': now.$2})));
    }

    // Serene runs until it closes, so nothing stops listening.
    watchTaskbarProgress(api.downloadEvents(), (v) => unawaited(_try(() => _taskbar.invokeMethod<void>('progress', v))));
    tell(_player.snapshot);
    _player.snapshots.listen(tell);
  }

  static const _least = Size(800, 560);

  static final maximised = ValueNotifier<bool>(false);

  /// The small player is showing in place of the whole app.
  static final mini = ValueNotifier<bool>(false);

  /// The tray's Sleep timer: minutes, 0 for the end of the song, null for off.
  static void Function(int? minutes)? onSleep;

  /// The last thing before Serene ends: an update that is ready is installed here.
  static Future<void> Function()? onQuit;

  /// Closes Serene, also when it would stay in the tray.
  static Future<void> quit() async => _it?._quit();

  static Future<void> _try(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      appLog('[window] ${e.runtimeType}');
    }
  }

  static void minimise() => unawaited(_try(windowManager.minimize));
  static void close() => unawaited(_try(windowManager.close));
  static void toggleMaximised() => unawaited(_try(() async => await windowManager.isMaximized() ? windowManager.unmaximize() : windowManager.maximize()));

  static Rect? _before;
  static bool _beforeMax = false;

  /// Shrinks the window to a small player of [size], above other windows.
  static Future<void> showMini(Size size) => _try(() async {
    if (!mini.value) {
      await _it?._keep();
      _it?._save?.cancel();
      _beforeMax = await windowManager.isMaximized();
      if (_beforeMax) await windowManager.unmaximize();
      _before = await windowManager.getBounds();
    }
    mini.value = true;
    PcWatch.instance?.window('small player');
    await windowManager.setMinimumSize(size);
    await windowManager.setResizable(false);
    await windowManager.setSize(size);
    await windowManager.setAlignment(Alignment.bottomRight);
    await windowManager.setAlwaysOnTop(true);
  });

  static Future<void> onTop(bool on) => _try(() => windowManager.setAlwaysOnTop(on));

  /// Back to the whole app, where it was.
  static Future<void> hideMini() async {
    if (!mini.value) return;
    await _try(() async {
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setResizable(true);
      final b = _before;
      if (b != null) await windowManager.setBounds(b);
      await windowManager.setMinimumSize(_least);
      if (_beforeMax) await windowManager.maximize();
    });
    mini.value = false;
    PcWatch.instance?.window('whole app again');
  }

  /// Before the first screen: nothing here may stop Serene from starting.
  static Future<void> prepare() async {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setMinimumSize(_least);
      // Serene draws its own title bar (ui/desktop/pc_title_bar.dart).
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
      await windowManager.setTitle('Serene Music');
    } catch (e) {
      appLog('[window] not prepared: ${e.runtimeType}');
    }
  }

  /// Once the core is up (it keeps the settings).
  static Future<void> start(SerenePlayer player) async {
    final w = _it = DesktopWindow._(player);
    PcWatch.playing = () => player.snapshot.playing;
    try {
      final saved = readWindow(await api.getDeviceSetting(key: _boundsKey));
      if (saved != null) {
        // A screen that is no longer there would leave the window out of sight:
        // only the size is taken when its place can't be checked.
        await windowManager.setSize(saved.bounds.size);
        if (saved.maximised && hidden) {
          w._maximiseLater = true; // filling the screen would show it
        } else if (saved.maximised) {
          await windowManager.maximize();
        }
      }
      maximised.value = await windowManager.isMaximized();
      windowManager.addListener(w);
      w._startTaskbar();
      await windowManager.setPreventClose(true);
      await w._setTray(jsonDecode(await api.getDeviceSetting(key: trayKey) ?? 'false') == true);
    } catch (e) {
      appLog('[window] not started: ${e.runtimeType}');
    }
    if (hidden) w._tray ? appLog('[window] opened with the PC, out of sight') : showNow();
  }

  static bool get keepsInTray => _it?._tray ?? false;

  static Future<void> keepInTray(bool on) async {
    // Without the tray Serene can't start out of sight either.
    if (!on && Platform.isWindows) await _device.invokeMethod<void>('setOpensWithPc', false);
    await api.setDeviceSetting(key: trayKey, valueJson: jsonEncode(on));
    await _it?._setTray(on);
  }

  Future<void> _setTray(bool on) async {
    if (on == _tray) return;
    if (on) {
      await _picture();
      PcAppIcon.shown.addListener(_newPicture);
      if (Platform.isWindows) await trayManager.setToolTip('Serene Music');
      await _setMenu(_player.snapshot.playing);
      _watch = _player.snapshots.listen((p) {
        if (p.playing != _menuPlaying) unawaited(_try(() => _setMenu(p.playing)));
      });
      trayManager.addListener(this);
    } else {
      PcAppIcon.shown.removeListener(_newPicture);
      await _watch?.cancel();
      _menuPlaying = null;
      trayManager.removeListener(this);
      await trayManager.destroy();
    }
    _tray = on;
  }

  static Future<void> _picture() => trayManager.setIcon(PcAppIcon.shown.value.isEmpty ? 'assets/logo/tray.ico' : PcAppIcon.shown.value);
  static void _newPicture() => unawaited(_try(_picture));

  Future<void> _setMenu(bool playing) {
    _menuPlaying = playing;
    return trayManager.setContextMenu(Menu(items: [
      MenuItem(key: 'open', label: 'Open Serene Music'),
      MenuItem.separator(),
      MenuItem(key: 'play', label: playing ? 'Pause' : 'Play'),
      MenuItem(key: 'next', label: 'Next song'),
      MenuItem.submenu(key: 'sleep', label: 'Sleep timer', submenu: Menu(items: [
        MenuItem(key: 'sleep:15', label: '15 minutes'),
        MenuItem(key: 'sleep:30', label: '30 minutes'),
        MenuItem(key: 'sleep:60', label: '1 hour'),
        MenuItem(key: 'sleep:0', label: 'When this song ends'),
        MenuItem.separator(),
        MenuItem(key: 'sleep:off', label: 'Off'),
      ])),
      MenuItem.separator(),
      MenuItem(key: 'quit', label: 'Quit'),
    ]));
  }

  Future<void> _show() async {
    PcWatch.instance?.window('opened from the tray');
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _quit() async {
    appLog('[window] quit');
    // Quitting must work even if one of these does not answer.
    try {
      await _keep().timeout(const Duration(seconds: 1));
    } catch (_) {}
    // Out of sight at once; what is left to do needs no window.
    await _try(() => windowManager.hide().timeout(const Duration(seconds: 1)));
    try {
      if (_player.snapshot.playing) await _player.pause().timeout(const Duration(seconds: 1));
      if (_tray) await trayManager.destroy().timeout(const Duration(seconds: 1));
    } catch (_) {}
    try {
      await onQuit?.call().timeout(const Duration(seconds: 3));
    } catch (e) {
      appLog('[window] before the end: ${e.runtimeType}');
    }
    await PcWatch.closed().timeout(const Duration(seconds: 1), onTimeout: () {});
    if (Platform.isWindows) {
      // Everything is saved. Taking the drawing engine apart crashed inside it, and the
      // window said "Not responding" for 15 seconds: Windows clears up after us instead.
      appLog('[window] the end');
      await AppLog.flush().timeout(const Duration(seconds: 1), onTimeout: () {});
      await _try(() => _device.invokeMethod<void>('end').timeout(const Duration(seconds: 2)));
    }
    await windowManager.destroy();
  }

  Future<void> _keep() async {
    // The small player's size is not the window's.
    if (mini.value) return;
    final max = _maximiseLater || await windowManager.isMaximized();
    if (!max) _normal = await windowManager.getBounds();
    final r = _normal;
    if (r != null) await api.setDeviceSetting(key: _boundsKey, valueJson: writeWindow(r, maximised: max));
  }

  void _soon() {
    _save?.cancel();
    _save = Timer(const Duration(seconds: 1), () => unawaited(_keep().catchError((Object _) {})));
  }

  /// The window is on the screen, whoever asked for it.
  @override
  void onWindowFocus() {
    hidden = false;
    if (!_maximiseLater) return;
    _maximiseLater = false;
    unawaited(_try(windowManager.maximize));
  }

  @override
  void onWindowResized() => _soon();
  @override
  void onWindowMinimize() => PcWatch.instance?.window('made small to the taskbar');
  @override
  void onWindowRestore() => PcWatch.instance?.window('back from the taskbar');

  @override
  void onWindowMaximize() {
    PcWatch.instance?.window('fills the screen');
    maximised.value = true;
    _soon();
  }

  @override
  void onWindowUnmaximize() {
    PcWatch.instance?.window('no longer fills the screen');
    maximised.value = false;
    _soon();
  }


  @override
  void onWindowClose() {
    if (!_tray) return unawaited(_quit());
    PcWatch.instance?.window('closed to the tray');
    unawaited(windowManager.hide());
  }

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
    final String k when k.startsWith('sleep:') => onSleep?.call(int.tryParse(k.substring(6))),
    _ => null,
  };
}

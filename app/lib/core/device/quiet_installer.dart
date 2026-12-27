/// Updates that install without a screen of their own: on a PC by the setup
/// file, on Android 12 and newer by Android itself (UpdateInstaller.kt).
library;

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../bridge/bridge.dart' show NetworkKind;
import '../desktop/desktop.dart';
import '../desktop/desktop_updates.dart';
import '../desktop/desktop_window.dart';
import '../state/conditions.dart' show networkKindFrom;
import 'device_info.dart';
import 'native_bridge.dart';

abstract class QuietInstaller {
  const QuietInstaller();

  /// Can this device do it at all? On Android: 12 or newer, with installs from Serene allowed.
  Future<bool> can();

  /// Is this a connection that costs nothing? An update nobody asked for never uses mobile data.
  Future<bool> freeNetwork() async {
    final on = await Connectivity().checkConnectivity();
    return networkKindFrom(on, metered: await const SereneDevice().isMetered()) == NetworkKind.wifi;
  }

  /// The connection became another one.
  Stream<void> get networkChanges => Connectivity().onConnectivityChanged;

  /// "Restart to update": installs the file at [path] now, which ends Serene.
  Future<void> now(String path);

  /// Installs it by itself when Serene isn't used: on closing it (PC), or once it is hidden and quiet (Android).
  Future<void> later(String path);

  /// Takes back [later].
  Future<void> never();
}

class PcQuietInstaller extends QuietInstaller {
  const PcQuietInstaller();
  @override
  Future<bool> can() async => Platform.isWindows;

  @override
  Future<void> now(String path) async {
    await never();
    await runWindowsSetup(path, reopen: true);
    await DesktopWindow.quit();
  }

  @override
  Future<void> later(String path) async => DesktopWindow.onQuit = () => runWindowsSetup(path, reopen: false);

  @override
  Future<void> never() async => DesktopWindow.onQuit = null;
}

class AndroidQuietInstaller extends QuietInstaller {
  const AndroidQuietInstaller();
  static const _native = SereneNative();

  @override
  Future<bool> can() async => await _native.call<bool>('updateCanQuietly') ?? false;

  @override
  Future<void> now(String path) async {
    if (await _native.call<bool>('updateNow', {'path': path}) != true) throw StateError("Couldn't install the update.");
  }

  @override
  Future<void> later(String path) => _native.call<bool>('updateLater', {'path': path});

  @override
  Future<void> never() => _native.call<void>('updateNever');
}

/// The one for this device, or null.
QuietInstaller? quietInstallerHere() => isDesktop
    ? const PcQuietInstaller()
    : SereneNative.onAndroid
    ? const AndroidQuietInstaller()
    : null;

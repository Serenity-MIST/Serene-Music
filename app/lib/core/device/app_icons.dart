/// Serene's picture on the device: which app icon is on, and on Android shortcuts with a
/// picture of the person's choice. The Android side is AppIcon.kt, the PC's is PcAppIcon.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/desktop.dart';
import '../desktop/pc_app_icon.dart';
import 'native_bridge.dart';

class AppIconChoice {
  const AppIconChoice(this.id, this.name);

  /// As in AppIcon.kt and the manifest.
  final String id;
  final String name;

  /// The picture, from tool/brand/make_app_icons.mjs.
  String get asset => 'assets/app-icons/$id.png';
}

const appIconChoices = [
  AppIconChoice('serene', 'Serene'),
  AppIconChoice('hutao', 'Hu Tao'),
  AppIconChoice('furina', 'Furina'),
];

class AppIcons {
  const AppIcons();
  static const _native = SereneNative();

  /// The home screen says a shortcut was added; carries its id.
  static final shortcutAdded = StreamController<String>.broadcast();

  /// The id of the icon that is on, read from Android each time.
  Future<String?> current() => isDesktop ? PcAppIcon.current() : _native.call<String>('appIcon');

  Future<void> choose(String id) => isDesktop ? PcAppIcon.choose(id) : _native.call<void>('setAppIcon', {'id': id});

  Future<bool> canPin() async => !isDesktop && (await _native.call<bool>('canPinShortcut') ?? false);

  /// Asks the home screen to add a shortcut that opens Serene. [picture] is any image file's
  /// bytes. False when the question couldn't be asked; [shortcutAdded] tells when it is there.
  Future<bool> pin({required String id, required String label, required Uint8List picture}) async =>
      await _native.call<bool>('pinShortcut', {'id': id, 'label': label, 'picture': picture}) ?? false;
}

final appIconsProvider = Provider<AppIcons>((ref) => const AppIcons());

/// The icon that is on; null while asking, or when Android can't say.
final appIconProvider = FutureProvider.autoDispose<String?>((ref) async {
  try {
    return await ref.watch(appIconsProvider).current();
  } catch (_) {
    return null;
  }
});

final canPinShortcutProvider = FutureProvider.autoDispose<bool>((ref) async {
  try {
    return await ref.watch(appIconsProvider).canPin();
  } catch (_) {
    return false;
  }
});

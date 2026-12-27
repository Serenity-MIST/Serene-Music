/// Installing an update on a PC: the setup file from the GitHub release is run
/// quietly, replaces Serene and opens it again.
library;

import 'dart:io';

import '../../diagnostics/apk_installer.dart';
import '../../diagnostics/update_check.dart';

/// The Windows setup file of a release, or null when it has none.
ReleaseAsset? pickWindowsAsset(List<ReleaseAsset> assets) {
  for (final a in assets) {
    final n = a.name.toLowerCase();
    if (n.endsWith('.exe') && n.contains('windows')) return a;
  }
  return null;
}

class WindowsInstaller implements ApkInstaller {
  const WindowsInstaller();

  /// The setup installs for this user only, so Windows asks for nothing.
  @override
  Future<bool> canInstall() async => Platform.isWindows;

  @override
  Future<void> openInstallSettings() async {}

  @override
  Future<String?> deviceAbi() async => 'windows';

  @override
  Future<void> install(String path) => runWindowsSetup(path, reopen: true);
}

/// Starts the setup file without a window of its own. It waits until Serene has
/// closed (windows/installer.iss), replaces it, and opens it again when [reopen].
Future<void> runWindowsSetup(String path, {required bool reopen}) async {
  if (!await File(path).exists()) throw StateError("Couldn't find the downloaded update.");
  await Process.start(
    path,
    ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/UPDATE=${reopen ? 1 : 2}'],
    mode: ProcessStartMode.detached,
  );
}

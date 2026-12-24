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
  Future<void> install(String path) async {
    if (!await File(path).exists()) throw StateError("Couldn't find the downloaded update.");
    // The setup closes Serene, replaces it and starts it again.
    await Process.start(path, const ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/UPDATE=1'], mode: ProcessStartMode.detached);
  }
}

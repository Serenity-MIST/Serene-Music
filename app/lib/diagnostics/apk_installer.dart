/// The phone side of "Download and install": what the app needs from Android.
///
/// NOTE FOR CORE (the one place to plug the native side in):
///   Provide a real [ApkInstaller] and set it as the default in [apkInstallerProvider]
///   (or override that provider in `main.dart`). Android needs:
///   1. `canInstall()`: `PackageManager.canRequestPackageInstalls()` for this app.
///   2. `openInstallSettings()`: start `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` with
///      `package:<this app's id>` so the person lands on Serene's own switch.
///   3. `install(apkPath)`: open `android.intent.action.VIEW` (or the package installer) on a
///      `content://` Uri made by a FileProvider, with `FLAG_GRANT_READ_URI_PERMISSION`. The
///      APK sits in the app cache folder, in an `updates` sub-folder (path_provider's
///      `getTemporaryDirectory()`), so the FileProvider needs a `<cache-path>` entry for it.
///      Also add `REQUEST_INSTALL_PACKAGES` to the manifest.
///   4. `deviceAbi()`: the first of `Build.SUPPORTED_ABIS` (e.g. `arm64-v8a`), so the right
///      APK is picked (`-arm64`, `-armv7`, else `-universal`). Null is fine (universal).
///   `install` returns once the system installer has been opened (not when it finishes). If it
///   cannot open it, it throws with a short plain sentence; the app shows that sentence.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/desktop/desktop.dart';
import '../core/desktop/desktop_updates.dart';
import '../core/device/native_apk_installer.dart';

abstract class ApkInstaller {
  /// True when Android lets this app install APKs.
  Future<bool> canInstall();

  /// Opens the Android settings switch "install unknown apps" for this app.
  Future<void> openInstallSettings();

  /// Hands the APK at [apkPath] to Android's installer. Throws a plain sentence on failure.
  Future<void> install(String apkPath);

  /// The phone's main ABI (`arm64-v8a`, `armeabi-v7a`, `x86_64`), or null if unknown.
  Future<String?> deviceAbi();
}

/// The line shown while the native side is not plugged in.
const installUnavailableLine = "Installing isn't available in this build yet";

/// Placeholder until Core's native side exists: it never installs anything.
class UnavailableApkInstaller implements ApkInstaller {
  const UnavailableApkInstaller();
  @override
  Future<bool> canInstall() async => false;
  @override
  Future<void> openInstallSettings() async =>
      throw StateError(installUnavailableLine);
  @override
  Future<void> install(String apkPath) async =>
      throw StateError(installUnavailableLine);
  @override
  Future<String?> deviceAbi() async => null;
}

/// Swapped for Core's real installer (and for fakes in tests).
final apkInstallerProvider = Provider<ApkInstaller>(
  (ref) => isDesktop ? const WindowsInstaller() : const NativeApkInstaller(),
);

import '../../diagnostics/apk_installer.dart';
import 'app_updates_native.dart' as native;

/// The real [ApkInstaller], backed by the native calls in `app_updates_native.dart`.
class NativeApkInstaller implements ApkInstaller {
  const NativeApkInstaller();

  @override
  Future<bool> canInstall() => native.canInstallPackages();

  @override
  Future<void> openInstallSettings() => native.openInstallPermissionSettings();

  @override
  Future<void> install(String apkPath) async {
    if (!await native.installApk(apkPath)) {
      throw StateError("Couldn't open the installer.");
    }
  }

  @override
  Future<String?> deviceAbi() => native.deviceAbi();
}

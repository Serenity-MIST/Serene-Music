import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'device_info.dart';

/// Name of the folder (inside the app's cache folder) that downloaded update
/// APKs go in. It must match `android/app/src/main/res/xml/update_paths.xml`,
/// the only place the Android installer is allowed to read from.
const String updatesDirName = 'updates';

/// The folder to download an update APK into: `<cache>/updates`. Created if
/// missing. Same folder the Android FileProvider shares.
Future<Directory> updatesDir() async {
  final cache = await getTemporaryDirectory();
  return Directory('${cache.path}${Platform.pathSeparator}$updatesDirName')
      .create(recursive: true);
}

/// Whether the user has allowed this app to install other apps ("install
/// unknown apps"). Always true below Android 8. False if the check fails.
Future<bool> canInstallPackages() async {
  try {
    return await SereneDevice.channel.invokeMethod<bool>(
          'canInstallPackages',
        ) ??
        false;
  } catch (e) {
    debugPrint('canInstallPackages failed: $e');
    return false;
  }
}

/// Opens the Android page where the user can allow installs from this app.
Future<void> openInstallPermissionSettings() async {
  try {
    await SereneDevice.channel.invokeMethod<void>(
      'openInstallPermissionSettings',
    );
  } catch (e) {
    debugPrint('openInstallPermissionSettings failed: $e');
  }
}

/// Opens the system installer for the APK at [path]. The file must be inside
/// [updatesDir]. Returns true once the installer screen was started, false if
/// the file is missing, outside the folder, or the installer could not open.
Future<bool> installApk(String path) async {
  try {
    return await SereneDevice.channel.invokeMethod<bool>('installApk', {
          'path': path,
        }) ??
        false;
  } on PlatformException catch (e) {
    debugPrint('installApk failed: ${e.code} ${e.message}');
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// The phone's main CPU type, the first of `Build.SUPPORTED_ABIS` (for example
/// `arm64-v8a`). Null if unknown.
Future<String?> deviceAbi() async {
  try {
    return await SereneDevice.channel.invokeMethod<String>('deviceAbi');
  } catch (e) {
    debugPrint('deviceAbi failed: $e');
    return null;
  }
}

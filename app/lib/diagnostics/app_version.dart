import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Only used in tests and when the phone cannot tell us. Keep in step with `version:` in
/// pubspec.yaml (a test checks this). The app itself reads the version it was built with.
const fallbackAppVersion = '1.1.2-beta.2';

/// The version the app is running, once known (the fallback until then). The crash log reads it.
String runningAppVersion = fallbackAppVersion;

/// The version this app was built with (from the platform), else [fallbackAppVersion].
Future<String> loadAppVersion() async {
  try {
    final v = (await PackageInfo.fromPlatform()).version.trim();
    if (v.isNotEmpty) return runningAppVersion = v;
  } catch (_) {}
  return fallbackAppVersion;
}

/// The running version, as a future (update checks wait for it).
final runningVersionProvider = FutureProvider<String>((ref) => loadAppVersion());

/// The running version for screens: the real one once loaded, the fallback for a moment before.
/// Tests and screenshots override it.
final appVersionProvider = Provider<String>((ref) => ref.watch(runningVersionProvider).value ?? fallbackAppVersion);

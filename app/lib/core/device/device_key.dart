/// This phone's own key, which encrypts the AI keys kept on it. Android makes
/// and keeps it (DeviceKey.kt); the core gets it once at start-up.
library;

import '../bridge/bridge.dart' as api;
import 'device_links.dart' show appLog;
import 'native_bridge.dart';

/// Never throws: without the key only the saved AI keys can't be used. The
/// log gets the kind of error and never the key.
Future<void> giveCoreItsKey({
  Future<String?> Function()? read,
  Future<void> Function(String key)? give,
  void Function(String line)? log,
}) async {
  try {
    final key = await (read ?? () => const SereneNative().call<String>('aiDeviceKey'))();
    if (key == null || key.isEmpty) return;
    await (give ?? (k) => api.aiSetDeviceKey(keyBase64: k))(key);
  } catch (e) {
    (log ?? appLog)("[key] this phone's key is not ready: ${e.runtimeType}");
  }
}

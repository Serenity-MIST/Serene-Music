/// Starts the Rust core (`initCore`) with this device's folders and locale.
/// Call after `initRustCore()` and before the player or any other api call.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:path_provider/path_provider.dart';

import 'boot/boot_timing.dart';
import '../diagnostics/app_log.dart' show serenelogsDir;
import 'desktop/desktop.dart';
import 'bridge/bridge.dart';

Future<void> startSereneCore() async {
  if (isCoreStarted()) {
    bootTiming.mark(BootStep.coreReady);
    return;
  }
  // The three folder lookups don't depend on each other.
  final dirs = await Future.wait<Directory?>([
    getApplicationSupportDirectory(),
    getTemporaryDirectory(),
    // Android only; on a PC the call is an error.
    if (Platform.isAndroid) getExternalStorageDirectory() else Future.value(),
  ]);
  final support = dirs[0]!;
  final cache = dirs[1]!;
  // App-specific external music folder when there is one (no permission
  // needed); otherwise inside the app's own data.
  final external = dirs[2];
  final downloads = Directory(
    '${(external ?? support).path}${Platform.pathSeparator}downloads',
  );
  await downloads.create(recursive: true);
  final locale = PlatformDispatcher.instance.locale;
  // The core sets up its log file inside initCore, so the log folder (the same
  // external `logs/` the app log uses) must be set first. If it can't be worked
  // out the core falls back to data_dir.
  try {
    final logs = await serenelogsDir();
    if (logs != null) setLogDir(logDir: logs.path);
  } catch (_) {}
  // Returns once the database is open; plugins, mixes and sync load in the
  // background inside the core (calls that need plugins wait for them).
  await initCore(
    config: CoreConfig(
      dataDir: support.path,
      downloadDir: downloads.path,
      cacheDir: cache.path,
      platform: isDesktop ? DevicePlatform.windows : DevicePlatform.android,
      deviceName: isDesktop ? Platform.localHostname : 'Phone',
      country: locale.countryCode ?? 'GB',
      locale: locale.toLanguageTag(),
    ),
  );
  bootTiming.mark(BootStep.coreReady);
  // Not needed for the first paint: saved in the background.
  unawaited(_builtInSync());
}

/// The Supabase project is built into the app (scripts/build-app.ps1 passes
/// it from .env with --dart-define-from-file), so people only ever see
/// "Sign in". Saved silently on first start; a no-op afterwards.
const builtInSyncUrl = String.fromEnvironment('SERENE_SUPABASE_URL');
const builtInSyncKey = String.fromEnvironment('SERENE_SUPABASE_ANON_KEY');

/// true when this build has the Supabase project built in.
bool get hasBuiltInSync => builtInSyncUrl.isNotEmpty && builtInSyncKey.isNotEmpty;

Future<void> _builtInSync() async {
  if (!hasBuiltInSync) return;
  try {
    await ensureSyncConfig(url: builtInSyncUrl, anonKey: builtInSyncKey);
  } catch (e) {
    // Sync stays off; the rest of the app works without it.
    // ignore: avoid_print
    print('Serene: built-in sync config failed: $e');
  }
}

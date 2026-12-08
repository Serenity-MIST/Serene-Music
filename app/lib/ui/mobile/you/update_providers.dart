/// Update check state: the repo setting, the daily automatic check and the
/// manual check. With no repo typed it asks the default one ([defaultUpdateRepo]).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../diagnostics/apk_download.dart';
import '../../../diagnostics/app_version.dart';
import '../../../diagnostics/update_check.dart';
import 'you_backend.dart';

const updateRepoKey = 'update_repo';
const updateLastCheckKey = 'update_last_check';
const updateFoundKey = 'update_found';

/// The version the person said "Not now" to; its card stays hidden until a newer one appears.
const updateDismissedKey = 'update_dismissed';

/// Swapped for a fake in tests.
final releaseFetcherProvider = Provider<ReleaseFetcher>((ref) => httpFetch);

/// Opens a link in the browser. Swapped for a fake in tests.
final urlOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => (u) => launchUrl(u, mode: LaunchMode.externalApplication),
);

/// Saves the update file. Swapped for a fake in tests.
final apkDownloaderProvider = Provider<ApkDownloader>((ref) => httpDownload);

/// The folder the update file goes in (the app cache, so Android may clear it).
final updateDirProvider = Provider<Future<Directory> Function()>(
  (ref) => () async => Directory('${(await getTemporaryDirectory()).path}/updates'),
);

final coreVersionProvider = FutureProvider.autoDispose<String>((ref) async {
  try {
    return ref.watch(youBackendProvider).coreVersion();
  } catch (_) {
    return 'unknown';
  }
});

String _decodeString(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  try {
    final v = jsonDecode(raw);
    return v is String ? v : '';
  } catch (_) {
    return raw;
  }
}

final updateRepoProvider = FutureProvider.autoDispose<String>((ref) async {
  return _decodeString(await ref.watch(youBackendProvider).getDeviceSetting(updateRepoKey)).trim();
});

class UpdateNotifier extends Notifier<UpdateResult?> {
  @override
  UpdateResult? build() => null;

  Future<String> _repo() async =>
      _decodeString(await ref.read(youBackendProvider).getDeviceSetting(updateRepoKey)).trim();

  Future<void> saveRepo(String repo) async {
    final b = ref.read(youBackendProvider);
    await b.setDeviceSetting(updateRepoKey, jsonEncode(repo.trim()));
    await b.setDeviceSetting(updateLastCheckKey, jsonEncode(0));
    await b.setDeviceSetting(updateFoundKey, jsonEncode(''));
    ref.invalidate(updateRepoProvider);
    state = null;
  }

  /// Manual check: always asks GitHub (if a repo is set) and shows the answer.
  Future<void> check() async {
    state = const UpdateChecking();
    final r = await checkForUpdates(
      repo: await _repo(),
      currentVersion: appVersion,
      fetch: ref.read(releaseFetcherProvider),
    );
    state = r;
    await _remember(r);
    // Asking by hand shows the card again, even after "Not now".
    if (r is UpdateAvailable) await ref.read(updateDismissedProvider.notifier).clear();
  }

  /// Once a day at start: silent, never shows an error.
  Future<void> autoCheck({DateTime? now}) async {
    try {
      final b = ref.read(youBackendProvider);
      final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
      final last = int.tryParse(await b.getDeviceSetting(updateLastCheckKey) ?? '') ?? 0;
      if (t - last < const Duration(hours: 24).inMilliseconds && t >= last) {
        // Checked today already: show what it found, if anything.
        final raw = _decodeString(await b.getDeviceSetting(updateFoundKey));
        if (raw.isNotEmpty) {
          final found = UpdateAvailable.tryFromJson(jsonDecode(raw));
          if (found != null && isNewerVersion(found.version, appVersion)) state = found;
        }
        return;
      }
      final r = await checkForUpdates(
        repo: await _repo(),
        currentVersion: appVersion,
        fetch: ref.read(releaseFetcherProvider),
      );
      if (r is UpdateError) return;
      await b.setDeviceSetting(updateLastCheckKey, jsonEncode(t));
      await _remember(r, stamp: false);
      if (r is UpdateAvailable) state = r;
    } catch (_) {}
  }

  Future<void> _remember(UpdateResult r, {bool stamp = true}) async {
    if (r is UpdateError || r is UpdateNotSetUp) return;
    try {
      final b = ref.read(youBackendProvider);
      if (stamp) await b.setDeviceSetting(updateLastCheckKey, jsonEncode(DateTime.now().millisecondsSinceEpoch));
      await b.setDeviceSetting(updateFoundKey, jsonEncode(r is UpdateAvailable ? jsonEncode(r.toJson()) : ''));
    } catch (_) {}
  }
}

final updateProvider = NotifierProvider<UpdateNotifier, UpdateResult?>(UpdateNotifier.new);

/// "Not now": remembers the version it was said to. Loads after start, so the card only
/// shows once the answer is known (no flash).
class UpdateDismissedNotifier extends AsyncNotifier<String> {
  @override
  Future<String> build() async {
    try {
      return _decodeString(await ref.read(youBackendProvider).getDeviceSetting(updateDismissedKey));
    } catch (_) {
      return '';
    }
  }

  Future<void> dismiss(String version) async {
    state = AsyncData(version);
    try {
      await ref.read(youBackendProvider).setDeviceSetting(updateDismissedKey, jsonEncode(version));
    } catch (_) {}
  }

  Future<void> clear() async {
    if ((state.value ?? '').isEmpty) return;
    state = const AsyncData('');
    try {
      await ref.read(youBackendProvider).setDeviceSetting(updateDismissedKey, jsonEncode(''));
    } catch (_) {}
  }
}

final updateDismissedProvider = AsyncNotifierProvider<UpdateDismissedNotifier, String>(UpdateDismissedNotifier.new);

/// The update to offer on Profile: a newer version than the one said "Not now" to.
final updateOfferProvider = Provider<UpdateAvailable?>((ref) {
  final u = ref.watch(updateProvider);
  final gone = ref.watch(updateDismissedProvider);
  if (u is! UpdateAvailable || !gone.hasValue) return null;
  final d = gone.value!;
  return d.isEmpty || isNewerVersion(u.version, d) ? u : null;
});

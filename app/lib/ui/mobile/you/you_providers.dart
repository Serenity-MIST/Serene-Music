/// Read-only providers over [YouBackend]. Mutations call the backend and then
/// `ref.invalidate(...)` the provider they changed.
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/device/device_links.dart';
import '../../../core/start_core.dart' show hasBuiltInSync;
import '../../../core/state/library_changes_provider.dart';
import '../../../design/design.dart' show SereneCover;
import 'you_backend.dart';

typedef _B = YouBackend;
_B _b(Ref ref) => ref.watch(youBackendProvider);

final deviceInfoProvider = FutureProvider.autoDispose<api.DeviceInfo>(
  (ref) => _b(ref).deviceInfo(),
);
final devicesProvider = FutureProvider.autoDispose<List<api.Device>>(
  (ref) => _b(ref).devices(),
);
final syncStatusProvider = FutureProvider.autoDispose<api.SyncStatus>(
  (ref) => _b(ref).syncStatus(),
);
final authSessionProvider = FutureProvider.autoDispose<api.AuthSession?>(
  (ref) => _b(ref).authSession(),
);
final snapshotsProvider = FutureProvider.autoDispose<List<api.SnapshotInfo>>(
  (ref) => _b(ref).snapshots(),
);

/// (set up, unlocked)
final secretsStateProvider = FutureProvider.autoDispose<(bool, bool)>((
  ref,
) async {
  final b = _b(ref);
  final setUp = await b.secretsSetUp();
  final unlocked = setUp ? await b.secretsUnlocked() : false;
  return (setUp, unlocked);
});

final hiddenItemsProvider = FutureProvider.autoDispose<List<api.HiddenItem>>(
  (ref) => _b(ref).hiddenItems(),
);

/// Periods the stats page offers.
final statsProvider = FutureProvider.autoDispose
    .family<api.StatsSummary, api.StatsPeriodKind>(
      (ref, kind) {
        ref.watch(playsChangedProvider); // re-run after each saved play
        return _b(ref).statsSummary(api.StatsPeriod(kind: kind));
      },
    );

final recapProvider = FutureProvider.autoDispose.family<api.YearRecap, int>(
  (ref, year) {
    ref.watch(playsChangedProvider);
    return _b(ref).yearRecap(year);
  },
);

class DownloadRulesNotifier extends AsyncNotifier<api.DownloadRules> {
  @override
  Future<api.DownloadRules> build() => ref.watch(youBackendProvider).downloadRules();

  Future<void> edit(api.DownloadRules Function(api.DownloadRules) f) async {
    final cur = state.value ?? await future;
    final next = f(cur);
    state = AsyncData(next);
    await ref.read(youBackendProvider).setDownloadRules(next);
    ref.invalidate(storageUsageProvider);
  }
}

final downloadRulesProvider =
    AsyncNotifierProvider<DownloadRulesNotifier, api.DownloadRules>(
      DownloadRulesNotifier.new,
    );

/// Title and artist of a downloaded song, looked up on the device.
final trackLabelProvider = FutureProvider.autoDispose.family<(String, String), String>((ref, id) async {
  final t = await _b(ref).getTrack(id);
  return t == null ? (id, "") : (t.title, t.artistDisplay);
});
final storageUsageProvider = FutureProvider.autoDispose<api.StorageUsage>(
  (ref) => _b(ref).storageUsage(),
);
final downloadsListProvider =
    FutureProvider.autoDispose<List<api.DownloadItem>>(
      (ref) => _b(ref).listDownloads(),
    );
final localFoldersProvider = FutureProvider.autoDispose<List<api.LocalFolder>>(
  (ref) => _b(ref).localFolders(),
);

final installedPluginsProvider =
    FutureProvider.autoDispose<List<api.InstalledPlugin>>(
      (ref) => _b(ref).installedPlugins(),
    );
final sourceHealthProvider =
    FutureProvider.autoDispose<List<api.SourceHealth>>(
      (ref) => _b(ref).sourceHealth(),
    );
final reposProvider = FutureProvider.autoDispose<List<api.RepoInfo>>(
  (ref) => _b(ref).listRepos(),
);
final availablePluginsProvider =
    FutureProvider.autoDispose<List<api.AvailablePlugin>>(
      (ref) => _b(ref).availablePlugins(),
    );
final providerPriorityProvider = FutureProvider.autoDispose<api.ProviderPriority>(
  (ref) => _b(ref).providerPriority(),
);

/// Sleep timer fade default in seconds (device setting `sleep_fade_seconds`).
const sleepFadeKey = 'sleep_fade_seconds';
final sleepFadeProvider = FutureProvider.autoDispose<int>((ref) async {
  final raw = await _b(ref).getDeviceSetting(sleepFadeKey);
  return int.tryParse(raw ?? '') ?? 30;
});

api.DownloadRules copyRules(
  api.DownloadRules r, {
  bool? enabled,
  api.NetworkPolicy? network,
  Object? monthlyMobileCapMb = _keep,
  bool? includeRecentPlaylists,
  bool? includeRecentAlbums,
  bool? includeLiked,
  bool? includeDailyMixes,
  int? recentDays,
  int? storageLimitMb,
  bool? onlyWhileCharging,
  api.StreamQuality? quality,
}) => api.DownloadRules(
  enabled: enabled ?? r.enabled,
  network: network ?? r.network,
  monthlyMobileCapMb: identical(monthlyMobileCapMb, _keep)
      ? r.monthlyMobileCapMb
      : monthlyMobileCapMb as int?,
  includeRecentPlaylists: includeRecentPlaylists ?? r.includeRecentPlaylists,
  includeRecentAlbums: includeRecentAlbums ?? r.includeRecentAlbums,
  includeLiked: includeLiked ?? r.includeLiked,
  includeDailyMixes: includeDailyMixes ?? r.includeDailyMixes,
  recentDays: recentDays ?? r.recentDays,
  storageLimitMb: storageLimitMb ?? r.storageLimitMb,
  onlyWhileCharging: onlyWhileCharging ?? r.onlyWhileCharging,
  quality: quality ?? r.quality,
);

const Object _keep = Object();

/// Cover for a downloaded or hidden song, by track id. Real artwork is not
/// wired into these pages yet, so the default picks one of the made-up
/// covers from the id; tests override it to match a mockup.
final songCoverProvider = Provider<SereneCover Function(String id)>((ref) => (id) => SereneCover.values[id.hashCode.abs() % SereneCover.values.length]);

final freeBytesProvider = FutureProvider.autoDispose<int?>((ref) => _b(ref).freeBytes());

/// Weekly backups for the Sync page. Never loads for long: it gives an empty list when
/// sync isn't ready, the call fails, or the core takes over 4 seconds.
final weeklyBackupsProvider = FutureProvider.autoDispose<List<api.SnapshotInfo>>((ref) async {
  try {
    return await _b(ref).snapshots().timeout(const Duration(seconds: 4));
  } catch (_) {
    return const <api.SnapshotInfo>[];
  }
});

/// true when this build has the sync service built in (see `hasBuiltInSync`).
/// Tests override it. When false, the sync rows give way to one calm line.
final builtInSyncProvider = Provider<bool>((ref) => hasBuiltInSync);

/// Asks Android for permission to read music. Tests swap it.
final audioPermissionProvider = Provider<Future<AudioPermission> Function()>((ref) => requestAudioPermission);

/// The sign-in link result that arrived before the You tab was open (returned once). Tests swap it.
final takeSignInLinkResultProvider = Provider<String? Function()>((ref) => takeSignInLinkResult);

/// Opens Serene's page in Android settings. Tests swap it.
final openAppSettingsProvider = Provider<Future<void> Function()>((ref) => openAppSettings);

/// What happened to a serene://auth sign-in link: 'signedIn' or a friendly
/// error sentence. Tests swap the stream.
final signInLinkResultsProvider = StreamProvider<String>((ref) => signInLinkResults);

/// Picks a music folder and gives back its path (null = cancelled). Tests swap it.
typedef FolderPicker = Future<String?> Function();
/// Kept for pickers that cannot run on a platform.
class FolderPickerMissing implements Exception {
  const FolderPickerMissing();
  @override
  String toString() => 'no folder picker';
}
final folderPickerProvider = Provider<FolderPicker>((ref) => pickFolder);

/// The one place a folder gets picked: the system directory picker. Null when
/// the person cancels (no message).
Future<String?> pickFolder() =>
    // ignore: deprecated_member_use
    FilePicker.getDirectoryPath(dialogTitle: 'Choose a music folder');

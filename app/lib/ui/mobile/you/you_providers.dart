/// Read-only providers over [YouBackend]. Mutations call the backend and then
/// `ref.invalidate(...)` the provider they changed.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' show BuildContext, DatePickerEntryMode, DateTimeRange, showDateRangePicker;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/downloads_changed.dart' show followDownloads;
import '../../../core/bridge/bridge.dart' as api;
import '../../../core/device/device_links.dart';
import '../../../core/start_core.dart' show hasBuiltInSync;
import '../../../core/state/library_changes_provider.dart';
import 'you_backend.dart';

typedef _B = YouBackend;
_B _b(Ref ref) => ref.watch(youBackendProvider);

/// The backend, re-read after a sync brings changes from another device.
_B _synced(Ref ref) {
  ref.watch(libraryChangedProvider);
  return _b(ref);
}

final deviceInfoProvider = FutureProvider.autoDispose<api.DeviceInfo>(
  (ref) => _b(ref).deviceInfo(),
);
final devicesProvider = FutureProvider.autoDispose<List<api.Device>>(
  (ref) => _synced(ref).devices(),
);
/// Re-read on every sync event, so "Syncing…" and "Up to date" never go stale.
///
/// "Synced" library changes only fire when rows arrive from another device, so a round
/// that brought nothing left "Syncing" on screen for ever. The core's status events
/// (a round starting or ending, signed in or out) re-read it too.
final syncStatusProvider = FutureProvider.autoDispose<api.SyncStatus>((ref) {
  final b = _synced(ref);
  try {
    final sub = b.syncEvents().listen(
      (e) {
        if (e.kind == api.SyncEventKind.status || e.kind == api.SyncEventKind.signedIn || e.kind == api.SyncEventKind.signedOut) {
          ref.invalidateSelf();
        }
      },
      onError: (Object _) {},
    );
    ref.onDispose(sub.cancel);
  } catch (_) {
    // No live events (tests without the core): the status still loads once.
  }
  return b.syncStatus();
});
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
  (ref) => _synced(ref).hiddenItems(),
);

/// Periods the stats page offers.
final statsProvider = FutureProvider.autoDispose
    .family<api.StatsSummary, api.StatsPeriodKind>(
      (ref, kind) {
        ref.watch(playsChangedProvider); // re-run after each saved play
        ref.watch(libraryChangedProvider);
        return _b(ref).statsSummary(api.StatsPeriod(kind: kind));
      },
    );

/// When your listening history starts; imports move it back.
final firstPlayProvider = FutureProvider.autoDispose<int?>((ref) {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  return _b(ref).firstPlayAt();
});

final recapProvider = FutureProvider.autoDispose.family<api.YearRecap, int>(
  (ref, year) {
    ref.watch(playsChangedProvider);
    ref.watch(libraryChangedProvider);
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
  (ref) => followDownloads(ref, _b(ref).storageUsage, bytes: true),
);
final downloadsListProvider =
    FutureProvider.autoDispose<List<api.DownloadItem>>(
      (ref) => followDownloads(ref, _b(ref).listDownloads),
    );

/// True for a recently played cache song (not a download the person keeps).
bool isCacheItem(api.DownloadItem d) => d.origin == api.DownloadOrigin.smart && d.smartReason == 'cache';

/// The one rule for "downloaded": a finished download the person keeps. Recently played cache songs
/// (smart, reason 'cache') and anything not finished (queued, waiting, downloading, paused, failed) do not count.
/// A cache song that earned a place ('played'), a liked or mix smart download and a manual download all count.
bool countsAsDownloaded(api.DownloadItem d) => d.status == api.DownloadStatus.done && !isCacheItem(d);

/// The three groups on the Downloads list. In-progress items belong to none: they stay in "Downloading now".
enum DownloadGroup { mine, smart, failed }

/// A finished download the person made or promoted ('played') is "You downloaded"; a finished smart or
/// cache song is "Smart and recently played"; a failed one is "Failed"; anything else is still in progress.
DownloadGroup? downloadGroupOf(api.DownloadItem d) {
  if (d.status == api.DownloadStatus.failed) return DownloadGroup.failed;
  if (d.status != api.DownloadStatus.done) return null;
  if (d.origin == api.DownloadOrigin.manual || d.smartReason == 'played') return DownloadGroup.mine;
  return DownloadGroup.smart;
}

/// How many songs count as downloaded (see [countsAsDownloaded]). Both Downloads pages show this number.
final downloadedCountProvider = FutureProvider.autoDispose<int>(
  (ref) async => (await ref.watch(downloadsListProvider.future)).where(countsAsDownloaded).length,
);

/// Songs on this phone: finished rows in "You downloaded" plus "Smart and recently played" (failed and
/// in-progress left out). The Downloads settings row shows this, so it equals the two list headers added up.
final songsOnPhoneCountProvider = FutureProvider.autoDispose<int>(
  (ref) async => (await ref.watch(downloadsListProvider.future)).where((d) {
    final g = downloadGroupOf(d);
    return g == DownloadGroup.mine || g == DownloadGroup.smart;
  }).length,
);

/// The downloaded songs list: everything except recently played cache songs.
final downloadedSongsProvider = FutureProvider.autoDispose<List<api.DownloadItem>>(
  (ref) async => [for (final d in await ref.watch(downloadsListProvider.future)) if (!isCacheItem(d)) d],
);
final recommendedLimitProvider = FutureProvider.autoDispose<int?>(
  (ref) => _b(ref).recommendedDownloadLimitMb(),
);
final localFoldersProvider = FutureProvider.autoDispose<List<api.LocalFolder>>(
  (ref) => _synced(ref).localFolders(),
);

/// Reads a provider again in 5 seconds, for as long as a page shows it.
void readAgain(Ref ref) {
  final t = Timer(const Duration(seconds: 5), ref.invalidateSelf);
  ref.onDispose(t.cancel);
}

final installedPluginsProvider =
    FutureProvider.autoDispose<List<api.InstalledPlugin>>(
      (ref) => _synced(ref).installedPlugins(),
    );
final sourceHealthProvider =
    FutureProvider.autoDispose<List<api.SourceHealth>>(
      (ref) {
        readAgain(ref);
        return _synced(ref).sourceHealth();
      },
    );
final reposProvider = FutureProvider.autoDispose<List<api.RepoInfo>>(
  (ref) => _synced(ref).listRepos(),
);
final availablePluginsProvider =
    FutureProvider.autoDispose<List<api.AvailablePlugin>>(
      (ref) => _b(ref).availablePlugins(),
    );
final providerPriorityProvider = FutureProvider.autoDispose<api.ProviderPriority>(
  (ref) => _synced(ref).providerPriority(),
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

/// The track behind a downloaded, hidden or alarm song, by id, for its real cover.
/// Null when the id is unknown or the lookup fails (the page then draws the calm default).
final songCoverProvider = FutureProvider.autoDispose.family<api.Track?, String>((ref, id) async {
  try {
    return await _b(ref).getTrack(id);
  } catch (_) {
    return null;
  }
});

final freeBytesProvider = FutureProvider.autoDispose<int?>(
  (ref) => followDownloads(ref, _b(ref).freeBytes, bytes: true),
);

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

/// Opens Serene's page in Android settings. Tests swap it.
final openAppSettingsProvider = Provider<Future<void> Function()>((ref) => openAppSettings);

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

/// The name and picture on Profile. Re-runs after sign-in and when the core says the profile changed.
final profileProvider = FutureProvider.autoDispose<api.UserProfile>((ref) {
  ref.watch(profileChangedProvider);
  ref.watch(libraryChangedProvider);
  ref.watch(authSessionProvider);
  return _b(ref).getProfile();
});

/// Stats for a custom date range (unix ms, from and to).
final statsRangeProvider = FutureProvider.autoDispose.family<api.StatsSummary, ({int from, int to})>((ref, r) {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  return _b(ref).statsSummary(api.StatsPeriod(kind: api.StatsPeriodKind.custom, from: r.from, to: r.to));
});

/// Recap: the decade the year's listening comes from (null when there is no usable history).
final listeningAgeProvider = FutureProvider.autoDispose.family<api.ListeningAge?, int>((ref, year) {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  return _b(ref).listeningAge(year);
});

/// Recap: how many different genres were played in the year.
final genresExploredProvider = FutureProvider.autoDispose.family<int, int>((ref, year) {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  return _b(ref).genresExplored(year);
});

/// Stats: plays and seconds per local day, from (included) to (not included), unix ms.
final playsByDayProvider = FutureProvider.autoDispose.family<List<DayStat>, ({int from, int to})>((ref, r) {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  return _b(ref).playsByDay(r.from, r.to);
});

/// Picks the Custom range on Stats. Tests replace it.
final dateRangePickerProvider = Provider<Future<DateTimeRange?> Function(BuildContext, DateTimeRange?)>((ref) => (context, current) {
  final now = DateTime.now();
  return showDateRangePicker(
    context: context,
    useRootNavigator: true,
    firstDate: DateTime(2000),
    lastDate: DateTime(now.year, now.month, now.day),
    initialDateRange: current,
    // Typing dates needs the phone's date format; the calendar always works.
    initialEntryMode: DatePickerEntryMode.calendarOnly,
  );
});

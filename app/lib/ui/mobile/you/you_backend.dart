/// Everything the Settings and Profile screens ask of the core, in one class,
/// so tests can swap it for a fake (the bridge isn't loaded in tests).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/device/device_info.dart';
import '../../../core/bridge/generated/history_edit_api.dart' as hist;
import 'you_common.dart' show plainError;

/// How creating an account ended (mirrors the core's coming SignUpOutcome).
enum CreateKind { signedIn, confirmEmailSent, failed }

class CreateOutcome {
  const CreateOutcome(this.kind, {this.session, this.email = '', this.message = ''});
  final CreateKind kind;
  final api.AuthSession? session;
  final String email;

  /// Plain-words reason when [kind] is failed.
  final String message;
}

/// True when sign-up worked but the server gave no session because the email has
/// to be confirmed first (the old core threw "the server gave no session ...").
bool needsEmailConfirmation(Object e) {
  final m = e.toString().toLowerCase();
  return m.contains('no session') && m.contains('confirm');
}

/// A sign-up error in plain words.
String signUpErrorText(Object e) {
  final m = e.toString().toLowerCase();
  if (m.contains('already registered') || m.contains('already been registered') || m.contains('already exists') || m.contains('already has an account')) {
    return 'That email already has an account. Sign in instead.';
  }
  if (m.contains('weak_password') || (m.contains('password') && (m.contains('at least') || m.contains('too short') || m.contains('weak')))) {
    return 'That password is too short. Use at least 6 characters.';
  }
  return plainError(e);
}

class YouBackend {
  const YouBackend();

  // Profile and sync
  Future<api.DeviceInfo> deviceInfo() => api.deviceInfo();
  Future<List<api.Device>> devices() => api.devices();
  Future<api.SyncStatus> syncStatus() => api.syncStatus();
  /// Live sync events (a round starting or ending, signed in or out).
  Stream<api.SyncEvent> syncEvents() => api.syncEvents();
  Future<api.AuthSession?> authSession() => api.authSession();
  Future<api.SyncReport> syncNow() => api.syncNow();
  Future<api.AuthSession> signIn(String email, String password) =>
      api.signIn(email: email, password: password);
  Future<api.AuthSession> signUp(String email, String password) =>
      api.signUp(email: email, password: password);
  Future<void> signOut() => api.signOut();
  Future<void> signOutEverywhere() => api.signOutEverywhere();

  /// Creates the account. Never throws for sign-up problems.
  Future<CreateOutcome> createAccount(String email, String password) async {
    try {
      final r = await api.createAccount(email: email, password: password);
      return switch (r.kind) {
        api.SignUpKind.signedIn => CreateOutcome(CreateKind.signedIn, session: r.session, email: r.email),
        api.SignUpKind.confirmEmailSent => CreateOutcome(CreateKind.confirmEmailSent, email: r.email, message: r.message),
        api.SignUpKind.failed => CreateOutcome(CreateKind.failed, email: r.email, message: r.message),
      };
    } catch (e) {
      return CreateOutcome(CreateKind.failed, email: email, message: signUpErrorText(e));
    }
  }

  /// Imports a Spotify or Google Takeout history file (or a folder of them).
  Future<api.ImportHistoryResult> importListeningHistory(String path) =>
      api.importListeningHistory(path: path);

  /// Saves the plays of one or more history files at once; the songs are then
  /// found in the background (see [historyImportProgress]).
  Future<api.HistoryImportStart> startHistoryImport(List<String> paths) =>
      api.startHistoryImport(paths: paths);

  /// How the background part of a history import is going.
  Future<api.HistoryImportProgress> historyImportProgress() => api.historyImportProgress();

  /// Whether the Resend button can work.
  bool get canResendConfirmation => true;

  Future<void> resendConfirmation(String email) => api.resendConfirmation(email: email);
  Future<List<api.SnapshotInfo>> snapshots() => api.snapshots();
  Future<api.SnapshotInfo> snapshotNow() => api.snapshotNow();
  Future<api.RestoreReport> restoreSnapshot(String id) =>
      api.restoreSnapshot(snapshotId: id);
  Future<api.RestoreReport> restoreEverything() => api.restoreEverything();
  Future<api.SnapshotInfo> exportBackup(String path) =>
      api.exportBackup(path: path);
  Future<api.RestoreReport> importBackup(String path) =>
      api.importBackup(path: path);

  /// Where backups are written and read until a file picker is added.
  Future<String> backupPath() async =>
      '${(await getApplicationDocumentsDirectory()).path}/serene-backup.json';

  // Passphrase
  Future<bool> secretsSetUp() => api.secretsSetUp();
  Future<bool> secretsUnlocked() => api.secretsUnlocked();
  Future<void> setUpSecrets(String passphrase) =>
      api.setUpSecrets(passphrase: passphrase);
  Future<void> unlockSecrets(String passphrase) =>
      api.unlockSecrets(passphrase: passphrase);
  Future<void> lockSecrets() => api.lockSecrets();
  Future<void> changePassphrase(String oldP, String newP) =>
      api.changePassphrase(oldPassphrase: oldP, newPassphrase: newP);

  // Hidden
  Future<List<api.HiddenItem>> hiddenItems() => api.hiddenItems();
  Future<void> unhide(api.EntityType t, String id) =>
      api.unhideItem(entityType: t, entityId: id);

  // Stats
  /// When the earliest counted play started (ms), imported ones included.
  Future<int?> firstPlayAt() async => (await api.firstPlayAt())?.toInt();

  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) =>
      api.statsSummary(period: p);
  Future<api.YearRecap> yearRecap(int year) => api.yearRecap(year: year);

  /// Most played songs in [p] (the story asks for a long list to find its clips).
  Future<List<api.TopTrack>> topTracks(api.StatsPeriod p, {int limit = 10}) => api.topTracks(period: p, limit: limit);

  /// Most played genres in [p].
  Future<List<api.TopGenre>> topGenres(api.StatsPeriod p, {int limit = 10}) => api.topGenres(period: p, limit: limit);

  // Recap extras
  Future<api.ListeningAge?> listeningAge(int year) => api.listeningAge(year: year);
  Future<int> genresExplored(int year) => api.genresExplored(year: year);

  // Listening history (Stats > Listening history)
  /// Whether one play can be removed.
  bool get canDeletePlay => true;

  /// Plays newest first. Pass the last row's `playedAtMs` as [beforeMs] for the next page.
  Future<List<PlayEntry>> recentPlays({int limit = 30, int? beforeMs}) async => [
    for (final r in await hist.recentPlays(limit: limit, beforeMs: beforeMs))
      PlayEntry(id: r.playId, title: r.title, subtitle: r.artist, artworkUrl: r.artworkUrl, playedAtMs: r.playedAtMs.toInt(), secondsHeard: r.secondsHeard),
  ];

  /// Hides one play everywhere (history, stats, mixes). It is not erased.
  Future<void> deletePlay(String id) => hist.deletePlay(playId: id);

  /// Plays and seconds per local day, from [fromMs] (included) to [toMs] (not included).
  Future<List<DayStat>> playsByDay(int fromMs, int toMs) async => [
    for (final d in await hist.playsByDay(fromMs: fromMs, toMs: toMs)) DayStat(day: d.day, plays: d.plays, seconds: d.seconds),
  ];

  // Downloads
  Future<api.DownloadRules> downloadRules() => api.downloadRules();
  Future<void> setDownloadRules(api.DownloadRules r) =>
      api.setDownloadRules(rules: r);
  Future<api.StorageUsage> storageUsage() => api.storageUsage();

  /// The core's recommended size in MB (10 % of free space, 2000..32000); null until free space is known.
  Future<int?> recommendedDownloadLimitMb() => api.recommendedDownloadLimitMb();

  /// Where a song plays from first (saved by the core, which the matcher follows).
  Future<api.PlayOrder> playOrder() => api.playOrder();
  Future<void> setPlayOrder(api.PlayOrder o) => api.setPlayOrder(order: o);
  Future<List<api.DownloadItem>> listDownloads() => api.listDownloads();
  Future<void> removeDownload(String trackId) =>
      api.removeDownload(trackId: trackId);
  /// Keep a cached or smart song for good: the core turns an existing download into a manual one.
  Future<api.DownloadRequestOutcome> keepDownload(String trackId) => api.downloadTracks(trackIds: [trackId], allowMobile: false);

  /// Try a failed download again: the core queues a failed item afresh (attempts back to 0).
  Future<api.DownloadRequestOutcome> retryDownload(String trackId) => api.downloadTracks(trackIds: [trackId], allowMobile: false);
  Future<void> pauseDownloads() => api.pauseDownloads();
  Future<void> resumeDownloads() => api.resumeDownloads();
  Stream<api.DownloadEvent> downloadEvents() => api.downloadEvents();
  Future<void> cancelDownload(String trackId) => api.cancelDownload(trackId: trackId);
  Future<api.SmartPassReport> runSmartDownloads() => api.runSmartDownloads();
  Future<List<api.LocalFolder>> localFolders() => api.localFolders();
  Future<void> removeLocalFolder(String path) =>
      api.removeLocalFolder(path: path);
  Future<api.LocalFolder> addLocalFolder(String path) =>
      api.addLocalFolder(path: path);
  Future<api.ScanReport> scanLocalFolders() => api.scanLocalFolders();

  // Sources
  Future<List<api.InstalledPlugin>> installedPlugins() =>
      api.installedPlugins();
  Future<List<api.SourceHealth>> sourceHealth() => api.sourceHealth();
  Future<List<String>> sourceOrder() => api.sourceOrder();
  Future<List<String>> pendingSources() => api.pendingSources();
  Future<List<api.SourceNeedsKey>> sourcesNeedingKey() => api.sourcesNeedingKey();
  Future<void> setSourceOrder(List<String> ids) =>
      api.setSourceOrder(pluginIds: ids);
  Future<void> setPluginEnabled(String id, bool on) =>
      api.setPluginEnabled(pluginId: id, enabled: on);
  Future<List<api.RepoInfo>> listRepos() => api.listRepos();
  Future<api.RepoInfo> addRepo(String url) => api.addRepo(url: url);
  Future<void> removeRepo(String url) => api.removeRepo(url: url);
  Future<List<api.AvailablePlugin>> refreshRepos() => api.refreshRepos();
  Future<List<api.AvailablePlugin>> availablePlugins() =>
      api.availablePlugins();
  Future<api.InstalledPlugin> installPlugin(String repoUrl, String id) =>
      api.installPlugin(repoUrl: repoUrl, pluginId: id);
  Future<api.InstalledPlugin> updatePlugin(String id) =>
      api.updatePlugin(pluginId: id);
  /// Those that were updated; one that fails is left out.
  Future<List<api.InstalledPlugin>> updateAllPlugins() => api.updateAllPlugins();
  Future<void> uninstallPlugin(String id) => api.uninstallPlugin(pluginId: id);
  Future<List<api.PluginSettingValue>> pluginSettings(String id) =>
      api.pluginSettings(pluginId: id);
  Future<void> setPluginSetting(String id, String key, api.SettingValue v) =>
      api.setPluginSetting(pluginId: id, key: key, value: v);
  Future<List<api.PluginLogLine>> pluginLogs(String id, {int limit = 50}) =>
      api.pluginLogs(pluginId: id, limit: limit);
  Future<api.ProviderPriority> providerPriority() => api.providerPriority();
  Future<void> setProviderPriority(api.ProviderPriority p) =>
      api.setProviderPriority(priority: p);

  Future<api.Track?> getTrack(String id) => api.getTrack(trackId: id);

  String coreVersion() => api.coreVersion();

  // Device settings
  Future<String?> getDeviceSetting(String key) =>
      api.getDeviceSetting(key: key);
  Future<void> setDeviceSetting(String key, String valueJson) =>
      api.setDeviceSetting(key: key, valueJson: valueJson);

  // Account (synced) settings
  Future<String?> getSetting(String key) => api.getSetting(key: key);
  Future<void> setSetting(String key, String valueJson) =>
      api.setSetting(key: key, valueJson: valueJson);

  // Downloads list and Alarm pages (builder B)
  /// Songs matching [text] (the alarm "Change" picker).
  Future<List<api.Track>> searchTracks(String text) async =>
      (await api.search(text: text, kinds: [api.SearchKind.track], limit: 20)).tracks;

  /// Free space on the phone, in bytes (asked from Android through the existing device channel);
  /// null when it cannot be read.
  Future<int?> freeBytes() async {
    try {
      return await const SereneDevice().freeBytes();
    } catch (_) {
      return null;
    }
  }

  // Sign-in options. The core starts sync by itself after any sign-in.
  /// Sends a password reset email.
  Future<void> sendPasswordReset(String email) =>
      api.sendPasswordReset(email: email);

  /// Sends a sign-in link and a 6-digit code to [email].
  Future<void> sendSignInLink(String email) => api.sendSignInLink(email: email);

  /// Signs in with the 6-digit code from the email.
  Future<api.AuthSession> verifySignInCode(String email, String code) =>
      api.verifySignInCode(email: email, code: code);

  /// Signs in from a `serene://auth` link (the app shell hands the link over).
  Future<api.AuthSession> completeSignInLink(String url) =>
      api.completeSignInLink(url: url);

  // Profile: name and picture. The core saves them here and sends them to the account when signed in.
  Future<api.UserProfile> getProfile() => api.getProfile();
  Future<void> setDisplayName({String? name}) => api.setDisplayName(name: name);

  /// The core copies the file into its own folder.
  Future<void> setAvatar({String? imagePath}) => api.setAvatar(imagePath: imagePath);
  Future<void> clearAvatar() => api.clearAvatar();
}

final youBackendProvider = Provider<YouBackend>((ref) => const YouBackend());


/// One play in the Listening history list.
class PlayEntry {
  const PlayEntry({required this.id, required this.title, this.subtitle, this.artworkUrl, required this.playedAtMs, this.secondsHeard = 0});
  final String id;
  final String title;
  final String? subtitle;
  final String? artworkUrl;
  final int playedAtMs;
  final int secondsHeard;
}

/// Plays in one local day ('YYYY-MM-DD').
class DayStat {
  const DayStat({required this.day, required this.plays, required this.seconds});
  final String day;
  final int plays;
  final int seconds;
}

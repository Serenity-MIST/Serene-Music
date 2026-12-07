/// Everything the Settings and Profile screens ask of the core, in one class,
/// so tests can swap it for a fake (the bridge isn't loaded in tests).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/bridge/bridge.dart' as api;


class YouBackend {
  const YouBackend();

  // Profile and sync
  Future<api.DeviceInfo> deviceInfo() => api.deviceInfo();
  Future<List<api.Device>> devices() => api.devices();
  Future<api.SyncStatus> syncStatus() => api.syncStatus();
  Future<api.AuthSession?> authSession() => api.authSession();
  Future<api.SyncReport> syncNow() => api.syncNow();
  Future<api.AuthSession> signIn(String email, String password) =>
      api.signIn(email: email, password: password);
  Future<api.AuthSession> signUp(String email, String password) =>
      api.signUp(email: email, password: password);
  Future<void> signOut() => api.signOut();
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
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) =>
      api.statsSummary(period: p);
  Future<api.YearRecap> yearRecap(int year) => api.yearRecap(year: year);

  // Downloads
  Future<api.DownloadRules> downloadRules() => api.downloadRules();
  Future<void> setDownloadRules(api.DownloadRules r) =>
      api.setDownloadRules(rules: r);
  Future<api.StorageUsage> storageUsage() => api.storageUsage();
  Future<List<api.DownloadItem>> listDownloads() => api.listDownloads();
  Future<void> removeDownload(String trackId) =>
      api.removeDownload(trackId: trackId);
  Future<void> pauseDownloads() => api.pauseDownloads();
  Future<void> resumeDownloads() => api.resumeDownloads();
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

  // Downloads list and Alarm pages (builder B)
  /// Songs matching [text] (the alarm "Change" picker).
  Future<List<api.Track>> searchTracks(String text) async =>
      (await api.search(text: text, kinds: [api.SearchKind.track], limit: 20)).tracks;

  /// Free space on the phone, in bytes; null while the core cannot tell.
  Future<int?> freeBytes() async => null;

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
}

final youBackendProvider = Provider<YouBackend>((ref) => const YouBackend());

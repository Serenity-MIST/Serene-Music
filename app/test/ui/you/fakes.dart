import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart';

api.DurationText dur(String text, [int ms = 1000]) => api.DurationText(ms: ms, text: text, exactMinutes: ms ~/ 60000);

class FakeBackend extends YouBackend {
  FakeBackend();

  final calls = <String>[];
  List<api.HiddenItem> hidden = [
    const api.HiddenItem(entityType: api.EntityType.track, entityId: 't1', display: 'Paper Harbour', hiddenAt: 1),
    const api.HiddenItem(entityType: api.EntityType.artist, entityId: 'a1', display: 'Blocked Band', hiddenAt: 2),
  ];
  api.DownloadRules rules = const api.DownloadRules(
    enabled: true,
    network: api.NetworkPolicy.wifiOnly,
    includeRecentPlaylists: true,
    includeRecentAlbums: true,
    includeLiked: true,
    includeDailyMixes: false,
    recentDays: 14,
    storageLimitMb: 8000,
    onlyWhileCharging: false,
    quality: api.StreamQuality.high,
  );
  List<api.DownloadItem> downloads = [
    const api.DownloadItem(trackId: 'dl1', origin: api.DownloadOrigin.smart, status: api.DownloadStatus.done, bytesDone: 10, attempts: 0, requestedAt: 1),
  ];
  List<api.InstalledPlugin> plugins = [
    const api.InstalledPlugin(id: 'harbor', name: 'Harbor', version: '2.3.1', kinds: [api.PluginKind.source], provides: [], settings: [], enabled: true, installedAt: 1, updatedAt: 1),
  ];
  final settings = <String, String>{};
  bool setUp = false;
  api.StatsPeriodKind? lastStatsKind;

  @override
  Future<api.DeviceInfo> deviceInfo() async => const api.DeviceInfo(deviceId: 'd1', deviceName: 'Test phone', platform: api.DevicePlatform.android, coreVersion: '0');
  @override
  Future<List<api.Device>> devices() async => [];
  @override
  Future<api.SyncStatus> syncStatus() async => const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0);
  @override
  Future<api.AuthSession?> authSession() async => null;
  @override
  @override
  Future<List<api.SnapshotInfo>> snapshots() async => [const api.SnapshotInfo(id: 's1', createdAt: 1765000000000, sizeBytes: 2048, kind: 'weekly')];
  @override
  Future<api.AuthSession> signIn(String email, String password) async {
    calls.add('signIn:$email');
    return const api.AuthSession(userId: 'u', isAnonymous: false, expiresAt: 0);
  }

  @override
  Future<api.SyncReport> syncNow() async {
    calls.add('syncNow');
    return const api.SyncReport(uploaded: 1, downloaded: 2, skippedOlder: 0, tables: [], finishedAt: 0);
  }

  @override
  Future<bool> secretsSetUp() async => setUp;
  @override
  Future<bool> secretsUnlocked() async => false;
  @override
  Future<void> setUpSecrets(String p) async {
    calls.add('setUpSecrets');
    setUp = true;
  }

  @override
  Future<List<api.HiddenItem>> hiddenItems() async => hidden;
  @override
  Future<void> unhide(api.EntityType t, String id) async {
    calls.add('unhide:$id');
    hidden = hidden.where((h) => h.entityId != id).toList();
  }

  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async {
    lastStatsKind = p.kind;
    return api.StatsSummary(
      period: p,
      totals: api.ListeningTotals(
        total: dur(p.kind == api.StatsPeriodKind.thisWeek ? '14 h 32 min' : '3 h 20 min'),
        plays: 42,
        perDevice: [api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: dur('9 h', 9000)), api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: dur('5 h', 5000))],
      ),
      topTracks: const [],
      topArtists: const [],
      topAlbums: const [],
      topGenres: [api.TopGenre(rank: 1, name: 'Ambient folk', plays: 9, time: dur('1 h'))],
      streaks: const api.Streaks(currentDays: 12, longestDays: 30),
      heatmap: api.Heatmap(minutes: Uint32List.fromList(List.generate(168, (i) => i % 5)), maxMinutes: 4),
    );
  }

  @override
  Future<api.YearRecap> yearRecap(int year) async => api.YearRecap(
    year: year,
    totals: api.ListeningTotals(total: dur('18 d 6 h'), plays: 100, perDevice: const []),
    topTracks: const [],
    topArtists: const [],
    topAlbums: const [],
    topGenres: [api.TopGenre(rank: 1, name: 'Ambient folk', plays: 38, time: dur('1 h'))],
    newArtistsDiscovered: 7,
    longestStreakDays: 64,
    topMonth: 3,
    minutesPerMonth: Uint32List.fromList(List.filled(12, 100)),
  );

  @override
  Future<api.DownloadRules> downloadRules() async => rules;
  @override
  Future<void> setDownloadRules(api.DownloadRules r) async {
    calls.add('setRules');
    rules = r;
  }

  @override
  Future<api.StorageUsage> storageUsage() async => const api.StorageUsage(manualBytes: 1000000000, smartBytes: 500000000, limitBytes: 8000000000, files: 212, mobileBytesThisMonth: 600000000);
  @override
  Future<List<api.DownloadItem>> listDownloads() async => downloads;
  @override
  Future<void> removeDownload(String id) async {
    calls.add('removeDownload:$id');
    downloads = downloads.where((d) => d.trackId != id).toList();
  }

  @override
  Future<api.Track?> getTrack(String id) async => null;

  List<api.LocalFolder> folders = [];
  @override
  Future<List<api.LocalFolder>> localFolders() async => folders;
  @override
  Future<api.LocalFolder> addLocalFolder(String path) async {
    calls.add('addFolder:$path');
    final f = api.LocalFolder(path: path, addedAt: 1, fileCount: 0);
    folders = [...folders, f];
    return f;
  }

  @override
  Future<void> removeLocalFolder(String path) async {
    calls.add('removeFolder:$path');
    folders = folders.where((f) => f.path != path).toList();
  }

  @override
  Future<api.ScanReport> scanLocalFolders() async {
    calls.add('scan');
    return const api.ScanReport(folders: 1, filesSeen: 0, added: 0, updated: 0, removed: 0, errors: []);
  }

  @override
  Future<List<api.InstalledPlugin>> installedPlugins() async => plugins;
  @override
  Future<List<api.SourceHealth>> sourceHealth() async => [const api.SourceHealth(pluginId: 'harbor', status: api.HealthStatus.working, calls: 5, failures: 0, timeouts: 0, successRate: 1, avgMs: 120)];
  @override
  Future<void> setPluginEnabled(String id, bool on) async {
    calls.add('enable:$id:$on');
    plugins = [for (final p in plugins) if (p.id == id) _copyEnabled(p, on) else p];
  }

  @override
  Future<List<api.RepoInfo>> listRepos() async => [];
  @override
  Future<List<api.AvailablePlugin>> availablePlugins() async => [];
  @override
  Future<List<api.PluginSettingValue>> pluginSettings(String id) async => [];
  @override
  Future<List<api.PluginLogLine>> pluginLogs(String id, {int limit = 50}) async => [api.PluginLogLine(pluginId: id, at: 1, level: 'info', message: 'search ok')];
  @override
  Future<api.ProviderPriority> providerPriority() async => const api.ProviderPriority(defaultOrder: [], perField: []);
  @override
  Future<String?> getDeviceSetting(String key) async => settings[key];
  @override
  Future<void> setDeviceSetting(String key, String v) async {
    settings[key] = v;
    calls.add('device:$key=$v');
  }
  @override
  String coreVersion() => '0.9.9-core';
}

api.InstalledPlugin _copyEnabled(api.InstalledPlugin p, bool on) => api.InstalledPlugin(
  id: p.id, name: p.name, version: p.version, kinds: p.kinds, provides: p.provides, settings: p.settings, enabled: on, installedAt: p.installedAt, updatedAt: p.updatedAt,
);

class FakeAudio extends AudioSettingsNotifier {
  FakeAudio();
  final saved = <api.AudioSettings>[];
  @override
  Future<api.AudioSettings> build() async => const api.AudioSettings(
    wifiQuality: api.StreamQuality.lossless,
    mobileQuality: api.StreamQuality.high,
    downloadQuality: api.StreamQuality.lossless,
    dataSaver: false,
    normalisation: true,
    mono: false,
    balance: 0,
  );
  @override
  Future<void> save(api.AudioSettings s) async {
    saved.add(s);
    state = AsyncData(s);
  }
}

class FakePrivate extends PrivateSessionNotifier {
  @override
  Future<bool> build() async => false;
  @override
  Future<void> set(bool on) async => state = AsyncData(on);
}

Widget host(Widget child, FakeBackend backend, {FakeAudio? audio}) => ProviderScope(
  overrides: [
    youBackendProvider.overrideWithValue(backend),
    ...testStateOverrides,
    audioSettingsProvider.overrideWith(() => audio ?? FakeAudio()),
    privateSessionProvider.overrideWith(FakePrivate.new),
  ],
  child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: child)),
);

/// State overrides every You test needs: the bridge isn't loaded, so the live
/// play counter is fixed, and sync counts as built in (tests of the "no sync"
/// build set [builtInSyncProvider] to false).
final testStateOverrides = <Override>[
  playsChangedProvider.overrideWithValue(0),
  builtInSyncProvider.overrideWithValue(true),
];

/// A backend with a working sign-in state for the account tests.
class AccountFakeBackend extends FakeBackend {
  AccountFakeBackend({this.session, this.failWith});
  api.AuthSession? session;

  /// When set, the email sign-in options throw this (a raw core error string, say).
  Object? failWith;

  @override
  Future<api.AuthSession?> authSession() async => session;
  @override
  Future<api.AuthSession> signIn(String email, String password) async {
    await super.signIn(email, password);
    return session = api.AuthSession(userId: 'u', email: email, isAnonymous: false, expiresAt: 0);
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    session = null;
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    if (failWith != null) throw failWith!;
    calls.add('reset:$email');
  }

  @override
  Future<void> sendSignInLink(String email) async {
    if (failWith != null) throw failWith!;
    calls.add('link:$email');
  }

  @override
  Future<api.AuthSession> verifySignInCode(String email, String code) async {
    calls.add('code:$email:$code');
    return session = api.AuthSession(userId: 'u', email: email, isAnonymous: false, expiresAt: 0);
  }
}

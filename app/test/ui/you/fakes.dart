import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart' show Finder, WidgetTester, find;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/account_sheet.dart' show AccountPanel;
import 'package:serene_music/ui/mobile/you/recap_audio.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart';

api.DurationText dur(String text, [int ms = 1000]) => api.DurationText(ms: ms, text: text, exactMinutes: ms ~/ 60000);

class FakeBackend extends YouBackend {
  FakeBackend();

  final calls = <String>[];

  /// Top artists for Stats and Recap (empty by default).
  List<api.TopArtist> artists = const [];
  api.ListeningAge? age;
  int genres = 0;
  List<PlayEntry> plays = [];
  bool deletable = true;
  api.StatsPeriod? lastPeriod;

  /// Songs and genres for "Your year in music" (the long lists the story asks for).
  List<api.TopTrack> yearTracks = const [];
  List<api.TopGenre>? yearGenres;
  @override
  Future<List<api.TopTrack>> topTracks(api.StatsPeriod p, {int limit = 10}) async {
    calls.add('topTracks:$limit');
    lastPeriod = p;
    return yearTracks;
  }

  @override
  Future<List<api.TopGenre>> topGenres(api.StatsPeriod p, {int limit = 10}) async {
    calls.add('topGenres:$limit');
    return yearGenres ?? [api.TopGenre(rank: 1, name: 'Ambient folk', plays: 9, time: dur('1 h'))];
  }

  @override
  Future<api.ListeningAge?> listeningAge(int year) async => age;
  @override
  Future<int> genresExplored(int year) async => genres;
  @override
  bool get canDeletePlay => deletable;
  @override
  Future<List<PlayEntry>> recentPlays({int limit = 30, int? beforeMs}) async {
    calls.add('recentPlays:${beforeMs ?? 'first'}');
    return plays.where((p) => beforeMs == null || p.playedAtMs < beforeMs).take(limit).toList();
  }

  /// Days the fake reports; null makes one for every day asked about (Mon 1 x 10 min ... Sun 7 x 10 min).
  List<DayStat>? dayStats;
  (int, int)? lastDayRange;
  @override
  Future<List<DayStat>> playsByDay(int fromMs, int toMs) async {
    lastDayRange = (fromMs, toMs);
    final given = dayStats;
    if (given != null) return given;
    final out = <DayStat>[];
    for (var t = DateTime.fromMillisecondsSinceEpoch(fromMs); t.millisecondsSinceEpoch < toMs; t = DateTime(t.year, t.month, t.day + 1)) {
      final d = '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
      out.add(DayStat(day: d, plays: t.weekday, seconds: t.weekday * 600));
    }
    return out;
  }
  @override
  Future<void> deletePlay(String id) async {
    calls.add('deletePlay:$id');
    plays = plays.where((p) => p.id != id).toList();
  }

  String? profileName;
  String? profileAvatar;

  /// When set, setAvatar throws this (the core refuses a picture that is not PNG, JPEG or WebP).
  String? avatarError;
  @override
  Future<api.UserProfile> getProfile() async => api.UserProfile(displayName: profileName, avatarPath: profileAvatar, email: (await authSession())?.email);
  @override
  Future<void> setDisplayName({String? name}) async {
    final t = name?.trim();
    profileName = (t == null || t.isEmpty) ? null : t;
    calls.add('name:${profileName ?? ''}');
  }
  @override
  Future<void> setAvatar({String? imagePath}) async {
    if (avatarError != null) throw avatarError!;
    profileAvatar = imagePath;
    calls.add('avatar:${imagePath ?? ''}');
  }
  @override
  Future<void> clearAvatar() async {
    profileAvatar = null;
    calls.add('avatar:');
  }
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
  Future<api.SyncStatus> syncStatus() async => const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false);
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

  int? firstPlay;
  @override
  Future<int?> firstPlayAt() async => firstPlay;

  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async {
    lastStatsKind = p.kind;
    lastPeriod = p;
    return api.StatsSummary(
      period: p,
      totals: api.ListeningTotals(
        total: dur(p.kind == api.StatsPeriodKind.thisWeek ? '14 h 32 min' : '3 h 20 min'),
        plays: 42,
        perDevice: [api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: dur('9 h', 9000)), api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: dur('5 h', 5000))],
      ),
      topTracks: const [],
      topArtists: artists,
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
    topArtists: artists,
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
  Future<api.StorageUsage> storageUsage() async => const api.StorageUsage(manualBytes: 1000000000, smartBytes: 500000000, cacheBytes: 300000000, limitBytes: 8000000000, files: 212, mobileBytesThisMonth: 600000000);
  /// What the core recommends; null hides the recommendation.
  int? recommendedMb = 8000;
  @override
  Future<int?> recommendedDownloadLimitMb() async => recommendedMb;

  /// Free bytes on the phone; null means not known.
  int? free = 64000000000;
  @override
  Future<int?> freeBytes() async => free;

  api.PlayOrder order = api.PlayOrder.phoneFirst;
  @override
  Future<api.PlayOrder> playOrder() async => order;
  @override
  Future<void> setPlayOrder(api.PlayOrder o) async {
    calls.add('setPlayOrder:${o.name}');
    order = o;
  }

  @override
  Future<List<api.DownloadItem>> listDownloads() async => downloads;
  api.DownloadItem _with(api.DownloadItem d, {required api.DownloadOrigin origin, String? reason, required api.DownloadStatus status}) => api.DownloadItem(
    trackId: d.trackId, origin: origin, smartReason: reason, status: status, bytesTotal: d.bytesTotal, bytesDone: d.bytesDone, attempts: 0, requestedAt: d.requestedAt, completedAt: d.completedAt);
  /// When true, Keep and Retry answer "Wi-Fi only on mobile data" and change nothing, like the core.
  bool needsMobile = false;
  @override
  Future<api.DownloadRequestOutcome> keepDownload(String id) async {
    calls.add('keepDownload:$id');
    if (needsMobile) return const api.DownloadRequestOutcome(queued: 0, alreadyDownloaded: 0, needsMobileConfirmation: true);
    downloads = [for (final d in downloads) d.trackId == id ? _with(d, origin: api.DownloadOrigin.manual, status: d.status) : d];
    return const api.DownloadRequestOutcome(queued: 0, alreadyDownloaded: 1, needsMobileConfirmation: false);
  }

  @override
  Future<api.DownloadRequestOutcome> retryDownload(String id) async {
    calls.add('retryDownload:$id');
    if (needsMobile) return const api.DownloadRequestOutcome(queued: 0, alreadyDownloaded: 0, needsMobileConfirmation: true);
    downloads = [for (final d in downloads) d.trackId == id ? _with(d, origin: d.origin, reason: d.smartReason, status: api.DownloadStatus.queued) : d];
    return const api.DownloadRequestOutcome(queued: 1, alreadyDownloaded: 0, needsMobileConfirmation: false);
  }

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

  /// Sources the fake core says need a key.
  List<api.SourceNeedsKey> needsKeyList = const [];
  @override
  Future<List<api.SourceNeedsKey>> sourcesNeedingKey() async => needsKeyList;

  /// Ids the fake reports as still being installed after sign-in; [pendingReads] counts the asks.
  List<String> pending = const [];
  int pendingReads = 0;
  @override
  Future<List<String>> pendingSources() async {
    pendingReads++;
    return pending;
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
  /// The synced (account) store, separate from [settings] (the device store).
  final accountSettings = <String, String>{};
  @override
  Future<String?> getSetting(String key) async => accountSettings[key];
  @override
  Future<void> setSetting(String key, String v) async {
    jsonDecode(v);
    accountSettings[key] = v;
    calls.add('account:$key=$v');
  }
  @override
  Future<String?> getDeviceSetting(String key) async => settings[key];
  @override
  Future<void> setDeviceSetting(String key, String v) async {
    jsonDecode(v); // like core (serde_json::from_str): invalid JSON text is rejected
    settings[key] = v;
    calls.add('device:$key=$v');
  }
  /// When set, history imports wait for it.
  Completer<void>? importGate;
  /// Paths whose history import throws.
  final failImportFor = <String>{};
  /// What [historyImportProgress] reports.
  api.HistoryImportProgress progress = const api.HistoryImportProgress(
    running: false, songsWaiting: 0, files: []);
  @override
  Future<api.HistoryImportStart> startHistoryImport(List<String> paths) async {
    calls.add('startHistory:${paths.join(',')}');
    await importGate?.future;
    final failed = paths.where(failImportFor.contains).length;
    if (failed == paths.length) throw Exception('that is not a history file');
    final read = paths.length - failed;
    return api.HistoryImportStart(
      filesRead: read, filesFailed: failed, playsSaved: 42 * read, alreadyThere: 0,
      tooShort: 3, duplicates: 1, notMusic: 0, songsToLink: 5);
  }
  @override
  Future<api.HistoryImportProgress> historyImportProgress() async => progress;
  @override
  Future<api.ImportHistoryResult> importListeningHistory(String path) async {
    calls.add('importHistory:$path');
    await importGate?.future;
    if (failImportFor.contains(path)) throw Exception('that is not a history file');
    return const api.ImportHistoryResult(added: 42, skipped: 3, unmatched: 1);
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

/// Opens the sign-in panel (session null) or the account sheet, the way Sync and restore does
/// (Profile no longer has a sync pill to tap). [anchor] is any widget under the app.
Future<void> openAccountPanel(WidgetTester t, {api.AuthSession? session, Finder? anchor}) async {
  final ctx = t.element((anchor ?? find.byType(Scaffold)).first);
  final container = ProviderScope.containerOf(ctx);
  // What Sync and restore does when the sheet closes.
  showSereneSheet<void>(ctx, builder: (_) => AccountPanel(session: session)).then((_) {
    container.invalidate(authSessionProvider);
    container.invalidate(syncStatusProvider);
  });
  await t.pumpAndSettle(const Duration(milliseconds: 100));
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
final testStateOverrides = <Override>[...stateOverridesNoRecapAudio, recapAudioProvider.overrideWithValue(const SilentRecapAudio())];

/// The same without the story's sound, for tests that bring their own [RecapAudio].
final stateOverridesNoRecapAudio = <Override>[
  playsChangedProvider.overrideWithValue(0),
  profileChangedProvider.overrideWithValue(0),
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

  /// What createAccount ends with: signedIn by default.
  CreateKind createKind = CreateKind.signedIn;
  String createMessage = '';
  bool canResend = true;

  @override
  Future<CreateOutcome> createAccount(String email, String password) async {
    calls.add('create:$email');
    switch (createKind) {
      case CreateKind.signedIn:
        session = api.AuthSession(userId: 'u', email: email, isAnonymous: false, expiresAt: 0);
        return CreateOutcome(CreateKind.signedIn, session: session, email: email);
      case CreateKind.confirmEmailSent:
        return CreateOutcome(CreateKind.confirmEmailSent, email: email);
      case CreateKind.failed:
        return CreateOutcome(CreateKind.failed, email: email, message: createMessage);
    }
  }

  @override
  bool get canResendConfirmation => canResend;
  @override
  Future<void> resendConfirmation(String email) async => calls.add('resend:$email');

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    session = null;
  }

  @override
  Future<void> signOutEverywhere() async {
    calls.add('signOutEverywhere');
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

/// The provider overrides [host] uses, for tests that wrap the page themselves (render360).
List<Override> hostOverrides(FakeBackend backend, {FakeAudio? audio}) => [
  youBackendProvider.overrideWithValue(backend),
  ...testStateOverrides,
  audioSettingsProvider.overrideWith(() => audio ?? FakeAudio()),
  privateSessionProvider.overrideWith(FakePrivate.new),
];

/// "YYYY-MM-DD", the way the core writes a streak's end day.
String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// A summary for "Your year in music" whose numbers agree with each other: the device times
/// are meant to add up to [total], and the best streak ended 30 days ago (inside the period).
api.StatsSummary yearSummaryFixture(
  api.StatsPeriod p, {
  required api.DurationText total,
  required int plays,
  required List<api.DeviceTotal> perDevice,
  List<api.TopArtist> artists = const [],
  api.Streaks? streaks,
}) {
  final now = DateTime.now();
  return api.StatsSummary(
    period: p,
    totals: api.ListeningTotals(total: total, plays: plays, perDevice: perDevice),
    topTracks: const [],
    topArtists: artists,
    topAlbums: const [],
    topGenres: const [],
    streaks: streaks ?? api.Streaks(currentDays: 3, longestDays: 30, longestStart: ymd(now.subtract(const Duration(days: 60))), longestEnd: ymd(now.subtract(const Duration(days: 30)))),
    heatmap: api.Heatmap(minutes: Uint32List.fromList(List.filled(168, 0)), maxMinutes: 0),
  );
}

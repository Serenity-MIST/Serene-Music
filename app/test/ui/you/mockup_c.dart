// Fake data and overrides that match the mockups for builder C's screens
// (Music sources, Your data, Sources and plugins, Provider priority, Sync and
// restore, Restore on a new device).
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart' show appVersionProvider;
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

api.InstalledPlugin _plugin(String id, String name, String version, {api.PluginKind kind = api.PluginKind.source, String? description}) =>
    api.InstalledPlugin(id: id, name: name, version: version, description: description, kinds: [kind], provides: const [], settings: const [], repoUrl: 'https://example.test/repo', enabled: true, installedAt: 1, updatedAt: 1);

api.SourceHealth _health(String id, api.HealthStatus s) =>
    api.SourceHealth(pluginId: id, status: s, calls: 10, failures: s == api.HealthStatus.down ? 10 : 0, timeouts: 0, successRate: s == api.HealthStatus.down ? 0 : 1, avgMs: 120);

/// 7 Dec 2026, 21:13: the "Last change" time on the mockups.
final lastChangeMs = DateTime(2026, 12, 7, 21, 13).millisecondsSinceEpoch;

class MockupBackendC extends FakeBackend {
  /// [updateReady] false hides the pending Fernmark update (Music sources lists pending updates under "From your repos"; the mockup shows none).
  MockupBackendC({this.updateReady = true}) {
    plugins = [
      _plugin('harbor', 'Harbor', '2.3.1'),
      _plugin('tidewell', 'Tidewell', '1.8.0'),
      _plugin('fernmark', 'Fernmark', '1.4.0'),
      _plugin('oakline', 'Oakline', '0.9.0'),
      _plugin('local', 'Local files', '1.0.0', description: "this phone's music"),
      _plugin('lastfm', 'Last.fm', '1.0.0', kind: api.PluginKind.metadata),
      _plugin('listenbrainz', 'ListenBrainz', '1.0.0', kind: api.PluginKind.metadata),
    ];
    hidden = [
      for (var i = 0; i < 6; i++) api.HiddenItem(entityType: api.EntityType.track, entityId: 't$i', display: 'Song $i', hiddenAt: i),
    ];
  }

  final bool updateReady;

  @override
  Future<List<api.SourceHealth>> sourceHealth() async => [
    _health('harbor', api.HealthStatus.working),
    _health('tidewell', api.HealthStatus.working),
    _health('fernmark', api.HealthStatus.slow),
    _health('oakline', api.HealthStatus.down),
    _health('local', api.HealthStatus.working),
  ];

  @override
  Future<List<api.AvailablePlugin>> availablePlugins() async => !updateReady ? const [] : const [
    api.AvailablePlugin(repoUrl: 'https://example.test/repo', id: 'fernmark', name: 'Fernmark', version: '1.5.0', kinds: [api.PluginKind.source], installedVersion: '1.4.0', updateAvailable: true, changes: []),
  ];

  @override
  Future<api.ProviderPriority> providerPriority() async => const api.ProviderPriority(
    defaultOrder: ['deezer', 'itunes', 'musicbrainz', 'youtube-music', 'spotify'],
    perField: [
      api.FieldPriority(field: 'artwork', order: ['deezer', 'itunes', 'musicbrainz', 'youtube-music', 'spotify']),
      api.FieldPriority(field: 'title', order: ['musicbrainz', 'deezer', 'itunes', 'youtube-music', 'spotify']),
      api.FieldPriority(field: 'lyrics', order: ['lrclib', 'musixmatch']),
    ],
  );

  @override
  Future<api.SyncStatus> syncStatus() async => api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: lastChangeMs);
  @override
  Future<List<api.Device>> devices() async => [
    api.Device(id: 'd1', name: 'Test phone', platform: api.DevicePlatform.android, firstSeenAt: 1, lastSeenAt: lastChangeMs - 600000),
    api.Device(id: 'd2', name: 'PC', platform: api.DevicePlatform.windows, firstSeenAt: 1, lastSeenAt: lastChangeMs),
  ];
  @override
  Future<api.AuthSession?> authSession() async => const api.AuthSession(userId: 'u', email: 'me@example.invalid', isAnonymous: false, expiresAt: 0);
  @override
  @override
  Future<List<api.SnapshotInfo>> snapshots() async => [
    api.SnapshotInfo(id: 's1', createdAt: DateTime(2026, 12, 6, 3).millisecondsSinceEpoch, sizeBytes: 2048, kind: 'weekly'),
    api.SnapshotInfo(id: 's2', createdAt: DateTime(2026, 11, 29, 3).millisecondsSinceEpoch, sizeBytes: 2048, kind: 'weekly'),
    api.SnapshotInfo(id: 's3', createdAt: DateTime(2026, 11, 22, 3).millisecondsSinceEpoch, sizeBytes: 2048, kind: 'weekly'),
  ];
}

List<Override> mockupOverridesC([MockupBackendC? backend]) => [
  youBackendProvider.overrideWithValue(backend ?? MockupBackendC()),
  ...testStateOverrides,
  audioSettingsProvider.overrideWith(FakeAudio.new),
  privateSessionProvider.overrideWith(FakePrivate.new),
  appVersionProvider.overrideWithValue('1.0.0'),
];

api.InstalledPlugin _builtIn(String id, String name, List<api.PluginKind> kinds, List<api.PluginFunction> provides, {List<api.PluginSettingSpec> settings = const []}) =>
    api.InstalledPlugin(id: id, name: name, version: '0.1.0', author: 'Serene', kinds: kinds, provides: provides, settings: settings, enabled: true, installedAt: 1, updatedAt: 1);

/// Real-like data (no mockup): 2 sources, the 6 bundled plugins, no keys added.
class RealLikeBackendC extends MockupBackendC {
  RealLikeBackendC() : super(updateReady: false) {
    plugins = [
      _plugin('archive-org', 'Internet Archive (example)', '1.0.0'),
      _plugin('serene.dlp', 'Serene DLP', '0.1.0'),
      _builtIn('serene.deezer', 'Deezer', [api.PluginKind.metadata], [api.PluginFunction.search, api.PluginFunction.getTrack, api.PluginFunction.related]),
      _builtIn('serene.itunes', 'iTunes', [api.PluginKind.metadata], [api.PluginFunction.search, api.PluginFunction.getTrack]),
      _builtIn('serene.musicbrainz', 'MusicBrainz', [api.PluginKind.metadata], [api.PluginFunction.search, api.PluginFunction.getTrack, api.PluginFunction.getArtist]),
      _builtIn('serene.lrclib', 'LRCLIB', [api.PluginKind.metadata], [api.PluginFunction.getLyrics]),
      _builtIn('serene.spotify-import', 'Spotify import', [api.PluginKind.importer], [api.PluginFunction.importPlaylist]),
      _builtIn('serene.youtube-import', 'YouTube import', [api.PluginKind.importer], [api.PluginFunction.importPlaylist]),
    ];
  }

  @override
  Future<List<api.SourceHealth>> sourceHealth() async => [_health('archive-org', api.HealthStatus.working), _health('serene.dlp', api.HealthStatus.working)];

  @override
  Future<api.ProviderPriority> providerPriority() async => const api.ProviderPriority(
    defaultOrder: ['serene.musicbrainz', 'serene.deezer', 'serene.itunes', 'serene.lrclib', 'serene.lastfm', 'serene.listenbrainz', 'serene.spotify'],
    perField: [],
  );
}

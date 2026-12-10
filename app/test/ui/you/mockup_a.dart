// Fake data that matches the Profile, Settings, Stats and Recap mockups exactly
// (design/handoff/serene-design/mobile/01-library-profile.html and 03-pages-stats.html).
import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

api.Track _track(String id, String title, String artist, String cover) => api.Track(
  artworkUrl: 'cover://$cover',
  id: id,
  title: title,
  artists: [api.ArtistCredit(artistId: 'a-$id', name: artist, featured: false)],
  artistDisplay: artist,
  genres: const [],
  credits: const [],
  isLocal: false,
);

api.DurationText _t(String text, int ms) => api.DurationText(ms: ms, text: text, exactMinutes: ms ~/ 60000);

/// The mockup's heatmap (03-pages-stats.html script): minutes = value x 100, max 100.
api.Heatmap mockupHeatmap() {
  final m = Uint32List(168);
  for (var d = 0; d < 7; d++) {
    final weekend = d >= 5;
    for (var h = 0; h < 24; h++) {
      var v = 0.0;
      if (!weekend && (h == 7 || h == 8)) v = 0.7 + ((d * 3 + h) % 3) * 0.1;
      if (!weekend && h >= 9 && h <= 16) v = ((d + h) % 4) * 0.12;
      if (weekend && h >= 10 && h <= 16) v = 0.4 + ((d + h) % 3) * 0.15;
      if (h >= 19 && h <= 23) v = 0.55 + ((d * 5 + h) % 4) * 0.13;
      if (h == 21) v = 1;
      if (h < 6 && h > 0) v = 0;
      if (h == 0) v = weekend ? 0.5 : 0.2;
      m[d * 24 + h] = (v.clamp(0.0, 1.0) * 100).round();
    }
  }
  return api.Heatmap(minutes: m, maxMinutes: 100);
}

class MockupBackend extends FakeBackend {
  MockupBackend() {
    profileName = 'Your name'; // the mockup profile shows this name
    plugins = [
      for (var i = 0; i < 5; i++)
        api.InstalledPlugin(id: 'p$i', name: 'Plugin $i', version: '1', kinds: const [api.PluginKind.source], provides: const [], settings: const [], enabled: true, installedAt: 1, updatedAt: 1),
    ];
    hidden = [
      for (var i = 0; i < 6; i++) api.HiddenItem(entityType: api.EntityType.track, entityId: 'h$i', display: 'Hidden $i', hiddenAt: i),
    ];
    rules = api.DownloadRules(
      enabled: true,
      network: api.NetworkPolicy.any,
      includeRecentPlaylists: true,
      includeRecentAlbums: true,
      includeLiked: true,
      includeDailyMixes: false,
      recentDays: 14,
      storageLimitMb: 8000,
      onlyWhileCharging: false,
      quality: api.StreamQuality.high,
    );
  }

  static final _march2026 = DateTime(2026, 3, 12).millisecondsSinceEpoch;

  @override
  Future<api.DeviceInfo> deviceInfo() async => const api.DeviceInfo(deviceId: 'd1', deviceName: 'Your name', platform: api.DevicePlatform.android, coreVersion: '0');
  @override
  Future<List<api.Device>> devices() async => [
    api.Device(id: 'd1', name: 'Your name', platform: api.DevicePlatform.android, firstSeenAt: _march2026, lastSeenAt: DateTime.now().millisecondsSinceEpoch),
    api.Device(id: 'd2', name: 'PC', platform: api.DevicePlatform.windows, firstSeenAt: _march2026, lastSeenAt: DateTime.now().subtract(const Duration(minutes: 2)).millisecondsSinceEpoch),
  ];
  @override
  Future<api.StorageUsage> storageUsage() async => const api.StorageUsage(manualBytes: 1200000000, smartBytes: 700000000, cacheBytes: 0, limitBytes: 8000000000, files: 212, mobileBytesThisMonth: 0);
  @override
  Future<List<api.SourceHealth>> sourceHealth() async => [
    for (var i = 0; i < 5; i++)
      api.SourceHealth(pluginId: 'p$i', status: i < 3 ? api.HealthStatus.working : i == 3 ? api.HealthStatus.slow : api.HealthStatus.down, calls: 5, failures: 0, timeouts: 0, successRate: 1, avgMs: 100),
  ];

  api.ListeningTotals _totals(String total, int plays, List<api.DeviceTotal> per) => api.ListeningTotals(total: _t(total, 1000), plays: plays, perDevice: per);

  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async {
    lastStatsKind = p.kind;
    final week = p.kind == api.StatsPeriodKind.thisWeek;
    final allTime = p.kind == api.StatsPeriodKind.allTime;
    return api.StatsSummary(
      period: p,
      totals: allTime
          ? _totals('18 d 6 h', 3000, [
              api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: _t('11 d 2 h', 11 * 86400000 + 2 * 3600000)),
              api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: _t('7 d 4 h', 7 * 86400000 + 4 * 3600000)),
            ])
          : _totals(week ? '14 h 32 min' : '3 h 20 min', 52, [
              api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: _t('9 h 10 min', 33000000)),
              api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: _t('5 h 22 min', 19320000)),
            ]),
      topTracks: [
        api.TopTrack(rank: 1, track: _track('t1', 'Drift Line', 'Mara Ellis', 'lowTide'), plays: 23, time: _t('1 h', 1)),
        api.TopTrack(rank: 2, track: _track('t2', 'Green Hour', 'Juno Vale', 'bloom'), plays: 17, time: _t('1 h', 1)),
        api.TopTrack(rank: 3, track: _track('t3', 'Paper Lanterns', 'Ossie Reed', 'lantern'), plays: 12, time: _t('1 h', 1)),
      ],
      topArtists: const [],
      topAlbums: const [],
      topGenres: [api.TopGenre(rank: 1, name: 'Ambient folk', plays: 9, time: _t('1 h', 1))],
      streaks: const api.Streaks(currentDays: 12, longestDays: 64),
      heatmap: mockupHeatmap(),
    );
  }

  @override
  Future<api.YearRecap> yearRecap(int year) async => api.YearRecap(
    year: year,
    totals: _totals('18 d 6 h', 100, [
      api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: _t('11 d 2 h', 1)),
      api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: _t('7 d 4 h', 1)),
    ]),
    topTracks: [api.TopTrack(rank: 1, track: _track('t1', 'Drift Line', 'Mara Ellis', 'lowTide'), plays: 96, time: _t('9 h', 1))],
    topArtists: [
      api.TopArtist(
        rank: 1,
        artist: const api.Artist(id: 'a1', name: 'Mara Ellis', genres: [], artworkUrl: 'cover://artist'),
        plays: 212,
        time: _t('31 h', 1),
      ),
    ],
    topAlbums: const [],
    topGenres: [api.TopGenre(rank: 1, name: 'Ambient folk', plays: 38, time: _t('1 h', 1))],
    newArtistsDiscovered: 7,
    longestStreakDays: 64,
    topMonth: 3,
    minutesPerMonth: Uint32List.fromList(List.filled(12, 100)),
  );
}

class _NotPrivate extends PrivateSessionNotifier {
  @override
  Future<bool> build() async => false;
}

/// Provider overrides that make the You pages show the mockup data.
List<Override> mockupOverrides([MockupBackend? backend]) => [
  youBackendProvider.overrideWithValue(backend ?? MockupBackend()),
  ...testStateOverrides,
  audioSettingsProvider.overrideWith(FakeAudio.new),
  privateSessionProvider.overrideWith(_NotPrivate.new),
];

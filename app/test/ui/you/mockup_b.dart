// Fake data and overrides that match the mockups for builder B's screens
// (Playback, Downloads, managed Downloads list, Alarm, Hidden).
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/alarm_settings.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart';

import 'fakes.dart';

api.Track _track(String id, String title, String artist, [String? album]) => api.Track(
  albumTitle: album,
  id: id,
  title: title,
  artists: [api.ArtistCredit(artistId: 'a-$id', name: artist, featured: false)],
  artistDisplay: artist,
  genres: const [],
  credits: const [],
  isLocal: false,
);

/// Songs used by the mockups: id -> (title, artist, cover).
const mockSongs = <String, (String, String, SereneCover)>{
  'compass-rose': ('Compass Rose', 'Ivo Sand', SereneCover.north),
  'drift-line': ('Drift Line', 'Mara Ellis', SereneCover.lowTide),
  'green-hour': ('Green Hour', 'Pell & Wren', SereneCover.bloom),
  'night-ferry': ('Night Ferry', 'Halden Rowe', SereneCover.ember),
  'paper-lanterns': ('Paper Lanterns', 'Odile Varga', SereneCover.lantern),
  'slow-weather': ('Slow Weather', 'The Larkfield Three', SereneCover.mist),
  'salt-road': ('Salt Road', 'Ivo Sand', SereneCover.dust),
  'paper-harbour': ('Paper Harbour', 'Velvet Moth', SereneCover.ember),
  'slow-engines': ('Slow Engines', 'Cinder Lake', SereneCover.mist),
  'glass-orchard': ('Glass Orchard', 'Mira Vale', SereneCover.dust),
  'late-ferry': ('Late Ferry', 'The Quiet Hours', SereneCover.north),
  'first-light': ('First Light', 'Mara Ellis', SereneCover.lowTide),
};

SereneCover mockCover(String id) => mockSongs[id]?.$3 ?? SereneCover.lowTide;

api.DownloadItem _dl(String id, {bool smart = false, int mb = 0, int? doneMb, api.DownloadStatus status = api.DownloadStatus.done}) => api.DownloadItem(
  trackId: id,
  origin: smart ? api.DownloadOrigin.smart : api.DownloadOrigin.manual,
  status: status,
  bytesTotal: mb * 100000,
  bytesDone: (doneMb ?? mb) * 100000,
  attempts: 0,
  requestedAt: 1,
);

class MockupBackend extends FakeBackend {
  MockupBackend() {
    rules = const api.DownloadRules(
      enabled: true,
      network: api.NetworkPolicy.any,
      monthlyMobileCapMb: 2000,
      includeRecentPlaylists: true,
      includeRecentAlbums: true,
      includeLiked: true,
      includeDailyMixes: false,
      recentDays: 14,
      storageLimitMb: 8000,
      onlyWhileCharging: false,
      quality: api.StreamQuality.lossless,
    );
    hidden = [
      for (final (i, id) in ['paper-harbour', 'slow-engines', 'glass-orchard', 'late-ferry'].indexed)
        api.HiddenItem(entityType: api.EntityType.track, entityId: id, display: mockSongs[id]!.$1, hiddenAt: i),
      const api.HiddenItem(entityType: api.EntityType.artist, entityId: 'velvet-moth', display: 'Velvet Moth', hiddenAt: 5),
      const api.HiddenItem(entityType: api.EntityType.artist, entityId: 'cinder-lake', display: 'Cinder Lake', hiddenAt: 6),
    ];
    downloads = [
      // Compass Rose is still coming down: 62 %.
      _dl('compass-rose', mb: 100, doneMb: 62, status: api.DownloadStatus.downloading),
      _dl('drift-line', mb: 82),
      _dl('green-hour', smart: true, mb: 69),
      _dl('night-ferry', mb: 74),
      _dl('paper-lanterns', smart: true, mb: 91),
      _dl('slow-weather', mb: 58),
      _dl('salt-road', smart: true, mb: 70),
    ];
    settings.addAll({
      'alarm_on': 'true',
      'alarm_time': '"07:00"',
      'alarm_days': '[1,2,3,4,5]',
      'alarm_song': '"first-light"',
      'alarm_fade': 'true',
      'alarm_volume': '0.7',
    });
  }

  @override
  Future<api.StorageUsage> storageUsage() async => const api.StorageUsage(
    manualBytes: 3100000000,
    smartBytes: 4200000000,
    limitBytes: 8000000000,
    files: 212,
    mobileBytesThisMonth: 600000000,
  );

  @override
  Future<int?> freeBytes() async => 9400000000;

  @override
  Future<api.Track?> getTrack(String id) async {
    final s = mockSongs[id];
    return s == null ? null : _track(id, s.$1, s.$2, id == 'first-light' ? 'Low Tide' : null);
  }
}

class MockupAudio extends FakeAudio {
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
}

List<Override> mockupOverrides([MockupBackend? backend]) => [
  youBackendProvider.overrideWithValue(backend ?? MockupBackend()),
  ...testStateOverrides,
  audioSettingsProvider.overrideWith(MockupAudio.new),
  privateSessionProvider.overrideWith(FakePrivate.new),
  songCoverProvider.overrideWithValue(mockCover),
  alarmNowProvider.overrideWithValue(() => DateTime(2026, 12, 7, 21, 14)),
];

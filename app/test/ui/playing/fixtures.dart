/// Fake data copied from the design mockups, plus the fake backend and the
/// test app wrapper shared by `playing_test.dart` and `screens_test.dart`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart' show sleepClockProvider;

Track mkTrack(String id, String title, String artist, String cover, int durationMs, {String? album}) => Track(
      id: id,
      title: title,
      artists: const [],
      artistDisplay: artist,
      albumTitle: album,
      durationMs: durationMs,
      genres: const [],
      credits: const [],
      artworkUrl: 'cover://$cover',
      isLocal: false,
    );

/// Now Playing, Calm, Car, Queue (concept video `open.html`, board 03/04).
final driftLine = mkTrack('t-drift', 'Drift Line', 'Mara Ellis', 'lowTide', 252000);

/// Lyrics view (`finale.html`).
final firstLight = mkTrack('t-light', 'First Light', 'Mara Ellis', 'lowTide', 228000, album: 'Low Tide');

final saltAir = mkTrack('t-salt', 'Salt Air', 'Mara Ellis', 'mist', 201000);
final greenHour = mkTrack('t-green', 'Green Hour', 'Juno Vale', 'bloom', 215000);
final paperLanterns = mkTrack('t-paper', 'Paper Lanterns', 'Ossie Reed', 'lantern', 236000);
final harbourLights = mkTrack('t-harbour', 'Harbour Lights', 'Mara Ellis', 'lowTide', 244000);
final windowSeat = mkTrack('t-window', 'Window Seat', 'The Quiet Hours', 'north', 190000);
final longWayRound = mkTrack('t-long', 'Long Way Round', 'Linnea Park', 'dust', 223000);


QueueState qstate({
  bool shuffle = false,
  RepeatMode repeat = RepeatMode.off,
  String context = 'Daily Mix 1',
  ContextType type = ContextType.mix,
  List<QueueItem> items = const [],
  int positionMs = 0,
}) =>
    QueueState(
      items: items,
      index: 0,
      shuffle: shuffle,
      repeat: repeat,
      context: PlayContext(contextType: type, title: context),
      positionMs: positionMs,
      updatedAt: 0,
    );

QueueEntry entry(String uid, Track t, [QueueOrigin o = QueueOrigin.context]) =>
    QueueEntry(uid: uid, origin: o, track: t);

/// Now Playing: Drift Line, 1:16 of 4:12, playing, from Daily Mix 1.
PlayerSnapshot nowPlayingSnap({String? error, bool sleepEnd = false, Duration? sleep, int positionSec = 76}) =>
    PlayerSnapshot(
      track: driftLine,
      queue: qstate(),
      position: Duration(seconds: positionSec),
      duration: const Duration(seconds: 252),
      playing: true,
      lastError: error,
      sleepEndOfTrack: sleepEnd,
      sleepRemaining: sleep,
    );

/// Lyrics view: First Light, 3:48, from the album Low Tide.
PlayerSnapshot lyricsSnap({int positionSec = 12}) => PlayerSnapshot(
      track: firstLight,
      queue: qstate(context: 'Low Tide', type: ContextType.album),
      position: Duration(seconds: positionSec),
      duration: const Duration(seconds: 228),
      playing: true,
    );

/// Queue board: Drift Line at 1:52, repeat all.
PlayerSnapshot queueSnap() => nowPlayingSnap(positionSec: 112).copyWith(
      queue: () => qstate(repeat: RepeatMode.all),
    );

/// The clock the sleep sheet reads: 23:02:19 + 23:41 left = "Music stops at 23:26".
final sleepFixtureNow = DateTime(2026, 12, 7, 23, 2, 19);

/// Sleep board: 30 min chosen, 23:41 left.
PlayerSnapshot sleepSnap() => nowPlayingSnap(sleep: const Duration(minutes: 23, seconds: 41));

/// Car board: about 30 % through (ring dashoffset 1408 of 2011).
PlayerSnapshot carSnap() => nowPlayingSnap(positionSec: 76);

/// Synced lyrics for First Light. At 0:12 the current line is the first; at
/// 0:40 (see [lyricsLineStartSec]) it is "I don't need to know".
const firstLightLines = <(int, String)>[
  (8, 'Morning comes in slow'),
  (20, 'Through the window, soft and gold'),
  (34, "I don't need to know"),
  (46, 'Where the quiet roads will go'),
  (60, 'Just stay a little while'),
  (74, 'Let the morning take its time'),
];
const lyricsScreenPositionSec = 40;

Lyrics firstLightLyrics() => Lyrics(
      trackId: firstLight.id,
      synced: [for (final l in firstLightLines) LrcLine(startMs: l.$1 * 1000, text: l.$2)],
      instrumental: false,
    );

/// Calm mode lyrics (`open.html` #op-lyrics); the second starts at 0:20 (the Calm screenshot sits exactly there, where a line begins).
Lyrics calmLyrics() => Lyrics(
      trackId: driftLine.id,
      synced: const [
        LrcLine(startMs: 10000, text: 'Hold the light a little longer'),
        LrcLine(startMs: 20000, text: 'Let the water find its way'),
        LrcLine(startMs: 40000, text: 'Every wave goes back to calm'),
        LrcLine(startMs: 55000, text: "I'll be here when it's grey"),
      ],
      instrumental: false,
    );

QueueView queueFixture() => QueueView(
      state: qstate(repeat: RepeatMode.all),
      current: entry('q0', driftLine),
      upcoming: [
        entry('q1', saltAir, QueueOrigin.playNext),
        entry('q2', greenHour, QueueOrigin.playNext),
        entry('q3', paperLanterns),
        entry('q4', harbourLights),
        entry('q5', windowSeat),
        entry('q6', longWayRound),
      ],
    );

StreamCandidate _cand(String plugin, String title, int ms, String label, bool picked, double score, {bool playing = false}) => StreamCandidate(
      trackId: driftLine.id,
      pluginId: plugin,
      sourceRef: 'r-$plugin',
      title: title,
      artistDisplay: 'Mara Ellis',
      albumTitle: 'Low Tide',
      durationMs: ms,
      score: score,
      label: label,
      picked: picked,
      playing: playing,
    );

List<StreamCandidate> candidateFixtures() => [
      _cand('wavelet', 'Drift Line', 252000, 'Wavelet · Album version · 4:12', true, 0.95),
      _cand('kestrel', 'Drift Line', 252000, 'Kestrel · Official audio · 4:12', false, 0.9, playing: true),
      _cand('northdisc', 'Drift Line', 287000, 'Northdisc · Live version · 4:47', false, 0.7),
      _cand('openreel', 'Drift Line', 250000, '', false, 0.5),
    ];

Map<String, SourceInfo> sourceInfoFixtures() => {
      'wavelet': const SourceInfo('Wavelet', HealthStatus.working),
      'kestrel': const SourceInfo('Kestrel', HealthStatus.working),
      'northdisc': const SourceInfo('Northdisc', HealthStatus.slow),
      'openreel': const SourceInfo('Openreel', HealthStatus.down),
    };

/// Alarm board: 07:00, weekdays, wake-up song First Light, fade on, volume 70 %.
Map<String, String> alarmSettingFixtures() => {
      'alarm_days': '[0,1,2,3,4]',
      'alarm_song': '"First Light"',
      'alarm_fade': 'true',
      'alarm_volume': '0.7',
    };

class FakeBackend implements PlayingBackend {
  final calls = <String>[];
  @override
  void prepareTrack(String trackId) => calls.add('prepare:$trackId');
  Lyrics? lyricsResult;
  QueueView? view;
  List<StreamCandidate> cands = [];
  Map<String, SourceInfo> sources = sourceInfoFixtures();
  bool liked = false;
  ({DateTime at, String label})? alarm;
  final settings = <String, String>{};
  final waiting = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get waitingForNetwork => waiting;

  @override
  Future<void> playPause() async => calls.add('playPause');
  @override
  Future<void> next() async => calls.add('next');
  @override
  Future<void> previous() async => calls.add('previous');
  @override
  Future<void> seek(Duration p) async => calls.add('seek ${p.inMilliseconds}');
  @override
  Future<QueueState> setShuffle(bool on) async {
    calls.add('shuffle $on');
    return qstate(shuffle: on);
  }

  @override
  Future<QueueState> setRepeat(RepeatMode m) async {
    calls.add('repeat $m');
    return qstate(repeat: m);
  }

  List<Track> suggested = [];
  @override
  Future<void> addToQueue(List<String> ids) async => calls.add('add ${ids.join(',')}');
  @override
  Future<void> setRepeatCount(int? n) async {
    calls.add('repeatCount $n');
    repeats = n;
  }

  int? repeats;
  @override
  Future<int?> repeatsLeft() async => repeats;
  @override
  Future<List<Track>> suggestedAfterQueue({int limit = 0}) async => suggested;

  @override
  Future<bool> isLiked(String id) async => liked;
  @override
  Future<void> setLiked(String id, bool l) async {
    calls.add('like $l');
    liked = l;
  }

  @override
  Future<bool> isDownloaded(String id) async => true;
  @override
  Future<Lyrics?> lyrics(String id) async => lyricsResult;
  @override
  int? lyricsLineAt(Lyrics l, Duration p) {
    int? r;
    for (var i = 0; i < l.synced.length; i++) {
      if (l.synced[i].startMs <= p.inMilliseconds) r = i;
    }
    return r;
  }

  @override
  Future<QueueView> queueView() async => view ??= queueFixture();
  @override
  Future<void> moveInQueue(String uid, int to) async => calls.add('move $uid $to');
  @override
  Future<void> removeFromQueue(String uid) async => calls.add('remove $uid');
  @override
  Future<void> putBackInQueue(String trackId, int index) async => calls.add('putBack $trackId $index');
  @override
  Future<void> skipTo(int index) async => calls.add('skipTo $index');

  @override
  Future<void> clearUpcoming() async => calls.add('clear');
  @override
  Future<List<StreamCandidate>> candidates(String id) async => cands;
  @override
  Future<void> pickStream(String t, String p, String s) async => calls.add('pick $p $s');
  @override
  Future<void> clearStreamPick(String t) async => calls.add('clearPick');

  /// What "Wrong song" answers: another upload is there or not.
  bool wrongHasNext = true;
  int wrongMarks = 0;
  @override
  Future<WrongSong> wrongSong(String t) async {
    calls.add('wrong $t');
    wrongMarks++;
    return WrongSong(
      trackId: t,
      pluginId: 'kestrel',
      sourceRef: 'r-kestrel',
      hasNext: wrongHasNext,
      wasPick: false,
      removedDownload: false,
      wasDownload: false,
    );
  }

  @override
  Future<void> undoWrongSong(WrongSong done) async => calls.add('undoWrong ${done.sourceRef}');
  @override
  Future<int> wrongSongCount(String t) async => wrongMarks;
  @override
  Future<void> forgetWrongSongs(String t) async {
    calls.add('forgetWrong');
    wrongMarks = 0;
  }
  @override
  Future<void> sleepStart(int m) async => calls.add('sleep $m');
  @override
  Future<void> sleepEndOfTrack() async => calls.add('sleepEnd');
  @override
  Future<void> sleepCancel() async => calls.add('sleepCancel');
  @override
  Future<void> startRadio(String trackId) async => calls.add('radio $trackId');
  @override
  Future<Map<String, SourceInfo>> sourceInfo() async => sources;
  @override
  Future<void> playRecent() async => calls.add('playRecent');
  @override
  Future<void> playLiked() async => calls.add('playLiked');
  @override
  Future<void> playDailyMix() async => calls.add('playDailyMix');
  @override
  Future<({DateTime at, String label})?> nextAlarm() async => alarm;
  @override
  Future<void> scheduleAlarm(DateTime at) async {
    calls.add('scheduleAlarm ${at.hour}:${at.minute}');
    alarm = (at: at, label: 'Alarm');
  }

  @override
  Future<void> cancelAlarm() async {
    calls.add('cancelAlarm');
    alarm = null;
  }

  @override
  Future<String?> deviceSetting(String key) async => settings[key];
  @override
  Future<void> setDeviceSetting(String key, String valueJson) async {
    calls.add('setting $key $valueJson');
    settings[key] = valueJson;
  }
}

/// Wraps [child] with the fake backend and a fixed player snapshot.
Widget app(Widget child, FakeBackend fake, PlayerSnapshot? snap, {bool scaffold = true}) => ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(fake),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(snap ?? const PlayerSnapshot())),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        home: scaffold ? Scaffold(body: child) : Material(type: MaterialType.transparency, child: child),
      ),
    );

/// 1080x1920 physical px at 2.7 dpr with an 80 px status bar, like the mockups.
void useMockupView(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 1920);
  t.view.devicePixelRatio = 2.7;
  t.view.padding = const FakeViewPadding(top: 80);
  t.view.viewPadding = const FakeViewPadding(top: 80);
  addTearDown(t.view.reset);
}

/// Loads the real Inter font so text is measured and drawn like on the phone.
Future<void> loadInter() async {
  final loader = FontLoader('Inter');
  for (final f in ['Inter-400.ttf', 'Inter-700.ttf']) {
    final bytes = File('assets/fonts/$f').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

/// Loads the real Lucide icon font, found through `.dart_tool/package_config.json`
/// so it works on any machine.
Future<void> loadLucide() async {
  final config = File('.dart_tool/package_config.json');
  final json = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  final pkg = (json['packages'] as List).cast<Map<String, dynamic>>().firstWhere((p) => p['name'] == 'lucide_icons_flutter');
  var root = config.absolute.uri.resolve(pkg['rootUri'] as String);
  if (!root.path.endsWith('/')) root = root.replace(path: '${root.path}/');
  final ttf = File.fromUri(root.resolve('assets/lucide.ttf')).readAsBytesSync();
  final l = FontLoader('packages/lucide_icons_flutter/Lucide')..addFont(Future.value(ByteData.view(ttf.buffer)));
  await l.load();
}

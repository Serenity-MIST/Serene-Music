/// Quick taps, failures and queue changes: the real player with a fake mpv and
/// a fake core.
library;

import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/bridge/generated/frb_generated.dart';
import 'package:serene_music/core/player/player_prefs.dart';
import 'package:serene_music/core/player/serene_player.dart';

class _Core implements RustLibApi {
  StreamController<PlaybackUpdate> events = StreamController<PlaybackUpdate>.broadcast();
  final List<(PlayerStatus, int)> reports = [];

  int resumed = 0;

  List<int> get failedAt => [
    for (final r in reports)
      if (r.$1 == PlayerStatus.error) r.$2,
  ];

  @override
  Stream<PlaybackUpdate> cratePlayerPlaybackEvents() => events.stream;

  @override
  Future<void> cratePlayerReportPlayerState({required PlayerStatus status, required int positionMs, int? durationMs}) async =>
      reports.add((status, positionMs));

  @override
  Future<Track?> cratePlayerResumePlayback({required bool autoplay}) async {
    resumed++;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _Streams implements mk.PlayerStream {
  _Streams(this.p);
  final _Mpv p;
  @override
  Stream<Duration> get position => p.position.stream;
  @override
  Stream<bool> get playing => p.playing.stream;
  @override
  Stream<bool> get buffering => p.buffering.stream;
  @override
  Stream<String> get error => p.error.stream;
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<bool> get completed => const Stream.empty();
  @override
  Stream<mk.Playlist> get playlist => p.playlist.stream;
  @override
  Stream<mk.PlayerLog> get log => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// What was opened, and what the test makes mpv say.
class _Mpv implements mk.Player {
  final position = StreamController<Duration>.broadcast();
  final playing = StreamController<bool>.broadcast();
  final buffering = StreamController<bool>.broadcast();
  final error = StreamController<String>.broadcast();
  final playlist = StreamController<mk.Playlist>.broadcast();
  final List<String> opened = [];
  final List<String> held = [];
  int pauses = 0;

  /// mpv went on to entry [index] of its list by itself.
  void goTo(int index) => playlist.add(mk.Playlist([for (final u in held) mk.Media(u)], index: index));


  @override
  mk.PlatformPlayer? get platform => null;
  @override
  late final mk.PlayerStream stream = _Streams(this);

  @override
  Future<void> open(mk.Playable playable, {bool play = true}) async {
    final m = (playable as mk.Playlist).medias.single;
    opened.add(m.uri);
    held
      ..clear()
      ..add(m.uri);
    playing.add(play);
    buffering.add(true);
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> pause() async {
    pauses++;
    playing.add(false);
  }

  @override
  Future<void> add(mk.Media media) async => held.add(media.uri);
  @override
  Future<void> remove(int index) async => held.removeAt(index);
  @override
  Future<void> play() async => playing.add(true);
  @override
  Future<void> seek(Duration duration) async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

ResolvedStream _stream(String id) => ResolvedStream(
  trackId: id,
  url: 'https://a.example/$id',
  origin: StreamOrigin.remote,
  pluginId: 'serene.dlp',
  sourceRef: id,
  headers: const {},
  quality: StreamQuality.high,
);

Track _track(String id) => Track(
  id: id,
  title: 'Song $id',
  artists: const [],
  artistDisplay: 'Artist',
  durationMs: 240000,
  genres: const [],
  credits: const [],
  isLocal: false,
);

PlaybackUpdate _update(PlaybackUpdateKind kind, [String? id, int at = 0]) => PlaybackUpdate(
  kind: kind,
  track: id == null ? null : _track(id),
  stream: id == null ? null : _stream(id),
  positionMs: at,
  autoplay: true,
  sleepFading: false,
  sleepEndOfTrack: false,
);


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final core = _Core();
  RustLib.initMock(api: core);
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  /// Song a plays at 0:30 and song b is ready to follow it.
  void playing(void Function(FakeAsync fa, _Mpv mpv, SerenePlayer player, void Function(PlaybackUpdate) send) then) {
    fakeAsync((fa) {
      core
        ..events = StreamController<PlaybackUpdate>.broadcast()
        ..resumed = 0
        ..reports.clear();
      final mpv = _Mpv();
      late SerenePlayer player;
      SerenePlayer.create(player: mpv).then((p) => player = p..relay = (s) async => s.url);
      fa.flushMicrotasks();
      void send(PlaybackUpdate u) {
        core.events.add(u);
        fa.flushMicrotasks();
      }

      send(_update(PlaybackUpdateKind.nowPlaying, 'a'));
      send(_update(PlaybackUpdateKind.preload, 'b'));
      mpv.buffering.add(false);
      mpv.position.add(const Duration(seconds: 30));
      fa.flushMicrotasks();
      expect(mpv.held, ['https://a.example/a', 'https://a.example/b']);
      then(fa, mpv, player, send);
      unawaited(player.dispose());
      fa.flushMicrotasks();
    });
  }

  test('a song taken out of the queue is taken out of the player too', () {
    playing((fa, mpv, player, send) {
      send(_update(PlaybackUpdateKind.preload));
      expect(mpv.held, ['https://a.example/a']);
      expect(player.snapshot.preloadedTrackId, isNull);
    });
  });

  test('of songs tapped quickly, only the last is opened', () {
    playing((fa, mpv, player, send) {
      final slow = Completer<String>();
      player.relay = (s) => s.trackId == 'c' ? slow.future : Future.value(s.url);
      send(_update(PlaybackUpdateKind.nowPlaying, 'c'));
      // Both arrive before the player gets to either.
      core.events.add(_update(PlaybackUpdateKind.nowPlaying, 'd'));
      send(_update(PlaybackUpdateKind.nowPlaying, 'e'));
      slow.complete('https://a.example/c');
      fa.flushMicrotasks();
      expect(mpv.opened, ['https://a.example/a', 'https://a.example/e']);
      expect(player.snapshot.track?.id, 'e');
    });
  });

  test('a tapped song does not wait for the address of the one before it', () {
    playing((fa, mpv, player, send) {
      player.relay = (s) => s.trackId == 'c' ? Completer<String>().future : Future.value(s.url);
      send(_update(PlaybackUpdateKind.nowPlaying, 'c'));
      send(_update(PlaybackUpdateKind.nowPlaying, 'd'));
      expect(mpv.opened, ['https://a.example/a', 'https://a.example/d']);
      expect(player.snapshot.track?.id, 'd');
    });
  });

  test('a song tapped while the last one failed is not reported as failed', () {
    playing((fa, mpv, player, send) {
      final asked = Completer<int?>();
      player.linkStatus = (_, _) => asked.future;
      mpv.error.add('Failed to open https://a.example/a.');
      fa.flushMicrotasks();
      send(_update(PlaybackUpdateKind.nowPlaying, 'c'));
      asked.complete(403);
      fa.elapse(const Duration(seconds: 1));
      expect(core.failedAt, isEmpty);
      expect(player.waitingForNetwork.value, isFalse);
    });
  });

  test('a failed song is not "over" because the player went on to the next', () {
    playing((fa, mpv, player, send) {
      player.linkStatus = (_, _) async => 403;
      mpv.error.add('Failed to open https://a.example/a.');
      fa.flushMicrotasks();
      expect(core.failedAt, [30000]);
      mpv.goTo(1);
      fa.flushMicrotasks();
      expect(core.reports.where((r) => r.$1 == PlayerStatus.ended), isEmpty);
      expect(mpv.pauses, 1, reason: 'the next song must not be heard');
      // The other stream goes on where the song was.
      send(_update(PlaybackUpdateKind.streamRefreshed, 'a', 30000));
      expect(mpv.opened, hasLength(2));
      expect(player.snapshot.position, const Duration(seconds: 30));
    });
  });

  test('a song tapped while a pause fades out plays', () {
    playing((fa, mpv, player, send) {
      player.prefs = const PlayerPrefs(fadeMs: 400);
      unawaited(player.pause());
      fa.elapse(const Duration(milliseconds: 100));
      send(_update(PlaybackUpdateKind.nowPlaying, 'c'));
      fa.elapse(const Duration(seconds: 1));
      expect(mpv.pauses, 0);
      expect(player.snapshot.playing, isTrue);
    });
  });

  test('only a person\'s pause or stop counts as theirs', () {
    playing((fa, mpv, player, send) {
      var stopped = 0;
      player.onPersonStopped = () => stopped++;
      unawaited(player.pause(byPerson: false));
      fa.flushMicrotasks();
      expect(stopped, 0);
      unawaited(player.pause());
      fa.flushMicrotasks();
      expect(stopped, 1);
    });
  });
}

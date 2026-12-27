/// The song from last time, opened at its saved place on a stream that can't
/// be moved in (24 Dec 2026 log). The real player with a fake mpv, a fake
/// core and a fake clock.
library;

import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/bridge/generated/frb_generated.dart';
import 'package:serene_music/core/player/player_errors.dart';
import 'package:serene_music/core/player/serene_player.dart';

const _said = 'Cannot seek in this stream.';
const _hint = "You can force it with '--force-seekable=yes'.";
const _place = Duration(seconds: 80);

class _Core implements RustLibApi {
  StreamController<PlaybackUpdate> events = StreamController<PlaybackUpdate>.broadcast();
  final List<(PlayerStatus, int)> reports = [];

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
  Stream<mk.Playlist> get playlist => const Stream.empty();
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
  final List<(String, Duration?)> opened = [];

  @override
  mk.PlatformPlayer? get platform => null;
  @override
  late final mk.PlayerStream stream = _Streams(this);

  @override
  Future<void> open(mk.Playable playable, {bool play = true}) async {
    final m = (playable as mk.Playlist).medias.single;
    opened.add((m.uri, m.start));
    playing.add(play);
    buffering.add(true);
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> pause() async => playing.add(false);
  @override
  Future<void> play() async => playing.add(true);
  @override
  Future<void> seek(Duration duration) async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

ResolvedStream _stream(String url) => ResolvedStream(
  trackId: 't1',
  url: url,
  origin: StreamOrigin.remote,
  pluginId: 'serene.dlp',
  sourceRef: url,
  headers: const {},
  quality: StreamQuality.high,
);

const _track = Track(
  id: 't1',
  title: 'Song',
  artists: [],
  artistDisplay: 'Artist',
  durationMs: 240000,
  genres: [],
  credits: [],
  isLocal: false,
);

PlaybackUpdate _update(PlaybackUpdateKind kind, String url, {bool play = true}) => PlaybackUpdate(
  kind: kind,
  track: kind == PlaybackUpdateKind.nowPlaying ? _track : null,
  stream: _stream(url),
  positionMs: _place.inMilliseconds,
  autoplay: play,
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

  /// The app opened: the core sent the song from last time and mpv opened it.
  void opened(void Function(FakeAsync fa, _Mpv mpv, SerenePlayer player) then, {bool play = true}) {
    fakeAsync((fa) {
      core
        ..events = StreamController<PlaybackUpdate>.broadcast()
        ..reports.clear();
      final mpv = _Mpv();
      late SerenePlayer player;
      SerenePlayer.create(player: mpv).then((p) => player = p..relay = (s) async => s.url);
      fa.flushMicrotasks();
      core.events.add(_update(PlaybackUpdateKind.nowPlaying, 'https://a.example/1', play: play));
      fa.flushMicrotasks();
      expect(mpv.opened, [('https://a.example/1', _place)]);
      then(fa, mpv, player);
      unawaited(player.dispose());
      fa.flushMicrotasks();
    });
  }

  void say(FakeAsync fa, _Mpv mpv) {
    mpv.error
      ..add(_said)
      ..add(_hint);
    fa.flushMicrotasks();
  }

  test('only these two lines of mpv mean "can\'t be moved in"', () {
    expect(isCannotSeekError(_said), isTrue);
    expect(isCannotSeekError(_hint), isTrue);
    for (final m in ['Failed to open https://a.example/seek.', 'tcp: Connection timed out', 'HTTP error 403 Forbidden']) {
      expect(isCannotSeekError(m), isFalse, reason: m);
    }
  });

  test('a stream that plays on from the beginning is left alone', () {
    opened((fa, mpv, player) {
      say(fa, mpv);
      expect(player.snapshot.position, Duration.zero, reason: 'the screen shows what is heard');
      mpv.position.add(const Duration(seconds: 1));
      fa.elapse(const Duration(seconds: 40));
      expect(mpv.opened, hasLength(1));
      expect(core.failedAt, isEmpty);
      expect(player.snapshot.position, const Duration(seconds: 1));
      expect(player.snapshot.lastError, isNull);
    });
  });

  test('a silent one is opened once more from the beginning, then reported', () {
    opened((fa, mpv, player) {
      say(fa, mpv);
      fa.elapse(const Duration(seconds: 6));
      expect(mpv.opened, [('https://a.example/1', _place), ('https://a.example/1', null)]);
      expect(core.failedAt, isEmpty);
      // Even if mpv says it again, the link is not opened a third time.
      say(fa, mpv);
      fa.elapse(const Duration(seconds: 10));
      expect(mpv.opened, hasLength(2));
      mpv.buffering.add(false); // mpv has read the start of the file
      fa.flushMicrotasks();
      mpv.error.add('Failed to recognize file format.');
      fa.flushMicrotasks();
      expect(core.failedAt, [_place.inMilliseconds], reason: 'another link may start at the saved place');
      // The next link is a fresh start.
      core.events.add(_update(PlaybackUpdateKind.streamRefreshed, 'https://b.example/2'));
      fa.flushMicrotasks();
      expect(mpv.opened.last, ('https://b.example/2', _place));
      mpv.position.add(const Duration(seconds: 81));
      fa.elapse(const Duration(seconds: 40));
      expect(mpv.opened, hasLength(3));
      expect(core.failedAt, hasLength(1));
    });
  });

  test('the second opening being heard ends it', () {
    opened((fa, mpv, player) {
      say(fa, mpv);
      fa.elapse(const Duration(seconds: 6));
      mpv.position.add(const Duration(seconds: 1));
      fa.elapse(const Duration(seconds: 40));
      expect(mpv.opened, hasLength(2));
      expect(core.failedAt, isEmpty);
    });
  });

  test('opened paused: nothing is reopened or reported', () {
    opened(play: false, (fa, mpv, player) {
      say(fa, mpv);
      fa.elapse(const Duration(seconds: 40));
      expect(mpv.opened, hasLength(1));
      expect(core.failedAt, isEmpty);
    });
  });

  test('a move that fails in the middle of a song changes nothing', () {
    opened((fa, mpv, player) {
      mpv.position.add(const Duration(seconds: 90));
      fa.flushMicrotasks();
      say(fa, mpv);
      fa.elapse(const Duration(seconds: 40));
      expect(player.snapshot.position, const Duration(seconds: 90));
      expect(mpv.opened, hasLength(1));
      expect(core.failedAt, isEmpty);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/recap_audio.dart';

class FakeClip implements ClipPlayer {
  final log = <String>[];
  final volumes = <double>[];
  ClipSource? source;
  Duration? start;
  bool playing = false;
  bool disposed = false;
  bool failOpen = false;

  @override
  Future<void> open(ClipSource s, Duration st) async {
    if (failOpen) throw StateError('boom');
    source = s;
    start = st;
    log.add('open');
  }

  @override
  Future<void> play() async {
    playing = true;
    log.add('play');
  }

  @override
  Future<void> pause() async {
    playing = false;
    log.add('pause');
  }

  @override
  Future<void> setVolume(double v) async => volumes.add(v);
  @override
  Future<void> stop() async {
    playing = false;
    log.add('stop');
  }

  @override
  Future<void> dispose() async => disposed = true;
}

class FakeMain implements MainPlayback {
  FakeMain(this.playing);
  @override
  bool playing;
  int pauses = 0, plays = 0;
  @override
  Future<void> pause() async {
    pauses++;
    playing = false;
  }

  @override
  Future<void> play() async {
    plays++;
    playing = true;
  }
}

class MapSource implements RecapClipSource {
  MapSource(this.map);
  final Map<String, ClipSource> map;
  int calls = 0;
  @override
  Future<ClipSource?> resolve(api.Track t) async {
    calls++;
    return map[t.id];
  }
}

class ThrowSource implements RecapClipSource {
  @override
  Future<ClipSource?> resolve(api.Track t) async => throw StateError('x');
}

api.Track track(String id, {int? ms}) => api.Track(
  id: id,
  title: id,
  artists: const [],
  artistDisplay: 'a',
  durationMs: ms,
  genres: const [],
  credits: const [],
  isLocal: false,
);

void main() {
  leaveThenDisposeTest();
  late List<FakeClip> clips;
  late FakeMain main_;
  late MapSource src;

  ClipRecapAudio make({bool mainPlaying = true, RecapClipSource? source}) {
    clips = [];
    main_ = FakeMain(mainPlaying);
    src = MapSource({
      'a': const ClipSource('/a.mp3'),
      'b': const ClipSource('http://b', headers: {'h': 'v'}),
    });
    return ClipRecapAudio(
      clipSource: source ?? src,
      main: main_,
      newPlayer: () {
        final c = FakeClip();
        clips.add(c);
        return c;
      },
      fade: const Duration(milliseconds: 40),
      step: const Duration(milliseconds: 10),
      holdFade: const Duration(milliseconds: 20),
    );
  }

  test('clipStart is 30% capped at 30 s, 0 if unknown', () {
    expect(clipStart(track('x', ms: 100000)), const Duration(seconds: 30));
    expect(clipStart(track('x', ms: 60000)), const Duration(seconds: 18));
    expect(clipStart(track('x')), Duration.zero);
  });

  test('enter pauses main only if playing; leave resumes only then', () async {
    var a = make(mainPlaying: true);
    await a.enter();
    await a.leave();
    expect((main_.pauses, main_.plays), (1, 1));
    a = make(mainPlaying: false);
    await a.enter();
    await a.leave();
    expect((main_.pauses, main_.plays), (0, 0));
  });

  test('playClip opens the source at the start and fades up', () async {
    final a = make();
    await a.playClip(track('a', ms: 100000));
    final c = clips.single;
    expect(c.source!.url, '/a.mp3');
    expect(c.start, const Duration(seconds: 30));
    expect(c.playing, isTrue);
    expect(c.volumes.last, 1.0);
    expect(c.volumes.where((v) => v > 0 && v < 1), isNotEmpty);
    await a.dispose();
    expect(c.disposed, isTrue);
  });

  test('switching cards fades old out and new in', () async {
    final a = make();
    await a.playClip(track('a', ms: 1000));
    await a.playClip(track('b', ms: 1000));
    expect(clips.length, 2);
    expect(clips[0].volumes.last, 0.0);
    expect(clips[0].log.last, 'stop');
    expect(clips[1].source!.headers, {'h': 'v'});
    expect(clips[1].volumes.last, 1.0);
    expect(clips[1].playing, isTrue);
  });

  test('same track twice does nothing', () async {
    final a = make();
    await a.playClip(track('a'));
    await a.playClip(track('a'));
    expect(src.calls, 1);
    expect(clips.length, 1);
    expect(clips[0].log.where((l) => l == 'open').length, 1);
  });

  test('null fades to silence', () async {
    final a = make();
    await a.playClip(track('a'));
    await a.playClip(null);
    expect(clips[0].volumes.last, 0.0);
    expect(clips[0].playing, isFalse);
  });

  test('hold pauses and release resumes', () async {
    final a = make();
    await a.playClip(track('a'));
    await a.hold();
    expect(clips[0].playing, isFalse);
    expect(clips[0].volumes.last, 0.0);
    await a.release();
    expect(clips[0].playing, isTrue);
    expect(clips[0].volumes.last, 1.0);
  });

  test('leave stops clips', () async {
    final a = make();
    await a.playClip(track('a'));
    await a.leave();
    expect(clips[0].playing, isFalse);
    expect(clips[0].volumes.last, 0.0);
  });

  test('missing source is silent and does not throw', () async {
    final a = make();
    await a.playClip(track('zzz'));
    expect(clips, isEmpty);
    await a.playClip(track('a'));
    await a.playClip(track('zzz'));
    expect(clips[0].volumes.last, 0.0);
  });

  test('errors are swallowed', () async {
    var a = make(source: ThrowSource());
    await a.playClip(track('a'));
    a = make();
    await a.playClip(track('a'));
    await a.leave();
    final b = ClipRecapAudio(
      clipSource: MapSource({'a': const ClipSource('/a')}),
      main: FakeMain(true),
      newPlayer: () => FakeClip()..failOpen = true,
      fade: const Duration(milliseconds: 20),
      step: const Duration(milliseconds: 10),
    );
    await b.enter();
    await b.playClip(track('a'));
    await b.hold();
    await b.release();
    await b.leave();
    await b.dispose();
  });

  api.ResolvedStream stream(String id, String url, Map<String, String> h) =>
      api.ResolvedStream(
        trackId: id,
        url: url,
        origin: api.StreamOrigin.remote,
        pluginId: 'p',
        sourceRef: 'r',
        headers: h,
        quality: api.StreamQuality.normal,
      );

  test('preview source maps url and headers', () async {
    final s = PreviewClipSource(
      preview: (id) async => stream(id, 'https://x/a', {'Referer': 'r'}),
    );
    final c = await s.resolve(track('a'));
    expect(c!.url, 'https://x/a');
    expect(c.headers, {'Referer': 'r'});
  });

  test('preview source: null and errors are silent', () async {
    final n = PreviewClipSource(preview: (id) async => null);
    expect(await n.resolve(track('a')), isNull);
    final t = PreviewClipSource(preview: (id) async => throw StateError('x'));
    expect(await t.resolve(track('a')), isNull);
  });

  test('preview source caches per track', () async {
    final calls = <String>[];
    final s = PreviewClipSource(
      preview: (id) async {
        calls.add(id);
        return id == 'b' ? null : stream(id, '/f/$id', const {});
      },
    );
    await s.resolve(track('a'));
    await s.resolve(track('a'));
    await s.resolve(track('b'));
    await s.resolve(track('b'));
    expect(calls, ['a', 'b']);
  });
}

void leaveThenDisposeTest() {
  test('leave then dispose at once still fades out and resumes main once',
      () async {
    final clips = <FakeClip>[];
    final m = FakeMain(true);
    final a = ClipRecapAudio(
      clipSource: MapSource({'a': const ClipSource('/a')}),
      main: m,
      newPlayer: () {
        final c = FakeClip();
        clips.add(c);
        return c;
      },
      fade: const Duration(milliseconds: 40),
      step: const Duration(milliseconds: 10),
    );
    await a.enter();
    await a.playClip(track('a'));
    final l = a.leave(); // not awaited, like State.dispose
    await a.dispose();
    await l;
    expect(clips[0].volumes.last, 0.0);
    expect(clips[0].volumes.where((v) => v > 0 && v < 1), isNotEmpty);
    expect(clips[0].disposed, isTrue);
    expect(m.plays, 1);
  });
}

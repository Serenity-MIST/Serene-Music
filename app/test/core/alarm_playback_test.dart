import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/state/startup.dart';

class _Calls {
  final log = <String>[];
  final fades = <Duration>[];
  final volumes = <double>[];
  final playing = StreamController<bool>.broadcast();
  bool failPlay = false;

  Future<void> run(AlarmPlan plan) => runAlarmPlan(
    plan,
    playTrack: (id) async {
      if (failPlay) throw StateError('no');
      log.add('track:$id');
    },
    playContext: (t, id) async {
      if (failPlay) throw StateError('no');
      log.add('context:${t.name}:$id');
    },
    resume: () async {
      log.add('resume');
      return null;
    },
    fadeIn: (d) async => fades.add(d),
    setVolume: (v) async => volumes.add(v),
    playing: playing.stream,
  );
}

String _j(Object? v) => v is String ? '"$v"' : '$v';

void main() {
  test('a chosen song plays that song, never a search', () async {
    final c = _Calls();
    await c.run(planAlarm({'alarm_song': _j('t1')}));
    expect(c.log, ['track:t1']);
  });

  test('playlist, album and mix play their context with the id', () async {
    for (final k in ['playlist', 'album', 'mix']) {
      final c = _Calls();
      await c.run(planAlarm({'alarm_song': _j('$k:abc')}));
      expect(c.log, ['context:$k:abc']);
    }
  });

  test('nothing chosen, last queue, or a bad id resumes the queue', () async {
    for (final s in <String?>[null, 'null', _j('last'), _j(''), '{bad', '5', _j('playlist:')]) {
      final c = _Calls();
      await c.run(planAlarm({'alarm_song': s}));
      expect(c.log, ['resume'], reason: '$s');
    }
  });

  test('a song that cannot be played falls back to the saved queue', () async {
    final c = _Calls()..failPlay = true;
    await c.run(planAlarm({'alarm_song': _j('gone')}));
    expect(c.log, ['resume']);
  });

  test('fade length is used, and off means none', () async {
    var c = _Calls();
    await c.run(planAlarm({'alarm_fade': 'true'}));
    expect(c.fades, [const Duration(seconds: 30)]);
    c = _Calls();
    await c.run(planAlarm({'alarm_fade': 'false'}));
    expect(c.fades, [Duration.zero]);
    c = _Calls();
    await c.run(planAlarm({'alarm_fade': '12'}));
    expect(c.fades, [const Duration(seconds: 12)]);
  });

  test('volume is applied, then the normal volume returns on pause', () async {
    final c = _Calls();
    await c.run(planAlarm({'alarm_volume': '0.4'}));
    expect(c.volumes, [0.4]);
    c.playing.add(true);
    await Future<void>.delayed(Duration.zero);
    expect(c.volumes, [0.4]);
    c.playing.add(false);
    await Future<void>.delayed(Duration.zero);
    expect(c.volumes, [0.4, 1.0]);
    c.playing.add(true);
    c.playing.add(false);
    await Future<void>.delayed(Duration.zero);
    expect(c.volumes.length, 2);
  });

  test('malformed settings fall back calmly', () {
    final p = planAlarm({'alarm_song': '{{', 'alarm_fade': 'x', 'alarm_volume': '"loud"'});
    expect(p.target.kind, AlarmTargetKind.resume);
    expect(p.fadeSeconds, 30);
    expect(p.volume, 0.7);
    expect(planAlarm({'alarm_volume': '70'}).volume, 0.7);
    expect(planAlarm({'alarm_volume': '5'}).volume, 0.05);
    expect(planAlarm({}).volume, 0.7);
    expect(api.ContextType.mix, isNotNull);
  });

  test('a song that starts at once still gives the normal volume back', () async {
    final playing = StreamController<bool>.broadcast(sync: true);
    final volumes = <double>[];
    await runAlarmPlan(
      planAlarm({'alarm_song': _j('t1'), 'alarm_volume': '0.4'}),
      playTrack: (_) async => playing.add(true),
      playContext: (_, _) async {},
      resume: () async => null,
      fadeIn: (_) async {},
      setVolume: (v) async => volumes.add(v),
      playing: playing.stream,
      normalVolume: 0.8,
    );
    playing.add(false);
    expect(volumes, [0.4, 0.8]);
  });

  test('sound counts only once the place in the song moves on', () async {
    PlayerSnapshot at(int ms, {bool playing = true, bool buffering = false}) =>
        PlayerSnapshot(position: Duration(milliseconds: ms), playing: playing, buffering: buffering);
    const wait = Duration(milliseconds: 20);
    expect(await heardWithin(Stream.fromIterable([at(0), at(200), at(900)]), wait), isTrue);
    // Resumed at 60 s but never moving: silent.
    expect(await heardWithin(Stream.fromIterable([at(60000), at(60000)]), wait), isFalse);
    expect(await heardWithin(Stream.fromIterable([at(0, buffering: true), at(9000, playing: false)]), wait), isFalse);
    expect(await heardWithin(const Stream<PlayerSnapshot>.empty(), wait), isFalse);
  });

  group('an alarm nobody hears', () {
    Future<List<String>> run(List<bool> heard, {List<String> saved = const ['d1'], bool Function()? stopped}) async {
      final log = <String>[];
      final answers = [...heard];
      await makeSureAlarmIsHeard(
        heard: (_) async => answers.removeAt(0),
        downloaded: () async => saved,
        play: (ids) async => log.add('play $ids'),
        ring: () async => log.add('ring'),
        hideRing: () async => log.add('hide'),
        pause: () async => log.add('pause'),
        stopped: stopped ?? () => false,
      );
      return log;
    }

    test('music that plays is left alone', () async => expect(await run([true]), isEmpty));
    test('a downloaded song is next', () async => expect(await run([false, true]), ['play [d1]']));
    test('then the phone rings until the music comes', () async {
      expect(await run([false, false, true]), ['play [d1]', 'ring', 'hide']);
      expect(await run([false, false], saved: const []), ['ring', 'pause']);
    });
    test('Stop ends it', () async => expect(await run([false], stopped: () => true), isEmpty));
  });
}

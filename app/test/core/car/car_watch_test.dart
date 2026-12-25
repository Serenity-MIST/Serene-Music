import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/car/car_watch.dart';

void main() {
  final now = DateTime(2026, 1, 1, 12);
  late Map<String, String> saved;
  late Set<String> here;
  late StreamController<void> changes;
  late List<String> did;
  late bool playing, other, fresh;
  late CarWatch w;

  setUp(() {
    saved = {carDevicesKey: '["My car"]'};
    here = {};
    changes = StreamController.broadcast();
    did = [];
    playing = false;
    other = false;
    fresh = true;
    w = CarWatch(
      CarHost(
        connected: () async => here,
        changes: changes.stream,
        read: (k) async => saved[k],
        write: (k, v) async => saved[k] = v,
        setInCar: (v) async => did.add('car $v'),
        playing: () => playing,
        hasSong: () => true,
        otherMusic: () async => other,
        resume: () async => did.add('resume'),
        playFresh: () async {
          did.add('fresh');
          return fresh;
        },
        log: (_) {},
      ),
      settle: Duration.zero,
      now: () => now,
    );
  });

  Future<void> change(Set<String> to) async {
    here = to;
    changes.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  void playedAgo(Duration d) => saved[lastPlayedKey] = '${now.subtract(d).millisecondsSinceEpoch}';

  test('tells the core, and starts nothing unless asked to', () async {
    await w.start();
    expect(did, ['car false'], reason: 'a drive left open is closed');
    did.clear();
    await change({'My car'});
    await change({});
    expect(did, ['car true', 'car false']);
  });

  test('carries on with a recent song, else plays something new', () async {
    saved[carAutoplayKey] = 'true';
    playedAgo(const Duration(hours: 5));
    await w.start();
    await change({'My car'});
    expect(did, ['car false', 'car true', 'resume']);
    await change({});
    did.clear();
    playedAgo(const Duration(hours: 7));
    await change({'My car'});
    expect(did, ['car true', 'fresh']);
  });

  test('nothing new to play: the last song', () async {
    saved[carAutoplayKey] = 'true';
    fresh = false;
    await w.start();
    await change({'My car'});
    expect(did, ['car false', 'car true', 'fresh', 'resume']);
  });

  test('never over other music, Serene itself, headphones or an old connection', () async {
    saved[carAutoplayKey] = 'true';
    here = {'My car'};
    await w.start(); // opened in the car: no start
    expect(did, ['car true']);
    await change({});
    other = true;
    await change({'My car'});
    await change({});
    other = false;
    playing = true;
    await change({'My car'});
    await change({'My car', 'Buds'});
    expect(did.where((d) => !d.startsWith('car')), isEmpty);
  });

  test('gone again before it settled: silence', () async {
    saved[carAutoplayKey] = 'true';
    w = CarWatch(w.host, settle: const Duration(milliseconds: 60), now: () => now);
    await w.start();
    await change({'My car'});
    await change({});
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(did, ['car false', 'car true', 'car false']);
  });

  test('keeps the names it saw, and a newly marked car counts at once', () async {
    await w.start();
    await change({'Buds'});
    await change({});
    expect(await w.names(), ['Buds']);
    expect(jsonDecode(saved[carSeenKey]!), ['Buds']);
    await change({'Buds'});
    saved[carDevicesKey] = '["Buds"]';
    expect(await w.inCar(), isTrue);
  });
}

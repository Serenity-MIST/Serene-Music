// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/dj_mix.dart';
import 'package:serene_music/core/player/player_prefs.dart';

const _s = Duration(seconds: 1);

MixPlan? plan({
  int seconds = 6,
  String? cur = 'a',
  String? next = 'b',
  Duration? dur = const Duration(seconds: 200),
  Duration? nextDur = const Duration(seconds: 180),
  bool one = false,
  bool stops = false,
  double? bpm,
  double? nextBpm,
}) => planMix(
  seconds: seconds,
  currentId: cur,
  nextId: next,
  duration: dur,
  nextDuration: nextDur,
  repeatOne: one,
  stopsAfterThis: stops,
  bpm: bpm,
  nextBpm: nextBpm,
);

class _Deck implements MixDeck {
  _Deck(this.now, {this.fails = false, this.slow = false});
  final Duration Function() now;
  final bool fails;
  final bool slow;
  Duration? started;
  double volume = -1, rate = 1;
  bool disposed = false;
  @override
  Future<void> prepare() async {
    if (fails) throw StateError('no');
    if (slow) await Future<void>.delayed(const Duration(seconds: 30));
  }

  @override
  Future<void> play() async => started = now();
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<void> setRate(double r) async => rate = r;
  @override
  Duration get position => started == null ? Duration.zero : now() - started!;
  @override
  Future<void> dispose() async => disposed = true;
}

class _Host implements MixHost {
  _Host(this.now);
  final Duration Function() now;
  Duration _base = Duration.zero, _at = Duration.zero;
  final fades = <double>[];
  final moves = <Duration>[];
  @override
  Duration get position => _base + (now() - _at);
  @override
  bool buffering = false;
  @override
  double get deckVolume => 0.8;
  void restart() {
    _base = Duration.zero;
    _at = now();
  }

  @override
  void setMixFade(double f) => fades.add(f);
  @override
  Future<void> moveTo(Duration p) async {
    moves.add(p);
    // The phone takes a moment to move.
    await Future<void>.delayed(const Duration(milliseconds: 120));
    _base = p;
    _at = now();
  }
}

void main() {
  test('never for these', () {
    expect(plan(), isNotNull);
    expect(plan(seconds: 0), isNull);
    expect(plan(one: true), isNull);
    expect(plan(stops: true), isNull);
    expect(plan(next: 'a'), isNull);
    expect(plan(next: null), isNull);
    expect(plan(dur: null), isNull);
    expect(plan(nextDur: null), isNull);
    expect(plan(dur: _s * 59), isNull);
    expect(plan(nextDur: _s * 59), isNull);
  });

  test('begins the chosen seconds before the end', () {
    expect(plan()!.startAt, _s * 194);
    expect(plan(seconds: 99)!.length, _s * 12);
  });

  test('tempo is matched within 6 % only, half and double time count', () {
    expect(tempoRate(120, 118), closeTo(1.0169, 0.001));
    expect(tempoRate(120, 60), 1);
    expect(tempoRate(61, 120), closeTo(1.0167, 0.001));
    expect(tempoRate(120, 100), 1);
    expect(tempoRate(null, 100), 1);
    expect(tempoRate(0, 100), 1);
  });

  test('volumes and speed end exactly where they should', () {
    expect(mixVolumes(0), (out: 1.0, into: 0.0));
    expect(mixVolumes(1), (out: 0.0, into: 1.0));
    expect(easedRate(1.05, 1), 1);
  });

  test('the setting: off unless 4 to 12', () {
    expect(parseDjMix(null), 0);
    expect(parseDjMix('0'), 0);
    expect(parseDjMix('"off"'), 0);
    expect(parseDjMix('8'), 8);
    expect(parseDjMix('30'), 12);
  });

  void run(void Function(FakeAsync a, _Host h, List<_Deck> decks, DjMixer m, List<String> log) f, {bool fails = false, bool slow = false}) {
    fakeAsync((a) {
      Duration now() => a.elapsed;
      final h = _Host(now);
      final decks = <_Deck>[];
      final log = <String>[];
      final m = DjMixer(
        host: h,
        newDeck: () {
          final d = _Deck(now, fails: fails, slow: slow);
          decks.add(d);
          return d;
        },
        log: log.add,
      );
      f(a, h, decks, m, log);
    });
  }

  test('does nothing at all without a plan', () {
    run((a, h, decks, m, log) {
      for (var i = 0; i < 200; i++) {
        m.onPosition(_s * i, null);
      }
      m.onAdvanced();
      a.elapse(_s * 10);
      expect(decks, isEmpty);
      expect(h.fades, isEmpty);
      expect(h.moves, isEmpty);
      expect(log, isEmpty);
    });
  });

  test('a whole blend ends on the main player at full volume', () {
    run((a, h, decks, m, log) {
      final p = plan(bpm: 120, nextBpm: 118);
      m.onPosition(_s * 190, p);
      a.elapse(_s);
      m.onPosition(_s * 194, p);
      a.elapse(_s * 6);
      expect(h.fades.last, closeTo(0, 0.01));
      expect(decks.single.volume, closeTo(0.8, 0.01));
      h.restart();
      m.onAdvanced();
      a.elapse(_s * 8);
      expect(m.active, isFalse);
      expect(h.fades.last, 1);
      expect(decks.single.disposed, isTrue);
      expect(decks.single.rate, 1);
      expect((h.position - decks.single.position).abs(), lessThan(const Duration(milliseconds: 60)));
      expect(log.last, '[dj] blended');
    });
  });

  test('a pause in the blend drops the deck and the volume is back', () {
    run((a, h, decks, m, log) {
      m.onPosition(_s * 190, plan());
      a.elapse(_s);
      m.onPosition(_s * 194, plan());
      a.elapse(_s * 3);
      m.abort('paused');
      a.elapse(_s);
      expect(decks.single.disposed, isTrue);
      expect(h.fades.last, 1);
      expect(h.moves, isEmpty);
    });
  });

  test('a pause after the change keeps the listener\'s place, a seek does not', () {
    for (final keep in [true, false]) {
      run((a, h, decks, m, log) {
        m.onPosition(_s * 190, plan());
        a.elapse(_s);
        m.onPosition(_s * 194, plan());
        a.elapse(_s * 6);
        h.restart();
        m.onAdvanced();
        m.abort('x', keepPlace: keep);
        a.elapse(_s);
        expect(h.moves, hasLength(keep ? 1 : 0));
      });
    }
  });

  test('a deck that fails is tried once, one that is slow is dropped', () {
    run(fails: true, (a, h, decks, m, log) {
      for (var i = 0; i < 20; i++) {
        m.onPosition(const Duration(seconds: 190) + const Duration(milliseconds: 100) * i, plan());
        a.elapse(const Duration(milliseconds: 100));
      }
      expect(decks, hasLength(1));
      expect(m.active, isFalse);
    });
    run(slow: true, (a, h, decks, m, log) {
      m.onPosition(_s * 190, plan());
      a.elapse(_s * 4);
      m.onPosition(_s * 194, plan());
      expect(m.active, isFalse);
      expect(decks.single.disposed, isTrue);
      expect(h.fades.last, 1);
    });
  });

  test('a new next song before the change stops it, after it does not', () {
    run((a, h, decks, m, log) {
      m.onPosition(_s * 190, plan());
      a.elapse(_s);
      m.onNextChanged();
      expect(m.active, isFalse);
      m.onPosition(_s * 190, plan());
      a.elapse(_s);
      m.onPosition(_s * 194, plan());
      a.elapse(_s * 6);
      h.restart();
      m.onAdvanced();
      m.onNextChanged();
      expect(m.active, isTrue);
    });
  });
}

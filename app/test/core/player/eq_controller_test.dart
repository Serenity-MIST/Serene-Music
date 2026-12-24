import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/eq_controller.dart';

class _Calls implements EqCalls {
  final did = <String>[];
  int id = 7;
  bool ok = true;
  @override
  bool get available => true;
  @override
  Future<int> session() async => id;
  @override
  Future<Map<Object?, Object?>?> info() async => {
    'bandsHz': [60, 230, 910, 3600, 14000],
    'minDb': -5.0,
    'maxDb': 5.0,
  };
  @override
  Future<bool> apply(bool enabled, List<double> gains) async {
    did.add('$enabled $gains');
    return ok;
  }
}

class _Out implements EqOutput {
  final used = <int>[];
  @override
  Future<bool> useSession(int s) async {
    used.add(s);
    return true;
  }
}

void main() {
  late _Calls calls;
  late _Out out;
  late Map<String, String> saved;
  late EqController eq;
  setUp(() {
    calls = _Calls();
    out = _Out();
    saved = {};
    eq = EqController(out, calls: calls, read: (k) async => saved[k], write: (k, v) async => saved[k] = v, log: (_) {});
  });

  test('off (the default): the player is not touched at start', () async {
    await eq.start();
    saved['eq_enabled'] = 'false';
    await eq.start();
    expect(out.used, isEmpty);
    expect(calls.did, isEmpty);
  });

  test('on: the saved bands are back before the first song', () async {
    saved.addAll({'eq_enabled': 'true', 'eq_bands': '[1,2.5,0]'});
    await eq.start();
    expect(out.used, [7]);
    expect(calls.did, ['true [1.0, 2.5, 0.0]']);
  });

  test('apply saves and sets; off leaves the output alone', () async {
    await eq.apply(enabled: true, preset: 'Flat', gains: [0, 0]);
    expect(saved, {'eq_enabled': 'true', 'eq_preset': '"Flat"', 'eq_bands': '[0.0,0.0]'});
    await eq.apply(enabled: false, gains: [0, 0]);
    expect(out.used, [7]);
    expect(calls.did.last, 'false []');
    expect(saved['eq_enabled'], 'false');
  });

  test('a phone without one says so, and start stays quiet', () async {
    calls.id = 0;
    await expectLater(eq.apply(enabled: true, gains: [0]), throwsStateError);
    saved['eq_enabled'] = 'true';
    await eq.start();
    expect(calls.did, isEmpty);
  });

  test('presets fit the phone\'s bands and limits', () async {
    final i = await eq.info();
    for (final p in i.presets.values) {
      expect(p, hasLength(5));
      expect(p.every((g) => g >= -5 && g <= 5), isTrue);
    }
    expect(i.presets['Flat'], everyElement(0));
    expect(i.presets['More bass']!.first, 5);
  });

  test('which mpv errors are about the way out', () {
    expect(isAudioOutputError('Could not open/initialize audio device -> no sound.'), isTrue);
    expect(isAudioOutputError('Failed to open https://x'), isFalse);
  });
}

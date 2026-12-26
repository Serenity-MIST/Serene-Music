import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/volume_log.dart';

void main() {
  testWidgets('a change says from what, to what, where and why', (t) async {
    final lines = <String>[];
    final v = VolumeLog(lines.add);
    v.note(1, {'fade': 1, "another app's sound": 1}, 0);
    v.note(1, {'fade': 1, "another app's sound": 1}, 5);
    v.note(0.55, {'fade': 1, "another app's sound": 0.55}, 83);
    await t.pump(const Duration(milliseconds: 500));
    expect(lines, [
      '[volume] starts at 100% (0.0 dB)',
      "[volume] 100% (0.0 dB) → 55% (-15.6 dB) at 83 s, because of: another app's sound",
    ]);
  });

  testWidgets('a pause fade is one line, though it ends where it began', (t) async {
    final lines = <String>[];
    final v = VolumeLog(lines.add)..note(1, {'fade': 1}, 0);
    for (final f in [0.7, 0.3, 0.0, 1.0]) {
      v.note(f, {'fade': f}, 9);
      await t.pump(const Duration(milliseconds: 20));
    }
    await t.pump(const Duration(milliseconds: 500));
    expect(lines.skip(1), ['[volume] 100% (0.0 dB) → 100% (0.0 dB) (down to silent in between) at 9 s, because of: fade']);
  });

  testWidgets('a long fade says how far it is on the way', (t) async {
    final lines = <String>[];
    final v = VolumeLog(lines.add)..note(1, {'sleep': 1}, 0);
    for (var i = 1; i <= 100; i++) {
      v.note(1 - i / 200, {'sleep': 1 - i / 200}, i ~/ 4);
      await t.pump(const Duration(milliseconds: 250));
    }
    await t.pump(const Duration(milliseconds: 500));
    expect(lines.length, 4);
    expect(lines.last, contains('→ 50%'));
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/focus_policy.dart';

void main() {
  test('one car press sent twice counts once, a real double press twice', () {
    final e = ClickEcho();
    final t = DateTime(2026, 12, 24, 12, 13, 55, 289);
    expect(e.isEcho(t), isFalse);
    expect(e.isEcho(t.add(const Duration(milliseconds: 7))), isTrue);
    expect(e.isEcho(t.add(const Duration(milliseconds: 250))), isFalse);
  });
}

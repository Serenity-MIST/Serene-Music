import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  test('slow frames: two slow windows in a row, never a short stutter', () {
    const ok = Duration(milliseconds: 9), slow = Duration(milliseconds: 60);
    final a = SlowFrames();
    expect(a.add(List.filled(90, slow)), isFalse);
    expect(a.add(List.filled(90, ok)), isFalse);
    expect(a.add(List.filled(90, slow)), isFalse);
    expect(a.add(List.filled(90, slow)), isTrue);
  });
}

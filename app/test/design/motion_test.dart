import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  test('SereneMotion tokens are pinned', () {
    expect(SereneMotion.colour, const Duration(milliseconds: 800));
    expect(SereneMotion.fast, const Duration(milliseconds: 100));
    expect(SereneMotion.short, const Duration(milliseconds: 200));
    expect(SereneMotion.medium, const Duration(milliseconds: 300));
    expect(SereneMotion.long, const Duration(milliseconds: 450));
    expect(SereneMotion.enter, SereneMotion.expoOut);
    expect(SereneMotion.leave, SereneMotion.power3In);
    expect(SereneMotion.move, SereneMotion.power2InOut);
    expect(SereneMotion.leaveFor(const Duration(milliseconds: 600)), const Duration(milliseconds: 400));
    expect(SereneMotion.springMove.stiffness, 380);
    expect(SereneMotion.springMove.damping, closeTo(0.9 * 2 * 19.4936, 0.01));
    expect(SereneMotion.springEffect.stiffness, 1600);
    expect(SereneMotion.springEffect.damping, 80);
    expect(SereneMotion.springEffect.mass, 1);
  });
}

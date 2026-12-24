import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  test('only wide windows become an upright phone', () {
    expect(SereneFit.appWidth(const Size(360, 800)), 360);
    expect(SereneFit.appWidth(const Size(411, 400)), 411); // split screen
    expect(SereneFit.appWidth(const Size(800, 1280)), 800); // tablet standing up
    expect(SereneFit.appWidth(const Size(1366, 720)), 360); // BlueStacks lying down
    expect(SereneFit.appWidth(const Size(853, 480)), 320);
  });

  testWidgets('the app sits upright in the middle of a wide window', (t) async {
    t.view.physicalSize = const Size(1366, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => SereneFit(child: child!),
      home: GestureDetector(onTap: () => taps++, child: const ColoredBox(key: Key('app'), color: Colors.white)),
    ));
    final r = t.getRect(find.byKey(const Key('app')));
    expect(r.width, closeTo(360, 0.5));
    expect(r.height, closeTo(720, 0.5));
    expect(r.center.dx, closeTo(683, 0.5));
    await t.tapAt(const Offset(683, 700));
    expect(taps, 1);
  });
}

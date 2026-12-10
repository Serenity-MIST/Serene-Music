// Round 2: the PageHeader back button is a 48 real dp touch area with a 40 dp drawn circle (U8, fix #21).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

/// Laid-out size of the header (in layout dp): 400 dp wide (SereneFit), as high as the 48 real dp button.
final _headerBefore = Size(400, 48 / 0.9);

Future<void> _pump(WidgetTester t, VoidCallback onBack) async {
  t.view.physicalSize = const Size(360, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    builder: (c, child) => SereneFit(child: child!),
    home: Align(
      alignment: Alignment.topLeft,
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 100), child: PageHeader(title: 'Settings', onBack: onBack)),
    ),
  ));
}

void main() {
  testWidgets('back button: the whole 48 dp circle goes back, taps well outside do not', (t) async {
    var backs = 0;
    await _pump(t, () => backs++);
    final r = t.getRect(find.byType(IconCircleButton));
    expect(r.width, closeTo(48, 0.01)); // 48 dp touch area on a 360 dp phone
    final c = r.center;
    final taps = [
      Offset(r.left + 6, c.dy),
      Offset(r.right - 6, c.dy),
      Offset(c.dx, r.top + 6),
      Offset(c.dx, r.bottom - 6),
      c,
    ];
    for (final p in taps) {
      final b0 = backs;
      await t.tapAt(p);
      await t.pump();
      expect(backs, b0 + 1, reason: 'tap at $p (circle $r)');
    }
    expect(backs, taps.length);
    // Outside the circle it is not a back tap.
    await t.tapAt(Offset(r.left - 8, c.dy));
    await t.tapAt(Offset(c.dx, r.top - 8));
    expect(backs, taps.length);
  });

  testWidgets('back button: header size, circle and title do not move', (t) async {
    await _pump(t, () {});
    final size = t.getSize(find.byType(PageHeader));
    expect(size.width, closeTo(_headerBefore.width, 0.01));
    expect(size.height, closeTo(_headerBefore.height, 0.01));
    final btn = t.getRect(find.byType(IconCircleButton));
    expect(btn.width, closeTo(48, 0.01));
    expect(btn.height, closeTo(48, 0.01));
    // The drawn circle is 40 real dp, centred in it.
    final drawn = t.getRect(find.descendant(of: find.byType(IconCircleButton), matching: find.byWidgetPredicate((w) => w is Container && w.decoration is ShapeDecoration)).first);
    expect(drawn.width, closeTo(40, 0.01));
    expect(drawn.center.dx, closeTo(btn.center.dx, 0.01));
    // Circle sits at the gutter, the title 12 dp after it.
    expect(btn.left, closeTo(SereneSpace.gutter * 0.9, 0.01));
    final title = t.getTopLeft(find.text('Settings'));
    expect(title.dx, closeTo((SereneSpace.gutter + 48 / 0.9 + 12 / 0.9) * 0.9, 0.01));
  });
}

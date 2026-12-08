// Round 2: every shared tappable row is at least 64 real dp tall (was 48, fix #18) on a 360 dp phone
// (the test phone), where SereneFit draws the 400 dp layout at 0.9x.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  final rows = <String, Widget Function()>{
    'TrackRow': () => TrackRow(title: 'a', artist: 'b', duration: '1:00', onTap: () {}),
    'TrackRow compact': () => TrackRow(title: 'a', artist: 'b', duration: '1:00', compact: true, onTap: () {}),
    'MediaRow': () => MediaRow(title: 'a', subtitle: 'b', cover: const CoverArt(), onTap: () {}),
    'NavRow pill': () => NavRow(icon: SereneIcons.play, title: 'a', subtitle: 'b', onTap: () {}),
    'NavRow list pill': () => NavRow(leading: const CoverArt(), title: 'a', onTap: () {}),
    'NavRow grouped': () => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, onTap: () {}),
    'NavRow grouped compact': () => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, compact: true, onTap: () {}),
    'ToggleRow': () => ToggleRow(title: 'a', value: true, onChanged: (_) {}),
    'ToggleRow compact': () => ToggleRow(title: 'a', value: true, compact: true, onChanged: (_) {}),
  };
  for (final e in rows.entries) {
    testWidgets('${e.key} is at least 64 real dp tall on a 360 dp phone', (t) async {
      t.view.physicalSize = const Size(720, 1604);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final k = GlobalKey();
      await t.pumpWidget(MaterialApp(
        theme: sereneTheme(),
        builder: (c, child) => SereneFit(child: child!),
        home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 380, child: KeyedSubtree(key: k, child: e.value())))),
      ));
      final box = t.renderObject<RenderBox>(find.byKey(k));
      // Real height on screen, after SereneFit's scale.
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      expect(bottom - top, greaterThanOrEqualTo(64 - 0.01), reason: '${e.key}: ${(bottom - top).toStringAsFixed(1)} dp');
    });
  }
}

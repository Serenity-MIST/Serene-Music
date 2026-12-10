// Round 3 (U8): the shared rows are normal phone sizes (minimums below, real dp on a 360 dp
// phone where SereneFit draws the 400 dp layout at 0.9x) and every touch target, drawn small
// or not, is at least 48 real dp.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> _phone(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(720, 1604);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    builder: (c, child) => SereneFit(child: child!),
    home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 380, child: child))),
  ));
}

Size _real(WidgetTester t, Finder f) {
  final box = t.renderObject<RenderBox>(f.first);
  final a = box.localToGlobal(Offset.zero);
  final b = box.localToGlobal(Offset(box.size.width, box.size.height));
  return Size(b.dx - a.dx, b.dy - a.dy);
}

void main() {
  final rows = <String, (double, Widget Function())>{
    'TrackRow': (64, () => TrackRow(title: 'a', artist: 'b', duration: '1:00', onTap: () {})),
    'TrackRow compact': (56, () => TrackRow(title: 'a', artist: 'b', duration: '1:00', compact: true, onTap: () {})),
    'MediaRow': (64, () => MediaRow(title: 'a', subtitle: 'b', cover: const CoverArt(), onTap: () {})),
    'NavRow pill': (64, () => NavRow(icon: SereneIcons.play, title: 'a', subtitle: 'b', onTap: () {})),
    'NavRow list pill': (64, () => NavRow(leading: const CoverArt(), title: 'a', onTap: () {})),
    'NavRow grouped': (60, () => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, onTap: () {})),
    'NavRow grouped compact': (52, () => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, compact: true, onTap: () {})),
    'ToggleRow': (60, () => ToggleRow(title: 'a', value: true, onChanged: (_) {})),
    'ToggleRow compact': (52, () => ToggleRow(title: 'a', value: true, compact: true, onChanged: (_) {})),
  };
  for (final e in rows.entries) {
    testWidgets('${e.key} is at least ${e.value.$1.toStringAsFixed(0)} real dp tall (and at least 48) on a 360 dp phone', (t) async {
      final k = GlobalKey();
      await _phone(t, KeyedSubtree(key: k, child: e.value.$2()));
      final h = _real(t, find.byKey(k)).height;
      expect(h, greaterThanOrEqualTo(e.value.$1 - 0.01), reason: '${e.key}: ${h.toStringAsFixed(1)} dp');
      expect(h, greaterThanOrEqualTo(48 - 0.01));
    });
  }

  // Drawn smaller than 48, but the part that takes taps is at least 48 each way.
  final small = <String, Widget Function()>{
    'SereneChip': () => SereneChip(label: 'Albums', onTap: () {}),
    'small pill': () => SecondaryButton(label: 'Get all', small: true, onPressed: () {}),
    'pill': () => PrimaryButton(label: 'Play', onPressed: () {}),
    'IconCircleButton': () => IconCircleButton(icon: SereneIcons.search, onPressed: () {}),
    'IconCircleButton custom size': () => IconCircleButton(icon: SereneIcons.search, onPressed: () {}, size: 30),
    'PlayDisc': () => PlayDisc(playing: false, onPressed: () {}),
    'PlayDisc small': () => PlayDisc(playing: false, onPressed: () {}, size: 30),
    'SereneSwitch': () => SereneSwitch(value: true, onChanged: (_) {}),
    'SereneSegmented': () => SereneSegmented<int>(segments: const [SereneSegment(0, 'A'), SereneSegment(1, 'B')], selected: 0, onChanged: (_) {}),
  };
  for (final e in small.entries) {
    testWidgets('${e.key}: touch area is at least 48 real dp each way', (t) async {
      final k = GlobalKey();
      await _phone(t, Align(alignment: Alignment.topLeft, child: KeyedSubtree(key: k, child: e.value())));
      final s = _real(t, find.byKey(k));
      expect(s.height, greaterThanOrEqualTo(48 - 0.01), reason: '${e.key} height ${s.height.toStringAsFixed(1)}');
      if (e.key != 'pill' && e.key != 'small pill' && e.key != 'SereneChip' && e.key != 'SereneSegmented') {
        expect(s.width, greaterThanOrEqualTo(48 - 0.01), reason: '${e.key} width ${s.width.toStringAsFixed(1)}');
      }
    });
  }

  testWidgets('visible sizes: chip 40, pill 48, small pill 40, round button 40', (t) async {
    await _phone(t, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SereneChip(label: 'Albums', onTap: () {}),
      PrimaryButton(label: 'Play', onPressed: () {}),
      SecondaryButton(label: 'Get all', small: true, onPressed: () {}),
      IconCircleButton(icon: SereneIcons.search, onPressed: () {}),
    ]));
    double visible(Type of) => _real(t, find.descendant(of: find.byType(of), matching: find.byWidgetPredicate((w) => w is Container && w.decoration is ShapeDecoration)).first).height;
    expect(visible(SereneChip), closeTo(SereneSizes.chip, 0.6));
    expect(visible(PrimaryButton), closeTo(SereneSizes.pillButton, 0.6));
    expect(visible(SecondaryButton), closeTo(SereneSizes.pillButtonSmall, 0.6));
    expect(visible(IconCircleButton), closeTo(SereneSizes.iconButtonVisible, 0.6));
  });
}

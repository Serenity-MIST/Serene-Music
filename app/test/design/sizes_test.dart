// Round 2 "big controls": real-dp sizes on a 360 dp phone (SereneFit scale 0.9), and no
// overflow at 1.3 and 1.5 text scale.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> _pump(WidgetTester t, Widget child, {double textScale = 1, double width = 372}) async {
  t.view.physicalSize = const Size(720, 1604);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    builder: (c, w) => MediaQuery(
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
      child: SereneFit(child: w!),
    ),
    home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: width, child: child))),
  ));
  await t.pump(const Duration(milliseconds: 50));
}

/// Real (on-screen) size of a widget after SereneFit's scale.
Size _real(WidgetTester t, Finder f) {
  final box = t.renderObject<RenderBox>(f.first);
  final a = box.localToGlobal(Offset.zero);
  final b = box.localToGlobal(Offset(box.size.width, box.size.height));
  return Size(b.dx - a.dx, b.dy - a.dy);
}

void main() {
  final cases = <String, (Widget Function(), double, Finder Function())>{
    'PrimaryButton': (() => PrimaryButton(label: 'Play', onPressed: () {}), 56, () => find.byType(PrimaryButton)),
    'SecondaryButton': (() => SecondaryButton(label: 'Shuffle', icon: SereneIcons.shuffle, onPressed: () {}), 56, () => find.byType(SecondaryButton)),
    'small pill': (() => PrimaryButton(label: 'Get all', small: true, onPressed: () {}), 48, () => find.byType(PrimaryButton)),
    'SereneChip': (() => SereneChip(label: 'Albums', selected: true, onTap: () {}), 48, () => find.byType(SereneChip)),
    'ChipRow': (() => ChipRow(labels: const ['All', 'Mixes', 'Albums'], selected: 0, onSelected: (_) {}), 48, () => find.byType(ChipRow)),
    'IconCircleButton': (() => IconCircleButton(icon: SereneIcons.search, onPressed: () {}), 48, () => find.byType(IconCircleButton)),
    'MediaRow': (() => MediaRow(title: 'a', subtitle: 'b', cover: const CoverArt(), onTap: () {}), 64, () => find.byType(MediaRow)),
    'MediaRow compact': (() => MediaRow(title: 'a', subtitle: 'b', cover: const CoverArt(), compact: true, onTap: () {}), 64, () => find.byType(MediaRow)),
    'TrackRow': (() => TrackRow(title: 'a', artist: 'b', duration: '1:00', onMore: () {}, onTap: () {}), 64, () => find.byType(TrackRow)),
    'TrackRow compact': (() => TrackRow(title: 'a', artist: 'b', duration: '1:00', compact: true, onTap: () {}), 64, () => find.byType(TrackRow)),
    'ToggleRow': (() => ToggleRow(title: 'a', value: true, onChanged: (_) {}), 64, () => find.byType(ToggleRow)),
    'ToggleRow compact': (() => ToggleRow(title: 'a', value: true, compact: true, onChanged: (_) {}), 64, () => find.byType(ToggleRow)),
    'NavRow grouped': (() => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, onTap: () {}), 64, () => find.byType(NavRow)),
    'NavRow grouped compact': (() => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, compact: true, onTap: () {}), 64, () => find.byType(NavRow)),
    'NavRow pill': (() => NavRow(icon: SereneIcons.play, title: 'a', subtitle: 'b', onTap: () {}), 64, () => find.byType(NavRow)),
    'NavRow list pill': (() => NavRow(leading: const CoverArt(), title: 'a', onTap: () {}), 64, () => find.byType(NavRow)),
    'MiniPlayer': (() => const MiniPlayer(title: 'Song', artist: 'Artist', progress: 0.3), 64, () => find.byType(MiniPlayer)),
    'SereneNavBar': (() => SereneNavBar(index: 0, onChanged: (_) {}), 64, () => find.byType(SereneNavBar)),
  };

  for (final e in cases.entries) {
    testWidgets('${e.key} is at least ${e.value.$2} real dp tall on a 360 dp phone', (t) async {
      await _pump(t, e.value.$1());
      final h = _real(t, e.value.$3()).height;
      expect(h, greaterThanOrEqualTo(e.value.$2 - 0.01), reason: '${e.key}: ${h.toStringAsFixed(1)} dp');
    });
    for (final scale in const [1.3, 1.5]) {
      testWidgets('${e.key} does not overflow at text scale $scale', (t) async {
        await _pump(t, e.value.$1(), textScale: scale);
        expect(t.takeException(), isNull);
        expect(_real(t, e.value.$3()).height, greaterThanOrEqualTo(e.value.$2 - 0.01));
      });
    }
  }

  testWidgets('ChipRow chips are at least 48 real dp too', (t) async {
    await _pump(t, ChipRow(labels: const ['All', 'Mixes'], selected: 0, onSelected: (_) {}));
    expect(_real(t, find.byType(SereneChip)).height, greaterThanOrEqualTo(47.99));
  });

  testWidgets('IconCircleButton glyph is at least 24 real dp', (t) async {
    await _pump(t, IconCircleButton(icon: SereneIcons.search, onPressed: () {}));
    final box = _real(t, find.descendant(of: find.byType(IconCircleButton), matching: find.byType(SereneIcon)));
    expect(box.width, greaterThanOrEqualTo(23.99));
    expect(_real(t, find.byType(IconCircleButton)).width, greaterThanOrEqualTo(47.99));
  });

  testWidgets('PlayDisc is large by default', (t) async {
    await _pump(t, PlayDisc(playing: false, onPressed: () {}));
    expect(_real(t, find.byType(PlayDisc)).width, greaterThanOrEqualTo(55.99));
  });

  testWidgets('text sizes on the 360 dp phone: row 17, meta 14, button 17+', (t) async {
    expect(SereneType.row.fontSize! * 0.9, closeTo(17, 0.4));
    expect(SereneType.meta.fontSize! * 0.9, closeTo(14, 0.4));
    expect(SereneType.chip.fontSize! * 0.9, inInclusiveRange(15, 16.2));
    expect(SereneType.button.fontSize! * 0.9, inInclusiveRange(17, 18.2));
  });
}

// Round 3 (U8) normal sizes: real-dp sizes on a 360 dp phone (SereneFit scale 0.9), and no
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
    'PrimaryButton': (() => PrimaryButton(label: 'Play', onPressed: () {}), 48, () => find.byType(PrimaryButton)),
    'SecondaryButton': (() => SecondaryButton(label: 'Shuffle', icon: SereneIcons.shuffle, onPressed: () {}), 48, () => find.byType(SecondaryButton)),
    'small pill': (() => PrimaryButton(label: 'Get all', small: true, onPressed: () {}), 48, () => find.byType(PrimaryButton)),
    'SereneChip': (() => SereneChip(label: 'Albums', selected: true, onTap: () {}), 48, () => find.byType(SereneChip)),
    'ChipRow': (() => ChipRow(labels: const ['All', 'Mixes', 'Albums'], selected: 0, onSelected: (_) {}), 48, () => find.byType(ChipRow)),
    'IconCircleButton': (() => IconCircleButton(icon: SereneIcons.search, onPressed: () {}), 48, () => find.byType(IconCircleButton)),
    'MediaRow': (() => MediaRow(title: 'a', subtitle: 'b', cover: const CoverArt(), onTap: () {}), 64, () => find.byType(MediaRow)),
    'MediaRow compact': (() => MediaRow(title: 'a', subtitle: 'b', cover: const CoverArt(), compact: true, onTap: () {}), 56, () => find.byType(MediaRow)),
    'TrackRow': (() => TrackRow(title: 'a', artist: 'b', duration: '1:00', onMore: () {}, onTap: () {}), 64, () => find.byType(TrackRow)),
    'TrackRow compact': (() => TrackRow(title: 'a', artist: 'b', duration: '1:00', compact: true, onTap: () {}), 56, () => find.byType(TrackRow)),
    'ToggleRow': (() => ToggleRow(title: 'a', value: true, onChanged: (_) {}), 60, () => find.byType(ToggleRow)),
    'ToggleRow compact': (() => ToggleRow(title: 'a', value: true, compact: true, onChanged: (_) {}), 52, () => find.byType(ToggleRow)),
    'NavRow grouped': (() => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, onTap: () {}), 60, () => find.byType(NavRow)),
    'NavRow grouped compact': (() => NavRow(icon: SereneIcons.play, title: 'a', grouped: true, compact: true, onTap: () {}), 52, () => find.byType(NavRow)),
    'NavRow pill': (() => NavRow(icon: SereneIcons.play, title: 'a', subtitle: 'b', onTap: () {}), 64, () => find.byType(NavRow)),
    'NavRow list pill': (() => NavRow(leading: const CoverArt(), title: 'a', onTap: () {}), 64, () => find.byType(NavRow)),
    'MiniPlayer': (() => const MiniPlayer(title: 'Song', artist: 'Artist', progress: 0.3), 64, () => find.byType(MiniPlayer)),
    'SereneNavBar': (() => SereneNavBar(index: 0, onChanged: (_) {}), 60, () => find.byType(SereneNavBar)),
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

  /// The drawn (visible) shape inside a pressable: the Container with the fill.
  Finder drawn(Type of) => find.descendant(of: find.byType(of), matching: find.byWidgetPredicate((w) => w is Container && w.decoration is ShapeDecoration)).first;

  testWidgets('ChipRow chips have a 48 real dp touch area and a 40 dp visible chip', (t) async {
    await _pump(t, ChipRow(labels: const ['All', 'Mixes'], selected: 0, onSelected: (_) {}));
    expect(_real(t, find.byType(SereneChip)).height, greaterThanOrEqualTo(47.99));
    expect(_real(t, drawn(SereneChip)).height, closeTo(40, 0.6));
  });

  testWidgets('chip: visible 40, touch 48; pill: visible 48; small pill: visible 40, touch 48', (t) async {
    await _pump(t, Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SereneChip(label: 'Albums', onTap: () {}),
      PrimaryButton(label: 'Play', onPressed: () {}),
      SecondaryButton(label: 'Get all', small: true, onPressed: () {}),
    ]));
    expect(_real(t, find.byType(SereneChip)).height, closeTo(48, 0.01));
    expect(_real(t, drawn(SereneChip)).height, closeTo(40, 0.6));
    expect(_real(t, drawn(PrimaryButton)).height, closeTo(48, 0.6));
    expect(_real(t, find.byType(PrimaryButton)).height, greaterThanOrEqualTo(47.99));
    expect(_real(t, find.byType(SecondaryButton)).height, greaterThanOrEqualTo(47.99));
    expect(_real(t, drawn(SecondaryButton)).height, closeTo(40, 0.6));
  });

  testWidgets('the invisible touch area of a small chip takes taps above and below it', (t) async {
    var taps = 0;
    await _pump(t, Align(alignment: Alignment.topLeft, child: SereneChip(label: 'Albums', onTap: () => taps++)));
    final touch = t.getRect(find.byType(SereneChip));
    final vis = t.getRect(drawn(SereneChip));
    expect(touch.height, greaterThanOrEqualTo(vis.height + 7.9));
    await t.tapAt(Offset(vis.center.dx, touch.top + 2));
    await t.tapAt(Offset(vis.center.dx, touch.bottom - 2));
    expect(taps, 2);
  });

  testWidgets('IconCircleButton: 40 dp drawn circle, 22 dp glyph, 48 dp touch area', (t) async {
    await _pump(t, IconCircleButton(icon: SereneIcons.search, onPressed: () {}));
    final box = _real(t, find.descendant(of: find.byType(IconCircleButton), matching: find.byType(SereneIcon)));
    expect(box.width, closeTo(22, 0.3));
    expect(_real(t, find.byType(IconCircleButton)).width, greaterThanOrEqualTo(47.99));
    expect(_real(t, find.byType(IconCircleButton)).height, greaterThanOrEqualTo(47.99));
    expect(_real(t, drawn(IconCircleButton)).width, closeTo(40, 0.6));
  });

  testWidgets('PlayDisc is 48 real dp by default', (t) async {
    await _pump(t, Align(alignment: Alignment.topLeft, child: PlayDisc(playing: false, onPressed: () {})));
    expect(_real(t, find.byType(PlayDisc)).width, closeTo(48, 0.6));
  });

  testWidgets('text sizes on the 360 dp phone: row 16, meta 13.3, chip 14.3, button 16', (t) async {
    expect(SereneType.row.fontSize! * 0.9, closeTo(16, 0.1));
    expect(SereneType.rowStrong.fontSize! * 0.9, closeTo(16, 0.1));
    expect(SereneType.meta.fontSize! * 0.9, closeTo(13.3, 0.1));
    expect(SereneType.chip.fontSize! * 0.9, closeTo(14.3, 0.1));
    expect(SereneType.chipOn.fontSize! * 0.9, closeTo(14.3, 0.1));
    expect(SereneType.button.fontSize! * 0.9, closeTo(16, 0.1));
    expect(SereneType.buttonSmall.fontSize! * 0.9, closeTo(14.3, 0.1));
    expect(SereneType.field.fontSize! * 0.9, closeTo(15.3, 0.1));
    expect(SereneType.caption.fontSize! * 0.9, closeTo(12.3, 0.1));
    expect(SereneType.section.fontSize! * 0.9, closeTo(16.7, 0.1));
    // Untouched: hero, title, lyrics, nav label, tag.
    expect(SereneType.navLabel.fontSize! * 0.9, closeTo(12, 0.1));
  });
}

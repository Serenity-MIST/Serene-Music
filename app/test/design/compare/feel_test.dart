// Batch 2 step 1: the pieces that carry the motion and feel system, on one sheet.
// Switch (off, mid-travel, on), segmented control, slider held with its value pill,
// skeleton rows and a tile, the empty state, and the message pill with an action.
// Writes build/screens/compare/feel-pieces.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

final _boundary = GlobalKey();

class _Sheet extends StatefulWidget {
  const _Sheet({super.key});
  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  bool midOn = false;
  void flip() => setState(() => midOn = true);
  int seg = 1;
  double volume = 0.62;

  @override
  Widget build(BuildContext context) {
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: Text(t, style: SereneType.caption),
        );
    return Scaffold(
      backgroundColor: SereneColors.ground,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 40, 20, 40),
        physics: const NeverScrollableScrollPhysics(),
        children: [
          Text('Feel pieces', style: SereneType.title),
          label('Switch: off, mid-travel (12 ms into the move), on'),
          Row(children: [
            SereneSwitch(value: false, onChanged: (_) {}),
            const SizedBox(width: 24),
            SereneSwitch(value: midOn, onChanged: (_) {}),
            const SizedBox(width: 24),
            SereneSwitch(value: true, onChanged: (_) {}),
          ]),
          label('Segmented choice (thumb slides 250 ms)'),
          SereneSegmented<int>(
            segments: const [SereneSegment(0, 'Week'), SereneSegment(1, 'Month'), SereneSegment(2, 'Year')],
            selected: seg,
            onChanged: (v) => setState(() => seg = v),
          ),
          label('Slider, held: the knob grows and a value pill shows'),
          const SizedBox(height: 36),
          SereneSlider(value: volume, onChanged: (v) => setState(() => volume = v)),
          label('Skeleton: one sweep for the whole group'),
          const SereneSkeleton(
            child: Column(children: [SereneSkeletonRow(), SereneSkeletonRow(trailing: true), SereneSkeletonTile()]),
          ),
          label('Empty state'),
          SizedBox(
            height: 300,
            child: SereneEmptyState(message: 'No downloads yet. Find something to keep.', actionLabel: 'Browse', onAction: () {}),
          ),
        ],
      ),
    );
  }
}

void main() {
  testWidgets('feel pieces compare sheet', (t) async {
    await loadSereneFonts();
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    final key = GlobalKey<_SheetState>();
    await t.pumpWidget(RepaintBoundary(key: _boundary, child: MaterialApp(debugShowCheckedModeBanner: false, theme: sereneTheme(), home: _Sheet(key: key))));
    // Fonts and icons decode on real async work; give them time, then settle the empty state.
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 100));
    }
    // Hold the slider so the knob is big and the pill shows.
    final slider = t.getRect(find.byType(SereneSlider));
    final g = await t.startGesture(Offset(slider.left + slider.width * 0.62, slider.center.dy));
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(-30, 0));
    await t.pump(const Duration(milliseconds: 200));
    // A message with an action.
    showSereneMessage(t.element(find.byType(Scaffold)), 'Added to Evening Calm', action: 'View', onAction: () {});
    await t.pump();
    await t.pump(const Duration(milliseconds: 260));
    // Flip the middle switch and catch it part-way.
    key.currentState!.flip();
    await t.pump();
    await t.pump(const Duration(milliseconds: 12));
    debugDisableShadows = false;
    final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    boundary.markNeedsPaint();
    await t.pump();
    final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 2.7)))!;
    debugDisableShadows = true;
    final png = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
    final file = File('$screensDir/compare/feel-pieces.png')..createSync(recursive: true);
    file.writeAsBytesSync(png!.buffer.asUint8List());
    await g.up();
    await t.pump(const Duration(milliseconds: 100));
    expect(file.lengthSync(), greaterThan(5000));
  });
}

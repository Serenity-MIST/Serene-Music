import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/covers.dart';

void main() {
  group('covers', () {
    for (final cover in SereneCover.values) {
      testWidgets('${cover.name} paints at 10, 96 and 760 px', (t) async {
        for (final s in [10.0, 96.0, 760.0]) {
          await t.pumpWidget(Directionality(
            textDirection: TextDirection.ltr,
            child: Center(child: SereneCoverArt(cover, size: s)),
          ));
          expect(t.takeException(), isNull);
        }
        expect(cover.tint, isNotNull);
        expect(cover.base, isNotNull);
      });
    }

    testWidgets('fills the parent when size is null', (t) async {
      await t.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: SizedBox(width: 80, height: 80, child: SereneCoverArt(SereneCover.bloom))),
      ));
      expect(t.getSize(find.byType(CustomPaint).last), const Size(80, 80));
    });

    testWidgets('renders the 3x3 specimen grid to PNG', (t) async {
      t.view.physicalSize = const Size(1960, 1960);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final key = GlobalKey();
      const order = [
        SereneCover.lowTide, SereneCover.lantern, SereneCover.north,
        SereneCover.bloom, SereneCover.dust, SereneCover.liked,
        SereneCover.ember, SereneCover.mist, SereneCover.artist,
      ];
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: const Color(0xFF0B0D10),
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: Wrap(
                spacing: 40,
                runSpacing: 40,
                children: [for (final c in order) SereneCoverArt(c, size: 600)],
              ),
            ),
          ),
        ),
      ));
      await t.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        expect([image.width, image.height], [1960, 1960]);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/screens/covers-flutter.png');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    });
  });
}

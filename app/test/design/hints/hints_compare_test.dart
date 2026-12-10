// Hints on a Now Playing-like mock (real MiniPlayer and TrackRow): the seek ring, the
// song row and the mini player, side by side. Writes build/screens/compare/hints-360.png
// (text 1.0x) and hints-1.3x.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class _RingPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    canvas.drawCircle(c, size.width / 2 - 6, Paint()..style = PaintingStyle.stroke..strokeWidth = 5..color = SereneColors.ink20);
    canvas.drawArc(Rect.fromCircle(center: c, radius: size.width / 2 - 6), -1.57, 2.4, false, Paint()..style = PaintingStyle.stroke..strokeWidth = 5..strokeCap = StrokeCap.round..color = SereneColors.amber);
    canvas.drawCircle(c, size.width / 2 - 40, Paint()..shader = const LinearGradient(colors: [Color(0xFF2B6F7A), Color(0xFF6B3E7A)]).createShader(Offset.zero & size));
  }

  @override
  bool shouldRepaint(_RingPainter old) => false;
}

Widget _screen() => Stack(children: [
      Positioned(
        top: 40,
        left: 0,
        right: 0,
        child: Column(children: [
          Text('Now playing', style: SereneType.meta),
          const SizedBox(height: 16),
          SereneHintTarget(
            id: 'np.seek',
            text: 'Drag around the ring to move through the song.',
            hitPoint: const Alignment(0, -0.95),
            child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}, child: SizedBox.square(dimension: 300, child: CustomPaint(painter: _RingPainter()))),
          ),
          const SizedBox(height: 16),
          Text('Low Tide', style: SereneType.title),
          Text('Ana', style: SereneType.meta),
        ]),
      ),
      Positioned(
        left: 0,
        right: 0,
        top: 520,
        child: SereneHintTarget(
          id: 'row.hold',
          text: 'Hold a song for its menu. Swipe right to queue, left to like.',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () {},
            child: TrackRow(title: 'Slow Water', artist: 'Mara Ellis', coverGradient: const LinearGradient(colors: [Color(0xFF0F4A55), Color(0xFF6B3E7A)]), duration: '3:42', onTap: () {}),
          ),
        ),
      ),
      Positioned(
        left: 12,
        right: 12,
        bottom: 12,
        child: SereneHintTarget(
          id: 'mini.swipe',
          text: 'Swipe sideways to change song. Swipe up to open. Drag from the cover to seek.',
          child: MiniPlayer(
            title: 'Low Tide',
            artist: 'Ana',
            cover: SereneCover.lowTide,
            tint: SereneColors.miniTint(SereneCover.lowTide.tint),
            progress: 0.4,
            playing: true,
            onPlayPause: () {},
            onTap: () {},
          ),
        ),
      ),
    ]);

void main() {
  for (final (file, scale) in [('hints-360.png', 1.0), ('hints-1.3x.png', 1.3)]) {
    testWidgets('hints strip $file', (t) async {
      await t.runAsync(loadSereneFonts);
      SereneHints.debugReset();
      SereneBoot.finished.value = true;
      t.view.physicalSize = const Size(720, 1600); // 360 x 800 dp at 2x
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      addTearDown(SereneHints.debugReset);
      final key = GlobalKey();
      const ids = ['np.seek', 'row.hold', 'mini.swipe'];
      final shots = <ui.Image>[];
      for (final show in ids) {
        await t.pumpWidget(const SizedBox());
        SereneHints.store = MemoryHintStore(seen: {...ids}..remove(show));
        await t.pumpWidget(RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: sereneTheme(),
            builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: SereneFit(child: w!)),
            home: Scaffold(backgroundColor: SereneColors.ground, body: _screen()),
          ),
        ));
        await t.pump();
        await t.pump(SereneHints.settle + const Duration(milliseconds: 100));
        await t.pump(const Duration(milliseconds: 30));
        await t.pump(const Duration(milliseconds: 500));
        expect(find.byKey(SereneHints.bubbleKey), findsOneWidget, reason: show);
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        shots.add((await t.runAsync(() => boundary.toImage(pixelRatio: 1)))!);
      }
      final w = shots.fold<int>(0, (a, i) => a + i.width) + 20 * (shots.length - 1);
      final h = shots.first.height;
      final png = await t.runAsync(() async {
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec);
        canvas.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF444444));
        var x = 0.0;
        for (final s in shots) {
          canvas.drawImage(s, Offset(x, 0), Paint());
          x += s.width + 20;
        }
        final img = await rec.endRecording().toImage(w, h);
        return img.toByteData(format: ui.ImageByteFormat.png);
      });
      File('$screensDir/compare/$file')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }
}

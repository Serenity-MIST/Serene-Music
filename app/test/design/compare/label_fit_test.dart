// Label-fit strip: every shared button, chip, segment, tag, pill, nav label and dialog button
// with long labels, at 360 dp wide, text scale 1.0 (left) and 1.3 (right).
//
// Writes build/screens/compare/label-fit-<phase>.png and label-fit-<phase>.txt, where the
// phase is "after" (default) or "before" (flutter test --dart-define=LABEL_FIT_PHASE=before,
// run against the old widgets). The "after" run also writes label-fit-before-after.png when
// the "before" picture exists.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';
import '../label_fit_items.dart';

const _phase = String.fromEnvironment('LABEL_FIT_PHASE', defaultValue: 'after');
const _scales = [1.0, 1.3];

String _kind(FitItem it) {
  final g = it.group;
  if (g.contains('Chip')) return 'chip';
  if (g.contains('Segment') || g.contains('ChoiceRow')) return 'segment';
  if (g.contains('Tag')) return 'tag';
  if (g.contains('TextButton')) return 'text link';
  if (g.contains('Nav')) return 'nav';
  if (g.contains('Dialog')) return 'dialog button';
  return 'pill';
}

Widget _caption(String s) => Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Inter', fontSize: 9, color: SereneColors.ink3, decoration: TextDecoration.none)),
    );

Widget _column(List<FitItem> items, double scale, double height, GlobalKey content) {
  return SizedBox(
    width: 360,
    child: MediaQuery(
      data: MediaQueryData(size: Size(360, height), textScaler: TextScaler.linear(scale)),
      child: SereneFit(
        child: Material(
          color: SereneColors.ground,
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              key: content,
              padding: const EdgeInsets.all(10),
              child: Wrap(spacing: 12, runSpacing: 12, children: [
                Padding(padding: const EdgeInsets.only(bottom: 4), child: SizedBox(width: 380, child: Text('text scale $scale', style: const TextStyle(fontFamily: 'Inter', fontSize: 14, fontWeight: FontWeight.w700, color: SereneColors.amber, decoration: TextDecoration.none)))),
                for (final it in items)
                  SizedBox(
                    width: it.cap + (it.tight ? 0 : 0),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [_caption(it.id), fitCell(it)]),
                  ),
              ]),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  return (await codec.getNextFrame()).image;
}

void main() {
  testWidgets('label fit strip ($_phase)', (t) async {
    await t.runAsync(loadSereneFonts);
    final items = fitItems();
    final report = StringBuffer('label fit, phase $_phase, 360 dp wide\n');
    final errors = <FlutterErrorDetails>[];
    final oldOnError = FlutterError.onError;
    FlutterError.onError = errors.add;
    final floorLines = <String>[];

    // 1. Each piece on its own: its size, and whether its text is cut off, wraps or overflows.
    for (final scale in _scales) {
      report.writeln('\n== text scale $scale ==');
      for (final it in items) {
        t.view.physicalSize = const Size(360, 1400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        errors.clear();
        SereneFitLabel.floorWarnings.clear();
        try {
          await t.pumpWidget(fitHarness(fitCell(it), scale: scale));
          await t.pump();
        final problems = <String>[];
        t.takeException();
        for (final e in errors) {
          problems.add('error: ${e.exceptionAsString().split('\n').first}');
        }
        for (final l in SereneFitLabel.floorWarnings.toSet()) {
            floorLines.add('$scale|${it.real ? 'real' : 'stress'}|${_kind(it)}|${it.id}|$l');
          }
          if (it.id == 'name:header' && _phase == 'after') {
          expect(find.descendant(of: find.byKey(ValueKey(it.id)), matching: find.byType(SereneMarquee)), findsOneWidget, reason: 'the long name header is a SereneMarquee');
        }
        final size = t.getSize(find.byKey(ValueKey(it.id)));
        if (!it.id.startsWith('name:')) problems.addAll(clipsOf(t, ValueKey(it.id)));
        report.writeln('${problems.isEmpty ? 'ok   ' : 'CLIP '} ${it.id}  size ${size.width.toStringAsFixed(1)} x ${size.height.toStringAsFixed(1)}${problems.isEmpty ? '' : '  ${problems.join('; ')}'}');
        } catch (e, st) {
          FlutterError.onError = oldOnError;
          // ignore: avoid_print
          print('ITEM FAILED ${it.id}: $e $st');
          rethrow;
        }
      }
    }

    report.writeln('\n== labels under 70% of the base size, still drawn whole (scale|real or stress|kind|item|label) ==');
    floorLines.forEach(report.writeln);
    final byKind = <String, int>{};
    for (final l in floorLines) {
      final k = l.split('|');
      byKind['${k[0]} ${k[1]} ${k[2]}'] = (byKind['${k[0]} ${k[1]} ${k[2]}'] ?? 0) + 1;
    }
    report.writeln('counts: $byKind');

    // 2. The strip.
    const height = 9000.0;
    final boundaryKey = GlobalKey();
    final contentKeys = [GlobalKey(), GlobalKey()];
    t.view.physicalSize = const Size(740, height);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: sereneTheme(),
      home: Scaffold(
        backgroundColor: SereneColors.ground,
        body: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: boundaryKey,
            child: ColoredBox(
              color: SereneColors.ground,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < _scales.length; i++) ...[
                  if (i > 0) const SizedBox(width: 20),
                  _column(items, _scales[i], height, contentKeys[i]),
                ],
              ]),
            ),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 2600));
    await t.pump(const Duration(milliseconds: 700));
    t.takeException();
    errors.clear();
    FlutterError.onError = oldOnError;
    final boundary = boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final contentH = contentKeys.map((k) => (k.currentContext!.findRenderObject()! as RenderBox).size.height).reduce((a, b) => a > b ? a : b) * 0.9;
    const pr = 1.5;
    final png = await t.runAsync(() async {
      final full = await boundary.toImage(pixelRatio: pr);
      final rec = ui.PictureRecorder();
      final w = full.width.toDouble(), h = (contentH * pr + 20).clamp(0.0, full.height.toDouble());
      ui.Canvas(rec).drawImageRect(full, ui.Rect.fromLTWH(0, 0, w, h), ui.Rect.fromLTWH(0, 0, w, h), ui.Paint());
      final img = await rec.endRecording().toImage(w.round(), h.round());
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    final dir = Directory('$screensDir/compare')..createSync(recursive: true);
    File('${dir.path}/label-fit-$_phase.png').writeAsBytesSync(png!);
    File('${dir.path}/label-fit-$_phase.txt').writeAsStringSync(report.toString());
    // ignore: avoid_print
    print(report);

    // 3. Before and after side by side.
    final before = File('${dir.path}/label-fit-before.png');
    if (_phase == 'after' && before.existsSync()) {
      final both = await t.runAsync(() async {
        final a = await _decode(before.readAsBytesSync());
        final b = await _decode(png);
        const gap = 40.0, head = 40.0;
        final w = a.width + b.width + gap, h = (a.height > b.height ? a.height : b.height) + head;
        final rec = ui.PictureRecorder();
        final c = ui.Canvas(rec);
        c.drawRect(ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..color = SereneColors.ground);
        void title(String s, double x) {
          final tp = TextPainter(text: TextSpan(text: s, style: const TextStyle(fontFamily: 'Inter', fontSize: 24, fontWeight: FontWeight.w700, color: SereneColors.ink)), textDirection: TextDirection.ltr)..layout();
          tp.paint(c, Offset(x + 10, 6));
        }
        title('BEFORE', 0);
        title('AFTER', a.width + gap);
        c.drawImage(a, const Offset(0, head), ui.Paint());
        c.drawImage(b, Offset(a.width + gap, head), ui.Paint());
        final img = await rec.endRecording().toImage(w.round(), h.round());
        return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      });
      File('${dir.path}/label-fit-before-after.png').writeAsBytesSync(both!);
    }
  });
}

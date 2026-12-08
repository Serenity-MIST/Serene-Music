// Side-by-side comparison harness: renders a Flutter widget or screen exactly as a
// 1080 x 1920 mockup phone, with real Inter and the real icons, and writes
//   build/screens/<name>.png             the Flutter render
//   build/screens/compare/<name>.png     mockup | Flutter | difference
// when design/mobile/renders/<mockup>.png exists (make those with
// `node tool/compare/render_mockups.mjs`).
//
// Use it from a test file (see tool/compare/README.md):
//
//   import '../../tool/compare/harness.dart';     // path from your test file
//   void main() {
//     compareTest('01-library', () => const MyLibraryWithFakeData());
//   }
//
// Run: flutter test path/to/that_test.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

/// Mockup phone size in pixels, and the device pixel ratio that makes it 400 dp wide.
const phoneSize = Size(1080, 1920);
const phoneDpr = 2.7;

/// The app folder (tests run with it as the working directory).
final appDir = Directory.current.path;
String _p(String rel) => '$appDir/$rel'.replaceAll('\\', '/');
final rendersDir = _p('../design/mobile/renders');
final screensDir = _p('build/screens');

bool _fontsLoaded = false;

/// Loads Inter (400, 700) and the Material icon font so text is real, not the test font.
Future<void> loadSereneFonts() async {
  if (_fontsLoaded) return;
  final inter = FontLoader('Inter')
    ..addFont(rootBundle.load('assets/fonts/Inter-400.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-700.ttf'));
  await inter.load();
  // Left-over Material icons still render as glyphs, not boxes, so "before" shots are honest.
  try {
    final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  } catch (_) {/* not bundled: fine */}
  // Lucide icon fonts (the package's fonts are not loaded by the test binding).
  try {
    const pkg = 'packages/lucide_icons_flutter';
    await (FontLoader('$pkg/Lucide')..addFont(rootBundle.load('$pkg/assets/lucide.ttf'))).load();
    await (FontLoader('$pkg/Lucide600')..addFont(rootBundle.load('$pkg/assets/build_font/LucideVariable-w600.ttf'))).load();
  } catch (_) {/* package font missing: icons show as boxes */}
  _fontsLoaded = true;
}

/// The mockup's status bar (21:14, signal, wifi, battery), 80 px high, drawn on top of
/// a screen so the comparison does not flag it. On the phone Android draws its own.
class MockStatusBar extends StatelessWidget {
  const MockStatusBar({super.key, this.offline = false});
  final bool offline;
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(
          height: dp(80),
          child: Stack(children: [
            Positioned(
              left: dp(60),
              top: dp(22),
              child: Text('21:14', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: dp(30), height: 1.2, color: SereneColors.ink)),
            ),
            Positioned(left: dp(890), top: dp(24), width: dp(130), height: dp(34), child: CustomPaint(painter: _StatusIcons(offline))),
          ]),
        ),
        ),
      );
}

class _StatusIcons extends CustomPainter {
  _StatusIcons(this.offline);
  final bool offline;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 130);
    const ink = SereneColors.ink;
    final bars = Paint()..color = offline ? SereneColors.ink3 : ink;
    for (final r in const [Rect.fromLTWH(4, 26, 4, 4), Rect.fromLTWH(12, 20, 4, 10), Rect.fromLTWH(20, 14, 4, 16), Rect.fromLTWH(28, 8, 4, 22)]) {
      canvas.drawRect(r, bars);
    }
    final wifi = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = offline ? SereneColors.ink3 : ink;
    // Arcs: chords from (50,14)-(74,14) r18, (54,19)-(70,19) r11, (59,24)-(65,24) r4, bulging up.
    for (final (x0, x1, y, r) in const [(50.0, 74.0, 14.0, 18.0), (54.0, 70.0, 19.0, 11.0), (59.0, 65.0, 24.0, 4.0)]) {
      canvas.drawPath(Path()..moveTo(x0, y)..arcToPoint(Offset(x1, y), radius: Radius.circular(r)), wifi);
    }
    if (offline) canvas.drawLine(const Offset(50, 6), const Offset(74, 30), wifi..color = ink);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(86, 9, 36, 18), const Radius.circular(4)),
        Paint()..style = PaintingStyle.stroke..strokeWidth = 2.4..color = ink);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(89, 12, 24, 12), const Radius.circular(2)), Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_StatusIcons o) => o.offline != offline;
}

/// Wraps [child] as a phone screen: Serene theme, the mockup status bar on top and an
/// 80 px top inset (what SafeArea sees), no bottom inset.
Widget phoneFrame(Widget child, {bool statusBar = true, bool offline = false}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: sereneTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: EdgeInsets.only(top: dp(80)), viewPadding: EdgeInsets.only(top: dp(80))),
          child: Stack(children: [
            Positioned.fill(child: child),
            if (statusBar) Positioned(left: 0, right: 0, top: 0, child: MockStatusBar(offline: offline)),
          ]),
        ),
      ),
    );

final _boundary = GlobalKey();

/// Renders [widget] at 1080 x [height] px and returns the image. [frame] wraps it with
/// [phoneFrame]; pass false when [widget] is already a whole app.
Future<ui.Image> renderPhone(WidgetTester t, Widget widget, {bool frame = true, bool statusBar = true, bool offline = false, double height = 1920, Duration settle = const Duration(milliseconds: 1200)}) async {
  await loadSereneFonts();
  t.view.physicalSize = Size(phoneSize.width, height);
  t.view.devicePixelRatio = phoneDpr;
  addTearDown(t.view.reset);
  await t.pumpWidget(RepaintBoundary(key: _boundary, child: frame ? phoneFrame(widget, statusBar: statusBar, offline: offline) : widget));
  // SVGs and images decode on real async work: let it run, then pump frames.
  for (var waited = Duration.zero; waited < settle; waited += const Duration(milliseconds: 100)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 100));
  }
  final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  // Shadows are part of the look (covers); the test binding turns them off by default.
  debugDisableShadows = false;
  try {
    boundary.markNeedsPaint();
    await t.pump();
    return (await t.runAsync(() => boundary.toImage(pixelRatio: phoneDpr)))!;
  } finally {
    debugDisableShadows = true;
  }
}

Future<void> _writePng(ui.Image img, String path, WidgetTester t) async {
  final bytes = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

/// Result of comparing one Flutter render with its mockup.
class CompareResult {
  CompareResult(this.name, this.flutterPng, this.comparePng, this.diffPercent);
  final String name;
  final String flutterPng;
  final String? comparePng;

  /// Share of pixels where any channel differs by more than [diffThreshold].
  final double? diffPercent;
  @override
  String toString() => comparePng == null
      ? '$name: $flutterPng (no mockup render to compare)'
      : '$name: ${diffPercent!.toStringAsFixed(2)}% of pixels differ -> $comparePng';
}

/// A channel difference above this (out of 255) counts as "different".
const diffThreshold = 24;

/// Renders [widget], saves it, and if [mockup] (a file name in design/mobile/renders,
/// with or without .png, or an absolute path) exists, writes the side-by-side.
Future<CompareResult> captureAndCompare(WidgetTester t, String name, Widget widget,
    {String? mockup, bool frame = true, bool statusBar = true, bool offline = false, double height = 1920}) async {
  final img = await renderPhone(t, widget, frame: frame, statusBar: statusBar, offline: offline, height: height);
  final flutterPath = '$screensDir/$name.png';
  await _writePng(img, flutterPath, t);
  final m = mockup ?? name;
  final mockPath = File(m).isAbsolute ? m : '$rendersDir/${m.endsWith('.png') ? m : '$m.png'}';
  if (!File(mockPath).existsSync()) {
    final r = CompareResult(name, flutterPath, null, null);
    debugPrint(r.toString());
    return r;
  }
  final mock = await t.runAsync(() async {
    final codec = await ui.instantiateImageCodec(File(mockPath).readAsBytesSync());
    return (await codec.getNextFrame()).image;
  });
  final (sheet, pct) = (await t.runAsync(() => sideBySide(mock!, img, title: name)))!;
  final out = '$screensDir/compare/$name.png';
  await _writePng(sheet, out, t);
  final r = CompareResult(name, flutterPath, out, pct);
  debugPrint(r.toString());
  return r;
}

/// Builds `mockup | flutter | difference` with a label strip. Difference: the Flutter
/// render dimmed to 25%, pixels that differ by more than [diffThreshold] in magenta.
Future<(ui.Image, double)> sideBySide(ui.Image a, ui.Image b, {String title = '', String leftLabel = 'Mockup', String rightLabel = 'Flutter'}) async {
  final w = math.max(a.width, b.width), h = math.max(a.height, b.height);
  final ra = (await a.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final rb = (await b.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final diff = Uint8List(w * h * 4);
  var differ = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      final inA = x < a.width && y < a.height, inB = x < b.width && y < b.height;
      final ia = (y * a.width + x) * 4, ib = (y * b.width + x) * 4;
      var d = 255;
      if (inA && inB) {
        d = math.max((ra.getUint8(ia) - rb.getUint8(ib)).abs(), math.max((ra.getUint8(ia + 1) - rb.getUint8(ib + 1)).abs(), (ra.getUint8(ia + 2) - rb.getUint8(ib + 2)).abs()));
      }
      if (d > diffThreshold) {
        differ++;
        diff[o] = 255; diff[o + 1] = 0; diff[o + 2] = 200; diff[o + 3] = 255;
      } else {
        final g = inB ? ((rb.getUint8(ib) + rb.getUint8(ib + 1) + rb.getUint8(ib + 2)) ~/ 12) : 0;
        diff[o] = g; diff[o + 1] = g; diff[o + 2] = g; diff[o + 3] = 255;
      }
    }
  }
  final pct = differ * 100 / (w * h);
  final diffImg = await _fromPixels(diff, w, h);
  const gap = 24.0, head = 96.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  final total = Size(w * 3 + gap * 2, h + head);
  c.drawRect(Offset.zero & total, Paint()..color = const Color(0xFF000000));
  void label(String s, double x) {
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Inter', fontSize: 40, fontWeight: FontWeight.w700))
      ..pushStyle(ui.TextStyle(color: const Color(0xFFF4F1EA)))
      ..addText(s);
    final p = pb.build()..layout(ui.ParagraphConstraints(width: w.toDouble()));
    c.drawParagraph(p, Offset(x + 20, 26));
  }

  label('$leftLabel  $title', 0);
  label(rightLabel, w + gap);
  label('Difference: ${pct.toStringAsFixed(2)}% of pixels', (w + gap) * 2);
  c.drawImage(a, const Offset(0, head), Paint());
  c.drawImage(b, Offset(w + gap, head), Paint());
  c.drawImage(diffImg, Offset((w + gap) * 2, head), Paint());
  final pic = rec.endRecording();
  return (await pic.toImage(total.width.round(), total.height.round()), pct);
}

Future<ui.Image> _fromPixels(Uint8List px, int w, int h) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(px);
  final desc = ui.ImageDescriptor.raw(buf, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await desc.instantiateCodec();
  return (await codec.getNextFrame()).image;
}

/// One-line test: renders [build] and writes the side-by-side with mockup [mockup]
/// (defaults to [name]). Never fails on differences; read the image.
void compareTest(String name, Widget Function() build, {String? mockup, bool frame = true, bool statusBar = true, bool offline = false, double height = 1920}) {
  testWidgets('compare $name', (t) async {
    await captureAndCompare(t, name, build(), mockup: mockup, frame: frame, statusBar: statusBar, offline: offline, height: height);
  });
}

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

const _size = 40.0;

Future<Uint8List> _tinyPng() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint()..color = const Color(0xFFFF0000));
  final img = await rec.endRecording().toImage(4, 4);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class _NeverImage extends ImageProvider<_NeverImage> {
  @override
  Future<_NeverImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(_NeverImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Completer<ImageInfo>().future);
}

Widget _wrap(Widget child) => MaterialApp(theme: sereneTheme(), home: Scaffold(body: Center(child: child)));

Finder get _painted => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CoverPainter);

double _fadeOpacity(WidgetTester t) {
  final f = find.descendant(of: find.byType(CoverArt), matching: find.byType(FadeTransition));
  return t.widget<FadeTransition>(f.first).opacity.value;
}

void main() {
  testWidgets('image only: placeholder is plain, no painted cover', (t) async {
    await t.pumpWidget(_wrap(CoverArt(image: _NeverImage(), size: _size)));
    expect(_painted, findsNothing);
  });

  testWidgets('no image: painted cover shows', (t) async {
    await t.pumpWidget(_wrap(const CoverArt(image: null, cover: SereneCover.bloom, size: _size)));
    expect(_painted, findsOneWidget);
  });

  testWidgets('image already in memory shows at once, no fade', (t) async {
    final bytes = await t.runAsync(_tinyPng);
    final provider = ResizeImage.resizeIfNeeded((_size * t.view.devicePixelRatio).round(), null, MemoryImage(bytes!));
    await t.pumpWidget(_wrap(const SizedBox()));
    final ctx = t.element(find.byType(SizedBox).first);
    await t.runAsync(() => precacheImage(provider, ctx));
    await t.pumpWidget(_wrap(CoverArt(image: MemoryImage(bytes), size: _size)));
    expect(find.descendant(of: find.byType(CoverArt), matching: find.byType(AnimatedOpacity)), findsNothing);
    expect(find.descendant(of: find.byType(CoverArt), matching: find.byType(RawImage)), findsOneWidget);
  });

  testWidgets('first load fades in over 250 ms', (t) async {
    final bytes = await t.runAsync(_tinyPng);
    await t.pumpWidget(_wrap(CoverArt(image: MemoryImage(bytes!), size: _size)));
    expect(_fadeOpacity(t), 0);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump(); // frame arrives, fade starts
    await t.pump(const Duration(milliseconds: 20));
    final mid = _fadeOpacity(t);
    expect(mid, lessThan(1));
    await t.pump(const Duration(milliseconds: 300));
    expect(_fadeOpacity(t), 1);
  });
}

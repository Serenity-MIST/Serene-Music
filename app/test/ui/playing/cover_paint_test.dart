import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart';

/// Wraps a provider the way `sereneCoverImage` does for a network cover: a custom
/// provider (not Memory/File) whose key is itself and whose frames come from `decode`.
class _Wrapped extends ImageProvider<_Wrapped> {
  _Wrapped(this.bytes);
  final Uint8List bytes;
  @override
  Future<_Wrapped> obtainKey(ImageConfiguration c) => SynchronousFuture<_Wrapped>(this);
  @override
  ImageStreamCompleter loadImage(_Wrapped key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0, debugLabel: 'wrapped');
  Future<ui.Codec> _load(ImageDecoderCallback decode) async => decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  @override
  bool operator ==(Object o) => o is _Wrapped;
  @override
  int get hashCode => 7;
}

Future<Uint8List> _redPng() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = const Color(0xFFFF0000));
  final img = await rec.endRecording().toImage(64, 64);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('a real picture paints inside the flight cover', (t) async {
    final bytes = await t.runAsync(_redPng) as Uint8List;
    final key = GlobalKey();
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 2.6, size: Size(400, 800)),
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.square(dimension: 200, child: FlightCover(image: _Wrapped(bytes), title: 'Yellow Moon')),
          ),
        ),
      ),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await t.runAsync(() => boundary.toImage());
    final data = (await t.runAsync(() => img!.toByteData()))!;
    final off = ((100 * img!.width + 100) * 4);
    final r = data.getUint8(off), g = data.getUint8(off + 1), b = data.getUint8(off + 2);
    // ignore: avoid_print
    print('centre pixel $r,$g,$b');
    expect(r > 200 && g < 60 && b < 60, isTrue, reason: 'centre pixel was $r,$g,$b');
  });

  testWidgets('a picture that cannot load falls back to the letter disc, never an empty disc', (t) async {
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 2),
        child: Align(alignment: Alignment.topLeft, child: SizedBox.square(dimension: 200, child: FlightCover(image: _Wrapped(Uint8List.fromList([1, 2, 3])), title: 'Yellow Moon'))),
      ),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Y'), findsOneWidget);
  });
}

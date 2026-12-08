import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart';

/// A picture that remembers which sizes it was asked to decode at.
class _Pic extends ImageProvider<_Pic> {
  @override
  Future<_Pic> obtainKey(ImageConfiguration c) => Future.value(this);
  @override
  ImageStreamCompleter loadImage(_Pic key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(_load(decode));
  // Never finishes: these tests look at the layers while the picture is still loading
  // (a picture that fails to load is covered in cover_paint_test.dart).
  Future<ImageInfo> _load(ImageDecoderCallback decode) => Completer<ImageInfo>().future;

  @override
  bool operator ==(Object o) => o is _Pic;
  @override
  int get hashCode => 1;
}

void main() {
  testWidgets('the cover decodes at the same sizes however big the box is', (t) async {
    final seen = <int>{};
    Future<void> at(double side) async {
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 2),
          child: Align(alignment: Alignment.topLeft, child: SizedBox.square(dimension: side, child: FlightCover(image: _Pic(), cover: SereneCover.values.first))),
        ),
      ));
      await t.pump();
      for (final img in t.widgetList<Image>(find.byType(Image))) {
        final p = img.image;
        if (p is ResizeImage) seen.add(p.width ?? -1);
      }
    }

    await at(dp(80));
    await at(dp(300));
    await at(dp(760));
    await at(dp(120));
    // Only the mini size and the big size, whatever the box.
    expect(seen, {(miniCoverLogicalOf(t.element(find.byType(FlightCover))) * 2).round(), (nowPlayingCoverLogical * 2).round()});
  });

  testWidgets('no art: a colour disc with the first letter; with art: a flat colour disc under the picture', (t) async {
    Widget host(Widget c) => Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(data: const MediaQueryData(devicePixelRatio: 2), child: Align(alignment: Alignment.topLeft, child: SizedBox.square(dimension: 200, child: c))),
        );
    await t.pumpWidget(host(const FlightCover(image: null, title: 'Drift Line', shadow: true)));
    expect(find.text('D'), findsOneWidget);
    await t.pumpWidget(host(FlightCover(image: _Pic(), title: 'Drift Line')));
    await t.pump();
    expect(find.text('D'), findsNothing);
    expect(find.byType(Image), findsNWidgets(2)); // the mini fallback and the big decode
  });
}

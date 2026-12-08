import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

const _size = 40.0;

/// An image whose load always throws.
class _BrokenImage extends ImageProvider<_BrokenImage> {
  @override
  Future<_BrokenImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(_BrokenImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Future<ImageInfo>.error(Exception('bad url')));
}

Widget _wrap(Widget child) => MaterialApp(theme: sereneTheme(), home: Scaffold(body: Center(child: child)));

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('failed image with a title shows the title disc and letter', (t) async {
    const title = 'Moonlight';
    await t.pumpWidget(_wrap(CoverArt(image: _BrokenImage(), title: title, size: _size)));
    await _settle(t);
    t.takeException();
    expect(find.text(sereneTitleInitial(title)), findsOneWidget);
    final boxes = t.widgetList<ColoredBox>(find.descendant(of: find.byType(CoverArt), matching: find.byType(ColoredBox)));
    expect(boxes.any((b) => b.color == sereneTitleDiscColor(title)), isTrue);
  });

  testWidgets('failed image with no title shows the cover fill, not a blank disc', (t) async {
    await t.pumpWidget(_wrap(CoverArt(image: _BrokenImage(), gradient: SereneCovers.lowTide, size: _size)));
    await _settle(t);
    t.takeException();
    final fills = find.descendant(
      of: find.byType(CoverArt),
      matching: find.byWidgetPredicate((w) => (w is CustomPaint && w.painter is CoverPainter) || (w is DecoratedBox && (w.decoration as BoxDecoration).gradient != null)),
    );
    expect(fills, findsWidgets);
    expect(find.byType(Text), findsNothing);
  });
}

// #147-#152: CoverArt placeholder colour, fade, two-layer shadow, hairline ring,
// title disc and decode size.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

class _NeverImage extends ImageProvider<_NeverImage> {
  @override
  Future<_NeverImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(_NeverImage key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(Completer<ImageInfo>().future);
}

Future<Uint8List> _tinyPng() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint()..color = const Color(0xFFFF0000));
  final img = await rec.endRecording().toImage(4, 4);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Widget _wrap(Widget child, {bool reduced = false, double dpr = 1}) => MaterialApp(
      theme: sereneTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced, devicePixelRatio: dpr),
        child: Scaffold(body: Center(child: child)),
      ),
    );

Finder get _ring => find.descendant(
      of: find.byType(CoverArt),
      matching: find.byWidgetPredicate((w) {
        if (w is! DecoratedBox || w.position != DecorationPosition.foreground) return false;
        final d = w.decoration;
        return d is BoxDecoration && d.shape == BoxShape.circle && d.border is Border && (d.border! as Border).top.color == SereneColors.fill && (d.border! as Border).top.width == 1;
      }),
    );

Color? _discColor(WidgetTester t) {
  final f = find.descendant(of: find.byType(CoverArt), matching: find.byType(ColoredBox));
  return f.evaluate().isEmpty ? null : t.widget<ColoredBox>(f.first).color;
}

List<BoxShadow>? _shadows(WidgetTester t) {
  for (final e in find.descendant(of: find.byType(CoverArt), matching: find.byType(DecoratedBox)).evaluate()) {
    final d = (e.widget as DecoratedBox).decoration;
    if (d is BoxDecoration && d.boxShadow != null && d.boxShadow!.isNotEmpty) return d.boxShadow;
  }
  return null;
}

void main() {
  setUp(debugClearCoverColors);

  group('placeholder colour (#147)', () {
    testWidgets('uses the colours already read for that image', (t) async {
      final img = _NeverImage();
      const tint = Color(0xFF3A2F5C);
      debugSeedCoverColors(img, const SereneCoverColors(tint: tint, accent: Color(0xFFAAAAFF), accent2: Color(0xFFFFAAAA)));
      await t.pumpWidget(_wrap(CoverArt(image: img, size: 80)));
      expect(_discColor(t), tint);
    });

    testWidgets('an explicit placeholderColor wins over the cache', (t) async {
      final img = _NeverImage();
      debugSeedCoverColors(img, SereneCoverColors.fallback);
      await t.pumpWidget(_wrap(CoverArt(image: img, size: 80, placeholderColor: const Color(0xFF552211))));
      expect(_discColor(t), const Color(0xFF552211));
    });

    testWidgets('nothing known: surface2, never grey or white', (t) async {
      await t.pumpWidget(_wrap(CoverArt(image: _NeverImage(), size: 80)));
      expect(_discColor(t), SereneColors.surface2);
    });
  });

  group('fade (#147)', () {
    testWidgets('150-200 ms with the enter curve', (t) async {
      final bytes = await t.runAsync(_tinyPng);
      await t.pumpWidget(_wrap(CoverArt(image: MemoryImage(bytes!), size: 40)));
      final o = t.widget<AnimatedOpacity>(find.descendant(of: find.byType(CoverArt), matching: find.byType(AnimatedOpacity)));
      expect(o.duration, SereneMotion.short);
      expect(o.duration.inMilliseconds, inInclusiveRange(150, 200));
      expect(o.curve, SereneMotion.enter);
    });

    testWidgets('with reduced motion the fade is 100 ms or less', (t) async {
      final bytes = await t.runAsync(_tinyPng);
      await t.pumpWidget(_wrap(CoverArt(image: MemoryImage(bytes!), size: 40), reduced: true));
      final o = t.widget<AnimatedOpacity>(find.descendant(of: find.byType(CoverArt), matching: find.byType(AnimatedOpacity)));
      expect(o.duration.inMilliseconds, lessThanOrEqualTo(100));
    });
  });

  group('two-layer shadow (#148)', () {
    testWidgets('off by default', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(cover: SereneCover.bloom, size: 96)));
      expect(_shadows(t), isNull);
    });

    testWidgets('on: a wide soft layer and a tight one, both tinted by the cover', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(cover: SereneCover.bloom, size: 96, shadow: true)));
      final s = _shadows(t)!;
      expect(s, hasLength(2));
      expect(s[0].blurRadius, greaterThan(s[1].blurRadius));
      expect(s[0].offset.dy, greaterThan(s[1].offset.dy));
      for (final b in s) {
        // Not pure black: the green of the Bloom cover shows through.
        expect(b.color.g, greaterThan(b.color.r));
        expect(b.color.a, inExclusiveRange(0, 0.6));
      }
    });

    testWidgets('paused softens both layers', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(cover: SereneCover.bloom, size: 96, shadow: true)));
      final play = _shadows(t)!;
      await t.pumpWidget(_wrap(const CoverArt(cover: SereneCover.bloom, size: 96, shadow: true, paused: true)));
      final pause = _shadows(t)!;
      for (var i = 0; i < 2; i++) {
        expect(pause[i].color.a, lessThan(play[i].color.a));
        expect(pause[i].blurRadius, lessThan(play[i].blurRadius));
      }
    });

    testWidgets('an image cover is tinted from its cached colours', (t) async {
      final img = _NeverImage();
      debugSeedCoverColors(img, const SereneCoverColors(tint: Color(0xFF204080), accent: Color(0xFF8899FF), accent2: Color(0xFFFFFFFF)));
      await t.pumpWidget(_wrap(CoverArt(image: img, size: 96, shadow: true)));
      expect(_shadows(t)![0].color.b, greaterThan(_shadows(t)![0].color.r));
    });

    test('coverShadows uses no blur above the old single shadow and never goes pure black with a tint', () {
      expect(coverShadows(null), hasLength(2));
      expect(coverShadows(const Color(0xFF204080))[0].color, isNot(const Color(0xFF000000)));
    });
  });

  group('hairline ring (#149)', () {
    testWidgets('painted on an image, a painted cover, a flat colour, an icon and a title disc', (t) async {
      for (final w in <Widget>[
        CoverArt(image: _NeverImage(), size: 60),
        const CoverArt(cover: SereneCover.north, size: 60),
        const CoverArt(color: SereneColors.surface2, size: 60),
        const CoverArt(icon: SereneIcons.plus, size: 60),
        const CoverArt(title: 'Echo', size: 60),
      ]) {
        await t.pumpWidget(_wrap(w));
        expect(_ring, findsOneWidget);
      }
    });

    testWidgets('is ink at 8%, 1 px, inside the clip, and adds no layer', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(cover: SereneCover.north, size: 60)));
      expect(SereneColors.fill, const Color(0x14F4F1EA));
      expect(find.descendant(of: find.byType(ClipOval), matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.position == DecorationPosition.foreground)), findsOneWidget);
      expect(find.descendant(of: find.byType(CoverArt), matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: find.byType(CoverArt), matching: find.byType(BackdropFilter)), findsNothing);
    });

    testWidgets('the icon stays the last layer, above the ring', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(icon: SereneIcons.plus, size: 96)));
      final stack = t.widget<Stack>(find.descendant(of: find.byType(CoverArt), matching: find.byType(Stack)).first);
      expect(stack.children.last, isA<Center>());
    });
  });

  group('missing cover: title disc (#151)', () {
    test('the same title always gives the same colour, from the palette', () {
      for (final title in ['Moon River', 'Kind of Blue', 'Rumours', 'Abbey Road', 'Nevermind', 'Thriller']) {
        expect(sereneTitleDiscColor(title), sereneTitleDiscColor(title));
        expect(sereneTitleDiscPalette, contains(sereneTitleDiscColor(title)));
      }
      // Case and spaces do not change it.
      expect(sereneTitleDiscColor('  moon river '), sereneTitleDiscColor('Moon River'));
    });

    test('the hash is a fixed FNV-1a, not String.hashCode', () {
      expect(sereneStableHash('a'), 0xE40C292C);
      expect(sereneStableHash(''), 0x811C9DC5);
    });

    test('titles spread over the palette', () {
      final titles = ['Moon River', 'Kind of Blue', 'Rumours', 'Abbey Road', 'Nevermind', 'Thriller', 'Blue', 'Lemonade', 'Revolver', 'Orchid'];
      expect(titles.map(sereneTitleDiscColor).toSet().length, greaterThanOrEqualTo(4));
    });

    test('every palette colour carries ink text at 4.5:1', () {
      for (final c in sereneTitleDiscPalette) {
        expect(sereneContrast(SereneColors.ink, c), greaterThanOrEqualTo(4.5), reason: '$c');
      }
    });

    test('initial: first character, upper-case, whole emoji and accents', () {
      expect(sereneTitleInitial('moon river'), 'M');
      expect(sereneTitleInitial('  éclair'), 'É');
      expect(sereneTitleInitial('🎵 Mix'), '🎵');
      expect(sereneTitleInitial('   '), '');
    });

    testWidgets('shows the disc colour and the letter, in ink at the right size', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(title: 'Moon River', size: 100)));
      expect(_discColor(t), sereneTitleDiscColor('Moon River'));
      final text = t.widget<Text>(find.descendant(of: find.byType(CoverArt), matching: find.text('M')));
      expect(text.style!.color, SereneColors.ink);
      expect(text.style!.fontSize, closeTo(44, 0.01));
      expect(text.style!.fontWeight, FontWeight.w700);
      expect(t.getCenter(find.text('M')).dx, closeTo(t.getCenter(find.byType(CoverArt)).dx, 0.5));
    });

    testWidgets('a given cover, colour, gradient, icon or image beats the title', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(title: 'Echo', cover: SereneCover.bloom, size: 100)));
      expect(find.text('E'), findsNothing);
      await t.pumpWidget(_wrap(const CoverArt(title: 'Echo', color: SereneColors.surface2, size: 100)));
      expect(find.text('E'), findsNothing);
      await t.pumpWidget(_wrap(const CoverArt(title: 'Echo', gradient: SereneCovers.north, size: 100)));
      expect(find.text('E'), findsNothing);
      await t.pumpWidget(_wrap(CoverArt(title: 'Echo', image: _NeverImage(), size: 100)));
      expect(find.text('E'), findsNothing);
    });

    testWidgets('no title and nothing else: the old painted cover', (t) async {
      await t.pumpWidget(_wrap(const CoverArt(size: 100)));
      expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CoverPainter), findsOneWidget);
    });
  });

  group('decode at the size shown (#152)', () {
    testWidgets('the image is resized to size x pixel ratio', (t) async {
      final bytes = await t.runAsync(_tinyPng);
      await t.pumpWidget(_wrap(CoverArt(image: MemoryImage(bytes!), size: 50), dpr: 3));
      final image = t.widget<Image>(find.descendant(of: find.byType(CoverArt), matching: find.byType(Image)));
      expect(image.image, isA<ResizeImage>());
      expect((image.image as ResizeImage).width, 150);
    });
  });
}

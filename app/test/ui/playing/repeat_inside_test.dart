import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/icons.dart' show PIcons;
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show ModeToggle;
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';

import 'fixtures.dart';

const _outDir = 'build/screens/playing/repeat-options';
const _inside = ValueKey('mode-inside');

/// 360 dp wide phone: 1080 px at a pixel ratio of 3.
void _view360(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 1920);
  t.view.devicePixelRatio = 3;
  t.view.padding = const FakeViewPadding(top: 80);
  t.view.viewPadding = const FakeViewPadding(top: 80);
  addTearDown(t.view.reset);
}

Widget _toggle(RepeatMode m, {String? count}) => ModeToggle(
      icon: PIcons.repeat,
      on: m != RepeatMode.off || count != null,
      inside: count ?? (m == RepeatMode.one ? '1' : null),
      insideNumber: true,
      glyphScale: 1.3,
      semanticLabel: 'Repeat',
      onTap: () {},
    );

Color _iconColour(WidgetTester t) => t.widget<Icon>(find.descendant(of: find.byType(ModeToggle), matching: find.byType(Icon))).color!;

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  setUpAll(() async {
    await loadInter();
    // The repeat glyph is a Lucide font icon; load the real font so it draws.
    final ttf = File('${Platform.environment['LOCALAPPDATA']}/Pub/Cache/hosted/pub.dev/lucide_icons_flutter-4.0.5/assets/lucide.ttf').readAsBytesSync();
    final l = FontLoader('packages/lucide_icons_flutter/Lucide')..addFont(Future.value(ByteData.view(ttf.buffer)));
    await l.load();
  });

  testWidgets('every repeat state: colour, number inside, no corner badge, same button size', (t) async {
    _view360(t);
    final sizes = <Size>[];
    Future<void> show(Widget w) async {
      await t.pumpWidget(MaterialApp(theme: sereneTheme(), home: Material(child: Center(child: w))));
      await t.pump(SereneMotion.short);
      await t.pump(SereneMotion.short);
      sizes.add(t.getSize(find.byType(ModeToggle)));
    }

    await show(_toggle(RepeatMode.off));
    expect(_iconColour(t), SereneColors.ink2);
    expect(find.byKey(_inside), findsNothing);
    expect(find.byKey(const ValueKey('mode-badge')), findsNothing);

    await show(_toggle(RepeatMode.all));
    expect(_iconColour(t), SereneColors.amber);
    expect(find.byKey(_inside), findsNothing);

    await show(_toggle(RepeatMode.one));
    expect(_iconColour(t), SereneColors.amber);
    expect(t.widget<Text>(find.byKey(_inside)).data, '1');
    expect(t.widget<Text>(find.byKey(_inside)).style!.color, SereneColors.amber);
    expect(t.widget<Text>(find.byKey(_inside)).style!.fontWeight, FontWeight.w700);
    expect(find.byKey(const ValueKey('mode-badge')), findsNothing);
    expect(find.byKey(const ValueKey('mode-dot')), findsNothing);

    await show(_toggle(RepeatMode.off, count: '3'));
    expect(_iconColour(t), SereneColors.amber);
    expect(t.widget<Text>(find.byKey(_inside)).data, '3');
    expect(find.text('×3'), findsNothing);

    // The button never changes size, and the larger glyph still fits inside it.
    expect(sizes.toSet().length, 1);
    final icon = t.getSize(find.descendant(of: find.byType(ModeToggle), matching: find.byType(Icon)));
    expect(icon.width, lessThan(sizes.first.width));
    expect(icon.width, closeTo(dp(56) * 1.3, 0.5));

    // Shuffle keeps its dot and has no number.
    await t.pumpWidget(MaterialApp(
      theme: sereneTheme(),
      home: Material(child: Center(child: ModeToggle(icon: PIcons.shuffle, on: true, semanticLabel: 'Shuffle', onTap: () {}))),
    ));
    await t.pump(SereneMotion.short);
    expect(find.byKey(const ValueKey('mode-dot')), findsOneWidget);
    expect(t.getSize(find.byType(ModeToggle)), sizes.first);
  });

  testWidgets('Now Playing: repeat one draws the 1 inside the loop; all and off draw none', (t) async {
    _view360(t);
    for (final (m, expected) in [(RepeatMode.off, null), (RepeatMode.all, null), (RepeatMode.one, '1')]) {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(app(const NowPlayingPage(), FakeBackend(), nowPlayingSnap().copyWith(queue: () => qstate(repeat: m)), scaffold: false));
      await _settle(t);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      if (expected == null) {
        expect(find.byKey(_inside), findsNothing, reason: '$m');
      } else {
        expect(t.widget<Text>(find.byKey(_inside)).data, expected);
      }
    }
  });

  Future<void> shoot(WidgetTester t, GlobalKey key, String name) async {
    await _settle(t);
    await t.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 3);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(_outDir).createSync(recursive: true);
      File('$_outDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
    expect(File('$_outDir/$name.png').existsSync(), isTrue);
  }

  testWidgets('picture: Now Playing controls at 360 dp, repeat one', (t) async {
    _view360(t);
    final key = GlobalKey();
    await t.pumpWidget(RepaintBoundary(
      key: key,
      child: app(const NowPlayingPage(), FakeBackend()..liked = true, nowPlayingSnap().copyWith(queue: () => qstate(repeat: RepeatMode.one)), scaffold: false),
    ));
    await shoot(t, key, 'shipped-np');
  });

  testWidgets('picture: queue header at 360 dp, repeat count 3', (t) async {
    _view360(t);
    final key = GlobalKey();
    final f = FakeBackend()..view = queueFixture();
    await t.pumpWidget(RepaintBoundary(key: key, child: app(const QueuePage(), f, queueSnap(), scaffold: false)));
    await _settle(t);
    await t.longPress(find.byType(ModeToggle).at(1));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('3 times'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(t.widget<Text>(find.byKey(_inside)).data, '3');
    await shoot(t, key, 'shipped-queue');
  });
}

// The Themes page against a made-up GitHub, and what a theme does to the app.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/themes/theme_link.dart';
import 'package:serene_music/core/themes/theme_now.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/core/themes/theme_shop.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/design/theme/effects.dart';
import 'package:serene_music/design/theme/opening.dart';
import 'package:serene_music/design/theme/skin.dart';
import 'package:serene_music/design/theme/theme_art.dart';
import 'package:serene_music/ui/mobile/you/themes_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import '../../core/themes/theme_files.dart';

const _at = 'Me/themes/HEAD';

void main() {
  StaggerIn.enabled = false;
  late Directory dir;
  late FakeGitHub hub;
  late ThemeShop shop;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('themes');
    hub = FakeGitHub()..put(_at, themeJson());
    shop = ThemeShop(Directory('${dir.path}/themes'), fetch: hub.fetch);
  });
  tearDown(() async {
    await ThemeNow.instance.wear(const ThemeChoice(), shop);
    ThemeEffects.instance.clear();
    desktopOverride = null;
    dir.deleteSync(recursive: true);
  });

  /// Files are real here, so they need real time as well as the test's.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 60; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> open(WidgetTester t, {bool pc = false}) async {
    desktopOverride = pc;
    t.view.physicalSize = pc ? const Size(1440, 2400) : const Size(1080, 6000);
    t.view.devicePixelRatio = pc ? 1 : 2.5;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [themeShopProvider.overrideWith((ref) async => shop)],
      child: EffectStage(
        child: ValueListenableBuilder(
          valueListenable: Skin.current,
          builder: (_, _, _) => MaterialApp(theme: sereneTheme(), builder: pc ? null : (_, c) => SereneFit(child: c!), home: const Scaffold(body: ThemesPage())),
        ),
      ),
    ));
    await settle(t);
  }

  Future<void> look(WidgetTester t, String link) async {
    await t.enterText(find.descendant(of: find.byKey(const Key('themeLink')), matching: find.byType(TextField)), link);
    await t.tap(find.byKey(const Key('themeLook')));
    await settle(t);
  }

  Future<void> add(WidgetTester t) async {
    await look(t, 'Me/themes');
    await t.tap(find.text('Add'));
    await settle(t);
  }

  for (final pc in [false, true]) {
    testWidgets('a pasted link is shown first, then added and worn${pc ? ', on a PC' : ''}', (t) async {
      await open(t, pc: pc);
      await look(t, 'github.com/Me/themes');
      expect(find.text('Plum'), findsOneWidget);
      expect(find.text('Night'), findsOneWidget);
      expect(find.text('Snow'), findsOneWidget);
      expect(Skin.now, isNull, reason: 'looking changes nothing');
      await t.tap(find.text('Add'));
      await settle(t);
      expect(find.byKey(const Key('theme:me.plum')), findsOneWidget);
      expect(SereneColors.on, const Color(0xFFFF6A4A));
      expect(SereneColors.ground, const Color(0xFF100808));
      expect((await t.runAsync(shop.chosen))!.key, 'me.plum', reason: 'it is on again next time');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a wrong link and a lost connection say so, and nothing changes', (t) async {
    await open(t);
    await look(t, 'https://example.com/theme');
    expect(find.textContaining('not a GitHub link'), findsOneWidget);
    hub.broken.add('$_at/ring.svg');
    await add(t);
    expect(find.textContaining('could not reach GitHub'), findsOneWidget);
    expect(find.byKey(const Key('theme:me.plum')), findsNothing);
    expect(Skin.now, isNull);
  });

  testWidgets('light, the parts, and back to the app\'s own look', (t) async {
    await open(t);
    final own = SereneColors.ground;
    await add(t);
    await t.tap(find.text('Light'));
    await settle(t);
    expect(SereneColors.ground, const Color(0xFFF4F4F8));

    expect(themeArt(ThemeArt.ring), isNotNull);
    await t.tap(find.byKey(const Key('part:ring')));
    await settle(t);
    expect(themeArt(ThemeArt.ring), isNull);
    expect(find.byKey(const Key('part:ringTurns')), findsNothing, reason: 'no ring to turn');

    expect(find.byKey(const Key('part:letters')), findsNothing, reason: 'this theme has none');
    expect(find.byKey(const Key('part:opening')), findsNothing);

    await t.tap(find.byKey(const Key('theme:own')));
    await settle(t);
    await t.pump(const Duration(seconds: 2)); // the last effect is in the log
    expect(Skin.now, isNull);
    expect(SereneColors.ground, own);
    expect(themeArt(ThemeArt.heartOn), isNull);
    expect(find.byKey(const Key('theme:me.plum')), findsOneWidget, reason: 'it is still kept');
  });

  for (final pc in [false, true]) {
    testWidgets('an effect is made smaller and stays so${pc ? ', on a PC' : ''}', (t) async {
      await open(t, pc: pc);
      await add(t);
      expect(find.byKey(const Key('size:shuffle')), findsNothing, reason: 'this theme has none');
      final row = find.byKey(const Key('size:like'));
      await t.ensureVisible(row);
      if (pc) {
        await t.tap(find.descendant(of: row, matching: find.text('Normal')));
        await settle(t);
        await t.tap(find.text('Small').last);
      } else {
        await t.tap(find.descendant(of: row, matching: find.text('S')));
      }
      await settle(t);
      expect((await t.runAsync(shop.chosen))!.sizes, {ThemeMove.like: ThemeSize.small});
      await t.tap(find.byKey(const Key('part:effects')));
      await settle(t);
      await t.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('size:like')), findsNothing, reason: 'no effects, no sizes');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('an update is offered and put on', (t) async {
    await open(t);
    await add(t);
    await t.tap(find.byKey(const Key('themeCheck')));
    await settle(t);
    expect(find.textContaining('up to date'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    final next = themeJson(version: '2.0', more: {
      'changes': [
        {'version': '2.0', 'text': 'Colder light.'},
        {'version': '1.0', 'text': 'The first version.'},
      ],
    });
    (((next['modes']! as Map)['dark'] as Map)['vars'] as Map)['on'] = '#6ae0ff';
    hub.put(_at, next);
    await t.tap(find.byKey(const Key('themeCheck')));
    await settle(t);
    expect(find.textContaining('Colder light.'), findsOneWidget);
    expect(find.textContaining('The first version.'), findsNothing, reason: 'they have that one');
    await t.tap(find.text('Update to version 2.0'));
    await settle(t);
    expect(SereneColors.on, const Color(0xFF6AE0FF));
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('removing asks first, then the app has its own look again', (t) async {
    await open(t);
    await add(t);
    await t.tap(find.byKey(const Key('themeRemove')));
    await t.pumpAndSettle();
    expect(find.text('Remove Plum?'), findsOneWidget);
    expect(Skin.now, isNotNull);
    await t.tap(find.text('Remove'));
    await settle(t);
    await t.pump(const Duration(seconds: 2)); // the last effect is in the log
    expect(Skin.now, isNull);
    expect(find.byKey(const Key('theme:me.plum')), findsNothing);
    expect((await t.runAsync(shop.chosen))!.key, isNull);
  });

  Future<void> wear(WidgetTester t, {Set<ThemePart> off = const {}}) async {
    await t.runAsync(() async {
      final kept = await shop.add((await shop.look(ThemeLink.read('Me/themes'))).single);
      await ThemeNow.instance.wear(ThemeChoice(key: kept.key, off: off), shop, kept: kept);
    });
  }

  Future<void> stage(WidgetTester t, {bool calm = false}) => t.pumpWidget(MediaQuery(
    data: MediaQueryData(disableAnimations: calm),
    child: EffectStage(child: MaterialApp(home: Center(child: SerenePressable(onTap: () {}, child: const SizedBox(width: 90, height: 40, child: Text('press')))))),
  ));

  group('effects', () {
    final fx = ThemeEffects.instance;
    testWidgets('a tap throws petals, and they are gone soon after', (t) async {
      await wear(t);
      await stage(t);
      await t.tap(find.text('press'));
      await t.pump(const Duration(milliseconds: 50));
      expect(fx.pieces, greaterThan(0));
      for (var i = 0; i < 90; i++) {
        await t.pump(const Duration(milliseconds: 32));
      }
      expect(fx.pieces, 0);
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'nothing may keep drawing');
    });

    testWidgets('none with the switch off, none with animations removed, none without a theme', (t) async {
      await wear(t, off: {ThemePart.taps});
      await stage(t);
      await t.tap(find.text('press'));
      await t.pump(const Duration(milliseconds: 50));
      expect(fx.pieces, 0);
      fx.cue(ThemeCue.like, at: const Offset(50, 50));
      expect(fx.pieces, greaterThan(0), reason: 'only the small ones are off');
      fx.clear();

      await wear(t);
      await stage(t, calm: true);
      await t.tap(find.text('press'));
      await t.pump(const Duration(milliseconds: 50));
      expect(fx.pieces, 0);

      await ThemeNow.instance.wear(const ThemeChoice(), shop);
      await stage(t);
      await t.tap(find.text('press'));
      await t.pump(const Duration(milliseconds: 50));
      expect(fx.pieces, 0);
    });

    testWidgets('each one is as large as the user wants it, or left out', (t) async {
      await wear(t);
      await stage(t);
      final shown = <double>[];
      for (final z in ThemeSize.values) {
        ThemeNow.instance.choice.value = ThemeNow.instance.choice.value.sized(ThemeMove.like, z);
        fx.clear();
        fx.cue(ThemeCue.like, at: const Offset(50, 50));
        shown.add(fx.scales.firstOrNull ?? 0);
      }
      expect(shown, [0, 0.6, 1, 1.4]);
      fx.clear();
      fx.cue(ThemeCue.tap, at: const Offset(50, 50));
      expect(fx.scales.toSet(), {1.0}, reason: 'the others stay as they were');
    });

    testWidgets('a song that starts by itself throws nothing', (t) async {
      await wear(t);
      await stage(t);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 750))); // the last test's press
      fx.came(ThemeCue.like);
      expect(fx.pieces, 0);
    });
  });

  testWidgets('a theme\'s opening plays and leaves the app there', (t) async {
    hub.put(_at, themeJson(more: {
      'launch': {
        'length': 1.0,
        'items': [
          {'sprite': 'petal', 'x': 150, 'y': 300, 'w': 90, 'keys': [{'t': 0, 'o': 0}, {'t': 0.5, 'o': 1}]},
        ],
      },
    }));
    await wear(t);
    SereneLaunchGate.skipFirstFrameWait = true;
    SereneBoot.resetWarmStart();
    addTearDown(() {
      SereneLaunchGate.skipFirstFrameWait = false;
      ThemeOpening.now = null;
    });
    ThemeOpening.now = await t.runAsync<ThemeOpening?>(() => ThemeOpening.read(ThemeNow.instance.theme.value!, ThemeNow.instance.side!, const Size(1080, 2340)));
    expect(ThemeOpening.now, isNotNull);
    await t.pumpWidget(MaterialApp(builder: (_, c) => SereneFit(child: c!), home: SereneBoot(boot: () async => const Text('home'))));
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(SereneBoot.finished.value, isTrue);
    expect(find.text('home'), findsOneWidget);
    expect(find.byKey(SereneBoot.overlayKey), findsNothing);
    expect(t.takeException(), isNull);
  });
}

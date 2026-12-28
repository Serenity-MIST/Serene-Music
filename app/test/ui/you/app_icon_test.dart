import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/car/nightly.dart';
import 'package:serene_music/core/device/app_icons.dart';
import 'package:serene_music/ui/mobile/you/settings_registry.dart';
import 'package:serene_music/ui/mobile/you/settings_registry_page.dart';
import 'package:serene_music/ui/mobile/you/settings_search.dart' show searchIndex;
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'render360.dart';

class FakeIcons implements AppIcons {
  String on = 'serene';
  bool pins = true, accepts = true, fails = false;
  final pinned = <(String, String, int)>[];
  @override
  Future<String?> current() async => on;
  @override
  Future<void> choose(String id) async {
    if (fails) throw PlatformException(code: 'failed');
    on = id;
  }

  @override
  Future<bool> canPin() async => pins;
  @override
  Future<bool> pin({required String id, required String label, required Uint8List picture}) async {
    pinned.add((id, label, picture.length));
    return accepts;
  }
}

Widget page(FakeIcons icons) => ProviderScope(
  overrides: [appIconsProvider.overrideWithValue(icons)],
  child: host(const RegistryPage(pageId: 'look'), FakeBackend()),
);

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> open(WidgetTester t, FakeIcons icons) async {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
  await t.pumpWidget(page(icons));
  await settle(t);
}

Finder tile(String id) => find.byKey(Key('appIcon:$id'));
Finder tickIn(String id) => find.descendant(of: tile(id), matching: find.byKey(const Key('appIconOn')));

void main() {
  StaggerIn.enabled = false;

  testWidgets('shows three named icons and marks the one Android has on', (t) async {
    final semantics = t.ensureSemantics();
    await open(t, FakeIcons()..on = 'furina');
    for (final n in ['Serene', 'Hu Tao', 'Furina']) {
      expect(find.text(n), findsOneWidget);
    }
    expect(tickIn('furina'), findsOneWidget);
    expect(find.byKey(const Key('appIconOn')), findsOneWidget);
    expect(t.getSemantics(tile('furina')), isSemantics(label: 'Furina icon', isSelected: true, hasTapAction: true));
    expect(t.getSemantics(tile('hutao')), isSemantics(label: 'Hu Tao icon', isSelected: false, hasTapAction: true));
    semantics.dispose();
  });

  testWidgets('choosing one asks Android and moves the mark', (t) async {
    final icons = FakeIcons();
    await open(t, icons);
    await t.tap(tile('hutao'));
    await settle(t);
    expect(icons.on, 'hutao');
    expect(tickIn('hutao'), findsOneWidget);
    expect(tickIn('serene'), findsNothing);
  });

  testWidgets('a refusal leaves the mark where it was', (t) async {
    await open(t, FakeIcons()..fails = true);
    await t.tap(tile('hutao'));
    await settle(t);
    expect(tickIn('serene'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Add to home screen sends the chosen picture and only says added when Android does', (t) async {
    final icons = FakeIcons();
    await open(t, icons);
    await t.tap(find.byKey(const Key('addToHomeScreen')));
    await settle(t);
    // The sheet's pictures are the last ones built.
    await t.tap(tile('furina').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t);
    expect(icons.pinned.single.$1, 'furina');
    expect(icons.pinned.single.$2, 'Serene');
    expect(icons.pinned.single.$3, greaterThan(1000));
    expect(icons.on, 'serene', reason: 'a shortcut leaves the app icon alone');
    expect(find.text('Added to your home screen.'), findsNothing);

    // What Android's answer does: AppIcon.kt, the native channel, Nightly.onCall.
    final n = Nightly(read: (_) async => null, run: () async => '', log: (_) {}, call: (_, [_]) async {});
    await n.onCall(const MethodCall('shortcutAdded', 'furina'));
    await settle(t);
    expect(find.text('Added to your home screen.'), findsOneWidget);
  });

  testWidgets('says so when the home screen refuses', (t) async {
    await open(t, FakeIcons()..accepts = false);
    await t.tap(find.byKey(const Key('addToHomeScreen')));
    await settle(t);
    await t.tap(tile('hutao').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(t);
    expect(find.text("Your home screen didn't accept the shortcut."), findsOneWidget);
  });

  testWidgets('no shortcut button where the home screen has no support', (t) async {
    await open(t, FakeIcons()..pins = false);
    expect(find.byKey(const Key('addToHomeScreen')), findsNothing);
    expect(tile('serene'), findsOneWidget);
  });

  test('a phone setting only, and search finds it', () {
    expect(isPhoneOnly(allSettingEntries.singleWhere((e) => e.actionId == appIconAction)), isTrue);
    expect(searchIndex('launcher icon').map((r) => r.title), contains('App icon'));
  });

  for (final (name, scale) in [('app-icon', 1.0), ('app-icon-1.3x', 1.3)]) {
    testWidgets('render $name 360dp', (t) async {
      final w = ProviderScope(
        overrides: [...hostOverrides(FakeBackend()), appIconsProvider.overrideWithValue(FakeIcons()..on = 'hutao')],
        child: const RegistryPage(pageId: 'look'),
      );
      await t.pumpWidget(phone360(w));
      await t.runAsync(() async {
        for (final c in appIconChoices) {
          await precacheImage(AssetImage(c.asset), t.element(find.byType(RegistryPage)));
        }
      });
      await render360(t, name, w, height: 1500, textScale: scale);
    });
  }
}

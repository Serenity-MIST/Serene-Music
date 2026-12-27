// Look and feel on a PC: what is picked shows at once and is kept.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/design/desktop/pc_kit.dart';
import 'package:serene_music/ui/desktop/pages/pc_look_settings.dart';
import 'package:serene_music/ui/desktop/pages/pc_settings.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import '../browse/fakes.dart';
import '../you/fakes.dart' show FakeBackend;
import 'pc_shell_test.dart' show nav, pumpShell;

void main() {
  setUp(() => desktopOverride = true);
  tearDown(() {
    desktopOverride = null;
    PcLook.reset();
  });

  Future<FakeBackend> open(WidgetTester t) async {
    final b = FakeBackend();
    // Tall enough for every choice to be on screen.
    await pumpShell(t, size: const Size(1366, 2400), more: [
      youBackendProvider.overrideWithValue(b),
      pcPicturePickerProvider.overrideWithValue(() async => 'C:/Pictures/me.jpg'),
      pcPictureKeeperProvider.overrideWithValue((p) async => '/kept/home-1.jpg'),
    ]);
    nav(t).open(const PcSettings(section: PcPart.look));
    await settle(t);
    return b;
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.bySemanticsLabel(label).first);
    await settle(t);
  }

  testWidgets('sizes, corners, strength and picture', (t) async {
    final b = await open(t);
    await tap(t, 'Dark');
    await tap(t, 'Extra round');
    await tap(t, 'City');
    await tap(t, 'Extra large');
    await tap(t, 'Big');
    expect([PcLook.glow.value, PcLook.corners.value, PcLook.picture.value, PcLook.size.value, PcLook.big.value], [PcGlow.dark, PcCorners.more, PcPicture.city, PcZoom.huge, PcBig.big]);
    expect(await b.getDeviceSetting(PcLook.pictureKey), '"city"');
    expect(await b.getDeviceSetting(PcLook.sizeKey), '"huge"');
    // And all of it back.
    await t.tap(find.text('Reset').first);
    await settle(t);
    expect([PcLook.glow.value, PcLook.corners.value, PcLook.picture.value, PcLook.size.value, PcLook.big.value], [PcGlow.strong, PcCorners.round, PcPicture.gate, PcZoom.normal, PcBig.normal]);
    expect(await b.getDeviceSetting(PcLook.sizeKey), '"normal"');
  });

  testWidgets('a colour typed by its code, for the app and for what is on', (t) async {
    final b = await open(t);
    // The first "Your own" is the app's colour, the second is the accent.
    for (final (i, code, key) in [(0, '#7a1f3d', PcTheme.settingKey), (1, '#ffcc55', PcLook.accentKey)]) {
      await t.tap(find.bySemanticsLabel(RegExp('^Your own')).at(i));
      await settle(t);
      await t.enterText(find.descendant(of: find.byType(PcMixer), matching: find.byType(TextField)), code);
      await settle(t);
      await t.tap(find.text('Done'));
      await settle(t);
      expect(find.byType(PcMixer), findsNothing);
      expect(await b.getDeviceSetting(key), '"$code"');
    }
    expect(PcTheme.now.value.name, '#7a1f3d');
    expect(hexOf(PcLook.on), '#ffcc55');
  });

  testWidgets('moving a colour line changes the app as it moves', (t) async {
    await open(t);
    await t.tap(find.bySemanticsLabel(RegExp('^Your own')).first);
    await settle(t);
    await t.tapAt(t.getCenter(find.byType(PcSlider).hitTestable().first));
    await settle(t);
    // The middle of the wheel is a blue green.
    expect(PcTheme.now.value.hue, closeTo(180, 4));
  });

  testWidgets('a picture of your own is copied, kept and shown', (t) async {
    final b = await open(t);
    await t.tap(find.bySemanticsLabel(RegExp('^Your own')).last);
    await settle(t);
    expect(PcLook.picture.value, PcPicture.own);
    expect(await b.getDeviceSetting(PcLook.ownPictureKey), '"/kept/home-1.jpg"');
    expect(await b.getDeviceSetting(PcLook.pictureKey), '"own"');
    expect(t.takeException(), isNull);
  });
}

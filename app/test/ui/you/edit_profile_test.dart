import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/edit_profile.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
}

const _session = api.AuthSession(userId: 'u', email: 'test@example.com', isAnonymous: false, expiresAt: 0);

/// A real 4 x 2 PNG on disk, so Image.file has something to draw.
Future<String> _png(WidgetTester t, {int w = 4, int h = 2}) async {
  late String path;
  await t.runAsync(() async {
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFF2A541));
    final img = await rec.endRecording().toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final f = File('${Directory.systemTemp.path}/serene-test-${DateTime.now().microsecondsSinceEpoch}.png');
    await f.writeAsBytes(data!.buffer.asUint8List());
    path = f.path;
  });
  addTearDown(() => File(path).existsSync() ? File(path).deleteSync() : null);
  return path;
}

Widget _app(FakeBackend b, {String? picked}) => ProviderScope(
  overrides: [
    youBackendProvider.overrideWithValue(b),
    ...testStateOverrides,
    avatarPickerProvider.overrideWithValue(() async => picked),
    audioSettingsProvider.overrideWith(FakeAudio.new),
    privateSessionProvider.overrideWith(FakePrivate.new),
  ],
  child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: ProfilePage())),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.reset);
  }


  testWidgets('editing and saving the name shows it on Profile', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(_app(b));
    await settle(t);
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Phone');
    await t.tap(find.byKey(const Key('profileCard')));
    await settle(t);
    expect(find.text('Edit profile'), findsOneWidget);
    await t.enterText(find.byKey(const Key('displayNameField')), '  Sam  ');
    await t.tap(find.text('Save'));
    await settle(t);
    expect(find.text('Edit profile'), findsNothing);
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Sam');
    expect(b.profileName, 'Sam');
    expect(b.calls, contains('name:Sam'));
  });

  testWidgets('the name is limited to 40 characters', (t) async {
    tall(t);
    await t.pumpWidget(_app(FakeBackend()));
    await settle(t);
    await t.tap(find.byKey(const Key('profileCard')));
    await settle(t);
    await t.enterText(find.byKey(const Key('displayNameField')), 'x' * 60);
    await t.pump();
    expect(t.widget<TextField>(find.byKey(const Key('displayNameField'))).controller!.text.length, 40);
  });

  testWidgets('Cancel saves nothing', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(_app(b));
    await settle(t);
    await t.tap(find.byKey(const Key('profileCard')));
    await settle(t);
    await t.enterText(find.byKey(const Key('displayNameField')), 'Nobody');
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(b.profileName, isNull);
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Phone');
  });

  testWidgets('the email is not shown on Profile when signed in', (t) async {
    tall(t);
    await t.pumpWidget(_app(AccountFakeBackend(session: _session)));
    await settle(t);
    expect(find.text('test@example.com'), findsNothing);
    expect(find.textContaining('test@example.com'), findsNothing);
    expect(find.byKey(const Key('signedInPill')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Phone');
  });

  testWidgets('a picked picture shows in the ring, and Remove picture falls back to the initial', (t) async {
    tall(t);
    final png = await _png(t);
    final b = FakeBackend();
    b.profileName = 'Sam';
    await t.pumpWidget(_app(b, picked: png));
    await settle(t);
    expect(find.byKey(const Key('profilePicture')), findsNothing);
    expect(find.text('S'), findsOneWidget);

    await t.tap(find.byKey(const Key('profileCard')));
    await settle(t);
    await t.tap(find.byKey(const Key('pickPicture')));
    await settle(t);
    expect(find.byKey(const Key('removePicture')), findsOneWidget);
    await t.tap(find.text('Save'));
    await settle(t);
    expect(b.profileAvatar, png);
    expect(find.byKey(const Key('profilePicture')), findsOneWidget);

    await t.tap(find.byKey(const Key('profileCard')));
    await settle(t);
    await t.tap(find.byKey(const Key('removePicture')));
    await settle(t);
    await t.tap(find.text('Save'));
    await settle(t);
    expect(b.profileAvatar, isNull);
    expect(b.calls, contains('avatar:'));
    expect(find.byKey(const Key('profilePicture')), findsNothing);
    expect(find.text('S'), findsOneWidget);
  });

  testWidgets('a refused picture shows the friendly message and keeps the old picture', (t) async {
    tall(t);
    final png = await _png(t);
    final b = FakeBackend()
      ..profileName = 'Sam'
      ..avatarError = 'Use a PNG, JPEG or WebP picture';
    await t.pumpWidget(_app(b, picked: png));
    await settle(t);
    await t.tap(find.byKey(const Key('profileCard')));
    await settle(t);
    await t.tap(find.byKey(const Key('pickPicture')));
    await settle(t);
    await t.tap(find.text('Save'));
    await settle(t);
    expect(find.text('Use a PNG, JPEG or WebP picture.'), findsOneWidget);
    expect(b.profileAvatar, isNull);
    expect(find.text('Edit profile'), findsOneWidget, reason: 'the dialog stays open');
    expect(find.byKey(const Key('removePicture')), findsNothing, reason: 'back to the old (no) picture');
  });

  testWidgets('the signed-in account panel has an Edit profile row', (t) async {
    tall(t);
    await t.pumpWidget(_app(AccountFakeBackend(session: _session)));
    await settle(t);
    await t.tap(find.byKey(const Key('syncRow')).first);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Signed in as test@example.com'), findsOneWidget);
    await t.tap(find.byKey(const Key('editProfileRow')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('displayNameField')), findsOneWidget);
  });

  testWidgets('cropSquareToFile makes a centred square', (t) async {
    final png = await _png(t, w: 8, h: 4);
    late int w, h;
    await t.runAsync(() async {
      final out = await cropSquareToFile(png);
      addTearDown(() => File(out).deleteSync());
      final codec = await ui.instantiateImageCodec(await File(out).readAsBytes());
      final img = (await codec.getNextFrame()).image;
      w = img.width;
      h = img.height;
    });
    expect((w, h), (4, 4));
  });
}

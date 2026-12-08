import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/diagnostics/crash_log.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart';
import 'package:serene_music/ui/mobile/you/crash_log_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/update_providers.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

/// In-memory log so the page test needs no real file work.
class _MemLog extends CrashLog {
  _MemLog(this.items) : super(Directory('unused'));
  List<CrashEntry> items;
  @override
  Future<List<CrashEntry>> read() async => items;
  @override
  Future<void> clear() async => items = [];
}

class _PrivateOn extends PrivateSessionNotifier {
  @override
  Future<bool> build() async => true;
}

const _release = '{"tag_name":"v9.0.0","html_url":"https://example.test/r","body":"n","assets":[]}';

Widget app(Widget child, FakeBackend b, {List<Override> extra = const [], bool priv = false}) => ProviderScope(
  overrides: [
    youBackendProvider.overrideWithValue(b),
    ...testStateOverrides,
    audioSettingsProvider.overrideWith(FakeAudio.new),
    privateSessionProvider.overrideWith(priv ? _PrivateOn.new : FakePrivate.new),
    ...extra,
  ],
  child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: child)),
);

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  StaggerIn.enabled = false;
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('crash log page: empty state', (t) async {
    tall(t);
    await t.pumpWidget(app(const CrashLogPage(), FakeBackend(), extra: [crashLogProvider.overrideWithValue(null)]));
    await settle(t);
    expect(find.text('No crashes logged'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
  });

  testWidgets('crash log page: newest first, clear asks first', (t) async {
    tall(t);
    final log = _MemLog([
      CrashEntry(time: DateTime.utc(2026, 1, 2), version: '0.1.0', error: 'newer failure', stack: 's'),
      CrashEntry(time: DateTime.utc(2026, 1, 1), version: '0.1.0', error: 'older failure', stack: 's'),
    ]);
    await t.pumpWidget(app(const CrashLogPage(), FakeBackend(), extra: [crashLogProvider.overrideWithValue(log)]));
    await settle(t);
    final newer = t.getTopLeft(find.text('newer failure')).dy;
    final older = t.getTopLeft(find.text('older failure')).dy;
    expect(newer, lessThan(older));
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);

    await t.tap(find.text('Clear'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Clear the crash log?'), findsOneWidget);
    expect((await log.read()), hasLength(2)); // nothing cleared yet
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect((await log.read()), hasLength(2));

    await t.tap(find.text('Clear'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.tap(find.widgetWithText(PrimaryButton, 'Clear'));
    await settle(t);
    expect(find.text('No crashes logged'), findsOneWidget);
  });

  testWidgets('about page: no repo typed asks the default Serene repo', (t) async {
    tall(t);
    Uri? fetched;
    final b = FakeBackend();
    await t.pumpWidget(app(const AboutPage(), b, extra: [
      releaseFetcherProvider.overrideWithValue((u) async {
        fetched = u;
        return _release;
      }),
    ]));
    await settle(t);
    expect(find.text('About Serene'), findsOneWidget);
    expect(find.text('Tap to check'), findsOneWidget);
    expect(find.text('0.2.0'), findsOneWidget);
    expect(find.text('0.9.9-core'), findsOneWidget);
    expect(find.text('MIT'), findsOneWidget);
    await t.tap(find.text('Check for updates'));
    await settle(t);
    expect(fetched.toString(), 'https://api.github.com/repos/Serenity-MIST/Serene-Music/releases/latest');
    expect(find.text('Version 9.0.0 is available'), findsOneWidget);
  });

  testWidgets('about page: saving a repo then checking finds an update', (t) async {
    tall(t);
    final opened = <Uri>[];
    final b = FakeBackend();
    await t.pumpWidget(app(const AboutPage(), b, extra: [
      releaseFetcherProvider.overrideWithValue((_) async => _release),
      urlOpenerProvider.overrideWithValue((u) async {
        opened.add(u);
        return true;
      }),
    ]));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, '').last, 'o/r');
    await t.tap(find.text('Save'));
    await settle(t);
    expect(b.settings['update_repo'], '"o/r"');
    await t.tap(find.text('Check for updates'));
    await settle(t);
    expect(find.text('Version 9.0.0 is available'), findsOneWidget);
    await t.tap(find.text('Check for updates'));
    await settle(t);
    expect(opened.single.toString(), 'https://example.test/r');
  });

  testWidgets('automatic check runs once a day and shows the card on Profile', (t) async {
    tall(t);
    var fetches = 0;
    final b = FakeBackend()..settings['update_repo'] = '"o/r"';
    final extra = <Override>[
      releaseFetcherProvider.overrideWithValue((_) async {
        fetches++;
        return _release;
      }),
    ];
    await t.pumpWidget(app(const ProfilePage(), b, extra: extra));
    await settle(t);
    expect(find.byKey(const Key('updateCard')), findsNothing);
    final c = ProviderScope.containerOf(t.element(find.byType(ProfilePage)));
    await c.read(updateProvider.notifier).autoCheck();
    await settle(t);
    expect(fetches, 1);
    expect(find.byKey(const Key('updateCard')), findsOneWidget);
    expect(find.text('Update available · v9.0.0'), findsOneWidget);

    // Within a day: no second fetch, but the pill still comes back from the saved result.
    final c2 = ProviderContainer(overrides: [
      youBackendProvider.overrideWithValue(b),
      releaseFetcherProvider.overrideWithValue((_) async {
        fetches++;
        return _release;
      }),
    ]);
    addTearDown(c2.dispose);
    await c2.read(updateProvider.notifier).autoCheck();
    expect(fetches, 1);
    expect(c2.read(updateProvider), isNotNull);
  });

  testWidgets('automatic check is silent on errors and with no repo', (t) async {
    final b = FakeBackend();
    final c = ProviderContainer(overrides: [
      youBackendProvider.overrideWithValue(b),
      releaseFetcherProvider.overrideWithValue((_) async => throw const SocketException('x')),
    ]);
    addTearDown(c.dispose);
    await c.read(updateProvider.notifier).autoCheck();
    expect(c.read(updateProvider), isNull);
    b.settings['update_repo'] = '"o/r"';
    await c.read(updateProvider.notifier).autoCheck();
    expect(c.read(updateProvider), isNull);
  });

  testWidgets('profile shows a Private session pill only when it is on', (t) async {
    tall(t);
    await t.pumpWidget(app(const ProfilePage(), FakeBackend()));
    await settle(t);
    expect(find.byKey(const Key('privatePill')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app(const ProfilePage(), FakeBackend(), priv: true));
    await settle(t);
    expect(find.byKey(const Key('privatePill')), findsOneWidget);
    expect(find.text('Private session'), findsOneWidget);
  });
}

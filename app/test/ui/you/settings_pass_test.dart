// Settings full pass (10 Dec): one row style, Data saver lock, nothing-to-reset, the Alarm
// page with the Sleep timer, the lock-screen preview, Pause when volume is 0, page titles.
// Runs on GitHub: dart test/ui/you/settings_pass_test.dart is not used; this is a flutter test file.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';
import 'package:serene_music/ui/mobile/you/alarm_page.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/setting_anchor.dart' show openSettingAt;
import 'package:serene_music/ui/mobile/you/settings_search.dart' show searchIndex;
import 'package:serene_music/ui/mobile/you/hidden_page.dart';
import 'package:serene_music/ui/mobile/you/music_folders.dart' show MusicFoldersPage;
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/settings_registry.dart';
import 'package:serene_music/ui/mobile/you/settings_registry_page.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import '../../../tool/compare/harness.dart' show loadSereneFonts;

import 'fakes.dart';
import 'mockup_b.dart' as b;

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 6000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
}

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
}

class _SaverAudio extends FakeAudio {
  @override
  Future<api.AudioSettings> build() async => const api.AudioSettings(
    wifiQuality: api.StreamQuality.lossless,
    mobileQuality: api.StreamQuality.high,
    downloadQuality: api.StreamQuality.lossless,
    dataSaver: true,
    normalisation: true,
    mono: false,
    balance: 0,
  );
}

class _ShelfStore implements HomeShelfStore {
  _ShelfStore(this.json);
  String? json;
  @override
  Future<String?> load() async => json;
  @override
  Future<void> save(String j) async => json = j;
}

Widget _hostWith(Widget child, FakeBackend backend, {HomeShelfStore? shelves, FakeAudio? audio}) => ProviderScope(
  overrides: [
    youBackendProvider.overrideWithValue(backend),
    ...testStateOverrides,
    audioSettingsProvider.overrideWith(() => audio ?? FakeAudio()),
    privateSessionProvider.overrideWith(FakePrivate.new),
    if (shelves != null) homeShelfStoreProvider.overrideWithValue(shelves),
  ],
  child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: child)),
);

TextStyle? _styleOf(WidgetTester t, String text) => t.widget<Text>(find.text(text).first).style;

void main() {
  StaggerIn.enabled = false;

  group('one row style', () {
    testWidgets('a Playback row and a Registry row have the same title weight, subtitle style and height', (t) async {
      tall(t);
      await loadSereneFonts();
      await t.pumpWidget(_hostWith(const PlaybackPage(), FakeBackend()));
      await settle(t);
      final playbackRow = find.ancestor(of: find.text('Data saver'), matching: find.byType(MkItem)).first;
      final playbackHeight = t.getSize(playbackRow).height;
      final playbackTitle = _styleOf(t, 'Data saver');
      final playbackSub = _styleOf(t, 'Use less mobile data');
      // A registry row on the same page (Autoplay, drawn from the registry).
      final registryRow = find.ancestor(of: find.text('Autoplay and suggestions'), matching: find.byType(MkItem)).first;
      expect(_styleOf(t, 'Autoplay and suggestions')!.fontWeight, playbackTitle!.fontWeight);
      expect(playbackTitle.fontWeight, SereneType.row.fontWeight);
      expect(_styleOf(t, 'Keep playing similar songs when your queue ends.')!.fontWeight, playbackSub!.fontWeight);
      expect(_styleOf(t, 'Keep playing similar songs when your queue ends.')!.fontSize, playbackSub.fontSize);
      expect(t.getSize(registryRow).height, greaterThanOrEqualTo(playbackHeight));
      // A choice card: its title and its options use the same weight as a switch row.
      expect(_styleOf(t, 'Fade on play and pause')!.fontWeight, playbackTitle.fontWeight);
      expect(_styleOf(t, 'Short (150 ms)')!.fontWeight, playbackTitle.fontWeight);
    });

    testWidgets('a Registry page row and a Playback row are the same height when both have one line of text', (t) async {
      tall(t);
      await loadSereneFonts();
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'look'), FakeBackend()));
      await settle(t);
      final lookHeight = t.getSize(find.ancestor(of: find.text('Mini player glow'), matching: find.byType(MkItem)).first).height;
      final lookTitle = _styleOf(t, 'Mini player glow');
      await t.pumpWidget(_hostWith(const PlaybackPage(), FakeBackend()));
      await settle(t);
      final saverHeight = t.getSize(find.ancestor(of: find.text('Data saver'), matching: find.byType(MkItem)).first).height;
      expect(lookHeight, saverHeight);
      expect(_styleOf(t, 'Data saver')!.fontWeight, lookTitle!.fontWeight);
    });

    testWidgets('choices sit inside a card on the registry pages (no bold title floating outside)', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'library'), FakeBackend()));
      await settle(t);
      final card = find.ancestor(of: find.text('Ignore short files'), matching: find.byType(MkGroup));
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Skip files under 15 seconds')), findsOneWidget);
    });
  });

  group('S8 Data saver', () {
    testWidgets('with Data saver on, Mobile data shows Low, is locked and says why', (t) async {
      tall(t);
      final audio = _SaverAudio();
      await t.pumpWidget(_hostWith(const PlaybackPage(), FakeBackend(), audio: audio));
      await settle(t);
      expect(find.text('Data saver is on'), findsOneWidget);
      final card = find.ancestor(of: find.text('Mobile data'), matching: find.byType(MkGroup)).first;
      final seg = t.widget<SereneSegmented<int>>(find.descendant(of: card, matching: find.byType(SereneSegmented<int>)));
      expect(seg.selected, 0); // Low
      expect(seg.onChanged, isNull);
      await t.tap(find.descendant(of: card, matching: find.text('Very high')), warnIfMissed: false);
      await settle(t);
      expect(audio.saved, isEmpty);
      // Wi-Fi stays free to change.
      final wifi = find.ancestor(of: find.text('Wi-Fi'), matching: find.byType(MkGroup)).first;
      expect(t.widget<SereneSegmented<int>>(find.descendant(of: wifi, matching: find.byType(SereneSegmented<int>))).onChanged, isNotNull);
    });

    testWidgets('with Data saver off, Mobile data is free and has no note', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const PlaybackPage(), FakeBackend()));
      await settle(t);
      expect(find.text('Data saver is on'), findsNothing);
      final card = find.ancestor(of: find.text('Mobile data'), matching: find.byType(MkGroup)).first;
      expect(t.widget<SereneSegmented<int>>(find.descendant(of: card, matching: find.byType(SereneSegmented<int>))).onChanged, isNotNull);
    });
  });

  group('nothing to reset', () {
    testWidgets('S15: Lyrics timing Reset is off when no songs are adjusted, on when some are', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'lyrics'), FakeBackend()));
      await settle(t);
      expect(find.textContaining('No songs adjusted'), findsOneWidget);
      expect(find.byKey(const Key('nothingToReset:lyrics_offsets')), findsOneWidget);
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Reset lyrics timing?'), findsNothing);

      final b2 = FakeBackend()..settings['lyrics_offsets'] = '{"a":120}';
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'lyrics'), b2));
      await settle(t);
      expect(find.byKey(const Key('nothingToReset:lyrics_offsets')), findsNothing);
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Reset lyrics timing?'), findsOneWidget);
    });

    testWidgets('S23: Reset Home layout is off while Home is the default', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'look'), FakeBackend(), shelves: _ShelfStore(null)));
      await settle(t);
      expect(find.byKey(const Key('nothingToReset:home.shelves')), findsOneWidget);
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Reset Home layout?'), findsNothing);
    });

    testWidgets('S23: after a Home change Reset asks first, resets, and turns itself off again', (t) async {
      tall(t);
      final store = _ShelfStore(encodeShelves([for (final p in defaultShelves()) p.id == 'mood' ? p.withHidden(true) : p]));
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'look'), FakeBackend(), shelves: store));
      await settle(t);
      expect(find.byKey(const Key('nothingToReset:home.shelves')), findsNothing);
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Reset Home layout?'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.textContaining('Home layout reset.'), findsOneWidget);
      expect(find.byKey(const Key('nothingToReset:home.shelves')), findsOneWidget);
      expect(parseShelves(store.json), defaultShelves());
    });
  });

  group('S18 Alarm and the Sleep timer', () {
    testWidgets('the Alarm page has the Sleep timer section, and the choice saves', (t) async {
      tall(t);
      final be = b.MockupBackend();
      await t.pumpWidget(ProviderScope(overrides: b.mockupOverrides(be), child: MaterialApp(theme: sereneTheme(), home: const AlarmPage())));
      await settle(t);
      expect(find.text('Sleep timer'), findsOneWidget); // the section label
      expect(find.text('Sleep timer fade'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('choice:sleep_fade_seconds:10')));
      await t.tap(find.byKey(const Key('choice:sleep_fade_seconds:10')));
      await settle(t);
      expect(be.settings['sleep_fade_seconds'], '10');
    });

    testWidgets('Playback no longer carries the Sleep timer fade, and its Alarm row says what is inside', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const PlaybackPage(), FakeBackend()));
      await settle(t);
      expect(find.text('Sleep timer fade'), findsNothing);
      await t.scrollUntilVisible(find.text('Alarm'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Sleep timer fade'), findsNothing);
      expect(find.text('Alarm'), findsOneWidget);
      expect(find.textContaining('sleep timer'), findsOneWidget);
    });

    test('the Sleep timer fade is still a registry entry, so search finds it', () {
      expect(searchSettings('sleep fade').map((e) => e.key), contains('sleep_fade_seconds'));
    });
  });

  group('S19 lock-screen preview', () {
    testWidgets('the preview is dimmed, ignores taps and says it is a preview', (t) async {
      tall(t);
      final be = b.MockupBackend();
      await t.pumpWidget(ProviderScope(overrides: b.mockupOverrides(be), child: MaterialApp(theme: sereneTheme(), home: const AlarmPage())));
      await settle(t);
      expect(find.text('Lock screen preview'), findsOneWidget);
      final preview = find.byKey(const Key('lockPreview'));
      expect(preview, findsOneWidget);
      expect(t.widget<Opacity>(preview).opacity, lessThan(1));
      final blockers = find.ancestor(of: find.text('Stop'), matching: find.byType(IgnorePointer));
      expect(blockers, findsWidgets);
      expect(blockers.evaluate().any((e) => (e.widget as IgnorePointer).ignoring), isTrue);
      await t.tap(find.text('Stop'), warnIfMissed: false);
      await settle(t);
      expect(be.settings['alarm_on'], isNot('false')); // the alarm is untouched
    });

    testWidgets('the wake-up subtitle may wrap to two lines', (t) async {
      tall(t);
      await t.pumpWidget(ProviderScope(overrides: b.mockupOverrides(), child: MaterialApp(theme: sereneTheme(), home: const AlarmPage())));
      await settle(t);
      expect(t.widget<Text>(find.text('Mara Ellis · Low Tide')).maxLines, 2);
    });
  });

  group('S21 jump to a far row', () {
    testWidgets('opening Playback at "Lower the volume for notifications" scrolls it into view and glows it', (t) async {
      t.view.physicalSize = const Size(360, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_hostWith(
        Builder(builder: (c) => TextButton(onPressed: () => openSettingAt<void>(c, const PlaybackPage(), 'duck_on_notification'), child: const Text('go'))),
        FakeBackend(),
      ));
      await t.tap(find.text('go'));
      final row = find.text('Lower the volume for notifications');
      bool glowing() => find
          .ancestor(of: row, matching: find.byType(DecoratedBox))
          .evaluate()
          .map((e) => (e.widget as DecoratedBox).decoration)
          .whereType<BoxDecoration>()
          .any((d) => d.color != null && d.color!.a > 0 && d.color!.a < 0.3);
      var glowed = false;
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 200));
        if (row.evaluate().isNotEmpty && glowing()) glowed = true;
      }
      expect(row, findsOneWidget);
      final top = t.getTopLeft(row).dy;
      expect(top, greaterThan(0));
      expect(top, lessThan(640));
      expect(glowed, isTrue, reason: 'the row glowed while it came into view');
      await t.pump(const Duration(seconds: 3));
    });
  });

  group('S33 balance and skip silence are hidden', () {
    testWidgets('Playback shows neither, and no slider', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const PlaybackPage(), FakeBackend()));
      await settle(t);
      for (final word in ['alance', 'Left', 'Right', 'Skip silence', 'silence']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
      expect(find.byType(SereneSlider), findsNothing);
    });

    test('search finds neither, and the saved key stays readable', () {
      expect(searchSettings('balance'), isEmpty);
      expect(searchSettings('silence'), isEmpty);
      expect(searchIndex('balance'), isEmpty);
      expect(searchIndex('silence'), isEmpty);
      expect(entryForKey('skip_silence'), isNull);
    });
  });

  group('S31 Pause when volume is 0', () {
    testWidgets('Playback has the row under Headphones and calls and it saves the device key', (t) async {
      tall(t);
      final be = FakeBackend();
      await t.pumpWidget(_hostWith(const PlaybackPage(), be));
      await settle(t);
      await t.ensureVisible(find.text('Pause when volume is 0'));
      await t.tap(find.text('Pause when volume is 0'));
      await settle(t);
      expect(be.settings['pause_on_volume_zero'], 'true');
      expect(be.accountSettings.containsKey('pause_on_volume_zero'), isFalse);
    });

    test('the entry is on the device store and read by the player', () {
      final e = entryForKey('pause_on_volume_zero')!;
      expect(e.store, SettingStore.device);
      expect(e.page, 'playback');
      expect(e.section, 'Headphones and calls');
      expect(e.def, false);
    });

    test('S32: the resume row says when it resumes, kept short', () {
      final e = entryForKey('resume_on_connect')!;
      expect(e.subtitle, contains('10 min'));
      expect(e.subtitle!.length, lessThan(80));
    });
  });

  group('S10 S11 page titles', () {
    testWidgets('Notifications has no widgets word and no empty Downloads heading', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'notifications'), FakeBackend()));
      await settle(t);
      expect(pageById('notifications').title, 'Notifications');
      expect(find.text('Downloads'), findsNothing);
      expect(find.textContaining('quiet progress line'), findsNothing);
      expect(find.text('Like button in the notification'), findsOneWidget);
    });

    testWidgets('the Settings home row names are the page titles', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const SettingsPage(), FakeBackend()));
      await settle(t);
      expect(find.text('History and stats'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Listening history and stats'), findsNothing);
      expect(find.text('Notifications and widgets'), findsNothing);
    });

    testWidgets('every settings page title fits one line at 360 dp and text 1.3x', (t) async {
      await loadSereneFonts();
      // Layout is 400 wide, scaled to 360 dp: side gutters, the back circle and its gap are taken off.
      const scale = SereneSizes.testScale;
      final avail = 400 - 2 * SereneSpace.gutter - SereneSizes.iconButton / scale - 12 / scale;
      final titles = {
        for (final p in settingPages) p.title,
        'Alarm', // the switch beside it takes room too, see below
        'Hidden',
        'Listening history', // history_page.dart
      };
      for (final title in titles) {
        final p = TextPainter(
          text: TextSpan(text: title, style: SereneType.title),
          textDirection: TextDirection.ltr,
          textScaler: const TextScaler.linear(1.3),
        )..layout();
        final room = title == 'Alarm' ? avail - 8 / scale - 60 : avail;
        expect(p.width, lessThanOrEqualTo(room), reason: '$title is ${p.width.toStringAsFixed(0)} wide, room $room');
        p.dispose();
      }
    });

    testWidgets('Library > Music folders opens the Music folders page', (t) async {
      tall(t);
      await t.pumpWidget(_hostWith(const RegistryPage(pageId: 'library'), FakeBackend()));
      await settle(t);
      await t.tap(find.text('Music folders'));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(MusicFoldersPage), findsOneWidget);
    });

    testWidgets('Hidden still builds (its labels use the token gaps)', (t) async {
      tall(t);
      await t.pumpWidget(ProviderScope(overrides: b.mockupOverrides(), child: MaterialApp(theme: sereneTheme(), home: const HiddenPage())));
      await settle(t);
      expect(find.text('Hidden'), findsWidgets);
    });
  });
}

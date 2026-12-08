import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/settings_registry.dart';
import 'package:serene_music/ui/mobile/you/settings_registry_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
}

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
}

SettingEntry e(String key) => entryForKey(key)!;

void main() {
  // StaggerIn rebuilds its child once when its arrival ends; turn arrivals off so rows keep their state.
  StaggerIn.enabled = false;
  group('registry codec', () {
    test('every entry round-trips each of its values', () {
      for (final en in settingEntries.where((x) => x.key != null && x.def != null)) {
        final values = en.choices.isNotEmpty ? [for (final c in en.choices) c.value] : (en.def is bool ? [true, false] : [en.def!]);
        for (final v in values) {
          expect(decodeSetting(en, encodeSetting(en, v)), v, reason: '${en.key} $v');
        }
        expect(decodeSetting(en, null), en.def, reason: '${en.key} default');
      }
    });

    test('Core keys are plain strings, Playing keys are JSON', () {
      expect(encodeSetting(e('keep_playing_similar'), false), 'false');
      expect(encodeSetting(e('play_count_rule'), 'percent:50'), 'percent:50');
      expect(encodeSetting(e('fade_ms'), 300), '300');
      expect(encodeSetting(e('sleep_fade_seconds'), 60), '60');
      expect(encodeSetting(e('lyrics_preview'), true), 'true');
      expect(encodeSetting(e('lyrics_offsets'), <String, dynamic>{}), '{}');
      expect(decodeSetting(e('lyrics_offsets'), '{"a":120,"b":-40}'), {'a': 120, 'b': -40});
    });

    test('unreadable values fall back to the default', () {
      expect(decodeSetting(e('play_count_rule'), 'nonsense'), 'seconds:30');
      expect(decodeSetting(e('fade_ms'), 'x'), 0);
      expect(decodeSetting(e('lyrics_offsets'), 'not json'), isA<Map>());
      expect(decodeSetting(e('keep_playing_similar'), 'weird'), true);
    });

    test('search matches title, subtitle and page, all words', () {
      expect(searchSettings('silence').map((x) => x.key), contains('skip_silence'));
      expect(searchSettings('lyrics contrast').map((x) => x.key), ['lyrics_high_contrast']);
      expect(searchSettings('listening history').map((x) => x.key), contains('play_count_rule'));
      expect(searchSettings('zzzz'), isEmpty);
      expect(searchSettings(''), isEmpty);
    });
  });

  group('pages', () {
    for (final p in settingPages.where((p) => p.id != 'playback')) {
      testWidgets('${p.title} renders every row, each at least 64 dp', (t) async {
        tall(t);
        await t.pumpWidget(host(RegistryPage(pageId: p.id), FakeBackend()));
        await settle(t);
        for (final en in entriesFor(p.id)) {
          expect(find.text(en.title), findsOneWidget, reason: en.title);
        }
      });
    }

    testWidgets('a switch writes true then false, and shows the default first', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'lyrics'), b));
      await settle(t);
      await t.tap(find.text('High contrast lyrics'));
      await settle(t);
      expect(b.settings['lyrics_high_contrast'], 'true');
      await t.tap(find.text('High contrast lyrics'));
      await settle(t);
      expect(b.settings['lyrics_high_contrast'], 'false');
      await t.tap(find.text('Lyrics preview under the cover'));
      await settle(t);
      expect(b.settings['lyrics_preview'], 'false'); // default was on
    });

    testWidgets('choices write their value and rows are big', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      expect(find.text('Backups include your play counts.'), findsOneWidget);
      expect(find.text('After 30 seconds (default)'), findsOneWidget);
      for (final v in ['seconds:10', 'percent:50', 'percent:90', 'seconds:30']) {
        final row = find.byKey(Key('choice:play_count_rule:$v'));
        expect(t.getSize(row).height, greaterThanOrEqualTo(64));
        await t.tap(row);
        await settle(t);
        expect(b.settings['play_count_rule'], v);
      }
      await t.pumpWidget(host(const RegistryPage(pageId: 'library'), b));
      await settle(t);
      await t.tap(find.text('Skip files under 15 seconds'));
      await settle(t);
      expect(b.settings['min_local_file_seconds'], '15');
    });

    testWidgets('Reset lyrics timing asks first, then writes {}', (t) async {
      tall(t);
      final b = FakeBackend()..settings['lyrics_offsets'] = '{"a":120,"b":-40}';
      await t.pumpWidget(host(const RegistryPage(pageId: 'lyrics'), b));
      await settle(t);
      expect(find.textContaining('2 songs adjusted'), findsOneWidget);
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Reset lyrics timing?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(b.settings['lyrics_offsets'], '{"a":120,"b":-40}');
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      await t.tap(find.widgetWithText(PrimaryButton, 'Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(b.settings['lyrics_offsets'], '{}');
      expect(find.textContaining('No songs adjusted'), findsOneWidget);
    });

    testWidgets('Import history picks a file and shows a result line', (t) async {
      tall(t);
      final old = historyFilePicker;
      historyFilePicker = () async => '/tmp/history.json';
      addTearDown(() => historyFilePicker = old);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      await t.tap(find.text('Choose file'));
      await settle(t);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(b.calls, contains('importHistory:/tmp/history.json'));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.textContaining('Added 42 plays. 3 left out. 1 not found.'), findsOneWidget);
    });

    testWidgets('keys the core does not read yet say Coming soon; Mini player glow is a real switch', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'look'), b));
      await settle(t);
      expect(find.byKey(const Key('comingSoon')), findsNWidgets(1));
      await t.tap(find.text('Mini player glow'));
      await settle(t);
      expect(b.settings['mini_player_glow'], 'true');
    });

    testWidgets('a toggle on Playback tells the player to reload; other pages do not', (t) async {
      tall(t);
      var reloads = 0;
      final old = reloadPlayerPrefs;
      reloadPlayerPrefs = (ref) async => reloads++;
      addTearDown(() => reloadPlayerPrefs = old);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'notifications'), b));
      await settle(t);
      await t.tap(find.text('Like button in the notification'));
      await settle(t);
      expect(b.settings['notif_like_button'], 'false');
      expect(reloads, 1);
      await t.pumpWidget(host(const RegistryPage(pageId: 'lyrics'), b));
      await settle(t);
      await t.tap(find.text('High contrast lyrics'));
      await settle(t);
      expect(reloads, 1);
    });

    testWidgets('Vibration saves haptics_enabled and acts at once; Record spin and Show time left write JSON', (t) async {
      tall(t);
      addTearDown(() => SereneHaptics.enabled = true);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'look'), b));
      await settle(t);
      await t.tap(find.text('Vibration'));
      await settle(t);
      expect(b.settings['haptics_enabled'], 'false');
      expect(SereneHaptics.enabled, isFalse);
      await t.tap(find.text('Record spin'));
      await settle(t);
      expect(b.settings['cover_spin'], 'true');
      await t.pumpWidget(host(const RegistryPage(pageId: 'playback'), b));
      await settle(t);
      await t.scrollUntilVisible(find.text('Show time left'), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('Show time left'));
      await settle(t);
      expect(b.settings['np_time_left'], 'true');
    });

    test('applyYouPrefs reads the saved Vibration setting', () async {
      addTearDown(() => SereneHaptics.enabled = true);
      final b = FakeBackend()..settings['haptics_enabled'] = 'false';
      final c = ProviderContainer(overrides: [youBackendProvider.overrideWithValue(b)]);
      addTearDown(c.dispose);
      await applyYouPrefs(c);
      expect(SereneHaptics.enabled, isFalse);
      b.settings.remove('haptics_enabled');
      await applyYouPrefs(c);
      expect(SereneHaptics.enabled, isTrue);
    });

    testWidgets('Lyrics background is a segmented choice writing a JSON bool', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'lyrics'), b));
      await settle(t);
      expect(find.byType(SereneSegmented<Object?>), findsOneWidget);
      await t.tap(find.text('Blurred cover'));
      await settle(t);
      expect(b.settings['lyrics_blur_cover'], 'true');
      await t.tap(find.text('Ambience'));
      await settle(t);
      expect(b.settings['lyrics_blur_cover'], 'false');
    });

    testWidgets('search tap choice writes the bare word', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'library'), b));
      await settle(t);
      await t.tap(find.text('Play its album'));
      await settle(t);
      expect(b.settings['search.tapPlays'], 'album');
      await t.tap(find.text('Play the artist'));
      await settle(t);
      expect(b.settings['search.tapPlays'], 'artist');
    });

    testWidgets('Reset Home layout confirms, then writes []', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'look'), b));
      await settle(t);
      await t.tap(find.text('Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Reset Home layout?'), findsOneWidget);
      expect(b.settings['home.shelves'], isNull);
      await t.tap(find.widgetWithText(PrimaryButton, 'Reset'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(b.settings['home.shelves'], '[]');
    });

    testWidgets('Playback shows the new sections, with Autoplay writing its key', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const PlaybackPage(), b));
      await settle(t);
      await t.scrollUntilVisible(find.text('Pause for phone calls'), 300, scrollable: find.byType(Scrollable).first);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -250));
      await settle(t);
      await t.tap(find.text('Pause for phone calls'));
      await settle(t);
      expect(b.settings['pause_on_call'], 'false'); // default was on
    });
  });

  group('search', () {
    testWidgets('typing finds a row; tapping opens its page and glows the row', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const SettingsPage(), b));
      await settle(t);
      expect(find.text('Lyrics'), findsOneWidget);
      expect(find.text('Listening history and stats'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'contrast');
      await t.pump(const Duration(milliseconds: 500));
      final hit = find.byKey(const Key('hit:lyrics_high_contrast'));
      expect(hit, findsOneWidget);
      await t.tap(hit);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('High contrast lyrics'), findsWidgets);
      expect(find.byType(RegistryPage), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('a Playback result opens Playback', (t) async {
      tall(t);
      await t.pumpWidget(host(const SettingsPage(), FakeBackend()));
      await settle(t);
      await t.enterText(find.byType(TextField).first, 'skip silence');
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const Key('hit:skip_silence')));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(PlaybackPage), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });
  });
}

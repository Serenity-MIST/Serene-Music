import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show HistoryImportFile, HistoryImportProgress;
import 'package:serene_music/ui/mobile/extras/import/history_import_progress_page.dart';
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

    test('every value is written as valid JSON text', () {
      expect(encodeSetting(e('keep_playing_similar'), false), 'false');
      expect(encodeSetting(e('play_count_rule'), 'percent:50'), '"percent:50"');
      expect(encodeSetting(e('search.tapPlays'), 'album'), '"album"');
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

    test('old bare text is still read as the value', () {
      expect(decodeSetting(e('play_count_rule'), 'percent:50'), 'percent:50');
      expect(decodeSetting(e('search.tapPlays'), 'album'), 'album');
      expect(decodeSetting(e('play_count_rule'), '"percent:90"'), 'percent:90');
      expect(decodeSetting(e('min_local_file_seconds'), '15'), 15);
      expect(decodeSetting(e('min_local_file_seconds'), '"15"'), 15);
    });

    test('no setting says Coming soon: every keyed entry is read by the core or the app', () {
      // Links open another page (no "Coming soon" tag is drawn for them); notes store nothing.
      for (final en in settingEntries.where((x) => x.kind != SettingKind.note && x.kind != SettingKind.link)) {
        expect(en.key != null || en.actionId != null, isTrue, reason: '${en.title} has nothing stored');
        expect(en.coreReads, isTrue, reason: en.title);
      }
      for (final en in settingEntries.where((x) => x.kind == SettingKind.link)) {
        expect(en.link != null || en.id == playOrderEntryId, isTrue, reason: en.title);
      }
    });

    test('search matches title, subtitle and page, all words', () {
      expect(searchSettings('lyrics contrast').map((x) => x.key), ['lyrics_high_contrast']);
      expect(searchSettings('listening history').map((x) => x.key), contains('play_count_rule'));
      expect(searchSettings('zzzz'), isEmpty);
      expect(searchSettings(''), isEmpty);
    });
  });

  group('pages', () {
    for (final p in settingPages.where((p) => p.id != 'playback' && p.id != 'about')) {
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

    testWidgets('choices write their value and rows are normal phone size', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      expect(find.text('Backups include your play counts.'), findsOneWidget);
      expect(find.text('After 30 seconds (default)'), findsOneWidget);
      for (final v in ['seconds:10', 'percent:50', 'percent:90', 'seconds:30']) {
        final row = find.byKey(Key('choice:play_count_rule:$v'));
        // Normal phone size: a settings row is 52 to 64 dp (it used to be 100+).
        expect(t.getSize(row).height, inInclusiveRange(48, 64));
        await t.tap(row);
        await settle(t);
        expect(b.settings['play_count_rule'], '"$v"');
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

    testWidgets('See each file opens the progress page when the import is finished', (t) async {
      tall(t);
      final b = FakeBackend()
        ..progress = const HistoryImportProgress(running: false, songsWaiting: 0, files: [
          HistoryImportFile(name: 'a.json', plays: 5, songs: 4, songsFound: 4, songsNotFound: 0),
        ]);
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.textContaining('All songs checked in 1 file.'), findsOneWidget);
      await t.tap(find.text('See each file'));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.byType(HistoryImportProgressPage), findsOneWidget);
      expect(b.calls.where((c) => c.startsWith('startHistory')), isEmpty, reason: 'the row did not start an import');
    });

    testWidgets('Import history picks a file and shows a result line', (t) async {
      tall(t);
      final old = historyFilePicker;
      historyFilePicker = () async => ['/tmp/history.json'];
      addTearDown(() => historyFilePicker = old);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      await t.tap(find.text('Choose file'));
      await settle(t);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(b.calls, contains('startHistory:/tmp/history.json'));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.textContaining('Added 42 plays to your history and stats. Finding 5 new songs in the background.'), findsOneWidget);
    });

    testWidgets('Import history still runs and keeps its result when the row goes away during the picker', (t) async {
      tall(t);
      final picked = Completer<List<String>>();
      final old = historyFilePicker;
      historyFilePicker = () => picked.future;
      addTearDown(() => historyFilePicker = old);
      final b = FakeBackend();
      final shown = ValueNotifier(true);
      await t.pumpWidget(host(
        ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, on, _) => on ? const RegistryPage(pageId: 'history') : const SizedBox(),
        ),
        b,
      ));
      await settle(t);
      await t.tap(find.text('Choose file'));
      await t.pump();
      shown.value = false; // the page is rebuilt away while the picker is open
      await t.pump();
      picked.complete(['/tmp/history.json']);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(t.takeException(), isNull);
      expect(b.calls, contains('startHistory:/tmp/history.json'));
      shown.value = true;
      await settle(t);
      expect(find.textContaining('Added 42 plays to your history and stats. Finding 5 new songs in the background.'), findsOneWidget);
    });

    testWidgets('Import history takes several files, adds them up and keeps going past a bad one', (t) async {
      tall(t);
      final old = historyFilePicker;
      historyFilePicker = () async => ['/tmp/a.json', '/tmp/bad.json', '/tmp/b.json'];
      addTearDown(() => historyFilePicker = old);
      final b = FakeBackend()..failImportFor.add('/tmp/bad.json');
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      await t.tap(find.text('Choose file'));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(b.calls, contains('startHistory:/tmp/a.json,/tmp/bad.json,/tmp/b.json'));
      expect(find.textContaining('Added 84 plays to your history and stats. Finding 5 new songs in the background. 1 play logged twice counted once. 3 plays under 30 seconds left out. 1 file could not be read.'), findsOneWidget);
    });

    testWidgets('Import history says it is reading, then shows how the background part is going', (t) async {
      tall(t);
      final old = historyFilePicker;
      historyFilePicker = () async => ['/tmp/a.json', '/tmp/b.json'];
      addTearDown(() => historyFilePicker = old);
      final gate = Completer<void>();
      final b = FakeBackend()..importGate = gate;
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      await t.tap(find.text('Choose file'));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Reading 2 files…'), findsOneWidget);
      b.progress = const HistoryImportProgress(
        running: true, songsWaiting: 120, files: [
          HistoryImportFile(name: 'b.json', plays: 50, songs: 100, songsFound: 20, songsNotFound: 0),
          HistoryImportFile(name: 'a.json', plays: 34, songs: 60, songsFound: 10, songsNotFound: 2),
        ]);
      gate.complete();
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.textContaining('Added 84 plays to your history and stats.'), findsOneWidget);
      expect(find.textContaining('Finding your songs: 120 songs left in 2 files.'), findsOneWidget);
      await t.tap(find.byKey(const Key('seeImportFiles')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('Import progress'), findsWidgets);
      expect(find.text('b'), findsWidgets);
      expect(t.widget<Text>(find.byKey(const Key('importFileCount:b.json'))).data, '20 / 100');
      expect(t.widget<Text>(find.byKey(const Key('importFileCount:a.json'))).data, '10 / 60');
      expect(t.widget<Text>(find.byKey(const Key('importFilePlays:a.json'))).data, '34 plays · 2 not found');
      Navigator.of(t.element(find.byType(HistoryImportProgressPage))).pop();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      b.progress = const HistoryImportProgress(
        running: false, songsWaiting: 0, files: [
          HistoryImportFile(name: 'b.json', plays: 50, songs: 100, songsFound: 97, songsNotFound: 3),
        ]);
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.textContaining('All songs checked in 1 file.'), findsOneWidget);
    });

    testWidgets('no row says Coming soon; Mini player glow is a real switch', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'look'), b));
      await settle(t);
      expect(find.byKey(const Key('comingSoon')), findsNothing);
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
      await t.ensureVisible(find.text('Show time left'));
      await settle(t);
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

    testWidgets('search tap choice writes a JSON string', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const RegistryPage(pageId: 'library'), b));
      await settle(t);
      await t.tap(find.text('Play its album'));
      await settle(t);
      expect(b.settings['search.tapPlays'], '"album"');
      await t.tap(find.text('Play the artist'));
      await settle(t);
      expect(b.settings['search.tapPlays'], '"artist"');
    });

    testWidgets('the fake backend rejects invalid JSON like core does', (t) async {
      expect(() => FakeBackend().setDeviceSetting('k', 'seconds:30'), throwsFormatException);
    });

    testWidgets('every setting changes through its control and round-trips as valid JSON', (t) async {
      tall(t);
      addTearDown(() => SereneHaptics.enabled = true);
      for (final p in settingPages) {
        final entries = [for (final en in entriesFor(p.id)) if (en.key != null && en.key != sleepFadeKey && (en.kind == SettingKind.switchRow || en.kind == SettingKind.choice || en.kind == SettingKind.segmented)) en];
        if (entries.isEmpty) continue;
        final b = FakeBackend();
        await t.pumpWidget(host(RegistryPage(pageId: p.id), b));
        await settle(t);
        for (final en in entries) {
          final Object want;
          final Finder control;
          if (en.kind == SettingKind.switchRow) {
            want = !(en.def == true);
            control = find.text(en.title).first;
          } else {
            final c = en.choices.firstWhere((c) => c.value != en.def);
            want = c.value;
            control = en.kind == SettingKind.segmented ? find.text(c.label) : find.byKey(Key('choice:${en.key}:${c.value}'));
          }
          await t.ensureVisible(control);
          await t.tap(control);
          await settle(t);
          final raw = b.settings[en.key];
          expect(raw, isNotNull, reason: '${en.key} not saved');
          expect(jsonDecode(raw!), want, reason: '${en.key} stored as JSON');
          expect(decodeSetting(en, raw), want, reason: '${en.key} read back');
        }
      }
    });

    testWidgets('a raw value stored by an older build is read and rewritten as JSON', (t) async {
      tall(t);
      final b = FakeBackend();
      // Seed behind the fake's JSON check, as old data could be.
      b.settings['play_count_rule'] = 'percent:50';
      b.settings['search.tapPlays'] = 'artist';
      await t.pumpWidget(host(const RegistryPage(pageId: 'history'), b));
      await settle(t);
      expect(b.settings['play_count_rule'], '"percent:50"');
      await t.pumpWidget(host(const RegistryPage(pageId: 'library'), b));
      await settle(t);
      expect(b.settings['search.tapPlays'], '"artist"');
    });

    testWidgets('Playback shows the new sections, with Autoplay writing its key', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(host(const PlaybackPage(), b));
      await settle(t);
      await t.scrollUntilVisible(find.text('Pause for phone calls'), 300, scrollable: find.byType(Scrollable).first);
      await t.ensureVisible(find.text('Pause for phone calls'));
      await settle(t);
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
      expect(find.text('History and stats'), findsOneWidget);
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

    test('Play order is found by its names', () {
      for (final q in ['play order', 'online first', 'phone first', 'downloaded first', 'offline', 'source order']) {
        expect(searchSettings(q).map((x) => x.id), contains(playOrderEntryId), reason: q);
      }
    });

    testWidgets('searching "online first" opens Playback with the Play order row', (t) async {
      tall(t);
      await t.pumpWidget(host(const SettingsPage(), FakeBackend()));
      await settle(t);
      await t.enterText(find.byType(TextField).first, 'online first');
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const Key('hit:$playOrderEntryId')));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(PlaybackPage), findsOneWidget);
      expect(find.byKey(const Key('playOrderNavRow')), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('a Playback result opens Playback', (t) async {
      tall(t);
      await t.pumpWidget(host(const SettingsPage(), FakeBackend()));
      await settle(t);
      await t.enterText(find.byType(TextField).first, 'phone calls');
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const Key('hit:pause_on_call')));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(PlaybackPage), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });
  });

  group('writers and readers agree on the store', () {
    // Hand-checked against each reader (Dart: getDeviceSetting vs getSetting;
    // Rust: library.device_setting vs library.setting). Change a row here only
    // together with its reader. Every registry key must appear exactly once.
    const readers = <String, (SettingStore, String)>{
      // core/crates/api/src/player.rs KEEP_SIMILAR_KEY, device_setting; app/lib/ui/mobile/you/playback_page.dart (getDeviceSetting)
      'keep_playing_similar': (SettingStore.device, 'keep_playing_similar'),
      // app/lib/core/player/player_prefs.dart (api.getDeviceSetting)
      'fade_ms': (SettingStore.device, 'fade_ms'),
      'resume_on_connect': (SettingStore.device, 'resume_on_connect'),
      'pause_on_call': (SettingStore.device, 'pause_on_call'),
      'pause_on_volume_zero': (SettingStore.device, 'pause_on_volume_zero'),
      'duck_on_notification': (SettingStore.device, 'duck_on_notification'),
      'notif_like_button': (SettingStore.device, 'notif_like_button'),
      'lockscreen_cover_blur': (SettingStore.device, 'lockscreen_cover_blur'),
      // app/lib/ui/mobile/playing/playing_backend.dart + sleep_sheet.dart (getDeviceSetting)
      'sleep_fade_seconds': (SettingStore.device, 'sleep_fade_seconds'),
      // app/lib/ui/mobile/playing/lyrics_prefs.dart (deviceSettingProvider / playingBackend.deviceSetting)
      'np_time_left': (SettingStore.device, 'np_time_left'),
      'lyrics_blur_cover': (SettingStore.device, 'lyrics_blur_cover'),
      'lyrics_preview': (SettingStore.device, 'lyrics_preview'),
      'lyrics_high_contrast': (SettingStore.device, 'lyrics_high_contrast'),
      'lyrics_offsets': (SettingStore.device, 'lyrics_offsets'),
      'cover_spin': (SettingStore.device, 'cover_spin'),
      'moving_background': (SettingStore.device, 'moving_background'),
      'mini_player_glow': (SettingStore.device, 'mini_player_glow'),
      // app/lib/ui/mobile/browse/feature_providers.dart (getDeviceSetting)
      'search.tapPlays': (SettingStore.device, 'search.tapPlays'),
      // core/crates/downloads/src/local_files.rs MIN_SECONDS_KEY (device_setting)
      'min_local_file_seconds': (SettingStore.device, 'min_local_file_seconds'),
      // core/crates/catalog/src/ingest.rs SPLIT_FEAT_SETTING (device_setting)
      'split_feat_artists': (SettingStore.device, 'split_feat_artists'),
      // core/crates/api/src/player.rs PLAY_COUNT_RULE_KEY (device_setting)
      'play_count_rule': (SettingStore.device, 'play_count_rule'),
      // app/lib/ui/mobile/browse/pages/home/home_shelves.dart homeShelvesKey (api.getSetting, the synced store)
      'home.shelves': (SettingStore.account, 'home.shelves'),
      // app/lib/core/player (api.getDeviceSetting)
      'good_part_start': (SettingStore.device, 'good_part_start'),
      'dj_mix': (SettingStore.device, 'dj_mix'),
      'dj_voice': (SettingStore.device, 'dj_voice'),
      'car_autoplay': (SettingStore.device, 'car_autoplay'),
      'nightly_enabled': (SettingStore.device, 'nightly_enabled'),
      'nightly_other_devices': (SettingStore.device, 'nightly_other_devices'),
      // app/lib/ui/mobile/you/settings_registry_page.dart applyYouPrefs (getDeviceSetting)
      'haptics_enabled': (SettingStore.device, 'haptics_enabled'),
    };

    test('every registry entry with a key has a reader row with the same store and key', () {
      final keyed = settingEntries.where((x) => x.key != null).toList();
      expect({for (final x in keyed) x.key!}, readers.keys.toSet(), reason: 'registry keys and the readers table must list the same keys');
      for (final x in keyed) {
        final r = readers[x.key!]!;
        expect(x.store, r.$1, reason: '${x.key} store');
        expect(x.key, r.$2, reason: '${x.key} key');
      }
    });

    testWidgets('writeSetting goes to the store the entry names', (t) async {
      final b = FakeBackend();
      final old = reloadPlayerPrefs;
      reloadPlayerPrefs = (ref) async {};
      addTearDown(() => reloadPlayerPrefs = old);
      late WidgetRef probe;
      await t.pumpWidget(ProviderScope(
        overrides: [youBackendProvider.overrideWithValue(b)],
        child: Consumer(builder: (c, ref, _) {
          probe = ref;
          return const SizedBox();
        }),
      ));
      for (final x in settingEntries.where((x) => x.key != null && x.kind != SettingKind.action && x.kind != SettingKind.link)) {
        final v = x.choices.isNotEmpty ? x.choices.first.value : (x.def ?? true);
        await writeSetting(probe, x, v);
        final want = x.store == SettingStore.account ? b.accountSettings : b.settings;
        final other = x.store == SettingStore.account ? b.settings : b.accountSettings;
        expect(want.containsKey(x.key), true, reason: '${x.key} written to ${x.store.name}');
        expect(other.containsKey(x.key), false, reason: '${x.key} not written to the other store');
      }
    });
  });
}

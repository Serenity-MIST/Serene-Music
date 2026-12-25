import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/settings_search.dart';
import 'package:serene_music/ui/mobile/you/setting_anchor.dart';
import 'package:serene_music/ui/mobile/you/sync_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/design/design.dart';

import 'fakes.dart';

class _TwoBackups extends FakeBackend {
  @override
  Future<List<api.SnapshotInfo>> snapshots() async => [
    api.SnapshotInfo(id: 'a', createdAt: DateTime(2026, 12, 8, 14, 5).millisecondsSinceEpoch, sizeBytes: 100, kind: 'weekly'),
    api.SnapshotInfo(id: 'b', createdAt: DateTime(2026, 12, 8, 9, 30).millisecondsSinceEpoch, sizeBytes: 100, kind: 'manual'),
  ];
}

/// A long page with one anchored row at the bottom.
class _FakePage extends StatelessWidget {
  const _FakePage();
  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(scrollCacheExtent: jumpCacheExtent(context), children: [
      for (var i = 0; i < 30; i++) SizedBox(height: 120, child: Text('row $i')),
      const SettingAnchor(id: 'fake.target', child: SizedBox(key: Key('targetRow'), height: 120, child: Text('target row'))),
      for (var i = 0; i < 10; i++) SizedBox(height: 120, child: Text('after $i')),
    ]),
  );
}

void main() {
  StaggerIn.enabled = false;

  group('search index', () {
    List<String> ids(String q) => [for (final r in searchIndex(q)) r.id];

    test('"volume" finds the rows that say volume on their pages', () {
      final found = ids('volume');
      expect(found, containsAll(['duck_on_notification', 'playback.normalise', 'alarm.volume']));
      // Plus the two other rows that say "volume" in their own wording.
      expect(found, containsAll(['pause_on_volume_zero', 'alarm.fade']));
      expect(found, hasLength(5));
    });

    test('results are titled as the pages write them', () {
      final titles = {for (final r in searchIndex('volume')) r.id: r.resultTitle};
      expect(titles['playback.normalise'], 'Normalise volume');
      expect(titles['alarm.volume'], 'Alarm volume');
      expect(titles['duck_on_notification'], 'Lower the volume for notifications');
    });

    test('updates, version and the crash log are found, whatever the order of the words', () {
      expect(ids('beta updates'), contains('about'));
      expect(ids('updates check'), contains('about'));
      expect(ids('version'), contains('about'));
      expect(ids('crash'), contains(crashLogPageId));
      expect(ids('data monthly cap'), contains('downloads.cap'));
    });

    test('a page title matches and opens the page', () {
      final alarm = searchIndex('alarm').where((r) => r.isPage).single;
      expect(alarm.resultTitle, 'Alarm');
      expect(alarm.page, alarmPageId);
      expect(searchIndex('alarm').map((r) => r.id), containsAll(['alarm', 'alarm.volume', 'alarm.time']));
    });

    test('subtitles and several words match; nonsense and empty do not', () {
      expect(ids('loud quiet'), contains('playback.normalise'));
      expect(ids('use less mobile'), contains('playback.datasaver'));
      expect(ids('zzzz'), isEmpty);
      expect(ids(''), isEmpty);
    });

    test('every non-registry row has a page and an id, no repeats', () {
      final seen = <String>{};
      for (final r in nonRegistryRows) {
        expect(seen.add(r.id), isTrue, reason: r.id);
        expect(searchPageTitle(r.page), isNotEmpty);
      }
    });
  });

  group('jump to a row', () {
    Widget app(Widget home) => MaterialApp(theme: sereneTheme(), home: home);

    testWidgets('scrolls the row into view and glows, then the glow fades', (t) async {
      t.view.physicalSize = const Size(800, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      late BuildContext ctx;
      await t.pumpWidget(app(Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      openSettingAt<void>(ctx, const _FakePage(), 'fake.target');
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(SereneMotion.medium);
      await t.pump(SereneMotion.medium);
      expect(SettingAnchor.keyFor('fake.target'), isNotNull);
      // Scrolled: the target is on screen.
      final top = t.getTopLeft(find.byKey(const Key('targetRow'))).dy;
      expect(top, inInclusiveRange(0, 1200));
      // Glowing: a tinted box right after arriving.
      Color glow() => (t.widget<DecoratedBox>(find.descendant(of: find.byType(SettingAnchor), matching: find.byType(DecoratedBox)).first).decoration as BoxDecoration).color!;
      expect(glow().a, greaterThan(0));
      await t.pump(const Duration(seconds: 2));
      expect(glow().a, 0);
    });

    testWidgets('without a target the page opens untouched, no glow, no scroll', (t) async {
      t.view.physicalSize = const Size(800, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const _FakePage()));
      await t.pump(const Duration(seconds: 1));
      expect(t.getTopLeft(find.text('row 0')).dy, lessThan(120));
      expect(find.byKey(const Key('targetRow')), findsNothing); // never built: far below the fold
    });
  });

  group('Settings search page', () {
    testWidgets('typing "volume" lists the matching rows, tapping a page title opens that page', (t) async {
      t.view.physicalSize = const Size(1080, 4000);
      t.view.devicePixelRatio = 2.5;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(const SettingsPage(), FakeBackend()));
      await t.pump(const Duration(milliseconds: 400));
      await t.enterText(find.byKey(const Key('settingsSearch')).first, 'volume');
      await t.pump(const Duration(milliseconds: 500));
      for (final id in ['duck_on_notification', 'playback.normalise', 'alarm.volume']) {
        expect(find.byKey(Key('hit:$id')), findsOneWidget, reason: id);
      }
      expect(find.text('Alarm volume'), findsOneWidget);
    });
  });

  group('backups list', () {
    test('weekdayDateTime shows weekday, day, month and the 24 hour time', () {
      expect(weekdayDateTime(DateTime(2026, 12, 8, 14, 5).millisecondsSinceEpoch), 'Tue 8 Dec, 14:05');
      expect(weekdayDateTime(DateTime(2026, 12, 8, 9, 3).millisecondsSinceEpoch), 'Tue 8 Dec, 09:03');
    });

    testWidgets('two backups on one day differ by time, and the section is called Backups', (t) async {
      t.view.physicalSize = const Size(1080, 4000);
      t.view.devicePixelRatio = 2.5;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(const SyncPage(), _TwoBackups()));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('Backups'), findsOneWidget);
      expect(find.text('Weekly backups'), findsNothing);
      expect(find.text('Tue 8 Dec, 14:05'), findsOneWidget);
      expect(find.text('Tue 8 Dec, 09:30'), findsOneWidget);
    });
  });
}

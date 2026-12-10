import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/downloads_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/smart_downloads_data.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart' show copyRules;
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
  await t.pump(const Duration(milliseconds: 250));
}

class _CacheHeavyBackend extends FakeBackend {
  @override
  Future<api.StorageUsage> storageUsage() async => const api.StorageUsage(manualBytes: 1500000, smartBytes: 0, cacheBytes: 54000000, limitBytes: 8000000000, files: 3, mobileBytesThisMonth: 0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  group('pure functions', () {
    test('storageUsedBytes is manual plus smart plus cache', () {
      const u = api.StorageUsage(manualBytes: 1500000, smartBytes: 0, cacheBytes: 54000000, limitBytes: 0, files: 1, mobileBytesThisMonth: 0);
      expect(storageUsedBytes(u), 55500000);
      expect(storageUsedMb(u), 56);
      const none = api.StorageUsage(manualBytes: 0, smartBytes: 0, cacheBytes: 0, limitBytes: 0, files: 0, mobileBytesThisMonth: 0);
      expect(storageUsedBytes(none), 0);
    });

    test('used is manual plus smart plus cache; the core recommended size is passed through', () {
      const u = api.StorageUsage(manualBytes: 1000000000, smartBytes: 3000000000, cacheBytes: 1200000000, limitBytes: 0, files: 1, mobileBytesThisMonth: 0);
      final s = smartSettingsFrom(copyRules(FakeBackend().rules, storageLimitMb: 12000), u, recommendedMb: 5000);
      expect(s.usedMb, 5200);
      expect(s.cacheMb, 1200);
      expect(s.limitMb, 12000);
      expect(s.recommendedMb, 5000);
      expect(smartSettingsFrom(FakeBackend().rules, u).recommendedMb, isNull);
    });

    test('copyRules keeps the ignored recent switches', () {
      final r = copyRules(FakeBackend().rules, storageLimitMb: 9000);
      expect(r.includeRecentPlaylists, isTrue);
      expect(r.includeRecentAlbums, isTrue);
      expect(r.recentDays, 14);
    });

    test('wheel steps run from 1 GB to 1000 GB and are in order', () {
      expect(wheelStepsGb.first, 1);
      expect(wheelStepsGb.last, 1000);
      for (var i = 1; i < wheelStepsGb.length; i++) {
        expect(wheelStepsGb[i], greaterThan(wheelStepsGb[i - 1]));
      }
      expect(nearestWheelIndex(8), wheelStepsGb.indexOf(8));
      expect(nearestWheelIndex(1500), wheelStepsGb.length - 1);
      expect(wheelStepsGb[nearestWheelIndex(30)], 32);
    });

    test('typed size, one decimal allowed', () {
      expect(parseSizeMb('64'), 64000);
      expect(parseSizeMb(' 1 '), 1000);
      expect(parseSizeMb('2000'), 2000000);
      expect(parseSizeMb('3.2'), 3200);
      expect(parseSizeMb('3,2'), 3200);
      expect(parseSizeMb('2001'), isNull);
      expect(parseSizeMb('0'), isNull);
      expect(parseSizeMb('0.5'), isNull);
      expect(parseSizeMb(''), isNull);
      expect(parseSizeMb('1.55'), isNull);
      expect(parseSizeMb('abc'), isNull);
      expect(sizeHint('64'), isNull);
      expect(sizeHint('3.2'), isNull);
      expect(sizeHint(''), contains('number of GB'));
      expect(sizeHint('0'), contains('at least'));
      expect(sizeHint('5000'), contains('more than'));
      expect(sizeHint('1.55'), contains('One decimal'));
      expect(sizeHint('abc'), contains('digits'));
    });

    test('gbText keeps one decimal and drops a trailing .0', () {
      expect(gbText(3200), '3.2');
      expect(gbText(8000), '8');
      expect(gbText(1000000), '1000');
    });

    test('the wheel can carry the exact current value', () {
      final steps = wheelStepsMb([3200, null, 3000]);
      expect(steps, contains(3200));
      expect(steps.where((m) => m == 3000), hasLength(1));
      expect([...steps]..sort(), steps);
      expect(steps[nearestStepIndex(steps, 3210)], 3200);
    });

    test('GB text', () {
      expect(sizeText(8000), '8 GB');
      expect(sizeText(1000000), '1000 GB');
      expect(sizeText(2500), '2.5 GB');
      expect(sizeText(500), '500 MB');
    });
  });

  group('Downloads page', () {
    void tall(WidgetTester t) {
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    Future<FakeBackend> open(WidgetTester t, {int limitMb = 8000}) async {
      tall(t);
      final b = FakeBackend();
      b.rules = copyRules(b.rules, storageLimitMb: limitMb);
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      return b;
    }

    testWidgets('shows the size, the recommendation, the usage and the explanation; no slider, no playlists row', (t) async {
      await open(t);
      expect(find.byType(SereneSlider), findsNothing);
      expect(find.text('Recent playlists and albums'), findsNothing);
      expect(find.text('Recent means the last'), findsNothing);
      expect(find.text('Storage'), findsOneWidget);
      expect(find.text('Recommended: 8 GB'), findsOneWidget);
      expect(find.textContaining('1.8 GB of 8 GB used'), findsOneWidget);
      expect(find.textContaining('incl. 300 MB recently played'), findsOneWidget);
      expect(find.text(cacheExplanation), findsOneWidget);
      expect(find.textContaining('14 days'), findsOneWidget);
      expect(find.textContaining('3 plays a day on 3 days'), findsOneWidget);
      expect(find.text('Liked songs'), findsOneWidget);
      expect(find.text('Daily mixes'), findsOneWidget);
    });

    testWidgets('the wheel picks a size and Save keeps it', (t) async {
      final b = await open(t);
      await t.tap(find.text('Storage'));
      await settle(t);
      expect(find.byKey(const Key('sizeWheel')), findsOneWidget);
      expect(find.widgetWithText(TextField, '8'), findsOneWidget);
      await t.drag(find.byKey(const Key('sizeWheel')), const Offset(0, -260));
      await settle(t);
      final shown = t.widget<TextField>(find.byKey(const Key('sizeField'))).controller!.text;
      expect(shown, isNot('8'));
      expect(wheelStepsGb, contains(int.parse(shown)));
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, int.parse(shown) * 1000);
      expect(find.byKey(const Key('sizeWheel')), findsNothing);
    });

    testWidgets('a typed size saves', (t) async {
      final b = await open(t);
      await t.tap(find.text('Storage'));
      await settle(t);
      await t.enterText(find.byKey(const Key('sizeField')), '64');
      await settle(t);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 64000);
      expect(find.text('64 GB'), findsOneWidget);
    });

    testWidgets('a 1 TB phone can use 1000 GB', (t) async {
      final b = await open(t);
      await t.tap(find.text('Storage'));
      await settle(t);
      await t.enterText(find.byKey(const Key('sizeField')), '1000');
      await settle(t);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 1000000);
    });

    testWidgets('a bad typed size shows a calm hint and does not save', (t) async {
      final b = await open(t);
      await t.tap(find.text('Storage'));
      await settle(t);
      await t.enterText(find.byKey(const Key('sizeField')), '0');
      await settle(t);
      expect(find.textContaining('at least'), findsOneWidget);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 8000);
      expect(find.byKey(const Key('sizeWheel')), findsOneWidget);
      await t.enterText(find.byKey(const Key('sizeField')), '5000');
      await settle(t);
      expect(find.textContaining('more than 2000 GB'), findsOneWidget);
      await t.enterText(find.byKey(const Key('sizeField')), '');
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 8000);
      expect(find.textContaining('number of GB'), findsOneWidget);
    });

    testWidgets('Use recommended fills in the recommended size', (t) async {
      final b = await open(t, limitMb: 20000);
      await t.tap(find.text('Storage'));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const Key('sizeField'))).controller!.text, '20');
      await t.tap(find.text('Use recommended (8 GB)'));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const Key('sizeField'))).controller!.text, '8');
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 8000);
    });

    testWidgets('no recommended size known: no Recommended line and no Use recommended button', (t) async {
      tall(t);
      final b = FakeBackend()..recommendedMb = null;
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      expect(find.textContaining('Recommended'), findsNothing);
      await t.tap(find.text('Storage'));
      await settle(t);
      expect(find.byKey(const Key('sizeWheel')), findsOneWidget);
      expect(find.textContaining('Use recommended'), findsNothing);
    });

    testWidgets('the Downloads row counts real downloads; the list shows cache songs in their own group', (t) async {
      tall(t);
      final b = FakeBackend();
      b.downloads = [
        const api.DownloadItem(trackId: 'kept1', origin: api.DownloadOrigin.manual, status: api.DownloadStatus.done, bytesDone: 10, attempts: 0, requestedAt: 1),
        const api.DownloadItem(trackId: 'played1', origin: api.DownloadOrigin.smart, smartReason: 'played', status: api.DownloadStatus.done, bytesDone: 10, attempts: 0, requestedAt: 2),
        const api.DownloadItem(trackId: 'cache1', origin: api.DownloadOrigin.smart, smartReason: 'cache', status: api.DownloadStatus.done, bytesDone: 10, attempts: 0, requestedAt: 3),
        const api.DownloadItem(trackId: 'cache2', origin: api.DownloadOrigin.smart, smartReason: 'cache', status: api.DownloadStatus.done, bytesDone: 10, attempts: 0, requestedAt: 4),
      ];
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      expect(find.textContaining('Songs on this phone · 4'), findsOneWidget);
      await t.tap(find.textContaining('Songs on this phone'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('You downloaded · 2'), findsOneWidget);
      expect(find.text('Smart and recently played · 2'), findsOneWidget);
    });

    testWidgets('Settings row and Downloads page show the same total (manual + smart + cache)', (t) async {
      tall(t);
      final b = _CacheHeavyBackend();
      await t.pumpWidget(host(const SettingsPage(), b));
      await settle(t);
      expect(find.textContaining('smart on · 56 MB'), findsOneWidget);
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      expect(find.textContaining('56 MB of 8 GB used'), findsOneWidget);
      expect(find.textContaining('incl. 54 MB recently played'), findsOneWidget);
    });

    testWidgets('a 3.2 GB limit shows 3.2 on the wheel and in the field, and Save keeps 3.2 exactly', (t) async {
      final b = await open(t, limitMb: 3200);
      await t.tap(find.text('Storage'));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const Key('sizeField'))).controller!.text, '3.2');
      expect(find.text('3.2 GB'), findsWidgets); // the wheel item (and the row value behind the dialog)
      expect(find.textContaining('Whole GB'), findsNothing);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 3200);
    });

    testWidgets('a limit that is not a tenth (3250 MB) is saved untouched when the person changes nothing', (t) async {
      final b = await open(t, limitMb: 3250);
      await t.tap(find.text('Storage'));
      await settle(t);
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 3250);
    });

    testWidgets('typing 3.2 saves 3200 and Use recommended keeps a 3.2 GB recommendation exactly', (t) async {
      tall(t);
      final b = FakeBackend()..recommendedMb = 3200;
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      expect(find.text('Recommended: 3.2 GB'), findsOneWidget);
      await t.tap(find.text('Storage'));
      await settle(t);
      await t.enterText(find.byKey(const Key('sizeField')), '12.5');
      await settle(t);
      await t.tap(find.text('Use recommended (3.2 GB)'));
      await settle(t);
      expect(t.widget<TextField>(find.byKey(const Key('sizeField'))).controller!.text, '3.2');
      await t.tap(find.text('Save'));
      await settle(t);
      expect(b.rules.storageLimitMb, 3200);
    });

    testWidgets('free space known: the recommendation shows', (t) async {
      tall(t);
      final b = FakeBackend()..free = 64000000000;
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      expect(find.text('Recommended: 8 GB'), findsOneWidget);
    });

    testWidgets('free space unknown: no recommendation is shown, even when core gives one', (t) async {
      tall(t);
      final b = FakeBackend()..free = null;
      await t.pumpWidget(host(const DownloadsPage(), b));
      await settle(t);
      expect(find.textContaining('Recommended'), findsNothing);
      await t.tap(find.text('Storage'));
      await settle(t);
      expect(find.textContaining('Use recommended'), findsNothing);
    });

    testWidgets('Cancel keeps the old size', (t) async {
      final b = await open(t);
      await t.tap(find.text('Storage'));
      await settle(t);
      await t.enterText(find.byKey(const Key('sizeField')), '12');
      await t.tap(find.text('Cancel'));
      await settle(t);
      expect(b.rules.storageLimitMb, 8000);
    });
  });
}

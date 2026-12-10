import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/downloads_list_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/you_providers.dart' show DownloadGroup, downloadGroupOf;

import 'fakes.dart';

api.DownloadItem _d(String id, api.DownloadOrigin o, api.DownloadStatus s, {String? reason, int size = 0, int at = 1}) => api.DownloadItem(
  trackId: id,
  origin: o,
  smartReason: reason,
  status: s,
  bytesTotal: size == 0 ? null : size,
  bytesDone: 10,
  attempts: 0,
  requestedAt: at,
  completedAt: at,
);

const _m = api.DownloadOrigin.manual;
const _sm = api.DownloadOrigin.smart;
const _done = api.DownloadStatus.done;

List<api.DownloadItem> _all() => [
  _d('manual1', _m, _done, size: 300, at: 1),
  _d('played1', _sm, _done, reason: 'played', size: 100, at: 2),
  _d('liked1', _sm, _done, reason: 'liked', size: 200, at: 3),
  _d('cache1', _sm, _done, reason: 'cache', size: 50, at: 4),
  _d('failed1', _m, api.DownloadStatus.failed, at: 5),
  _d('busy1', _sm, api.DownloadStatus.downloading, reason: 'liked', at: 6),
];

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
  await t.pump(const Duration(milliseconds: 250));
}

Future<FakeBackend> _open(WidgetTester t, {double width = 800, double ratio = 1}) async {
  t.view.physicalSize = Size(width, 4000);
  t.view.devicePixelRatio = ratio;
  addTearDown(t.view.reset);
  final b = FakeBackend()..downloads = _all();
  await t.pumpWidget(host(const DownloadsListPage(), b));
  await _settle(t);
  return b;
}

/// Vertical position of a row, by its remove button.
double _y(WidgetTester t, String id) => t.getCenter(find.byKey(Key('remove:$id'))).dy;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  test('downloadGroupOf puts each item in its group; in-progress belongs to none', () {
    final g = {for (final d in _all()) d.trackId: downloadGroupOf(d)};
    expect(g['manual1'], DownloadGroup.mine);
    expect(g['played1'], DownloadGroup.mine);
    expect(g['liked1'], DownloadGroup.smart);
    expect(g['cache1'], DownloadGroup.smart);
    expect(g['failed1'], DownloadGroup.failed);
    expect(g['busy1'], isNull);
    expect(downloadGroupOf(_d('q', _m, api.DownloadStatus.queued)), isNull);
  });

  testWidgets('three groups in order, each header count matches its rows, in-progress is not listed', (t) async {
    await _open(t);
    expect(find.text('You downloaded · 2'), findsOneWidget);
    expect(find.text('Smart and recently played · 2'), findsOneWidget);
    expect(find.text('Failed · 1'), findsOneWidget);
    final mine = t.getTopLeft(find.byKey(const Key('group:mine'))).dy;
    final smart = t.getTopLeft(find.byKey(const Key('group:smart'))).dy;
    final failed = t.getTopLeft(find.byKey(const Key('group:failed'))).dy;
    expect(mine < smart && smart < failed, isTrue);
    expect(_y(t, 'manual1') > mine && _y(t, 'played1') > mine && _y(t, 'played1') < smart, isTrue);
    expect(_y(t, 'liked1') > smart && _y(t, 'cache1') > smart && _y(t, 'cache1') < failed, isTrue);
    expect(_y(t, 'failed1') > failed, isTrue);
    expect(find.byKey(const Key('remove:busy1')), findsNothing);
  });

  testWidgets('a group with no rows shows no header', (t) async {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = FakeBackend()..downloads = [_d('manual1', _m, _done)];
    await t.pumpWidget(host(const DownloadsListPage(), b));
    await _settle(t);
    expect(find.text('You downloaded · 1'), findsOneWidget);
    expect(find.byKey(const Key('group:smart')), findsNothing);
    expect(find.byKey(const Key('group:failed')), findsNothing);
  });

  testWidgets('Keep calls the promote api and the row moves to You downloaded', (t) async {
    final b = await _open(t);
    expect(find.byKey(const Key('keep:manual1')), findsNothing);
    expect(find.byKey(const Key('keep:liked1')), findsOneWidget);
    await t.tap(find.byKey(const Key('keep:cache1')));
    await _settle(t);
    expect(b.calls, contains('keepDownload:cache1'));
    expect(find.text('You downloaded · 3'), findsOneWidget);
    expect(find.text('Smart and recently played · 1'), findsOneWidget);
    expect(find.byKey(const Key('keep:cache1')), findsNothing);
  });

  testWidgets('Remove works in each group', (t) async {
    final b = await _open(t);
    for (final id in ['manual1', 'liked1', 'failed1']) {
      await t.tap(find.byKey(Key('remove:$id')));
      await t.pump(const Duration(milliseconds: 700));
      await _settle(t);
      expect(b.calls, contains('removeDownload:$id'));
    }
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('remove:manual1')), findsNothing);
    expect(find.byKey(const Key('group:failed')), findsNothing);
  });

  testWidgets('Keep and Retry on Wi-Fi only over mobile data say so calmly and change nothing', (t) async {
    final b = await _open(t);
    b.needsMobile = true;
    await t.tap(find.byKey(const Key('keep:cache1')));
    await _settle(t);
    expect(find.text('Connect to Wi-Fi to keep this song'), findsOneWidget);
    expect(find.text('Smart and recently played · 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('retry:failed1')));
    await _settle(t);
    expect(find.text('Connect to Wi-Fi to retry this song'), findsOneWidget);
    expect(find.text('Failed · 1'), findsOneWidget);
  });

  testWidgets('Retry on a failed song calls the retry api and it leaves Failed', (t) async {
    final b = await _open(t);
    expect(find.byKey(const Key('retry:failed1')), findsOneWidget);
    expect(find.byKey(const Key('retry:manual1')), findsNothing);
    await t.tap(find.byKey(const Key('retry:failed1')));
    await _settle(t);
    expect(b.calls, contains('retryDownload:failed1'));
    expect(find.byKey(const Key('group:failed')), findsNothing);
  });

  testWidgets('sort chips order the rows inside each group', (t) async {
    await _open(t);
    // Recent: newest first.
    expect(_y(t, 'played1') < _y(t, 'manual1'), isTrue);
    expect(_y(t, 'cache1') < _y(t, 'liked1'), isTrue);
    await t.tap(find.text('Largest'));
    await _settle(t);
    expect(_y(t, 'manual1') < _y(t, 'played1'), isTrue);
    expect(_y(t, 'liked1') < _y(t, 'cache1'), isTrue);
    await t.tap(find.text('Oldest'));
    await _settle(t);
    expect(_y(t, 'manual1') < _y(t, 'played1'), isTrue);
    expect(_y(t, 'liked1') < _y(t, 'cache1'), isTrue);
    expect(find.text('Smart first'), findsNothing);
  });

  testWidgets('selection works across groups', (t) async {
    final b = await _open(t);
    await t.tap(find.byKey(const Key('selectSongs')));
    await _settle(t);
    await t.tap(find.byKey(const Key('pick:manual1')));
    await t.tap(find.byKey(const Key('pick:cache1')));
    await t.tap(find.byKey(const Key('pick:failed1')));
    await _settle(t);
    await t.tap(find.text('Remove 3 songs'));
    await t.pump(const Duration(milliseconds: 700));
    await _settle(t);
    expect(b.calls, containsAll(['removeDownload:manual1', 'removeDownload:cache1', 'removeDownload:failed1']));
  });

  testWidgets('smart songs show a small label in the subtitle line, never a pill', (t) async {
    await _open(t);
    expect(find.text('Smart download'), findsNothing);
    expect(find.byKey(const Key('label:liked1')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('label:liked1')), matching: find.byType(Container)), findsNothing);
    expect(find.text(' · Smart'), findsOneWidget);
    expect(find.text(' · Recently played'), findsOneWidget);
    expect(find.byKey(const Key('label:manual1')), findsNothing);
  });

  testWidgets('no red anywhere: Failed uses the muted colour', (t) async {
    await _open(t);
    final failed = t.widgetList<RichText>(find.byType(RichText)).where((w) => w.text.toPlainText().startsWith('Failed'));
    expect(failed, isNotEmpty);
    bool red(InlineSpan s) {
      var found = false;
      s.visitChildren((c) {
        if (c is TextSpan && c.style?.color == SereneColors.bad) found = true;
        return true;
      });
      return found || (s is TextSpan && s.style?.color == SereneColors.bad);
    }
    for (final w in failed) {
      expect(red(w.text), isFalse);
    }
    for (final w in t.widgetList<Text>(find.byType(Text))) {
      expect(w.style?.color, isNot(SereneColors.bad));
    }
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('fits 360 dp at text scale $scale with 48 dp buttons', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(t, width: 1080, ratio: 3);
      expect(tester(t), isNull);
      for (final key in ['keep:liked1', 'retry:failed1', 'remove:manual1', 'remove:liked1']) {
        final size = t.getSize(find.byKey(Key(key)));
        expect(size.width >= 47.9 && size.height >= 47.9, isTrue, reason: '$key is $size');
      }
    });
  }
}

Object? tester(WidgetTester t) => t.takeException();

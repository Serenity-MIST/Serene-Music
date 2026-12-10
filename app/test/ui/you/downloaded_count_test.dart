import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/downloads_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/you_providers.dart' show countsAsDownloaded;

import 'fakes.dart';

api.DownloadItem _d(String id, api.DownloadOrigin origin, api.DownloadStatus status, {String? reason}) =>
    api.DownloadItem(trackId: id, origin: origin, smartReason: reason, status: status, bytesDone: 10, attempts: 0, requestedAt: 1);

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
  await t.pump(const Duration(milliseconds: 250));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  final done = api.DownloadStatus.done;
  final table = <String, (api.DownloadItem, bool)>{
    'manual done': (_d('a', api.DownloadOrigin.manual, done), true),
    'smart liked done': (_d('b', api.DownloadOrigin.smart, done, reason: 'liked'), true),
    'smart mix done': (_d('c', api.DownloadOrigin.smart, done, reason: 'mix'), true),
    'cache done': (_d('d', api.DownloadOrigin.smart, done, reason: 'cache'), false),
    'played (promoted cache) done': (_d('e', api.DownloadOrigin.smart, done, reason: 'played'), true),
    'manual queued': (_d('f', api.DownloadOrigin.manual, api.DownloadStatus.queued), false),
    'manual failed': (_d('g', api.DownloadOrigin.manual, api.DownloadStatus.failed), false),
    'smart downloading (partial)': (_d('h', api.DownloadOrigin.smart, api.DownloadStatus.downloading, reason: 'liked'), false),
    'smart paused': (_d('i', api.DownloadOrigin.smart, api.DownloadStatus.paused, reason: 'liked'), false),
    'smart waiting for wifi': (_d('j', api.DownloadOrigin.smart, api.DownloadStatus.waitingWifi, reason: 'liked'), false),
  };

  test('countsAsDownloaded follows the agreed rule', () {
    table.forEach((name, e) => expect(countsAsDownloaded(e.$1), e.$2, reason: name));
  });

  testWidgets('Downloads row equals the two group headers added up', (t) async {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = FakeBackend()..downloads = [for (final e in table.values) e.$1];
    await t.pumpWidget(host(const DownloadsPage(), b));
    await _settle(t);
    // finished rows in "You downloaded" (manual, played) and "Smart and recently played" (liked, mix, cache); the failed one and in-progress ones are left out
    expect(find.text('Songs on this phone · 5'), findsOneWidget);
    await t.tap(find.textContaining('Songs on this phone'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('You downloaded · 2'), findsOneWidget);
    expect(find.text('Smart and recently played · 3'), findsOneWidget);
    expect(find.text('Failed · 2'), findsNothing);
  });
}

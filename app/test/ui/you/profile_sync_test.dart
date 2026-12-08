import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/stats_widgets.dart' show DeviceSplit;
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'profile_1620_test.dart' show TwoPhonesBackend;
import 'render360.dart';

class _Sync extends TwoPhonesBackend {
  _Sync(this.status, {this.signedIn = true});
  api.SyncStatus status;
  final bool signedIn;
  @override
  Future<api.SyncStatus> syncStatus() async => status;
  @override
  Future<api.AuthSession?> authSession() async => signedIn ? super.authSession() : null;
  @override
  Future<api.SyncReport> syncNow() async {
    calls.add('syncNow');
    status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
    return super.syncNow();
  }
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> show(WidgetTester t, FakeBackend b, {double scale = 1}) async {
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: hostOverrides(b),
    child: phone360(const Scaffold(body: SafeArea(child: ProfilePage())), textScale: scale),
  ));
  await settle(t);
}

String pillText(WidgetTester t) => t.widget<SereneFitLabel>(find.byKey(const Key('syncPillText'))).text;

void main() {
  StaggerIn.enabled = false;
  final now = DateTime.now().millisecondsSinceEpoch;
  statsSplitTests();

  testWidgets('synced shows "Synced · just now" and one pill, no device cards', (t) async {
    await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, lastSyncedAt: now)));
    expect(pillText(t), 'Synced · just now');
    expect(find.byKey(const Key('syncRow')), findsOneWidget);
    expect(find.text('This phone'), findsNothing);
    expect(find.textContaining('1 h ago'), findsNothing);
  });

  testWidgets('synced a while ago says how long', (t) async {
    await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, lastSyncedAt: now - 5 * 60000)));
    expect(pillText(t), 'Synced · 5 min ago');
  });

  testWidgets('syncing shows "Syncing…"', (t) async {
    await show(t, _Sync(const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 2, failedChanges: 0)));
    expect(pillText(t), 'Syncing…');
  });

  testWidgets('not synced says tap to retry, and a tap syncs again', (t) async {
    final b = _Sync(const api.SyncStatus(phase: api.SyncPhase.offline, pendingChanges: 2, failedChanges: 0));
    await show(t, b);
    expect(pillText(t), 'Not synced · tap to retry');
    await t.tap(find.byKey(const Key('syncRow')));
    await settle(t);
    expect(b.calls, contains('syncNow'));
    expect(pillText(t), startsWith('Synced'));
  });

  testWidgets('signed out keeps the sign-in entry', (t) async {
    await show(t, _Sync(const api.SyncStatus(phase: api.SyncPhase.signedOut, pendingChanges: 0, failedChanges: 0), signedIn: false));
    expect(pillText(t), 'Sign in to sync');
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('"Since Dec 2026" is not cut off at 360 dp, text x$scale', (t) async {
      await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, lastSyncedAt: now)), scale: scale);
      final since = find.byKey(const Key('profileSince'));
      expect(t.widget<Text>(since).data, 'Since Dec 2026');
      final box = t.renderObject<RenderParagraph>(since);
      expect(box.didExceedMaxLines, isFalse);
      expect(box.size.height, lessThan(box.text.style!.fontSize! * 1.3 * 2.2 * scale));
    });
  }

  testWidgets('all-time is one total and has no breakdown when every device is a phone', (t) async {
    await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, lastSyncedAt: now)));
    expect(find.text('3 h 31 min'), findsOneWidget);
    expect(find.textContaining('Phone 2 h'), findsNothing);
    expect(find.textContaining('53 m'), findsNothing);
  });
}

void statsSplitTests() {
  testWidgets('Stats split: phones only shows nothing, a phone and a PC shows both', (t) async {
    final totals = api.ListeningTotals(
      total: dur('3 h'),
      plays: 1,
      perDevice: [api.DeviceTotal(deviceId: 'a', deviceName: 'Phone', time: dur('1 h', 3600000)), api.DeviceTotal(deviceId: 'b', deviceName: 'Phone', time: dur('1 h', 3600000)), api.DeviceTotal(deviceId: 'c', deviceName: 'Desk', time: dur('1 h', 3600000))],
    );
    api.Device d(String id, api.DevicePlatform p) => api.Device(id: id, name: id, platform: p, firstSeenAt: 0, lastSeenAt: 0);
    Widget wrap(List<api.Device> ds) => MaterialApp(theme: sereneTheme(), home: Scaffold(body: DeviceSplit(totals: totals, devices: ds)));
    await t.pumpWidget(wrap([d('a', api.DevicePlatform.android), d('b', api.DevicePlatform.android), d('c', api.DevicePlatform.android)]));
    expect(find.textContaining('Phone'), findsNothing);
    await t.pumpWidget(wrap([d('a', api.DevicePlatform.android), d('b', api.DevicePlatform.android), d('c', api.DevicePlatform.windows)]));
    expect(find.text('Phone 2 h'), findsOneWidget);
    expect(find.text('PC 1 h'), findsOneWidget);
  });
}

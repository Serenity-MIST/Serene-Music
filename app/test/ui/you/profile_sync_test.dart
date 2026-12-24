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
  _Sync(this.status);
  api.SyncStatus status;
  @override
  Future<api.SyncStatus> syncStatus() async => status;
  @override
  Future<api.SyncReport> syncNow() async {
    calls.add('syncNow');
    status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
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

void main() {
  StaggerIn.enabled = false;
  final now = DateTime.now().millisecondsSinceEpoch;
  statsSplitTests();

  for (final st in [
    api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: now),
    const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 2, failedChanges: 0, roundRunning: true),
    const api.SyncStatus(phase: api.SyncPhase.offline, pendingChanges: 2, failedChanges: 0, roundRunning: false),
    const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 3, roundRunning: false),
  ]) {
    testWidgets('Profile shows no sync capsule or sync words (${st.phase.name}, ${st.failedChanges} failed)', (t) async {
      await show(t, _Sync(st));
      expect(find.byKey(const Key('syncRow')), findsNothing);
      expect(find.byKey(const Key('syncPillText')), findsNothing);
      expect(find.textContaining('Syncing'), findsNothing);
      expect(find.textContaining('Synced'), findsNothing);
      expect(find.textContaining('Sign in to sync'), findsNothing);
      expect(find.text('This phone'), findsNothing);
      expect(find.byKey(const Key('allTime')), findsOneWidget);
    });
  }

  testWidgets('the header flows into the All time card with one section gap (no empty gap)', (t) async {
    await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: now)));
    final gap = t.getTopLeft(find.byKey(const Key('allTimeTap'))).dy - t.getBottomLeft(find.bySemanticsLabel('Signed in, open account')).dy;
    // One gapGroup (16 dp, drawn at the test scale): not the old 28 + 48 pill + 16 stack.
    expect(gap, inInclusiveRange(12, 20));
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('"Since Dec 2026" is not cut off at 360 dp, text x$scale', (t) async {
      await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: now)), scale: scale);
      final since = find.byKey(const Key('profileSince'));
      expect(t.widget<Text>(since).data, 'Since Dec 2026');
      final box = t.renderObject<RenderParagraph>(since);
      expect(box.didExceedMaxLines, isFalse);
      expect(box.size.height, lessThan(box.text.style!.fontSize! * 1.3 * 2.2 * scale));
    });
  }

  testWidgets('all-time is one total and has no breakdown when every device is a phone', (t) async {
    await show(t, _Sync(api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: now)));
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

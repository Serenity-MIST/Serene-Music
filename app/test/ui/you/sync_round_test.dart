import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/diagnostics/app_log.dart';
import 'package:serene_music/ui/mobile/you/account_sheet.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart' show syncPhaseText2;
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/sync_capsule.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/your_data_page.dart';

import 'fakes.dart';
import 'profile_1620_test.dart' show TwoPhonesBackend;
import 'render360.dart';

/// A backend whose status can be changed and whose live events are driven by the test.
class _Live extends TwoPhonesBackend {
  _Live(this.status);
  api.SyncStatus status;
  final events = StreamController<api.SyncEvent>.broadcast();
  @override
  Future<api.SyncStatus> syncStatus() async => status;
  @override
  Stream<api.SyncEvent> syncEvents() => events.stream;
}

class _BadSignIn extends AccountFakeBackend {
  @override
  Future<api.AuthSession> signIn(String email, String password) async => throw Exception('wrong password');
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> show(WidgetTester t, FakeBackend b, Widget page, {double scale = 1}) async {
  t.view.physicalSize = const Size(720, 3000);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: hostOverrides(b),
    child: phone360(Scaffold(body: SafeArea(child: page)), textScale: scale),
  ));
  await settle(t);
}

String capsuleText(WidgetTester t) => t.widget<RichText>(find.descendant(of: find.byKey(const Key('syncStatusCard')), matching: find.byType(RichText)).first).text.toPlainText();

api.SyncStatus idle({int agoMin = 2}) => api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch - agoMin * 60000);

void main() {
  StaggerIn.enabled = false;

  testWidgets('idle after a finished round: Your data says "Live · synced 2 min ago"', (t) async {
    await show(t, _Live(idle()), const YourDataPage());
    expect(capsuleText(t), 'Live · synced 2 min ago');
  });

  testWidgets('a round that is running says "Live · syncing"', (t) async {
    await show(t, _Live(const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 1, failedChanges: 0, roundRunning: true)), const YourDataPage());
    expect(capsuleText(t), 'Live · syncing');
  });

  testWidgets('realtime connected but idle (up to date) is not "syncing"', (t) async {
    await show(t, _Live(idle()), const YourDataPage());
    expect(find.textContaining('syncing', findRichText: true), findsNothing);
  });

  testWidgets('a status event that ends the round clears "syncing" with no remote changes', (t) async {
    final b = _Live(const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 0, failedChanges: 0, roundRunning: true));
    await show(t, b, const YourDataPage());
    expect(capsuleText(t), 'Live · syncing');
    b.status = idle(agoMin: 0);
    b.events.add(api.SyncEvent(kind: api.SyncEventKind.status, status: b.status, tables: const []));
    await settle(t);
    expect(capsuleText(t), 'Live · synced now');
  });

  testWidgets('phase says syncing but no round runs (changes waiting): shows synced, not syncing', (t) async {
    final s = api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 3, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch - 120000);
    await show(t, _Live(s), const YourDataPage());
    expect(capsuleText(t), 'Live · synced 2 min ago');
  });

  testWidgets('Profile has no sync capsule, even while a round runs', (t) async {
    await show(t, _Live(const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 1, failedChanges: 0, roundRunning: true)), const ProfilePage());
    expect(find.byKey(const Key('syncRow')), findsNothing);
    expect(find.textContaining('Syncing'), findsNothing);
  });

  test('capsule and settings words', () {
    final now = DateTime.now();
    final s = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: now.millisecondsSinceEpoch - 5 * 60000);
    expect(syncCapsuleWords(s, now: now).$2, 'synced 5 min ago');
    expect(syncPhaseText2(s), 'Live · synced 5 min ago');
    expect(syncCapsuleWords(const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 0, failedChanges: 0, roundRunning: true)).$2, 'syncing');
    expect(syncCapsuleWords(const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false)).$2, 'synced now');
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('Your data row says "Hidden" and fits at x$scale', (t) async {
      await show(t, _Live(idle()), const YourDataPage(), scale: scale);
      expect(find.text('Hidden'), findsOneWidget);
      expect(find.text('Hidden songs and artists'), findsNothing);
      final box = t.renderObject<RenderParagraph>(find.text('Hidden'));
      expect(box.didExceedMaxLines, isFalse);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the All time card (and its streak disc) opens Stats like the Stats row', (t) async {
    await show(t, _Live(idle()), const ProfilePage());
    expect(find.bySemanticsLabel('Open stats'), findsWidgets);
    await t.tap(find.byKey(const Key('allTime')));
    await settle(t);
    expect(find.byType(StatsPage), findsOneWidget);
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('sizes: sync capsule about 64 dp, no overflow, at 360 dp x$scale', (t) async {
      await show(t, _Live(idle()), const YourDataPage(), scale: scale);
      final h = t.getSize(find.byKey(const Key('syncStatusCard'))).height * SereneSizes.testScale;
      expect(h, inInclusiveRange(60, scale == 1 ? 76 : 96));
      expect(t.takeException(), isNull);
    });
  }

  group('sign-in log line', () {
    final lines = <String>[];
    setUp(() {
      lines.clear();
      accountLog = (tag, msg) => lines.add('[$tag] $msg');
    });
    tearDown(() => accountLog = AppLog.line);

    Future<void> signIn(WidgetTester t, FakeBackend b) async {
      await show(t, b, const ProfilePage());
      await openAccountPanel(t);
      final fields = find.descendant(of: find.byType(SignInSheet), matching: find.byType(TextField));
      await t.enterText(fields.at(0), 'test@example.com');
      await t.enterText(fields.at(1), 'made-up-pass');
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign in').last);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
    }

    testWidgets('written once on success, with no email', (t) async {
      await signIn(t, AccountFakeBackend());
      expect(lines, ['[auth] signed in, sync starting']);
    });

    testWidgets('not written when sign-in fails', (t) async {
      await signIn(t, _BadSignIn());
      expect(lines, isEmpty);
    });
  });
}

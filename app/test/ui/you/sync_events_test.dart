import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/sync_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/your_data_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'profile_1620_test.dart' show TwoPhonesBackend;
import 'render360.dart';

/// A backend whose status changes between calls.
class _Moving extends TwoPhonesBackend {
  api.SyncStatus status = const api.SyncStatus(phase: api.SyncPhase.syncing, pendingChanges: 2, failedChanges: 0, roundRunning: true);
  @override
  Future<api.SyncStatus> syncStatus() async => status;
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> sizeUp(WidgetTester t) async {
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

String capsuleText(WidgetTester t) => t.widget<RichText>(find.descendant(of: find.byKey(const Key('syncStatusCard')), matching: find.byType(RichText)).first).text.toPlainText();

void main() {
  StaggerIn.enabled = false;

  Future<StreamController<api.LibraryChange>> pump(WidgetTester t, FakeBackend b, Widget page) async {
    final c = StreamController<api.LibraryChange>();
    addTearDown(c.close);
    await sizeUp(t);
    await t.pumpWidget(ProviderScope(
      overrides: [...hostOverrides(b), libraryChangesProvider.overrideWith((ref) => c.stream)],
      child: phone360(Scaffold(body: SafeArea(child: page))),
    ));
    await settle(t);
    return c;
  }

  api.LibraryChange synced(int seq) => api.LibraryChange(kind: api.LibraryChangeKind.synced, tables: const ['likes'], seq: BigInt.from(seq));

  testWidgets('Your data capsule re-reads after a synced event and clears "Syncing"', (t) async {
    final b = _Moving();
    final c = await pump(t, b, const YourDataPage());
    expect(capsuleText(t), 'Live · syncing');
    b.status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
    c.add(synced(1));
    await settle(t);
    expect(capsuleText(t), 'Live · synced now');
    b.status = const api.SyncStatus(phase: api.SyncPhase.offline, pendingChanges: 1, failedChanges: 0, roundRunning: false);
    c.add(synced(2));
    await settle(t);
    expect(capsuleText(t), 'Offline');
  });

  testWidgets('Sync page re-reads after a synced event', (t) async {
    final b = _Moving();
    final c = await pump(t, b, const SyncPage());
    expect(find.textContaining('syncing', findRichText: true), findsOneWidget);
    expect(find.textContaining('synced now', findRichText: true), findsNothing);
    b.status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
    c.add(synced(3));
    await settle(t);
    expect(find.textContaining('synced now', findRichText: true), findsOneWidget);
    expect(find.textContaining('syncing', findRichText: true), findsNothing);
  });


  // No failed-changes count in api.SyncStatus yet (TODO(core) in sync_page.dart),
  // so there is no "N changes couldn't sync" test.

  testWidgets('failed-changes line: none at 0, plural at 3 with Retry, singular at 1, Retry syncs', (t) async {
    final b = _Moving()..status = const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false);
    final c = await pump(t, b, const SyncPage());
    expect(find.byKey(const Key('failedChangesLine')), findsNothing);
    b.status = const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 3, roundRunning: false);
    c.add(synced(10));
    await settle(t);
    expect(find.text("3 changes couldn't sync ·"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    b.status = const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 1, roundRunning: false);
    c.add(synced(11));
    await settle(t);
    expect(find.text("1 change couldn't sync ·"), findsOneWidget);
    b.status = const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 3, roundRunning: false);
    c.add(synced(12));
    await settle(t);
    await t.tap(find.text('Retry'));
    await settle(t);
    expect(b.calls, contains('syncNow'));
  });

  Widget shot(FakeBackend b, Widget page) => ProviderScope(
    overrides: [...hostOverrides(b), libraryChangesProvider.overrideWith((ref) => const Stream<api.LibraryChange>.empty())],
    child: Scaffold(body: SafeArea(child: page)),
  );
  final fresh = _Moving()..status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
  testWidgets('render sync page 360dp', (t) => render360(t, 'you-sync-after', shot(fresh, const SyncPage())));
  testWidgets('render profile pill 360dp', (t) => render360(t, 'you-profile-after', shot(fresh, const ProfilePage())));
  final failed = _Moving()..status = const api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 3, roundRunning: false, lastSyncedAt: 1);
  testWidgets('render sync page with failed changes 360dp', (t) => render360(t, 'you-sync-failed-after', shot(failed, const SyncPage())));

  // Every colour painted under [finder]; none may be the green of "all fine".
  bool hasGreen(WidgetTester t, Finder finder) {
    bool green(Color c) => (c.toARGB32() & 0xFFFFFF) == (SereneColors.ok.toARGB32() & 0xFFFFFF) || (c.toARGB32() & 0xFFFFFF) == (SereneColors.syncGlow.toARGB32() & 0xFFFFFF);
    for (final e in find.descendant(of: finder, matching: find.byType(Container)).evaluate()) {
      final d = (e.widget as Container).decoration;
      if (d is BoxDecoration) {
        if (d.color != null && green(d.color!)) return true;
        if (d.gradient != null && d.gradient!.colors.any(green)) return true;
      }
    }
    for (final e in find.descendant(of: finder, matching: find.byType(RichText)).evaluate()) {
      var found = false;
      (e.widget as RichText).text.visitChildren((s) {
        if (s is TextSpan && s.style?.color != null && green(s.style!.color!)) found = true;
        return true;
      });
      if (found) return true;
    }
    return false;
  }

  for (final (n, words) in [(3, '3 changes waiting'), (1, '1 change waiting')]) {
    testWidgets('failedChanges $n: header and Your data say "$words", no green', (t) async {
      final b = _Moving()..status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: n, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
      await pump(t, b, const SyncPage());
      expect(find.textContaining(words, findRichText: true), findsOneWidget);
      expect(find.textContaining('synced now', findRichText: true), findsNothing);
      expect(hasGreen(t, find.byKey(const Key('syncStatusCard'))), isFalse);
      await t.pumpWidget(const SizedBox());
      await pump(t, b, const YourDataPage());
      expect(capsuleText(t), words);
      expect(hasGreen(t, find.byKey(const Key('syncStatusCard'))), isFalse);
    });
  }

  testWidgets('failedChanges 0 keeps the green header and "Live · synced now" on Your data', (t) async {
    final b = _Moving()..status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
    await pump(t, b, const SyncPage());
    expect(find.textContaining('synced now', findRichText: true), findsOneWidget);
    expect(hasGreen(t, find.byKey(const Key('syncStatusCard'))), isTrue);
    await t.pumpWidget(const SizedBox());
    await pump(t, b, const YourDataPage());
    expect(capsuleText(t), 'Live · synced now');
    expect(hasGreen(t, find.byKey(const Key('syncStatusCard'))), isTrue);
  });

  testWidgets('render profile with failed changes 360dp (no sync capsule)', (t) => render360(t, 'you-profile-failed-after', shot(failed, const ProfilePage())));

  testWidgets('Settings "Your data" row says "3 changes waiting", not "synced now", with 3 failed; 0 keeps it', (t) async {
    for (final (n, waiting) in [(3, true), (0, false)]) {
      final b = _Moving()..status = api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: n, roundRunning: false, lastSyncedAt: DateTime.now().millisecondsSinceEpoch);
      await t.pumpWidget(const SizedBox());
      await pump(t, b, const SettingsPage());
      t.view.physicalSize = const Size(720, 4000);
      await settle(t);
      expect(find.textContaining('3 changes waiting', findRichText: true), waiting ? findsOneWidget : findsNothing);
      expect(find.textContaining('synced now', findRichText: true), waiting ? findsNothing : findsOneWidget);
    }
  });
}

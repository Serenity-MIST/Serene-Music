import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/account_sheet.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/sync_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';
import 'package:serene_music/ui/mobile/you/sync_restore_page.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';

import 'fakes.dart';

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
}

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 3000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
}

const _signedIn = api.AuthSession(userId: 'u', email: 'test@example.com', isAnonymous: false, expiresAt: 0);

Future<void> openPanel(WidgetTester t) async {
  await t.tap(find.byKey(const Key('profileCard')));
  await t.pumpAndSettle(const Duration(milliseconds: 100));
}

Finder fields() => find.descendant(of: find.byType(SignInSheet), matching: find.byType(TextField));

void main() {
  testWidgets('a signedIn link result refreshes the account and says so', (t) async {
    tall(t);
    final b = AccountFakeBackend();
    final links = StreamController<String>.broadcast();
    addTearDown(links.close);
    await t.pumpWidget(ProviderScope(
      overrides: [
        youBackendProvider.overrideWithValue(b),
        ...testStateOverrides,
        signInLinkResultsProvider.overrideWith((ref) => links.stream),
        audioSettingsProvider.overrideWith(FakeAudio.new),
        privateSessionProvider.overrideWith(FakePrivate.new),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: ProfilePage())),
    ));
    await settle(t);
    expect(find.byKey(const Key('signedInPill')), findsNothing);
    b.session = _signedIn;
    links.add('signedIn');
    await settle(t);
    expect(find.text("You're signed in."), findsOneWidget);
    expect(find.byKey(const Key('signedInPill')), findsOneWidget);
    links.add('That link has expired. Ask for a new one.');
    await settle(t);
    expect(find.text('That link has expired. Ask for a new one.'), findsOneWidget);
  });

  testWidgets('a result waiting from a cold start is shown once on open', (t) async {
    tall(t);
    final b = AccountFakeBackend(session: _signedIn);
    String? pending = 'signedIn';
    var takes = 0;
    Widget app() => ProviderScope(
      overrides: [
        youBackendProvider.overrideWithValue(b),
        ...testStateOverrides,
        takeSignInLinkResultProvider.overrideWithValue(() {
          takes++;
          final r = pending;
          pending = null;
          return r;
        }),
        signInLinkResultsProvider.overrideWith((ref) => const Stream<String>.empty()),
        audioSettingsProvider.overrideWith(FakeAudio.new),
        privateSessionProvider.overrideWith(FakePrivate.new),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: ProfilePage())),
    );
    await t.pumpWidget(app());
    await settle(t);
    expect(find.text("You're signed in."), findsOneWidget);
    expect(takes, 1);
    await t.pump(const Duration(seconds: 5));
    await t.pumpWidget(app());
    await settle(t);
    expect(find.text("You're signed in."), findsNothing);
    expect(takes, 1);
  });

  testWidgets('profile card opens sign-in, then shows the account', (t) async {
    tall(t);
    final b = AccountFakeBackend();
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    expect(find.text('Test phone'), findsOneWidget);
    await openPanel(t);
    await t.enterText(fields().at(0), 'test@example.com');
    await t.enterText(fields().at(1), 'made-up-pass');
    await t.tap(find.widgetWithText(PrimaryButton, 'Sign in').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('signIn:test@example.com'));
    expect(find.text('test@example.com'), findsOneWidget);
    expect(find.byKey(const Key('signedInPill')), findsOneWidget);
  });

  testWidgets('signed in: card opens the account sheet with Sync now and Sign out', (t) async {
    tall(t);
    final b = AccountFakeBackend(session: _signedIn);
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    await openPanel(t);
    expect(find.text('Signed in as test@example.com'), findsOneWidget);
    await t.tap(find.text('Sync now'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('syncNow'));
    await t.tap(find.text('Sign out'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('signOut'));
    expect(find.text('Test phone'), findsOneWidget);
  });

  testWidgets('forgot password sends a reset email', (t) async {
    tall(t);
    final b = AccountFakeBackend();
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    await openPanel(t);
    await t.enterText(fields().at(0), 'test@example.com');
    await t.tap(find.byKey(const Key('forgotPassword')));
    await t.pump();
    expect(b.calls, contains('reset:test@example.com'));
  });

  testWidgets('email link: send, then type the 6-digit code', (t) async {
    tall(t);
    final b = AccountFakeBackend();
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    await openPanel(t);
    await t.tap(find.byKey(const Key('emailLinkSignIn')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.enterText(fields().at(0), 'test@example.com');
    await t.tap(find.text('Send me a code'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('link:test@example.com'));
    await t.enterText(fields().at(0), '123456');
    await t.tap(find.widgetWithText(PrimaryButton, 'Sign in').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('code:test@example.com:123456'));
    expect(find.byKey(const Key('signedInPill')), findsOneWidget);
  });

  testWidgets('a failing core call shows a plain sentence, never the raw error', (t) async {
    tall(t);
    final b = AccountFakeBackend(failWith: Exception('AnyhowException(sync is not set up\n0: <unknown>\n1: <unknown>)'));
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    await openPanel(t);
    await t.enterText(fields().at(0), 'test@example.com');
    await t.tap(find.byKey(const Key('forgotPassword')));
    await t.pump();
    expect(find.text("Sync isn't ready on this phone yet."), findsOneWidget);
    expect(find.textContaining('AnyhowException'), findsNothing);
    expect(find.textContaining('unknown'), findsNothing);
  });

  testWidgets('guarded uses the core friendlyError when it answers', (t) async {
    final old = friendlyErrorHook;
    friendlyErrorHook = (raw) => raw.contains('AnyhowException') ? 'Plain words from the core.' : raw;
    addTearDown(() => friendlyErrorHook = old);
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(theme: sereneTheme(), home: Scaffold(body: Builder(builder: (c) { ctx = c; return const SizedBox(); }))));
    final ok = await guarded(ctx, () async => throw Exception('AnyhowException(boom\n0: <unknown>)'));
    await t.pump();
    expect(ok, isFalse);
    expect(find.text('Plain words from the core.'), findsOneWidget);
  });

  testWidgets('without built-in sync the sync rows give way to one calm line', (t) async {
    tall(t);
    await t.pumpWidget(ProviderScope(
      overrides: [playsChangedProvider.overrideWithValue(0), builtInSyncProvider.overrideWithValue(false), youBackendProvider.overrideWithValue(AccountFakeBackend())],
      child: MaterialApp(theme: sereneTheme(), home: const SyncPage()),
    ));
    await settle(t);
    expect(find.text("Sync isn't in this build"), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    expect(find.text('Create account'), findsNothing);
  });

  testWidgets('backups show a calm line when empty or signed out', (t) async {
    tall(t);
    final b = _NoSnaps();
    await t.pumpWidget(host(const SyncPage(), b));
    await settle(t);
    expect(find.text('Sign in to see your backups'), findsOneWidget);
    expect(find.byType(SkeletonRow), findsNothing);
  });

  testWidgets('signed out, a waiting count reads as ready to back up', (t) async {
    tall(t);
    await t.pumpWidget(host(const SyncPage(), _Waiting()));
    await settle(t);
    expect(find.text('Ready to back up when you sign in'), findsOneWidget);
    expect(find.textContaining('10956'), findsNothing);
  });

  testWidgets('signed in, the waiting count stays', (t) async {
    tall(t);
    await t.pumpWidget(host(const SyncPage(), _Waiting(session: _signedIn)));
    await settle(t);
    expect(find.text('10956 waiting to upload'), findsOneWidget);
  });

  testWidgets('backups that hang give up after 4 seconds', (t) async {
    tall(t);
    await t.pumpWidget(host(const SyncPage(), _Hanging(session: _signedIn)));
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('No backups yet'), findsOneWidget);
  });

  testWidgets('restore page: sign in first, no project or QR wording', (t) async {
    tall(t);
    final b = AccountFakeBackend();
    await t.pumpWidget(host(const RestoreNewDevicePage(), b));
    await settle(t);
    expect(find.text('Sign in'), findsNWidgets(2)); // step label and button
    expect(find.text('Restore'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.textContaining('Supabase'), findsNothing);
    expect(find.textContaining('project'), findsNothing);
  });

  testWidgets('restore page: signed in restores everything', (t) async {
    tall(t);
    final b = _Restoring(session: _signedIn);
    await t.pumpWidget(host(const RestoreNewDevicePage(), b));
    await settle(t);
    await t.tap(find.text('Restore everything').first);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.tap(find.text('Restore everything').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('restoreEverything'));
  });

  testWidgets('weeklyBackupsProvider is exported for overrides', (t) async {
    expect(weeklyBackupsProvider, isNotNull);
  });
}

class _NoSnaps extends AccountFakeBackend {
  @override
  Future<List<api.SnapshotInfo>> snapshots() async => throw StateError('sync is not set up');
}

class _Hanging extends AccountFakeBackend {
  _Hanging({super.session});
  @override
  Future<List<api.SnapshotInfo>> snapshots() => Completer<List<api.SnapshotInfo>>().future;
}

class _Restoring extends AccountFakeBackend {
  _Restoring({super.session});
  @override
  Future<api.RestoreReport> restoreEverything() async {
    calls.add('restoreEverything');
    return const api.RestoreReport(tables: [], pluginsReinstalled: 0, pluginsFailed: [], finishedAt: 0);
  }
}

class _Waiting extends AccountFakeBackend {
  _Waiting({super.session});
  @override
  Future<api.SyncStatus> syncStatus() async => api.SyncStatus(phase: session == null ? api.SyncPhase.signedOut : api.SyncPhase.upToDate, pendingChanges: 10956);
}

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

Future<void> openPanel(WidgetTester t, {api.AuthSession? session}) => openAccountPanel(t, session: session);

Finder fields() => find.descendant(of: find.byType(SignInSheet), matching: find.byType(TextField));

void main() {
  createAccountTests();
  testWidgets('profile card opens sign-in, then shows the account', (t) async {
    tall(t);
    final b = AccountFakeBackend();
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Phone');
    await t.tap(find.byKey(const Key('signInPill')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.enterText(fields().at(0), 'test@example.com');
    await t.enterText(fields().at(1), 'made-up-pass');
    await t.tap(find.widgetWithText(PrimaryButton, 'Sign in').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('signIn:test@example.com'));
    expect(find.text('test@example.com'), findsNothing); // the email shows only inside the account details
    expect(find.byKey(const Key('signedInPill')), findsOneWidget);
  });

  testWidgets('signed out: Profile shows a small Sign in pill (no sync words) and a tap opens the sign-in sheet', (t) async {
    tall(t);
    await t.pumpWidget(host(const ProfilePage(), AccountFakeBackend()));
    await settle(t);
    expect(find.byKey(const Key('signInPill')), findsOneWidget);
    expect(find.byKey(const Key('signedInPill')), findsNothing);
    expect(find.textContaining('Sync'), findsNothing);
    expect(t.getSize(find.byKey(const Key('signInPill'))).height, greaterThanOrEqualTo(39.9));
    await t.tap(find.byKey(const Key('signInPill')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(SignInSheet), findsOneWidget);
  });

  testWidgets('a tap just beside the Sign in pill never opens the name editor', (t) async {
    tall(t);
    await t.pumpWidget(host(const ProfilePage(), AccountFakeBackend()));
    await settle(t);
    final pill = t.getRect(find.byKey(const Key('signInPill')));
    for (final at in [pill.topCenter.translate(0, -3), pill.centerRight.translate(12, 0), pill.bottomCenter.translate(0, 3)]) {
      await t.tapAt(at);
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(EditableText), findsNothing, reason: '$at');
    }
    await t.tap(find.byKey(const Key('profileName')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(EditableText), findsOneWidget);
  });

  testWidgets('signed in: the Signed in tag opens the account panel, with a 48 dp touch area', (t) async {
    tall(t);
    await t.pumpWidget(host(const ProfilePage(), AccountFakeBackend(session: _signedIn)));
    await settle(t);
    expect(find.byKey(const Key('signInPill')), findsNothing);
    expect(find.textContaining('Sync'), findsNothing);
    final box = find.ancestor(of: find.byKey(const Key('signedInPill')), matching: find.byType(SizedBox)).first;
    expect(t.getSize(box).height, greaterThanOrEqualTo(47.9));
    await t.tap(find.byKey(const Key('signedInPill')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Signed in as test@example.com'), findsOneWidget);
  });

  testWidgets('signed in: card opens the account sheet with Sync now and Sign out', (t) async {
    tall(t);
    final b = AccountFakeBackend(session: _signedIn);
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    await openPanel(t, session: _signedIn);
    expect(find.text('Signed in as test@example.com'), findsOneWidget);
    await t.tap(find.text('Sync now'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('syncNow'));
    await t.tap(find.text('Sign out'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('signOut'));
    expect(t.widget<Text>(find.byKey(const Key('profileName'))).data, 'Phone');
  });

  testWidgets('Sign out everywhere is its own button', (t) async {
    tall(t);
    final b = AccountFakeBackend(session: _signedIn);
    await t.pumpWidget(host(const ProfilePage(), b));
    await settle(t);
    await openPanel(t, session: _signedIn);
    await t.tap(find.byKey(const Key('signOutEverywhere')));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, isNot(contains('signOutEverywhere')), reason: 'asked first');
    await t.tap(find.text('Sign out').last);
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(b.calls, contains('signOutEverywhere'));
    expect(b.calls, isNot(contains('signOut')));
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
  Future<api.SyncStatus> syncStatus() async => api.SyncStatus(phase: session == null ? api.SyncPhase.signedOut : api.SyncPhase.upToDate, pendingChanges: 10956, failedChanges: 0, roundRunning: false);
}

Future<void> _openCreateFromProfile(WidgetTester t, AccountFakeBackend b) async {
  await t.pumpWidget(host(const ProfilePage(), b));
  await settle(t);
  await openPanel(t);
  await t.tap(find.byKey(const Key('switchCreate')));
  await t.pumpAndSettle(const Duration(milliseconds: 100));
}

Future<void> _tapCreate(WidgetTester t) async {
  await t.tap(find.widgetWithText(PrimaryButton, 'Create account').last);
  await t.pumpAndSettle(const Duration(milliseconds: 100));
}

void createAccountTests() {
  group('create account', () {
    testWidgets('reachable from the Profile sign-in sheet and back', (t) async {
      tall(t);
      await _openCreateFromProfile(t, AccountFakeBackend());
      expect(find.text('At least 6 characters'), findsOneWidget);
      expect(find.text('Have an account? Sign in'), findsOneWidget);
      await t.tap(find.byKey(const Key('switchCreate')));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('New here? Create an account'), findsOneWidget);
      expect(find.byKey(const Key('passwordHint')), findsNothing);
    });

    testWidgets('reachable from the Sync page button', (t) async {
      tall(t);
      await t.pumpWidget(host(const SyncPage(), AccountFakeBackend()));
      await settle(t);
      await t.tap(find.widgetWithText(SecondaryButton, 'Create account'));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('passwordHint')), findsOneWidget);
      expect(find.text('Have an account? Sign in'), findsOneWidget);
    });

    testWidgets('checks empty fields, a bad email and a short password in plain words', (t) async {
      tall(t);
      final b = AccountFakeBackend();
      await _openCreateFromProfile(t, b);
      await _tapCreate(t);
      expect(find.text('Type your email and a password.'), findsOneWidget);
      await t.enterText(fields().at(0), 'not-an-email');
      await t.enterText(fields().at(1), 'abcdef');
      await _tapCreate(t);
      expect(find.text("That doesn't look like an email address."), findsOneWidget);
      await t.enterText(fields().at(0), 'a@b.com');
      await t.enterText(fields().at(1), 'abc');
      await _tapCreate(t);
      expect(find.text('That password is too short. Use at least 6 characters.'), findsOneWidget);
      expect(b.calls.where((c) => c.startsWith('create')), isEmpty);
    });

    testWidgets('a session means signed in', (t) async {
      tall(t);
      final b = AccountFakeBackend();
      await _openCreateFromProfile(t, b);
      await t.enterText(fields().at(0), 'new@example.com');
      await t.enterText(fields().at(1), 'longenough');
      await _tapCreate(t);
      expect(b.calls, contains('create:new@example.com'));
      expect(find.byType(SignInSheet), findsNothing);
      expect(find.byKey(const Key('signedInPill')), findsOneWidget);
    });

    testWidgets('no session shows Check your email, with Resend and Back', (t) async {
      tall(t);
      final b = AccountFakeBackend()..createKind = CreateKind.confirmEmailSent;
      await _openCreateFromProfile(t, b);
      await t.enterText(fields().at(0), 'new@example.com');
      await t.enterText(fields().at(1), 'longenough');
      await _tapCreate(t);
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text('We sent a link to new@example.com. Open it on this phone to finish.'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Resend email'));
      await t.pump();
      expect(b.calls, contains('resend:new@example.com'));
      await t.pump(const Duration(seconds: 3));
      await t.tap(find.byKey(const Key('backToSignIn')));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.widgetWithText(PrimaryButton, 'Sign in'), findsOneWidget);
    });

    testWidgets('Resend is hidden when the core cannot resend', (t) async {
      tall(t);
      final b = AccountFakeBackend()
        ..createKind = CreateKind.confirmEmailSent
        ..canResend = false;
      await _openCreateFromProfile(t, b);
      await t.enterText(fields().at(0), 'new@example.com');
      await t.enterText(fields().at(1), 'longenough');
      await _tapCreate(t);
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text('Resend email'), findsNothing);
    });

    testWidgets('an already-registered failure shows the plain reason and keeps the form', (t) async {
      tall(t);
      final b = AccountFakeBackend()
        ..createKind = CreateKind.failed
        ..createMessage = 'That email already has an account. Sign in instead.';
      await _openCreateFromProfile(t, b);
      await t.enterText(fields().at(0), 'old@example.com');
      await t.enterText(fields().at(1), 'longenough');
      await _tapCreate(t);
      expect(find.byKey(const Key('formError')), findsOneWidget);
      expect(find.text('That email already has an account. Sign in instead.'), findsOneWidget);
      expect(find.byType(SignInSheet), findsOneWidget);
    });

    test('the real backend wording maps core errors', () {
      expect(needsEmailConfirmation(Exception('the server gave no session; if sign-ups need an email confirmation, confirm it first')), isTrue);
      expect(needsEmailConfirmation(Exception('timed out')), isFalse);
      expect(signUpErrorText(Exception('User already registered')), 'That email already has an account. Sign in instead.');
      expect(signUpErrorText(Exception('Password should be at least 6 characters')), 'That password is too short. Use at least 6 characters.');
    });
  });
}

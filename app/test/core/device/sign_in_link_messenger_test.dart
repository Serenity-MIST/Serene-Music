import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/device_links.dart';
import 'package:serene_music/core/device/sign_in_link_messenger.dart';

const _expired = 'That sign-in link is not valid or has expired.';

Widget _app(Stream<String> results, {void Function(WidgetRef)? onSignedIn}) =>
    ProviderScope(
  child: MaterialApp(
    builder: (context, child) => SignInLinkMessenger(
      results: results,
      onSignedIn: onSignedIn,
      child: child!,
    ),
    home: const Scaffold(body: Text('tab')),
  ),
);

void main() {
  setUp(resetSignInLinkStateForTest);

  testWidgets('an expired link shows the friendly message on any screen', (
    tester,
  ) async {
    final c = StreamController<String>.broadcast();
    var signedInCalls = 0;
    await tester.pumpWidget(_app(c.stream, onSignedIn: (_) => signedInCalls++));
    await handleSignInLinkForTest(
      'serene://auth#error=access_denied&error_code=otp_expired',
      (_) async => throw Exception('expired'),
      friendly: (_) => _expired,
    );
    c.add(_expired); // the real stream fires from the same publish
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_expired), findsOneWidget);
    expect(signedInCalls, 0);
    await c.close();
  });

  testWidgets('the same message twice in a row shows both times', (
    tester,
  ) async {
    final c = StreamController<String>.broadcast();
    await tester.pumpWidget(_app(c.stream));
    for (var i = 0; i < 2; i++) {
      await handleSignInLinkForTest(
        'serene://auth#error=access_denied',
        (_) async => throw Exception('expired'),
        friendly: (_) => _expired,
      );
      c.add(_expired);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(_expired), findsOneWidget, reason: 'try ${i + 1}');
      ScaffoldMessenger.of(
        tester.element(find.text('tab')),
      ).removeCurrentSnackBar();
      await tester.pump(const Duration(milliseconds: 400));
    }
    await c.close();
  });

  testWidgets('a result that finished before the app was up still shows', (
    tester,
  ) async {
    await handleSignInLinkForTest(
      'serene://auth#error=x',
      (_) async => throw Exception('expired'),
      friendly: (_) => _expired,
    );
    expect(pendingSignInLinkResult, _expired);
    final c = StreamController<String>.broadcast();
    await tester.pumpWidget(_app(c.stream));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_expired), findsOneWidget);
    expect(pendingSignInLinkResult, isNull);
    await c.close();
  });

  testWidgets('a link that finishes while the app is open says signed in', (
    tester,
  ) async {
    final c = StreamController<String>.broadcast();
    var signedInCalls = 0;
    await tester.pumpWidget(_app(c.stream, onSignedIn: (_) => signedInCalls++));
    await handleSignInLinkForTest('serene://auth#access_token=a', (_) async {});
    c.add('signedIn');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("You're signed in."), findsOneWidget);
    expect(signedInCalls, 1);
    await c.close();
  });
}

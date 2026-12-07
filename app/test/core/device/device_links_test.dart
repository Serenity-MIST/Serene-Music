import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/device_links.dart';

void main() {
  test('permission strings map to the enum, unknown is denied', () {
    expect(audioPermissionFromString('granted'), AudioPermission.granted);
    expect(audioPermissionFromString('denied'), AudioPermission.denied);
    expect(
      audioPermissionFromString('permanentlyDenied'),
      AudioPermission.permanentlyDenied,
    );
    expect(audioPermissionFromString(null), AudioPermission.denied);
    expect(audioPermissionFromString('???'), AudioPermission.denied);
  });

  group('sign-in link results', () {
    setUp(resetSignInLinkStateForTest);

    test('error link stores a friendly message, taken once', () async {
      await handleSignInLinkForTest(
        'serene://auth#error=access_denied',
        (_) async => throw Exception('link has error'),
        friendly: (_) => 'Link expired. Ask for a new one.',
      );
      expect(pendingSignInLinkResult, 'Link expired. Ask for a new one.');
      expect(takeSignInLinkResult(), 'Link expired. Ask for a new one.');
      expect(takeSignInLinkResult(), isNull);
      expect(pendingSignInLinkResult, isNull);
    });

    test('raw or empty friendly text falls back to the default line', () async {
      const fallback = "That sign-in link didn't work. Try again.";
      await handleSignInLinkForTest(
        'serene://auth#error=x',
        (_) async => throw Exception('boom'),
        friendly: (_) => '',
      );
      expect(takeSignInLinkResult(), fallback);
      await handleSignInLinkForTest(
        'serene://auth#error=x',
        (_) async => throw Exception('boom'),
        friendly: (raw) => raw,
      );
      expect(takeSignInLinkResult(), fallback);
    });

    test('success stores signedIn and streams it', () async {
      final live = <String>[];
      final sub = signInLinkResults.listen(live.add);
      await handleSignInLinkForTest('serene://auth#access_token=a', (_) async {});
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(live, ['signedIn']);
      expect(takeSignInLinkResult(), 'signedIn');
      expect(takeSignInLinkResult(), isNull);
    });

    test('non-auth links are ignored', () async {
      await handleSignInLinkForTest('https://example.com', (_) async {});
      expect(pendingSignInLinkResult, isNull);
    });
  });
}

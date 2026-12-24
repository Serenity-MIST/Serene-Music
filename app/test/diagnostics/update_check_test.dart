import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:serene_music/diagnostics/app_version.dart';
import 'package:serene_music/diagnostics/update_check.dart';

const sample = '''
{"tag_name":"v0.2.0","html_url":"https://github.com/o/r/releases/tag/v0.2.0",
 "body":"  Calmer queue.\\n",
 "assets":[{"name":"notes.txt","browser_download_url":"https://x/notes.txt"},
           {"name":"serene.apk","browser_download_url":"https://x/serene.apk"}]}
''';

void main() {
  test('fallbackAppVersion matches pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final v = line.substring('version:'.length).trim().split('+').first;
    expect(fallbackAppVersion, v);
  });

  test('loadAppVersion reads the version the app was built with, else the fallback', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    PackageInfo.setMockInitialValues(appName: 'Serene', packageName: 'x', version: '7.1.2', buildNumber: '9', buildSignature: '');
    expect(await loadAppVersion(), '7.1.2');
    expect(runningAppVersion, '7.1.2');
    runningAppVersion = fallbackAppVersion;
  });

  group('version compare', () {
    test('basic ordering', () {
      expect(isNewerVersion('v0.2.0', '0.1.0'), isTrue);
      expect(isNewerVersion('0.1.0', '0.1.0'), isFalse);
      expect(isNewerVersion('0.1.0', '0.2.0'), isFalse);
      expect(isNewerVersion('1.0.0', '0.9.9'), isTrue);
      expect(isNewerVersion('0.10.0', '0.9.0'), isTrue);
      expect(isNewerVersion('0.1.1+5', '0.1.0'), isTrue);
    });
    test('pre-release is older than release; junk is never newer', () {
      expect(isNewerVersion('1.0.0', '1.0.0-beta.1'), isTrue);
      expect(isNewerVersion('1.0.0-beta.2', '1.0.0-beta.1'), isTrue);
      expect(isNewerVersion('1.0.0-beta.1', '1.0.0'), isFalse);
      expect(isNewerVersion('nightly', '0.1.0'), isFalse);
    });
  });

  test('parses a release with an apk asset', () {
    final r = parseRelease(sample, '0.1.0') as UpdateAvailable;
    expect(r.version, '0.2.0');
    expect(r.notes, 'Calmer queue.');
    expect(r.htmlUrl, 'https://github.com/o/r/releases/tag/v0.2.0');
    expect(r.apkUrl, 'https://x/serene.apk');
  });

  test('same or older tag is up to date; bad JSON is an error', () {
    expect(parseRelease(sample, '0.2.0'), isA<UpdateUpToDate>());
    expect(parseRelease(sample, '0.3.0'), isA<UpdateUpToDate>());
    expect(parseRelease('nope', '0.1.0'), isA<UpdateError>());
    expect(parseRelease(jsonEncode({'tag_name': 'x'}), '0.1.0'), isA<UpdateError>());
  });

  test('empty repo uses the default Serene repo', () async {
    Uri? seen;
    final r = await checkForUpdates(repo: '  ', currentVersion: '0.1.0', fetch: (u) async {
      seen = u;
      return sample;
    });
    expect(r, isA<UpdateAvailable>());
    expect(defaultUpdateRepo, 'Serenity-MIST/Serene-Music');
    expect(seen.toString(), 'https://api.github.com/repos/Serenity-MIST/Serene-Music/releases/latest');
  });

  test('uses the releases/latest url and maps failures', () async {
    Uri? seen;
    final ok = await checkForUpdates(repo: 'o/r', currentVersion: '0.1.0', fetch: (u) async {
      seen = u;
      return sample;
    });
    expect(ok, isA<UpdateAvailable>());
    expect(seen.toString(), 'https://api.github.com/repos/o/r/releases/latest');

    final bad = await checkForUpdates(repo: 'o/r', currentVersion: '0.1.0', fetch: (_) async => throw const SocketException('x'));
    expect((bad as UpdateError).message, 'No connection');
    final http = await checkForUpdates(repo: 'o/r', currentVersion: '0.1.0', fetch: (_) async => throw const HttpException('GitHub answered 403'));
    expect((http as UpdateError).message, 'GitHub answered 403');
    expect(await checkForUpdates(repo: 'not a repo', currentVersion: '0.1.0', fetch: (_) async => ''), isA<UpdateError>());
  });

  group('beta updates', () {
    String list(List<(String, bool)> r) => jsonEncode([
      for (final (tag, pre) in r) {'tag_name': tag, 'prerelease': pre, 'html_url': 'h', 'assets': const <Object>[]},
    ]);
    Future<UpdateResult> ask(String current, List<(String, bool)> r) => checkForUpdates(
      repo: 'o/r', currentVersion: current, beta: true,
      fetch: (u) async {
        expect(u.toString(), 'https://api.github.com/repos/o/r/releases?per_page=30');
        return list(r);
      },
    );

    test('offers the newest one, beta or not', () async {
      final beta = await ask('1.1.0', [('v1.1.0', false), ('v1.2.0-beta.2', true), ('v1.2.0-beta.1', true)]);
      expect(beta, isA<UpdateAvailable>().having((u) => u.version, 'version', '1.2.0-beta.2').having((u) => u.beta, 'beta', isTrue));
      final done = await ask('1.2.0-beta.2', [('v1.2.0-beta.2', true), ('v1.2.0', false)]);
      expect(done, isA<UpdateAvailable>().having((u) => u.version, 'version', '1.2.0').having((u) => u.beta, 'beta', isFalse));
    });

    test('never goes back, and no releases is a plain error', () async {
      expect(await ask('1.2.0', [('v1.2.0-beta.2', true), ('v1.1.0', false)]), isA<UpdateUpToDate>());
      expect(await ask('1.2.0', []), isA<UpdateError>());
    });
  });
}

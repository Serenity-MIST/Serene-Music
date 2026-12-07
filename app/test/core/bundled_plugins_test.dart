import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/state/bundled_plugins.dart';

void main() {
  const b = BundledPlugin('serene.deezer', '0.2.0', 'deezer');

  BundledAction decide({String? seen, String? installed, bool repo = false}) =>
      decideBundled(
        bundled: b,
        seenVersion: seen,
        installedVersion: installed,
        installedFromRepo: repo,
      );

  test('fresh install: installs', () {
    expect(decide(), BundledAction.install);
  });

  test('removed by the user: stays removed', () {
    expect(decide(seen: '0.1.0'), BundledAction.skip);
    expect(decide(seen: '0.2.0'), BundledAction.skip);
  });

  test('newer bundled copy updates the bundled install', () {
    expect(decide(seen: '0.1.0', installed: '0.1.0'), BundledAction.update);
    expect(decide(installed: '0.1.0'), BundledAction.update);
  });

  test('same or older bundled copy: nothing to do', () {
    expect(decide(seen: '0.2.0', installed: '0.2.0'), BundledAction.skip);
    expect(decide(seen: '0.2.0', installed: '0.3.0'), BundledAction.skip);
  });

  test('installed from a repo: never overwritten', () {
    expect(decide(seen: '0.1.0', installed: '0.1.0', repo: true), BundledAction.skip);
    expect(decide(installed: '0.1.0', repo: true), BundledAction.skip);
  });

  test('version compare', () {
    expect(compareVersions('0.1.10', '0.1.9'), 1);
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('1.0.0-beta', '1.0.1'), -1);
  });
}

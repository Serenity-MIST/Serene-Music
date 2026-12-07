import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import 'fakes.dart';

class _RepoBackend extends FakeBackend {
  List<api.AvailablePlugin> avail = [
    const api.AvailablePlugin(repoUrl: 'https://r/repo.json', id: 'archive-org', name: 'Internet Archive', version: '1.0.0', description: 'Free music', kinds: [api.PluginKind.source], updateAvailable: false),
    const api.AvailablePlugin(repoUrl: 'https://r/repo.json', id: 'harbor', name: 'Harbor', version: '2.4.0', kinds: [api.PluginKind.source], installedVersion: '2.3.1', updateAvailable: true),
  ];
  @override
  Future<List<api.AvailablePlugin>> availablePlugins() async => avail;
  @override
  Future<api.InstalledPlugin> installPlugin(String repoUrl, String id) async {
    calls.add('install:$repoUrl:$id');
    avail = avail.where((a) => a.id != id).toList();
    return plugins.first;
  }

  @override
  Future<api.InstalledPlugin> updatePlugin(String id) async {
    calls.add('update:$id');
    return plugins.first;
  }
}

void main() {
  setUp(() => StaggerIn.enabled = false);
  tearDown(() => StaggerIn.enabled = true);

  testWidgets('Music sources lists repo plugins to install and update', (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    final b = _RepoBackend();
    await t.pumpWidget(host(const SourcesPage(), b));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Internet Archive'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('install:archive-org')));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(b.calls, contains('install:https://r/repo.json:archive-org'));
    expect(find.text('Internet Archive'), findsNothing);
    await t.tap(find.byKey(const ValueKey('update:harbor')));
    await t.pump(const Duration(milliseconds: 50));
    expect(b.calls, contains('update:harbor'));
    await t.pump(const Duration(seconds: 4));
  });

  test('settings health counts only source plugins', () {
    const meta = api.InstalledPlugin(id: 'deezer', name: 'Deezer', version: '1', kinds: [api.PluginKind.metadata], provides: [], settings: [], enabled: true, installedAt: 1, updatedAt: 1);
    expect(healthCounts([meta], const []), (0, 0, 0));
  });
}

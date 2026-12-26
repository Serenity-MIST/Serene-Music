import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/plugin_detail_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/source_updates.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import 'fakes.dart';

class _RepoBackend extends FakeBackend {
  List<api.AvailablePlugin> avail = [
    const api.AvailablePlugin(repoUrl: 'https://r/repo.json', id: 'archive-org', name: 'Internet Archive', version: '1.0.0', description: 'Free music', kinds: [api.PluginKind.source], updateAvailable: false, changes: []),
    const api.AvailablePlugin(repoUrl: 'https://r/repo.json', id: 'harbor', name: 'Harbor', version: '2.4.0', kinds: [api.PluginKind.source], installedVersion: '2.3.1', updateAvailable: true, changes: [
      api.PluginChange(version: '2.4.0', text: 'Finds more songs.'),
      api.PluginChange(version: '2.3.1', text: 'Starts faster.'),
    ]),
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

  @override
  Future<List<api.InstalledPlugin>> updateAllPlugins() async {
    calls.add('updateAll');
    return [plugins.first];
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
    // An update says what it changes, not what the installed one already did.
    expect(find.text('v2.3.1 to v2.4.0\nFinds more songs.'), findsOneWidget);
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

  testWidgets('two updates: one button for both, and it says when one failed', (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    api.AvailablePlugin newer(String id) => api.AvailablePlugin(
      repoUrl: 'https://r/repo.json', id: id, name: id, version: '2.0.0', kinds: const [api.PluginKind.source], installedVersion: '1.0.0', updateAvailable: true, changes: const []);
    final b = _RepoBackend()..avail = [newer('harbor'), newer('quay')];
    await t.pumpWidget(host(const SourcesPage(), b));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.tap(find.byKey(const Key('updateAllPlugins')));
    await t.pump(const Duration(milliseconds: 300));
    expect(b.calls, contains('updateAll'));
    expect(find.text('Updated 1 of 2. Try the rest again.'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('automatic updates: on at first, and the switch is kept', (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    final b = _RepoBackend();
    await t.pumpWidget(host(const SourcesPage(), b));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    final sw = find.byKey(const Key('sourceAutoUpdate'));
    expect(t.widget<SereneSwitch>(sw).value, isTrue);
    await t.tap(sw);
    await t.pump(const Duration(milliseconds: 300));
    expect(b.settings[sourceAutoUpdateKey], 'false');
    expect(b.calls, isNot(contains('updateAll')));
    await t.tap(sw);
    await t.pump(const Duration(milliseconds: 300));
    expect(b.settings[sourceAutoUpdateKey], 'true');
    expect(b.calls, contains('updateAll'), reason: 'turned on: what waits is installed at once');
    await t.pump(const Duration(seconds: 5));
  });

  test('sources update by themselves only while the switch is on', () async {
    Future<List<String>> run(String? saved) async {
      final b = _RepoBackend();
      if (saved != null) b.settings[sourceAutoUpdateKey] = saved;
      final c = ProviderContainer(overrides: [youBackendProvider.overrideWithValue(b)]);
      addTearDown(c.dispose);
      await updateSourcesNow(c);
      return b.calls;
    }

    expect(await run(null), contains('updateAll'));
    expect(await run('false'), isNot(contains('updateAll')));
  });

  testWidgets("a source's page says what its version changed", (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(host(const PluginDetailPage(pluginId: 'harbor'), _RepoBackend()));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('v2.3.1\nStarts faster.'), findsOneWidget);
    expect(find.textContaining('Finds more songs.'), findsNothing);
  });

  test('settings health counts only source plugins', () {
    const meta = api.InstalledPlugin(id: 'deezer', name: 'Deezer', version: '1', kinds: [api.PluginKind.metadata], provides: [], settings: [], enabled: true, installedAt: 1, updatedAt: 1);
    expect(healthCounts([meta], const []), (0, 0, 0));
  });
}

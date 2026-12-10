import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/plugin_detail_page.dart';
import 'package:serene_music/ui/mobile/you/sources_data.dart';
import 'package:serene_music/ui/mobile/you/sources_list_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/sources_priority_sheet.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts;
import 'fakes.dart';
import 'mockup_c.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

class _KeyBackend extends RealLikeBackendC {
  _KeyBackend() {
    needsKeyList = const [api.SourceNeedsKey(pluginId: 'serene.lastfm', key: 'apiKey', label: 'API key')];
    plugins = [...plugins, api.InstalledPlugin(id: 'serene.lastfm', name: 'Last.fm', version: '1', kinds: const [api.PluginKind.metadata], provides: const [api.PluginFunction.getArtist], settings: const [api.PluginSettingSpec(key: 'apiKey', settingType: api.SettingType.secret, label: 'API key', required_: true, options: [])], enabled: true, installedAt: 1, updatedAt: 1)];
  }
}

void main() {
  setUp(() => StaggerIn.enabled = false);
  tearDown(() => StaggerIn.enabled = true);

  testWidgets('installed sources are rows with a badge, name and state line', (t) async {
    _phone(t);
    await t.pumpWidget(host(const SourcesPage(), RealLikeBackendC()));
    await _settle(t);
    expect(find.byKey(const ValueKey('source:archive-org')), findsOneWidget);
    expect(find.byKey(const ValueKey('source:serene.dlp')), findsOneWidget);
    expect(find.text('Internet Archive (example)'), findsOneWidget);
    expect(find.textContaining('Working'), findsWidgets);
  });

  test('provider fields follow the plugin provides list', () {
    final b = RealLikeBackendC();
    expect(suppliesField(b.plugins, 'serene.lrclib', 'artwork'), isFalse);
    expect(suppliesField(b.plugins, 'serene.lrclib', 'lyrics'), isTrue);
    expect(suppliesField(b.plugins, 'serene.deezer', 'artwork'), isTrue);
    expect(suppliesField(b.plugins, 'serene.deezer', 'lyrics'), isFalse);
    expect(suppliesField(const [], 'lrclib', 'artwork'), isFalse);
  });

  testWidgets('priority sheet hides lyrics-only under Covers and dims keyless providers', (t) async {
    await loadSereneFonts();
    _phone(t);
    await t.pumpWidget(host(const ProviderPrioritySheet(), RealLikeBackendC()));
    await _settle(t);
    expect(find.text('LRCLIB'), findsNothing);
    expect(find.text('Not available · closed to new apps'), findsOneWidget);
    expect(find.text('Optional · no key added'), findsWidgets);
    expect(find.text('MusicBrainz'), findsOneWidget);
    await t.tap(find.text('Lyrics'));
    await _settle(t);
    expect(find.text('LRCLIB'), findsOneWidget);
    expect(find.text('Deezer'), findsNothing);
  });

  testWidgets('built-in plugins are listed and open their page', (t) async {
    _phone(t);
    await t.pumpWidget(host(const SourcesListPage(), RealLikeBackendC()));
    await _settle(t);
    expect(find.text('Built in'), findsOneWidget);
    expect(find.byKey(const ValueKey('builtin:serene.lrclib')), findsOneWidget);
    expect(find.byKey(const ValueKey('builtin:serene.dlp')), findsNothing);
    await t.tap(find.byKey(const ValueKey('builtin:serene.lrclib')));
    await _settle(t);
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(find.textContaining('Built in'), findsWidgets);
  });

  testWidgets('Add key opens the installed plugin page', (t) async {
    // Tall view: the merged page is long, so the Better picks row is on screen without scrolling.
    t.view.physicalSize = const Size(1080, 12000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(host(const SourcesPage(), _KeyBackend()));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('addKey:lastfm')));
    await _settle(t);
    expect(find.byType(PluginDetailPage), findsOneWidget);
  });
}

// Settings full pass, sources items S1-S7, S14 and S26. Fake data only.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/music_folders.dart';
import 'package:serene_music/ui/mobile/you/plugin_detail_page.dart';
import 'package:serene_music/ui/mobile/you/setting_anchor.dart';
import 'package:serene_music/ui/mobile/you/sources_data.dart';
import 'package:serene_music/ui/mobile/you/sources_list_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts;
import 'fakes.dart';
import 'mockup_c.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

/// 360 dp wide, text at 1.3x.
void _small(WidgetTester t) {
  t.view.physicalSize = const Size(360, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget _scaled(Widget child) => Builder(
  builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)), child: child),
);

api.SourceHealth _h(String id, {api.HealthStatus s = api.HealthStatus.working, String? err, int failures = 0}) =>
    api.SourceHealth(pluginId: id, status: s, calls: 10, failures: failures, timeouts: 0, successRate: 0.9, avgMs: 100, lastError: err);

const _select = api.PluginSettingSpec(
  key: 'server',
  settingType: api.SettingType.select,
  label: 'Server',
  description: 'Automatic tries each server in turn.',
  required_: false,
  options: [
    api.SettingOption(value: api.SettingValue(textValue: ''), label: 'Automatic'),
    api.SettingOption(value: api.SettingValue(textValue: 'a'), label: 'Invidious: yt.chocolatemoo53.com'),
    api.SettingOption(value: api.SettingValue(textValue: 'b'), label: 'Piped: api.piped.private.coffee'),
    api.SettingOption(value: api.SettingValue(textValue: 'c'), label: 'Piped: pipedapi.ducks.party.with.a.very.long.name.example'),
  ],
);

api.InstalledPlugin _src(String id, String name, {List<api.PluginSettingSpec> settings = const [], String? description, bool enabled = true}) => api.InstalledPlugin(
  id: id,
  name: name,
  version: '0.1.0',
  description: description,
  author: 'Someone',
  kinds: const [api.PluginKind.source],
  provides: const [],
  settings: settings,
  repoUrl: 'https://example.test/repo',
  enabled: enabled,
  installedAt: 1,
  updatedAt: 1,
);

class _B extends RealLikeBackendC {
  _B({this.health = const [], this.logs = const [], List<api.AvailablePlugin> avail = const []}) : _avail = avail; // ignore: prefer_initializing_formals
  List<api.SourceHealth> health;
  List<api.PluginLogLine> logs;
  final List<api.AvailablePlugin> _avail;
  @override
  Future<List<api.SourceHealth>> sourceHealth() async => health;
  List<api.PluginSettingValue> stored = const [];
  @override
  Future<List<api.PluginSettingValue>> pluginSettings(String id) async => stored;
  @override
  Future<List<api.PluginLogLine>> pluginLogs(String id, {int limit = 50}) async => logs;
  @override
  Future<List<api.AvailablePlugin>> availablePlugins() async => _avail;
}

api.PluginLogLine _log(String level, String m) => api.PluginLogLine(pluginId: 'yt', at: 1, level: level, message: m);

void main() {
  setUp(() => StaggerIn.enabled = false);
  tearDown(() => StaggerIn.enabled = true);

  test('demo plugins are recognised by id, name or description', () {
    expect(isDemoPlugin(id: 'archive-org', name: 'Internet Archive', description: 'Example source plugin'), isTrue);
    expect(isDemoPlugin(id: 'example-source', name: 'X'), isTrue);
    expect(isDemoPlugin(id: 'x', name: 'Demo player'), isTrue);
    expect(isDemoPlugin(id: 'serene.dlp', name: 'Serene DLP', description: 'Plays songs'), isFalse);
    expect(isDemoPlugin(id: 'exampleton', name: 'Exampleton'), isFalse);
  });

  test('log summary is plain; clean logs say nothing', () {
    expect(logSummary([_log('info', 'search ok')]), isNull);
    expect(logSummary([_log('WARN', 'yt.x.com failed: LOGIN_REQUIRED')]), contains('blocking'));
    expect(logSummary([_log('WARN', 'Companion is starting')]), contains('starting'));
    expect(logSummary([_log('WARN', 'odd thing')]), 'Some requests failed recently.');
  });

  testWidgets('S2: Server options are readable rows at 360 dp and 1.3x, no overflow', (t) async {
    _small(t);
    final b = _B()..plugins = [_src('yt', 'YouTube audio (Invidious and Piped)', settings: const [_select], description: 'Audio source: finds each song on YouTube through public servers and plays its audio track.')];
    await t.pumpWidget(host(_scaled(const PluginDetailPage(pluginId: 'yt')), b));
    await _settle(t);
    final opt = find.byKey(const ValueKey('option:server:1'));
    await t.ensureVisible(opt);
    expect(opt, findsOneWidget);
    expect(t.getSize(opt).height, greaterThanOrEqualTo(48));
    final text = t.widget<Text>(find.descendant(of: opt, matching: find.byType(Text)).first);
    expect(text.style!.fontSize, greaterThan(12));
    expect(find.descendant(of: find.byKey(const ValueKey('option:server:0')), matching: find.text('Automatic')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('S3: the log shows a plain summary; raw lines are behind Details', (t) async {
    _small(t);
    final b = _B(logs: [_log('WARN', 'yt.chocolatemoo53.com failed for stream: LOGIN_REQUIRED'), _log('WARN', 'Companion is starting')]);
    await t.pumpWidget(host(_scaled(const PluginDetailPage(pluginId: 'serene.dlp')), b));
    await _settle(t);
    await t.ensureVisible(find.byKey(const Key('pluginLog')));
    expect(find.byKey(const Key('logSummary')), findsOneWidget);
    expect(find.textContaining('blocking'), findsOneWidget);
    expect(find.byKey(const Key('logRawLine')), findsNothing);
    expect(find.textContaining('LOGIN_REQUIRED'), findsNothing);
    await t.tap(find.byKey(const Key('logDetailsToggle')));
    await _settle(t);
    expect(find.byKey(const Key('logRawLine')), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('S4: avatar and title share a row; the description is full width below', (t) async {
    _small(t);
    final b = _B()..plugins = [_src('yt', 'YouTube audio (Invidious and Piped servers)', description: 'Audio source: finds each song on YouTube through public Invidious and Piped servers.')];
    await t.pumpWidget(host(_scaled(const PluginDetailPage(pluginId: 'yt')), b));
    await _settle(t);
    final title = find.byKey(const Key('pluginTitle'));
    final desc = find.byKey(const Key('pluginDescription'));
    expect(t.widget<Text>(title).maxLines, 2);
    expect(t.widget<Text>(title).overflow, isNot(TextOverflow.ellipsis));
    expect(t.getTopLeft(desc).dy, greaterThan(t.getBottomLeft(title).dy));
    expect(t.getSize(desc).width, greaterThan(t.getSize(title).width));
    expect(t.takeException(), isNull);
  });

  testWidgets('S5: one page; the old Sources route opens the same page and Play order stays', (t) async {
    _small(t);
    await t.pumpWidget(host(_scaled(const SourcesListPage()), RealLikeBackendC()));
    await _settle(t);
    expect(find.byType(SourcesPage), findsOneWidget);
    expect(find.text('Music sources'), findsOneWidget);
    expect(find.text('Sources'), findsNothing);
    expect(find.byKey(const Key('playOrderRow')), findsOneWidget);
    expect(find.byKey(const Key('addRepo')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('S6: Better picks subtitles wrap instead of being cut', (t) async {
    _small(t);
    await t.pumpWidget(host(_scaled(const SourcesPage()), RealLikeBackendC()));
    await _settle(t);
    final sub = find.text('Not available: Spotify closed these to new apps');
    await t.ensureVisible(sub);
    expect(t.widget<Text>(sub).maxLines, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets('S7: demo plugins are not offered to install', (t) async {
    _small(t);
    final b = _B(avail: const [
      api.AvailablePlugin(repoUrl: 'https://r/repo.json', id: 'archive-org', name: 'Internet Archive', version: '1.0.0', description: 'Example source plugin', kinds: [api.PluginKind.source], updateAvailable: false),
      api.AvailablePlugin(repoUrl: 'https://r/repo.json', id: 'harbor-air', name: 'Harbor Air', version: '1.0.0', description: 'Plays songs', kinds: [api.PluginKind.source], updateAvailable: false),
    ]);
    await t.pumpWidget(host(_scaled(const SourcesPage()), b));
    await _settle(t);
    expect(find.byKey(const ValueKey('install:archive-org')), findsNothing);
    expect(find.byKey(const ValueKey('install:harbor-air')), findsOneWidget);
  });

  testWidgets('S14: Music folders are not on Music sources; their own page has them', (t) async {
    _small(t);
    await t.pumpWidget(host(_scaled(const SourcesPage()), RealLikeBackendC()));
    await _settle(t);
    expect(find.textContaining('Music folders'), findsNothing);
    expect(find.byKey(const Key('addFolder')), findsNothing);
    await t.pumpWidget(host(_scaled(const MusicFoldersPage()), RealLikeBackendC()));
    await _settle(t);
    expect(find.text('Music folders'), findsWidgets);
    expect(find.byKey(const Key('addFolder')), findsOneWidget);
  });

  testWidgets('S26: a source that core says needs a key shows it on the row, the page and a button to the field', (t) async {
    _small(t);
    const keySpec = api.PluginSettingSpec(key: 'apiKey', settingType: api.SettingType.secret, label: 'API key', required_: true, options: []);
    final b = _B(health: [_h('needs', s: api.HealthStatus.down, failures: 19, err: 'failed (Auth): Add your API key')])
      ..plugins = [_src('needs', 'Keyed source', settings: const [keySpec]), _src('serene.dlp', 'Serene DLP')]
      ..needsKeyList = const [api.SourceNeedsKey(pluginId: 'needs', key: 'apiKey', label: 'API key')];
    await t.pumpWidget(host(_scaled(const SourcesPage()), b));
    await _settle(t);
    expect(find.textContaining('Needs a key'), findsOneWidget);
    expect(find.textContaining('Keyed source down'), findsNothing);
    expect(find.textContaining('Down'), findsNothing);
    expect(t.takeException(), isNull);

    await t.pumpWidget(host(_scaled(const PluginDetailPage(pluginId: 'needs')), b));
    await _settle(t);
    expect(find.textContaining('Needs a key'), findsOneWidget);
    expect(find.textContaining('failed'), findsNothing);
    expect(find.text('Add API key'), findsOneWidget);
    await t.tap(find.byKey(const Key('addKeyButton')));
    await _settle(t);
    expect(SettingAnchor.keyFor('plugin:needs:apiKey'), isNotNull);
    final field = t.getRect(find.byKey(const ValueKey('needs.apiKey')));
    expect(field.top, greaterThanOrEqualTo(0));
    expect(field.bottom, lessThanOrEqualTo(3000));
    expect(t.takeException(), isNull);
  });

  testWidgets('a plugin with a secret setting but not in the core list does not say Needs a key', (t) async {
    _small(t);
    const keySpec = api.PluginSettingSpec(key: 'apiKey', settingType: api.SettingType.secret, label: 'API key', required_: true, options: []);
    final b = _B()..plugins = [_src('has', 'Keyed source', settings: const [keySpec])];
    await t.pumpWidget(host(_scaled(const SourcesPage()), b));
    await _settle(t);
    expect(find.textContaining('Needs a key'), findsNothing);
  });

  testWidgets('S1: health and the last error are shown as core reports them', (t) async {
    t.view.physicalSize = const Size(1080, 4000);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    final b = _B(health: [_h('serene.dlp', s: api.HealthStatus.slow, failures: 3, err: 'plugin serene.dlp failed (Network): no server worked')]);
    await t.pumpWidget(host(const PluginDetailPage(pluginId: 'serene.dlp'), b));
    await _settle(t);
    expect(find.textContaining('3 failed'), findsOneWidget);
    expect(find.textContaining('Last error: plugin serene.dlp failed (Network)'), findsOneWidget);
  });

  for (final saved in [false, true]) {
    testWidgets('S35: the key field hint says ${saved ? 'Saved' : 'Paste your key'}, whole at 360 dp and 1.3x', (t) async {
      await loadSereneFonts();
      _small(t);
      const keySpec = api.PluginSettingSpec(key: 'apiKey', settingType: api.SettingType.secret, label: 'API key', required_: true, options: []);
      final b = _B()..plugins = [_src('lastfm', 'Last.fm', settings: const [keySpec])];
      if (saved) {
        b.stored = const [api.PluginSettingValue(key: 'apiKey', value: api.SettingValue(textValue: 'x'))];
      } else {
        b.needsKeyList = const [api.SourceNeedsKey(pluginId: 'lastfm', key: 'apiKey', label: 'API key')];
      }
      await t.pumpWidget(host(_scaled(const PluginDetailPage(pluginId: 'lastfm')), b));
      await _settle(t);
      final hint = saved ? 'Saved · type to replace' : 'Paste your key';
      expect(find.text(hint), findsOneWidget);
      expect(find.text(saved ? 'Paste your key' : 'Saved · type to replace'), findsNothing);
      expect(find.textContaining('Hidden'), findsNothing);
      final p = t.renderObject<RenderParagraph>(find.text(hint));
      expect(p.didExceedMaxLines, isFalse);
      expect(t.getSize(find.byKey(const Key('keyField'))).height, greaterThanOrEqualTo(48));
      expect(t.takeException(), isNull);
    });
  }
}

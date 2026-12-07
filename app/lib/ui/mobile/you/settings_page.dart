import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/audio_settings_provider.dart';
import '../../../design/design.dart';
import 'downloads_page.dart';
import 'stats_widgets.dart';
import 'playback_page.dart';
import 'sources_page.dart';
import 'your_data_page.dart';
import 'sources_data.dart';
import 'you_common.dart';
import 'you_providers.dart';

const qualityNames = ['Low', 'Normal', 'High', 'Very high'];
String qualityName(api.StreamQuality q) => qualityNames[q.index];

/// Settings home: four categories, each with a state line.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _show(String words) => _q.isEmpty || words.contains(_q);

  void _open(Widget page) => pushYou<void>(context, page);

  @override
  Widget build(BuildContext context) {
    final audio = ref.watch(audioSettingsProvider).value;
    final rules = ref.watch(downloadRulesProvider).value;
    final usage = ref.watch(storageUsageProvider).value;
    final plugins = ref.watch(installedPluginsProvider).value;
    final health = ref.watch(sourceHealthProvider).value;
    final sync = ref.watch(syncStatusProvider).value;
    final hidden = ref.watch(hiddenItemsProvider).value;

    final playback = audio == null
        ? 'Quality, volume, sleep fade'
        : 'Wi-Fi ${qualityName(audio.wifiQuality)} · Mobile ${qualityName(audio.mobileQuality)}';
    final downloads = rules == null
        ? 'Rules and storage'
        : '${rules.network == api.NetworkPolicy.wifiOnly ? 'Wi-Fi only' : 'Wi-Fi and mobile'} · smart ${rules.enabled ? 'on' : 'off'}${usage == null ? '' : ' · ${formatBytes(usage.manualBytes + usage.smartBytes)}'}';
    final yourData = '${syncPhaseText2(sync)}${hidden == null ? '' : ' · ${hidden.length} hidden'}';

    Widget sourcesLine() {
      if (plugins == null) return Text('Plugins and repos', style: SereneType.meta);
      final counts = healthCounts(plugins, health ?? const []);
      final parts = <(Color?, String)>[
        if (counts.$1 > 0) (SereneColors.ok, '${counts.$1} working'),
        if (counts.$2 > 0) (SereneColors.warn, '${counts.$2} slow'),
        if (counts.$3 > 0) (SereneColors.bad, '${counts.$3} down'),
        if (counts.$1 + counts.$2 + counts.$3 == 0) (SereneColors.warn, 'none installed'),
      ];
      return _StateLine(parts);
    }

    Widget dataLine() {
      final dot = switch (sync?.phase) {
        api.SyncPhase.upToDate || api.SyncPhase.syncing => SereneColors.ok,
        api.SyncPhase.error => SereneColors.bad,
        api.SyncPhase.offline || api.SyncPhase.signedOut || api.SyncPhase.notConfigured => SereneColors.warn,
        null => null,
      };
      return dot == null ? Text(yourData, style: SereneType.meta) : _StateLine([(dot, yourData)]);
    }

    final cats = <Widget>[
      if (_show('playback quality wifi mobile data saver normalise mono balance volume sleep fade gapless'))
        _Category(icon: SereneIcons.playOutline, title: 'Playback', subtitle: playback, onTap: () => _open(const PlaybackPage())),
      if (_show('downloads offline smart storage network charging folders local files'))
        _Category(icon: SereneIcons.download, title: 'Downloads', subtitle: downloads, onTap: () => _open(const DownloadsPage())),
      if (_show('music sources plugins repo health order provider metadata'))
        _Category(icon: SereneIcons.crosshair, title: 'Music sources', line: sourcesLine(), onTap: () => _open(const SourcesPage())),
      if (_show('your data sync restore backup private session passphrase hidden blocked account'))
        _Category(icon: SereneIcons.sync, title: 'Your data', line: dataLine(), onTap: () => _open(const YourDataPage())),
    ];

    // Settings video: the page slides in, the search arrives at 0.25 s from x +80,
    // the categories at 0.35 s from x +120, 60 ms apart.
    return SereneScaffold(
      tint: SereneColors.ground,
      body: Column(
        children: [
          SizedBox(height: dp(30)),
          PageHeader(title: 'Settings', onBack: () => Navigator.of(context).maybePop()),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(36), SereneSpace.gutter, dp(40)),
              children: [
                StaggerIn(
                  index: 0,
                  delay: const Duration(milliseconds: 250),
                  offset: const Offset(80, 0),
                  child: SizedBox(height: tapHeight(context, 110), child: SearchField(settings: true, controller: _search, hint: 'Search settings', onChanged: (v) => setState(() => _q = v.trim().toLowerCase()))),
                ),
                for (var i = 0; i < cats.length; i++) ...[
                  SizedBox(height: dp(22)),
                  StaggerIn(index: i, child: cats[i]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "● 3 working · ● 1 slow": a state line with coloured dots, in the meta style.
class _StateLine extends StatelessWidget {
  const _StateLine(this.parts);
  final List<(Color?, String)> parts;
  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(style: SereneType.meta, children: [
      for (var i = 0; i < parts.length; i++) ...[
        if (i > 0) const TextSpan(text: ' · '),
        if (parts[i].$1 != null) WidgetSpan(alignment: PlaceholderAlignment.middle, child: StatusDot(parts[i].$1!)),
        TextSpan(text: ' ${parts[i].$2}'),
      ],
    ]),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

String syncPhaseText2(api.SyncStatus? s) => switch (s?.phase) {
  null => 'Sync',
  api.SyncPhase.notConfigured => 'Sync not set up',
  api.SyncPhase.signedOut => 'Signed out',
  api.SyncPhase.syncing => 'Syncing',
  api.SyncPhase.upToDate => 'Live · synced now',
  api.SyncPhase.offline => 'Offline',
  api.SyncPhase.error => 'Sync problem',
};

/// (working, slow, down) over enabled installed plugins.
(int, int, int) healthCounts(List<api.InstalledPlugin> plugins, List<api.SourceHealth> health) {
  var ok = 0, slow = 0, down = 0;
  for (final p in plugins.where((p) => p.enabled && isSource(p))) {
    final h = health.where((h) => h.pluginId == p.id).firstOrNull;
    switch (h?.status) {
      case api.HealthStatus.slow:
        slow++;
      case api.HealthStatus.down:
        down++;
      default:
        ok++;
    }
  }
  return (ok, slow, down);
}

/// A category pill on Settings home (the design system's 150 px NavRow). Pressed, it dips to 97 %.
class _Category extends StatelessWidget {
  const _Category({required this.icon, required this.title, this.subtitle, this.line, required this.onTap});
  final SereneIconData icon;
  final String title;
  final String? subtitle;
  final Widget? line;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => PressDip(child: NavRow(icon: icon, title: title, subtitle: subtitle, subtitleWidget: line, onTap: onTap));
}

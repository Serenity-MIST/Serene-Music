import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../extras/import/import.dart';
import 'data_parts.dart';
import 'music_folders.dart';
import 'plugin_detail_page.dart';
import 'sources_data.dart';
import 'sources_list_page.dart';
import 'sources_parts.dart';
import 'sources_priority_sheet.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

SourceHealth healthOf(api.HealthStatus? s) => switch (s) {
  api.HealthStatus.slow => SourceHealth.slow,
  api.HealthStatus.down => SourceHealth.down,
  _ => SourceHealth.ok,
};

String healthWord(api.HealthStatus? s) => switch (s) {
  api.HealthStatus.working => 'Working',
  api.HealthStatus.slow => 'Slow',
  api.HealthStatus.down => 'Down',
  _ => 'Not checked yet',
};

String pluginLetter(String name) => name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();

/// Settings > Music sources: installed sources as letter circles, provider
/// priority, Better picks, Import playlists.
///
/// The Sources chat's first-run / source-setup piece goes where [_installed]
/// shows "No sources yet".
class SourcesPage extends ConsumerWidget {
  const SourcesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plugins = ref.watch(installedPluginsProvider);
    final health = ref.watch(sourceHealthProvider).value ?? const <api.SourceHealth>[];
    final prio = ref.watch(providerPriorityProvider).value;
    final picks = ref.watch(betterPicksProvider).value ?? const <BetterPick>[];
    final sources = (plugins.value ?? const <api.InstalledPlugin>[]).where(isSource).toList();

    return DataFrame(
      title: 'Music sources',
      subtitle: 'Every source is a plugin. Serene ships with none.',
      children: [
        DataLabel('Installed${plugins.value == null ? '' : ' · ${sources.length}'}', top: 30),
        asyncBody<List<api.InstalledPlugin>>(plugins, (_) => _installed(context, ref, sources, health), onRetry: () => refreshSources(ref)),
        SizedBox(height: dp(16)),
        const RepoUrlPill(),
        const AvailableGroup(),
        const DataLabel('Provider priority'),
        DataGroup(children: [_priority(context, prio)]),
        const DataLabel('Better picks'),
        DataGroup(children: [for (final p in picks) _pick(context, ref, p)]),
        SizedBox(height: dp(24)),
        DataGroup(children: [
          DataItem(
            leading: const DataIcon(SereneIcons.importTray),
            title: 'Import playlists',
            chevron: true,
            onTap: () => pushYou<void>(context, const ImportPlaylistPage()),
          ),
        ]),
        const MusicFoldersSection(),
      ],
    );
  }

  Widget _installed(BuildContext context, WidgetRef ref, List<api.InstalledPlugin> sources, List<api.SourceHealth> health) {
    if (sources.isEmpty) {
      return const DataGroup(children: [DataItem(title: 'No music source yet', subtitle: 'Paste a repo link to add one.')]);
    }
    final note = sourceNote(sources, health);
    return Container(
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: Column(children: [
        Padding(
          padding: EdgeInsets.fromLTRB(dp(34), dp(30), dp(34), dp(10)),
          child: LayoutBuilder(builder: (context, c) {
            // Five slots fit across exactly (the mockup's gap); fewer start at the left with that same gap; more wrap.
            final slot = dp(170);
            final gap = c.maxWidth.isFinite ? ((c.maxWidth - 5 * slot) / 4 - 0.01).clamp(0.0, double.infinity) : dp(40);
            return SizedBox(width: double.infinity, child: Wrap(
              alignment: WrapAlignment.start,
              spacing: gap,
              runSpacing: dp(24),
              children: [
                for (final p in sources)
                  PressDip(
                    key: ValueKey('source:${p.id}'),
                    onTap: () => pushYou<void>(context, const SourcesListPage()),
                    child: SizedBox(
                      width: slot,
                      child: Column(children: [
                        SourceBadge(letter: pluginLetter(p.name), health: sourceHealthOf(p, health.where((h) => h.pluginId == p.id).firstOrNull), size: 104, fontSize: 40),
                        SizedBox(height: dp(16)),
                        Text(p.name, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Inter', fontSize: dp(28), height: 1.3, color: SereneColors.ink2)),
                      ]),
                    ),
                  ),
              ],
            ));
          }),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(dp(44), dp(12), dp(44), dp(30)),
          child: AnimatedSwitcher(
            duration: SereneMotion.arriveShort,
            child: HealthText(note, key: ValueKey(note.map((e) => e.$1).join()), center: true),
          ),
        ),
      ]),
    );
  }

  Widget _priority(BuildContext context, api.ProviderPriority? p) {
    final (a, b) = p == null ? ('Provider priority', 'Loading') : prioritySummary(p);
    return DataItem(
      leading: const DataIcon(SereneIcons.layers),
      title: a,
      subtitle: b,
      oneLine: true,
      trailing: DataTag('Edit', onTap: () => showProviderPriority(context)),
      onTap: () => showProviderPriority(context),
    );
  }

  Widget _pick(BuildContext context, WidgetRef ref, BetterPick p) {
    if (p.unavailable) {
      // No plugin can exist for this one: shown dimmed, with no tag and nothing to tap.
      return Opacity(
        opacity: 0.5,
        child: DataItem(leading: DataIcon(p.icon), title: p.name, subtitle: p.subtitle, oneLine: true),
      );
    }
    return DataItem(
      leading: DataIcon(p.icon),
      title: p.name,
      subtitle: p.subtitle,
      oneLine: true,
      trailing: p.connected
          ? const DataTag('Connected', tone: DataTagTone.amber)
          : DataTag('Add key', key: ValueKey('addKey:${p.id}'), tone: DataTagTone.ghost, icon: SereneIcons.plus, onTap: () => _addKey(context, ref, p)),
      onTap: p.pluginId == null ? null : () => pushYou<void>(context, PluginDetailPage(pluginId: p.pluginId!)),
    );
  }

  /// Opens the plugin's page, where its keys go. Installs it from an added repo first when it is not installed yet.
  Future<void> _addKey(BuildContext context, WidgetRef ref, BetterPick p) async {
    var id = p.pluginId;
    if (id == null) {
      final from = p.repoPlugin;
      if (from == null) {
        toast(context, 'Add a repo with the ${p.name} plugin first.');
        return;
      }
      final b = ref.read(youBackendProvider);
      String? installed;
      final ok = await guarded(context, () async {
        installed = (await b.installPlugin(from.repoUrl, from.id)).id;
        refreshSources(ref);
      }, done: '${p.name} installed');
      if (!ok || installed == null || !context.mounted) return;
      id = installed;
    }
    await pushYou<void>(context, PluginDetailPage(pluginId: id!));
  }
}

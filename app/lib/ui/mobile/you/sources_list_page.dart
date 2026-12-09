import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'play_order.dart';
import 'plugin_detail_page.dart';
import 'sources_data.dart';
import 'sources_page.dart' show pluginLetter;
import 'sources_parts.dart';
import 'sources_priority_sheet.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Sources and plugins: the detailed list, opened from a source circle on Music
/// sources. Hold a row and drag to change which source is tried first.
class SourcesListPage extends ConsumerStatefulWidget {
  const SourcesListPage({super.key});
  @override
  ConsumerState<SourcesListPage> createState() => _SourcesListPageState();
}

class _SourcesListPageState extends ConsumerState<SourcesListPage> {
  List<String>? _order;

  YouBackend get _b => ref.read(youBackendProvider);

  @override
  Widget build(BuildContext context) {
    final plugins = ref.watch(installedPluginsProvider);
    final health = ref.watch(sourceHealthProvider).value ?? const <api.SourceHealth>[];
    final available = ref.watch(availablePluginsProvider).value ?? const <api.AvailablePlugin>[];
    final repos = ref.watch(reposProvider).value ?? const <api.RepoInfo>[];
    final pending = ref.watch(pendingSourcesProvider).value ?? const <String>[];
    var sources = (plugins.value ?? const <api.InstalledPlugin>[]).where((p) => isSource(p) && !pending.contains(p.id)).toList();
    if (_order != null) {
      int rank(api.InstalledPlugin p) {
        final i = _order!.indexOf(p.id);
        return i < 0 ? 1 << 20 : i;
      }

      sources = [...sources]..sort((a, b) => rank(a).compareTo(rank(b)));
    }

    final builtIns = builtInPlugins(plugins.value ?? const <api.InstalledPlugin>[]);
    return DataFrame(
      title: 'Sources',
      subtitle: 'Every source is a plugin. Serene ships with none.',
      children: [
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        PendingSourcesGroup(plugins: plugins.value ?? const <api.InstalledPlugin>[]),
        const RepoUrlPill(),
        if (!(sources.isEmpty && pending.isNotEmpty)) DataLabel('Installed${plugins.value == null ? '' : ' · ${sources.length}'}'),
        if (!(sources.isEmpty && pending.isNotEmpty)) asyncBody<List<api.InstalledPlugin>>(plugins, (_) => _installed(sources, health, available), onRetry: () => refreshSources(ref)),
        if (!(sources.isEmpty && pending.isNotEmpty)) ...[
          const DataLabel('Playing'),
          const DataGroup(children: [PlayOrderRow()]),
        ],
        if (builtIns.isNotEmpty) ...[
          const DataLabel('Built in'),
          DataGroup(children: [
            for (final p in builtIns)
              DataItem(
                key: ValueKey('builtin:${p.id}'),
                leading: SourceBadge(letter: pluginLetter(p.name)),
                title: p.name,
                subtitle: p.enabled ? builtInLine(p) : 'Off · ${builtInLine(p)}',
                oneLine: true,
                chevron: true,
                onTap: () => pushYou<void>(context, PluginDetailPage(pluginId: p.id)),
              ),
          ]),
        ],
        const DataLabel('Catalog'),
        DataGroup(children: [
          DataItem(
            leading: const DataIcon(SereneIcons.layers),
            title: 'Metadata sources',
            subtitle: 'Where covers, names and lyrics come from',
            chevron: true,
            onTap: () => showProviderPriority(context),
          ),
        ]),
        const DataNote(icon: SereneIcons.sync, text: 'When a source is down, songs play from the next working one by themselves.'),
        const AvailableGroup(label: 'Available', updates: false),
        if (repos.isNotEmpty) ...[
          const DataLabel('Repos'),
          DataGroup(children: [
            for (final r in repos)
              DataItem(
                leading: const DataIcon(SereneIcons.link),
                title: r.name ?? r.url,
                subtitle: '${r.url}${r.lastFetchedAt == null ? '' : ' · ${timeAgo(r.lastFetchedAt!.toInt())}'}',
                oneLine: true,
                trailing: DataTag('Remove', tone: DataTagTone.ghost, onTap: () => guarded(context, () async {
                  await _b.removeRepo(r.url);
                  refreshSources(ref);
                })),
              ),
            DataItem(
              leading: const DataIcon(SereneIcons.refresh),
              title: 'Refresh repos',
              onTap: () => guarded(context, () async {
                await _b.refreshRepos();
                refreshSources(ref);
              }, done: 'Repos refreshed'),
            ),
          ]),
        ],
      ],
    );
  }

  Widget _installed(List<api.InstalledPlugin> sources, List<api.SourceHealth> health, List<api.AvailablePlugin> available) {
    if (sources.isEmpty) {
      return const DataGroup(children: [DataItem(title: 'No sources yet', subtitle: 'Add a repo above, then install a plugin from it.')]);
    }
    api.SourceHealth? of(String id) => health.where((h) => h.pluginId == id).firstOrNull;
    final fallback = sources.where((p) => p.enabled && of(p.id)?.status == api.HealthStatus.working).firstOrNull?.name;

    Widget row(int i) {
      final p = sources[i];
      final h = of(p.id);
      final upd = available.where((a) => a.id == p.id && a.updateAvailable).firstOrNull;
      final (word, tone, rest) = sourceStateLine(p, h, updateReady: upd != null, fallbackTo: fallback);
      return DataDivided(
        first: i == 0,
        child: DataItem(
          leading: SourceBadge(letter: pluginLetter(p.name), health: sourceHealthOf(p, h)),
          title: p.name,
          subtitleWidget: HealthText([(word, tone), (rest, null)], oneLine: true),
          trailing: upd == null
              ? null
              : DataTag('Update', tone: DataTagTone.ink, onTap: () => guarded(context, () async {
                  await _b.updatePlugin(p.id);
                  refreshSources(ref);
                }, done: '${p.name} updated')),
          chevron: upd == null,
          onTap: () => pushYou<void>(context, PluginDetailPage(pluginId: p.id)),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 6)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: ReorderableListView(
        key: const Key('sourceOrderList'),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        padding: EdgeInsets.zero,
        proxyDecorator: (child, i, _) => Material(color: SereneColors.surface2, borderRadius: SereneRadii.pill, child: child),
        onReorderItem: (from, to) async {
          final ids = [for (final p in sources) p.id];
          ids.insert(to, ids.removeAt(from));
          setState(() => _order = ids);
          await guarded(context, () => _b.setSourceOrder(ids));
        },
        children: [
          for (var i = 0; i < sources.length; i++)
            ReorderableDelayedDragStartListener(key: ValueKey(sources[i].id), index: i, child: row(i)),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../extras/import/import.dart';
import 'data_parts.dart';
import 'play_order.dart';
import 'plugin_detail_page.dart';
import 'source_updates.dart';
import 'sources_data.dart';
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

/// Settings > Music sources: the one page for sources and plugins. Installed
/// sources (hold a row and drag to change which is tried first), Play order,
/// built-in plugins, metadata sources, Better picks, Import playlists, the
/// repos and what is available to install.
///
/// Music folders live in Library and files, not here.
class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});
  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  List<String>? _order;

  YouBackend get _b => ref.read(youBackendProvider);

  @override
  Widget build(BuildContext context) {
    final plugins = ref.watch(installedPluginsProvider);
    final health = ref.watch(sourceHealthProvider).value ?? const <api.SourceHealth>[];
    final available = ref.watch(availablePluginsProvider).value ?? const <api.AvailablePlugin>[];
    final repos = ref.watch(reposProvider).value ?? const <api.RepoInfo>[];
    final pending = ref.watch(pendingSourcesProvider).value ?? const <String>[];
    final prio = ref.watch(providerPriorityProvider).value;
    final picks = ref.watch(betterPicksProvider).value ?? const <BetterPick>[];
    final needsKey = ref.watch(needsKeyProvider).value ?? const <String>{};
    final auto = ref.watch(sourceAutoUpdateProvider).value ?? true;
    var sources = (plugins.value ?? const <api.InstalledPlugin>[]).where((p) => isSource(p) && !pending.contains(p.id)).toList();
    if (_order != null) {
      int rank(api.InstalledPlugin p) {
        final i = _order!.indexOf(p.id);
        return i < 0 ? 1 << 20 : i;
      }

      sources = [...sources]..sort((a, b) => rank(a).compareTo(rank(b)));
    }
    final onlyPending = sources.isEmpty && pending.isNotEmpty;
    final builtIns = builtInPlugins(plugins.value ?? const <api.InstalledPlugin>[]);
    double r(double v) => SereneFit.realDp(context, v);

    return DataFrame(
      title: 'Music sources',
      subtitle: 'Every source is a plugin. Serene ships with none.',
      children: [
        SizedBox(height: r(SereneSizes.gapGroup)),
        PendingSourcesGroup(plugins: plugins.value ?? const <api.InstalledPlugin>[]),
        const RepoUrlPill(),
        if (!onlyPending) DataLabel('Installed${plugins.value == null ? '' : ' · ${sources.length}'}'),
        if (!onlyPending) asyncBody<List<api.InstalledPlugin>>(plugins, (_) => _installed(sources, health, available, needsKey), onRetry: () => refreshSources(providersOf(context))),
        if (!onlyPending) ...[
          if (sources.any((p) => p.enabled && !needsKey.contains(p.id)))
            Padding(
              padding: EdgeInsets.fromLTRB(r(4), r(SereneSizes.gapInside), r(4), 0),
              child: HealthText(sourceNote(sources, health, needsKey: needsKey), key: const Key('sourceNote')),
            ),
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
                subtitleWidget: wrapSub(p.enabled ? builtInLine(p) : 'Off · ${builtInLine(p)}'),
                chevron: true,
                onTap: () => pushYou<void>(context, PluginDetailPage(pluginId: p.id)),
              ),
          ]),
        ],
        const DataNote(icon: SereneIcons.sync, text: 'When a source is down, songs play from the next working one by themselves.'),
        const AvailableGroup(label: 'Available'),
        const DataLabel('Updates'),
        DataGroup(children: [
          DataItem(
            leading: const DataIcon(SereneIcons.refresh),
            title: 'Update sources automatically',
            subtitleWidget: wrapSub('New versions install when you open Serene. Each source\'s page says what changed.'),
            trailing: SereneSwitch(key: const Key('sourceAutoUpdate'), value: auto, onChanged: _setAuto),
            onTap: () => _setAuto(!auto),
          ),
        ]),
        const DataLabel('Metadata sources'),
        DataGroup(children: [_priority(context, prio)]),
        const DataLabel('Better picks'),
        DataGroup(children: [for (final p in picks) _pick(context, p)]),
        SizedBox(height: r(SereneSizes.gapSectionTop)),
        DataGroup(children: [
          DataItem(
            leading: const DataIcon(SereneIcons.importTray),
            title: 'Import playlists',
            chevron: true,
            onTap: () => pushYou<void>(context, const ImportPlaylistPage()),
          ),
        ]),
        if (repos.isNotEmpty) ...[
          const DataLabel('Repos'),
          DataGroup(children: [
            for (final rp in repos)
              DataItem(
                leading: const DataIcon(SereneIcons.link),
                title: rp.name ?? rp.url,
                subtitleWidget: wrapSub('${rp.url}${rp.lastFetchedAt == null ? '' : ' · ${timeAgo(rp.lastFetchedAt!.toInt())}'}'),
                trailing: DataTag('Remove', tone: DataTagTone.ghost, onTap: () => _removeRepo(rp)),
              ),
            DataItem(
              leading: const DataIcon(SereneIcons.refresh),
              title: 'Refresh repos',
              onTap: () async {
                final all = providersOf(context);
                await guarded(context, _b.refreshRepos, done: 'Repos refreshed');
                refreshSources(all);
              },
            ),
          ]),
        ],
      ],
    );
  }

  /// Turned on: what is waiting is installed at once.
  Future<void> _setAuto(bool on) async {
    final all = providersOf(context);
    final ok = await guarded(context, () => ref.read(sourceAutoUpdateProvider.notifier).set(on));
    if (ok && on) await updateSourcesNow(all);
  }

  Future<void> _removeRepo(api.RepoInfo rp) async {
    if (!await confirmSheet(context, 'Remove this repo?', 'Plugins from it stay, but get no more updates.', 'Remove')) return;
    if (!mounted) return;
    final all = providersOf(context);
    await guarded(context, () => _b.removeRepo(rp.url));
    refreshSources(all);
  }

  Widget _installed(List<api.InstalledPlugin> sources, List<api.SourceHealth> health, List<api.AvailablePlugin> available, Set<String> needsKey) {
    if (sources.isEmpty) {
      return const DataGroup(children: [DataItem(title: 'No music source yet', subtitle: 'Add a repo above, then install a plugin from it.')]);
    }
    api.SourceHealth? of(String id) => health.where((h) => h.pluginId == id).firstOrNull;
    final fallback = sources.where((p) => p.enabled && !needsKey.contains(p.id) && of(p.id)?.status == api.HealthStatus.working).firstOrNull?.name;

    Widget row(int i) {
      final p = sources[i];
      final h = of(p.id);
      final keyless = needsKey.contains(p.id);
      final upd = available.where((a) => a.id == p.id && a.updateAvailable).firstOrNull;
      final (word, tone, rest) = sourceStateLine(p, h, updateReady: upd != null, fallbackTo: fallback, needsKey: keyless);
      return DataDivided(
        first: i == 0,
        child: DataItem(
          leading: SourceBadge(key: ValueKey('source:${p.id}'), letter: pluginLetter(p.name), health: sourceHealthOf(p, h, needsKey: keyless)),
          title: p.name,
          subtitleWidget: HealthText([(word, tone), (rest, null)]),
          // The Update button lives in the Available list below ("update ready" shows here).
          chevron: true,
          onTap: () => pushYou<void>(context, PluginDetailPage(pluginId: p.id)),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 6)),
      decoration: isDesktop ? BoxDecoration(color: PcColors.panel, borderRadius: PcRadius.group) : const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: ReorderableListView(
        key: const Key('sourceOrderList'),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        padding: EdgeInsets.zero,
        proxyDecorator: (child, i, _) => Material(color: isDesktop ? PcColors.flyout : SereneColors.surface2, borderRadius: isDesktop ? PcRadius.group : SereneRadii.pill, child: child),
        onReorderItem: (from, to) async {
          final ids = [for (final p in sources) p.id];
          ids.insert(to, ids.removeAt(from));
          setState(() => _order = ids);
          final ok = await guarded(context, () => _b.setSourceOrder(ids));
          // Not saved: show the order that still counts.
          if (!ok && mounted) setState(() => _order = null);
        },
        children: [
          for (var i = 0; i < sources.length; i++)
            ReorderableDelayedDragStartListener(key: ValueKey(sources[i].id), index: i, child: row(i)),
        ],
      ),
    );
  }

  Widget _priority(BuildContext context, api.ProviderPriority? p) {
    final (a, b) = p == null ? ('Metadata sources', 'Loading') : prioritySummary(p);
    return DataItem(
      leading: const DataIcon(SereneIcons.layers),
      title: a,
      subtitleWidget: wrapSub(b),
      trailing: DataTag('Edit', onTap: () => showProviderPriority(context)),
      onTap: () => showProviderPriority(context),
    );
  }

  Widget _pick(BuildContext context, BetterPick p) {
    if (p.unavailable) {
      // No plugin can exist for this one: shown dimmed, with no tag and nothing to tap.
      return Opacity(
        opacity: 0.5,
        child: DataItem(leading: DataIcon(p.icon), title: p.name, subtitleWidget: wrapSub(p.subtitle)),
      );
    }
    return DataItem(
      leading: DataIcon(p.icon),
      title: p.name,
      subtitleWidget: wrapSub(p.subtitle),
      trailing: p.connected
          ? const DataTag('Connected', tone: DataTagTone.amber)
          : DataTag('Add key', key: ValueKey('addKey:${p.id}'), tone: DataTagTone.ghost, icon: SereneIcons.plus, onTap: () => _addKey(context, p)),
      onTap: p.pluginId == null ? null : () => pushYou<void>(context, PluginDetailPage(pluginId: p.pluginId!)),
    );
  }

  /// Opens the plugin's page, where its keys go. Installs it from an added repo first when it is not installed yet.
  Future<void> _addKey(BuildContext context, BetterPick p) async {
    var id = p.pluginId;
    if (id == null) {
      final from = p.repoPlugin;
      if (from == null) {
        showSereneMessage(context, 'Add a repo with the ${p.name} plugin first.');
        return;
      }
      String? installed;
      final all = providersOf(context);
      final ok = await guarded(context, () async {
        installed = (await _b.installPlugin(from.repoUrl, from.id)).id;
        refreshSources(all);
      }, done: '${p.name} installed');
      if (!ok || installed == null || !context.mounted) return;
      id = installed;
    }
    await pushYou<void>(context, PluginDetailPage(pluginId: id!));
  }
}

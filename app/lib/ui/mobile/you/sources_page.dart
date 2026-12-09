import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../extras/import/import.dart';
import 'data_parts.dart';
import 'music_folders.dart';
import 'play_order.dart';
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
    final pending = ref.watch(pendingSourcesProvider).value ?? const <String>[];
    final sources = (plugins.value ?? const <api.InstalledPlugin>[]).where((p) => isSource(p) && !pending.contains(p.id)).toList();

    return DataFrame(
      title: 'Music sources',
      subtitle: 'Every source is a plugin. Serene ships with none.',
      children: [
        PendingSourcesGroup(plugins: plugins.value ?? const <api.InstalledPlugin>[]),
        if (!(sources.isEmpty && pending.isNotEmpty)) DataLabel('Installed${plugins.value == null ? '' : ' · ${sources.length}'}'),
        if (!(sources.isEmpty && pending.isNotEmpty)) asyncBody<List<api.InstalledPlugin>>(plugins, (_) => _installed(context, ref, sources, health), onRetry: () => refreshSources(ref)),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        if (!(sources.isEmpty && pending.isNotEmpty)) const DataLabel('Playing'),
        if (!(sources.isEmpty && pending.isNotEmpty)) const DataGroup(children: [PlayOrderRow()]),
        if (!(sources.isEmpty && pending.isNotEmpty)) SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        const RepoUrlPill(),
        const AvailableGroup(),
        const DataLabel('Metadata sources'),
        DataGroup(children: [_priority(context, prio)]),
        const DataLabel('Better picks'),
        DataGroup(children: [for (final p in picks) _pick(context, ref, p)]),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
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
          padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 20), SereneFit.realDp(context, 16), SereneFit.realDp(context, 20), SereneFit.realDp(context, 4)),
          child: SizedBox(
            width: double.infinity,
            // Big, tappable tiles: a 64 dp badge with the name under it, three to a row at 360 dp.
            child: Wrap(
              spacing: SereneFit.realDp(context, SereneSizes.gapGroup),
              runSpacing: SereneFit.realDp(context, SereneSizes.gapInside),
              children: [
                for (final p in sources)
                  PressDip(
                    key: ValueKey('source:${p.id}'),
                    onTap: () => pushYou<void>(context, const SourcesListPage()),
                    child: Container(
                      width: SereneFit.realDp(context, 80),
                      padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, SereneSizes.gapInside)),
                      child: Column(children: [
                        SourceBadge(letter: pluginLetter(p.name), health: sourceHealthOf(p, health.where((h) => h.pluginId == p.id).firstOrNull), size: 64),
                        SizedBox(height: SereneFit.realDp(context, 6)),
                        Text(p.name, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: SereneType.caption.copyWith(color: SereneColors.ink2)),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 16), SereneFit.realDp(context, 4), SereneFit.realDp(context, 16), SereneFit.realDp(context, 14)),
          child: AnimatedSwitcher(
            duration: SereneMotion.arriveShort,
            child: HealthText(note, key: ValueKey(note.map((e) => e.$1).join()), center: true),
          ),
        ),
      ]),
    );
  }

  Widget _priority(BuildContext context, api.ProviderPriority? p) {
    final (a, b) = p == null ? ('Metadata sources', 'Loading') : prioritySummary(p);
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
        showSereneMessage(context, 'Add a repo with the ${p.name} plugin first.');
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

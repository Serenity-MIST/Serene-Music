/// Pieces shared by Music sources and Sources and plugins.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/bundled_plugins.dart' show compareVersions;
import '../../../core/state/library_changes_provider.dart';
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'data_parts.dart';
import 'sources_data.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

void refreshSources(ProviderContainer all) {
  all.invalidate(installedPluginsProvider);
  all.invalidate(reposProvider);
  all.invalidate(availablePluginsProvider);
  all.invalidate(sourceHealthProvider);
  all.invalidate(betterPicksProvider);
  all.invalidate(needsKeyInfoProvider);
}

/// A row subtitle that wraps to two lines before it is cut.
Widget wrapSub(String text) => Text(text, style: SereneType.meta, maxLines: 2, overflow: TextOverflow.ellipsis);

/// What changed after version [have], newest first, one line each.
List<String> changesSince(List<api.PluginChange> changes, String have) => [
  for (final c in changes)
    if (compareVersions(c.version, have) > 0) ...c.text.split('\n'),
];

/// How often pending sources are looked at again while some are still coming.
const pendingPoll = Duration(milliseconds: 2500);
final _wasPendingProvider = Provider.autoDispose<List<bool>>((ref) => [false]);

/// Ids of enabled sources that came in by sync and are still being downloaded.
/// Re-reads on every sync change and, only while the list is not empty, every
/// [pendingPoll]. When it empties the real sources list is refreshed.
final pendingSourcesProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  ref.watch(libraryChangedProvider);
  final was = ref.read(_wasPendingProvider);
  List<String> ids;
  try {
    ids = await ref.watch(youBackendProvider).pendingSources();
  } catch (_) {
    ids = const [];
  }
  if (ids.isNotEmpty) {
    was[0] = true;
    final t = Timer(pendingPoll, ref.invalidateSelf);
    ref.onDispose(t.cancel);
  } else if (was[0]) {
    was[0] = false;
    Future.microtask(() {
      ref.invalidate(installedPluginsProvider);
      ref.invalidate(sourceHealthProvider);
      ref.invalidate(availablePluginsProvider);
    });
  }
  return ids;
});

/// The sources still being installed after sign-in, calm and without actions:
/// a soft badge, the name and a small quiet spinner. Nothing when none are pending.
class PendingSourcesGroup extends ConsumerWidget {
  const PendingSourcesGroup({super.key, required this.plugins});
  final List<api.InstalledPlugin> plugins;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = ref.watch(pendingSourcesProvider).value ?? const <String>[];
    if (ids.isEmpty) return const SizedBox.shrink();
    String nameOf(String id) => plugins.where((p) => p.id == id).firstOrNull?.name ?? id;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const DataLabel('Getting your sources…'),
      DataGroup(children: [
        for (final id in ids)
          _PendingRow(key: ValueKey('pending:$id'), name: nameOf(id)),
      ]),
      SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
    ]);
  }
}

/// "Add from repo URL": a pill with a link icon, a field and a round + button.
class RepoUrlPill extends ConsumerStatefulWidget {
  const RepoUrlPill({super.key});
  @override
  ConsumerState<RepoUrlPill> createState() => _RepoUrlPillState();
}

class _RepoUrlPillState extends ConsumerState<RepoUrlPill> {
  final _url = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final url = _url.text.trim();
    if (url.isEmpty || _busy) return;
    final b = ref.read(youBackendProvider);
    setState(() => _busy = true);
    final all = providersOf(context);
    final ok = await guarded(context, () async {
      await b.addRepo(url);
      await b.refreshRepos();
    }, done: 'Repo added');
    refreshSources(all);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _url.clear();
  }

  @override
  Widget build(BuildContext context) => isDesktop ? Row(children: [
    Expanded(child: PcField(controller: _url, hint: 'Address of a repo', icon: SereneIcons.link, keyboardType: TextInputType.url, onSubmitted: (_) => _add())),
    SizedBox(width: px(8)),
    PcButton('Add repo', key: const Key('addRepo'), onTap: _busy ? null : _add),
  ]) : Container(
    constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.searchField)),
    padding: EdgeInsets.only(left: SereneFit.realDp(context, 16), right: SereneFit.realDp(context, 4)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
    child: Row(children: [
      SereneIcon(SereneIcons.link, size: dp(44), color: SereneColors.ink2),
      SizedBox(width: dp(22)),
      Expanded(
        child: TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _add(),
          cursorColor: SereneColors.amber,
          style: SereneType.field.copyWith(fontSize: dp(34)),
          decoration: InputDecoration(
            border: InputBorder.none,
            isCollapsed: true,
            hintText: 'Add from repo URL',
            hintStyle: SereneType.field.copyWith(fontSize: dp(34), color: SereneColors.ink3),
          ),
        ),
      ),
      IconCircleButton(
        key: const Key('addRepo'),
        icon: SereneIcons.plus,
        filled: true,
        semanticLabel: 'Add repo',
        onPressed: _busy ? null : _add,
      ),
    ]),
  );
}

/// A line of text made of coloured pieces (health words in yellow or red).
class HealthText extends StatelessWidget {
  const HealthText(this.parts, {super.key, this.center = false, this.oneLine = false, this.style});
  final List<(String, SourceHealth?)> parts;
  final bool center;
  final bool oneLine;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final base = style ?? SereneType.meta;
    return Text.rich(
      TextSpan(children: [
        for (final (t, h) in parts) TextSpan(text: t, style: h == null ? null : TextStyle(color: HealthDot.colorOf(h))),
      ]),
      style: base,
      textAlign: center ? TextAlign.center : TextAlign.start,
      maxLines: oneLine ? 1 : null,
      overflow: oneLine ? TextOverflow.ellipsis : TextOverflow.clip,
    );
  }
}

/// Plugins in the added repos: not installed yet (Install) or with a newer
/// version (Update). Empty when there is nothing to do. This is the only way to
/// get an audio source, since none ships with the app.
class AvailableGroup extends ConsumerWidget {
  const AvailableGroup({super.key, this.label = 'From your repos', this.updates = true});
  final String label;

  /// Also list plugins with a newer version (off where the installed rows already carry an Update pill).
  final bool updates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available = ref.watch(availablePluginsProvider).value ?? const <api.AvailablePlugin>[];
    final rows = available.where((a) => !isDemoPlugin(id: a.id, name: a.name, description: a.description) && (a.installedVersion == null || (updates && a.updateAvailable))).toList()
      ..sort((a, b) {
        // Sources first: they are what a fresh install is missing.
        int k(api.AvailablePlugin p) => p.kinds.contains(api.PluginKind.source) ? 0 : 1;
        return k(a).compareTo(k(b));
      });
    if (rows.isEmpty) return const SizedBox.shrink();
    final newer = rows.where((a) => a.installedVersion != null).length;
    final b = ref.read(youBackendProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DataLabel(label),
      DataGroup(children: [
        for (final a in rows)
          DataItem(
            key: ValueKey('available:${a.id}'),
            leading: SourceBadge(letter: a.name.isEmpty ? '?' : a.name.substring(0, 1).toUpperCase()),
            title: a.name,
            subtitleWidget: a.updateAvailable && a.installedVersion != null
                ? Text(['v${a.installedVersion} to v${a.version}', ...changesSince(a.changes, a.installedVersion!)].join('\n'), style: SereneType.meta)
                : wrapSub(a.description ?? 'v${a.version}'),
            trailing: a.installedVersion == null
                ? DataTag('Install', key: ValueKey('install:${a.id}'), tone: DataTagTone.ink, onTap: () => _change(context, () => b.installPlugin(a.repoUrl, a.id), '${a.name} installed'))
                : DataTag('Update', key: ValueKey('update:${a.id}'), tone: DataTagTone.ink, onTap: () => _change(context, () => b.updatePlugin(a.id), '${a.name} updated')),
          ),
      ]),
      if (newer > 1)
        Padding(
          padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapInside)),
          child: _UpdateAll(count: newer),
        ),
    ]);
  }
}

/// One pending source: soft badge, the name (scrolls when long), a short quiet line and a small spinner.
class _PendingRow extends StatelessWidget {
  const _PendingRow({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    return Container(
      constraints: BoxConstraints(minHeight: r(SereneSizes.settingsRowH)),
      padding: EdgeInsets.symmetric(horizontal: r(20), vertical: r(8)),
      alignment: Alignment.centerLeft,
      child: Row(children: [
        Opacity(opacity: 0.55, child: SourceBadge(letter: name.isEmpty ? '?' : name.substring(0, 1).toUpperCase())),
        SizedBox(width: r(14)),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SereneMarquee(name, style: SereneType.row),
            Padding(
              padding: EdgeInsets.only(top: r(2)),
              child: SizedBox(width: double.infinity, child: SereneFitLabel('Getting it…', style: SereneType.meta, textAlign: TextAlign.left)),
            ),
          ]),
        ),
        SizedBox(width: r(14)),
        SizedBox(
          width: r(22),
          height: r(22),
          child: const CircularProgressIndicator(strokeWidth: 2.5, color: SereneColors.ink2),
        ),
      ]),
    );
  }
}

Future<void> _change(BuildContext context, Future<void> Function() run, String done) async {
  final all = providersOf(context);
  await guarded(context, run, done: done);
  refreshSources(all);
}

/// Updates every plugin with a newer version in one go.
class _UpdateAll extends ConsumerStatefulWidget {
  const _UpdateAll({required this.count});
  final int count;
  @override
  ConsumerState<_UpdateAll> createState() => _UpdateAllState();
}

class _UpdateAllState extends ConsumerState<_UpdateAll> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    final all = providersOf(context);
    final b = ref.read(youBackendProvider);
    final asked = widget.count;
    await guarded(context, () async {
      final done = (await b.updateAllPlugins()).length;
      if (!mounted) return;
      // The ones that failed stay listed with their own Update button.
      showSereneMessage(context, done < asked ? 'Updated $done of $asked. Try the rest again.' : 'Updated $done plugins');
    });
    if (mounted) setState(() => _busy = false);
    refreshSources(all);
  }

  @override
  Widget build(BuildContext context) => SecondaryButton(
    key: const Key('updateAllPlugins'),
    label: _busy ? 'Updating...' : 'Update all',
    icon: SereneIcons.refresh,
    outlined: true,
    expand: true,
    onPressed: _busy ? null : _run,
  );
}

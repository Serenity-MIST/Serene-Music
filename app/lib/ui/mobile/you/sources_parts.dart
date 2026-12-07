/// Pieces shared by Music sources and Sources and plugins.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'sources_data.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

void refreshSources(WidgetRef ref) {
  ref.invalidate(installedPluginsProvider);
  ref.invalidate(reposProvider);
  ref.invalidate(availablePluginsProvider);
  ref.invalidate(sourceHealthProvider);
  ref.invalidate(betterPicksProvider);
}

/// "Add from repo URL": a pill with a link icon, a field and a round + button.
class RepoUrlPill extends ConsumerStatefulWidget {
  const RepoUrlPill({super.key, this.height = 110, this.rightPad = 12, this.circle = 86});
  final double height;
  final double rightPad;
  final double circle;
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
    final ok = await guarded(context, () async {
      await b.addRepo(url);
      await b.refreshRepos();
    }, done: 'Repo added');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _url.clear();
    refreshSources(ref);
  }

  @override
  Widget build(BuildContext context) => Container(
    height: dp(widget.height),
    padding: EdgeInsets.only(left: dp(40), right: dp(widget.rightPad)),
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
      PressDip(
        onTap: _busy ? null : _add,
        child: Container(
          key: const Key('addRepo'),
          width: dp(widget.circle),
          height: dp(widget.circle),
          decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.ink),
          alignment: Alignment.center,
          child: SereneIcon(SereneIcons.plus, size: dp(40), color: SereneColors.ground),
        ),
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
    final rows = available.where((a) => a.installedVersion == null || (updates && a.updateAvailable)).toList()
      ..sort((a, b) {
        // Sources first: they are what a fresh install is missing.
        int k(api.AvailablePlugin p) => p.kinds.contains(api.PluginKind.source) ? 0 : 1;
        return k(a).compareTo(k(b));
      });
    if (rows.isEmpty) return const SizedBox.shrink();
    final b = ref.read(youBackendProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DataLabel(label),
      DataGroup(children: [
        for (final a in rows)
          DataItem(
            key: ValueKey('available:${a.id}'),
            leading: SourceBadge(letter: a.name.isEmpty ? '?' : a.name.substring(0, 1).toUpperCase()),
            title: a.name,
            subtitle: a.updateAvailable && a.installedVersion != null
                ? 'v${a.installedVersion} to v${a.version}'
                : (a.description ?? 'v${a.version}'),
            oneLine: true,
            trailing: a.installedVersion == null
                ? DataTag('Install', key: ValueKey('install:${a.id}'), tone: DataTagTone.ink, onTap: () => guarded(context, () async {
                    await b.installPlugin(a.repoUrl, a.id);
                    refreshSources(ref);
                  }, done: '${a.name} installed'))
                : DataTag('Update', key: ValueKey('update:${a.id}'), tone: DataTagTone.ink, onTap: () => guarded(context, () async {
                    await b.updatePlugin(a.id);
                    refreshSources(ref);
                  }, done: '${a.name} updated')),
          ),
      ]),
    ]);
  }
}

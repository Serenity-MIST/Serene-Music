import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/bundled_plugins.dart' show compareVersions;
import '../../../design/design.dart';
import 'sources_page.dart' show healthOf, healthWord, pluginLetter;
import 'data_parts.dart';
import 'passphrase_page.dart';
import 'setting_anchor.dart';
import 'sources_data.dart';
import 'you_backend.dart';
import 'sources_parts.dart' show refreshSources;
import 'you_common.dart';
import 'you_providers.dart';

final _pluginSettingsProvider = FutureProvider.autoDispose.family<List<api.PluginSettingValue>, String>(
  (ref, id) => ref.watch(youBackendProvider).pluginSettings(id),
);
final _pluginLogsProvider = FutureProvider.autoDispose.family<List<api.PluginLogLine>, String>(
  (ref, id) {
    readAgain(ref);
    return ref.watch(youBackendProvider).pluginLogs(id);
  },
);

/// One plugin: on/off, its own settings, recent log lines, remove.
class PluginDetailPage extends ConsumerWidget {
  const PluginDetailPage({super.key, required this.pluginId});
  final String pluginId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plugin = ref.watch(installedPluginsProvider).value?.where((p) => p.id == pluginId).firstOrNull;
    final health = ref.watch(sourceHealthProvider).value?.where((h) => h.pluginId == pluginId).firstOrNull;
    final b = ref.read(youBackendProvider);
    if (plugin == null) {
      return const DataFrame(title: 'Plugin', children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]);
    }
    final values = ref.watch(_pluginSettingsProvider(pluginId)).value ?? const <api.PluginSettingValue>[];
    // What this version and the ones before it changed (a newer one waits in the list of updates).
    final listed = ref.watch(availablePluginsProvider).value?.where((a) => a.id == pluginId).firstOrNull?.changes ?? const <api.PluginChange>[];
    final changes = [for (final c in listed) if (compareVersions(c.version, plugin.version) <= 0) c];
    final needsKeys = ref.watch(needsKeyInfoProvider).value?[plugin.id];
    final version = 'v${plugin.version}${plugin.author == null ? '' : ' · ${plugin.author}'}${plugin.repoUrl == null ? ' · Built in' : ''}';
    return DataFrame(
      title: 'Plugin',
      children: [
        // Avatar and name on one row (the name may wrap to two lines, never cut), the description full width below.
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          SourceBadge(letter: pluginLetter(plugin.name), health: healthOf(health?.status), size: 56, ringColor: SereneColors.ground),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(plugin.name, key: const Key('pluginTitle'), style: SereneType.row, maxLines: 2, overflow: TextOverflow.fade),
              Text(version, style: SereneType.meta, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
        SizedBox(width: double.infinity, child: Text(plugin.description ?? healthWord(health?.status), key: const Key('pluginDescription'), style: SereneType.meta)),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        SettingsGroup(children: [
          ToggleRow(
            title: 'Enabled',
            subtitle: healthWord(health?.status),
            value: plugin.enabled,
            onChanged: (on) async {
              final all = providersOf(context);
              await guarded(context, () => b.setPluginEnabled(plugin.id, on));
              refreshSources(all);
            },
          ),
        ]),
        if (needsKeys != null) ...[
          const NoteLine('Needs a key. Add it below and this source will start working.'),
          Padding(
            padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapInside)),
            child: SecondaryButton(
              key: const Key('addKeyButton'),
              label: 'Add ${needsKeys.label}',
              outlined: true,
              expand: true,
              onPressed: () {
                final c = SettingAnchor.keyFor('plugin:${plugin.id}:${needsKeys.key}')?.currentContext;
                if (c != null) Scrollable.ensureVisible(c, duration: SereneMotion.reduced(context) ? Duration.zero : SereneMotion.medium, curve: SereneMotion.enter, alignment: 0.3);
              },
            ),
          ),
        ] else if (health != null)
          NoteLine('${health.calls} calls · ${health.failures} failed · ${(health.successRate * 100).round()}% ok · ${health.avgMs} ms${health.lastError == null ? '' : '\nLast error: ${health.lastError}'}'),
        if (plugin.settings.isNotEmpty) ...[
          const GroupLabel('Settings'),
          SettingsGroup(children: [
            for (final s in plugin.settings)
              SettingAnchor(
                id: 'plugin:${plugin.id}:${s.key}',
                child: _SettingRow(
                keySaved: s.settingType == api.SettingType.secret && values.any((v) => v.key == s.key) && needsKeys?.key != s.key,
                key: ValueKey('${plugin.id}.${s.key}'),
                spec: s,
                current: values.where((v) => v.key == s.key).firstOrNull?.value ?? s.defaultValue,
                onSave: (v) async {
                  final all = providersOf(context);
                  await guarded(context, () => b.setPluginSetting(plugin.id, s.key, v), done: 'Saved');
                  all.invalidate(_pluginSettingsProvider(pluginId));
                  all.invalidate(needsKeyInfoProvider);
                },
                ),
              ),
          ]),
        ],
        if (plugin.settings.any((s) => s.settingType == api.SettingType.secret)) ...[
          const GroupLabel('Keys'),
          SettingsGroup(children: [
            NavRow(
              grouped: true,
              icon: SereneIcons.lock,
              title: 'Passphrase',
              subtitle: 'Protects the keys you give to plugins',
              onTap: () => pushYou<void>(context, const PassphrasePage()),
            ),
          ]),
        ],
        if (changes.isNotEmpty) ...[
          const GroupLabel("What's new"),
          for (final c in changes.take(3)) NoteLine('v${c.version}\n${c.text}'),
        ],
        const GroupLabel('Log'),
        asyncBody<List<api.PluginLogLine>>(ref.watch(_pluginLogsProvider(pluginId)), (logs) {
          if (logs.isEmpty) return const NoteLine('Nothing logged.');
          return _PluginLog(logs: logs);
        }),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
        SecondaryButton(
          label: 'Remove plugin',
          outlined: true,
          expand: true,
          onPressed: () async {
            if (!await confirmSheet(context, 'Remove ${plugin.name}?', 'Its settings and keys go too. You can install it again later.', 'Remove')) return;
            if (!context.mounted) return;
            final nav = Navigator.of(context);
            final all = providersOf(context);
            final ok = await guarded(context, () => b.uninstallPlugin(plugin.id));
            refreshSources(all);
            if (ok && context.mounted) nav.pop();
          },
        ),
      ],
    );
  }
}

/// The log as a calm summary line; the raw lines are folded behind "Details".
class _PluginLog extends StatefulWidget {
  const _PluginLog({required this.logs});
  final List<api.PluginLogLine> logs;
  @override
  State<_PluginLog> createState() => _PluginLogState();
}

class _PluginLogState extends State<_PluginLog> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final summary = logSummary(widget.logs) ?? 'Nothing needs your attention.';
    return Container(
      key: const Key('pluginLog'),
      padding: EdgeInsets.fromLTRB(r(16), r(16), r(16), r(4)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: double.infinity, child: Text(summary, key: const Key('logSummary'), style: SereneType.meta.copyWith(color: SereneColors.ink))),
        PressDip(
          key: const Key('logDetailsToggle'),
          onTap: () => setState(() => _open = !_open),
          scale: 1,
          child: Container(
            constraints: BoxConstraints(minHeight: SereneFit.minTapOf(context)),
            alignment: Alignment.centerLeft,
            child: Text(_open ? 'Hide details' : 'Details', style: SereneType.meta.copyWith(color: SereneColors.ink2, decoration: TextDecoration.underline)),
          ),
        ),
        if (_open)
          Padding(
            padding: EdgeInsets.only(bottom: r(12)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final l in widget.logs.take(30))
                Padding(
                  padding: EdgeInsets.symmetric(vertical: dp(4)),
                  child: SizedBox(width: double.infinity, child: Text('${l.level.toUpperCase()}  ${l.message}', key: const Key('logRawLine'), style: SereneType.caption)),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// A choice setting as a list: one row per option, normal row text, the chosen one ticked.
/// Long names scroll instead of shrinking.
class _SelectList extends StatelessWidget {
  const _SelectList({required this.spec, required this.selected, required this.onChanged});
  final api.PluginSettingSpec spec;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: r(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.fromLTRB(r(20), r(4), r(20), 0), child: Text(spec.label, style: SereneType.row)),
        if (spec.description != null) Padding(padding: EdgeInsets.fromLTRB(r(20), r(2), r(20), r(4)), child: Text(spec.description!, style: SereneType.meta)),
        for (var i = 0; i < spec.options.length; i++)
          PressDip(
            key: ValueKey('option:${spec.key}:$i'),
            onTap: () => onChanged(i),
            scale: 1,
            child: Container(
              constraints: BoxConstraints(minHeight: SereneFit.minTapOf(context)),
              padding: EdgeInsets.symmetric(horizontal: r(20), vertical: r(6)),
              alignment: Alignment.centerLeft,
              child: Row(children: [
                Expanded(child: SereneMarquee(spec.options[i].label, style: SereneType.row.copyWith(color: i == selected ? SereneColors.ink : SereneColors.ink2))),
                if (i == selected) SereneIcon(SereneIcons.check, size: r(SereneSizes.chevron), color: SereneColors.amber),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _SettingRow extends StatefulWidget {
  const _SettingRow({super.key, required this.spec, required this.current, required this.onSave, this.keySaved = false});
  final api.PluginSettingSpec spec;
  final api.SettingValue? current;

  /// A secret that already has a stored value (the hint then says it can be replaced).
  final bool keySaved;
  final Future<void> Function(api.SettingValue) onSave;
  @override
  State<_SettingRow> createState() => _SettingRowState();
}

class _SettingRowState extends State<_SettingRow> {
  late final TextEditingController _c = TextEditingController(
    text: widget.spec.settingType == api.SettingType.secret
        ? ''
        : widget.current?.textValue ?? (widget.current?.numberValue?.toString() ?? ''),
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.spec;
    switch (s.settingType) {
      case api.SettingType.boolean:
        return ToggleRow(title: s.label, subtitle: s.description, value: widget.current?.boolValue ?? false, onChanged: (v) => widget.onSave(api.SettingValue(boolValue: v)));
      case api.SettingType.select:
        final sel = s.options.indexWhere((o) => o.value == widget.current);
        return _SelectList(spec: s, selected: sel < 0 ? 0 : sel, onChanged: (i) => widget.onSave(s.options[i].value));
      default:
        final secret = s.settingType == api.SettingType.secret;
        final number = s.settingType == api.SettingType.number;
        return Padding(
          padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 20), SereneFit.realDp(context, 12), SereneFit.realDp(context, 20), SereneFit.realDp(context, 6)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.label, style: SereneType.row),
            if (s.description != null) Text(s.description!, style: SereneType.meta),
            SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
            // Field full width, the Save chip under it on the right: the hint always has room.
            _KeyField(controller: _c, hint: secret ? (widget.keySaved ? secretSavedHint : secretEmptyHint) : s.label, obscure: secret, keyboard: number ? TextInputType.number : null),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: EdgeInsets.only(bottom: SereneFit.realDp(context, 8)),
                child: SereneChip(label: 'Save', onTap: () {
                  final t = _c.text.trim();
                  if (t.isEmpty && secret) return;
                  widget.onSave(number ? api.SettingValue(numberValue: double.tryParse(t) ?? 0) : api.SettingValue(textValue: t));
                }),
              ),
            ),
          ]),
        );
    }
  }
}

/// Hint of a secret field with no key stored, and with one stored.
const secretEmptyHint = 'Paste your key';
const secretSavedHint = 'Saved · type to replace';

/// A text field in a pill that grows with the text size: its hint wraps to a second line instead of being cut.
class _KeyField extends StatelessWidget {
  const _KeyField({required this.controller, required this.hint, this.obscure = false, this.keyboard});
  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final TextInputType? keyboard;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('keyField'),
    margin: EdgeInsets.only(bottom: SereneFit.realDp(context, SereneSizes.gapInside)),
    padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.gutter), vertical: SereneFit.realDp(context, SereneSizes.gapInside)),
    constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.searchField)),
    decoration: BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
    alignment: Alignment.centerLeft,
    child: TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: !obscure,
      style: SereneType.field,
      cursorColor: SereneColors.amber,
      decoration: InputDecoration(
        border: InputBorder.none,
        isCollapsed: true,
        hintText: hint,
        hintMaxLines: 2,
        hintStyle: SereneType.field.copyWith(color: SereneColors.ink3),
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'sources_page.dart' show healthOf, healthWord, pluginLetter;
import 'data_parts.dart';
import 'passphrase_page.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

final _pluginSettingsProvider = FutureProvider.autoDispose.family<List<api.PluginSettingValue>, String>(
  (ref, id) => ref.watch(youBackendProvider).pluginSettings(id),
);
final _pluginLogsProvider = FutureProvider.autoDispose.family<List<api.PluginLogLine>, String>(
  (ref, id) => ref.watch(youBackendProvider).pluginLogs(id),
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
    return DataFrame(
      title: plugin.name,
      subtitle: 'v${plugin.version}${plugin.author == null ? '' : ' · ${plugin.author}'}${plugin.repoUrl == null ? ' · Built in' : ''}',
      children: [
        Row(children: [
          SourceBadge(letter: pluginLetter(plugin.name), health: healthOf(health?.status), size: 72, ringColor: SereneColors.ground),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
          Expanded(child: Text(plugin.description ?? healthWord(health?.status), style: SereneType.meta)),
        ]),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        SettingsGroup(children: [
          ToggleRow(
            title: 'Enabled',
            subtitle: healthWord(health?.status),
            value: plugin.enabled,
            onChanged: (on) async {
              await guarded(context, () => b.setPluginEnabled(plugin.id, on));
              ref.invalidate(installedPluginsProvider);
            },
          ),
        ]),
        if (health != null) NoteLine('${health.calls} calls · ${health.failures} failed · ${(health.successRate * 100).round()}% ok · ${health.avgMs} ms${health.lastError == null ? '' : '\nLast error: ${health.lastError}'}'),
        if (plugin.settings.isNotEmpty) ...[
          const GroupLabel('Settings'),
          SettingsGroup(children: [
            for (final s in plugin.settings)
              _SettingRow(
                key: ValueKey('${plugin.id}.${s.key}'),
                spec: s,
                current: values.where((v) => v.key == s.key).firstOrNull?.value ?? s.defaultValue,
                onSave: (v) async {
                  await guarded(context, () => b.setPluginSetting(plugin.id, s.key, v), done: 'Saved');
                  ref.invalidate(_pluginSettingsProvider(pluginId));
                },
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
        const GroupLabel('Log'),
        asyncBody<List<api.PluginLogLine>>(ref.watch(_pluginLogsProvider(pluginId)), (logs) {
          if (logs.isEmpty) return const NoteLine('Nothing logged.');
          return Container(
            key: const Key('pluginLog'),
            padding: EdgeInsets.all(SereneFit.realDp(context, 16)),
            decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final l in logs.take(30))
                Padding(
                  padding: EdgeInsets.symmetric(vertical: dp(4)),
                  child: Text('${l.level.toUpperCase()}  ${l.message}', style: SereneType.caption),
                ),
            ]),
          );
        }),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
        SecondaryButton(
          label: 'Remove plugin',
          outlined: true,
          expand: true,
          onPressed: () async {
            final nav = Navigator.of(context);
            final ok = await guarded(context, () => b.uninstallPlugin(plugin.id));
            ref.invalidate(installedPluginsProvider);
            if (ok) nav.pop();
          },
        ),
      ],
    );
  }
}

class _SettingRow extends StatefulWidget {
  const _SettingRow({super.key, required this.spec, required this.current, required this.onSave});
  final api.PluginSettingSpec spec;
  final api.SettingValue? current;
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
        return Padding(
          padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 6)),
          child: ChoiceRow(title: s.label, subtitle: s.description, options: [for (final o in s.options) o.label], selected: sel < 0 ? 0 : sel, onChanged: (i) => widget.onSave(s.options[i].value)),
        );
      default:
        final secret = s.settingType == api.SettingType.secret;
        final number = s.settingType == api.SettingType.number;
        return Padding(
          padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 20), SereneFit.realDp(context, 12), SereneFit.realDp(context, 20), SereneFit.realDp(context, 6)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.label, style: SereneType.row),
            if (s.description != null) Text(s.description!, style: SereneType.meta),
            SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
            Row(children: [
              Expanded(child: FormField2(controller: _c, hint: secret ? 'Hidden · type to replace' : s.label, obscure: secret, keyboard: number ? TextInputType.number : null)),
              Padding(
                padding: EdgeInsets.only(left: SereneFit.realDp(context, SereneSizes.gapInside), bottom: SereneFit.realDp(context, 8)),
                child: SereneChip(label: 'Save', onTap: () {
                final t = _c.text.trim();
                if (t.isEmpty && secret) return;
                widget.onSave(number ? api.SettingValue(numberValue: double.tryParse(t) ?? 0) : api.SettingValue(textValue: t));
                }),
              ),
            ]),
          ]),
        );
    }
  }
}

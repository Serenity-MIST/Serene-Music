import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/player/player_providers.dart';
import '../../../design/design.dart';
import '../browse/pages/home/home_shelves.dart' show homeShelvesProvider;
import 'data_parts.dart' show confirmSheet;
import 'playback_page.dart' show MkGroup, MkPage, MkSubtitle;
import 'settings_registry.dart';
import 'you_backend.dart';
import 'you_common.dart';

// Sizes live here, in one place, until the design chat's size tokens land.
/// Smallest row height in real dp (the design's settings row).
const settingRowMinDp = SereneSizes.settingsRowHCompact;

/// Row title size in sp.
const settingTitleSp = 17.0;

/// Space above each section.
const settingSectionGapDp = SereneSizes.gapSectionTop;

/// Space below a section title, between groups, and inside a group (4 dp grid).
const settingTitleGapDp = SereneSizes.gapSectionBottom;
const settingGroupGapDp = SereneSizes.gapGroup;

double _rowMin(BuildContext context) => settingRowMinDp / SereneFit.scaleOf(context);

final _titleStyle = TextStyle(fontFamily: SereneType.family, fontSize: settingTitleSp, fontWeight: FontWeight.w600, color: SereneColors.ink);

/// A setting's current value (default when missing), read from the device.
final deviceSettingProvider = FutureProvider.autoDispose.family<Object?, String>((ref, key) async {
  final e = entryForKey(key)!;
  final b = ref.watch(youBackendProvider);
  final raw = e.store == SettingStore.account ? await b.getSetting(key) : await b.getDeviceSetting(key);
  final v = decodeSetting(e, raw);
  // Migration: bare text from an older build is rewritten as JSON, once.
  if (raw != null && v != null && !isJsonText(raw) && (v != e.def || raw.trim() == '$v')) {
    try {
      final out = encodeSetting(e, v);
      if (e.store == SettingStore.account) {
        await b.setSetting(key, out);
      } else {
        await b.setDeviceSetting(key, out);
      }
    } catch (_) {}
  }
  return v;
});

/// The last result line of each action row, kept outside the row so it survives a rebuild.
class ActionResults extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};
  void set(String id, String line) => state = {...state, id: line};
}

final actionResultsProvider = NotifierProvider<ActionResults, Map<String, String>>(ActionResults.new);

/// Tells the player to re-read its device settings. Tests swap it to count calls.
Future<void> Function(WidgetRef ref) reloadPlayerPrefs = (ref) => ref.read(serenePlayerProvider).reloadPrefs();

/// Pages whose settings the player reads.
const _playerPages = {'playback', 'notifications'};

Future<void> writeSetting(WidgetRef ref, SettingEntry e, Object value) async {
  final b = ref.read(youBackendProvider);
  final out = encodeSetting(e, value);
  if (e.store == SettingStore.account) {
    await b.setSetting(e.key!, out);
  } else {
    await b.setDeviceSetting(e.key!, out);
  }
  ref.invalidate(deviceSettingProvider(e.key!));
  if (e.key == 'haptics_enabled') SereneHaptics.enabled = value == true;
  if (_playerPages.contains(e.page)) {
    try {
      await reloadPlayerPrefs(ref);
    } catch (_) {
      // No player (tests, or the core is still starting): the next start reads the setting anyway.
    }
  }
}

/// Picks the history file; tests swap it.
Future<String?> Function() historyFilePicker = () async {
  final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['json']);
  return r.isEmpty ? null : r.first.path;
};

/// One page drawn from the registry: the entries of [pageId], grouped by section.
class RegistryPage extends StatelessWidget {
  const RegistryPage({super.key, required this.pageId, this.highlight});
  final String pageId;
  final String? highlight;
  @override
  Widget build(BuildContext context) => MkPage(title: pageById(pageId).title, children: registrySections(pageId, highlight: highlight));
}

/// The sections of [pageId] as widgets, ready to drop into a page's list.
List<Widget> registrySections(String pageId, {String? highlight}) {
  final out = <Widget>[];
  final entries = [for (final e in entriesFor(pageId)) if (e.id != playOrderEntryId) e];
  var i = 0;
  while (i < entries.length) {
    final section = entries[i].section;
    final run = <SettingEntry>[];
    while (i < entries.length && entries[i].section == section) {
      run.add(entries[i++]);
    }
    out.add(_Section(section: section, entries: run, highlight: highlight));
  }
  return out;
}

class _Section extends StatelessWidget {
  const _Section({required this.section, required this.entries, this.highlight});
  final String section;
  final List<SettingEntry> entries;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    // Choice entries stand on their own (a label and big radio rows); the rest share one group.
    final parts = <Widget>[];
    var group = <SettingEntry>[];
    void flush() {
      if (group.isEmpty) return;
      final g = group;
      group = [];
      parts.add(MkGroup(children: [for (final e in g) EntryRow(entry: e, highlight: highlight)]));
    }

    for (final e in entries) {
      if (e.kind == SettingKind.choice || e.kind == SettingKind.segmented) {
        flush();
        parts.add(ChoiceBlock(entry: e, highlight: highlight));
      } else if (e.kind == SettingKind.note) {
        flush();
        parts.add(MkSubtitle(e.title, top: 14));
      } else {
        group.add(e);
      }
    }
    flush();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: EdgeInsets.only(left: dp(44), top: settingSectionGapDp / SereneFit.scaleOf(context), bottom: settingTitleGapDp / SereneFit.scaleOf(context)),
        child: Semantics(header: true, child: Text(section, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700))),
      ),
      for (final p in parts) ...[p, SizedBox(height: settingGroupGapDp / SereneFit.scaleOf(context))],
    ]);
  }
}

/// A row that glows briefly when it is the search target.
mixin _Lit<T extends StatefulWidget> on State<T> {
  bool lit = false;
  Timer? _timer;
  final rowKey = GlobalKey();

  void initLit(bool on) {
    if (!on) return;
    lit = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = rowKey.currentContext;
      if (c != null && c.mounted) Scrollable.ensureVisible(c, duration: SereneMotion.medium, curve: SereneMotion.enter, alignment: 0.3);
    });
    _timer = Timer(SereneMotion.colour * 2, () {
      if (mounted) setState(() => lit = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Color get litColor => lit ? SereneColors.amber.withValues(alpha: 0.2) : const Color(0x00000000);
}

class _Soon extends StatelessWidget {
  const _Soon();
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: dp(6)),
    child: Text('Coming soon', key: const Key('comingSoon'), style: SereneType.meta.copyWith(color: SereneColors.amber, fontWeight: FontWeight.w700)),
  );
}

/// The shell every row shares: title, lines, trailing control, 64 dp minimum.
class _RowShell extends StatelessWidget {
  const _RowShell({super.key, required this.title, this.subtitle, this.soon = false, this.trailing, this.onTap, this.color, this.toggled, this.selected});
  final String title;
  final String? subtitle;
  final bool soon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? color;

  /// A switch row reads as "title, on"; a choice row as selected or not.
  final bool? toggled, selected;

  @override
  Widget build(BuildContext context) {
    final row = AnimatedContainer(
      duration: SereneMotion.medium,
      curve: SereneMotion.enter,
      constraints: BoxConstraints(minHeight: _rowMin(context)),
      padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(16)),
      decoration: BoxDecoration(color: color ?? const Color(0x00000000), borderRadius: BorderRadius.circular(dp(40))),
      alignment: Alignment.centerLeft,
      child: Row(children: [
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _titleStyle),
            if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(4)), child: Text(subtitle!, style: SereneType.meta.tabular)),
            if (soon) const _Soon(),
          ]),
        ),
        if (trailing != null) ...[SizedBox(width: dp(24)), trailing!],
      ]),
    );
    // One announced node: title, lines and state together.
    return MergeSemantics(
      child: onTap == null ? row : SerenePressable(onTap: onTap, shape: const RoundedRectangleBorder(), toggled: toggled, selected: selected, button: toggled == null && selected == null, child: row),
    );
  }
}

/// A switch, action or link row.
class EntryRow extends ConsumerStatefulWidget {
  const EntryRow({super.key, required this.entry, this.highlight});
  final SettingEntry entry;
  final String? highlight;
  @override
  ConsumerState<EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends ConsumerState<EntryRow> with _Lit<EntryRow> {
  @override
  void initState() {
    super.initState();
    initLit(widget.highlight == widget.entry.id);
  }

  SettingEntry get e => widget.entry;

  Future<void> _act() async {
    final out = await runSettingAction(context, ref, e);
    if (out != null) ref.read(actionResultsProvider.notifier).set(e.id, out);
  }

  @override
  Widget build(BuildContext context) {
    final value = e.key == null ? e.def : ref.watch(deviceSettingProvider(e.key!)).value ?? e.def;
    final sub = e.status != null ? '${e.status!(value)}${e.subtitle == null ? '' : '. ${e.subtitle}'}' : e.subtitle;
    final result = ref.watch(actionResultsProvider)[e.id];
    final shown = result == null ? sub : (sub == null ? result : '$sub\n$result');
    final soon = !e.coreReads && e.kind != SettingKind.link;
    final Widget row = switch (e.kind) {
      SettingKind.switchRow => () {
        final on = value == true;
        final live = e.key != null;
        // The switch vibrates for its own tap; a tap on the row vibrates here.
        void flip() => guarded(context, () => writeSetting(ref, e, !on));
        return _RowShell(
          title: e.title,
          subtitle: shown,
          soon: soon,
          color: litColor,
          toggled: on,
          onTap: live ? () {
            SereneHaptics.toggle();
            flip();
          } : null,
          trailing: ExcludeSemantics(child: Opacity(opacity: live ? 1 : 0.45, child: SereneSwitch(value: on, semanticLabel: e.title, onChanged: live ? (_) => flip() : null))),
        );
      }(),
      SettingKind.action => _RowShell(
        title: e.title,
        subtitle: shown,
        soon: soon,
        color: litColor,
        onTap: _act,
        trailing: DecoratedBox(
          decoration: BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
          child: Padding(padding: EdgeInsets.symmetric(horizontal: dp(36), vertical: dp(20)), child: Text(e.actionLabel ?? 'Open', style: _titleStyle.copyWith(fontSize: 15))),
        ),
      ),
      _ => _RowShell(
        title: e.title,
        subtitle: shown,
        color: litColor,
        onTap: () => pushYou(context, e.link!()),
        trailing: SereneIcon(SereneIcons.chevronRight, size: dp(40), color: SereneColors.ink3),
      ),
    };
    return KeyedSubtree(key: rowKey, child: row);
  }
}

/// A choice entry: its title, then one big radio row per choice.
class ChoiceBlock extends ConsumerStatefulWidget {
  const ChoiceBlock({super.key, required this.entry, this.highlight});
  final SettingEntry entry;
  final String? highlight;
  @override
  ConsumerState<ChoiceBlock> createState() => _ChoiceBlockState();
}

class _ChoiceBlockState extends ConsumerState<ChoiceBlock> with _Lit<ChoiceBlock> {
  @override
  void initState() {
    super.initState();
    initLit(widget.highlight == widget.entry.id);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final value = ref.watch(deviceSettingProvider(e.key!)).value ?? e.def;
    return KeyedSubtree(
      key: rowKey,
      child: AnimatedContainer(
        duration: SereneMotion.medium,
        curve: SereneMotion.enter,
        decoration: BoxDecoration(color: litColor, borderRadius: BorderRadius.circular(dp(60))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(dp(44), dp(4), dp(24), dp(14)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(e.title, style: _titleStyle)),
              if (e.subtitle != null) Padding(padding: EdgeInsets.only(top: dp(4)), child: Text(e.subtitle!, style: SereneType.meta)),
              if (!e.coreReads) const _Soon(),
            ]),
          ),
          if (e.kind == SettingKind.segmented)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: dp(24)),
              child: SereneSegmented<Object?>(
                segments: [for (final c in e.choices) SereneSegment<Object?>(c.value, c.label)],
                selected: value,
                onChanged: (v) => guarded(context, () => writeSetting(ref, e, v!)),
              ),
            )
          else
            MkGroup(children: [
            for (final c in e.choices)
              // Four or more choices stay big radio rows; two or three use SereneSegmented.
              _RowShell(
                key: Key('choice:${e.key}:${c.value}'),
                title: c.label,
                selected: value == c.value,
                onTap: () {
                  if (value != c.value) SereneHaptics.toggle();
                  guarded(context, () => writeSetting(ref, e, c.value));
                },
                trailing: SizedBox(
                  width: dp(56),
                  height: dp(56),
                  child: value == c.value
                      ? DecoratedBox(
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amber),
                          child: Center(child: SereneIcon(SereneIcons.checkBold, size: dp(36), color: SereneColors.ground)),
                        )
                      : DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: SereneColors.ink3, width: 2))),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// Runs a row's action. Returns a result line to show under the row, or null.
Future<String?> runSettingAction(BuildContext context, WidgetRef ref, SettingEntry e) async {
  switch (e.actionId) {
    case 'reset_offsets':
      if (!await confirmSheet(context, 'Reset lyrics timing?', 'Every song goes back to its original lyrics timing.', 'Reset')) return null;
      if (!context.mounted) return null;
      var done = false;
      await guarded(context, () async {
        await writeSetting(ref, e, const <String, dynamic>{});
        done = true;
      });
      return done ? 'Lyrics timing reset.' : null;
    case 'reset_home':
      if (!await confirmSheet(context, 'Reset Home layout?', 'Home goes back to its default order, with every section showing.', 'Reset')) return null;
      if (!context.mounted) return null;
      var homeDone = false;
      await guarded(context, () async {
        ref.read(homeShelvesProvider.notifier).reset();
        homeDone = true;
      });
      return homeDone ? 'Home layout reset.' : null;
    case 'import_history':
      final path = await historyFilePicker();
      if (path == null || !context.mounted) return null;
      String? line;
      await guarded(context, () async {
        final r = await ref.read(youBackendProvider).importListeningHistory(path);
        line = (r.added == 1 ? 'Added 1 play.' : 'Added ${r.added} plays.') +
            (r.skipped > 0 ? ' ${r.skipped} left out.' : '') +
            (r.unmatched > 0 ? ' ${r.unmatched} not found.' : '');
      });
      return line;
  }
  return null;
}

/// Applies the saved device settings that act at once (today: Vibration). The app
/// shell calls this once at start-up, after the core is ready.
Future<void> applyYouPrefs(ProviderContainer container) async {
  final e = entryForKey('haptics_enabled')!;
  try {
    final raw = await container.read(youBackendProvider).getDeviceSetting(e.key!);
    SereneHaptics.enabled = decodeSetting(e, raw) != false;
  } catch (_) {
    // Keep the default (on) if the setting cannot be read yet.
  }
}

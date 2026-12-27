import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/player/player_providers.dart';
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../../core/bridge/bridge.dart' show HistoryImportProgress;
import '../browse/pages/home/home_shelves.dart' show defaultShelves, homeShelvesProvider;
import '../extras/import/history_import_progress_page.dart';
import '../extras/import/history_import_text.dart';
import 'data_parts.dart' show confirmSheet;
import 'playback_page.dart' show MkChoiceCard, MkGroup, MkItem, MkLabel, MkPage, MkSubtitle;
import 'setting_anchor.dart';
import 'settings_registry.dart';
import 'you_backend.dart';
import '../../../core/car/nightly.dart' show nightlyKey;
import '../../../core/device/native_bridge.dart' show SereneNative;
import 'you_common.dart';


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

/// How the background part of a history import is going, asked every second while
/// the import row is on screen.
final youHistoryProgressProvider = StreamProvider.autoDispose<HistoryImportProgress>(
  (ref) => pollHistoryImport(ref.read(youBackendProvider).historyImportProgress),
);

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
  if (e.key == nightlyKey && SereneNative.onAndroid) {
    try {
      await const SereneNative().call<void>('nightSchedule', {'on': value == true});
    } catch (_) {
      // Set at the next start.
    }
  }
  if (e.key == 'haptics_enabled') SereneHaptics.enabled = value == true;
  if (_playerPages.contains(e.page)) {
    try {
      await reloadPlayerPrefs(ref);
    } catch (_) {
      // No player (tests, or the core is still starting): the next start reads the setting anyway.
    }
  }
}

/// Asks for one or more history files; empty when cancelled. Tests swap it.
Future<List<String>> Function() historyFilePicker = () async {
  final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['json']);
  return [for (final f in r) ?f.path];
};

/// One page drawn from the registry: the entries of [pageId], grouped by section.
class RegistryPage extends StatelessWidget {
  const RegistryPage({super.key, required this.pageId, this.highlight});
  final String pageId;
  final String? highlight;
  @override
  Widget build(BuildContext context) {
    final page = MkPage(title: pageById(pageId).title, children: registrySections(pageId, highlight: highlight));
    return highlight == null ? page : SettingJump(id: highlight!, child: page);
  }
}

/// Entries a page draws itself (Playback draws Play order near the top, the Alarm page
/// draws the Sleep timer fade), so the generic list skips them.
const _drawnElsewhere = {playOrderEntryId, 'sleep_fade_seconds'};

/// The sections of [pageId] as widgets, ready to drop into a page's list. The row that
/// search points at glows through [SettingAnchor], so [highlight] is only a hint.
List<Widget> registrySections(String pageId, {String? highlight}) {
  final out = <Widget>[];
  final entries = [for (final e in entriesFor(pageId)) if (!_drawnElsewhere.contains(e.id)) e];
  var i = 0;
  while (i < entries.length) {
    final section = entries[i].section;
    final run = <SettingEntry>[];
    while (i < entries.length && entries[i].section == section) {
      run.add(entries[i++]);
    }
    out.add(_Section(section: section, entries: run));
  }
  return out;
}

class _Section extends StatelessWidget {
  const _Section({required this.section, required this.entries});
  final String section;
  final List<SettingEntry> entries;

  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PcGroupName(section),
        PcGroup(children: [
          for (final e in entries)
            if (e.kind == SettingKind.choice || e.kind == SettingKind.segmented)
              e.key == PcTheme.settingKey ? _PcThemes(entry: e) : _PcChoice(entry: e)
            else if (e.kind == SettingKind.note)
              Padding(padding: EdgeInsets.symmetric(horizontal: px(16), vertical: px(12)), child: Text(e.title, style: PcType.meta))
            else
              EntryRow(entry: e),
        ]),
      ]);
    }
    // Choices are a card of their own (title, then the options); the other rows share one card.
    final parts = <Widget>[];
    var group = <SettingEntry>[];
    void flush() {
      if (group.isEmpty) return;
      final g = group;
      group = [];
      parts.add(MkGroup(children: [for (final e in g) EntryRow(entry: e)]));
    }

    for (final e in entries) {
      if (e.kind == SettingKind.choice || e.kind == SettingKind.segmented) {
        flush();
        parts.add(ChoiceBlock(entry: e));
      } else if (e.kind == SettingKind.note) {
        flush();
        parts.add(MkSubtitle(e.title, top: 14));
      } else {
        group.add(e);
      }
    }
    flush();
    final gap = SereneFit.realDp(context, SereneSizes.gapGroup);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      MkLabel(section, bold: true),
      for (var k = 0; k < parts.length; k++) ...[if (k > 0) SizedBox(height: gap), parts[k]],
    ]);
  }
}

class _Soon extends StatelessWidget {
  const _Soon();
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: SereneFit.realDp(context, 4)),
    child: Text('Coming soon', key: const Key('comingSoon'), style: SereneType.meta.copyWith(color: SereneColors.on, fontWeight: FontWeight.w700)),
  );
}

/// True when running [actionId] would change nothing (no songs adjusted, Home already default).
bool nothingToReset(WidgetRef ref, SettingEntry e, Object? value) => switch (e.actionId) {
  'reset_offsets' => value is Map && value.isEmpty,
  'reset_home' => listEquals(ref.watch(homeShelvesProvider), defaultShelves()),
  _ => false,
};

/// A switch, action or link row. It is drawn by [MkItem], the same row as Playback's.
class EntryRow extends ConsumerWidget {
  const EntryRow({super.key, required this.entry});
  final SettingEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = entry;
    final value = e.key == null ? e.def : ref.watch(deviceSettingProvider(e.key!)).value ?? e.def;
    final sub = e.status != null ? '${e.status!(value)}${e.subtitle == null ? '' : '. ${e.subtitle}'}' : e.subtitle;
    final done = ref.watch(actionResultsProvider)[e.id];
    final progress = e.actionId == 'import_history'
        ? ref.watch(youHistoryProgressProvider).whenOrNull(data: historyProgressText)
        : null;
    final result = [?done, ?progress].isEmpty ? null : [?done, ?progress].join('\n');
    final shown = result == null ? sub : (sub == null ? result : '$sub\n$result');
    final soon = !e.coreReads && e.kind != SettingKind.link;
    final extra = soon ? const _Soon() : null;
    // Its own line under the row, not inside it: inside, a tap on it could reach the
    // row instead and open the file picker.
    final below = soon || progress == null
        ? null
            : Padding(
                padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, SereneSizes.gutter), 0, 0, SereneFit.realDp(context, SereneSizes.gapInside)),
                child: SereneTag(
                  'See each file',
                  key: const Key('seeImportFiles'),
                  icon: SereneIcons.document,
                  onTap: () => pushYou<void>(context, HistoryImportProgressPage(read: ref.read(youBackendProvider).historyImportProgress)),
                ),
              );
    final Widget row = switch (e.kind) {
      SettingKind.switchRow => () {
        final on = value == true;
        final live = e.key != null;
        // The switch vibrates for its own tap; a tap on the row vibrates here.
        void flip() => guarded(context, () => writeSetting(ref, e, !on));
        return MkItem(
          title: e.title,
          subtitle: shown,
          extra: extra,
          toggled: on,
          onTap: live ? () {
            SereneHaptics.toggle();
            flip();
          } : null,
          trailing: ExcludeSemantics(child: Opacity(opacity: live ? 1 : 0.45, child: SereneSwitch(value: on, semanticLabel: e.title, onChanged: live ? (_) => flip() : null))),
        );
      }(),
      SettingKind.action => () {
        final none = nothingToReset(ref, e, value);
        Future<void> act() async {
          // Read before the wait: the row can be rebuilt away while a file picker is open,
          // and `ref` may not be used after that.
          final results = ref.read(actionResultsProvider.notifier);
          final out = await runSettingAction(context, ref, e);
          if (out != null) results.set(e.id, out);
        }

        return MkItem(
          key: none ? Key('nothingToReset:${e.id}') : null,
          title: e.title,
          subtitle: shown,
          extra: extra,
          onTap: none ? null : act,
          trailing: isDesktop ? PcButton(e.actionLabel ?? 'Open', onTap: none ? null : act) : Opacity(
            opacity: none ? 0.4 : 1,
            child: DecoratedBox(
              decoration: BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
              child: Container(
                constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.pillButtonSmall)),
                alignment: Alignment.center,
                padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.pillSidePad)),
                child: Text(e.actionLabel ?? 'Open', style: SereneType.button),
              ),
            ),
          ),
        );
      }(),
      _ => MkItem(
        title: e.title,
        subtitle: shown,
        onTap: () => pushYou(context, e.link!()),
        trailing: SereneIcon(SereneIcons.chevronRight, size: SereneFit.realDp(context, SereneSizes.chevron), color: SereneColors.ink3),
      ),
    };
    return SettingAnchor(
      id: e.id,
      child: below == null ? row : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [row, below]),
    );
  }
}

/// The PC app's colours, each shown as itself. The app changes as you pick.
class _PcThemes extends ConsumerWidget {
  const _PcThemes({required this.entry});
  final SettingEntry entry;
  @override
  Widget build(BuildContext context, WidgetRef ref) => SettingAnchor(
    id: entry.id,
    child: Padding(
      padding: EdgeInsets.all(px(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(entry.title, style: PcType.row),
          Text(entry.subtitle ?? '', style: PcType.meta),
          SizedBox(height: px(14)),
          Wrap(
            spacing: px(10),
            runSpacing: px(10),
            children: [
              for (final t in PcTheme.values)
                PcTap(
                  label: t == PcTheme.now.value ? '${t.label}, chosen' : t.label,
                  selected: t == PcTheme.now.value,
                  radius: PcRadius.panel,
                  onTap: () {
                    PcTheme.now.value = t;
                    guarded(context, () => writeSetting(ref, entry, t.name));
                  },
                  child: Container(
                    width: px(112),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: t.tone(0.08, 0.4),
                      borderRadius: PcRadius.panel,
                      border: Border.all(color: t == PcTheme.now.value ? t.accent : PcColors.line, width: px(2)),
                    ),
                    child: Column(
                      children: [
                        Container(
                          height: px(56),
                          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [t.tone(0.3, 0.7), t.tone(0.08, 0.4)])),
                          child: Center(child: SizedBox.square(dimension: px(28), child: DecoratedBox(decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle)))),
                        ),
                        Padding(padding: EdgeInsets.only(bottom: px(10)), child: Text(t.label, style: PcType.cell)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// A choice on a PC: its name, with a list to pick from at the right.
class _PcChoice extends ConsumerWidget {
  const _PcChoice({required this.entry});
  final SettingEntry entry;
  @override
  Widget build(BuildContext context, WidgetRef ref) => SettingAnchor(
    id: entry.id,
    child: MkItem(
      title: entry.title,
      subtitle: entry.subtitle,
      extra: entry.coreReads ? null : const _Soon(),
      trailing: PcDropdown<Object?>(
        name: entry.title,
        width: 220,
        options: [for (final c in entry.choices) (c.value, c.label)],
        value: ref.watch(deviceSettingProvider(entry.key!)).value ?? entry.def,
        onChanged: (v) => guarded(context, () => writeSetting(ref, entry, v!)),
      ),
    ),
  );
}

/// A choice entry: one card, its title on top, then one radio row per choice (or a segmented control).
class ChoiceBlock extends ConsumerWidget {
  const ChoiceBlock({super.key, required this.entry});
  final SettingEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = entry;
    final value = ref.watch(deviceSettingProvider(e.key!)).value ?? e.def;
    final extra = e.coreReads ? null : const _Soon();
    if (e.kind == SettingKind.segmented) {
      return SettingAnchor(
        id: e.id,
        child: MkChoiceCard(
          title: e.title,
          subtitle: e.subtitle,
          control: SereneSegmented<Object?>(
            segments: [for (final c in e.choices) SereneSegment<Object?>(c.value, c.label)],
            selected: value,
            onChanged: (v) => guarded(context, () => writeSetting(ref, e, v!)),
          ),
        ),
      );
    }
    return SettingAnchor(
      id: e.id,
      child: MkGroup(children: [
        MkItem(title: e.title, subtitle: e.subtitle, extra: extra),
        for (final c in e.choices)
          MkItem(
            key: Key('choice:${e.key}:${c.value}'),
            title: c.label,
            selected: value == c.value,
            onTap: () {
              if (value != c.value) SereneHaptics.toggle();
              guarded(context, () => writeSetting(ref, e, c.value));
            },
            trailing: SizedBox(
              width: SereneFit.realDp(context, SereneSizes.iconButtonVisible - 8),
              height: SereneFit.realDp(context, SereneSizes.iconButtonVisible - 8),
              child: value == c.value
                  ? DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.on),
                      child: Center(child: SereneIcon(SereneIcons.checkBold, size: SereneFit.realDp(context, SereneSizes.rowIcon - 4), color: SereneColors.ground)),
                    )
                  : DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: SereneColors.ink3, width: 2))),
            ),
          ),
      ]),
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
      // Read before the picker: leaving the app for it can rebuild this row away, and the
      // import must still run (it used to stop here and import nothing).
      final backend = ref.read(youBackendProvider);
      final results = ref.read(actionResultsProvider.notifier);
      final paths = await historyFilePicker();
      if (paths.isEmpty) return null;
      results.set(e.id, paths.length == 1 ? 'Reading your file…' : 'Reading ${paths.length} files…');
      try {
        return historyStartText(await backend.startHistoryImport(paths));
      } catch (err) {
        results.set(e.id, plainError(err));
        // ignore: use_build_context_synchronously
        if (context.mounted) showSereneMessage(context, plainError(err));
        return null;
      }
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

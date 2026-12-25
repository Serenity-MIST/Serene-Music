/// Create or edit a smart playlist: a list of rules (all must match) and a name.
/// [openNewSmartPlaylist] is the Library entry; [openEditSmartPlaylist] is for a
/// smart playlist's own page.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../async_view.dart' show PageLoading;
import '../../../../core/bridge/bridge.dart' show SmartRule;
import '../../../../design/design.dart';
import '../actions.dart';
import '../nav.dart';
import '../providers.dart';
import 'home_extras.dart';
import 'smart_rules.dart';

/// Opens the "New smart playlist" page.
Future<void> openNewSmartPlaylist(BuildContext context) => pushBrowse(context, const SmartPlaylistPage());

/// Opens the rules of an existing smart playlist.
Future<void> openEditSmartPlaylist(BuildContext context, String playlistId) => pushBrowse(context, SmartPlaylistPage(playlistId: playlistId));

class SmartPlaylistPage extends ConsumerStatefulWidget {
  const SmartPlaylistPage({super.key, this.playlistId});

  /// Null: a new playlist.
  final String? playlistId;

  @override
  ConsumerState<SmartPlaylistPage> createState() => _SmartPlaylistPageState();
}

class _SmartPlaylistPageState extends ConsumerState<SmartPlaylistPage> {
  final _rules = <RuleDraft>[];
  String _name = '';
  bool _loading = false;

  /// The saved rules couldn't be read. Saving now would wipe them.
  bool _failed = false;
  bool _saving = false;
  int? _count;

  bool get _isNew => widget.playlistId == null;

  @override
  void initState() {
    super.initState();
    if (!_isNew) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final backend = ref.read(homeExtrasBackendProvider);
    try {
      final saved = await backend.smartRules(widget.playlistId!) ?? const <SmartRule>[];
      _rules.clear();
      for (final r in saved) {
        _rules.add(RuleDraft.fromRule(r));
      }
    } catch (_) {
      _failed = true;
    }
    if (!_failed) {
      try {
        _count = (await backend.smartTracks(widget.playlistId!)).length;
      } catch (_) {/* only the number is missing */}
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _addRule() async {
    final kind = await showSereneDialog<RuleKind>(
      context,
      semanticLabel: 'Add a rule',
      builder: (ctx) => SereneDialogScaffold(
        title: 'Add a rule',
        subtitle: 'Songs must match every rule',
        scrollable: true,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final k in RuleKind.values) _DialogRow(label: RuleDraft.kindName(k), onTap: () => Navigator.of(ctx).pop(k)),
        ]),
      ),
    );
    if (kind == null || !mounted) return;
    final draft = await _editRule(RuleDraft.starter(kind));
    if (draft != null && mounted) setState(() => _rules.add(draft));
  }

  /// A dialog to set the number (big minus and plus) or the genre. Null when closed.
  Future<RuleDraft?> _editRule(RuleDraft start) async {
    if (start.needsText) {
      final text = await promptName(context, title: RuleDraft.kindName(start.kind), hint: start.kind == RuleKind.artist ? 'Part of the name' : 'For example Jazz', action: 'Done', initial: start.text);
      if (text == null || text.trim().isEmpty) return null;
      return start.withText(text);
    }
    if (!start.hasValue) return start;
    return showSereneDialog<RuleDraft>(
      context,
      semanticLabel: 'Rule value',
      builder: (ctx) {
        var d = start;
        return StatefulBuilder(
          builder: (ctx, set) => SereneDialogScaffold(
            title: RuleDraft.kindName(start.kind),
            subtitle: d.label,
            actions: [SereneDialogAction('Done', () => Navigator.of(ctx).pop(d))],
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconCircleButton(icon: SereneIcons.minus, tooltip: 'Less', onPressed: d.n > RuleDraft.minN(d.kind) ? () => set(() => d = d.withN(d.n - 1)) : null),
              SizedBox(width: SereneFit.realDp(ctx, 24)),
              SizedBox(width: SereneFit.realDp(ctx, 72), child: Text('${d.n}', textAlign: TextAlign.center, style: SereneType.title)),
              SizedBox(width: SereneFit.realDp(ctx, 24)),
              IconCircleButton(icon: SereneIcons.plus, tooltip: 'More', onPressed: d.n < RuleDraft.maxN(d.kind) ? () => set(() => d = d.withN(d.n + 1)) : null),
            ]),
          ),
        );
      },
    );
  }

  Future<void> _changeRule(int i) async {
    final d = await _editRule(_rules[i]);
    if (d != null && mounted) setState(() => _rules[i] = d);
  }

  Future<void> _save() async {
    if (_saving) return;
    final nav = Navigator.of(context);
    final all = [for (final r in _rules) r.toRule()];
    if (all.isEmpty) {
      showToast(context, 'Add at least one rule first.');
      return;
    }
    var name = _name;
    if (_isNew && name.trim().isEmpty) {
      final n = await promptName(context, title: 'Name your smart playlist', action: 'Save');
      if (n == null || n.trim().isEmpty || !mounted) return;
      name = n.trim();
      setState(() => _name = name);
    }
    setState(() => _saving = true);
    final backend = ref.read(homeExtrasBackendProvider);
    try {
      if (_isNew) {
        final p = await backend.createSmart(name.trim(), all);
        refreshBrowse(ref);
        if (!mounted) return;
        final outer = nav.context;
        nav.pop();
        if (outer.mounted) showSereneMessage(outer, 'Created ${p.name}', action: 'View', onAction: () => openPlaylist(outer, p.id));
      } else {
        await backend.updateSmart(widget.playlistId!, all);
        ref.invalidate(smartRulesProvider(widget.playlistId!));
        ref.invalidate(smartTracksProvider(widget.playlistId!));
        refreshBrowse(ref);
        if (!mounted) return;
        showToast(context, 'Rules saved');
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showToast(context, errorText(e, "Couldn't save the rules."));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = SereneFit.realDp(context, 64);
    return SereneScaffold(
      tint: SereneColors.ground,
      body: Column(children: [
        SizedBox(height: dp(30)),
        PageHeader(title: _isNew ? 'New smart playlist' : 'Smart rules', onBack: () => Navigator.of(context).maybePop()),
        Expanded(
          child: _loading
              ? const PageLoading()
              : _failed
              ? EmptyState(title: 'Couldn’t load the rules', message: 'They are still saved.', primaryLabel: 'Try again', onPrimary: _load)
              : ListView(
                  padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(24), SereneSpace.gutter, dp(40)),
                  children: [
                    if (_isNew)
                      _RuleRow(
                        minHeight: row,
                        icon: SereneIcons.edit,
                        label: _name.isEmpty ? 'Name' : _name,
                        dim: _name.isEmpty,
                        onTap: () async {
                          final n = await promptName(context, title: 'Name', action: 'Done', initial: _name);
                          if (n != null && mounted) setState(() => _name = n.trim());
                        },
                      ),
                    for (var i = 0; i < _rules.length; i++)
                      _RuleRow(
                        key: ValueKey('rule-$i'),
                        minHeight: row,
                        icon: SereneIcons.sparkles,
                        label: _rules[i].label,
                        onTap: _rules[i].hasValue || _rules[i].needsText ? () => _changeRule(i) : null,
                        onRemove: () => setState(() => _rules.removeAt(i)),
                      ),
                    _RuleRow(minHeight: row, icon: SereneIcons.plus, label: 'Add a rule', onTap: _addRule),
                    Padding(
                      padding: EdgeInsets.only(top: SereneFit.realDp(context, 16), bottom: SereneFit.realDp(context, 24)),
                      child: Text(
                        [
                          'Songs must match every rule. They are picked from your liked songs, what you have played and your playlists.',
                          if (_count != null) '$_count songs match right now.',
                        ].join(' '),
                        style: SereneType.meta,
                      ),
                    ),
                    PrimaryButton(label: _isNew ? 'Create' : 'Save rules', expand: true, onPressed: _saving ? null : _save),
                  ],
                ),
        ),
      ]),
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({super.key, required this.minHeight, required this.icon, required this.label, this.onTap, this.onRemove, this.dim = false});
  final double minHeight;
  final SereneIconData icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final color = dim ? SereneColors.ink3 : SereneColors.ink;
    return Semantics(
      button: onTap != null,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Row(children: [
            SereneIcon(icon, size: SereneFit.realDp(context, 28), color: color),
            SizedBox(width: SereneFit.realDp(context, 16)),
            // Rule text wraps and the row grows (minimum height), never cut off.
            Expanded(child: Text(label, style: SereneType.row.copyWith(color: color))),
            if (onRemove != null)
              IconCircleButton(icon: SereneIcons.close, tooltip: 'Remove rule', onPressed: onRemove),
          ]),
        ),
      ),
    );
  }
}

/// One choice in the "Add a rule" pop-up: a 56 dp outline button; the label shrinks to fit.
class _DialogRow extends StatelessWidget {
  const _DialogRow({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: SereneFit.realDp(context, 8)),
        child: SecondaryButton(label: label, outlined: true, expand: true, onPressed: onTap),
      );
}

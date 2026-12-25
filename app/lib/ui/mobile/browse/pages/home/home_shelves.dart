/// Home shelves you can hide or reorder (long-press a shelf title). The order and
/// the hidden set are one synced setting, `home.shelves`: JSON text of a list of
/// `{"id": "jump", "hidden": false}`. "Made for you" (id `made`) is the last shelf by
/// default, a normal row of mix cards.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart' as api;
import '../../../../../design/design.dart';

/// The core settings key.
const homeShelvesKey = 'home.shelves';

/// Shelf ids in their default order. New shelves (pins, on this day) are added here;
/// ids missing from a saved list are appended, so an older save keeps working.
const homeShelfIds = ['jump', 'pins', 'mood', 'week', 'onthisday', 'made'];

/// Plain-words names for the dialog.
const homeShelfTitles = {'pins': 'Pinned', 'mood': 'Mood mixes', 'jump': 'Jump back in', 'made': 'Made for you', 'week': 'This week', 'onthisday': 'On this day'};

class HomeShelfPref {
  const HomeShelfPref(this.id, {this.hidden = false});
  final String id;
  final bool hidden;
  HomeShelfPref withHidden(bool h) => HomeShelfPref(id, hidden: h);
  @override
  bool operator ==(Object other) => other is HomeShelfPref && other.id == id && other.hidden == hidden;
  @override
  int get hashCode => Object.hash(id, hidden);
}

List<HomeShelfPref> defaultShelves() => [for (final id in homeShelfIds) HomeShelfPref(id)];

/// Reads the saved JSON; anything odd falls back to the defaults, unknown ids are
/// dropped, repeats are ignored and missing ids are added at the end, shown.
List<HomeShelfPref> parseShelves(String? json) {
  if (json == null || json.isEmpty) return defaultShelves();
  try {
    final raw = jsonDecode(json);
    if (raw is! List) return defaultShelves();
    final out = <HomeShelfPref>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final id = e['id'];
      if (id is! String || !homeShelfIds.contains(id) || out.any((p) => p.id == id)) continue;
      out.add(HomeShelfPref(id, hidden: e['hidden'] == true));
    }
    for (final id in homeShelfIds) {
      if (out.any((p) => p.id == id)) continue;
      // Pins belong at the top, so an older save gets them there; others go last.
      if (id == 'pins') {
        out.insert(0, HomeShelfPref(id));
      } else if (id == 'mood') {
        out.insert(out.indexWhere((p) => p.id == 'pins') + 1, HomeShelfPref(id)); // right under the pins
      } else {
        out.add(HomeShelfPref(id));
      }
    }
    // A layout that is just the old default (no hides; "more" was the old mixes shelf)
    // gets the new default, so Jump back in rises and Made for you goes last.
    const oldDefault = ['pins', 'mood', 'jump', 'week', 'onthisday', 'made'];
    final ids = [for (final p in out) p.id];
    if (out.every((p) => !p.hidden) && ids.length == oldDefault.length && [for (var i = 0; i < ids.length; i++) ids[i] == oldDefault[i]].every((x) => x)) {
      return defaultShelves();
    }
    return out;
  } catch (_) {
    return defaultShelves();
  }
}

String encodeShelves(List<HomeShelfPref> prefs) => jsonEncode([for (final p in prefs) {'id': p.id, 'hidden': p.hidden}]);

/// Where the layout is kept. The real one is the core's settings; tests override it.
abstract class HomeShelfStore {
  Future<String?> load();
  Future<void> save(String json);
}

class CoreHomeShelfStore implements HomeShelfStore {
  const CoreHomeShelfStore();
  @override
  Future<String?> load() async {
    try {
      return await api.getSetting(key: homeShelvesKey);
    } catch (_) {
      return null; // no core (yet): the default layout
    }
  }

  @override
  Future<void> save(String json) async {
    try {
      await api.setSetting(key: homeShelvesKey, valueJson: json);
    } catch (_) {/* the layout still holds for this session */}
  }
}

final homeShelfStoreProvider = Provider<HomeShelfStore>((_) => const CoreHomeShelfStore());

class HomeShelvesNotifier extends Notifier<List<HomeShelfPref>> {
  @override
  List<HomeShelfPref> build() {
    ready = _load();
    return defaultShelves();
  }

  /// Done once the saved layout has been read. Home waits for it before laying out the
  /// shelves, so they never appear in the default order and then jump.
  late final Future<void> ready;

  bool _touched = false;

  Future<void> _load() async {
    final saved = parseShelves(await ref.read(homeShelfStoreProvider).load());
    // A change made while it was loading wins.
    if (ref.mounted && !_touched) state = saved;
  }

  void _set(List<HomeShelfPref> next) {
    _touched = true;
    state = next;
    ref.read(homeShelfStoreProvider).save(encodeShelves(next));
  }

  void hide(String id) => _set([for (final p in state) p.id == id ? p.withHidden(true) : p]);

  /// Swaps [id] with the next shown shelf above (delta -1) or below (+1). [shown] is
  /// what Home is showing now, in order, so hidden and empty shelves are stepped over.
  void move(String id, int delta, List<String> shown) {
    final i = shown.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= shown.length) return;
    final list = [...state];
    final a = list.indexWhere((p) => p.id == id);
    final b = list.indexWhere((p) => p.id == shown[j]);
    if (a < 0 || b < 0) return;
    final t = list[a];
    list[a] = list[b];
    list[b] = t;
    _set(list);
  }

  /// Shows the hidden shelves again; the order stays.
  void showAll() => _set([for (final p in state) p.withHidden(false)]);

  /// Back to the default layout at once; the store holds '[]' (which reads as the default).
  void reset() {
    _touched = true;
    state = defaultShelves();
    ref.read(homeShelfStoreProvider).save('[]');
  }
}

final homeShelvesReadyProvider = FutureProvider<void>((ref) {
  return ref.read(homeShelvesProvider.notifier).ready;
});

final homeShelvesProvider = NotifierProvider<HomeShelvesNotifier, List<HomeShelfPref>>(HomeShelvesNotifier.new);

/// What the long-press dialog picked.
enum HomeShelfChoice { hide, up, down, reset }

/// The centred dialog for one shelf: Hide, Move up, Move down, Reset Home layout.
/// Resolves to the choice, or null when closed.
Future<HomeShelfChoice?> showHomeShelfMenu(BuildContext context, {required String title, required bool canMoveUp, required bool canMoveDown}) =>
    showSereneDialog<HomeShelfChoice>(
      context,
      semanticLabel: title,
      builder: (ctx) => SereneDialogScaffold(
        title: title,
        subtitle: 'Shelf options',
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _MenuRow(icon: SereneIcons.eyeOff, label: 'Hide', onTap: () => Navigator.of(ctx).pop(HomeShelfChoice.hide)),
          _MenuRow(icon: SereneIcons.arrowDown, flip: true, label: 'Move up', onTap: canMoveUp ? () => Navigator.of(ctx).pop(HomeShelfChoice.up) : null),
          _MenuRow(icon: SereneIcons.arrowDown, label: 'Move down', onTap: canMoveDown ? () => Navigator.of(ctx).pop(HomeShelfChoice.down) : null),
          _MenuRow(icon: SereneIcons.refresh, label: 'Reset Home layout', onTap: () => Navigator.of(ctx).pop(HomeShelfChoice.reset)),
        ]),
      ),
    );

/// One big row (at least 48 dp, the pop-up's 68 dp by default).
class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, required this.onTap, this.flip = false});
  final SereneIconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool flip;

  @override
  Widget build(BuildContext context) {
    final h = SereneDialogScope.rowHeightOf(context);
    final color = onTap == null ? SereneColors.ink3 : SereneColors.ink;
    final glyph = SereneIcon(icon, size: dp(52), color: color);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: h,
          child: Row(children: [
            flip ? RotatedBox(quarterTurns: 2, child: glyph) : glyph,
            SizedBox(width: dp(28)),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(color: color))),
          ]),
        ),
      ),
    );
  }
}

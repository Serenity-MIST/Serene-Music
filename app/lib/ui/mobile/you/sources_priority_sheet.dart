import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'sources_data.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Opens the provider priority sheet (a bottom sheet with one big top curve).
Future<void> showProviderPriority(BuildContext context) =>
    showSereneSheet<void>(context, builder: (_) => const ProviderPrioritySheet());

/// Provider priority: pick Covers, Names or Lyrics, then drag providers into
/// order. The row being dragged lifts with an amber ring; Done saves.
class ProviderPrioritySheet extends ConsumerStatefulWidget {
  const ProviderPrioritySheet({super.key, this.pinLifted});

  /// Draws row [pinLifted] lifted ("Moving…") without a finger on it. For screenshots.
  final int? pinLifted;
  @override
  ConsumerState<ProviderPrioritySheet> createState() => _ProviderPrioritySheetState();
}

class _ProviderPrioritySheetState extends ConsumerState<ProviderPrioritySheet> {
  int _tab = 0;
  final _edits = <String, List<String>>{};
  int? _moving;

  late final int? _pin = widget.pinLifted;

  /// The full saved order for the tab (including providers hidden from it).
  List<String> _fullOrder(api.ProviderPriority p) => _edits[priorityFields[_tab].$1] ?? priorityOrder(p, priorityFields[_tab].$1);

  /// What the tab shows: only providers that can supply its field.
  List<String> _order(api.ProviderPriority p, ProviderInfo? info) {
    final all = _fullOrder(p);
    if (info == null) return all;
    return [for (final id in all) if (info.supplies(id, priorityFields[_tab].$1)) id];
  }

  Widget _row(List<String> order, int i, ProviderInfo? info, {required bool lifted, Key? key}) {
    final id = order[i];
    final dimmed = info?.isKeyless(id) ?? false;
    final word = priorityFields[_tab].$3;
    final sub = lifted
        ? 'Moving…'
        : (info?.isUnavailable(id) ?? false)
            ? 'Not available · closed to new apps'
            : dimmed
            ? 'Optional · no key added'
            : i == 0
                ? 'Wins for $word'
                : 'Next if the ones above have none';
    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: SereneMotion.expoOut,
      height: dp(120),
      padding: EdgeInsets.only(left: dp(18), right: dp(40)),
      transform: Matrix4.translationValues(0, lifted ? -dp(6) : 0, 0),
      decoration: ShapeDecoration(
        color: lifted ? SereneColors.lifted : SereneColors.surface2,
        shadows: lifted ? const [BoxShadow(color: SereneColors.shadow55, blurRadius: 50 / 2.7, offset: Offset(0, 24 / 2.7))] : null,
        shape: StadiumBorder(side: lifted ? BorderSide(color: SereneColors.amber, width: dp(3)) : BorderSide.none),
      ),
      child: Row(children: [
        Container(
          width: dp(84),
          height: dp(84),
          decoration: BoxDecoration(shape: BoxShape.circle, color: lifted ? SereneColors.amber : SereneColors.fill),
          alignment: Alignment.center,
          child: Text('${i + 1}', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: dp(34), height: 1.2, color: lifted ? SereneColors.ground : SereneColors.ink)),
        ),
        SizedBox(width: dp(28)),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(providerName(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
          ]),
        ),
        SizedBox(width: dp(28)),
        ReorderableDragStartListener(
          index: i,
          child: SizedBox(
            width: 48,
            height: dp(120),
            child: Align(alignment: Alignment.centerRight, child: SereneIcon(SereneIcons.dragHandle, size: dp(44), color: lifted ? SereneColors.ink : SereneColors.ink2)),
          ),
        ),
      ]),
    );
    return Opacity(key: key, opacity: dimmed ? 0.5 : 1, child: row);
  }

  Future<void> _done(api.ProviderPriority p) async {
    final nav = Navigator.of(context);
    if (_edits.isNotEmpty) {
      final perField = [
        for (final f in p.perField) if (!_edits.containsKey(f.field)) f,
        for (final e in _edits.entries) api.FieldPriority(field: e.key, order: e.value),
      ];
      final ok = await guarded(context, () => ref.read(youBackendProvider).setProviderPriority(api.ProviderPriority(defaultOrder: p.defaultOrder, perField: perField)));
      ref.invalidate(providerPriorityProvider);
      if (!ok) return;
    }
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final prio = ref.watch(providerPriorityProvider);
    final info = ref.watch(providerInfoProvider).value;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(dp(60), dp(30), dp(60), dp(80) + bottom),
      decoration: const BoxDecoration(color: SereneColors.sheet, borderRadius: SereneRadii.sheet),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Container(width: dp(120), height: dp(12), decoration: BoxDecoration(color: SereneColors.grabHandle, borderRadius: BorderRadius.circular(dp(6))))),
        SizedBox(height: dp(40)),
        Text('Provider priority', style: SereneType.section),
        Padding(padding: EdgeInsets.only(top: dp(8)), child: Text('Drag to choose who wins. Top goes first.', style: SereneType.meta)),
        SizedBox(height: dp(30) - _tabsExtra),
        _tabsHit(),
        SizedBox(height: dp(30) - _tabsExtra),
        asyncBody<api.ProviderPriority>(prio, (p) {
          final order = _order(p, info);
          if (order.isEmpty) return const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Text('No metadata providers installed.'));
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ReorderableListView(
              key: const Key('providerOrderList'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              padding: EdgeInsets.zero,
              proxyDecorator: (child, index, _) => Material(color: Colors.transparent, child: _row(order, index, info, lifted: true)),
              onReorderStart: (i) => setState(() => _moving = i),
              onReorderEnd: (_) => setState(() => _moving = null),
              onReorderItem: (from, to) {
                final l = [...order];
                l.insert(to, l.removeAt(from));
                // Providers hidden from this tab keep their place at the end of the saved order.
                final hidden = _fullOrder(p).where((id) => !order.contains(id));
                setState(() => _edits[priorityFields[_tab].$1] = [...l, ...hidden]);
              },
              children: [
                for (var i = 0; i < order.length; i++)
                  Padding(
                    key: ValueKey('${priorityFields[_tab].$1}:${order[i]}'),
                    padding: EdgeInsets.only(top: i == 0 ? 0 : dp(14)),
                    child: _row(order, i, info, lifted: _pin == i && _moving == null),
                  ),
              ],
            ),
            DataNote(icon: SereneIcons.edit, text: 'Your own edits to a song always win over every provider.', top: 28, side: 20),
            SizedBox(height: dp(30)),
            DataPillButton(label: 'Done', primary: true, onTap: () => _done(p)),
          ]);
        }, onRetry: () => ref.invalidate(providerPriorityProvider)),
      ]),
    );
  }

  /// The drawn tab bar is 37 dp tall; its hit area is 48 dp, taking the extra from the gaps around it.
  static final double _tabsExtra = (48 - dp(100)) / 2;

  Widget _tabsHit() => SizedBox(
    height: 48,
    child: Stack(children: [
      Center(child: _tabs()),
      Positioned.fill(
        child: Row(children: [
          for (var i = 0; i < priorityFields.length; i++)
            Expanded(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => setState(() => _tab = i))),
        ]),
      ),
    ]),
  );

  Widget _tabs() => Container(
    padding: EdgeInsets.all(dp(8)),
    decoration: const BoxDecoration(color: SereneColors.surface2, borderRadius: SereneRadii.pill),
    child: Row(children: [
      for (var i = 0; i < priorityFields.length; i++)
        Expanded(
          child: PressDip(
            onTap: () => setState(() => _tab = i),
            child: AnimatedContainer(
              duration: SereneMotion.quick,
              curve: SereneMotion.expoOut,
              height: dp(84),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: i == _tab ? SereneColors.ink : Colors.transparent, borderRadius: SereneRadii.pill),
              child: Text(priorityFields[i].$2, style: TextStyle(fontFamily: 'Inter', fontSize: dp(30), height: 1.0, fontWeight: i == _tab ? FontWeight.w700 : FontWeight.w400, color: i == _tab ? SereneColors.ground : SereneColors.ink2)),
            ),
          ),
        ),
    ]),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'sources_data.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Opens the provider priority pop-up.
Future<void> showProviderPriority(BuildContext context) =>
    showSereneSheet<void>(context, builder: (_) => const ProviderPrioritySheet());

/// Metadata sources (provider priority): pick Covers, Names or Lyrics, then drag providers into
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
    double r(double v) => SereneFit.realDp(context, v);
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
      duration: SereneMotion.short,
      curve: SereneMotion.enter,
      constraints: BoxConstraints(minHeight: r(SereneSizes.rowH)),
      padding: EdgeInsets.only(left: r(SereneSizes.gapInside), right: r(SereneSizes.gapGroup), top: r(SereneSizes.gapInside), bottom: r(SereneSizes.gapInside)),
      transform: Matrix4.translationValues(0, lifted ? -r(3) : 0, 0),
      decoration: ShapeDecoration(
        color: lifted ? SereneColors.lifted : SereneColors.surface2,
        shadows: lifted ? const [BoxShadow(color: SereneColors.shadow55, blurRadius: 50 / 2.7, offset: Offset(0, 24 / 2.7))] : null,
        shape: StadiumBorder(side: lifted ? BorderSide(color: SereneColors.amber, width: dp(3)) : BorderSide.none),
      ),
      child: Row(children: [
        Container(
          width: r(SereneSizes.iconButtonSmall),
          height: r(SereneSizes.iconButtonSmall),
          decoration: BoxDecoration(shape: BoxShape.circle, color: lifted ? SereneColors.amber : SereneColors.fill),
          alignment: Alignment.center,
          child: Text('${i + 1}', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: SereneType.row.fontSize, height: 1.2, color: lifted ? SereneColors.ground : SereneColors.ink)),
        ),
        SizedBox(width: r(SereneSizes.rowGap)),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(providerName(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
          ]),
        ),
        SizedBox(width: r(SereneSizes.gapInside)),
        ReorderableDragStartListener(
          index: i,
          // A visible 48 dp wide grab area for the handle.
          child: SizedBox(
            width: r(SereneSizes.iconButton),
            height: r(SereneSizes.iconButton),
            child: Center(child: SereneIcon(SereneIcons.dragHandle, size: r(SereneSizes.rowIcon), color: lifted ? SereneColors.ink : SereneColors.ink2)),
          ),
        ),
      ]),
    );
    return Opacity(key: key, opacity: dimmed ? 0.5 : 1, child: row);
  }

  Future<void> _done(api.ProviderPriority p) async {
    final nav = Navigator.of(context);
    final all = providersOf(context);
    if (_edits.isNotEmpty) {
      final perField = [
        for (final f in p.perField) if (!_edits.containsKey(f.field)) f,
        for (final e in _edits.entries) api.FieldPriority(field: e.key, order: e.value),
      ];
      final ok = await guarded(context, () => ref.read(youBackendProvider).setProviderPriority(api.ProviderPriority(defaultOrder: p.defaultOrder, perField: perField)));
      all.invalidate(providerPriorityProvider);
      if (!ok || !mounted) return;
    }
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final prio = ref.watch(providerPriorityProvider);
    final info = ref.watch(providerInfoProvider).value;
    return SheetScaffold(
      title: 'Metadata sources',
      subtitle: 'Where covers, names and lyrics come from. Drag to choose who wins; top goes first.',
      smallTitle: true,
      scrollable: true,
      bodyGap: SereneFit.realDp(context, SereneSizes.gapGroup),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ChipRow(
          key: const Key('priorityTabs'),
          labels: [for (final f in priorityFields) f.$2],
          selected: _tab,
          padding: EdgeInsets.zero,
          onSelected: (i) => setState(() => _tab = i),
        ),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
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
                    padding: EdgeInsets.only(top: i == 0 ? 0 : SereneFit.realDp(context, SereneSizes.gapInside)),
                    child: _row(order, i, info, lifted: _pin == i && _moving == null),
                  ),
              ],
            ),
            const DataNote(icon: SereneIcons.edit, text: 'Your own edits to a song always win over every provider.', side: 20),
            SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
            DataPillButton(label: 'Done', primary: true, onTap: () => _done(p)),
          ]);
        }, onRetry: () => ref.invalidate(providerPriorityProvider)),
      ]),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'you_backend.dart';
import 'data_parts.dart';
import 'playback_page.dart' show MkNav;
import 'you_common.dart';

/// Where a song plays from first: the copy on this phone (downloads and recently played) or
/// the online sources (in the person's source order).
enum PlayOrder { phoneFirst, onlineFirst }

/// The row subtitle for [o].
String playOrderSummary(PlayOrder o) => switch (o) {
  PlayOrder.phoneFirst => isPc ? 'This PC first' : 'Phone first',
  PlayOrder.onlineFirst => 'Online first',
};

PlayOrder _fromCore(api.PlayOrder o) => o == api.PlayOrder.onlineFirst ? PlayOrder.onlineFirst : PlayOrder.phoneFirst;
api.PlayOrder _toCore(PlayOrder o) => o == PlayOrder.onlineFirst ? api.PlayOrder.onlineFirst : api.PlayOrder.phoneFirst;

/// The choice lives in the core, which makes the matcher follow it. The only mapping between
/// this file's enum and the bridge's is the two functions above.
class PlayOrderNotifier extends AsyncNotifier<PlayOrder> {
  @override
  Future<PlayOrder> build() async => _fromCore(await ref.read(youBackendProvider).playOrder());

  /// Applies at once; keeps the old choice if saving fails.
  Future<void> set(PlayOrder o) async {
    final before = state;
    state = AsyncData(o);
    try {
      await ref.read(youBackendProvider).setPlayOrder(_toCore(o));
    } catch (_) {
      state = before;
      rethrow;
    }
  }
}

final playOrderProvider = AsyncNotifierProvider<PlayOrderNotifier, PlayOrder>(PlayOrderNotifier.new);

/// Opens the Play order dialog (centred).
Future<void> showPlayOrder(BuildContext context) => showSereneDialog<void>(
  context,
  semanticLabel: 'Play order',
  builder: (_) => const PlayOrderDialog(),
);

/// Two big rows numbered 1 and 2, and a big "Swap order" button. A change saves at once.
class PlayOrderDialog extends ConsumerWidget {
  const PlayOrderDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    double r(double v) => SereneFit.realDp(context, v);
    final order = ref.watch(playOrderProvider).value ?? PlayOrder.phoneFirst;
    const phone = ('On this $deviceWord', 'Downloads and recently played');
    const online = ('Online sources', 'In your source order');
    final rows = order == PlayOrder.phoneFirst ? [phone, online] : [online, phone];
    return SheetScaffold(
      title: 'Play order',
      subtitle: 'Where a song plays from first.',
      smallTitle: true,
      bodyGap: r(SereneSizes.gapGroup),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AnimatedSwitcher(
          duration: SereneMotion.short,
          child: Column(
            key: ValueKey(order),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) SizedBox(height: r(SereneSizes.gapInside)),
                _OrderRow(key: ValueKey('playOrderRow$i'), number: i + 1, title: rows[i].$1, subtitle: rows[i].$2),
              ],
            ],
          ),
        ),
        SizedBox(height: r(SereneSizes.gapGroup)),
        SecondaryButton(
          key: const Key('playOrderSwap'),
          label: 'Swap order',
          icon: SereneIcons.sort,
          expand: true,
          onPressed: () => guarded(context, () => ref.read(playOrderProvider.notifier).set(order == PlayOrder.phoneFirst ? PlayOrder.onlineFirst : PlayOrder.phoneFirst)),
        ),
        SizedBox(height: r(SereneSizes.gapGroup)),
        Text(
          'Playing from the $deviceWord is instant and uses no data. Online first always gets the source\'s own copy.',
          key: const Key('playOrderNote'),
          style: SereneType.meta,
        ),
        SizedBox(height: r(SereneSizes.gapGroup)),
        PrimaryButton(label: 'Done', expand: true, onPressed: () => Navigator.of(context).pop()),
      ]),
    );
  }
}

class _OrderRow extends StatelessWidget {
  const _OrderRow({super.key, required this.number, required this.title, required this.subtitle});
  final int number;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    return Container(
      constraints: BoxConstraints(minHeight: r(SereneSizes.rowH)),
      padding: EdgeInsets.symmetric(horizontal: r(SereneSizes.gapInside), vertical: r(SereneSizes.gapInside)),
      decoration: const ShapeDecoration(color: SereneColors.surface2, shape: StadiumBorder()),
      child: Row(children: [
        Container(
          width: r(SereneSizes.iconButtonSmall),
          height: r(SereneSizes.iconButtonSmall),
          decoration: BoxDecoration(shape: BoxShape.circle, color: number == 1 ? SereneColors.amber : SereneColors.fill),
          alignment: Alignment.center,
          child: Text('$number', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: SereneType.row.fontSize, height: 1.2, color: number == 1 ? SereneColors.ground : SereneColors.ink)),
        ),
        SizedBox(width: r(SereneSizes.rowGap)),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta),
          ]),
        ),
      ]),
    );
  }
}

/// The "Play order" row for Settings > Playback: the same look as the other Mk rows, the same dialog.
/// Glows briefly when [highlight] is true (opened from Settings search).
class PlayOrderNavRow extends ConsumerStatefulWidget {
  const PlayOrderNavRow({super.key, this.highlight = false});
  final bool highlight;
  @override
  ConsumerState<PlayOrderNavRow> createState() => _PlayOrderNavRowState();
}

class _PlayOrderNavRowState extends ConsumerState<PlayOrderNavRow> {
  bool _lit = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!widget.highlight) return;
    _lit = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, duration: SereneMotion.medium, curve: SereneMotion.enter, alignment: 0.3);
    });
    _timer = Timer(SereneMotion.colour * 2, () {
      if (mounted) setState(() => _lit = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = ref.watch(playOrderProvider).value ?? PlayOrder.phoneFirst;
    return AnimatedContainer(
      key: const Key('playOrderNavRow'),
      duration: SereneMotion.medium,
      curve: SereneMotion.enter,
      decoration: BoxDecoration(color: _lit ? SereneColors.amber.withValues(alpha: 0.2) : const Color(0x00000000), borderRadius: SereneRadii.group),
      child: MkNav(icon: SereneIcons.sort, title: 'Play order', subtitle: playOrderSummary(o), onTap: () => showPlayOrder(context)),
    );
  }
}

/// The "Play order" row for the Sources list, next to the order of installed sources.
class PlayOrderRow extends ConsumerWidget {
  const PlayOrderRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = ref.watch(playOrderProvider).value ?? PlayOrder.phoneFirst;
    return DataItem(
      key: const Key('playOrderRow'),
      leading: const DataIcon(SereneIcons.sort),
      title: 'Play order',
      subtitle: playOrderSummary(o),
      oneLine: true,
      chevron: true,
      onTap: () => showPlayOrder(context),
    );
  }
}

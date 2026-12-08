/// The first screenful of a list arrives with the design's stagger, once (plan #104 to
/// #106): rows fade in and rise 10 dp, 50 ms apart, for at most 8 rows. Rows that scroll
/// in later, or come back after scrolling away, or after returning from another page,
/// simply appear. Keep one [RiseOnce] in the page's State and wrap each row in
/// [RiseOnce.item] with its index.
library;

import 'package:flutter/widgets.dart';

import '../../../design/design.dart';

class RiseOnce {
  /// The rows (by index) that have already had their turn.
  final Set<int> _claimed = {};

  /// How many rows are staggered, at most.
  static const int maxRows = 8;

  /// Forget what has played, so the next list that shows staggers in again (a new search).
  void reset() => _claimed.clear();

  Widget item(int index, Widget child) => index >= maxRows
      ? child
      : _RiseOnceItem(
          key: ValueKey('rise-$index'),
          owner: this,
          index: index,
          child: child,
        );
}

class _RiseOnceItem extends StatefulWidget {
  const _RiseOnceItem({
    super.key,
    required this.owner,
    required this.index,
    required this.child,
  });
  final RiseOnce owner;
  final int index;
  final Widget child;

  @override
  State<_RiseOnceItem> createState() => _RiseOnceItemState();
}

class _RiseOnceItemState extends State<_RiseOnceItem> {
  // Decided once, when the row first appears, so a rebuild never swaps the tree.
  late final bool _rise = widget.owner._claimed.add(widget.index);

  @override
  Widget build(BuildContext context) => _rise
      ? SereneRise(
          delay: SereneStagger.delayFor(widget.index),
          duration: SereneMotion.medium,
          child: widget.child,
        )
      : widget.child;
}

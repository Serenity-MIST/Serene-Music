/// A row that folds away when it is removed (plan #117): its height closes over 200 ms
/// while it fades, and the rows below glide up with it, never a jump. 200 ms is the
/// two-thirds leave time of a 300 ms enter ([SereneMotion.leaveFor]); with "remove
/// animations" it is a quick fade only.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';

/// Folds [child] away when [folding] turns true, then calls [onFolded] once it has
/// closed (the caller drops the row from its list there).
class FoldAway extends StatefulWidget {
  const FoldAway({
    super.key,
    required this.folding,
    required this.onFolded,
    required this.child,
  });
  final bool folding;
  final VoidCallback onFolded;
  final Widget child;

  /// How long the fold takes.
  static final Duration duration = SereneMotion.leaveFor(SereneMotion.medium);

  @override
  State<FoldAway> createState() => _FoldAwayState();
}

class _FoldAwayState extends State<FoldAway>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: 1,
    duration: FoldAway.duration,
  );
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: SereneMotion.enter,
    reverseCurve: SereneMotion.leave,
  );

  @override
  void didUpdateWidget(FoldAway old) {
    super.didUpdateWidget(old);
    if (widget.folding && !old.folding) _fold();
  }

  Future<void> _fold() async {
    if (SereneMotion.reduced(context)) _c.duration = SereneMotion.fast;
    await _c.reverse();
    if (mounted) widget.onFolded();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
    sizeFactor: _t,
    alignment: Alignment.topCenter,
    child: FadeTransition(
      opacity: _c,
      child: IgnorePointer(ignoring: widget.folding, child: widget.child),
    ),
  );
}

/// [FoldAway] for a row that keeps its own state: [builder] gets a `fold` function to
/// call when the row is removed. [onFolded] runs once the row has closed.
class FoldAwayBuilder extends StatefulWidget {
  const FoldAwayBuilder({
    super.key,
    required this.builder,
    required this.onFolded,
  });
  final Widget Function(BuildContext context, VoidCallback fold) builder;
  final VoidCallback onFolded;

  @override
  State<FoldAwayBuilder> createState() => _FoldAwayBuilderState();
}

class _FoldAwayBuilderState extends State<FoldAwayBuilder> {
  bool _folding = false;

  @override
  Widget build(BuildContext context) => FoldAway(
    folding: _folding,
    onFolded: widget.onFolded,
    child: Builder(
      builder: (c) => widget.builder(c, () => setState(() => _folding = true)),
    ),
  );
}

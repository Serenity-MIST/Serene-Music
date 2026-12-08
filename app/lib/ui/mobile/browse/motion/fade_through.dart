/// Tab content swap (plan #96, MOTION section 5): the old page fades out in the first
/// third (100 ms), the new one fades in over the rest (200 ms) while growing from 92% to
/// 100%. A page is built when it is first shown, then stays alive underneath, so each
/// keeps its place and its scroll.
/// "Remove animations" swaps at once.
library;

import 'package:flutter/material.dart';

import '../../../../design/design.dart';

class FadeThroughIndexed extends StatefulWidget {
  const FadeThroughIndexed({super.key, required this.index, required this.children});
  final int index;
  final List<Widget> children;

  /// How much smaller the arriving page starts.
  static const double startScale = 0.92;

  @override
  State<FadeThroughIndexed> createState() => _FadeThroughIndexedState();
}

class _FadeThroughIndexedState extends State<FadeThroughIndexed> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: SereneMotion.medium, value: 1);
  late int _from = widget.index;

  /// Pages are built on their first visit, not all at launch; once built they stay.
  late final Set<int> _visited = {widget.index};

  static const _out = Interval(0, 1 / 3, curve: SereneMotion.leave);
  static const _in = Interval(1 / 3, 1, curve: SereneMotion.enter);

  @override
  void didUpdateWidget(FadeThroughIndexed old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    _from = old.index;
    _visited.add(widget.index);
    if (SereneMotion.reduced(context)) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inner = [
      for (var i = 0; i < widget.children.length; i++)
        KeyedSubtree(key: ValueKey('tab-$i'), child: _visited.contains(i) ? widget.children[i] : const SizedBox.shrink()),
    ];
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        final moving = t < 1;
        return Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < inner.length; i++)
              () {
                final isNew = i == widget.index;
                final isOld = moving && i == _from && !isNew;
                final shown = isNew || isOld;
                final inT = _in.transform(t);
                final opacity = isNew ? inT : (isOld ? 1 - _out.transform(t) : 0.0);
                final scale = isNew ? FadeThroughIndexed.startScale + (1 - FadeThroughIndexed.startScale) * inT : 1.0;
                return Offstage(
                  key: ValueKey('slot-$i'),
                  offstage: !shown,
                  child: TickerMode(
                    enabled: shown,
                    child: IgnorePointer(
                      ignoring: moving,
                      child: Opacity(
                        opacity: opacity.clamp(0.0, 1.0),
                        child: Transform.scale(scale: scale, child: inner[i]),
                      ),
                    ),
                  ),
                );
              }(),
          ],
        );
      },
    );
  }
}

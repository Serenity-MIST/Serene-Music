/// Scrolling with a mouse wheel glides, as in other Windows apps. Flutter's own
/// jumps a whole step at each notch.
library;

import 'package:flutter/material.dart';

class PcScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _Gliding(physics: physics, context: context, oldPosition: oldPosition);
}

class _Gliding extends ScrollPositionWithSingleContext {
  _Gliding({required super.physics, required super.context, super.oldPosition});

  /// Where the glide ends, so quick notches add up.
  double? _to;

  @override
  void pointerScroll(double delta) {
    final where = context.notificationContext;
    if (delta == 0 || where == null || MediaQuery.disableAnimationsOf(where)) return super.pointerScroll(delta);
    final to = ((_to ?? pixels) + delta).clamp(minScrollExtent, maxScrollExtent);
    if (to == _to || (_to == null && to == pixels)) return;
    _to = to;
    animateTo(to, duration: const Duration(milliseconds: 140), curve: Curves.easeOutCubic).whenComplete(() {
      if (_to == to) _to = null;
    });
  }
}

/// Gives the list [builder] makes a gliding controller and a scroll bar.
class PcScroll extends StatefulWidget {
  const PcScroll({super.key, required this.builder});
  final Widget Function(BuildContext context, ScrollController scroll) builder;
  @override
  State<PcScroll> createState() => _PcScrollState();
}

class _PcScrollState extends State<PcScroll> {
  final _scroll = PcScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(controller: _scroll, child: widget.builder(context, _scroll));
}

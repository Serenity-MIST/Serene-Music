/// Scrolling with a mouse wheel glides, as in other Windows apps. Flutter's own
/// jumps a whole step at each notch.
library;

import 'package:flutter/material.dart';

class PcScrollController extends ScrollController {
  PcScrollController({this.page = false});

  /// The whole page's own scroll: its place is kept for when the page is built again.
  final bool page;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _Gliding(page, physics: physics, context: context, oldPosition: oldPosition);
}

class _Gliding extends ScrollPositionWithSingleContext {
  _Gliding(this.page, {required super.physics, required super.context, super.oldPosition});

  final bool page;

  /// Where the glide ends, so quick notches add up.
  double? _to;

  /// Where a page that was let go stood. Its songs may arrive a moment after it is
  /// built again, so the place waits for them, until something is scrolled.
  double? _back;
  final _made = Stopwatch()..start();

  @override
  void saveScrollOffset() {
    if (!page) return super.saveScrollOffset();
    PageStorage.maybeOf(context.storageContext)?.writeState(context.storageContext, pixels, identifier: _place);
  }

  @override
  void restoreScrollOffset() {
    if (!page) return super.restoreScrollOffset();
    final at = PageStorage.maybeOf(context.storageContext)?.readState(context.storageContext, identifier: _place);
    if (at is double && at > 0) correctPixels(_back = at);
  }

  static const _place = 'pc page';

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final back = _back;
    if (back == null) return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    if (_made.elapsed > const Duration(seconds: 5)) _back = null;
    if (maxScrollExtent < back) return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    _back = null;
    final there = pixels == back;
    if (!there) correctPixels(back);
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent) && there;
  }

  @override
  void beginActivity(ScrollActivity? newActivity) {
    if (newActivity is DragScrollActivity || newActivity is DrivenScrollActivity) _back = null;
    super.beginActivity(newActivity);
  }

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

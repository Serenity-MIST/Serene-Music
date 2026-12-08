// The fast scroll bar with a label bubble (research #20).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../fit.dart';
import '../haptics.dart';
import '../tokens.dart';

/// A slim thumb on the right edge of a long list that you can drag to move through it
/// quickly, with a round bubble beside it that names where you are ("A", "2019").
///
/// * The thumb shows only while the list scrolls (or while you drag it) and fades out
///   [hideAfter] (1.2 s) after the scrolling stops. It fades in over 200 ms on the
///   enter curve and out over 133 ms on the leave curve.
/// * Its touch target is 48 real dp wide (`SereneFit.minTapOf`); the visible thumb is a
///   slim pill. It is not touchable while hidden, so it never steals taps from the list.
/// * While you drag, a round bubble sits to the left of the thumb with the current
///   label. [SereneHaptics.dragStart] plays when the drag begins and
///   [SereneHaptics.tick] each time the label changes.
/// * With "remove animations" on, it shows and hides with no fade.
///
/// **Where the label comes from** (give one of):
/// * [labelForOffset]: `(scrollOffset) => label`. Use it when you can map an offset to a
///   section yourself.
/// * [labelFor]: `(itemIndex) => label`. The index comes from the offset: with a fixed
///   [itemExtent] it is `offset ~/ itemExtent`; without one it is an estimate,
///   `offset / maxScrollExtent * (itemCount - 1)`, which is right enough for rows of
///   similar height. [itemCount] is needed for the estimate and caps the fixed one.
///
/// Pass the same [controller] to the list inside [child]. For a fixed-extent list built
/// lazily, `labelFor(i)` is called with an index that may not be built yet, so read
/// your data list, not a widget.
///
/// ```dart
/// SereneFastScroll(
///   controller: scroll,
///   itemExtent: rowHeight,
///   itemCount: songs.length,
///   labelFor: (i) => songs[i].title[0].toUpperCase(),
///   child: ListView.builder(controller: scroll, itemExtent: rowHeight, itemCount: songs.length, itemBuilder: ...),
/// )
/// ```
class SereneFastScroll extends StatefulWidget {
  const SereneFastScroll({
    super.key,
    required this.controller,
    required this.child,
    this.labelFor,
    this.labelForOffset,
    this.itemExtent,
    this.itemCount,
    this.padding = EdgeInsets.zero,
    this.hideAfter = const Duration(milliseconds: 1200),
  }) : assert(labelFor == null || itemExtent != null || itemCount != null, 'labelFor needs an itemExtent or an itemCount to find the index');

  final ScrollController controller;
  final Widget child;
  final String Function(int index)? labelFor;
  final String Function(double offset)? labelForOffset;

  /// Row height (layout units) of a fixed-extent list.
  final double? itemExtent;
  final int? itemCount;

  /// Keeps the thumb's track clear of chrome at the top or bottom (the mini player).
  final EdgeInsets padding;

  /// How long the thumb stays after scrolling stops.
  final Duration hideAfter;

  /// The item index for [offset]: exact for a fixed [itemExtent], an estimate from the
  /// scroll fraction otherwise.
  static int indexAt({required double offset, required double maxExtent, double? itemExtent, int? itemCount}) {
    final last = itemCount == null ? null : math.max(0, itemCount - 1);
    int i;
    if (itemExtent != null && itemExtent > 0) {
      i = (offset / itemExtent).floor();
    } else if (last != null && maxExtent > 0) {
      i = (offset / maxExtent * last).round();
    } else {
      i = 0;
    }
    if (last != null) i = i.clamp(0, last);
    return math.max(0, i);
  }

  @override
  State<SereneFastScroll> createState() => _SereneFastScrollState();
}

class _SereneFastScrollState extends State<SereneFastScroll> with TickerProviderStateMixin {
  late final AnimationController _vis = AnimationController(vsync: this, duration: SereneMotion.short, reverseDuration: SereneMotion.leaveFor(SereneMotion.short));
  late final AnimationController _bubble = AnimationController(vsync: this, duration: SereneMotion.fast, reverseDuration: SereneMotion.leaveFor(SereneMotion.fast));
  late final CurvedAnimation _visCurve = CurvedAnimation(parent: _vis, curve: SereneMotion.enter, reverseCurve: SereneMotion.leave);
  late final CurvedAnimation _bubbleCurve = CurvedAnimation(parent: _bubble, curve: SereneMotion.enter, reverseCurve: SereneMotion.leave);
  Timer? _hide;
  bool _dragging = false;
  String _label = '';

  @override
  void dispose() {
    _hide?.cancel();
    _visCurve.dispose();
    _bubbleCurve.dispose();
    _vis.dispose();
    _bubble.dispose();
    super.dispose();
  }

  void _animate(AnimationController c, bool forward) {
    if (SereneMotion.reduced(context)) {
      c.value = forward ? 1 : 0;
    } else if (forward) {
      c.forward();
    } else {
      c.reverse();
    }
  }

  void _show() {
    _hide?.cancel();
    _animate(_vis, true);
  }

  void _scheduleHide() {
    _hide?.cancel();
    if (_dragging) return;
    _hide = Timer(widget.hideAfter, () {
      if (mounted && !_dragging) _animate(_vis, false);
    });
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollEndNotification) {
      _scheduleHide();
    } else {
      _show();
    }
    return false;
  }

  String? _labelNow() {
    final pos = widget.controller.position;
    final byOffset = widget.labelForOffset;
    if (byOffset != null) return byOffset(pos.pixels);
    final byIndex = widget.labelFor;
    if (byIndex == null) return null;
    return byIndex(SereneFastScroll.indexAt(offset: pos.pixels, maxExtent: pos.maxScrollExtent, itemExtent: widget.itemExtent, itemCount: widget.itemCount));
  }

  /// What a screen reader says for the scroll position [offset]: the section label when
  /// there is one, otherwise a whole-number percentage ("40%"). Never empty.
  String _valueAt(ScrollPosition pos, double offset) {
    final at = offset.clamp(0.0, pos.maxScrollExtent).toDouble();
    String? label;
    final byOffset = widget.labelForOffset;
    final byIndex = widget.labelFor;
    if (byOffset != null) {
      label = byOffset(at);
    } else if (byIndex != null) {
      label = byIndex(SereneFastScroll.indexAt(offset: at, maxExtent: pos.maxScrollExtent, itemExtent: widget.itemExtent, itemCount: widget.itemCount));
    }
    if (label != null && label.isNotEmpty) return label;
    return '${(at / pos.maxScrollExtent * 100).clamp(0.0, 100.0).round()}%';
  }

  void _dragStart(DragStartDetails d) {
    _dragging = true;
    _hide?.cancel();
    _animate(_vis, true);
    _animate(_bubble, true);
    SereneHaptics.dragStart();
    setState(() => _label = _labelNow() ?? '');
  }

  void _dragUpdate(DragUpdateDetails d, double span) {
    if (span <= 0 || !widget.controller.hasClients) return;
    final pos = widget.controller.position;
    widget.controller.jumpTo((pos.pixels + d.delta.dy * pos.maxScrollExtent / span).clamp(0.0, pos.maxScrollExtent));
    final next = _labelNow() ?? '';
    if (next != _label) {
      SereneHaptics.tick();
      setState(() => _label = next);
    }
  }

  void _dragEnd() {
    _dragging = false;
    _animate(_bubble, false);
    _scheduleHide();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) => AnimatedBuilder(
                  animation: Listenable.merge([widget.controller, _vis, _bubble]),
                  builder: (context, _) => _overlay(context, box.maxHeight),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _overlay(BuildContext context, double height) {
    final c = widget.controller;
    if (!c.hasClients) return const SizedBox.shrink();
    final pos = c.position;
    if (!pos.hasContentDimensions || pos.maxScrollExtent <= 0) return const SizedBox.shrink();

    final tap = SereneFit.minTapOf(context);
    final track = math.max(tap, height - widget.padding.vertical);
    final content = pos.viewportDimension + pos.maxScrollExtent;
    final thumbH = (track * pos.viewportDimension / content).clamp(tap, track).toDouble();
    final span = track - thumbH;
    final top = widget.padding.top + (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0) * span;
    final active = _bubbleCurve.value;
    final thumbW = SereneFit.realDp(context, 4 + 4 * active);
    final bubbleSize = SereneFit.realDp(context, 56);
    final shown = _vis.value > 0;

    return IgnorePointer(
      ignoring: !shown && !_dragging,
      child: Opacity(
        opacity: _visCurve.value.clamp(0.0, 1.0),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (active > 0 && _label.isNotEmpty)
              Positioned(
                key: const ValueKey('bubble'), // keyed so the bubble appearing never re-matches the thumb and drops its drag
                right: tap + SereneFit.realDp(context, 4),
                top: (top + thumbH / 2 - bubbleSize / 2).clamp(0.0, math.max(0.0, height - bubbleSize)),
                child: ExcludeSemantics(
                 child: Opacity(
                  opacity: active.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.85 + 0.15 * active,
                    child: Container(
                      key: const Key('sereneFastScrollBubble'),
                      constraints: BoxConstraints(minWidth: bubbleSize, minHeight: bubbleSize),
                      padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 14)),
                      alignment: Alignment.center,
                      decoration: const ShapeDecoration(color: SereneColors.ink, shape: StadiumBorder()),
                      child: Text(
                        _label,
                        maxLines: 1,
                        style: SereneType.rowStrong.copyWith(color: SereneColors.ground, fontSize: SereneFit.realDp(context, 22), height: 1.1),
                      ),
                    ),
                  ),
                ),
                ),
              ),
            Positioned(
              key: const ValueKey('thumb'),
              right: 0,
              top: top,
              width: tap,
              height: thumbH,
              // For a screen reader: a slider named "Fast scroll" that moves a page at a time.
              child: Semantics(
                container: true,
                slider: true,
                label: 'Fast scroll',
                value: _valueAt(pos, pos.pixels),
                increasedValue: _valueAt(pos, pos.pixels + pos.viewportDimension),
                decreasedValue: _valueAt(pos, pos.pixels - pos.viewportDimension),
                onIncrease: () => c.jumpTo((pos.pixels + pos.viewportDimension).clamp(0.0, pos.maxScrollExtent)),
                onDecrease: () => c.jumpTo((pos.pixels - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent)),
                excludeSemantics: true,
                child: GestureDetector(
                key: const Key('sereneFastScrollThumb'),
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: _dragStart,
                onVerticalDragUpdate: (d) => _dragUpdate(d, span),
                onVerticalDragEnd: (_) => _dragEnd(),
                onVerticalDragCancel: _dragEnd,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: thumbW,
                    height: math.max(0, thumbH - SereneFit.realDp(context, 8)),
                    margin: EdgeInsets.only(right: SereneFit.realDp(context, 4)),
                    decoration: ShapeDecoration(color: Color.lerp(SereneColors.ink52, SereneColors.ink, active), shape: const StadiumBorder()),
                  ),
                ),
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

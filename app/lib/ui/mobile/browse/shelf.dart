/// Feel for horizontal shelves (plan #115, #116): a soft fade at the right edge while
/// there is more to swipe, and a fling that comes to rest with a card's start at the
/// gutter. Wrap any horizontal scroll view in [ShelfFade], and give it
/// [ShelfSnapPhysics] with the distance from one card's start to the next.
library;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../design/design.dart';

/// Fades the right edge (16 dp) of [child] to nothing while it can still scroll to the
/// right, so it is clear there is more. At the end of the shelf the edge is clear.
class ShelfFade extends StatefulWidget {
  const ShelfFade({super.key, required this.child});
  final Widget child;

  /// How wide the fade is, in dp.
  static const double width = 16;

  @override
  State<ShelfFade> createState() => _ShelfFadeState();
}

class _ShelfFadeState extends State<ShelfFade> {
  // Until the shelf has measured itself, assume there is more (the usual case).
  bool _more = true;

  bool _onMetrics(ScrollMetrics m) {
    final more = m.axis == Axis.horizontal && m.extentAfter > 0.5;
    if (more != _more && mounted) {
      // Notifications can arrive while the tree is being laid out; change state after it.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && _more != more) setState(() => _more = more);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final inner = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onMetrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onMetrics(n.metrics),
        child: widget.child,
      ),
    );
    final fade = SereneFit.realDp(context, ShelfFade.width);
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        final w = rect.width <= 0 ? 1.0 : rect.width;
        final edge = _more ? (1 - fade / w).clamp(0.0, 1.0) : 1.0;
        return LinearGradient(
          colors: const [
            SereneColors.white,
            SereneColors.white,
            SereneColors.transparent,
          ],
          stops: [0, edge, 1],
        ).createShader(rect);
      },
      child: inner,
    );
  }
}

/// A fling that settles with a card's start at the leading edge. [stride] is the
/// distance from one card's start to the next (card width plus gap). The settle is the
/// design's movement spring, a slight ease with no bounce.
class ShelfSnapPhysics extends ScrollPhysics {
  const ShelfSnapPhysics({required this.stride, super.parent});
  final double stride;

  @override
  ShelfSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      ShelfSnapPhysics(stride: stride, parent: buildParent(ancestor));

  @override
  SpringDescription get spring => SereneMotion.springMove;

  double _target(ScrollMetrics m, Tolerance tol, double velocity) {
    var item = m.pixels / stride;
    if (velocity < -tol.velocity) {
      item = item.floorToDouble();
    } else if (velocity > tol.velocity) {
      item = item.ceilToDouble();
    } else {
      item = item.roundToDouble();
    }
    return (item * stride).clamp(m.minScrollExtent, m.maxScrollExtent);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    // Past the ends the default (spring back) behaviour is right.
    if ((velocity <= 0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tol = toleranceFor(position);
    final target = _target(position, tol, velocity);
    if ((target - position.pixels).abs() < tol.distance) return null;
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tol,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}

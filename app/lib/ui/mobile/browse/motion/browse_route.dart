/// The route for Browse pages (plan #98, #99, #103):
///  * without an origin, the cover flies into the header while the page fades in around
///    it (as before), on the design's durations and curves;
///  * with an origin (the tapped tile's box), the whole tile grows into the page and
///    the page's content cross-fades in over it (container transform, 300 ms);
///  * on Android 14+ the back gesture shrinks the page toward 90% and shows the page
///    behind it; letting go finishes or cancels (the framework's predictive back).
/// Only the tab's content area changes: the mini player and nav belong to the shell.
///
/// Use `pushSereneBrowse(context, page)`, or `pushSereneContainer(tileContext, page)`
/// from a tile.
library;

import 'package:flutter/material.dart';

import '../../../../design/design.dart';

class SereneBrowseRoute<T> extends PageRouteBuilder<T> {
  SereneBrowseRoute(Widget page, {this.origin, RouteSettings? settings})
      : super(
          settings: settings ?? RouteSettings(name: '${page.runtimeType}'), // for the log
          pageBuilder: (_, _, _) => page,
          transitionDuration: origin == null ? SereneMotion.long : SereneMotion.medium,
          reverseTransitionDuration: SereneMotion.leaveFor(origin == null ? SereneMotion.long : SereneMotion.medium),
        );

  /// The tapped tile, in the Navigator's own coordinates.
  final Rect? origin;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final reduced = SereneMotion.reduced(context);
    // The page behind dims out while this one arrives (first third of its own change).
    Widget content = FadeTransition(
      opacity: Tween<double>(begin: 1, end: 0).animate(
        CurvedAnimation(parent: secondaryAnimation, curve: const Interval(0, 1 / 3, curve: SereneMotion.leave)),
      ),
      child: child,
    );
    if (reduced) {
      content = FadeTransition(opacity: animation, child: content);
    } else if (origin != null) {
      content = _grow(animation, content);
    } else {
      content = FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: const Interval(0.15, 0.75, curve: SereneMotion.enter),
          reverseCurve: SereneMotion.leave,
        ),
        child: content,
      );
    }
    if (Theme.of(context).platform != TargetPlatform.android) return content;
    // Predictive back: while the gesture is dragged use the framework's shrink; at all
    // other times it is held still and our own transition shows.
    final gesture = popGestureInProgress;
    return const PredictiveBackPageTransitionsBuilder().buildTransitions<T>(
      this,
      context,
      gesture ? animation : kAlwaysCompleteAnimation,
      gesture ? secondaryAnimation : kAlwaysDismissedAnimation,
      content,
    );
  }

  Widget _grow(Animation<double> animation, Widget child) {
    final grow = CurvedAnimation(parent: animation, curve: SereneMotion.enter, reverseCurve: SereneMotion.leave);
    final fade = CurvedAnimation(parent: animation, curve: const Interval(0.3, 1), reverseCurve: const Interval(0, 0.7));
    final from = origin!;
    return LayoutBuilder(builder: (context, c) {
      final full = Offset.zero & c.biggest;
      return AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final r = Rect.lerp(from, full, grow.value)!;
          final radius = Radius.circular(from.shortestSide / 2 * (1 - grow.value));
          final rrect = RRect.fromRectAndRadius(r, radius);
          return Stack(children: [
            Positioned.fromRect(
              rect: r,
              child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.ground, borderRadius: BorderRadius.all(radius))),
            ),
            ClipPath(
              clipper: _RRectClipper(rrect),
              child: FadeTransition(opacity: fade, child: child),
            ),
          ]);
        },
      );
    });
  }
}

class _RRectClipper extends CustomClipper<Path> {
  const _RRectClipper(this.rrect);
  final RRect rrect;
  @override
  Path getClip(Size size) => Path()..addRRect(rrect);
  @override
  bool shouldReclip(_RRectClipper old) => old.rrect != rrect;
}

/// The box of [tile] in the Navigator's coordinates, or null if it can't be measured.
Rect? tileRect(BuildContext tile) {
  final box = tile.findRenderObject();
  final nav = Navigator.maybeOf(tile)?.context.findRenderObject();
  if (box is! RenderBox || nav is! RenderBox || !box.attached || !nav.attached || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero, ancestor: nav) & box.size;
}

/// Opens [page] in the current tab with the cover flight.
Future<T?> pushSereneBrowse<T>(BuildContext context, Widget page) => Navigator.of(context).push<T>(SereneBrowseRoute<T>(page));

/// Opens [page] by growing the tile that [tileContext] belongs to (the tile must not
/// also carry a cover [Hero] to the same page).
Future<T?> pushSereneContainer<T>(BuildContext tileContext, Widget page) =>
    Navigator.of(tileContext).push<T>(SereneBrowseRoute<T>(page, origin: tileRect(tileContext)));

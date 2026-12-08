/// Tap the active tab to go back to the top: the tab's main list glides up.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';

/// How long the glide takes at most (medium, 300 ms; under the 400 ms cap).
const scrollTopDuration = SereneMotion.medium;

/// Curve of the glide (things arriving).
const scrollTopCurve = SereneMotion.enter;

/// Further down than this many screens, jump close to the top first and glide the
/// rest, so the trip never takes longer than [scrollTopDuration].
const _farScreens = 3.0;

/// Scrolls every vertical list attached to [controller] to its top. From far down
/// it first jumps to about one screen below the top, then glides.
void scrollToTop(ScrollController controller) {
  for (final p in controller.positions.toList()) {
    if (!p.hasPixels || p.pixels <= p.minScrollExtent) continue;
    final near = p.minScrollExtent + p.viewportDimension;
    if (p.pixels > p.minScrollExtent + p.viewportDimension * _farScreens) p.jumpTo(near);
    p.animateTo(p.minScrollExtent, duration: scrollTopDuration, curve: scrollTopCurve);
  }
}

/// Gives a tab's root page one scroll controller the shell can reach. Lists on the
/// page that have no controller of their own attach to it.
class TabScroll extends StatelessWidget {
  const TabScroll({super.key, required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;
  @override
  Widget build(BuildContext context) => PrimaryScrollController(controller: controller, child: child);
}

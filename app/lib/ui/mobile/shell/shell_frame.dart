/// The phone frame for top-level screens, placed exactly as the mockups
/// (tokens.css `.mini`, `.nav`): pages fill the screen from the very top (their
/// cover tint runs under the status bar), then the mini player (120 px) and the
/// floating nav (150 px), 40 px from the sides, 40 px apart, 50 px above the
/// bottom edge (or the system gesture bar, if taller).
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';

class ShellFrame extends StatelessWidget {
  const ShellFrame({super.key, required this.body, this.miniPlayer, this.nav});
  final Widget body;
  final Widget? miniPlayer;
  final Widget? nav;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final bottom = bottomInset > dp(50) ? bottomInset : dp(50);
    final chrome = [
      if (miniPlayer != null) AnimatedSize(duration: SereneMotion.arriveShort, curve: SereneMotion.expoOut, child: miniPlayer),
      if (miniPlayer != null && nav != null) SizedBox(height: dp(40)),
      ?nav,
    ];
    // How far the chrome reaches up from the screen bottom (less the system inset),
    // so message pop-ups sit above the mini player, or the nav without one.
    final chromeHeight = chrome.isEmpty
        ? 0.0
        : bottom + (nav != null ? SereneSpace.navH : 0) + (miniPlayer != null ? (nav != null ? dp(40) : 0) + SereneSpace.miniPlayerH : 0) - bottomInset;
    return Material(
      color: SereneColors.ground,
      child: Column(children: [
        Expanded(
          // Pages below handle the top inset themselves (PageFrame); the chrome
          // below takes care of the bottom one.
          child: SereneChromeInset(
            height: chromeHeight,
            child: MediaQuery.removePadding(context: context, removeBottom: chrome.isNotEmpty, child: body),
          ),
        ),
        if (chrome.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(dp(40), 0, dp(40), bottom),
            child: Column(mainAxisSize: MainAxisSize.min, children: chrome),
          ),
      ]),
    );
  }
}

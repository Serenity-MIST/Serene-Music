/// The phone frame for top-level screens, placed exactly as the mockups
/// (tokens.css `.mini`, `.nav`): pages fill the screen from the very top (their
/// cover tint runs under the status bar), then the mini player (120 px) and the
/// floating nav (150 px), 40 px from the sides, 40 px apart, 50 px above the
/// bottom edge (or the system gesture bar, if taller). The mini player and the nav
/// are always visible: they never hide, slide or fade on scroll. The body sits in an
/// Expanded above them, so the last row of any list ends clear of both.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';

class ShellFrame extends StatelessWidget {
  const ShellFrame({super.key, required this.body, this.strip, this.miniPlayer, this.nav});

  /// One line above the mini player (what another device plays).
  final Widget? strip;

  /// Its height in real dp: a full-size button fits.
  static const stripHeight = 52.0;
  final Widget body;
  final Widget? miniPlayer;
  final Widget? nav;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final bottom = bottomInset > dp(50) ? bottomInset : dp(50);
    final stripH = SereneFit.realDp(context, stripHeight);
    final chrome = [
      if (strip != null) ...[
        SizedBox(height: stripH, child: strip),
        if (miniPlayer != null || nav != null) SizedBox(height: dp(24)),
      ],
      if (miniPlayer != null) AnimatedSize(duration: SereneMotion.long, curve: SereneMotion.enter, child: miniPlayer),
      if (miniPlayer != null && nav != null) SizedBox(height: dp(40)),
      ?nav,
    ];
    // How far the chrome reaches up from the screen bottom. A see-through bottom bar
    // as tall as that makes Flutter float every message pill (showSereneMessage) just
    // above the mini player, or the nav without one, the same as on SereneScaffold
    // screens (the pill's own margin adds the small gap; no SereneChromeInset here, or
    // it would be lifted twice).
    final chromeHeight = chrome.isEmpty
        ? 0.0
        : bottom + (strip != null ? stripH + dp(24) : 0) + (nav != null ? SereneSpace.navH : 0) + (miniPlayer != null ? (nav != null ? dp(40) : 0) + SereneSpace.miniPlayerH : 0);
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: SereneColors.ground,
      extendBody: true,
      bottomNavigationBar: chrome.isEmpty ? null : IgnorePointer(child: SizedBox(height: chromeHeight)),
      // extendBody would add the bar to the page's padding: keep the page's own.
      body: MediaQuery(
        data: mq,
        child: Material(
          color: SereneColors.ground,
          child: Column(children: [
            Expanded(
              // Pages below handle the top inset themselves (PageFrame); the chrome
              // below takes care of the bottom one.
              child: MediaQuery.removePadding(context: context, removeBottom: chrome.isNotEmpty, child: body),
            ),
            if (chrome.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(dp(40), 0, dp(40), bottom),
                child: Column(mainAxisSize: MainAxisSize.min, children: chrome),
              ),
          ]),
        ),
      ),
    );
  }
}

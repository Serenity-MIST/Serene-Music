import 'package:flutter/material.dart';

import '../../core/desktop/desktop.dart';
import '../../diagnostics/use_log.dart';
import '../desktop/pc_kit.dart';
import '../fit.dart';
import '../tokens.dart';

/// Short message pop-up (fix #13, design/MOTION.md section 8): a small pill just above the
/// mini player and nav, menu-pill fill, ink text, at most two lines. Never shows a raw core
/// error: [message] goes through [sereneMessageText] first, so passing an exception is safe.
///
/// * [action] and [onAction]: an optional button on the pill, such as "View" or "Undo".
///   Pressing it runs [onAction] and closes the pill. Word the message so it names the thing
///   and the action leads there: "Added to Evening Calm" + "View".
/// * It stays [kSereneMessageShort] (4 s), or [kSereneMessageLong] (7 s) when it has an
///   action; pass [duration] only to override.
/// * One at a time: a new message replaces the one on screen.
/// * It comes in over 200 ms and leaves over about 133 ms (two thirds, `SereneMotion.leaveFor`).
///   Flutter's floating SnackBar reveals itself upward from its bottom edge with a fade
///   rather than rising a fixed 16 dp, and only lets the durations be set, not the curve.
///   That is the closest it allows.
///
/// ```dart
/// showSereneMessage(context, 'Added to Evening Calm', action: 'View', onAction: openPlaylist);
/// ```
void showSereneMessage(BuildContext context, Object message, {String? action, VoidCallback? onAction, Duration? duration}) {
  logMessageShown(sereneMessageText(message));
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(
    sereneMessageBar(context, message, action: action, onAction: onAction, duration: duration),
    snackBarAnimationStyle: AnimationStyle(duration: SereneMotion.short, reverseDuration: SereneMotion.leaveFor(SereneMotion.short)),
  );
}

/// How long a message stays: 4 s, or 7 s when it has an action.
const Duration kSereneMessageShort = Duration(seconds: 4);
const Duration kSereneMessageLong = Duration(seconds: 7);

/// The [SnackBar] [showSereneMessage] shows, for callers that need the bar itself.
SnackBar sereneMessageBar(BuildContext context, Object message, {String? action, VoidCallback? onAction, Duration? duration}) {
  final chrome = SereneChromeInset.of(context);
  final hasAction = action != null;
  if (isDesktop) {
    final free = MediaQuery.sizeOf(context).width - px(420);
    return SnackBar(
      content: Text(sereneMessageText(message), maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.cell),
      action: hasAction ? SnackBarAction(label: action, textColor: SereneColors.amber, onPressed: onAction ?? () {}) : null,
      persist: false,
      backgroundColor: PcColors.flyout,
      elevation: 0,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: PcRadius.flyout, side: BorderSide(color: PcColors.edge, width: px(1))),
      padding: EdgeInsets.fromLTRB(px(16), px(hasAction ? 2 : 12), px(hasAction ? 6 : 16), px(hasAction ? 2 : 12)),
      margin: EdgeInsets.fromLTRB(free / 2, 0, free / 2, px(16) + SereneFit.playerBar),
      duration: duration ?? (hasAction ? kSereneMessageLong : kSereneMessageShort),
    );
  }
  final side = ((MediaQuery.sizeOf(context).width - 520) / 2).clamp(dp(40), double.infinity);
  return SnackBar(
    content: Text(
      sereneMessageText(message),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: hasAction ? TextAlign.start : TextAlign.center,
      style: SereneType.row.copyWith(color: SereneColors.ink),
    ),
    action: hasAction ? SnackBarAction(label: action, textColor: SereneColors.ink, onPressed: onAction ?? () {}) : null,
    // With an action Flutter would otherwise keep the bar until it is swiped away.
    persist: false,
    backgroundColor: SereneColors.menuPill,
    elevation: 0,
    behavior: SnackBarBehavior.floating,
    shape: const StadiumBorder(),
    padding: EdgeInsets.fromLTRB(dp(44), dp(hasAction ? 4 : 16), dp(hasAction ? 24 : 44), dp(hasAction ? 4 : 16)),
    margin: EdgeInsets.fromLTRB(side, 0, side, dp(30) + chrome + SereneFit.playerBar),
    duration: duration ?? (hasAction ? kSereneMessageLong : kSereneMessageShort),
  );
}

/// Turns anything (a string, an exception from the core) into one plain line:
/// drops "AnyhowException(...)" / "Exception:" wrappers, stack traces and
/// everything after the first line break.
String sereneMessageText(Object message) {
  var s = message.toString().trim();
  for (final cut in const ['\nStack backtrace', 'Stack backtrace', '\n']) {
    final i = s.indexOf(cut);
    if (i > 0) s = s.substring(0, i);
  }
  final wrapper = RegExp(r'(AnyhowException|PanicException|FrbException|[A-Za-z]*Exception|[A-Za-z]*Error)\(');
  var m = wrapper.firstMatch(s);
  while (m != null) {
    s = s.replaceRange(m.start, m.end, '');
    if (s.endsWith(')')) s = s.substring(0, s.length - 1);
    m = wrapper.firstMatch(s);
  }
  s = s.replaceAll(RegExp(r'\b(Exception|Error): '), '').trim();
  if (s.isEmpty) return 'Something went wrong';
  return s[0].toUpperCase() + s.substring(1);
}

/// For a page shell that draws its own floating mini player and nav (not
/// [SereneScaffold], which handles this itself): wrap it to say how far that chrome
/// reaches up from the bottom, so [showSereneMessage] pills sit above it.
class SereneChromeInset extends InheritedWidget {
  const SereneChromeInset({super.key, required this.height, required super.child});
  final double height;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SereneChromeInset>()?.height ?? 0;

  @override
  bool updateShouldNotify(SereneChromeInset old) => old.height != height;
}

import 'package:flutter/material.dart';

import '../tokens.dart';

/// Short message pop-up (fix #13): a small pill at the bottom of the screen,
/// menu-pill fill, 30 px ink text, at most two lines, clear of the mini player and
/// nav when the page has them. Never shows a raw core error: [message] goes through
/// [sereneMessageText] first, so passing an exception is safe.
void showSereneMessage(BuildContext context, Object message, {Duration duration = const Duration(seconds: 3)}) {
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(sereneMessageBar(context, message, duration: duration));
}

/// The [SnackBar] [showSereneMessage] shows, for callers that need the bar itself.
SnackBar sereneMessageBar(BuildContext context, Object message, {Duration duration = const Duration(seconds: 3)}) {
  final chrome = SereneChromeInset.of(context);
  return SnackBar(
    content: Text(
      sereneMessageText(message),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: SereneType.row.px(30).copyWith(color: SereneColors.ink),
    ),
    backgroundColor: SereneColors.menuPill,
    elevation: 0,
    behavior: SnackBarBehavior.floating,
    shape: const StadiumBorder(),
    padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(28)),
    margin: EdgeInsets.fromLTRB(dp(40), 0, dp(40), dp(30) + chrome),
    duration: duration,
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

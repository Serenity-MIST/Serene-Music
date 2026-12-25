import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/design.dart';
import '../../diagnostics/app_log.dart';
import '../../diagnostics/slow_watch.dart';
import '../desktop/desktop.dart';
import 'device_links.dart';

/// The app-wide wrapper for `MaterialApp.builder`: fit to the phone, the launch gate,
/// and the sign-in message inside both. The messenger sits BELOW [SereneFit] (so its
/// sizes scale like the rest of the app) and INSIDE [SereneLaunchGate] (so the bloom
/// covers it and it waits for the bloom to finish).
Widget wrapSignInLinkApp({
  required Widget child,
  void Function(WidgetRef ref)? onSignedIn,
  Stream<String>? results,
  bool? gateEnabled,
}) => SereneLiteMotion(
  onSlow: () => AppLog.line('app', 'this device draws slowly: animations are off until the app restarts'),
  onTimings: SlowWatch.instance.frames,
  child: NotificationListener<ScrollUpdateNotification>(
    onNotification: (_) {
      SlowWatch.instance.scrolling();
      return false;
    },
    child: _fit(
      SereneLaunchGate(
        enabled: gateEnabled,
        child: SignInLinkMessenger(
          onSignedIn: onSignedIn,
          results: results,
          child: child,
        ),
      ),
    ),
  ),
);

Widget _fit(Widget child) => isDesktop ? SereneFit.desktop(child: child) : SereneFit(child: child);

/// Always mounted (sits above every tab): says what happened to a serene://auth
/// sign-in link, whatever tab is open and however the app was started.
///
/// It draws its own pill instead of using `showSereneMessage`: the tab roots have no
/// Scaffold, and a SnackBar with no Scaffold to show it just waits in the
/// ScaffoldMessenger queue, so the message never appeared. The pill looks like
/// `showSereneMessage`'s, sits above the mini player and the nav, and starts only once
/// the launch bloom (boot or gate) has left the screen, so it is never hidden under it.
///
/// It listens to the raw link stream, not a Riverpod provider, so two equal
/// results in a row (the same expired link tried twice) both get through.
class SignInLinkMessenger extends ConsumerStatefulWidget {
  const SignInLinkMessenger({
    super.key,
    required this.child,
    this.results,
    this.onSignedIn,
  });

  final Widget child;

  /// Runs after a link signs the person in (the app refreshes the account).
  final void Function(WidgetRef ref)? onSignedIn;

  /// Replaces the real link results (tests).
  final Stream<String>? results;

  @override
  ConsumerState<SignInLinkMessenger> createState() => _MessengerState();
}

class _MessengerState extends ConsumerState<SignInLinkMessenger> {
  StreamSubscription<String>? _sub;
  Timer? _hideTimer;
  Timer? _removeTimer;
  String? _waiting; // delivered, not yet on screen (the bloom is still up)
  String? _text; // the pill that is built
  ({String label, void Function() run})? _waitingAction;
  ({String label, void Function() run})? _action; // the pill's button
  bool _visible = false; // fade target
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _sub = (widget.results ?? signInLinkResults).listen((_) => _deliver());
    // A result that finished before this widget listened (cold start).
    WidgetsBinding.instance.addPostFrameCallback((_) => _deliver());
  }

  void _deliver() {
    if (!mounted) return;
    final r = takeSignInLinkResult();
    if (r == null) return;
    _waitingAction = takeAppMessageAction();
    appLog('sign-in link message shown: $r');
    if (r == 'signedIn') {
      AppLog.line('auth', 'signed in, sync starting');
      try {
        widget.onSignedIn?.call(ref);
      } catch (e) {
        appLog('refresh after sign-in failed: $e');
      }
      _waiting = "You're signed in.";
    } else {
      _waiting = sereneMessageText(r);
    }
    _tryShow();
  }

  /// Shows the waiting message once nothing of the launch bloom is on screen.
  void _tryShow() {
    if (!mounted || _waiting == null) return;
    if (_launchCovers()) {
      if (_polling) return;
      _polling = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _polling = false;
        _tryShow();
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    final text = _waiting!;
    _waiting = null;
    _hideTimer?.cancel();
    _removeTimer?.cancel();
    setState(() {
      _action = _waitingAction;
      _text = sereneMessageText(text);
      _visible = false;
    });
    // One frame at 0, then fade in.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _text != null) setState(() => _visible = true);
    });
    _hideTimer = Timer(_action == null ? kSereneMessageShort : kSereneMessageLong, _hide);
  }

  void _hide() {
    _hideTimer?.cancel();
    if (!mounted || _text == null) return;
    setState(() => _visible = false);
    _removeTimer = Timer(SereneMotion.leaveFor(SereneMotion.short), () {
      if (mounted) setState(() => _text = null);
    });
  }

  /// True while a launch bloom (the boot overlay or the gate's) is still drawn over
  /// this widget: a [SereneLaunch] in a sibling of one of the Stacks above us.
  bool _launchCovers() {
    var covered = false;
    Element branch = context as Element;
    context.visitAncestorElements((e) {
      if (e.widget is Stack) {
        e.visitChildren((c) {
          if (c != branch && _hasLaunch(c, 0)) covered = true;
        });
      }
      branch = e;
      return !covered;
    });
    return covered;
  }

  static bool _hasLaunch(Element e, int depth) {
    if (e.widget is SereneLaunch) return true;
    if (depth > 30) return false;
    var found = false;
    e.visitChildren((c) {
      if (!found && _hasLaunch(c, depth + 1)) found = true;
    });
    return found;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _hideTimer?.cancel();
    _removeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    final mq = MediaQuery.of(context);
    // Above the nav and the mini player (the shell draws both; a page without a
    // mini player just gets a little more room).
    final system = mq.viewPadding.bottom;
    final chrome =
        (system > dp(50) ? system : dp(50)) +
        SereneSpace.navH +
        dp(40) +
        SereneSpace.miniPlayerH;
    final reduced = SereneMotion.reduced(context);
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        // Same tree shape with or without the pill, so the app is never rebuilt.
        Positioned.fill(child: widget.child),
        if (text != null)
          Positioned(
            left: dp(40),
            right: dp(40),
            bottom: dp(30) + chrome,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: AnimatedOpacity(
                    opacity: _visible ? 1 : 0,
                    duration: reduced
                        ? Duration.zero
                        : (_visible
                              ? SereneMotion.short
                              : SereneMotion.leaveFor(SereneMotion.short)),
                    curve: _visible ? SereneMotion.enter : SereneMotion.leave,
                    child: Semantics(
                      liveRegion: true,
                      container: true,
                      child: Material(
                        color: SereneColors.menuPill,
                        shape: const StadiumBorder(),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _hide,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              dp(44),
                              dp(16),
                              dp(44),
                              dp(16),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    text,
                                    key: const Key('sign-in-message'),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: _action == null ? TextAlign.center : TextAlign.start,
                                    style: SereneType.row.copyWith(color: SereneColors.ink),
                                  ),
                                ),
                                if (_action case final action?)
                                  Semantics(
                                    button: true,
                                    child: GestureDetector(
                                      key: const Key('app-message-action'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        _hide();
                                        action.run();
                                      },
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(minHeight: SereneFit.minTapOf(context)),
                                        child: Padding(
                                          padding: EdgeInsets.only(left: dp(40)),
                                          child: Center(
                                            widthFactor: 1,
                                            child: Text(action.label, style: SereneType.row.copyWith(color: SereneColors.amber)),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Small shared pieces for the Settings and Profile pages.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' show friendlyError;
import '../../../design/design.dart';

/// A page with the Serene frame, a back-button header and a scrolling list.
/// Settings pages drop the nav and mini player.
class YouPage extends StatelessWidget {
  const YouPage({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.onBack,
    this.actions = const [],
    this.tint,
  });
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final VoidCallback? onBack;
  final List<Widget> actions;
  final Color? tint;

  @override
  Widget build(BuildContext context) => SereneScaffold(
    tint: tint ?? SereneColors.ground,
    body: Column(
      children: [
        SizedBox(height: dp(30)),
        PageHeader(
          title: title,
          onBack: onBack ?? () => Navigator.of(context).maybePop(),
          actions: actions,
        ),
        if (subtitle != null)
          Padding(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(12), SereneSpace.gutter, 0),
            child: Align(alignment: Alignment.centerLeft, child: Text(subtitle!, style: SereneType.meta)),
          ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(24), SereneSpace.gutter, dp(120)),
            children: [for (var i = 0; i < children.length; i++) StaggerIn(index: i, child: children[i])],
          ),
        ),
      ],
    ),
  );
}

/// Opens [page] with the settings-video motion. Settings pages go over the whole
/// app (root navigator), so the nav and mini player drop away; Stats and Recap
/// pass [inTab] and keep them, as on board 03.
Future<T?> pushYou<T>(BuildContext context, Widget page, {bool inTab = false}) =>
    Navigator.of(context, rootNavigator: !inTab).push<T>(YouRoute<T>(page));

/// Settings video page move: forward, the new page slides in from the right
/// (0.7 s expo out) while the old one eases 200 px left and darkens to 50 %;
/// back, the page slides out right (0.4 s power3 in) and the old one returns.
class YouRoute<T> extends PageRoute<T> {
  YouRoute(this.page, {super.settings});
  final Widget page;

  @override
  Duration get transitionDuration => SereneMotion.arriveLong;
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 400);
  @override
  bool get opaque => true;
  @override
  bool get maintainState => true;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => page;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      youCovered(context, secondaryAnimation, youEnter(animation, child));

  /// The page below (the app shell, a plain route) gets the same ease-left-and-darken.
  @override
  DelegatedTransitionBuilder? get delegatedTransition => _delegated;

  static Widget? _delegated(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, bool allowSnapshotting, Widget? child) =>
      youCovered(context, secondaryAnimation, child ?? const SizedBox.shrink());
}

/// The incoming page: in from the right on push, out to the right on pop.
Widget youEnter(Animation<double> animation, Widget child) => AnimatedBuilder(
  animation: animation,
  child: child,
  builder: (context, child) {
    final reversing = animation.status == AnimationStatus.reverse;
    final t = reversing ? SereneMotion.power3In.transform(animation.value) : SereneMotion.expoOut.transform(animation.value);
    final w = MediaQuery.sizeOf(context).width;
    return Transform.translate(offset: Offset((1 - t) * w, 0), child: child);
  },
);

/// The covered page: 200 px left and a 50 % shade, eased with expo out.
Widget youCovered(BuildContext context, Animation<double> secondary, Widget child) => AnimatedBuilder(
  animation: secondary,
  child: child,
  builder: (context, child) {
    final v = secondary.value;
    if (v == 0) return child!;
    final t = SereneMotion.expoOut.transform(v);
    return Transform.translate(
      offset: Offset(-dp(200) * t, 0),
      child: Stack(fit: StackFit.passthrough, children: [
        child!,
        Positioned.fill(child: IgnorePointer(child: ColoredBox(color: SereneColors.shadow.withValues(alpha: 0.5 * t)))),
      ]),
    );
  },
);

/// Arrival used by every list on these pages: fades in and slides from
/// [offset] (mockup px), 0.6 s expo out, after [delay] + [index] x 60 ms.
class StaggerIn extends StatefulWidget {
  const StaggerIn({super.key, required this.index, required this.child, this.delay = const Duration(milliseconds: 350), this.offset = const Offset(120, 0)});
  final int index;
  final Widget child;
  final Duration delay;
  final Offset offset;

  /// Tests and screenshots turn arrivals off so the first frame is final.
  static bool enabled = true;

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn> with SingleTickerProviderStateMixin {
  // One controller covers the wait and the 0.6 s arrival (no timers, so tests stay clean).
  late final Duration _wait = widget.delay + SereneMotion.stagger * widget.index.clamp(0, 12);
  late final AnimationController _c = AnimationController(vsync: this, duration: _wait + SereneMotion.arrive, value: StaggerIn.enabled ? 0 : 1);
  late final double _start = _wait.inMicroseconds / (_wait + SereneMotion.arrive).inMicroseconds;

  @override
  void initState() {
    super.initState();
    if (StaggerIn.enabled) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) {
      if (_c.value == 1) return child!;
      final t = Interval(_start, 1, curve: SereneMotion.expoOut).transform(_c.value);
      return Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(dp(widget.offset.dx) * (1 - t), dp(widget.offset.dy) * (1 - t)), child: child),
      );
    },
  );
}

/// Shows a loading skeleton, an error with retry, or [data].
Widget asyncBody<T>(
  AsyncValue<T> v,
  Widget Function(T) data, {
  VoidCallback? onRetry,
  Widget? loading,
}) => v.when(
  data: data,
  // Inline rows, not the whole-page LoadingSkeleton (it is page-wide and overflows inside a list).
  loading: () => loading ?? const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
  error: (e, _) => ErrorState(title: 'Could not load this', message: plainError(e), onRetry: onRetry),
);

/// Short message pop-up: the design system's pill, which also strips raw core
/// wrappers from whatever it is given.
void toast(BuildContext context, String message) => showSereneMessage(context, message.contains('AnyhowException') ? plainError(message) : message);

/// Runs [job], reports a failure as a message, returns true if it worked.
Future<bool> guarded(BuildContext context, Future<void> Function() job, {String? done}) async {
  try {
    await job();
    if (done != null && context.mounted) toast(context, done);
    return true;
  } catch (e) {
    if (context.mounted) toast(context, plainError(e));
    return false;
  }
}

/// The core's own plain-words function (`friendlyError`); tests swap it because
/// the bridge isn't loaded there.
String Function(String raw) friendlyErrorHook = (raw) => friendlyError(raw: raw);

/// A core error in plain words: the core's `friendlyError` first. Dart `Error`s
/// (bugs) and a failing `friendlyError` fall back to [fallbackPlainError].
String plainError(Object e) {
  if (e is Error) return fallbackPlainError(e);
  try {
    final m = friendlyErrorHook(e.toString()).trim();
    if (m.isNotEmpty) return m;
  } catch (_) {
    // Bridge not loaded (tests) or the call failed: use the local wording.
  }
  return fallbackPlainError(e);
}

/// The local wording, used only as a fallback. Core errors arrive as "AnyhowException(message, then a
/// backtrace)"; never show that raw. Known cases get a sentence, the rest the first line.
String fallbackPlainError(Object e) {
  // Programming errors (StateError, TypeError…) mean nothing to a listener.
  if (e is Error) return 'Something went wrong. Try again.';
  var m = e.toString();
  final open = m.indexOf('(');
  if (m.startsWith('AnyhowException') && open >= 0) m = m.substring(open + 1);
  m = m.split('\n').first.trim();
  if (m.endsWith(')') && !m.contains('(')) m = m.substring(0, m.length - 1);
  final low = m.toLowerCase();
  if (low.contains('not set up') || low.contains('not configured')) return "Sync isn't ready on this phone yet.";
  if (low.contains('signed out') || low.contains('not signed in') || low.contains('no session')) return 'Sign in first.';
  if (low.contains('invalid login') || low.contains('invalid credentials')) return "That email and password don't match.";
  if (low.contains('network') || low.contains('timed out') || low.contains('timeout') || low.contains('connect') || low.contains('dns')) return "No connection. Try again when you're online.";
  if (low.contains('rate limit') || low.contains('too many')) return 'Too many tries. Wait a minute and try again.';
  if (m.isEmpty || m.length > 140 || low.contains('panicked') || low.contains('exception')) return 'Something went wrong. Try again.';
  return m[0].toUpperCase() + m.substring(1) + (m.endsWith('.') ? '' : '.');
}

String formatBytes(num bytes) {
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1000 && i < u.length - 1) {
    v /= 1000;
    i++;
  }
  return i == 0 ? '${v.round()} B' : '${v.toStringAsFixed(v >= 10 ? 0 : 1)} ${u[i]}';
}

String formatMb(int mb) => mb >= 1000 ? '${(mb / 1000).toStringAsFixed(mb % 1000 == 0 ? 0 : 1)} GB' : '$mb MB';

String formatDate(int ms) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day} ${m[d.month - 1]} ${d.year}';
}

String timeAgo(int ms, {DateTime? now}) {
  final diff = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  return '${diff.inDays} d ago';
}

/// Plain one-line note under a group.
class NoteLine extends StatelessWidget {
  const NoteLine(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(dp(44), dp(20), dp(44), 0),
    child: Text(text, style: SereneType.meta),
  );
}

/// Small outlined pill used inside rows (Edit, Update, Unhide).
class RowPill extends StatelessWidget {
  const RowPill(this.label, {super.key, this.onTap, this.amber = false});
  final String label;
  final VoidCallback? onTap;
  final bool amber;
  @override
  Widget build(BuildContext context) => SereneTag(label, tone: amber ? TagTone.amber : TagTone.outline, onTap: onTap);
}

/// Block with a title and a text field, for sheets and forms.
class FormField2 extends StatelessWidget {
  const FormField2({
    super.key,
    required this.controller,
    required this.hint,
    this.obscure = false,
    this.keyboard,
    this.onChanged,
  });
  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final TextInputType? keyboard;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext context) => Container(
    margin: EdgeInsets.only(bottom: dp(16)),
    padding: EdgeInsets.symmetric(horizontal: dp(44)),
    height: SereneSpace.pillH,
    decoration: BoxDecoration(color: SereneColors.field, borderRadius: SereneRadii.pill),
    alignment: Alignment.centerLeft,
    child: TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboard,
      onChanged: onChanged,
      autocorrect: false,
      enableSuggestions: !obscure,
      style: SereneType.field,
      cursorColor: SereneColors.amber,
      decoration: InputDecoration(
        border: InputBorder.none,
        isCollapsed: true,
        hintText: hint,
        hintStyle: SereneType.field.copyWith(color: SereneColors.ink3),
      ),
    ),
  );
}

/// Gives a small tappable thing a touch target of at least 48 real dp (fix #18)
/// without changing how it is laid out or drawn: the hit area, and the box
/// that screen readers and the tap-size guideline see, grow around the child's
/// centre. With [onTap] it also owns the tap's accessibility node (a button, or
/// a switch when [toggled] is set); put a gesture detector with
/// `excludeFromSemantics: true` inside it. Without [onTap] it only widens where
/// touches land (sliders, buttons that carry their own semantics).
class MinTap extends SingleChildRenderObjectWidget {
  const MinTap({super.key, super.child, this.onTap, this.toggled});
  final VoidCallback? onTap;
  final bool? toggled;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMinTap(SereneFit.minTapOf(context), onTap, toggled);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderMinTap)
    ..minSize = SereneFit.minTapOf(context)
    ..onTap = onTap
    ..toggled = toggled;
}

class _RenderMinTap extends RenderProxyBox {
  _RenderMinTap(this._minSize, this._onTap, this._toggled);
  double _minSize;
  VoidCallback? _onTap;
  bool? _toggled;

  set minSize(double v) {
    if (v == _minSize) return;
    _minSize = v;
    markNeedsSemanticsUpdate();
  }

  set onTap(VoidCallback? v) {
    if ((v == null) != (_onTap == null)) markNeedsSemanticsUpdate();
    _onTap = v;
  }

  set toggled(bool? v) {
    if (v == _toggled) return;
    _toggled = v;
    markNeedsSemanticsUpdate();
  }

  Rect get _target => Rect.fromCenter(
    center: size.center(Offset.zero),
    width: size.width < _minSize ? _minSize : size.width,
    height: size.height < _minSize ? _minSize : size.height,
  );

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null || !_target.contains(position)) return false;
    // A touch in the extra margin reaches the child as if it hit the child's nearest edge.
    final p = Offset(
      position.dx.clamp(0.0, size.width > 0 ? size.width - 0.01 : 0.0),
      position.dy.clamp(0.0, size.height > 0 ? size.height - 0.01 : 0.0),
    );
    return c.hitTest(result, position: p);
  }

  @override
  Rect get semanticBounds => _onTap == null ? super.semanticBounds : _target;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    if (_onTap == null) return;
    config
      ..isSemanticBoundary = true
      ..isButton = _toggled == null
      ..onTap = _onTap;
    if (_toggled != null) config.isToggled = _toggled;
  }
}

/// A tappable row's minimum height (layout dp): the mockup's [px], or 48 real dp if that is more (fix #18).
/// Only phones narrower than the mockup's 400 dp grow rows; at 400 dp the mockup's own sizes stand.
double tapHeight(BuildContext context, double px) {
  if (SereneFit.scaleOf(context) >= 1) return dp(px);
  final min = SereneFit.minTapOf(context);
  return dp(px) > min ? dp(px) : min;
}

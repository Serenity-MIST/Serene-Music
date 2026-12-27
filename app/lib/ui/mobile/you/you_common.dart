/// Small shared pieces for the Settings and Profile pages.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' show friendlyError;
import '../../../design/design.dart';
import '../../../diagnostics/log_sender.dart' show LogSendFailure;
import '../browse/nav.dart' show pushOnDesktop;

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
    pushOnDesktop<T>(page) ?? Navigator.of(context, rootNavigator: !inTab).push<T>(YouRoute<T>(page));

/// Settings video page move: forward, the new page slides in from the right
/// (SereneMotion.medium, enter curve) while the old one eases 200 px left and darkens
/// to 50 %; back, the page slides out right (about 200 ms, leave curve) and the old one
/// returns. With "remove animations" the page only fades.
class YouRoute<T> extends PageRoute<T> {
  /// Named after its page, so the log says which one.
  YouRoute(this.page, {RouteSettings? settings})
      : super(settings: settings ?? RouteSettings(name: '${page.runtimeType}'));
  final Widget page;

  @override
  Duration get transitionDuration => SereneMotion.medium;
  @override
  Duration get reverseTransitionDuration => SereneMotion.leaveFor(SereneMotion.medium);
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
      SereneMotion.reduced(context) ? FadeTransition(opacity: animation, child: child) : youCovered(context, secondaryAnimation, youEnter(animation, child));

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
    final t = reversing ? SereneMotion.leave.transform(animation.value) : SereneMotion.enter.transform(animation.value);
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
    final t = SereneMotion.enter.transform(v);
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
/// [offset] (mockup px, 27 = 10 dp), SereneMotion.medium on the enter curve, after
/// [delay] + [index] x SereneMotion.stagger. With "remove animations" rows just appear.
///
/// In a scrolling page only the rows of the first screen arrive, once, as the page opens.
/// The moment the person scrolls, and for any row built later, everything is simply there:
/// a row further down must never keep the screen blank while it waits for its turn.
class StaggerIn extends StatefulWidget {
  const StaggerIn({super.key, required this.index, required this.child, this.delay = Duration.zero, this.offset = const Offset(0, 27)});
  final int index;
  final Widget child;
  final Duration delay;
  final Offset offset;

  /// Tests and screenshots turn arrivals off so the first frame is final.
  static bool enabled = true;

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

/// One page's arrival: under way until its first rows are in or the page has scrolled.
class _Arrival {
  static final _of = Expando<_Arrival>();
  static _Arrival forPage(ScrollableState page) => _of[page] ??= _Arrival();

  final Set<_StaggerInState> _rows = {};
  ScrollPosition? _position;
  bool over = false;

  void add(_StaggerInState row, ScrollPosition position) {
    if (_position != position) {
      _position?.removeListener(_scrolled);
      _position = position..addListener(_scrolled);
    }
    _rows.add(row);
  }

  /// [row] has arrived, or is gone.
  void remove(_StaggerInState row) {
    if (_rows.remove(row) && _rows.isEmpty) _end();
  }

  void _scrolled() {
    if (_position!.pixels != _position!.minScrollExtent) _end();
  }

  void _end() {
    over = true;
    _position?.removeListener(_scrolled);
    _position = null;
    for (final row in _rows.toList()) {
      row._c.value = 1;
    }
    _rows.clear();
  }
}

class _StaggerInState extends State<StaggerIn> with SingleTickerProviderStateMixin {
  // One controller covers the wait and the 0.6 s arrival (no timers, so tests stay clean).
  late final Duration _wait = widget.delay + SereneMotion.stagger * widget.index.clamp(0, 12);
  late final AnimationController _c = AnimationController(vsync: this, duration: _wait + SereneMotion.medium, value: StaggerIn.enabled ? 0 : 1);
  late final double _start = _wait.inMicroseconds / (_wait + SereneMotion.medium).inMicroseconds;

  _Arrival? _arrival;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isCompleted) return;
    final page = Scrollable.maybeOf(context);
    _arrival = page == null ? null : _Arrival.forPage(page);
    if (SereneMotion.reduced(context) || (_arrival?.over ?? false)) {
      _c.value = 1;
    } else if (!_c.isAnimating) {
      _arrival?.add(this, page!.position);
      _c.forward().whenComplete(() => _arrival?.remove(this));
    }
  }

  @override
  void dispose() {
    _arrival?.remove(this);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) {
      // Same widgets before and after the arrival, so a row keeps its state when it ends.
      final t = Interval(_start, 1, curve: SereneMotion.enter).transform(_c.value);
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
  skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
  data: data,
  // Inline rows, not the whole-page LoadingSkeleton (it is page-wide and overflows inside a list).
  loading: () => loading ?? const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
  error: (e, _) => ErrorState(title: 'Could not load this', message: plainError(e), onRetry: onRetry),
);

/// Segments for a [SereneSegmented<int>] from plain labels (value = position).
List<SereneSegment<int>> indexSegments(List<String> labels) => [for (var i = 0; i < labels.length; i++) SereneSegment(i, labels[i])];

/// A length in ms as a [Duration] for display (data, not motion).
Duration lengthFromMs(int ms) => Duration(microseconds: ms * 1000);

/// Taken before a slow job: a page's own `ref` can't be used any more once the
/// page is closed, and the lists still have to be read again then.
ProviderContainer providersOf(BuildContext context) => ProviderScope.containerOf(context, listen: false);

/// Runs [job], reports a failure as a message, returns true if it worked.
Future<bool> guarded(BuildContext context, Future<void> Function() job, {String? done}) async {
  try {
    await job();
    if (done != null && context.mounted) showSereneMessage(context, done);
    return true;
  } catch (e) {
    if (context.mounted) showSereneMessage(context, plainError(e));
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
  if (e is LogSendFailure) return e.message;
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
  if (low.contains('not set up') || low.contains('not configured')) return "Sync isn't ready on this $deviceWord yet.";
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

/// "0.6 GB" (not "600 MB"): data use is counted in gigabytes from 0.1 up.
/// All sizes are decimal (1 GB = 1,000,000,000 bytes), as the pickers write them.
String formatDataGb(num bytes) => bytes >= 1e8 ? '${(bytes / 1e9).toStringAsFixed(1)} GB' : formatBytes(bytes);

/// A limit the user picked, in decimal MB (4300 -> "4.3 GB", 512 -> "512 MB").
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
    padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, SereneSizes.gutter), SereneFit.realDp(context, SereneSizes.gapGroup), SereneFit.realDp(context, SereneSizes.gutter), 0),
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
    margin: EdgeInsets.only(bottom: SereneFit.realDp(context, SereneSizes.gapInside)),
    padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, SereneSizes.gutter)),
    // 48 real dp: the field is its own touch target.
    height: SereneFit.realDp(context, SereneSizes.searchField),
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
  const MinTap({super.key, super.child, this.onTap, this.toggled, this.reach = EdgeInsets.zero});
  final VoidCallback? onTap;
  final bool? toggled;

  /// Extra touch area (layout dp) on each side of the child, on top of the 48 dp
  /// minimum. Lets a row of tight neighbours split the gaps between them (fix #21).
  final EdgeInsets reach;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMinTap(SereneFit.minTapOf(context), onTap, toggled, reach);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderMinTap)
    ..minSize = SereneFit.minTapOf(context)
    ..onTap = onTap
    ..toggled = toggled
    ..reach = reach;
}

class _RenderMinTap extends RenderProxyBox {
  _RenderMinTap(this._minSize, this._onTap, this._toggled, this._reach);
  double _minSize;
  EdgeInsets _reach;

  set reach(EdgeInsets v) {
    if (v == _reach) return;
    _reach = v;
    markNeedsSemanticsUpdate();
  }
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

  Rect get _target {
    final r = _reach.inflateRect(Offset.zero & size);
    return Rect.fromCenter(
      center: r.center,
      width: r.width < _minSize ? _minSize : r.width,
      height: r.height < _minSize ? _minSize : r.height,
    );
  }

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

/// Lets touches just outside this box (by [slop], layout dp) reach its children
/// without changing its size or look. A tap in the slop is moved to the nearest
/// point inside, so the [MinTap]s inside decide who owns it. Needed where the
/// parent row is only as tall as its pills or circles (fix #21). Keep [slop] no
/// bigger than the empty space around the row.
class TapZone extends SingleChildRenderObjectWidget {
  const TapZone({super.key, super.child, required this.slop});
  final EdgeInsets slop;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapZone(slop);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderTapZone).slop = slop;
}

class _RenderTapZone extends RenderProxyBox {
  _RenderTapZone(this.slop);
  EdgeInsets slop;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null || !slop.inflateRect(Offset.zero & size).contains(position)) return false;
    final p = Offset(
      position.dx.clamp(0.0, size.width > 0 ? size.width - 0.01 : 0.0),
      position.dy.clamp(0.0, size.height > 0 ? size.height - 0.01 : 0.0),
    );
    return c.hitTest(result, position: p);
  }
}

/// A tappable row's minimum height (layout dp): the mockup's [px], or 48 real dp if that is more (fix #18).
/// Only phones narrower than the mockup's 400 dp grow rows; at 400 dp the mockup's own sizes stand.
double tapHeight(BuildContext context, double px) {
  if (SereneFit.scaleOf(context) >= 1) return dp(px);
  final min = SereneFit.minTapOf(context);
  return dp(px) > min ? dp(px) : min;
}

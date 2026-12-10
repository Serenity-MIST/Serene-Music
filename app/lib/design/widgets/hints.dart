/// First-time tutorial hints (D1): a soft dim with a spotlight round the REAL button, an
/// amber ring, and a small bubble that says what it does. Each hint shows the first time
/// its screen opens and never again; "Skip all tips" turns them all off.
///
/// Wrap a real widget once: `SereneHintTarget(id: 'np.more', text: '...', child: button)`.
/// It adds no size, no padding and changes nothing visible until its hint shows.
///
/// Nothing needs mounting: a target finds the root overlay itself. Hints wait for the
/// launch bloom ([SereneBoot.finished]) and for any hold ([SereneHints.hold], used by the
/// first-run steps), and are checked about 700 ms after the screen settles.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/bridge/generated/settings_api.dart' as core;
import '../fit.dart';
import '../launch.dart';
import '../tokens.dart';
import 'buttons.dart';

// ---------------------------------------------------------------------------
// Store
// ---------------------------------------------------------------------------

/// Where "which hints were seen" lives.
abstract class SereneHintStore {
  /// Ids already shown.
  Future<Set<String>> seen();

  /// Remember that [id] was shown.
  Future<void> markSeen(String id);

  /// Take [id] back out of the seen list (a hint closed because its target was disabled).
  Future<void> unmarkSeen(String id);

  /// True when the user chose "Skip all tips" (or the store cannot be read).
  Future<bool> allOff();

  /// Turn every hint off.
  Future<void> skipAll();

  /// Forget everything: all hints may show again.
  Future<void> resetAll();
}

/// In memory, for tests.
class MemoryHintStore implements SereneHintStore {
  MemoryHintStore({Set<String>? seen, this._off = false}) : _seen = {...?seen};
  final Set<String> _seen;
  bool _off;

  @override
  Future<Set<String>> seen() async => {..._seen};
  @override
  Future<void> markSeen(String id) async => _seen.add(id);
  @override
  Future<void> unmarkSeen(String id) async => _seen.remove(id);
  @override
  Future<bool> allOff() async => _off;
  @override
  Future<void> skipAll() async => _off = true;
  @override
  Future<void> resetAll() async {
    _seen.clear();
    _off = false;
  }
}

/// The Rust core's DEVICE-only settings (never synced): `hints.seen` is a JSON list of
/// ids, `hints.off` is JSON `true`. Any core error means "all off": it never crashes and
/// never nags.
class CoreHintStore implements SereneHintStore {
  CoreHintStore({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String valueJson)? write,
  })  : _read = read ?? ((k) => core.getDeviceSetting(key: k)),
        _write = write ?? ((k, v) => core.setDeviceSetting(key: k, valueJson: v));

  static const seenKey = 'hints.seen';
  static const offKey = 'hints.off';

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String valueJson) _write;
  bool _failed = false;
  Future<void> _queue = Future<void>.value(); // writes one after another

  @override
  Future<Set<String>> seen() async {
    try {
      final raw = await _read(seenKey);
      if (raw == null) return {};
      final v = jsonDecode(raw);
      return v is List ? {for (final e in v) if (e is String) e} : {};
    } catch (_) {
      _failed = true;
      return {};
    }
  }

  @override
  Future<void> markSeen(String id) => _enqueue(() async {
        final all = await seen();
        if (_failed) return;
        all.add(id);
        await _write(seenKey, jsonEncode(all.toList()..sort()));
      });

  @override
  Future<void> unmarkSeen(String id) => _enqueue(() async {
        final all = await seen();
        if (_failed) return;
        if (all.remove(id)) await _write(seenKey, jsonEncode(all.toList()..sort()));
      });

  @override
  Future<bool> allOff() async {
    if (_failed) return true;
    try {
      final raw = await _read(offKey);
      return raw != null && jsonDecode(raw) == true;
    } catch (_) {
      _failed = true;
      return true;
    }
  }

  @override
  Future<void> skipAll() => _enqueue(() => _write(offKey, jsonEncode(true)));

  @override
  Future<void> resetAll() => _enqueue(() async {
        await _write(seenKey, jsonEncode(<String>[]));
        await _write(offKey, jsonEncode(false));
        _failed = false;
      });

  Future<void> _enqueue(Future<void> Function() job) {
    final next = _queue.then((_) async {
      try {
        await job();
      } catch (_) {
        _failed = true; // a core error: behave as all off, never throw
      }
    });
    _queue = next;
    return next;
  }
}

// ---------------------------------------------------------------------------
// Controller
// ---------------------------------------------------------------------------

/// Which side of the target the bubble goes.
enum HintSide { auto, above, below }

/// The one hint controller of the app (static: there is only one root overlay).
///
/// The store is a static setter (the design folder has no Riverpod): tests set
/// `SereneHints.store = MemoryHintStore()`.
class SereneHints {
  SereneHints._();

  /// Key of the bubble card while a hint is up (tests).
  static const bubbleKey = Key('serene-hint-bubble');

  /// Hints in a row on one screen open; the rest wait for next time.
  static const maxPerOpen = 3;

  /// Calm wait after a screen settles, before its first hint.
  static const settle = Duration(milliseconds: 700);

  /// Wait between one hint's "Got it" and the next.
  static const betweenHints = Duration(milliseconds: 350);

  static SereneHintStore _store = CoreHintStore();
  static SereneHintStore get store => _store;
  static set store(SereneHintStore s) {
    _store = s;
    _loaded = false;
    _loadFuture = null;
    _seen = {};
    _off = false;
    _streak = 0;
    _wake();
  }

  static final List<_HintTargetState> _targets = [];
  static final Set<String> _holds = {};
  static Set<String> _seen = {};
  static bool _off = false;
  static bool _loaded = false;
  static Future<void>? _loadFuture;
  static Timer? _timer;
  static _Showing? _showing;
  static int _streak = 0;
  static bool _listening = false;

  /// Stop hints from showing until [release] is called with the same [reason].
  static void hold(String reason) {
    _holds.add(reason);
    _timer?.cancel();
    _timer = null;
  }

  static void release(String reason) {
    if (_holds.remove(reason)) _wake();
  }

  /// Bring every hint back (a possible "Show tips again" setting).
  static Future<void> resetAll() async {
    try {
      await _store.resetAll();
    } catch (_) {}
    _seen = {};
    _off = false;
    _loaded = true;
    _streak = 0;
    _wake();
  }

  /// Tests only: back to a clean start.
  @visibleForTesting
  static void debugReset() {
    _timer?.cancel();
    _timer = null;
    _holds.clear();
    _showing = null;
    _targets.clear();
    _store = CoreHintStore();
    _seen = {};
    _off = false;
    _loaded = false;
    _loadFuture = null;
    _streak = 0;
  }

  /// Tests only: is a hint on screen?
  @visibleForTesting
  static bool get isShowing => _showing != null;

  static bool get _ready => SereneBoot.finished.value && _holds.isEmpty && !_off;

  static void _register(_HintTargetState t) {
    if (!_listening) {
      _listening = true;
      SereneBoot.finished.addListener(_wake);
    }
    _targets.add(t);
    // A new target means a new screen open: the per-screen count starts again.
    if (_streak >= maxPerOpen) _streak = 0;
    _wake();
  }

  /// [disabled]: the target was switched off (not just left the screen), so a hint that
  /// is up for it closes without counting as seen.
  static void _unregister(_HintTargetState t, {bool disabled = false}) {
    _targets.remove(t);
    if (_showing?.target == t) {
      if (disabled) {
        final id = t.widget.id;
        _seen.remove(id);
        if (_streak > 0) _streak--;
        unawaited(_store.unmarkSeen(id).catchError((Object _) {}));
        scheduleMicrotask(_dismiss); // we are inside a build: pop the route right after it
      } else {
        _dismiss();
      }
    }
    if (_targets.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// (Re)start the calm wait. Everything that can change what to show calls this.
  static void _wake([Duration? after]) {
    _timer?.cancel();
    _timer = null;
    if (_showing != null || _targets.isEmpty || _off || !_ready) return;
    _timer = Timer(after ?? settle, _tick);
  }

  static Future<void> _load() {
    return _loadFuture ??= () async {
      try {
        _off = await _store.allOff();
        if (!_off) _seen = await _store.seen();
      } catch (_) {
        _off = true; // the core failed: never nag
      }
      _loaded = true;
    }();
  }

  static Future<void> _tick() async {
    _timer = null;
    if (!_loaded) await _load();
    if (_off || !_ready || _showing != null || _targets.isEmpty) return;
    if (_streak >= maxPerOpen) return; // the rest wait for the next open
    _HintTargetState? pick;
    var anyUnseen = false;
    for (final t in List.of(_targets)) {
      if (_seen.contains(t.widget.id)) continue;
      anyUnseen = true;
      if (t._isVisible()) {
        pick = t; // the first visible one of an id wins; the id is then seen
        break;
      }
    }
    if (pick != null) {
      _present(pick);
    } else if (anyUnseen) {
      _wake(); // not visible yet (another tab, a covering route): look again calmly
    }
  }

  static void _present(_HintTargetState t) {
    final nav = Navigator.maybeOf(t.context, rootNavigator: true);
    final overlayBox = nav?.overlay?.context.findRenderObject();
    final box = t.context.findRenderObject();
    if (nav == null || overlayBox is! RenderBox || box is! RenderBox) return;
    final global = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    final rect = Rect.fromPoints(overlayBox.globalToLocal(global.topLeft), overlayBox.globalToLocal(global.bottomRight));

    final id = t.widget.id;
    _seen.add(id); // seen at once, even if the app is killed now
    _streak++;
    unawaited(_store.markSeen(id).catchError((Object _) {}));

    late final _HintRoute route;
    route = _HintRoute(
      target: rect,
      text: t.widget.text,
      side: t.widget.side,
      reduced: SereneMotion.reduced(t.context),
      onSkipAll: () {
        _off = true;
        unawaited(_store.skipAll().catchError((Object _) {}));
      },
      onGone: () {
        if (!identical(_showing?.route, route)) return;
        _showing = null;
        _wake(betweenHints); // does nothing after "Skip all tips"
      },
    );
    _showing = _Showing(t, route);
    nav.push<void>(route);
  }

  /// Close the hint on screen as "Got it" (it fades out first).
  static void _dismiss() {
    final s = _showing;
    if (s == null || s.closing) return;
    s.closing = true;
    final route = s.route;
    final nav = route.navigator;
    if (nav == null || !route.isActive) return;
    if (route.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(route);
    }
  }
}

class _Showing {
  _Showing(this.target, this.route);
  final _HintTargetState target;
  final _HintRoute route;
  bool closing = false;
}

/// The hint sits in the ROOT navigator's overlay as a see-through popup route, so system
/// Back closes it (as "Got it") before anything under it, and it covers every screen.
/// The route's own animation drives the fade, so Back fades it out too.
class _HintRoute extends PopupRoute<void> {
  _HintRoute({required this.target, required this.text, required this.side, required this.reduced, required this.onSkipAll, required this.onGone});
  final Rect target;
  final String text;
  final HintSide side;
  final bool reduced;
  final VoidCallback onSkipAll;
  final VoidCallback onGone;

  @override
  bool get barrierDismissible => false;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => reduced ? SereneMotion.fast : SereneMotion.short;
  @override
  Duration get reverseTransitionDuration => reduced ? SereneMotion.fast : SereneMotion.leaveFor(SereneMotion.short);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      _HintView(animation: animation, target: target, text: text, side: side, reduced: reduced, onSkipAll: onSkipAll);

  @override
  void dispose() {
    super.dispose();
    onGone();
  }
}

// ---------------------------------------------------------------------------
// Target
// ---------------------------------------------------------------------------

/// Wraps a real button or area so a first-time hint can point at it. Adds no size and no
/// padding; paints nothing. If the same [id] is on several widgets (every song row), only
/// the first visible one is used.
class SereneHintTarget extends StatefulWidget {
  const SereneHintTarget({super.key, required this.id, required this.text, required this.child, this.side = HintSide.auto, this.hitPoint = Alignment.center, this.enabled = true});
  final String id;

  /// When false the target does not register at all: its hint never shows and is never
  /// marked seen. Flipping to true registers it; flipping to false while its hint is up
  /// closes the hint without marking it seen.
  final bool enabled;
  final String text;
  final Widget child;
  final HintSide side;

  /// Where inside the target a tap must land for it to count as uncovered. The middle,
  /// unless the target is a ring or other shape with a hollow middle.
  final Alignment hitPoint;

  @override
  State<SereneHintTarget> createState() => _HintTargetState();
}

class _HintTargetState extends State<SereneHintTarget> {
  bool _tickers = true;
  bool _registered = false;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _addToHints();
  }

  @override
  void didUpdateWidget(SereneHintTarget old) {
    super.didUpdateWidget(old);
    if (widget.enabled && !_registered) {
      _addToHints();
    } else if (!widget.enabled && _registered) {
      _removeFromHints(disabled: true);
    }
  }

  @override
  void dispose() {
    _removeFromHints();
    super.dispose();
  }

  void _addToHints() {
    _registered = true;
    SereneHints._register(this);
  }

  void _removeFromHints({bool disabled = false}) {
    if (!_registered) return;
    _registered = false;
    SereneHints._unregister(this, disabled: disabled);
  }

  /// Laid out, fully on screen and not clipped, its tickers on (the screen is the one in
  /// front), and a tap at its centre would reach it (nothing covers it).
  bool _isVisible() {
    if (!mounted || !_tickers) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return false;
    if (box.debugNeedsLayout) return false;
    final overlay = Overlay.maybeOf(context, rootOverlay: true)?.context.findRenderObject();
    if (overlay is! RenderBox || !overlay.hasSize) return false;
    final view = MatrixUtils.transformRect(overlay.getTransformTo(null), Offset.zero & overlay.size);
    final rect = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
    const eps = 0.5;
    if (rect.left < view.left - eps || rect.top < view.top - eps || rect.right > view.right + eps || rect.bottom > view.bottom + eps) return false;
    // Scroll views and other clips: the whole target must be inside every clip above it.
    RenderObject child = box;
    for (var p = box.parent; p != null; child = p, p = p.parent) {
      final clip = p.describeApproximatePaintClip(child);
      if (clip == null) continue;
      final box2 = p is RenderBox ? p : null;
      if (box2 == null) continue;
      final g = MatrixUtils.transformRect(box2.getTransformTo(null), clip);
      if (rect.left < g.left - eps || rect.top < g.top - eps || rect.right > g.right + eps || rect.bottom > g.bottom + eps) return false;
    }
    Offset hitPointGlobal(Rect r) => r.center + Offset(widget.hitPoint.x * r.width / 2, widget.hitPoint.y * r.height / 2);
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, hitPointGlobal(rect), View.of(context).viewId);
    return result.path.any((e) => e.target == box);
  }

  @override
  Widget build(BuildContext context) {
    final on = TickerMode.valuesOf(context).enabled; // listens: a tab or route coming forward
    if (on != _tickers) {
      _tickers = on;
      SereneHints._wake();
    }
    return widget.child;
  }
}

// ---------------------------------------------------------------------------
// The hint itself
// ---------------------------------------------------------------------------

class _HintView extends StatefulWidget {
  const _HintView({required this.animation, required this.target, required this.text, required this.side, required this.reduced, required this.onSkipAll});
  final Animation<double> animation; // the route's: 0 to 1 in, back to 0 out
  final Rect target;
  final String text;
  final HintSide side;
  final bool reduced;
  final VoidCallback onSkipAll;

  @override
  State<_HintView> createState() => _HintViewState();
}

class _HintViewState extends State<_HintView> {
  late final CurvedAnimation _fade = CurvedAnimation(parent: widget.animation, curve: SereneMotion.enter, reverseCurve: SereneMotion.leave);

  static const _pointerW = 16.0;
  static const _pointerH = 8.0;
  static const _gap = 4.0; // between the ring and the pointer tip
  static const _pad = 8.0; // spotlight padding

  bool get _reduced => widget.reduced;

  /// "Got it": also what tapping the scrim, the spotlight or Back does.
  void dismiss({bool skipAll = false}) {
    if (skipAll) widget.onSkipAll();
    SereneHints._dismiss();
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final margin = SereneSpace.gutter;
    final spot = widget.target.inflate(_pad);
    final radius = (spot.shortestSide / 2).clamp(0.0, 24.0);
    final bubbleW = (SereneFit.realDp(context, 260)).clamp(0.0, size.width - 2 * margin);

    final rise = SereneFit.realDp(context, 8); // 8 real dp
    Widget anim(Widget child) => AnimatedBuilder(
          animation: _fade,
          child: child,
          builder: (context, child) => Opacity(
            opacity: _fade.value.clamp(0.0, 1.0),
            child: Transform.translate(offset: Offset(0, _reduced ? 0 : rise * (1 - _fade.value)), child: child),
          ),
        );

    return BlockSemantics(
      child: Stack(fit: StackFit.expand, children: [
        // The scrim takes every tap (spotlight included) and counts it as "Got it".
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: dismiss,
          child: FadeTransition(
            opacity: _fade,
            child: CustomPaint(painter: _ScrimPainter(spot, radius), size: Size.infinite),
          ),
        ),
        CustomMultiChildLayout(
          delegate: _BubbleLayout(
            spot: spot,
            side: widget.side,
            bubbleWidth: bubbleW,
            margin: margin,
            safe: mq.padding,
            pointerSize: const Size(_pointerW, _pointerH),
            gap: _gap,
          ),
          children: [
            LayoutId(id: _Slot.bubble, child: anim(_bubble(context))),
            LayoutId(id: _Slot.pointerDown, child: anim(const _Pointer(down: true))),
            LayoutId(id: _Slot.pointerUp, child: anim(const _Pointer(down: false))),
          ],
        ),
      ]),
    );
  }

  Widget _bubble(BuildContext context) {
    final r = SereneFit.realDp(context, 16);
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      liveRegion: true,
      explicitChildNodes: true,
      label: widget.text,
      child: Material(
        key: SereneHints.bubbleKey,
        color: SereneColors.surface2,
        borderRadius: SereneRadii.group,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(r, r, r, r / 2),
          // Only the words scroll (when they would not fit at all); the buttons stay put.
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Flexible(child: SingleChildScrollView(child: ExcludeSemantics(child: Text(widget.text, style: SereneType.row)))),
              SizedBox(height: r / 2),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: r / 2,
                children: [
                  Semantics(
                    label: 'Got it, close this tip',
                    excludeSemantics: true,
                    button: true,
                    onTap: dismiss,
                    child: SerenePillButton(label: 'Got it', small: true, onPressed: dismiss),
                  ),
                  Semantics(
                    label: 'Skip all tips',
                    excludeSemantics: true,
                    button: true,
                    onTap: () => dismiss(skipAll: true),
                    child: SereneTextButton('Skip all tips', onPressed: () => dismiss(skipAll: true)),
                  ),
                ],
              ),
            ]),
        ),
      ),
    );
  }
}

enum _Slot { bubble, pointerDown, pointerUp }

class _Pointer extends StatelessWidget {
  const _Pointer({required this.down});
  final bool down;
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _PointerPainter(down));
}

class _PointerPainter extends CustomPainter {
  _PointerPainter(this.down);
  final bool down;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(0, down ? 0 : size.height)
      ..lineTo(size.width, down ? 0 : size.height)
      ..lineTo(size.width / 2, down ? size.height : 0)
      ..close();
    canvas.drawPath(p, Paint()..color = SereneColors.surface2);
  }

  @override
  bool shouldRepaint(_PointerPainter old) => old.down != down;
}

/// About 55% ground colour everywhere except a rounded hole round the target, which has
/// a thin amber ring.
class _ScrimPainter extends CustomPainter {
  _ScrimPainter(this.hole, this.radius);
  final Rect hole;
  final double radius;
  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(hole, Radius.circular(radius));
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(rr);
    canvas.drawPath(path, Paint()..color = SereneColors.ground.withValues(alpha: 0.55));
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = SereneColors.amber,
    );
  }

  @override
  bool shouldRepaint(_ScrimPainter old) => old.hole != hole || old.radius != radius;
}

/// Puts the bubble above or below the spotlight, never off screen and never over it.
class _BubbleLayout extends MultiChildLayoutDelegate {
  _BubbleLayout({required this.spot, required this.side, required this.bubbleWidth, required this.margin, required this.safe, required this.pointerSize, required this.gap});
  final Rect spot;
  final HintSide side;
  final double bubbleWidth;
  final double margin;
  final EdgeInsets safe;
  final Size pointerSize;
  final double gap;

  @override
  void performLayout(Size size) {
    final reach = pointerSize.height + gap;
    final top = safe.top + margin / 2;
    final bottom = size.height - safe.bottom - margin / 2;
    final roomAbove = math.max(0.0, spot.top - reach - top);
    final roomBelow = math.max(0.0, bottom - (spot.bottom + reach));

    final bubble = layoutChild(
      _Slot.bubble,
      BoxConstraints(minWidth: bubbleWidth, maxWidth: bubbleWidth, maxHeight: math.max(roomAbove, roomBelow)),
    );
    final fitsAbove = bubble.height <= roomAbove + 0.01;
    final fitsBelow = bubble.height <= roomBelow + 0.01;
    final bool above;
    if (side == HintSide.above && fitsAbove) {
      above = true;
    } else if (side == HintSide.below && fitsBelow) {
      above = false;
    } else if (fitsAbove && fitsBelow) {
      above = roomAbove > roomBelow;
    } else if (fitsAbove) {
      above = true;
    } else if (fitsBelow) {
      above = false;
    } else {
      above = roomAbove > roomBelow;
    }

    final x = (spot.center.dx - bubble.width / 2).clamp(margin, math.max(margin, size.width - margin - bubble.width)).toDouble();
    final y = above ? spot.top - reach - bubble.height : spot.bottom + reach;
    positionChild(_Slot.bubble, Offset(x, y));

    layoutChild(_Slot.pointerDown, BoxConstraints.tight(above ? pointerSize : Size.zero));
    layoutChild(_Slot.pointerUp, BoxConstraints.tight(above ? Size.zero : pointerSize));
    final px = spot.center.dx.clamp(x + 24 + pointerSize.width / 2, math.max(x + 24 + pointerSize.width / 2, x + bubble.width - 24 - pointerSize.width / 2)) - pointerSize.width / 2;
    positionChild(_Slot.pointerDown, Offset(px, above ? y + bubble.height : 0));
    positionChild(_Slot.pointerUp, Offset(px, above ? 0 : y - pointerSize.height));
  }

  @override
  bool shouldRelayout(_BubbleLayout old) =>
      old.spot != spot || old.side != side || old.bubbleWidth != bubbleWidth || old.margin != margin || old.safe != safe;
}

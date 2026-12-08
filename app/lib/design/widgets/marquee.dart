import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../fit.dart';
import '../tokens.dart';
import 'dialog.dart';

/// A one-line name that scrolls when it is too long (design/MOTION.md section 10,
/// #155 to #157). Used for names that must show in full: Now Playing, the mini player,
/// the playing song's row and page header titles. Dense rows use a plain ellipsis.
///
/// * It scrolls only when the text really overflows; short text is a plain `Text`.
/// * It waits 1.8 s, scrolls at 30 dp/s (real dp), pauses 1 s, and goes again, with a
///   40 dp gap between the end of the title and its start coming round.
/// * Soft faded edges: the right edge always fades while it is cut off; the left edge
///   fades in once the text has moved.
/// * Any number of marquees may scroll at once, each on its own; **all stop while any
///   finger is on the screen**, then carry on.
/// * Long-press shows the full title in a small centred dialog (#157). With
///   `scroll: false` the text is a plain ellipsis, and it keeps the long-press.
/// * With "remove animations" it never scrolls: a plain ellipsis, still long-pressable.
///
/// ```dart
/// SereneMarquee('A very long song title that cannot fit', style: SereneType.title)
/// ```
class SereneMarquee extends StatefulWidget {
  const SereneMarquee(this.text, {super.key, this.style, this.textAlign = TextAlign.start, this.scroll = true, this.longPressShowsFull = true, this.active = true});
  final String text;

  /// Merged over the ambient `DefaultTextStyle`.
  final TextStyle? style;

  /// How a title that fits is aligned. A scrolling title always starts at the left.
  final TextAlign textAlign;

  /// False: never scroll, just end in "…".
  final bool scroll;

  /// Long-press opens the full title when it is cut off (default).
  final bool longPressShowsFull;

  /// False: rest at the start (right edge still faded), with no ticker, no timer and no
  /// frames, for a paused song. Going false mid-scroll eases back to the start first
  /// (a jump with "remove animations"). Going true waits [firstWait], then scrolls.
  final bool active;

  /// Wait before the first scroll, pause between scrolls, speed and gap (#155).
  static const Duration firstWait = Duration(milliseconds: 1800);
  static const Duration endPause = Duration(milliseconds: 1000);
  static const double speed = 30; // real dp per second
  static const double gap = 40; // real dp

  /// How many marquees are scrolling right now.
  @visibleForTesting
  static int get scrollingCount => _MarqueeCoordinator.scrollingCount;

  /// Forgets all state (tests).
  @visibleForTesting
  static void resetForTest() => _MarqueeCoordinator.reset();

  @override
  State<SereneMarquee> createState() => _SereneMarqueeState();
}

/// Tracks touches. Any number of marquees may scroll at once; all of them pause while a
/// pointer is down and carry on when it lifts.
class _MarqueeCoordinator {
  static final Set<int> _pointers = {};
  static final Set<_SereneMarqueeState> _live = {};
  static final List<_SereneMarqueeState> _waiting = [];
  static bool _routed = false;

  static int get scrollingCount => _live.where((s) => s._scrolling).length;
  static bool get touching => _pointers.isNotEmpty;

  static void join(_SereneMarqueeState s) {
    _live.add(s);
    if (!_routed) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_route);
      _routed = true;
    }
  }

  static void leave(_SereneMarqueeState s) {
    _live.remove(s);
    _waiting.remove(s);
    if (_live.isEmpty && _routed) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_route);
      _routed = false;
      _pointers.clear();
    }
  }

  static void _route(PointerEvent e) {
    if (e is PointerDownEvent) {
      final was = touching;
      _pointers.add(e.pointer);
      if (!was) {
        for (final s in List.of(_live)) {
          s._touchChanged(true);
        }
      }
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      if (_pointers.remove(e.pointer) && !touching) {
        for (final s in List.of(_live)) {
          s._touchChanged(false);
        }
        _wake();
      }
    }
  }

  /// True if [s] may start scrolling now (no finger down). Otherwise it waits for the lift.
  static bool request(_SereneMarqueeState s) {
    if (touching) {
      if (!_waiting.contains(s)) _waiting.add(s);
      return false;
    }
    _waiting.remove(s);
    return true;
  }

  static void _wake() {
    if (touching || _waiting.isEmpty) return;
    for (final s in List.of(_waiting)) {
      _waiting.remove(s);
      s._turn();
    }
  }

  static void reset() {
    _pointers.clear();
    _waiting.clear();
  }
}

class _SereneMarqueeState extends State<SereneMarquee> with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _offset = ValueNotifier(0);
  late final Ticker _ticker = createTicker(_onTick);
  Timer? _timer;
  bool _scrolling = false;
  bool _active = false; // configured to scroll
  bool _resync = false;
  Duration _last = Duration.zero;
  double _loop = 0; // text width + gap, layout dp
  double _speed = 30; // layout dp per second
  bool _configScheduled = false;
  bool _wantScroll = false; // should be running (can scroll and [active])
  bool _canScroll = false; // laid out as a scrolling marquee (may be resting)
  bool _returning = false; // easing back to the start
  double _returnFrom = 0;
  static const Duration _returnTime = Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    _MarqueeCoordinator.join(this);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ticker.dispose();
    _MarqueeCoordinator.leave(this);
    _offset.dispose();
    super.dispose();
  }

  // ---- configuration, from build ----

  void _configure(bool canScroll, bool run, double loop, double speed) {
    _loop = loop;
    _speed = speed;
    if (run == _wantScroll && canScroll == _canScroll) return;
    _wantScroll = run;
    _canScroll = canScroll;
    if (_configScheduled) return;
    _configScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _configScheduled = false;
      if (!mounted) return;
      if (_wantScroll) {
        _start();
      } else if (_canScroll) {
        _settle();
      } else {
        _stop();
      }
    });
  }

  void _start() {
    if (_active) return;
    _active = true;
    _schedule(SereneMarquee.firstWait);
  }

  /// Paused but still laid out as a marquee: ease back to the start, then go fully idle.
  void _settle() {
    final from = _offset.value;
    _active = false;
    _timer?.cancel();
    _MarqueeCoordinator._waiting.remove(this);
    _scrolling = false;
    if (_ticker.isActive) _ticker.stop();
    if (from <= 0 || SereneMotion.reduced(context)) {
      _returning = false;
      _offset.value = 0;
      return;
    }
    _returning = true;
    _returnFrom = from;
    _ticker.muted = false;
    _ticker.start();
  }

  void _stop() {
    _active = false;
    _returning = false;
    _timer?.cancel();
    if (_ticker.isActive) _ticker.stop();
    _scrolling = false;
    _offset.value = 0;
  }

  void _schedule(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _try);
  }

  // ---- turns ----

  void _try() {
    if (!mounted || !_active) return;
    if (_MarqueeCoordinator.request(this)) _begin();
  }

  /// The coordinator says it is now this marquee's turn.
  void _turn() {
    if (!mounted || !_active) return;
    if (_MarqueeCoordinator.request(this)) _begin();
  }

  void _begin() {
    _returning = false;
    if (_ticker.isActive) _ticker.stop();
    _scrolling = true;
    _last = Duration.zero;
    _resync = true;
    _offset.value = 0;
    _ticker.start();
  }

  void _onTick(Duration elapsed) {
    if (_returning) {
      final t = (elapsed.inMicroseconds / _returnTime.inMicroseconds).clamp(0.0, 1.0);
      if (t >= 1) {
        _returning = false;
        _ticker.stop();
        _offset.value = 0;
      } else {
        _offset.value = _returnFrom * (1 - Curves.easeOut.transform(t));
      }
      return;
    }
    if (_resync) {
      _resync = false;
      _last = elapsed;
      return;
    }
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final next = _offset.value + _speed * dt;
    if (next >= _loop) {
      // One full pass: the second copy now sits where the first began.
      _ticker.stop();
      _scrolling = false;
      _offset.value = 0;
      if (_active) _schedule(SereneMarquee.endPause);
    } else {
      _offset.value = next;
    }
  }

  void _touchChanged(bool down) {
    if (!_scrolling) return;
    // Stops while a finger is down, carries on from the same place when it lifts.
    _ticker.muted = down;
    if (!down) _resync = true;
  }

  // ---- build ----

  void _showFull() {
    showSereneDialog<void>(
      context,
      semanticLabel: 'Full title',
      builder: (_) => SereneDialogScaffold(
        scrollable: true,
        child: Text(widget.text, textAlign: TextAlign.center, style: SereneType.title.px(48)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = SereneFit.scaleOf(context);
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final reduced = SereneMotion.reduced(context);
    return LayoutBuilder(builder: (context, c) {
      final tp = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final overflow = c.hasBoundedWidth && tp.width > c.maxWidth + 0.5;
      final textW = tp.width;
      final textH = tp.height;
      tp.dispose();
      final canScroll = widget.scroll && overflow && !reduced;
      _configure(canScroll, canScroll && widget.active, textW + SereneMarquee.gap / scale, SereneMarquee.speed / scale);

      Widget body;
      if (!canScroll) {
        body = Text(widget.text, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: widget.textAlign, style: style);
      } else {
        final gap = SereneMarquee.gap / scale;
        final fadeW = (24 / scale).clamp(0.0, c.maxWidth / 3);
        body = SizedBox(
          height: textH,
          child: ValueListenableBuilder<double>(
            valueListenable: _offset,
            builder: (context, off, _) {
              final left = (off / fadeW).clamp(0.0, 1.0);
              final f = fadeW / c.maxWidth;
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => ui.Gradient.linear(
                  Offset(r.left, 0),
                  Offset(r.right, 0),
                  [Color.fromRGBO(0, 0, 0, 1 - left), const Color(0xFF000000), const Color(0xFF000000), const Color(0x00000000)],
                  [0, f, 1 - f, 1],
                ),
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    child: Transform.translate(
                      offset: Offset(-off, 0),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(widget.text, maxLines: 1, softWrap: false, style: style),
                        SizedBox(width: gap),
                        Text(widget.text, maxLines: 1, softWrap: false, style: style),
                      ]),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      }
      // One reader line, however the text is drawn.
      final showFull = widget.longPressShowsFull && overflow;
      body = Semantics(label: widget.text, excludeSemantics: true, onLongPress: showFull ? _showFull : null, child: body);
      if (showFull) {
        body = GestureDetector(onLongPress: _showFull, child: body);
      }
      return body;
    });
  }
}

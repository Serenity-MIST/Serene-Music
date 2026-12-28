import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/desktop/desktop.dart';
import '../../diagnostics/use_log.dart';
import '../desktop/pc_kit.dart';
import '../theme/effects.dart';
import '../tokens.dart';

/// The one pressed look for anything tappable (design/MOTION.md section 6, #84, #125, #126).
///
/// * No spreading ripple. The fill goes to [pressedColor] (surface-2) **on the frame
///   the finger lands**, with no 100 ms wait (a plain `GestureDetector.onTapDown`
///   waits that long when a scroll could win, so this listens to the raw pointer),
///   and fades back over 150 ms on release.
/// * Sinks to 97% scale while held (#84), returning over 150 ms.
/// * The action fires on lift ([onTap]); [haptic] fires just before it.
/// * It never fights scrolling: once the finger moves more than a touch slop the
///   look is let go, and the scroll wins the tap as usual.
/// * With "remove animations" on (`SereneMotion.reduced`): no scale and an instant
///   fill both ways.
/// * With no [onTap] and no [onLongPress] it is plain and shows nothing.
///
/// An inner tap target (a "more" button inside a row) still lights the row while the
/// finger is down; wrap the inner button in its own [SerenePressable] to keep the
/// look consistent, or accept the soft glow.
///
/// ```dart
/// SerenePressable(
///   onTap: openAlbum,
///   haptic: SereneHaptics.toggle,
///   semanticLabel: 'Open album',
///   child: MediaRow(title: 'Low Tide'),
/// )
/// ```
class SerenePressable extends StatefulWidget {
  const SerenePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.shape = const StadiumBorder(),
    this.color = SereneColors.transparent,
    this._pressedColor,
    this.haptic,
    this.semanticLabel,
    this.selected,
    this.toggled,
    this.announceWhenDisabled = false,
    this.button = true,
    this.scale = true,
    this.width,
    this.height,
    this.padding,
    this.alignment,
    this.touchMinWidth,
    this.touchMinHeight,
  });

  final Widget child;

  /// Fires when the finger lifts inside.
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// `StadiumBorder()` (a pill, the default), `CircleBorder()` or a
  /// `RoundedRectangleBorder`.
  final ShapeBorder shape;

  /// Fill at rest (transparent for a row, surface for a pill) and while pressed.
  final Color color;
  final Color? _pressedColor;
  Color get pressedColor => _pressedColor ?? SereneColors.surface2;

  /// A [SereneHaptics] call fired on lift, just before [onTap], for example
  /// `SereneHaptics.toggle`. Never for automatic events.
  final VoidCallback? haptic;

  /// What a screen reader says. When null the child's own text is read.
  final String? semanticLabel;

  /// Reads as chosen (a tab, a segment, a chip). Null says nothing about it.
  final bool? selected;

  /// Reads as an on/off control ("on", "off"). Null says nothing about it.
  final bool? toggled;

  /// With no [onTap] and no [onLongPress] the pressable is plain and says nothing to a
  /// screen reader. Turn this on for a control that is merely switched off (a greyed
  /// button), so it is still announced as a dimmed button with its name.
  final bool announceWhenDisabled;

  /// Announce as a button (default). Turn off for a plain list row.
  final bool button;

  /// Sink to 97% while held. Turn off for something huge (a whole card row) if the
  /// scale looks wrong; reduced motion always turns it off.
  final bool scale;

  final double? width;
  final double? height;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;

  /// An invisible touch area: the drawn shape may be smaller, but the part that takes taps
  /// (and the space it occupies) is at least this big, centred on it. Pass 48 real dp
  /// (`SereneFit.minTapOf`) for a small chip, pill or round button.
  final double? touchMinWidth;
  final double? touchMinHeight;

  /// Scale while held (#84).
  static const double pressedScale = 0.97;

  /// The fill fading back and the scale returning.
  static const Duration releaseDuration = Duration(milliseconds: 150);

  /// The scale sinking.
  static const Duration sinkDuration = SereneMotion.fast;

  @override
  State<SerenePressable> createState() => _SerenePressableState();
}

class _SerenePressableState extends State<SerenePressable> with TickerProviderStateMixin {
  // 1 = fully pressed. The fill jumps to 1 on touch-down and fades back; the scale
  // eases down and back, so the first frame already shows the colour.
  late final AnimationController _fill = AnimationController(vsync: this, duration: SerenePressable.releaseDuration);
  late final AnimationController _sink = AnimationController(vsync: this, duration: SerenePressable.sinkDuration, reverseDuration: SerenePressable.releaseDuration);
  Offset? _downAt;
  bool _held = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  @override
  void dispose() {
    _held = false;
    _downAt = null;
    _fill.dispose();
    _sink.dispose();
    super.dispose();
  }

  void _press(PointerDownEvent e) {
    if (!mounted || !_enabled) return;
    _downAt = e.position;
    _held = true;
    _fill.value = 1;
    if (SereneMotion.reduced(context) || !widget.scale) {
      _sink.value = 0;
    } else {
      _sink.forward();
    }
  }

  void _move(PointerMoveEvent e) {
    if (!mounted) return;
    final at = _downAt;
    if (!_held || at == null) return;
    // Real (screen) distance: past a touch slop this is a scroll or a drag, not a tap.
    if ((e.position - at).distance > kTouchSlop) _release();
  }

  void _release() {
    // A late up or cancel can reach the Listener after the state is gone (a tap that pops
    // its own route); context and the controllers are dead by then.
    if (!mounted || !_held) return;
    _held = false;
    _downAt = null;
    if (SereneMotion.reduced(context)) {
      _fill.value = 0;
      _sink.value = 0;
    } else {
      _fill.reverse();
      _sink.reverse();
    }
  }

  void _tap() {
    // On a PC the PcTap underneath says it.
    if (!isDesktop) logPress(context, label: widget.semanticLabel);
    widget.haptic?.call();
    ThemeEffects.instance.pressing(context);
    widget.onTap?.call();
  }

  void _hold() {
    logPress(context, label: widget.semanticLabel, how: 'held');
    widget.onLongPress?.call();
  }

  /// A PC has square corners, a mouse and a keyboard; nothing sinks under a finger.
  Widget _pc() {
    Widget body = Padding(padding: widget.padding ?? EdgeInsets.zero, child: widget.child);
    if (widget.alignment != null) body = Align(alignment: widget.alignment!, child: body);
    if (widget.width != null || widget.height != null) body = SizedBox(width: widget.width, height: widget.height, child: body);
    final label = widget.semanticLabel;
    return MergeSemantics(
      child: Semantics(
        button: widget.button,
        enabled: _enabled,
        toggled: widget.toggled,
        child: PcTap(
          onTap: widget.onTap == null ? null : _tap,
          onMenu: widget.onLongPress == null ? null : (_) => widget.onLongPress!(),
          label: label,
          selected: widget.selected,
          color: widget.color,
          radius: widget.shape is CircleBorder ? BorderRadius.circular(px(100)) : PcRadius.control,
          child: body,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isDesktop) return _pc();
    Widget body = AnimatedBuilder(
      animation: Listenable.merge([_fill, _sink]),
      builder: (context, child) {
        final bg = Color.lerp(widget.color, widget.pressedColor, _fill.value)!;
        final sunk = Curves.easeOut.transform(_sink.value);
        Widget w = Container(
          width: widget.width,
          height: widget.height,
          padding: widget.padding,
          alignment: widget.alignment,
          decoration: ShapeDecoration(color: bg, shape: widget.shape),
          child: child,
        );
        if (sunk > 0) w = Transform.scale(scale: 1 - (1 - SerenePressable.pressedScale) * sunk, child: w);
        return w;
      },
      child: widget.child,
    );
    if (widget.touchMinWidth != null || widget.touchMinHeight != null) {
      body = SereneTouchExtent(minWidth: widget.touchMinWidth, minHeight: widget.touchMinHeight, child: body);
    }
    final label = widget.semanticLabel;
    if (!_enabled) {
      if (!widget.announceWhenDisabled) return body;
      return Semantics(
        container: true,
        button: widget.button,
        enabled: false,
        selected: widget.selected,
        toggled: widget.toggled,
        label: label,
        excludeSemantics: label != null,
        child: body,
      );
    }
    body = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _press,
      onPointerMove: _move,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // The Semantics below carries the tap, so the label, role and action stay on
        // one node (a second node from the detector would split them apart).
        excludeFromSemantics: true,
        onTap: widget.onTap == null ? null : _tap,
        onLongPress: widget.onLongPress == null ? null : _hold,
        child: body,
      ),
    );
    return Semantics(
      container: true,
      button: widget.button,
      enabled: true,
      selected: widget.selected,
      toggled: widget.toggled,
      label: label,
      excludeSemantics: label != null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: body,
    );
  }
}

/// Lays its child out at its own size, then grows itself to at least [minWidth] x
/// [minHeight] (as far as the incoming constraints allow) with the child centred. On an
/// axis with a minimum, the child is not forced taller by a tight parent (a chip in a
/// 48 dp scroller stays 38 dp and keeps a 48 dp touch area). Put a tap handler outside it.
class SereneTouchExtent extends SingleChildRenderObjectWidget {
  const SereneTouchExtent({super.key, this.minWidth, this.minHeight, super.child});
  final double? minWidth;
  final double? minHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTouchExtent(minWidth, minHeight);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderTouchExtent)
      ..minWidth = minWidth
      ..minHeight = minHeight;
  }
}

class _RenderTouchExtent extends RenderShiftedBox {
  _RenderTouchExtent(this._minWidth, this._minHeight) : super(null);
  double? _minWidth;
  double? _minHeight;

  set minWidth(double? v) {
    if (v == _minWidth) return;
    _minWidth = v;
    markNeedsLayout();
  }

  set minHeight(double? v) {
    if (v == _minHeight) return;
    _minHeight = v;
    markNeedsLayout();
  }

  BoxConstraints _childConstraints(BoxConstraints c) => c.copyWith(
        minWidth: _minWidth == null ? c.minWidth : 0,
        minHeight: _minHeight == null ? c.minHeight : 0,
      );

  Size _sizeFor(BoxConstraints c, Size child) => c.constrain(Size(
        _minWidth == null ? child.width : math.max(child.width, _minWidth!),
        _minHeight == null ? child.height : math.max(child.height, _minHeight!),
      ));

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final c = child;
    if (c == null) return constraints.constrain(Size(_minWidth ?? 0, _minHeight ?? 0));
    return _sizeFor(constraints, c.getDryLayout(_childConstraints(constraints)));
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.constrain(Size(_minWidth ?? 0, _minHeight ?? 0));
      return;
    }
    c.layout(_childConstraints(constraints), parentUsesSize: true);
    size = _sizeFor(constraints, c.size);
    (c.parentData! as BoxParentData).offset = Offset((size.width - c.size.width) / 2, (size.height - c.size.height) / 2);
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(super.computeMinIntrinsicWidth(height), _minWidth ?? 0);
  @override
  double computeMaxIntrinsicWidth(double height) => math.max(super.computeMaxIntrinsicWidth(height), _minWidth ?? 0);
  @override
  double computeMinIntrinsicHeight(double width) => math.max(super.computeMinIntrinsicHeight(width), _minHeight ?? 0);
  @override
  double computeMaxIntrinsicHeight(double width) => math.max(super.computeMaxIntrinsicHeight(width), _minHeight ?? 0);
}

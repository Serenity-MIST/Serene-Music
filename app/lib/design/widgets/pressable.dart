import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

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
    this.pressedColor = SereneColors.surface2,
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
  final Color pressedColor;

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
    _fill.dispose();
    _sink.dispose();
    super.dispose();
  }

  void _press(PointerDownEvent e) {
    if (!_enabled) return;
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
    final at = _downAt;
    if (!_held || at == null) return;
    // Real (screen) distance: past a touch slop this is a scroll or a drag, not a tap.
    if ((e.position - at).distance > kTouchSlop) _release();
  }

  void _release() {
    if (!_held) return;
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
    widget.haptic?.call();
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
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
        onLongPress: widget.onLongPress,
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

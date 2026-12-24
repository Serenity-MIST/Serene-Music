/// Small pieces every PC screen uses. A PC has a mouse, a keyboard and a wide
/// window, so these answer to hover, right-click, Tab and the arrow keys. The
/// colours, type and shapes are the phone app's own (design/tokens.dart).
///
/// The PC app is drawn at [SereneFit.desktopScale]: [px] turns a real pixel
/// size into the layout units used here.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/design.dart';

double px(num v) => v / SereneFit.desktopScale;

/// Sizes of the PC layout, in real pixels.
class PcSize {
  PcSize._();
  static final sidebar = px(240);
  static final rail = px(68);
  static final panel = px(340);
  static final playerBar = px(84);
  static final gutter = px(28);
  static final row = px(48);

  /// Narrower than this, the sidebar is icons only.
  static final compact = px(960);
}

class PcType {
  PcType._();
  static final page = SereneType.hero.copyWith(fontSize: px(32), height: 1.1);
  static final hero = SereneType.hero.copyWith(fontSize: px(44), height: 1.05);
  static final section = SereneType.section.copyWith(fontSize: px(18));
  static final row = SereneType.row.copyWith(fontSize: px(14), height: 1.3);
  static final rowStrong = SereneType.rowStrong.copyWith(fontSize: px(14), height: 1.3);
  static final meta = SereneType.meta.copyWith(fontSize: px(12.5), height: 1.3);
}

/// Anything you can click: shows the hand, lights up under the mouse, darkens
/// when pressed, shows a ring when reached with Tab, and works with Enter.
/// Whether the last thing used was the keyboard: only then does the focus ring show.
/// (Flutter's own highlight mode counts a mouse as a keyboard.)
class PcInput {
  static final keyboard = ValueNotifier<bool>(false);
  static bool _started = false;

  static void start() {
    if (_started) return;
    _started = true;
    HardwareKeyboard.instance.addHandler((e) {
      final k = e.logicalKey;
      if (e is KeyDownEvent &&
          (k == LogicalKeyboardKey.tab || k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight)) {
        keyboard.value = true;
      }
      return false;
    });
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerDownEvent) keyboard.value = false;
    });
  }
}

class PcTap extends StatefulWidget {
  const PcTap({
    super.key,
    required this.child,
    required this.onTap,
    this.onMenu,
    this.radius,
    this.color = SereneColors.transparent,
    this.hover = SereneColors.fill,
    this.label,
    this.selected,
    this.builder,
    this.tooltip,
    this.focusNode,
  });
  final Widget child;
  final VoidCallback? onTap;

  /// Right-click (or the menu key), at this place in the window.
  final ValueChanged<Offset>? onMenu;
  final BorderRadius? radius;
  final Color color;
  final Color hover;

  /// What a screen reader says; null reads the text inside.
  final String? label;
  final bool? selected;

  /// Wraps the child with whether the mouse (or the keyboard) is on it.
  final Widget Function(BuildContext context, bool active, Widget child)? builder;
  final String? tooltip;
  final FocusNode? focusNode;

  @override
  State<PcTap> createState() => _PcTapState();
}

class _PcTapState extends State<PcTap> {
  bool _hover = false, _focus = false, _down = false;

  @override
  void initState() {
    super.initState();
    PcInput.keyboard.addListener(_input);
  }

  @override
  void dispose() {
    PcInput.keyboard.removeListener(_input);
    super.dispose();
  }

  void _input() {
    if (_focus) setState(() {});
  }

  void _menuFromKeyboard() {
    final box = context.findRenderObject()! as RenderBox;
    widget.onMenu?.call(box.localToGlobal(box.size.center(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    final radius = widget.radius ?? SereneRadii.pill;
    final fill = !on || !(_hover || _down)
        ? widget.color
        : _down
        ? Color.alphaBlend(SereneColors.ink7, Color.alphaBlend(widget.hover, widget.color))
        : Color.alphaBlend(widget.hover, widget.color);
    Widget w = FocusableActionDetector(
      enabled: on,
      focusNode: widget.focusNode,
      mouseCursor: on ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      shortcuts: widget.onMenu == null
          ? null
          : const {SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(), SingleActivator(LogicalKeyboardKey.f10, shift: true): _MenuIntent()},
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          widget.onTap?.call();
          return null;
        }),
        _MenuIntent: CallbackAction<_MenuIntent>(onInvoke: (_) {
          _menuFromKeyboard();
          return null;
        }),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapUp: on ? (_) => setState(() => _down = false) : null,
        onTapCancel: on ? () => setState(() => _down = false) : null,
        onSecondaryTapDown: widget.onMenu == null ? null : (d) => widget.onMenu!(d.globalPosition),
        child: DecoratedBox(
          decoration: BoxDecoration(color: fill, borderRadius: radius),
          position: DecorationPosition.background,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              border: _focus && PcInput.keyboard.value ? Border.all(color: SereneColors.ink, width: px(2)) : null,
            ),
            position: DecorationPosition.foreground,
            child: widget.builder?.call(context, _hover || (_focus && PcInput.keyboard.value), widget.child) ?? widget.child,
          ),
        ),
      ),
    );
    if (widget.tooltip != null) w = Tooltip(message: widget.tooltip!, excludeFromSemantics: true, waitDuration: const Duration(milliseconds: 500), child: w);
    return Semantics(
      button: on,
      enabled: on,
      selected: widget.selected,
      label: widget.label ?? widget.tooltip,
      excludeSemantics: widget.label != null,
      onTap: widget.label != null ? widget.onTap : null,
      child: w,
    );
  }
}

class _MenuIntent extends Intent {
  const _MenuIntent();
}

/// A round icon button with a name (shown as a tooltip and read aloud).
class PcIcon extends StatelessWidget {
  const PcIcon(this.icon, {super.key, required this.name, required this.onTap, this.size = 36, this.glyph = 18, this.on = false, this.color, this.fill = SereneColors.transparent, this.keys});
  final SereneIconData icon;
  final String name;
  final VoidCallback? onTap;

  /// Real pixels.
  final double size;
  final double glyph;

  /// Switched on: amber.
  final bool on;
  final Color? color;
  final Color fill;

  /// Its keyboard shortcut, shown in the tooltip.
  final String? keys;

  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    label: name,
    tooltip: keys == null ? name : '$name ($keys)',
    selected: on ? true : null,
    color: fill,
    builder: (context, active, _) => SizedBox.square(
      dimension: px(size),
      child: Center(
        child: SereneIcon(
          icon,
          size: px(glyph),
          color: onTap == null
              ? SereneColors.ink3
              : on
              ? SereneColors.amber
              : active
              ? SereneColors.ink
              : (color ?? SereneColors.ink2),
        ),
      ),
    ),
    child: const SizedBox.shrink(),
  );
}

/// A pill with words. [strong] is the one main action of a page.
class PcButton extends StatelessWidget {
  const PcButton(this.text, {super.key, required this.onTap, this.icon, this.strong = false});
  final String text;
  final VoidCallback? onTap;
  final SereneIconData? icon;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final fg = onTap == null
        ? SereneColors.ink3
        : strong
        ? SereneColors.ground
        : SereneColors.ink;
    return PcTap(
      onTap: onTap,
      color: strong && onTap != null ? SereneColors.ink : SereneColors.fill,
      hover: strong ? const Color(0x24000000) : SereneColors.fill,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: px(18), vertical: px(9)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[SereneIcon(icon!, size: px(16), color: fg), SizedBox(width: px(8))],
            Text(text, style: PcType.rowStrong.copyWith(color: fg)),
          ],
        ),
      ),
    );
  }
}

/// A choice in a row of choices.
class PcChip extends StatelessWidget {
  const PcChip(this.text, {super.key, required this.selected, required this.onTap});
  final String text;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    selected: selected,
    color: selected ? SereneColors.ink : SereneColors.fill,
    hover: selected ? const Color(0x24000000) : SereneColors.fill,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: px(14), vertical: px(7)),
      child: Text(text, style: (selected ? PcType.rowStrong : PcType.row).copyWith(fontSize: px(13), color: selected ? SereneColors.ground : SereneColors.chipText)),
    ),
  );
}

/// A shelf's name.
class PcSection extends StatelessWidget {
  const PcSection(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(PcSize.gutter, px(32), PcSize.gutter, px(12)),
    child: Row(
      children: [
        Expanded(child: Semantics(header: true, child: Text(text, style: PcType.section))),
        ?trailing,
      ],
    ),
  );
}

/// One line of a right-click menu; null in the list draws a dividing line.
class PcMenuItem {
  const PcMenuItem(this.icon, this.text, this.run);
  final SereneIconData icon;
  final String text;
  final VoidCallback run;
}

Future<void> showPcMenu(BuildContext context, Offset at, List<PcMenuItem?> items) async {
  final overlay = Overlay.of(context, rootOverlay: true).context.findRenderObject()! as RenderBox;
  final p = overlay.globalToLocal(at);
  final run = await showMenu<VoidCallback>(
    context: context,
    useRootNavigator: true,
    position: RelativeRect.fromLTRB(p.dx, p.dy, overlay.size.width - p.dx, overlay.size.height - p.dy),
    color: SereneColors.menuPill,
    elevation: 12,
    shadowColor: SereneColors.shadow,
    surfaceTintColor: SereneColors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(px(18))),
    menuPadding: EdgeInsets.symmetric(vertical: px(8)),
    constraints: BoxConstraints(minWidth: px(220), maxWidth: px(320)),
    items: [
      for (final i in items)
        if (i == null)
          PopupMenuDivider(height: px(9), color: SereneColors.line)
        else
          PopupMenuItem<VoidCallback>(
            value: i.run,
            height: px(34),
            padding: EdgeInsets.symmetric(horizontal: px(16)),
            child: Row(
              children: [
                SereneIcon(i.icon, size: px(16), color: SereneColors.ink2),
                SizedBox(width: px(12)),
                Expanded(child: Text(i.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row)),
              ],
            ),
          ),
    ],
  );
  run?.call();
}

/// A thin line you can drag, click, scroll over or move with the arrow keys.
class PcSlider extends StatefulWidget {
  const PcSlider({super.key, required this.value, required this.onChanged, this.onChangeEnd, required this.name, required this.say, this.step = 0.05, this.hint, this.wheel = false});

  /// 0 to 1.
  final double value;

  /// Null: greyed out.
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String name;
  final String Function(double v) say;
  final double step;

  /// Text shown above the place the mouse points at.
  final String Function(double v)? hint;

  /// The mouse wheel changes it.
  final bool wheel;

  @override
  State<PcSlider> createState() => _PcSliderState();
}

class _PcSliderState extends State<PcSlider> {
  bool _focus = false, _drag = false;
  double? _at;

  double _of(Offset p) => (p.dx / context.size!.width).clamp(0.0, 1.0);

  void _nudge(double by) {
    final v = (widget.value + by).clamp(0.0, 1.0);
    widget.onChanged?.call(v);
    widget.onChangeEnd?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onChanged != null;
    final active = on && (_at != null || _focus || _drag);
    return Semantics(
      slider: true,
      enabled: on,
      label: widget.name,
      value: widget.say(widget.value),
      increasedValue: widget.say((widget.value + widget.step).clamp(0, 1)),
      decreasedValue: widget.say((widget.value - widget.step).clamp(0, 1)),
      onIncrease: on ? () => _nudge(widget.step) : null,
      onDecrease: on ? () => _nudge(-widget.step) : null,
      child: Listener(
        onPointerSignal: !widget.wheel || !on
            ? null
            : (e) {
                if (e is PointerScrollEvent) _nudge(e.scrollDelta.dy < 0 ? widget.step : -widget.step);
              },
        child: FocusableActionDetector(
          enabled: on,
          mouseCursor: on ? SystemMouseCursors.click : MouseCursor.defer,
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowRight): _NudgeIntent(1),
            SingleActivator(LogicalKeyboardKey.arrowUp): _NudgeIntent(1),
            SingleActivator(LogicalKeyboardKey.arrowLeft): _NudgeIntent(-1),
            SingleActivator(LogicalKeyboardKey.arrowDown): _NudgeIntent(-1),
          },
          actions: {
            _NudgeIntent: CallbackAction<_NudgeIntent>(onInvoke: (i) {
              _nudge(i.way * widget.step);
              return null;
            }),
          },
          child: MouseRegion(
            onHover: on ? (e) => setState(() => _at = _of(e.localPosition)) : null,
            onExit: (_) => setState(() => _at = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: on ? (d) => widget.onChanged!(_of(d.localPosition)) : null,
              onTapUp: on ? (d) => widget.onChangeEnd?.call(_of(d.localPosition)) : null,
              onHorizontalDragStart: on ? (_) => setState(() => _drag = true) : null,
              onHorizontalDragUpdate: on
                  ? (d) {
                      widget.onChanged!(_of(d.localPosition));
                      setState(() => _at = _of(d.localPosition));
                    }
                  : null,
              onHorizontalDragEnd: on
                  ? (_) {
                      setState(() => _drag = false);
                      widget.onChangeEnd?.call(widget.value);
                    }
                  : null,
              child: CustomPaint(
                size: Size(double.infinity, px(24)),
                painter: _SliderPainter(widget.value.clamp(0.0, 1.0), active, _focus, on, _at == null || widget.hint == null ? null : widget.hint!(_at!), _at ?? 0),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NudgeIntent extends Intent {
  const _NudgeIntent(this.way);
  final int way;
}

class _SliderPainter extends CustomPainter {
  _SliderPainter(this.v, this.active, this.focus, this.on, this.hint, this.at);
  final double v, at;
  final bool active, focus, on;
  final String? hint;

  @override
  void paint(Canvas c, Size s) {
    final y = s.height / 2;
    final line = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = px(4);
    c.drawLine(Offset(0, y), Offset(s.width, y), line..color = SereneColors.track);
    final x = s.width * v;
    if (on && v > 0) c.drawLine(Offset(0, y), Offset(x, y), line..color = active ? SereneColors.amber : SereneColors.ink);
    if (active) c.drawCircle(Offset(x, y), px(6), Paint()..color = SereneColors.ink);
    if (focus) {
      c.drawCircle(
        Offset(x, y),
        px(10),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = px(2)
          ..color = SereneColors.ink,
      );
    }
    if (hint != null) {
      final t = TextPainter(text: TextSpan(text: hint, style: PcType.meta.copyWith(color: SereneColors.ink)), textDirection: TextDirection.ltr)..layout();
      final w = t.width + px(16), h = t.height + px(6);
      final left = (s.width * at - w / 2).clamp(0.0, (s.width - w).clamp(0.0, double.infinity)).toDouble();
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left, y - px(12) - h, w, h), Radius.circular(h)), Paint()..color = SereneColors.menuPill);
      t.paint(c, Offset(left + px(8), y - px(12) - h + px(3)));
    }
  }

  @override
  bool shouldRepaint(_SliderPainter o) => o.v != v || o.active != active || o.focus != focus || o.on != on || o.hint != hint || o.at != at;
}

/// A quiet line for an empty list, with one way forward.
class PcEmpty extends StatelessWidget {
  const PcEmpty(this.title, this.message, {super.key, this.action, this.onAction});
  final String title, message;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(PcSize.gutter, px(40), PcSize.gutter, px(40)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: PcType.section),
        SizedBox(height: px(6)),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: px(460)),
          child: Text(message, style: PcType.row.copyWith(color: SereneColors.ink2, height: 1.5)),
        ),
        if (action != null) ...[SizedBox(height: px(18)), PcButton(action!, onTap: onAction)],
      ],
    ),
  );
}

/// The search and filter boxes.
class PcField extends StatelessWidget {
  const PcField({super.key, required this.controller, required this.hint, this.focus, this.onChanged, this.onSubmitted, this.onTap, this.width});
  final TextEditingController controller;
  final String hint;
  final FocusNode? focus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final double? width;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, ?focus]),
    builder: (context, _) => Container(
      width: width,
      height: px(36),
      padding: EdgeInsets.only(left: px(12), right: px(4)),
      decoration: BoxDecoration(
        color: SereneColors.field,
        borderRadius: SereneRadii.pill,
        border: Border.all(color: focus?.hasFocus ?? false ? SereneColors.ink2 : SereneColors.transparent, width: px(1.5)),
      ),
      child: Row(
        children: [
          SereneIcon(SereneIcons.search, size: px(15), color: SereneColors.ink2),
          SizedBox(width: px(8)),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focus,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              onTap: onTap,
              style: PcType.row,
              cursorColor: SereneColors.amber,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: PcType.row.copyWith(color: SereneColors.ink2),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            PcIcon(SereneIcons.close, name: 'Clear', size: 26, glyph: 13, onTap: () {
              controller.clear();
              onChanged?.call('');
            }),
        ],
      ),
    ),
  );
}

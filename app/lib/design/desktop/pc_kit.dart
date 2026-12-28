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

import '../../core/desktop/desktop.dart';
import '../../diagnostics/use_log.dart';
import '../design.dart';
import '../../core/themes/theme_package.dart' show ThemeArt, ThemeCue;
import '../theme/effects.dart';
import '../theme/skin.dart';
import '../theme/theme_art.dart';
import 'pc_theme.dart';

export 'pc_look.dart';
export 'pc_menu.dart';
export 'pc_scene.dart';
export 'pc_scroll.dart';
export 'pc_theme.dart';

double px(num v) => v / SereneFit.desktopScale;

/// The same for big covers and names, which have a size setting of their own.
double pxBig(num v) => px(v * PcLook.big.value.by);

/// A gap between the parts of a page the phone has too: the phone's own there, about
/// twice as wide here.
double pageGap(double phone) => isDesktop ? px(phone * 0.8) : dp(phone);

/// Sizes of the PC layout, in real pixels.
class PcSize {
  PcSize._();
  static final titleBar = px(48);
  static final sidebar = px(240);

  /// The sidebar of a wide window.
  static final sidebarWide = px(296);

  /// The space between the panels the window is made of.
  static final gap = px(8);
  static final rail = px(56);
  static final panel = px(320);
  static final playerBar = px(80);
  static final gutter = px(28);
  static final row = px(40);

  /// A song in a list.
  static final song = px(52);

  /// Buttons and boxes.
  static final control = px(32);

  /// Narrower than this, the sidebar is icons only.
  static final compact = px(960);

  /// From this width on there is room for a wider sidebar.
  static final wide = px(1240);
}

/// Everything is rounded, as on the phone: buttons are pills, boxes have soft corners.
class PcRadius {
  PcRadius._();
  static BorderRadius _of(double r) => BorderRadius.circular(px(r * PcLook.corners.value.by));

  /// Buttons and boxes: a pill, unless the corners are only slightly round.
  static BorderRadius get control => _of(20);
  static BorderRadius get group => _of(18);
  static BorderRadius get flyout => _of(18);

  /// The panels the window is made of, and the cards on a page.
  static BorderRadius get panel => Skin.now?.panelRadius == null ? _of(20) : BorderRadius.circular(px(Skin.now!.panelRadius!));
}

class PcColors {
  PcColors._();

  /// The page.
  static Color get content => Skin.or(PcTones.surface(0.047, 0.34), (s) => s.panel);

  /// A group of settings.
  static Color get panel => Skin.or(PcTones.surface(0.115, 0.3), (s) => s.card);

  /// A card on a page, one step up from it.
  static Color get card => Skin.or(PcTones.surface(0.083, 0.32), (s) => s.card);

  /// Menus, flyouts and dialogs.
  static Color get flyout => Skin.or(PcTones.surface(0.135, 0.28), (s) => s.card2);
  static Color get edge => Skin.or(const Color(0x24F4F1EA), (s) => s.line);
  static Color get line => Skin.or(const Color(0x17F4F1EA), (s) => s.line);
  static Color get hover => SereneColors.ink7;
  static Color get selected => Skin.or(PcLook.on.withValues(alpha: 0.2), (s) => s.card2);

  /// Second lines. Solid, so it reads the same on every surface.
  static Color get quiet => Skin.or(const Color(0xFFADB0B0), (s) => s.ink2);

  /// The title bar, the sidebar and the player.
  static Color get frame => Skin.or(PcTones.surface(0.036, 0.34), (s) => s.bg);

  /// Now Playing and the small player, a little lighter than [frame].
  static Color get stage => Skin.or(PcTones.surface(0.075, 0.45), (s) => s.panel);
}

class PcType {
  PcType._();
  static TextStyle get page => Skin.heading(SereneType.hero.copyWith(fontSize: px(28), height: 1.15, fontWeight: FontWeight.w800, letterSpacing: px(-0.8)));
  static TextStyle get hero => Skin.heading(SereneType.hero.copyWith(fontSize: px(40), height: 1.12, fontWeight: FontWeight.w900, letterSpacing: px(-1.2)));
  static TextStyle get section => Skin.heading(SereneType.section.copyWith(fontSize: px(22), height: 1.2, fontWeight: FontWeight.w800, letterSpacing: px(-0.4)));

  /// The name of a small part: a panel, a column.
  static TextStyle get part => SereneType.rowStrong.copyWith(fontSize: px(16), height: 1.25, fontWeight: FontWeight.w700);
  static TextStyle get row => SereneType.row.copyWith(fontSize: px(14), height: 1.3);
  static TextStyle get cell => SereneType.row.copyWith(fontSize: px(13), height: 1.3);
  static TextStyle get rowStrong => SereneType.rowStrong.copyWith(fontSize: px(14), height: 1.3);
  static TextStyle get meta => SereneType.meta.copyWith(fontSize: px(12), height: 1.35, color: PcColors.quiet);
}

/// The box round a menu, a flyout or a dialog.
BoxDecoration get pcFlyoutBox => BoxDecoration(
  color: PcColors.flyout,
  borderRadius: PcRadius.flyout,
  border: Border.all(color: PcColors.edge, width: px(1)),
  boxShadow: [BoxShadow(color: SereneColors.shadow45, offset: Offset(0, px(12)), blurRadius: px(32))],
);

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

/// Anything you can click: lights up under the mouse, darkens when pressed,
/// shows a ring when reached with Tab, and works with Enter.
class PcTap extends StatefulWidget {
  const PcTap({
    super.key,
    required this.child,
    required this.onTap,
    this.onMenu,
    this.radius,
    this.color = SereneColors.transparent,
    this._hover,
    this.label,
    this.selected,
    this.builder,
    this.tooltip,
    this.focusNode,
    this.link = false,
    this.onHover,
  });
  final Widget child;
  final VoidCallback? onTap;

  /// Words that go somewhere: they alone show the hand, as in Windows.
  final bool link;
  final ValueChanged<bool>? onHover;

  /// Right-click (or the menu key), at this place in the window.
  final ValueChanged<Offset>? onMenu;
  final BorderRadius? radius;
  final Color color;
  final Color? _hover;
  Color get hover => _hover ?? PcColors.hover;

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

  void _tap() {
    logPress(context, label: widget.label ?? widget.tooltip);
    ThemeEffects.instance.pressing(context);
    widget.onTap?.call();
  }

  void _menu(Offset at) {
    logPress(context, label: widget.label ?? widget.tooltip, how: 'opened the menu of');
    widget.onMenu?.call(at);
  }

  void _menuFromKeyboard() {
    final box = context.findRenderObject()! as RenderBox;
    _menu(box.localToGlobal(box.size.center(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    final radius = widget.radius ?? PcRadius.control;
    final fill = !on || !(_hover || _down)
        ? widget.color
        : _down
        ? Color.alphaBlend(SereneColors.ink7, Color.alphaBlend(widget.hover, widget.color))
        : Color.alphaBlend(widget.hover, widget.color);
    Widget w = FocusableActionDetector(
      enabled: on,
      focusNode: widget.focusNode,
      mouseCursor: on && widget.link ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) {
        setState(() => _hover = v);
        widget.onHover?.call(v);
      },
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      shortcuts: widget.onMenu == null
          ? null
          : const {SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(), SingleActivator(LogicalKeyboardKey.f10, shift: true): _MenuIntent()},
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          _tap();
          return null;
        }),
        _MenuIntent: CallbackAction<_MenuIntent>(onInvoke: (_) {
          _menuFromKeyboard();
          return null;
        }),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: on ? _tap : null,
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapUp: on ? (_) => setState(() => _down = false) : null,
        onTapCancel: on ? () => setState(() => _down = false) : null,
        onSecondaryTapDown: widget.onMenu == null ? null : (d) => _menu(d.globalPosition),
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

/// An icon button with a name (shown as a tooltip and read aloud).
class PcIcon extends StatelessWidget {
  const PcIcon(this.icon, {super.key, required this.name, required this.onTap, this.size = 32, this.glyph = 16, this.on = false, this.open = false, this.color, this.fill = SereneColors.transparent, this.round = false, this.keys});
  final SereneIconData icon;
  final String name;
  final VoidCallback? onTap;

  /// Real pixels.
  final double size;
  final double glyph;

  /// Switched on: amber.
  final bool on;

  /// What it opens is on screen.
  final bool open;
  final Color? color;
  final Color fill;

  /// A disc, for Play over a round cover.
  final bool round;

  /// Its keyboard shortcut, shown in the tooltip.
  final String? keys;

  /// A like button in a theme's own shape.
  Widget? get _heart {
    final a = identical(icon, SereneIcons.heart) ? ThemeArt.heartOff : identical(icon, SereneIcons.heartSolid) ? ThemeArt.heartOn : null;
    return a == null || themeArt(a) == null ? null : ThemeOr(a, size: px(glyph * 1.15), own: const SizedBox.shrink());
  }

  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    label: name,
    tooltip: keys == null ? name : '$name ($keys)',
    selected: on || open ? true : null,
    color: open ? PcColors.selected : fill,
    radius: round ? BorderRadius.circular(px(size)) : null,
    builder: (context, active, _) => SizedBox.square(
      dimension: px(size),
      child: Center(
        child: _heart ?? SereneIcon(
          icon,
          size: px(glyph),
          color: onTap == null
              ? SereneColors.ink3
              : on || open
              ? SereneColors.on
              : active
              ? SereneColors.ink
              : (color ?? PcColors.quiet),
        ),
      ),
    ),
    child: const SizedBox.shrink(),
  );
}

/// A button with words. [strong] is the one main action of a page; [quiet] is
/// one of a row of commands, with no box until the mouse is on it.
class PcButton extends StatelessWidget {
  const PcButton(this.text, {super.key, required this.onTap, this.icon, this.strong = false, this.quiet = false, this.wide = false, this.focusNode});
  final String text;
  final VoidCallback? onTap;
  final SereneIconData? icon;
  final bool strong, quiet;

  /// As wide as the space it is given.
  final bool wide;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final fg = onTap == null
        ? SereneColors.ink3
        : strong
        ? SereneColors.ground
        : SereneColors.ink;
    return PcTap(
      onTap: onTap,
      focusNode: focusNode,
      radius: strong ? BorderRadius.circular(PcSize.control) : null,
      color: strong && onTap != null
          ? SereneColors.on
          : quiet
          ? SereneColors.transparent
          : SereneColors.fill,
      hover: strong ? const Color(0x24000000) : PcColors.hover,
      child: SizedBox(
        height: PcSize.control,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: px(strong ? 18 : 12)),
          child: Row(
            mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[SereneIcon(icon!, size: px(15), color: fg), SizedBox(width: px(8))],
              Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: (strong ? PcType.rowStrong : PcType.row).copyWith(fontSize: px(13), color: fg))),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tabs along the top of a page, the open one underlined.
class PcTabs<T> extends StatelessWidget {
  const PcTabs({super.key, required this.tabs, required this.selected, required this.onChanged, this.line = true});
  final List<(T, String)> tabs;
  final T selected;
  final ValueChanged<T> onChanged;

  /// A thin line under them all.
  final bool line;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(border: line ? Border(bottom: BorderSide(color: PcColors.line, width: px(1))) : null),
    child: Wrap(
      children: [
        for (final (v, name) in tabs)
          PcTap(
            onTap: () {
              ThemeEffects.instance.came(ThemeCue.tab);
              onChanged(v);
            },
            selected: v == selected,
            hover: SereneColors.transparent,
            builder: (context, active, _) => Container(
              height: px(34),
              padding: EdgeInsets.symmetric(horizontal: px(10)),
              margin: EdgeInsets.only(right: px(4)),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: v == selected ? SereneColors.on : SereneColors.transparent, width: px(2)))),
              child: Center(widthFactor: 1, child: Text(name, style: PcType.row.copyWith(color: v == selected || active ? SereneColors.ink : PcColors.quiet))),
            ),
            child: const SizedBox.shrink(),
          ),
      ],
    ),
  );
}

/// A shelf's name.
class PcSection extends StatelessWidget {
  const PcSection(this.text, {super.key, this.trailing, this.inset = true});

  /// Off inside something that has the page's side space already.
  final bool inset;
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(inset ? PcSize.gutter : 0, px(28), inset ? PcSize.gutter : 0, px(10)),
    child: Row(
      children: [
        Expanded(child: Semantics(header: true, child: Text(text, style: PcType.section))),
        ?trailing,
      ],
    ),
  );
}

/// A thin line you can drag, click, scroll over or move with the arrow keys.
class PcSlider extends StatefulWidget {
  const PcSlider({super.key, required this.value, required this.onChanged, this.onChangeEnd, required this.name, required this.say, this.step = 0.05, this.hint, this.wheel = false, this.amber = false, this.colors});

  /// The colours it moves through, drawn as its line.
  final List<Color>? colors;

  /// Amber even when the mouse is elsewhere (the song's own line).
  final bool amber;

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

  /// The theme's own handle, over the drawn one.
  Widget _thumb(bool shown, Widget line) {
    final f = shown ? themeArt(ThemeArt.thumb) : null;
    if (f == null) return line;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        line,
        Positioned.fill(
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (context, box) => Stack(
                clipBehavior: Clip.none,
                children: [Positioned(left: box.maxWidth * widget.value.clamp(0.0, 1.0) - px(10), top: box.maxHeight / 2 - px(10), child: ThemePicture(f, width: px(20), height: px(20)))],
              ),
            ),
          ),
        ),
      ],
    );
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
                      ThemeEffects.instance.cue(ThemeCue.drag);
                      setState(() => _at = _of(d.localPosition));
                    }
                  : null,
              onHorizontalDragEnd: on
                  ? (_) {
                      setState(() => _drag = false);
                      ThemeEffects.instance.cue(ThemeCue.drop);
                      widget.onChangeEnd?.call(widget.value);
                    }
                  : null,
              child: _thumb(active && widget.colors == null, CustomPaint(
                size: Size(double.infinity, px(24)),
                painter: _SliderPainter(widget.value.clamp(0.0, 1.0), active, _focus, on, _at == null || widget.hint == null ? null : widget.hint!(_at!), _at ?? 0, widget.amber, widget.colors),
              )),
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
  _SliderPainter(this.v, this.active, this.focus, this.on, this.hint, this.at, this.amber, this.colors);
  final List<Color>? colors;
  final double v, at;
  final bool active, focus, on, amber;
  final String? hint;

  @override
  void paint(Canvas c, Size s) {
    final y = s.height / 2;
    final line = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = px(4);
    final x = s.width * v;
    if (colors != null) {
      final r = Rect.fromLTWH(0, y - px(6), s.width, px(12));
      c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(px(6))), Paint()..shader = LinearGradient(colors: colors!).createShader(r));
      final knob = Offset(x.clamp(px(8), s.width - px(8)), y);
      c.drawCircle(knob, px(9), Paint()..color = SereneColors.ground);
      c.drawCircle(knob, px(7), Paint()..color = SereneColors.ink);
    } else {
      c.drawLine(Offset(0, y), Offset(s.width, y), line..color = SereneColors.track);
    }
    if (on && v > 0 && colors == null) c.drawLine(Offset(0, y), Offset(x, y), line..color = active || amber ? SereneColors.on : SereneColors.ink);
    if (active && colors == null) c.drawCircle(Offset(x, y), px(6), Paint()..color = SereneColors.ink);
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
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(left, y - px(12) - h, w, h), Radius.circular(px(4))), Paint()..color = PcColors.flyout);
      t.paint(c, Offset(left + px(8), y - px(12) - h + px(3)));
    }
  }

  @override
  bool shouldRepaint(_SliderPainter o) => o.v != v || o.active != active || o.focus != focus || o.on != on || o.hint != hint || o.at != at || o.colors != colors;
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
          child: Text(message, style: PcType.row.copyWith(color: PcColors.quiet, height: 1.5)),
        ),
        if (action != null) ...[SizedBox(height: px(18)), PcButton(action!, onTap: onAction)],
      ],
    ),
  );
}

/// A box to type in. The line under it turns white while it has the keyboard.
class PcField extends StatefulWidget {
  const PcField({super.key, this.controller, required this.hint, this.onClear, this.obscure = false, this.keyboardType, this.autofillHints, this.focus, this.onChanged, this.onSubmitted, this.onTap, this.width, this.icon, this.trailing, this.autofocus = false, this.height = 32, this.label});
  final TextEditingController? controller;
  final String hint;
  final VoidCallback? onClear;

  /// A password.
  final bool obscure;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final FocusNode? focus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final double? width;
  final SereneIconData? icon;

  /// At the right end while the box is empty.
  final Widget? trailing;
  final bool autofocus;
  final double height;
  final String? label;

  @override
  State<PcField> createState() => _PcFieldState();
}

class _PcFieldState extends State<PcField> {
  late final _own = FocusNode();
  late final _ownText = TextEditingController();
  FocusNode get _focus => widget.focus ?? _own;
  TextEditingController get _text => widget.controller ?? _ownText;

  @override
  void dispose() {
    _own.dispose();
    _ownText.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_text, _focus]),
    builder: (context, _) {
      final on = _focus.hasFocus;
      return Container(
        width: widget.width,
        height: px(widget.height),
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(borderRadius: PcRadius.control, border: Border.all(color: PcColors.line, width: px(1))),
        decoration: BoxDecoration(color: on ? PcColors.content : Skin.or(const Color(0x33000000), (s) => s.light ? s.card.withValues(alpha: 0.7) : const Color(0x33000000)), borderRadius: PcRadius.control),
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.only(left: px(10), right: px(4)),
                child: Row(
                  children: [
                    if (widget.icon != null) ...[SereneIcon(widget.icon!, size: px(15), color: PcColors.quiet), SizedBox(width: px(10))],
                    Expanded(
                      child: Semantics(
                        label: widget.label ?? widget.hint,
                        child: TextField(
                          controller: _text,
                          obscureText: widget.obscure,
                          keyboardType: widget.keyboardType,
                          autofillHints: widget.autofillHints,
                          focusNode: _focus,
                          autofocus: widget.autofocus,
                          onChanged: widget.onChanged,
                          onSubmitted: widget.onSubmitted,
                          onTap: widget.onTap,
                          style: PcType.row.copyWith(fontSize: px(13)),
                          cursorColor: SereneColors.ink,
                          cursorWidth: px(1),
                          decoration: InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            // The whole height takes the click.
                            contentPadding: EdgeInsets.symmetric(vertical: px((widget.height - 17) / 2)),
                            hintText: widget.hint,
                            hintStyle: PcType.row.copyWith(fontSize: px(13), color: PcColors.quiet),
                          ),
                        ),
                      ),
                    ),
                    if (_text.text.isNotEmpty && !widget.obscure)
                      PcIcon(SereneIcons.close, name: 'Clear', size: 24, glyph: 13, onTap: () {
                        _text.clear();
                        widget.onChanged?.call('');
                        widget.onClear?.call();
                      })
                    else
                      ?widget.trailing,
                  ],
                ),
              ),
            ),
            if (on) Positioned(left: 0, right: 0, bottom: 0, height: px(2), child: ColoredBox(color: SereneColors.ink)),
          ],
        ),
      );
    },
  );
}

/// A box with a tick, and what it does beside it.
class PcCheck extends StatelessWidget {
  const PcCheck(this.text, {super.key, required this.value, required this.onChanged});
  final String text;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Semantics(
    checked: value,
    child: PcTap(
      onTap: () => onChanged(!value),
      hover: SereneColors.transparent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: px(16),
            height: px(16),
            decoration: BoxDecoration(
              color: value ? SereneColors.ink : SereneColors.transparent,
              borderRadius: BorderRadius.circular(px(3)),
              border: Border.all(color: value ? SereneColors.ink : PcColors.quiet, width: px(1)),
            ),
            child: value ? Center(child: SereneIcon(SereneIcons.checkBold, size: px(12), color: SereneColors.ground)) : null,
          ),
          SizedBox(width: px(10)),
          Flexible(child: Text(text, style: PcType.cell)),
        ],
      ),
    ),
  );
}

/// The name above a group of settings.
class PcGroupName extends StatelessWidget {
  const PcGroupName(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: px(24), bottom: px(8)),
    child: Semantics(header: true, child: Text(text, style: PcType.rowStrong)),
  );
}

/// Rows that belong together, with a thin line between them.
class PcGroup extends StatelessWidget {
  const PcGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: PcRadius.group,
    child: ColoredBox(
      color: PcColors.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, c) in children.indexed)
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: PcColors.line, width: px(1)))),
              child: c,
            ),
        ],
      ),
    ),
  );
}

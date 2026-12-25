/// Menus and flyouts: right-click menus with their shortcuts and submenus, the
/// lists that drop from a button, and small panels above the player.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design.dart';
import 'pc_kit.dart';

/// One line of a menu; null in the list draws a dividing line.
class PcMenuItem {
  const PcMenuItem(this.icon, this.text, this.run, {this.keys, this.sub, this.leading, this.checked});
  final SereneIconData? icon;
  final String text;
  final VoidCallback? run;

  /// Its keyboard shortcut.
  final String? keys;

  /// The menu it opens beside itself.
  final List<PcMenuItem?>? sub;

  /// Drawn in place of [icon] (a playlist's cover).
  final Widget? leading;

  /// One of a list of choices: the chosen one has a tick.
  final bool? checked;
}

/// Opens a menu with its corner at [at] (a place in the window).
Future<void> showPcMenu(BuildContext context, Offset at, List<PcMenuItem?> items, {double width = 0}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final box = nav.overlay!.context.findRenderObject()! as RenderBox;
  final run = await nav.push(_LayerRoute<VoidCallback>((_) => _Menu(items: items, at: box.globalToLocal(at), width: width)));
  run?.call();
}

/// Opens a menu under the thing [context] draws.
Future<void> showPcMenuUnder(BuildContext context, List<PcMenuItem?> items, {bool asWide = false}) {
  final box = context.findRenderObject()! as RenderBox;
  return showPcMenu(context, box.localToGlobal(Offset(0, box.size.height + px(4))), items, width: asWide ? box.size.width : 0);
}

/// Opens a panel by the thing [context] draws: above it when it is low in the window.
Future<T?> showPcFlyout<T>(BuildContext context, {required WidgetBuilder builder, double width = 290}) {
  final nav = Navigator.of(context, rootNavigator: true);
  final layer = nav.overlay!.context.findRenderObject()! as RenderBox;
  final box = context.findRenderObject()! as RenderBox;
  final by = layer.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
  return nav.push(
    _LayerRoute<T>(
      (context) => _Closable(
        child: CustomSingleChildLayout(
          delegate: _ByPlace(by),
          child: _Panel(width: px(width), child: Padding(padding: EdgeInsets.all(px(12)), child: Builder(builder: builder))),
        ),
      ),
    ),
  );
}

class _LayerRoute<T> extends PopupRoute<T> {
  _LayerRoute(this.child);
  final WidgetBuilder child;
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => false;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 90);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 60);
  @override
  Widget buildPage(BuildContext context, Animation<double> a, Animation<double> b) => Material(type: MaterialType.transparency, child: DefaultTextStyle(style: PcType.row, child: child(context)));
  @override
  Widget buildTransitions(BuildContext context, Animation<double> a, Animation<double> b, Widget child) => MediaQuery.disableAnimationsOf(context) ? child : FadeTransition(opacity: a, child: child);
}

/// A press anywhere else, or Esc, closes what is open.
class _Closable extends StatelessWidget {
  const _Closable({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop()},
    child: Focus(
      autofocus: true,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(behavior: HitTestBehavior.opaque, onPointerDown: (_) => Navigator.of(context).maybePop()),
          child,
        ],
      ),
    ),
  );
}

/// Beside [by], its right edge on the same line, and always inside the window.
class _ByPlace extends SingleChildLayoutDelegate {
  _ByPlace(this.by);
  final Rect by;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints.loose(Size(c.maxWidth - px(16), c.maxHeight - px(16)));
  @override
  Offset getPositionForChild(Size s, Size child) {
    final below = by.bottom + px(8) + child.height <= s.height - px(8);
    final x = by.center.dx - child.width / 2;
    final y = below ? by.bottom + px(8) : by.top - px(8) - child.height;
    return Offset(x.clamp(px(8), s.width - child.width - px(8)), y.clamp(px(8), s.height - child.height - px(8)));
  }

  @override
  bool shouldRelayout(_ByPlace old) => old.by != by;
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.width});
  final Widget child;
  final double? width;
  @override
  Widget build(BuildContext context) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: Container(width: width, decoration: pcFlyoutBox, child: Material(type: MaterialType.transparency, child: child)),
  );
}

class _Menu extends StatefulWidget {
  const _Menu({required this.items, required this.at, required this.width});
  final List<PcMenuItem?> items;
  final Offset at;
  final double width;
  @override
  State<_Menu> createState() => _MenuState();
}

class _MenuState extends State<_Menu> {
  final _layer = GlobalKey();
  late final _rows = [for (final _ in widget.items) GlobalKey()];

  /// The line the mouse or the arrow keys are on, in the menu and in its submenu.
  int? _at, _subAt;

  /// The line whose submenu is open, and where that line is.
  int? _open;
  Rect _by = Rect.zero;

  List<PcMenuItem?>? get _sub => _open == null ? null : widget.items[_open!]?.sub;

  void _openSub(int i, {bool first = false}) {
    final row = _rows[i].currentContext!.findRenderObject()! as RenderBox;
    final layer = _layer.currentContext!.findRenderObject()! as RenderBox;
    setState(() {
      _open = i;
      _by = layer.globalToLocal(row.localToGlobal(Offset.zero)) & row.size;
      _subAt = first ? 0 : null;
    });
  }

  void _pick(PcMenuItem i) {
    if (i.run != null) Navigator.of(context).pop(i.run);
  }

  static int? _step(List<PcMenuItem?> all, int? at, int by) {
    var i = at ?? (by > 0 ? -1 : all.length);
    for (var n = 0; n < all.length; n++) {
      i = (i + by) % all.length;
      if (all[i] != null) return i;
    }
    return at;
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final sub = _subAt != null ? _sub : null;
    void move(int by) => setState(() => sub != null ? _subAt = _step(sub, _subAt, by) : _at = _step(widget.items, _at, by));
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        move(1);
      case LogicalKeyboardKey.arrowUp:
        move(-1);
      case LogicalKeyboardKey.arrowRight when _at != null && widget.items[_at!]?.sub != null:
        _openSub(_at!, first: true);
      case LogicalKeyboardKey.arrowLeft when _open != null:
        setState(() => _open = _subAt = null);
      case LogicalKeyboardKey.escape:
        _open != null ? setState(() => _open = _subAt = null) : Navigator.of(context).pop();
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter || LogicalKeyboardKey.space:
        if (sub != null) {
          _pick(sub[_subAt!]!);
        } else if (_at != null) {
          widget.items[_at!]!.sub != null ? _openSub(_at!, first: true) : _pick(widget.items[_at!]!);
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final sub = _sub;
    return Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: Stack(
        key: _layer,
        fit: StackFit.expand,
        children: [
          Listener(behavior: HitTestBehavior.opaque, onPointerDown: (_) => Navigator.of(context).maybePop()),
          CustomSingleChildLayout(
            delegate: _AtPlace(widget.at),
            child: _list(
              widget.items,
              keys: _rows,
              on: (i) => _at == i || _open == i,
              enter: (i) {
                setState(() {
                  _at = i;
                  _subAt = null;
                  if (_open != i) _open = null;
                });
                if (widget.items[i]!.sub != null) _openSub(i);
              },
              width: widget.width,
            ),
          ),
          if (sub != null)
            CustomSingleChildLayout(
              delegate: _BesideRow(_by),
              child: _list(sub, on: (i) => _subAt == i, enter: (i) => setState(() => _subAt = i)),
            ),
        ],
      ),
    );
  }

  Widget _list(List<PcMenuItem?> items, {List<GlobalKey>? keys, required bool Function(int) on, required ValueChanged<int> enter, double width = 0}) => _Panel(
    child: ConstrainedBox(
      constraints: BoxConstraints(minWidth: width > 0 ? width : px(200), maxWidth: px(360)),
      child: IntrinsicWidth(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(px(4)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, m) in items.indexed)
                if (m == null)
                  Padding(padding: EdgeInsets.symmetric(vertical: px(4)), child: SizedBox(height: px(1), child: const ColoredBox(color: PcColors.line)))
                else
                  _Line(key: keys?[i], item: m, on: on(i), onEnter: () => enter(i), onTap: () => m.sub != null ? _openSub(i) : _pick(m)),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line({super.key, required this.item, required this.on, required this.onEnter, required this.onTap});
  final PcMenuItem item;
  final bool on;
  final VoidCallback onEnter, onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: item.checked,
    label: item.text,
    excludeSemantics: true,
    onTap: onTap,
    child: MouseRegion(
      onEnter: (e) {
        if (e.kind == PointerDeviceKind.mouse) onEnter();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: px(32),
          padding: EdgeInsets.symmetric(horizontal: px(10)),
          decoration: BoxDecoration(color: on ? PcColors.selected : null, borderRadius: PcRadius.control),
          child: Row(
            children: [
              if (item.checked != null)
                SizedBox(width: px(24), child: item.checked! ? Align(alignment: Alignment.centerLeft, child: SereneIcon(SereneIcons.check, size: px(14), color: SereneColors.ink)) : null)
              else if (item.leading != null || item.icon != null) ...[
                SizedBox(width: px(18), child: Center(child: item.leading ?? SereneIcon(item.icon!, size: px(15), color: SereneColors.ink))),
                SizedBox(width: px(10)),
              ],
              Expanded(child: Text(item.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell)),
              if (item.keys != null) Padding(padding: EdgeInsets.only(left: px(24)), child: Text(item.keys!, style: PcType.meta)),
              if (item.sub != null) Padding(padding: EdgeInsets.only(left: px(24)), child: SereneIcon(SereneIcons.chevronRight, size: px(13), color: PcColors.quiet)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// At the pointer, moved back into the window where it would fall out of it.
class _AtPlace extends SingleChildLayoutDelegate {
  _AtPlace(this.at);
  final Offset at;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints.loose(Size(c.maxWidth - px(16), c.maxHeight - px(16)));
  @override
  Offset getPositionForChild(Size s, Size child) => Offset(at.dx.clamp(px(8), s.width - child.width - px(8)), at.dy.clamp(px(8), s.height - child.height - px(8)));
  @override
  bool shouldRelayout(_AtPlace old) => old.at != at;
}

class _BesideRow extends SingleChildLayoutDelegate {
  _BesideRow(this.by);
  final Rect by;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints.loose(Size(c.maxWidth, c.maxHeight - px(16)));
  @override
  Offset getPositionForChild(Size s, Size child) {
    final right = by.right + px(2);
    final x = right + child.width <= s.width - px(8) ? right : by.left - px(2) - child.width;
    return Offset(x.clamp(0.0, s.width), (by.top - px(5)).clamp(px(8), s.height - child.height - px(8)));
  }

  @override
  bool shouldRelayout(_BesideRow old) => old.by != by;
}

/// A box showing the chosen option; clicking it lists the others.
class PcDropdown<T> extends StatelessWidget {
  const PcDropdown({super.key, required this.options, required this.value, required this.onChanged, this.name, this.width = 160});
  final List<(T, String)> options;
  final T value;

  /// Null: greyed out.
  final ValueChanged<T>? onChanged;

  /// What is being chosen, for screen readers.
  final String? name;

  /// Null: as wide as the space it is given.
  final double? width;

  @override
  Widget build(BuildContext context) {
    final now = options.where((o) => o.$1 == value).firstOrNull?.$2 ?? '';
    final on = onChanged != null;
    return PcTap(
      label: name == null ? now : '$name, $now',
      onTap: on
          ? () => showPcMenuUnder(context, asWide: true, [
              for (final (v, text) in options) PcMenuItem(null, text, () => onChanged!(v), checked: v == value),
            ])
          : null,
      color: SereneColors.fill,
      child: Container(
        width: width == null ? null : px(width!),
        height: PcSize.control,
        padding: EdgeInsets.symmetric(horizontal: px(10)),
        decoration: BoxDecoration(borderRadius: PcRadius.control, border: Border.all(color: PcColors.line, width: px(1))),
        child: Row(
          children: [
            Expanded(child: Text(now, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: on ? null : SereneColors.ink3))),
            RotatedBox(quarterTurns: 1, child: SereneIcon(SereneIcons.chevronRight, size: px(13), color: PcColors.quiet)),
          ],
        ),
      ),
    );
  }
}

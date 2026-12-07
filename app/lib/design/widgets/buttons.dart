import 'package:flutter/material.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';

/// Shared pressable surface: fills with [color], switches to [pressed] while held.
/// Pills only (stadium) or circles. Building block for buttons, chips and rows.
class PressableSurface extends StatefulWidget {
  const PressableSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color = SereneColors.transparent,
    this.pressed = SereneColors.surface2,
    this.circle = false,
    this.borderRadius = SereneRadii.pill,
    this.borderColor,
    this.borderWidth = 3 / 2.7,
    this.height,
    this.width,
    this.padding,
    this.alignment,
  });
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color color;
  final Color pressed;
  final bool circle;
  final BorderRadius borderRadius;
  final Color? borderColor;
  final double borderWidth;
  final double? height;
  final double? width;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;
  @override
  State<PressableSurface> createState() => _PressableSurfaceState();
}

class _PressableSurfaceState extends State<PressableSurface> {
  bool _down = false;
  void _set(bool v) {
    if (widget.onTap != null && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final bg = _down ? widget.pressed : widget.color;
    final border = widget.borderColor == null ? null : Border.all(color: widget.borderColor!, width: widget.borderWidth);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        height: widget.height,
        width: widget.width,
        padding: widget.padding,
        alignment: widget.alignment,
        decoration: BoxDecoration(
          color: bg,
          border: border,
          shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: widget.circle ? null : widget.borderRadius,
        ),
        child: widget.child,
      ),
    );
  }
}

enum ButtonKind { primary, secondary, outline, amber }

/// Full-pill button (tokens.css `.pill-btn`): 110 px high, 44 px side padding, 16 px
/// gap, 700 34 px text. [small] is the 84 px pill with 32 px padding and 30 px text
/// ("Get all 38", board 05). Board 04's `.pill-btn.sm` is 90 px with 36 px padding:
/// `small: true, height: dp(90), sidePadding: dp(36)`. Icons are 40 px by default (Play 40, Shuffle 38 in board 05).
/// Base for [PrimaryButton] and [SecondaryButton].
class SerenePillButton extends StatelessWidget {
  const SerenePillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = ButtonKind.primary,
    this.icon,
    this.small = false,
    this.expand = false,
    this.iconSize,
    this.color,
    this.height,
    this.sidePadding,
  });
  final String label;
  final VoidCallback? onPressed;
  final ButtonKind kind;

  /// A [SereneIconData] (an old Material IconData still works while screens move over).
  final Object? icon;
  final bool small;
  final bool expand;
  final double? iconSize;

  /// Override the fill (e.g. surface-2 for the small pill inside a surface pill).
  final Color? color;

  /// Override the pill height / side padding (defaults: 110 / 44, small 84 / 32).
  final double? height;
  final double? sidePadding;

  @override
  Widget build(BuildContext context) {
    final (bg, pressed, fg, border) = switch (kind) {
      ButtonKind.primary => (SereneColors.ink, SereneColors.inkPressed, SereneColors.ground, null),
      ButtonKind.secondary => (SereneColors.surface, SereneColors.surface2, SereneColors.ink, null),
      ButtonKind.outline => (SereneColors.transparent, SereneColors.fill, SereneColors.ink, SereneColors.outline),
      ButtonKind.amber => (SereneColors.amber, SereneColors.amberPressed, SereneColors.ground, null),
    };
    final style = small ? SereneType.buttonSmall : SereneType.button;
    final disabled = onPressed == null;
    return Opacity(
      opacity: disabled ? 0.4 : 1,
      child: PressableSurface(
        onTap: onPressed,
        color: color ?? bg,
        pressed: pressed,
        borderColor: border,
        height: height ?? (small ? dp(84) : SereneSpace.pillH),
        padding: EdgeInsets.symmetric(horizontal: sidePadding ?? (small ? dp(32) : dp(44))),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[sereneGlyph(icon, size: iconSize ?? dp(small ? 34 : 40), color: fg), SizedBox(width: dp(16))],
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.copyWith(color: fg))),
          ],
        ),
      ),
    );
  }
}

/// Ink-filled primary pill ("Add a source", "Play", "Done").
class PrimaryButton extends SerenePillButton {
  const PrimaryButton({super.key, required super.label, required super.onPressed, super.icon, super.small, super.expand, super.iconSize, super.height, super.sidePadding})
      : super(kind: ButtonKind.primary);
}

/// Surface-filled pill, or outline when [outlined] ("Play files on this phone", "Shuffle", "Remove all").
class SecondaryButton extends SerenePillButton {
  const SecondaryButton({super.key, required super.label, required super.onPressed, super.icon, super.small, super.expand, super.iconSize, super.color, super.height, super.sidePadding, bool outlined = false})
      : super(kind: outlined ? ButtonKind.outline : ButtonKind.secondary);
}

/// Round icon button (tokens.css `.round-btn`): 96 px circle of ink at 8% with a
/// 44 px ink2 icon. Back, search, more, close. [filled] makes it an ink disc with a
/// ground icon (the "+" on Library); [amber] for active states; [iconColor] for the
/// ink back arrow on content pages.
class IconCircleButton extends StatelessWidget {
  const IconCircleButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.amber = false,
    this.size = SereneSpace.roundBtn,
    this.tooltip,
    this.surface = false,
    this.iconColor,
    this.iconSize,
  });

  /// A [SereneIconData] (an old Material IconData still works while screens move over).
  final Object icon;
  final Color? iconColor;

  /// 44/96 of the button by default.
  final double? iconSize;
  final VoidCallback? onPressed;
  final bool filled;
  final bool amber;
  final double size;
  final String? tooltip;

  /// Use the surface colour instead of ink at 8% (88 px "remove" buttons in lists).
  final bool surface;

  @override
  Widget build(BuildContext context) {
    final bg = filled ? SereneColors.ink : amber ? SereneColors.amber : surface ? SereneColors.surface : SereneColors.fill;
    final fg = iconColor ?? ((filled || amber) ? SereneColors.ground : SereneColors.ink2);
    Widget w = PressableSurface(
      onTap: onPressed,
      circle: true,
      color: bg,
      pressed: (filled || amber) ? bg.withValues(alpha: 0.85) : SereneColors.surface2,
      width: size,
      height: size,
      alignment: Alignment.center,
      child: sereneGlyph(icon, size: iconSize ?? size * 44 / 96, color: fg),
    );
    if (tooltip != null) w = Semantics(button: true, label: tooltip, child: w);
    return w;
  }
}

/// Filter pill (tokens.css `.chip`): 96 px high, 36 px padding, 400 30 px text in ink
/// 80% on ink 8%. Selected = ink fill with ground 700 text (or amber when [amber]).
/// Library (Playlists, Albums...), Home (All, Mixes...), Search (All, Songs...), sleep timer (15 min...).
class SereneChip extends StatelessWidget {
  const SereneChip({super.key, required this.label, this.selected = false, this.onTap, this.icon, this.amber = false});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  /// A [SereneIconData] (an old Material IconData still works).
  final Object? icon;
  final bool amber;
  @override
  Widget build(BuildContext context) {
    final on = selected;
    final bg = on ? (amber ? SereneColors.amber : SereneColors.ink) : SereneColors.fill;
    final style = on ? SereneType.chipOn : SereneType.chip;
    return PressableSurface(
      onTap: onTap,
      color: bg,
      pressed: on ? bg : SereneColors.fillStrong,
      height: SereneSpace.chipH,
      padding: EdgeInsets.symmetric(horizontal: dp(36)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[sereneGlyph(icon, size: dp(38), color: style.color), SizedBox(width: dp(14))],
        Text(label, style: style),
      ]),
    );
  }
}

/// Horizontal row of chips with 18 px gaps; scrolls when too wide. Pads by the gutter.
class ChipRow extends StatelessWidget {
  const ChipRow({super.key, required this.labels, required this.selected, required this.onSelected, this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter)});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: SereneSpace.chipH,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: padding,
          itemCount: labels.length,
          separatorBuilder: (_, _) => SizedBox(width: dp(18)),
          itemBuilder: (_, i) => SereneChip(label: labels[i], selected: i == selected, onTap: () => onSelected(i)),
        ),
      );
}

/// Segmented choice (tokens.css `.seg`): surface pill track, 8 px padding, 4 px gaps,
/// 84 px pill thumbs; 400 30 px ink2, the chosen one ink with ground 700 text.
class SegmentedChoice extends StatelessWidget {
  const SegmentedChoice({super.key, required this.options, required this.selected, required this.onChanged});
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.all(dp(8)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) SizedBox(width: dp(4)),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: SereneMotion.quick,
                  height: SereneSpace.segH,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: i == selected ? SereneColors.ink : SereneColors.transparent, borderRadius: SereneRadii.pill),
                  child: Text(options[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (i == selected ? SereneType.chipOn : SereneType.chip.copyWith(color: SereneColors.ink2))),
                ),
              ),
            ),
          ],
        ]),
      );
}

/// Search field (board 05 `.field`): 110 px pill of #1a1e24, 40 px left / 30 px right
/// padding, 22 px gaps, a 52 px ink2 magnifier, 400 40 px text, a 3 x 48 px amber
/// caret, and a 72 px round clear button with a 34 px cross.
///
/// [settings] is the quieter Settings search pill (board 01): surface fill, 40 px
/// padding, 20 px gap, a 44 px ink3 magnifier and 400 34 px ink3 hint.
class SearchField extends StatelessWidget {
  const SearchField({super.key, this.controller, this.hint = 'Search', this.onChanged, this.onClear, this.autofocus = false, this.focusNode, this.settings = false, this.onTap, this.readOnly = false});
  final bool settings;
  final VoidCallback? onTap;
  final bool readOnly;
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;
  final bool autofocus;
  final FocusNode? focusNode;
  @override
  Widget build(BuildContext context) => Container(
        height: SereneSpace.searchH,
        padding: EdgeInsets.only(left: dp(40), right: dp(onClear == null ? (settings ? 40 : 30) : 19)),
        decoration: BoxDecoration(color: settings ? SereneColors.surface : SereneColors.field, borderRadius: SereneRadii.pill),
        child: Row(children: [
          SereneIcon(SereneIcons.search, size: dp(settings ? 44 : 52), color: settings ? SereneColors.ink3 : SereneColors.ink2),
          SizedBox(width: dp(settings ? 20 : 22)),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              onChanged: onChanged,
              onTap: onTap,
              readOnly: readOnly,
              cursorColor: SereneColors.amber,
              cursorWidth: dp(3),
              cursorHeight: dp(48),
              cursorRadius: Radius.circular(dp(2)),
              style: settings ? SereneType.row.copyWith(fontSize: dp(34), height: 1.2) : SereneType.field,
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: (settings ? SereneType.row.copyWith(fontSize: dp(34), height: 1.2) : SereneType.field).copyWith(color: SereneColors.ink3),
              ),
            ),
          ),
          if (onClear != null) ...[SizedBox(width: dp(22)), IconCircleButton(icon: SereneIcons.close, onPressed: onClear, size: dp(72), iconSize: dp(34))],
        ]),
      );
}

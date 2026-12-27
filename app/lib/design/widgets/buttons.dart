import 'package:flutter/material.dart';
import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../fit.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';
import 'controls.dart';
import 'dialog.dart' show SereneDialogScope;
import 'fit_label.dart';
export 'fit_label.dart';
import 'pressable.dart';
import 'package:serene_music/design/theme/skin.dart';

/// Shared pressable surface: fills with [color], switches to [pressed] the moment a finger
/// lands, fades back over 150 ms, sinks to 97% and acts on lift (built on [SerenePressable]).
/// Pills only (stadium) or circles. Building block for buttons, chips and rows.
class PressableSurface extends StatelessWidget {
  const PressableSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color = SereneColors.transparent,
    this._pressed,
    this.circle = false,
    this.borderRadius = SereneRadii.pill,
    this.borderColor,
    this.borderWidth = 3 / 2.7,
    this.height,
    this.width,
    this.padding,
    this.alignment,
    this.minHeight,
    this.touchMinWidth,
    this.touchMinHeight,
    this.semanticLabel,
    this.button = false,
    this.selected,
    this.announceWhenDisabled = false,
  });
  final Widget child;

  /// What a screen reader says. Null reads the text inside.
  final String? semanticLabel;

  /// Announce as a button (pills, chips, tappable cards); off for a plain list row.
  final bool button;

  /// Reads as chosen (a chip, a tab). Null says nothing about it.
  final bool? selected;

  /// Still announce (dimmed) when [onTap] is null, for a greyed-out button.
  final bool announceWhenDisabled;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color color;
  final Color? _pressed;
  Color get pressed => _pressed ?? SereneColors.surface2;
  final bool circle;
  final BorderRadius borderRadius;
  final Color? borderColor;
  final double borderWidth;
  final double? height;

  /// Lets the surface grow with big text instead of clipping.
  final double? minHeight;

  /// Invisible touch area (see [SerenePressable.touchMinWidth]).
  final double? touchMinWidth;
  final double? touchMinHeight;
  final double? width;
  final EdgeInsetsGeometry? padding;
  final AlignmentGeometry? alignment;

  @override
  Widget build(BuildContext context) {
    final side = borderColor == null ? BorderSide.none : BorderSide(color: borderColor!, width: borderWidth);
    final ShapeBorder shape = circle
        ? CircleBorder(side: side)
        : (borderRadius == SereneRadii.pill ? StadiumBorder(side: side) : RoundedRectangleBorder(borderRadius: borderRadius, side: side));
    Widget inner = child;
    if (alignment != null) inner = Align(alignment: alignment!, child: inner);
    if (padding != null) inner = Padding(padding: padding!, child: inner);
    if (minHeight != null) inner = ConstrainedBox(constraints: BoxConstraints(minHeight: minHeight!), child: inner);
    return SerenePressable(
      onTap: onTap,
      onLongPress: onLongPress,
      shape: shape,
      color: color,
      pressedColor: pressed,
      semanticLabel: semanticLabel,
      button: button,
      selected: selected,
      announceWhenDisabled: announceWhenDisabled,
      width: width,
      height: height,
      touchMinWidth: touchMinWidth,
      touchMinHeight: touchMinHeight,
      child: inner,
    );
  }
}

enum ButtonKind { primary, secondary, outline, amber }

/// Full-pill button: 48 real dp high, 20 dp side padding, a 20 dp icon, 10 dp gap, 700 16 sp
/// text. [small] is a 40 dp pill; both have a 48 dp touch area (the minimum a thumb can hit).
/// [height] and [sidePadding] still override (layout units), but callers should not.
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
    if (isDesktop) {
      // Only as wide as asked: a PC button is as wide as its words.
      if (expand && SereneDialogScope.maybeOf(context) != null) return PcButton(label, onTap: onPressed, icon: pcGlyph(icon), wide: true, strong: kind == ButtonKind.primary || kind == ButtonKind.amber);
      return Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: PcButton(label, onTap: onPressed, icon: pcGlyph(icon), strong: kind == ButtonKind.primary || kind == ButtonKind.amber),
      );
    }
    double r(double v) => SereneFit.realDp(context, v);
    final (bg, pressed, fg, border) = switch (kind) {
      ButtonKind.primary => (SereneColors.strong, Skin.or(SereneColors.inkPressed, (s) => s.hot), SereneColors.onStrong, null),
      ButtonKind.secondary => (SereneColors.surface, SereneColors.surface2, SereneColors.ink, null),
      ButtonKind.outline => (SereneColors.transparent, SereneColors.fill, SereneColors.ink, SereneColors.outline),
      ButtonKind.amber => (SereneColors.on, SereneColors.onPressed, SereneColors.ground, null),
    };
    final style = small ? SereneType.buttonSmall : SereneType.button;
    final disabled = onPressed == null;
    return Opacity(
      opacity: disabled ? 0.4 : 1,
      child: PressableSurface(
        onTap: onPressed,
        button: true,
        announceWhenDisabled: true,
        color: color ?? bg,
        pressed: pressed,
        borderColor: border,
        minHeight: height ?? r(small ? SereneSizes.pillButtonSmall : SereneSizes.pillButton),
        touchMinHeight: SereneFit.minTapOf(context),
        padding: EdgeInsets.symmetric(horizontal: sidePadding ?? r(small ? SereneSizes.pillSidePad - 6 : SereneSizes.pillSidePad)),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[sereneGlyph(icon, size: iconSize ?? r(small ? SereneSizes.pillIcon - 2 : SereneSizes.pillIcon), color: fg), SizedBox(width: r(10))],
            // One line: the text shrinks to fit when the width is capped (the button never changes size).
            Flexible(child: SereneFitLabel(label, style: style.copyWith(color: fg))),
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

/// Which colour a [SereneTextButton] uses.
enum TextButtonTone { amber, ink }

/// Text-only action ("Show more", "Clear all", "Change cover", "+ 4 more"): amber (or ink)
/// text with no fill. The text keeps its own size; the tap target is at least 48 real dp
/// each way. It dips on press like every pressable. The label is one line and shrinks to
/// fit when the width is capped (see [SereneFitLabel]); a screen reader hears the full text
/// as a button.
class SereneTextButton extends StatelessWidget {
  const SereneTextButton(this.label, {super.key, required this.onPressed, this.tone = TextButtonTone.amber, this.strong = true});
  final String label;
  final VoidCallback? onPressed;
  final TextButtonTone tone;

  /// Bold (rowStrong, default) or the quiet meta style.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    if (isDesktop) return Align(alignment: Alignment.centerLeft, widthFactor: 1, heightFactor: 1, child: PcButton(label, onTap: onPressed, quiet: true));
    final tap = SereneFit.minTapOf(context);
    final colour = tone == TextButtonTone.amber ? SereneColors.on : SereneColors.ink;
    final base = strong ? SereneType.rowStrong : SereneType.meta;
    return Opacity(
      opacity: onPressed == null ? 0.4 : 1,
      child: SerenePressable(
        onTap: onPressed,
        semanticLabel: label,
        announceWhenDisabled: true,
        pressedColor: SereneColors.fill,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: tap, minWidth: tap),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 12)),
            child: Center(widthFactor: 1, heightFactor: 1, child: SereneFitLabel(label, style: base.copyWith(color: colour), textAlign: TextAlign.start)),
          ),
        ),
      ),
    );
  }
}

/// Round icon button (tokens.css `.round-btn`): a 40 real dp circle of ink at 8% (inside a
/// 48 dp touch area) with a 22 dp ink2 glyph (when [size] is given the glyph is half of it). Back, search, more, close. [filled] makes it an ink disc with a
/// ground icon (the "+" on Library); [amber] for active states; [iconColor] for the
/// ink back arrow on content pages.
class IconCircleButton extends StatelessWidget {
  const IconCircleButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.amber = false,
    this.size,
    this.tooltip,
    this.surface = false,
    this.iconColor,
    this.iconSize,
    this.semanticLabel,
  });

  /// A [SereneIconData] (an old Material IconData still works while screens move over).
  final Object icon;

  /// What a screen reader says ("Back", "Close", "More"). Falls back to [tooltip], then to
  /// a name made from the icon (back, close, more, search, add, play...), so an icon-only
  /// button is never silent. Pass your own where the icon is not enough ("Edit playlist").
  final String? semanticLabel;
  final Color? iconColor;

  /// 22 real dp by default (half the button when [size] is given).
  final double? iconSize;
  final VoidCallback? onPressed;
  final bool filled;
  final bool amber;
  /// Layout units of the drawn circle; null means 40 real dp. The touch area is at least 48 real dp either way.
  final double? size;
  final String? tooltip;

  /// Use the surface colour instead of ink at 8% (88 px "remove" buttons in lists).
  final bool surface;

  @override
  Widget build(BuildContext context) {
    final pc = isDesktop ? pcGlyph(icon) : null;
    if (pc != null) return PcIcon(pc, name: semanticLabel ?? tooltip ?? sereneIconLabel(icon) ?? '', onTap: onPressed, on: amber, color: SereneColors.ink);
    final box = size ?? SereneFit.realDp(context, SereneSizes.iconButtonVisible);
    final tap = SereneFit.minTapOf(context);
    final glyph = iconSize ?? (size == null ? SereneFit.realDp(context, SereneSizes.iconButtonGlyph) : size! * 0.5);
    final bg = filled ? SereneColors.strong : amber ? SereneColors.on : surface ? SereneColors.surface : SereneColors.fill;
    final fg = iconColor ?? ((filled || amber) ? SereneColors.onStrong : SereneColors.ink2);
    return PressableSurface(
      onTap: onPressed,
      semanticLabel: semanticLabel ?? tooltip ?? sereneIconLabel(icon),
      button: true,
      announceWhenDisabled: true,
      circle: true,
      color: bg,
      pressed: (filled || amber) ? bg.withValues(alpha: 0.85) : SereneColors.surface2,
      width: box,
      height: box,
      touchMinWidth: tap,
      touchMinHeight: tap,
      alignment: Alignment.center,
      child: sereneGlyph(icon, size: glyph, color: fg),
    );
  }
}

/// The Serene icon for [icon], which may be an old Material one.
SereneIconData? pcGlyph(Object? icon) => switch (icon) {
  final SereneIconData i => i,
  final IconData i => sereneIconFor(i),
  _ => null,
};

/// A spoken name for an icon-only control, from the icon's own name. Null for icons with
/// no plain meaning (the caller must then pass a label).
String? sereneIconLabel(Object icon) {
  final d = icon is IconData ? sereneIconFor(icon) : icon;
  if (d is! SereneIconData) return null;
  return switch (d.name) {
    'back' => 'Back',
    'close' => 'Close',
    'more_horizontal' || 'more_vertical' => 'More',
    'search' => 'Search',
    'plus' => 'Add',
    'minus' || 'minus_small' => 'Remove',
    'remove' => 'Remove',
    'play' => 'Play',
    'pause' => 'Pause',
    'heart' => 'Like',
    'heart_filled' => 'Unlike',
    'edit' => 'Edit',
    'trash' => 'Delete',
    'share' || 'share_nodes' => 'Share',
    'shuffle' => 'Shuffle',
    'skip_next' => 'Next',
    'skip_previous' => 'Previous',
    'refresh' => 'Refresh',
    'download' || 'download_alt' => 'Download',
    'sort' => 'Sort',
    'view_list' => 'List view',
    'view_grid' => 'Grid view',
    'settings' => 'Settings',
    'queue_add' => 'Add to queue',
    'queue_next' => 'Play next',
    'copy' => 'Copy',
    'check' || 'check_bold' => 'Done',
    'chevron_down' => 'Expand',
    'drag_handle' || 'drag_handle2' => 'Reorder',
    'repeat' || 'repeat_alt' => 'Repeat',
    'repeat_one' => 'Repeat one',
    'volume' => 'Volume',
    'lyrics' => 'Lyrics',
    'user_add' => 'Add person',
    'folder_plus' => 'New folder',
    'pin' || 'pin_filled' => 'Pin',
    _ => null,
  };
}

/// Filter pill: 40 real dp high (48 dp touch area), 16 dp side padding, 14.3 sp text in ink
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
    if (isDesktop) {
      final i = pcGlyph(icon);
      return PcTap(
        onTap: onTap,
        selected: selected,
        color: selected ? PcColors.selected : SereneColors.transparent,
        child: Container(
          height: PcSize.control,
          padding: EdgeInsets.symmetric(horizontal: px(12)),
          decoration: BoxDecoration(borderRadius: PcRadius.control, border: Border.all(color: PcColors.line, width: px(1))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (i != null) ...[SereneIcon(i, size: px(14), color: SereneColors.ink), SizedBox(width: px(8))],
            Text(label, style: PcType.cell.copyWith(color: selected ? SereneColors.ink : PcColors.quiet)),
          ]),
        ),
      );
    }
    final on = selected;
    final bg = on ? (amber ? SereneColors.on : SereneColors.strong) : SereneColors.chip;
    final style = on ? SereneType.chipOn : SereneType.chip;
    double r(double v) => SereneFit.realDp(context, v);
    // Shrinks to fit when the chip has a bounded width; in a scrolling row it keeps its natural width.
    return LayoutBuilder(builder: (context, c) {
      final text = SereneFitLabel(label, style: style, textAlign: TextAlign.start);
      return PressableSurface(
        onTap: onTap,
        button: true,
        selected: on,
        color: bg,
        pressed: on ? bg : SereneColors.fillStrong,
        minHeight: r(SereneSizes.chip),
        touchMinHeight: r(SereneSizes.chipTouch),
        padding: EdgeInsets.symmetric(horizontal: r(SereneSizes.chipSidePad)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[sereneGlyph(icon, size: r(SereneSizes.chipIcon), color: style.color), SizedBox(width: r(8))],
          if (c.hasBoundedWidth) Flexible(child: text) else text,
        ]),
      );
    });
  }
}

/// Horizontal row of chips (48 real dp tall with 40 dp chips, 8 dp gaps); scrolls when too wide. Pads by the gutter.
///
/// When there are more chips off screen a soft 24 dp fade (into the ground colour) shows
/// on that edge: on the right while more is to come, on the left once it has scrolled.
/// The fades come and go with the scroll position and never show on a row that fits.
/// The last chip scrolls fully into view (the end padding is the gutter).
class ChipRow extends StatefulWidget {
  const ChipRow({super.key, required this.labels, required this.selected, required this.onSelected, this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter)});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry padding;

  @override
  State<ChipRow> createState() => _ChipRowState();
}

class _ChipRowState extends State<ChipRow> {
  final ScrollController _c = ScrollController();
  // Keeps the list (and its scroll position) alive when the fade wrapper comes and goes.
  final GlobalKey _listKey = GlobalKey();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      return Padding(
        padding: widget.padding,
        child: Wrap(spacing: px(6), runSpacing: px(6), children: [for (var i = 0; i < widget.labels.length; i++) SereneChip(label: widget.labels[i], selected: i == widget.selected, onTap: () => widget.onSelected(i))]),
      );
    }
    final fade = SereneFit.realDp(context, 24);
    return SizedBox(
      // A scroller needs a height: the 48 dp touch area, taller when the text scale makes the label taller.
      height: SereneFit.realDp(context, SereneSizes.chipTouch) + (MediaQuery.textScalerOf(context).scale(SereneType.chip.fontSize!) - SereneType.chip.fontSize!).clamp(0.0, 100.0) * 1.4,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          var left = 0.0, right = 0.0;
          if (_c.hasClients && _c.position.hasContentDimensions) {
            final p = _c.position;
            left = (p.pixels / fade).clamp(0.0, 1.0);
            right = ((p.maxScrollExtent - p.pixels) / fade).clamp(0.0, 1.0);
          }
          if (left == 0 && right == 0) return child!;
          return ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) {
              final f = (fade / r.width).clamp(0.0, 0.5);
              return LinearGradient(
                colors: [Color.fromRGBO(0, 0, 0, 1 - left), const Color(0xFF000000), const Color(0xFF000000), Color.fromRGBO(0, 0, 0, 1 - right)],
                stops: [0, f, 1 - f, 1],
              ).createShader(r);
            },
            child: child,
          );
        },
        child: NotificationListener<ScrollMetricsNotification>(
          key: _listKey,
          // The first layout has no clients yet: rebuild once the extent is known.
          onNotification: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() {});
            });
            return false;
          },
          child: ListView.separated(
            controller: _c,
            scrollDirection: Axis.horizontal,
            padding: widget.padding,
            itemCount: widget.labels.length,
            separatorBuilder: (_, _) => SizedBox(width: SereneFit.realDp(context, SereneSizes.chipGap)),
            itemBuilder: (_, i) => SereneChip(label: widget.labels[i], selected: i == widget.selected, onTap: () => widget.onSelected(i)),
          ),
        ),
      ),
    );
  }
}

/// Segmented choice: now a [SereneSegmented] (the thumb slides to the chosen option).
class SegmentedChoice extends StatelessWidget {
  const SegmentedChoice({super.key, required this.options, required this.selected, required this.onChanged});
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => SereneSegmented<int>(
        segments: [for (var i = 0; i < options.length; i++) SereneSegment<int>(i, options[i])],
        selected: selected,
        onChanged: onChanged,
      );
}

/// Search field (board 05 `.field`): 110 px pill of #1a1e24, 40 px left / 30 px right
/// padding, 22 px gaps, a 52 px ink2 magnifier, 400 40 px text, a 3 x 48 px amber
/// caret, and a 72 px round clear button with a 34 px cross.
///
/// [settings] is the quieter Settings search pill (board 01): surface fill, 40 px
/// padding, 20 px gap, a 44 px ink3 magnifier and 400 34 px ink3 hint.
class SearchField extends StatelessWidget {
  const SearchField({super.key, this.controller, this.hint = 'Search', this.onChanged, this.onClear, this.autofocus = false, this.focusNode, this.settings = false, this.onTap, this.readOnly = false, this.semanticLabel});
  final bool settings;

  /// What a screen reader says for the field ("Search in playlist"). Defaults to [hint],
  /// so the field is always reachable and named, even once it holds text.
  final String? semanticLabel;
  final VoidCallback? onTap;
  final bool readOnly;
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;
  final bool autofocus;
  final FocusNode? focusNode;
  @override
  Widget build(BuildContext context) {
    if (isDesktop) return PcField(controller: controller, focus: focusNode, hint: hint, label: semanticLabel, icon: SereneIcons.search, autofocus: autofocus, onChanged: onChanged, onTap: onTap, onClear: onClear);
    double r(double v) => SereneFit.realDp(context, v);
    final fieldStyle = settings ? SereneType.row.copyWith(height: 1.2) : SereneType.field;
    // The text box is as tall as the pill, so the whole pill is one tap target for a
    // finger and for a screen reader (the line of text alone was about 19 dp).
    final lineH = MediaQuery.textScalerOf(context).scale(fieldStyle.fontSize ?? 16) * (fieldStyle.height ?? 1.21);
    // A little extra (0.5 dp) so font rounding never leaves the pill under 48 real dp.
    final padV = ((r(SereneSizes.searchField) - lineH) / 2 + 0.5).clamp(0.0, double.infinity);
    return Container(
        constraints: BoxConstraints(minHeight: r(SereneSizes.searchField)),
        padding: EdgeInsets.only(left: r(20), right: r(onClear == null ? 20 : 4)),
        decoration: BoxDecoration(color: settings ? SereneColors.surface : SereneColors.field, borderRadius: SereneRadii.pill),
        child: Row(children: [
          SereneIcon(SereneIcons.search, size: r(24), color: settings ? SereneColors.ink3 : SereneColors.ink2),
          SizedBox(width: r(12)),
          Expanded(
            child: Semantics(
              label: semanticLabel ?? hint,
              child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              onChanged: onChanged,
              onTap: onTap,
              readOnly: readOnly,
              cursorColor: SereneColors.on,
              cursorWidth: r(2),
              cursorHeight: r(24),
              cursorRadius: Radius.circular(dp(2)),
              style: fieldStyle,
              decoration: InputDecoration(
                isCollapsed: true,
                contentPadding: EdgeInsets.symmetric(vertical: padV),
                border: InputBorder.none,
                hintText: hint,
                hintStyle: fieldStyle.copyWith(color: SereneColors.ink3),
              ),
            ),
            ),
          ),
          if (onClear != null) ...[SizedBox(width: r(8)), IconCircleButton(icon: SereneIcons.close, onPressed: onClear, semanticLabel: 'Clear')],
        ]),
      );
  }
}

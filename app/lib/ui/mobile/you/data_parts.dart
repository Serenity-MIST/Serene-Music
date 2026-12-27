/// Shared pieces for Music sources, Your data, Sources and plugins, Sync and
/// restore and Restore on a new device. Round 2: every control is a real-size,
/// Spotify-style one from `SereneSizes` (rows 64 to 72 dp, pills 56, chips 48,
/// round buttons 48), drawn at that size, not a small visual with a larger tap area.
library;

import 'package:flutter/material.dart';

import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'setting_anchor.dart';
import 'you_common.dart';

/// Exact CSS-style line height ([px] font size in mockup px, times [height]); stops the
/// engine rounding line heights, which drifts lower rows by a pixel or two.
StrutStyle dataStrut(double px, double height) => StrutStyle(fontFamily: 'Inter', fontSize: dp(px), height: height, forceStrutHeight: true, leading: 0);

/// A pressable thing with the one Serene pressed look: no ripple, the fill goes to
/// surface-2 the moment the finger lands and the thing sinks a little (a row passes
/// `scale: 1` and a rounded [shape]). With no [onTap] it is plain.
class PressDip extends StatelessWidget {
  const PressDip({super.key, required this.child, this.onTap, this.scale = 0.97, this.shape = const StadiumBorder()});
  final Widget child;
  final VoidCallback? onTap;

  /// Below 1 the thing sinks to 97% while held; 1 or more keeps it still.
  final double scale;
  final ShapeBorder shape;

  @override
  Widget build(BuildContext context) => SerenePressable(onTap: onTap, shape: shape, scale: scale < 1, child: child);
}

/// Round back button: 48 real dp, ink at 8 %.
class DataBackButton extends StatelessWidget {
  const DataBackButton({super.key, this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => IconCircleButton(
    icon: SereneIcons.back,
    iconColor: SereneColors.ink,
    tooltip: 'Back',
    onPressed: onTap ?? () => Navigator.of(context).maybePop(),
  );
}

/// A settings page with the header: a round back button and the title. Children
/// arrive with the settings stagger.
class DataFrame extends StatelessWidget {
  const DataFrame({super.key, required this.title, required this.children, this.subtitle, this.subtitleTop = 16, this.onBack});
  final String title;
  final String? subtitle;

  /// Kept for older callers; the gap under the header is now one size.
  final double subtitleTop;
  final List<Widget> children;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final all = <Widget>[
      if (subtitle != null)
        Padding(
          padding: EdgeInsets.only(top: isDesktop ? px(3) : r(SereneSizes.gapInside), left: isDesktop ? 0 : r(4), bottom: isDesktop ? px(16) : 0),
          child: Text(subtitle!, style: SereneType.meta),
        ),
      ...children,
    ];
    return SereneScaffold(
      tint: SereneColors.ground,
      body: Column(
        children: [
          SizedBox(height: dp(30)),
          if (isDesktop) PageHeader(title: title) else Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Row(children: [
              DataBackButton(onTap: onBack),
              SizedBox(width: r(12)),
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.title)),
            ]),
          ),
          Expanded(
            child: ListView(
              scrollCacheExtent: jumpCacheExtent(context),
              padding: const EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, 120 / 2.7),
              children: [for (var i = 0; i < all.length; i++) StaggerIn(index: i, child: all[i])],
            ),
          ),
        ],
      ),
    );
  }
}

/// A section title above a group (the design system's section size): 28 dp above, 12 below.
/// [top] is kept for older callers and no longer used; the gap is one size.
class DataLabel extends StatelessWidget {
  const DataLabel(this.text, {super.key, this.top = 36});
  final String text;
  final double top;
  @override
  Widget build(BuildContext context) => isDesktop ? PcGroupName(text) : Padding(
    padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 16), 0, 0, SereneFit.realDp(context, SereneSizes.gapSectionBottom)),
    child: SectionHeader(title: text, padding: EdgeInsets.zero),
  );
}

/// Surface group (radius 60 px) with hairlines between its rows. [padding] is real dp.
class DataGroup extends StatelessWidget {
  const DataGroup({super.key, required this.children, this.padding = 6});
  final List<Widget> children;
  final double padding;
  @override
  Widget build(BuildContext context) => isDesktop ? PcGroup(children: children) : Container(
    padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, padding)),
    decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
    child: Column(children: [for (var i = 0; i < children.length; i++) DataDivided(first: i == 0, child: children[i])]),
  );
}

/// Puts the 2 px hairline over the top edge of a row (an inset shadow in the mockup).
class DataDivided extends StatelessWidget {
  const DataDivided({super.key, required this.first, required this.child});
  final bool first;
  final Widget child;
  @override
  Widget build(BuildContext context) => first
      ? child
      : Stack(children: [
          child,
          Positioned(left: 0, right: 0, top: 0, height: dp(2), child: IgnorePointer(child: ColoredBox(color: SereneColors.line))),
        ]);
}

/// A row in a group: icon or badge, two lines, something at the end. 72 real dp high at
/// least (it grows with big text); a tappable row lights up as a whole.
class DataItem extends StatelessWidget {
  const DataItem({super.key, this.leading, required this.title, this.subtitle, this.subtitleWidget, this.trailing, this.onTap, this.chevron = false, this.oneLine = false});
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;

  /// Subtitle on one line with an ellipsis (`.b.one`).
  final bool oneLine;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final sub = subtitleWidget ?? (subtitle == null ? null : Text(subtitle!, style: isDesktop ? PcType.meta : SereneType.meta, maxLines: oneLine ? 1 : null, overflow: oneLine ? TextOverflow.ellipsis : null));
    final row = Container(
      constraints: BoxConstraints(minHeight: isDesktop ? px(56) : r(SereneSizes.settingsRowH)),
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? px(16) : r(20), vertical: r(8)),
      alignment: Alignment.centerLeft,
      child: Row(children: [
        if (leading != null) ...[leading!, SizedBox(width: r(14))],
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: isDesktop ? PcType.row : SereneType.row, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (sub != null) Padding(padding: EdgeInsets.only(top: r(2)), child: sub),
          ]),
        ),
        if (trailing != null) ...[SizedBox(width: r(14)), trailing!],
        if (chevron) ...[SizedBox(width: r(10)), const DataChevron()],
      ]),
    );
    // One announced node: title, second line and value together.
    final item = onTap == null ? row : PressDip(onTap: onTap, scale: 1, shape: const RoundedRectangleBorder(borderRadius: SereneRadii.group), child: row);
    // A plain row that carries its own button (a tag, a switch) keeps that button separate.
    return onTap == null && trailing != null ? item : MergeSemantics(child: item);
  }
}

class DataChevron extends StatelessWidget {
  const DataChevron({super.key});
  @override
  Widget build(BuildContext context) => SereneIcon(SereneIcons.chevronRight, size: isDesktop ? px(16) : SereneFit.realDp(context, SereneSizes.chevron), color: SereneColors.ink3);
}

/// Ink icon at the start of a row. [size] is real dp (null = the settings row icon, 26).
class DataIcon extends StatelessWidget {
  const DataIcon(this.icon, {super.key, this.size, this._color});
  final SereneIconData icon;
  final double? size;
  final Color? _color;
  Color get color => _color ?? SereneColors.ink;
  @override
  Widget build(BuildContext context) => SereneIcon(icon, size: isDesktop && size == null ? px(18) : SereneFit.realDp(context, size ?? SereneSizes.rowIcon), color: color);
}

enum DataTagTone { neutral, ink, amber, ghost }

/// A tag. With [onTap] it is a real button: the 48 dp chip size (Update, Remove, Roll back,
/// Install). Without, it is a quiet 32 dp label (Connected, Latest).
class DataTag extends StatelessWidget {
  const DataTag(this.label, {super.key, this.tone = DataTagTone.neutral, this.icon, this.onTap});
  final String label;
  final DataTagTone tone;
  final SereneIconData? icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      return onTap == null
          ? Text(label, style: PcType.meta)
          : PcButton(label, icon: icon, strong: tone == DataTagTone.ink || tone == DataTagTone.amber, onTap: onTap);
    }
    double r(double v) => SereneFit.realDp(context, v);
    final (bg, fg, border, weight, pressed) = switch (tone) {
      DataTagTone.neutral => (SereneColors.fill, SereneColors.ink, null, FontWeight.w700, SereneColors.fillStrong),
      DataTagTone.ink => (SereneColors.ink, SereneColors.ground, null, FontWeight.w700, SereneColors.inkPressed),
      DataTagTone.amber => (SereneColors.on, SereneColors.ground, null, FontWeight.w700, SereneColors.onPressed),
      DataTagTone.ghost => (SereneColors.transparent, SereneColors.ink, SereneColors.outlineStrong, FontWeight.w700, SereneColors.fill),
    };
    // Button labels keep their size, stay on one line and shrink to fit (down to 70 %), never "...".
    final content = LayoutBuilder(builder: (context, c) {
      final text = SereneFitLabel(label, style: SereneType.chip.copyWith(color: fg, fontWeight: weight));
      return Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[SereneIcon(icon!, size: r(SereneSizes.chipIcon), color: fg), SizedBox(width: r(8))],
        if (c.hasBoundedWidth) Flexible(child: text) else text,
      ]);
    });
    if (onTap == null) {
      return Container(
        constraints: BoxConstraints(minHeight: r(SereneSizes.tag)),
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(horizontal: r(14)),
        decoration: ShapeDecoration(color: bg, shape: StadiumBorder(side: border == null ? BorderSide.none : BorderSide(color: border, width: SereneFit.realDp(context, 1.5)))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[SereneIcon(icon!, size: r(16), color: fg), SizedBox(width: r(6))],
          Flexible(child: SereneFitLabel(label, style: SereneType.tag.copyWith(color: fg, fontWeight: weight))),
        ]),
      );
    }
    return PressableSurface(
      onTap: onTap,
      color: bg,
      pressed: pressed,
      borderColor: border,
      minHeight: r(SereneSizes.chip),
      touchMinWidth: r(SereneSizes.chipTouch),
      touchMinHeight: r(SereneSizes.chipTouch),
      padding: EdgeInsets.symmetric(horizontal: r(SereneSizes.chipSidePad)),
      child: content,
    );
  }
}

/// Icon plus a grey line, under a group. [top] and [side] are real dp.
class DataNote extends StatelessWidget {
  const DataNote({super.key, required this.icon, required this.text, this.top = SereneSizes.gapSectionTop, this.side = 16});
  final SereneIconData icon;
  final String text;
  final double top;
  final double side;
  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    return Padding(
      padding: EdgeInsets.fromLTRB(r(side), r(top), r(side), 0),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.only(top: r(1)), child: SereneIcon(icon, size: r(20), color: SereneColors.ink2)),
        SizedBox(width: r(12)),
        Expanded(child: Text(text, style: SereneType.meta)),
      ]),
    );
  }
}

/// A big full-width pill button ("Export backup file", "Done"): the design system's 56 dp pill.
class DataPillButton extends StatelessWidget {
  const DataPillButton({super.key, required this.label, required this.onTap, this.icon, this.primary = false, this.amber = false, this.outline = false});
  final String label;
  final VoidCallback? onTap;
  final SereneIconData? icon;
  final bool primary;
  final bool amber;
  final bool outline;
  @override
  Widget build(BuildContext context) => SerenePillButton(
    label: label,
    onPressed: onTap,
    icon: icon,
    expand: true,
    kind: amber ? ButtonKind.amber : primary ? ButtonKind.primary : outline ? ButtonKind.outline : ButtonKind.secondary,
  );
}

/// Letter in a circle with an optional health dot on its edge (`.pi`). [size] and [fontSize]
/// are real dp (default 56, a row cover). [ringColor] is the colour of the surface the badge sits on.
class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.letter, this.health, this.size = SereneSizes.rowCover, this.fontSize, this._ringColor});
  final String letter;
  final SourceHealth? health;
  final double size;
  final double? fontSize;
  final Color? _ringColor;
  Color get ringColor => _ringColor ?? SereneColors.surface;
  @override
  Widget build(BuildContext context) {
    final box = isDesktop ? px(size == SereneSizes.rowCover ? 32 : size) : SereneFit.realDp(context, size);
    final dot = box * 0.38;
    return SizedBox(
      width: box,
      height: box,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: box,
          height: box,
          decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
          alignment: Alignment.center,
          child: Text(letter, style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: isDesktop ? box * 0.43 : SereneFit.realDp(context, fontSize ?? size * 0.43), height: 1.0, color: SereneColors.ink)),
        ),
        if (health != null)
          Positioned(
            right: -box * 0.12,
            bottom: -box * 0.12,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(shape: BoxShape.circle, color: ringColor),
              alignment: Alignment.center,
              child: HealthDot(health!, size: dot * 0.7),
            ),
          ),
      ]),
    );
  }
}

/// Ask before something replaces what is on this phone. True when confirmed.
Future<bool> confirmSheet(BuildContext context, String title, String message, String action) async {
  if (isDesktop) {
    return await showSereneDialog<bool>(
          context,
          builder: (c) => SereneDialogScaffold(
            title: title,
            subtitle: message,
            actions: [
              SereneDialogAction(action, () => Navigator.of(c).pop(true)),
              SereneDialogAction('Cancel', () => Navigator.of(c).pop(false), kind: SereneDialogActionKind.secondary),
            ],
          ),
        ) ??
        false;
  }
  final r = await showSereneSheet<bool>(
    context,
    builder: (c) => SheetScaffold(
      title: title,
      subtitle: message,
      child: Column(children: [
        PrimaryButton(label: action, expand: true, onPressed: () => Navigator.of(c).pop(true)),
        SizedBox(height: SereneFit.realDp(c, SereneSizes.gapGroup)),
        SecondaryButton(label: 'Cancel', expand: true, onPressed: () => Navigator.of(c).pop(false)),
      ]),
    ),
  );
  return r ?? false;
}

/// The one calm line shown in place of sync rows when this build has no sync built in.
const syncOffLine = "Sync isn't in this build";

class SyncOffNote extends StatelessWidget {
  const SyncOffNote({super.key, this.top = 0});
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
    key: const Key('syncOff'),
    padding: EdgeInsets.only(top: SereneFit.realDp(context, top)),
    child: const DataGroup(children: [DataItem(leading: DataIcon(SereneIcons.sync), title: syncOffLine)]),
  );
}

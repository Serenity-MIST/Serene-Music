/// Shared pieces for Music sources, Your data, Sources and plugins, Sync and
/// restore and Restore on a new device. Sizes come straight from the mockup CSS
/// (`design/mobile/02-settings.html`), written as mockup px through `dp()`.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';
import 'you_common.dart';

/// Exact CSS-style line height ([px] font size in mockup px, times [height]); stops the
/// engine rounding line heights, which drifts lower rows by a pixel or two.
StrutStyle dataStrut(double px, double height) => StrutStyle(fontFamily: 'Inter', fontSize: dp(px), height: height, forceStrutHeight: true, leading: 0);

/// A pressable thing: dips in scale and dims while a finger is down (no ripples).
class PressDip extends StatefulWidget {
  const PressDip({super.key, required this.child, this.onTap, this.scale = 0.97});
  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<PressDip> createState() => _PressDipState();
}

class _PressDipState extends State<PressDip> {
  bool _down = false;
  void _set(bool v) {
    if (widget.onTap != null && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => MinTap(
    onTap: widget.onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: widget.onTap,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOut,
        child: AnimatedOpacity(opacity: _down ? 0.7 : 1, duration: const Duration(milliseconds: 90), child: widget.child),
      ),
    ),
  );
}

/// Round back button, 96 px, ink at 8 %.
class DataBackButton extends StatelessWidget {
  const DataBackButton({super.key, this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => PressDip(
    onTap: onTap ?? () => Navigator.of(context).maybePop(),
    child: Container(
      width: dp(96),
      height: dp(96),
      decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.fill),
      alignment: Alignment.center,
      child: SereneIcon(SereneIcons.back, size: dp(44), color: SereneColors.ink),
    ),
  );
}

/// A settings page with the mockup header: 30 px under the status bar, a 96 px
/// round back button, 64 px title. Children arrive with the settings stagger.
class DataFrame extends StatelessWidget {
  const DataFrame({super.key, required this.title, required this.children, this.subtitle, this.subtitleTop = 16, this.onBack});
  final String title;
  final String? subtitle;

  /// Gap between the header and the subtitle, in mockup px.
  final double subtitleTop;
  final List<Widget> children;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final all = <Widget>[
      if (subtitle != null)
        Padding(
          padding: EdgeInsets.only(top: dp(subtitleTop), left: dp(4)),
          child: Text(subtitle!, style: SereneType.meta),
        ),
      ...children,
    ];
    return SereneScaffold(
      tint: SereneColors.ground,
      body: Column(
        children: [
          SizedBox(height: dp(30)),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Row(children: [
              DataBackButton(onTap: onBack),
              SizedBox(width: dp(24)),
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.title)),
            ]),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(120)),
              children: [for (var i = 0; i < all.length; i++) StaggerIn(index: i, child: all[i])],
            ),
          ),
        ],
      ),
    );
  }
}

/// The small grey label above a group: 44 px in, [top] px above, 14 px below.
class DataLabel extends StatelessWidget {
  const DataLabel(this.text, {super.key, this.top = 36});
  final String text;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(dp(44), dp(top), 0, dp(14)),
    child: SizedBox(height: dp(37.7), child: Text(text, style: SereneType.meta, strutStyle: dataStrut(29, 1.3))),
  );
}

/// Surface group pill (radius 60 px) with hairlines between its rows.
class DataGroup extends StatelessWidget {
  const DataGroup({super.key, required this.children, this.padding = 10});
  final List<Widget> children;
  final double padding;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(vertical: dp(padding)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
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
          Positioned(left: 0, right: 0, top: 0, height: dp(2), child: const ColoredBox(color: SereneColors.line)),
        ]);
}

/// A row in a group: icon or badge, two lines, something at the end.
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
    final sub = subtitleWidget ?? (subtitle == null ? null : Text(subtitle!, style: SereneType.meta, strutStyle: dataStrut(29, 1.3), maxLines: oneLine ? 1 : null, overflow: oneLine ? TextOverflow.ellipsis : null));
    final subBox = sub == null ? null : oneLine ? SizedBox(height: dp(37.7), child: Align(alignment: Alignment.centerLeft, child: sub)) : sub;
    final row = Container(
      constraints: BoxConstraints(minHeight: onTap == null ? dp(110) : tapHeight(context, 110)),
      padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(22)),
      alignment: Alignment.centerLeft,
      child: Row(children: [
        if (leading != null) ...[leading!, SizedBox(width: dp(28))],
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(height: dp(45), child: Align(alignment: Alignment.centerLeft, child: Text(title, style: SereneType.row, strutStyle: dataStrut(36, 1.25), maxLines: 1, overflow: TextOverflow.ellipsis))),
            if (subBox != null) Padding(padding: EdgeInsets.only(top: dp(2)), child: subBox),
          ]),
        ),
        if (trailing != null) ...[SizedBox(width: dp(28)), trailing!],
        if (chevron) ...[SizedBox(width: dp(28)), const DataChevron()],
      ]),
    );
    return onTap == null ? row : PressDip(onTap: onTap, scale: 0.985, child: row);
  }
}

class DataChevron extends StatelessWidget {
  const DataChevron({super.key});
  @override
  Widget build(BuildContext context) => SereneIcon(SereneIcons.chevronRight, size: dp(40), color: SereneColors.ink3);
}

/// 48 px ink icon at the start of a row.
class DataIcon extends StatelessWidget {
  const DataIcon(this.icon, {super.key, this.size = 48, this.color = SereneColors.ink});
  final SereneIconData icon;
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => SereneIcon(icon, size: dp(size), color: color);
}

enum DataTagTone { neutral, ink, amber, ghost }

/// The small pill tag from the mockup (`.tag`): 64 px high, 28 px bold.
class DataTag extends StatelessWidget {
  const DataTag(this.label, {super.key, this.tone = DataTagTone.neutral, this.icon, this.onTap});
  final String label;
  final DataTagTone tone;
  final SereneIconData? icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final (bg, fg, border, weight) = switch (tone) {
      DataTagTone.neutral => (SereneColors.fill, SereneColors.ink, null, FontWeight.w700),
      DataTagTone.ink => (SereneColors.ink, SereneColors.ground, null, FontWeight.w700),
      DataTagTone.amber => (SereneColors.amber, SereneColors.ground, null, FontWeight.w700),
      DataTagTone.ghost => (SereneColors.transparent, SereneColors.ink2, SereneColors.ghostLine, FontWeight.w400),
    };
    return PressDip(
      onTap: onTap,
      child: Container(
        height: dp(64),
        padding: EdgeInsets.symmetric(horizontal: dp(border == null ? 26 : 23)),
        decoration: ShapeDecoration(color: bg, shape: StadiumBorder(side: border == null ? BorderSide.none : BorderSide(color: border, width: dp(3)))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[SereneIcon(icon!, size: dp(28), color: fg), SizedBox(width: dp(10))],
          Text(label, style: SereneType.tag.copyWith(color: fg, fontWeight: weight, height: 1.2)),
        ]),
      ),
    );
  }
}

/// Icon plus a grey line, under a group.
class DataNote extends StatelessWidget {
  const DataNote({super.key, required this.icon, required this.text, this.top = 36, this.side = 44});
  final SereneIconData icon;
  final String text;
  final double top;
  final double side;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(dp(side), dp(top), dp(side), 0),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: EdgeInsets.only(top: dp(2)), child: SereneIcon(icon, size: dp(36), color: SereneColors.ink2)),
      SizedBox(width: dp(20)),
      Expanded(child: Text(text, style: SereneType.meta)),
    ]),
  );
}

/// A big full-width pill button ("Export backup file", "Done").
class DataPillButton extends StatelessWidget {
  const DataPillButton({super.key, required this.label, required this.onTap, this.icon, this.primary = false, this.amber = false, this.outline = false, this.height = 110, this.textStyle});
  final String label;
  final VoidCallback? onTap;
  final SereneIconData? icon;
  final bool primary;
  final bool amber;
  final bool outline;
  final double height;
  final TextStyle? textStyle;
  @override
  Widget build(BuildContext context) {
    final bg = amber ? SereneColors.amber : primary ? SereneColors.ink : outline ? SereneColors.transparent : SereneColors.surface;
    final fg = (amber || primary) ? SereneColors.ground : SereneColors.ink;
    final style = (textStyle ?? SereneType.button).copyWith(color: textStyle?.color ?? fg);
    return PressDip(
      onTap: onTap,
      child: Container(
        height: dp(height),
        padding: EdgeInsets.symmetric(horizontal: dp(44)),
        decoration: ShapeDecoration(color: bg, shape: StadiumBorder(side: outline ? BorderSide(color: SereneColors.outline, width: dp(3)) : BorderSide.none)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[SereneIcon(icon!, size: dp(amber ? 52 : 44), color: style.color), SizedBox(width: dp(16))],
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
        ]),
      ),
    );
  }
}

/// Letter in a circle with a health dot on its edge (`.pi`). [ringColor] is the
/// colour of the surface the badge sits on.
class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.letter, this.health, this.size = 84, this.fontSize = 36, this.ringColor = SereneColors.surface});
  final String letter;
  final SourceHealth? health;
  final double size;
  final double fontSize;
  final Color ringColor;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: dp(size),
    height: dp(size),
    child: Stack(clipBehavior: Clip.none, children: [
      Container(
        width: dp(size),
        height: dp(size),
        decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
        alignment: Alignment.center,
        child: Text(letter, style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: dp(fontSize), height: 1.0, color: SereneColors.ink)),
      ),
      if (health != null)
        Positioned(
          right: -dp(10),
          bottom: -dp(10),
          child: Container(
            width: dp(40),
            height: dp(40),
            decoration: BoxDecoration(shape: BoxShape.circle, color: ringColor),
            alignment: Alignment.center,
            child: HealthDot(health!, size: dp(28)),
          ),
        ),
    ]),
  );
}

/// Ask before something replaces what is on this phone. True when confirmed.
Future<bool> confirmSheet(BuildContext context, String title, String message, String action) async {
  final r = await showSereneSheet<bool>(
    context,
    builder: (c) => SheetScaffold(
      title: title,
      subtitle: message,
      child: Column(children: [
        PrimaryButton(label: action, expand: true, onPressed: () => Navigator.of(c).pop(true)),
        SizedBox(height: dp(16)),
        SecondaryButton(label: 'Cancel', onPressed: () => Navigator.of(c).pop(false)),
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
    padding: EdgeInsets.only(top: dp(top)),
    child: const DataGroup(children: [DataItem(leading: DataIcon(SereneIcons.sync), title: syncOffLine)]),
  );
}

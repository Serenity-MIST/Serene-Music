import 'package:flutter/material.dart';
import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../tokens.dart';
import 'dialog.dart';

/// Body of a pop-up. Inside [showSereneSheet] / [showSereneDialog] it is the content of the centred
/// card: no grab handle, even padding, title on the left with [trailing] (or a 48 dp close X when
/// there is none). Outside a dialog (e.g. [showSereneBottomSheet], or placed on a page) it keeps
/// the old look: bottom sheet (`.sheet`): one big top curve (80 px), 120 x 12 grab handle,
/// optional title row with a trailing widget. Queue, Sleep timer, Switch source,
/// Provider priority.
///
/// The title is the page-title style (64 px) like Queue and Sleep timer; [smallTitle]
/// is the 40 px section style that Provider priority uses. [bodyGap] (dp) is the space
/// between the title block and the body: 30 px by default, 44 px under the Sleep timer title.
class SheetScaffold extends StatelessWidget {
  const SheetScaffold({super.key, this.title, this.trailing, required this.child, this.subtitle, this.scrollable = false, this.smallTitle = false, this.bodyGap});
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  /// Wrap the body in a scroll view (long lists).
  final bool scrollable;

  /// Use the 40 px section title (Provider priority).
  final bool smallTitle;

  /// Space (dp) between the title block and [child]. Default 30 px.
  final double? bodyGap;
  @override
  Widget build(BuildContext context) {
    final body = scrollable ? Flexible(child: SingleChildScrollView(child: child)) : child;
    final scope = SereneDialogScope.maybeOf(context);
    if (scope != null && isDesktop) {
      return Padding(
        padding: EdgeInsets.all(px(24)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Semantics(header: true, child: Text(title ?? '', style: PcType.page.copyWith(fontSize: px(20))))),
            ?trailing,
            if (scope.dismissible) Transform.translate(offset: Offset(px(8), 0), child: SereneDialogClose(onPressed: scope.close)),
          ]),
          if (subtitle != null) Padding(padding: EdgeInsets.only(top: px(4)), child: Text(subtitle!, style: PcType.meta)),
          SizedBox(height: px(16)),
          body,
        ]),
      );
    }
    if (scope != null) {
      final end = trailing ?? (scope.dismissible && title != null ? Transform.translate(offset: Offset(dp(24), 0), child: SereneDialogClose(onPressed: scope.close)) : null);
      return Padding(
        padding: EdgeInsets.fromLTRB(dp(48), dp(title != null ? 40 : 36), dp(48), dp(48)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null)
            Row(children: [
              Expanded(child: Semantics(header: true, child: Text(title!, style: smallTitle ? SereneType.section : SereneType.title))),
              ?end,
            ]),
          if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(smallTitle ? 8 : 12)), child: Text(subtitle!, style: SereneType.meta)),
          if (title != null || subtitle != null) SizedBox(height: bodyGap ?? dp(30)),
          body,
        ]),
      );
    }
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, dp(80) + bottom),
      decoration: const BoxDecoration(color: SereneColors.sheet, borderRadius: SereneRadii.sheet),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: ExcludeSemantics(child: Container(width: SereneSpace.grabW, height: SereneSpace.grabH, decoration: BoxDecoration(color: SereneColors.grabHandle, borderRadius: BorderRadius.circular(SereneSpace.grabH / 2))))),
        SizedBox(height: dp(40)),
        if (title != null)
          Row(children: [
            Expanded(child: Semantics(header: true, child: Text(title!, style: smallTitle ? SereneType.section : SereneType.title))),
            ?trailing,
          ]),
        if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(smallTitle ? 8 : 12)), child: Text(subtitle!, style: SereneType.meta)),
        if (title != null || subtitle != null) SizedBox(height: bodyGap ?? dp(30)),
        body,
      ]),
    );
  }
}

/// Opens [builder]'s content as a centred pop-up card (see [showSereneDialog]). Every sheet in the
/// app goes through here. [isScrollControlled] is kept so callers compile; a pop-up always sizes to
/// its content (up to 82% of the screen), so it has no effect.
Future<T?> showSereneSheet<T>(BuildContext context, {required WidgetBuilder builder, bool isScrollControlled = true}) =>
    showSereneDialog<T>(context, builder: builder);

/// The old bottom sheet (dimmed scrim, rises, transparent shell), kept for anything that truly has to
/// stay at the bottom. Nothing uses it by default. Uses the root navigator so the scrim also covers
/// the mini player and nav from a tab page.
Future<T?> showSereneBottomSheet<T>(BuildContext context, {required WidgetBuilder builder, bool isScrollControlled = true}) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: isScrollControlled,
      backgroundColor: SereneColors.transparent,
      barrierColor: SereneColors.scrim,
      elevation: 0,
      useSafeArea: false,
      sheetAnimationStyle: const AnimationStyle(duration: SereneMotion.arriveShort, reverseDuration: SereneMotion.exit, curve: SereneMotion.expoOut, reverseCurve: SereneMotion.power3In),
      builder: builder,
    );

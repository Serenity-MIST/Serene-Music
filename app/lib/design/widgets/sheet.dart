import 'package:flutter/material.dart';
import '../tokens.dart';

/// Body of a bottom sheet (`.sheet`): one big top curve (80 px), 120 x 12 grab handle,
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
    final bottom = MediaQuery.paddingOf(context).bottom;
    final body = scrollable ? Flexible(child: SingleChildScrollView(child: child)) : child;
    return Container(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, dp(80) + bottom),
      decoration: const BoxDecoration(color: SereneColors.sheet, borderRadius: SereneRadii.sheet),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Container(width: SereneSpace.grabW, height: SereneSpace.grabH, decoration: BoxDecoration(color: SereneColors.grabHandle, borderRadius: BorderRadius.circular(SereneSpace.grabH / 2)))),
        SizedBox(height: dp(40)),
        if (title != null)
          Row(children: [
            Expanded(child: Text(title!, style: smallTitle ? SereneType.section : SereneType.title)),
            ?trailing,
          ]),
        if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(smallTitle ? 8 : 12)), child: Text(subtitle!, style: SereneType.meta)),
        if (title != null || subtitle != null) SizedBox(height: bodyGap ?? dp(30)),
        body,
      ]),
    );
  }
}

/// Opens [builder]'s content in a Serene bottom sheet (dimmed scrim, rises, transparent shell).
/// Uses the root navigator so the scrim also covers the mini player and nav from a tab page.
Future<T?> showSereneSheet<T>(BuildContext context, {required WidgetBuilder builder, bool isScrollControlled = true}) =>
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

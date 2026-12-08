/// One scroll behaviour for the whole app (plan #107): at the ends of every scrolling
/// list on Android the content stretches a little and springs back, instead of the old
/// glow. Put it once above the screens (the shell does).
library;

import 'package:flutter/material.dart';

class SereneScrollBehavior extends MaterialScrollBehavior {
  const SereneScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    switch (getPlatform(context)) {
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
        return StretchingOverscrollIndicator(
          axisDirection: details.direction,
          clipBehavior: details.decorationClipBehavior ?? Clip.hardEdge,
          child: child,
        );
      default:
        return super.buildOverscrollIndicator(context, child, details);
    }
  }
}

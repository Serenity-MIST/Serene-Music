/// A page that is the same on the phone (settings, stats, sources), in a column
/// in the middle so its lines stay a comfortable length.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';
import '../pc_kit.dart';

class PcWrapped extends StatelessWidget {
  const PcWrapped({super.key, required this.child});
  final Widget child;
  static final width = px(640);

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: SereneColors.ground,
    child: LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth < width ? box.maxWidth : width;
        return Padding(
          padding: EdgeInsets.only(top: px(44)),
          child: Center(
            child: SizedBox(
              width: w,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: Size(w, box.maxHeight - px(44)), padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero),
                child: OwnBackHidden(child: ClipRect(child: child)),
              ),
            ),
          ),
        );
      },
    ),
  );
}

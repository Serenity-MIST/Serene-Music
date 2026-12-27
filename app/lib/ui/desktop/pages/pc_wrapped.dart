/// A page the phone has too (stats, sources, history), drawn with the PC's own
/// pieces and laid out from the left, no wider than is comfortable to read.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'pc_page.dart';

class PcWrapped extends StatelessWidget {
  const PcWrapped({super.key, required this.child, this.whole = false});
  final Widget child;

  /// The page fills the room there is (Your year in music).
  final bool whole;
  static final width = px(840);

  @override
  Widget build(BuildContext context) => PcTinted(
    child: PcOnWash(child: Padding(
      // With the page's own side space this makes the PC's gutter.
      padding: whole ? EdgeInsets.zero : EdgeInsets.only(left: PcSize.gutter - SereneSpace.gutter, top: px(14)),
      child: Align(
        alignment: Alignment.topLeft,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = whole ? box.maxWidth : box.maxWidth.clamp(0.0, width);
            return SizedBox(
              width: w,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: Size(w, box.maxHeight), padding: EdgeInsets.zero, viewPadding: EdgeInsets.zero),
                child: OwnBackHidden(child: child),
              ),
            );
          },
        ),
      ),
    )),
  );
}

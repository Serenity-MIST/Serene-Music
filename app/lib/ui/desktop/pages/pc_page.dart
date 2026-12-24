/// A scrolling page of the PC app, with its scroll bar.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';
import '../pc_kit.dart';

class PcPage extends StatefulWidget {
  const PcPage({super.key, required this.slivers, this.tint});
  final List<Widget> slivers;

  /// The cover's colour, fading down from the top.
  final Color? tint;
  @override
  State<PcPage> createState() => _PcPageState();
}

class _PcPageState extends State<PcPage> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: SereneColors.ground,
    child: Scrollbar(
      controller: _scroll,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          // The Back and Forward buttons float over the first of this.
          if (widget.tint == null) SliverToBoxAdapter(child: SizedBox(height: px(60))),
          ...widget.slivers,
          SliverToBoxAdapter(child: SizedBox(height: px(40))),
        ],
      ),
    ),
  );
}

class PcTitle extends StatelessWidget {
  const PcTitle(this.text, {super.key, this.trailing = const []});
  final String text;
  final List<Widget> trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(PcSize.gutter, 0, PcSize.gutter, px(20)),
    child: Row(
      children: [
        Expanded(child: Semantics(header: true, child: Text(text, style: PcType.page))),
        for (final w in trailing) ...[SizedBox(width: px(8)), w],
      ],
    ),
  );
}

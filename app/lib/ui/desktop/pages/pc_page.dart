/// A scrolling page of the PC app, with its scroll bar.
library;

import 'package:flutter/material.dart';


import '../../../design/desktop/pc_kit.dart';

class PcPage extends StatefulWidget {
  const PcPage({super.key, required this.slivers, this.top = 24, this.wash = false, this.washHeight = 520});

  /// The colour that washes over the top of the page.
  final bool wash;
  final double washHeight;

  /// Space above, in real pixels.
  final double top;
  final List<Widget> slivers;
  @override
  State<PcPage> createState() => _PcPageState();
}

class _PcPageState extends State<PcPage> {
  final _scroll = PcScrollController(page: true);
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: PcOnWash.ground(context),
    child: Stack(
      children: [
        if (widget.wash)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            // It scrolls away with the page.
            child: AnimatedBuilder(
              animation: _scroll,
              builder: (_, w) => Transform.translate(offset: Offset(0, _scroll.hasClients ? -_scroll.offset : 0), child: w),
              child: RepaintBoundary(child: PcWash(height: widget.washHeight)),
            ),
          ),
        Positioned.fill(child: Scrollbar(
      controller: _scroll,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: px(widget.top))),
          ...widget.slivers,
          SliverToBoxAdapter(child: SizedBox(height: px(40))),
        ],
      ),
    )),
      ],
    ),
  );
}

class PcTitle extends StatelessWidget {
  const PcTitle(this.text, {super.key, this.trailing = const [], this.bottom = 16});
  final String text;
  final List<Widget> trailing;

  /// Space under it, in real pixels.
  final double bottom;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(PcSize.gutter, 0, PcSize.gutter, px(bottom)),
    child: Row(
      children: [
        Expanded(child: Semantics(header: true, child: Text(text, style: PcType.page))),
        for (final w in trailing) ...[SizedBox(width: px(4)), w],
      ],
    ),
  );
}

/// [child] on a page with the app's colour at its top.
class PcTinted extends StatelessWidget {
  const PcTinted({super.key, required this.child, this.height = 260});
  final Widget child;
  final double height;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: PcColors.content,
    child: Stack(
      children: [
        Positioned(top: 0, left: 0, right: 0, child: PcWash(height: height)),
        Positioned.fill(child: child),
      ],
    ),
  );
}

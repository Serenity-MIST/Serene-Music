/// Shelves and grids of round covers.
library;

import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../design/desktop/pc_kit.dart';

class PcTileData {
  const PcTileData({required this.title, required this.subtitle, required this.cover, required this.onOpen, this.onPlay, this.onMenu, this.playing = false});
  final String title, subtitle;
  final Widget Function(double size) cover;
  final VoidCallback onOpen;
  final VoidCallback? onPlay;
  final ValueChanged<Offset>? onMenu;

  /// The music comes from here.
  final bool playing;
}

class PcTile extends StatelessWidget {
  const PcTile(this.d, {super.key});
  final PcTileData d;

  @override
  Widget build(BuildContext context) => PcTap(
    onTap: d.onOpen,
    onMenu: d.onMenu,
    radius: PcRadius.panel,
    hover: const Color(0x12F4F1EA),
    builder: (context, active, _) => LayoutBuilder(
      builder: (context, box) {
        final size = box.maxWidth - px(24);
        return Padding(
          padding: EdgeInsets.all(px(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: size,
                child: Stack(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: const Color(0x55000000), offset: Offset(0, px(8)), blurRadius: px(20))]),
                      child: d.cover(size),
                    ),
                    if (active && d.onPlay != null)
                      Positioned(
                        right: px(2),
                        bottom: px(2),
                        child: ExcludeFocus(child: PcPlay(name: 'Play ${d.title}', size: 48, shadow: true, onTap: d.onPlay)),
                      ),
                  ],
                ),
              ),
              SizedBox(height: px(12)),
              Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong.copyWith(color: d.playing ? SereneColors.on : null)),
              SizedBox(height: px(2)),
              Text(d.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
            ],
          ),
        );
      },
    ),
    child: const SizedBox.shrink(),
  );
}

/// How many tiles fit, and how tall one is, in [width].
({int across, double height}) _fit(BuildContext context, double width) {
  final across = (width / pxBig(172)).floor().clamp(2, 12);
  final text = MediaQuery.textScalerOf(context).scale(px(14) * 1.3 + px(12) * 1.35);
  return (across: across, height: width / across + text + px(16));
}

/// A grid that grows with the window. Only what is on screen is built.
class PcGrid extends StatelessWidget {
  const PcGrid(this.items, {super.key, this.rows});
  final List<PcTileData> items;

  /// Stop after this many rows (a shelf on Home).
  final int? rows;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
    sliver: SliverLayoutBuilder(
      builder: (context, box) {
        final f = _fit(context, box.crossAxisExtent);
        final n = rows == null ? items.length : items.length.clamp(0, rows! * f.across);
        return SliverGrid.builder(
          itemCount: n,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: f.across, mainAxisExtent: f.height),
          itemBuilder: (_, i) => PcTile(items[i]),
        );
      },
    ),
  );
}

/// One row of tiles that goes on to the right: the arrows at its ends, the mouse wheel
/// with Shift, or a trackpad move it.
class PcShelf extends StatefulWidget {
  const PcShelf(this.items, {super.key});
  final List<PcTileData> items;
  @override
  State<PcShelf> createState() => _PcShelfState();
}

class _PcShelfState extends State<PcShelf> {
  final _scroll = ScrollController();
  bool _over = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(double by) {
    final to = (_scroll.offset + by).clamp(0.0, _scroll.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) return _scroll.jumpTo(to);
    _scroll.animateTo(to, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final side = PcSize.gutter - px(12);
      final f = _fit(context, box.maxWidth - side * 2);
      // Whole tiles when they all fit; otherwise the next one looks round the corner.
      final more = widget.items.length > f.across;
      final width = (box.maxWidth - side * 2) / (more ? f.across + 0.35 : f.across);
      final height = f.height - (box.maxWidth - side * 2) / f.across + width;
      return MouseRegion(
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = false),
        child: SizedBox(
          height: height,
          child: Stack(
            children: [
              ListView.builder(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: side),
                itemExtent: width,
                itemCount: widget.items.length,
                itemBuilder: (_, i) => PcTile(widget.items[i]),
              ),
              if (more && _over)
                AnimatedBuilder(
                  animation: _scroll,
                  builder: (context, _) {
                    final p = _scroll.position;
                    Widget arrow(bool right) => Positioned(
                      left: right ? null : px(10),
                      right: right ? px(10) : null,
                      top: width / 2 - px(20),
                      child: ExcludeFocus(
                        child: RotatedBox(
                          quarterTurns: right ? 0 : 2,
                          child: PcIcon(SereneIcons.chevronRight, name: right ? 'Next' : 'Back', size: 40, glyph: 18, round: true, color: SereneColors.ink, fill: PcColors.flyout, onTap: () => _go((right ? 1 : -1) * width * f.across)),
                        ),
                      ),
                    );
                    return Stack(children: [if (p.pixels > 1) arrow(false), if (p.pixels < p.maxScrollExtent - 1) arrow(true)]);
                  },
                ),
            ],
          ),
        ),
      );
    },
  );
}

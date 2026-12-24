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
    radius: PcRadius.group,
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
                    d.cover(size),
                    if (active && d.onPlay != null)
                      Positioned(
                        right: px(2),
                        bottom: px(2),
                        child: ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Play ${d.title}', size: 40, glyph: 16, round: true, color: SereneColors.ink, fill: PcColors.flyout, onTap: d.onPlay)),
                      ),
                  ],
                ),
              ),
              SizedBox(height: px(12)),
              Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong.copyWith(color: d.playing ? SereneColors.amber : null)),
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
  final across = (width / px(174)).floor().clamp(2, 12);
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

/// Shelves and grids of round covers.
library;

import 'package:flutter/material.dart';

import '../../design/design.dart';
import 'pc_kit.dart';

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
    radius: BorderRadius.circular(px(22)),
    hover: SereneColors.ink7,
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
                        child: ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Play ${d.title}', size: 42, glyph: 17, color: SereneColors.ink, fill: SereneColors.lifted, onTap: d.onPlay)),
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
  final across = (width / px(188)).floor().clamp(2, 12);
  final text = MediaQuery.textScalerOf(context).scale(px(14) * 1.3 + px(12.5) * 1.3);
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

/// Wide pills with a cover and a name: the quickest way back into something.
class PcQuick extends StatelessWidget {
  const PcQuick(this.items, {super.key});
  final List<PcTileData> items;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
    sliver: SliverLayoutBuilder(
      builder: (context, box) {
        final across = (box.crossAxisExtent / px(270)).floor().clamp(1, 4);
        return SliverGrid.builder(
          itemCount: items.length.clamp(0, across * 2),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: across, mainAxisExtent: px(64), crossAxisSpacing: px(12), mainAxisSpacing: px(12)),
          itemBuilder: (_, i) {
            final d = items[i];
            return PcTap(
              onTap: d.onOpen,
              onMenu: d.onMenu,
              color: SereneColors.surface2,
              builder: (context, active, _) => Padding(
                padding: EdgeInsets.fromLTRB(px(6), px(6), px(12), px(6)),
                child: Row(
                  children: [
                    d.cover(px(52)),
                    SizedBox(width: px(14)),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong.copyWith(color: d.playing ? SereneColors.amber : null)),
                          Text(d.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                        ],
                      ),
                    ),
                    if (active && d.onPlay != null) ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Play ${d.title}', size: 38, glyph: 15, color: SereneColors.ink, fill: SereneColors.fillStrong, onTap: d.onPlay)),
                  ],
                ),
              ),
              child: const SizedBox.shrink(),
            );
          },
        );
      },
    ),
  );
}

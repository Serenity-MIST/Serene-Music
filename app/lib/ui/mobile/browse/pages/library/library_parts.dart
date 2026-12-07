/// Library pieces: pinned circles, the sort row with the list/grid switch.
library;

import 'package:flutter/material.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../helpers.dart';
import '../../widgets.dart';
import 'library_item.dart';

/// Cover circle for a library entry at [size]: real art, the liked heart, the
/// stacked folder covers or the artist portrait. Wrapped in a hero where it has one.
Widget libraryCover(LibraryItem p, double size, {bool hero = true}) {
  final Widget art;
  if (p.isLiked) {
    art = CoverArt(
      gradient: SereneCovers.liked,
      size: size,
      child: SereneIcon(SereneIcons.heartCover, size: size * 0.4, color: SereneColors.ink),
    );
  } else if (p.isFolder) {
    art = FolderCover(p.folderCovers, size: size);
  } else {
    art = CoverArt(image: p.image, gradient: p.gradient, size: size, grey: p.unavailable);
  }
  final id = p.heroId;
  return id == null || !hero ? art : CoverHero(id: id, child: art);
}

/// A folder: its first two playlist covers stacked on a surface-2 disc (the
/// mockup draws 96 px covers at 24,40 and 80,70 on a 200 px disc, 6 px ring).
class FolderCover extends StatelessWidget {
  const FolderCover(this.playlists, {super.key, required this.size});
  final List<Playlist> playlists;
  final double size;
  @override
  Widget build(BuildContext context) {
    final k = size / 200;
    if (playlists.isEmpty) {
      return CoverArt(color: SereneColors.surface2, size: size, icon: SereneIcons.folder, iconSize: size * 0.22);
    }
    final first = playlists[0];
    final second = playlists.length > 1 ? playlists[1] : null;
    Widget cover(Playlist pl, {double ring = 0}) => DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: ring > 0 ? [BoxShadow(color: SereneColors.surface2, spreadRadius: dp(ring) * k)] : null,
      ),
      child: CoverArt(
        image: imageFor(pl.coverUrl),
        gradient: coverFor(pl.coverUrl, pl.id),
        size: dp(96) * k,
      ),
    );
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: SereneColors.surface2,
          child: Stack(children: [
            Positioned(left: dp(24) * k, top: dp(40) * k, child: cover(first)),
            if (second != null) Positioned(left: dp(80) * k, top: dp(70) * k, child: cover(second, ring: 6)),
          ]),
        ),
      ),
    );
  }
}

/// One pinned circle: 200 px cover, name in ink 14 px below (t-meta), centred.
class PinnedCircle extends StatelessWidget {
  const PinnedCircle({super.key, required this.item, required this.onTap, required this.onLongPress});
  final LibraryItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  @override
  Widget build(BuildContext context) {
    Widget w = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.unavailable ? null : onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: dp(200),
        child: Column(children: [
          libraryCover(item, dp(200)),
          SizedBox(height: dp(14)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(
              child: Text(
                item.title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: SereneType.meta.copyWith(color: SereneColors.ink),
              ),
            ),
            if (item.isFolder) ...[SizedBox(width: dp(10)), const _Triangle()],
          ]),
        ]),
      ),
    );
    if (item.unavailable) w = Opacity(opacity: 0.35, child: w);
    return w;
  }
}

/// Sort control (icon + current sort, plain text, not a chip) and the list/grid
/// switch: a 220 px surface pill, 6 px padding, 64 px thumbs.
class SortRow extends StatelessWidget {
  const SortRow({super.key, required this.label, required this.onSort, required this.grid, required this.onGrid});
  final String label;
  final VoidCallback onSort;
  final bool grid;
  final ValueChanged<bool> onGrid;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
    child: Row(children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSort,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SereneIcon(SereneIcons.sort, size: dp(40), color: SereneColors.ink2),
              SizedBox(width: dp(12)),
              Text(label, style: SereneType.meta.copyWith(color: SereneColors.ink)),
            ]),
          ),
        ),
      ),
      Container(
        width: dp(220),
        padding: EdgeInsets.all(dp(6)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(children: [
          _Thumb(icon: SereneIcons.viewList, on: !grid, label: 'List', onTap: () => onGrid(false)),
          SizedBox(width: dp(4)),
          _Thumb(icon: SereneIcons.viewGrid, on: grid, label: 'Grid', onTap: () => onGrid(true)),
        ]),
      ),
    ]),
  );
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.icon, required this.on, required this.label, required this.onTap});
  final SereneIconData icon;
  final bool on;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Expanded(
    child: Semantics(
      button: true,
      selected: on,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: SereneMotion.quick,
          height: dp(64),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? SereneColors.ink : SereneColors.transparent,
            borderRadius: SereneRadii.pill,
          ),
          child: SereneIcon(icon, size: dp(32), color: on ? SereneColors.ground : SereneColors.ink2),
        ),
      ),
    ),
  );
}

/// Grid view tile: 170 px cover over a centred name, 210 px wide (as Home's circles).
class LibraryGridTile extends StatelessWidget {
  const LibraryGridTile({super.key, required this.item, required this.onTap, required this.onLongPress});
  final LibraryItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  @override
  Widget build(BuildContext context) {
    Widget w = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.unavailable ? null : onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: SereneSpace.circleTileW,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          libraryCover(item, dp(170)),
          SizedBox(height: dp(12)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (item.downloaded) ...[const DownloadedMark(), SizedBox(width: dp(10))],
            Flexible(
              child: Text(
                item.title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: SereneType.caption.copyWith(height: 1.3, color: SereneColors.ink),
              ),
            ),
          ]),
        ]),
      ),
    );
    if (item.unavailable) w = Opacity(opacity: 0.35, child: w);
    return w;
  }
}

/// The small right-pointing triangle after a folder's name ("Evening ▸"); Inter has no such glyph.
class _Triangle extends StatelessWidget {
  const _Triangle();
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(dp(9), dp(14)),
    painter: _TrianglePainter(),
  );
}

class _TrianglePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(0, size.height)
      ..close(),
    Paint()..color = SereneColors.ink,
  );
  @override
  bool shouldRepaint(_TrianglePainter old) => false;
}

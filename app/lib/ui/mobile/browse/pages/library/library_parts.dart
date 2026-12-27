/// Library pieces: pinned circles, the sort row with the list/grid switch.
library;

import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/design/desktop/pc_kit.dart' show PcColors;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../playlist_cover.dart';
import '../../list_tools.dart';
import '../../providers.dart';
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
  } else if (p.e.kind == LibraryEntryKind.playlist) {
    art = PlaylistCover(id: p.id, coverUrl: p.artworkUrl, size: size, grey: p.unavailable);
  } else {
    art = CoverArt(image: p.image, gradient: p.gradient, size: size, grey: p.unavailable);
  }
  final id = p.heroId;
  return id == null || !hero ? art : CoverHero(id: id, child: art);
}

/// Library top, one line (U4): the type chips scroll (fading at the edges) and a
/// "Filter" chip stays at the end. It lights up amber while a filter is on and opens
/// a centred dialog with Downloaded, Local and Liked.
class LibraryChipLine extends StatelessWidget {
  const LibraryChipLine({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    required this.quick,
    required this.onFilter,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final QuickFilter? quick;
  final VoidCallback onFilter;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: ChipRow(
          labels: labels,
          selected: selected,
          onSelected: onSelected,
          padding: EdgeInsets.only(left: SereneSpace.gutter, right: dp(12)),
        ),
      ),
      SereneChip(label: 'Filter', amber: true, selected: quick != null, onTap: onFilter),
      const SizedBox(width: SereneSpace.gutter),
    ],
  );
}

/// The Filter dialog: pick one of Downloaded, Local, Liked, or show everything.
/// Returns the pick wrapped (so "show everything" is a pick too); null if dismissed.
Future<({QuickFilter? filter})?> showQuickFilterDialog(BuildContext context, QuickFilter? current, {bool folders = false}) =>
    showSereneDialog<({QuickFilter? filter})>(
      context,
      semanticLabel: 'Filter',
      builder: (ctx) => SereneDialogScaffold(
        title: 'Filter',
        subtitle: current == null ? 'Show only' : 'Showing only ${current.label.toLowerCase()}',
        actions: [
          for (final f in QuickFilter.values)
            if (!folders || f != QuickFilter.liked)
            SereneDialogAction(
              f.label,
              () => Navigator.of(ctx).pop((filter: f)),
              kind: current == f ? SereneDialogActionKind.primary : SereneDialogActionKind.secondary,
            ),
          if (current != null) SereneDialogAction('Show everything', () => Navigator.of(ctx).pop((filter: null))),
        ],
      ),
    );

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
      return CoverArt(color: (isDesktop ? PcColors.panel : SereneColors.surface2), size: size, icon: SereneIcons.folder, iconSize: size * 0.22);
    }
    final first = playlists[0];
    final second = playlists.length > 1 ? playlists[1] : null;
    Widget cover(Playlist pl, {double ring = 0}) => DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: ring > 0 ? [BoxShadow(color: (isDesktop ? PcColors.panel : SereneColors.surface2), spreadRadius: dp(ring) * k)] : null,
      ),
      child: PlaylistCover(id: pl.id, coverUrl: pl.coverUrl, size: dp(96) * k),
    );
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: ColoredBox(
          color: (isDesktop ? PcColors.panel : SereneColors.surface2),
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
class PinnedCircle extends ConsumerWidget {
  const PinnedCircle({super.key, required this.item, required this.onTap, required this.onLongPress});
  final LibraryItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final from = item.isPlayingFrom(ref.watch(playingContextProvider));
    Widget w = SerenePressable(
      onTap: item.unavailable ? null : onTap,
      onLongPress: onLongPress,
      pressedColor: SereneColors.transparent,
      button: false,
      child: SizedBox(
        width: dp(200),
        child: Column(children: [
          libraryCover(item, dp(200)),
          SizedBox(height: dp(14)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (from) ...[const PlayingMark(), SizedBox(width: dp(10))],
            Flexible(
              child: Text(
                item.title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: SereneType.meta.copyWith(color: from ? SereneColors.on : SereneColors.ink),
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
          child: SereneChip(
            label: label,
            icon: SereneIcons.sort,
            onTap: () {
              SereneHaptics.toggle();
              onSort();
            },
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
      child: SerenePressable(
        onTap: onTap,
        haptic: SereneHaptics.toggle,
        pressedColor: SereneColors.transparent,
        button: false,
        child: AnimatedContainer(
          duration: SereneMotion.short,
          curve: SereneMotion.enter,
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
class LibraryGridTile extends ConsumerWidget {
  const LibraryGridTile({super.key, required this.item, required this.onTap, required this.onLongPress});
  final LibraryItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final from = item.isPlayingFrom(ref.watch(playingContextProvider));
    Widget w = SerenePressable(
      onTap: item.unavailable ? null : onTap,
      onLongPress: onLongPress,
      pressedColor: SereneColors.transparent,
      button: false,
      child: SizedBox(
        width: SereneSpace.circleTileW,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          libraryCover(item, dp(170)),
          SizedBox(height: dp(12)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (from) ...[const PlayingMark(), SizedBox(width: dp(10))],
            Flexible(
              child: Text(
                item.title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: SereneType.caption.copyWith(height: 1.3, color: from ? SereneColors.on : SereneColors.ink),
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

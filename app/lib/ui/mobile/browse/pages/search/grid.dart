/// The Albums / Artists / Playlists grids in Search: two even columns of big covers that
/// fill the width (16 dp side padding and gaps), a one-line title and a subtitle under each.
/// Albums and playlists are rounded squares, artists are round.
library;

import 'package:flutter/material.dart';

import '../../../../../design/design.dart';

const searchGridSide = 16.0;
const searchGridGap = 16.0;

/// One thing in a grid.
class SearchGridItem {
  const SearchGridItem({
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.image,
    this.round = false,
    this.downloaded = false,
    this.heroTag,
    this.keyValue,
    this.artBuilder,
  });
  final String title;
  final String subtitle;
  final ImageProvider? image;
  final bool round;
  final bool downloaded;
  final Object? heroTag;
  final VoidCallback onTap;
  final String? keyValue;

  /// Draws the cover itself at the given size (a playlist mosaic); [image] and [round] only
  /// decide the text alignment then.
  final Widget Function(double size)? artBuilder;
}

/// Rows of two for a lazy list: one widget per pair, so only the rows on screen are built.
List<Widget> searchGridRows(List<SearchGridItem> items) => evenGridRows([for (final i in items) SearchGridCell(i)]);

/// Any cells in the same even two-column rows (16 dp sides and gaps, equal widths filling the
/// width). Home's mix cards use it too.
List<Widget> evenGridRows(List<Widget> cells, {String keyPrefix = 'search-grid-row'}) => [
      for (var i = 0; i < cells.length; i += 2)
        Padding(
          padding: EdgeInsets.fromLTRB(searchGridSide, 0, searchGridSide, searchGridGap),
          child: Row(
            key: ValueKey('$keyPrefix-${i ~/ 2}'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cells[i]),
              const SizedBox(width: searchGridGap),
              Expanded(child: i + 1 < cells.length ? cells[i + 1] : const SizedBox.shrink()),
            ],
          ),
        ),
    ];

class SearchGridCell extends StatelessWidget {
  const SearchGridCell(this.item, {super.key});
  final SearchGridItem item;

  @override
  Widget build(BuildContext context) {
    return SerenePressable(
      key: item.keyValue == null ? null : ValueKey<String>(item.keyValue!),
      onTap: item.onTap,
      pressedColor: SereneColors.transparent,
      semanticLabel: '${item.title}, ${item.subtitle}',
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          Widget art = item.artBuilder != null ? item.artBuilder!(w) : (item.round ? _RoundArt(item, w) : _SquareArt(item, w));
          if (item.heroTag != null) art = Hero(tag: item.heroTag!, child: art);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(key: const ValueKey('search-grid-cover'), child: art),
              SizedBox(height: SereneFit.realDp(context, 8)),
              Row(children: [
                if (item.downloaded) ...[const DownloadedMark(), SizedBox(width: dp(10))],
                Expanded(child: Text(item.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: item.round ? TextAlign.center : TextAlign.start, style: SereneType.rowStrong)),
              ]),
              SizedBox(
                width: double.infinity,
                child: Text(item.subtitle, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: item.round ? TextAlign.center : TextAlign.start, style: SereneType.caption),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The round artist portrait: the design cover, or a colour disc with the first letter.
class _RoundArt extends StatelessWidget {
  const _RoundArt(this.item, this.size);
  final SearchGridItem item;
  final double size;
  @override
  Widget build(BuildContext context) => CoverArt(image: item.image, title: item.title, size: size);
}

/// A rounded square cover: the picture, or a calm colour with the first letter.
class _SquareArt extends StatelessWidget {
  const _SquareArt(this.item, this.size);
  final SearchGridItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final disc = sereneTitleDiscColor(item.title);
    final fallback = Stack(fit: StackFit.expand, children: [
      ColoredBox(color: disc),
      Center(
        child: Text(
          sereneTitleInitial(item.title),
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: SereneType.rowStrong.copyWith(fontSize: size * 0.4, height: 1, color: SereneColors.ink),
        ),
      ),
    ]);
    final img = item.image;
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.08),
        child: Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: SereneColors.surface2),
          if (img == null)
            fallback
          else
            Image(
              image: ResizeImage.resizeIfNeeded((size * MediaQuery.devicePixelRatioOf(context)).round(), null, img),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallback,
            ),
          const DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(border: Border.fromBorderSide(BorderSide(color: SereneColors.fill))),
          ),
        ]),
      ),
    );
  }
}

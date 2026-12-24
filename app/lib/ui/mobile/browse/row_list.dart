/// A page of a few header pieces and then a long run of rows of one height.
///
/// A plain list lays out every row between here and there: after one slow frame, or a
/// drag of the fast-scroll thumb, that was hundreds of rows in a single frame and the
/// screen stood still for a second or more. Here a row's place is worked out from the
/// height of [prototype], so only the rows on (and near) the screen are ever built.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';
import 'helpers.dart' show browseCacheExtent;

class RowListView extends StatelessWidget {
  const RowListView({
    super.key,
    this.controller,
    this.padding = EdgeInsets.zero,
    this.head = const [],
    required this.count,
    required this.prototype,
    required this.row,
    this.tail = const [],
  });
  final ScrollController? controller;
  final EdgeInsets padding;
  final List<Widget> head;
  final int count;

  /// Never shown: a row as tall as every row of the list.
  final Widget prototype;
  final IndexedWidgetBuilder row;
  final List<Widget> tail;

  /// A song row's height, whatever the song.
  static Widget songPrototype({bool compact = true}) =>
      TrackRow(title: 'Song', artist: 'Artist', duration: '3:00', compact: compact);

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: controller,
    scrollCacheExtent: browseCacheExtent(context),
    slivers: [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(padding.left, padding.top, padding.right, 0),
        sliver: SliverList.list(children: head),
      ),
      if (count > 0)
        SliverPadding(
          padding: EdgeInsets.only(left: padding.left, right: padding.right),
          sliver: SliverPrototypeExtentList.builder(itemCount: count, itemBuilder: row, prototypeItem: prototype),
        ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(padding.left, 0, padding.right, padding.bottom),
        sliver: SliverList.list(children: tail),
      ),
    ],
  );
}

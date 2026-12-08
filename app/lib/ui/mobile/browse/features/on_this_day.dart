/// "On this day": a quiet Home shelf of songs you played around today's date in
/// earlier years (shelf id `onthisday`). Tap plays from that song.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show ContextType, OnThisDayItem, PlayContext, Track;
import '../../../../design/design.dart';
import '../actions.dart';
import '../helpers.dart';

/// "Played 3 times in 2024" / "Played once in 2023".
String onThisDayLine(OnThisDayItem i) {
  final times = i.playCount == 1 ? 'once' : '${i.playCount} times';
  return 'Played $times in ${i.year}';
}

class OnThisDayShelf extends ConsumerWidget {
  const OnThisDayShelf({super.key, required this.items});
  final List<OnThisDayItem> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = [for (final i in items) i.track];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final i in items) _Row(item: i, onTap: () => _play(context, ref, tracks, i.track)),
      ]),
    );
  }

  void _play(BuildContext context, WidgetRef ref, List<Track> tracks, Track start) => playCollection(
        context,
        ref,
        tracks: tracks,
        start: start,
        ctx: const PlayContext(contextType: ContextType.other, title: 'On this day'),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.item, required this.onTap});
  final OnThisDayItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = item.track;
    final h = SereneFit.realDp(context, 64);
    return Semantics(
      button: true,
      label: '${t.title}, ${onThisDayLine(item)}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: h),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 6)),
            child: Row(children: [
              CoverArt(image: imageFor(t.artworkUrl), gradient: coverFor(t.artworkUrl, t.id), size: SereneFit.realDp(context, 52)),
              SizedBox(width: SereneFit.realDp(context, 12)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                  Text(onThisDayLine(item), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(color: SereneColors.ink3)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

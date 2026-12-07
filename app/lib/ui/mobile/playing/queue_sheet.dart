import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show QueueEntry, QueueOrigin, RepeatMode;
import 'package:serene_music/design/design.dart';

import '../browse/actions.dart' show showAddToPlaylist;

import 'car_mode.dart' show PxPill, PxSheet, pxText;
import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';

/// Queue: now playing, then what's coming. Drag the handle to reorder, swipe
/// a row away to remove it. Songs you added come first under "Next up".
class QueueSheet extends ConsumerWidget {
  const QueueSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(queueViewProvider);
    final snap = snapshotOf(ref);
    final backend = ref.read(playingBackendProvider);
    final data = view.value;
    final hasUpcoming = data != null && data.upcoming.isNotEmpty;
    final height = MediaQuery.sizeOf(context).height - dp(150);

    Widget body;
    if (data == null) {
      body = Padding(
        padding: EdgeInsets.symmetric(vertical: dp(60)),
        child: Center(child: Text(view.hasError ? 'Couldn\'t load the queue' : 'Loading', style: SereneType.meta)),
      );
    } else {
      final shuffle = data.state.shuffle;
      final repeat = data.state.repeat;
      final up = data.upcoming;
      var added = 0;
      while (added < up.length && (up[added].origin == QueueOrigin.playNext || up[added].origin == QueueOrigin.user)) {
        added++;
      }
      final first = up.sublist(0, added);
      final rest = up.sublist(added);
      final from = data.state.context?.title;
      final restTitle = from == null ? (added > 0 ? 'Then' : 'Next up') : 'Playing from $from';
      final cur = data.current;
      final dur = cur == null ? null : (durationOf(snap) ?? (cur.track.durationMs == null ? null : Duration(milliseconds: cur.track.durationMs!.toInt())));
      void refresh() => ref.invalidate(queueViewProvider);

      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (cur != null) ...[
          Padding(padding: EdgeInsets.only(top: dp(26)), child: Text('Now playing', style: SereneType.meta)),
          Container(
            margin: EdgeInsets.only(top: dp(8)),
            constraints: BoxConstraints(minHeight: dp(120)),
            child: Row(children: [
              DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
                  BoxShadow(color: SereneColors.amber, spreadRadius: dp(10)),
                  BoxShadow(color: SereneColors.sheet, spreadRadius: dp(5)),
                ]),
                child: CoverArt(image: coverImageFor(cur.track), cover: coverPaintFor(cur.track), size: dp(110)),
              ),
              SizedBox(width: dp(28)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(cur.track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(fontWeight: FontWeight.w700, color: SereneColors.amber)),
                  Padding(
                    padding: EdgeInsets.only(top: dp(2)),
                    child: Text('${cur.track.artistDisplay} · ${formatClock(snap.position)}${dur == null ? '' : ' / ${formatClock(dur)}'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
                  ),
                ]),
              ),
              SizedBox(width: dp(28)),
              PIcon(PIcons.bars, size: dp(44), color: SereneColors.amber),
            ]),
          ),
        ],
        SizedBox(height: dp(24)),
        Wrap(spacing: dp(18), runSpacing: dp(18), children: [
          _QChip(label: 'Shuffle', icon: PIcons.shuffle, on: shuffle, onTap: () async {
            await backend.setShuffle(!shuffle);
            refresh();
          }),
          _QChip(label: 'Repeat all', icon: PIcons.repeatChip, on: repeat == RepeatMode.all, onTap: () async {
            await backend.setRepeat(repeat == RepeatMode.all ? RepeatMode.off : RepeatMode.all);
            refresh();
          }),
          _QChip(label: 'Repeat one', icon: PIcons.repeatOne, on: repeat == RepeatMode.one, onTap: () async {
            await backend.setRepeat(repeat == RepeatMode.one ? RepeatMode.off : RepeatMode.one);
            refresh();
          }),
        ]),
        if (up.isEmpty)
          Padding(padding: EdgeInsets.symmetric(vertical: dp(40)), child: Center(child: Text('Nothing coming up', style: SereneType.meta)))
        else ...[
          if (first.isNotEmpty) ...[
            _Header('Next up', right: 'Added by you', top: 34),
            Padding(padding: EdgeInsets.only(top: dp(4)), child: UpcomingList(entries: first, startIndex: data.state.index + 1)),
          ],
          if (rest.isNotEmpty) ...[
            _Header(restTitle, top: first.isEmpty ? 34 : 28),
            Padding(padding: EdgeInsets.only(top: dp(4)), child: UpcomingList(entries: rest, startIndex: data.state.index + 1 + added)),
          ],
        ],
      ]);
    }

    return PxSheet(
      height: height,
      title: 'Queue',
      trailing: hasUpcoming
          ? PxPill(
              label: 'Clear',
              kind: ButtonKind.outline,
              height: 96,
              hPad: 40,
              fontPx: 32,
              onTap: () async {
                await backend.clearUpcoming();
                ref.invalidate(queueViewProvider);
              },
            )
          : null,
      child: body,
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, {this.right, required this.top});
  final String title;
  final String? right;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: dp(top)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.section)),
          if (right != null) Text(right!, style: SereneType.meta),
        ]),
      );
}

/// `.chip` / `.chip.amber-on`: 96 px pill; amber when on.
class _QChip extends StatelessWidget {
  const _QChip({required this.label, required this.icon, required this.on, required this.onTap});
  final String label;
  final Object icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = on ? SereneColors.ground : SereneColors.chipText;
    return Semantics(
      button: true,
      selected: on,
      label: label,
      child: PressableSurface(
        height: dp(96),
        color: on ? SereneColors.amber : SereneColors.fill,
        pressed: on ? SereneColors.amberPressed : SereneColors.fillStrong,
        padding: EdgeInsets.symmetric(horizontal: dp(36)),
        onTap: onTap,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          PIcon(icon, size: dp(36), color: fg),
          SizedBox(width: dp(14)),
          Text(label, style: pxText(30, w: on ? FontWeight.w700 : FontWeight.w400, height: 1.0, color: fg)),
        ]),
      ),
    );
  }
}

class UpcomingList extends ConsumerStatefulWidget {
  const UpcomingList({super.key, required this.entries, required this.startIndex});
  final List<QueueEntry> entries;

  /// Queue index of the first upcoming entry.
  final int startIndex;

  @override
  ConsumerState<UpcomingList> createState() => _UpcomingListState();
}

class _UpcomingListState extends ConsumerState<UpcomingList> {
  // Swiped-away songs stay hidden until the reloaded queue drops them, so a
  // rebuild never brings a dismissed row back into the tree.
  final _removed = <String>{};
  late List<QueueEntry> _items = _visible(widget.entries);

  List<QueueEntry> _visible(List<QueueEntry> all) {
    _removed.retainWhere((u) => all.any((e) => e.uid == u));
    return [for (final e in all) if (!_removed.contains(e.uid)) e];
  }

  @override
  void didUpdateWidget(UpcomingList old) {
    super.didUpdateWidget(old);
    if (!identical(old.entries, widget.entries)) _items = _visible(widget.entries);
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.read(playingBackendProvider);
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _items.length,
      proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
      onReorderItem: (from, to) async {
        if (to == from) return;
        final e = _items.removeAt(from);
        setState(() => _items.insert(to, e));
        await backend.moveInQueue(e.uid, widget.startIndex + to);
        ref.invalidate(queueViewProvider);
      },
      itemBuilder: (_, i) {
        final e = _items[i];
        return Dismissible(
          key: ValueKey(e.uid),
          direction: DismissDirection.endToStart,
          background: Container(alignment: Alignment.centerRight, padding: EdgeInsets.only(right: dp(30)), child: PIcon(PIcons.remove, size: dp(44), color: SereneColors.ink2)),
          onDismissed: (_) async {
            setState(() {
              _removed.add(e.uid);
              _items.removeWhere((x) => x.uid == e.uid);
            });
            await backend.removeFromQueue(e.uid);
            ref.invalidate(queueViewProvider);
          },
          child: _Row(
            entry: e,
            // Long-press (not a trailing button) keeps the row as drawn on board 03.
            onLongPress: () => showAddToPlaylist(context, ref, [e.track.id]),
            handle: ReorderableDragStartListener(
              index: i,
              child: Container(
                width: dp(92),
                height: dp(108),
                color: Colors.transparent,
                alignment: Alignment.centerRight,
                child: PIcon(PIcons.handle, size: dp(44), color: SereneColors.ink3),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// `.row.compact`: 108 px, 88 px cover, handle on the right.
class _Row extends StatelessWidget {
  const _Row({required this.entry, required this.handle, this.onLongPress});
  final QueueEntry entry;
  final VoidCallback? onLongPress;
  final Widget handle;

  @override
  Widget build(BuildContext context) {
    final t = entry.track;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onLongPress,
      child: SizedBox(
      height: dp(108),
      child: Row(children: [
        CoverArt(image: coverImageFor(t), cover: coverPaintFor(t), size: dp(88)),
        SizedBox(width: dp(28)),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Padding(padding: EdgeInsets.only(top: dp(2)), child: Text(t.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
          ]),
        ),
        handle,
      ]),
    ));
  }
}

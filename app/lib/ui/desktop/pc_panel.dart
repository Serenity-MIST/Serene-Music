/// The panel on the right: the queue, or the lyrics.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../mobile/browse/helpers.dart';
import '../mobile/browse/providers.dart';
import '../mobile/playing/playing_backend.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_lyrics.dart';
import 'pc_nav.dart';
import 'pc_song_extras.dart';
import 'pc_songs.dart';

class PcSidePanel extends ConsumerWidget {
  const PcSidePanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(pcNavProvider);
    final queue = nav.panel == PcPanel.queue;
    return Container(
      width: PcSize.panel,
      decoration: BoxDecoration(color: PcColors.content, border: Border(left: BorderSide(color: PcColors.line, width: px(1)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(px(16), px(14), px(8), px(6)),
            child: Row(
              children: [
                Expanded(child: Semantics(header: true, child: Text(queue ? 'Queue' : 'Lyrics', style: PcType.rowStrong))),
                if (queue && (ref.watch(queueViewProvider).value?.upcoming.isNotEmpty ?? false)) PcIcon(SereneIcons.plus, name: 'Save the queue in a playlist', glyph: 15, onTap: () => saveQueue(context, ref)),
                if (queue) const _Clear(),
                PcIcon(SereneIcons.close, name: 'Close', glyph: 15, onTap: () => nav.togglePanel(nav.panel)),
              ],
            ),
          ),
          Expanded(child: queue ? const PcQueue() : PcLyrics(track: ref.watch(playerSnapshotProvider.select((s) => s.value?.track)))),
        ],
      ),
    );
  }
}

class _Clear extends ConsumerWidget {
  const _Clear();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = ref.watch(queueViewProvider).value?.upcoming ?? const <QueueEntry>[];
    if (next.isEmpty) return const SizedBox.shrink();
    return PcIcon(
      SereneIcons.trash,
      name: 'Clear the queue',
      glyph: 15,
      onTap: () async {
        final b = ref.read(playingBackendProvider);
        final ids = [for (final e in next) e.track.id];
        await b.clearUpcoming();
        ref.invalidate(queueViewProvider);
        if (context.mounted) {
          showSereneMessage(context, 'Queue cleared', action: 'Undo', onAction: () async {
            await b.addToQueue(ids);
            ref.invalidate(queueViewProvider);
          });
        }
      },
    );
  }
}

/// What is on and what comes after it: songs you added, the list you play, and
/// what Serene goes on with after that.
class PcQueue extends ConsumerStatefulWidget {
  const PcQueue({super.key});
  @override
  ConsumerState<PcQueue> createState() => _PcQueueState();
}

class _PcQueueState extends ConsumerState<PcQueue> {
  /// Taken out, but still to be got back with Undo.
  final _gone = <String>{};
  (QueueEntry, Timer)? _going;
  late final PlayingBackend _b = ref.read(playingBackendProvider);
  static const _undo = Duration(seconds: 5);

  @override
  void dispose() {
    if (_going case (final e, final timer)?) {
      timer.cancel();
      unawaited(_b.removeFromQueue(e.uid).catchError((Object _) {}));
    }
    super.dispose();
  }

  Future<void> _act(Future<void> f) async {
    try {
      await f;
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't change the queue.");
    }
    if (mounted) ref.invalidate(queueViewProvider);
  }

  void _settle() {
    final (e, timer) = _going ?? (null, null);
    if (e == null) return;
    timer!.cancel();
    _going = null;
    // It started playing meanwhile: leave it.
    if (ref.read(queueViewProvider).value?.current?.uid == e.uid) {
      setState(() => _gone.remove(e.uid));
      return;
    }
    _act(_b.removeFromQueue(e.uid));
  }

  void _remove(QueueEntry e) {
    _settle();
    setState(() {
      _gone.add(e.uid);
      _going = (e, Timer(_undo, _settle));
    });
    showSereneMessage(context, 'Removed ${e.track.title}', action: 'Undo', duration: _undo, onAction: () {
      if (!mounted || _going?.$1.uid != e.uid) return;
      _going!.$2.cancel();
      setState(() {
        _going = null;
        _gone.remove(e.uid);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(queueViewProvider);
    if (!q.hasValue) {
      return q.hasError
          ? PcEmpty('Couldn’t load the queue', 'The music keeps playing.', action: 'Try again', onAction: () => ref.invalidate(queueViewProvider))
          : Padding(padding: EdgeInsets.all(px(16)), child: Text('Loading the queue', style: PcType.meta));
    }
    final v = q.requireValue;
    if (v.current == null && v.upcoming.isEmpty) {
      return PcDropSongs(
        onDrop: (songs) => ref.read(browseDataProvider).addToQueue([for (final t in songs) t.id]),
        child: const PcEmpty('Nothing queued', 'Drag songs here, or right-click one and choose Add to queue.'),
      );
    }

    // Each with its place in the queue, which the sections don't change.
    final up = [for (final (i, e) in v.upcoming.indexed) if (!_gone.contains(e.uid)) (i, e)];
    bool yours((int, QueueEntry) x) => x.$2.origin == QueueOrigin.playNext || x.$2.origin == QueueOrigin.user;
    final mine = up.takeWhile(yours).toList();
    final list = [for (final x in up.skip(mine.length)) if (x.$2.origin != QueueOrigin.radio) x];
    final radio = [for (final x in up.skip(mine.length)) if (x.$2.origin == QueueOrigin.radio) x];
    final queued = {?v.current?.track.id, for (final e in v.upcoming) e.track.id};
    final more = radio.isNotEmpty ? const <Track>[] : [for (final t in ref.watch(suggestedAfterQueueProvider).value ?? const <Track>[]) if (!queued.contains(t.id)) t];
    final from = v.state.context?.title;

    Widget part(List<(int, QueueEntry)> songs) => SliverReorderableList(
      itemCount: songs.length,
      itemExtent: px(46),
      onReorderItem: (a, b) => _act(_b.moveInQueue(songs[a].$2.uid, songs[b].$1)),
      itemBuilder: (context, i) {
        final (at, e) = songs[i];
        return ReorderableDragStartListener(
          key: ValueKey(e.uid),
          index: i,
          child: Material(
            type: MaterialType.transparency,
            child: _Item(e.track, onPlay: () => ref.read(serenePlayerProvider).skipTo(v.state.index + 1 + at), onRemove: () => _remove(e)),
          ),
        );
      },
    );

    return DragTarget<PcDrag>(
      onAcceptWithDetails: (d) => _act(ref.read(browseDataProvider).addToQueue([for (final t in d.data.tracks) t.id])),
      builder: (context, over, _) => PcScroll(
        builder: (context, scroll) => CustomScrollView(
          controller: scroll,
          slivers: [
            if (v.current != null) SliverToBoxAdapter(child: _Item(v.current!.track, now: true)),
            if (over.isNotEmpty) const SliverToBoxAdapter(child: _Name('Drop to add to the end')) else if (up.isEmpty) const SliverToBoxAdapter(child: _Name('Nothing after this')),
            if (mine.isNotEmpty) ...[
              const SliverToBoxAdapter(child: _Name('Added by you')),
              part(mine),
            ],
            if (list.isNotEmpty) ...[
              SliverToBoxAdapter(child: _Name((from?.isNotEmpty ?? false) ? 'Next from $from' : mine.isEmpty ? 'Next' : 'Then')),
              part(list),
            ],
            if (radio.isNotEmpty) ...[
              const SliverToBoxAdapter(child: _Name('Picked by Serene')),
              part(radio),
            ],
            if (more.isNotEmpty) ...[
              const SliverToBoxAdapter(child: _Name('Suggested. Click to add')),
              SliverFixedExtentList(
                itemExtent: px(46),
                delegate: SliverChildListDelegate([
                  for (final t in more)
                    _Item(t, onAdd: () async {
                      await _act(_b.addToQueue([t.id]));
                      ref.invalidate(suggestedAfterQueueProvider);
                    }),
                ]),
              ),
            ],
            SliverToBoxAdapter(child: SizedBox(height: px(24))),
          ],
        ),
      ),
    );
  }
}

class _Name extends StatelessWidget {
  const _Name(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: EdgeInsets.fromLTRB(px(16), px(12), px(16), px(6)), child: Text(text, style: PcType.meta));
}

class _Item extends ConsumerWidget {
  const _Item(this.t, {this.now = false, this.onPlay, this.onRemove, this.onAdd});
  final Track t;
  final bool now;
  final VoidCallback? onPlay, onRemove;

  /// Not in the queue yet: a click puts it there.
  final VoidCallback? onAdd;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: EdgeInsets.symmetric(horizontal: px(6), vertical: px(1)),
    child: PcTap(
      onTap: onPlay ?? onAdd,
      color: now ? PcColors.selected : SereneColors.transparent,
      onMenu: (at) => showSongMenu(context, ref, at, [t], onPlay: onPlay, onRemove: onRemove, removeText: 'Remove from the queue'),
      builder: (context, active, _) => Padding(
        padding: EdgeInsets.symmetric(horizontal: px(10), vertical: px(5)),
        child: Row(
          children: [
            CoverArt(image: imageForSize(context, t.artworkUrl, px(32) * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: px(32)),
            SizedBox(width: px(12)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: now ? SereneColors.amber : null)),
                  Text(t.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                ],
              ),
            ),
            if (active && onRemove != null) ExcludeFocus(child: PcIcon(SereneIcons.close, name: 'Remove ${t.title}', size: 26, glyph: 12, onTap: onRemove))
            else
              onAdd != null && active
                  ? SereneIcon(SereneIcons.plus, size: px(14), color: SereneColors.ink)
                  : Text(formatDuration(t.durationMs), style: PcType.meta.tabular),
          ],
        ),
      ),
      child: const SizedBox.shrink(),
    ),
  );
}

/// The panel on the right: the queue, or the lyrics.
library;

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

/// What is on and what comes after it.
class PcQueue extends ConsumerWidget {
  const PcQueue({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(queueViewProvider);
    if (!q.hasValue) {
      return q.hasError
          ? PcEmpty('Couldn’t load the queue', 'The music keeps playing.', action: 'Try again', onAction: () => ref.invalidate(queueViewProvider))
          : const SizedBox.shrink();
    }
    final v = q.requireValue;
    final b = ref.read(playingBackendProvider);
    if (v.current == null && v.upcoming.isEmpty) {
      return PcDropSongs(
        onDrop: (songs) => ref.read(browseDataProvider).addToQueue([for (final t in songs) t.id]),
        child: const PcEmpty('Nothing queued', 'Drag songs here, or right-click one and choose Add to queue.'),
      );
    }
    Future<void> act(Future<void> f) async {
      try {
        await f;
      } catch (_) {
        if (context.mounted) showSereneMessage(context, "Couldn't change the queue.");
      }
      ref.invalidate(queueViewProvider);
    }

    return DragTarget<PcDrag>(
      onAcceptWithDetails: (d) => act(ref.read(browseDataProvider).addToQueue([for (final t in d.data.tracks) t.id])),
      builder: (context, over, _) => PcScroll(builder: (context, scroll) => CustomScrollView(controller: scroll, 
        slivers: [
          if (v.current != null) ...[
            SliverToBoxAdapter(child: _Item(v.current!.track, now: true)),
          ],
          SliverToBoxAdapter(child: _Name(over.isNotEmpty ? 'Drop to add to the end' : v.upcoming.isEmpty ? 'Nothing after this' : (v.state.context?.title?.isNotEmpty ?? false) ? 'Next from ${v.state.context!.title}' : 'Next')),
          SliverReorderableList(
            itemCount: v.upcoming.length,
            itemExtent: px(46),
            onReorderItem: (from, to) => act(b.moveInQueue(v.upcoming[from].uid, to)),
            itemBuilder: (context, i) {
              final e = v.upcoming[i];
              return ReorderableDragStartListener(
                key: ValueKey(e.uid),
                index: i,
                child: Material(
                  type: MaterialType.transparency,
                  child: _Item(e.track, onPlay: () => ref.read(serenePlayerProvider).skipTo(v.state.index + 1 + i), onRemove: () => act(b.removeFromQueue(e.uid))),
                ),
              );
            },
          ),
          SliverToBoxAdapter(child: SizedBox(height: px(24))),
        ],
      )),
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
  const _Item(this.t, {this.now = false, this.onPlay, this.onRemove});
  final Track t;
  final bool now;
  final VoidCallback? onPlay, onRemove;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: EdgeInsets.symmetric(horizontal: px(6), vertical: px(1)),
    child: PcTap(
      onTap: onPlay,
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
              Text(formatDuration(t.durationMs), style: PcType.meta.tabular),
          ],
        ),
      ),
      child: const SizedBox.shrink(),
    ),
  );
}

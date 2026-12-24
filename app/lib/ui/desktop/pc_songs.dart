/// The song list of the PC app: click to choose, double-click or Enter to play,
/// Shift and Ctrl for several, right-click for what you can do, drag to a playlist.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import '../mobile/extras/share/share.dart';
import 'pc_kit.dart';

/// Songs being dragged with the mouse.
class PcDrag {
  const PcDrag(this.tracks);
  final List<Track> tracks;
}

/// What you can do with [tracks]. [onRemove] takes them out of the list shown.
Future<void> showSongMenu(BuildContext context, WidgetRef ref, Offset at, List<Track> tracks, {VoidCallback? onPlay, VoidCallback? onRemove, String removeText = 'Remove from this playlist'}) {
  final data = ref.read(browseDataProvider);
  final ids = [for (final t in tracks) t.id];
  final one = tracks.length == 1 ? tracks.first : null;
  final liked = ref.read(likedIdsProvider).value ?? const <String>{};
  final saved = ref.read(downloadedIdsProvider).value ?? const <String>{};
  final offline = ref.read(isOfflineProvider);
  final allLiked = ids.every(liked.contains);
  final toSave = [for (final t in tracks) if (!t.isLocal && !saved.contains(t.id)) t.id];
  final what = one == null ? songsLabel(ids.length) : one.title;

  Future<void> run(Future<void> Function() f, String done) async {
    try {
      await f();
      if (context.mounted) showSereneMessage(context, done);
    } catch (e) {
      if (context.mounted) showSereneMessage(context, errorText(e, 'That did not work.'));
    }
  }

  return showPcMenu(context, at, [
    if (onPlay != null) PcMenuItem(SereneIcons.playOutline, 'Play', onPlay),
    PcMenuItem(SereneIcons.queueNext, 'Play next', () => run(() => data.playNext(ids), '$what plays next')),
    PcMenuItem(SereneIcons.queueAdd, 'Add to queue', () => run(() => data.addToQueue(ids), 'Added $what to the queue')),
    null,
    PcMenuItem(SereneIcons.plus, 'Add to playlist', () => showAddToPlaylist(context, ref, ids)),
    PcMenuItem(
      SereneIcons.heart,
      allLiked ? 'Remove from Liked Songs' : 'Add to Liked Songs',
      () => run(() async {
        for (final t in tracks) {
          await toggleLike(ref, t, !allLiked);
        }
      }, allLiked ? 'Removed $what from Liked Songs' : 'Added $what to Liked Songs'),
    ),
    if (toSave.isNotEmpty && !offline) PcMenuItem(SereneIcons.download, 'Download', () => runDownload(context, ref, (m) => data.downloadTracks(toSave, m))),
    if (onRemove != null) PcMenuItem(SereneIcons.trash, removeText, onRemove),
    if (one != null) ...[
      null,
      if (one.albumId != null) PcMenuItem(SereneIcons.disc, 'Go to album', () => openAlbum(context, one.albumId!)),
      if (one.artists.any((a) => a.artistId.isNotEmpty)) PcMenuItem(SereneIcons.profile, 'Go to artist', () => openTrackArtist(context, one)),
      PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.track(one))),
      PcMenuItem(SereneIcons.moreHorizontal, 'More', () => showTrackMore(context, ref, one, downloaded: saved.contains(one.id), offline: offline)),
    ],
  ]);
}

enum PcSort { none, title, album, length }

/// How a song list is filtered and ordered on screen.
List<Track> arrangeSongs(List<Track> all, {String filter = '', PcSort sort = PcSort.none, bool down = false}) {
  final words = filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final out = [
    for (final t in all)
      if (words.every('${t.title} ${t.artistDisplay} ${t.albumTitle ?? ''}'.toLowerCase().contains)) t,
  ];
  if (sort == PcSort.none) return out;
  int by(Track a, Track b) => switch (sort) {
    PcSort.album => (a.albumTitle ?? '').toLowerCase().compareTo((b.albumTitle ?? '').toLowerCase()),
    PcSort.length => (a.durationMs ?? 0).compareTo(b.durationMs ?? 0),
    _ => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
  };
  out.sort((a, b) => down ? by(b, a) : by(a, b));
  return out;
}

class PcSongs extends ConsumerStatefulWidget {
  const PcSongs({super.key, required this.tracks, required this.onPlay, this.showAlbum = true, this.showCover = true, this.albumArtist, this.sort = PcSort.none, this.sortDown = false, this.onSort, this.onRemove, this.removeText = 'Remove from this playlist'});
  final List<Track> tracks;
  final void Function(Track t) onPlay;

  /// Off on an album's own page.
  final bool showAlbum;
  final bool showCover;

  /// On an album's page: only songs by someone else say who.
  final String? albumArtist;
  final PcSort sort;
  final bool sortDown;

  /// Null: no column names.
  final ValueChanged<PcSort>? onSort;
  final ValueChanged<List<Track>>? onRemove;
  final String removeText;

  @override
  ConsumerState<PcSongs> createState() => _PcSongsState();
}

class _PcSongsState extends ConsumerState<PcSongs> {
  final _focus = FocusNode(debugLabel: 'songs');
  final _sliver = GlobalKey();
  final _chosen = <int>{};
  int? _cursor, _anchor;
  int _lastRow = -1;
  Duration _lastTap = Duration.zero;

  @override
  void didUpdateWidget(PcSongs old) {
    super.didUpdateWidget(old);
    if (old.tracks.length != widget.tracks.length || old.sort != widget.sort || old.sortDown != widget.sortDown) {
      _chosen.clear();
      _cursor = _anchor = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<Track> get _picked => [for (final i in _chosen.toList()..sort()) if (i < widget.tracks.length) widget.tracks[i]];

  void _choose(int i, {bool range = false, bool toggle = false}) {
    setState(() {
      if (range && _anchor != null) {
        _chosen
          ..clear()
          ..addAll([for (var k = math.min(_anchor!, i); k <= math.max(_anchor!, i); k++) k]);
      } else if (toggle) {
        _chosen.contains(i) ? _chosen.remove(i) : _chosen.add(i);
        _anchor = i;
      } else {
        _chosen
          ..clear()
          ..add(i);
        _anchor = i;
      }
      _cursor = i;
    });
  }

  void _down(int i, PointerDownEvent e) {
    if (e.buttons != kPrimaryButton) return;
    _focus.requestFocus();
    final k = HardwareKeyboard.instance;
    final twice = _lastRow == i && e.timeStamp - _lastTap < const Duration(milliseconds: 400);
    _lastRow = i;
    _lastTap = e.timeStamp;
    if (twice) {
      _lastRow = -1;
      return widget.onPlay(widget.tracks[i]);
    }
    // A press on one of several chosen songs may be the start of a drag of all of them.
    if (_chosen.contains(i) && _chosen.length > 1 && !k.isControlPressed && !k.isShiftPressed) return;
    _choose(i, range: k.isShiftPressed, toggle: k.isControlPressed);
  }

  void _menu(int i, Offset at) {
    if (!_chosen.contains(i)) _choose(i);
    final songs = _picked;
    showSongMenu(context, ref, at, songs, onPlay: () => widget.onPlay(widget.tracks[i]), onRemove: widget.onRemove == null ? null : () => widget.onRemove!(songs), removeText: widget.removeText);
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || widget.tracks.isEmpty) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    final last = widget.tracks.length - 1;
    int? to;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown when !k.isControlPressed:
        to = math.min(last, (_cursor ?? -1) + 1);
      case LogicalKeyboardKey.arrowUp when !k.isControlPressed:
        to = math.max(0, (_cursor ?? 1) - 1);
      case LogicalKeyboardKey.pageDown:
        to = math.min(last, (_cursor ?? 0) + 10);
      case LogicalKeyboardKey.pageUp:
        to = math.max(0, (_cursor ?? 0) - 10);
      case LogicalKeyboardKey.home:
        to = 0;
      case LogicalKeyboardKey.end:
        to = last;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter when _cursor != null:
        widget.onPlay(widget.tracks[_cursor!]);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyA when k.isControlPressed:
        setState(() => _chosen.addAll([for (var i = 0; i <= last; i++) i]));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.delete when widget.onRemove != null && _chosen.isNotEmpty:
        widget.onRemove!(_picked);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.contextMenu when _cursor != null:
        _menu(_cursor!, context.findRenderObject()!.getTransformTo(null).getTranslation().let((v) => Offset(v.x + px(120), v.y + px(80))));
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
    _choose(to, range: k.isShiftPressed);
    _reveal(to);
    return KeyEventResult.handled;
  }

  /// Scrolls so row [i] is in view.
  void _reveal(int i) {
    final pos = Scrollable.maybeOf(context)?.position;
    final sliver = _sliver.currentContext?.findRenderObject();
    if (pos == null || sliver is! RenderSliver) return;
    final top = sliver.constraints.precedingScrollExtent + i * PcSize.row;
    final want = top < pos.pixels + px(56)
        ? top - px(56)
        : top + PcSize.row > pos.pixels + pos.viewportDimension
        ? top + PcSize.row - pos.viewportDimension + px(8)
        : null;
    if (want != null) pos.jumpTo(want.clamp(pos.minScrollExtent, pos.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final liked = ref.watch(likedIdsProvider).value ?? const <String>{};
    final saved = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final hidden = ref.watch(hiddenTrackIdsProvider).value ?? const <String>{};
    final offline = ref.watch(isOfflineProvider);
    final now = ref.watch(nowPlayingIdProvider);
    final playing = ref.watch(isPlayingProvider);
    return SliverMainAxisGroup(
      slivers: [
        if (widget.onSort != null) SliverToBoxAdapter(child: _Columns(sort: widget.sort, down: widget.sortDown, onSort: widget.onSort!, showAlbum: widget.showAlbum, showCover: widget.showCover)),
        // Tab lands on the list once; the arrow keys go through it.
        SliverToBoxAdapter(
          child: Focus(focusNode: _focus, onKeyEvent: _key, onFocusChange: (f) => setState(() {
            if (f && _cursor == null && PcInput.keyboard.value && widget.tracks.isNotEmpty) _cursor = 0;
          }), child: const SizedBox.shrink()),
        ),
        SliverFixedExtentList(
          key: _sliver,
          itemExtent: PcSize.row,
          delegate: SliverChildBuilderDelegate(childCount: widget.tracks.length, (context, i) {
            final t = widget.tracks[i];
            return _Row(
              key: ValueKey('song-$i-${t.id}'),
              track: t,
              number: i + 1,
              chosen: _chosen.contains(i),
              cursor: _cursor == i && _focus.hasFocus && PcInput.keyboard.value,
              now: t.id == now,
              playing: playing,
              liked: liked.contains(t.id),
              saved: t.isLocal || saved.contains(t.id),
              dim: hidden.contains(t.id) || !trackPlayable(t, saved, offline),
              showAlbum: widget.showAlbum,
              showCover: widget.showCover,
              byline: widget.albumArtist == null || t.artistDisplay != widget.albumArtist,
              dragging: () => _chosen.contains(i) ? _picked : [t],
              onDown: (e) => _down(i, e),
              onPlay: () => widget.onPlay(t),
              onMenu: (at) => _menu(i, at),
              onLike: () => toggleLike(ref, t, !liked.contains(t.id)),
            );
          }),
        ),
      ],
    );
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

const _narrow = 720.0;

class _Columns extends StatelessWidget {
  const _Columns({required this.sort, required this.down, required this.onSort, required this.showAlbum, required this.showCover});
  final PcSort sort;
  final bool down;
  final ValueChanged<PcSort> onSort;
  final bool showAlbum, showCover;

  @override
  Widget build(BuildContext context) {
    Widget name(String text, PcSort s, {bool right = false}) => Align(
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      // The words line up with the column; only the pill reaches past it.
      child: Transform.translate(
      offset: Offset(right ? px(8) : -px(8), 0),
      child: PcTap(
        onTap: () => onSort(s),
        label: sort == s ? 'Sorted by $text, ${down ? 'last first' : 'first first'}' : 'Sort by $text',
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: px(8), vertical: px(4)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, style: PcType.meta.copyWith(color: sort == s ? SereneColors.ink : SereneColors.ink2)),
              if (sort == s) ...[
                SizedBox(width: px(4)),
                RotatedBox(quarterTurns: down ? 0 : 2, child: SereneIcon(SereneIcons.arrowDown, size: px(11), color: SereneColors.ink)),
              ],
            ],
          ),
        ),
      ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => Padding(
        padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
        child: Row(
          children: [
            SizedBox(width: px(showCover ? 86 : 40)),
            Expanded(flex: 5, child: name('Title', PcSort.title)),
            if (showAlbum && box.maxWidth > px(_narrow)) Expanded(flex: 3, child: name('Album', PcSort.album)),
            SizedBox(width: px(122), child: name('Length', PcSort.length, right: true)),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatefulWidget {
  const _Row({
    super.key,
    required this.track,
    required this.number,
    required this.chosen,
    required this.cursor,
    required this.now,
    required this.playing,
    required this.liked,
    required this.saved,
    required this.dim,
    required this.showAlbum,
    required this.showCover,
    required this.byline,
    required this.dragging,
    required this.onDown,
    required this.onPlay,
    required this.onMenu,
    required this.onLike,
  });
  final Track track;
  final int number;
  final bool chosen, cursor, now, playing, liked, saved, dim, showAlbum, showCover, byline;
  final List<Track> Function() dragging;
  final ValueChanged<PointerDownEvent> onDown;
  final VoidCallback onPlay, onLike;
  final ValueChanged<Offset> onMenu;
  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final t = w.track;
    final ink = w.now
        ? SereneColors.amber
        : w.dim
        ? SereneColors.ink3
        : SereneColors.ink;
    final row = LayoutBuilder(
      builder: (context, box) => Container(
        margin: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
        padding: EdgeInsets.symmetric(horizontal: px(12)),
        decoration: BoxDecoration(
          color: w.chosen
              ? SereneColors.ink14
              : _hover
              ? SereneColors.ink7
              : null,
          borderRadius: SereneRadii.pill,
          border: w.cursor ? Border.all(color: SereneColors.ink, width: px(2)) : null,
        ),
        child: Row(
          children: [
            SizedBox(
              width: px(40),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _hover
                    ? ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Play ${t.title}', size: 28, glyph: 13, onTap: w.onPlay, color: SereneColors.ink))
                    : Padding(
                        padding: EdgeInsets.only(left: px(4)),
                        child: w.now ? NowPlayingBars(animate: w.playing, size: px(14)) : Text('${w.number}', style: PcType.meta.tabular),
                      ),
              ),
            ),
            if (w.showCover) ...[
              CoverArt(image: imageForSize(context, t.artworkUrl, px(34) * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: px(34), grey: w.dim),
              SizedBox(width: px(12)),
            ],
            Expanded(
              flex: 5,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(color: ink, height: 1.25)),
                  if (w.byline) Text(t.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta.copyWith(color: w.dim ? SereneColors.ink3 : null, height: 1.25)),
                ],
              ),
            ),
            if (w.showAlbum && box.maxWidth > px(_narrow))
              Expanded(
                flex: 3,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(8)),
                  child: Text(t.albumTitle ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                ),
              ),
            SizedBox(
              width: px(76),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (w.saved && !t.isLocal) Tooltip(message: 'Downloaded', child: SereneIcon(SereneIcons.downloadedArrow, size: px(13), color: SereneColors.ink2)),
                  if (_hover || w.liked)
                    ExcludeFocus(
                      child: PcIcon(w.liked ? SereneIcons.heartFilled : SereneIcons.heart, name: w.liked ? 'Remove from Liked Songs' : 'Add to Liked Songs', size: 30, glyph: 15, on: w.liked, onTap: w.onLike),
                    )
                  else
                    SizedBox(width: px(30)),
                ],
              ),
            ),
            SizedBox(width: px(46), child: Text(formatDuration(t.durationMs), textAlign: TextAlign.right, style: PcType.meta.tabular)),
          ],
        ),
      ),
    );
    return Semantics(
      container: true,
      selected: w.chosen,
      label: '${t.title}, ${t.artistDisplay}${w.now ? ', playing now' : ''}',
      onTap: w.onPlay,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Draggable<PcDrag>(
          data: PcDrag(w.dragging()),
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: _DragPill(w.dragging()),
          maxSimultaneousDrags: 1,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (d) => w.onMenu(d.globalPosition),
            child: Listener(onPointerDown: w.onDown, behavior: HitTestBehavior.opaque, child: row),
          ),
        ),
      ),
    );
  }
}

class _DragPill extends StatelessWidget {
  const _DragPill(this.tracks);
  final List<Track> tracks;
  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: Offset(px(12), px(8)),
    child: Material(
      color: SereneColors.menuPill,
      shape: const StadiumBorder(),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: px(14), vertical: px(7)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: px(260)),
          child: Text(tracks.length == 1 ? tracks.first.title : songsLabel(tracks.length), maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
        ),
      ),
    ),
  );
}

/// Lets songs be dropped on [child] (a playlist, Liked Songs, the queue).
class PcDropSongs extends StatelessWidget {
  const PcDropSongs({super.key, required this.child, required this.onDrop});
  final Widget child;
  final ValueChanged<List<Track>> onDrop;
  @override
  Widget build(BuildContext context) => DragTarget<PcDrag>(
    onAcceptWithDetails: (d) => onDrop(d.data.tracks),
    builder: (context, over, _) => DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(borderRadius: SereneRadii.pill, border: over.isEmpty ? null : Border.all(color: SereneColors.ink, width: px(2))),
      child: child,
    ),
  );
}

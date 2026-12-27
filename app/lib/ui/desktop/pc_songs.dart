/// The song list of the PC app: click to choose, double-click or Enter to play,
/// Shift and Ctrl for several, right-click for what you can do, drag to a playlist.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/features/home_extras.dart' show skippedInPlaylistProvider;
import '../mobile/browse/download_activity.dart' show downloadMarkFor;
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import '../mobile/extras/share/share.dart';
import 'pc_data.dart';
import 'pc_dialogs.dart';
import 'pc_icons.dart';
import 'pc_song_extras.dart';
import '../../design/desktop/pc_kit.dart';

/// Songs being dragged with the mouse.
class PcDrag {
  const PcDrag(this.tracks);
  final List<Track> tracks;
}

/// What you can do with [tracks]. [onRemove] takes them out of the list shown.
Future<void> showSongMenu(BuildContext context, WidgetRef ref, Offset at, List<Track> tracks, {VoidCallback? onPlay, VoidCallback? onRemove, String removeText = 'Remove from playlist', String? playlistId, List<PcMenuItem?> extra = const []}) {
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

  final lists = ref.read(playlistsProvider).value ?? const <Playlist>[];
  final file = one != null && (one.isLocal || saved.contains(one.id));
  return showPcMenu(context, at, [
    if (onPlay != null) PcMenuItem(SereneIcons.playOutline, 'Play', onPlay, keys: 'Enter'),
    PcMenuItem(SereneIcons.queueNext, 'Play next', () => run(() => data.playNext(ids), '$what plays next'), keys: 'Shift+Enter'),
    PcMenuItem(SereneIcons.queueAdd, 'Add to queue', () => run(() => data.addToQueue(ids), 'Added $what to the queue'), keys: 'Ctrl+Q'),
    PcMenuItem(SereneIcons.plus, 'Add to playlist', null, sub: [
      PcMenuItem(SereneIcons.plus, 'New playlist', () => newPlaylist(context, ref, songs: tracks)),
      if (lists.isNotEmpty) null,
      for (final p in lists) PcMenuItem(null, p.name, () => addSongsTo(context, ref, p, tracks), leading: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: px(18))),
    ]),
    null,
    PcMenuItem(SereneIcons.heart, allLiked ? 'Remove from Liked Songs' : 'Like', () => likeSongs(context, ref, tracks), keys: 'Ctrl+L'),
    if (toSave.isNotEmpty && !offline) PcMenuItem(SereneIcons.download, 'Download', () => runDownload(context, ref, (m) => data.downloadTracks(toSave, m))),
    if (one != null) ...[
      null,
      if (one.albumId != null) PcMenuItem(SereneIcons.disc, 'Go to album', () => openAlbum(context, one.albumId!)),
      if (one.artists.any((a) => a.artistId.isNotEmpty)) PcMenuItem(SereneIcons.profile, 'Go to artist', () => openTrackArtist(context, one)),
      if (file)
        PcMenuItem(PcIcons.showFile, 'Show in File Explorer', () async {
          try {
            final path = await songFile(one);
            if (path != null && await showInExplorer(path)) return;
          } catch (_) {/* said below */}
          if (context.mounted) showSereneMessage(context, "Couldn't find the file for ${one.title}.");
        }),
      PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.track(one))),
      if (!offline && !one.isLocal) PcMenuItem(SereneIcons.radioWaves, 'Start radio', () => startSongRadio(context, ref, one)),
      PcMenuItem(SereneIcons.moreHorizontal, 'More', null, sub: songExtras(context, ref, one, playlistId: playlistId)),
    ],
    if (extra.isNotEmpty) ...[null, ...extra],
    if (onRemove != null) ...[null, PcMenuItem(SereneIcons.trash, removeText, onRemove, keys: 'Delete')],
  ]);
}

/// Likes [tracks], or unlikes them when all of them are liked already.
Future<void> likeSongs(BuildContext context, WidgetRef ref, List<Track> tracks) async {
  final liked = ref.read(likedIdsProvider).value ?? const <String>{};
  final off = tracks.every((t) => liked.contains(t.id));
  final what = tracks.length == 1 ? tracks.first.title : songsLabel(tracks.length);
  try {
    for (final t in tracks) {
      await toggleLike(ref, t, !off);
    }
    if (context.mounted) showSereneMessage(context, off ? 'Removed $what from Liked Songs' : 'Added $what to Liked Songs');
  } catch (e) {
    if (context.mounted) showSereneMessage(context, errorText(e, 'That did not work.'));
  }
}

enum PcSort { none, title, artist, album, added, length }

/// How a song list is filtered and ordered on screen.
List<Track> arrangeSongs(List<Track> all, {String filter = '', PcSort sort = PcSort.none, bool down = false, Map<String, int> added = const {}}) {
  final words = filter.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final out = [
    for (final t in all)
      if (words.every('${t.title} ${t.artistDisplay} ${t.albumTitle ?? ''}'.toLowerCase().contains)) t,
  ];
  if (sort == PcSort.none) return out;
  int by(Track a, Track b) => switch (sort) {
    PcSort.album => (a.albumTitle ?? '').toLowerCase().compareTo((b.albumTitle ?? '').toLowerCase()),
    PcSort.artist => a.artistDisplay.toLowerCase().compareTo(b.artistDisplay.toLowerCase()),
    PcSort.added => (added[a.id] ?? 0).compareTo(added[b.id] ?? 0),
    PcSort.length => (a.durationMs ?? 0).compareTo(b.durationMs ?? 0),
    _ => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
  };
  out.sort((a, b) => down ? by(b, a) : by(a, b));
  return out;
}

class PcSongs extends ConsumerStatefulWidget {
  const PcSongs({super.key, required this.tracks, required this.onPlay, this.showAlbum = true, this.showCover = true, this.showArtist = true, this.added, this.onChosen, this.sort = PcSort.none, this.sortDown = false, this.onSort, this.onRemove, this.removeText = 'Remove from playlist', this.playlistId, this.notes = const {}});

  /// A few words after a song's name, by its id ("Live", "12 plays").
  final Map<String, String> notes;

  /// Set in a playlist of your own.
  final String? playlistId;
  final List<Track> tracks;
  final void Function(Track t) onPlay;

  /// Off on an album's own page.
  final bool showAlbum;
  final bool showCover;

  final bool showArtist;

  /// When each song was put in the list, by its id. Null: no such column.
  final Map<String, int>? added;

  /// How many are selected.
  final ValueChanged<int>? onChosen;
  final PcSort sort;
  final bool sortDown;

  /// Null: the column names can't be clicked.
  final ValueChanged<PcSort>? onSort;
  final ValueChanged<List<Track>>? onRemove;
  final String removeText;

  @override
  ConsumerState<PcSongs> createState() => _PcSongsState();
}

/// The song list has the keyboard and songs are selected in it, so a shortcut
/// that would act on the playing song is for them.
bool pcSongsHaveKeys = false;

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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tell();
      });
    }
  }

  @override
  void dispose() {
    if (_focus.hasFocus) pcSongsHaveKeys = false;
    _focus.dispose();
    super.dispose();
  }

  void _tell() {
    pcSongsHaveKeys = _focus.hasFocus && _chosen.isNotEmpty;
    widget.onChosen?.call(_chosen.length);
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
    _tell();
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
    showSongMenu(context, ref, at, songs, onPlay: () => widget.onPlay(widget.tracks[i]), onRemove: widget.onRemove == null ? null : () => widget.onRemove!(songs), removeText: widget.removeText, playlistId: widget.playlistId);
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
      case LogicalKeyboardKey.enter when k.isShiftPressed && _chosen.isNotEmpty:
        _add(ref.read(browseDataProvider).playNext, 'plays next');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyQ when k.isControlPressed && _chosen.isNotEmpty:
        _add(ref.read(browseDataProvider).addToQueue, 'added to the queue');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyL when k.isControlPressed && !k.isShiftPressed && _chosen.isNotEmpty:
        likeSongs(context, ref, _picked);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter when _cursor != null:
        widget.onPlay(widget.tracks[_cursor!]);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyA when k.isControlPressed:
        setState(() => _chosen.addAll([for (var i = 0; i <= last; i++) i]));
        _tell();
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

  Future<void> _add(Future<void> Function(List<String>) f, String done) async {
    final songs = _picked;
    try {
      await f([for (final t in songs) t.id]);
      if (mounted) showSereneMessage(context, '${songs.length == 1 ? songs.first.title : songsLabel(songs.length)} $done');
    } catch (e) {
      if (mounted) showSereneMessage(context, errorText(e, 'That did not work.'));
    }
  }

  /// Scrolls so row [i] is in view.
  void _reveal(int i) {
    final pos = Scrollable.maybeOf(context)?.position;
    final sliver = _sliver.currentContext?.findRenderObject();
    if (pos == null || sliver is! RenderSliver) return;
    final top = sliver.constraints.precedingScrollExtent + i * PcSize.song;
    final want = top < pos.pixels + px(36)
        ? top - px(36)
        : top + PcSize.song > pos.pixels + pos.viewportDimension
        ? top + PcSize.song - pos.viewportDimension + px(8)
        : null;
    if (want != null) pos.jumpTo(want.clamp(pos.minScrollExtent, pos.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final liked = ref.watch(likedIdsProvider).value ?? const <String>{};
    final saved = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final hidden = ref.watch(hiddenTrackIdsProvider).value ?? const <String>{};
    final list = widget.playlistId;
    final skipped = list == null ? const <String>{} : ref.watch(skippedInPlaylistProvider(list)).value ?? const <String>{};
    final offline = ref.watch(isOfflineProvider);
    final now = ref.watch(nowPlayingIdProvider);
    final playing = ref.watch(isPlayingProvider);
    final shape = _Shape(cover: widget.showCover, artist: widget.showArtist, album: widget.showAlbum, added: widget.added != null, share: ref.watch(pcColumnsProvider));
    return SliverMainAxisGroup(
      slivers: [
        SliverPersistentHeader(pinned: true, delegate: _Header(_Columns(shape: shape, sort: widget.sort, down: widget.sortDown, onSort: widget.onSort))),
        // Tab lands on the list once; the arrow keys go through it.
        SliverToBoxAdapter(
          child: Focus(focusNode: _focus, onKeyEvent: _key, onFocusChange: (f) {
            setState(() {
              if (f && _cursor == null && PcInput.keyboard.value && widget.tracks.isNotEmpty) _cursor = 0;
            });
            pcSongsHaveKeys = f && _chosen.isNotEmpty;
          }, child: const SizedBox.shrink()),
        ),
        SliverFixedExtentList(
          key: _sliver,
          itemExtent: PcSize.song,
          delegate: SliverChildBuilderDelegate(childCount: widget.tracks.length, (context, i) {
            final t = widget.tracks[i];
            // Hidden by itself, or by an artist who is blocked.
            final gone = hidden.contains(t.id) || t.artists.any((a) => hidden.contains(a.artistId));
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
              note: gone ? 'Hidden' : widget.notes[t.id],
              dim: gone || skipped.contains(t.id) || !trackPlayable(t, saved, offline),
              shape: shape,
              added: widget.added?[t.id],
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

/// How the free width is shared by Title, Artist and Album. Drag a column's edge to change it.
class PcColumns extends Notifier<(double, double, double)> {
  static const _key = 'pc_columns';
  static const start = (2.2, 1.3, 1.6);

  @override
  (double, double, double) build() {
    unawaited(_load());
    return start;
  }

  Future<void> _load() async {
    try {
      final raw = await getDeviceSetting(key: _key);
      final v = raw == null ? null : [for (final x in jsonDecode(raw) as List) (x as num).toDouble()];
      if (v != null && v.length == 3 && v.every((x) => x >= 0.4 && x < 10)) state = (v[0], v[1], v[2]);
    } catch (_) {/* the first shape is fine */}
  }

  void set((double, double, double) v) => state = v;

  Future<void> save() async {
    try {
      await setDeviceSetting(key: _key, valueJson: jsonEncode([state.$1, state.$2, state.$3]));
    } catch (_) {/* only the widths are lost */}
  }
}

final pcColumnsProvider = NotifierProvider<PcColumns, (double, double, double)>(PcColumns.new);

/// Which columns a table has, and how wide each is in the width there is.
class _Shape {
  const _Shape({required this.cover, required this.artist, required this.album, required this.added, required this.share});
  final bool cover, artist, album, added;
  final (double, double, double) share;

  static final number = px(40);
  static final day = px(84);
  static final heart = px(32);
  static final length = px(48);

  /// The outer margin and the padding inside a row.
  static double get side => PcSize.gutter;

  ({double title, double artist, double album, double added}) of(double width) {
    final w = width - side * 2;
    final hasAlbum = album && width >= px(640);
    final hasDay = added && width >= px(720);
    final hasArtist = artist && width >= px(440);
    final free = w - number - heart - length - (hasDay ? day : 0);
    final all = share.$1 + (hasArtist ? share.$2 : 0) + (hasAlbum ? share.$3 : 0);
    return (title: free * share.$1 / all, artist: hasArtist ? free * share.$2 / all : 0, album: hasAlbum ? free * share.$3 / all : 0, added: hasDay ? day : 0);
  }

  @override
  bool operator ==(Object o) => o is _Shape && o.cover == cover && o.artist == artist && o.album == album && o.added == added && o.share == share;
  @override
  int get hashCode => Object.hash(cover, artist, album, added, share);
}

/// The column names stay at the top while the songs scroll.
class _Header extends SliverPersistentHeaderDelegate {
  _Header(this.child);
  final _Columns child;
  @override
  double get minExtent => px(32);
  @override
  double get maxExtent => px(32);
  @override
  // Clear on the page's colour, solid once songs go under it.
  Widget build(BuildContext context, double shrink, bool overlaps) => ColoredBox(color: shrink > 0 || overlaps ? PcColors.content : SereneColors.transparent, child: child);
  @override
  bool shouldRebuild(_Header old) => old.child.shape != child.shape || old.child.sort != child.sort || old.child.down != child.down;
}

class _Columns extends ConsumerWidget {
  const _Columns({required this.shape, required this.sort, required this.down, required this.onSort});
  final _Shape shape;
  final PcSort sort;
  final bool down;
  final ValueChanged<PcSort>? onSort;

  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
    builder: (context, box) {
      final c = shape.of(box.maxWidth);
      Widget name(String text, PcSort s, double width, {bool right = false, void Function(double dx)? onDrag}) {
        final label = Row(
          mainAxisAlignment: right ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta.copyWith(color: sort == s ? SereneColors.ink : null))),
            if (sort == s) ...[SizedBox(width: px(4)), RotatedBox(quarterTurns: down ? 0 : 2, child: SereneIcon(SereneIcons.arrowDown, size: px(11), color: SereneColors.ink))],
          ],
        );
        return SizedBox(
          width: width,
          height: px(32),
          child: Stack(
            children: [
              Positioned.fill(
                child: PcTap(
                  onTap: onSort == null ? null : () => onSort!(s),
                  label: sort == s ? '$text, sorted, ${down ? 'last first' : 'first first'}' : 'Sort by $text',
                  hover: SereneColors.transparent,
                  child: Align(alignment: Alignment.centerLeft, child: label),
                ),
              ),
              if (onDrag != null)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: px(10),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
                      onHorizontalDragEnd: (_) => ref.read(pcColumnsProvider.notifier).save(),
                      onDoubleTap: () {
                        ref.read(pcColumnsProvider.notifier)
                          ..set(PcColumns.start)
                          ..save();
                      },
                      child: Center(child: SizedBox(width: px(1), height: px(14), child: const ColoredBox(color: PcColors.line))),
                    ),
                  ),
                ),
            ],
          ),
        );
      }

      // What one column gains, the next one loses.
      void move(double dx, {required bool first}) {
        final (t, a, b) = ref.read(pcColumnsProvider);
        final unit = c.title / t;
        final d = dx / unit;
        final n = ref.read(pcColumnsProvider.notifier);
        if (first && c.artist > 0) {
          if (t + d > 0.8 && a - d > 0.5) n.set((t + d, a - d, b));
        } else if (first) {
          if (t + d > 0.8 && b - d > 0.5) n.set((t + d, a, b - d));
        } else {
          if (a + d > 0.5 && b - d > 0.5) n.set((t, a + d, b - d));
        }
      }

      return Padding(
        padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: px(12)),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: PcColors.line, width: px(1)))),
          child: Row(
            children: [
              SizedBox(width: _Shape.number, child: Align(alignment: Alignment.centerLeft, child: Text('#', style: PcType.meta))),
              name('Title', PcSort.title, c.title, onDrag: c.artist > 0 || c.album > 0 ? (dx) => move(dx, first: true) : null),
              if (c.artist > 0) name('Artist', PcSort.artist, c.artist, onDrag: c.album > 0 ? (dx) => move(dx, first: false) : null),
              if (c.album > 0) name('Album', PcSort.album, c.album),
              if (c.added > 0) name('Added', PcSort.added, c.added),
              SizedBox(width: _Shape.heart),
              name('Length', PcSort.length, _Shape.length, right: true),
            ],
          ),
        ),
      );
    },
  );
}

/// How far a song's download is. Nothing once it is here, as on the phone.
class _SavedMark extends ConsumerWidget {
  const _SavedMark(this.id, this.saved);
  final String id;
  final bool saved;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = downloadMarkFor(ref, id, saved);
    Widget icon(SereneIconData i, String say) => Padding(padding: EdgeInsets.only(left: px(8)), child: Tooltip(message: say, child: SereneIcon(i, size: px(12), color: PcColors.quiet)));
    return switch (m.status) {
      SereneDownloadStatus.queued => icon(SereneIcons.clock, 'Waiting to download'),
      SereneDownloadStatus.downloading => Padding(
        padding: EdgeInsets.only(left: px(8)),
        child: Tooltip(
          message: 'Downloading, ${(m.progress * 100).round()}%',
          child: SizedBox.square(dimension: px(12), child: CircularProgressIndicator(value: m.progress == 0 ? 0.04 : m.progress, strokeWidth: px(2), color: SereneColors.ink, backgroundColor: PcColors.line)),
        ),
      ),
      _ => const SizedBox.shrink(),
    };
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
    this.note,
    required this.dim,
    required this.shape,
    required this.added,
    required this.dragging,
    required this.onDown,
    required this.onPlay,
    required this.onMenu,
    required this.onLike,
  });
  final Track track;
  final int number;
  final bool chosen, cursor, now, playing, liked, saved, dim;
  final String? note;
  final _Shape shape;
  final int? added;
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
        ? SereneColors.on
        : w.dim
        ? SereneColors.ink3
        : SereneColors.ink;
    final quiet = w.dim ? SereneColors.ink3 : PcColors.quiet;
    Widget cell(double width, String text) => SizedBox(
      width: width,
      child: Padding(padding: EdgeInsets.only(right: px(12)), child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: quiet))),
    );
    final row = LayoutBuilder(
      builder: (context, box) {
        final c = w.shape.of(box.maxWidth);
        return Container(
          margin: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
          padding: EdgeInsets.symmetric(horizontal: px(12)),
          decoration: BoxDecoration(
            color: w.chosen
                ? (_hover ? const Color(0x2BF4F1EA) : PcColors.selected)
                : _hover
                ? PcColors.hover
                : null,
            borderRadius: PcRadius.control,
          ),
          foregroundDecoration: w.cursor ? BoxDecoration(borderRadius: PcRadius.control, border: Border.all(color: SereneColors.ink, width: px(1.5))) : null,
          child: Row(
            children: [
              SizedBox(
                width: _Shape.number,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _hover
                      ? Transform.translate(offset: Offset(-px(8), 0), child: ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Play ${t.title}', size: 26, glyph: 12, onTap: w.onPlay, color: SereneColors.ink)))
                      : w.now
                      ? NowPlayingBars(animate: w.playing, size: px(13))
                      : Text('${w.number}', style: PcType.meta.tabular),
                ),
              ),
              SizedBox(
                width: c.title,
                child: Padding(
                  padding: EdgeInsets.only(right: px(12)),
                  child: Row(
                    children: [
                      if (w.shape.cover) ...[
                        CoverArt(image: imageForSize(context, t.artworkUrl, px(38) * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: px(38), grey: w.dim),
                        SizedBox(width: px(14)),
                      ],
                      Flexible(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(color: ink, fontWeight: FontWeight.w600))),
                      // With no room for the artist's own column.
                      if (c.artist == 0 && w.shape.artist) Flexible(child: Text('   ${t.artistDisplay}', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: quiet))),
                      if (w.note != null) ...[SizedBox(width: px(8)), Text(w.note!, maxLines: 1, style: PcType.meta)],
                      if (!t.isLocal) _SavedMark(t.id, w.saved),
                    ],
                  ),
                ),
              ),
              if (c.artist > 0) cell(c.artist, t.artistDisplay),
              if (c.album > 0) cell(c.album, t.albumTitle ?? ''),
              if (c.added > 0) cell(c.added, w.added == null ? '' : dayWords(w.added!)),
              SizedBox(
                width: _Shape.heart,
                child: _hover || w.liked
                    ? ExcludeFocus(child: PcIcon(w.liked ? PcIcons.liked : SereneIcons.heart, name: w.liked ? 'Remove from Liked Songs' : 'Like', size: 28, glyph: 14, on: w.liked, onTap: w.onLike))
                    : null,
              ),
              SizedBox(width: _Shape.length, child: Text(formatDuration(t.durationMs), textAlign: TextAlign.right, style: PcType.meta.tabular)),
            ],
          ),
        );
      },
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
          feedback: _DragTag(w.dragging()),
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

class _DragTag extends StatelessWidget {
  const _DragTag(this.tracks);
  final List<Track> tracks;
  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: Offset(px(12), px(8)),
    child: Material(
      color: PcColors.flyout,
      shape: RoundedRectangleBorder(borderRadius: PcRadius.control, side: BorderSide(color: PcColors.edge, width: px(1))),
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
      decoration: BoxDecoration(borderRadius: PcRadius.control, border: over.isEmpty ? null : Border.all(color: SereneColors.ink, width: px(2))),
      child: child,
    ),
  );
}

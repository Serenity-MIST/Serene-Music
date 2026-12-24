/// The search box in the title bar, and what drops down from it while you type:
/// your own music at once, with your online sources one key away.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/feature_providers.dart' show searchTapPlaysProvider;
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/pages/search/tap_plays.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import 'pages/pc_search.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_nav.dart';
import 'pc_songs.dart' show showSongMenu;

class PcSearchBox extends ConsumerStatefulWidget {
  const PcSearchBox({super.key, required this.focus});
  final FocusNode focus;
  @override
  ConsumerState<PcSearchBox> createState() => _PcSearchBoxState();
}

/// One line of the list: a name to show, and what Enter does.
class _Hit {
  const _Hit({required this.group, required this.title, this.under, this.end, this.cover, this.icon, required this.run, this.track});
  final String group, title;
  final String? under, end;
  final Widget? cover;
  final SereneIconData? icon;
  final VoidCallback run;
  final Track? track;
}

class _PcSearchBoxState extends ConsumerState<PcSearchBox> {
  late final _text = TextEditingController(text: ref.read(pcQueryProvider));
  final _drop = OverlayPortalController();
  final _link = LayerLink();
  Timer? _wait;
  String _q = '';
  int _at = 0;
  List<_Hit> _hits = const [];

  @override
  void initState() {
    super.initState();
    pcSearchFill.addListener(_fill);
    widget.focus.addListener(_focused);
    widget.focus.onKeyEvent = _key;
  }

  @override
  void dispose() {
    pcSearchFill.removeListener(_fill);
    widget.focus.removeListener(_focused);
    widget.focus.onKeyEvent = null;
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _focused() {
    if (!widget.focus.hasFocus) return;
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    _open();
  }

  void _open() {
    if (!_drop.isShowing) setState(_drop.show);
  }

  void _close() {
    if (_drop.isShowing) setState(_drop.hide);
  }

  void _fill() {
    final q = pcSearchFill.value;
    if (q == null) return;
    pcSearchFill.value = null;
    _text.text = q;
    _online(q);
  }

  /// Everything, your sources too, on its own page.
  void _online(String q) {
    _wait?.cancel();
    if (q.trim().isEmpty) return;
    _close();
    widget.focus.unfocus();
    ref.read(pcQueryProvider.notifier).set(q);
    ref.read(pcNavProvider).open(const PcSearch());
  }

  void _run(_Hit h) {
    _close();
    widget.focus.unfocus();
    h.run();
  }

  void _typed(String v) {
    _wait?.cancel();
    _open();
    _wait = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        setState(() {
          _q = v.trim();
          _at = 0;
        });
      }
    });
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown when _drop.isShowing && _hits.isNotEmpty:
        setState(() => _at = (_at + 1) % _hits.length);
      case LogicalKeyboardKey.arrowUp when _drop.isShowing && _hits.isNotEmpty:
        setState(() => _at = (_at - 1) % _hits.length);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        // Typed faster than the list could follow: what is in the box counts.
        if (k.isControlPressed || _text.text.trim() != _q || _hits.isEmpty) {
          _online(_text.text);
        } else if (k.isShiftPressed && _hits[_at].track != null) {
          final t = _hits[_at].track!;
          _close();
          ref.read(browseDataProvider).playNext([t.id]).then((_) {
            if (mounted) showSereneMessage(context, '${t.title} plays next');
          }, onError: (Object _) {
            if (mounted) showSereneMessage(context, "Couldn't add ${t.title}.");
          });
        } else {
          _run(_hits[_at]);
        }
      case LogicalKeyboardKey.escape:
        if (_drop.isShowing) {
          _close();
        } else {
          _text.clear();
          widget.focus.unfocus();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _cover(String? url, String id, {Gradient? g}) => CoverArt(image: imageForSize(context, url, px(32) * 2.7), gradient: g ?? coverFor(url, id), size: px(32));

  List<_Hit> _find() {
    if (_q.isEmpty) {
      final recent = ref.watch(recentSearchesProvider).value ?? const <String>[];
      return [for (final r in recent.take(6)) _Hit(group: 'Recent searches', title: r, icon: SereneIcons.clock, run: () => pcSearchFill.value = r)];
    }
    final v = ref.watch(searchLocalProvider(_q)).value;
    final offline = ref.watch(isOfflineProvider);
    final saved = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    return [
      for (final t in (v?.tracks ?? const <Track>[]).where((t) => trackPlayable(t, saved, offline)).take(4))
        _Hit(
          group: 'Songs',
          title: t.title,
          under: [t.artistDisplay, ?t.albumTitle].where((s) => s.isNotEmpty).join(', '),
          end: formatDuration(t.durationMs),
          cover: _cover(t.artworkUrl, t.albumId ?? t.id),
          track: t,
          run: () {
            final p = tapPlayFor(ref.read(searchTapPlaysProvider).value ?? SearchTapPlays.song, t, _q);
            playCollection(context, ref, tracks: p.tracks, ctx: p.ctx, start: t);
          },
        ),
      for (final a in (v?.albums ?? const <Album>[]).take(2))
        _Hit(
          group: 'Albums',
          title: a.title,
          under: [a.artistDisplay, if ((a.releaseDate?.length ?? 0) >= 4) a.releaseDate!.substring(0, 4)].join(', '),
          end: a.trackCount == null ? null : songsLabel(a.trackCount!),
          cover: _cover(a.artworkUrl, a.id),
          run: () => openAlbum(context, a.id),
        ),
      for (final a in (v?.artists ?? const <Artist>[]).take(2))
        _Hit(group: 'Artists', title: a.name, cover: _cover(a.artworkUrl, a.id, g: coverForNamed(a.artworkUrl, a.name, a.id)), run: () => openArtist(context, a.id, name: a.name)),
      for (final p in (v?.localPlaylists ?? const <Playlist>[]).take(2))
        _Hit(group: 'Playlists', title: p.name, end: songsLabel(p.trackCount), cover: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: px(32)), run: () => openPlaylist(context, p.id)),
      _Hit(group: offline ? 'Everything' : 'Online', title: offline ? 'Show everything for “$_q”' : 'Search your online sources for “$_q”', icon: offline ? SereneIcons.search : SereneIcons.globe, end: 'Ctrl+Enter', run: () => _online(_q)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    _hits = _drop.isShowing ? _find() : const [];
    if (_at >= _hits.length) _at = 0;
    return TapRegion(
      groupId: this,
      onTapOutside: (_) => _close(),
      child: OverlayPortal(
        controller: _drop,
        overlayChildBuilder: (context) => _hits.isEmpty
            ? const SizedBox.shrink()
            : Positioned(
                width: px(560),
                child: CompositedTransformFollower(
                  link: _link,
                  targetAnchor: Alignment.bottomCenter,
                  followerAnchor: Alignment.topCenter,
                  offset: Offset(0, px(6)),
                  child: TapRegion(groupId: this, child: _list()),
                ),
              ),
        child: CompositedTransformTarget(
          link: _link,
          child: PcField(
            controller: _text,
            focus: widget.focus,
            icon: SereneIcons.search,
            hint: 'Search songs, albums and artists',
            trailing: Padding(padding: EdgeInsets.only(right: px(6)), child: Text('Ctrl+F', style: PcType.meta)),
            onTap: _open,
            onChanged: _typed,
          ),
        ),
      ),
    );
  }

  Widget _list() => Material(
    type: MaterialType.transparency,
    child: Container(
      decoration: pcFlyoutBox,
      padding: EdgeInsets.all(px(6)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, h) in _hits.indexed) ...[
            if (i == 0 || _hits[i - 1].group != h.group) Padding(padding: EdgeInsets.fromLTRB(px(10), px(i == 0 ? 6 : 10), px(10), px(4)), child: Text(h.group, style: PcType.meta)),
            _row(i, h),
          ],
          Padding(padding: EdgeInsets.fromLTRB(px(4), px(8), px(4), 0), child: SizedBox(height: px(1), child: const ColoredBox(color: PcColors.line))),
          Padding(
            padding: EdgeInsets.fromLTRB(px(10), px(9), px(10), px(5)),
            child: Wrap(
              spacing: px(18),
              children: [
                Text('Up and Down to choose', style: PcType.meta),
                if (_hits[_at].track != null) Text('Shift+Enter to play next', style: PcType.meta),
                Text('Esc to close', style: PcType.meta),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _row(int i, _Hit h) => MouseRegion(
    onEnter: (_) => setState(() => _at = i),
    child: Semantics(
      button: true,
      selected: _at == i,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _run(h),
        onSecondaryTapDown: h.track == null ? null : (d) => showSongMenu(context, ref, d.globalPosition, [h.track!], onPlay: h.run),
        child: Container(
          height: px(h.cover == null ? 36 : 44),
          padding: EdgeInsets.symmetric(horizontal: px(10)),
          decoration: BoxDecoration(color: _at == i ? PcColors.selected : null, borderRadius: PcRadius.control),
          child: Row(
            children: [
              h.cover ?? SereneIcon(h.icon!, size: px(17), color: PcColors.quiet),
              SizedBox(width: px(12)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    h.cover == null ? Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell) : PcMatch(h.title, _q),
                    if (h.under?.isNotEmpty ?? false) Text(h.under!, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                  ],
                ),
              ),
              SizedBox(width: px(12)),
              Text(_at == i && h.track != null ? 'Enter to play' : h.end ?? '', style: PcType.meta.tabular),
            ],
          ),
        ),
      ),
    ),
  );
}

/// [text] with the part that was typed in bold.
class PcMatch extends StatelessWidget {
  const PcMatch(this.text, this.typed, {super.key});
  final String text, typed;
  @override
  Widget build(BuildContext context) {
    final at = text.toLowerCase().indexOf(typed.toLowerCase());
    // Lower case can change a name's length (İ), so the end is checked too.
    if (typed.isEmpty || at < 0 || at + typed.length > text.length) return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell);
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: text.substring(0, at)),
        TextSpan(text: text.substring(at, at + typed.length), style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: text.substring(at + typed.length)),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: PcType.cell,
    );
  }
}

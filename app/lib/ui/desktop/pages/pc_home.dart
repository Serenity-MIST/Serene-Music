/// Home: go on with what you were playing, albums you did not finish, your
/// mixes, what you played today and what you added this week.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/player/player_providers.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../mobile/browse/async_view.dart';
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/import/import_page.dart';
import '../../mobile/playing/playing_backend.dart';
import '../../mobile/you/history_page.dart';
import '../../mobile/you/music_folders.dart';
import '../../mobile/you/sources_page.dart';
import '../../mobile/you/update_card.dart';
import '../../mobile/you/you_backend.dart' show PlayEntry;
import '../../mobile/you/update_providers.dart' show updateOfferProvider;
import '../pc_data.dart';
import '../pc_icons.dart';
import '../pc_items.dart';
import '../pc_tiles.dart';
import 'pc_page.dart';

class PcHome extends ConsumerWidget {
  const PcHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentProvider);
    final mixes = ref.watch(homeMixesProvider);
    final lists = ref.watch(playlistsProvider);
    final items = PcItems(context, ref);

    final waiting = !recent.hasValue && !recent.hasError || !mixes.hasValue && !mixes.hasError || !lists.hasValue && !lists.hasError;
    final failed = recent.hasError && mixes.hasError && lists.hasError;
    void retry() {
      ref.invalidate(recentProvider);
      ref.invalidate(homeMixesProvider);
      ref.invalidate(playlistsProvider);
    }

    if (waiting || failed) {
      return PcPage(slivers: [
        const SliverToBoxAdapter(child: PcTitle('Home')),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
            child: SereneAsyncView<bool>(value: failed ? AsyncError(recent.error!, StackTrace.empty) : const AsyncLoading(), failedLabel: 'Couldn’t load Home · Try again', onRetry: retry, builder: (_) => const SizedBox.shrink()),
          ),
        ),
      ]);
    }

    final r = recent.value ?? const <RecentItem>[];
    final m = mixes.value ?? const <Mix>[];
    final p = lists.value ?? const <Playlist>[];
    if (r.isEmpty && m.isEmpty && p.isEmpty) return const _Start();

    final song = ref.watch(playerSnapshotProvider.select((s) => s.value?.track));
    final unfinished = ref.watch(pcUnfinishedProvider).value ?? const <PcUnfinished>[];
    final today = [for (final x in ref.watch(pcPlaysProvider).value ?? const <PlayEntry>[]) if (dayWords(x.playedAtMs) == 'Today') x];
    final added = ref.watch(pcNewAlbumsProvider).value ?? const <Album>[];
    final left = song != null
        ? _LeftOff(song)
        : r.isNotEmpty
        ? _Last(items.recent(r.first))
        : null;

    Widget failedShelf(String what) => SliverToBoxAdapter(
      child: PcEmpty('Couldn’t load $what', 'The rest of Home is up to date.', action: 'Try again', onAction: retry),
    );

    return PcPage(
      // The first shelf's name has its own space above.
      top: 0,
      slivers: [
        const SliverToBoxAdapter(child: _Update()),
        if (left != null)
          SliverToBoxAdapter(
            child: _Pair(
              first: ('Where you left off', left),
              second: unfinished.isEmpty ? null : ('Not finished', Column(children: [for (final u in unfinished) _Unfinished(u)])),
            ),
          ),
        if (mixes.hasError)
          failedShelf('your mixes')
        else if (m.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PcSection('Made for you')),
          PcGrid([for (final x in m) items.mix(x)], rows: 1),
        ],
        if (today.isNotEmpty || added.isNotEmpty)
          SliverToBoxAdapter(
            child: _Pair(
              first: today.isEmpty
                  ? null
                  : (
                      'Played today',
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final x in today.take(5)) _Played(x),
                          SizedBox(height: px(6)),
                          PcButton('See history', quiet: true, icon: PcIcons.history, onTap: () => pushBrowse<void>(context, const HistoryPage())),
                        ],
                      ),
                    ),
              second: added.isEmpty ? null : ('Added this week', Column(children: [for (final a in added.take(5)) _Row(cover: items.album(a).cover, title: a.title, under: a.artistDisplay, end: a.trackCount == null ? null : songsLabel(a.trackCount!), onTap: () => openAlbum(context, a.id), onMenu: items.album(a).onMenu)])),
            ),
          ),
        if (recent.hasError)
          failedShelf('what you played last')
        else if (r.length > 1) ...[
          const SliverToBoxAdapter(child: PcSection('Played lately')),
          PcGrid([for (final x in r.skip(song == null ? 1 : 0)) items.recent(x)], rows: 1),
        ],
      ],
    );
  }
}

/// Two lists side by side, or one above the other when the page is narrow.
class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second});
  final (String, Widget)? first, second;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= px(780);
      Widget part((String, Widget) p) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PcSection(p.$1, inset: false),
          p.$2,
        ],
      );
      final both = [?first, ?second];
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
        child: !wide || both.length == 1
            ? Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(760)), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final p in both) part(p)])),
              )
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 11, child: part(both[0])), SizedBox(width: px(40)), Expanded(flex: 10, child: part(both[1]))]),
      );
    },
  );
}

/// The song that is on, or was when Serene was closed.
class _LeftOff extends ConsumerWidget {
  const _LeftOff(this.t);
  final Track t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(queueViewProvider).value;
    final from = ref.watch(playingContextProvider)?.title;
    final playing = ref.watch(isPlayingProvider);
    final all = q?.state.items.length ?? 0;
    // The queue view stops at 100 songs, so past that the time left is not known.
    final whole = q != null && all - q.state.index - 1 == q.upcoming.length;
    final minutes = !whole ? 0 : q.upcoming.fold<int>(t.durationMs ?? 0, (n, e) => n + (e.track.durationMs ?? 0)) ~/ 60000;
    final where = all > 1 ? 'Song ${q!.state.index + 1} of $all${minutes > 0 ? ', ${formatLength(minutes * 60000)} left' : ''}' : t.artistDisplay;
    return _Big(
      cover: (s) => CoverArt(image: imageForSize(context, t.artworkUrl, s * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: s),
      title: (from?.isNotEmpty ?? false) ? from! : t.title,
      under: (from?.isNotEmpty ?? false) ? '${t.title}, ${t.artistDisplay}' : t.albumTitle ?? '',
      where: where,
      buttons: [
        PcButton(playing ? 'Pause' : 'Carry on', icon: playing ? SereneIcons.pause : SereneIcons.play, strong: true, onTap: () => ref.read(playingBackendProvider).playPause()),
        if (all > 1) PcButton('Start again', icon: PcIcons.again, onTap: () => ref.read(serenePlayerProvider).skipTo(0)),
      ],
    );
  }
}

/// Nothing is queued: what was played last.
class _Last extends StatelessWidget {
  const _Last(this.d);
  final PcTileData d;
  @override
  Widget build(BuildContext context) => _Big(
    cover: d.cover,
    title: d.title,
    under: d.subtitle,
    where: '',
    buttons: [
      if (d.onPlay != null) PcButton('Play', icon: SereneIcons.play, strong: true, onTap: d.onPlay),
      PcButton('Open', onTap: d.onOpen),
    ],
  );
}

class _Big extends StatelessWidget {
  const _Big({required this.cover, required this.title, required this.under, required this.where, required this.buttons});
  final Widget Function(double) cover;
  final String title, under, where;
  final List<Widget> buttons;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        cover(px(box.maxWidth < px(420) ? 120 : 172)),
        SizedBox(width: px(24)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.page),
              SizedBox(height: px(4)),
              Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
              if (where.isNotEmpty) ...[SizedBox(height: px(3)), Text(where, style: PcType.meta)],
              SizedBox(height: px(16)),
              Wrap(spacing: px(8), runSpacing: px(8), children: buttons),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Unfinished extends ConsumerWidget {
  const _Unfinished(this.u);
  final PcUnfinished u;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = u.page.album;
    final d = PcItems(context, ref).album(a);
    return _Row(
      cover: d.cover,
      title: a.title,
      under: a.artistDisplay,
      end: 'Song ${u.next + 1} of ${u.page.tracks.length}',
      onTap: d.onOpen,
      onMenu: d.onMenu,
      onPlay: () => ref
          .read(browseDataProvider)
          .playTracks([for (final t in u.page.tracks) t.id], u.next, PlayContext(contextType: ContextType.album, contextId: a.id, title: a.title), false)
          .catchError((Object _) {
            if (context.mounted) showSereneMessage(context, "Couldn't play ${a.title}.");
          }),
    );
  }
}

/// A cover, two lines, and something at the right.
class _Row extends StatelessWidget {
  const _Row({required this.cover, required this.title, required this.under, this.end, required this.onTap, this.onPlay, this.onMenu});
  final Widget Function(double) cover;
  final String title, under;
  final String? end;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final ValueChanged<Offset>? onMenu;
  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    onMenu: onMenu,
    builder: (context, active, _) => Container(
      height: px(56),
      padding: EdgeInsets.symmetric(horizontal: px(8)),
      child: Row(
        children: [
          cover(px(40)),
          SizedBox(width: px(12)),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
                Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
              ],
            ),
          ),
          if (active && onPlay != null)
            ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Carry on with $title', onTap: onPlay, color: SereneColors.ink))
          else if (end != null)
            Text(end!, style: PcType.meta),
        ],
      ),
    ),
    child: const SizedBox.shrink(),
  );
}

class _Played extends StatelessWidget {
  const _Played(this.p);
  final PlayEntry p;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: px(32),
    child: Row(
      children: [
        SizedBox(width: px(56), child: Text(clockWords(p.playedAtMs), style: PcType.meta.tabular)),
        Expanded(flex: 5, child: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell)),
        SizedBox(width: px(12)),
        Expanded(flex: 4, child: Text(p.subtitle ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta)),
      ],
    ),
  );
}

class _Update extends ConsumerWidget {
  const _Update();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(updateOfferProvider) == null
      ? const SizedBox.shrink()
      : Padding(
          padding: EdgeInsets.fromLTRB(PcSize.gutter, px(24), PcSize.gutter, 0),
          child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(520)), child: const UpdateCard())),
        );
}

/// An empty library: the three ways to get music in.
class _Start extends StatelessWidget {
  const _Start();
  @override
  Widget build(BuildContext context) {
    Widget way(SereneIconData icon, String title, String text, Widget page) => PcTap(
      onTap: () => pushBrowse<void>(context, page),
      radius: BorderRadius.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: px(16), vertical: px(12)),
        child: Row(
          children: [
            SereneIcon(icon, size: px(18), color: SereneColors.ink),
            SizedBox(width: px(16)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(title, style: PcType.row), SizedBox(height: px(2)), Text(text, style: PcType.meta)],
              ),
            ),
            SereneIcon(SereneIcons.chevronRight, size: px(15), color: PcColors.quiet),
          ],
        ),
      ),
    );
    return PcPage(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, px(16), PcSize.gutter, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: px(560)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: Text('Where is your music?', style: PcType.page)),
                    SizedBox(height: px(6)),
                    Text('Pick one to start. You can add the others later.', style: PcType.row.copyWith(color: PcColors.quiet)),
                    SizedBox(height: px(20)),
                    PcGroup(
                      children: [
                        way(SereneIcons.folder, 'Choose a folder', 'Play the music files on this PC', const MusicFoldersPage()),
                        way(PcIcons.sources, 'Add a source', 'Connect a server or a service', const SourcesPage()),
                        way(SereneIcons.importTray, 'Import a playlist', 'Paste a link or open a file', const ImportPlaylistPage()),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

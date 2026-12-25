/// Album page (concept video album.html): back, cover, title, meta, heart / Play /
/// Shuffle / download, then numbered songs. The header collapses as you scroll (big cover
/// drifts and fades, a small title and the round play button dock in the top bar), and
/// the first screenful arrives with the design's stagger, once.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../extras/edit/edit_sheet.dart';
import '../../extras/share/share.dart';
import '../actions.dart';
import '../async_view.dart';
import '../collection_actions.dart';
import '../feature_providers.dart';
import '../list_tools.dart';
import '../motion/collapsing_header.dart';
import '../rise_once.dart';
import '../swipe_row.dart';
import 'list_search_bar.dart';
import '../helpers.dart';
import '../providers.dart';
import '../nav.dart';
import '../widgets.dart';
import 'album/album_parts.dart';
import 'artist/artist_parts.dart' show MenuPill, TopRoundButton;

class AlbumPageView extends ConsumerStatefulWidget {
  const AlbumPageView(this.id, {super.key});
  final String id;
  @override
  ConsumerState<AlbumPageView> createState() => _AlbumPageViewState();
}

class _AlbumPageViewState extends ConsumerState<AlbumPageView> {
  /// Optimistic save state, until the page reloads.
  bool? _saved;

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(albumPageProvider(widget.id));
    return PageFrame(
      full: true,
      child: SereneAsyncView<AlbumPage?>(
        value: page,
        onRetry: () => ref.invalidate(albumPageProvider(widget.id)),
        failedLabel: 'Couldn’t load this album · Try again',
        builder: (p) {
          if (p == null) {
            return const EmptyState(
              title: 'Album not found',
              message: 'It may no longer be available.',
            );
          }
          final a = p.album;
          final saved = _saved ?? p.saved;
          return _AlbumBody(
            album: a,
            tracks: p.tracks,
            saved: saved,
            onToggleSaved: () async {
              final all = ProviderScope.containerOf(context, listen: false);
              setState(() => _saved = !saved);
              if (!saved) SereneHaptics.confirm();
              try {
                await ref.read(browseDataProvider).setAlbumSaved(a.id, !saved);
                all.invalidate(libraryProvider);
                all.invalidate(albumPageProvider(widget.id));
              } catch (_) {
                if (mounted) setState(() => _saved = saved);
                if (context.mounted) {
                  SereneHaptics.reject();
                  showSereneMessage(context, "Couldn't update your library.");
                }
              }
            },
          );
        },
      ),
    );
  }
}

class _AlbumBody extends ConsumerStatefulWidget {
  const _AlbumBody({
    required this.album,
    required this.tracks,
    required this.saved,
    required this.onToggleSaved,
  });
  final Album album;
  final List<Track> tracks;
  final bool saved;
  final VoidCallback onToggleSaved;
  @override
  ConsumerState<_AlbumBody> createState() => _AlbumBodyState();
}

class _AlbumBodyState extends ConsumerState<_AlbumBody> {
  final _scroll = ScrollController();
  final _titleKey = GlobalKey();
  final _actionsKey = GlobalKey();
  final _rise = RiseOnce();
  bool _menu = false;
  TapGestureRecognizer? _artistTap;

  /// Long lists get the fast scroll bar.
  static const _fastScrollFrom = 25;

  @override
  void dispose() {
    _artistTap?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.album;
    final tracks = widget.tracks;
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final ctx = PlayContext(
      contextType: ContextType.album,
      contextId: a.id,
      title: a.title,
    );
    final canPlay = tracks.any((t) => trackPlayable(t, dl, offline));
    final allDownloaded =
        tracks.isNotEmpty && tracks.every((t) => dl.contains(t.id));
    final shown = filterTracks(
      tracks,
      ref.watch(listSearchProvider('album-${a.id}')),
    );
    final year = a.releaseDate != null && a.releaseDate!.length >= 4
        ? a.releaseDate!.substring(0, 4)
        : null;
    final count = a.trackCount ?? tracks.length;
    final rest = [
      _kind(a.albumType),
      ?year,
      sereneCount(count, 'song'),
    ].join(' · ');
    final artistId = a.artists.isEmpty ? null : a.artists.first.artistId;
    final artistName = a.artists.isEmpty ? '' : a.artists.first.name;
    _artistTap ??=
        a.artists.isEmpty || (artistId!.isEmpty && artistName.isEmpty)
        ? null
        : (TapGestureRecognizer()
            ..onTap = () => openArtist(context, artistId, name: artistName));
    final barH = SereneFit.realDp(context, 64);
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final image = imageFor(a.artworkUrl);
    void play({bool shuffle = false}) => playCollection(
      context,
      ref,
      tracks: tracks,
      ctx: ctx,
      shuffle: shuffle,
    );

    Widget list = ListView(
      scrollCacheExtent: browseCacheExtent(context),
      controller: _scroll,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.only(bottom: dp(40)),
      children: [
        SizedBox(height: barH),
        Center(
          child: ParallaxCover(
            scroll: _scroll,
            height: dp(560),
            child: CoverHero(
              id: a.id,
              child: CoverArt(
                image: image,
                gradient: coverForNamed(a.artworkUrl, a.title, a.id),
                size: dp(560),
                shadow: true,
                title: a.title,
              ),
            ),
          ),
        ),
        SizedBox(height: dp(50)),
        _rise.item(
          0,
          Padding(
            key: _titleKey,
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: SereneMarquee(
              a.title,
              textAlign: TextAlign.center,
              style: SereneType.hero.copyWith(fontSize: dp(80), height: 1.21),
            ),
          ),
        ),
        SizedBox(height: dp(4)),
        _rise.item(
          1,
          Column(
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: a.artistDisplay, recognizer: _artistTap),
                    TextSpan(text: ' · $rest'),
                  ],
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: SereneType.meta,
              ),
              if (allDownloaded) ...[
                SizedBox(height: dp(12)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SereneDownloadMark(
                      status: SereneDownloadStatus.done,
                      markSize: SereneDownloadMarkSize.big,
                    ),
                    SizedBox(width: dp(12)),
                    Text('Downloaded', style: SereneType.caption),
                  ],
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: dp(31)),
        _rise.item(2, _actions(ctx, canPlay)),
        SizedBox(height: dp(30)),
        if (tracks.isNotEmpty) ...[
          InListSearch(listKey: 'album-${a.id}'),
          SizedBox(height: dp(20)),
        ],
        if (tracks.isEmpty)
          const EmptyState(
            title: 'No songs yet',
            message: 'This album has no songs we can show.',
          )
        else if (shown.isEmpty)
          const NoListMatches()
        else
          for (var i = 0; i < shown.length; i++)
            _rise.item(
              3 + i,
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: SereneSpace.gutter,
                ),
                child: SwipeSongRow(
                  track: shown[i],
                  child: AlbumTrackRow(
                    track: shown[i],
                    number: tracks.indexOf(shown[i]) + 1,
                    onPlay: () => playCollection(
                      context,
                      ref,
                      tracks: shown,
                      ctx: ctx,
                      start: shown[i],
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
    if (shown.length >= _fastScrollFrom) {
      list = SereneFastScroll(
        controller: _scroll,
        itemCount: shown.length,
        labelFor: (i) => '${i + 1}',
        child: list,
      );
    }
    return CoverTint(
      image: image,
      builder: (context, tint) => Stack(
        clipBehavior: Clip.none,
        children: [
          TintBackdrop(
            tint: tint ?? ref.watch(currentTintProvider),
            full: true,
          ),
          NotificationListener<ScrollStartNotification>(
            onNotification: (_) {
              if (_menu) setState(() => _menu = false);
              return false;
            },
            child: list,
          ),
          CollapsingBar(
            scroll: _scroll,
            titleKey: _titleKey,
            title: a.title,
            backdrop: SereneColors.tintBg(tint ?? ref.watch(currentTintProvider)),
            height: barH,
            topInset: topInset,
            leading: TopRoundButton(
              icon: SereneIcons.back,
              tooltip: 'Back',
              onTap: () => Navigator.maybePop(context),
            ),
            trailing: TopRoundButton(
              icon: SereneIcons.moreHorizontal,
              tooltip: 'More',
              onTap: () => setState(() => _menu = !_menu),
            ),
            dockKey: _actionsKey,
            dock: PlayDisc(playing: false, onPressed: canPlay ? play : null),
          ),
          if (_menu)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => setState(() => _menu = false),
                child: Stack(
                  children: [
                    Positioned(
                      right: SereneSpace.gutter,
                      top: barH + dp(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MenuPill(
                            label: 'Edit album info',
                            icon: SereneIcons.edit,
                            onTap: () {
                              setState(() => _menu = false);
                              showEditAlbum(context, ref, a);
                            },
                          ),
                          SizedBox(height: dp(14)),
                          MenuPill(
                            label: 'Share',
                            icon: SereneIcons.share,
                            onTap: () {
                              setState(() => _menu = false);
                              showShareSheet(context, target: ShareTarget.album(a));
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _actions(PlayContext ctx, bool canPlay) {
    final a = widget.album;
    final tracks = widget.tracks;
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final saved = tracks.isNotEmpty && tracks.every((t) => t.isLocal || dl.contains(t.id));
    // One Row, never a Wrap: Play and Shuffle share the width and shrink their labels,
    // then the heart and the download as round buttons.
    return KeyedSubtree(
      key: _actionsKey,
      child: CollectionActionRow(
        onPlay: canPlay
            ? () => playCollection(context, ref, tracks: tracks, ctx: ctx)
            : null,
        onShuffle: canPlay
            ? () => playCollection(
                context,
                ref,
                tracks: tracks,
                ctx: ctx,
                shuffle: true,
              )
            : null,
        rounds: [
          CollectionRound(
            key: const Key('albumHeart'),
            icon: widget.saved ? SereneIcons.heartFilled : SereneIcons.heart,
            tooltip: widget.saved ? 'Remove from library' : 'Save album',
            amber: widget.saved,
            onPressed: widget.onToggleSaved,
          ),
          CollectionRound(
            key: const Key('albumRadio'),
            icon: SereneIcons.radioWaves,
            tooltip: 'Album radio',
            onPressed: offline ? null : () => playRadio(context, ref, RadioSeedKind.album, a.id),
          ),
          if (saved || !offline)
            CollectionRound(
              key: const Key('albumDownload'),
              icon: saved ? SereneIcons.downloadedArrow : SereneIcons.download,
              amber: saved,
              tooltip: saved ? 'Downloaded' : 'Download album',
              onPressed: saved
                  ? null
                  : () => runDownload(
                      context,
                      ref,
                      (m) => ref.read(browseDataProvider).downloadAlbum(a.id, m),
                    ),
            ),
        ],
      ),
    );
  }

  static String _kind(AlbumType? t) => switch (t) {
    AlbumType.single => 'Single',
    AlbumType.ep => 'EP',
    AlbumType.compilation => 'Compilation',
    _ => 'Album',
  };
}

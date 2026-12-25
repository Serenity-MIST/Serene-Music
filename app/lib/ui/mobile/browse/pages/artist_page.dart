/// Artist page (board 03): round portrait, name, your play count, Play / Shuffle /
/// Follow, popular songs with your plays, albums and related artists. The header
/// collapses as you scroll (portrait drifts and fades, the name moves into the top bar
/// with the round play button) and the first screenful arrives with the design's stagger.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../extras/block/block.dart';
import '../../extras/edit/edit_sheet.dart';
import '../../extras/share/share.dart';
import '../actions.dart';
import '../async_view.dart';
import '../motion/browse_route.dart';
import '../motion/collapsing_header.dart';
import '../rise_once.dart';
import '../swipe_row.dart';
import '../helpers.dart';
import '../nav.dart';
import '../providers.dart';
import '../widgets.dart';
import 'album_page.dart';
import 'artist/artist_lookup.dart';
import 'artist/artist_parts.dart';

class ArtistPageView extends ConsumerWidget {
  const ArtistPageView(
    this.id, {
    super.key,
    this.name = '',
    this.initialMenuOpen = false,
  });
  final String id;

  /// The artist's name, used when [id] is empty or unknown to Core.
  final String name;

  /// Start with the "more" menu open (the mockup shows it open).
  final bool initialMenuOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ArtistTarget(id, name);
    final page = ref.watch(artistLookupProvider(target));
    return PageFrame(
      child: SereneAsyncView<ArtistPage?>(
        value: page,
        onRetry: () => ref.invalidate(artistLookupProvider(target)),
        failedLabel: 'Couldn’t load this artist · Try again',
        builder: (p) {
          if (p == null) {
            return EmptyState(
              title: name.trim().isEmpty ? 'Artist not found' : name.trim(),
              message: 'No songs or albums found for this artist yet.',
            );
          }
          return _ArtistBody(p, initialMenuOpen: initialMenuOpen);
        },
      ),
    );
  }
}

class _ArtistBody extends ConsumerStatefulWidget {
  const _ArtistBody(this.page, {required this.initialMenuOpen});
  final ArtistPage page;
  final bool initialMenuOpen;
  @override
  ConsumerState<_ArtistBody> createState() => _ArtistBodyState();
}

class _ArtistBodyState extends ConsumerState<_ArtistBody> {
  final _scroll = ScrollController();
  final _titleKey = GlobalKey();
  final _actionsKey = GlobalKey();
  final _rise = RiseOnce();
  bool? _following;
  bool _showAll = false;
  late bool _menu = widget.initialMenuOpen;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.page;
    final offline = ref.watch(isOfflineProvider);
    final a = p.artist;
    final following = _following ?? p.following;
    final blocked =
        ref.watch(artistBlockedProvider(a.id)).value ?? false;
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final ctx = PlayContext(
      contextType: ContextType.artist,
      contextId: a.id,
      title: a.name,
    );
    final savedAlbums = offline
        ? {for (final t in ref.watch(downloadedTracksProvider).value ?? const <Track>[]) t.albumId}
        : const <String?>{};
    final canPlay = p.topTracks.any((t) => trackPlayable(t, dl, offline));
    final plays = ref.watch(artistPlaysProvider(a.id)).value;
    final trackPlays = p.topTracks.isEmpty
        ? const <String, int>{}
        : ref
                  .watch(
                    trackPlaysProvider(p.topTracks.map((t) => t.id).join(',')),
                  )
                  .value ??
              const <String, int>{};
    final shown = p.topTracks.length.clamp(0, _showAll ? 10 : 5);
    final image = imageFor(a.artworkUrl);
    final barH = SereneFit.realDp(context, 64);
    final topInset = MediaQuery.viewPaddingOf(context).top;
    void play({bool shuffle = false}) => playCollection(
      context,
      ref,
      tracks: p.topTracks,
      ctx: ctx,
      shuffle: shuffle,
    );

    final list = ListView(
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
            height: dp(260),
            child: CoverHero(
              id: a.id,
              child: CoverArt(
                image: image,
                gradient: coverForNamed(a.artworkUrl, a.name, a.id),
                size: dp(260),
                shadow: true,
                title: a.name,
              ),
            ),
          ),
        ),
        SizedBox(height: dp(20)),
        _rise.item(
          0,
          Padding(
            key: _titleKey,
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Text(
              a.name,
              textAlign: TextAlign.center,
              style: SereneType.hero.copyWith(fontSize: dp(80), height: 1.05),
            ),
          ),
        ),
        if (plays != null && plays > 0) ...[
          SizedBox(height: dp(8)),
          Text(
            "You've played ${plays == 1 ? 'once' : '$plays times'}",
            textAlign: TextAlign.center,
            style: SereneType.meta,
          ),
        ],
        SizedBox(height: dp(24)),
        // Wraps to a second line on narrow screens or big text instead of overflowing.
        _rise.item(
          1,
          Wrap(
            key: _actionsKey,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: dp(18),
            runSpacing: dp(18),
            children: [
              ArtistPill(
                label: 'Play',
                icon: SereneIcons.play,
                primary: true,
                iconSize: 40,
                onTap: canPlay ? play : null,
              ),
              ArtistPill(
                label: 'Shuffle',
                icon: SereneIcons.shuffle,
                onTap: canPlay ? () => play(shuffle: true) : null,
              ),
              ArtistPill(
                label: 'Radio',
                icon: SereneIcons.radioWaves,
                onTap: a.id.isEmpty || offline ? null : () => playRadio(context, ref, RadioSeedKind.artist, a.id),
              ),
              ArtistPill(
                label: following ? 'Following' : 'Follow',
                icon: following ? SereneIcons.check : SereneIcons.userAdd,
                onTap: a.id.isEmpty
                    ? null
                    : () async {
                        final all = ProviderScope.containerOf(context, listen: false);
                        setState(() => _following = !following);
                        if (!following) SereneHaptics.confirm();
                        try {
                          await ref
                              .read(browseDataProvider)
                              .setArtistFollowed(a.id, !following);
                          all.invalidate(libraryProvider);
                          all.invalidate(artistPageProvider(a.id));
                        } catch (_) {
                          if (mounted) setState(() => _following = following);
                          if (context.mounted) {
                            SereneHaptics.reject();
                            showSereneMessage(
                              context,
                              "Couldn't update your follows.",
                            );
                          }
                        }
                      },
              ),
            ],
          ),
        ),
        SizedBox(height: dp(8)),
        if (p.topTracks.isNotEmpty) ...[
          const SectionHeader(title: 'Popular'),
          SizedBox(height: dp(6)),
          for (var i = 0; i < shown; i++)
            _rise.item(
              2 + i,
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: SereneSpace.gutter,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: dp(100)),
                  child: SwipeSongRow(
                    track: p.topTracks[i],
                    child: BrowseTrackRow(
                      track: p.topTracks[i],
                      rank: i + 1,
                      subtitle:
                          p.topTracks[i].albumTitle ??
                          p.topTracks[i].artistDisplay,
                      trailingText: trackPlays[p.topTracks[i].id] == null
                          ? ''
                          : '${trackPlays[p.topTracks[i].id]} ${trackPlays[p.topTracks[i].id] == 1 ? 'play' : 'plays'}',
                      // The second line names the album, so it opens the album.
                      onSubtitle: switch (p.topTracks[i]) {
                        Track(albumTitle: _?, albumId: final id?) when id.isNotEmpty => () => openAlbum(context, id),
                        _ => null,
                      },
                      onPlay: () => playCollection(
                        context,
                        ref,
                        tracks: p.topTracks,
                        ctx: ctx,
                        start: p.topTracks[i],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!_showAll && p.topTracks.length > 5)
            Center(
              child: SereneTextButton(
                'Show more',
                onPressed: () => setState(() => _showAll = true),
                tone: TextButtonTone.ink,
                strong: false,
              ),
            ),
        ],
        if (p.albums.isNotEmpty) ...[
          const SectionHeader(title: 'Albums'),
          SizedBox(height: dp(12)),
          CircleStrip(
            children: [
              for (final al in p.albums)
                // The whole card grows into the album page (no cover flight as well).
                Builder(
                  builder: (tile) => AlbumCard(
                    title: al.title,
                    image: imageFor(al.artworkUrl),
                    gradient: coverForNamed(al.artworkUrl, al.title, al.id),
                    coverSize: dp(100),
                    unavailable: offline && !savedAlbums.contains(al.id),
                    onTap: () =>
                        pushSereneContainer(tile, AlbumPageView(al.id)),
                  ),
                ),
            ],
          ),
        ],
        if (p.similar.isNotEmpty && !offline) ...[
          SizedBox(height: dp(16)),
          const SectionHeader(title: 'Related artists'),
          SizedBox(height: dp(12)),
          CircleStrip(
            children: [
              for (final s in p.similar)
                AlbumCard(
                  title: s.name,
                  image: imageFor(s.artworkUrl),
                  gradient: coverForNamed(s.artworkUrl, s.name, s.id),
                  coverSize: dp(100),
                  heroTag: CoverHero.tag(s.id),
                  onTap: () => openArtist(context, s.id),
                ),
            ],
          ),
        ],
        if (p.topTracks.isEmpty && p.albums.isEmpty)
          const EmptyState(
            title: 'Nothing here yet',
            message: "We couldn't find songs for this artist.",
          ),
      ],
    );

    return CoverTint(
      image: image,
      builder: (context, tint) {
        final Color wash = tint ?? (image != null ? ref.watch(currentTintProvider) : SereneColors.artistTint);
        return Stack(
        clipBehavior: Clip.none,
        children: [
          TintBackdrop(
            tint: wash,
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
            title: a.name,
            backdrop: SereneColors.tintTop(wash),
            height: barH,
            topInset: topInset,
            leading: Navigator.canPop(context)
                ? TopRoundButton(
                    icon: SereneIcons.back,
                    tooltip: 'Back',
                    onTap: () => Navigator.maybePop(context),
                  )
                : SizedBox(
                    width: SereneSpace.roundBtn,
                    height: SereneSpace.roundBtn,
                  ),
            trailing: TopRoundButton(
              icon: SereneIcons.moreHorizontal,
              tooltip: 'More',
              strong: true,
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
                            label: blocked
                                ? 'Play this artist again'
                                : "Don't play this artist",
                            icon: SereneIcons.block,
                            onTap: () async {
                              setState(() => _menu = false);
                              await setArtistBlocked(
                                context,
                                ref,
                                id: a.id,
                                name: a.name,
                                block: !blocked,
                              );
                            },
                          ),
                          SizedBox(height: dp(14)),
                          MenuPill(
                            label: 'Edit artist info',
                            icon: SereneIcons.edit,
                            onTap: () {
                              setState(() => _menu = false);
                              showEditArtist(context, ref, a);
                            },
                          ),
                          SizedBox(height: dp(14)),
                          MenuPill(
                            label: 'Share',
                            icon: SereneIcons.share,
                            onTap: () {
                              setState(() => _menu = false);
                              showShareSheet(
                                context,
                                target: ShareTarget.artist(a),
                              );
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
      );
      },
    );
  }
}

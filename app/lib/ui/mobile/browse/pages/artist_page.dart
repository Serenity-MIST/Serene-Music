/// Artist page (board 03): round portrait, name, your play count, Play / Shuffle /
/// Follow, popular songs with your plays, albums and related artists.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../extras/block/block.dart';
import '../../extras/edit/edit_sheet.dart';
import '../../extras/share/share.dart';
import '../actions.dart';
import '../helpers.dart';
import '../nav.dart';
import '../providers.dart';
import '../widgets.dart';
import 'artist/artist_parts.dart';

class ArtistPageView extends ConsumerStatefulWidget {
  const ArtistPageView(this.id, {super.key, this.initialMenuOpen = false});
  final String id;

  /// Start with the "more" menu open (the mockup shows it open).
  final bool initialMenuOpen;
  @override
  ConsumerState<ArtistPageView> createState() => _ArtistPageViewState();
}

class _ArtistPageViewState extends ConsumerState<ArtistPageView> {
  bool? _following;
  bool? _blocked;
  bool _showAll = false;
  late bool _menu = widget.initialMenuOpen;

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(artistPageProvider(widget.id));
    final offline = ref.watch(isOfflineProvider);
    return page.ui(
      loading: () => const PageFrame(child: LoadingSkeleton()),
      error: (_, _) => PageFrame(
        child: ErrorState(
          title: "Couldn't load this artist",
          message: 'Something went wrong talking to the core. Try again in a moment.',
          onRetry: () => ref.invalidate(artistPageProvider(widget.id)),
        ),
      ),
      data: (p) {
        if (p == null) {
          return const PageFrame(
            child: EmptyState(title: 'Artist not found', message: 'It may no longer be available.'),
          );
        }
        final a = p.artist;
        final following = _following ?? p.following;
        final blocked = _blocked ?? ref.watch(artistBlockedProvider(a.id)).value ?? false;
        final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
        final ctx = PlayContext(contextType: ContextType.artist, contextId: a.id, title: a.name);
        final canPlay = p.topTracks.any((t) => trackPlayable(t, dl, offline));
        final plays = ref.watch(artistPlaysProvider(a.id)).value;
        final trackPlays = p.topTracks.isEmpty
            ? const <String, int>{}
            : ref.watch(trackPlaysProvider(p.topTracks.map((t) => t.id).join(','))).value ??
                  const <String, int>{};
        final shown = p.topTracks.length.clamp(0, _showAll ? 10 : 5);
        final hasPhoto = imageFor(a.artworkUrl) != null;
        return PageFrame(
          tint: hasPhoto ? null : SereneColors.artistTint,
          child: Stack(
            children: [
              NotificationListener<ScrollStartNotification>(
                onNotification: (_) {
                  if (_menu) setState(() => _menu = false);
                  return false;
                },
                child: ListView(
                  padding: EdgeInsets.only(top: dp(30), bottom: dp(40)),
                  children: [
                    SizedBox(
                      height: dp(260),
                      child: Stack(
                        children: [
                          Center(
                            child: CoverHero(
                              id: a.id,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: SereneColors.shadow45,
                                      offset: Offset(0, dp(30)),
                                      blurRadius: dp(70),
                                    ),
                                  ],
                                ),
                                child: CoverArt(
                                  image: imageFor(a.artworkUrl),
                                  gradient: coverForNamed(a.artworkUrl, a.name, a.id),
                                  size: dp(260),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: SereneSpace.gutter,
                            top: 0,
                            child: Navigator.canPop(context)
                                ? TopRoundButton(
                                    icon: SereneIcons.back,
                                    tooltip: 'Back',
                                    onTap: () => Navigator.maybePop(context),
                                  )
                                : const SizedBox(height: SereneSpace.roundBtn),
                          ),
                          Positioned(
                            right: SereneSpace.gutter,
                            top: 0,
                            child: TopRoundButton(
                              icon: SereneIcons.moreHorizontal,
                              tooltip: 'More',
                              strong: true,
                              onTap: () => setState(() => _menu = !_menu),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: dp(20)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                      child: Text(
                        a.name,
                        textAlign: TextAlign.center,
                        style: SereneType.hero.copyWith(fontSize: dp(80), height: 1.05),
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
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ArtistPill(
                          label: 'Play',
                          icon: SereneIcons.play,
                          primary: true,
                          iconSize: 40,
                          onTap: canPlay
                              ? () => playCollection(context, ref, tracks: p.topTracks, ctx: ctx)
                              : null,
                        ),
                        SizedBox(width: dp(18)),
                        ArtistPill(
                          label: 'Shuffle',
                          icon: SereneIcons.shuffle,
                          onTap: canPlay
                              ? () => playCollection(context, ref, tracks: p.topTracks, ctx: ctx, shuffle: true)
                              : null,
                        ),
                        SizedBox(width: dp(18)),
                        ArtistPill(
                          label: following ? 'Following' : 'Follow',
                          icon: following ? SereneIcons.check : SereneIcons.userAdd,
                          onTap: () async {
                            setState(() => _following = !following);
                            try {
                              await ref.read(browseDataProvider).setArtistFollowed(a.id, !following);
                              ref.invalidate(libraryProvider);
                            } catch (_) {
                              setState(() => _following = following);
                              if (context.mounted) showToast(context, "Couldn't update your follows.");
                            }
                          },
                        ),
                      ],
                    ),
                    SizedBox(height: dp(24)),
                    if (p.topTracks.isNotEmpty) ...[
                      const SectionHeader(title: 'Popular'),
                      SizedBox(height: dp(6)),
                      for (var i = 0; i < shown; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                          child: SizedBox(
                            height: dp(100),
                            child: BrowseTrackRow(
                              track: p.topTracks[i],
                              rank: i + 1,
                              subtitle: p.topTracks[i].albumTitle ?? p.topTracks[i].artistDisplay,
                              trailingText: trackPlays[p.topTracks[i].id] == null
                                  ? ''
                                  : '${trackPlays[p.topTracks[i].id]} ${trackPlays[p.topTracks[i].id] == 1 ? 'play' : 'plays'}',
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
                      if (!_showAll && p.topTracks.length > 5)
                        Center(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() => _showAll = true),
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: dp(40), vertical: dp(18)),
                              child: Text('Show more', style: SereneType.row.copyWith(color: SereneColors.ink2)),
                            ),
                          ),
                        ),
                    ],
                    if (p.albums.isNotEmpty) ...[
                      SizedBox(height: dp(18)),
                      const SectionHeader(title: 'Albums'),
                      SizedBox(height: dp(12)),
                      CircleStrip(
                        children: [
                          for (final al in p.albums)
                            AlbumCard(
                              title: al.title,
                              image: imageFor(al.artworkUrl),
                              gradient: coverForNamed(al.artworkUrl, al.title, al.id),
                              coverSize: dp(100),
                              heroTag: CoverHero.tag(al.id),
                              unavailable: offline,
                              onTap: () => openAlbum(context, al.id),
                            ),
                        ],
                      ),
                    ],
                    if (p.similar.isNotEmpty && !offline) ...[
                      SizedBox(height: dp(18)),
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
                ),
              ),
              if (_menu)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => setState(() => _menu = false),
                    child: Stack(children: [
                      Positioned(
                        right: SereneSpace.gutter,
                        top: dp(132),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MenuPill(
                              label: blocked ? 'Play this artist again' : "Don't play this artist",
                              icon: SereneIcons.block,
                              onTap: () async {
                                setState(() => _menu = false);
                                final now = await setArtistBlocked(
                                  context,
                                  ref,
                                  id: a.id,
                                  name: a.name,
                                  block: !blocked,
                                );
                                if (now != null) setState(() => _blocked = now);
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
                                showShareSheet(context, target: ShareTarget.artist(a));
                              },
                            ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

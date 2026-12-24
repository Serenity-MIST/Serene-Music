/// An artist: their picture, the songs people play most, their albums, and others like them.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../mobile/browse/actions.dart';
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/pages/artist/artist_lookup.dart';
import '../../mobile/browse/providers.dart';
import '../../mobile/playing/covers.dart';
import '../pc_items.dart';
import '../pc_kit.dart';
import '../pc_songs.dart';
import '../pc_tiles.dart';
import 'pc_collection.dart' show PcAsync;
import 'pc_page.dart';

class PcArtist extends ConsumerStatefulWidget {
  const PcArtist(this.id, {super.key, this.name = ''});
  final String id, name;
  @override
  ConsumerState<PcArtist> createState() => _PcArtistState();
}

class _PcArtistState extends ConsumerState<PcArtist> {
  bool? _following;
  bool _all = false;

  Future<void> _follow(Artist a, bool on) async {
    setState(() => _following = on);
    try {
      await ref.read(browseDataProvider).setArtistFollowed(a.id, on);
      ref.invalidate(libraryProvider);
    } catch (_) {
      if (!mounted) return;
      setState(() => _following = !on);
      showSereneMessage(context, "Couldn't update ${a.name}.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final target = ArtistTarget(widget.id, widget.name);
    ref.watch(coverLookReadyProvider);
    return PcAsync<ArtistPage?>(
      value: ref.watch(artistLookupProvider(target)),
      what: 'this artist',
      onRetry: () => ref.invalidate(artistLookupProvider(target)),
      builder: (p) {
        if (p == null) {
          return PcPage(slivers: [SliverToBoxAdapter(child: PcEmpty(widget.name.trim().isEmpty ? 'Artist not found' : widget.name.trim(), 'No songs or albums found for this artist.'))]);
        }
        final a = p.artist;
        final items = PcItems(context, ref);
        final following = _following ?? p.following;
        final ctx = PlayContext(contextType: ContextType.artist, contextId: a.id, title: a.name);
        void play({Track? start, bool shuffle = false}) => playCollection(context, ref, tracks: p.topTracks, ctx: ctx, start: start, shuffle: shuffle);
        final tint = SereneColors.tintTopColor(lookFor(p.topTracks.firstOrNull).tint);
        final songs = _all ? p.topTracks : p.topTracks.take(5).toList();
        return PcPage(
          tint: tint,
          slivers: [
            SliverToBoxAdapter(
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [tint, SereneColors.ground])),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(PcSize.gutter, px(68), PcSize.gutter, px(12)),
                  child: Row(
                    children: [
                      CoverArt(image: imageForSize(context, a.artworkUrl, px(208) * 2.7), gradient: coverForNamed(a.artworkUrl, a.name, a.id), size: px(208), shadow: true),
                      SizedBox(width: px(28)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(header: true, child: Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.hero)),
                            if (a.genres.isNotEmpty) ...[SizedBox(height: px(6)), Text(a.genres.take(3).join(', '), style: PcType.row.copyWith(color: SereneColors.ink80))],
                            SizedBox(height: px(20)),
                            Wrap(
                              spacing: px(8),
                              runSpacing: px(8),
                              children: [
                                PcButton('Play', icon: SereneIcons.play, strong: true, onTap: p.topTracks.isEmpty ? null : play),
                                PcButton('Shuffle', icon: SereneIcons.shuffle, onTap: p.topTracks.isEmpty ? null : () => play(shuffle: true)),
                                if (a.id.isNotEmpty) PcButton(following ? 'Following' : 'Follow', icon: following ? SereneIcons.check : SereneIcons.userAdd, onTap: () => _follow(a, !following)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (songs.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: PcSection('Top songs', trailing: p.topTracks.length <= 5 ? null : PcButton(_all ? 'Show less' : 'Show all', onTap: () => setState(() => _all = !_all))),
              ),
              PcSongs(tracks: songs, onPlay: (t) => play(start: t)),
            ],
            if (p.albums.isNotEmpty) ...[
              const SliverToBoxAdapter(child: PcSection('Albums')),
              PcGrid([for (final x in p.albums) items.album(x)]),
            ],
            if (p.similar.isNotEmpty) ...[
              const SliverToBoxAdapter(child: PcSection('Similar artists')),
              PcGrid([for (final x in p.similar) items.artist(x)], rows: 1),
            ],
          ],
        );
      },
    );
  }
}

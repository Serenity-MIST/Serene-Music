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
import '../../mobile/extras/block/block.dart';
import '../../mobile/extras/edit/edit_sheet.dart' show showEditArtist;
import '../../mobile/extras/share/share.dart';
import '../../mobile/playing/playing_backend.dart' show playingBackendProvider;
import '../pc_items.dart';
import '../pc_pins.dart';
import '../../../design/desktop/pc_kit.dart';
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
        final blocked = a.id.isNotEmpty && (ref.watch(artistBlockedProvider(a.id)).value ?? false);
        final played = a.id.isEmpty ? 0 : ref.watch(artistPlaysProvider(a.id)).value ?? 0;
        final plays = p.topTracks.isEmpty ? const <String, int>{} : ref.watch(trackPlaysProvider(p.topTracks.map((t) => t.id).join(','))).value ?? const <String, int>{};
        final ctx = PlayContext(contextType: ContextType.artist, contextId: a.id, title: a.name);
        void play({Track? start, bool shuffle = false}) => playCollection(context, ref, tracks: p.topTracks, ctx: ctx, start: start, shuffle: shuffle);
        final songs = _all ? p.topTracks : p.topTracks.take(5).toList();
        final facts = [
          if (a.genres.isNotEmpty) a.genres.take(3).join(', '),
          if (blocked) 'Blocked. Serene won’t play their songs.' else if (played > 0) 'You’ve played ${played == 1 ? 'one song' : '$played songs'} by them',
        ];
        final from = ref.watch(playingContextProvider);
        final on = ref.watch(isPlayingProvider) && from?.contextType == ContextType.artist && from?.contextId == a.id;
        return PcPage(
      wash: true,
          slivers: [
            SliverToBoxAdapter(
              child: PcHead(
                cover: (s) => CoverArt(image: imageForSize(context, a.artworkUrl, s * 2.7), gradient: coverForNamed(a.artworkUrl, a.name, a.id), size: s),
                kind: 'Artist',
                title: a.name,
                under: [for (final f in facts) Text(f, style: PcType.row.copyWith(color: SereneColors.ink80))],
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: PcActions(
                title: a.name,
                play: PcPlay(name: on ? 'Pause' : 'Play', playing: on, onTap: p.topTracks.isEmpty ? null : on ? () => ref.read(playingBackendProvider).playPause() : play),
                actions: [
                  PcIcon(SereneIcons.shuffle, name: 'Shuffle', size: 40, glyph: 22, color: SereneColors.ink80, onTap: p.topTracks.isEmpty ? null : () => play(shuffle: true)),
                  if (a.id.isNotEmpty) PcButton(following ? 'Following' : 'Follow', icon: following ? SereneIcons.check : SereneIcons.userAdd, onTap: () => _follow(a, !following)),
                  if (a.id.isNotEmpty)
                    Builder(
                      builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'More', size: 40, glyph: 22, color: SereneColors.ink80, onTap: () => showPcMenuUnder(c, [
                        if (!ref.read(isOfflineProvider)) PcMenuItem(SereneIcons.radioWaves, 'Start radio', () => playRadio(context, ref, RadioSeedKind.artist, a.id)),
                        PcMenuItem(SereneIcons.edit, 'Edit artist info', () => showEditArtist(context, ref, a)),
                        PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.artist(a))),
                        null,
                        ...pinItems(context, ref, PinKind.artist, a.id, a.name),
                        null,
                        PcMenuItem(SereneIcons.eyeOff, blocked ? 'Unblock artist' : 'Block artist', () => setArtistBlocked(context, ref, id: a.id, name: a.name, block: !blocked)),
                      ])),
                    ),
                ],
              ),
            ),
            if (songs.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: PcSection('Top songs', trailing: p.topTracks.length <= 5 ? null : PcButton(quiet: true, _all ? 'Show less' : 'Show all', onTap: () => setState(() => _all = !_all))),
              ),
              PcSongs(tracks: songs, onPlay: (t) => play(start: t), notes: {for (final t in songs) if ((plays[t.id] ?? 0) > 0) t.id: plays[t.id] == 1 ? '1 play' : '${plays[t.id]} plays'}),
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

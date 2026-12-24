import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'playback_page.dart' show MkCollapse, MkGroup, MkLabel, MkPage, MkSubtitle;
import 'data_parts.dart' show DataTag, DataTagTone;
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';
import 'song_cover.dart';

/// Songs and artists you chose not to hear, with Unhide.
class HiddenPage extends ConsumerStatefulWidget {
  const HiddenPage({super.key});
  @override
  ConsumerState<HiddenPage> createState() => _HiddenPageState();
}

class _HiddenPageState extends ConsumerState<HiddenPage> {
  int _tab = 0;
  final _gone = <String>{};

  /// The row fades, the list closes up, then the item goes back to the library.
  Future<void> _unhide(api.HiddenItem h) async {
    setState(() => _gone.add(h.entityId));
    await Future<void>.delayed(SereneMotion.long + SereneMotion.fast);
    if (!mounted) return;
    final ok = await guarded(context, () => ref.read(youBackendProvider).unhide(h.entityType, h.entityId));
    if (!mounted) return;
    ref.invalidate(hiddenItemsProvider);
    setState(() {
      if (!ok) _gone.remove(h.entityId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(hiddenItemsProvider);
    final cover = SereneFit.realDp(context, SereneSizes.rowCover);
    return MkPage(
      title: 'Hidden',
      children: [
        const MkSubtitle('Songs and artists you chose not to hear.', top: 16),
        ...items.when(
          skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
          data: (all) {
            final songs = all.where((h) => h.entityType == api.EntityType.track).toList();
            final artists = all.where((h) => h.entityType == api.EntityType.artist).toList();
            final shown = _tab == 0 ? songs : artists;
            return [
              SizedBox(height: dp(36)),
              SereneSegmented<int>(segments: indexSegments(['Songs · ${songs.length}', 'Artists · ${artists.length}']), selected: _tab, onChanged: (i) => setState(() => _tab = i)),
              SizedBox(height: dp(30)),
              if (shown.isEmpty)
                EmptyState(title: 'Nothing hidden', message: _tab == 0 ? 'Songs you hide show up here.' : 'Artists you block show up here.')
              else
                MkGroup(children: [
                  for (final h in shown)
                    MkCollapse(
                      gone: _gone.contains(h.entityId),
                      child: _HiddenRow(h, cover: _tab == 0 ? SongCoverArt(id: h.entityId, size: cover) : CoverArt(cover: SereneCover.artist, size: cover), onUnhide: () => _unhide(h)),
                    ),
                ]),
              if (_tab == 0 && songs.isNotEmpty) ...[
                const MkLabel('In a playlist, a hidden song looks like this', top: 44),
                _Sample(songs.first, cover: SongCoverArt(id: songs.first.entityId, size: cover)),
              ],
              Padding(
                padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, SereneSizes.gutter), SereneFit.realDp(context, SereneSizes.gapSectionTop), SereneFit.realDp(context, SereneSizes.gutter), 0),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: EdgeInsets.only(top: dp(2)), child: SereneIcon(SereneIcons.info, size: SereneFit.realDp(context, SereneSizes.rowIcon - 4), color: SereneColors.ink2)),
                  SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
                  Expanded(child: Text('Hidden songs stay in their playlists, greyed out, and are skipped. Hidden artists never come up in mixes or radio.', style: SereneType.meta)),
                ]),
              ),
            ];
          },
          loading: () => const [SkeletonRow(), SkeletonRow()],
          error: (e, _) => [ErrorState(title: 'Could not load this', message: plainError(e), onRetry: () => ref.invalidate(hiddenItemsProvider))],
        ),
      ],
    );
  }
}

class _HiddenRow extends ConsumerWidget {
  const _HiddenRow(this.item, {required this.cover, required this.onUnhide});
  final api.HiddenItem item;
  final Widget cover;
  final VoidCallback onUnhide;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artist = item.entityType == api.EntityType.track ? ref.watch(trackLabelProvider(item.entityId)).value?.$2 : null;
    return Container(
      constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
      padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 12), vertical: SereneFit.realDp(context, SereneSizes.gapInside)),
      child: Row(children: [
        cover,
        SizedBox(width: SereneFit.realDp(context, SereneSizes.rowGap)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(item.display, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            if (artist != null && artist.isNotEmpty) Padding(padding: EdgeInsets.only(top: dp(2)), child: Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
          ]),
        ),
        SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
        // A visible 48 dp button.
        DataTag('Unhide', tone: DataTagTone.ghost, onTap: onUnhide),
      ]),
    );
  }
}

/// How a hidden song shows inside a playlist: 35 % dim, with a "not allowed" mark.
class _Sample extends ConsumerWidget {
  const _Sample(this.item, {required this.cover});
  final api.HiddenItem item;
  final Widget cover;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artist = ref.watch(trackLabelProvider(item.entityId)).value?.$2;
    return Opacity(
      opacity: 0.35,
      child: Container(
        constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
        padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 8), SereneFit.realDp(context, 8), SereneFit.realDp(context, 20), SereneFit.realDp(context, 8)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(children: [
          cover,
          SizedBox(width: SereneFit.realDp(context, SereneSizes.rowGap)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(item.display, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
              Padding(padding: EdgeInsets.only(top: dp(2)), child: Text([if (artist != null && artist.isNotEmpty) artist, 'hidden'].join(' · '), style: SereneType.meta)),
            ]),
          ),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.gapGroup)),
          SereneIcon(SereneIcons.block, size: SereneFit.realDp(context, SereneSizes.rowIcon), color: SereneColors.ink),
        ]),
      ),
    );
  }
}

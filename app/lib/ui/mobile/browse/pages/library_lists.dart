/// Liked songs, downloaded songs and folder contents. No mockup exists for these:
/// they follow the Playlist page style (back round button, centred cover,
/// compact rows).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../actions.dart';
import '../helpers.dart';
import '../nav.dart';
import '../providers.dart';
import '../widgets.dart';
import 'library/library_parts.dart';
import 'library/list_header.dart';

/// Header, then one compact song row each. Shared by Liked and Downloaded.
class _SongsPage extends ConsumerWidget {
  const _SongsPage({
    required this.title,
    required this.meta,
    required this.cover,
    required this.tracks,
    required this.ctx,
  });
  final String title;
  final String meta;
  final Widget cover;
  final List<Track> tracks;
  final PlayContext ctx;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final canPlay = tracks.any((t) => trackPlayable(t, dl, offline));
    return PageFrame(
      child: ListView(
        padding: EdgeInsets.only(top: dp(30), bottom: dp(40)),
        children: [
          ListHeader(
            cover: cover,
            title: title,
            meta: meta,
            onPlay: canPlay ? () => playCollection(context, ref, tracks: tracks, ctx: ctx) : null,
            onShuffle: canPlay
                ? () => playCollection(context, ref, tracks: tracks, ctx: ctx, shuffle: true)
                : null,
          ),
          if (tracks.isEmpty)
            const EmptyState(title: 'No songs yet', message: 'Songs you add will show up here.')
          else
            for (var i = 0; i < tracks.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                child: BrowseTrackRow(
                  key: ValueKey('${tracks[i].id}-$i'),
                  track: tracks[i],
                  onPlay: () => playCollection(context, ref, tracks: tracks, ctx: ctx, start: tracks[i]),
                ),
              ),
        ],
      ),
    );
  }
}

class LikedSongsPage extends ConsumerWidget {
  const LikedSongsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(likedTracksProvider);
    return t.ui(
      loading: () => const PageFrame(child: LoadingSkeleton()),
      error: (_, _) => PageFrame(
        child: ErrorState(
          title: "Couldn't load your liked songs",
          message: 'Something went wrong talking to the core. Try again in a moment.',
          onRetry: () => ref.invalidate(likedTracksProvider),
        ),
      ),
      data: (tracks) => _SongsPage(
        title: 'Liked Songs',
        meta: songsLabel(tracks.length),
        cover: CoverArt(
          gradient: SereneCovers.liked,
          size: dp(260),
          child: SereneIcon(SereneIcons.heartCover, size: dp(104), color: SereneColors.ink),
        ),
        tracks: tracks,
        ctx: const PlayContext(contextType: ContextType.liked, title: 'Liked Songs'),
      ),
    );
  }
}

class DownloadedSongsPage extends ConsumerWidget {
  const DownloadedSongsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(downloadedTracksProvider);
    return t.ui(
      loading: () => const PageFrame(child: LoadingSkeleton()),
      error: (_, _) => PageFrame(
        child: ErrorState(
          title: "Couldn't load your downloads",
          message: 'Something went wrong talking to the core. Try again in a moment.',
          onRetry: () => ref.invalidate(downloadedTracksProvider),
        ),
      ),
      data: (tracks) => _SongsPage(
        title: 'Downloaded songs',
        meta: '${songsLabel(tracks.length)} on this phone',
        cover: CoverArt(
          color: SereneColors.amberFaint,
          size: dp(260),
          icon: SereneIcons.download,
          iconColor: SereneColors.amber,
          iconSize: dp(114),
        ),
        tracks: tracks,
        ctx: const PlayContext(contextType: ContextType.other, title: 'Downloaded songs'),
      ),
    );
  }
}

/// The playlists inside a folder.
class FolderPage extends ConsumerWidget {
  const FolderPage(this.folder, {super.key});
  final Folder folder;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(playlistsProvider);
    final offline = ref.watch(isOfflineProvider);
    final ready = ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
    return PageFrame(
      child: Stack(
        children: [
          AsyncView<List<Playlist>>(
        value: lists,
        onRetry: () => ref.invalidate(playlistsProvider),
        builder: (all) {
          final inside = [for (final p in all) if (p.folderId == folder.id) p];
          return ListView(
            padding: EdgeInsets.only(top: dp(30), bottom: dp(40)),
            children: [
              ListHeader(
                cover: FolderCover(inside.take(2).toList(), size: dp(260)),
                title: folder.name,
                meta: '${inside.length} ${inside.length == 1 ? 'playlist' : 'playlists'}',
                showActions: false,
              ),
              if (inside.isEmpty)
                const EmptyState(
                  title: 'This folder is empty',
                  message: 'Move playlists here from their page.',
                )
              else
                for (final p in inside)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                    child: MediaRow(
                      compact: true,
                      title: p.name,
                      subtitle: 'Playlist · ${songsLabel(p.trackCount)}',
                      cover: CoverHero(
                        id: p.id,
                        child: CoverArt(
                          image: imageFor(p.coverUrl),
                          gradient: coverFor(p.coverUrl, p.id),
                          size: dp(88),
                          grey: offline && !ready.contains(p.id),
                        ),
                      ),
                      trailing: ready.contains(p.id) ? const DownloadedMark() : null,
                      unavailable: offline && !ready.contains(p.id),
                      onTap: () => openPlaylist(context, p.id),
                    ),
                  ),
            ],
          );
        },
          ),
          Positioned(
            top: dp(30),
            right: SereneSpace.gutter,
            child: IconCircleButton(
              icon: SereneIcons.moreHorizontal,
              tooltip: 'More',
              onPressed: () => _more(context, ref),
            ),
          ),
        ],
      ),
    );
  }

  void _more(BuildContext context, WidgetRef ref) => showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: folder.name,
      child: SettingsGroup(
        children: [
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.edit,
            title: 'Rename folder',
            onTap: () {
              Navigator.pop(c);
              _rename(context, ref);
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.close,
            title: 'Delete folder',
            onTap: () {
              Navigator.pop(c);
              _confirmDelete(context, ref);
            },
          ),
        ],
      ),
    ),
  );

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = await promptName(context, title: 'Rename folder', initial: folder.name, action: 'Rename');
    if (name == null || name.isEmpty || name == folder.name) return;
    try {
      await ref.read(browseDataProvider).renameFolder(folder.id, name);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
      // The page holds the old name: go back to Library, which shows the new one.
      if (context.mounted) Navigator.of(context).maybePop();
    } catch (_) {
      if (context.mounted) showToast(context, "Couldn't rename the folder.");
    }
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) => showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: "Delete '${folder.name}'?",
      subtitle: 'Its playlists move back to your library.',
      child: Row(
        children: [
          Expanded(
            child: SecondaryButton(label: 'Cancel', outlined: true, onPressed: () => Navigator.pop(c)),
          ),
          SizedBox(width: dp(24)),
          Expanded(
            child: PrimaryButton(
              label: 'Delete',
              onPressed: () async {
                Navigator.pop(c);
                try {
                  await ref.read(browseDataProvider).deleteFolder(folder.id);
                  ref.invalidate(foldersProvider);
                  refreshBrowse(ref);
                  if (context.mounted) Navigator.of(context).maybePop();
                } catch (_) {
                  if (context.mounted) showToast(context, "Couldn't delete the folder.");
                }
              },
            ),
          ),
        ],
      ),
    ),
  );
}

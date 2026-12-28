/// Things you can do to songs and collections: play, like, download, and the
/// track "more" sheet. Every mutation refreshes the Browse providers.
library;

import 'package:flutter/material.dart';
import 'package:serene_music/core/themes/theme_package.dart' show ThemeCue;
import 'package:serene_music/design/theme/effects.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../desktop/pc_dialogs.dart' show askName;
import '../extras/credits/credits_sheet.dart';
import '../extras/edit/edit_sheet.dart';
import '../extras/share/share.dart';
import '../playing/wrong_song.dart' show markWrongSong;
import 'add_to_playlist_checks.dart';
import 'feature_providers.dart';
import 'features/track_rows.dart';
import 'helpers.dart';
import 'nav.dart';
import 'playlist_cover.dart';
import 'providers.dart';

/// Old name for [showSereneMessage], kept only because `showTrackMore` and a few other
/// callers still use it. New code calls [showSereneMessage] and names the thing.
// (Not marked @Deprecated, so the callers that remain do not trip the analyzer.)
void showToast(BuildContext context, String message) => showSereneMessage(context, message);

/// Plain words for an error from the core ([fallback] if the bridge is not up).
String errorText(Object e, String fallback) {
  try {
    final s = friendlyError(raw: e.toString()).trim();
    return s.isEmpty ? fallback : s;
  } catch (_) {
    return fallback;
  }
}

/// Play [tracks] in context. Online and a core-known context: `playContext`.
/// Otherwise `playTracks` with the songs that can actually play right now.
Future<void> playCollection(
  BuildContext context,
  WidgetRef ref, {
  required List<Track> tracks,
  required PlayContext ctx,
  Track? start,
  bool shuffle = false,
}) async {
  final data = ref.read(browseDataProvider);
  final offline = ref.read(isOfflineProvider);
  try {
    if (!offline && isCoreContext(ctx.contextType) && tracks.isNotEmpty) {
      await data.playContext(
        ctx.contextType,
        ctx.contextId ?? '',
        startTrackId: start?.id,
        shuffle: shuffle,
      );
      return;
    }
    final dl = ref.read(downloadedIdsProvider).value ?? <String>{};
    final playable = [
      for (final t in tracks)
        if (trackPlayable(t, dl, offline)) t,
    ];
    if (playable.isEmpty) {
      if (context.mounted) {
        showSereneMessage(context, 'Nothing in ${(ctx.title ?? '').isEmpty ? 'this list' : ctx.title} can play offline.');
      }
      return;
    }
    final i = start == null ? 0 : playable.indexWhere((t) => t.id == start.id);
    await data.playTracks(
      [for (final t in playable) t.id],
      i < 0 ? 0 : i,
      ctx,
      shuffle,
    );
  } catch (e) {
    SereneHaptics.reject();
    if (context.mounted) {
      showSereneMessage(context, (ctx.title ?? '').isEmpty ? "Couldn't start playback." : "Couldn't play ${ctx.title}.");
    }
  }
}

Future<void> toggleLike(WidgetRef ref, Track t, bool liked) async {
  final all = ProviderScope.containerOf(ref.context, listen: false);
  ThemeEffects.instance.came(liked ? ThemeCue.like : ThemeCue.unlike);
  await all.read(browseDataProvider).setLiked(t.id, liked);
  all.invalidate(likedIdsProvider);
  all.invalidate(likedCountProvider);
  all.invalidate(likedTracksProvider);
}

/// Plays songs like this artist's, album's or playlist's.
Future<void> playRadio(BuildContext context, WidgetRef ref, RadioSeedKind kind, String id) async {
  try {
    await ref.read(browseDataProvider).startRadio(kind, id);
  } catch (_) {
    SereneHaptics.reject();
    if (context.mounted) showSereneMessage(context, "Couldn't start a radio from this.");
  }
}

/// Opens the page of something played lately; songs and radio play at once.
Future<void> openRecent(BuildContext context, WidgetRef ref, RecentItem r) async {
  switch (r.contextType) {
    case ContextType.radio || ContextType.search || ContextType.local || ContextType.other:
      try {
        await ref.read(browseDataProvider).playRecent(r);
      } catch (_) {
        SereneHaptics.reject();
        if (context.mounted) showSereneMessage(context, "Couldn't play ${r.title}.");
      }
    default:
      openContext(context, r.contextType, r.contextId);
  }
}

/// Runs a download request. If the core wants mobile data confirmed, asks and
/// retries with `allowMobile: true`.
Future<void> runDownload(
  BuildContext context,
  WidgetRef ref,
  Future<DownloadRequestOutcome> Function(bool allowMobile) request,
) async {
  try {
    var out = await request(false);
    if (out.needsMobileConfirmation) {
      if (!context.mounted) return;
      final ok = await showSereneSheet<bool>(
        context,
        builder: (c) => SereneDialogScaffold(
          title: 'Download on mobile data?',
          subtitle: "You're not on Wi-Fi. This may use your data plan.",
          centered: false,
          actions: [
            SereneDialogAction('Download', () => Navigator.pop(c, true)),
            SereneDialogAction('Not now', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
          ],
        ),
      );
      if (ok != true) return;
      out = await request(true);
    }
    refreshBrowse(ref);
    if (!context.mounted) return;
    if (out.queued > 0) {
      showSereneMessage(
        context,
        'Downloading ${songsLabel(out.queued)}',
        action: 'View',
        onAction: () => openDownloaded(context),
      );
    } else {
      showSereneMessage(
        context,
        out.alreadyDownloaded > 0 ? 'Already downloaded' : 'Nothing to download',
        action: out.alreadyDownloaded > 0 ? 'View' : null,
        onAction: out.alreadyDownloaded > 0 ? () => openDownloaded(context) : null,
      );
    }
  } catch (e) {
    SereneHaptics.reject();
    if (context.mounted) showSereneMessage(context, "Couldn't start the download.");
  }
}

/// Asks for a name in a sheet. Returns null if cancelled or empty.
Future<String?> promptName(
  BuildContext context, {
  required String title,
  String hint = 'Name',
  String action = 'Create',
  String? initial,
}) => isDesktop
    ? askName(context, title: title, label: hint, action: action, initial: initial ?? '')
    : showSereneSheet<String>(
        context,
        builder: (c) => _NameSheet(title: title, hint: hint, action: action, initial: initial),
      );

class _NameSheet extends StatefulWidget {
  const _NameSheet({
    required this.title,
    required this.hint,
    required this.action,
    this.initial,
  });
  final String? initial;
  final String title;
  final String hint;
  final String action;
  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _c = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial?.length ?? 0);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SheetScaffold(
      title: widget.title,
      scrollable: true,
      child: Column(
        children: [
          Container(
            height: SereneSpace.searchH,
            padding: EdgeInsets.symmetric(horizontal: dp(40)),
            decoration: BoxDecoration(
              color: SereneColors.field,
              borderRadius: SereneRadii.pill,
            ),
            alignment: Alignment.centerLeft,
            child: TextField(
              controller: _c,
              autofocus: true,
              style: SereneType.field,
              cursorColor: SereneColors.on,
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: widget.hint,
                hintStyle: SereneType.field.copyWith(color: SereneColors.ink3),
              ),
              onSubmitted: (v) => Navigator.pop(context, v.trim()),
            ),
          ),
          SizedBox(height: dp(30)),
          PrimaryButton(
            label: widget.action,
            expand: true,
            onPressed: () => Navigator.pop(context, _c.text.trim()),
          ),
        ],
      ),
    ),
  );
}

/// The "more" sheet for a song.
Future<void> showTrackMore(
  BuildContext context,
  WidgetRef ref,
  Track t, {
  bool downloaded = false,
  bool offline = false,
  VoidCallback? onSelect,
  String? playlistId,
}) {
  final data = ref.read(browseDataProvider);
  final nav = Navigator.of(context);
  final outer = context;
  Future<void> run(BuildContext sheet, Future<void> Function() f, String done) async {
    Navigator.pop(sheet);
    try {
      await f();
      refreshBrowse(ref);
      if (outer.mounted) showToast(outer, done);
    } catch (e) {
      if (outer.mounted) showToast(outer, errorText(e, 'That did not work.'));
    }
  }

  final artistId = t.artists.isEmpty ? null : t.artists.first.artistId;
  return showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: t.title,
      subtitle: t.artistDisplay,
      scrollable: true,
      child: SettingsGroup(
        children: [
          if (onSelect != null)
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.check,
              title: 'Select',
              onTap: () {
                Navigator.pop(c);
                onSelect();
              },
            ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.skipNext,
            title: 'Play next',
            onTap: () => run(c, () => data.playNext([t.id]), 'Playing next'),
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.queueNext,
            title: 'Add to queue',
            onTap: () => run(c, () => data.addToQueue([t.id]), 'Added to queue'),
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.queueAdd,
            title: 'Add to playlist',
            onTap: () {
              Navigator.pop(c);
              showAddToPlaylist(outer, ref, [t.id]);
            },
          ),
          if (t.albumId != null)
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.disc,
              title: 'Go to album',
              onTap: () {
                Navigator.pop(c);
                openAlbum(nav.context, t.albumId!);
              },
            ),
          if (artistId != null && artistId.isNotEmpty)
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.profile,
              title: 'Go to artist',
              onTap: () {
                Navigator.pop(c);
                openTrackArtist(nav.context, t);
              },
            ),
          if (!downloaded && !t.isLocal && !offline)
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.download,
              title: 'Download',
              onTap: () {
                Navigator.pop(c);
                runDownload(outer, ref, (m) => data.downloadTracks([t.id], m));
              },
            ),
          if (!t.isLocal && !offline)
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.close,
              title: 'Wrong song',
              subtitle: 'Never use this upload for it again',
              onTap: () {
                Navigator.pop(c);
                markWrongSong(outer, t);
              },
            ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.info,
            title: 'Credits',
            onTap: () {
              Navigator.pop(c);
              showCreditsSheet(outer, t);
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.edit,
            title: 'Edit song info',
            onTap: () {
              Navigator.pop(c);
              showEditTrack(outer, ref, t);
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.share,
            title: 'Share',
            onTap: () {
              Navigator.pop(c);
              showShareSheet(outer, target: ShareTarget.track(t));
            },
          ),
          ...trackFeatureRows(c, outer, ref, t, playlistId: playlistId),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.eyeOff,
            title: 'Hide song',
            onTap: () => run(c, () => data.hideTrack(t.id), 'Song hidden'),
          ),
        ],
      ),
    ),
  );
}

Future<void> showAddToPlaylist(
  BuildContext context,
  WidgetRef ref,
  List<String> trackIds,
) async {
  final data = ref.read(browseDataProvider);
  List<Playlist> lists;
  try {
    lists = await data.playlists();
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't load your playlists.");
    return;
  }
  if (!context.mounted) return;
  // Playlists that already hold the song (one song only), marked in the list.
  var holding = <String>{};
  if (trackIds.length == 1) {
    try {
      holding = (await ref.read(playlistsContainingProvider)(trackIds.first)).toSet();
    } catch (_) {}
  }
  if (!context.mounted) return;
  await showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: 'Add to playlist',
      scrollable: true,
      child: Column(
        children: [
          MediaRow(
            title: 'New playlist',
            cover: const CoverArt(icon: SereneIcons.plus, gradient: SereneCovers.north),
            onTap: () async {
              final name = await promptName(c, title: 'New playlist');
              if (name == null || name.isEmpty) return;
              final Playlist p;
              try {
                p = await data.createPlaylist(name);
                await data.addToPlaylist(p.id, trackIds);
              } catch (_) {
                SereneHaptics.reject();
                if (c.mounted) showSereneMessage(c, "Couldn't make the playlist.");
                refreshBrowse(ref);
                return;
              }
              refreshBrowse(ref);
              if (c.mounted) Navigator.pop(c);
              SereneHaptics.confirm();
              if (context.mounted) _addedMessage(context, trackIds.length, p.name, p.id);
            },
          ),
          for (final p in lists)
            MediaRow(
              title: p.name,
              subtitle: holding.contains(p.id)
                  ? '${songsLabel(p.trackCount)} · Already added'
                  : songsLabel(p.trackCount),
              cover: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: SereneSpace.rowCover),
              trailing: holding.contains(p.id)
                  ? SereneIcon(SereneIcons.check, size: 24, color: SereneColors.on)
                  : null,
              onTap: () async {
                Navigator.pop(c);
                try {
                  final ids = await resolveAddToPlaylist(context, ref, p, trackIds);
                  if (ids == null) return;
                  await data.addToPlaylist(p.id, ids);
                  refreshBrowse(ref);
                  SereneHaptics.confirm();
                  if (context.mounted) _addedMessage(context, ids.length, p.name, p.id);
                } catch (_) {
                  SereneHaptics.reject();
                  if (context.mounted) showSereneMessage(context, "Couldn't add to ${p.name}.");
                }
              },
            ),
        ],
      ),
    ),
  );
}

/// "Added to Evening Calm · View": names the playlist and opens it.
void _addedMessage(BuildContext context, int count, String name, String id) => showSereneMessage(
  context,
  count == 1 ? 'Added to $name' : 'Added ${sereneCount(count, 'song')} to $name',
  action: 'View',
  onAction: () => openPlaylist(context, id),
);

/// Asks first; then the playlist goes, here and on the other devices. [onDeleted]
/// runs then: the playlist's own page closes itself.
Future<void> confirmDeletePlaylist(
  BuildContext context,
  WidgetRef ref,
  Playlist pl, {
  VoidCallback? onDeleted,
}) =>
    showSereneSheet<void>(
      context,
      builder: (c) => SereneDialogScaffold(
        title: "Delete '${pl.name}'?",
        subtitle:
            'It goes from your other devices too. The songs stay in Liked Songs, '
            'your other playlists and your downloads.',
        centered: false,
        actions: [
          SereneDialogAction('Delete', () async {
            Navigator.pop(c);
            try {
              await ref.read(browseDataProvider).deletePlaylist(pl.id);
              if (!context.mounted) return;
              refreshBrowse(ref);
              onDeleted?.call();
            } catch (_) {
              if (context.mounted) {
                showSereneMessage(context, "Couldn't delete ${pl.name}.");
              }
            }
          }),
          SereneDialogAction(
            'Cancel',
            () => Navigator.pop(c),
            kind: SereneDialogActionKind.secondary,
          ),
        ],
      ),
    );

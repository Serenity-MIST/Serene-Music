/// Things you can do to songs and collections: play, like, download, and the
/// track "more" sheet. Every mutation refreshes the Browse providers.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../extras/credits/credits_sheet.dart';
import '../extras/edit/edit_sheet.dart';
import '../extras/share/share.dart';
import 'helpers.dart';
import 'nav.dart';
import 'providers.dart';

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
      if (context.mounted) showToast(context, 'Nothing here can play offline.');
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
    if (context.mounted) showToast(context, "Couldn't start playback.");
  }
}

Future<void> toggleLike(WidgetRef ref, Track t, bool liked) async {
  await ref.read(browseDataProvider).setLiked(t.id, liked);
  ref.invalidate(likedIdsProvider);
  ref.invalidate(likedCountProvider);
  ref.invalidate(likedTracksProvider);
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
        builder: (c) => SheetScaffold(
          title: 'Download on mobile data?',
          subtitle: "You're not on Wi-Fi. This may use your data plan.",
          child: Row(
            children: [
              Expanded(
                child: SecondaryButton(
                  label: 'Not now',
                  expand: true,
                  onPressed: () => Navigator.pop(c, false),
                ),
              ),
              SizedBox(width: dp(24)),
              Expanded(
                child: PrimaryButton(
                  label: 'Download',
                  expand: true,
                  onPressed: () => Navigator.pop(c, true),
                ),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      out = await request(true);
    }
    refreshBrowse(ref);
    if (!context.mounted) return;
    showToast(
      context,
      out.queued > 0
          ? 'Downloading ${songsLabel(out.queued)}'
          : out.alreadyDownloaded > 0
          ? 'Already downloaded'
          : 'Nothing to download',
    );
  } catch (e) {
    if (context.mounted) showToast(context, "Couldn't start the download.");
  }
}

/// Asks for a name in a sheet. Returns null if cancelled or empty.
Future<String?> promptName(
  BuildContext context, {
  required String title,
  String hint = 'Name',
  String action = 'Create',
  String? initial,
}) => showSereneSheet<String>(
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
      child: Column(
        children: [
          Container(
            height: SereneSpace.searchH,
            padding: EdgeInsets.symmetric(horizontal: dp(40)),
            decoration: const BoxDecoration(
              color: SereneColors.field,
              borderRadius: SereneRadii.pill,
            ),
            alignment: Alignment.centerLeft,
            child: TextField(
              controller: _c,
              autofocus: true,
              style: SereneType.field,
              cursorColor: SereneColors.amber,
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
    if (context.mounted) showToast(context, "Couldn't load your playlists.");
    return;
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
              final p = await data.createPlaylist(name);
              await data.addToPlaylist(p.id, trackIds);
              refreshBrowse(ref);
              if (c.mounted) Navigator.pop(c);
              if (context.mounted) showToast(context, 'Added to ${p.name}');
            },
          ),
          for (final p in lists)
            MediaRow(
              title: p.name,
              subtitle: songsLabel(p.trackCount),
              cover: CoverArt(
                image: imageFor(p.coverUrl),
                gradient: gradientFor(p.id),
              ),
              onTap: () async {
                Navigator.pop(c);
                try {
                  await data.addToPlaylist(p.id, trackIds);
                  refreshBrowse(ref);
                  if (context.mounted) showToast(context, 'Added to ${p.name}');
                } catch (_) {
                  if (context.mounted) showToast(context, 'That did not work.');
                }
              },
            ),
        ],
      ),
    ),
  );
}

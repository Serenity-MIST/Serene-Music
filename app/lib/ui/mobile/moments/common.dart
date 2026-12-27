/// Pieces shared by the moments and Ask pages: the page frame, song rows with
/// their reason, a set of songs with Play, and playing a set.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../browse/actions.dart' show promptName;
import '../browse/helpers.dart';
import '../browse/providers.dart';
import '../you/you_common.dart' show plainError;

/// A page with a back button and a list that clears the mini player and nav.
class MomentPage extends StatelessWidget {
  const MomentPage({super.key, required this.title, required this.children, this.actions = const [], this.result});
  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  /// What the page found: under [children], or beside them on a wide PC window. A page
  /// that gives one, even an empty one, fills the window there.
  final List<Widget>? result;

  @override
  Widget build(BuildContext context) => isDesktop && result != null ? LayoutBuilder(builder: (context, box) => box.maxWidth >= px(820) ? _beside(context) : _page(context)) : _page(context);

  Widget _beside(BuildContext context) {
    Widget list(List<Widget> items, EdgeInsets pad) => PcScroll(
      builder: (context, scroll) => ListView(controller: scroll, padding: pad.copyWith(bottom: px(40)), children: items),
    );
    return Material(
      color: PcOnWash.ground(context),
      child: Column(
        children: [
          SizedBox(height: px(24)),
          PageHeader(title: title, actions: actions, padding: EdgeInsets.symmetric(horizontal: PcSize.gutter)),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 9, child: list(children, EdgeInsets.fromLTRB(PcSize.gutter, px(12), px(28), 0))),
                if (result!.isNotEmpty) ...[
                  SizedBox(width: px(1), child: const ColoredBox(color: PcColors.line)),
                  Expanded(flex: 11, child: list(result!, EdgeInsets.fromLTRB(px(28), px(12), PcSize.gutter, 0))),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _page(BuildContext context) => SereneScaffold(
    tint: SereneColors.ground,
    body: Column(children: [
      SizedBox(height: dp(30)),
      PageHeader(title: title, onBack: () => Navigator.of(context).maybePop(), actions: actions),
      Expanded(
        child: ListView(
          padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(12), SereneSpace.gutter, dp(120) + MediaQuery.paddingOf(context).bottom),
          children: [...children, ...?result],
        ),
      ),
    ]),
  );
}

/// Small bold heading inside a page.
class Heading extends StatelessWidget {
  const Heading(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: dp(56), bottom: dp(24)),
    child: Semantics(header: true, child: Text(text, style: SereneType.section)),
  );
}

/// A plain second line.
class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.top = 12});
  final String text;
  final double top;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: pageGap(top), bottom: dp(12)),
    child: Text(text, style: SereneType.meta),
  );
}

/// Chips that wrap onto more lines (so large text never hides one).
class Chips extends StatelessWidget {
  const Chips({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Wrap(spacing: dp(20), runSpacing: dp(8), children: children);
}

/// Cover, title, artist and (when given) the reason the song was picked.
class ReasonRow extends StatelessWidget {
  const ReasonRow({super.key, required this.track, this.reason, this.onTap, this.playing = false});
  final api.Track track;
  final String? reason;
  final VoidCallback? onTap;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final size = SereneFit.realDp(context, SereneSizes.rowCover);
    return PressableSurface(
      onTap: onTap,
      button: true,
      borderRadius: SereneRadii.group,
      minHeight: SereneFit.realDp(context, SereneSizes.rowH),
      padding: EdgeInsets.symmetric(vertical: dp(12)),
      child: Row(children: [
        ExcludeSemantics(
          child: CoverArt(
            image: imageForSize(context, track.artworkUrl, size * 2.7),
            gradient: imageFor(track.artworkUrl) == null ? coverFor(track.artworkUrl, track.albumId ?? track.id) : null,
            size: size,
          ),
        ),
        SizedBox(width: dp(30)),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(color: playing ? SereneColors.on : null)),
            Text(track.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
            if (reason != null && reason!.isNotEmpty) Text(reason!, style: SereneType.meta.copyWith(color: SereneColors.ink3)),
          ]),
        ),
      ]),
    );
  }
}

/// Plays [tracks] as a mix from [start]. Offline, only what is on the phone.
Future<void> playSet(BuildContext context, WidgetRef ref, List<api.Track> tracks, {required String contextId, required String title, int start = 0}) async {
  try {
    final offline = ref.read(isOfflineProvider);
    var downloaded = const <String>{};
    if (offline) downloaded = await ref.read(downloadedIdsProvider.future);
    final playable = [for (final t in tracks) if (trackPlayable(t, downloaded, offline)) t];
    if (playable.isEmpty) {
      if (context.mounted) showSereneMessage(context, 'None of these songs can play offline.');
      return;
    }
    final at = start < tracks.length ? playable.indexWhere((t) => t.id == tracks[start].id) : 0;
    await ref.read(browseDataProvider).playTracks(
      [for (final t in playable) t.id],
      at < 0 ? 0 : at,
      api.PlayContext(contextType: api.ContextType.mix, contextId: contextId, title: title),
      false,
    );
  } catch (e) {
    SereneHaptics.reject();
    if (context.mounted) showSereneMessage(context, plainError(e));
  }
}

/// Asks for a name, then saves [tracks] as a new playlist.
Future<void> saveAsPlaylist(BuildContext context, WidgetRef ref, List<api.Track> tracks, String suggested) async {
  final name = await promptName(context, title: 'Save as playlist', hint: 'Playlist name', action: 'Save', initial: suggested);
  if (name == null || !context.mounted) return;
  try {
    final data = ref.read(browseDataProvider);
    final p = await data.createPlaylist(name);
    await data.addToPlaylist(p.id, [for (final t in tracks) t.id]);
    refreshBrowse(ref);
    if (context.mounted) showSereneMessage(context, 'Saved as ${p.name}');
  } catch (e) {
    if (context.mounted) showSereneMessage(context, plainError(e));
  }
}

/// "12 songs · 44 min"
String setLine(api.SongSet s) => '${songsLabel(s.tracks.length)} · ${formatLength(s.totalMs.toInt())}';

/// A set of songs: title, line, buttons, then each song with its reason.
class SongSetView extends ConsumerWidget {
  const SongSetView({super.key, required this.set, required this.contextId, this.buttons = const [], this.extra});
  final api.SongSet set;
  final String contextId;

  /// More buttons beside Play.
  final List<Widget> buttons;

  /// A line under the length (the trip's arrival line).
  final Widget? extra;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(nowPlayingIdProvider);
    if (set.tracks.isEmpty) return const Note('No songs for this yet. It fills up as you listen.', top: 24);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Heading(set.title),
      if (set.subtitle.isNotEmpty) Text(set.subtitle, style: SereneType.meta),
      Text(setLine(set), style: SereneType.meta),
      ?extra,
      SizedBox(height: dp(30)),
      Chips(children: [
        PrimaryButton(label: 'Play', icon: SereneIcons.play, onPressed: () => playSet(context, ref, set.tracks, contextId: contextId, title: set.title)),
        ...buttons,
      ]),
      SizedBox(height: dp(20)),
      for (var i = 0; i < set.tracks.length; i++)
        ReasonRow(
          track: set.tracks[i],
          reason: i < set.reasons.length ? set.reasons[i] : null,
          playing: now == set.tracks[i].id,
          onTap: () => playSet(context, ref, set.tracks, contextId: contextId, title: set.title, start: i),
        ),
    ]);
  }
}

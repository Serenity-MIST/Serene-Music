/// In-list search (plan #9) and "Save as playlist" (plan #71), shared by the
/// Liked Songs, playlist, album and mix pages.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../actions.dart';
import '../feature_providers.dart';
import '../nav.dart';
import '../providers.dart';

/// A big search field that filters the songs below it as you type. Closed it
/// is a quiet "Search in this list" bar; tap it to type; the clear button
/// empties the text, and again closes it. The page reads the text with
/// `ref.watch(listSearchProvider(listKey))` and filters with `filterTracks`.
class InListSearch extends ConsumerStatefulWidget {
  const InListSearch({super.key, required this.listKey, this.hint = 'Search in this list'});
  final String listKey;
  final String hint;
  @override
  ConsumerState<InListSearch> createState() => _InListSearchState();
}

class _InListSearchState extends ConsumerState<InListSearch> {
  late final TextEditingController _c;

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: ref.read(listSearchProvider(widget.listKey)) ?? '');
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(listSearchProvider(widget.listKey));
    final n = ref.read(listSearchProvider(widget.listKey).notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: q == null
          ? SearchField(
              key: const ValueKey('list-search-closed'),
              hint: widget.hint,
              readOnly: true,
              onTap: n.open,
            )
          : SearchField(
              key: const ValueKey('list-search-open'),
              controller: _c,
              hint: widget.hint,
              autofocus: true,
              onChanged: n.set,
              onClear: () {
                if (_c.text.isEmpty) {
                  n.close();
                } else {
                  _c.clear();
                  n.set('');
                }
              },
            ),
    );
  }
}

/// What to show when the search matches nothing.
class NoListMatches extends StatelessWidget {
  const NoListMatches({super.key, this.onClear});

  /// The way out: clears the search. Pages that can offer it pass it.
  final VoidCallback? onClear;
  @override
  Widget build(BuildContext context) => SereneEmptyState(
    message: 'No songs match. Try another title, artist or album.',
    actionLabel: onClear == null ? null : 'Clear search',
    onAction: onClear,
  );
}

/// Makes a new playlist from [tracks] (all of Liked Songs, or what the search
/// left). Asks for a name, then creates and fills it.
Future<void> saveTracksAsPlaylist(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  required String suggestedName,
}) async {
  if (tracks.isEmpty) return;
  final name = await promptName(context, title: 'Save as playlist', initial: suggestedName);
  if (name == null || name.isEmpty) return;
  try {
    final data = ref.read(browseDataProvider);
    final pl = await data.createPlaylist(name);
    await data.addToPlaylist(pl.id, [for (final t in tracks) t.id]);
    refreshBrowse(ref);
    SereneHaptics.confirm();
    if (context.mounted) {
      showSereneMessage(
        context,
        'Saved ${sereneCount(tracks.length, 'song')} to $name',
        action: 'View',
        onAction: () => openPlaylist(context, pl.id),
      );
    }
  } catch (e) {
    if (context.mounted) showSereneMessage(context, errorText(e, "Couldn't save the playlist."));
  }
}

/// The "Save as playlist" button used under the search field on Liked Songs.
class SaveAsPlaylistButton extends ConsumerWidget {
  const SaveAsPlaylistButton({super.key, required this.tracks, required this.suggestedName});
  final List<Track> tracks;
  final String suggestedName;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: SecondaryButton(
      label: 'Save as playlist',
      icon: SereneIcons.queueAdd,
      outlined: true,
      onPressed: tracks.isEmpty ? null : () => saveTracksAsPlaylist(context, ref, tracks, suggestedName: suggestedName),
    ),
  );
}

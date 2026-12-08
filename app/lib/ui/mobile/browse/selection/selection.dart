/// Select many songs (plan #22): long-press a song row, choose Select, tap rows to
/// add or remove them, collect from several pages, then add them all to a
/// playlist or the queue from the tray. One provider holds the picks, in the
/// order they were chosen, so they survive moving between pages.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart' show SereneHaptics;
import '../actions.dart' show showTrackMore;

class SelectionNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  bool contains(String id) => state.contains(id);

  /// Picks the song, or drops it if it was already picked.
  void toggle(String id) {
    state = state.contains(id) ? [for (final s in state) if (s != id) s] : [...state, id];
  }

  /// Leaves select mode.
  void clear() => state = const [];
}

/// Ids of the picked songs, in pick order. Select mode is on while this is not empty.
final selectionProvider = NotifierProvider<SelectionNotifier, List<String>>(SelectionNotifier.new);

/// True while at least one song is picked.
final selectingProvider = Provider<bool>((ref) => ref.watch(selectionProvider.select((s) => s.isNotEmpty)));

/// Marks a song row that can be picked (put around a row by `SwipeSongRow`).
/// Rows ask it whether their menu offers "Select".
class SongSelectScope extends InheritedWidget {
  const SongSelectScope({super.key, required this.track, required super.child});
  final Track track;

  static SongSelectScope? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<SongSelectScope>();

  @override
  bool updateShouldNotify(SongSelectScope old) => old.track.id != track.id;
}

/// A song row's long-press opens the song's menu, as on Spotify. On pages that can
/// select, the menu has a "Select" item that starts select mode with this song picked.
void songLongPress(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  required bool downloaded,
  required bool offline,
}) {
  final canSelect = SongSelectScope.maybeOf(context) != null;
  showTrackMore(
    context,
    ref,
    track,
    downloaded: downloaded,
    offline: offline,
    onSelect: canSelect
        ? () {
            SereneHaptics.toggle();
            ref.read(selectionProvider.notifier).toggle(track.id);
          }
        : null,
  );
}

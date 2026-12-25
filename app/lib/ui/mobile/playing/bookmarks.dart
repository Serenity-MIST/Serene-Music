/// Bookmarks for long songs (#34): save the spot you are at, see the list,
/// tap to jump, swipe or tap the cross to remove.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/state/library_changes_provider.dart' show libraryChangedProvider;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/bridge/bridge.dart' show Bookmark, Track;
import 'package:serene_music/design/design.dart';

import 'car_mode.dart' show PxSheet;
import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';

/// Songs longer than this offer bookmarks.
const bookmarkMinLength = Duration(minutes: 10);

/// What the bookmark screens ask of the core. Tests swap it.
abstract class BookmarksBackend {
  Future<List<Bookmark>> list(String trackId);
  Future<void> add(String trackId, Duration position, {String? label});
  Future<void> remove(String id);
}

class CoreBookmarksBackend implements BookmarksBackend {
  const CoreBookmarksBackend();
  @override
  Future<List<Bookmark>> list(String trackId) => api.bookmarks(trackId: trackId);
  @override
  Future<void> add(String trackId, Duration position, {String? label}) async {
    await api.addBookmark(trackId: trackId, positionMs: BigInt.from(position.inMilliseconds), label: label);
  }

  @override
  Future<void> remove(String id) => api.removeBookmark(id: id);
}

final bookmarksBackendProvider = Provider<BookmarksBackend>((ref) => const CoreBookmarksBackend());

final bookmarksProvider = FutureProvider.autoDispose.family<List<Bookmark>, String>((ref, trackId) async {
  ref.watch(libraryChangedProvider);
  try {
    return await ref.read(bookmarksBackendProvider).list(trackId);
  } catch (_) {
    return const [];
  }
});

/// Bookmarks are offered on songs over 10 minutes, or any song that already has some.
bool bookmarkOffered(Track t, List<Bookmark> existing) =>
    existing.isNotEmpty || Duration(milliseconds: t.durationMs?.toInt() ?? 0) > bookmarkMinLength;

/// Saves [position] on [t] and says so. Safe to call after the menu that
/// started it is gone: it only needs [container] and [context].
Future<void> saveBookmark(BuildContext context, ProviderContainer container, Track t, Duration position, {String? label}) async {
  try {
    await container.read(bookmarksBackendProvider).add(t.id, position, label: label);
    container.invalidate(bookmarksProvider(t.id));
    if (context.mounted) showSereneMessage(context, 'Bookmarked at ${formatClock(position)}');
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't save the bookmark.");
  }
}

Future<void> showBookmarks(BuildContext context, Track t) =>
    showSereneSheet<void>(context, builder: (_) => BookmarksSheet(track: t));

class BookmarksSheet extends ConsumerStatefulWidget {
  const BookmarksSheet({super.key, required this.track});
  final Track track;

  @override
  ConsumerState<BookmarksSheet> createState() => _BookmarksSheetState();
}

class _BookmarksSheetState extends ConsumerState<BookmarksSheet> {
  final _note = TextEditingController();
  Duration _pos = Duration.zero;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _addHere() async {
    // The next song may have started while this was open.
    if (snapshotOf(ref).track?.id != widget.track.id) {
      showSereneMessage(context, '${widget.track.title} is no longer playing.');
      return;
    }
    final pos = _pos;
    final label = _note.text.trim();
    SereneHaptics.confirm();
    await saveBookmark(context, ProviderScope.containerOf(context), widget.track, pos, label: label.isEmpty ? null : label);
    _note.clear();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.track.id;
    _pos = snapshotOf(ref).position;
    final list = ref.watch(bookmarksProvider(id)).value ?? const <Bookmark>[];
    return PxSheet(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Bookmarks', style: SereneType.section),
        SizedBox(height: dp(24)),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _note,
              style: SereneType.field,
              cursorColor: SereneColors.amber,
              decoration: InputDecoration(
                hintText: 'Note (optional)',
                hintStyle: SereneType.field.copyWith(color: SereneColors.ink3),
                filled: true,
                fillColor: SereneColors.field,
                contentPadding: EdgeInsets.symmetric(horizontal: dp(36), vertical: dp(28)),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(dp(36)), borderSide: BorderSide.none),
              ),
            ),
          ),
          SizedBox(width: dp(20)),
          SerenePillButton(label: 'Add here', kind: ButtonKind.amber, small: true, onPressed: _addHere),
        ]),
        SizedBox(height: dp(24)),
        if (list.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: dp(40)),
            child: Text('No bookmarks yet. Add one where you are.', style: SereneType.meta),
          )
        else
          Flexible(
            child: ListView(
              shrinkWrap: true,
              // No inherited safe-area top padding: inside the dialog it showed as an empty gap above the first row.
              padding: EdgeInsets.zero,
              children: [for (final b in list) _BookmarkRow(bookmark: b, trackId: id)],
            ),
          ),
      ]),
    );
  }
}

class _BookmarkRow extends ConsumerWidget {
  const _BookmarkRow({required this.bookmark, required this.trackId});
  final Bookmark bookmark;
  final String trackId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = Duration(milliseconds: bookmark.positionMs.toInt());
    Future<void> remove() async {
      final all = ProviderScope.containerOf(context, listen: false);
      try {
        await all.read(bookmarksBackendProvider).remove(bookmark.id);
      } catch (_) {
        if (context.mounted) showSereneMessage(context, "Couldn't remove the bookmark.");
      }
      all.invalidate(bookmarksProvider(trackId));
    }

    return Dismissible(
      key: ValueKey('bookmark-${bookmark.id}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => remove(),
      background: const SizedBox.shrink(),
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: EdgeInsets.only(right: dp(44)),
        child: PIcon(PIcons.close, size: dp(44), color: SereneColors.ink2),
      ),
      child: Semantics(
        button: true,
        label: 'Jump to ${formatClock(at)}',
        excludeSemantics: true,
        child: SerenePressable(
          shape: const RoundedRectangleBorder(),
          scale: false,
          onTap: () {
            if (snapshotOf(ref).track?.id != trackId) {
              showSereneMessage(context, 'Play this song first.');
              return;
            }
            ref.read(playingBackendProvider).seek(at);
            Navigator.of(context).maybePop();
          },
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowHCompact)),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: dp(12), vertical: dp(16)),
              child: Row(children: [
                Text(formatClock(at), style: SereneType.value.copyWith(color: SereneColors.amber).tabular),
                SizedBox(width: dp(28)),
                Expanded(
                  child: Text(
                    bookmark.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.row.copyWith(color: SereneColors.ink70),
                  ),
                ),
                SerenePressable(
                  semanticLabel: 'Remove bookmark',
                  shape: const CircleBorder(),
                  onTap: remove,
                  width: SereneFit.realDp(context, SereneSizes.iconButtonSmall),
                  height: SereneFit.realDp(context, SereneSizes.iconButtonSmall),
                  touchMinWidth: SereneFit.minTapOf(context),
                  touchMinHeight: SereneFit.minTapOf(context),
                  alignment: Alignment.center,
                  child: PIcon(PIcons.close, size: dp(40), color: SereneColors.ink2),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

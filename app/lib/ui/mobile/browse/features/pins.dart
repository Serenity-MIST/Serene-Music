/// Pins on Home: up to 6 playlists, albums, artists or songs in a row at the top of
/// Home (shelf id `pins`). [togglePin] is what the song menu (and, later, the album,
/// playlist and artist pages) call.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show HomePin, HomePinRef, PinKind;
import '../../../../core/player/pins_widget.dart';
import '../../../../design/design.dart';
import '../../playing/home_widget_sync.dart';
import '../actions.dart';
import '../helpers.dart';
import '../nav.dart';
import '../playlist_cover.dart';
import '../providers.dart';
import 'home_extras.dart';

/// Is this thing pinned, going by what has loaded so far (false until it has).
bool isPinned(WidgetRef ref, PinKind kind, String id) =>
    (ref.read(homePinsProvider).value ?? const <HomePin>[]).any((p) => p.kind == kind && p.id == id);

/// Pins if not pinned, unpins if pinned. Shows "Pinned to Home" / "Removed from Home",
/// or the core's own words in a centred message when it will not (past 6 pins).
/// Resolves to true when the pin state changed.
Future<bool> togglePin(BuildContext context, WidgetRef ref, PinKind kind, String id) async {
  final backend = ref.read(homeExtrasBackendProvider);
  try {
    final now = await backend.pins();
    final pinned = now.any((p) => p.kind == kind && p.id == id);
    if (pinned) {
      await backend.unpin(kind, id);
    } else {
      await backend.pin(kind, id);
    }
    if (context.mounted) showToast(context, pinned ? 'Removed from Home' : 'Pinned to Home');
    unawaited(_afterChange(ref)); // the list and the widget catch up in the background
    return true;
  } catch (e) {
    if (context.mounted) await showPinProblem(context, sereneMessageText(e));
    return false;
  }
}

/// A centred message with the core's words (for example "You can pin up to 6.").
Future<void> showPinProblem(BuildContext context, String text) => showSereneDialog<void>(
      context,
      semanticLabel: 'Pin problem',
      builder: (ctx) => SereneDialogScaffold(
        title: "Can't pin that",
        subtitle: text,
        actions: [SereneDialogAction('OK', () => Navigator.of(ctx).pop())],
      ),
    );

Future<void> _afterChange(WidgetRef ref) async {
  try {
    ref.invalidate(homePinsProvider);
    final pins = await ref.read(homePinsProvider.future);
    await syncPinsWidget(ref, pins);
  } catch (_) {/* the page closed or the core is busy: Home reloads the pins itself */}
}

/// Hands the pins to the home-screen widget and asks it to redraw.
Future<void> syncPinsWidget(WidgetRef ref, List<HomePin> pins) async {
  try {
    await writePinsWidgetJson([
      for (final p in pins)
        PinWidgetItem(kind: p.kind.name, id: p.id, title: p.title, subtitle: p.subtitle, artUrl: p.artworkUrl),
    ]);
    if (ref.context.mounted) await refreshPinsWidget(ref);
  } catch (_) {/* the widget keeps its last list */}
}

/// Zero-size: tells the pins widget about the pins once, when Home first has them.
class PinsWidgetSyncer extends ConsumerStatefulWidget {
  const PinsWidgetSyncer({super.key});
  @override
  ConsumerState<PinsWidgetSyncer> createState() => _PinsWidgetSyncerState();
}

class _PinsWidgetSyncerState extends ConsumerState<PinsWidgetSyncer> {
  bool _done = false;
  @override
  void initState() {
    super.initState();
    ref.read(snoozedTracksProvider); // warm, so the song menu knows what is snoozed
    ref.listenManual<AsyncValue<List<HomePin>>>(homePinsProvider, (_, next) {
      if (_done || !next.hasValue) return;
      _done = true;
      syncPinsWidget(ref, next.requireValue);
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// What the long-press dialog picked.
enum PinChoice { unpin, left, right }

Future<PinChoice?> showPinMenu(BuildContext context, {required String title, required bool canLeft, required bool canRight}) =>
    showSereneDialog<PinChoice>(
      context,
      semanticLabel: title,
      builder: (ctx) => SereneDialogScaffold(
        title: title,
        subtitle: 'Pinned to Home',
        // Dialog buttons: 56 dp, labels shrink to fit, a move that cannot happen is greyed out.
        actions: [
          SereneDialogAction('Unpin', () => Navigator.of(ctx).pop(PinChoice.unpin)),
          SereneDialogAction('Move left', canLeft ? () => Navigator.of(ctx).pop(PinChoice.left) : null, kind: SereneDialogActionKind.secondary),
          SereneDialogAction('Move right', canRight ? () => Navigator.of(ctx).pop(PinChoice.right) : null, kind: SereneDialogActionKind.secondary),
        ],
      ),
    );

/// The pins row: two-up pill tiles like "Jump back in", 64 dp tall.
class PinsShelf extends ConsumerWidget {
  const PinsShelf({super.key, required this.pins});
  final List<HomePin> pins;

  Future<void> _open(BuildContext context, WidgetRef ref, HomePin p) async {
    switch (p.kind) {
      case PinKind.playlist:
        openPlaylist(context, p.id);
      case PinKind.album:
        openAlbum(context, p.id);
      case PinKind.artist:
        openArtist(context, p.id);
      case PinKind.song:
        try {
          await ref.read(browseDataProvider).playTracks([p.id], 0, null, false);
        } catch (_) {
          if (context.mounted) showToast(context, "Couldn't start playback.");
        }
    }
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, int i) async {
    final p = pins[i];
    final choice = await showPinMenu(context, title: p.title, canLeft: i > 0, canRight: i < pins.length - 1);
    if (choice == null || !context.mounted) return;
    final backend = ref.read(homeExtrasBackendProvider);
    try {
      switch (choice) {
        case PinChoice.unpin:
          await backend.unpin(p.kind, p.id);
        case PinChoice.left:
        case PinChoice.right:
          final j = choice == PinChoice.left ? i - 1 : i + 1;
          final order = [for (final q in pins) HomePinRef(kind: q.kind, id: q.id)];
          final t = order[i];
          order[i] = order[j];
          order[j] = t;
          await backend.reorder(order);
      }
      await _afterChange(ref);
    } catch (e) {
      if (context.mounted) showToast(context, errorText(e, 'That did not work.'));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gap = SereneFit.realDp(context, SereneSizes.gapInside);
    final rows = <Widget>[];
    for (var i = 0; i < pins.length; i += 2) {
      if (i > 0) rows.add(SizedBox(height: gap));
      rows.add(Row(children: [
        Expanded(child: _PinTile(pin: pins[i], onTap: () => _open(context, ref, pins[i]), onLongPress: () => _menu(context, ref, i))),
        SizedBox(width: gap),
        Expanded(
          child: i + 1 < pins.length
              ? _PinTile(pin: pins[i + 1], onTap: () => _open(context, ref, pins[i + 1]), onLongPress: () => _menu(context, ref, i + 1))
              : const SizedBox.shrink(),
        ),
      ]));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
    );
  }
}

class _PinTile extends StatelessWidget {
  const _PinTile({required this.pin, required this.onTap, required this.onLongPress});
  final HomePin pin;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  static TextStyle get _title => SereneType.rowStrong.px(46).copyWith(height: 1.2);

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final size = r(52);
    final Widget cover = pin.kind == PinKind.playlist
        ? PlaylistCover(id: pin.id, coverUrl: pin.artworkUrl, size: size, grey: false, shadow: false)
        : CoverArt(image: imageFor(pin.artworkUrl), gradient: coverFor(pin.artworkUrl, pin.id), size: size);
    return Semantics(
      label: 'Pinned ${pin.title}',
      child: PressableSurface(
        onTap: onTap,
        onLongPress: onLongPress,
        color: SereneColors.surface,
        minHeight: r(64),
        padding: EdgeInsets.fromLTRB(r(6), r(6), r(12), r(6)),
        child: Row(children: [
          cover,
          SizedBox(width: r(10)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(pin.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _title),
              if (pin.subtitle.isNotEmpty) ...[
                SizedBox(height: dp(2)),
                Text(pin.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.caption),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

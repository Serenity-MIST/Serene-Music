import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show QueueEntry, QueueOrigin, RepeatMode, Track;
import 'package:serene_music/core/state/sleep_timer_provider.dart';
import 'package:serene_music/design/design.dart';

import '../browse/actions.dart' show showAddToPlaylist;

import '../../../core/player/player_providers.dart' show playerSnapshotProvider;
import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';
import 'sleep_sheet.dart';

/// Opens the queue as a full page (slides in from the right, design/MOTION.md
/// section 5). Callers: `showQueue(context)`.
Future<void> showQueue(BuildContext context) {
  final reduced = SereneMotion.reduced(context);
  return Navigator.of(context).push<void>(PageRouteBuilder<void>(
    settings: const RouteSettings(name: 'QueuePage'),
    pageBuilder: (_, _, _) => const QueuePage(),
    transitionDuration: reduced ? SereneMotion.fast : SereneMotion.medium,
    reverseTransitionDuration: reduced ? SereneMotion.fast : SereneMotion.leaveFor(SereneMotion.medium),
    transitionsBuilder: (_, a, _, child) {
      if (reduced) return FadeTransition(opacity: a, child: child);
      final curved = CurvedAnimation(parent: a, curve: SereneMotion.enter, reverseCurve: SereneMotion.leave);
      return SlideTransition(position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(curved), child: child);
    },
  ));
}

/// Runs a change of the queue; a failure is said, never silent.
Future<void> _change(BuildContext context, WidgetRef ref, Future<void> Function() run) async {
  try {
    await run();
  } catch (_) {
    if (context.mounted) showSereneMessage(context, 'That didn\'t work. Try again.');
  }
  if (context.mounted) ref.invalidate(queueViewProvider);
}

/// "Repeat this song N times": how many are left. Asked again when another song
/// starts and when this one starts over.
final repeatsLeftProvider = FutureProvider.autoDispose<int?>((ref) {
  ref.watch(playerSnapshotProvider.select((s) => s.value?.track?.id));
  ref.listen(playerSnapshotProvider.select((s) => s.value?.position ?? Duration.zero), (was, now) {
    if (was != null && now < was - const Duration(seconds: 2)) ref.invalidateSelf();
  });
  return ref.watch(playingBackendProvider).repeatsLeft();
});

/// The old name, kept so existing code and tests still find the queue.
typedef QueueSheet = QueuePage;

/// Queue: now playing, then what's coming. Drag the handle to reorder, swipe
/// a row away to remove it. Songs you added come first under "Next up", smart
/// radio suggestions sit last.
class QueuePage extends ConsumerStatefulWidget {
  const QueuePage({super.key});

  @override
  ConsumerState<QueuePage> createState() => _QueuePageState();
}

/// A swiped-away song waiting out its undo message.
class _Pending {
  _Pending(this.entry, this.timer);
  final QueueEntry entry;
  final Timer timer;
}

class _QueuePageState extends ConsumerState<QueuePage> {
  /// How long the undo message stays before the removal is really sent.
  static const _undoFor = kSereneMessageShort;

  // Rows hidden at once. Swapped for a new set on every change so the lists
  // can tell it changed. Ids stay in until the queue reloads without them.
  Set<String> _hidden = const {};
  _Pending? _pending;
  late final PlayingBackend _backend = ref.read(playingBackendProvider);

  Future<void> _pickRepeatCount() async {
    final current = ref.read(repeatsLeftProvider).value;
    final picked = await showSereneDialog<int>(
      context,
      semanticLabel: 'Repeat this song',
      builder: (ctx) => SereneDialogScaffold(
        title: 'Repeat this song',
        subtitle: 'Plays it again, then moves on',
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: dp(20),
          runSpacing: dp(20),
          children: [
            for (final n in const [2, 3, 5]) SereneChip(label: '$n times', selected: current == n, amber: true, onTap: () => Navigator.of(ctx).pop(n)),
            SereneChip(label: 'Off', selected: current == null, amber: true, onTap: () => Navigator.of(ctx).pop(0)),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final n = picked == 0 ? null : picked;
    await _change(context, ref, () => _backend.setRepeatCount(n));
    if (mounted) ref.invalidate(repeatsLeftProvider);
  }

  Future<void> _addSuggested(Track t) async {
    await _change(context, ref, () => _backend.addToQueue([t.id]));
    if (!mounted) return;
    ref.invalidate(suggestedAfterQueueProvider);
  }

  void _remove(QueueEntry e) {
    final data = ref.read(queueViewProvider).value;
    final at = data == null ? -1 : data.upcoming.indexWhere((x) => x.uid == e.uid);
    // The message stays when this page closes, and the song is gone by then.
    final backend = _backend;
    _commit(); // an older message is settled when a new one replaces it
    setState(() {
      _hidden = {..._hidden, e.uid};
      // This is a timer (the undo window), not an animation.
      _pending = _Pending(e, Timer(_undoFor, _commit));
    });
    showSereneMessage(context, 'Removed ${e.track.title}', action: 'Undo', onAction: () {
      if (mounted && _pending?.entry.uid == e.uid) return _undo();
      if (at >= 0) backend.putBackInQueue(e.track.id, data!.state.index + 1 + at).catchError((_) {});
    }, duration: _undoFor);
  }

  void _undo() {
    final p = _pending;
    if (p == null) return;
    p.timer.cancel();
    setState(() {
      _hidden = {..._hidden}..remove(p.entry.uid);
      _pending = null;
    });
  }

  /// Does the removal now (timeout, or a newer removal, or the page closing).
  void _commit() {
    final p = _pending;
    if (p == null) return;
    p.timer.cancel();
    _pending = null;
    _finish(p.entry);
  }

  Future<void> _finish(QueueEntry e) async {
    // Never take out the song that has started playing meanwhile.
    final playingNow = mounted ? ref.read(queueViewProvider).value?.current?.uid : null;
    if (playingNow == e.uid) {
      if (mounted) setState(() => _hidden = {..._hidden}..remove(e.uid));
      return;
    }
    try {
      await _backend.removeFromQueue(e.uid);
    } catch (_) {
      if (mounted) setState(() => _hidden = {..._hidden}..remove(e.uid));
      return;
    }
    if (mounted) ref.invalidate(queueViewProvider);
  }

  @override
  void dispose() {
    final p = _pending;
    if (p != null) {
      p.timer.cancel();
      _backend.removeFromQueue(p.entry.uid).catchError((_) {});
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(queueViewProvider);
    final snap = snapshotOf(ref);
    final backend = _backend;
    final sleep = ref.watch(sleepTimerStateProvider);
    final sleepSongs = ref.watch(sleepSongsProvider);
    final data = view.value;
    final hasUpcoming = data != null && data.upcoming.isNotEmpty;
    double real(double v) => SereneFit.realDp(context, v);

    Widget body;
    if (data == null) {
      body = Padding(
        padding: EdgeInsets.symmetric(vertical: real(SereneSizes.gapSectionTop * 2)),
        child: Center(child: Text(view.hasError ? 'Couldn\'t load the queue' : 'Loading', style: SereneType.meta)),
      );
    } else {
      final live = snap.queue ?? data.state;
      final shuffle = live.shuffle;
      final repeat = live.repeat;
      final up = data.upcoming;
      // Queue index of every upcoming song, for moves inside a group.
      final at = {for (var i = 0; i < up.length; i++) up[i].uid: data.state.index + 1 + i};
      // Smart-radio songs sit in their own group below the rest.
      final suggested = [for (final e in up) if (e.origin == QueueOrigin.radio) e];
      final main = [for (final e in up) if (e.origin != QueueOrigin.radio) e];
      var added = 0;
      while (added < main.length && (main[added].origin == QueueOrigin.playNext || main[added].origin == QueueOrigin.user)) {
        added++;
      }
      final first = main.sublist(0, added);
      final rest = main.sublist(added);
      final from = playingFromLabel(data.state.context);
      final restTitle = from ?? (added > 0 ? 'Then' : 'Next up');
      final cur = data.current;
      final dur = cur == null ? null : (durationOf(snap) ?? (cur.track.durationMs == null ? null : Duration(seconds: (cur.track.durationMs!.toInt() / 1000).round())));
      final gap = real(SereneSizes.gapGroup);
      final repeatLeft = ref.watch(repeatsLeftProvider).value;
      // Suggestions from the core, minus songs already in the queue; skipped when
      // the queue already shows its own radio group.
      final queued = {if (cur != null) cur.track.id, for (final e in up) e.track.id};
      final preview = suggested.isNotEmpty ? const <Track>[] : [for (final t in ref.watch(suggestedAfterQueueProvider).value ?? const <Track>[]) if (!queued.contains(t.id)) t];

      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (cur != null)
          SereneRise(
            child: Padding(
              padding: EdgeInsets.only(top: gap),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: real(SereneSizes.queueNowCover)),
                child: Row(children: [
                  CoverArt(image: coverImageFor(cur.track), cover: coverPaintFor(cur.track), size: real(SereneSizes.queueNowCover), ring: real(3)),
                  SizedBox(width: real(SereneSizes.gapGroup)),
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Now playing', style: SereneType.meta),
                      Text(cur.track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(fontWeight: FontWeight.w700, color: SereneColors.amber)),
                      Text('${cur.track.artistDisplay} · ${sereneDuration(snap.position)}${dur == null ? '' : ' / ${sereneDuration(dur)}'}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.tabular),
                    ]),
                  ),
                  SizedBox(width: real(SereneSizes.gapInside)),
                  PIcon(PIcons.bars, size: real(SereneSizes.iconButtonGlyph), color: SereneColors.amber),
                ]),
              ),
            ),
          ),
        SizedBox(height: gap),
        Wrap(spacing: real(SereneSizes.gapInside), runSpacing: real(SereneSizes.gapInside), children: [
          ModeToggle(
            semanticLabel: 'Shuffle',
            icon: PIcons.shuffle,
            on: shuffle,
            onTap: () => _change(context, ref, () => backend.setShuffle(!shuffle)),
          ),
          // Off, then all, then one, then off again.
          // Tap cycles off, all, one. Long-press asks how many times to repeat this song.
          GestureDetector(
            onLongPress: cur == null
                ? null
                : () {
                    SereneHaptics.confirm();
                    _pickRepeatCount();
                  },
            child: ModeToggle(
              semanticLabel: switch (repeat) { RepeatMode.all => 'Repeat all', RepeatMode.one => 'Repeat one', _ => 'Repeat' },
              icon: PIcons.repeatChip,
              inside: repeatLeft != null ? '$repeatLeft' : (repeat == RepeatMode.one ? '1' : null),
              insideNumber: true,
              glyphScale: 1.3,
              on: repeat != RepeatMode.off || repeatLeft != null,
              onTap: () => _change(context, ref, () => backend.setRepeat(switch (repeat) { RepeatMode.off => RepeatMode.all, RepeatMode.all => RepeatMode.one, _ => RepeatMode.off })),
            ),
          ),
          ModeToggle(
            semanticLabel: 'Sleep',
            icon: PIcons.moon,
            on: sleep.active || sleepSongs != null,
            onTap: () => showSereneSheet<void>(context, builder: (_) => const SleepSheet()),
          ),
        ]),
        if (hasUpcoming) ...[
          SizedBox(height: real(SereneSizes.gapInside)),
          Wrap(spacing: real(SereneSizes.gapInside), runSpacing: real(SereneSizes.gapInside), children: [
            SecondaryButton(
              label: 'Save as playlist',
              small: true,
              onPressed: () => showAddToPlaylist(context, ref, [
                if (data.current != null) data.current!.track.id,
                for (final e in data.upcoming) e.track.id,
              ]),
            ),
            SecondaryButton(
              label: 'Clear',
              small: true,
              outlined: true,
              onPressed: () => _change(context, ref, backend.clearUpcoming),
            ),
          ]),
        ],
        if (up.isEmpty && preview.isEmpty)
          Padding(padding: EdgeInsets.symmetric(vertical: real(SereneSizes.gapSectionTop * 2)), child: Center(child: Text('Nothing coming up', style: SereneType.meta)))
        else ...[
          if (first.isNotEmpty) ...[
            _Header('Next up', right: 'Added by you'),
            UpcomingList(entries: first, positions: at, hidden: _hidden, onRemove: _remove),
          ],
          if (rest.isNotEmpty) ...[
            _Header(restTitle),
            UpcomingList(entries: rest, positions: at, hidden: _hidden, onRemove: _remove),
          ],
          if (suggested.isNotEmpty) ...[
            _Header('Suggested', faint: true),
            UpcomingList(entries: suggested, positions: at, dim: true, hidden: _hidden, onRemove: _remove),
          ],
          if (preview.isNotEmpty) ...[
            _Header('Suggested', faint: true),
            for (final t in preview)
              Opacity(
                key: ValueKey('suggested-${t.id}'),
                opacity: 0.6,
                child: _Row(
                  track: t,
                  onTap: () => _addSuggested(t),
                  onTouchDown: () => _backend.prepareTrack(t.id),
                  handle: Padding(
                    padding: EdgeInsets.only(left: real(SereneSizes.rowGap)),
                    child: PIcon(PIcons.plus, size: real(SereneSizes.iconButtonGlyph), color: SereneColors.ink3),
                  ),
                ),
              ),
          ],
        ],
      ]);
    }

    return SereneScaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Queue', onBack: () => Navigator.of(context).maybePop()),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, SereneScaffold.chromeRoom),
            child: body,
          ),
        ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, {this.right, this.faint = false});
  final String title;
  final String? right;
  final bool faint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapSectionTop), bottom: SereneFit.realDp(context, SereneSizes.gapSectionBottom)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: faint ? SereneType.meta.copyWith(color: SereneColors.ink3) : SereneType.section)),
          if (right != null) Text(right!, style: SereneType.meta),
        ]),
      );
}

class UpcomingList extends ConsumerStatefulWidget {
  const UpcomingList({super.key, required this.entries, required this.positions, this.dim = false, this.hidden = const {}, this.onRemove});
  final List<QueueEntry> entries;

  /// Uids to leave out (swiped away, waiting for the undo message to end).
  final Set<String> hidden;

  /// A row was swiped away. When null the row is removed from the core at once.
  final void Function(QueueEntry entry)? onRemove;

  /// Queue index of every upcoming song by uid (hidden ones included).
  final Map<String, int> positions;

  /// Dim the rows (smart-radio suggestions).
  final bool dim;

  @override
  ConsumerState<UpcomingList> createState() => _UpcomingListState();
}

class _UpcomingListState extends ConsumerState<UpcomingList> {
  // Swiped-away rows are dropped from the list at once, so a rebuild never
  // brings a dismissed row back into the tree.
  late List<QueueEntry> _items = _visible();

  List<QueueEntry> _visible() => [for (final e in widget.entries) if (!widget.hidden.contains(e.uid)) e];

  @override
  void didUpdateWidget(UpcomingList old) {
    super.didUpdateWidget(old);
    if (!identical(old.entries, widget.entries) || !identical(old.hidden, widget.hidden)) _items = _visible();
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.read(playingBackendProvider);
    double real(double v) => SereneFit.realDp(context, v);
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _items.length,
      proxyDecorator: (child, _, _) => Material(color: SereneColors.transparent, child: child),
      onReorderStart: (_) => SereneHaptics.dragStart(),
      onReorderItem: (from, to) async {
        if (to == from) return;
        final e = _items.removeAt(from);
        setState(() => _items.insert(to, e));
        // Hidden rows are still in the core's queue, so place the song right
        // after the one now above it, counted in the full list.
        final others = [for (final x in widget.entries) if (x.uid != e.uid) x.uid];
        final at = widget.positions;
        final int target;
        if (to == 0) {
          target = at[others.first] ?? 0;
        } else {
          final p = at[_items[to - 1].uid] ?? 0;
          target = (at[e.uid] ?? 0) < p ? p : p + 1;
        }
        await _change(context, ref, () => backend.moveInQueue(e.uid, target));
      },
      itemBuilder: (_, i) {
        final e = _items[i];
        return Dismissible(
          key: ValueKey(e.uid),
          direction: DismissDirection.endToStart,
          dismissThresholds: const {DismissDirection.endToStart: 0.4},
          background: Container(alignment: Alignment.centerRight, padding: EdgeInsets.only(right: real(SereneSizes.gapGroup)), child: PIcon(PIcons.remove, size: real(SereneSizes.iconButtonGlyph), color: SereneColors.ink2)),
          onUpdate: (d) {
            if (d.reached && !d.previousReached) SereneHaptics.tick();
          },
          onDismissed: (_) async {
            setState(() => _items.removeWhere((x) => x.uid == e.uid));
            final cb = widget.onRemove;
            if (cb != null) {
              cb(e);
              return;
            }
            await _change(context, ref, () => backend.removeFromQueue(e.uid));
          },
          // The first rows come in one after another, once, on first show.
          child: SereneRise(
            delay: SereneStagger.delayFor(i),
            child: Opacity(
              opacity: widget.dim ? 0.6 : 1,
              child: _Row(
                track: e.track,
                onTap: () {
                  final at = widget.positions[e.uid];
                  if (at != null) _change(context, ref, () => backend.skipTo(at));
                },
                // Long-press (not a trailing button) keeps the row as drawn on board 03.
                onLongPress: () => showAddToPlaylist(context, ref, [e.track.id]),
                handle: ReorderableDragStartListener(
                  index: i,
                  child: Container(
                    width: real(SereneSizes.iconButton),
                    constraints: BoxConstraints(minHeight: real(SereneSizes.rowH)),
                    color: SereneColors.transparent,
                    alignment: Alignment.centerRight,
                    child: PIcon(PIcons.handle, size: real(SereneSizes.iconButtonGlyph), color: SereneColors.ink3),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A compact row: 72 dp at least, with a bigger cover and the handle on the right.
class _Row extends StatelessWidget {
  const _Row({required this.track, required this.handle, this.onLongPress, this.onTap, this.onTouchDown});
  final Track track;

  /// A finger came down on the row (before the tap is finished).
  final VoidCallback? onTouchDown;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;
  final Widget handle;

  @override
  Widget build(BuildContext context) {
    final t = track;
    double real(double v) => SereneFit.realDp(context, v);
    final row = SerenePressable(
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: '${t.title}, ${t.artistDisplay}',
      button: onTap != null,
      scale: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: real(SereneSizes.rowH)),
        child: Row(children: [
          CoverArt(image: coverImageFor(t), cover: coverPaintFor(t), size: real(SereneSizes.rowCover)),
          SizedBox(width: real(SereneSizes.rowGap)),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
              Text(t.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
            ]),
          ),
          handle,
        ]),
      ),
    );
    if (onTouchDown == null) return row;
    return Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => onTouchDown!(), child: row);
  }
}

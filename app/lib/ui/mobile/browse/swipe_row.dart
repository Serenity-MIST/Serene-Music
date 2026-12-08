/// Swipe a song row (plan #15): right adds it to the queue, left likes or
/// unlikes it. The row always springs back; the background shows what the
/// swipe did. Not used where rows are reorderable (Edit playlist).
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import 'actions.dart';
import 'nav.dart';
import 'providers.dart';
import 'selection/selection.dart';
import 'selection/selection_tray.dart' show SelectTick;

/// How far across the row the swipe has to go before it counts (plan #119).
const double swipeTrigger = 0.4;

class SwipeSongRow extends ConsumerStatefulWidget {
  const SwipeSongRow({super.key, required this.track, required this.child});
  final Track track;
  final Widget child;

  @override
  ConsumerState<SwipeSongRow> createState() => _SwipeSongRowState();
}

class _SwipeSongRowState extends ConsumerState<SwipeSongRow> {
  /// How far across the row the finger is (0 to 1), for the icon behind it.
  final _progress = ValueNotifier<double>(0);

  Track get track => widget.track;

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  Future<void> _queue(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(browseDataProvider).addToQueue([track.id]);
      SereneHaptics.confirm();
      if (context.mounted) {
        showSereneMessage(context, 'Added ${track.title} to the queue');
      }
    } catch (_) {
      SereneHaptics.reject();
      if (context.mounted) {
        showSereneMessage(context, "Couldn't add ${track.title} to the queue.");
      }
    }
  }

  Future<void> _like(BuildContext context, WidgetRef ref, bool liked) async {
    try {
      await toggleLike(ref, track, !liked);
      if (!liked) SereneHaptics.confirm();
      if (!context.mounted) return;
      if (liked) {
        showSereneMessage(context, 'Removed ${track.title} from Liked Songs');
      } else {
        showSereneMessage(
          context,
          'Added ${track.title} to Liked Songs',
          action: 'View',
          onAction: () => openLiked(context),
        );
      }
    } catch (_) {
      SereneHaptics.reject();
      if (context.mounted) {
        showSereneMessage(
          context,
          "Couldn't ${liked ? 'unlike' : 'like'} ${track.title}.",
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Select mode (plan #22): no swipe; a tap picks or drops the song, with a tick on the right.
    final selecting = ref.watch(selectingProvider);
    if (selecting) {
      final picked = ref.watch(
        selectionProvider.select((s) => s.contains(track.id)),
      );
      void toggle() => ref.read(selectionProvider.notifier).toggle(track.id);
      return SongSelectScope(
        track: track,
        child: Stack(
          children: [
            if (picked)
              const Positioned.fill(
                child: ColoredBox(color: SereneColors.amberFaint),
              ),
            Padding(
              padding: EdgeInsets.only(right: dp(70)),
              child: AbsorbPointer(child: widget.child),
            ),
            Positioned.fill(
              child: SerenePressable(
                onTap: toggle,
                onLongPress: toggle,
                shape: const RoundedRectangleBorder(),
                scale: false,
                button: false,
                pressedColor: SereneColors.transparent,
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: Center(
                child: IgnorePointer(child: SelectTick(picked: picked)),
              ),
            ),
          ],
        ),
      );
    }
    final liked =
        ref.watch(likedIdsProvider).value?.contains(track.id) ?? false;
    return SongSelectScope(
      track: track,
      child: Dismissible(
        key: ValueKey('swipe-${track.id}'),
        dismissThresholds: const {
          DismissDirection.startToEnd: swipeTrigger,
          DismissDirection.endToStart: swipeTrigger,
        },
        background: _SwipeBackground(
          progress: _progress,
          icon: SereneIcons.queueAdd,
          label: 'Add to queue',
          left: true,
          amber: true,
        ),
        secondaryBackground: _SwipeBackground(
          progress: _progress,
          icon: liked ? SereneIcons.heartFilled : SereneIcons.heart,
          label: liked ? 'Unlike' : 'Like',
          left: false,
        ),
        onUpdate: (d) {
          _progress.value = d.progress;
          // One tick, right as the swipe passes the trigger.
          if (d.reached && !d.previousReached) SereneHaptics.tick();
        },
        confirmDismiss: (direction) async {
          if (direction == DismissDirection.startToEnd) {
            await _queue(context, ref);
          } else {
            await _like(context, ref, liked);
          }
          return false; // the row stays
        },
        child: widget.child,
      ),
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.progress,
    required this.icon,
    required this.label,
    required this.left,
    this.amber = false,
  });
  final ValueListenable<double> progress;
  final SereneIconData icon;
  final String label;
  final bool left;
  final bool amber;
  @override
  Widget build(BuildContext context) {
    final color = amber ? SereneColors.amber : SereneColors.ink;
    return Container(
      color: amber ? SereneColors.amberFaint : SereneColors.fill,
      padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      alignment: left ? Alignment.centerLeft : Alignment.centerRight,
      child: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (context, p, _) {
          // The icon grows from 60% to full size as the finger reaches the trigger, and
          // colours in once it is past it.
          final reach = (p / swipeTrigger).clamp(0.0, 1.0);
          final past = p >= swipeTrigger;
          return ClipRect(
            child: OverflowBox(
              maxWidth: double.infinity,
              alignment: left ? Alignment.centerLeft : Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Transform.scale(
                    scale: 0.6 + 0.4 * SereneMotion.enter.transform(reach),
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: past ? color : SereneColors.ink3),
                      duration: SereneMotion.short,
                      curve: SereneMotion.enter,
                      builder: (_, c, _) =>
                          SereneIcon(icon, size: dp(52), color: c ?? color),
                    ),
                  ),
                  SizedBox(width: dp(16)),
                  Text(label, style: SereneType.meta.copyWith(color: color)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

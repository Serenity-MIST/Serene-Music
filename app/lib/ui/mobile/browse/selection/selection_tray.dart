/// The tray that floats at the bottom of a page while songs are picked:
/// "N selected", Add to playlist, Add to queue and Clear. Pages place it
/// inside their own frame, so it sits above the mini player and nav.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../design/design.dart';
import '../actions.dart';
import '../providers.dart';
import 'selection.dart';

class SelectionTray extends ConsumerWidget {
  const SelectionTray({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = ref.watch(selectionProvider);
    if (ids.isEmpty) return const SizedBox.shrink();
    final buttonH = kDialogButtonHeight / SereneFit.scaleOf(context); // 56 real dp
    final clear = ref.read(selectionProvider.notifier).clear;

    Future<void> queue() async {
      final picked = List<String>.of(ids);
      try {
        await ref.read(browseDataProvider).addToQueue(picked);
        clear();
        if (context.mounted) {
          SereneHaptics.confirm();
          showSereneMessage(context, 'Added ${sereneCount(picked.length, 'song')} to the queue');
        }
      } catch (_) {
        if (context.mounted) showSereneMessage(context, "Couldn't add them to the queue.");
      }
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(20)),
      child: Material(
        key: const Key('selectionTray'),
        color: SereneColors.sheet,
        borderRadius: BorderRadius.circular(dp(48)),
        child: Padding(
          padding: EdgeInsets.all(dp(24)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: dp(12)),
                      child: Text('${ids.length} selected', style: SereneType.row),
                    ),
                  ),
                  SecondaryButton(label: 'Clear', height: buttonH, onPressed: clear),
                ],
              ),
              SizedBox(height: dp(20)),
              Row(
                children: [
                  Expanded(
                    child: PrimaryButton(
                      label: 'Add to playlist',
                      expand: true,
                      height: buttonH,
                      onPressed: () => showAddToPlaylist(context, ref, List<String>.of(ids)),
                    ),
                  ),
                  SizedBox(width: dp(16)),
                  Expanded(
                    child: SecondaryButton(label: 'Add to queue', expand: true, outlined: true, height: buttonH, onPressed: queue),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The round tick on a picked row (an empty ring while select mode is on and it is not picked).
class SelectTick extends StatelessWidget {
  const SelectTick({super.key, required this.picked});
  final bool picked;
  @override
  Widget build(BuildContext context) {
    final size = dp(44);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: picked ? SereneColors.amber : SereneColors.transparent,
        border: picked ? null : Border.all(color: SereneColors.ink3, width: dp(3)),
      ),
      child: picked ? Center(child: SereneIcon(SereneIcons.check, size: dp(28), color: SereneColors.ground)) : null,
    );
  }
}

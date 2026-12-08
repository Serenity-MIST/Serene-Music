/// Rate a song 1 to 5 stars in a centred dialog.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show Track;
import '../../../../design/design.dart';
import '../actions.dart';
import 'home_extras.dart';

Future<void> showRatingDialog(BuildContext context, WidgetRef ref, Track t) async {
  final backend = ref.read(homeExtrasBackendProvider);
  int? current;
  try {
    current = await ref.read(trackRatingProvider(t.id).future);
  } catch (_) {/* start with no stars */}
  if (!context.mounted) return;
  final picked = await showSereneDialog<_Pick>(
    context,
    semanticLabel: 'Rate ${t.title}',
    builder: (ctx) => SereneDialogScaffold(
      title: 'Rate this song',
      subtitle: t.title,
      actions: [
        if (current != null) SereneDialogAction('Clear rating', () => Navigator.of(ctx).pop(const _Pick(null)), kind: SereneDialogActionKind.secondary),
      ],
      child: _Stars(current: current, onPick: (n) => Navigator.of(ctx).pop(_Pick(n))),
    ),
  );
  if (picked == null) return;
  try {
    await backend.setRating(t.id, picked.stars);
    ref.invalidate(trackRatingProvider(t.id));
    if (context.mounted) showToast(context, picked.stars == null ? 'Rating cleared' : 'Rated ${picked.stars} ${picked.stars == 1 ? 'star' : 'stars'}');
  } catch (e) {
    if (context.mounted) showToast(context, errorText(e, 'That did not work.'));
  }
}

class _Pick {
  const _Pick(this.stars);
  final int? stars;
}

class _Stars extends StatelessWidget {
  const _Stars({required this.current, required this.onPick});
  final int? current;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final box = SereneFit.realDp(context, 56);
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (var n = 1; n <= 5; n++)
        Semantics(
          button: true,
          selected: (current ?? 0) >= n,
          label: '$n ${n == 1 ? 'star' : 'stars'}',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onPick(n),
            child: SizedBox(
              width: box,
              height: box,
              child: Center(child: SereneIcon(SereneIcons.star, size: box * 0.8, color: (current ?? 0) >= n ? SereneColors.amber : SereneColors.ink3)),
            ),
          ),
        ),
    ]);
  }
}

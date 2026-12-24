/// Snooze a song for 30 days, and the "Snoozed songs" page that lists them.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../async_view.dart' show PageLoading;
import '../../../../core/bridge/bridge.dart' show SnoozedTrack;
import '../../../../design/design.dart';
import '../actions.dart';
import '../helpers.dart';
import '../nav.dart';
import 'home_extras.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "8 Jan 2027".
String snoozeDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// Snoozes [trackId] for 30 days, then shows "Snoozed until (date) · Undo".
Future<void> snoozeSong(BuildContext context, WidgetRef ref, String trackId, {DateTime Function()? now}) async {
  final backend = ref.read(homeExtrasBackendProvider);
  try {
    await backend.snooze(trackId, 30);
  } catch (e) {
    if (context.mounted) showToast(context, errorText(e, 'That did not work.'));
    return;
  }
  ref.invalidate(snoozedTracksProvider);
  final until = (now?.call() ?? DateTime.now()).add(const Duration(days: 30));
  if (!context.mounted) return;
  showSereneMessage(
    context,
    'Snoozed until ${snoozeDate(until)}',
    action: 'Undo',
    onAction: () async {
      try {
        await backend.unsnooze(trackId);
      } catch (_) {/* it ends on its own */}
      ref.invalidate(snoozedTracksProvider);
    },
  );
}

/// Brings a snoozed song back now.
Future<void> unsnoozeSong(BuildContext context, WidgetRef ref, String trackId) async {
  try {
    await ref.read(homeExtrasBackendProvider).unsnooze(trackId);
    ref.invalidate(snoozedTracksProvider);
  } catch (e) {
    if (context.mounted) showToast(context, errorText(e, 'That did not work.'));
  }
}

void openSnoozedSongs(BuildContext context) => pushBrowse(context, const SnoozedSongsPage());

class SnoozedSongsPage extends ConsumerWidget {
  const SnoozedSongsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snoozed = ref.watch(snoozedTracksProvider);
    return SereneScaffold(
      tint: SereneColors.ground,
      body: Column(children: [
        SizedBox(height: dp(30)),
        PageHeader(title: 'Snoozed songs', onBack: () => Navigator.of(context).maybePop()),
        Expanded(
          child: snoozed.when(
            skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
            data: (list) => list.isEmpty
                ? const EmptyState(title: 'Nothing snoozed', message: 'Songs you snooze rest for 30 days, then come back on their own.')
                : ListView(
                    padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(24), SereneSpace.gutter, dp(120)),
                    children: [for (final s in list) _SnoozedRow(item: s)],
                  ),
            loading: () => const PageLoading(),
            error: (e, _) => ErrorState(title: "Couldn't load snoozed songs", message: errorText(e, 'Try again in a moment.'), onRetry: () => ref.invalidate(snoozedTracksProvider)),
          ),
        ),
      ]),
    );
  }
}

class _SnoozedRow extends ConsumerWidget {
  const _SnoozedRow({required this.item});
  final SnoozedTrack item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = item.track;
    final until = snoozeDate(DateTime.fromMillisecondsSinceEpoch(item.untilMs.toInt()));
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: SereneFit.realDp(context, 72)),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 6)),
        child: Row(children: [
          CoverArt(image: imageFor(t.artworkUrl), gradient: coverFor(t.artworkUrl, t.id), size: SereneFit.realDp(context, 56)),
          SizedBox(width: SereneFit.realDp(context, 12)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
              Text('${t.artistDisplay} · until $until', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
            ]),
          ),
          SizedBox(width: SereneFit.realDp(context, 12)),
          SereneTag('Unsnooze', tone: TagTone.outline, onTap: () => unsnoozeSong(context, ref, t.id)),
        ]),
      ),
    );
  }
}

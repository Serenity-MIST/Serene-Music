/// How well playback did, day by day, and what last night's check did.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../you/you_common.dart' show plainError;
import 'backend.dart';
import 'common.dart';

String startText(int ms) => ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';

String dayLine(api.DayScore d) => [
  '${d.starts} ${d.starts == 1 ? 'song' : 'songs'} started',
  if (d.starts > 0) 'usually in ${startText(d.typicalStartMs.toInt())}',
  d.stops == 0 ? 'never stopped by itself' : 'stopped by itself ${d.stops} ${d.stops == 1 ? 'time' : 'times'}',
].join(' · ');

String nightLine(api.NightlyReport r) => [
  'Saved ${r.saved} ${r.saved == 1 ? 'song' : 'songs'} for the day',
  'checked ${r.checked}',
  'fixed ${r.repaired}',
].join(', ');

class ScorePage extends ConsumerWidget {
  const ScorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scores = ref.watch(playbackScoresProvider);
    final night = ref.watch(lastNightlyProvider).value;
    return MomentPage(title: 'Playback score', children: [
      const Note('100 means every song started fast and the music never stopped by itself.', top: 0),
      scores.when(
        skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
        loading: () => const SkeletonRow(),
        error: (e, _) => ErrorState(title: "Couldn't load the score", message: plainError(e), onRetry: () => ref.invalidate(playbackScoresProvider)),
        data: (list) => list.isEmpty
            ? const Note('Nothing yet. Play some music first.', top: 24)
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final d in list)
                  Padding(
                    padding: EdgeInsets.only(top: dp(30)),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 56, child: Text('${d.score}', style: SereneType.section)),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(d.day, style: SereneType.row),
                          Text(dayLine(d), style: SereneType.meta),
                        ]),
                      ),
                    ]),
                  ),
              ]),
      ),
      const Heading(isPc ? 'Last check of your music' : "Last night's check"),
      if (night == null)
        const Note(isPc ? 'Not run yet. Turn on “Look after my music” in Settings, Library.' : 'Not run yet. It runs at night on Wi-Fi while the $deviceWord charges.', top: 0)
      else ...[
        Text(nightLine(night), style: SereneType.row),
        if (night.stillBroken.isNotEmpty) ...[
          const Note('No source has these any more:', top: 24),
          for (final s in night.stillBroken) Text(s, style: SereneType.meta),
        ],
      ],
    ]);
  }
}

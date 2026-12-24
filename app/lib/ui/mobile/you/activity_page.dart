import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'stats_widgets.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Profile > My activity: a short look at who you played most this month.
class ActivityPage extends ConsumerWidget {
  const ActivityPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(statsProvider(api.StatsPeriodKind.thisMonth));
    return SereneScaffold(
      tint: SereneColors.tint,
      body: Column(children: [
        SizedBox(height: dp(30)),
        PageHeader(title: 'My activity', onBack: () => Navigator.of(context).maybePop()),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(28), SereneSpace.gutter, dp(24)),
            children: [
              Text('Top artists this month', style: SereneType.section),
              SizedBox(height: pageGap(12)),
              SereneLoading.flag(
                loading: stats.isLoading && !stats.hasValue,
                builder: (context) {
                  if (stats.hasError) {
                    return ErrorState(title: 'Could not load this', message: plainError(stats.error!), onRetry: () => ref.invalidate(statsProvider(api.StatsPeriodKind.thisMonth)));
                  }
                  final artists = stats.value?.topArtists ?? const <api.TopArtist>[];
                  if (artists.isEmpty) {
                    return const SereneEmptyState(message: 'Nothing played this month yet. Play something and it shows up.');
                  }
                  return Column(children: [
                    for (final a in artists.take(5))
                      StatRow(
                        rank: a.rank,
                        title: a.artist.name,
                        cover: statCover(a.artist.artworkUrl, id: a.artist.id),
                        trailing: sereneCount(a.plays, 'play'),
                      ),
                  ]);
                },
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

/// The top of Home: the one big Play button with what it will play now, the
/// mix for this moment, and the ways into "For you now" and Ask Serene. It
/// shows nothing at all until the core has something to offer.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/design.dart';
import '../ask/ask_entry.dart';
import '../browse/nav.dart' show pushBrowse;
import 'backend.dart';
import 'common.dart';
import 'for_you_page.dart';

class HomeMoments extends ConsumerWidget {
  const HomeMoments({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final set = ref.watch(justPlayProvider).value;
    if (set == null || set.tracks.isEmpty) return const SizedBox.shrink();
    final moment = ref.watch(currentMomentProvider).value;
    final first = set.tracks.first;
    final line = set.subtitle.isNotEmpty ? set.subtitle : set.title;
    return Padding(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PressableSurface(
          key: const Key('homeJustPlay'),
          onTap: () => playSet(context, ref, set.tracks, contextId: 'moment:just_play', title: set.title),
          button: true,
          semanticLabel: 'Play now. $line. Starts with ${first.title} by ${first.artistDisplay}',
          color: SereneColors.surface,
          padding: EdgeInsets.all(dp(30)),
          child: Row(children: [
            Container(
              width: dp(170),
              height: dp(170),
              alignment: Alignment.center,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.ink),
              child: SereneIcon(SereneIcons.play, size: dp(72), color: SereneColors.ground),
            ),
            SizedBox(width: dp(36)),
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Play', style: SereneType.section),
                Text(line, style: SereneType.meta),
                Text('${first.title} · ${first.artistDisplay}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
              ]),
            ),
          ]),
        ),
        if (moment != null && moment.$2.tracks.isNotEmpty) ...[
          SizedBox(height: dp(20)),
          NavRow(
            key: const Key('homeMoment'),
            icon: SereneIcons.radioWaves,
            title: moment.$2.title,
            subtitle: moment.$2.subtitle.isEmpty ? setLine(moment.$2) : moment.$2.subtitle,
            chevron: false,
            trailing: SereneIcon(SereneIcons.play, size: dp(48), color: SereneColors.ink2),
            onTap: () => playSet(context, ref, moment.$2.tracks, contextId: 'moment:${moment.$1.name}', title: moment.$2.title),
          ),
        ],
        SizedBox(height: dp(20)),
        Chips(children: [
          SereneChip(key: const Key('homeForYou'), label: 'For you now', onTap: () => pushBrowse(context, const ForYouPage())),
          const AskSereneEntry(),
        ]),
      ]),
    );
  }
}

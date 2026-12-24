/// "Explain" on the lyrics: the language, what the song is about, then line by
/// line with a translation.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/providers.dart';
import '../moments/common.dart';
import '../you/you_common.dart' show pushYou, plainError;
import 'ai_backend.dart';
import 'ai_settings_page.dart';

class ExplainLyricsPage extends ConsumerWidget {
  const ExplainLyricsPage({super.key, required this.track});
  final api.Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final explained = ref.watch(lyricsExplainedProvider(track.id));
    final offline = ref.watch(isOfflineProvider);
    return MomentPage(
      title: 'Explain',
      children: [
        Text('${track.title} · ${track.artistDisplay}', style: SereneType.meta),
        const Note('Written by AI. It may not be perfect.'),
        explained.when(
          skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
          skipLoadingOnRefresh: false,
          loading: () => const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
          error: (e, _) => Column(children: [
            ErrorState(
              title: offline ? "You're offline" : "Couldn't explain this song",
              message: offline ? 'Explaining needs the internet.' : plainError(e),
              onRetry: () => ref.invalidate(lyricsExplainedProvider(track.id)),
            ),
            SereneTextButton('AI keys', onPressed: () => pushYou<void>(context, const AiSettingsPage())),
          ]),
          data: (x) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Heading('Language'),
            Text(x.language, style: SereneType.row),
            const Heading("What it's about"),
            Text(x.about, style: SereneType.row),
            const Heading('Line by line'),
            for (final l in x.lines)
              Padding(
                padding: EdgeInsets.only(bottom: dp(36)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.line, style: SereneType.meta),
                  if (l.translation.trim().isNotEmpty) Text(l.translation, style: SereneType.row),
                  if (l.note != null && l.note!.isNotEmpty) Text(l.note!, style: SereneType.meta.copyWith(color: SereneColors.ink3)),
                ]),
              ),
            if (x.answeredBy.isNotEmpty) Note('Answered by ${x.answeredBy}'),
          ]),
        ),
      ],
    );
  }
}

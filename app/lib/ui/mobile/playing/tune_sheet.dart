/// "Change what's next" on Now Playing: why this song, less like it, steer the
/// coming songs, and starting at 0:00.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../ask/ask_page.dart';
import '../moments/backend.dart';
import '../moments/common.dart';
import '../moments/core_hooks.dart';
import '../you/you_common.dart' show pushYou, plainError;
import 'playing_backend.dart';

const _steers = [
  (api.SteerKind.calmer, 'Calmer'),
  (api.SteerKind.livelier, 'Livelier'),
  (api.SteerKind.moreLikeThis, 'More like this'),
  (api.SteerKind.somethingElse, 'Something else'),
  (api.SteerKind.notThisArtist, 'No more of this artist today'),
  (api.SteerKind.onlyNew, "Only songs I haven't heard"),
];

final _whyProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, id) => ref.watch(momentsBackendProvider).whySuggested(id),
  retry: (_, _) => null,
);

class TuneSheet extends ConsumerStatefulWidget {
  const TuneSheet({super.key, required this.track, required this.page});
  final api.Track track;

  /// The page under the sheet: messages and new pages show there.
  final BuildContext page;
  @override
  ConsumerState<TuneSheet> createState() => _TuneSheetState();
}

class _TuneSheetState extends ConsumerState<TuneSheet> {
  bool _busy = false;

  /// Runs [job], closes the sheet and shows its line.
  Future<void> _do(Future<String> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    String line;
    try {
      line = await job();
    } catch (e) {
      line = plainError(e);
    }
    if (mounted) Navigator.of(context).pop();
    if (widget.page.mounted) showSereneMessage(widget.page, line);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final m = ref.read(momentsBackendProvider);
    final why = ref.watch(_whyProvider(t.id));
    final always = ref.watch(playsFullProvider(t.id)).value ?? false;
    final startedLater = ref.watch(goodPartProvider(t.id)).value != null;
    return SheetScaffold(
      title: "Change what's next",
      scrollable: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Why this song?', style: SereneType.row),
        Note(why.isLoading ? 'Looking…' : (why.value ?? 'You chose it, or it came with the list you are playing.'), top: 6),
        SizedBox(height: dp(20)),
        Chips(children: [
          for (final (kind, label) in _steers) SereneChip(key: Key('steer:${kind.name}'), label: label, onTap: _busy ? null : () => _do(() => m.steer(kind))),
        ]),
        SizedBox(height: dp(30)),
        SecondaryButton(
          key: const Key('suggestLess'),
          label: 'Suggest less like this',
          expand: true,
          onPressed: _busy
              ? null
              : () => _do(() async {
                  await m.suggestLess(t.id);
                  return "You'll get less like this.";
                }),
        ),
        if (startedLater) ...[
          SizedBox(height: dp(16)),
          SecondaryButton(
            key: const Key('playFull'),
            label: 'Play the full song',
            expand: true,
            onPressed: _busy
                ? null
                : () => _do(() async {
                    final full = ref.read(fullSongProvider);
                    await (full?.playFullSong() ?? ref.read(playingBackendProvider).seek(Duration.zero));
                    return 'Playing from the start.';
                  }),
          ),
          SizedBox(height: dp(16)),
          SecondaryButton(
            key: const Key('alwaysFull'),
            label: 'Always play this one in full',
            expand: true,
            onPressed: _busy
                ? null
                : () => _do(() async {
                    await m.alwaysPlayFull(t.id, true);
                    ref.invalidate(playsFullProvider(t.id));
                    ref.invalidate(goodPartProvider(t.id));
                    return 'This song now always starts at 0:00.';
                  }),
          ),
        ],
        if (always) ...[
          SizedBox(height: dp(16)),
          SecondaryButton(
            key: const Key('stopFull'),
            label: 'Stop always playing it in full',
            expand: true,
            onPressed: _busy
                ? null
                : () => _do(() async {
                    await m.alwaysPlayFull(t.id, false);
                    ref.invalidate(playsFullProvider(t.id));
                    ref.invalidate(goodPartProvider(t.id));
                    return 'This song can start at its good part again.';
                  }),
          ),
        ],
        SizedBox(height: dp(16)),
        SecondaryButton(
          key: const Key('tuneAsk'),
          label: 'Ask in your own words',
          expand: true,
          onPressed: () {
            Navigator.of(context).pop();
            pushYou<void>(widget.page, const AskPage());
          },
        ),
      ]),
    );
  }
}

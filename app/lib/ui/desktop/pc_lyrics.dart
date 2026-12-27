/// Lyrics that follow the song. Click a line to go there.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../core/player/player_providers.dart';
import '../../core/player/player_types.dart' show PlayerSnapshot;
import '../../design/design.dart';
import '../mobile/playing/lyrics_prefs.dart';
import '../mobile/playing/playing_backend.dart';
import '../../design/desktop/pc_kit.dart';

/// Which timed line is being sung. Says something only when the line changes.
final pcLyricLineProvider = StreamProvider.autoDispose.family<int?, String>((ref, trackId) {
  final lyrics = ref.watch(lyricsProvider(trackId)).value;
  if (lyrics == null || lyrics.synced.isEmpty) return const Stream.empty();
  final offset = ref.watch(lyricsOffsetProvider(trackId));
  final backend = ref.watch(playingBackendProvider);
  int? line(PlayerSnapshot s) => backend.lyricsLineAt(lyrics, lyricsClock(s.position, offset));
  Stream<int?> follow() async* {
    final now = ref.read(playerSnapshotProvider).value;
    if (now != null) yield line(now);
    yield* ref.read(playerTicksProvider).map(line);
  }

  return follow().distinct();
});

class PcLyrics extends ConsumerWidget {
  const PcLyrics({super.key, required this.track, this.big = false});
  final Track? track;

  /// On Now Playing.
  final bool big;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track;
    Widget say(String text, {VoidCallback? again}) => Align(
      alignment: big ? Alignment.centerLeft : Alignment.topLeft,
      child: Padding(
        padding: EdgeInsets.all(px(20)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: big ? PcType.section.copyWith(color: SereneColors.ink2) : PcType.row.copyWith(color: SereneColors.ink2)),
            if (again != null) ...[SizedBox(height: px(14)), PcButton('Try again', onTap: again)],
          ],
        ),
      ),
    );
    if (t == null) return say('Play a song to see its lyrics.');
    return ref.watch(lyricsProvider(t.id)).when(
      skipLoadingOnReload: true,
      loading: () => say('Finding lyrics'),
      error: (_, _) => say('Couldn’t load the lyrics.', again: () => ref.invalidate(lyricsProvider(t.id))),
      data: (l) {
        if (l == null) return say('No lyrics for this song.');
        if (l.instrumental) return say('This one has no words.');
        if (l.synced.isNotEmpty) return _Synced(key: ValueKey(t.id), lyrics: l, big: big, trackId: t.id);
        final plain = l.plain?.trim() ?? '';
        if (plain.isEmpty) return say('No lyrics for this song.');
        return SingleChildScrollView(
          padding: EdgeInsets.all(px(20)),
          child: SelectableText(plain, style: (big ? PcType.section : PcType.row).copyWith(height: 1.6)),
        );
      },
    );
  }
}

class _Synced extends ConsumerStatefulWidget {
  const _Synced({super.key, required this.lyrics, required this.big, required this.trackId});
  final Lyrics lyrics;
  final bool big;
  final String trackId;
  @override
  ConsumerState<_Synced> createState() => _SyncedState();
}

class _SyncedState extends ConsumerState<_Synced> {
  final _scroll = PcScrollController();
  late final _keys = [for (final _ in widget.lyrics.synced) GlobalKey()];
  int? _shown;

  /// You scrolled: the lyrics wait a few seconds before they follow again.
  DateTime _hands = DateTime(0);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _follow(int i, {bool jump = false}) {
    if (DateTime.now().difference(_hands) < const Duration(seconds: 4)) return;
    final c = _keys[i].currentContext;
    if (c == null) return;
    final line = c.findRenderObject();
    if (line == null || !_scroll.hasClients) return;
    // This list alone: what the lyrics lie in (the panel) stays where it is.
    _scroll.position.ensureVisible(line, alignment: 0.35, duration: jump || MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 450), curve: Curves.easeInOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final offset = ref.watch(lyricsOffsetProvider(widget.trackId));
    final backend = ref.read(playingBackendProvider);
    final strong = ref.watch(lyricsHighContrastProvider);
    final now = ref.watch(pcLyricLineProvider(widget.trackId)).value;
    if (now != null && now != _shown && now < _keys.length) {
      final first = _shown == null;
      _shown = now;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _follow(now, jump: first);
      });
    }
    final style = (widget.big ? PcType.page.copyWith(fontSize: px(26), fontWeight: FontWeight.w700, height: 1.3) : PcType.rowStrong.copyWith(fontSize: px(15), height: 1.4));
    return Listener(
      onPointerSignal: (_) => _hands = DateTime.now(),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: !widget.big),
        child: SingleChildScrollView(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(px(8), widget.big ? px(120) : px(12), px(8), px(240)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, line) in widget.lyrics.synced.indexed)
              PcTap(
                key: _keys[i],
                onTap: line.text.trim().isEmpty ? null : () => backend.seek(Duration(milliseconds: (line.startMs.toInt() - offset).clamp(0, 1 << 40))),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(12), vertical: px(widget.big ? 8 : 5)),
                  child: Text(
                    line.text.trim().isEmpty ? ' ' : line.text,
                    style: style.copyWith(color: i == now ? SereneColors.on : (now != null && i < now) ? (strong ? SereneColors.ink80 : SereneColors.ink52) : (strong ? SereneColors.ink : SereneColors.ink80)),
                  ),
                ),
              ),
          ],
        ),
        ),
      ),
    );
  }
}

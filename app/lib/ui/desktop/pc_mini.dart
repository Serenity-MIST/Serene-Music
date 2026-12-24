/// The small player: the whole window shrinks to it and it stays above other
/// windows. It can show three lines of the lyrics.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart' show DragToMoveArea;

import '../../core/bridge/bridge.dart';
import '../../core/desktop/desktop_window.dart';
import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../../design/desktop/pc_kit.dart';
import '../mobile/browse/actions.dart' show toggleLike;
import '../mobile/browse/helpers.dart';
import '../mobile/browse/providers.dart' show likedIdsProvider;
import '../mobile/playing/covers.dart';
import '../mobile/playing/lyrics_prefs.dart';
import '../mobile/playing/playing_backend.dart';
import 'pc_icons.dart';

/// Real pixels.
const _plain = Size(400, 148), _withWords = Size(400, 220);

final _words = ValueNotifier<bool>(false);

void showPcMini() => unawaited(DesktopWindow.showMini(_words.value ? _withWords : _plain));
void hidePcMini() => unawaited(DesktopWindow.hideMini());

/// The line before, the one being sung, and the one after.
(String, String, String) linesAround(List<String> all, int? at) {
  String one(int i) => i < 0 || i >= all.length ? '' : all[i].trim();
  return at == null ? ('', '', one(0)) : (one(at - 1), one(at), one(at + 1));
}

class PcMini extends ConsumerStatefulWidget {
  const PcMini({super.key});
  @override
  ConsumerState<PcMini> createState() => _PcMiniState();
}

class _PcMiniState extends ConsumerState<PcMini> {
  bool _pinned = true, _over = false;

  void _setWords(bool on) {
    _words.value = on;
    showPcMini();
  }

  @override
  Widget build(BuildContext context) {
    final (t, playing) = ref.watch(playerSnapshotProvider.select((s) => (s.value?.track, s.value?.playing ?? false)));
    ref.watch(coverLookReadyProvider);
    final b = ref.read(playingBackendProvider);
    final liked = t != null && (ref.watch(likedIdsProvider).value?.contains(t.id) ?? false);
    Widget cover(double s) => t == null
        ? CoverArt(gradient: coverFor(null, 'serene'), size: px(s))
        : CoverArt(image: imageForSize(context, t.artworkUrl, px(s) * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: px(s));
    final names = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(t?.title ?? 'Nothing playing', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong),
        SizedBox(height: px(2)),
        Text(t?.artistDisplay ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta.copyWith(color: SereneColors.ink80)),
      ],
    );
    final play = PcIcon(playing ? SereneIcons.pause : SereneIcons.play, name: playing ? 'Pause' : 'Play', keys: 'Space', glyph: 20, color: SereneColors.ink, onTap: t == null ? null : b.playPause);
    final next = PcIcon(SereneIcons.skipNext, name: 'Next', color: SereneColors.ink, onTap: t == null ? null : b.next);
    return Material(
      color: PcColors.stage(t == null ? null : lookFor(t).tint),
      child: MouseRegion(
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = false),
        child: Stack(
          children: [
            const Positioned.fill(child: DragToMoveArea(child: SizedBox.expand())),
            ValueListenableBuilder<bool>(
              valueListenable: _words,
              builder: (context, words, _) {
                final tools = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PcIcon(SereneIcons.lyrics, name: words ? 'Hide the lyrics' : 'Show the lyrics', size: 28, glyph: 14, on: words, color: SereneColors.ink, onTap: () => _setWords(!words)),
                    PcIcon(_pinned ? SereneIcons.pinFilled : SereneIcons.pin, name: _pinned ? 'Stop staying on top' : 'Stay on top of other windows', size: 28, glyph: 14, on: _pinned, color: SereneColors.ink, onTap: () {
                      setState(() => _pinned = !_pinned);
                      unawaited(DesktopWindow.onTop(_pinned));
                    }),
                    PcIcon(PcIcons.full, name: 'Back to the full window', keys: 'Esc', size: 28, glyph: 14, color: SereneColors.ink, onTap: hidePcMini),
                  ],
                );
                if (words) {
                  return Padding(
                    padding: EdgeInsets.fromLTRB(px(16), px(12), px(12), px(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IgnorePointer(child: cover(36)),
                            SizedBox(width: px(10)),
                            Expanded(child: IgnorePointer(child: names)),
                            // Out of the way of the words until the mouse is here.
                            if (_over) tools,
                            play,
                            next,
                          ],
                        ),
                        SizedBox(height: px(10)),
                        Expanded(child: IgnorePointer(child: _Words(t))),
                      ],
                    ),
                  );
                }
                return Padding(
                  padding: EdgeInsets.all(px(16)),
                  child: Row(
                    children: [
                      IgnorePointer(child: cover(112)),
                      SizedBox(width: px(16)),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [Expanded(child: IgnorePointer(child: names)), tools]),
                            SizedBox(height: px(8)),
                            Transform.translate(
                              offset: Offset(-px(8), 0),
                              child: Row(
                                children: [
                                  PcIcon(SereneIcons.skipPrevious, name: 'Previous', color: SereneColors.ink, onTap: t == null ? null : b.previous),
                                  SizedBox(width: px(6)),
                                  play,
                                  SizedBox(width: px(6)),
                                  next,
                                  SizedBox(width: px(6)),
                                  PcIcon(liked ? PcIcons.liked : SereneIcons.heart, name: liked ? 'Remove from Liked Songs' : 'Add to Liked Songs', on: liked, color: SereneColors.ink, onTap: t == null ? null : () => toggleLike(ref, t, !liked)),
                                ],
                              ),
                            ),
                            SizedBox(height: px(6)),
                            const _Line(),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// How far the song is.
class _Line extends ConsumerWidget {
  const _Line();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (at, total) = ref.watch(playerSnapshotProvider.select((s) => (s.value?.position.inSeconds ?? 0, s.value?.duration?.inSeconds ?? (s.value?.track?.durationMs ?? 0) ~/ 1000)));
    return PcSlider(
      name: 'Place in the song',
      amber: true,
      value: total == 0 ? 0 : (at / total).clamp(0.0, 1.0),
      say: (v) => formatClock(Duration(seconds: (total * v).round())),
      onChanged: total == 0 ? null : (v) => ref.read(playingBackendProvider).seek(Duration(seconds: (total * v).round())),
    );
  }
}

class _Words extends ConsumerWidget {
  const _Words(this.t);
  final Track? t;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = this.t;
    final style = PcType.section.copyWith(fontSize: px(20), height: 1.25);
    Text line(String s, Color c) => Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.copyWith(color: c));
    if (t == null) return const SizedBox.shrink();
    final l = ref.watch(lyricsProvider(t.id));
    final v = l.value;
    if (v == null || v.synced.isEmpty) return Text(l.isLoading ? 'Finding lyrics' : 'No timed lyrics for this song', style: PcType.row.copyWith(color: SereneColors.ink80));
    final offset = ref.watch(lyricsOffsetProvider(t.id));
    final b = ref.read(playingBackendProvider);
    final at = ref.watch(playerSnapshotProvider.select((s) {
      final p = s.value?.position;
      return p == null ? null : b.lyricsLineAt(v, lyricsClock(p, offset));
    }));
    final (before, now, after) = linesAround([for (final x in v.synced) x.text], at);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [line(before, SereneColors.ink52), line(now, SereneColors.amber), line(after, SereneColors.ink)],
    );
  }
}

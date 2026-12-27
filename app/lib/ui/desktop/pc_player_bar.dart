/// The bar along the bottom: what is playing, the controls, the song's line, and the volume.
library;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart' show toggleLike;
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import '../mobile/playing/covers.dart';
import '../mobile/playing/lyrics_prefs.dart' show npTimeLeftProvider;
import '../mobile/playing/now_playing.dart' show plainPlaybackError;
import '../mobile/playing/playing_backend.dart';
import 'pc_icons.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_mini.dart';
import 'pc_nav.dart';
import 'pc_sleep.dart';
import 'pc_song_extras.dart';
import 'pc_songs.dart';
import 'pc_volume.dart';
import 'package:serene_music/core/themes/theme_now.dart';
import 'package:serene_music/design/theme/theme_art.dart';

/// Next in the order Off, All, One.
RepeatMode nextRepeat(RepeatMode m) => switch (m) {
  RepeatMode.off => RepeatMode.all,
  RepeatMode.all => RepeatMode.one,
  RepeatMode.one => RepeatMode.off,
};

class PcPlayerBar extends ConsumerWidget {
  const PcPlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerSnapshotProvider.select((s) => s.value?.track));
    final waiting = ref.watch(waitingForNetworkProvider);
    // Only while it keeps the song from playing: a hiccup that is over is no news.
    final wrong = ref.watch(playerSnapshotProvider.select((s) => switch (s.value) {
      final v? when v.lastError != null && (v.buffering || !v.playing) => plainPlaybackError(v.lastError!),
      _ => null,
    }));
    final nav = ref.watch(pcNavProvider);
    ref.watch(coverLookReadyProvider);
    final fly = ref.watch(_sleepOpen);
    return LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < px(1000);
        final side = small ? px(236) : px(330);
        return SizedBox(
          height: PcSize.playerBar,
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(left: 0, right: 0, bottom: PcSize.playerBar, child: ThemeBarEdge(height: px(ThemeNow.instance.side?.edge ?? 12))),
            Row(
            children: [
              SizedBox(width: px(12)),
              // Now Playing shows the song already.
              SizedBox(width: side, child: nav.nowPlaying ? null : track == null ? const _Nothing() : _Now(track)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _Controls(on: track != null),
                    ValueListenableBuilder<bool>(
                      valueListenable: waiting,
                      builder: (_, w, _) => switch (w ? 'Waiting for the internet' : wrong) {
                        final String say => SizedBox(height: px(24), child: Center(child: Semantics(liveRegion: true, child: Text(say, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta.copyWith(color: SereneColors.ink80))))),
                        null => const _Line(),
                      },
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: side,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!small) PcIcon(SereneIcons.disc, name: 'Playing song beside the page', size: 34, open: track != null && nav.showing == PcPanel.playing && !nav.nowPlaying, color: SereneColors.ink, onTap: () => nav.togglePanel(PcPanel.playing)),
                    PcIcon(SereneIcons.lyrics, name: 'Lyrics', keys: 'Ctrl+Shift+L', size: 34, open: nav.panel == PcPanel.lyrics && !nav.nowPlaying, color: SereneColors.ink, onTap: () => nav.togglePanel(PcPanel.lyrics)),
                    PcIcon(SereneIcons.queueNext, name: 'Queue', keys: 'Ctrl+U', size: 34, open: nav.panel == PcPanel.queue && !nav.nowPlaying, color: SereneColors.ink, onTap: () => nav.togglePanel(PcPanel.queue)),
                    _Sleep(open: fly),
                    PcIcon(PcIcons.mini, name: 'Mini player', keys: 'Ctrl+Shift+M', size: 34, color: SereneColors.ink, onTap: track == null ? null : showPcMini),
                    _Volume(width: small ? px(48) : px(84)),
                  ],
                ),
              ),
              SizedBox(width: px(16)),
            ],
          ),
          ]),
        );
      },
    );
  }
}

class _Open extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final _sleepOpen = NotifierProvider<_Open, bool>(_Open.new);

class _Nothing extends StatelessWidget {
  const _Nothing();
  @override
  Widget build(BuildContext context) => Text('Nothing playing', style: PcType.meta);
}

class _Now extends ConsumerWidget {
  const _Now(this.t);
  final Track t;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(pcNavProvider);
    final liked = ref.watch(likedIdsProvider).value?.contains(t.id) ?? false;
    return Row(
      children: [
        PcTap(
          onTap: () => nav.showNowPlaying(!nav.nowPlaying),
          onMenu: (at) => showSongMenu(context, ref, at, [t], extra: playingExtras(context, ref, t)),
          radius: BorderRadius.circular(px(26)),
          label: nav.nowPlaying ? 'Close Now Playing' : 'Open Now Playing',
          tooltip: nav.nowPlaying ? 'Close Now Playing' : 'Now Playing (Ctrl+P)',
          child: CoverArt(image: imageForSize(context, t.artworkUrl, px(56) * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: px(56)),
        ),
        SizedBox(width: px(12)),
        Flexible(
          child: GestureDetector(
            onSecondaryTapDown: (d) => showSongMenu(context, ref, d.globalPosition, [t], extra: playingExtras(context, ref, t)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Link(t.title, PcType.rowStrong, t.albumId == null ? null : () => openAlbum(context, t.albumId!)),
                _Link(t.artistDisplay, PcType.meta.copyWith(color: SereneColors.ink80), t.artists.isEmpty ? null : () => openTrackArtist(context, t)),
              ],
            ),
          ),
        ),
        SizedBox(width: px(8)),
        PcIcon(liked ? PcIcons.liked : SereneIcons.heart, name: liked ? 'Remove from Liked Songs' : 'Add to Liked Songs', keys: 'Ctrl+L', on: liked, color: SereneColors.ink80, onTap: () => toggleLike(ref, t, !liked)),
      ],
    );
  }
}

/// Words that go somewhere.
class _Link extends StatelessWidget {
  const _Link(this.text, this.style, this.onTap);
  final String text;
  final TextStyle style;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    link: true,
    hover: SereneColors.transparent,
    builder: (context, active, _) => Padding(
      padding: EdgeInsets.symmetric(horizontal: px(4), vertical: px(1)),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style.copyWith(decoration: active && onTap != null ? TextDecoration.underline : null, decorationColor: style.color)),
    ),
    child: const SizedBox.shrink(),
  );
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.on});
  final bool on;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = ref.read(playingBackendProvider);
    final s = ref.watch(playerSnapshotProvider.select((s) => (s.value?.playing ?? false, s.value?.buffering ?? false, s.value?.queue?.shuffle ?? false, s.value?.queue?.repeat ?? RepeatMode.off)));
    final (playing, buffering, shuffle, repeat) = s;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PcIcon(SereneIcons.shuffle, name: shuffle ? 'Shuffle is on' : 'Shuffle', on: shuffle, color: SereneColors.ink80, onTap: on ? () => b.setShuffle(!shuffle) : null),
        PcIcon(SereneIcons.skipPrevious, name: 'Previous', keys: 'Ctrl+Left', color: SereneColors.ink, onTap: on ? b.previous : null),
        SizedBox(width: px(4)),
        Tooltip(
          message: playing ? 'Pause (Space)' : 'Play (Space)',
          excludeFromSemantics: true,
          child: PcTap(
            onTap: on ? b.playPause : null,
            label: playing ? 'Pause' : 'Play',
            radius: BorderRadius.circular(px(20)),
            color: on ? SereneColors.on : SereneColors.fill,
            hover: const Color(0x33FFFFFF),
            child: SizedBox.square(
              dimension: px(40),
              child: buffering && playing
                  ? Padding(padding: EdgeInsets.all(px(10)), child: CircularProgressIndicator(strokeWidth: px(2), color: SereneColors.ground))
                  : Center(child: SerenePlayPauseIcon(playing: playing, size: px(18), color: on ? SereneColors.ground : SereneColors.ink3)),
            ),
          ),
        ),
        SizedBox(width: px(4)),
        PcIcon(SereneIcons.skipNext, name: 'Next', keys: 'Ctrl+Right', color: SereneColors.ink, onTap: on ? b.next : null),
        PcIcon(
          repeat == RepeatMode.one ? SereneIcons.repeatOne : SereneIcons.repeat,
          name: switch (repeat) {
            RepeatMode.off => 'Repeat',
            RepeatMode.all => 'Repeating the list',
            RepeatMode.one => 'Repeating this song',
          },
          on: repeat != RepeatMode.off,
          color: SereneColors.ink80,
          onTap: on ? () => b.setRepeat(nextRepeat(repeat)) : null,
        ),
      ],
    );
  }
}

class _Line extends ConsumerStatefulWidget {
  const _Line();
  @override
  ConsumerState<_Line> createState() => _LineState();
}

class _LineState extends ConsumerState<_Line> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final (at, length) = ref.watch(playerSnapshotProvider.select((s) => (s.value?.position.inSeconds ?? 0, s.value?.duration ?? Duration(milliseconds: s.value?.track?.durationMs ?? 0))));
    final total = length.inMilliseconds;
    final v = _drag ?? (total == 0 ? 0.0 : (at * 1000 / total).clamp(0.0, 1.0));
    Duration of(double x) => Duration(milliseconds: (total * x).round());
    final style = PcType.meta.copyWith(color: SereneColors.ink80).tabular;
    final timeLeft = ref.watch(npTimeLeftProvider);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: px(620)),
      child: Row(
        children: [
          SizedBox(width: px(44), child: Text(total == 0 ? '' : formatClock(of(v)), textAlign: TextAlign.right, style: style)),
          SizedBox(width: px(10)),
          Expanded(
            child: PcSlider(
              name: 'Place in the song',
              amber: true,
              value: v,
              step: total == 0 ? 0.05 : (5000 / total).clamp(0.001, 1.0),
              say: (x) => '${formatClock(of(x))} of ${formatClock(length)}',
              hint: (x) => formatClock(of(x)),
              onChanged: total == 0 ? null : (x) => setState(() => _drag = x),
              onChangeEnd: (x) {
                ref.read(playingBackendProvider).seek(of(x));
                // Stay where it was let go until the player is there.
                Future<void>.delayed(const Duration(milliseconds: 600), () {
                  if (mounted) setState(() => _drag = null);
                });
              },
            ),
          ),
          SizedBox(width: px(10)),
          SizedBox(
            width: px(44),
            child: PcTap(
              onTap: total == 0 ? null : () => ref.read(npTimeLeftProvider.notifier).set(!timeLeft),
              hover: SereneColors.transparent,
              label: timeLeft ? '${formatClock(length - of(v))} left. Show the length' : '${formatClock(length)} long. Show the time left',
              tooltip: timeLeft ? 'Show the length' : 'Show the time left',
              child: Text(total == 0 ? '' : timeLeft ? '-${formatClock(length - of(v))}' : formatClock(length), style: style),
            ),
          ),
        ],
      ),
    );
  }
}

class _Volume extends ConsumerWidget {
  const _Volume({required this.width});
  final double width;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(pcVolumeProvider);
    final n = ref.read(pcVolumeProvider.notifier);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(opacity: v == 0 ? 0.5 : 1, child: PcIcon(SereneIcons.volume, name: v == 0 ? 'Turn the sound on' : 'Mute', keys: 'Ctrl+M', color: SereneColors.ink80, onTap: n.mute)),
        SizedBox(width: width, child: PcSlider(name: 'Volume', value: v, amber: true, wheel: true, say: (x) => '${(x * 100).round()}%', onChanged: (x) => n.slide(
          x,
          playing: ref.read(playerSnapshotProvider).value?.playing ?? false,
          ask: (yes) => showSereneMessage(context, 'That is much louder than now.', action: 'Turn it up', onAction: yes),
        ))),
      ],
    );
  }
}

class _Sleep extends ConsumerWidget {
  const _Sleep({required this.open});
  final bool open;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(playerSnapshotProvider.select((s) => s.value?.sleepRemaining != null || (s.value?.sleepEndOfTrack ?? false)));
    return Builder(
      builder: (context) => PcIcon(
        SereneIcons.moon,
        name: on ? 'Sleep timer is on' : 'Sleep timer',
        size: 34,
        on: on,
        open: open,
        color: SereneColors.ink,
        onTap: () async {
          final o = ref.read(_sleepOpen.notifier)..set(true);
          await showPcFlyout<void>(context, builder: (_) => const PcSleepFlyout());
          o.set(false);
        },
      ),
    );
  }
}

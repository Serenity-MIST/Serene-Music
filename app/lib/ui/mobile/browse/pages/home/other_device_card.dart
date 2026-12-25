/// What the person's other device plays, with its place in the song, play,
/// pause, skip, shuffle, repeat, volume and "Play here" for it. Opened from the strip above the mini player.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart' show RemoteAction, RepeatMode;
import '../../../../../core/player/remote_link.dart';
import '../../../../../core/state/queue_providers.dart' show QueueController;
import '../../../../../design/design.dart';
import '../../../../../design/desktop/pc_kit.dart';
import '../../../playing/parts.dart' show ModeToggle;
import '../../../playing/icons.dart' show PIcons;
import '../../helpers.dart';

/// The link to the other devices; null until it has started. Set in core.
final remoteLinkProvider = Provider<RemoteLink? Function()>((ref) => () => null);

/// Moves the music of [d] here and says in plain words when that fails.
Future<bool> playHere(BuildContext context, RemoteLink link, OtherDevice d) async {
  try {
    await link.playHere(d);
    return true;
  } catch (e) {
    if (context.mounted) {
      showSereneMessage(context, switch (e) {
        DeviceSilent() => silentWords(d),
        SongNotHere() => "That song isn't on this device yet. Try again in a moment.",
        _ => "Couldn't play it here",
      });
    }
    return false;
  }
}

String silentWords(OtherDevice d) => "${d.name} isn't answering. Check that Serene is open and online there.";

class OtherDeviceCard extends StatefulWidget {
  const OtherDeviceCard({super.key, required this.device, required this.link});
  final OtherDevice device;
  final RemoteLink link;

  @override
  State<OtherDeviceCard> createState() => _OtherDeviceCardState();
}

class _OtherDeviceCardState extends State<OtherDeviceCard> {
  bool _moving = false;

  Future<void> _here() async {
    setState(() => _moving = true);
    await playHere(context, widget.link, widget.device);
    if (mounted) setState(() => _moving = false);
  }

  /// The volume under the finger.
  double? _held;

  Future<void> _send(RemoteAction a, {double value = 0}) async {
    try {
      await widget.link.send(widget.device, a, value: value);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't reach ${widget.device.name}");
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    final s = d.state;
    return Padding(
      padding: EdgeInsets.only(bottom: dp(40)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.playing ? 'Playing on ${d.name}' : 'Paused on ${d.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(color: SereneColors.amber)),
          SizedBox(height: pageGap(24)),
          Row(children: [
            CoverArt(image: imageFor(s.coverUrl), size: SereneFit.realDp(context, SereneSizes.rowCover)),
            SizedBox(width: dp(30)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                if (s.artist.isNotEmpty) Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(color: SereneColors.ink2)),
              ]),
            ),
          ]),
          if (s.durationMs > 0) _SongPlace(device: d, onSeek: (to) => unawaited(_send(RemoteAction.seek, value: to.inMilliseconds.toDouble()))),
          SizedBox(height: pageGap(12)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            ModeToggle(
              icon: PIcons.shuffle,
              on: s.shuffle,
              semanticLabel: '${s.shuffle ? 'Shuffle on' : 'Shuffle'} on ${d.name}',
              onTap: () => unawaited(_send(RemoteAction.shuffle, value: s.shuffle ? 0 : 1)),
            ),
            IconCircleButton(icon: SereneIcons.skipPrevious, semanticLabel: 'Previous song on ${d.name}', onPressed: () => unawaited(_send(RemoteAction.previous))),
            IconCircleButton(
              icon: s.playing ? SereneIcons.pause : SereneIcons.play,
              filled: true,
              semanticLabel: '${s.playing ? 'Pause' : 'Play'} on ${d.name}',
              onPressed: () => unawaited(_send(s.playing ? RemoteAction.pause : RemoteAction.play)),
            ),
            IconCircleButton(icon: SereneIcons.skipNext, semanticLabel: 'Next song on ${d.name}', onPressed: () => unawaited(_send(RemoteAction.next))),
            ModeToggle(
              icon: PIcons.repeat,
              on: s.repeat != RepeatMode.off,
              inside: s.repeat == RepeatMode.one ? '1' : null,
              insideNumber: true,
              semanticLabel: '${switch (s.repeat) { RepeatMode.off => 'Repeat', RepeatMode.all => 'Repeat all', RepeatMode.one => 'Repeat one' }} on ${d.name}',
              onTap: () => unawaited(_send(RemoteAction.repeat, value: QueueController.nextRepeat(s.repeat).index.toDouble())),
            ),
          ]),
          Row(children: [
            const SereneIcon(SereneIcons.volume, color: SereneColors.ink2),
            SizedBox(width: dp(24)),
            Expanded(child: SereneSlider(
            value: _held ?? s.volume.clamp(0.0, 1.0),
            semanticLabel: 'Volume on ${d.name}',
            onChanged: (v) => setState(() => _held = v),
            onChangeEnd: (v) {
              setState(() => _held = null);
              unawaited(_send(RemoteAction.volume, value: v));
            },
            )),
          ]),
          SecondaryButton(label: _moving ? 'Moving it here…' : 'Play here instead', expand: true, onPressed: _moving ? null : _here),
        ]),
    );
  }
}

/// The other device's place in the song: moves on by itself, drag it to seek.
class _SongPlace extends StatefulWidget {
  const _SongPlace({required this.device, required this.onSeek});
  final OtherDevice device;
  final ValueChanged<Duration> onSeek;

  @override
  State<_SongPlace> createState() => _SongPlaceState();
}

class _SongPlaceState extends State<_SongPlace> {
  Timer? _tick;

  /// The place under the finger, and the song it was put on.
  double? _held;
  String? _heldOn;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (widget.device.state.playing && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    final end = d.state.durationMs.toDouble();
    // The next song began under the finger: let go of the old place.
    if (_heldOn != d.state.trackId) _held = null;
    final at = (_held ?? d.positionAt(DateTime.now()).inMilliseconds.toDouble()).clamp(0.0, end);
    final place = Duration(milliseconds: at.round());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SereneSlider(
        value: at,
        max: end,
        showValue: false,
        semanticLabel: 'Place in the song on ${d.name}',
        semanticValue: sereneDuration(place),
        onChanged: (v) => setState(() {
          _held = v;
          _heldOn = d.state.trackId;
        }),
        onChangeEnd: (v) {
          final same = _heldOn == d.state.trackId;
          setState(() => _held = null);
          if (same) widget.onSeek(Duration(milliseconds: v.round()));
        },
      ),
      Row(children: [
        Text(sereneDuration(place), style: SereneType.meta),
        const Spacer(),
        Text(sereneDuration(Duration(milliseconds: d.state.durationMs)), style: SereneType.meta),
      ]),
    ]);
  }
}

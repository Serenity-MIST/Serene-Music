/// What the person's other device plays, with play, pause, skip, volume and
/// "Play here" for it. Opened from the strip above the mini player.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart' show RemoteAction;
import '../../../../../core/player/remote_link.dart';
import '../../../../../design/design.dart';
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
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(40), SereneSpace.gutter, 0),
      child: Container(
        padding: EdgeInsets.all(dp(36)),
        decoration: BoxDecoration(color: SereneColors.surface, borderRadius: BorderRadius.circular(dp(60))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.playing ? 'Playing on ${d.name}' : 'Paused on ${d.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(color: SereneColors.amber)),
          SizedBox(height: dp(24)),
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
          SizedBox(height: dp(24)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconCircleButton(icon: SereneIcons.skipPrevious, semanticLabel: 'Previous song on ${d.name}', onPressed: () => unawaited(_send(RemoteAction.previous))),
            SizedBox(width: dp(48)),
            IconCircleButton(
              icon: s.playing ? SereneIcons.pause : SereneIcons.play,
              filled: true,
              semanticLabel: '${s.playing ? 'Pause' : 'Play'} on ${d.name}',
              onPressed: () => unawaited(_send(s.playing ? RemoteAction.pause : RemoteAction.play)),
            ),
            SizedBox(width: dp(48)),
            IconCircleButton(icon: SereneIcons.skipNext, semanticLabel: 'Next song on ${d.name}', onPressed: () => unawaited(_send(RemoteAction.next))),
          ]),
          SereneSlider(
            value: _held ?? s.volume.clamp(0.0, 1.0),
            semanticLabel: 'Volume on ${d.name}',
            onChanged: (v) => setState(() => _held = v),
            onChangeEnd: (v) {
              setState(() => _held = null);
              unawaited(_send(RemoteAction.volume, value: v));
            },
          ),
          SecondaryButton(label: _moving ? 'Moving it here…' : 'Play here instead', expand: true, onPressed: _moving ? null : _here),
        ]),
      ),
    );
  }
}

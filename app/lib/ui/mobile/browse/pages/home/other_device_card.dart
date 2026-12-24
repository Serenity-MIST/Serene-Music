/// Home: what the person's other device plays, with play, pause, skip and
/// volume for it. Nothing shows while no other device has a song.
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

class OtherDevices extends ConsumerWidget {
  const OtherDevices({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(remoteLinkProvider)();
    if (link == null) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: link.others,
      builder: (context, list, _) => Column(mainAxisSize: MainAxisSize.min, children: [
        for (final d in list) OtherDeviceCard(key: ValueKey('device-${d.id}'), device: d, link: link),
      ]),
    );
  }
}

class OtherDeviceCard extends StatefulWidget {
  const OtherDeviceCard({super.key, required this.device, required this.link});
  final OtherDevice device;
  final RemoteLink link;

  @override
  State<OtherDeviceCard> createState() => _OtherDeviceCardState();
}

class _OtherDeviceCardState extends State<OtherDeviceCard> {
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
        ]),
      ),
    );
  }
}

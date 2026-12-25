/// The person's other device, always in sight: a strip above the mini player
/// with what it plays and a pause button. Opening Serene while it plays and
/// this one is quiet asks where to go on.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' show RemoteAction;
import '../../../core/desktop/desktop.dart';
import '../../../core/player/remote_link.dart';
import '../../../core/player/player_providers.dart' show playerSnapshotProvider;
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../browse/pages/home/other_device_card.dart';

/// Is this device playing? Tests override this.
final playsHereProvider = Provider<bool Function()>(
  (ref) => () => ref.read(playerSnapshotProvider).value?.playing ?? false,
);

/// Hands [builder] the strip to show, null while no other device has a song.
class DeviceWatch extends ConsumerStatefulWidget {
  const DeviceWatch({super.key, required this.builder});
  final Widget Function(BuildContext context, Widget? strip) builder;

  /// A device that shows up this soon after opening Serene is asked about.
  /// Later ones only get the strip: nothing pops up while the app is used.
  static const justOpened = Duration(seconds: 20);

  /// The same device is not asked about again within this.
  static const askAgain = Duration(minutes: 30);

  @override
  ConsumerState<DeviceWatch> createState() => _DeviceWatchState();
}

class _DeviceWatchState extends ConsumerState<DeviceWatch> {
  late final RemoteLink? _link = ref.read(remoteLinkProvider)();
  DateTime get _now => _link?.now ?? DateTime.now();
  late final AppLifecycleListener _life;
  StreamSubscription<OtherDevice>? _silent;
  final _asked = <String, DateTime>{};
  late DateTime _opened;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _opened = _now;
    _life = AppLifecycleListener(onResume: () {
      _opened = _now;
      _changed();
    });
    _link?.others.addListener(_changed);
    _silent = _link?.silent.listen((d) {
      if (mounted) showSereneMessage(context, silentWords(d));
    });
    _changed();
  }

  @override
  void dispose() {
    _life.dispose();
    _silent?.cancel();
    _link?.others.removeListener(_changed);
    super.dispose();
  }

  /// Asks for a frame too: a still window would show the news only later.
  void _changed() => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
    if (!mounted) return;
    setState(() {});
    final now = _now;
    if (_asking || now.difference(_opened) > DeviceWatch.justOpened) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true) || ref.read(playsHereProvider)()) return;
    for (final d in _link?.others.value ?? const <OtherDevice>[]) {
      final last = _asked[d.id];
      // It may have stopped long ago: only one that spoke up just now.
      if (_opened.difference(d.heardAt) > DeviceWatch.justOpened) continue;
      if (!d.state.playing || (last != null && now.difference(last) < DeviceWatch.askAgain)) continue;
      _asked[d.id] = now;
      unawaited(_ask(d));
      return;
    }
  })
    ..ensureVisualUpdate();

  Future<void> _ask(OtherDevice d) async {
    _asking = true;
    final here = await showSereneSheet<bool>(
      context,
      builder: (c) => SheetScaffold(
        title: 'Playing on ${d.name}',
        subtitle: d.state.artist.isEmpty ? d.state.title : '${d.state.title} · ${d.state.artist}',
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PrimaryButton(label: 'Keep playing there', expand: true, onPressed: () => Navigator.pop(c, false)),
          SizedBox(height: dp(24)),
          SecondaryButton(label: 'Play here instead', expand: true, onPressed: () => Navigator.pop(c, true)),
          SizedBox(height: dp(30)),
          Text('Or play something else here. It carries on there.', textAlign: TextAlign.center, style: SereneType.meta),
        ]),
      ),
    );
    _asking = false;
    if (here == true && mounted) {
      showSereneMessage(context, 'Moving it here…');
      await playHere(context, _link!, d);
    }
  }

  void _open() => showSereneSheet<void>(
    context,
    builder: (_) => SheetScaffold(
      title: 'Your other devices',
      scrollable: true,
      child: ValueListenableBuilder(
        valueListenable: _link!.others,
        builder: (context, list, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          if (list.isEmpty) Text('Nothing is playing on them now.', style: SereneType.meta),
          for (final d in list) OtherDeviceCard(key: ValueKey('device-${d.id}'), device: d, link: _link),
        ]),
      ),
    ),
  );

  Future<void> _toggle(OtherDevice d) async {
    try {
      await _link!.send(d, d.state.playing ? RemoteAction.pause : RemoteAction.play);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't reach ${d.name}");
    }
  }

  /// The PC: a row of its side bar.
  Widget _pcRow(OtherDevice d) {
    final on = d.state.playing;
    final where = '${on ? 'Playing' : 'Paused'} on ${d.name}';
    return Row(children: [
      Expanded(
        child: PcTap(
          key: const Key('deviceStrip'),
          onTap: _open,
          label: '${d.state.title}. $where',
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: px(12), vertical: px(4)),
            child: Row(children: [
              SereneIcon(SereneIcons.phone, size: px(16), color: SereneColors.amber),
              SizedBox(width: px(12)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.state.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
                  Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                ]),
              ),
            ]),
          ),
        ),
      ),
      PcIcon(on ? SereneIcons.pause : SereneIcons.play, name: '${on ? 'Pause' : 'Play'} on ${d.name}', onTap: () => unawaited(_toggle(d))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final list = _link?.others.value ?? const <OtherDevice>[];
    if (list.isEmpty) return widget.builder(context, null);
    final d = list.firstWhere((d) => d.state.playing, orElse: () => list.first);
    final on = d.state.playing;
    if (isDesktop) return widget.builder(context, _pcRow(d));
    return widget.builder(
      context,
      Material(
        color: SereneColors.surface,
        borderRadius: BorderRadius.circular(dp(60)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('deviceStrip'),
          onTap: _open,
          child: Row(children: [
            SizedBox(width: dp(40)),
            const SereneIcon(SereneIcons.phone, color: SereneColors.amber),
            SizedBox(width: dp(28)),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.state.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(color: SereneColors.ink)),
                Text(
                  '${on ? 'Playing' : 'Paused'} on ${d.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.meta.copyWith(color: SereneColors.amber),
                ),
              ]),
            ),
            IconCircleButton(
              icon: on ? SereneIcons.pause : SereneIcons.play,
              semanticLabel: '${on ? 'Pause' : 'Play'} on ${d.name}',
              onPressed: () => unawaited(_toggle(d)),
            ),
            SizedBox(width: dp(12)),
          ]),
        ),
      ),
    );
  }
}

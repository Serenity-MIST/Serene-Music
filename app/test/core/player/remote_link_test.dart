import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/player/remote_link.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/other_device_card.dart';

import '../../ui/browse/fakes.dart' show track;

/// One device on a made-up account: what it sends goes straight to the others.
class _Device {
  _Device(this.id, this.net) {
    net.add(this);
    link = RemoteLink(RemoteLinkHost(
      events: () => inbox.stream,
      report: (s) async {
        reports.add(s);
        _toOthers(_event(api.RemoteEventKind.changed, state: s));
      },
      hello: () async => _toOthers(_event(api.RemoteEventKind.hello)),
      command: (to, a, v) async {
        if (offline) throw StateError('no connection');
        net.firstWhere((d) => d.id == to).inbox.add(_event(api.RemoteEventKind.command, action: a, value: v));
      },
      now: () => snap,
      snapshots: snaps.stream,
      play: () async => set(snap.copyWith(playing: true)),
      pause: () async => set(snap.copyWith(playing: false)),
      next: () async => set(snap.copyWith(track: () => track('t2', 'Second'))),
      previous: () async => set(snap.copyWith(track: () => track('t0', 'Before'))),
      volume: () async => volume,
      setVolume: (v) async => volume = v,
      private: () async => private,
      log: log.add,
      clock: () => clock,
    ));
  }

  final String id;
  final List<_Device> net;
  final inbox = StreamController<api.RemoteEvent>.broadcast(sync: true);
  final snaps = StreamController<PlayerSnapshot>.broadcast(sync: true);
  final reports = <api.RemoteState?>[];
  final log = <String>[];
  late final RemoteLink link;
  PlayerSnapshot snap = const PlayerSnapshot();
  double volume = 0.5;
  bool private = false, offline = false;
  DateTime clock = DateTime(2026, 12, 24, 20);

  void set(PlayerSnapshot s) {
    snap = s;
    snaps.add(s);
  }

  api.RemoteEvent _event(api.RemoteEventKind kind, {api.RemoteState? state, api.RemoteAction? action, double value = 0}) =>
      api.RemoteEvent(kind: kind, deviceId: id, deviceName: 'The $id', state: state, action: action, value: value);

  void _toOthers(api.RemoteEvent e) {
    for (final d in net) {
      if (d != this) d.inbox.add(e);
    }
  }
}

void main() {
  late _Device phone, pc;
  const wait = Duration(seconds: 1);

  Future<void> both(WidgetTester t) async {
    final net = <_Device>[];
    phone = _Device('phone', net);
    pc = _Device('pc', net);
    pc.snap = PlayerSnapshot(track: track('t1', 'First', artist: 'Mara Ellis'), playing: true);
    await pc.link.start();
    await phone.link.start();
    await t.pump(wait);
  }

  void linkTest(String name, Future<void> Function(WidgetTester t) body) => testWidgets(name, (t) async {
    await both(t);
    await body(t);
    phone.link.dispose();
    pc.link.dispose();
  });

  linkTest('one device sees what the other plays, and controls it', (t) async {
    OtherDevice seen() => phone.link.others.value.single;
    expect(seen().name, 'The pc');
    expect(seen().state.title, 'First');
    expect(seen().state.playing, isTrue);
    expect(pc.link.others.value, isEmpty, reason: 'the phone has no song');

    await phone.link.send(seen(), api.RemoteAction.pause);
    await t.pump(wait);
    expect(pc.snap.playing, isFalse);
    expect(seen().state.playing, isFalse);

    await phone.link.send(seen(), api.RemoteAction.next);
    await t.pump(wait);
    expect(seen().state.title, 'Second');

    await phone.link.send(seen(), api.RemoteAction.volume, value: 0.2);
    await t.pump(wait);
    expect(pc.volume, 0.2);
    expect(seen().state.volume, 0.2);
    expect(phone.snap.track, isNull, reason: 'the music never moves here');
  });

  linkTest('a private session shows nothing and obeys nothing', (t) async {
    final d = phone.link.others.value.single;
    pc.private = true;
    await phone.link.send(d, api.RemoteAction.pause);
    await t.pump(wait);
    expect(pc.snap.playing, isTrue);
    pc.set(pc.snap.copyWith(track: () => track('t3', 'Third')));
    await t.pump(wait);
    expect(phone.link.others.value, isEmpty);
    expect(pc.reports.last, isNull);
  });

  linkTest('a few quick skips go out as one message', (t) async {
    final before = pc.reports.length;
    for (final id in ['a', 'b', 'c']) {
      pc.set(pc.snap.copyWith(track: () => track(id, 'Song $id')));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pump(wait);
    expect(pc.reports.length, before + 1);
    expect(phone.link.others.value.single.state.title, 'Song c');
  });

  linkTest('a device not heard from for a while goes away', (t) async {
    pc.snap = pc.snap.copyWith(playing: false); // no more news from it
    phone.clock = phone.clock.add(const Duration(minutes: 6));
    await t.pump(RemoteLink.beat);
    expect(phone.link.others.value, isEmpty);
  });

  linkTest('the card shows the song and its buttons work; no connection says so', (t) async {
    await t.pumpWidget(ProviderScope(
      overrides: [remoteLinkProvider.overrideWithValue(() => phone.link)],
      child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: OtherDevices())),
    ));
    await t.pump();
    expect(find.text('Playing on The pc'), findsOneWidget);
    expect(find.text('First'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Pause on The pc'));
    await t.pump(wait);
    expect(pc.snap.playing, isFalse);
    expect(find.text('Paused on The pc'), findsOneWidget);

    phone.offline = true;
    await t.tap(find.bySemanticsLabel('Play on The pc'));
    await t.pump();
    await t.pump(wait);
    expect(find.text('Paused on The pc'), findsOneWidget);
    expect(find.textContaining("Couldn't reach The pc"), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}

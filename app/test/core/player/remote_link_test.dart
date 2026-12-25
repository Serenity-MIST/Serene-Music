import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/player/remote_link.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/desktop/pc_sidebar.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/other_device_card.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/shell/device_strip.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

import '../../ui/browse/fakes.dart' show FakeData, pumpBrowseOverrides, track;

/// One device on a made-up account: what it sends goes straight to the others.
class _Device {
  _Device(this.id, this.net) {
    net.add(this);
    host = RemoteLinkHost(
      events: () => inbox.stream,
      report: (s) async {
        reports.add(s);
        _toOthers(_event(api.RemoteEventKind.changed, state: s));
      },
      hello: () async => _toOthers(_event(api.RemoteEventKind.hello)),
      command: (to, a, v, song) async {
        if (offline) throw StateError('no connection');
        final d = net.firstWhere((d) => d.id == to);
        if (!d.deaf) d.inbox.add(_event(api.RemoteEventKind.command, action: a, value: v, trackId: song));
      },
      now: () => snap,
      snapshots: snaps.stream,
      play: () async => set(snap.copyWith(playing: true)),
      pause: () async => set(snap.copyWith(playing: false)),
      next: () async => set(snap.copyWith(track: () => track('t2', 'Second'))),
      previous: () async => set(snap.copyWith(track: () => track('t0', 'Before'))),
      volume: () async => volume,
      setVolume: (v) async => volume = v,
      volumeKeys: keys.stream,
      seek: (to) async => set(snap.copyWith(position: to)),
      setShuffle: (on) async => set(snap.copyWith(queue: () => _mode(shuffle: on))),
      setRepeat: (m) async => set(snap.copyWith(queue: () => _mode(repeat: m))),
      sendQueue: (to, q) async => net.firstWhere((d) => d.id == to).inbox.add(
        api.RemoteEvent(kind: api.RemoteEventKind.queue, deviceId: id, deviceName: 'The $id', value: 0, queue: q, lateMs: 0),
      ),
      take: (q) async => taken = q,
      private: () async => private,
      log: log.add,
      clock: () => clock,
    );
    link = RemoteLink(host);
  }

  final String id;
  final List<_Device> net;
  final inbox = StreamController<api.RemoteEvent>.broadcast(sync: true);
  final snaps = StreamController<PlayerSnapshot>.broadcast(sync: true);
  final reports = <api.RemoteState?>[];
  final keys = StreamController<void>.broadcast(sync: true);
  final log = <String>[];
  late final RemoteLinkHost host;
  late RemoteLink link;
  PlayerSnapshot snap = const PlayerSnapshot();
  double volume = 0.5;
  bool private = false, offline = false, deaf = false;
  api.RemoteQueue? taken;
  DateTime clock = DateTime(2026, 12, 24, 20);

  api.QueueState _mode({bool? shuffle, api.RepeatMode? repeat}) => api.QueueState(
    items: snap.queue?.items ?? const [],
    index: snap.queue?.index ?? 0,
    shuffle: shuffle ?? snap.queue?.shuffle ?? false,
    repeat: repeat ?? snap.queue?.repeat ?? api.RepeatMode.off,
    positionMs: 0,
    updatedAt: 0,
  );

  void set(PlayerSnapshot s) {
    snap = s;
    snaps.add(s);
  }

  api.RemoteEvent _event(api.RemoteEventKind kind, {api.RemoteState? state, api.RemoteAction? action, double value = 0, String? trackId}) =>
      api.RemoteEvent(kind: kind, deviceId: id, deviceName: 'The $id', state: state, action: action, value: value, trackId: trackId, lateMs: 0);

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
    expect(phone.snap.track, isNull, reason: 'the music stays where it is');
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

  linkTest('no answer: it shows as it was, and says who is silent', (t) async {
    final silent = <String>[];
    phone.link.silent.listen((d) => silent.add(d.name));
    pc.deaf = true;
    await phone.link.send(phone.link.others.value.single, api.RemoteAction.pause);
    expect(phone.link.others.value.single.state.playing, isFalse, reason: 'at once under the finger');
    await t.pump(RemoteLink.answerIn);
    expect(phone.link.others.value.single.state.playing, isTrue);
    expect(silent, ['The pc']);
  });

  linkTest('seek, shuffle and repeat work, and a seek over there shows here', (t) async {
    OtherDevice seen() => phone.link.others.value.single;
    await phone.link.send(seen(), api.RemoteAction.seek, value: 90000);
    expect(seen().positionAt(phone.clock), const Duration(seconds: 90), reason: 'at once under the finger');
    await t.pump(wait);
    expect(pc.snap.position, const Duration(seconds: 90));
    await phone.link.send(seen(), api.RemoteAction.shuffle, value: 1);
    await phone.link.send(seen(), api.RemoteAction.repeat, value: 2);
    await t.pump(wait);
    expect((seen().state.shuffle, seen().state.repeat), (true, api.RepeatMode.one));
    expect((pc.snap.queue!.shuffle, pc.snap.queue!.repeat), (true, api.RepeatMode.one));

    // The song plays on by itself, and only a jump is news.
    phone.clock = pc.clock = pc.clock.add(const Duration(seconds: 10));
    expect(seen().positionAt(phone.clock), const Duration(seconds: 100));
    final told = pc.reports.length;
    pc.set(pc.snap.copyWith(position: const Duration(seconds: 100)));
    await t.pump(wait);
    expect(pc.reports.length, told);
    pc.set(pc.snap.copyWith(position: const Duration(seconds: 5)));
    await t.pump(wait);
    expect(seen().positionAt(phone.clock), const Duration(seconds: 5));
  });

  linkTest('both play something else at the same time', (t) async {
    phone.set(PlayerSnapshot(track: track('p1', 'Mine'), playing: true));
    await t.pump(wait);
    expect(pc.snap.playing, isTrue);
    expect(phone.snap.playing, isTrue);
    expect(pc.link.others.value.single.state.title, 'Mine');
    expect(phone.link.others.value.single.state.title, 'First');
  });

  linkTest('play here: the queue and the place come over, then it pauses there', (t) async {
    api.QueueItem item(int i) => api.QueueItem(uid: 'u$i', trackId: 't$i', origin: api.QueueOrigin.context);
    pc.set(pc.snap.copyWith(
      track: () => track('t50', 'Fifty'),
      position: const Duration(minutes: 2),
      queue: () => api.QueueState(items: [for (var i = 0; i < 400; i++) item(i)], index: 50, shuffle: false, repeat: api.RepeatMode.off, positionMs: 0, updatedAt: 0),
    ));
    await t.pump(wait);
    await phone.link.playHere(phone.link.others.value.single);
    await t.pump(wait);
    final q = phone.taken!;
    expect(q.trackIds[q.index], 't50');
    expect(q.trackIds.length, RemoteLink.queueBefore + RemoteLink.queueAfter);
    expect(q.positionMs, 120000);
    expect(pc.snap.playing, isFalse);
  });

  linkTest('play here: a silent device keeps playing and nothing starts here', (t) async {
    pc.deaf = true;
    Object? error;
    unawaited(phone.link.playHere(phone.link.others.value.single).catchError((Object e) => error = e));
    await t.pump(RemoteLink.answerIn);
    expect(error, isA<DeviceSilent>());
    expect(phone.taken, isNull);
    // A queue nobody asked for does nothing.
    phone.inbox.add(const api.RemoteEvent(kind: api.RemoteEventKind.queue, deviceId: 'pc', deviceName: 'pc', value: 0, lateMs: 0, queue: api.RemoteQueue(trackIds: ['x'], index: 0, positionMs: 0, playing: true, shuffle: false, repeat: api.RepeatMode.off)));
    await t.pump(wait);
    expect(phone.taken, isNull);
  });

  linkTest('a private session hides the song that plays at once', (t) async {
    pc.private = true;
    await pc.link.privateChanged();
    expect(phone.link.others.value, isEmpty);
    pc.private = false;
    await pc.link.privateChanged();
    expect(phone.link.others.value.single.state.title, 'First');
  });

  linkTest('a closed device stops showing after two and a half minutes', (t) async {
    pc.link.dispose();
    phone.clock = phone.clock.add(const Duration(minutes: 2));
    await t.pump(const Duration(minutes: 1));
    expect(phone.link.others.value, hasLength(1));
    phone.clock = phone.clock.add(const Duration(seconds: 40));
    await t.pump(const Duration(seconds: 95));
    expect(phone.link.others.value, isEmpty);
    pc.link = RemoteLink(pc.host); // for the clean-up
  });

  linkTest('signing in or out forgets what was known of the others', (t) async {
    phone.inbox.add(const api.RemoteEvent(kind: api.RemoteEventKind.account, deviceId: '', deviceName: '', value: 0, lateMs: 0));
    expect(phone.link.others.value, isEmpty);
    await t.pump(wait);
    expect(phone.link.others.value, hasLength(1), reason: 'asked again');
  });

  linkTest('a place chosen for a song that is over does nothing', (t) async {
    final d = phone.link.others.value.single;
    pc.snap = pc.snap.copyWith(track: () => track('t9', 'Ninth'), position: Duration.zero);
    await phone.link.send(d, api.RemoteAction.seek, value: 90000);
    await t.pump(wait);
    expect(pc.snap.position, Duration.zero);
    expect(phone.link.others.value.single.state.title, 'Ninth');
  });

  linkTest('volume keys and a loading song show on the other device', (t) async {
    OtherDevice seen() => phone.link.others.value.single;
    phone.set(PlayerSnapshot(track: track('p1', 'Mine')));
    await t.pump(wait);
    pc.volume = 0.9;
    pc.keys.add(null);
    await t.pump(wait);
    expect(seen().state.volume, 0.9);
    pc.set(pc.snap.copyWith(buffering: true));
    await t.pump(wait);
    phone.clock = phone.clock.add(const Duration(seconds: 9));
    expect(seen().positionAt(phone.clock), Duration.zero);
  });

  group('taking over a queue', () {
    late PlayerSnapshot snap;
    late StreamController<PlayerSnapshot> snaps;
    late List<String> did;
    late bool fails;
    api.QueueState queue(List<String> ids) => api.QueueState(
      items: [for (final id in ids) api.QueueItem(uid: 'u$id', trackId: id, origin: api.QueueOrigin.context)],
      index: 0, shuffle: false, repeat: api.RepeatMode.off, positionMs: 0, updatedAt: 0,
    );
    void set(PlayerSnapshot s) => snaps.add(snap = s);
    setUp(() {
      snaps = StreamController.broadcast();
      did = [];
      fails = false;
      snap = PlayerSnapshot(track: track('own', 'Own'), queue: queue(['own', 'own2']), position: const Duration(seconds: 40));
    });
    TakeOverHost host({String? soundsAs}) => TakeOverHost(
      now: () => snap,
      snapshots: snaps.stream,
      playTracks: (ids, i, _) async {
        did.add('play ${ids[i]}');
        if (fails && ids[i] != 'own') return;
        final id = ids[i] == 'own' ? 'own' : soundsAs ?? ids[i];
        set(PlayerSnapshot(track: track(id, id), queue: queue(ids), playing: true, duration: const Duration(minutes: 3)));
      },
      pause: () async { did.add('pause'); set(snap.copyWith(playing: false)); },
      seek: (to) async => did.add('seek ${to.inSeconds}'),
      setShuffle: (on) async => did.add('shuffle $on'),
      setRepeat: (m) async => did.add('repeat ${m.name}'),
    );
    const q = api.RemoteQueue(trackIds: ['a', 'b'], index: 0, positionMs: 60000, playing: false, shuffle: true, repeat: api.RepeatMode.all);

    test('the place, repeat and shuffle come along', () async {
      await takeOver(host(), q);
      expect(did, ['play a', 'repeat all', 'shuffle true', 'seek 60']);
    });

    test('a song that was skipped here counts, from its start', () async {
      await takeOver(host(soundsAs: 'b'), q);
      expect(did, ['play a', 'repeat all', 'shuffle true']);
    });

    test('nothing sounds: the own queue is back, paused as it was', () async {
      fails = true;
      await expectLater(takeOver(host(), q, wait: const Duration(milliseconds: 20)), throwsA(isA<TimeoutException>()));
      expect(did, ['play a', 'pause', 'play own', 'pause', 'repeat off', 'seek 40']);
      expect(snap.playing, isFalse);
    });
  });

  Future<void> shell(WidgetTester t, {bool playsHere = false}) async {
    // A narrow phone, so nothing may be too wide.
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [
        remoteLinkProvider.overrideWithValue(() => phone.link),
        playsHereProvider.overrideWithValue(() => playsHere),
        shellHasTrackProvider.overrideWithValue(false),
      ],
      child: MaterialApp(theme: sereneTheme(), builder: (_, child) => SereneFit(child: child!), home: const AppShell(pages: [Text('home'), Text('search'), Text('library'), Text('you')])),
    ));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  linkTest('a PC shows the other device in its side bar, with the same controls', (t) async {
    desktopOverride = true;
    addTearDown(() => desktopOverride = null);
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = SereneFit.desktopScale;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: [
        remoteLinkProvider.overrideWithValue(() => phone.link),
        playsHereProvider.overrideWithValue(() => true),
        browseDataProvider.overrideWithValue(FakeData()),
        ...pumpBrowseOverrides(),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const Material(child: Align(alignment: Alignment.topLeft, child: PcSidebar(compact: false)))),
    ));
    await t.pump(wait);
    await t.pump(wait);
    await t.tap(find.bySemanticsLabel('Pause on The pc'));
    await t.pump(wait);
    expect(pc.snap.playing, isFalse);
    await t.pump(wait);
    await t.tap(find.text('Paused on The pc'));
    await t.pump(wait);
    await t.pump(wait);
    expect(find.text('Play here instead'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  linkTest('opening Serene asks where to play; the strip stays and pauses the other one', (t) async {
    await shell(t);
    expect(find.text('Playing on The pc'), findsNWidgets(2), reason: 'the question, and the strip behind it');
    await t.tap(find.text('Keep playing there'));
    await t.pump(wait);
    await t.pump(wait);
    expect(find.text('Keep playing there'), findsNothing);
    expect(pc.snap.playing, isTrue);
    expect(find.text('Playing on The pc'), findsOneWidget);
    expect(find.text('First'), findsOneWidget);
    await t.tap(find.text('Library'));
    await t.pump(wait);
    await t.tap(find.bySemanticsLabel('Pause on The pc'));
    await t.pump(wait);
    expect(pc.snap.playing, isFalse);
    expect(find.text('Paused on The pc'), findsOneWidget);

    // Everything else is behind the strip.
    await t.tap(find.text('Paused on The pc'));
    await t.pump(wait);
    await t.pump(wait);
    expect(find.bySemanticsLabel('Next song on The pc'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Shuffle on The pc'));
    await t.pump(wait);
    expect(pc.snap.queue!.shuffle, isTrue);
    // The middle of the place bar is the middle of the song.
    await t.tap(find.bySemanticsLabel('Place in the song on The pc'));
    await t.pump(wait);
    expect(pc.snap.position.inSeconds, closeTo(114, 4));
    await t.tap(find.text('Play here instead'));
    await t.pump(wait);
    expect(phone.taken?.trackIds, ['t1']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  linkTest('a device that went quiet before Serene was opened is not asked about', (t) async {
    phone.clock = phone.clock.add(const Duration(minutes: 2));
    await shell(t);
    expect(find.text('Keep playing there'), findsNothing);
    expect(find.byKey(const Key('deviceStrip')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  linkTest('music already playing here: no question, only the strip', (t) async {
    await shell(t, playsHere: true);
    expect(find.text('Keep playing there'), findsNothing);
    expect(find.byKey(const Key('deviceStrip')), findsOneWidget);
    phone.offline = true;
    await t.tap(find.bySemanticsLabel('Pause on The pc'));
    await t.pump();
    await t.pump(wait);
    expect(find.text('Playing on The pc'), findsOneWidget);
    expect(find.textContaining("Couldn't reach The pc"), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}

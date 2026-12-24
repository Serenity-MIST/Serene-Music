/// The person's other signed-in device: what it plays, and play, pause, skip
/// and volume for it. This phone answers the same way. The music moves only when
/// the person asks for it ("Play here"); playing on one never stops the other.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../bridge/bridge.dart' as api;
import 'player_types.dart';

/// Another device that is on, with what it plays.
class OtherDevice {
  const OtherDevice({required this.id, required this.name, required this.state, required this.heardAt, DateTime? placeAt}) : placeAt = placeAt ?? heardAt;
  final String id;
  final String name;
  final api.RemoteState state;
  final DateTime heardAt;

  /// When [state]'s place in the song was right: later than [heardAt] once it
  /// was changed from here.
  final DateTime placeAt;

  /// Where the song is by [now]; it plays on without telling.
  Duration positionAt(DateTime now) {
    final int ms = state.positionMs.toInt() + (state.playing ? math.max<int>(0, now.difference(placeAt).inMilliseconds) : 0);
    final int end = state.durationMs.toInt();
    return Duration(milliseconds: end > 0 && ms > end ? end : ms);
  }
}

/// The other device did not answer: closed, asleep, offline or an older Serene.
class DeviceSilent implements Exception {}

/// The other device plays a song that has not reached this one yet.
class SongNotHere implements Exception {}

class RemoteLinkHost {
  const RemoteLinkHost({
    required this.events,
    required this.report,
    required this.hello,
    required this.command,
    required this.now,
    required this.snapshots,
    required this.play,
    required this.pause,
    required this.next,
    required this.previous,
    required this.volume,
    required this.setVolume,
    required this.seek,
    required this.setShuffle,
    required this.setRepeat,
    required this.sendQueue,
    required this.take,
    required this.private,
    required this.log,
    this.clock = DateTime.now,
  });

  final Stream<api.RemoteEvent> Function() events;
  final Future<void> Function(api.RemoteState? state) report;
  final Future<void> Function() hello;
  final Future<void> Function(String deviceId, api.RemoteAction action, double value) command;

  final PlayerSnapshot Function() now;
  final Stream<PlayerSnapshot> snapshots;
  final Future<void> Function() play, pause, next, previous;

  /// The phone's music volume, 0..1.
  final Future<double> Function() volume;
  final Future<void> Function(double v) setVolume;

  final Future<void> Function(Duration to) seek;
  final Future<void> Function(bool on) setShuffle;
  final Future<void> Function(api.RepeatMode mode) setRepeat;

  /// Give this device's queue to another one, which asked for it.
  final Future<void> Function(String deviceId, api.RemoteQueue queue) sendQueue;

  /// Go on here with another device's queue, at its place. Done once it plays.
  final Future<void> Function(api.RemoteQueue queue) take;

  /// A private session shows nothing to other devices.
  final Future<bool> Function() private;
  final void Function(String line) log;
  final DateTime Function() clock;
}

class RemoteLink {
  RemoteLink(this._h);
  final RemoteLinkHost _h;

  /// Quick changes (a few skips) go out as one message.
  static const settle = Duration(milliseconds: 500);

  /// While music plays it says so this often, so the other side can tell a
  /// device that went away from one that still plays.
  static const beat = Duration(minutes: 2);

  /// Not heard from for this long: gone.
  static const gonePlaying = Duration(minutes: 5);
  static const gonePaused = Duration(minutes: 30);

  /// An asked device answers well within this.
  static const answerIn = Duration(seconds: 8);

  /// Songs of the queue sent along: some before the current one, more after it.
  static const queueBefore = 20, queueAfter = 180;

  final ValueNotifier<List<OtherDevice>> others = ValueNotifier(const []);

  /// Devices that did not do what they were asked.
  Stream<OtherDevice> get silent => _silent.stream;
  final _silent = StreamController<OtherDevice>.broadcast();
  final _waiting = <String, Timer>{};
  (String, Completer<api.RemoteQueue?>)? _handover;

  StreamSubscription<Object?>? _events, _snaps;
  Timer? _soon, _beat;
  Object? _told;

  /// The place last told, and when: a jump from there is news too.
  (Duration, DateTime)? _toldPlace;
  static const _jump = Duration(seconds: 3);
  bool _shared = false;

  Future<void> start() async {
    _events = _h.events().listen(_onEvent, onError: (Object e) => _h.log('[devices] not listening: ${e.runtimeType}'));
    _told = _keyOf(_h.now());
    _snaps = _h.snapshots.listen((s) {
      final key = _keyOf(s);
      if (key == _told) {
        if (_jumped(s) && !(_soon?.isActive ?? false)) _tellSoon();
        return;
      }
      _told = key;
      _tellSoon();
    });
    _beat = Timer.periodic(beat, (_) {
      _dropGone();
      if (_h.now().playing) unawaited(_tell());
    });
    await ask();
  }

  void dispose() {
    _events?.cancel();
    _snaps?.cancel();
    _soon?.cancel();
    _beat?.cancel();
    for (final t in _waiting.values) {
      t.cancel();
    }
    _silent.close();
    others.dispose();
  }

  Object _keyOf(PlayerSnapshot s) => (s.track?.id, s.playing, s.queue?.shuffle, s.queue?.repeat);

  bool _jumped(PlayerSnapshot s) {
    final told = _toldPlace;
    if (told == null || s.track == null) return false;
    final expected = s.playing ? told.$1 + _h.clock().difference(told.$2) : told.$1;
    return (s.position - expected).abs() > _jump;
  }

  /// Ask the others what they play, and say what plays here. At start and when
  /// the app comes back to the screen.
  Future<void> ask() async {
    _dropGone();
    await _quiet('ask', _h.hello);
    if (_h.now().track != null) await _tell();
  }

  /// Ask [d] to do something; its card changes at once and is put right by its answer.
  Future<void> send(OtherDevice d, api.RemoteAction action, {double value = 0}) async {
    // Its place by now, so a paused song stays where it was heard last.
    final now = _h.clock();
    final s = _with(d.state, positionMs: d.positionAt(now).inMilliseconds);
    final guess = switch (action) {
      api.RemoteAction.play => _with(s, playing: true),
      api.RemoteAction.pause => _with(s, playing: false),
      api.RemoteAction.volume => _with(s, volume: value),
      api.RemoteAction.seek => _with(s, positionMs: value.round()),
      api.RemoteAction.shuffle => _with(s, shuffle: value > 0),
      api.RemoteAction.repeat => _with(s, repeat: _repeat(value)),
      _ => s,
    };
    _put(OtherDevice(id: d.id, name: d.name, state: guess, heardAt: d.heardAt, placeAt: now));
    try {
      await _h.command(d.id, action, value);
      _waiting.remove(d.id)?.cancel();
      _waiting[d.id] = Timer(answerIn, () {
        _waiting.remove(d.id);
        _h.log('[devices] no answer to ${action.name}');
        // It didn't happen as far as anyone knows: show it as it was.
        if (others.value.any((o) => o.id == d.id)) _put(d);
        _silent.add(d);
      });
    } catch (e) {
      _h.log('[devices] ${action.name} not sent: ${e.runtimeType}');
      // Nothing changed over there: show it as it was.
      if (others.value.any((o) => o.id == d.id && identical(o.state, guess))) _put(d);
      rethrow;
    }
  }

  /// Go on here with what [d] plays, at the same place, and pause it there once
  /// it sounds here. Throws [DeviceSilent] or [SongNotHere].
  Future<void> playHere(OtherDevice d) async {
    final answer = Completer<api.RemoteQueue?>();
    _handover = (d.id, answer);
    try {
      await _h.command(d.id, api.RemoteAction.handover, 0);
      final queue = await answer.future.timeout(answerIn, onTimeout: () => throw DeviceSilent());
      if (queue == null) throw SongNotHere();
      await _h.take(queue);
    } finally {
      if (_handover?.$2 == answer) _handover = null;
    }
    try {
      await send(d, api.RemoteAction.pause);
    } catch (_) {
      _silent.add(d); // it plays here, but went on there too
    }
  }

  /// This device's queue around the current song.
  api.RemoteQueue? _queue() {
    final s = _h.now();
    final t = s.track;
    if (t == null) return null;
    final position = s.position.inMilliseconds;
    final q = s.queue;
    if (q == null || q.index >= q.items.length || q.items[q.index].trackId != t.id) {
      return api.RemoteQueue(trackIds: [t.id], index: 0, positionMs: position);
    }
    final from = math.max(0, q.index - queueBefore);
    final to = math.min(q.items.length, q.index + queueAfter);
    return api.RemoteQueue(
      trackIds: [for (final i in q.items.sublist(from, to)) i.trackId],
      index: q.index - from,
      positionMs: position,
    );
  }

  static api.RepeatMode _repeat(double value) => switch (value.round()) {
    1 => api.RepeatMode.all,
    2 => api.RepeatMode.one,
    _ => api.RepeatMode.off,
  };

  static api.RemoteState _with(api.RemoteState s, {bool? playing, double? volume, int? positionMs, bool? shuffle, api.RepeatMode? repeat}) => api.RemoteState(
    trackId: s.trackId,
    title: s.title,
    artist: s.artist,
    coverUrl: s.coverUrl,
    playing: playing ?? s.playing,
    positionMs: positionMs ?? s.positionMs,
    durationMs: s.durationMs,
    volume: volume ?? s.volume,
    shuffle: shuffle ?? s.shuffle,
    repeat: repeat ?? s.repeat,
  );

  void _put(OtherDevice d) {
    final list = [...others.value];
    final i = list.indexWhere((o) => o.id == d.id);
    i < 0 ? list.add(d) : list[i] = d;
    others.value = List.unmodifiable(list);
  }

  void _remove(String id) {
    if (others.value.any((o) => o.id == id)) {
      others.value = List.unmodifiable(others.value.where((o) => o.id != id));
    }
  }

  void _dropGone() {
    final now = _h.clock();
    for (final o in others.value) {
      if (now.difference(o.heardAt) > (o.state.playing ? gonePlaying : gonePaused)) _remove(o.id);
    }
  }

  void _onEvent(api.RemoteEvent e) {
    switch (e.kind) {
      case api.RemoteEventKind.changed:
        _waiting.remove(e.deviceId)?.cancel();
        final s = e.state;
        if (s == null) {
          _remove(e.deviceId);
        } else {
          _put(OtherDevice(id: e.deviceId, name: e.deviceName, state: s, heardAt: _h.clock()));
        }
      case api.RemoteEventKind.hello:
        if (_h.now().track != null) _tellSoon();
      case api.RemoteEventKind.queue:
        // Only what this device asked for: nothing starts by itself.
        final h = _handover;
        if (h != null && h.$1 == e.deviceId && !h.$2.isCompleted) h.$2.complete(e.queue);
      case api.RemoteEventKind.command:
        unawaited(_obey(e));
    }
  }

  Future<void> _obey(api.RemoteEvent e) async {
    final a = e.action;
    if (a == null) return;
    if (await _isPrivate()) return;
    _h.log('[devices] ${e.deviceName} asked: ${a.name}');
    await _quiet(a.name, () => switch (a) {
      api.RemoteAction.play => _h.play(),
      api.RemoteAction.pause => _h.pause(),
      api.RemoteAction.next => _h.next(),
      api.RemoteAction.previous => _h.previous(),
      api.RemoteAction.volume => _h.setVolume(e.value),
      api.RemoteAction.seek => _h.seek(Duration(milliseconds: e.value.round())),
      api.RemoteAction.shuffle => _h.setShuffle(e.value > 0),
      api.RemoteAction.repeat => _h.setRepeat(_repeat(e.value)),
      api.RemoteAction.handover => switch (_queue()) {
        final q? => _h.sendQueue(e.deviceId, q),
        null => Future<void>.value(),
      },
    });
    // Always answer, so the other screen shows what really happened.
    _tellSoon();
  }

  void _tellSoon() {
    _soon?.cancel();
    _soon = Timer(settle, () => unawaited(_tell()));
  }

  /// When it can't be read, take it as private: share nothing.
  Future<bool> _isPrivate() async {
    try {
      return await _h.private();
    } catch (_) {
      return true;
    }
  }

  Future<void> _tell() => _quiet('tell', () async {
    final s = _h.now();
    final t = s.track;
    _toldPlace = (s.position, _h.clock());
    if (t == null || await _isPrivate()) {
      if (!_shared) return;
      _shared = false;
      return _h.report(null);
    }
    var volume = 1.0;
    try {
      volume = await _h.volume();
    } catch (_) {
      /* the rest is still worth telling */
    }
    _shared = true;
    await _h.report(
      api.RemoteState(
        trackId: t.id,
        title: t.title,
        artist: t.artistDisplay,
        coverUrl: t.artworkUrl,
        playing: s.playing,
        positionMs: s.position.inMilliseconds,
        durationMs: s.duration?.inMilliseconds ?? t.durationMs ?? 0,
        volume: volume,
        shuffle: s.queue?.shuffle ?? false,
        repeat: s.queue?.repeat ?? api.RepeatMode.off,
      ),
    );
  });

  Future<void> _quiet(String what, Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      _h.log('[devices] $what failed: ${e.runtimeType}');
    }
  }
}

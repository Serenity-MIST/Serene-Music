/// The person's other signed-in device: what it plays, and play, pause, skip
/// and volume for it. This phone answers the same way. The music itself never
/// moves from one device to the other.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../bridge/bridge.dart' as api;
import 'player_types.dart';

/// Another device that is on, with what it plays.
class OtherDevice {
  const OtherDevice({required this.id, required this.name, required this.state, required this.heardAt});
  final String id;
  final String name;
  final api.RemoteState state;
  final DateTime heardAt;
}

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

  final ValueNotifier<List<OtherDevice>> others = ValueNotifier(const []);

  StreamSubscription<Object?>? _events, _snaps;
  Timer? _soon, _beat;
  (String?, bool)? _told;
  bool _shared = false;

  Future<void> start() async {
    _events = _h.events().listen(_onEvent, onError: (Object e) => _h.log('[devices] not listening: ${e.runtimeType}'));
    _told = _keyOf(_h.now());
    _snaps = _h.snapshots.listen((s) {
      final key = _keyOf(s);
      if (key == _told) return;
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
    others.dispose();
  }

  (String?, bool) _keyOf(PlayerSnapshot s) => (s.track?.id, s.playing);

  /// Ask the others what they play, and say what plays here. At start and when
  /// the app comes back to the screen.
  Future<void> ask() async {
    _dropGone();
    await _quiet('ask', _h.hello);
    if (_h.now().track != null) await _tell();
  }

  /// Ask [d] to do something; its card changes at once and is put right by its answer.
  Future<void> send(OtherDevice d, api.RemoteAction action, {double value = 0}) async {
    final s = d.state;
    final guess = switch (action) {
      api.RemoteAction.play => _with(s, playing: true),
      api.RemoteAction.pause => _with(s, playing: false),
      api.RemoteAction.volume => _with(s, volume: value),
      _ => s,
    };
    _put(OtherDevice(id: d.id, name: d.name, state: guess, heardAt: d.heardAt));
    try {
      await _h.command(d.id, action, value);
    } catch (e) {
      _h.log('[devices] ${action.name} not sent: ${e.runtimeType}');
      // Nothing changed over there: show it as it was.
      if (others.value.any((o) => o.id == d.id && identical(o.state, guess))) _put(d);
      rethrow;
    }
  }

  static api.RemoteState _with(api.RemoteState s, {bool? playing, double? volume}) => api.RemoteState(
    trackId: s.trackId,
    title: s.title,
    artist: s.artist,
    coverUrl: s.coverUrl,
    playing: playing ?? s.playing,
    positionMs: s.positionMs,
    durationMs: s.durationMs,
    volume: volume ?? s.volume,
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
        final s = e.state;
        if (s == null) {
          _remove(e.deviceId);
        } else {
          _put(OtherDevice(id: e.deviceId, name: e.deviceName, state: s, heardAt: _h.clock()));
        }
      case api.RemoteEventKind.hello:
        if (_h.now().track != null) _tellSoon();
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

/// media_kit's error and completed events don't say which song they belong
/// to. After the player switches songs, a late error or "completed" from the
/// song just left must not be taken for the new one (the core would retry or
/// skip the wrong song). This gate drops them. Pure, so it is testable
/// without media_kit.
library;

/// How long after an open returns the gate still drops events, if the new
/// media gave no position or buffering signal by then.
const staleSettleWindow = Duration(milliseconds: 1500);

/// If an open never happens after a bump (a skip that was undone), events are
/// accepted again after this long.
const staleMaxWait = Duration(seconds: 30);

class StaleEventGate {
  StaleEventGate({
    this.settle = staleSettleWindow,
    this.maxWait = staleMaxWait,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration settle;
  final Duration maxWait;
  final DateTime Function() _now;

  int _gen = 0;
  bool _waiting = false;
  DateTime? _bumpedAt;
  DateTime? _openedAt;

  int get generation => _gen;

  /// True while events are being dropped until the new media settles.
  bool get waiting => _waiting;

  /// The newest switch has opened its song: an event may be the new song's.
  bool get isOpened => !_waiting || _openedAt != null;

  /// A song switch starts (an open is about to happen, or a skip began): the
  /// older song's errors and ends are stale from now on. Returns the
  /// generation to pass to [opened].
  int bump() {
    _gen++;
    _waiting = true;
    _bumpedAt = _now();
    _openedAt = null;
    return _gen;
  }

  /// The open of generation [gen] has returned. Ignored if a newer switch
  /// started meanwhile.
  void opened(int gen) {
    if (gen != _gen) return;
    _openedAt = _now();
  }

  /// The new media produced a first position or buffering event.
  void firstSignal() {
    if (_openedAt != null) _waiting = false;
  }

  /// Should an error or completed event be passed on?
  bool accept() {
    if (!_waiting) return true;
    final now = _now();
    final opened = _openedAt;
    if (opened != null && now.difference(opened) >= settle) {
      _waiting = false;
      return true;
    }
    final bumped = _bumpedAt;
    if (opened == null && bumped != null && now.difference(bumped) >= maxWait) {
      _waiting = false;
      return true;
    }
    return false;
  }
}

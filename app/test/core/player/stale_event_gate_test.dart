import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/stale_event_gate.dart';

void main() {
  late DateTime clock;
  late StaleEventGate gate;
  // What the player does with an error / completed: pass it on only if accepted.
  late List<String> toCore;

  void error(String why) {
    if (gate.accept()) toCore.add(why);
  }

  void advance(int ms) => clock = clock.add(Duration(milliseconds: ms));

  setUp(() {
    clock = DateTime(2026, 12, 9, 12);
    gate = StaleEventGate(now: () => clock);
    toCore = [];
  });

  test('nothing switched: errors and ends are passed on', () {
    error('real');
    expect(toCore, ['real']);
  });

  test('an error from the old song after Next is dropped, the core gets no report', () {
    gate.bump(); // the skip starts
    error('old song died');
    expect(toCore, isEmpty);
    final g = gate.generation;
    advance(300);
    gate.opened(g); // the new song's open returned
    advance(200);
    error('old song, still late');
    expect(toCore, isEmpty);
  });

  test('previous and a new play behave the same (each is a bump then an open)', () {
    for (final _ in ['previous', 'play']) {
      gate = StaleEventGate(now: () => clock);
      final g = gate.bump();
      error('late from the song we left');
      gate.opened(g);
      error('late again');
    }
    expect(toCore, isEmpty);
  });

  test('after the new song gave a first signal, an error is passed on', () {
    final g = gate.bump();
    gate.opened(g);
    advance(100);
    gate.firstSignal(); // first position or buffering of the new media
    error('new song failed');
    expect(toCore, ['new song failed']);
  });

  test('after the settle window with no signal, an error is passed on', () {
    final g = gate.bump();
    gate.opened(g);
    advance(1499);
    error('too early');
    expect(toCore, isEmpty);
    advance(2);
    error('settled');
    expect(toCore, ['settled']);
    error('and stays open');
    expect(toCore.length, 2);
  });

  test('a signal before the open has returned is the old media: it does not open the gate', () {
    gate.bump();
    gate.firstSignal(); // old media still talking
    error('old');
    expect(toCore, isEmpty);
  });

  test('a completed from the old song is dropped too', () {
    gate.bump();
    error('completed');
    expect(toCore, isEmpty);
  });

  test('an older open finishing after a newer bump does not start the settle clock', () {
    final g1 = gate.bump();
    final g2 = gate.bump(); // second quick press
    gate.opened(g1); // stale
    advance(5000);
    error('still waiting for the newest open');
    expect(toCore, isEmpty);
    gate.opened(g2);
    gate.firstSignal();
    error('now');
    expect(toCore, ['now']);
  });

  test('a skip that was undone (no open ever) stops dropping after the max wait', () {
    gate.bump();
    advance(29000);
    error('x');
    expect(toCore, isEmpty);
    advance(2000);
    error('y');
    expect(toCore, ['y']);
  });
}

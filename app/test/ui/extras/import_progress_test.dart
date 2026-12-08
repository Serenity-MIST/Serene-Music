import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/extras/import/progress_tracker.dart';

void main() {
  test('progress never goes backwards', () {
    var now = DateTime(2026, 12, 8, 12);
    final t = ImportProgressTracker(clock: () => now);
    expect(t.target, isNull);
    var last = 0.0;
    for (final e in [(0, 40), (3, 40), (2, 40), (3, 38), (7, 40), (7, 40), (5, 40), (40, 40)]) {
      now = now.add(const Duration(milliseconds: 700));
      t.update(e.$1, e.$2);
      expect(t.target!, greaterThanOrEqualTo(last));
      last = t.target!;
    }
    expect(t.target, 1.0);
  });

  test('a growing total never moves the bar back or shows more done than total', () {
    final t = ImportProgressTracker()..update(90, 100);
    expect(t.target, 0.9);
    t.update(95, 250);
    expect(t.total, 250);
    expect(t.target, 0.9); // 95/250 is lower, so the bar waits
    t.update(240, 250);
    expect(t.target, 0.96);
    expect(t.done, lessThanOrEqualTo(t.total));
  });

  test('done is capped at the total and not 100% before it gets there', () {
    final t = ImportProgressTracker()..update(10, 20);
    expect(t.target, 0.5);
    t.update(99, 20);
    expect(t.target, 1.0);
    expect(t.done, 20);
  });

  test('glide time follows the gap between events, within limits', () {
    var now = DateTime(2026, 12, 8, 12);
    final t = ImportProgressTracker(clock: () => now)..update(1, 10);
    for (var i = 2; i < 12; i++) {
      now = now.add(const Duration(seconds: 10));
      t.update(1 + i, 20);
    }
    expect(t.interval, ImportProgressTracker.maxInterval);
    for (var i = 0; i < 12; i++) {
      now = now.add(const Duration(milliseconds: 10));
      t.update(1, 20);
    }
    expect(t.interval, ImportProgressTracker.minInterval);
  });
}

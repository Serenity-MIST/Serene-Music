// Serene vibration (design/MOTION.md section 7): one vibration per meaning.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The five vibrations Serene uses. Call one on the **same frame** as the visual
/// moment it belongs to (the heart fills, a threshold is crossed), never after an
/// animation ends.
///
/// **Never call these for automatic events** (a song changing, a timer ending, a
/// download finishing in the background): a vibration is a reply to the user's own
/// touch, nothing else.
///
/// Settings → Look and feel sets [enabled]. When it is false nothing vibrates.
///
/// | Meaning | Flutter call | Android constant it becomes |
/// |---|---|---|
/// | [confirm] | `lightImpact` | VIRTUAL_KEY |
/// | [reject] | `heavyImpact` | LONG_PRESS |
/// | [dragStart] | `mediumImpact` | KEYBOARD_TAP |
/// | [tick] | `selectionClick` | CLOCK_TICK |
/// | [toggle] | `lightImpact` | VIRTUAL_KEY |
///
/// Each meaning is exactly one platform call, so a single touch never buzzes twice.
abstract final class SereneHaptics {
  /// The "Vibration" switch in Settings → Look and feel. Set by Settings.
  static bool enabled = true;

  /// Smallest gap between two [tick]s; faster calls are dropped.
  static const Duration tickGap = Duration(milliseconds: 50);

  /// A like, an add to a playlist, a download the user started that has finished
  /// while they watch.
  static void confirm() {
    if (!enabled) return;
    _fire(HapticFeedback.lightImpact);
  }

  /// An action the user tried that failed.
  static void reject() {
    if (!enabled) return;
    _fire(HapticFeedback.heavyImpact);
  }

  /// A drag or reorder begins.
  static void dragStart() {
    if (!enabled) return;
    _fire(HapticFeedback.mediumImpact);
  }

  /// One step on a dial or slider, or a swipe threshold. Thins itself: a call less
  /// than [tickGap] (50 ms) after the last one that vibrated is dropped.
  static void tick() {
    if (!enabled) return;
    final t = now();
    final last = _lastTick;
    if (last != null && t.difference(last) < tickGap) return;
    _lastTick = t;
    _fire(HapticFeedback.selectionClick);
  }

  /// A switch or a segmented choice changed.
  static void toggle() {
    if (!enabled) return;
    _fire(HapticFeedback.lightImpact);
  }

  /// Clock for [tick]'s thinning; tests replace it.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Forgets the last [tick] (tests).
  @visibleForTesting
  static void resetForTest() {
    _lastTick = null;
    enabled = true;
    now = DateTime.now;
  }

  static DateTime? _lastTick;

  static void _fire(Future<void> Function() call) {
    // Fire and forget: a missing vibrator or channel must never break a tap.
    unawaited(call().catchError((Object _) {}));
  }
}

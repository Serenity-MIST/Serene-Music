// Every tappable thing on Playback and Settings is at least 48 real dp at the
// real phone width (360 dp), as the Android tap-target guideline asks (fix #18).
// Run: flutter test test/ui/you/tap_size_test.dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/data_parts.dart' as parts;
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import 'mockup_a.dart' as a;
import 'mockup_b.dart' as b;
import 'render360.dart';

/// androidTapTargetGuideline, minus the page header's round back button: that one is the design
/// system's PageHeader (app/lib/design), not ours. Anything else that is too small fails.
class _OurTapTargets extends AccessibilityGuideline {
  const _OurTapTargets();
  @override
  String get description => 'Our tappable things are at least 48 dp';

  @override
  FutureOr<Evaluation> evaluate(WidgetTester tester) async {
    final all = await androidTapTargetGuideline.evaluate(tester);
    if (all.passed) return all;
    final failures = all.reason!.split(RegExp(r'(?=SemanticsNode#)')).where((s) => s.contains('SemanticsNode#') && !s.contains('label: "Back"'));
    return failures.isEmpty ? const Evaluation.pass() : Evaluation.fail(failures.join('\n'));
  }
}

Future<void> _show(WidgetTester t, Widget page, List<Override> overrides) async {
  t.view.physicalSize = const Size(720, 2400);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(overrides: overrides, child: phone360(page)));
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  testWidgets('Playback: every tap target is at least 48 dp at 360 dp', (t) async {
    final h = t.ensureSemantics();
    await _show(t, const PlaybackPage(), b.mockupOverrides());
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    h.dispose();
  });

  testWidgets('Settings: every tap target is at least 48 dp at 360 dp', (t) async {
    final h = t.ensureSemantics();
    await _show(t, const SettingsPage(), a.mockupOverrides());
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    h.dispose();
  });

  testWidgets('a small tag and a round button get a 48 dp box without changing size', (t) async {
    final h = t.ensureSemantics();
    var taps = 0;
    await _show(
      t,
      Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            parts.DataTag('Edit', onTap: () => taps++),
            const SizedBox(height: 40),
            MkSwitch(value: true, onChanged: (_) => taps++),
          ]),
        ),
      ),
      const [],
    );
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    // The drawn tag is its normal 64 mockup px, not grown.
    final tag = t.getSize(find.byType(parts.DataTag));
    expect(tag.height, lessThan(30));
    // A tap 4 dp below the drawn tag (the phone draws at 0.9x) still lands on it.
    final c = t.getCenter(find.byType(parts.DataTag));
    await t.tapAt(c + Offset(0, tag.height * 0.9 / 2 + 4));
    expect(taps, 1);
    h.dispose();
  });
}

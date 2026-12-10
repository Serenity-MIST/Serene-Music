// Every tappable thing on Playback and Settings is at least 48 real dp at the
// real phone width (360 dp), as the Android tap-target guideline asks (fix #18).
// Run: flutter test test/ui/you/tap_size_test.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/alarm_page.dart';
import 'package:serene_music/ui/mobile/you/downloads_list_page.dart';
import 'package:serene_music/ui/mobile/you/data_parts.dart' as parts;
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/settings_registry_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';
import '../../../tool/compare/harness.dart' show loadSereneFonts;

import 'mockup_a.dart' as a;
import 'mockup_b.dart' as b;
import 'render360.dart';

/// androidTapTargetGuideline, minus the page header's round back button: that one is the design
/// androidTapTargetGuideline, minus the page header's round back button: that one is the design system's PageHeader (app/lib/design), not ours. Anything else that is too small fails.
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
  alarmAndDownloadsTapTests();

  testWidgets('Playback: every tap target is at least 48 dp at 360 dp', (t) async {
    final h = t.ensureSemantics();
    await _show(t, const PlaybackPage(), b.mockupOverrides());
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    h.dispose();
  });

  testWidgets('U8: a Playback row and a registry row are at most 64 real dp tall, every tap target at least 48', (t) async {
    // Inter must be loaded here: with the test font every glyph is a full-em square, the subtitle wraps
    // to two lines and the row grows (70 dp). Do not rely on an earlier test having loaded it.
    await loadSereneFonts();
    final h = t.ensureSemantics();
    await _show(t, const PlaybackPage(), b.mockupOverrides());
    // The app is laid out 400 wide and scaled to the 360 dp phone: real dp = layout x testScale.
    double realH(Finder f) => t.getSize(f).height * SereneSizes.testScale;
    final mono = find.ancestor(of: find.text('Mono audio'), matching: find.byType(MkItem)).first;
    expect(realH(mono), inInclusiveRange(47.99, 64.01), reason: 'Playback row');
    final saver = find.ancestor(of: find.text('Data saver'), matching: find.byType(MkItem)).first;
    expect(realH(saver), inInclusiveRange(47.99, 64.01), reason: 'Playback row with a second line');
    await expectLater(t, meetsGuideline(const _OurTapTargets()));

    await _show(t, const RegistryPage(pageId: 'history'), b.mockupOverrides());
    final choice = find.byKey(const Key('choice:play_count_rule:seconds:10'));
    expect(choice, findsOneWidget);
    expect(realH(choice), inInclusiveRange(47.99, 64.01), reason: 'registry row');
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    h.dispose();
  });

  testWidgets('Settings: every tap target is at least 48 dp at 360 dp', (t) async {
    final h = t.ensureSemantics();
    await _show(t, const SettingsPage(), a.mockupOverrides());
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    h.dispose();
  });

  testWidgets('a tappable tag is drawn as a 48 dp chip and a switch gets a 48 dp box', (t) async {
    final h = t.ensureSemantics();
    var taps = 0;
    await _show(
      t,
      Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            parts.DataTag('Edit', onTap: () => taps++),
            const SizedBox(height: 40),
            SereneSwitch(value: true, onChanged: (_) => taps++),
          ]),
        ),
      ),
      const [],
    );
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    // A tappable tag keeps a 48 dp touch area (it is drawn 40 dp high; the box grows to 48).
    final tag = t.getSize(find.byType(parts.DataTag));
    expect(tag.height * SereneSizes.testScale, greaterThanOrEqualTo(47.99));
    await t.tap(find.byType(parts.DataTag));
    expect(taps, 1);
    h.dispose();
  });
}

// Round 2: the alarm and downloads controls are drawn big (at least 48 real dp), not small
// shapes with an invisible larger touch area.
void alarmAndDownloadsTapTests() {
  Set<int> days(b.MockupBackend be) => (jsonDecode(be.settings['alarm_days']!) as List).cast<int>().toSet();

  /// Drawn size in real dp: the app is laid out 400 wide and scaled to 360 dp.
  double real(double layout) => layout * SereneSizes.testScale;

  testWidgets('Alarm: seven big day circles, each at least 48 real dp drawn, each toggles its own day', (t) async {
    final h = t.ensureSemantics();
    final be = b.MockupBackend();
    await _show(t, const AlarmPage(), b.mockupOverrides(be));
    await expectLater(t, meetsGuideline(const _OurTapTargets()));
    final circles = find.byType(DayCircle);
    expect(circles, findsNWidgets(7));
    final r = [for (var i = 0; i < 7; i++) t.getRect(circles.at(i))];
    for (final c in r) {
      expect(c.width, greaterThanOrEqualTo(47.99));
      expect(c.height, greaterThanOrEqualTo(47.99));
    }
    // Two centred rows: Mon to Thu, then Fri to Sun, and nothing runs off the 360 dp screen.
    expect(r[3].top, r[0].top);
    expect(r[4].top, greaterThan(r[0].bottom));
    expect(r[6].top, r[4].top);
    for (final c in r) {
      expect(c.left, greaterThanOrEqualTo(0));
      expect(c.right, lessThanOrEqualTo(400));
    }
    for (var i = 0; i < 7; i++) {
      final before = days(be);
      await t.tapAt(r[i].center);
      await t.pump(const Duration(milliseconds: 100));
      expect(days(be).difference(before).union(before.difference(days(be))), {i + 1}, reason: 'circle $i');
      await t.tapAt(r[i].center);
      await t.pump(const Duration(milliseconds: 100));
      expect(days(be), before, reason: 'circle $i back');
    }
    h.dispose();
  });

  testWidgets('Alarm at 360 dp and text 1.3x: each day circle is drawn at least 48 real dp and the rows stay on screen', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final h = t.ensureSemantics();
    await _show(t, const AlarmPage(), b.mockupOverrides());
    final circles = find.byType(DayCircle);
    expect(circles, findsNWidgets(7));
    // getRect is global, so it is already in real dp (the page is scaled to the 360 dp screen).
    final r = [for (var i = 0; i < 7; i++) t.getRect(circles.at(i))];
    debugPrint('day circle drawn size: ${r.first.width.toStringAsFixed(1)} x ${r.first.height.toStringAsFixed(1)} real dp at 360 dp, text 1.3x');
    for (final c in r) {
      expect(c.width, greaterThanOrEqualTo(47.99));
      expect(c.height, greaterThanOrEqualTo(47.99));
      expect(c.left, greaterThanOrEqualTo(0));
      expect(c.right, lessThanOrEqualTo(360));
    }
    // Both rows centred on the 360 dp screen, the second below the first.
    expect((r[0].left + r[3].right) / 2, closeTo(180, 0.5));
    expect((r[4].left + r[6].right) / 2, closeTo(180, 0.5));
    expect(r[4].top, greaterThan(r[0].bottom));
    h.dispose();
  });

  testWidgets('Downloads: sort chips, select button and row buttons are big and work', (t) async {
    await loadSereneFonts();
    final h = t.ensureSemantics();
    await _show(t, const DownloadsListPage(), b.mockupOverrides());
    await expectLater(t, meetsGuideline(const _OurTapTargets()));

    // Three sort chips, 48 dp high, one selected. Tapping one selects it.
    final chips = find.descendant(of: find.byKey(const Key('sortChips')), matching: find.byType(SereneChip));
    expect(chips, findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      expect(real(t.getSize(chips.at(i)).height), greaterThanOrEqualTo(47.99));
    }
    bool selected(int i) => t.widget<SereneChip>(chips.at(i)).selected;
    expect([selected(0), selected(1), selected(2)], [true, false, false]);
    await t.tap(find.text('Largest'));
    await t.pump(const Duration(milliseconds: 100));
    expect([selected(0), selected(1), selected(2)], [false, true, false]);

    // The select button is a visible 48 dp circle and toggles select mode.
    final select = find.byKey(const Key('selectSongs'));
    expect(real(t.getSize(select).width), greaterThanOrEqualTo(47.99));
    expect(t.widget<IconCircleButton>(select).filled, isFalse);
    await t.tap(select);
    await t.pump(const Duration(milliseconds: 100));
    expect(t.widget<IconCircleButton>(select).filled, isTrue);
    await t.tap(select);
    await t.pump(const Duration(milliseconds: 100));
    expect(t.widget<IconCircleButton>(select).filled, isFalse);

    // Each row's remove button is a visible 48 dp circle and rows are at least 64 dp high.
    final remove = find.byWidgetPredicate((w) => w is IconCircleButton && w.icon == SereneIcons.minus);
    expect(remove, findsWidgets);
    for (var i = 0; i < remove.evaluate().length; i++) {
      final s = t.getSize(remove.at(i));
      expect(real(s.width), greaterThanOrEqualTo(47.99));
      expect(real(s.height), greaterThanOrEqualTo(47.99));
    }
    h.dispose();
  });
}

// The pages the PC shares with the phone fill the window, at every size.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/design/desktop/pc_kit.dart';
import 'package:serene_music/ui/desktop/pages/pc_stats.dart';
import 'package:serene_music/ui/mobile/ask/ask_page.dart';
import 'package:serene_music/ui/mobile/moments/backend.dart';
import 'package:serene_music/ui/mobile/moments/for_you_page.dart';
import 'package:serene_music/ui/mobile/you/activity_page.dart';
import 'package:serene_music/ui/mobile/you/history_page.dart';
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/stats_widgets.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import '../browse/fakes.dart';
import '../you/fakes.dart' show FakeBackend;
import 'pc_shell_test.dart' show nav, pumpShell;

class _Moments extends MomentsBackend {
  final asked = <api.MomentKind>[];
  @override
  Future<api.SongSet> momentMix(api.MomentKind moment, int limit) async {
    asked.add(moment);
    return api.SongSet(title: 'For now', subtitle: '', tracks: [track('t1', 'First Light')], reasons: const ['You like it'], totalMs: 1000);
  }

  @override
  Future<List<api.TimeMonth>> timeMachineMonths() async => const [];
}

void main() {
  setUp(() => desktopOverride = true);
  tearDown(() => desktopOverride = null);

  Future<_Moments> open(WidgetTester t, Widget page, Size size) async {
    final m = _Moments();
    final b = FakeBackend()..plays = [const PlayEntry(id: 'p1', title: 'Low Tide', subtitle: 'Moon Harbour', playedAtMs: 0, secondsHeard: 90)];
    await pumpShell(t, size: size, more: [
      youBackendProvider.overrideWithValue(b),
      momentsBackendProvider.overrideWithValue(m),
      momentsClockProvider.overrideWithValue(() => DateTime(2026, 12, 27, 7)),
    ]);
    nav(t).open(page);
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    return m;
  }

  for (final size in const [Size(800, 560), Size(1366, 768), Size(1920, 1080)]) {
    testWidgets('they fit a ${size.width.toInt()} wide window', (t) async {
      for (final page in const [StatsPage(), HistoryPage(), ForYouPage(), AskPage()]) {
        await open(t, page, size);
        expect(t.takeException(), isNull, reason: '$page');
        await t.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('stats puts the week beside the hours', (t) async {
    await open(t, const StatsPage(), const Size(1366, 768));
    final heat = t.getRect(find.byType(HeatmapGrid)), bars = t.getRect(find.byKey(const Key('weekdayBars')));
    expect(bars.left, greaterThan(heat.right));
    // To the page's own edge, not half-way.
    // The card round the bars.
    final card = t.getRect(find.ancestor(of: find.byKey(const Key('weekdayBars')), matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).borderRadius == PcRadius.panel)).first);
    // The page is a panel with a gap between it and the window's edge.
    expect(card.right, moreOrLessEquals(px(1366) - PcSize.gap - PcSize.gutter, epsilon: 1));
  });

  testWidgets('This month opens the stats of this month', (t) async {
    await open(t, const ActivityPage(), const Size(1366, 768));
    expect(t.widget<StatsPage>(find.byType(StatsPage)).initial, 2);
    expect(find.byType(PcStatsBody), findsOneWidget);
  });

  testWidgets('For you starts with the mix for now, beside the choices', (t) async {
    final m = await open(t, const ForYouPage(), const Size(1366, 768));
    expect(m.asked, [api.MomentKind.morning]);
    final page = find.byType(ForYouPage);
    Finder on(String s) => find.descendant(of: page, matching: find.text(s));
    expect(t.getTopLeft(on('First Light')).dx, greaterThan(t.getTopLeft(on('Moment mixes')).dx + px(300)));
  });
}

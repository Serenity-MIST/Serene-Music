import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart';
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';

import 'fixtures.dart';

void main() {
  setUpAll(loadInter);

  final haptics = <String>[];
  setUp(() {
    SereneHaptics.resetForTest();
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'HapticFeedback.vibrate') haptics.add(c.arguments as String);
      return null;
    });
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

  Widget ring() => Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox.square(
            dimension: 400,
            child: RingSeek(radius: 190, band: (40, 40), durationMs: 200000, onChanged: (_) {}, onEnd: (_) {}),
          ),
        ),
      );

  testWidgets('ring seek: dragStart at the start, a tick per 10 s mark', (t) async {
    await t.pumpWidget(ring());
    final c = t.getCenter(find.byType(RingSeek));
    final g = await t.startGesture(c + const Offset(190, 0)); // 3 o'clock, 50 s
    await t.pump(const Duration(milliseconds: 200));
    expect(haptics, isEmpty); // a touch alone is not a drag
    await g.moveTo(c + const Offset(180, 62)); // the drag begins (about 60 s)
    await t.pump();
    expect(haptics, ['HapticFeedbackType.mediumImpact']);
    await g.moveTo(c + const Offset(150, 120)); // past 70 s
    await t.pump();
    expect(haptics, ['HapticFeedbackType.mediumImpact', 'HapticFeedbackType.selectionClick']);
    await g.up();
    await t.pump();
    expect(haptics.length, 2); // letting go after a drag adds nothing
  });

  testWidgets('ring seek: a tap-seek gives one tick', (t) async {
    await t.pumpWidget(ring());
    await t.tapAt(t.getCenter(find.byType(RingSeek)) + const Offset(190, 0));
    await t.pump();
    expect(haptics, ['HapticFeedbackType.selectionClick']);
  });

  Future<void> open(WidgetTester t, int sec, {bool lyrics = false, RepeatMode repeat = RepeatMode.off}) async {
    useMockupView(t);
    // A tall phone (400 x 800 dp): the Up next bar needs room under the chips.
    t.view.physicalSize = const Size(1080, 2160);
    final snap = nowPlayingSnap(positionSec: sec).copyWith(queue: () => qstate(repeat: repeat));
    await t.pumpWidget(app(NowPlayingPage(showLyrics: lyrics), FakeBackend(), snap, scaffold: false));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1600));
    await t.pump(const Duration(milliseconds: 600));
  }

  testWidgets('up next shows in the last 20 s and opens the queue', (t) async {
    await open(t, 235);
    expect(find.textContaining('Up next · Salt Air · Mara Ellis'), findsOneWidget);
    await t.tap(find.textContaining('Up next ·'));
    await t.pump(const Duration(milliseconds: 800));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(QueuePage), findsOneWidget);
  });

  testWidgets('up next is hidden early, in lyrics view and with repeat one', (t) async {
    await open(t, 76);
    expect(find.textContaining('Up next ·'), findsNothing);
    await open(t, 235, lyrics: true);
    expect(find.textContaining('Up next ·'), findsNothing);
    await open(t, 235, repeat: RepeatMode.one);
    expect(find.textContaining('Up next ·'), findsNothing);
  });
}

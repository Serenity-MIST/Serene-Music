// Shared helpers for the design-piece tests (not a test itself).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

/// A 360 dp phone (SereneFit scale 0.9): 48 real dp = 53.33 layout units.
const fitScale = 0.9;
const minTapLayout = 48 / fitScale;

void usePhone(WidgetTester t) {
  t.view.physicalSize = const Size(720, 1480);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

/// The app shell the pieces are tested in. [reduced] is the phone's "remove animations".
Widget pieceApp(Widget child, {bool reduced = false, Alignment align = Alignment.center}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: sereneTheme(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: reduced), child: SereneFit(child: w!)),
      home: Scaffold(backgroundColor: SereneColors.ground, body: Align(alignment: align, child: child)),
    );

/// Records every HapticFeedback call as its type string, for example
/// `HapticFeedbackType.lightImpact`. Also resets [SereneHaptics] and gives its tick
/// thinning a clock that moves 100 ms per call, so ticks are not thinned away.
List<String> recordHaptics(WidgetTester t) {
  SereneHaptics.resetForTest();
  var clock = DateTime(2026, 12, 8);
  SereneHaptics.now = () => clock = clock.add(const Duration(milliseconds: 100));
  final log = <String>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') log.add(call.arguments as String);
    return null;
  });
  addTearDown(() {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    SereneHaptics.resetForTest();
  });
  return log;
}

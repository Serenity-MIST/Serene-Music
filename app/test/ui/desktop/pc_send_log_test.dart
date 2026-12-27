import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/diagnostics/log_sender.dart';
import 'package:serene_music/ui/desktop/pc_send_log.dart';

void main() {
  setUp(() => desktopOverride = true);
  tearDown(() => desktopOverride = null);

  testWidgets('says what went wrong, then shows the code', (t) async {
    t.view.physicalSize = const Size(504, 341);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var tries = 0;
    var closed = false;
    await t.pumpWidget(PcSendLogApp(
      send: () async => tries++ == 0 ? throw const LogSendFailure('No connection. Check your internet and try again') : 'K7QM-4XPA-9TRD',
      close: () => closed = true,
    ));
    await t.tap(find.byKey(const Key('sendLog')));
    await t.pumpAndSettle();
    expect(find.text('No connection. Check your internet and try again'), findsOneWidget);
    await t.tap(find.byKey(const Key('sendLog')));
    await t.pumpAndSettle();
    expect(find.text('K7QM-4XPA-9TRD'), findsOneWidget);
    await t.tap(find.text('Close'));
    expect(closed, isTrue);
    expect(t.takeException(), isNull);
  });
}

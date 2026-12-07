import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  testWidgets('SereneScaffold with no tint shows plain ground', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: sereneTheme(),
      home: const SereneScaffold(body: Text('plain')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('plain'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SereneScaffold tint can change from colour to none', (tester) async {
    Widget frame(Color? tint) => MaterialApp(
          theme: sereneTheme(),
          home: SereneScaffold(tint: tint, body: const Text('body')),
        );
    await tester.pumpWidget(frame(Colors.teal));
    await tester.pumpAndSettle();
    await tester.pumpWidget(frame(null));
    await tester.pumpAndSettle();
    expect(find.text('body'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

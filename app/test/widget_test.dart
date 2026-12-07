// Widget test that does not need the native Rust library: it renders the
// screen with a fixed greeting instead of calling into Rust.
import 'package:flutter_test/flutter_test.dart';

import 'package:serene_music/main.dart';

void main() {
  testWidgets('shows the title and the core greeting', (tester) async {
    await tester.pumpWidget(const SereneApp(greeting: 'Hello from test'));

    expect(find.text('Serene'), findsOneWidget);
    expect(find.text('Hello from test'), findsOneWidget);
    expect(find.text('Player test'), findsNothing);
  });

  testWidgets('shows the Player test button when the player is ready', (
    tester,
  ) async {
    await tester.pumpWidget(
      const SereneApp(greeting: 'Hello', playerReady: true),
    );

    expect(find.text('Player test'), findsOneWidget);
  });
}

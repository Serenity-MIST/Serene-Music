import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/screen_up.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  void to(AppLifecycleState s) => binding.handleAppLifecycleStateChanged(s);

  setUp(() => to(AppLifecycleState.hidden));
  tearDown(() => to(AppLifecycleState.resumed));

  test('a question asked before the screen exists is asked again when it opens', () async {
    var attached = false;
    var asked = 0;
    final answers = <String>[];
    Future<String> ask() async {
      asked++;
      return attached ? 'serene://auth' : throw MissingPluginException();
    }

    expect(await askScreen('link', ask, later: answers.add), null);
    expect(await askScreen('link', ask, later: answers.add), null); // still only one second ask
    expect(answers, isEmpty);
    attached = true;
    to(AppLifecycleState.inactive);
    to(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(answers, ['serene://auth']);
    expect(asked, 3);
    to(AppLifecycleState.inactive);
    to(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(answers, hasLength(1)); // and never a second time
  });

  test('with the screen there the answer comes at once and nothing is repeated', () async {
    to(AppLifecycleState.inactive);
    to(AppLifecycleState.resumed);
    expect(await askScreen('link', () async => 7, later: (_) => fail('asked twice')), 7);
  });

  test('onScreenUp waits for the screen', () {
    var n = 0;
    onScreenUp(() => n++);
    expect(n, 0);
    to(AppLifecycleState.inactive);
    to(AppLifecycleState.resumed);
    expect(n, 1);
    onScreenUp(() => n++);
    expect(n, 2);
  });
}

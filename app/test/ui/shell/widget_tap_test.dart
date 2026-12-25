import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/shell/quick_shortcuts.dart';

void main() {
  test('what a tap on a home-screen widget means', () {
    expect(QuickShortcut.widgetTap('open|playlist|p1'), (play: false, kind: 'playlist', id: 'p1'));
    expect(QuickShortcut.widgetTap('play||'), (play: true, kind: '', id: ''));
    expect(QuickShortcut.widgetTap('search'), isNull);
    expect(QuickShortcut.widgetTap('delete|playlist|p1'), isNull);
  });
}

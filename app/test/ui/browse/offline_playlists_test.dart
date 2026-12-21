import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';

import 'fakes.dart';

void main() {
  test('a playlist opens offline when at least one song is downloaded', () {
    final songs = [track('t1', 'One'), track('t2', 'Two'), track('t3', 'Three')];
    expect(playsOffline(songs, {'t2'}), isTrue, reason: 'one of three downloaded');
    expect(playsOffline(songs, {}), isFalse, reason: 'nothing downloaded');
    expect(playsOffline([track('t4', 'Four', local: true)], {}), isTrue, reason: 'a file on the phone');
    expect(playsOffline(const [], {'t1'}), isFalse, reason: 'empty playlist');
  });
}

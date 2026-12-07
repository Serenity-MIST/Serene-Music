import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

void main() {
  test('core errors never show raw', () {
    expect(plainError('AnyhowException(sync is not set up\n0: <unknown>\n1: <unknown>)'), "Sync isn't ready on this phone yet.");
    expect(plainError('AnyhowException(Invalid login credentials)'), "That email and password don't match.");
    expect(plainError('AnyhowException(error sending request: connection timed out)'), "No connection. Try again when you're online.");
    expect(plainError('AnyhowException(plugin crashed\nstack backtrace: ...)'), 'Plugin crashed.');
    expect(plainError(Exception('x' * 300)), 'Something went wrong. Try again.');
    expect(plainError(StateError('bad state')), 'Something went wrong. Try again.');
  });
}

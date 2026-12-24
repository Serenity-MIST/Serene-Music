/// What this device is called in the pages the phone and the PC share.
library;

/// Set in the Windows build (`--dart-define=SERENE_DESKTOP=true`), so it can
/// stand in constant widgets.
const isPc = bool.fromEnvironment('SERENE_DESKTOP');

const deviceWord = isPc ? 'PC' : 'phone';

/// What you do to a button here.
const tapWord = isPc ? 'click' : 'tap';
const tapWordFirst = isPc ? 'Click' : 'Tap';

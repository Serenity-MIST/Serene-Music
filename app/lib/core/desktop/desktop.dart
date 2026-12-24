/// Is this the PC app? Windows, or a Linux build made only to look at the PC
/// screens (`--dart-define=SERENE_DESKTOP=true`). Never true in widget tests,
/// which run on PCs but test the phone app, unless a test asks for it.
library;

import 'dart:io';

const _lookOnLinux = bool.fromEnvironment('SERENE_DESKTOP');

/// Tests set this to try the PC app.
bool? desktopOverride;

final bool _desktop = !Platform.environment.containsKey('FLUTTER_TEST') && (Platform.isWindows || (_lookOnLinux && Platform.isLinux));

bool get isDesktop => desktopOverride ?? _desktop;

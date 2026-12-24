/// Android can start Serene without its screen (a headset button, the widget, the media
/// service). The screen's side of the app (sign-in link, alarm launch, battery, permission
/// questions) isn't there yet, and a question asked then is lost. These ask again once it is.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'device_links.dart' show appLog;

/// Calls [then] once, when the app is on screen (now, if it already is).
void onScreenUp(void Function() then) {
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return then();
  late final AppLifecycleListener l;
  l = AppLifecycleListener(
    onResume: () {
      l.dispose();
      then();
    },
  );
}

final Set<String> _waiting = {};

/// [ask]'s answer. When the screen's side isn't there: null for now, and [later] gets the
/// answer once the app is on screen. Other failures are thrown as they are. Asked again
/// under the same name [what] meanwhile, it still asks only once.
Future<T?> askScreen<T>(String what, Future<T> Function() ask, {FutureOr<void> Function(T answer)? later}) async {
  try {
    return await ask();
  } on MissingPluginException {
    if (!_waiting.add(what)) return null;
    appLog('$what: started without the screen, asking again when it opens');
    onScreenUp(() async {
      _waiting.remove(what);
      try {
        final answer = await ask();
        await later?.call(answer);
      } catch (e) {
        appLog('$what failed: $e');
      }
    });
    return null;
  }
}

/// Long-press app-icon shortcuts (plan #78): Search, Liked songs, Resume, Calm mode.
/// Created at run time with `quick_actions` (no shortcuts.xml). Android only; a missing
/// plugin (tests, other platforms) is ignored.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:quick_actions/quick_actions.dart';

/// The shortcut types (what the plugin calls back with).
abstract final class QuickShortcut {
  static const search = 'search';
  static const liked = 'liked';
  static const resume = 'resume';
  static const calm = 'calm';

  /// From the home-screen widgets (WidgetKit.kt): `open|kind|id` shows a pin,
  /// `play|kind|id` plays a list again.
  static ({bool play, String kind, String id})? widgetTap(String type) {
    final p = type.split('|');
    if (p.length != 3 || !const {'open', 'play'}.contains(p[0])) return null;
    return (play: p[0] == 'play', kind: p[1], id: p[2]);
  }
}

/// Registers the four shortcuts and calls [onShortcut] with the type when one is used.
/// Safe to call anywhere; does nothing where shortcuts aren't supported.
Future<void> installQuickShortcuts(void Function(String type) onShortcut) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await const QuickActions().initialize(onShortcut);
  } catch (_) {/* no plugin here: no shortcuts */}
  await publishQuickShortcuts();
}

/// Hands the four shortcuts to Android. Again after the app icon changed: Android ties them
/// to the launcher entry that was on, and drops them with it.
Future<void> publishQuickShortcuts() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await const QuickActions().setShortcutItems(const [
      ShortcutItem(type: QuickShortcut.search, localizedTitle: 'Search'),
      ShortcutItem(type: QuickShortcut.liked, localizedTitle: 'Liked songs'),
      ShortcutItem(type: QuickShortcut.resume, localizedTitle: 'Resume'),
      ShortcutItem(type: QuickShortcut.calm, localizedTitle: 'Calm mode'),
    ]);
  } catch (_) {/* no plugin here: no shortcuts */}
}

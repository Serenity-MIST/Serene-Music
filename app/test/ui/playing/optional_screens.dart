/// Optional screens (null builder = skipped by screens_test.dart).
/// `lib/ui/mobile/playing/alarm_page.dart` and `menu_sheet.dart` exist, enable
/// the two imports and the two assignments below and `screens_test.dart` will
/// render `alarm` and `menu` instead of skipping them.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:serene_music/ui/mobile/playing/alarm_page.dart';
import 'package:serene_music/ui/mobile/playing/menu_sheet.dart';

/// Builds the alarm page, or null while it does not exist.
Widget Function()? alarmPageBuilder = () => const AlarmPage();

/// Opens the Now Playing menu sheet, or null while it does not exist.
Future<void> Function(BuildContext, WidgetRef)? openPlayingMenu = (c, ref) => showPlayingMenu(c, ref);

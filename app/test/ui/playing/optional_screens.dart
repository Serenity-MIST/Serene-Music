/// The Now Playing menu for screens_test.dart (null = skipped).
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:serene_music/ui/mobile/playing/menu_sheet.dart';

/// Opens the Now Playing menu sheet, or null while it does not exist.
Future<void> Function(BuildContext, WidgetRef)? openPlayingMenu = (c, ref) => showPlayingMenu(c, ref);

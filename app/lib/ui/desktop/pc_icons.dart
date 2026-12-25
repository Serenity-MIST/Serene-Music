/// Icons only the PC app uses, from the same set as the others.
library;

import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design/design.dart';

abstract final class PcIcons {
  static const back = SereneIconData('pc_back', lucide: LucideIcons.arrowLeft);
  static const forward = SereneIconData('pc_forward', lucide: LucideIcons.arrowRight);
  static const profile = SereneIconData('pc_profile', lucide: LucideIcons.circleUserRound);
  static const mini = SereneIconData('pc_mini', lucide: LucideIcons.pictureInPicture2);
  static const full = SereneIconData('pc_full', lucide: LucideIcons.maximize2);
  static const filter = SereneIconData('pc_filter', lucide: LucideIcons.listFilter);
  static const showFile = SereneIconData('pc_show_file', lucide: LucideIcons.folderOpen);
  static const watched = SereneIconData('pc_watched', lucide: LucideIcons.folderSync);
  static const history = SereneIconData('pc_history', lucide: LucideIcons.history);
  static const sources = SereneIconData('pc_sources', lucide: LucideIcons.blocks);
  static const liked = SereneIcons.heartSolid;
  static const again = SereneIconData('pc_again', lucide: LucideIcons.rotateCcw);
}

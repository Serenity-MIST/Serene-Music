/// The Playing screens' icons. Mockup icons come from the design system's
/// `SereneIcons`; the few it doesn't have are drawn here from the mockups'
/// inline SVG paths (24-unit grid, stroke 2.2, round caps and joins).
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:serene_music/design/design.dart';

/// One icon: a [SereneIconData] or an inline SVG body. [color] tints it.
class PIcon extends StatelessWidget {
  const PIcon(this.icon, {super.key, required this.size, this.color = SereneColors.ink, this.semanticLabel});
  final Object icon;
  final double size;
  final Color color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final i = icon;
    if (i is SereneIconData) return SereneIcon(i, size: size, color: color, semanticLabel: semanticLabel);
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">$i</svg>',
      width: size,
      height: size,
      theme: SvgTheme(currentColor: color),
      semanticsLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
    );
  }
}

const _s = 'stroke="currentColor" fill="none" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"';

abstract final class PIcons {
  static const chevronDown = SereneIcons.chevronDown;
  static const back = SereneIcons.back;
  static const more = SereneIcons.moreVertical;
  static const shuffle = SereneIcons.shuffle;
  static const previous = SereneIcons.skipPrevious;
  static const next = SereneIcons.skipNext;
  static const pause = SereneIcons.pause;
  static const play = SereneIcons.play;
  static const repeat = SereneIcons.repeatAlt; // Now Playing's repeat
  static const repeatChip = SereneIcons.repeat; // the queue chip's repeat
  static const repeatOne = SereneIcons.repeatOne;
  static const lyrics = SereneIcons.lyrics;
  static const calm = SereneIcons.calmWave;
  static const heartFilled = SereneIcons.heartFilled;
  static const heart = SereneIcons.heart;
  static const queue = SereneIcons.queueAdd;
  static const car = SereneIcons.car;
  static const close = SereneIcons.close;
  static const clock = SereneIcons.clock;
  static const dailyMix = SereneIcons.mix;
  static const fadeWave = SereneIcons.waveform;
  static const note = SereneIcons.musicNote;
  static const fadeIn = SereneIcons.fadeIn;
  static const volume = SereneIcons.volume;
  static const check = SereneIcons.checkBold;
  static const bookmark = SereneIcons.bookmark;
  static const playNext = SereneIcons.queueNext;
  static const share = SereneIcons.share;
  static const plus = SereneIcons.plus;
  static const moon = SereneIcons.moon;
  static const info = SereneIcons.info;

  // Not in SereneIcons (or drawn differently there), so kept as the mockup paths.
  /// Queue handle: two lines (board 03), SereneIcons.dragHandle has three.
  static const handle = '<path $_s d="M5 9h14M5 15h14"/>';
  static const alarm = '<g $_s><circle cx="12" cy="13" r="7"/><path d="M12 10v3l2 1.5M5 4L2.5 6.5M19 4l2.5 2.5"/></g>';
  static const swap = '<path $_s d="M7 4L3 8l4 4M3 8h14M17 20l4-4-4-4M21 16H7"/>';
  static const remove = '<g $_s><circle cx="12" cy="12" r="9"/><path d="M8 12h8"/></g>';

  /// Playing bars (amber, stroke 3), as in the queue's now-playing row.
  static const bars = '<path d="M5 20V12M10 20V6M15 20V10M20 20V15" stroke="currentColor" stroke-width="3" stroke-linecap="round" fill="none"/>';
}

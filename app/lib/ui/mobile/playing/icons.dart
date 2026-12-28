/// The Playing screens' icons: the design system's `SereneIcons`, with a few
/// aliases kept under their old Playing names.
library;

import 'package:flutter/widgets.dart';

import 'package:serene_music/design/design.dart';

/// One icon (a [SereneIconData]). [color] tints it.
class PIcon extends StatelessWidget {
  const PIcon(this.icon, {super.key, required this.size, this._color, this.semanticLabel});
  final Object icon;
  final double size;
  final Color? _color;
  Color get color => _color ?? SereneColors.ink;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final i = icon;
    if (i is SereneIconData) return SereneIcon(i, size: size, color: color, semanticLabel: semanticLabel);
    return sereneGlyph(i, size: size, color: color);
  }
}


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

  // Thin aliases, so the other Playing files compile unchanged.
  static const handle = SereneIcons.dragHandle2;
  static const alarm = SereneIcons.alarm;
  static const swap = SereneIcons.swap;
  static const remove = SereneIcons.remove;
  static const bars = SereneIcons.nowPlayingBars;
  static const minus = SereneIcons.minus;
}

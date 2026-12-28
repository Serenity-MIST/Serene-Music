/// The PC app's own pictures (assets/scenes): night places in shades of grey, given the
/// app's colour here. Made with scripts/scenes.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/themes/theme_now.dart';
import '../covers.dart' show SereneCover;
import '../theme/skin.dart';
import '../theme/theme_art.dart';
import 'pc_theme.dart';

/// Shades of grey become dark to light in the app's colour, turned [by] degrees.
ColorFilter _coloured(PcTheme theme, double by) {
  final dark = theme.near(by, 0.045, 0.7), light = theme.near(by, 0.93, 0.95);
  final mid = theme.near(by, 0.5, 0.72);
  // A straight line from dark to light, bent through the middle colour by a matrix as
  // near as a matrix gets: its ends are kept and the colour is strongest between them.
  List<double> row(double a, double m, double b) {
    final lift = (m - (a + b) / 2) * 0.55;
    return [b - a, 0, 0, 0, (a + lift) * 255];
  }

  return ColorFilter.matrix([...row(dark.r, mid.r, light.r), ...row(dark.g, mid.g, light.g), ...row(dark.b, mid.b, light.b), 0, 0, 0, 1, 0]);
}

/// The wide picture at the top of Home. One of ours is painted in the app's colour; the
/// user's own is shown as it is.
class PcScene extends StatelessWidget {
  const PcScene({super.key});
  @override
  Widget build(BuildContext context) {
    final scene = ThemeNow.instance.scene;
    if (scene != null) return ThemeScene(scene);
    final deep = Skin.or(PcTheme.worn.tone(0.05, 0.7), (s) => s.card);
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            const PcPictureArt(),
            // Quiet and dark at the left, where the words are.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [deep.withValues(alpha: 0.78), deep.withValues(alpha: 0.45), deep.withValues(alpha: 0)], stops: const [0, 0.45, 0.72]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A Home picture by itself: the chosen one, or [picture] to pick from.
class PcPictureArt extends StatelessWidget {
  const PcPictureArt({super.key, this.picture});
  final PcPicture? picture;
  @override
  Widget build(BuildContext context) {
    final p = picture ?? PcLook.picture.value;
    final own = PcLook.ownPicture.value;
    final plain = DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [PcTones.wash, PcTones.stuck])));
    if (p == PcPicture.none || p == PcPicture.own && own == null) return plain;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.hasBoundedWidth ? (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(1, 2560) : null;
        // The picture may have been a file that is gone, or not a picture at all.
        if (p == PcPicture.own) return Image.file(File(own!), fit: BoxFit.cover, cacheWidth: wide, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => plain);
        return ColorFiltered(
          colorFilter: _coloured(PcTheme.worn, 0),
          child: Image.asset(p.asset, fit: BoxFit.cover, alignment: Alignment.centerRight, cacheWidth: picture == null ? null : wide, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox.expand()),
        );
      },
    );
  }
}

/// A made-up cover on a PC, for a mix or a song with no picture. Each kind sits a little
/// to one side of the app's colour, so two next to each other are told apart.
class PcSceneCover extends StatelessWidget {
  const PcSceneCover(this.cover, {super.key});
  final SereneCover cover;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ColorFiltered(
      colorFilter: _coloured(PcTheme.worn, (cover.index * 5 % 9 - 4) * 7.0),
      child: Image.asset(
        'assets/scenes/${cover.name}.webp',
        fit: BoxFit.cover,
        cacheWidth: box.hasBoundedWidth ? (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(1, 720) : null,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    ),
  );
}

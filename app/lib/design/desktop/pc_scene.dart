/// The PC app's own pictures (assets/scenes): night places in shades of grey, given the
/// app's colour here. Made with scripts/scenes.
library;

import 'package:flutter/material.dart';

import '../covers.dart' show SereneCover;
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

/// The wide picture at the top of Home: a gate in the sea under the moon.
class PcScene extends StatelessWidget {
  const PcScene({super.key});
  @override
  Widget build(BuildContext context) {
    final deep = PcTheme.now.value.tone(0.05, 0.7);
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColorFiltered(
              colorFilter: _coloured(PcTheme.now.value, 0),
              child: Image.asset('assets/scenes/hero.webp', fit: BoxFit.cover, alignment: Alignment.centerRight, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox.expand()),
            ),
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

/// A made-up cover on a PC, for a mix or a song with no picture. Each kind sits a little
/// to one side of the app's colour, so two next to each other are told apart.
class PcSceneCover extends StatelessWidget {
  const PcSceneCover(this.cover, {super.key});
  final SereneCover cover;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ColorFiltered(
      colorFilter: _coloured(PcTheme.now.value, (cover.index * 5 % 9 - 4) * 7.0),
      child: Image.asset(
        'assets/scenes/${cover.name}.webp',
        fit: BoxFit.cover,
        cacheWidth: box.hasBoundedWidth ? (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(1, 720) : null,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    ),
  );
}

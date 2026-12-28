import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/themes/theme_package.dart' show ThemeArt;
import 'theme/theme_art.dart';

/// The Serene logo: the red five-petal plum blossom from
/// design/handoff/serene-design/logo/serene-logo.svg, drawn from the SVG itself.
/// Brand moments only (Home greeting, empty state, Recap, share card, splash).
class SereneLogo extends StatelessWidget {
  const SereneLogo({super.key, this.size = 84, this.semanticLabel = 'Serene', this.own = false});
  final double size;
  final String? semanticLabel;

  /// Serene's own blossom, also while a theme is on.
  final bool own;

  static const asset = 'assets/logo/serene-logo.svg';

  Widget get _drawn => SvgPicture.asset(asset, width: size, height: size, semanticsLabel: semanticLabel);

  @override
  Widget build(BuildContext context) => Semantics(
    label: own || themeArt(ThemeArt.mark) == null ? null : semanticLabel,
    child: own ? _drawn : ThemeOr(ThemeArt.mark, size: size, own: _drawn),
  );
}

/// Old name for [SereneLogo], kept so screens still build. Switch to [SereneLogo].
class BloomMark extends StatelessWidget {
  const BloomMark({super.key, this.size = 84});
  final double size;
  @override
  Widget build(BuildContext context) => SereneLogo(size: size);
}

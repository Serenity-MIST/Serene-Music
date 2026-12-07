import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The Serene logo: the red five-petal plum blossom from
/// design/handoff/serene-design/logo/serene-logo.svg, drawn from the SVG itself.
/// Brand moments only (Home greeting, empty state, Recap, share card, splash).
class SereneLogo extends StatelessWidget {
  const SereneLogo({super.key, this.size = 84, this.semanticLabel = 'Serene'});
  final double size;
  final String? semanticLabel;

  static const asset = 'assets/logo/serene-logo.svg';

  @override
  Widget build(BuildContext context) => SvgPicture.asset(asset, width: size, height: size, semanticsLabel: semanticLabel);
}

/// Old name for [SereneLogo], kept so screens still build. Switch to [SereneLogo].
class BloomMark extends StatelessWidget {
  const BloomMark({super.key, this.size = 84});
  final double size;
  @override
  Widget build(BuildContext context) => SereneLogo(size: size);
}

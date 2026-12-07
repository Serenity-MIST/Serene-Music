// The whole design gallery as one tall image: build/screens/design-gallery.png.
// (No mockup counterpart; the screen rebuilds in this folder are the side-by-sides.)
import 'package:flutter/material.dart';
import 'package:serene_music/design/gallery.dart';

import '../../../tool/compare/harness.dart';

void main() {
  compareTest('design-gallery', () => const _Tall(), mockup: 'none', statusBar: false, height: 1920 * 7);
}

class _Tall extends StatelessWidget {
  const _Tall();
  @override
  Widget build(BuildContext context) => const DesignGallery(animate: false);
}


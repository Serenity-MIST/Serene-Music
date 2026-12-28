/// The places a theme's pictures go: round the cover, in place of the heart, along the
/// player. Each shows the app's own when there is no theme, or when the theme has none.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/themes/theme_now.dart';
import '../../core/themes/theme_package.dart';
import 'effects.dart';
import 'skin.dart';

/// A picture from a theme's folder. One that cannot be drawn leaves nothing behind.
class ThemePicture extends StatelessWidget {
  const ThemePicture(this.file, {super.key, this.fit = BoxFit.contain, this.align = Alignment.center, this.width, this.height});
  final File file;
  final BoxFit fit;
  final Alignment align;
  final double? width, height;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // An update puts a new picture under the same name.
    key: ValueKey(ThemeNow.instance.theme.value?.package.version),
    child: file.path.endsWith('.svg')
        ? SvgPicture.file(file, fit: fit, alignment: align, width: width, height: height, errorBuilder: (_, _, _) => const SizedBox.shrink())
        : Image.file(file, fit: fit, alignment: align, width: width, height: height, filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
  );
}

File? themeArt(ThemeArt a) => ThemeNow.instance.art(a);

/// [own], or the theme's picture for [art] at [size].
class ThemeOr extends StatelessWidget {
  const ThemeOr(this.art, {super.key, required this.size, required this.own});
  final ThemeArt art;
  final double size;
  final Widget own;
  @override
  Widget build(BuildContext context) {
    final f = themeArt(art);
    return f == null ? own : SizedBox.square(dimension: size, child: ThemePicture(f, width: size, height: size));
  }
}

/// The theme's decoration round the big cover of the playing song. It turns once in 40
/// seconds while music plays, on a layer of its own, and stands still otherwise.
class ThemeCoverRing extends StatefulWidget {
  const ThemeCoverRing({super.key, required this.child, required this.playing, this.out = 14 / 192});
  final Widget child;
  final bool playing;

  /// How far it stands out, as a part of the cover's width.
  final double out;
  @override
  State<ThemeCoverRing> createState() => _ThemeCoverRingState();
}

class _ThemeCoverRingState extends State<ThemeCoverRing> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(seconds: 40));

  @override
  void initState() {
    super.initState();
    ThemeEffects.instance.covers.add(this);
  }

  @override
  void dispose() {
    ThemeEffects.instance.covers.remove(this);
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = themeArt(ThemeArt.ring);
    final turns = f != null && widget.playing && ThemeNow.instance.has(ThemePart.ringTurns) && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) && TickerMode.valuesOf(context).enabled;
    if (turns != _turn.isAnimating) turns ? _turn.repeat() : _turn.stop();
    return LayoutBuilder(
      builder: (context, box) {
        final by = box.biggest.isFinite ? box.biggest.shortestSide * widget.out : 0.0;
        return Stack(
          clipBehavior: Clip.none,
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (f != null)
              Positioned.fill(
                left: -by,
                top: -by,
                right: -by,
                bottom: -by,
                child: IgnorePointer(child: RepaintBoundary(child: RotationTransition(turns: _turn, child: RepaintBoundary(child: ThemePicture(f))))),
              ),
          ],
        );
      },
    );
  }
}

/// The top edge of the PC player bar: a small tile, over and over.
class ThemeBarEdge extends StatelessWidget {
  const ThemeBarEdge({super.key, required this.height});
  final double height;
  @override
  Widget build(BuildContext context) {
    final f = themeArt(ThemeArt.barEdge);
    if (f == null) return const SizedBox.shrink();
    return IgnorePointer(child: ExcludeSemantics(child: SizedBox(height: height, width: double.infinity, child: _Tiled(f, key: ValueKey(ThemeNow.instance.theme.value?.package.version)))));
  }
}

class _Tiled extends StatefulWidget {
  const _Tiled(this.file, {super.key});
  final File file;
  @override
  State<_Tiled> createState() => _TiledState();
}

class _TiledState extends State<_Tiled> {
  PictureInfo? _tile;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(_Tiled old) {
    super.didUpdateWidget(old);
    if (old.file.path != widget.file.path) _read();
  }

  Future<void> _read() async {
    final file = widget.file;
    try {
      final t = await vg.loadPicture(SvgStringLoader(await file.readAsString()), null);
      if (!mounted || file.path != widget.file.path) return t.picture.dispose();
      _tile?.picture.dispose();
      setState(() => _tile = t);
    } catch (_) {/* no edge, then */}
  }

  @override
  void dispose() {
    _tile?.picture.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _tile == null ? const SizedBox.shrink() : CustomPaint(painter: _TilePainter(_tile!));
}

class _TilePainter extends CustomPainter {
  _TilePainter(this.tile);
  final PictureInfo tile;
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.height / tile.size.height, w = tile.size.width * k;
    if (!k.isFinite || w < 2) return;
    canvas.clipRect(Offset.zero & size);
    canvas.scale(k);
    for (var x = 0.0; x < size.width; x += w) {
      canvas.drawPicture(tile.picture);
      canvas.translate(tile.size.width, 0);
    }
  }

  @override
  bool shouldRepaint(_TilePainter old) => old.tile != tile;
}

/// The theme's painting, with its branch or curtain in front and a quiet side for words.
class ThemeScene extends StatelessWidget {
  const ThemeScene(this.scene, {super.key, this.front = true});
  final File scene;
  final bool front;
  @override
  Widget build(BuildContext context) {
    final near = front ? themeArt(ThemeArt.heroFront) : null, s = Skin.now!;
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: s.card2),
            ThemePicture(scene, fit: BoxFit.cover, align: Alignment.centerRight),
            if (near != null) ThemePicture(near, fit: BoxFit.cover, align: Alignment.centerRight),
          ],
        ),
      ),
    );
  }
}

/// The painting at the top of a phone's Home, gone by the bottom.
class ThemeTopScene extends StatelessWidget {
  const ThemeTopScene(this.scene, {super.key});
  final File scene;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF000000), Color(0xB0000000), Color(0x00000000)], stops: [0, 0.3, 0.82]).createShader(r),
        child: SizedBox.expand(child: ThemePicture(scene, fit: BoxFit.cover, align: Alignment.centerRight)),
      ),
    ),
  );
}

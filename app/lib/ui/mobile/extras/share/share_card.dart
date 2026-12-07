/// The image card: cover, title, artist and the Serene mark, drawn off-screen
/// and turned into a PNG.
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../../core/bridge/bridge.dart' show EntityType;
import '../../../../design/design.dart';
import '../../browse/helpers.dart' show gradientFor, imageFor, tintFor;
import 'share_target.dart';

/// Card size in mockup units (1080 x 1350 px, so a pixel ratio of 2.7 gives
/// exactly that many pixels).
final double kCardWidth = dp(1080);
final double kCardHeight = dp(1350);

class ShareCard extends StatelessWidget {
  const ShareCard({super.key, required this.target, this.image});
  final ShareTarget target;
  final ImageProvider? image;

  @override
  Widget build(BuildContext context) {
    final gradient = gradientFor(target.id);
    final subtitle = target.artist;
    return SizedBox(
      width: kCardWidth,
      height: kCardHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: SereneColors.tintBg(tintFor(gradient)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: dp(90)),
          child: Column(
            children: [
              SizedBox(height: dp(110)),
              SereneTag(target.kindLabel, tone: TagTone.ghost),
              const Spacer(),
              CoverArt(
                image: image,
                gradient: target.type == EntityType.artist
                    ? SereneCovers.artist
                    : gradient,
                size: dp(640),
                shadow: true,
              ),
              const Spacer(),
              Text(
                target.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: SereneType.title.copyWith(fontSize: dp(78)),
              ),
              if (subtitle != null && subtitle.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: dp(14)),
                  child: Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.row.copyWith(
                      color: SereneColors.ink2,
                      fontSize: dp(48),
                    ),
                  ),
                ),
              SizedBox(height: dp(80)),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SereneLogo(size: dp(64)),
                  SizedBox(width: dp(20)),
                  Text(
                    'Serene',
                    style: SereneType.wordmark.copyWith(fontSize: dp(56)),
                  ),
                ],
              ),
              SizedBox(height: dp(100)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Draws the card off-screen and returns it as PNG bytes. The cover is loaded
/// first (up to 6 seconds); if it does not load the card shows the gradient.
Future<Uint8List> renderShareCard(
  BuildContext context,
  ShareTarget target,
) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final image = imageFor(target.imageUrl);
  if (image != null) {
    try {
      await precacheImage(image, context).timeout(const Duration(seconds: 6));
    } catch (_) {
      // Fall back to the gradient below.
    }
  }
  final key = GlobalKey();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -(kCardWidth + 200),
      top: 0,
      child: Material(
        type: MaterialType.transparency,
        child: RepaintBoundary(
          key: key,
          child: ShareCard(target: target, image: image),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage(pixelRatio: 2.7);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null) throw StateError('Could not draw the card.');
    return data.buffer.asUint8List();
  } finally {
    entry.remove();
  }
}

/// The cover of a playlist: its own cover when it has one (a real image, or a painted cover:// pick); otherwise a 2x2
/// mosaic of its songs' covers (4 links), the first song's cover (1 to 3), or the
/// made-up gradient stand-in.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/design.dart';
import 'feature_providers.dart';
import 'helpers.dart';

class PlaylistCover extends ConsumerWidget {
  const PlaylistCover({
    super.key,
    required this.id,
    required this.size,
    this.coverUrl,
    this.grey = false,
    this.shadow = false,
  });

  /// The playlist id (also picks the stand-in gradient).
  final String id;

  /// Its own cover link; the mosaic is only drawn when this is null or empty.
  final String? coverUrl;

  /// Diameter in layout dp.
  final double size;
  final bool grey;
  final bool shadow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A chosen cover wins: a real image (http, file or a path), or a painted cover:// name
    // from the cover picker. Only with none does the mosaic of the songs' covers show.
    final own = imageFor(coverUrl) != null || (coverUrl?.trim().startsWith(namedCoverPrefix) ?? false);
    // Mockup pixels for imageForSize (it takes the 1080-wide board's px).
    final px = size * 2.7;
    if (own) {
      return CoverArt(
        image: imageForSize(context, coverUrl, px),
        gradient: coverFor(coverUrl?.trim(), id),
        size: size,
        grey: grey,
        shadow: shadow,
      );
    }
    final urls = ref.watch(playlistCoverUrlsProvider(id)).value ?? const <String>[];
    final half = px / 2;
    final tiles = [
      for (final u in urls.take(4))
        if (imageForSize(context, u, half) != null) imageForSize(context, u, half)!,
    ];
    if (tiles.length >= 4) {
      Widget tile(ImageProvider i) => Image(
        image: i,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const ColoredBox(color: SereneColors.surface2),
      );
      Widget mosaic = ClipOval(
        child: SizedBox(
          key: const ValueKey('playlist-mosaic'),
          width: size,
          height: size,
          child: Column(
            children: [
              Expanded(child: Row(children: [Expanded(child: tile(tiles[0])), Expanded(child: tile(tiles[1]))])),
              Expanded(child: Row(children: [Expanded(child: tile(tiles[2])), Expanded(child: tile(tiles[3]))])),
            ],
          ),
        ),
      );
      if (grey) {
        mosaic = ColorFiltered(
          colorFilter: const ColorFilter.matrix(<double>[
            0.2126, 0.7152, 0.0722, 0, 0,
            0.2126, 0.7152, 0.0722, 0, 0,
            0.2126, 0.7152, 0.0722, 0, 0,
            0, 0, 0, 1, 0,
          ]),
          child: mosaic,
        );
      }
      if (shadow) {
        mosaic = DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.cover),
          child: mosaic,
        );
      }
      return mosaic;
    }
    // One to three links: the first alone. None: the stand-in.
    final first = urls.isEmpty ? null : urls.first;
    return CoverArt(
      image: imageForSize(context, first, px),
      // Not coverFor: the songs may still be loading, which is no missing cover.
      gradient: namedCover(first) ?? gradientFor(id),
      size: size,
      grey: grey,
      shadow: shadow,
    );
  }
}

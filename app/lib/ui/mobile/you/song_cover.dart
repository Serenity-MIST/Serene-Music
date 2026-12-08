/// A song's real cover for the Settings pages (fix: no made-up sample covers).
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../playing/playing_backend.dart' show coverImageFor, coverPaintFor;
import 'you_providers.dart';

/// The cover of a song: its artwork if it has any, otherwise the calm painted
/// cover from the title. Give the [track] if you already have it, or the [id] to look it up.
/// With neither (or an unknown id) it draws the calm default, never a random sample.
class SongCoverArt extends ConsumerWidget {
  const SongCoverArt({super.key, this.track, this.id, this.size = SereneSpace.rowCover});
  final api.Track? track;
  final String? id;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track ?? (id == null || id!.isEmpty ? null : ref.watch(songCoverProvider(id!)).value);
    return CoverArt(image: t == null ? null : coverImageFor(t), cover: coverPaintFor(t), size: size);
  }
}

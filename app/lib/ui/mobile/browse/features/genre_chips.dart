/// Genre chips on a mix page: tap one for a fresh 30-song mix of that genre.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show Track;
import '../../../../design/design.dart';
import '../actions.dart';
import 'home_extras.dart';
import 'mood_mix.dart';

/// The most common genres in [tracks], most first, written with a capital letter.
/// Same genre in different cases counts once.
List<String> commonGenres(List<Track> tracks, {int max = 6}) {
  final counts = <String, int>{};
  final names = <String, String>{};
  for (final t in tracks) {
    for (final g in t.genres) {
      final name = g.trim();
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      counts[key] = (counts[key] ?? 0) + 1;
      names.putIfAbsent(key, () => name[0].toUpperCase() + name.substring(1));
    }
  }
  final keys = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!) != 0 ? counts[b]!.compareTo(counts[a]!) : a.compareTo(b));
  return [for (final k in keys.take(max)) names[k]!];
}

class GenreChips extends ConsumerWidget {
  const GenreChips({super.key, required this.tracks});
  final List<Track> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final genres = commonGenres(tracks);
    if (genres.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: SereneFit.realDp(context, 16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader(title: 'Mix from one genre'),
        SizedBox(height: SereneFit.realDp(context, 12)),
        SizedBox(
          height: SereneFit.realDp(context, 56),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            itemCount: genres.length,
            separatorBuilder: (_, _) => SizedBox(width: SereneFit.realDp(context, 10)),
            itemBuilder: (_, i) => Center(child: SereneChip(label: genres[i], onTap: () => _make(context, ref, genres[i]))),
          ),
        ),
      ]),
    );
  }

  Future<void> _make(BuildContext context, WidgetRef ref, String genre) async {
    try {
      final list = await ref.read(homeExtrasBackendProvider).genreMix(genre);
      if (!context.mounted) return;
      await playGeneratedMix(context, ref, list, '$genre mix', emptyText: 'Not enough $genre songs yet.');
    } catch (e) {
      if (context.mounted) showToast(context, errorText(e, "Couldn't make that mix."));
    }
  }
}

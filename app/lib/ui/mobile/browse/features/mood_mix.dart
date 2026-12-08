/// Mood mixes (a row of big chips on Home: calm, focus, energy, sad, party) and the
/// shared "play a freshly made mix" helper that the genre chips use too.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show ContextType, MoodKind, PlayContext, Track;
import '../../../../design/design.dart';
import '../actions.dart';
import 'home_extras.dart';

const moodLabels = {
  MoodKind.calm: 'Calm',
  MoodKind.focus: 'Focus',
  MoodKind.energy: 'Energy',
  MoodKind.sad: 'Sad',
  MoodKind.party: 'Party',
};

/// Plays [tracks] as one-off mix called [title]; says so when there is nothing to play.
Future<void> playGeneratedMix(BuildContext context, WidgetRef ref, List<Track> tracks, String title, {String? emptyText}) async {
  if (tracks.isEmpty) {
    showToast(context, emptyText ?? 'Not enough songs for that yet.');
    return;
  }
  await playCollection(context, ref, tracks: tracks, ctx: PlayContext(contextType: ContextType.other, title: title));
}

/// Makes the mix for [mood] and plays it.
Future<void> playMoodMix(BuildContext context, WidgetRef ref, MoodKind mood) async {
  final label = moodLabels[mood]!;
  try {
    final tracks = await ref.read(homeExtrasBackendProvider).moodMix(mood);
    if (!context.mounted) return;
    await playGeneratedMix(context, ref, tracks, '$label mix', emptyText: 'No $label songs yet. Songs with genre tags and a tempo are used.');
  } catch (e) {
    if (context.mounted) showToast(context, errorText(e, "Couldn't make that mix."));
  }
}

/// The Home shelf: one chip per mood; tapping makes a 30-song mix and plays it.
class MoodShelf extends ConsumerWidget {
  const MoodShelf({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SizedBox(
        height: SereneFit.realDp(context, 56),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          itemCount: moodLabels.length,
          separatorBuilder: (_, _) => SizedBox(width: SereneFit.realDp(context, 10)),
          itemBuilder: (_, i) {
            final m = MoodKind.values[i];
            return Center(child: SereneChip(label: moodLabels[m]!, onTap: () => playMoodMix(context, ref, m)));
          },
        ),
      );
}

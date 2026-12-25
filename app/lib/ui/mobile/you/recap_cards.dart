import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/helpers.dart' show imageFor;
import 'stats_motion.dart';

/// A Recap card slot: the content sits in the middle of the screen, entering once when shown.
/// If a very large text size makes it taller than the screen it scrolls (never cut).
class RecapCardFrame extends StatelessWidget {
  const RecapCardFrame({super.key, required this.children, this.sidePad = 80});
  final List<Widget> children;

  /// Side padding in mockup px.
  final double sidePad;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: c.maxHeight),
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: dp(sidePad)),
            child: SereneRise(
              duration: SereneMotion.medium,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: children),
            ),
          ),
        ),
      ),
    ),
  );
}

TextStyle get _bigAmber => SereneType.hero.copyWith(fontSize: dp(190), height: 1, letterSpacing: dp(190) * -0.04, color: SereneColors.amber);

/// #56 "Your listening age": the decade most of the year's songs came from.
class ListeningAgeCard extends StatelessWidget {
  const ListeningAgeCard({super.key, required this.age});
  final api.ListeningAge age;
  @override
  Widget build(BuildContext context) {
    final maxShare = age.shareByDecade.fold<double>(0, (a, d) => math.max(a, d.share));
    return RecapCardFrame(children: [
      Text('Your listening age', style: SereneType.meta.copyWith(color: SereneColors.ink)),
      SizedBox(height: dp(24)),
      CountUpText(key: const Key('ageDecade'), value: age.peakDecade, format: (v) => '${v}s', style: _bigAmber),
      SizedBox(height: dp(24)),
      Text('Most of what you played came out in the ${age.peakDecade}s. A typical song was from ${age.medianReleaseYear}.', textAlign: TextAlign.center, style: SereneType.meta),
      SizedBox(height: dp(60)),
      for (final d in age.shareByDecade)
        if (d.share > 0)
          Padding(
            padding: EdgeInsets.only(bottom: dp(14)),
            child: Row(children: [
              SizedBox(width: dp(190), child: Text('${d.decade}s', style: SereneType.meta.tabular)),
              Expanded(
                child: _GrowBar(fraction: maxShare <= 0 ? 0 : d.share / maxShare, highlight: d.decade == age.peakDecade),
              ),
              SizedBox(width: dp(120), child: Text('${(d.share * 100).round()}%', textAlign: TextAlign.end, style: SereneType.meta.tabular)),
            ]),
          ),
    ]);
  }
}

/// A pill bar that grows to [fraction] of its width the first time it shows.
class _GrowBar extends StatelessWidget {
  const _GrowBar({required this.fraction, required this.highlight});
  final double fraction;
  final bool highlight;
  @override
  Widget build(BuildContext context) {
    final reduced = SereneMotion.reduced(context);
    return SizedBox(
      height: dp(20),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: reduced ? fraction : 0, end: fraction),
        duration: SereneMotion.long,
        curve: SereneMotion.enter,
        builder: (context, v, _) => Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: v.clamp(0.02, 1.0),
            child: DecoratedBox(
              decoration: BoxDecoration(color: highlight ? SereneColors.amber : SereneColors.ink20, borderRadius: SereneRadii.pill),
              child: const SizedBox(height: double.infinity),
            ),
          ),
        ),
      ),
    );
  }
}

/// #58 "Genres explored".
class GenresExploredCard extends StatelessWidget {
  const GenresExploredCard({super.key, required this.count, required this.topGenres});
  final int count;
  final List<String> topGenres;
  @override
  Widget build(BuildContext context) => RecapCardFrame(children: [
    Text('You explored', style: SereneType.meta.copyWith(color: SereneColors.ink)),
    SizedBox(height: dp(24)),
    CountUpText(key: const Key('genresCount'), value: count, format: (v) => '$v', style: _bigAmber),
    SizedBox(height: dp(12)),
    Text(count == 1 ? 'genre' : 'genres', style: SereneType.title),
    if (topGenres.isNotEmpty) ...[
      SizedBox(height: dp(40)),
      Text('Most of all: ${topGenres.take(3).join(' · ')}', textAlign: TextAlign.center, style: SereneType.meta),
    ],
  ]);
}

/// The three names to guess from: the real top artist plus two from the rest of the top five,
/// in a steady order for the year (so the page does not reshuffle when it rebuilds).
List<api.TopArtist> guessChoices(List<api.TopArtist> top, int seed) {
  if (top.length < 3) return const [];
  final others = top.skip(1).take(4).toList()..shuffle(math.Random(seed));
  return [top.first, ...others.take(2)]..shuffle(math.Random(seed + 1));
}

/// #57 "Guess first": pick who you think your top artist was, then see.
class GuessArtistCard extends StatefulWidget {
  const GuessArtistCard({super.key, required this.choices, required this.top});
  final List<api.TopArtist> choices;
  final api.TopArtist top;
  @override
  State<GuessArtistCard> createState() => _GuessArtistCardState();
}

class _GuessArtistCardState extends State<GuessArtistCard> {
  String? _picked;

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    final right = picked == widget.top.artist.id;
    return RecapCardFrame(children: [
      Text('Guess first', style: SereneType.meta.copyWith(color: SereneColors.ink)),
      SizedBox(height: dp(20)),
      Text('Who was your top artist this year?', textAlign: TextAlign.center, style: SereneType.title),
      SizedBox(height: dp(50)),
      if (picked == null)
        for (final c in widget.choices)
          Padding(
            padding: EdgeInsets.only(bottom: dp(20)),
            child: SecondaryButton(
              key: Key('guess:${c.artist.id}'),
              label: c.artist.name,
              expand: true,
              onPressed: () {
                SereneHaptics.toggle();
                setState(() => _picked = c.artist.id);
              },
            ),
          )
      else
        SereneRise(
          key: const Key('guessReveal'),
          duration: SereneMotion.medium,
          child: Column(children: [
            Text(right ? 'Yes!' : 'It was ${widget.top.artist.name}', key: const Key('guessResult'), textAlign: TextAlign.center, style: SereneType.hero.copyWith(color: SereneColors.amber)),
            SizedBox(height: dp(40)),
            CoverArt(image: imageFor(widget.top.artist.artworkUrl), cover: SereneCover.artist, size: dp(300)),
            SizedBox(height: dp(24)),
            Text(widget.top.artist.name, textAlign: TextAlign.center, style: SereneType.title),
            Text('${widget.top.plays} plays · ${widget.top.time.text}', style: SereneType.meta.tabular),
            SizedBox(height: dp(40)),
            Text('$tapWordFirst to carry on', style: SereneType.meta),
          ]),
        ),
    ]);
  }
}

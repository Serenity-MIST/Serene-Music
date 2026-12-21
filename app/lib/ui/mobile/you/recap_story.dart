/// The cards of "Your year in music" and the list builder that skips a card when its data is missing.
library;

import 'package:flutter/material.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/helpers.dart' show imageFor;
import 'device_types.dart';
import 'recap_cards.dart';
import 'stats_motion.dart';
import 'stats_widgets.dart';
import 'year_in_music_data.dart';
import 'you_common.dart' show lengthFromMs;

/// One card of the story: what it shows and the song its clip plays (null = silence).
class StoryCard {
  const StoryCard(this.id, this.track, this.child, {this.brand = true});

  /// Short name, used in the shared file name (`serene-year-in-music-<id>.png`).
  final String id;
  final api.Track? track;
  final Widget child;

  /// Show the small logo and "Your year in music" line (the opening card is its own title).
  final bool brand;
}

String _playsText(int n) => '$n ${n == 1 ? 'play' : 'plays'}';

/// The parts of the line under the total: plays, the device-kind split (all phones are one)
/// and the best streak (only when it ended in the last 12 months). The card keeps each part whole.
List<String> openingParts(YearInMusic d, List<api.Device> devices) {
  final split = typeBreakdown(d.summary.totals.perDevice, devices);
  return [
    _playsText(d.plays),
    if (split != null) for (final t in split) '${t.label} ${t.text}',
    if (d.bestStreakDays > 0) '${d.bestStreakDays}-day best streak',
  ];
}

int _percent(int part, int whole) => whole <= 0 ? 0 : (part * 100 / whole).round();

/// The nine cards in order (a card with no data is left out).
List<StoryCard> buildStoryCards(YearInMusic d, {required List<api.Device> devices, bool guessFirst = true, int seed = 0}) {
  final artist = d.artists.isEmpty ? null : d.artists.first;
  final song = d.tracks.isEmpty ? null : d.tracks.first;
  final genre = d.genres.isEmpty ? null : d.genres.first;
  final topSong = song?.track;
  final choices = guessFirst && artist != null ? guessChoices(d.artists, seed) : const <api.TopArtist>[];
  final age = listeningAgeFromTracks(d.tracks);
  final explored = genresCount(d.genres);
  return [
    StoryCard('opening', topSong, OpeningCard(total: d.summary.totals.total, parts: openingParts(d, devices), title: d.title, span: d.span), brand: false),
    if (choices.isNotEmpty && artist != null) StoryCard('guess', null, GuessArtistCard(choices: choices, top: artist)),
    if (artist != null) StoryCard('artist', clipForArtist(d.tracks, artist.artist.id), TopArtistCard(artist: artist)),
    if (song != null) StoryCard('song', song.track, TopSongCard(song: song)),
    if (d.tracks.isNotEmpty) StoryCard('top5', clipForTopFive(d.tracks), TopFiveCard(tracks: d.tracks.take(5).toList())),
    if (genre != null) StoryCard('genre', clipForGenre(d.tracks, genre.name) ?? topSong, TopGenreCard(genre: genre, percent: _percent(genre.plays, d.plays))),
    if (age != null) StoryCard('age', clipForDecade(d.tracks, age.peakDecade), ListeningAgeCard(age: age)),
    if (explored > 0)
      StoryCard(
        'genres',
        d.genres.length > 1 ? (clipForGenre(d.tracks, d.genres[1].name) ?? topSong) : topSong,
        GenresExploredCard(count: explored, topGenres: [for (final g in d.genres.take(3)) g.name]),
      ),
    StoryCard('summary', topSong, SummaryCard(data: d, artist: artist, song: song, genre: genre)),
  ];
}

Widget _fitted(Widget child) => FittedBox(fit: BoxFit.scaleDown, child: child);

TextStyle get _bigAmber => SereneType.hero.copyWith(fontSize: dp(190), height: 1, letterSpacing: dp(190) * -0.04, color: SereneColors.amber);
TextStyle get _label => SereneType.meta.copyWith(color: SereneColors.ink);

/// A name on one line that scrolls when it does not fit.
Widget _name(String text, TextStyle style, {TextAlign align = TextAlign.center}) => SizedBox(width: double.infinity, child: SereneMarquee(text, style: style, textAlign: align));

/// Card 1: the title, the 12-month span and the total time.
class OpeningCard extends StatelessWidget {
  const OpeningCard({super.key, required this.total, required this.parts, this.title = 'Your year in music', this.span = 'The last 12 months'});
  final String title;
  final String span;
  final api.DurationText total;
  final List<String> parts;
  @override
  Widget build(BuildContext context) => RecapCardFrame(children: [
    SereneLogo(size: dp(180)),
    SizedBox(height: dp(36)),
    Text(title, textAlign: TextAlign.center, style: SereneType.hero),
    SizedBox(height: dp(12)),
    Text(span, style: SereneType.meta),
    SizedBox(height: dp(90)),
    Text('You listened for', style: _label),
    SizedBox(height: dp(12)),
    _fitted(CountUpText(
      key: const Key('recapTotal'),
      value: total.ms.toInt(),
      format: (ms) => sereneLength(lengthFromMs(ms)),
      finalText: total.text,
      style: _bigAmber,
    )),
    SizedBox(height: dp(24)),
    // One Text per part in a Wrap: a part never splits mid-phrase, only between parts.
    Wrap(
      key: const Key('recapLine'),
      alignment: WrapAlignment.center,
      spacing: dp(12),
      children: [
        for (var i = 0; i < parts.length; i++) Text(i < parts.length - 1 ? '${parts[i]} ·' : parts[i], textAlign: TextAlign.center, style: SereneType.meta),
      ],
    ),
  ]);
}

/// Card 3: the top artist.
class TopArtistCard extends StatelessWidget {
  const TopArtistCard({super.key, required this.artist});
  final api.TopArtist artist;
  @override
  Widget build(BuildContext context) => RecapCardFrame(children: [
    Text('Your top artist', style: _label),
    SizedBox(height: dp(40)),
    Container(
      width: dp(580),
      height: dp(580),
      padding: EdgeInsets.all(dp(12)),
      decoration: const BoxDecoration(shape: BoxShape.circle, gradient: SweepGradient(colors: [SereneColors.bloom, SereneColors.amber, SereneColors.bloom])),
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: SereneColors.recapPlum, spreadRadius: dp(10))]),
        child: CoverArt(image: imageFor(artist.artist.artworkUrl), cover: SereneCover.artist, size: dp(550)),
      ),
    ),
    SizedBox(height: dp(48)),
    _name(artist.artist.name, SereneType.hero),
    SizedBox(height: dp(12)),
    Text('${_playsText(artist.plays)} · ${artist.time.text}', textAlign: TextAlign.center, style: SereneType.meta.copyWith(color: SereneColors.amber)),
  ]);
}

/// Card 4: the top song.
class TopSongCard extends StatelessWidget {
  const TopSongCard({super.key, required this.song});
  final api.TopTrack song;
  @override
  Widget build(BuildContext context) => RecapCardFrame(children: [
    Text('Your top song', style: _label),
    SizedBox(height: dp(40)),
    statCover(song.track.artworkUrl, id: song.track.id, size: dp(580)),
    SizedBox(height: dp(48)),
    _name(song.track.title, SereneType.hero),
    SizedBox(height: dp(8)),
    _name(song.track.artistDisplay, SereneType.meta),
    SizedBox(height: dp(24)),
    CountUpText(key: const Key('songPlays'), value: song.plays, format: _playsText, textAlign: TextAlign.center, style: SereneType.title.copyWith(color: SereneColors.amber)),
  ]);
}

/// Card 5: a short ranked list that rises in one by one.
class TopFiveCard extends StatelessWidget {
  const TopFiveCard({super.key, required this.tracks});
  final List<api.TopTrack> tracks;
  @override
  Widget build(BuildContext context) => RecapCardFrame(children: [
    Text('Your top 5 songs', textAlign: TextAlign.center, style: SereneType.title),
    SizedBox(height: dp(48)),
    for (var i = 0; i < tracks.length; i++)
      SereneRise(
        key: Key('top5:$i'),
        delay: SereneMotion.stagger * (i * 2),
        child: Padding(
          padding: EdgeInsets.only(bottom: dp(30)),
          child: Row(children: [
            SizedBox(width: dp(64), child: Text('${i + 1}', style: SereneType.title.copyWith(color: SereneColors.amber).tabular)),
            statCover(tracks[i].track.artworkUrl, id: tracks[i].track.id, size: dp(140)),
            SizedBox(width: dp(28)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _name(tracks[i].track.title, SereneType.rowStrong, align: TextAlign.start),
                _name(tracks[i].track.artistDisplay, SereneType.meta, align: TextAlign.start),
              ]),
            ),
            SizedBox(width: dp(20)),
            Text('${tracks[i].plays}', style: SereneType.meta.tabular),
          ]),
        ),
      ),
  ]);
}

/// Card 6: the top genre and its share of the plays.
class TopGenreCard extends StatelessWidget {
  const TopGenreCard({super.key, required this.genre, required this.percent});
  final api.TopGenre genre;
  final int percent;
  @override
  Widget build(BuildContext context) => RecapCardFrame(children: [
    Text('Your top genre', style: _label),
    SizedBox(height: dp(40)),
    _name(genre.name, SereneType.hero),
    SizedBox(height: dp(60)),
    _fitted(CountUpText(key: const Key('genrePercent'), value: percent, format: (v) => '$v%', style: _bigAmber)),
    SizedBox(height: dp(16)),
    Text('of everything you played', style: SereneType.meta),
    SizedBox(height: dp(8)),
    Text('${_playsText(genre.plays)} · ${genre.time.text}', textAlign: TextAlign.center, style: SereneType.meta),
  ]);
}

/// Card 9: the whole year in four lines. The one to share.
class SummaryCard extends StatelessWidget {
  const SummaryCard({super.key, required this.data, this.artist, this.song, this.genre});
  final YearInMusic data;
  final api.TopArtist? artist;
  final api.TopTrack? song;
  final api.TopGenre? genre;

  @override
  Widget build(BuildContext context) {
    final cover = dp(120);
    Widget lead(SereneIconData icon) => Container(
      width: cover,
      height: cover,
      decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amberSoft),
      child: SereneIcon(icon, size: cover * 0.46, color: SereneColors.amber),
    );
    Widget row({required Widget lead, required String label, required String value, String? trailing, bool amber = false}) => Padding(
      padding: EdgeInsets.only(bottom: dp(24)),
      child: Container(
        padding: EdgeInsets.fromLTRB(dp(16), dp(16), dp(40), dp(16)),
        decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
        child: Row(children: [
          lead,
          SizedBox(width: dp(28)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: SereneType.meta),
              _name(value, amber ? SereneType.rowStrong.copyWith(color: SereneColors.amber) : SereneType.rowStrong, align: TextAlign.start),
            ]),
          ),
          if (trailing != null) ...[
            SizedBox(width: dp(16)),
            Text(trailing, style: SereneType.meta.copyWith(color: SereneColors.amber).tabular),
          ],
        ]),
      ),
    );
    return RecapCardFrame(
      sidePad: 50,
      children: [
        Text(data.title, textAlign: TextAlign.center, style: SereneType.title),
        SizedBox(height: dp(8)),
        Text(data.span, style: SereneType.meta),
        SizedBox(height: dp(56)),
        row(lead: lead(SereneIcons.star), label: 'You listened for', value: data.summary.totals.total.text, trailing: _playsText(data.plays), amber: true),
        if (artist != null)
          row(
            lead: CoverArt(image: imageFor(artist!.artist.artworkUrl), cover: SereneCover.artist, size: cover),
            label: 'Top artist',
            value: artist!.artist.name,
            trailing: _playsText(artist!.plays),
          ),
        if (song != null)
          row(lead: statCover(song!.track.artworkUrl, id: song!.track.id, size: cover), label: 'Top song', value: song!.track.title, trailing: _playsText(song!.plays)),
        if (genre != null) row(lead: lead(SereneIcons.musicNote), label: 'Top genre', value: genre!.name, trailing: '${_percent(genre!.plays, data.plays)}%'),
      ],
    );
  }
}

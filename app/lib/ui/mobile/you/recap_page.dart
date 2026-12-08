import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/helpers.dart' show imageFor;
import 'recap_cards.dart';
import 'stats_motion.dart';
import 'device_types.dart';
import 'stats_widgets.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// The year as a story card (board 03): total, top artist, top song, top genre.
/// Laid out from the mockup's own positions, measured from under the status bar.
class RecapPage extends ConsumerStatefulWidget {
  const RecapPage({super.key, required this.year, this.guessFirst = true});
  final int year;

  /// Start on the "Guess first" card (when there are enough artists to guess from).
  final bool guessFirst;
  @override
  ConsumerState<RecapPage> createState() => _RecapPageState();
}

class _RecapPageState extends ConsumerState<RecapPage> {
  final _card = GlobalKey();
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    try {
      final boundary = _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/serene-recap-${widget.year}.png')..writeAsBytesSync(bytes.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'My ${widget.year} in music'));
    } catch (e) {
      if (mounted) showSereneMessage(context, plainError(e));
    }
  }

  /// One card at a time: Guess first, the story, listening age, genres explored.
  Widget _cards(api.YearRecap r) {
    void close() => Navigator.of(context).maybePop();
    final age = ref.watch(listeningAgeProvider(widget.year)).value;
    final genres = ref.watch(genresExploredProvider(widget.year)).value ?? 0;
    final choices = widget.guessFirst ? guessChoices(r.topArtists, r.year) : const <api.TopArtist>[];
    Widget closable(Widget card) => Stack(children: [
      Positioned.fill(child: card),
      Positioned(
        top: dp(60),
        right: dp(60),
        child: PressableSurface(onTap: close, circle: true, color: SereneColors.fill, width: SereneFit.atLeastReal(context, dp(96), SereneSizes.iconButton), height: SereneFit.atLeastReal(context, dp(96), SereneSizes.iconButton), alignment: Alignment.center, child: SereneIcon(SereneIcons.close, size: dp(44), color: SereneColors.ink)),
      ),
    ]);
    final pages = <Widget>[
      if (choices.isNotEmpty) closable(GuessArtistCard(choices: choices, top: r.topArtists.first)),
      SingleChildScrollView(child: RepaintBoundary(key: _card, child: _Story(r, devices: ref.watch(devicesProvider).value ?? const <api.Device>[], onShare: _share, onClose: close))),
      if (age != null) closable(ListeningAgeCard(age: age)),
      if (genres > 0) closable(GenresExploredCard(count: genres, topGenres: [for (final g in r.topGenres) g.name])),
    ];
    if (pages.length == 1) return pages.first;
    return Stack(children: [
      PageView(key: const Key('recapPages'), controller: _pages, onPageChanged: (i) => setState(() => _page = i), children: pages),
      Positioned(
        left: 0,
        right: 0,
        bottom: dp(40),
        child: IgnorePointer(
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < pages.length; i++)
              AnimatedContainer(
                duration: SereneMotion.reduced(context) ? Duration.zero : SereneMotion.short,
                curve: SereneMotion.move,
                margin: EdgeInsets.symmetric(horizontal: dp(8)),
                width: i == _page ? dp(48) : dp(16),
                height: dp(16),
                decoration: BoxDecoration(color: i == _page ? SereneColors.amber : SereneColors.ink20, borderRadius: SereneRadii.pill),
              ),
          ]),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final recap = ref.watch(recapProvider(widget.year));
    return Scaffold(
      backgroundColor: SereneColors.ground,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.64),
            radius: 1.541,
            colors: [SereneColors.recapWine, SereneColors.recapPlum, SereneColors.ground],
            stops: [0, 0.38, 0.75],
          ),
        ),
        child: SafeArea(
          child: asyncBody<api.YearRecap>(
            recap,
            (r) => r.totals.plays == 0
                ? Padding(padding: EdgeInsets.all(dp(60)), child: EmptyState(title: 'No recap yet', message: 'Nothing was played in ${r.year}.'))
                : _cards(r),
            loading: const SizedBox.shrink(),
            onRetry: () => ref.invalidate(recapProvider(widget.year)),
          ),
        ),
      ),
    );
  }
}

const _plum = SereneColors.recapPlum;

class _Story extends StatelessWidget {
  const _Story(this.r, {required this.devices, required this.onShare, required this.onClose});
  final List<api.Device> devices;
  final api.YearRecap r;
  final VoidCallback onShare, onClose;

  Widget _at(double top, Widget child, {double? left, double? right, double? width}) =>
      Positioned(top: dp(top), left: left == null ? null : dp(left), right: right == null ? null : dp(right), width: width == null ? null : dp(width), child: child);

  Widget _centered(double top, Widget child) => _at(top, Center(child: child), left: 0, width: 1080);

  @override
  Widget build(BuildContext context) {
    final artist = r.topArtists.isEmpty ? null : r.topArtists.first;
    final song = r.topTracks.isEmpty ? null : r.topTracks.first;
    final genre = r.topGenres.isEmpty ? null : r.topGenres.first;
    final types = typeBreakdownText(r.totals.perDevice, devices);
    final split = [?types, if (r.longestStreakDays > 0) '${r.longestStreakDays}-day best streak'].join(' · ');
    final amberStrong = SereneType.rowStrong.copyWith(color: SereneColors.amber);

    final capH = SereneFit.realDp(context, SereneSizes.rowH);
    final coverS = SereneFit.realDp(context, SereneSizes.rowCover);
    final tap = SereneFit.atLeastReal(context, dp(96), SereneSizes.iconButton);
    final shareH = SereneFit.realDp(context, SereneSizes.pillButton);
    Widget capsule({required Widget lead, required String label, required String value, required String trailing}) => Container(
      height: capH,
      padding: EdgeInsets.fromLTRB(dp(15), 0, dp(50), 0),
      decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
      child: Row(children: [
        lead,
        SizedBox(width: dp(28)),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: SereneType.meta),
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.rowStrong.copyWith(fontSize: dp(40))),
          ]),
        ),
        Text(trailing, style: amberStrong),
      ]),
    );

    return SizedBox(
      height: dp(1880),
      child: Stack(
        children: [
          // Story progress: round-capped strokes, third one filling.
          _at(20, SizedBox(height: dp(12), width: dp(960), child: const _StoryStrokes()), left: 60),
          _at(60, PressDip(scale: 0.9, child: PressableSurface(onTap: onClose, circle: true, color: SereneColors.fill, width: tap, height: tap, alignment: Alignment.center, child: SereneIcon(SereneIcons.close, size: dp(44), color: SereneColors.ink))), right: 60),
          _at(90, SereneLogo(size: dp(180)), left: 450),
          _centered(300, Text('Recap ${r.year}', style: SereneType.hero)),
          _centered(410, Text('Your year in music', style: SereneType.meta)),
          _centered(520, Text('You listened for', style: SereneType.meta.copyWith(color: SereneColors.ink))),
          _centered(
            560,
            CountUpText(
              value: r.totals.total.ms.toInt(),
              format: (ms) => sereneLength(lengthFromMs(ms)),
              finalText: r.totals.total.text,
              key: const Key('recapTotal'),
              style: SereneType.hero.copyWith(fontSize: dp(190), height: 1, letterSpacing: dp(190) * -0.04, color: SereneColors.amber),
            ),
          ),
          _centered(770, Text(split, style: SereneType.meta)),
          if (artist != null)
            _at(
              880,
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Container(
                  width: dp(300),
                  height: dp(300),
                  padding: EdgeInsets.all(dp(10)),
                  decoration: const BoxDecoration(shape: BoxShape.circle, gradient: SweepGradient(colors: [SereneColors.bloom, SereneColors.amber, SereneColors.bloom])),
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: _plum, spreadRadius: dp(8))]),
                    child: CoverArt(image: imageFor(artist.artist.artworkUrl), cover: SereneCover.artist, size: dp(280)),
                  ),
                ),
                SizedBox(width: dp(44)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text('Top artist', style: SereneType.meta),
                    SizedBox(height: dp(6)),
                    SereneMarquee(artist.artist.name, style: SereneType.hero.copyWith(fontSize: dp(80), height: 1.05)),
                    SizedBox(height: dp(10)),
                    Text('${artist.plays} plays · ${artist.time.text}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(color: SereneColors.ink)),
                  ]),
                ),
              ]),
              left: 60,
              width: 960,
            ),
          _at(
            1240,
            Column(children: [
              if (song != null)
                capsule(
                  lead: statCover(song.track.artworkUrl, id: song.track.id, size: coverS),
                  label: 'Top song',
                  value: song.track.title,
                  trailing: '${song.plays} ${song.plays == 1 ? 'play' : 'plays'}',
                ),
              if (song != null && genre != null) SizedBox(height: dp(24)),
              if (genre != null)
                capsule(
                  lead: Container(
                    width: coverS,
                    height: coverS,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amberSoft),
                    child: SereneIcon(SereneIcons.musicNote, size: coverS * 0.46, color: SereneColors.amber),
                  ),
                  label: 'Top genre',
                  value: genre.name,
                  trailing: r.totals.plays == 0 ? '' : '${(genre.plays * 100 / r.totals.plays).round()}%',
                ),
            ]),
            left: 60,
            width: 960,
          ),
          _at(
            1690,
            SizedBox(
              height: shareH,
              child: SerenePillButton(label: 'Share as image', icon: SereneIcons.share, iconSize: dp(44), expand: true, height: shareH, onPressed: onShare),
            ),
            left: 140,
            width: 800,
          ),
        ],
      ),
    );
  }
}

/// Five round-capped strokes: two done, the third part-filled in amber, two waiting.
class _StoryStrokes extends StatelessWidget {
  const _StoryStrokes();
  @override
  Widget build(BuildContext context) {
    Widget bar(Color c, {double? fill}) => Expanded(
      child: Center(
        child: SizedBox(
          height: dp(10),
          child: Stack(children: [
            Container(decoration: BoxDecoration(color: c, borderRadius: SereneRadii.pill)),
            if (fill != null)
              FractionallySizedBox(widthFactor: fill, child: Container(decoration: const BoxDecoration(color: SereneColors.amber, borderRadius: SereneRadii.pill))),
          ]),
        ),
      ),
    );
    const dim = SereneColors.ghostLine;
    return Row(children: [
      bar(SereneColors.ink),
      SizedBox(width: dp(10)),
      bar(SereneColors.ink),
      SizedBox(width: dp(10)),
      bar(dim, fill: 96 / 184),
      SizedBox(width: dp(10)),
      bar(dim),
      SizedBox(width: dp(10)),
      bar(dim),
    ]);
  }
}

// Visual check of every token and widget. Not used by the app itself.
import 'package:flutter/material.dart';
import 'design.dart';

/// `MaterialApp` wrapper so the gallery can be run directly: `runApp(const DesignGalleryApp())`.
class DesignGalleryApp extends StatelessWidget {
  const DesignGalleryApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(debugShowCheckedModeBanner: false, theme: sereneTheme(), builder: (context, child) => SereneFit(child: child!), home: const DesignGallery());
}

/// Scrolling page showing colours, type, sizes, motion, shadows and every shared widget.
class DesignGallery extends StatefulWidget {
  const DesignGallery({super.key, this.animate = true});

  /// Turn off looping animations (tests).
  final bool animate;
  @override
  State<DesignGallery> createState() => _DesignGalleryState();
}

class _DesignGalleryState extends State<DesignGallery> {
  bool toggle = true;
  double slider = 0.7;
  int seg = 1, chip = 0, nav = 2, choice = 0;
  final days = [true, true, true, true, true, false, false];

  Widget _h(String t) => Padding(padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(60), SereneSpace.gutter, dp(24)), child: Text(t, style: SereneType.section));
  Widget _p(Widget w) => Padding(padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: w);

  @override
  Widget build(BuildContext context) {
    final colours = <String, Color>{
      'ground': SereneColors.ground, 'surface': SereneColors.surface, 'surface-2': SereneColors.surface2, 'ink': SereneColors.ink,
      'ink2': SereneColors.ink2, 'ink3': SereneColors.ink3, 'line': SereneColors.line, 'amber': SereneColors.amber,
      'bloom': SereneColors.bloom, 'ok': SereneColors.ok, 'warn': SereneColors.warn, 'bad': SereneColors.bad, 'tint': SereneColors.tint,
    };
    final styles = <String, TextStyle>{
      'hero 96/900': SereneType.hero, 'title 64/700': SereneType.title, 'section 40/700': SereneType.section, 'row 36/400': SereneType.row,
      'row strong 34/700': SereneType.rowStrong, 'meta 29/400': SereneType.meta, 'lyrics 68/700': SereneType.lyrics, 'wordmark 150/900': SereneType.wordmark,
    };
    return Theme(
      data: sereneTheme(),
      child: Scaffold(
        body: SafeArea(
          child: ListView(padding: EdgeInsets.only(bottom: dp(200)), children: [
            const PageHeader(title: 'Design gallery'),
            _h('Colour'),
            _p(Wrap(spacing: dp(20), runSpacing: dp(20), children: [
              for (final e in colours.entries)
                Column(children: [
                  Container(width: dp(150), height: dp(150), decoration: BoxDecoration(color: e.value, shape: BoxShape.circle, border: Border.all(color: SereneColors.line))),
                  Text(e.key, style: SereneType.caption),
                ]),
            ])),
            _h('Type (Inter)'),
            _p(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final e in styles.entries) Text(e.key.split(' ').first == 'wordmark' ? 'Serene' : e.key, style: e.value)])),
            _h('Sizes and shadows'),
            _p(Wrap(spacing: dp(30), runSpacing: dp(20), crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('gutter ${SereneSpace.gutter.toStringAsFixed(1)}dp  pill ${SereneSpace.pillH.toStringAsFixed(1)}dp  chip ${SereneSpace.chipH.toStringAsFixed(1)}dp', style: SereneType.meta),
              CoverArt(size: dp(200), shadow: true),
              Container(width: dp(200), height: dp(100), decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill), alignment: Alignment.center, child: const Text('pill')),
              Container(width: dp(200), height: dp(100), decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group), alignment: Alignment.center, child: const Text('group')),
            ])),
            _h('Motion'),
            _p(Text('arrive 600ms expo.out  colour 900ms power2.inOut  exit 350ms power3.in  stagger 60ms', style: SereneType.meta)),
            _h('Logo'),
            _p(Row(children: [SereneLogo(size: dp(84)), SizedBox(width: dp(30)), SereneLogo(size: dp(200)), SizedBox(width: dp(30)), Flexible(child: Text('Serene', maxLines: 1, overflow: TextOverflow.clip, style: SereneType.wordmark.px(110)))])),
            _h('Covers (painted from the mockup CSS)'),
            _p(Wrap(spacing: dp(16), runSpacing: dp(16), children: [
              for (final c in SereneCover.values)
                Column(mainAxisSize: MainAxisSize.min, children: [CoverArt(cover: c, size: dp(170)), SizedBox(height: dp(8)), Text(c.name, style: SereneType.caption)]),
            ])),
            _h('Icons (${SereneIcons.all.length}, stroke 2.2)'),
            _p(Wrap(spacing: dp(22), runSpacing: dp(22), children: [for (final i in SereneIcons.all) SereneIcon(i, size: dp(56), color: SereneColors.ink2)])),
            _h('Buttons and chips'),
            _p(Wrap(spacing: dp(18), runSpacing: dp(18), crossAxisAlignment: WrapCrossAlignment.center, children: [
              PrimaryButton(label: 'Play', icon: SereneIcons.play, onPressed: () {}),
              SecondaryButton(label: 'Shuffle', icon: SereneIcons.shuffle, onPressed: () {}, outlined: true),
              SecondaryButton(label: 'Secondary', onPressed: () {}),
              const SerenePillButton(label: 'Amber', kind: ButtonKind.amber, onPressed: null),
              PrimaryButton(label: 'Small', small: true, onPressed: () {}),
              IconCircleButton(icon: SereneIcons.search, onPressed: () {}),
              IconCircleButton(icon: SereneIcons.plus, filled: true, onPressed: () {}),
              IconCircleButton(icon: SereneIcons.heartFilled, amber: true, onPressed: () {}),
              const SereneTag('Added by smart downloads'),
              const SereneTag('Check', tone: TagTone.ink),
              const SereneTag('playing', tone: TagTone.amber),
              const SereneTag('Search', tone: TagTone.outline),
              const SereneTag('ghost', tone: TagTone.ghost),
            ])),
            SizedBox(height: dp(30)),
            ChipRow(labels: const ['All', 'Mixes', 'Playlists', 'Albums', 'Artists'], selected: chip, onSelected: (i) => setState(() => chip = i)),
            SizedBox(height: dp(30)),
            _p(SegmentedChoice(options: const ['Normal', 'High', 'Very high'], selected: seg, onChanged: (i) => setState(() => seg = i))),
            SizedBox(height: dp(30)),
            _p(const SearchField(hint: 'Search settings')),
            _h('Track rows'),
            _p(const Column(children: [
              TrackRow(title: 'First Light', artist: 'Mara Ellis', duration: '3:48', downloaded: true),
              TrackRow(title: 'Drift Line', artist: 'Mara Ellis', duration: '4:12', downloaded: true, nowPlaying: true, liked: true),
              TrackRow(title: 'Green Hour', artist: 'Juno Vale', duration: '4:20', unavailableOffline: true, coverGradient: SereneCovers.bloom),
              TrackRow(title: 'Paper Lanterns', artist: 'Ossie Reed', duration: '5:02', coverGradient: SereneCovers.lantern),
            ])),
            _p(TrackRow(title: 'With more button', artist: 'Mara Ellis', duration: '3:31', coverGradient: SereneCovers.mist, onMore: () {}, onLikeTap: () {})),
            _h('Cards'),
            SizedBox(
              height: SereneSpace.capsuleH,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter), children: [
                const CapsuleCard(title: 'Daily Mix 1', subtitle: 'Mara Ellis +4', downloaded: true),
                SizedBox(width: dp(30)),
                CapsuleCard(title: 'Daily Mix 2', subtitle: 'Ossie Reed +5', tint: SereneColors.surface2, cover: SereneCover.lantern),
              ]),
            ),
            SizedBox(height: dp(40)),
            _p(Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              const AlbumCard(title: 'Low Tide', downloaded: true),
              AlbumCard(title: 'Liked Songs', cover: SereneCover.liked, icon: SereneIcons.heartCover, iconColor: SereneColors.ink),
              const ArtistCircle(name: 'Mara Ellis'),
              const AlbumCard(title: 'Offline', unavailable: true, gradient: SereneCovers.mist),
            ])),
            SizedBox(height: dp(30)),
            _p(Row(children: [const Expanded(child: MediaTile(title: 'Low tide mornings', subtitle: '21 of 38', downloaded: true)), SizedBox(width: dp(30)), const Expanded(child: MediaTile(title: 'Low Tide', subtitle: 'Album \u00b7 12', downloaded: true))])),
            SizedBox(height: dp(30)),
            _p(const TopResultCard(title: 'Drift Line', subtitle: 'Song \u00b7 Mara Ellis', playing: true, downloaded: true)),
            SizedBox(height: dp(30)),
            _p(MediaRow(title: 'Downloaded songs', subtitle: '14 songs saved on their own', pilled: true, cover: CoverArt(color: SereneColors.amberFaint, icon: SereneIcons.download, iconColor: SereneColors.amber))),
            _h('Section headers'),
            SectionHeader(title: 'Made for you', onSeeAll: () {}),
            SizedBox(height: dp(20)),
            const SectionHeader(title: 'Ready offline', trailingText: '21 items'),
            SizedBox(height: dp(20)),
            const SectionHeader(title: 'Needs a connection', dim: true),
            _h('Stats'),
            _p(const StatPill(label: 'All time', value: '18 d 6 h', caption: 'Phone 11 d 2 h \u00b7 PC 7 d 4 h', trailing: StreakDisc(days: 12), tint: SereneColors.tint)),
            SizedBox(height: dp(20)),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const AvatarRing(initial: 'S'),
              SizedBox(width: dp(30)),
              ProgressRing(progress: 0.62, size: dp(200), trackColor: SereneColors.track, child: Text('7.3 GB', style: SereneType.rowStrong)),
              SizedBox(width: dp(30)),
              const PluginBadge(letter: 'W', health: SourceHealth.ok),
              SizedBox(width: dp(16)),
              const PluginBadge(letter: 'K', health: SourceHealth.slow),
              SizedBox(width: dp(16)),
              const PluginBadge(letter: 'N', health: SourceHealth.down),
            ]),
            SizedBox(height: dp(20)),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              NowPlayingBars(animate: widget.animate),
              SizedBox(width: dp(30)),
              const DownloadedMark(),
              SizedBox(width: dp(30)),
              const RadioMark(on: true),
              SizedBox(width: dp(16)),
              const RadioMark(on: false),
              SizedBox(width: dp(30)),
              for (var i = 0; i < 7; i++) Padding(padding: EdgeInsets.only(right: dp(8)), child: DayCircle(label: 'MTWTFSS'[i], on: days[i], size: dp(80), onTap: () => setState(() => days[i] = !days[i]))),
            ]),
            _h('Settings'),
            _p(NavRow(icon: SereneIcons.playOutline, title: 'Playback', subtitle: 'Wi-Fi Very high \u00b7 Mobile High', onTap: () {})),
            SizedBox(height: dp(20)),
            _p(const NavRow(icon: SereneIcons.sync, title: 'Music sources', subtitleWidget: HealthLine(parts: [(SourceHealth.ok, '3 working'), (SourceHealth.slow, '1 slow'), (SourceHealth.down, '1 down')]))),
            const GroupLabel('Volume'),
            _p(SettingsGroup(children: [
              ToggleRow(title: 'Normalise volume', subtitle: 'Even out loud and quiet songs', value: toggle, onChanged: (v) => setState(() => toggle = v)),
              ToggleRow(title: 'Mono', value: !toggle, onChanged: (v) => setState(() => toggle = !v)),
              const NavRow(grouped: true, icon: SereneIcons.moon, title: 'Sleep timer', subtitle: 'Off'),
            ])),
            SizedBox(height: dp(30)),
            _p(SliderRow(title: 'Volume', valueLabel: '${(slider * 100).round()}%', value: slider, onChanged: (v) => setState(() => slider = v), startLabel: '0', endLabel: '100')),
            _p(ChoiceRow(title: 'Download over', options: const ['Wi-Fi', 'Wi-Fi and mobile'], selected: choice, onChanged: (i) => setState(() => choice = i))),
            _h('Bottom sheet (static)'),
            SheetScaffold(title: 'Sleep timer', trailing: const SereneTag('Turn off', tone: TagTone.outline), child: Text('Sheet body', style: TextStyle(color: SereneColors.ink2))),
            _h('States'),
            _p(const OfflinePill()),
            SizedBox(height: dp(30)),
            SizedBox(height: dp(900), child: const EmptyState(title: 'Nothing here yet', message: 'Serene comes with no music sources. Add one to search and stream, or play music already on this phone.', primaryLabel: 'Add a source', primaryIcon: SereneIcons.plus, secondaryLabel: 'Play files on this phone', secondaryIcon: SereneIcons.folder)),
            SizedBox(height: dp(1000), child: ErrorState(title: "Couldn't load this album", message: "Oakline, the source for this album, isn't answering.", onRetry: () {}, footer: const SubtitleLine('4 songs from it are on this phone and still play', downloaded: true))),
            SizedBox(height: dp(900), child: LoadingSkeleton(animate: widget.animate)),
            _h('Page chrome'),
            _p(const PageHeader(title: 'Settings', onBack: _noop, padding: EdgeInsets.zero)),
            SizedBox(height: dp(30)),
            _p(const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.4)),
            SizedBox(height: dp(30)),
            _p(SereneNavBar(index: nav, onChanged: (i) => setState(() => nav = i))),
          ]),
        ),
      ),
    );
  }
}

void _noop() {}

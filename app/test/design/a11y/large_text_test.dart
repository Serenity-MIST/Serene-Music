// #90: the largest Android font size (text scale 2.0) on a 360 dp phone. Every design
// widget must lay out with no overflow error, and controls whose label can wrap must
// not cut it to one line with "...".
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

/// Widgets in a 360 dp wide column, as a screen would hold them.
Widget box(Widget child, {double w = 360}) => SizedBox(width: w, child: child);

final gallery = <String, Widget Function()>{
  'PageHeader with back and actions': () => box(PageHeader(title: 'A rather long page title', subtitle: 'and a subtitle that goes on', onBack: () {}, actions: [IconCircleButton(icon: SereneIcons.plus, onPressed: () {}), IconCircleButton(icon: SereneIcons.search, onPressed: () {})])),
  'PrimaryButton': () => box(PrimaryButton(label: 'Add a music source', icon: SereneIcons.plus, onPressed: () {}, expand: true)),
  'PrimaryButton shrink-wrapped': () => PrimaryButton(label: 'Add a music source to begin', onPressed: () {}),
  'SecondaryButton outlined': () => box(SecondaryButton(label: 'Play files on this phone', icon: SereneIcons.folder, outlined: true, expand: true, onPressed: () {})),
  'SecondaryButton small': () => SecondaryButton(label: 'Turn off', small: true, onPressed: () {}),
  'IconCircleButton': () => IconCircleButton(icon: SereneIcons.close, onPressed: () {}),
  'SereneChip': () => SereneChip(label: 'Albums and playlists', selected: true, onTap: () {}),
  'ChipRow': () => box(ChipRow(labels: const ['All', 'Songs', 'Albums', 'Playlists', 'Artists'], selected: 1, onSelected: (_) {})),
  'SegmentedChoice': () => box(SegmentedChoice(options: const ['Week', 'Month', 'Year'], selected: 0, onChanged: (_) {})),
  'SereneSegmented': () => box(SereneSegmented<int>(segments: const [SereneSegment(0, 'Wi-Fi'), SereneSegment(1, 'Mobile data')], selected: 0, onChanged: (_) {})),
  'SearchField': () => box(SearchField(hint: 'Search in playlist', controller: TextEditingController(text: 'blue'), onClear: () {})),
  'SearchField settings': () => box(const SearchField(hint: 'Search settings', settings: true)),
  'SereneSwitch': () => SereneSwitch(value: true, onChanged: (_) {}),
  'SereneSlider': () => box(SereneSlider(value: 0.4, onChanged: (_) {})),
  'TrackRow': () => box(TrackRow(title: 'A song with a really long title indeed', artist: 'An artist with a long name', duration: '3:48', liked: true, downloaded: true, onTap: () {}, onMore: () {}, onLikeTap: () {})),
  'TrackRow playing, ranked': () => box(TrackRow(title: 'Low Tide', artist: 'Ana', rank: 3, nowPlaying: true, onTap: () {}, onMore: () {})),
  'MediaRow pilled': () => box(MediaRow(title: 'Evening Calm', subtitle: '12 songs', cover: const CoverArt(title: 'Evening'), trailing: const Icon(Icons.chevron_right), pilled: true, onTap: () {})),
  'AlbumCard': () => AlbumCard(title: 'A really long album name', subtitle: 'Artist', onTap: () {}),
  'ArtistCircle': () => ArtistCircle(name: 'An artist with a long name', onTap: () {}),
  'CapsuleCard': () => CapsuleCard(title: 'Daily Mix 1', subtitle: 'Ana, Ben and more', onTap: () {}),
  'MediaTile': () => box(MediaTile(title: 'Ready offline for later', subtitle: '21 items', onTap: () {})),
  'TopResultCard': () => box(TopResultCard(title: 'Low Tide', subtitle: 'Song, Ana', onTap: () {}, onPlayPause: () {})),
  'PlayDisc': () => PlayDisc(playing: false, onPressed: () {}),
  'SectionHeader': () => box(SectionHeader(title: 'Recently played songs', onSeeAll: () {})),
  'StatPill': () => box(const StatPill(label: 'This week', value: '6 h 40 min', caption: 'up on last week')),
  'ListeningCapsule': () => box(const ListeningCapsule(label: 'All time', value: '412 h', caption: 'since you joined', streakDays: 12)),
  'StreakDisc': () => const StreakDisc(days: 12),
  'SereneNavBar': () => box(SereneNavBar(index: 0, onChanged: (_) {})),
  'OfflinePill': () => box(const OfflinePill()),
  'EmptyState': () => SizedBox(width: 360, height: 760, child: EmptyState(title: 'Nothing here yet', message: 'Add a music source to start listening.', primaryLabel: 'Add a source', onPrimary: () {}, secondaryLabel: 'Play files on this phone', onSecondary: () {})),
  'ErrorState': () => SizedBox(width: 360, height: 760, child: ErrorState(title: "Couldn't load this album", subtitle: 'Low Tide, Ana', message: 'Check your connection and try again.', onRetry: () {})),
  'LoadingSkeleton': () => const SizedBox(width: 360, height: 760, child: LoadingSkeleton(animate: false)),
  'SereneEmptyState': () => SizedBox(width: 360, height: 700, child: SereneEmptyState(message: 'No downloads yet. Find something to keep.', actionLabel: 'Browse', onAction: () {})),
  'GroupLabel + SettingsGroup': () => box(Column(children: [
        const GroupLabel('Wake up to'),
        SettingsGroup(children: [
          ToggleRow(title: 'Normalise volume', subtitle: 'Keeps songs at the same loudness', value: true, onChanged: (_) {}),
          NavRow(icon: SereneIcons.download, title: 'Downloads', subtitle: 'Wi-Fi only, 4 GB limit', grouped: true, onTap: () {}),
          NavRow(title: 'Music sources', subtitle: 'Three working', icon: SereneIcons.globe, onTap: () {}),
        ]),
      ])),
  'NavRow pill': () => box(NavRow(icon: SereneIcons.settings, title: 'Playback', subtitle: 'Fade, balance and more', onTap: () {})),
  'ChoiceRow': () => box(ChoiceRow(title: 'Download quality', options: const ['Low', 'Normal', 'High'], selected: 1, onChanged: (_) {})),
  'SliderRow': () => box(SliderRow(title: 'Storage limit for downloads', valueLabel: '4.0 GB', value: 0.4, startLabel: '1 GB', endLabel: '64 GB', onChanged: (_) {})),
  'SereneTag': () => SereneTag('Connected', tone: TagTone.amber, onTap: () {}),
  'DayCircle row': () => box(Row(children: [for (final d in ['M', 'T', 'W', 'T', 'F', 'S', 'S']) Expanded(child: Center(child: DayCircle(label: d, on: true)))])),
  'PluginBadge and AvatarRing': () => const Row(mainAxisSize: MainAxisSize.min, children: [PluginBadge(letter: 'S', health: SourceHealth.ok), SizedBox(width: 20), AvatarRing(initial: 'A')]),
  'HealthLine': () => box(const HealthLine(parts: [(SourceHealth.ok, '3 working'), (SourceHealth.slow, '1 slow'), (SourceHealth.down, '1 down')])),
  'SheetScaffold': () => box(SheetScaffold(title: 'Sleep timer', child: Column(children: [for (final m in ['15 min', '30 min']) NavRow(title: m, chevron: false, onTap: () {})]))),
  'SereneDialogScaffold': () => box(SereneDialogScaffold(title: 'Remove this playlist?', subtitle: 'The songs stay in your library.', actions: [SereneDialogAction('Remove', () {}), SereneDialogAction('Cancel', () {}, kind: SereneDialogActionKind.secondary)])),
  'MadeForYouHero': () => box(MadeForYouHero(title: 'Daily Mix 1 with a long name', subtitle: 'Ana, Ben, Cora and more', cover: SereneCover.lowTide, onPlay: () {}, onTap: () {})),
  'JumpBackInGrid': () => box(JumpBackInGrid(items: [JumpBackInItem(title: 'Low Tide', subtitle: 'Album', cover: SereneCover.lowTide, onTap: () {}), JumpBackInItem(title: 'Evening Calm with a long name', subtitle: 'Playlist', cover: SereneCover.lantern, onTap: () {})])),
  'SereneMarquee': () => box(const SereneMarquee('A very long title that will scroll')),
};

/// Widgets whose label can wrap: it must never be cut to one line with "...".
const mustWrap = {
  'PrimaryButton',
  'PrimaryButton shrink-wrapped',
  'SecondaryButton outlined',
  'SecondaryButton small',
  'SereneChip',
  'SegmentedChoice',
  'SereneSegmented',
  'ChoiceRow',
  'SereneTag',
  'OfflinePill',
  'EmptyState',
  'ErrorState',
  'SereneEmptyState',
  'SereneDialogScaffold',
  'GroupLabel + SettingsGroup',
  'NavRow pill',
  'SliderRow',
  'HealthLine',
  'StatPill',
};

/// Full reports of every error the framework raised (they name the widget that overflowed).
final List<String> reports = [];

Future<void> pumpAtLargest(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(360, 800);
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(() {
    t.view.reset();
    t.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await t.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: sereneTheme(),
    builder: (c, w) => SereneFit(child: w!),
    home: Scaffold(body: SingleChildScrollView(child: Align(alignment: Alignment.topLeft, child: child))),
  ));
  await t.pump(const Duration(milliseconds: 100));
}

/// Texts that were cut to a single line with an ellipsis (or clipped) at this scale.
List<String> cutTexts(WidgetTester t) {
  final cut = <String>[];
  void visit(RenderObject r) {
    if (r is RenderParagraph && r.didExceedMaxLines) cut.add(r.text.toPlainText());
    r.visitChildren(visit);
  }

  visit(t.binding.renderViews.first);
  return cut;
}

void main() {
  for (final e in gallery.entries) {
    testWidgets('${e.key} holds up at the largest text size', (t) async {
      reports.clear();
      final old = FlutterError.onError;
      FlutterError.onError = (d) => reports.add(d.toString().split('\n').take(60).join('\n'));
      try {
        await pumpAtLargest(t, e.value());
      } finally {
        FlutterError.onError = old;
      }
      final errors = <Object>[];
      Object? x;
      while ((x = t.takeException()) != null) {
        errors.add(x!);
      }
      expect(reports, isEmpty, reason: reports.join('\n----\n'));
      expect(errors, isEmpty, reason: errors.map((x) => (x is FlutterError ? x.toStringDeep() : x.toString()).split('\n').take(45).join('\n')).join('\n----\n'));
      if (mustWrap.contains(e.key)) {
        expect(cutTexts(t), isEmpty, reason: 'cut to one line: ${cutTexts(t)}');
      }
    });
  }

  testWidgets('the scale really is 2.0 in the harness', (t) async {
    await pumpAtLargest(t, Builder(builder: (c) => Text('${MediaQuery.textScalerOf(c).scale(10)}')));
    expect(find.text('20.0'), findsOneWidget);
  });
}

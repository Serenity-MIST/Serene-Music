// #87 / #88: every design control has a spoken name, the right role and state, and the
// decorative art stays out of the screen reader's way.
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> pump(WidgetTester t, Widget child, {Size size = const Size(360, 800)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: sereneTheme(),
    builder: (c, w) => SereneFit(child: w!),
    home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
  ));
}

SemanticsNode node(WidgetTester t, Finder f) => t.getSemantics(f.first);

/// Every node under the root, with its data.
List<SemanticsData> allNodes(WidgetTester t, {Finder? from}) {
  final out = <SemanticsData>[];
  void walk(SemanticsNode n) {
    out.add(n.getSemanticsData());
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  SemanticsNode root = t.getSemantics(from ?? find.byType(Scaffold).first);
  while (root.parent != null) {
    root = root.parent!;
  }
  walk(root);
  return out;
}

void main() {
  group('names and roles', () {
    testWidgets('icon-only buttons are named from their icon, or from the label you pass', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Row(mainAxisSize: MainAxisSize.min, children: [
        IconCircleButton(icon: SereneIcons.back, onPressed: () {}),
        IconCircleButton(icon: SereneIcons.close, onPressed: () {}),
        IconCircleButton(icon: SereneIcons.moreHorizontal, onPressed: () {}),
        IconCircleButton(icon: SereneIcons.plus, onPressed: () {}, semanticLabel: 'New playlist'),
        IconCircleButton(icon: SereneIcons.search, onPressed: null),
      ]));
      for (final l in ['Back', 'Close', 'More', 'New playlist']) {
        expect(find.bySemanticsLabel(l), findsOneWidget, reason: l);
        expect(t.getSemantics(find.bySemanticsLabel(l)), matchesSemantics(label: l, isButton: true, hasEnabledState: true, isEnabled: true, hasTapAction: true, isFocusable: false, hasFocusAction: false), reason: l);
      }
      // A greyed one is still announced, as a disabled button.
      expect(t.getSemantics(find.bySemanticsLabel('Search')), matchesSemantics(label: 'Search', isButton: true, hasEnabledState: true, isEnabled: false));
      h.dispose();
    });

    testWidgets('pill buttons: label, button, enabled; disabled is still announced', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Column(mainAxisSize: MainAxisSize.min, children: [
        PrimaryButton(label: 'Play all', onPressed: () {}),
        const PrimaryButton(label: 'Download', onPressed: null),
        SecondaryButton(label: 'Shuffle', onPressed: () {}),
      ]));
      expect(t.getSemantics(find.bySemanticsLabel('Play all')), matchesSemantics(label: 'Play all', isButton: true, hasEnabledState: true, isEnabled: true, hasTapAction: true));
      expect(t.getSemantics(find.bySemanticsLabel('Download')), matchesSemantics(label: 'Download', isButton: true, hasEnabledState: true, isEnabled: false));
      expect(find.bySemanticsLabel('Shuffle'), findsOneWidget);
      h.dispose();
    });

    testWidgets('chips say selected or not selected', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Row(mainAxisSize: MainAxisSize.min, children: [
        SereneChip(label: 'All', selected: true, onTap: () {}),
        SereneChip(label: 'Songs', onTap: () {}),
      ]));
      final on = node(t, find.bySemanticsLabel('All')).getSemanticsData();
      final off = node(t, find.bySemanticsLabel('Songs')).getSemanticsData();
      expect(on.flagsCollection.isSelected, Tristate.isTrue);
      expect(off.flagsCollection.isSelected, Tristate.isFalse);
      expect(on.flagsCollection.isButton, isTrue);
      h.dispose();
    });

    testWidgets('nav bar: one button per tab named by its label, the active one selected', (t) async {
      final h = t.ensureSemantics();
      var picked = -1;
      await pump(t, SizedBox(width: 360, child: SereneNavBar(index: 2, onChanged: (i) => picked = i)));
      for (final l in ['Home', 'Search', 'Library', 'Profile']) {
        expect(find.bySemanticsLabel(l), findsOneWidget, reason: '$l is read once, not twice');
      }
      expect(node(t, find.bySemanticsLabel('Library')).getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
      expect(node(t, find.bySemanticsLabel('Home')).getSemanticsData().flagsCollection.isSelected, Tristate.isFalse);
      t.semantics.tap(find.semantics.byLabel('Search'));
      expect(picked, 1);
      h.dispose();
    });

    testWidgets('switch: toggled state, label, tap action', (t) async {
      final h = t.ensureSemantics();
      var v = false;
      await pump(t, SereneSwitch(value: v, semanticLabel: 'Fade in', onChanged: (x) => v = x));
      final d = node(t, find.bySemanticsLabel('Fade in')).getSemanticsData();
      expect(d.flagsCollection.isToggled, Tristate.isFalse);
      expect(d.hasAction(SemanticsAction.tap), isTrue);
      t.semantics.tap(find.semantics.byLabel('Fade in'));
      expect(v, isTrue);
      h.dispose();
    });

    testWidgets('toggle row is one node: name, subtitle and on/off', (t) async {
      final h = t.ensureSemantics();
      var on = true;
      await pump(t, SizedBox(width: 360, child: ToggleRow(title: 'Fade in', subtitle: 'Soft start', value: on, onChanged: (x) => on = x)));
      final f = find.bySemanticsLabel('Fade in, Soft start');
      expect(f, findsOneWidget);
      expect(t.getSemantics(f).getSemanticsData().flagsCollection.isToggled, Tristate.isTrue);
      t.semantics.tap(find.semantics.byLabel('Fade in, Soft start'));
      expect(on, isFalse);
      h.dispose();
    });

    testWidgets('segmented: each option is a button, the chosen one selected', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, child: SereneSegmented<int>(segments: const [SereneSegment(0, 'Week'), SereneSegment(1, 'Month')], selected: 1, onChanged: (_) {})));
      expect(node(t, find.bySemanticsLabel('Month')).getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
      expect(node(t, find.bySemanticsLabel('Week')).getSemanticsData().flagsCollection.isButton, isTrue);
      h.dispose();
    });

    testWidgets('choice row options say selected', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, child: ChoiceRow(title: 'Quality', options: const ['Low', 'High'], selected: 0, onChanged: (_) {})));
      expect(node(t, find.bySemanticsLabel('Low')).getSemanticsData().flagsCollection.isSelected, Tristate.isTrue);
      expect(node(t, find.bySemanticsLabel('High')).getSemanticsData().flagsCollection.isSelected, Tristate.isFalse);
      h.dispose();
    });

    testWidgets('slider: label, value, increase and decrease', (t) async {
      final h = t.ensureSemantics();
      var v = 0.5;
      await pump(t, SizedBox(width: 360, child: SereneSlider(value: v, semanticLabel: 'Volume', onChanged: (x) => v = x)));
      final d = node(t, find.bySemanticsLabel('Volume')).getSemanticsData();
      expect(d.flagsCollection.isSlider, isTrue);
      expect(d.value, '50%');
      expect(d.hasAction(SemanticsAction.increase), isTrue);
      expect(d.hasAction(SemanticsAction.decrease), isTrue);
      h.dispose();
    });

    testWidgets('slider row speaks its title and value once', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, child: SliderRow(title: 'Alarm volume', valueLabel: '70%', value: 0.7, onChanged: (_) {})));
      final d = node(t, find.bySemanticsLabel('Alarm volume')).getSemanticsData();
      expect(d.value, '70%');
      expect(find.bySemanticsLabel('Alarm volume'), findsOneWidget);
      h.dispose();
    });

    testWidgets('heart, play/pause, download mark', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Row(mainAxisSize: MainAxisSize.min, children: [
        SereneHeartButton(liked: false, onChanged: (_) {}),
        SerenePlayPauseButton(playing: true, onPressed: () {}),
        const SereneDownloadMark(status: SereneDownloadStatus.downloading, progress: 0.4),
        PlayDisc(playing: false, onPressed: () {}),
      ]));
      expect(find.bySemanticsLabel('Like'), findsOneWidget);
      expect(node(t, find.bySemanticsLabel('Like')).getSemanticsData().flagsCollection.isButton, isTrue);
      expect(find.bySemanticsLabel('Pause'), findsOneWidget);
      expect(find.bySemanticsLabel('Play'), findsOneWidget);
      expect(find.bySemanticsLabel('Downloading, 40%'), findsOneWidget);
      h.dispose();
    });

    testWidgets('a heart with no handler is still announced, dimmed', (t) async {
      final h = t.ensureSemantics();
      await pump(t, const SereneHeartButton(liked: true, onChanged: null));
      final d = node(t, find.bySemanticsLabel('Unlike')).getSemanticsData();
      expect(d.flagsCollection.isEnabled, Tristate.isFalse);
      h.dispose();
    });

    testWidgets('search field is reachable and named, and its clear button too', (t) async {
      final h = t.ensureSemantics();
      final c = TextEditingController(text: 'blue');
      await pump(t, SizedBox(width: 360, child: SearchField(controller: c, hint: 'Search in playlist', onClear: () {})));
      final fields = allNodes(t).where((d) => d.flagsCollection.isTextField).toList();
      expect(fields, hasLength(1));
      expect(fields.single.label, contains('Search in playlist'));
      expect(fields.single.hasAction(SemanticsAction.tap), isTrue);
      expect(find.bySemanticsLabel('Clear'), findsOneWidget);
      h.dispose();
    });

    testWidgets('search field keeps its name when it holds text and when a custom label is given', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, child: SearchField(controller: TextEditingController(text: 'x'), hint: 'Search', semanticLabel: 'Search your library')));
      final fields = allNodes(t).where((d) => d.flagsCollection.isTextField).toList();
      expect(fields.single.label, contains('Search your library'));
      h.dispose();
    });

    testWidgets('dialog close can be activated with the screen reader', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Builder(builder: (c) => TextButton(onPressed: () => showSereneDialog<void>(c, builder: (_) => const SereneDialogScaffold(title: 'Hello', child: SizedBox(height: 20))), child: const Text('open'))));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Hello'), findsOneWidget);
      expect(allNodes(t, from: find.text('Hello')).where((d) => d.label == 'Close' && d.flagsCollection.isButton && d.hasAction(SemanticsAction.tap)), isNotEmpty);
      t.semantics.tap(find.semantics.byPredicate((n) => n.label == 'Close' && n.getSemanticsData().flagsCollection.isButton));
      await t.pumpAndSettle();
      expect(find.text('Hello'), findsNothing);
      h.dispose();
    });

    testWidgets('track row: like and more are separate named buttons, the row reads its title', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, child: TrackRow(title: 'Low Tide', artist: 'Ana', liked: true, duration: '3:10', onTap: () {}, onMore: () {}, onLikeTap: () {})));
      expect(find.bySemanticsLabel('Unlike'), findsOneWidget);
      expect(find.bySemanticsLabel('More'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Low Tide')), findsWidgets);
      h.dispose();
    });

    testWidgets('track row draws the shared download mark, named, without changing the row height', (t) async {
      final h = t.ensureSemantics();
      final k0 = GlobalKey(), k1 = GlobalKey(), k2 = GlobalKey();
      await pump(t, SizedBox(width: 360, child: Column(children: [
        TrackRow(key: k0, title: 'A', artist: 'B', duration: '1:00'),
        TrackRow(key: k1, title: 'A', artist: 'B', duration: '1:00', downloaded: true),
        TrackRow(key: k2, title: 'A', artist: 'B', duration: '1:00', downloadStatus: SereneDownloadStatus.downloading, downloadProgress: 0.4),
      ])));
      expect(find.byType(SereneDownloadMark), findsNWidgets(2));
      expect(find.byType(DownloadedMark), findsNothing);
      // The mark's name is read as part of the row (one node: title, artist, mark).
      expect(find.bySemanticsLabel(RegExp('Downloaded')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Downloading, 40%')), findsOneWidget);
      expect(t.getSize(find.byKey(k1)).height, t.getSize(find.byKey(k0)).height);
      expect(t.getSize(find.byKey(k2)).height, t.getSize(find.byKey(k0)).height);
      h.dispose();
    });

    testWidgets('page and section headers are headings', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, child: Column(mainAxisSize: MainAxisSize.min, children: [
        PageHeader(title: 'Library', onBack: () {}),
        const SectionHeader(title: 'Made for you'),
        SectionHeader(title: 'Recent', onSeeAll: () {}),
      ])));
      expect(allNodes(t).where((d) => d.flagsCollection.isHeader).map((d) => d.label), containsAll(['Library', 'Made for you', 'Recent']));
      expect(find.bySemanticsLabel('See all, Recent'), findsOneWidget);
      h.dispose();
    });

    testWidgets('marquee reads one line, with the long-press action when it overflows', (t) async {
      final h = t.ensureSemantics();
      await pump(t, const SizedBox(width: 120, child: SereneMarquee('A very long title that cannot fit in the box at all')));
      final d = node(t, find.bySemanticsLabel('A very long title that cannot fit in the box at all')).getSemanticsData();
      expect(d.hasAction(SemanticsAction.longPress), isTrue);
      h.dispose();
    });

    testWidgets('small controls: tags, day circles, radio marks, health dots', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Row(mainAxisSize: MainAxisSize.min, children: [
        SereneTag('Update', onTap: () {}),
        DayCircle(label: 'Mon', on: true, onTap: () {}),
        const HealthDot(SourceHealth.slow),
      ]));
      expect(node(t, find.bySemanticsLabel('Update')).getSemanticsData().flagsCollection.isButton, isTrue);
      final day = node(t, find.bySemanticsLabel('Mon')).getSemanticsData();
      expect(day.flagsCollection.isToggled, Tristate.isTrue);
      expect(find.bySemanticsLabel('Slow'), findsOneWidget);
      h.dispose();
    });
  });

  group('nav icon weight (#129)', () {
    testWidgets('the active tab shows the weight-600 icon, the others the regular one', (t) async {
      await pump(t, SizedBox(width: 360, child: SereneNavBar(index: 1, onChanged: (_) {})));
      await t.pump(const Duration(milliseconds: 200));
      double opacityOf(Finder f) => t.widget<Opacity>(find.ancestor(of: f, matching: find.byType(Opacity)).first).opacity;
      final bold = find.byWidgetPredicate((w) => w is SereneIcon && w.bold);
      expect(bold, findsNWidgets(4));
      final values = [for (var i = 0; i < 4; i++) opacityOf(bold.at(i))];
      expect(values, [0.0, 1.0, 0.0, 0.0]);
    });
  });

  group('decorative art is hidden', () {
    testWidgets('a cover is excluded by default, named only when asked', (t) async {
      final h = t.ensureSemantics();
      await pump(t, Row(mainAxisSize: MainAxisSize.min, children: [
        const CoverArt(cover: SereneCover.lowTide),
        const CoverArt(title: 'Quiet Hours'),
        const CoverArt(cover: SereneCover.lantern, semanticLabel: 'Lantern, album'),
      ]));
      expect(find.bySemanticsLabel('Lantern, album'), findsOneWidget);
      expect(allNodes(t).where((d) => d.flagsCollection.isImage).length, 1, reason: 'only the labelled cover is an image');
      // The letter on the title disc is not read out either.
      expect(find.bySemanticsLabel('Q'), findsNothing);
      h.dispose();
    });

    testWidgets('ambience, backdrop, skeletons and the empty-state art say nothing', (t) async {
      final h = t.ensureSemantics();
      await pump(
        t,
        SizedBox(
          width: 360,
          height: 700,
          child: Stack(children: [
            SereneAmbience(colors: SereneCoverColors.fallback, playing: false),
            const HomeBackdrop(),
            const SereneSkeleton(child: Column(children: [SereneSkeletonRow(), SereneSkeletonTile()])),
            const Positioned(top: 300, left: 0, right: 0, child: SkeletonRow(animate: false)),
          ]),
        ),
      );
      final named = allNodes(t).where((d) => d.label.isNotEmpty || d.flagsCollection.isImage);
      expect(named, isEmpty, reason: named.map((d) => d.label).join(', '));
      h.dispose();
    });

    testWidgets('empty state: the logo is hidden, the words and the button are read', (t) async {
      final h = t.ensureSemantics();
      await pump(t, SizedBox(width: 360, height: 700, child: EmptyState(title: 'Nothing here yet', message: 'Add a source to begin.', primaryLabel: 'Add a source', onPrimary: () {})));
      expect(find.bySemanticsLabel('Serene'), findsNothing);
      expect(find.bySemanticsLabel('Add a source'), findsWidgets);
      h.dispose();
    });
  });

  group('CoverArt gradient fix (#151)', () {
    testWidgets('a title alone gives the letter disc', (t) async {
      await pump(t, const CoverArt(title: 'Quiet Hours'));
      expect(find.text('Q'), findsOneWidget);
    });

    testWidgets('an explicit lowTide gradient with a title does not', (t) async {
      await pump(t, CoverArt(gradient: SereneCovers.lowTide, title: 'Quiet Hours'));
      expect(find.text('Q'), findsNothing);
    });

    testWidgets('nothing given and no title: the Low Tide cover, no letter', (t) async {
      await pump(t, const CoverArt());
      expect(find.text('L'), findsNothing);
      expect(find.byType(CustomPaint), findsWidgets);
    });
  });

  group('guidelines on a sample screen', () {
    Widget sample() => SizedBox(
          width: 360,
          height: 960,
          child: Column(children: [
            PageHeader(title: 'Library', onBack: () {}, actions: [IconCircleButton(icon: SereneIcons.plus, onPressed: () {})]),
            SearchField(hint: 'Search in playlist', onClear: null),
            ChipRow(labels: const ['All', 'Songs', 'Albums'], selected: 0, onSelected: (_) {}),
            TrackRow(title: 'Low Tide', artist: 'Ana', duration: '3:10', liked: true, onTap: () {}, onMore: () {}, onLikeTap: () {}),
            TrackRow(title: 'Quiet Hours', artist: 'Ben', duration: '2:45', onTap: () {}, onMore: () {}),
            ToggleRow(title: 'Fade in', value: true, onChanged: (_) {}),
            PrimaryButton(label: 'Play all', onPressed: () {}),
            SecondaryButton(label: 'Shuffle', onPressed: () {}),
            SereneSegmented<int>(segments: const [SereneSegment(0, 'Week'), SereneSegment(1, 'Month')], selected: 0, onChanged: (_) {}),
            ChoiceRow(title: 'Download quality', options: const ['Low', 'Normal', 'High'], selected: 1, onChanged: (_) {}, compact: true),
          ]),
        );

    testWidgets('tap targets are big enough', (t) async {
      final h = t.ensureSemantics();
      await pump(t, sample(), size: const Size(360, 1100));
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      h.dispose();
    });

    testWidgets('every tappable thing has a label', (t) async {
      final h = t.ensureSemantics();
      await pump(t, sample(), size: const Size(360, 1100));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      h.dispose();
    });

    testWidgets('text contrast', (t) async {
      final h = t.ensureSemantics();
      await pump(t, sample(), size: const Size(360, 1100));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      h.dispose();
    });
  });
}

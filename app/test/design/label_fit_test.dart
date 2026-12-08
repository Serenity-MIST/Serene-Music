// Label fit (round 3): every shared button, chip, segment, tag, pill, text button, nav label
// and dialog button keeps its size and shows its whole label on one line. At 360 dp and 1.3x
// text, with long labels: no overflow, no exceptions, no ellipsis, no wrapping, the text is not
// cut off (or, below the 70% floor, it is clipped, flagged and named), the widget is the same
// size as with a short label ("OK"), and a screen reader hears the full text.
// Names (page header titles, the playing song) scroll with a SereneMarquee instead.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../tool/compare/harness.dart' show loadSereneFonts;
import 'label_fit_items.dart';

const _scale = 1.3;

/// The labels a screen reader should hear for items that hold several.
const _multi = {
  'seg:segmented': longSegments,
  'seg:choice': longSegments,
  'seg:choicerow': longSegments,
  'nav': longNavLabels,
  'dialog': ['Keep listening', 'Sign in with email'],
};

Future<void> _pump(WidgetTester t, Widget w, {double scale = _scale}) async {
  await t.runAsync(loadSereneFonts);
  t.view.physicalSize = const Size(360, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(fitHarness(w, scale: scale));
  await t.pump();
}

void main() {
  setUp(SereneMarquee.resetForTest);
  tearDown(SereneMarquee.resetForTest);

  final items = fitItems();
  final labelled = [for (final i in items) if (!i.id.startsWith('name:')) i];
  final floorLabels = <String>{};

  group('labels fit at 360 dp, 1.3x text', () {
    for (final it in labelled) {
      testWidgets(it.id, (t) async {
        SereneFitLabel.floorWarnings.clear();
        await _pump(t, fitCell(it));
        expect(t.takeException(), isNull, reason: 'no overflow or exception');
        final key = ValueKey(it.id);
        final size = t.getSize(find.byKey(key));
        final scrolls = it.id.endsWith('chiprow');
        final clips = [for (final c in clipsOf(t, key, scrolls: scrolls)) if (!c.contains('Your music stays')) c];
        floorLabels.addAll(SereneFitLabel.floorWarnings.map((l) => '${it.real ? 'real' : 'stress'} ${it.id} -> $l'));
        // Never an ellipsis, never more than one line, never didExceedMaxLines.
        for (final c in clips) {
          expect(c, isNot(contains('ellipsis')));
          expect(c, isNot(contains('exceeds max lines')));
          // The dialog's subtitle is body text, not a label.
          expect(c, isNot(contains('wraps')));
        }
        // Whole label, inside the piece: painted width <= box width, nothing cut.
        expect(clips, isEmpty, reason: 'the text is not cut off');
        // Same size as with a short label.
        if (it.label.isNotEmpty || it.shortBuild != null) {
          await _pump(t, fitCell(it, text: 'OK', short: true));
          final base = t.getSize(find.byKey(key));
          expect(size.height, closeTo(base.height, 0.01), reason: '${it.id} height with a long label vs "OK"');
          if (it.tight) expect(size.width, closeTo(base.width, 0.01), reason: '${it.id} width');
          expect(size.width, lessThanOrEqualTo(it.cap + 0.01));
        }
      });

      if (it.label.isNotEmpty || it.labels != null || _multi.containsKey(it.id)) {
        testWidgets('${it.id} semantics', (t) async {
          final handle = t.ensureSemantics();
          await _pump(t, fitCell(it));
          for (final l in it.labels ?? _multi[it.id] ?? [it.label]) {
            expect(find.bySemanticsLabel(RegExp(RegExp.escape(l))), findsAtLeastNWidgets(1), reason: 'a screen reader hears "$l"');
          }
          handle.dispose();
        });
      }
    }

    testWidgets('labels that need less than 70% (shorter wording wanted, still drawn whole)', (t) async {
      // ignore: avoid_print
      print('Under 70% of the base size at 1.3x text, 360 dp (${floorLabels.length}):\n${(floorLabels.toList()..sort()).join('\n')}');
    });
  });

  group('SereneFitLabel', () {
    testWidgets('no width limit: plain one line at full size', (t) async {
      await _pump(t, const Align(alignment: Alignment.topLeft, child: Row(mainAxisSize: MainAxisSize.min, children: [SereneFitLabel('A long label that has all the room it wants', style: TextStyle(fontSize: 16))])), scale: 1);
      final p = t.renderObject<RenderParagraph>(find.byType(RichText).last);
      expect(p.text.style?.fontSize, 16);
      expect(p.didExceedMaxLines, isFalse);
    });

    testWidgets('shrinks to fit, keeps the line height, semantics is the full text', (t) async {
      final handle = t.ensureSemantics();
      await _pump(t, const SizedBox(width: 90, child: SereneFitLabel('Save as playlist', style: TextStyle(fontSize: 16))), scale: 1);
      final p = t.renderObject<RenderParagraph>(find.byType(RichText).last);
      expect(p.text.style!.fontSize, lessThan(16));
      expect(p.size.width, lessThanOrEqualTo(90));
      expect(find.bySemanticsLabel('Save as playlist'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a tiny box: it still fits whole (no floor, no clip, no ellipsis) and warns below 70%', (t) async {
      SereneFitLabel.floorWarnings.clear();
      await _pump(t, const SizedBox(width: 60, child: SereneFitLabel('Download everything', style: TextStyle(fontSize: 16))), scale: 1);
      final p = t.renderObject<RenderParagraph>(find.byType(RichText).last);
      expect(p.text.style!.fontSize, lessThan(16 * 0.7));
      expect(p.size.width, lessThanOrEqualTo(60));
      expect(p.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(60.01));
      expect(p.overflow, isNot(TextOverflow.ellipsis));
      expect(p.maxLines, 1);
      expect(SereneFitLabel.floorWarnings, ['Download everything']);
    });
  });

  group('SereneTextButton', () {
    testWidgets('48 dp target, own text size, one line, button semantics', (t) async {
      final handle = t.ensureSemantics();
      var taps = 0;
      await _pump(t, Align(alignment: Alignment.topLeft, child: SereneTextButton('Show more', onPressed: () => taps++)), scale: 1);
      final size = t.getSize(find.byType(SereneTextButton));
      expect(size.height * 0.9, greaterThanOrEqualTo(47.99), reason: '48 real dp');
      expect(size.width * 0.9, greaterThanOrEqualTo(47.99));
      expect(find.bySemanticsLabel('Show more'), findsOneWidget);
      expect(t.getSemantics(find.bySemanticsLabel('Show more')), matchesSemantics(label: 'Show more', isButton: true, hasTapAction: true, hasEnabledState: true, isEnabled: true));
      await t.tap(find.byType(SereneTextButton));
      expect(taps, 1);
      handle.dispose();
    });
  });

  group('chips', () {
    testWidgets('ChipRow chips hug their content (never shrunk) and the row scrolls', (t) async {
      const labels = ['Lo-fi beats to study to', 'Recently added', 'Downloaded only'];
      await _pump(t, ChipRow(labels: labels, selected: 0, onSelected: (_) {}));
      expect(t.takeException(), isNull);
      final inRow = t.getSize(find.byType(SereneChip).first);
      await _pump(t, SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [SereneChip(label: labels[0], selected: true, onTap: () {})])));
      final alone = t.getSize(find.byType(SereneChip));
      expect(inRow.width, closeTo(alone.width, 0.01), reason: 'content width');
      expect(inRow.height, greaterThanOrEqualTo(alone.height - 0.01), reason: 'the row sets the chip height, as before');
      await _pump(t, ChipRow(labels: labels, selected: 0, onSelected: (_) {}));
      final p = t.renderObject<RenderParagraph>(find.descendant(of: find.byType(SereneChip).first, matching: find.byType(RichText)));
      expect(p.text.style!.fontSize, SereneType.chipOn.fontSize, reason: 'not shrunk');
    });
  });

  group('names scroll', () {
    testWidgets('a long page header title scrolls with a SereneMarquee, never "..."', (t) async {
      await _pump(t, const PageHeader(title: 'A very long playlist name that cannot possibly fit on one line'), scale: 1);
      expect(t.takeException(), isNull);
      expect(find.descendant(of: find.byType(PageHeader), matching: find.byType(SereneMarquee)), findsOneWidget);
      final ps = t.renderObjectList<RenderParagraph>(find.descendant(of: find.byType(PageHeader), matching: find.byType(RichText)));
      for (final p in ps) {
        expect(p.overflow, isNot(TextOverflow.ellipsis));
      }
    });

    testWidgets('a playing TrackRow title scrolls with a SereneMarquee', (t) async {
      await _pump(t, TrackRow(title: 'A very long song title that cannot possibly fit on one line', artist: 'An artist', duration: '3:48', nowPlaying: true, onTap: _noop), scale: 1);
      expect(find.descendant(of: find.byType(TrackRow), matching: find.byType(SereneMarquee)), findsOneWidget);
    });

    testWidgets('a TrackRow that is not playing keeps its one-line ellipsis', (t) async {
      await _pump(t, TrackRow(title: 'A very long song title that cannot possibly fit on one line', artist: 'An artist', duration: '3:48', onTap: _noop), scale: 1);
      expect(find.descendant(of: find.byType(TrackRow), matching: find.byType(SereneMarquee)), findsNothing);
      final title = t.renderObjectList<RenderParagraph>(find.descendant(of: find.byType(TrackRow), matching: find.byType(RichText))).firstWhere((p) => p.text.toPlainText().startsWith('A very long song'));
      expect(title.overflow, TextOverflow.ellipsis);
      expect(title.maxLines, 1);
    });

    testWidgets('a MediaRow (dense) keeps its ellipsis', (t) async {
      await _pump(t, const MediaRow(title: 'A very long song title that cannot possibly fit on one line', subtitle: 'An artist'), scale: 1);
      expect(find.byType(SereneMarquee), findsNothing);
    });
  });
}

void _noop() {}

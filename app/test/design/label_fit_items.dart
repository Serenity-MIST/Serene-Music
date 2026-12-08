// The shared pieces that carry a text label, with the long labels from the label-fit brief.
// Used by test/design/compare/label_fit_test.dart (the strip) and test/design/label_fit_test.dart.
// It only uses classes that exist both before and after the fit-label change.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

/// One piece under test.
class FitItem {
  const FitItem(this.id, this.group, this.label, this.build, {this.cap = 174, this.tight = true, this.exact = true, this.shortBuild, this.labels});

  /// Unique id, also the widget key.
  final String id;
  final String group;

  /// The long text the item shows (empty when the item holds several labels).
  final String label;

  /// Builds the piece with [text] as its label.
  final Widget Function(String text) build;

  /// Width limit in layout units (360 dp phone: 400 layout units are the full screen).
  final double cap;

  /// True: the parent gives it exactly [cap] (Expanded, expand: true, full-width controls).
  /// False: the parent only caps it at [cap] and the piece sizes to its content.
  final bool tight;

  /// True: its size must equal its size with a short label ("OK"), width included (when
  /// [tight]) and height always.
  final bool exact;

  /// For items that hold several labels: the same piece with short labels (the size baseline).
  final Widget Function()? shortBuild;

  /// Every label a screen reader should hear (defaults to [label]).
  final List<String>? labels;

  /// True for the cells at the width the app really gives the piece (ids start with "real:").
  bool get real => id.startsWith('real:');
}

void _noop() {}
void _noopInt(int _) {}

const longButtonLabels = ['Add anyway', 'Save as playlist', 'Switch source', 'Sign in with email', 'Download everything'];
const longChipLabels = ['Lo-fi beats to study to', 'Recently added', 'Downloaded only'];
const longSegments = ['Everything', 'Downloaded', 'Not downloaded'];
const longTextButtons = ['Show more', 'Clear all', 'Change cover', 'Remove picture', '+ 24 more', 'Remove profile picture'];
const longNavLabels = ['Home', 'Discover music', 'Your library', 'Profile settings'];
const longTagLabels = ['Download everything', 'Sign in with email', 'Recently added'];

List<FitItem> fitItems() {
  final items = <FitItem>[];
  // Buttons that fill a half-width slot (two side by side, a dialog row).
  for (final l in longButtonLabels) {
    items.add(FitItem('primary:$l', 'PrimaryButton (expand)', l, (t) => PrimaryButton(label: t, onPressed: _noop, expand: true)));
    items.add(FitItem('secondary:$l', 'SecondaryButton (expand)', l, (t) => SecondaryButton(label: t, onPressed: _noop, expand: true)));
    items.add(FitItem('outline:$l', 'SecondaryButton outlined (expand)', l, (t) => SecondaryButton(label: t, onPressed: _noop, outlined: true, expand: true)));
    items.add(FitItem('amber:$l', 'SerenePillButton amber (expand)', l, (t) => SerenePillButton(label: t, onPressed: _noop, kind: ButtonKind.amber, expand: true)));
    items.add(FitItem('small:$l', 'PrimaryButton small (expand)', l, (t) => PrimaryButton(label: t, onPressed: _noop, small: true, expand: true)));
    items.add(FitItem('icon:$l', 'PrimaryButton with icon (expand)', l, (t) => PrimaryButton(label: t, icon: SereneIcons.plus, onPressed: _noop, expand: true)));
  }
  // Buttons that size to their content but are capped by the parent.
  for (final l in longButtonLabels) {
    items.add(FitItem('hug:$l', 'PrimaryButton (hugs, capped)', l, (t) => PrimaryButton(label: t, onPressed: _noop), tight: false, exact: false));
  }
  // The empty state's two pills (fixed width).
  items.add(FitItem('real:state:pills', 'EmptyState pills', 'Download everything', (t) => SizedBox(height: 260, child: EmptyState(title: 'Nothing yet', message: 'Add a source.', primaryLabel: t, onPrimary: _noop, secondaryLabel: 'Sign in with email', onSecondary: _noop, topGap: 0, art: const SizedBox(height: 10))), cap: 400, exact: false));
  // Chips (capped by their parent).
  for (final l in longChipLabels) {
    items.add(FitItem('chip:$l', 'SereneChip (capped)', l, (t) => SereneChip(label: t, onTap: _noop), cap: 140, tight: false, exact: false));
    items.add(FitItem('chipOn:$l', 'SereneChip selected (capped)', l, (t) => SereneChip(label: t, selected: true, onTap: _noop), cap: 140, tight: false, exact: false));
    items.add(FitItem('chipIcon:$l', 'SereneChip with icon (capped)', l, (t) => SereneChip(label: t, icon: SereneIcons.download, selected: true, amber: true, onTap: _noop), cap: 140, tight: false, exact: false));
  }
  items.add(FitItem('chiprow', 'ChipRow (scrolls)', '', (t) => ChipRow(labels: longChipLabels, selected: 0, onSelected: _noopInt), cap: 400, exact: false));
  // Segments, full width.
  items.add(FitItem('seg:segmented', 'SereneSegmented', '', (t) => SereneSegmented<int>(segments: [for (var i = 0; i < longSegments.length; i++) SereneSegment(i, longSegments[i])], selected: 0, onChanged: _noopInt), cap: 360, shortBuild: () => SereneSegmented<int>(segments: const [SereneSegment(0, 'A'), SereneSegment(1, 'B'), SereneSegment(2, 'C')], selected: 0, onChanged: _noopInt)));
  items.add(FitItem('seg:choice', 'SegmentedChoice', '', (t) => SegmentedChoice(options: longSegments, selected: 1, onChanged: _noopInt), cap: 360, shortBuild: () => SegmentedChoice(options: const ['A', 'B', 'C'], selected: 1, onChanged: _noopInt)));
  items.add(FitItem('seg:choicerow', 'ChoiceRow', '', (t) => ChoiceRow(title: 'Show', options: longSegments, selected: 2, onChanged: _noopInt), cap: 360, shortBuild: () => ChoiceRow(title: 'Show', options: const ['A', 'B', 'C'], selected: 2, onChanged: _noopInt)));
  // Tags.
  for (final l in longTagLabels) {
    items.add(FitItem('tag:$l', 'SereneTag (capped)', l, (t) => SereneTag(t, onTap: _noop), cap: 110, tight: false, exact: false));
    items.add(FitItem('tagSmall:$l', 'SereneTag small (capped)', l, (t) => SereneTag(t, small: true, tone: TagTone.amber, icon: SereneIcons.download), cap: 110, tight: false, exact: false));
  }
  // Text buttons.
  for (final l in longTextButtons) {
    items.add(FitItem('text:$l', 'SereneTextButton (capped)', l, (t) => SereneTextButton(t, onPressed: _noop), cap: 120, tight: false, exact: false));
  }
  // Nav bar.
  items.add(FitItem('nav', 'SereneNavBar', '', (t) => SereneNavBar(index: 2, onChanged: _noopInt, items: [for (final l in longNavLabels) NavItem(SereneIcons.home, l)]), cap: 360, shortBuild: () => SereneNavBar(index: 2, onChanged: _noopInt, items: [for (final l in const ['Home', 'Search', 'Library', 'Me']) NavItem(SereneIcons.home, l)])));
  // A dialog with two buttons.
  items.add(FitItem('dialog', 'Dialog with two buttons', '', (t) => Material(color: SereneColors.surface, child: SereneDialogScaffold(title: 'Sign in?', subtitle: 'Your music stays on this phone.', actions: [SereneDialogAction('Keep listening', _noop, kind: SereneDialogActionKind.secondary), SereneDialogAction('Sign in with email', _noop)])), cap: 330, exact: false, shortBuild: () => Material(color: SereneColors.surface, child: SereneDialogScaffold(title: 'Sign in?', subtitle: 'Your music stays on this phone.', actions: [SereneDialogAction('No', _noop, kind: SereneDialogActionKind.secondary), SereneDialogAction('OK', _noop)]))));
  // Real-width cells: what the user sees. Page buttons are full width (gutter 60 px each side),
  // two-up pills sit in Expanded slots, dialogs are the same width inside their own padding.
  const pageW = 400 - 2 * (60 / 2.7);
  for (final l in longButtonLabels) {
    items.add(FitItem('real:full:primary:$l', 'PrimaryButton full width (real)', l, (t) => PrimaryButton(label: t, icon: SereneIcons.plus, onPressed: _noop, expand: true), cap: pageW));
    items.add(FitItem('real:full:secondary:$l', 'SecondaryButton full width (real)', l, (t) => SecondaryButton(label: t, icon: SereneIcons.folder, outlined: true, onPressed: _noop, expand: true), cap: pageW));
  }
  const pairs = [
    ('Keep them', 'Remove'),
    ('Sign in', 'Create account'),
    ('Add anyway', 'Save as playlist'),
    ('Switch source', 'Sign in with email'),
    ('Download everything', 'Keep listening'),
  ];
  for (final (a, b) in pairs) {
    Widget twoUp(String x, String y) => Row(children: [
          Expanded(child: SecondaryButton(label: x, onPressed: _noop)),
          const SizedBox(width: 12),
          Expanded(child: PrimaryButton(label: y, onPressed: _noop)),
        ]);
    items.add(FitItem('real:twoup:$a|$b', 'PrimaryButton / SecondaryButton two-up (real)', '', (t) => twoUp(a, b), cap: pageW, shortBuild: () => twoUp('No', 'OK'), labels: [a, b]));
  }
  for (final (a, b) in [('Keep listening', 'Sign in with email'), ('Add anyway', 'Download everything')]) {
    Widget dlg(String x, String y) => Material(color: SereneColors.surface, child: SereneDialogScaffold(title: 'Sign in?', subtitle: 'Your music stays.', actions: [SereneDialogAction(x, _noop, kind: SereneDialogActionKind.secondary), SereneDialogAction(y, _noop)]));
    items.add(FitItem('real:dialog:$a|$b', 'Dialog buttons (real)', '', (t) => dlg(a, b), cap: pageW, exact: false, shortBuild: () => dlg('No', 'OK'), labels: [a, b]));
  }
  const nowPlayingChips = ['Lyrics', 'Up next', 'Lo-fi beats to study to', 'Recently added', 'Downloaded only'];
  items.add(FitItem('real:chiprow', 'ChipRow Now Playing chips (real)', '', (t) => ChipRow(labels: nowPlayingChips, selected: 2, onSelected: _noopInt), cap: 400, exact: false, labels: ['Lyrics', 'Up next', 'Lo-fi beats to study to']));
  items.add(FitItem('real:nav', 'SereneNavBar (real)', '', (t) => SereneNavBar(index: 0, onChanged: _noopInt), cap: 400 - 2 * (40 / 2.7), labels: ['Home', 'Search', 'Library', 'Profile']));
  items.add(FitItem('real:segmented', 'SereneSegmented (real)', '', (t) => SereneSegmented<int>(segments: [for (var i = 0; i < longSegments.length; i++) SereneSegment(i, longSegments[i])], selected: 0, onChanged: _noopInt), cap: pageW, shortBuild: () => SereneSegmented<int>(segments: const [SereneSegment(0, 'A'), SereneSegment(1, 'B'), SereneSegment(2, 'C')], selected: 0, onChanged: _noopInt), labels: longSegments));
  items.add(FitItem('real:choicerow', 'ChoiceRow (real)', '', (t) => ChoiceRow(title: 'Show', options: longSegments, selected: 2, onChanged: _noopInt), cap: pageW, shortBuild: () => ChoiceRow(title: 'Show', options: const ['A', 'B', 'C'], selected: 2, onChanged: _noopInt), labels: longSegments));
  // Names that scroll (not button labels).
  items.add(FitItem('name:header', 'PageHeader (name scrolls)', 'A very long playlist name that cannot possibly fit on one line', (t) => PageHeader(title: t, onBack: _noop), cap: 400, exact: false));
  items.add(FitItem('name:playing', 'TrackRow playing (title scrolls)', 'A very long song title that cannot possibly fit on one line', (t) => TrackRow(title: t, artist: 'An artist', duration: '3:48', nowPlaying: true, onTap: _noop), cap: 400, exact: false));
  items.add(FitItem('name:row', 'TrackRow not playing (ellipsis)', 'A very long song title that cannot possibly fit on one line', (t) => TrackRow(title: t, artist: 'An artist', duration: '3:48', onTap: _noop), cap: 400, exact: false));
  return items;
}

/// Wraps [item]'s piece in its width limit, keyed by the item id.
Widget fitCell(FitItem item, {String? text, bool short = false}) {
  final inner = short && item.shortBuild != null ? item.shortBuild!() : item.build(text ?? item.label);
  final w = KeyedSubtree(key: ValueKey(item.id), child: inner);
  final slot = item.tight ? SizedBox(width: item.cap, child: w) : ConstrainedBox(constraints: BoxConstraints(maxWidth: item.cap), child: w);
  return Align(alignment: Alignment.topLeft, child: slot);
}

/// A 360 dp phone (SereneFit scale 0.9) at text scale [scale].
Widget fitHarness(Widget child, {double scale = 1.0}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: sereneTheme(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: SereneFit(child: w!)),
      home: Scaffold(backgroundColor: SereneColors.ground, body: SingleChildScrollView(child: child)),
    );

/// Problems with the text inside the piece under [key]: ellipsis or lines cut off
/// (didExceedMaxLines), wrapped onto more than one line, or text wider than its box.
/// Empty means the text fits. Skips paragraphs inside a [SereneMarquee] (names scroll).
List<String> clipsOf(WidgetTester t, Key key, {bool scrolls = false}) {
  final out = <String>[];
  final root = find.byKey(key).evaluate().single;
  void visit(Element e) {
    if (e.widget is SereneMarquee) return;
    final ro = e.renderObject;
    if (ro is RenderParagraph && e.widget is RichText) {
      final p = ro;
      final text = p.text.toPlainText();
      if (text.trim().isEmpty) return;
      final w = p.size.width;
      final intrinsic = p.getMaxIntrinsicWidth(double.infinity);
      if (p.didExceedMaxLines) out.add('"$text" exceeds max lines');
      if (intrinsic > w + 0.5) out.add('"$text" is ${intrinsic.toStringAsFixed(1)} wide in a ${w.toStringAsFixed(1)} box');
      final pr = p.localToGlobal(Offset.zero) & p.size;
      final box = root.renderObject! as RenderBox;
      final br = box.localToGlobal(Offset.zero) & box.size;
      if (!scrolls && (pr.left < br.left - 0.5 || pr.right > br.right + 0.5)) out.add('"$text" sticks out of the piece');
      final boxes = p.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: text.length));
      final tops = {for (final b in boxes) b.top.round()};
      if (tops.length > 1) out.add('"$text" wraps onto ${tops.length} lines');
      if (p.overflow == TextOverflow.ellipsis && (intrinsic > w + 0.5)) out.add('"$text" is cut with an ellipsis');
    }
    e.visitChildren(visit);
  }
  visit(root);
  return out;
}

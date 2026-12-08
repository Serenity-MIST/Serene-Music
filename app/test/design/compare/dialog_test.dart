// Pop-ups before (old bottom sheet, showSereneBottomSheet) and after (centred dialog,
// showSereneSheet), side by side, for three examples. Writes build/screens/compare/dialog-before-after.png
// Run: flutter test test/design/compare/dialog_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

typedef _Content = Widget Function(BuildContext);

Widget _sleep(BuildContext c) {
  Widget choice(String t, bool on) => Expanded(
        child: Container(
          height: dp(120),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? SereneColors.amber : SereneColors.surface, borderRadius: SereneRadii.pill),
          child: Text(t, style: SereneType.button.copyWith(fontSize: dp(34), color: on ? SereneColors.ground : SereneColors.ink)),
        ),
      );
  return SheetScaffold(
    title: 'Sleep timer',
    bodyGap: dp(44),
    trailing: SecondaryButton(label: 'Turn off', onPressed: () {}, small: true, height: dp(90), sidePadding: dp(36), outlined: true),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Music stops at 23:26', style: SereneType.rowStrong),
      SizedBox(height: dp(8)),
      Text('Fades out over the last minute', style: SereneType.meta),
      SizedBox(height: dp(40)),
      Row(children: [choice('15 min', false), SizedBox(width: dp(20)), choice('30 min', true), SizedBox(width: dp(20)), choice('45 min', false)]),
      SizedBox(height: dp(20)),
      Row(children: [choice('60 min', false), SizedBox(width: dp(20)), choice('End of song', false)]),
    ]),
  );
}

Widget _menu(BuildContext c) {
  Widget row(SereneIconData icon, String label) => SizedBox(
        height: dp(130),
        child: Row(children: [SereneIcon(icon, size: dp(48), color: SereneColors.ink), SizedBox(width: dp(30)), Text(label, style: SereneType.row)]),
      );
  return SheetScaffold(
    title: 'Drift Line',
    subtitle: 'Mara Ellis',
    child: Column(children: [
      row(SereneIcons.play, 'Play next'),
      row(SereneIcons.plus, 'Add to queue'),
      row(SereneIcons.heart, 'Like'),
      row(SereneIcons.musicNote, 'Add to playlist'),
      row(SereneIcons.waveform, 'Go to album'),
      row(SereneIcons.close, 'Hide this song'),
    ]),
  );
}

Widget _signIn(BuildContext c) {
  Widget field(String hint) => Container(
        height: dp(120),
        margin: EdgeInsets.only(bottom: dp(20)),
        padding: EdgeInsets.symmetric(horizontal: dp(44)),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(color: SereneColors.surface2, borderRadius: SereneRadii.pill),
        child: Text(hint, style: SereneType.field.copyWith(color: SereneColors.ink3)),
      );
  return SheetScaffold(
    title: 'Sign in',
    subtitle: 'Sync your library across devices',
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      field('Email'),
      field('Password'),
      SizedBox(height: dp(20)),
      PrimaryButton(label: 'Sign in', onPressed: () {}, expand: true),
      SizedBox(height: dp(20)),
      SecondaryButton(label: 'Create account', onPressed: () {}, expand: true, outlined: true),
    ]),
  );
}

class _Host extends StatefulWidget {
  const _Host({super.key, required this.content, required this.after});
  final _Content content;
  final bool after;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.after) {
        showSereneSheet<void>(context, builder: widget.content);
      } else {
        showSereneBottomSheet<void>(context, builder: widget.content);
      }
    });
  }

  @override
  Widget build(BuildContext context) => SereneScaffold(
        tint: SereneColors.tint,
        body: Padding(
          padding: EdgeInsets.fromLTRB(dp(60), dp(200), dp(60), 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Now playing', style: SereneType.title),
            SizedBox(height: dp(30)),
            Text('Drift Line', style: SereneType.section),
            Text('Mara Ellis', style: SereneType.meta),
          ]),
        ),
      );
}

void main() {
  testWidgets('compare dialog before and after', (t) async {
    final cases = <_Content>[_sleep, _menu, _signIn];
    final images = <ui.Image>[];
    for (final after in [false, true]) {
      for (final c in cases) {
        images.add(await renderPhone(t, _Host(key: UniqueKey(), content: c, after: after)));
        await t.pumpWidget(const SizedBox());
      }
    }
    final out = (await t.runAsync(() async {
      const gap = 30.0, head = 90.0;
      final w = phoneSize.width, h = phoneSize.height;
      final rec = ui.PictureRecorder();
      final cv = Canvas(rec);
      final total = Size(w * 3 + gap * 2, (h + head) * 2 + gap);
      cv.drawRect(Offset.zero & total, Paint()..color = const Color(0xFF000000));
      const names = ['Sleep timer', 'Song menu', 'Sign in'];
      for (var i = 0; i < 6; i++) {
        final x = (i % 3) * (w + gap), y = (i ~/ 3) * (h + head + gap);
        final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Inter', fontSize: 44, fontWeight: FontWeight.w700))
          ..pushStyle(ui.TextStyle(color: const Color(0xFFF4F1EA)))
          ..addText('${i < 3 ? 'Before (bottom sheet)' : 'After (centred dialog)'}: ${names[i % 3]}');
        final p = pb.build()..layout(ui.ParagraphConstraints(width: w));
        cv.drawParagraph(p, Offset(x + 20, y + 20));
        cv.drawImage(images[i], Offset(x, y + head), Paint());
      }
      final img = await rec.endRecording().toImage(total.width.round(), total.height.round());
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    }))!;
    final f = File('$screensDir/compare/dialog-before-after.png');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(out);
    debugPrint('wrote ${f.path}');
  });
}

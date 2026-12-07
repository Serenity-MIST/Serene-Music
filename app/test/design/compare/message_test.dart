// Fix #13: the message pop-up. Before: the raw core error in a StadiumBorder
// SnackBar (a giant circle). After: showSereneMessage, a small pill above the chrome.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

const _raw = 'Could not work: AnyhowException(sync is not set up\n\nStack backtrace:\n'
    '   0: <unknown>\n   1: <unknown>\n   2: <unknown>\n   3: <unknown>\n   4: <unknown>\n   5: <unknown>\n'
    '   6: <unknown>\n   7: <unknown>\n   8: <unknown>\n   9: <unknown>\n  10: <unknown>\n  11: __pthread_start)';

class _Page extends StatefulWidget {
  const _Page({super.key, required this.after});
  final bool after;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.after) {
        showSereneMessage(context, _raw);
      } else {
        // What the app did: the theme's old StadiumBorder and the raw text.
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_raw), shape: const StadiumBorder(), behavior: SnackBarBehavior.floating));
      }
    });
  }

  @override
  Widget build(BuildContext context) => SereneScaffold(
        tint: SereneColors.tint,
        miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.38),
        nav: SereneNavBar(index: 3, onChanged: (_) {}),
        body: ListView(padding: EdgeInsets.only(top: SereneSpace.screenTop), children: [
          PageHeader(title: 'Sync and restore', onBack: () {}),
        ]),
      );
}

void main() {
  testWidgets('message pop-up before and after', (t) async {
    final before = await renderPhone(t, const _Page(key: ValueKey('before'), after: false));
    final after = await renderPhone(t, const _Page(key: ValueKey('after'), after: true));
    final sheet = await t.runAsync(() => sideBySide(before, after, title: 'Message pop-up (#13)', leftLabel: 'Before', rightLabel: 'After'));
    final png = await t.runAsync(() => sheet!.$1.toByteData(format: ui.ImageByteFormat.png));
    File('$screensDir/compare/message-popup.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
    expect(sereneMessageText(_raw), 'Could not work: sync is not set up');
  });
}

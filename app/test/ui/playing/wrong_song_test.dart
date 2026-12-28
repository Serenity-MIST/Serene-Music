// "Wrong song": in the Now Playing menu and a song's menu, with Undo and the choices.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/ui/mobile/playing/menu_sheet.dart';
import 'package:serene_music/ui/mobile/playing/source_sheet.dart';
import 'package:serene_music/ui/mobile/playing/wrong_song.dart';

import 'fixtures.dart';

class _Slow extends FakeBackend {
  final saved = Completer<void>();
  @override
  Future<void> pickStream(String trackId, String pluginId, String sourceRef) => saved.future;
}

Future<void> _open(WidgetTester t, FakeBackend f) async {
  useMockupView(t);
  await t.pumpWidget(app(
    Builder(builder: (c) => TextButton(onPressed: () => markWrongSong(c, driftLine), child: const Text('wrong'))),
    f,
    nowPlayingSnap(),
  ));
  await t.tap(find.text('wrong'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}

void main() {
  setUpAll(loadInter);

  testWidgets('another upload takes over, and Undo takes it back', (t) async {
    final f = FakeBackend();
    await _open(t, f);
    expect(find.text("That upload won't be used again"), findsOneWidget);
    await t.pumpAndSettle();
    await t.tap(find.text('Undo'));
    await t.pump();
    expect(f.calls, ['wrong t-drift', 'undoWrong r-kestrel']);
    await t.pumpAndSettle(const Duration(seconds: 8));
  });

  testWidgets('nothing sure is left: the choices are shown', (t) async {
    final f = FakeBackend()
      ..wrongHasNext = false
      ..cands = candidateFixtures();
    await _open(t, f);
    await t.pumpAndSettle();
    expect(find.text('Which one is it?'), findsOneWidget);
    await t.tap(find.textContaining('Kestrel'));
    await t.pumpAndSettle();
    expect(f.calls, ['wrong t-drift', 'pick kestrel r-kestrel']);
    expect(find.text('Which one is it?'), findsNothing);
    await t.pumpAndSettle(const Duration(seconds: 8));
  });

  testWidgets('a choice saved after the sheet was closed makes no error', (t) async {
    useMockupView(t);
    final f = _Slow()..cands = candidateFixtures();
    await t.pumpWidget(app(
      Builder(builder: (c) => TextButton(onPressed: () => showModalBottomSheet<void>(context: c, builder: (_) => const SourceSheet()), child: const Text('open'))),
      f,
      nowPlayingSnap(),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Kestrel'));
    await t.pump();
    t.state<NavigatorState>(find.byType(Navigator).last).pop();
    await t.pumpAndSettle();
    f.saved.complete();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('nothing at all is left: it says so and can be undone', (t) async {
    final f = FakeBackend()..wrongHasNext = false;
    await _open(t, f);
    expect(find.text('No other upload found'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 8));
  });

  testWidgets('Switch source can bring marked uploads back', (t) async {
    useMockupView(t);
    final f = FakeBackend()
      ..wrongMarks = 2
      ..cands = candidateFixtures();
    await t.pumpWidget(app(const SourceSheet(), f, nowPlayingSnap()));
    await t.pump();
    await t.pump();
    final button = find.byKey(const ValueKey('source-forget-wrong'));
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pump();
    await t.pump();
    expect(f.calls, ['forgetWrong']);
    expect(button, findsNothing);
  });

  testWidgets('the Now Playing menu has it', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(Consumer(builder: (c, ref, _) => TextButton(onPressed: () => showPlayingMenu(c, ref), child: const Text('menu'))), f, nowPlayingSnap()));
    await t.tap(find.text('menu'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Wrong song'));
    await t.tap(find.text('Wrong song'));
    await t.pumpAndSettle();
    expect(f.calls, contains('wrong ${nowPlayingSnap().track!.id}'));
    await t.pumpAndSettle(const Duration(seconds: 8));
  });
}

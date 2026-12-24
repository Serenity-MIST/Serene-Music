// Calm mode work-per-frame proxy: what runs while the colour fields drift.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart' show sleepClockProvider;
import 'package:flutter/material.dart';

import 'fixtures.dart';

void main() {
  setUpAll(loadInter);

  testWidgets('Calm: only the field painter and the ambience repaint per frame', (t) async {
    useMockupView(t);
    final f = FakeBackend()..lyricsResult = calmLyrics()
      ..settings['moving_background'] = 'true';
    final snaps = StreamController<PlayerSnapshot>();
    addTearDown(snaps.close);
    await t.pumpWidget(ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) => snaps.stream),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const Material(type: MaterialType.transparency, child: CalmModePage())),
    ));
    var posMs = 30000;
    void emit() {
      snaps.add(nowPlayingSnap(positionSec: 0).copyWith(position: Duration(milliseconds: posMs)));
    }

    emit();
    // Let the opening settle (colour ease, lyric measure), then measure two seconds.
    for (var i = 0; i < 70; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    var paragraphs = 0, customPaints = 0; final kinds = <String, int>{};
    final saved = debugOnProfilePaint;
    debugOnProfilePaint = (r) {
      if (r is RenderParagraph) paragraphs++;
      if (r is RenderCustomPaint) { customPaints++; kinds[r.painter.runtimeType.toString()] = (kinds[r.painter.runtimeType.toString()] ?? 0) + 1; }
    };
    CalmCounters.reset();
    const frames = 125; // 2 s at 16 ms
    var updates = 0;
    for (var i = 0; i < frames; i++) {
      if (i % 16 == 0) {
        posMs += 256; // the player reports its position about every quarter second
        updates++;
        emit();
      }
      await t.pump(const Duration(milliseconds: 16));
    }
    debugOnProfilePaint = saved;
    final lb = CalmCounters.lyricsBuilds, ll = CalmCounters.lyricsLayouts, fp = CalmCounters.fieldsPaints;
    debugPrint('CALM-PERF frames=$frames updates=$updates lyricBuilds=$lb lyricLayouts=$ll fieldPaints=$fp paragraphPaints=$paragraphs customPaints=$customPaints $kinds');
    expect(find.byType(SereneAmbience), findsOneWidget);
    // Text is cached in its own layer: it must not repaint while the fields drift.
    expect(paragraphs, 0, reason: 'lyric text repainted during the drift');
    // The field painter runs about once per frame, the ambience once per frame: nothing else.
    expect(fp, inInclusiveRange(frames - 5, frames + 2));
    // Exactly two painters draw per frame (the ambience and the fields); the third RenderCustomPaint has no painter.
    expect(kinds.keys.where((k) => k != 'Null').toSet(), {'_AmbiencePainter', '_FieldsPainter'});
    expect(kinds['_AmbiencePainter'], lessThanOrEqualTo(frames + 2));
    expect(kinds['_FieldsPainter'], lessThanOrEqualTo(frames + 2));
    // The lyric block is rebuilt per player update at most, never per frame ...
    expect(lb, lessThanOrEqualTo(updates + 2));
    // ... and the lines are not measured again for a position update.
    expect(ll, 0, reason: 'lyric lines were re-measured');
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/ask/ai_backend.dart';
import 'package:serene_music/ui/mobile/ask/ai_settings_page.dart';
import 'package:serene_music/ui/mobile/ask/explain_page.dart';
import 'package:serene_music/ui/mobile/ask/story_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart' show isOfflineProvider;
import 'package:serene_music/ui/mobile/moments/aux_page.dart';
import 'package:serene_music/ui/mobile/moments/backend.dart';
import 'package:serene_music/ui/mobile/moments/core_hooks.dart';
import 'package:serene_music/ui/mobile/moments/score_page.dart';
import 'package:serene_music/ui/mobile/moments/sound_pages.dart';
import 'package:serene_music/ui/mobile/playing/tune_sheet.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import '../playing/fixtures.dart' show mkTrack;

final sampleTrack = mkTrack('t1', 'Song', 'Singer', '', 180000);

class _Settings extends YouBackend {
  _Settings(this.values);
  final Map<String, String> values;
  @override
  Future<String?> getDeviceSetting(String key) async => values[key];
  @override
  Future<void> setDeviceSetting(String key, String value) async => values[key] = value;
}

class _Moments extends MomentsBackend {
  final calls = <String>[];
  @override
  Future<String?> whySuggested(String trackId) async => 'Because you played it on rainy days';
  @override
  Future<int?> goodPartStart(String trackId) async => 32000;
  @override
  Future<String> steer(api.SteerKind kind) async {
    calls.add('steer:${kind.name}');
    return 'Calmer songs are next.';
  }

  @override
  Future<void> alwaysPlayFull(String trackId, bool on) async {
    calls.add('full:$on');
    full = on;
  }

  bool full = false;
  @override
  Future<bool> playsFull(String trackId) async => full;
  @override
  Future<List<api.DayScore>> playbackScores(int days) async => [
    api.DayScore(day: '2026-12-24', starts: 12, stops: 1, typicalStartMs: 640, score: 91),
  ];
  @override
  Future<api.NightlyReport?> lastNightly() async => null;
}

api.AiKeyInfo _aiKey(String id, {bool locked = false}) => api.AiKeyInfo(
  id: id,
  provider: api.AiProvider.gemini,
  label: 'Gemini',
  model: 'gemini-flash',
  hint: '…$id',
  online: locked,
  paid: false,
  usedToday: 0,
  dailyLimit: 0,
  locked: locked,
);

class _Ai extends AiBackend {
  bool? paid;
  int reads = 0;
  final testing = Completer<String>();
  List<api.AiKeyInfo> list = [_aiKey('k1')];

  @override
  Future<List<api.AiKeyInfo>> keys() async {
    reads++;
    return list;
  }

  @override
  Future<String> testKey(String id) => testing.future;

  @override
  Future<api.AskResult> musicStory({int? year, required bool allowPaid}) async {
    paid = allowPaid;
    return api.AskResult(
      kind: allowPaid ? api.AskKind.answer : api.AskKind.needsPaidOk,
      title: 'Your week',
      message: allowPaid ? 'You played 40 songs.' : 'Your free key is used up.',
      tracks: const [],
      notFound: 0,
      answeredBy: '',
    );
  }

  @override
  Future<api.LyricsExplained> explainLyrics(String trackId) async => const api.LyricsExplained(
    language: 'isiZulu',
    about: 'A love song.',
    lines: [api.LyricNote(line: 'Ngiyakuthanda', translation: 'I love you'), api.LyricNote(line: 'Yeah', translation: '')],
    answeredBy: 'Gemini',
  );
}

class _Guest implements GuestServer {
  bool on = false;
  @override
  bool get available => true;
  @override
  Future<void> start() async => on = true;
  @override
  Future<void> stop() async => on = false;
  @override
  Future<String?> url() async => 'http://192.168.43.1:8090/abc';
  @override
  Future<bool> isOn() async => on;
}

class _Eq implements Equaliser {
  final sent = <(bool, String?, List<double>)>[];
  @override
  bool get available => true;
  @override
  Future<EqualiserInfo> info() async => const EqualiserInfo(bandsHz: [60, 1000], presets: {'Bass': [6, 0]});
  @override
  Future<void> apply({required bool enabled, String? preset, required List<double> gains}) async => sent.add((enabled, preset, gains));
}

class _Cars implements CarDevices {
  @override
  bool get available => true;
  @override
  Future<List<String>> names() async => ['Polo', 'Earbuds'];
  @override
  Future<bool> inCar() async => false;
}

Future<void> _show(WidgetTester t, Widget page, List<Override> overrides) async {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(overrides: overrides, child: MaterialApp(theme: sereneTheme(), home: page)));
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  testWidgets('pass the aux shows the code only while it is on', (t) async {
    final g = _Guest();
    await _show(t, const AuxPage(), [guestServerProvider.overrideWithValue(g)]);
    expect(find.byType(QrImage), findsNothing);
    await t.tap(find.byType(SereneSwitch));
    await _settle(t);
    expect(g.on, isTrue);
    expect(find.byType(QrImage), findsOneWidget);
    expect(find.text('http://192.168.43.1:8090/abc'), findsOneWidget);
    await t.tap(find.byType(SereneSwitch));
    await _settle(t);
    expect(g.on, isFalse);
    expect(find.byType(QrImage), findsNothing);
  });

  testWidgets('the equaliser starts off and sends what was picked', (t) async {
    final eq = _Eq();
    await _show(t, const EqualiserPage(), [equaliserProvider.overrideWithValue(eq), youBackendProvider.overrideWithValue(_Settings({}))]);
    expect(eq.sent, isEmpty);
    await t.tap(find.byType(SereneSwitch));
    await t.pump();
    await t.tap(find.text('Bass'));
    await _settle(t);
    expect(eq.sent.first.$1, isTrue);
    expect(eq.sent.last.$2, 'Bass');
    expect(eq.sent.last.$3, [6.0, 0.0]);
    await t.drag(find.byKey(const Key('eqBand1')), const Offset(60, 0));
    await _settle(t);
    expect(eq.sent.last.$2, isNull);
    expect(eq.sent.last.$3[1], greaterThan(0));
  });

  testWidgets('choosing a car saves its name', (t) async {
    final s = _Settings({});
    await _show(t, const CarDevicesPage(), [carDevicesProvider.overrideWithValue(_Cars()), youBackendProvider.overrideWithValue(s)]);
    await t.tap(find.descendant(of: find.byKey(const Key('car:Polo')), matching: find.byType(SereneSwitch)));
    await _settle(t);
    expect(s.values['car_devices'], '["Polo"]');
  });

  testWidgets('the score page says it in words', (t) async {
    await _show(t, const ScorePage(), [momentsBackendProvider.overrideWithValue(_Moments())]);
    expect(find.text('91'), findsOneWidget);
    expect(find.text('12 songs started · usually in 640 ms · stopped by itself 1 time'), findsOneWidget);
  });

  testWidgets('a key test that answers after the card is gone reads the keys again and does not crash', (t) async {
    final ai = _Ai();
    await _show(t, const AiSettingsPage(), [aiBackendProvider.overrideWithValue(ai)]);
    await t.tap(find.byKey(const Key('test:k1')));
    ai.list = const [];
    ProviderScope.containerOf(t.element(find.byType(AiSettingsPage))).invalidate(aiKeysProvider);
    await _settle(t);
    expect(find.byKey(const Key('test:k1')), findsNothing);
    final before = ai.reads;
    ai.testing.complete('Works');
    await _settle(t);
    expect(t.takeException(), isNull);
    expect(ai.reads, before + 1);
  });

  testWidgets('three locked keys show one button, because one passphrase opens them all', (t) async {
    final ai = _Ai()..list = [for (final id in ['k1', 'k2', 'k3']) _aiKey(id, locked: true)];
    await _show(t, const AiSettingsPage(), [aiBackendProvider.overrideWithValue(ai)]);
    expect(find.byKey(const Key('unlockKeys')), findsOneWidget);
    expect(find.textContaining('assphrase', findRichText: true).evaluate().where((e) => find.ancestor(of: find.byWidget(e.widget), matching: find.byType(SecondaryButton)).evaluate().isNotEmpty), isEmpty);
    expect(find.textContaining('· Locked'), findsNWidgets(3));
    expect(find.byKey(const Key('test:k1')), findsNothing);
    ai.list = [for (final id in ['k1', 'k2', 'k3']) _aiKey(id)];
    ProviderScope.containerOf(t.element(find.byType(AiSettingsPage))).invalidate(aiKeysProvider);
    await _settle(t);
    expect(find.byKey(const Key('unlockKeys')), findsNothing);
  });

  testWidgets('the story asks before a key that can cost money', (t) async {
    final ai = _Ai();
    await _show(t, const StoryPage(), [aiBackendProvider.overrideWithValue(ai)]);
    expect(ai.paid, isFalse);
    await t.tap(find.byKey(const Key('storyUsePaid')));
    await _settle(t);
    expect(ai.paid, isTrue);
    expect(find.text('You played 40 songs.'), findsOneWidget);
  });

  testWidgets('explain leaves out empty translations', (t) async {
    await _show(t, ExplainLyricsPage(track: sampleTrack), [aiBackendProvider.overrideWithValue(_Ai()), isOfflineProvider.overrideWithValue(false)]);
    expect(find.text('I love you'), findsOneWidget);
    expect(find.text(''), findsNothing);
  });

  testWidgets('steering says what happened and closes the sheet', (t) async {
    final m = _Moments();
    await _show(
      t,
      Builder(
        builder: (c) => Scaffold(
          body: Center(child: TextButton(onPressed: () => showSereneSheet<void>(c, builder: (_) => TuneSheet(track: sampleTrack, page: c)), child: const Text('open'))),
        ),
      ),
      [momentsBackendProvider.overrideWithValue(m)],
    );
    await t.tap(find.text('open'));
    await _settle(t);
    expect(find.text('Because you played it on rainy days'), findsOneWidget);
    expect(find.byKey(const Key('playFull')), findsOneWidget);
    await t.tap(find.byKey(const Key('steer:calmer')));
    await _settle(t);
    expect(m.calls, ['steer:calmer']);
    expect(find.byType(TuneSheet), findsNothing);
    expect(find.text('Calmer songs are next.'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('a song that always plays in full says so and can be let go', (t) async {
    final m = _Moments()..full = true;
    await _show(
      t,
      Builder(
        builder: (c) => Scaffold(
          body: Center(child: TextButton(onPressed: () => showSereneSheet<void>(c, builder: (_) => TuneSheet(track: sampleTrack, page: c)), child: const Text('open'))),
        ),
      ),
      [momentsBackendProvider.overrideWithValue(m)],
    );
    await t.tap(find.text('open'));
    await _settle(t);
    await t.ensureVisible(find.byKey(const Key('stopFull')));
    await t.tap(find.byKey(const Key('stopFull')));
    await _settle(t);
    expect(m.calls, ['full:false']);
    await t.pump(const Duration(seconds: 5));
  });
}

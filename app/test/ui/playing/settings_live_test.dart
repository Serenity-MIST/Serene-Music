// Settings that must act at once: record spin, mini player glow, lyrics timing reset.
// Settings writes a value and then invalidates deviceSettingProvider(key); the
// Now Playing providers must read the new value without a restart.
import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_prefs.dart';
import 'package:serene_music/ui/mobile/playing/mini_player.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show FlightCover;
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/you/settings_registry_page.dart' show deviceSettingProvider;
import 'package:serene_music/ui/mobile/you/you_backend.dart' show YouBackend, youBackendProvider;

import 'fixtures.dart';

void main() {
  setUpAll(loadInter);

  /// A page whose player state we can flip, and a handle on its container.
  Future<(StreamController<PlayerSnapshot>, ProviderContainer)> open(WidgetTester t, FakeBackend f, Widget page, PlayerSnapshot first) async {
    useMockupView(t);
    final snaps = StreamController<PlayerSnapshot>();
    addTearDown(() {
      unawaited(snaps.close()); // never listened to on pages that ignore the player
    });
    await t.pumpWidget(ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        youBackendProvider.overrideWithValue(_YouSettings(f)),
        playerSnapshotProvider.overrideWith((ref) async* {
          yield first;
          yield* snaps.stream;
        }),
      ],
      child: MaterialApp(theme: sereneTheme(), home: Material(type: MaterialType.transparency, child: page)),
    ));
    await t.pump();
    final c = ProviderScope.containerOf(t.element(find.byType(MaterialApp)));
    return (snaps, c);
  }

  /// What Settings does: write the value, then invalidate its provider.
  Future<void> settingsWrites(ProviderContainer c, FakeBackend f, String key, String json) async {
    await f.setDeviceSetting(key, json);
    c.invalidate(deviceSettingProvider(key));
  }

  Future<void> run(WidgetTester t, [int ms = 3000]) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  double angle(WidgetTester t) {
    final m = t.renderObject(find.byType(FlightCover).first).getTransformTo(null).storage;
    return m[1] / math.sqrt(m[0] * m[0] + m[1] * m[1]);
  }

  group('record spin follows Settings live', () {
    testWidgets('turned on while already playing: starts', (t) async {
      final f = FakeBackend();
      final (_, c) = await open(t, f, const NowPlayingPage(), nowPlayingSnap());
      await run(t);
      expect(angle(t).abs(), lessThan(0.0001), reason: 'off to begin with');
      await settingsWrites(c, f, 'cover_spin', 'true');
      await run(t);
      final a = angle(t);
      await run(t);
      expect(a.abs(), greaterThan(0.001), reason: 'turning');
      expect(angle(t), isNot(a), reason: 'the angle keeps moving');
    });

    testWidgets('on and playing: the angle changes across pumps', (t) async {
      final f = FakeBackend()..settings['cover_spin'] = 'true';
      await open(t, f, const NowPlayingPage(), nowPlayingSnap());
      await run(t);
      final a = angle(t);
      await run(t, 2000);
      expect(angle(t), isNot(a));
    });

    testWidgets('paused: no change', (t) async {
      final f = FakeBackend()..settings['cover_spin'] = 'true';
      final (snaps, _) = await open(t, f, const NowPlayingPage(), nowPlayingSnap());
      await run(t);
      snaps.add(nowPlayingSnap().copyWith(playing: false));
      await run(t, 4000); // eases to a stop
      final a = angle(t);
      await run(t, 3000);
      expect(angle(t), a);
    });

    testWidgets('turned off: stops', (t) async {
      final f = FakeBackend()..settings['cover_spin'] = 'true';
      final (_, c) = await open(t, f, const NowPlayingPage(), nowPlayingSnap());
      await run(t);
      await settingsWrites(c, f, 'cover_spin', 'false');
      await run(t, 4000);
      final a = angle(t);
      await run(t, 3000);
      expect(angle(t), a);
    });
  });

  group('moving background', () {
    Future<SereneAmbienceState> amb(WidgetTester t, Widget page, FakeBackend f) async {
      await open(t, f, page, nowPlayingSnap());
      await run(t, 3000); // the cover crossfade is over
      return t.state<SereneAmbienceState>(find.byType(SereneAmbience));
    }

    for (final (name, page) in const [('Now Playing', NowPlayingPage()), ('Calm', CalmModePage())]) {
      testWidgets('$name: still by default while music plays', (t) async {
        final f = FakeBackend();
        final s = await amb(t, page, f);
        expect(s.ticking, isFalse);
        expect(s.motion, 0);
        CalmCounters.reset();
        await run(t, 1000);
        expect(CalmCounters.fieldsPaints, 0);
      });

      testWidgets('$name: moves with the setting on, until it is turned off', (t) async {
        final f = FakeBackend()..settings['moving_background'] = 'true';
        final (_, c) = await open(t, f, page, nowPlayingSnap());
        await run(t, 3000);
        final s = t.state<SereneAmbienceState>(find.byType(SereneAmbience));
        expect(s.ticking, isTrue);
        expect(s.motion, 1);
        await settingsWrites(c, f, 'moving_background', 'false');
        await run(t, 3000);
        expect(s.ticking, isFalse);
      });
    }
  });

  group('mini player glow follows Settings live', () {
    Future<(int, int)> pixels(WidgetTester t, GlobalKey key) async {
      var diff = 0;
      var total = 0;
      await t.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1);
        final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        _last = (data.buffer.asUint8List(), img.width, img.height);
      });
      final (bytes, w, h) = _last!;
      total = w * h;
      final prev = _prev;
      if (prev != null && prev.length == bytes.length) {
        for (var i = 0; i < bytes.length; i += 4) {
          if ((bytes[i] - prev[i]).abs() + (bytes[i + 1] - prev[i + 1]).abs() + (bytes[i + 2] - prev[i + 2]).abs() > 6) diff++;
        }
      }
      _prev = bytes;
      return (diff, total);
    }

    testWidgets('toggling the switch changes the mini player without a resume', (t) async {
      final f = FakeBackend();
      final key = GlobalKey();
      final (_, c) = await open(t, f, RepaintBoundary(key: key, child: const Align(alignment: Alignment.bottomCenter, child: PlayingMiniPlayer())), nowPlayingSnap());
      await run(t, 2000);
      expect(find.byType(CustomPaint), findsWidgets);
      await pixels(t, key); // off
      await settingsWrites(c, f, 'mini_player_glow', 'true');
      await run(t, 3000);
      final on = await pixels(t, key);
      // ignore: avoid_print
      print('glow off to on: ${on.$1} of ${on.$2} pixels differ (${(100 * on.$1 / on.$2).toStringAsFixed(2)} %)');
      expect(on.$1, greaterThan(500), reason: 'the glow is visible');
      await settingsWrites(c, f, 'mini_player_glow', 'false');
      await run(t, 3000);
      final off = await pixels(t, key);
      // ignore: avoid_print
      print('glow on to off: ${off.$1} of ${off.$2} pixels differ');
      expect(off.$1, greaterThan(500), reason: 'switching off removes it');
    });
  });

  group('lyrics timing reset follows Settings live', () {
    testWidgets('reset from Settings clears the offsets at once', (t) async {
      final f = FakeBackend();
      final (_, c) = await open(t, f, const SizedBox(), nowPlayingSnap());
      final n = c.read(lyricsOffsetsProvider.notifier);
      await n.nudge('t1', 500);
      expect(c.read(lyricsOffsetProvider('t1')), 500);
      // The Settings action writes an empty map, then invalidates.
      await settingsWrites(c, f, 'lyrics_offsets', '{}');
      c.read(lyricsOffsetsProvider); // a listener would do this
      await t.pump();
      await t.pump();
      expect(c.read(lyricsOffsetProvider('t1')), 0);
      expect(c.read(lyricsOffsetsProvider), isEmpty);
    });

    testWidgets('the Reset step clears the song at once', (t) async {
      final f = FakeBackend();
      final (_, c) = await open(t, f, const SizedBox(), nowPlayingSnap());
      final n = c.read(lyricsOffsetsProvider.notifier);
      await n.nudge('t1', 750);
      await n.reset('t1');
      expect(c.read(lyricsOffsetProvider('t1')), 0);
    });
  });
}

(Uint8List, int, int)? _last;
Uint8List? _prev;

/// Settings reads and writes go to the same fake store as the player pages.
class _YouSettings extends YouBackend {
  _YouSettings(this.f);
  final FakeBackend f;
  @override
  Future<String?> getDeviceSetting(String key) => f.deviceSetting(key);
}

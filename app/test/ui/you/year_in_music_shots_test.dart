// Renders every card of "Your year in music" at 360 dp with made-up data (the opening and the
// summary also at 1.3x text). Files land in build/screens/yim-*.png; copy them to
// plans/phone-shots/year-in-music/ for looking at.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/ui/mobile/you/recap_audio.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/recap_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import '../../../tool/compare/harness.dart' show loadSereneFonts, screensDir;
import 'fakes.dart';
import 'render360.dart';

api.Track _t(String id, String title, String artist, String cover, int year, List<String> genres) => api.Track(
  id: id,
  title: title,
  artists: [api.ArtistCredit(artistId: 'a-$artist', name: artist, featured: false)],
  artistDisplay: artist,
  releaseDate: '$year-03-01',
  genres: genres,
  artworkUrl: 'cover://$cover',
  credits: const [],
  isLocal: false,
);

class ShotsBackend extends FakeBackend {
  ShotsBackend() {
    artists = [
      for (final (i, n) in ['Mara Ellis', 'Juno Vale', 'Ossie Reed', 'The Midnight Orchestra of Lower Kensington'].indexed)
        api.TopArtist(rank: i + 1, artist: api.Artist(id: 'a-$n', name: n, genres: const [], artworkUrl: 'cover://artist'), plays: [120, 90, 70, 50][i], time: dur(['12 h 5 min', '9 h', '7 h', '5 h'][i])),
    ];
    yearTracks = [
      api.TopTrack(rank: 1, track: _t('t1', 'Drift Line', 'Mara Ellis', 'lowTide', 1994, ['Ambient folk']), plays: 48, time: dur('3 h 10 min')),
      api.TopTrack(rank: 2, track: _t('t2', 'Green Hour and the Long Way Home Across the Water', 'Juno Vale', 'bloom', 1996, ['Dream pop']), plays: 40, time: dur('2 h 50 min')),
      api.TopTrack(rank: 3, track: _t('t3', 'Paper Lanterns', 'Ossie Reed', 'lantern', 1999, ['Dream pop']), plays: 35, time: dur('2 h 20 min')),
      api.TopTrack(rank: 4, track: _t('t4', 'Slow Tide', 'Mara Ellis', 'lowTide', 2004, ['Shoegaze']), plays: 30, time: dur('2 h')),
      api.TopTrack(rank: 5, track: _t('t5', 'Glass Room', 'The Midnight Orchestra of Lower Kensington', 'bloom', 2011, const []), plays: 25, time: dur('1 h 40 min')),
      api.TopTrack(rank: 6, track: _t('t6', 'Night Swim', 'Juno Vale', 'lantern', 1991, ['Ambient folk']), plays: 20, time: dur('1 h 20 min')),
    ];
    yearGenres = [
      for (final (i, n) in ['Ambient folk', 'Dream pop', 'Shoegaze', 'Slowcore', 'Post-rock', 'Lo-fi', 'Chamber pop', 'Jazz', 'Drone'].indexed)
        api.TopGenre(rank: i + 1, name: n, plays: [120, 90, 60, 40, 30, 20, 15, 10, 5][i], time: dur('${[9, 7, 5, 3, 2, 2, 1, 1, 1][i]} h')),
    ];
  }

  /// 41 h 10 min = Phone 30 h 40 min + PC 10 h 30 min, over 420 plays (every top number is below that).
  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async => yearSummaryFixture(
    p,
    total: dur('41 h 10 min', 148200000),
    plays: 420,
    perDevice: [
      api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: dur('30 h 40 min', 110400000)),
      api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: dur('10 h 30 min', 37800000)),
    ],
    artists: artists,
  );
}

final _boundary = GlobalKey();

Future<void> shot(WidgetTester t, String name, int taps, {double textScale = 1}) async {
  await loadSereneFonts();
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: ProviderScope(
        overrides: [youBackendProvider.overrideWithValue(ShotsBackend()), ...stateOverridesNoRecapAudio, audioSettingsProvider.overrideWith(FakeAudio.new), privateSessionProvider.overrideWith(FakePrivate.new), recapAudioProvider.overrideWithValue(const SilentRecapAudio())],
        child: phone360(const RecapPage(), textScale: textScale),
      ),
    ),
  );
  Future<void> wait(int ms) async {
    for (var w = 0; w < ms; w += 100) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  await wait(600);
  for (var i = 0; i < taps; i++) {
    await t.tapAt(const Offset(345, 300));
    await wait(200);
  }
  await wait(1300);
  final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  debugDisableShadows = false;
  try {
    boundary.markNeedsPaint();
    await t.pump();
    final bytes = await t.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 2);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!;
    });
    final f = File('$screensDir/$name.png');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(bytes!.buffer.asUint8List());
    debugPrint('$name: wrote ${f.path}');
  } finally {
    debugDisableShadows = true;
  }
}

void main() {
  StaggerIn.enabled = false;
  const names = ['01-opening', '02-guess', '03-top-artist', '04-top-song', '05-top-five', '06-top-genre', '07-listening-age', '08-genres-explored', '09-summary'];
  for (var i = 0; i < names.length; i++) {
    testWidgets('card ${names[i]}', (t) => shot(t, 'yim-${names[i]}', i));
  }
  testWidgets('opening 1.3x', (t) => shot(t, 'yim-01-opening-1.3x', 0, textScale: 1.3));
  testWidgets('summary 1.3x', (t) => shot(t, 'yim-09-summary-1.3x', 8, textScale: 1.3));
}

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show RepeatMode;
import 'package:serene_music/core/desktop/desktop_updates.dart';
import 'package:serene_music/core/desktop/desktop_window.dart';
import 'package:serene_music/diagnostics/update_check.dart';
import 'package:serene_music/ui/desktop/pc_now_playing.dart';
import 'package:serene_music/ui/desktop/pc_player_bar.dart';
import 'package:serene_music/ui/desktop/pc_songs.dart';

import '../browse/fakes.dart';

void main() {
  group('sorting and filtering songs', () {
    final songs = [track('1', 'Slate'), track('2', 'Amber', artist: 'Zed'), track('3', 'moss')];
    List<String> ids(List<dynamic> l) => [for (final t in l) t.id as String];

    test('keeps the order it was given', () => expect(ids(arrangeSongs(songs)), ['1', '2', '3']));
    test('sorts by title whatever the case, both ways', () {
      expect(ids(arrangeSongs(songs, sort: PcSort.title)), ['2', '3', '1']);
      expect(ids(arrangeSongs(songs, sort: PcSort.title, down: true)), ['1', '3', '2']);
    });
    test('every word has to match the title, artist or album', () {
      expect(ids(arrangeSongs(songs, filter: 'zed amb')), ['2']);
      expect(arrangeSongs(songs, filter: 'zed moss'), isEmpty);
    });
    test('does not change the list it was given', () {
      arrangeSongs(songs, sort: PcSort.title);
      expect(ids(songs), ['1', '2', '3']);
    });
  });

  test('repeat goes off, all, one, off', () {
    expect(nextRepeat(RepeatMode.off), RepeatMode.all);
    expect(nextRepeat(RepeatMode.all), RepeatMode.one);
    expect(nextRepeat(RepeatMode.one), RepeatMode.off);
  });

  test('a place on the ring is measured clockwise from the top', () {
    expect(ringPlace(const Offset(50, 0), 100), closeTo(0, 0.001));
    expect(ringPlace(const Offset(100, 50), 100), closeTo(0.25, 0.001));
    expect(ringPlace(const Offset(50, 100), 100), closeTo(0.5, 0.001));
    expect(ringPlace(const Offset(0, 50), 100), closeTo(0.75, 0.001));
  });

  test('the window place is read back as it was saved, and junk is ignored', () {
    const r = Rect.fromLTWH(40, 60, 1200, 760);
    final back = readWindow(writeWindow(r, maximised: true));
    expect(back?.bounds, r);
    expect(back?.maximised, isTrue);
    expect(readWindow(null), isNull);
    expect(readWindow('nonsense'), isNull);
    expect(readWindow('{}'), isNull);
  });

  group('updates', () {
    const apk = ReleaseAsset(name: 'SereneMusic-1.2.0-arm64.apk', url: 'https://x/a.apk');
    const exe = ReleaseAsset(name: 'SereneMusic-1.2.0-windows-setup.exe', url: 'https://x/s.exe');
    test('a PC takes the setup file, and nothing from a phone-only release', () {
      expect(pickWindowsAsset([apk, exe]), exe);
      expect(pickWindowsAsset([apk]), isNull);
    });
    test('a phone still takes the APK when a setup file is there too', () {
      expect(pickApkAsset([exe, apk], 'arm64-v8a'), apk);
      expect(pickApkAsset([exe], 'arm64-v8a'), isNull);
    });
  });
}

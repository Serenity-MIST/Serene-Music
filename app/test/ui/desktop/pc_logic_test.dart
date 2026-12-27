import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show RepeatMode;
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/desktop/desktop_updates.dart';
import 'package:serene_music/core/desktop/desktop_window.dart';
import 'package:serene_music/core/player/player_providers.dart' show serenePlayerProvider, visibleChanges;
import 'package:serene_music/core/player/player_types.dart' show PlayerSnapshot;
import 'package:serene_music/core/player/serene_player.dart';
import 'package:serene_music/diagnostics/update_check.dart';
import 'package:serene_music/ui/desktop/pages/pc_settings.dart';
import 'package:serene_music/ui/desktop/pc_data.dart';
import 'package:serene_music/ui/desktop/pc_mini.dart';
import 'package:serene_music/ui/desktop/pc_now_playing.dart';
import 'package:serene_music/ui/desktop/pc_player_bar.dart';
import 'package:serene_music/ui/desktop/pc_sleep.dart';
import 'package:serene_music/ui/desktop/pc_songs.dart';
import 'package:serene_music/ui/desktop/pc_volume.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart' show AboutPage;
import 'package:serene_music/ui/mobile/you/downloads_page.dart';
import 'package:serene_music/ui/mobile/you/setting_anchor.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/settings_registry_page.dart';

import '../browse/fakes.dart';
import '../playing/fixtures.dart' show FakeBackend;

void main() {
  desktopOverride = true;
  tearDownAll(() => desktopOverride = null);
  test('the place in the song is news once a second, everything else at once', () async {
    const first = PlayerSnapshot(playing: true);
    PlayerSnapshot at(int ms, {bool playing = true}) => PlayerSnapshot(playing: playing, position: Duration(milliseconds: ms));
    final out = await visibleChanges(first, Stream.fromIterable([at(100), at(500), at(990), at(1010), at(1300), at(1400, playing: false), at(1450, playing: false), at(0, playing: false)])).toList();
    expect([for (final s in out) (s.position.inMilliseconds, s.playing)], [(1010, true), (1400, false), (0, false)]);
  });

  group('sorting and filtering songs', () {
    final songs = [track('1', 'Slate'), track('2', 'Amber', artist: 'Zed'), track('3', 'moss')];
    List<String> ids(List<dynamic> l) => [for (final t in l) t.id as String];

    test('keeps the order it was given', () => expect(ids(arrangeSongs(songs)), ['1', '2', '3']));
    test('sorts by title whatever the case, both ways', () {
      expect(ids(arrangeSongs(songs, sort: PcSort.title)), ['2', '3', '1']);
      expect(ids(arrangeSongs(songs, sort: PcSort.title, down: true)), ['1', '3', '2']);
    });
    test('sorts by artist and by when it was added', () {
      expect(ids(arrangeSongs(songs, sort: PcSort.artist, down: true)).first, '2');
      expect(ids(arrangeSongs(songs, sort: PcSort.added, down: true, added: {'1': 5, '2': 1, '3': 9})), ['3', '1', '2']);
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

  group('albums not finished', () {
    final album = [for (var i = 1; i <= 4; i++) track('$i', 'Song $i')];
    final artist = album.first.artistDisplay;
    test('carries on after the last song played', () => expect(nextInAlbum(album, [('Song 2', artist), ('Song 1', artist)]), 2));
    test('played to the end is finished', () => expect(nextInAlbum(album, [('Song 4', artist), ('Song 1', artist)]), isNull));
    test('never played, or too short to stop partway, is left out', () {
      expect(nextInAlbum(album, [('Song 2', 'Someone else')]), isNull);
      expect(nextInAlbum(album.take(3).toList(), [('Song 1', artist)]), isNull);
    });
  });

  test('a day is said the way people say it', () {
    final now = DateTime(2026, 12, 24, 1);
    String day(DateTime d) => dayWords(d.millisecondsSinceEpoch, now: now);
    expect(day(DateTime(2026, 12, 24)), 'Today');
    expect(day(DateTime(2026, 12, 23, 23)), 'Yesterday');
    expect(day(DateTime(2026, 12, 21)), 'Monday');
    expect(day(DateTime(2026, 12, 1)), isNot(contains('2026')));
    expect(day(DateTime(2025, 12, 1)), contains('2025'));
  });

  test('the sleep timer says when it stops', () {
    final now = DateTime(2026, 1, 1, 22, 50);
    expect(sleepLine(now: now, songEnd: true, fade: 0), 'Stops when this song ends.');
    expect(sleepLine(now: now, songEnd: false, songs: 1, fade: 0), 'Stops after this song.');
    expect(sleepLine(now: now, left: const Duration(minutes: 15), songEnd: false, fade: 0), 'Stops at 23:05.');
    expect(sleepLine(now: now, left: const Duration(minutes: 15), songEnd: false, fade: 60), 'Stops at 23:05 with a 1 minute fade.');
  });

  test('the small player shows the line before, now and after', () {
    const all = ['one', 'two', 'three'];
    expect(linesAround(all, null), ('', '', 'one'));
    expect(linesAround(all, 0), ('', 'one', 'two'));
    expect(linesAround(all, 2), ('two', 'three', ''));
    expect(linesAround(const [], null), ('', '', ''));
  });

  group('settings', () {
    test('a page the shared code opens lands in its section', () {
      expect(pcSettingsFor(const SettingsPage())?.section, PcPart.playback);
      expect(pcSettingsFor(const AboutPage())?.section, PcPart.about);
      expect(pcSettingsFor(const RegistryPage(pageId: 'history'))?.section, PcPart.history);
      final jump = pcSettingsFor(const SettingJump(id: 'downloads.storage', child: DownloadsPage()))!;
      expect((jump.section, jump.jump), (PcPart.downloads, 'downloads.storage'));
      expect(pcSettingsFor(const SizedBox()), isNull);
    });
    test('finding a setting names its section, and never one the PC lacks', () {
      expect(findSettings('shortcuts').single.part, PcPart.pc);
      expect(findSettings('mono').first.id, 'playback.mono');
      expect(findSettings('vibration'), isEmpty);
      for (final words in ['equaliser', 'dj voice', 'time left', 'contrast', 'playback score', 'home layout', 'record spin']) {
        expect(findSettings(words), isNotEmpty, reason: words);
      }
      expect(findSettings('  '), isEmpty);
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
    test('a release without a Windows file is no update for a PC', () {
      addTearDown(() => desktopOverride = null);
      String body(String file) => '{"tag_name":"v9.0.0","body":"","assets":[{"name":"$file","browser_download_url":"https://x/f"}]}';
      desktopOverride = true;
      expect(parseRelease(body(apk.name), '1.0.0'), isA<UpdateUpToDate>());
      expect(parseRelease(body(exe.name), '1.0.0'), isA<UpdateAvailable>());
      desktopOverride = false;
      expect(parseRelease(body(apk.name), '1.0.0'), isA<UpdateAvailable>());
    });
    test('a phone still takes the APK when a setup file is there too', () {
      expect(pickApkAsset([exe, apk], 'arm64-v8a'), apk);
      expect(pickApkAsset([exe], 'arm64-v8a'), isNull);
    });
  });

  test('a click far up the volume line is a jump, small steps are not', () {
    expect(isLoudJump(0.2, 0.9), isTrue);
    expect(isLoudJump(0, 0.8), isTrue);
    expect(isLoudJump(0.6, 0.95), isFalse);
    expect(isLoudJump(0.1, 0.6), isFalse);
    expect(isLoudJump(0.9, 0.2), isFalse);
  });

  test('a loud jump waits for a yes, and only while something plays', () {
    final c = ProviderContainer(overrides: [playingBackendProvider.overrideWithValue(FakeBackend()), serenePlayerProvider.overrideWithValue(_Quiet())]);
    addTearDown(c.dispose);
    final v = c.read(pcVolumeProvider.notifier)..set(0.2);
    var asked = 0;
    void Function()? yes;
    void ask(void Function() y) {
      asked++;
      yes = y;
    }

    expect(v.slide(0.9, playing: true, ask: ask), isFalse);
    expect(v.slide(0.95, playing: true, ask: ask), isFalse);
    expect(asked, 1, reason: 'a drag asks once');
    expect(c.read(pcVolumeProvider), 0.2);
    yes!();
    expect(c.read(pcVolumeProvider), 0.95);
    v.set(0.2);
    expect(v.slide(1, playing: false, ask: ask), isTrue);
    expect(c.read(pcVolumeProvider), 1);
  });
}

class _Quiet implements SerenePlayer {
  @override
  Future<void> setUserVolume(double v) async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_errors.dart';

void main() {
  test('the real side-file message is ignorable', () {
    expect(isIgnorablePlayerError('Can not open external file /data/user/0/music.serene.app/files/downloads/abc.lrc.'), isTrue);
    expect(isIgnorablePlayerError('can not open external file /x/y.lrc'), isTrue);
  });

  test('real stream errors are not ignorable', () {
    expect(isIgnorablePlayerError('Failed to open https://rr3.example.com/videoplayback?sig=1.'), isFalse);
    expect(isIgnorablePlayerError('HTTP error 403 Forbidden'), isFalse);
    expect(isIgnorablePlayerError('tcp: ffurl_read returned 0xffffff98 / Connection refused'), isFalse);
    expect(isIgnorablePlayerError('Failed to recognize file format.'), isFalse);
    expect(isIgnorablePlayerError(''), isFalse);
  });

  group('isNotPlayableSidecar', () {
    test('side files are refused, any case, query ignored', () {
      for (final u in [
        'file:///data/user/0/music.serene.app/files/downloads/abc.lrc',
        '/data/x/abc.LRC',
        'file:///a/b/notes.txt',
        'file:///a/b/abc.m4a.part',
        'file:///a/b/meta.json',
        'file:///a/b/cover.JPG',
        'file:///a/b/cover.png',
        'file:///a/b/abc.lrc?x=1',
        'file:///a/b/abc.lrc#frag',
      ]) {
        expect(isNotPlayableSidecar(u), isTrue, reason: u);
      }
    });

    test('audio files, streams and the relay address are fine', () {
      for (final u in [
        'file:///a/b/abc.m4a',
        'file:///a/b/abc.mp3',
        'file:///a/b/abc.opus',
        'file:///a/b/abc.webm',
        'file:///a/b/abc.flac',
        'https://cdn.example.com/videoplayback?expire=1&mime=audio%2Fwebm',
        'https://cdn.example.com/a/song.mp3?file=x.lrc.mp3',
        'http://127.0.0.1:41234/tok3n/track-1',
        '',
      ]) {
        expect(isNotPlayableSidecar(u), isFalse, reason: u);
      }
    });
  });

  group('errorIsForPreloaded', () {
    const relayErr = 'tcp: Connection to tcp://127.0.0.1:34779 failed: Connection timed out';
    test('the next song through the relay while a phone copy plays (the car log)', () {
      expect(
        errorIsForPreloaded(relayErr,
            current: 'file:///storage/emulated/0/Music/a.m4a',
            preloaded: 'http://127.0.0.1:34779/tok/01a2'),
        isTrue,
      );
    });
    test('the playing song through the same relay is not blamed on the next', () {
      expect(
        errorIsForPreloaded(relayErr,
            current: 'http://127.0.0.1:34779/tok/a', preloaded: 'http://127.0.0.1:34779/tok/b'),
        isFalse,
      );
    });
    test('an error naming the playing host stays the playing song\'s', () {
      expect(
        errorIsForPreloaded('Failed to open https://rr2.googlevideo.com/x',
            current: 'https://rr2.googlevideo.com/x', preloaded: 'http://127.0.0.1:1/t/b'),
        isFalse,
      );
    });
    test('nothing preloaded: never the next song', () {
      expect(errorIsForPreloaded(relayErr, current: 'file:///a.m4a', preloaded: null), isFalse);
    });
  });
}

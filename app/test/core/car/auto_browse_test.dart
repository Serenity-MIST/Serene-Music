import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show ContextType, Mix, PlayContext, RecentItem, Track;
import 'package:serene_music/core/car/auto_browse.dart';

Track t(String id, String title, [String artist = 'Mara']) => Track(
  id: id,
  title: title,
  artists: const [],
  artistDisplay: artist,
  genres: const [],
  credits: const [],
  isLocal: false,
);

class _Source implements AutoSource {
  final did = <String>[];
  List<Track> songs = [t('1', 'One'), t('2', 'Two'), t('3', 'Three')];
  List<Track> offlineSongs = [];
  List<Named> artists = [], lists = [];
  Future<List<Track>> Function()? onlineAnswer;
  bool hasFresh = true, broken = false, recents = false;

  @override
  Future<List<Track>> liked(int limit) async => broken ? throw StateError('x') : songs;
  @override
  Future<List<({String id, String name, int songs})>> playlists() async => [(id: 'p', name: 'Road', songs: 1)];
  @override
  Future<List<Track>> playlist(String id) async => songs;
  @override
  Future<List<Track>> downloads(int limit) async => songs;
  @override
  Future<List<String>> downloadIds() async => [for (var i = 1; i <= 300; i++) '$i'];
  @override
  Future<List<Mix>> mixes() async => const [];
  @override
  Future<Mix?> mix(String id) async => null;
  @override
  Future<List<RecentItem>> recent(int limit) async => [
    for (final (type, id) in [(ContextType.album, 'a1'), (ContextType.search, '7')])
      if (recents) RecentItem(contextType: type, contextId: id, title: id, lastPlayedAt: 0),
  ];
  @override
  Future<({List<Track> tracks, List<Named> artists, List<Named> playlists})> offline(String text, int limit) async =>
      broken ? throw StateError('x') : (tracks: offlineSongs, artists: artists, playlists: lists);
  @override
  Future<List<Track>> online(String text, int limit) => onlineAnswer?.call() ?? Future.value(const []);
  @override
  Future<void> playTracks(List<String> ids, int start, PlayContext? c) async => did.add('tracks $ids $start ${c?.contextType.name}');
  @override
  Future<void> playContext(ContextType type, String id) async => did.add('context ${type.name} $id');
  @override
  Future<bool> playFresh() async {
    did.add('fresh');
    return hasFresh;
  }

  @override
  Future<void> resume() async => did.add('resume');
}

void main() {
  late _Source s;
  late AutoBrowser b;
  setUp(() {
    s = _Source();
    b = AutoBrowser(source: s, onlineLimit: const Duration(milliseconds: 50));
  });

  test('the first screen', () async {
    final r = await b.children(AudioService.browsableRootId);
    expect(r.map((i) => i.title), ['Play now', 'Playlists', 'Liked', 'Downloads', 'Mixes', 'Recent']);
    expect(r.every((i) => i.playable == false), isTrue);
    expect((await b.children(AutoBrowser.recent)), isEmpty);
    expect((await b.children(AudioService.recentRootId)).single.id, 'resume');
  });

  test('a song in a list plays the list from there', () async {
    final items = await b.children(AutoBrowser.liked);
    expect(items.map((i) => i.title), ['Play all', 'One', 'Two', 'Three']);
    expect(await b.play(items[2].id), isTrue);
    expect(s.did, ['tracks [1, 2, 3] 1 liked']);
    s.did.clear();
    await b.play(items.first.id);
    expect(s.did, ['tracks [1, 2, 3] 0 liked']);
    s.did.clear();
    await b.play((await b.children('playlist:p'))[1].id);
    expect(s.did, ['tracks [1, 2, 3] 0 playlist']);
  });

  test('a long list goes on under Show more, and nothing is left out', () async {
    s.songs = [for (var i = 1; i <= 250; i++) t('$i', 'Song $i')];
    final seen = <String>[];
    var page = AutoBrowser.liked;
    var screens = 0;
    while (true) {
      final rows = await b.children(page);
      expect(rows.length, lessThanOrEqualTo(autoListLimit));
      screens++;
      final more = rows.last.title == 'Show more';
      seen.addAll(rows.where((i) => i.title.startsWith('Song')).map((i) => i.title));
      if (!more) break;
      expect(rows.last.playable, isFalse);
      page = rows.last.id;
    }
    expect(screens, 3);
    expect(seen, [for (var i = 1; i <= 250; i++) 'Song $i']);
    // A song from a later screen still plays the whole list from there.
    await b.play((await b.children('more|99|liked')).first.id);
    expect(s.did.single, endsWith('] 98 liked'));
  });

  test('a list that just fits has no Show more', () async {
    s.songs = [for (var i = 1; i <= 99; i++) t('$i', 'Song $i')];
    final rows = await b.children(AutoBrowser.liked);
    expect(rows, hasLength(100));
    expect(rows.last.title, 'Song 99');
  });

  test('a song that left the list plays alone; an unknown id does nothing', () async {
    await b.play('song|liked|9');
    expect(s.did, ['tracks [9] 0 null']);
    s.did.clear();
    expect(await b.play('what'), isFalse);
    expect(await b.play('context|nothing|1'), isFalse);
    expect(s.did, isEmpty);
    await b.play('context|album|a1');
    expect(s.did, ['context album a1']);
  });

  test('Recent: a list plays as a list, a song that was searched for plays alone', () async {
    s.recents = true;
    for (final i in await b.children(AutoBrowser.recent)) {
      expect(await b.play(i.id), isTrue);
    }
    expect(s.did, ['context album a1', 'tracks [7] 0 null']);
  });

  test('all downloads play, not only the ones on the screen', () async {
    await b.play('all|downloads');
    expect(s.did.single, contains(' 299, 300] 0'));
  });

  test('a hundred at most, and a broken library is an empty list', () async {
    s.songs = [for (var i = 0; i < 400; i++) t('$i', 'S$i')];
    expect(await b.children(AutoBrowser.liked), hasLength(100));
    s.broken = true;
    expect(await b.children(AutoBrowser.liked), isEmpty);
  });

  test('"play" with nothing named starts something', () async {
    await b.playFromSearch('');
    await b.playFromSearch('Play music');
    expect(s.did, ['fresh', 'fresh']);
    s.hasFresh = false;
    await b.playFromSearch(' ');
    expect(s.did.last, 'resume');
  });

  test('spoken: a named playlist, then an exact song, then the artist', () async {
    s.lists = [(id: 'p', name: 'Road trip!')];
    await b.playFromSearch('play road trip');
    expect(s.did.last, 'context playlist p');
    s.artists = [(id: 'ar', name: 'Mara')];
    s.offlineSongs = [t('5', 'Tide')];
    await b.playFromSearch('Mara');
    expect(s.did.last, 'context artist ar');
    s.offlineSongs = [t('5', 'Tide'), t('6', 'Mara')];
    await b.playFromSearch('Mara');
    expect(s.did.last, 'tracks [6, 5] 0 search');
  });

  test('online only when the phone has nothing, and not for long', () async {
    s.onlineAnswer = () async => [t('9', 'Far')];
    expect(await b.playFromSearch('far'), isTrue);
    expect(s.did.last, 'tracks [9] 0 search');
    s.did.clear();
    s.broken = true;
    expect(await b.playFromSearch('far'), isTrue);
    s.did.clear();
    s.onlineAnswer = () => Completer<List<Track>>().future;
    expect(await b.playFromSearch('far'), isFalse);
    expect(await b.search('far'), isEmpty);
    expect(s.did, isEmpty);
  });
}

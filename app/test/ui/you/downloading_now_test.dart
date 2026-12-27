import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/downloading_now.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart' show MkPage;
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'render360.dart';

const _names = [
  ('Morning Tide', 'Harbor Lights'),
  ('A Very Long Song Name That Has To Scroll Across The Row', 'The Quiet Orchestra of Somewhere Far Away'),
  ('Paper Boats', 'Ellis Moor'),
  ('Slow Lanterns', 'Nia & The Fields'),
  ('Glass Garden', 'Kestrel'),
  ('Low Sun', 'Marlow'),
  ('Cedar', 'Aoife Brandt'),
  ('Northern Rooms', 'Tove Hale'),
];

api.Track _track(String id, String title, String artist) => api.Track(
  id: id,
  title: title,
  artists: const [],
  artistDisplay: artist,
  genres: const [],
  credits: const [],
  isLocal: false,
);

class NowBackend extends FakeBackend {
  final events = StreamController<api.DownloadEvent>.broadcast();
  final tracks = <String, api.Track>{};
  bool paused = false;

  @override
  Stream<api.DownloadEvent> downloadEvents() => events.stream;
  @override
  Future<api.Track?> getTrack(String id) async => tracks[id];
  @override
  Future<void> cancelDownload(String id) async => calls.add('cancelDownload:$id');
  @override
  Future<void> pauseDownloads() async => calls.add('pauseDownloads');
  @override
  Future<void> resumeDownloads() async => calls.add('resumeDownloads');
}

api.DownloadItem _item(String id, api.DownloadStatus s, {int done = 0, int total = 0}) =>
    api.DownloadItem(trackId: id, origin: api.DownloadOrigin.manual, status: s, bytesDone: done, bytesTotal: total == 0 ? null : total, attempts: 0, requestedAt: 1);

api.DownloadEvent _prog(String id, int done, int total) => api.DownloadEvent(kind: api.DownloadEventKind.progress, trackId: id, bytesDone: done, bytesTotal: total);
api.DownloadEvent _ev(api.DownloadEventKind k, String id) => api.DownloadEvent(kind: k, trackId: id);

NowBackend _backend(int n, {int downloading = 0}) {
  final b = NowBackend();
  b.downloads = [
    for (var i = 0; i < n; i++)
      _item('id-secret-$i', i < downloading ? api.DownloadStatus.downloading : api.DownloadStatus.queued, done: i < downloading ? 2000000 * (i + 1) : 0, total: i < downloading ? 5000000 : 0),
  ];
  for (var i = 0; i < n; i++) {
    final nm = _names[i % _names.length];
    b.tracks['id-secret-$i'] = _track('id-secret-$i', n > 8 ? '${nm.$1} $i' : nm.$1, nm.$2);
  }
  return b;
}

Widget _app(NowBackend b, Widget child) => ProviderScope(overrides: hostOverrides(b), child: child);
Widget _plain(NowBackend b) => _app(b, MaterialApp(theme: sereneTheme(), home: const Scaffold(body: SingleChildScrollView(child: DownloadingNowSection()))));

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
}

Widget _shotSection(NowBackend b) => _app(b, const MkPage(title: 'Downloads', children: [DownloadingNowSection()]));
Widget _shotPage(NowBackend b) => _app(b, const DownloadingNowPage());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;

  testWidgets('seeds from the list: downloading first, then waiting, with names and percent', (t) async {
    final b = _backend(3);
    b.downloads = [
      _item('id-secret-0', api.DownloadStatus.queued),
      _item('id-secret-1', api.DownloadStatus.downloading, done: 42, total: 100),
      _item('id-secret-2', api.DownloadStatus.done),
    ];
    await t.pumpWidget(_plain(b));
    await _settle(t);
    expect(find.text('Downloading now · 2'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('Waiting'), findsOneWidget);
    final first = t.getTopLeft(find.text('42%')).dy;
    expect(first, lessThan(t.getTopLeft(find.text('Waiting')).dy));
    expect(find.textContaining('id-secret'), findsNothing);
    expect(find.text('A Very Long Song Name That Has To Scroll Across The Row'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('live events move progress, order and removal', (t) async {
    final b = _backend(2);
    await t.pumpWidget(_plain(b));
    await _settle(t);
    expect(find.text('Waiting'), findsNWidgets(2));
    b.events.add(_prog('id-secret-1', 10, 100));
    await _settle(t);
    expect(find.text('10%'), findsOneWidget);
    // The downloading one moved above the waiting one.
    expect(t.getTopLeft(find.text('10%')).dy, lessThan(t.getTopLeft(find.text('Waiting')).dy));
    b.events.add(_prog('id-secret-1', 75, 100));
    await _settle(t);
    expect(find.text('75%'), findsOneWidget);
    b.events.add(_ev(api.DownloadEventKind.queued, 'id-secret-5'));
    await _settle(t);
    expect(find.text('Downloading now · 3'), findsOneWidget);
    b.events.add(_ev(api.DownloadEventKind.done, 'id-secret-1'));
    b.events.add(_ev(api.DownloadEventKind.failed, 'id-secret-0'));
    await _settle(t);
    expect(find.text('Downloading now · 1'), findsOneWidget);
    expect(find.text('75%'), findsNothing);
    b.events.add(_ev(api.DownloadEventKind.removed, 'id-secret-5'));
    await _settle(t);
    expect(find.textContaining('Downloading now'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a song that fails stays, says why, and can be tried again', (t) async {
    final b = _backend(2);
    await t.pumpWidget(_plain(b));
    await _settle(t);
    b.events.add(const api.DownloadEvent(kind: api.DownloadEventKind.failed, trackId: 'id-secret-0', error: "couldn't download (the source refused)"));
    await _settle(t);
    expect(find.text('Downloading now · 1'), findsOneWidget);
    expect(find.text("Couldn't download · 1"), findsOneWidget);
    expect(find.text('Morning Tide'), findsOneWidget);
    expect(find.text('The source refused it'), findsOneWidget);
    await t.tap(find.byKey(const Key('retryNow:id-secret-0')));
    b.events.add(_ev(api.DownloadEventKind.queued, 'id-secret-0'));
    await _settle(t);
    expect(b.calls, contains('retryDownload:id-secret-0'));
    expect(find.textContaining("Couldn't download"), findsNothing);
    expect(find.text('Downloading now · 2'), findsOneWidget);
    b.events.add(const api.DownloadEvent(kind: api.DownloadEventKind.failed, trackId: 'id-secret-0', error: 'storage error: not enough free space'));
    await _settle(t);
    expect(find.text('No space left on this phone'), findsOneWidget);
    await t.tap(find.byKey(const Key('dismissFailed:id-secret-0')));
    await _settle(t);
    expect(find.textContaining("Couldn't download"), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  test('a failure is said in plain words, never the raw error', () {
    expect(downloadFailure(null), "It didn't download");
    expect(downloadFailure('no source could play this song: x'), 'No source has this song');
    expect(downloadFailure('network error: server answered 503 Service Unavailable'), "The source isn't working right now");
    expect(downloadFailure('network error: download ended early (5 of 9 bytes)'), 'The download was cut off');
    expect(downloadFailure('network error: error sending request'), 'The connection dropped');
    expect(downloadFailure('plugin x failed (Internal): TypeError'), "It didn't download");
  });

  testWidgets('events that arrive before the list is read still count', (t) async {
    final b = _backend(1);
    await t.pumpWidget(_plain(b));
    b.events.add(_ev(api.DownloadEventKind.removed, 'id-secret-0'));
    await _settle(t);
    expect(find.textContaining('Downloading now'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('nothing waiting or downloading shows nothing at all', (t) async {
    final b = _backend(0);
    await t.pumpWidget(_plain(b));
    await _settle(t);
    expect(find.textContaining('Downloading now'), findsNothing);
    expect(t.getSize(find.byType(DownloadingNowSection)).height, 0);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('16 at once: five rows and Show all 16, the page lists them all', (t) async {
    t.view.physicalSize = const Size(720, 6000);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final b = _backend(16, downloading: 4);
    await t.pumpWidget(_plain(b));
    await _settle(t);
    expect(find.text('Downloading now · 16'), findsOneWidget);
    expect(find.byKey(const Key('showAllDownloading')), findsOneWidget);
    expect(find.text('Show all 16'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('id-secret')), findsNWidgets(5));
    await t.tap(find.text('Show all 16'));
    await _settle(t);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(DownloadingNowPage), findsOneWidget);
    expect(find.byKey(const Key('cancel:id-secret-15'), skipOffstage: false), findsOneWidget);
    expect(find.descendant(of: find.byType(DownloadingNowPage), matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('id-secret')), skipOffstage: false), findsNWidgets(16));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('cancel calls cancelDownload and the song leaves', (t) async {
    final b = _backend(2);
    await t.pumpWidget(_plain(b));
    await _settle(t);
    await t.tap(find.byKey(const Key('cancel:id-secret-0')));
    await _settle(t);
    expect(b.calls, contains('cancelDownload:id-secret-0'));
    expect(find.text('Downloading now · 1'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('pause all and resume all', (t) async {
    final b = _backend(2, downloading: 1);
    await t.pumpWidget(_plain(b));
    await _settle(t);
    await t.tap(find.byKey(const Key('pauseAllDownloads')));
    await _settle(t);
    expect(b.calls, contains('pauseDownloads'));
    expect(find.text('Resume all'), findsOneWidget);
    expect(find.text('Paused'), findsNWidgets(2));
    await t.tap(find.byKey(const Key('pauseAllDownloads')));
    await _settle(t);
    expect(b.calls, contains('resumeDownloads'));
    expect(find.text('Pause all'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an unknown song shows a calm placeholder, never its id', (t) async {
    final b = _backend(1);
    b.tracks.clear();
    await t.pumpWidget(_plain(b));
    await _settle(t);
    expect(find.text('Getting the song name'), findsOneWidget);
    expect(find.textContaining('id-secret'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  group('screenshots', () {
    testWidgets('section 360', (t) => render360(t, 's1-downloading-now', _shotSection(_backend(5, downloading: 3)), height: 1200));
    testWidgets('section 360 1.3x', (t) => render360(t, 's1-downloading-now-1.3x', _shotSection(_backend(5, downloading: 3)), height: 1400, textScale: 1.3));
    testWidgets('section with show all 360', (t) => render360(t, 's1-downloading-now-more', _shotSection(_backend(16, downloading: 4)), height: 1600));
    testWidgets('all 16 360', (t) => render360(t, 's1-all-16', _shotPage(_backend(16, downloading: 4)), height: 4200));
    testWidgets('all 16 360 1.3x', (t) => render360(t, 's1-all-16-1.3x', _shotPage(_backend(16, downloading: 4)), height: 5200, textScale: 1.3));
  });
}

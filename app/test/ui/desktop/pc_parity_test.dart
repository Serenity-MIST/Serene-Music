// What the phone has, on the PC: Home's shelves, pins, the library's filters,
// folders, and the queue.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope, WidgetRef;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/design/desktop/pc_kit.dart';
import 'package:serene_music/ui/desktop/pc_songs.dart' show PcSongs;
import 'package:serene_music/ui/desktop/pages/pc_collection.dart';
import 'package:serene_music/ui/desktop/pages/pc_home.dart';
import 'package:serene_music/ui/desktop/pages/pc_library.dart';
import 'package:serene_music/ui/desktop/pages/pc_search.dart';
import 'package:serene_music/ui/desktop/pc_items.dart';
import 'package:serene_music/ui/desktop/pc_nav.dart';
import 'package:serene_music/ui/mobile/browse/data.dart' show SearchView, WeekListening;
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart' show homeClockProvider;
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart' show queueViewProvider, suggestedAfterQueueProvider;
import 'package:serene_music/ui/mobile/you/history_page.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show pushYou;

import '../browse/fakes.dart';
import 'pc_shell_test.dart' show nav, pumpShell, backend;

class _Extras extends HomeExtrasBackend {
  final list = [
    const HomePin(kind: PinKind.album, id: 'al1', title: 'Low Tide', subtitle: 'Mara Ellis'),
    const HomePin(kind: PinKind.playlist, id: 'p1', title: 'Early train', subtitle: '3 songs'),
  ];
  final calls = <String>[];
  @override
  Future<List<HomePin>> pins() async => [...list];
  @override
  Future<void> pin(PinKind kind, String id) async => calls.add('pin ${kind.name} $id');
  @override
  Future<void> unpin(PinKind kind, String id) async => calls.add('unpin ${kind.name} $id');
  @override
  Future<void> reorder(List<HomePinRef> order) async => calls.add('order ${order.map((r) => r.id).join(',')}');
  @override
  Future<List<OnThisDayItem>> onThisDay(int limit) async => [];
  @override
  Future<List<SnoozedTrack>> snoozed() async => [];
}

class _Store implements HomeShelfStore {
  String? kept;
  @override
  Future<String?> load() async => kept;
  @override
  Future<void> save(String json) async => kept = json;
}

class _You extends YouBackend {
  _You(this.plays);
  final List<PlayEntry> plays;
  final gone = <String>[];
  @override
  Future<List<PlayEntry>> recentPlays({int limit = 30, int? beforeMs}) async => plays;
  @override
  Future<void> deletePlay(String id) async => gone.add(id);
}

QueueEntry _e(String uid, String title, QueueOrigin o) => QueueEntry(uid: uid, origin: o, track: track(uid, title));

void main() {
  setUp(() => desktopOverride = true);
  tearDown(() => desktopOverride = null);

  late _Extras extras;
  late _Store store;
  FakeData full() => FakeData(
    lists: [fakePlaylist('p1', 'Early train')],
    mixes: [mix('m1', 'Daily Mix 1', MixKind.daily)],
    recent: const [RecentItem(contextType: ContextType.playlist, contextId: 'p1', title: 'Early train', lastPlayedAt: 1)],
    library: LibraryView(pinned: const [], items: [LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Early train')), LibraryEntry(kind: LibraryEntryKind.album, count: 8, album: album('al9', 'Harbour'))]),
    liked: {'t1'},
    tracks: [track('t1', 'First Light')],
  );
  Future<void> pump(WidgetTester t, {FakeData? data, List<dynamic> more = const []}) async {
    extras = _Extras();
    store = _Store();
    await pumpShell(t, size: const Size(1280, 1400), data: data ?? full(), more: [
      homeExtrasBackendProvider.overrideWithValue(extras),
      homeShelfStoreProvider.overrideWithValue(store),
      homeClockProvider.overrideWithValue(() => DateTime(2026, 12, 24, 19)),
      weekListeningProvider.overrideWith((_) async => const WeekListening(total: '6 h 40 min', split: '', days: [10, 0, 30, 5, 60, 20, 45])),
      ...more.cast(),
    ]);
  }

  Finder inHome(String s) => find.descendant(of: find.byType(PcHome), matching: find.text(s));

  testWidgets('Home greets you and has what the phone has', (t) async {
    await pump(t);
    for (final s in ['Good evening', 'Play now', 'For you', 'Ask Serene', 'Mixes', 'Pinned', 'Mood mixes', 'Calm', 'Party', 'This week', '6 h 40 min', 'Made for you']) {
      expect(inHome(s), findsWidgets, reason: s);
    }
    await t.tap(inHome('Mixes'));
    await settle(t);
    expect(inHome('Daily Mix 1'), findsOneWidget);
    expect(inHome('Mood mixes'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a part of Home can be hidden, moved and brought back', (t) async {
    await pump(t);
    await t.ensureVisible(inHome('Mood mixes'));
    await settle(t);
    await t.tap(inHome('Mood mixes'), buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Hide').last);
    await settle(t);
    expect(inHome('Mood mixes'), findsNothing);
    expect(store.kept, contains('{"id":"mood","hidden":true}'));
    await t.ensureVisible(inHome('This week'));
    await settle(t);
    await t.tap(inHome('This week'), buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Move up').last);
    await settle(t);
    expect(t.getTopLeft(inHome('This week')).dy, lessThan(t.getTopLeft(inHome('Pinned')).dy));
    await t.ensureVisible(find.text('Show the hidden parts of Home'));
    await settle(t);
    await t.tap(find.text('Show the hidden parts of Home'));
    await settle(t);
    expect(inHome('Mood mixes'), findsOneWidget);
  });

  testWidgets('pins can be moved and taken off', (t) async {
    await pump(t);
    await t.tap(inHome('Low Tide').first, buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Move right').last);
    await settle(t);
    expect(extras.calls, ['order p1,al1']);
    await t.tap(inHome('Low Tide').first, buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Unpin from Home').last);
    await settle(t);
    expect(extras.calls.last, 'unpin album al1');
  });

  testWidgets('the library is searched and filtered', (t) async {
    await pump(t);
    nav(t).open(const PcLibrary());
    await settle(t);
    Finder inLib(String s) => find.descendant(of: find.byType(PcLibrary), matching: find.text(s));
    expect(inLib('Harbour'), findsWidgets);
    await t.enterText(find.descendant(of: find.byType(PcLibrary), matching: find.byType(PcField)), 'early');
    await settle(t);
    expect(inLib('Harbour'), findsNothing);
    expect(inLib('Early train'), findsWidgets);
    await t.enterText(find.descendant(of: find.byType(PcLibrary), matching: find.byType(PcField)), '');
    await settle(t);
    await t.tap(inLib('All of it'));
    await settle(t);
    await t.tap(find.text('With liked songs').last);
    await settle(t);
    // Only an album with a liked song in it is left.
    expect(inLib('Harbour'), findsNothing);
    expect(inLib('Low Tide'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('the queue is in parts, and a removed song comes back with Undo', (t) async {
    final view = QueueView(
      state: const QueueState(items: [], index: 0, shuffle: false, repeat: RepeatMode.off, positionMs: 0, updatedAt: 0),
      current: _e('q0', 'Playing', QueueOrigin.context),
      upcoming: [_e('q1', 'Mine', QueueOrigin.user), _e('q2', 'Listed', QueueOrigin.context)],
    );
    await pump(t, more: [
      queueViewProvider.overrideWith((_) async => view),
      suggestedAfterQueueProvider.overrideWith((_) async => [track('s1', 'Maybe this')]),
    ]);
    nav(t).togglePanel(PcPanel.queue);
    await settle(t);
    for (final s in ['Added by you', 'Then', 'Suggested. Click to add']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    Future<void> remove() async {
      await t.tap(find.text('Mine'), buttons: kSecondaryButton);
      await settle(t);
      await t.tap(find.text('Remove from the queue').last);
      await settle(t);
      expect(find.text('Mine'), findsNothing);
    }

    await remove();
    await t.tap(find.text('Undo'));
    await settle(t);
    expect(find.text('Mine'), findsOneWidget);
    expect(backend.calls.where((c) => c.startsWith('remove')), isEmpty);
    await remove();
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    expect(backend.calls, contains('remove q1'));
    await t.tap(find.text('Maybe this'));
    await settle(t);
    expect(backend.calls, contains('add s1'));
  });

  testWidgets('a play is removed from history with the mouse', (t) async {
    final plays = [for (final (i, n) in ['First Light', 'Slate'].indexed) PlayEntry(id: 'h$i', playedAtMs: 0, title: n)];
    final back = _You(plays);
    await pump(t, more: [youBackendProvider.overrideWithValue(back)]);
    pushYou<void>(t.element(find.byType(PcHome)), const HistoryPage());
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    await t.tap(find.byWidgetPredicate((w) => w is PcIcon && w.name == 'Remove “Slate” from history'));
    await settle(t);
    await t.tap(find.text('Remove from history').last);
    await settle(t);
    expect(back.gone, ['h1']);
  });

  testWidgets('a list that is all here says so in place of Download', (t) async {
    await pump(t, data: FakeData(liked: {'t1'}, downloaded: {'t1'}, tracks: [track('t1', 'First Light')]));
    nav(t).open(const PcLiked());
    await settle(t);
    expect(find.byWidgetPredicate((w) => w is PcIcon && w.name == 'Downloaded'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is PcIcon && w.name == 'Download'), findsNothing);
  });

  testWidgets('search can show only what is on this PC', (t) async {
    await pump(t, data: FakeData(downloaded: {'t1'}, searchResult: SearchView(tracks: [track('t1', 'First Light'), track('t2', 'First Snow', album: 'al2')], done: true)));
    ProviderScope.containerOf(t.element(find.byType(PcHome))).read(pcQueryProvider.notifier).set('first');
    nav(t).open(const PcSearch());
    await settle(t);
    Finder inSearch(String s) => find.descendant(of: find.byType(PcSearch), matching: find.text(s));
    expect(inSearch('First Snow'), findsOneWidget);
    await t.tap(inSearch('On this PC'));
    await settle(t);
    expect(inSearch('First Snow'), findsNothing);
    expect(inSearch('First Light'), findsOneWidget);
  });

  testWidgets('songs by a blocked artist are greyed out, and a downloaded song has no mark', (t) async {
    await pump(t, data: FakeData(liked: {'t1'}, downloaded: {'t1'}, tracks: [track('t1', 'First Light')]), more: [hiddenTrackIdsProvider.overrideWith((_) async => {'ar1'})]);
    nav(t).open(const PcLiked());
    await settle(t);
    expect(find.descendant(of: find.byType(PcLiked), matching: find.textContaining('Hidden')), findsOneWidget);
    // The page says it once, beside Play; the song's own row does not.
    expect(find.descendant(of: find.byWidgetPredicate((w) => w is PcSongs), matching: find.byTooltip('Downloaded')), findsNothing);
  });

  testWidgets('a recent song or radio plays when it is opened', (t) async {
    final data = FakeData(recent: const [RecentItem(contextType: ContextType.radio, contextId: 'artist:ar1', title: 'Mara Ellis radio', lastPlayedAt: 1)]);
    await pump(t, data: data);
    PcItems(t.element(find.byType(PcHome)), t.element(find.byType(PcHome)) as WidgetRef).recent(data.recent.first)
      ..onOpen()
      ..onPlay!();
    await settle(t);
    expect(data.calls.where((c) => c == 'recent:artist:ar1'), hasLength(2));
  });
}

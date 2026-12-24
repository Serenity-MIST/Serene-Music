// Home pins, "On this day", snooze and ratings (round 2 features).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/actions.dart';
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart';
import 'package:serene_music/ui/mobile/browse/features/on_this_day.dart';
import 'package:serene_music/ui/mobile/browse/features/pins.dart';
import 'package:serene_music/ui/mobile/browse/features/snooze.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';

import 'fakes.dart';

class FakeExtras extends HomeExtrasBackend {
  FakeExtras({List<HomePin>? pins, this.day = const [], List<SnoozedTrack>? snoozed, this.pinError})
      : pinList = [...?pins],
        snoozedList = [...?snoozed];
  final List<HomePin> pinList;
  final List<OnThisDayItem> day;
  final List<SnoozedTrack> snoozedList;
  final String? pinError;
  final calls = <String>[];
  int? stars;

  @override
  Future<List<HomePin>> pins() async => [...pinList];
  @override
  Future<void> pin(PinKind kind, String id) async {
    if (pinError != null) throw Exception(pinError);
    calls.add('pin:${kind.name}:$id');
    pinList.add(HomePin(kind: kind, id: id, title: 'Pinned $id', subtitle: ''));
  }

  @override
  Future<void> unpin(PinKind kind, String id) async {
    calls.add('unpin:${kind.name}:$id');
    pinList.removeWhere((p) => p.kind == kind && p.id == id);
  }

  @override
  Future<void> reorder(List<HomePinRef> order) async {
    calls.add('reorder:${[for (final o in order) o.id].join(',')}');
    final by = {for (final p in pinList) p.id: p};
    pinList
      ..clear()
      ..addAll([for (final o in order) by[o.id]!]);
  }

  @override
  Future<List<OnThisDayItem>> onThisDay(int limit) async => day;
  @override
  Future<void> snooze(String trackId, int days) async => calls.add('snooze:$trackId:$days');
  @override
  Future<void> unsnooze(String trackId) async {
    calls.add('unsnooze:$trackId');
    snoozedList.removeWhere((s) => s.track.id == trackId);
  }

  @override
  Future<List<SnoozedTrack>> snoozed() async => [...snoozedList];
  @override
  Future<int?> rating(String trackId) async => stars;
  @override
  Future<void> setRating(String trackId, int? s) async {
    calls.add('rate:$trackId:$s');
    stars = s;
  }
}

HomePin pin(PinKind k, String id, String title) => HomePin(kind: k, id: id, title: title, subtitle: k.name);

/// A page with one button that runs [onTap].
Future<void> pump(WidgetTester t, FakeExtras fx, {FakeData? data, Widget? page, void Function(BuildContext, WidgetRef)? onTap}) async {
  await pumpBrowse(
    t,
    page ??
        Consumer(
          builder: (context, ref, _) => Center(child: GestureDetector(onTap: () => onTap!(context, ref), child: const Text('GO'))),
        ),
    data: data ?? FakeData(tracks: [track('t1', 'First Light'), track('t2', 'Second Wind')]),
    extra: [homeExtrasBackendProvider.overrideWithValue(fx)],
  );
}

Future<void> go(WidgetTester t) async {
  await t.tap(find.text('GO'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
}

void main() {
  group('pins', () {
    testWidgets('the shelf shows the pins; long-press offers Unpin, Move left, Move right', (t) async {
      final fx = FakeExtras(pins: [pin(PinKind.album, 'a1', 'Low Tide'), pin(PinKind.artist, 'r1', 'Mara Ellis'), pin(PinKind.song, 's1', 'First Light')]);
      await pump(t, fx, page: Consumer(builder: (c, ref, _) => PinsShelf(pins: ref.watch(homePinsProvider).value ?? const [])));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Low Tide'), findsOneWidget);
      expect(find.text('First Light'), findsOneWidget);
      await t.longPress(find.text('Low Tide'));
      await t.pump(const Duration(milliseconds: 500));
      for (final l in ['Unpin', 'Move left', 'Move right']) {
        expect(find.text(l), findsOneWidget);
      }
      await t.tap(find.text('Move right'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, contains('reorder:r1,a1,s1'));
    });

    testWidgets('Unpin from the long-press dialog', (t) async {
      final fx = FakeExtras(pins: [pin(PinKind.album, 'a1', 'Low Tide')]);
      await pump(t, fx, page: Consumer(builder: (c, ref, _) => PinsShelf(pins: ref.watch(homePinsProvider).value ?? const [])));
      await t.pump(const Duration(milliseconds: 300));
      await t.longPress(find.text('Low Tide'));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('Unpin'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['unpin:album:a1']);
    });

    testWidgets('a pinned song plays when tapped', (t) async {
      final data = FakeData(tracks: [track('s1', 'First Light')]);
      final fx = FakeExtras(pins: [pin(PinKind.song, 's1', 'First Light')]);
      await pump(t, fx, data: data, page: Consumer(builder: (c, ref, _) => PinsShelf(pins: ref.watch(homePinsProvider).value ?? const [])));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('First Light'));
      await t.pump();
      expect(data.played, ['tracks:[s1]:0:null:false']);
    });

    testWidgets('togglePin pins, then unpins', (t) async {
      final fx = FakeExtras();
      await pump(t, fx, onTap: (c, ref) => togglePin(c, ref, PinKind.playlist, 'p1'));
      await go(t);
      expect(fx.calls, ['pin:playlist:p1']);
      expect(find.text('Pinned to Home'), findsOneWidget);
      await go(t);
      expect(fx.calls, ['pin:playlist:p1', 'unpin:playlist:p1']);
    });

    testWidgets('past 6 the core words show in a centred message', (t) async {
      final fx = FakeExtras(pinError: 'You can pin up to 6.');
      await pump(t, fx, onTap: (c, ref) => togglePin(c, ref, PinKind.album, 'a9'));
      await go(t);
      expect(find.textContaining('You can pin up to 6.'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
    });

    test('an older saved layout gets pins at the top, on this day at the end', () {
      // Pins and Mood mixes join at the top of a custom order that lacks them.
      final p = parseShelves('[{"id":"week"},{"id":"jump"}]');
      expect([for (final s in p) s.id], ['pins', 'mood', 'week', 'jump', 'onthisday', 'made']);
      // An older layout that is just the old default (the old "more" shelf, nothing hidden) gets the new default.
      final old = parseShelves('[{"id":"jump"},{"id":"more"},{"id":"week"}]');
      expect([for (final s in old) s.id], ['jump', 'pins', 'mood', 'week', 'onthisday', 'made']);
      expect(homeShelfIds.first, 'jump');
      expect(homeShelfIds.last, 'made');
    });

    testWidgets('the song menu has Pin to Home, Rate and Snooze', (t) async {
      final fx = FakeExtras();
      await pump(t, fx, onTap: (c, ref) => showTrackMore(c, ref, track('t1', 'First Light')));
      await go(t);
      expect(find.text('Pin to Home'), findsOneWidget);
      expect(find.text('Rate'), findsOneWidget);
      expect(find.text('Snooze for 30 days'), findsOneWidget);
      await t.ensureVisible(find.text('Pin to Home'));
      await t.tap(find.text('Pin to Home'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['pin:song:t1']);
    });
  });

  group('on this day', () {
    OnThisDayItem item(String id, int year, int n) => OnThisDayItem(track: track(id, 'Song $id'), year: year, playCount: n);

    test('the subtitle', () {
      expect(onThisDayLine(item('a', 2024, 3)), 'Played 3 times in 2024');
      expect(onThisDayLine(item('a', 2023, 1)), 'Played once in 2023');
    });

    testWidgets('the song menu offers Wrong song, but not for a file on the phone', (t) async {
      for (final local in [false, true]) {
        final fx = FakeExtras();
        await pump(t, fx, onTap: (c, ref) => showTrackMore(c, ref, track('t1', 'First Light', local: local)));
        await go(t);
        expect(find.text('Wrong song'), local ? findsNothing : findsOneWidget);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('rows show the subtitle; tap plays from that song', (t) async {
      final data = FakeData(tracks: const []);
      final items = [item('t1', 2024, 3), item('t2', 2023, 1)];
      await pump(t, FakeExtras(), data: data, page: OnThisDayShelf(items: items));
      expect(find.text('Played 3 times in 2024'), findsOneWidget);
      expect(find.text('Played once in 2023'), findsOneWidget);
      await t.tap(find.text('Song t2'));
      await t.pump();
      expect(data.played.single, startsWith('tracks:[t1, t2]:1:'));
    });
  });

  group('snooze', () {
    testWidgets('snoozes for 30 days and offers Undo', (t) async {
      final fx = FakeExtras();
      await pump(t, fx, onTap: (c, ref) => snoozeSong(c, ref, 't1', now: () => DateTime(2026, 12, 8)));
      await go(t);
      expect(fx.calls, ['snooze:t1:30']);
      expect(find.text('Snoozed until 7 Jan 2027'), findsOneWidget);
      await t.tap(find.text('Undo'));
      await t.pump();
      expect(fx.calls, ['snooze:t1:30', 'unsnooze:t1']);
    });

    testWidgets('the page lists snoozed songs with an until date and Unsnooze', (t) async {
      final until = DateTime(2027, 1, 7).millisecondsSinceEpoch;
      final fx = FakeExtras(snoozed: [SnoozedTrack(track: track('t1', 'First Light'), untilMs: until)]);
      await pump(t, fx, page: const SnoozedSongsPage());
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('First Light'), findsOneWidget);
      expect(find.textContaining('until 7 Jan 2027'), findsOneWidget);
      await t.tap(find.text('Unsnooze'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['unsnooze:t1']);
      expect(find.text('Nothing snoozed'), findsOneWidget);
    });

    testWidgets('the song menu of a snoozed song offers Unsnooze and the list', (t) async {
      final fx = FakeExtras(snoozed: [SnoozedTrack(track: track('t1', 'First Light'), untilMs: DateTime(2027, 1, 7).millisecondsSinceEpoch)]);
      await pump(t, fx, onTap: (c, ref) => showTrackMore(c, ref, track('t1', 'First Light')));
      // Let the snoozed list load (as Home does) before the menu opens.
      final container = ProviderScope.containerOf(t.element(find.text('GO')));
      await container.read(snoozedTracksProvider.future);
      await go(t);
      expect(find.text('Unsnooze'), findsOneWidget);
      expect(find.text('Snooze for 30 days'), findsNothing);
      expect(find.text('Snoozed songs'), findsOneWidget);
    });
  });

  group('ratings', () {
    testWidgets('five big stars; tapping 4 rates the song', (t) async {
      final fx = FakeExtras();
      await pump(t, fx, onTap: (c, ref) => showTrackMore(c, ref, track('t1', 'First Light')));
      await go(t);
      await t.ensureVisible(find.text('Rate'));
      await t.tap(find.text('Rate'));
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(seconds: 1)); // the menu has finished closing
      final stars = find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.star);
      expect(stars, findsNWidgets(5));
      expect(find.text('Clear rating'), findsNothing);
      await t.tap(stars.at(3));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['rate:t1:4']);
    });

    testWidgets('Clear rating shows when rated and clears it', (t) async {
      final fx = FakeExtras()..stars = 3;
      await pump(t, fx, onTap: (c, ref) => showTrackMore(c, ref, track('t1', 'First Light')));
      await go(t);
      await t.ensureVisible(find.text('Rate'));
      await t.tap(find.text('Rate'));
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.text('Clear rating'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['rate:t1:null']);
    });
  });
}

import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/ui/mobile/playing/home_widget_sync.dart';

import 'fixtures.dart';

class _Sink implements HomeWidgetSink {
  final data = <String, Object?>{};
  int refreshes = 0;
  int pinRefreshes = 0;
  @override
  Future<void> refreshPins() async => pinRefreshes++;
  @override
  Future<void> save(String key, Object? value) async => data[key] = value;
  @override
  Future<void> refresh() async => refreshes++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('widgets get the song, state and colours, only when something changes', () async {
    final sink = _Sink();
    final ctl = StreamController<PlayerSnapshot>();
    final c = ProviderContainer(overrides: [
      homeWidgetEnabledProvider.overrideWithValue(true),
      homeWidgetSinkProvider.overrideWithValue(sink),
      homeWidgetCoverFileProvider.overrideWithValue((_) async => null),
      homeWidgetPinsCountProvider.overrideWithValue(() async => 3),
      playerSnapshotProvider.overrideWith((ref) => ctl.stream),
    ]);
    addTearDown(() {
      c.dispose();
      ctl.close();
    });
    c.listen(homeWidgetSyncProvider, (_, _) {});
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

    ctl.add(nowPlayingSnap(positionSec: 10));
    await settle();
    expect(sink.data['np_title'], 'Drift Line');
    expect(sink.data['np_artist'], 'Mara Ellis');
    expect(sink.data['np_playing'], true);
    expect(sink.data['np_tint'], isA<int>());
    expect((sink.data['np_tint'] as int).bitLength, lessThanOrEqualTo(32));
    expect(sink.data['ctx_title'], 'Daily Mix 1');
    expect(sink.data['pins_count'], 3);
    final base = sink.refreshes;

    // The position ticks: nothing to push.
    ctl.add(nowPlayingSnap(positionSec: 11));
    ctl.add(nowPlayingSnap(positionSec: 12));
    await settle();
    expect(sink.refreshes, base);

    // The app leaving or returning redraws the pins widget.
    final pinsBefore = sink.pinRefreshes;
    TestWidgetsFlutterBinding.ensureInitialized().handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(sink.pinRefreshes, pinsBefore + 1);

    // Paused: one more update.
    ctl.add(nowPlayingSnap(positionSec: 12).copyWith(playing: false));
    await settle();
    expect(sink.data['np_playing'], false);
    expect(sink.refreshes, base + 1);
  });
}

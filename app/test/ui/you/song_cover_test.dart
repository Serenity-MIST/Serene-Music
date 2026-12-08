// Fix: downloaded, hidden and alarm songs show the song's real cover (its artwork),
// and an unknown song gets the calm default, never a made-up sample cover.
// Run: flutter test test/ui/you/song_cover_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/song_cover.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart' show coverImageFor;
import 'package:serene_music/ui/mobile/you/you_backend.dart' show youBackendProvider;
import 'package:serene_music/ui/mobile/you/you_providers.dart';

import 'mockup_b.dart';

class _ArtBackend extends MockupBackend {
  @override
  Future<api.Track?> getTrack(String id) async {
    if (id != 'known') return null;
    return api.Track(
      id: 'known',
      title: 'Known',
      artists: const [api.ArtistCredit(artistId: 'a', name: 'Someone', featured: false)],
      artistDisplay: 'Someone',
      genres: const [],
      credits: const [],
      isLocal: false,
      artworkUrl: 'https://example.test/art.jpg',
    );
  }
}

Future<CoverArt> _cover(WidgetTester t, String id) async {
  await t.pumpWidget(ProviderScope(
    overrides: [youBackendProvider.overrideWithValue(_ArtBackend())],
    child: MaterialApp(home: SongCoverArt(id: id)),
  ));
  await t.pump();
  await t.pump();
  final c = t.widget<CoverArt>(find.byType(CoverArt));
  await _drain(t);
  return c;
}

Future<void> _drain(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets('a known track id gives its artwork', (t) async {
    // (Not drawn here: a real image load leaves a retry timer behind in tests.)
    final container = ProviderContainer(overrides: [youBackendProvider.overrideWithValue(_ArtBackend())]);
    final tr = await container.read(songCoverProvider('known').future);
    expect(tr, isNotNull);
    expect(coverImageFor(tr!), isNotNull);
    container.dispose();
    await _drain(t);
  });

  testWidgets('an unknown track id gives the calm default, not a sample cover', (t) async {
    for (final id in ['nobody', '', 'another-id']) {
      final c = await _cover(t, id);
      expect(c.image, isNull, reason: id);
      expect(c.cover, SereneCover.lowTide, reason: id);
    }
  });

  testWidgets('the lookup goes through songCoverProvider and gives the track', (t) async {
    final container = ProviderContainer(overrides: [youBackendProvider.overrideWithValue(_ArtBackend())]);
    final tr = await container.read(songCoverProvider('known').future);
    expect(tr?.artworkUrl, 'https://example.test/art.jpg');
    expect(await container.read(songCoverProvider('nope').future), isNull);
    container.dispose();
    await _drain(t);
  });
}

// The artist line of TrackRow, TopResultCard and MiniPlayer can be its own tap target.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> _pump(WidgetTester tester, Widget child) =>
    tester.pumpWidget(MaterialApp(theme: sereneTheme(), home: Scaffold(body: Center(child: child))));

typedef _Build = Widget Function(VoidCallback onTap, VoidCallback? onArtistTap);

void main() {
  final cases = <String, _Build>{
    'TrackRow': (onTap, onArtistTap) => TrackRow(title: 'Song Title', artist: 'Artist Name', onTap: onTap, onArtistTap: onArtistTap),
    'TopResultCard': (onTap, onArtistTap) => TopResultCard(title: 'Song Title', subtitle: 'Artist Name', onTap: onTap, onArtistTap: onArtistTap),
    'MiniPlayer': (onTap, onArtistTap) => MiniPlayer(title: 'Song Title', artist: 'Artist Name', onTap: onTap, onArtistTap: onArtistTap),
  };

  cases.forEach((name, build) {
    group(name, () {
      testWidgets('artist tap calls onArtistTap, not onTap', (tester) async {
        var rowTaps = 0, artistTaps = 0;
        await _pump(tester, build(() => rowTaps++, () => artistTaps++));
        await tester.tap(find.text('Artist Name'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(artistTaps, 1);
        expect(rowTaps, 0);
      });

      testWidgets('title tap calls onTap', (tester) async {
        var rowTaps = 0, artistTaps = 0;
        await _pump(tester, build(() => rowTaps++, () => artistTaps++));
        await tester.tap(find.text('Song Title'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(rowTaps, 1);
        expect(artistTaps, 0);
      });

      testWidgets('without onArtistTap the artist tap calls onTap', (tester) async {
        var rowTaps = 0;
        await _pump(tester, build(() => rowTaps++, null));
        await tester.tap(find.text('Artist Name'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(rowTaps, 1);
      });
    });
  });
}

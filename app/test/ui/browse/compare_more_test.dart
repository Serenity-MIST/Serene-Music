// Side-by-side of the Edit playlist and Import report screens with their
// mockups (see compare_test.dart). Never fails on differences: read the images
// in build/screens/compare/.
//
//   flutter test test/ui/browse/compare_more_test.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/ui/mobile/browse/pages/edit_playlist_page.dart';
import 'package:serene_music/ui/mobile/extras/import/import_report_page.dart';

import '../../../tool/compare/harness.dart';
import 'compare_test.dart' show mock;
import 'mock_data.dart';

/// "Coastline" from Spotify: 52 songs, 46 matched, 1 to check, 5 not found.
const coastline = ImportReport(
  sourceUrl: 'https://open.spotify.com/playlist/coastline',
  title: 'Coastline',
  total: 52,
  matched: 46,
  notFound: [
    ImportMiss(position: 8, title: 'Quiet Pier (Demo)', artists: ['Halden Rowe'], reason: 'No match found'),
    ImportMiss(position: 17, title: 'Gull Song', artists: ['The Larkfield Three'], reason: 'No match found'),
    ImportMiss(position: 23, title: 'Undertow, Live at Brenn', artists: ['Odile Varga'], reason: 'No match found'),
    ImportMiss(position: 31, title: 'Salt Road', artists: ['Wren Ashby'], reason: 'No match found'),
    ImportMiss(position: 44, title: 'Slow Harbour', artists: ['Odile Varga'], reason: 'No match found'),
  ],
  uncertain: [
    ImportMiss(position: 12, title: 'Paper Moons', artists: ['Linnea Park'], reason: 'Low confidence match · 3:58 vs 4:21'),
  ],
  warnings: [],
  complete: true,
);

void main() {
  compareTest(
    'browse-edit-playlist',
    () => ProviderScope(overrides: mockOverrides(), child: const EditPlaylistPage('pl-low-tide-mornings')),
    mockup: mock('03-edit-playlist', 'edit_playlist'),
  );
  compareTest(
    'browse-import-report',
    () => ProviderScope(overrides: mockOverrides(), child: const ImportReportPage(report: coastline)),
    mockup: mock('04-import-report', 'import_report'),
  );
}

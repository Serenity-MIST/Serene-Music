// Side-by-side of every Browse screen with its mockup phone, using the design
// system's harness (app/tool/compare). Never fails on differences: read the
// images in build/screens/compare/.
//
//   flutter test test/ui/browse/compare_test.dart
//
// Mockup renders: design/mobile/renders/ (node tool/compare/render_mockups.mjs);
// the album still comes from the concept video and lives in build/browse-compare/mock.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/shell/shell_frame.dart';

import '../../../tool/compare/harness.dart';
import 'mock_data.dart';

/// Mockup render: the design system's file when it exists, else ours.
String mock(String renders, String ours) {
  final a = '$rendersDir/$renders.png';
  if (File(a).existsSync()) return a;
  return '$appDir/build/browse-compare/mock/$ours.png'.replaceAll('\\', '/');
}

/// A top-level or pushed Browse page with the mockup's mini player and nav.
Widget chrome(Widget page, {required int tab, bool nav = true, bool offline = false, bool playlist03 = false}) => ProviderScope(
      overrides: mockOverrides(offline: offline, playlist03: playlist03),
      child: nav
          ? ShellFrame(
              body: page,
              miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.38),
              nav: SereneNavBar(index: tab, onChanged: (_) {}),
            )
          : page,
    );

void main() {
  compareTest('browse-home-online', () => chrome(const HomePage(), tab: 0), mockup: mock('05-home-online', 'home_online'));
  compareTest('browse-home-offline', () => chrome(const HomePage(), tab: 0, offline: true),
      mockup: mock('05-home-offline', 'home_offline'), offline: true);
  compareTest('browse-search-online', () => chrome(const SearchPage(initialQuery: 'drift'), tab: 1),
      mockup: mock('05-search-online', 'search_online'));
  compareTest('browse-search-offline', () => chrome(const SearchPage(initialQuery: 'drift'), tab: 1, offline: true),
      mockup: mock('05-search-offline', 'search_offline'), offline: true);
  compareTest('browse-library', () => chrome(const LibraryPage(), tab: 2), mockup: mock('01-library', 'library'));
  compareTest('browse-playlist-online', () => chrome(const PlaylistPageView('pl-low-tide-mornings'), tab: 2),
      mockup: mock('05-playlist-online', 'playlist_online'));
  compareTest('browse-playlist-offline', () => chrome(const PlaylistPageView('pl-low-tide-mornings'), tab: 2, offline: true),
      mockup: mock('05-playlist-offline', 'playlist_offline'), offline: true);
  compareTest('browse-playlist-03', () => chrome(const PlaylistPageView('pl-low-tide-mornings'), tab: 2, playlist03: true),
      mockup: mock('03-playlist', 'playlist'));
  compareTest('browse-artist', () => chrome(const ArtistPageView('ar-mara-ellis'), tab: 2), mockup: mock('03-artist', 'artist'));
  compareTest('browse-album', () => chrome(const AlbumPageView('al-low-tide'), tab: 1), mockup: mock('video-album', 'album'));
}

/// Where the PC app is and has been: the page in the middle, with Back and
/// Forward as in a browser, and the panel on the right.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../diagnostics/app_log.dart';
import '../../diagnostics/pc_watch.dart';
import '../mobile/browse/browse.dart';
import '../mobile/browse/pages/album_page.dart';
import '../mobile/browse/pages/artist_page.dart';
import '../mobile/browse/pages/collection_page.dart';
import '../mobile/browse/pages/library_lists.dart';
import 'pages/pc_artist.dart';
import 'pages/pc_collection.dart';
import 'pages/pc_home.dart';
import '../mobile/ask/ask_page.dart';
import '../mobile/ask/story_page.dart';
import '../mobile/moments/for_you_page.dart';
import '../mobile/you/activity_page.dart';
import '../mobile/you/history_page.dart';
import '../mobile/you/profile_page.dart';
import '../mobile/you/stats_page.dart';
import '../mobile/you/recap_page.dart';
import 'pages/pc_library.dart';
import 'pages/pc_profile.dart';
import 'pages/pc_settings.dart';
import 'pages/pc_search.dart';
import 'pages/pc_wrapped.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/effects.dart';

/// Which page is open, for the sidebar's highlight.
enum PcPlace { home, search, library, liked, downloads, playlist, album, artist, settings, profile, other }

class PcRoute extends PageRouteBuilder<Object?> {
  PcRoute(this.page, this.place, this.id)
    : super(
        settings: RouteSettings(name: '${page.runtimeType}'),
        transitionDuration: const Duration(milliseconds: 120),
        reverseTransitionDuration: const Duration(milliseconds: 80),
        pageBuilder: (_, _, _) => page,
        transitionsBuilder: (context, a, _, child) => MediaQuery.disableAnimationsOf(context) ? child : FadeTransition(opacity: a, child: child),
      );
  final Widget page;
  final PcPlace place;
  final String? id;

  /// Off for a page far behind you: its pictures and lists are let go, and Back
  /// builds it again at the same place.
  bool _keep = true;
  @override
  bool get maintainState => _keep;

  void _setKeep(bool on) {
    if (_keep == on) return;
    _keep = on;
    changedInternalState();
  }
}

/// The PC page for a page the shared code opens. [from] is the page it was opened
/// on: a page of settings opened from Settings or Profile stays beside its list.
PcRoute pcRouteFor(Widget page, [Widget? from]) => switch (page) {
  PcHome() || HomePage() => PcRoute(const PcHome(), PcPlace.home, null),
  PcSearch() || SearchPage() => PcRoute(const PcSearch(), PcPlace.search, null),
  PcLibrary() => PcRoute(page, PcPlace.library, null),
  LibraryPage() => PcRoute(const PcLibrary(), PcPlace.library, null),
  FolderPage(:final folder) => PcRoute(PcLibrary(folder: folder), PcPlace.library, folder.id),
  AlbumPageView(:final id) => PcRoute(PcAlbum(id), PcPlace.album, id),
  ArtistPageView(:final id, :final name) => PcRoute(PcArtist(id, name: name), PcPlace.artist, id),
  PlaylistPageView(:final id) => PcRoute(PcPlaylist(id), PcPlace.playlist, id),
  RemotePlaylistPageView(:final playlist) => PcRoute(PcRemote(playlist), PcPlace.playlist, playlist.providerRef),
  MixPageView(:final id) => PcRoute(PcMix(id), PcPlace.other, id),
  PcLiked() || LikedSongsPage() => PcRoute(const PcLiked(), PcPlace.liked, null),
  PcDownloads() || DownloadedSongsPage() => PcRoute(const PcDownloads(), PcPlace.downloads, null),
  ProfilePage() || PcProfile() => PcRoute(const PcProfile(), PcPlace.profile, null),
  PcSettings(:final section, :final child) => PcRoute(page, PcPlace.settings, child == null ? section.name : null),
  // Laid out for the PC already.
  StatsPage() || HistoryPage() || ForYouPage() || AskPage() || StoryPage() => PcRoute(PcWrapped(whole: true, child: page), PcPlace.other, null),
  ActivityPage() => PcRoute(const PcWrapped(whole: true, child: StatsPage(initial: 2)), PcPlace.other, null),
  _ => switch (pcSettingsFor(page) ?? (from is PcSettings ? PcSettings(section: from.section, child: page) : null)) {
    final PcSettings s => PcRoute(s, PcPlace.settings, s.child == null && s.jump == null ? s.section.name : null),
    null => PcRoute(PcWrapped(whole: page is RecapPage, child: page), PcPlace.other, null),
  },
};

enum PcPanel { none, playing, queue, lyrics }

class PcNav extends ChangeNotifier {
  PcNav() {
    observer = _Watch(this);
    PcWatch.pages = () => pages;
  }

  final key = GlobalKey<NavigatorState>();
  late final NavigatorObserver observer;
  final _routes = <PcRoute>[];
  final _forward = <PcRoute>[];

  /// More pages than this behind you are dropped, oldest first.
  static const _most = 20;

  /// Pages kept ready: the one you see and those just behind it.
  static const _ready = 4;

  /// Pages that can be built again from what is stored. The others may hold
  /// something typed.
  static const _rebuilds = {PcPlace.home, PcPlace.library, PcPlace.liked, PcPlace.downloads, PcPlace.playlist, PcPlace.album, PcPlace.artist, PcPlace.profile};

  /// How many pages are behind you, and how many of them hold memory.
  (int, int) get pages => (_routes.length, _routes.where((r) => r._keep).length);

  PcRoute? get here => _routes.lastOrNull;
  bool get canBack => nowPlaying || _routes.length > 1;
  bool get canForward => _forward.isNotEmpty;

  PcPanel panel = PcPanel.none;
  bool nowPlaying = false;

  /// Closed by hand: it stays away until it is asked for again.
  bool _closed = false;

  /// What is beside the page. A window with room to spare shows the playing song.
  PcPanel shown({required bool roomy}) => _shown = panel != PcPanel.none || _closed || !roomy ? panel : PcPanel.playing;
  PcPanel _shown = PcPanel.none;

  /// What is beside the page now.
  PcPanel get showing => panel == PcPanel.none ? _shown : panel;

  void togglePanel(PcPanel p) {
    final close = (panel == PcPanel.none ? _shown : panel) == p;
    // Lyrics or the queue closed: back to the playing song, if that was there.
    if (p == PcPanel.playing) _closed = close;
    panel = close ? PcPanel.none : p;
    notifyListeners();
  }

  void showNowPlaying(bool on) {
    if (nowPlaying == on) return;
    nowPlaying = on;
    AppLog.line('nav', on ? 'now playing' : 'now playing closed');
    PcWatch.instance?.page(on ? 'Now playing' : here?.settings.name ?? 'PcHome');
    notifyListeners();
  }

  Future<Object?> open(Widget page) {
    final r = pcRouteFor(page, here?.page);
    nowPlaying = false;
    // The page you are on already.
    if (here != null && here!.place == r.place && here!.id == r.id && (r.id != null || (r.place != PcPlace.other && r.place != PcPlace.settings) || _same(here!.page, r.page))) {
      notifyListeners();
      return Future.value();
    }
    _forward.clear();
    ThemeEffects.instance.came(ThemeCue.page);
    return _push(r);
  }

  /// The same settings page again (Ctrl+comma twice).
  static bool _same(Widget a, Widget b) => a is PcWrapped && b is PcWrapped && identical(a.child, b.child);

  Future<Object?> _push(PcRoute r) {
    if (_routes.length >= _most) key.currentState!.removeRoute(_routes[1]);
    return key.currentState!.push<Object?>(r);
  }

  void back() {
    if (nowPlaying) return showNowPlaying(false);
    key.currentState?.maybePop();
  }

  void forward() {
    if (_forward.isEmpty) return;
    final r = _forward.removeLast();
    _push(PcRoute(r.page, r.place, r.id));
  }

  void _changed() => WidgetsBinding.instance.addPostFrameCallback((_) {
    for (var i = 0; i < _routes.length; i++) {
      final r = _routes[i];
      // The last Library stays: it knows what you typed and how it is sorted.
      final lastLibrary = r.place == PcPlace.library && !_routes.skip(i + 1).any((o) => o.place == PcPlace.library);
      r._setKeep(i >= _routes.length - _ready || lastLibrary || !_rebuilds.contains(r.place));
    }
    notifyListeners();
  });
}

class _Watch extends NavigatorObserver {
  _Watch(this.nav);
  final PcNav nav;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PcRoute) return;
    nav._routes.add(route);
    AppLog.line('nav', 'open ${route.settings.name}');
    PcWatch.instance?.page(route.settings.name!);
    nav._changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PcRoute) return;
    nav._routes.remove(route);
    nav._forward.add(route);
    if (nav.here case final PcRoute r) PcWatch.instance?.page(r.settings.name!);
    nav._changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    nav._routes.remove(route);
    nav._changed();
  }
}

final pcNavProvider = ChangeNotifierProvider<PcNav>((ref) => PcNav());

/// The app shell: four tabs (Home, Search, Library, Profile), each with its
/// own Navigator so pages keep the mini player and nav in view.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' show ContextType, Track;
import '../../../core/player/player_providers.dart';
import '../../../core/player/serene_player.dart' show openSongChoices;
import '../../../design/design.dart';
import '../browse/browse.dart';
import '../browse/played_order.dart';
import '../browse/widgets.dart' show PageFrame;
import '../playing/playing.dart';
import '../browse/motion/fade_through.dart';
import '../browse/motion/scroll_stretch.dart';
import '../playing/calm_mode.dart' show openCalm;
import '../playing/source_sheet.dart' show SourceSheet;
import 'onboarding_page.dart';
import 'device_strip.dart';
import 'quick_shortcuts.dart';
import 'scroll_top.dart';
import 'shell_frame.dart';
import '../you/settings_registry_page.dart' show applyYouPrefs;
import '../you/you.dart';
import '../../../diagnostics/app_log.dart';
import '../../../diagnostics/slow_watch.dart';

/// True when the player has a song, so the mini player slot shows.
/// Tests override this.
final shellHasTrackProvider = Provider<bool>(
  (ref) => ref.watch(playerSnapshotProvider).value?.track != null,
);

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, this.miniPlayer, this.pages});

  /// Replaces the real mini player (tests).
  final Widget? miniPlayer;

  /// Replaces the four tab roots (tests).
  final List<Widget>? pages;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _index = 0;
  final _keys = List.generate(4, (_) => GlobalKey<NavigatorState>());
  final _heroes = List.generate(4, (_) => HeroController());
  // One per tab: the shell scrolls the tab root to the top when its tab is tapped again.
  final _scrolls = List.generate(4, (_) => ScrollController());
  final _logs = List.generate(4, (i) => [AppLogRouteObserver(skipFirst: true), ScreenWatch(tab: i)]);
  late final _watches = List.generate(4, (_) => _StackWatch(_stackChanged));

  @override
  void initState() {
    super.initState();
    // Once, at start-up: apply the saved settings that act at once (Vibration). Never
    // lets a missing store (tests, no core yet) stop the shell.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        applyYouPrefs(ProviderScope.containerOf(context, listen: false)).catchError((Object _) {});
      } catch (_) {/* keep the defaults */}
    });
    // From the start: a list started on Home is at the top when the Library opens.
    ref.listenManual(startedHereProvider, (_, _) {});
    installQuickShortcuts(_onShortcut);
    openSongChoices = _chooseUpload;
  }

  /// No source was sure of [t]: its uploads to choose from. The chosen one plays
  /// next (at once when nothing else plays).
  void _chooseUpload(Track t) {
    if (!mounted) return;
    showSereneSheet<void>(
      context,
      builder: (_) => SourceSheet(
        track: t,
        title: 'Which one is it?',
        onPicked: () {
          if (!mounted || ref.read(playerSnapshotProvider).value?.track?.id == t.id) return;
          ref.read(browseDataProvider).playNext([t.id]).then(
            (_) {
              if (mounted) showSereneMessage(context, 'Playing next');
            },
            onError: (Object _) {},
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    if (openSongChoices == _chooseUpload) openSongChoices = null;
    for (final c in _scrolls) {
      c.dispose();
    }
    super.dispose();
  }

  late final List<Widget> _roots = widget.pages ??
      const [
        HomePage(),
        SearchPage(),
        LibraryPage(),
        _ProfileRoot(),
      ];

  void _select(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (i == _index) {
      // Tapping the current tab: on a pushed page, back to the tab's first page;
      // already there, the main list glides to the top.
      final nav = _keys[i].currentState;
      if (nav != null && nav.canPop()) {
        nav.popUntil((r) => r.isFirst);
      } else {
        scrollToTop(_scrolls[i]);
      }
    } else {
      setState(() => _index = i);
    }
  }

  /// A long-press app-icon shortcut was used.
  void _onShortcut(String type) {
    if (!mounted) return;
    switch (type) {
      case QuickShortcut.search:
        _openTab(1);
      case QuickShortcut.liked:
        _openTab(2);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final c = _keys[2].currentContext;
          if (c != null && c.mounted) openLiked(c);
        });
      case QuickShortcut.resume:
        ref.read(serenePlayerProvider).play();
      case QuickShortcut.calm:
        unawaited(_calm());
      default:
        final tap = QuickShortcut.widgetTap(type);
        if (tap != null) unawaited(_widgetTap(tap.play, tap.kind, tap.id));
    }
  }

  /// Right after a start the saved song is still being loaded: give it a moment.
  Future<void> _calm() async {
    for (var i = 0; i < 20 && mounted && !ref.read(shellHasTrackProvider); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!mounted) return;
    if (ref.read(shellHasTrackProvider)) {
      openCalm(context);
    } else {
      showSereneMessage(context, 'Play a song first, then open Calm mode.');
    }
  }

  /// A pin or "last played" was tapped on the home screen.
  Future<void> _widgetTap(bool play, String kind, String id) async {
    try {
      final list = ContextType.values.where((t) => t.name == kind).firstOrNull;
      if (kind == 'song') {
        await ref.read(browseDataProvider).playTracks([id], 0, null, false);
      } else if (play && list != null) {
        await ref.read(browseDataProvider).playContext(list, id, shuffle: false);
      } else if (play) {
        await ref.read(serenePlayerProvider).play();
      } else {
        _openTab(2);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final c = _keys[2].currentContext;
          if (c == null || !c.mounted) return;
          switch (kind) {
            case 'playlist':
              openPlaylist(c, id);
            case 'album':
              openAlbum(c, id);
            case 'artist':
              openArtist(c, id);
          }
        });
      }
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't start playback.");
    }
  }

  /// Shows tab [i] at its first page.
  void _openTab(int i) {
    // Now Playing and other full-screen pages lie on top of the tabs.
    Navigator.of(context).popUntil((r) => r.isFirst);
    _keys[i].currentState?.popUntil((r) => r.isFirst);
    setState(() => _index = i);
  }

  /// Home, on its first page: nothing left for the shell to do on Back.
  bool get _canLeave => _index == 0 && !(_keys[0].currentState?.canPop() ?? false);

  /// A page opened or closed in a tab: `canPop` may have changed.
  void _stackChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _onBack() {
    final nav = _keys[_index].currentState;
    if (nav != null && nav.canPop()) {
      nav.pop();
    } else if (_index != 0) {
      setState(() => _index = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ScreenNow.tab != _index) {
      ScreenNow.tab = _index;
      AppLog.line('nav', 'tab ${ScreenNow.tabs[_index]}');
    }
    final hasTrack = ref.watch(shellHasTrackProvider);
    return OnboardingGate(
      child: ScrollConfiguration(
        behavior: const SereneScrollBehavior(),
        child: PopScope(
          // Back leaves the app (with the system's back preview) only from Home's first
          // page. Anywhere else the shell handles it: pop the page, or go to Home.
          canPop: _canLeave,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _onBack();
          },
          child: DeviceWatch(builder: (context, strip) => ShellFrame(
            strip: strip,
            body: FadeThroughIndexed(
              index: _index,
              children: [
                for (var i = 0; i < 4; i++)
                  Navigator(
                    key: _keys[i],
                    // Nested navigators need their own controller for covers to fly (CoverHero).
                    observers: [_heroes[i], _watches[i], ..._logs[i]],
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => TabScroll(controller: _scrolls[i], child: _roots[i]),
                    ),
                  ),
              ],
            ),
            // The mini player and the nav are always on screen; scrolling never moves them.
            miniPlayer: hasTrack ? (widget.miniPlayer ?? const PlayingMiniPlayer()) : null,
            nav: SereneNavBar(index: _index, onChanged: _select),
          )),
        ),
      ),
    );
  }
}

/// Tells the shell when a tab's page stack changes.
class _StackWatch extends NavigatorObserver {
  _StackWatch(this.changed);
  final VoidCallback changed;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
}

class _ProfileRoot extends StatelessWidget {
  const _ProfileRoot();
  @override
  Widget build(BuildContext context) => const PageFrame(child: ProfilePage());
}

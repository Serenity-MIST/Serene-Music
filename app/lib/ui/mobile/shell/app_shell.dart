/// The app shell: four tabs (Home, Search, Library, Profile), each with its
/// own Navigator so pages keep the mini player and nav in view.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/player/player_providers.dart';
import '../../../design/design.dart';
import '../browse/browse.dart';
import '../browse/widgets.dart' show PageFrame;
import '../playing/playing.dart';
import 'shell_frame.dart';
import '../you/you.dart';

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

  late final List<Widget> _roots = widget.pages ??
      const [
        HomePage(),
        SearchPage(),
        LibraryPage(),
        _ProfileRoot(),
      ];

  void _select(int i) {
    if (i == _index) {
      // Tapping the current tab goes back to its first page.
      _keys[i].currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _index = i);
    }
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
    final hasTrack = ref.watch(shellHasTrackProvider);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: ShellFrame(
        body: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < 4; i++)
              Navigator(
                key: _keys[i],
                // Nested navigators need their own controller for covers to fly (CoverHero).
                observers: [_heroes[i]],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => _roots[i],
                ),
              ),
          ],
        ),
        miniPlayer: hasTrack ? (widget.miniPlayer ?? const PlayingMiniPlayer()) : null,
        nav: SereneNavBar(index: _index, onChanged: _select),
      ),
    );
  }
}

class _ProfileRoot extends StatelessWidget {
  const _ProfileRoot();
  @override
  Widget build(BuildContext context) => const PageFrame(child: ProfilePage());
}

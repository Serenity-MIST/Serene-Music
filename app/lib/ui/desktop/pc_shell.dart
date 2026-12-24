/// The PC app's window: sidebar, page, panel, and the player along the bottom.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart' show Track;
import '../../core/player/player_providers.dart';
import '../../core/player/serene_player.dart' show openSongChoices;
import '../../design/design.dart';
import '../../diagnostics/app_log.dart';
import '../mobile/browse/actions.dart' show toggleLike;
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import '../mobile/playing/playing_backend.dart';
import '../mobile/playing/source_sheet.dart';
import '../mobile/you/settings_page.dart';
import '../mobile/you/settings_registry_page.dart' show applyYouPrefs;
import 'pages/pc_home.dart';
import 'pages/pc_library.dart';
import 'pages/pc_search.dart';
import 'pc_kit.dart';
import 'pc_nav.dart';
import 'pc_now_playing.dart';
import 'pc_panel.dart';
import 'pc_player_bar.dart';
import 'pc_sidebar.dart';
import 'pc_volume.dart';

class PcShell extends ConsumerStatefulWidget {
  const PcShell({super.key});
  @override
  ConsumerState<PcShell> createState() => _PcShellState();
}

class _PcShellState extends ConsumerState<PcShell> {
  final _search = FocusNode(debugLabel: 'search');
  final _heroes = HeroController();
  late final _nav = ref.read(pcNavProvider);

  @override
  void initState() {
    super.initState();
    PcInput.start();
    SereneFit.playerBar = PcSize.playerBar;
    desktopPush = _nav.open;
    openSongChoices = _chooseUpload;
    HardwareKeyboard.instance.addHandler(_key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(pcVolumeProvider);
      try {
        applyYouPrefs(ProviderScope.containerOf(context, listen: false)).catchError((Object _) {});
      } catch (_) {/* keep the defaults */}
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    if (openSongChoices == _chooseUpload) openSongChoices = null;
    desktopPush = null;
    SereneFit.playerBar = 0;
    _search.dispose();
    _heroes.dispose();
    super.dispose();
  }

  /// No source was sure of [t]: its uploads to choose from.
  void _chooseUpload(Track t) {
    if (!mounted) return;
    showSereneSheet<void>(
      context,
      builder: (_) => SourceSheet(
        track: t,
        title: 'Which one is it?',
        onPicked: () {
          if (!mounted || ref.read(playerSnapshotProvider).value?.track?.id == t.id) return;
          unawaited(ref.read(browseDataProvider).playNext([t.id]).then((_) {
            if (mounted) showSereneMessage(context, 'Playing next');
          }, onError: (Object _) {}));
        },
      ),
    );
  }

  void _find() {
    _nav.open(const PcSearch());
    // The page that opens takes the keyboard first, so ask again once it is there.
    WidgetsBinding.instance.addPostFrameCallback((_) => _search.requestFocus());
    Timer(const Duration(milliseconds: 160), () {
      if (mounted && !_search.hasFocus && _nav.here?.place == PcPlace.search) _search.requestFocus();
    });
  }

  bool get _typing {
    final c = FocusManager.instance.primaryFocus?.context;
    return c != null && (c.widget is EditableText || c.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  /// A button reached with Tab: Space presses it, as everywhere in Windows.
  bool get _onButton {
    final c = FocusManager.instance.primaryFocus?.context;
    return PcInput.keyboard.value && c != null && c.findAncestorWidgetOfExactType<FocusableActionDetector>() != null;
  }

  /// The window's shortcuts. They leave typing and open dialogs alone.
  bool _key(KeyEvent e) {
    if (e is KeyUpEvent || !mounted) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final k = HardwareKeyboard.instance;
    final b = ref.read(playingBackendProvider);
    final ctrl = k.isControlPressed, alt = k.isAltPressed, shift = k.isShiftPressed;
    final song = ref.read(playerSnapshotProvider).value?.track;
    final key = e.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      if (_nav.nowPlaying) {
        _nav.showNowPlaying(false);
      } else if (_typing) {
        FocusManager.instance.primaryFocus?.unfocus();
      } else if (_nav.panel != PcPanel.none) {
        _nav.togglePanel(_nav.panel);
      } else {
        return false;
      }
      return true;
    }
    if (alt && !ctrl && key == LogicalKeyboardKey.arrowLeft) {
      _nav.back();
      return true;
    }
    if (alt && !ctrl && key == LogicalKeyboardKey.arrowRight) {
      _nav.forward();
      return true;
    }
    if (ctrl && !alt) {
      if (_typing && (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) return false;
      final v = ref.read(pcVolumeProvider.notifier);
      switch (key) {
        case LogicalKeyboardKey.keyF || LogicalKeyboardKey.keyK:
          _find();
        case LogicalKeyboardKey.keyN:
          newPlaylist(context, ref);
        case LogicalKeyboardKey.comma:
          _nav.open(const SettingsPage());
        case LogicalKeyboardKey.keyU:
          _nav.togglePanel(PcPanel.queue);
        case LogicalKeyboardKey.keyL when shift:
          _nav.togglePanel(PcPanel.lyrics);
        case LogicalKeyboardKey.keyL when song != null:
          toggleLike(ref, song, !(ref.read(likedIdsProvider).value?.contains(song.id) ?? false));
        case LogicalKeyboardKey.keyP when song != null:
          _nav.showNowPlaying(!_nav.nowPlaying);
        case LogicalKeyboardKey.keyM:
          v.mute();
        case LogicalKeyboardKey.arrowRight when song != null:
          b.next();
        case LogicalKeyboardKey.arrowLeft when song != null:
          b.previous();
        case LogicalKeyboardKey.arrowUp:
          v.nudge(0.05);
        case LogicalKeyboardKey.arrowDown:
          v.nudge(-0.05);
        default:
          return false;
      }
      return true;
    }
    if (key == LogicalKeyboardKey.space && !alt && !shift && !_typing && !_onButton && song != null) {
      if (e is KeyDownEvent) b.playPause();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final nav = ref.watch(pcNavProvider);
    return Scaffold(
      backgroundColor: SereneColors.ground,
      body: Listener(
        // The mouse's own Back and Forward buttons.
        onPointerDown: (e) {
          if (e.buttons & kBackMouseButton != 0) nav.back();
          if (e.buttons & kForwardMouseButton != 0) nav.forward();
        },
        child: LayoutBuilder(
          builder: (context, box) {
            final compact = box.maxWidth < PcSize.compact;
            // In a narrow window the panel lies over the page instead of squeezing it.
            final beside = box.maxWidth >= px(1120);
            final panel = nav.panel == PcPanel.none ? null : const PcSidePanel();
            return Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ExcludeFocus(
                          excluding: nav.nowPlaying,
                          child: Row(
                            children: [
                              PcSidebar(compact: compact, searchFocus: _search),
                              Expanded(
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: ClipRect(
                                        child: Navigator(
                                          key: nav.key,
                                          observers: [nav.observer, _heroes, AppLogRouteObserver(skipFirst: true)],
                                          onGenerateInitialRoutes: (_, _) => [pcRouteFor(const PcHome())],
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: px(20),
                                      top: px(12),
                                      child: Row(
                                        children: [
                                          PcIcon(SereneIcons.back, name: 'Back', keys: 'Alt+Left', onTap: nav.canBack ? nav.back : null),
                                          PcIcon(SereneIcons.chevronRight, name: 'Forward', keys: 'Alt+Right', onTap: nav.canForward ? nav.forward : null),
                                        ],
                                      ),
                                    ),
                                    if (compact && nav.here?.place == PcPlace.search)
                                      Positioned(right: PcSize.gutter, top: px(12), width: px(280), child: PcSearchBox(focus: _search)),
                                    if (panel != null && !beside) Positioned(right: 0, top: 0, bottom: 0, child: panel),
                                  ],
                                ),
                              ),
                              if (panel != null && beside) panel,
                            ],
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
                          child: nav.nowPlaying ? const PcNowPlaying() : const IgnorePointer(child: SizedBox.expand()),
                        ),
                      ),
                    ],
                  ),
                ),
                const PcPlayerBar(),
              ],
            );
          },
        ),
      ),
    );
  }
}

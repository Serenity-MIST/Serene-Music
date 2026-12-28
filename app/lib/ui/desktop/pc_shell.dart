/// The PC app's window: the title bar, sidebar and player are one frame in the
/// colour of the cover that is playing; the page lies on it.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart' show Track;
import '../../core/desktop/desktop_window.dart';
import '../../core/player/player_providers.dart';
import '../../core/player/serene_player.dart' show openSongChoices;
import '../../design/theme/opening.dart';
import '../../design/design.dart';
import '../../diagnostics/app_log.dart';
import '../mobile/browse/actions.dart' show toggleLike;
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import '../mobile/playing/covers.dart';
import '../mobile/playing/playing_backend.dart';
import '../mobile/playing/sleep_sheet.dart';
import '../mobile/playing/source_sheet.dart';
import '../mobile/you/settings_page.dart';
import '../mobile/you/settings_registry_page.dart' show applyYouPrefs;
import 'pages/pc_home.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_dialogs.dart';
import 'pc_mini.dart';
import 'pc_nav.dart';
import 'pc_now_playing.dart';
import 'pc_panel.dart';
import 'pc_player_bar.dart';
import 'pc_sidebar.dart';
import 'pc_songs.dart' show pcSongsHaveKeys;
import 'pc_title_bar.dart';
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
    DesktopWindow.onSleep = _sleep;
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
    DesktopWindow.onSleep = null;
    SereneFit.playerBar = 0;
    _search.dispose();
    _heroes.dispose();
    super.dispose();
  }

  void _sleep(int? minutes) {
    final c = ref.read(sleepControlProvider);
    unawaited((minutes == null ? c.cancel() : minutes == 0 ? c.endOfSong() : c.minutes(minutes)).catchError((Object _) {}));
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
    if (_nav.nowPlaying) _nav.showNowPlaying(false);
    // The box is not there yet when Now Playing was open.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _search.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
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
    if (DesktopWindow.mini.value) return _miniKey(e);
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
        case LogicalKeyboardKey.keyL when song != null && !pcSongsHaveKeys:
          toggleLike(ref, song, !(ref.read(likedIdsProvider).value?.contains(song.id) ?? false));
        case LogicalKeyboardKey.keyP when song != null:
          _nav.showNowPlaying(!_nav.nowPlaying);
        case LogicalKeyboardKey.keyM when shift:
          if (song != null) showPcMini();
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

  bool _miniKey(KeyEvent e) {
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      hidePcMini();
    } else if (e.logicalKey == LogicalKeyboardKey.space && e is KeyDownEvent && !_onButton) {
      ref.read(playingBackendProvider).playPause();
    } else {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final nav = ref.watch(pcNavProvider);
    final track = ref.watch(playerSnapshotProvider.select((s) => s.value?.track));
    ref.watch(coverLookReadyProvider);
    final still = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<bool>(
      valueListenable: DesktopWindow.mini,
      builder: (context, mini, app) => Stack(
        fit: StackFit.expand,
        children: [
          // The whole app stays as it was underneath, so coming back is instant.
          // It keeps a window's size: nothing in it is made for the small player's.
          Offstage(
            offstage: mini,
            child: OverflowBox(
              minWidth: mini ? px(1280) : null,
              maxWidth: mini ? px(1280) : null,
              minHeight: mini ? px(800) : null,
              maxHeight: mini ? px(800) : null,
              child: ExcludeFocus(excluding: mini, child: TickerMode(enabled: !mini, child: app!)),
            ),
          ),
          if (mini) const PcMini(),
        ],
      ),
      child: Scaffold(
        backgroundColor: PcColors.frame,
        body: Listener(
          // The mouse's own Back and Forward buttons.
          onPointerDown: (e) {
            if (e.buttons & kBackMouseButton != 0) nav.back();
            if (e.buttons & kForwardMouseButton != 0) nav.forward();
          },
          child: AnimatedContainer(
            duration: still ? Duration.zero : const Duration(milliseconds: 500),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: nav.nowPlaying ? [PcTones.wash, PcColors.stage, PcColors.frame] : [for (var i = 0; i < 3; i++) PcColors.frame],
              ),
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final compact = box.maxWidth < PcSize.compact;
                // In a narrow window the panel lies over the page instead of squeezing it.
                final beside = box.maxWidth >= px(1160);
                final show = nav.shown(roomy: box.maxWidth >= px(1440) && track != null);
                final panel = show == PcPanel.none ? null : RepaintBoundary(child: PcSidePanel(show));
                return Column(
                  children: [
                    // Each part keeps its own picture: a change in one leaves the others alone.
                    OpeningPart(0, child: RepaintBoundary(child: PcTitleBar(compact: compact, wide: box.maxWidth >= PcSize.wide, search: _search))),
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Offstage(
                              offstage: nav.nowPlaying,
                              child: ExcludeFocus(
                                excluding: nav.nowPlaying,
                                child: Row(
                                  children: [
                                    SizedBox(width: PcSize.gap),
                                    OpeningPart(0.2, child: RepaintBoundary(child: PcSidebar(compact: compact, wide: box.maxWidth >= PcSize.wide))),
                                    SizedBox(width: PcSize.gap),
                                    Expanded(
                                      child: OpeningPart(0.4, child: ClipRRect(
                                        borderRadius: PcRadius.panel,
                                        child: ColoredBox(
                                          color: PcColors.content,
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: RepaintBoundary(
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
                                                    if (panel != null && !beside) Positioned(right: 0, top: 0, bottom: 0, child: panel),
                                                  ],
                                                ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      )),
                                    ),
                                    if (panel != null && beside) ...[SizedBox(width: PcSize.gap), OpeningPart(0.75, child: ClipRRect(borderRadius: PcRadius.panel, child: panel))],
                                    SizedBox(width: PcSize.gap),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (nav.nowPlaying) const Positioned.fill(child: RepaintBoundary(child: PcNowPlaying())),
                        ],
                      ),
                    ),
                    const OpeningPart(1, child: RepaintBoundary(child: PcPlayerBar())),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

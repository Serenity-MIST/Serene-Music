/// First-run steps (plan #184): three short steps, the three ways to get music in, with
/// a sideways slide between them, small progress dots, and a Skip that is always there.
/// Shown once; the setting [onboardingDoneKey] remembers it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/nav.dart' show pushFocused;
import '../browse/providers.dart' show homeLibraryEmptyProvider, recentProvider;
import '../extras/import/import.dart' show ImportPlaylistPage;
import '../you/sources_page.dart' show SourcesPage;
import '../you/music_folders.dart' show MusicFoldersPage;
import '../you/you_common.dart' show pushYou;

/// The core setting that is set (to `true`) once the first-run steps are done or skipped.
const onboardingDoneKey = 'onboarding.done';

/// Where the done flag lives. Tests override it.
abstract class OnboardingStore {
  /// True when the steps should not show: already done, or the core can't be read.
  Future<bool> isDone();
  Future<void> markDone();
}

class CoreOnboardingStore implements OnboardingStore {
  const CoreOnboardingStore();
  @override
  Future<bool> isDone() async {
    try {
      return (await api.getSetting(key: onboardingDoneKey)) == 'true';
    } catch (_) {
      return true; // no core (yet): never block the app with steps
    }
  }

  @override
  Future<void> markDone() async {
    try {
      await api.setSetting(key: onboardingDoneKey, valueJson: 'true');
    } catch (_) {/* shows again next start at worst */}
  }
}

final onboardingStoreProvider = Provider<OnboardingStore>((_) => const CoreOnboardingStore());

/// Puts [child] (the shell) under the first-run steps while they are due.
class OnboardingGate extends ConsumerStatefulWidget {
  const OnboardingGate({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends ConsumerState<OnboardingGate> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    SereneHints.hold('onboarding'); // no tips while the first-run steps may show
    _check();
  }

  /// Steps show only on a fresh install: no done flag AND an empty library (nothing
  /// saved, no playlists, no recents). Anyone else gets the flag written silently.
  Future<void> _check() async {
    final store = ref.read(onboardingStoreProvider);
    if (await store.isDone()) {
      SereneHints.release('onboarding');
      return;
    }
    var fresh = false;
    try {
      final empty = await ref.read(homeLibraryEmptyProvider.future);
      final recent = await ref.read(recentProvider.future);
      fresh = empty && recent.isEmpty;
    } catch (_) {
      SereneHints.release('onboarding');
      return; // can't tell: leave them alone, try again next start
    }
    if (!mounted) return;
    if (fresh) {
      setState(() => _show = true);
    } else {
      SereneHints.release('onboarding');
      store.markDone();
    }
  }

  @override
  void dispose() {
    SereneHints.release('onboarding');
    super.dispose();
  }

  void _finish() {
    ref.read(onboardingStoreProvider).markDone();
    SereneHints.release('onboarding');
    setState(() => _show = false);
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_show) Positioned.fill(child: OnboardingPage(onFinish: _finish)),
        ],
      );
}

class _Step {
  const _Step(this.icon, this.title, this.text, this.action, this.open);
  final SereneIconData icon;
  final String title;
  final String text;
  final String action;
  final void Function(BuildContext) open;
}

final _steps = <_Step>[
  _Step(
    SereneIcons.plus,
    'Add a source',
    'Connect where your music lives: a server, a service or a folder. Songs show up here as soon as it is added.',
    'Add a source',
    (c) => pushYou<void>(c, const SourcesPage()),
  ),
  _Step(
    SereneIcons.folder,
    'Scan this phone',
    'Already have songs on the phone? Serene can find them. Pick the music folders and it does the rest.',
    'Scan files on this phone',
    (c) => pushYou<void>(c, const MusicFoldersPage()),
  ),
  _Step(
    SereneIcons.importTray,
    'Bring your playlists',
    'Import a playlist from another service and keep your own order and names.',
    'Import a playlist',
    (c) => pushFocused<void>(c, const ImportPlaylistPage()),
  ),
];

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onFinish});
  final VoidCallback onFinish;
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  bool get _last => _index == _steps.length - 1;

  void _next() {
    if (_last) {
      widget.onFinish();
    } else {
      _pages.nextPage(
        duration: SereneMotion.reduced(context) ? SereneMotion.fast : SereneMotion.medium,
        curve: SereneMotion.enter,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: SereneColors.ground,
      child: SafeArea(
        child: Column(children: [
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: EdgeInsets.all(dp(24)),
              child: SecondaryButton(label: 'Skip', small: true, onPressed: widget.onFinish),
            ),
          ),
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: _steps.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (context, i) {
                final s = _steps[i];
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(height: dp(80)),
                    Center(child: SereneIcon(s.icon, size: dp(160), color: SereneColors.amber)),
                    SizedBox(height: dp(60)),
                    Text(s.title, textAlign: TextAlign.center, style: SereneType.title),
                    SizedBox(height: dp(20)),
                    Text(s.text, textAlign: TextAlign.center, style: SereneType.row.copyWith(color: SereneColors.ink2)),
                    SizedBox(height: dp(48)),
                    SecondaryButton(label: s.action, expand: true, onPressed: () => s.open(context)),
                  ]),
                );
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(16), SereneSpace.gutter, dp(40)),
            child: Row(children: [
              Expanded(
                child: Row(children: [
                  for (var i = 0; i < _steps.length; i++)
                    Padding(
                      padding: EdgeInsets.only(right: dp(12)),
                      child: AnimatedContainer(
                        duration: SereneMotion.reduced(context) ? Duration.zero : SereneMotion.short,
                        curve: SereneMotion.enter,
                        width: dp(i == _index ? 44 : 16),
                        height: dp(16),
                        decoration: ShapeDecoration(
                          shape: const StadiumBorder(),
                          color: i == _index ? SereneColors.amber : SereneColors.ink20,
                        ),
                      ),
                    ),
                ]),
              ),
              PrimaryButton(label: _last ? 'Done' : 'Next', onPressed: _next),
            ]),
          ),
        ]),
      ),
    );
  }
}

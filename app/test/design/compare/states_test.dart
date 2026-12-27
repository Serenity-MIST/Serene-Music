// Empty, Loading and Error states (board 04) from design-system widgets only.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

Widget _mini() => const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', cover: SereneCover.lowTide, progress: 0.377);
Widget _nav(int i) => SereneNavBar(index: i, onChanged: (_) {});
Widget _title(String t) => Padding(padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), 0, 0), child: Text(t, style: SereneType.title));

class EmptyMock extends StatelessWidget {
  const EmptyMock({super.key});
  @override
  Widget build(BuildContext context) => SereneScaffold(
        nav: _nav(2),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title('Library'),
          Expanded(
            child: EmptyState(
              title: 'Nothing here yet',
              message: 'Serene comes with no music sources. Add one to search and stream, or play music already on this phone.',
              primaryLabel: 'Add a source',
              primaryIcon: SereneIcons.plus,
              onPrimary: () {},
              secondaryLabel: 'Play files on this phone',
              secondaryIcon: SereneIcons.folder,
              onSecondary: () {},
            ),
          ),
        ]),
      );
}

class LoadingMock extends StatelessWidget {
  const LoadingMock({super.key});
  @override
  Widget build(BuildContext context) => SereneScaffold(
        miniPlayer: _mini(),
        nav: _nav(0),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title('Home'),
          const Expanded(child: LoadingSkeleton(animate: false)),
        ]),
      );
}

class ErrorMock extends StatelessWidget {
  const ErrorMock({super.key});
  @override
  Widget build(BuildContext context) => SereneScaffold(
        miniPlayer: _mini(),
        nav: _nav(0),
        body: Padding(
          padding: EdgeInsets.only(top: dp(30)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.only(left: SereneSpace.gutter), child: Align(alignment: Alignment.centerLeft, child: IconCircleButton(icon: SereneIcons.back, onPressed: () {}))),
            Expanded(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(
                    height: dp(900),
                    child: ErrorState(
                      title: "Couldn't load this album",
                      subtitle: 'Paper Compass \u00b7 Ivo Sand',
                      message: "Oakline, the source for this album, isn't answering.",
                      onRetry: () {},
                      footer: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        const DownloadedMark(),
                        SizedBox(width: dp(14)),
                        Flexible(child: Text('4 songs from it are on this phone and still play', style: SereneType.meta)),
                      ]),
                    ),
                  ),
                  SizedBox(height: dp(100 - 60)),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: GroupLabel('When only one source is down', top: 0, bottom: 16 / 2.7)),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                    height: dp(120),
                    padding: EdgeInsets.symmetric(horizontal: dp(44)),
                    decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
                    child: Row(children: [
                      const HealthDot(SourceHealth.down),
                      SizedBox(width: dp(22)),
                      Expanded(child: Text('Wavelet is down', style: SereneType.row)),
                      Text('using Kestrel', style: SereneType.meta),
                      SizedBox(width: dp(22)),
                      const HealthDot(SourceHealth.ok),
                    ]),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      );
}

void main() {
  compareTest('design-state-empty', () => const EmptyMock(), mockup: '04-state-empty');
  compareTest('design-state-loading', () => const LoadingMock(), mockup: '04-state-loading');
  compareTest('design-state-error', () => const ErrorMock(), mockup: '04-state-error');
}

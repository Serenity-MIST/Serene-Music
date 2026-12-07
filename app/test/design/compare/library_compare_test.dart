// Library mockup (board 01) rebuilt from design-system widgets only, with the
// mockup's made-up content, to check the shared widgets against the mockup.
// Writes build/screens/compare/design-library.png.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class LibraryMock extends StatelessWidget {
  const LibraryMock({super.key});
  @override
  Widget build(BuildContext context) {
    Widget pinned(String label, Widget cover) => SizedBox(
          width: dp(200),
          child: Column(children: [
            cover,
            SizedBox(height: dp(14)),
            Text(label, textAlign: TextAlign.center, style: SereneType.meta.copyWith(color: SereneColors.ink)),
          ]),
        );
    return SereneScaffold(
      tint: SereneColors.tint,
      miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.38),
      nav: SereneNavBar(index: 2, onChanged: (_) {}),
      body: ListView(padding: EdgeInsets.only(top: dp(30)), children: [
        PageHeader(title: 'Library', actions: [
          IconCircleButton(icon: SereneIcons.search, onPressed: () {}),
          IconCircleButton(icon: SereneIcons.plus, filled: true, onPressed: () {}),
        ]),
        SizedBox(height: dp(36)),
        ChipRow(labels: const ['Playlists', 'Albums', 'Artists', 'Folders'], selected: 0, onSelected: (_) {}),
        SizedBox(height: dp(44)),
        Padding(padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: Text('Pinned', style: SereneType.section)),
        SizedBox(height: dp(24)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          child: Row(children: [
            pinned('Liked Songs', CoverArt(cover: SereneCover.liked, size: dp(200), child: SereneIcon(SereneIcons.heartCover, size: dp(80), color: SereneColors.ink))),
            SizedBox(width: dp(36)),
            pinned('On Repeat', CoverArt(cover: SereneCover.bloom, size: dp(200))),
            SizedBox(width: dp(36)),
            pinned('Evening ▸', SizedBox.square(
              dimension: dp(200),
              child: ClipOval(
                child: Stack(children: [
                  const Positioned.fill(child: ColoredBox(color: SereneColors.surface2)),
                  Positioned(left: dp(24), top: dp(40), child: const CoverArt(cover: SereneCover.lowTide)),
                  Positioned(
                    left: dp(80) - dp(6),
                    top: dp(70) - dp(6),
                    child: Container(
                      padding: EdgeInsets.all(dp(6)),
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
                      child: const CoverArt(cover: SereneCover.north),
                    ),
                  ),
                ]),
              ),
            )),
            SizedBox(width: dp(36)),
            pinned('Mara Ellis', CoverArt(cover: SereneCover.artist, size: dp(200))),
          ]),
        ),
        SizedBox(height: dp(48)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          child: Row(children: [
            SereneIcon(SereneIcons.sort, size: dp(40), color: SereneColors.ink2),
            SizedBox(width: dp(12)),
            Expanded(child: Text('Recent', style: SereneType.meta.copyWith(color: SereneColors.ink))),
            Container(
              width: dp(220),
              padding: EdgeInsets.all(dp(6)),
              decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
              child: Row(children: [
                Expanded(child: Container(height: dp(64), decoration: const BoxDecoration(color: SereneColors.ink, borderRadius: SereneRadii.pill), alignment: Alignment.center, child: SereneIcon(SereneIcons.viewList, size: dp(32), color: SereneColors.ground))),
                SizedBox(width: dp(4)),
                Expanded(child: SizedBox(height: dp(64), child: Center(child: SereneIcon(SereneIcons.viewGrid, size: dp(32), color: SereneColors.ink2)))),
              ]),
            ),
          ]),
        ),
        SizedBox(height: dp(20)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          child: Column(children: [
            MediaRow(title: 'Downloaded songs', subtitle: '14 songs saved on their own', cover: const CoverArt(color: SereneColors.amberFaint, icon: SereneIcons.download, iconColor: SereneColors.amber)),
            MediaRow(title: 'Low tide mornings', subtitle: 'Playlist · 38 songs', cover: const CoverArt(cover: SereneCover.lowTide), trailing: const DownloadedMark()),
            const MediaRow(title: 'Night drive', subtitle: 'Playlist · 61 songs', cover: CoverArt(cover: SereneCover.ember)),
            MediaRow(title: 'Work', subtitle: 'Folder · 4 playlists', cover: CoverArt(color: SereneColors.surface2, icon: SereneIcons.folder)),
            const MediaRow(title: 'Rainy Sunday', subtitle: 'Playlist · 22 songs', cover: CoverArt(cover: SereneCover.mist)),
          ]),
        ),
      ]),
    );
  }
}

void main() {
  compareTest('design-library', () => const LibraryMock(), mockup: '01-library');
}

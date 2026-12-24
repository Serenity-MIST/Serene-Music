/// Home polish (fix round 2): helpers for the cover-tinted Home, the plain-word
/// kind labels for "Jump back in", and the first-run starter card.
library;


import 'package:flutter/material.dart';

import '../../../../../core/desktop/device_word.dart';
import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../helpers.dart';

/// The painted stand-in cover for an item with no real art: its named mockup cover,
/// else a stable one from its id. Null is never returned for the nine known ones.
SereneCover? paintedCoverFor(String? artworkUrl, String? id, {bool liked = false}) =>
    coverForGradient(liked ? SereneCovers.liked : coverFor(artworkUrl, id));

/// Friendly second line of a "Jump back in" tile.
String contextKindLabel(ContextType t) => switch (t) {
      ContextType.album => 'Album',
      ContextType.playlist => 'Playlist',
      ContextType.artist => 'Artist',
      ContextType.mix => 'Mix',
      ContextType.liked => 'Liked songs',
      ContextType.radio => 'Radio',
      ContextType.local => 'On this $deviceWord',
      ContextType.search || ContextType.other => 'Song',
    };


/// First install, nothing yet: ONE calm card with the three ways to get music in.
class HomeStarterCard extends StatelessWidget {
  const HomeStarterCard({super.key, required this.onAddSource, required this.onScanFiles, required this.onImport});
  final VoidCallback onAddSource;
  final VoidCallback onScanFiles;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Container(
        padding: EdgeInsets.fromLTRB(dp(48), dp(56), dp(48), dp(48)),
        decoration: BoxDecoration(color: SereneColors.surface, borderRadius: BorderRadius.circular(dp(60))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Let’s get some music in', style: SereneType.title),
          SizedBox(height: dp(20)),
          Text(
            'Serene starts empty. Pick whichever way suits you, and you can do the others later.',
            style: SereneType.row.copyWith(color: SereneColors.ink2),
          ),
          SizedBox(height: dp(48)),
          PrimaryButton(label: 'Add a source', icon: SereneIcons.plus, expand: true, onPressed: onAddSource),
          SizedBox(height: dp(24)),
          SecondaryButton(label: 'Scan files on this $deviceWord', icon: SereneIcons.folder, expand: true, onPressed: onScanFiles),
          SizedBox(height: dp(24)),
          SecondaryButton(label: 'Import a playlist', icon: SereneIcons.importTray, expand: true, onPressed: onImport),
        ]),
      ),
    );
  }
}

/// Second line of a "Jump back in" tile: the artist for songs and albums, the owner for
/// a playlist, else the kind. Liked Songs shows the count ("210 songs", else "Your
/// likes"). Null when it would only repeat the title.
String? jumpSubtitle(RecentItem r, int? likedCount) {
  final who = r.subtitle?.trim();
  final hasWho = who != null && who.isNotEmpty;
  final line = switch (r.contextType) {
    ContextType.liked => likedCount != null && likedCount > 0 ? songsLabel(likedCount) : 'Your likes',
    ContextType.album || ContextType.playlist || ContextType.search || ContextType.other || ContextType.local when hasWho => who,
    ContextType.search || ContextType.other => 'Song',
    _ => contextKindLabel(r.contextType),
  };
  return line.trim().toLowerCase() == r.title.trim().toLowerCase() ? null : line;
}

/// A calm one-line pill that does something when tapped: at least 48 dp tall, left
/// aligned, the gutter either side.
class HomeQuietPill extends StatelessWidget {
  const HomeQuietPill({super.key, required this.label, required this.onTap, this.icon = SereneIcons.refresh, this.semanticLabel});
  final String label;
  final VoidCallback onTap;
  final SereneIconData icon;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final h = SereneFit.realDp(context, SereneSizes.pillButtonSmall);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Semantics(
          button: true,
          label: semanticLabel ?? label,
          excludeSemantics: true,
          child: SerenePillButton(
            label: label,
            icon: icon,
            kind: ButtonKind.outline,
            height: h,
            sidePadding: dp(36),
            onPressed: onTap,
          ),
        ),
      ),
    );
  }
}

/// A shelf whose data failed: stays in its place as a calm pill, not an error page.
/// Tapping it tries again ([onRetry] invalidates that shelf's provider).
class ShelfFailedPill extends StatelessWidget {
  const ShelfFailedPill({super.key, required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) =>
      HomeQuietPill(label: 'Couldn’t load · Try again', semanticLabel: "Couldn't load. Try again", onTap: onRetry);
}

/// Keeps a scrolled-away list item alive, so coming back to it does not rebuild it
/// (and the entrance fade does not run twice).
class HomeKeepAlive extends StatefulWidget {
  const HomeKeepAlive({super.key, required this.child});
  final Widget child;
  @override
  State<HomeKeepAlive> createState() => _HomeKeepAliveState();
}

class _HomeKeepAliveState extends State<HomeKeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

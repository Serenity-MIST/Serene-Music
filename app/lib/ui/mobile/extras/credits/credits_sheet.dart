/// The Credits sheet for a song: who performed, wrote and produced it, grouped
/// by role, from what the sources know.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../browse/nav.dart';
import '../../browse/providers.dart';
import 'credit_tracks.dart';

Future<void> showCreditsSheet(BuildContext context, Track track) => showSereneSheet<void>(
  context,
  builder: (c) => CreditsSheet(track: track, host: context),
);

/// Display name of a credit role: the usual three first, the rest title-cased.
String roleHeading(String role) {
  final r = role.trim().toLowerCase();
  switch (r) {
    case 'performer' || 'performed by' || 'artist' || 'vocals' || 'vocalist':
      return 'Performed by';
    case 'writer' || 'written by' || 'composer' || 'lyricist' || 'songwriter':
      return 'Written by';
    case 'producer' || 'produced by':
      return 'Produced by';
  }
  if (r.isEmpty) return 'Other';
  return r.split(RegExp(r'[\s_-]+')).where((w) => w.isNotEmpty).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
}

/// Credits grouped by heading, in a steady order: performed, written, produced,
/// then the others in the order they came.
Map<String, List<Credit>> groupCredits(List<Credit> credits) {
  final groups = <String, List<Credit>>{};
  for (final c in credits) {
    if (c.name.trim().isEmpty) continue;
    final list = groups.putIfAbsent(roleHeading(c.role), () => []);
    if (!list.any((e) => e.name == c.name && e.detail == c.detail)) list.add(c);
  }
  const first = ['Performed by', 'Written by', 'Produced by'];
  return {
    for (final h in first)
      if (groups.containsKey(h)) h: groups[h]!,
    for (final e in groups.entries)
      if (!first.contains(e.key)) e.key: e.value,
  };
}

class CreditsSheet extends ConsumerWidget {
  const CreditsSheet({super.key, required this.track, this.host});
  final Track track;

  /// The page under the sheet: a tapped credit closes the sheet and opens their songs there.
  final BuildContext? host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(creditsProvider(track.id));
    return SheetScaffold(
      title: 'Credits',
      subtitle: '${track.title} · ${track.artistDisplay}',
      scrollable: true,
      child: details.when(
        skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
        loading: () => Padding(
          padding: EdgeInsets.symmetric(vertical: dp(40)),
          child: Center(child: Text('Asking your sources…', style: SereneType.meta)),
        ),
        error: (_, _) => _empty("Couldn't load the credits", 'Something went wrong asking your sources. Try again in a moment.'),
        data: (list) {
          final groups = groupCredits(list);
          if (groups.isEmpty) {
            return _empty('No credits found for this song', "Your sources didn't have any credits for it.");
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in groups.entries) ...[
                Text(e.key, style: SereneType.caption),
                SizedBox(height: dp(10)),
                for (final c in e.value)
                  SerenePressable(
                    key: ValueKey('credit-${c.personId}-${c.role}'),
                    onTap: () {
                      final h = host ?? context;
                      Navigator.of(context).pop();
                      if (h.mounted) pushBrowse(h, CreditTracksPage(credit: c));
                    },
                    pressedColor: SereneColors.fill,
                    semanticLabel: 'Songs by ${c.name}',
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowHCompact)),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              (c.detail ?? '').trim().isEmpty ? c.name : '${c.name} (${c.detail!.trim()})',
                              style: SereneType.row,
                            ),
                          ),
                          SereneIcon(SereneIcons.chevronRight, size: dp(40), color: SereneColors.ink3),
                        ],
                      ),
                    ),
                  ),
                SizedBox(height: dp(26)),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _empty(String title, String message) => Padding(
    padding: EdgeInsets.symmetric(vertical: dp(30)),
    child: Column(
      children: [
        Text(title, textAlign: TextAlign.center, style: SereneType.row),
        SizedBox(height: dp(12)),
        Text(message, textAlign: TextAlign.center, style: SereneType.meta),
      ],
    ),
  );
}

/// "Other songs by this writer / producer" (plan #31): a page of the library's songs
/// credited to one person, opened from the Credits sheet.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../browse/actions.dart';
import '../../browse/async_view.dart';
import '../../browse/pages/collection_page.dart' show PageShell;
import '../../browse/widgets.dart';

/// The core call; tests swap it.
final creditTracksFnProvider = Provider<Future<List<Track>> Function(String personId, String? role)>(
  (ref) => (id, role) => tracksByCredit(nameOrPersonId: id, role: role),
);

/// A person's songs, by their credit id (or name) and optionally one role.
final creditTracksProvider = FutureProvider.family<List<Track>, (String, String?)>(
  (ref, key) => ref.watch(creditTracksFnProvider)(key.$1, key.$2),
);

class CreditTracksPage extends ConsumerWidget {
  const CreditTracksPage({super.key, required this.credit});
  final Credit credit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (credit.personId.isEmpty ? credit.name : credit.personId, null as String?);
    final tracks = ref.watch(creditTracksProvider(key));
    return PageShell(
      child: SereneAsyncView<List<Track>>(
        value: tracks,
        failedLabel: 'Couldn’t load their songs · Try again',
        onRetry: () => ref.invalidate(creditTracksProvider(key)),
        builder: (list) => ListView(
          padding: EdgeInsets.only(bottom: dp(40)),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(8), SereneSpace.gutter, dp(8)),
              child: Text(credit.name, style: SereneType.title),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(16)),
              child: Text(
                list.isEmpty ? 'In your library' : '${sereneCount(list.length, 'song')} in your library',
                style: SereneType.meta,
              ),
            ),
            if (list.isEmpty)
              SereneEmptyState(message: 'No other songs by ${credit.name} in your library yet.')
            else
              for (final t in list)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                  child: BrowseTrackRow(
                    track: t,
                    compact: false,
                    onPlay: () => playCollection(
                      context,
                      ref,
                      tracks: list,
                      ctx: PlayContext(contextType: ContextType.other, title: 'Songs by ${credit.name}'),
                      start: t,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

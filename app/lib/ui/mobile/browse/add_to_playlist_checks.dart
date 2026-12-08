/// Duplicate checks for "Add to playlist" (plan #7): asks before adding a song a
/// playlist already holds.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import 'feature_providers.dart';

/// The ids to add to [playlist], or null if nothing should be added (the user said
/// no, or everything is already there). Asks in a centred dialog when needed.
Future<List<String>?> resolveAddToPlaylist(
  BuildContext context,
  WidgetRef ref,
  Playlist playlist,
  List<String> trackIds,
) async {
  List<String> already;
  try {
    already = await ref.read(songsAlreadyInPlaylistProvider)(playlist.id, trackIds);
  } catch (_) {
    already = const [];
  }
  final have = already.toSet();
  if (have.isEmpty) return trackIds;
  if (!context.mounted) return null;

  if (trackIds.length == 1) {
    final add = await _ask<bool>(
      context,
      title: 'Already in ${playlist.name}',
      subtitle: 'Add it anyway?',
      actions: (c) => [
        SereneDialogAction('Add anyway', () => Navigator.pop(c, true)),
        SereneDialogAction("Don't add", () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
      ],
    );
    return add == true ? trackIds : null;
  }

  final fresh = [for (final id in trackIds) if (!have.contains(id)) id];
  if (fresh.isEmpty) {
    await _ask<void>(
      context,
      title: 'Already in ${playlist.name}',
      subtitle: trackIds.length == 2 ? 'Both of these are already there.' : 'All of these are already there.',
      actions: (c) => [SereneDialogAction('OK', () => Navigator.pop(c))],
    );
    return null;
  }
  final choice = await _ask<List<String>>(
    context,
    title: '${have.length} of these are already in ${playlist.name}',
    subtitle: 'Add only the ${fresh.length} new ${fresh.length == 1 ? 'one' : 'ones'}, or all of them?',
    actions: (c) => [
      SereneDialogAction('Add new ones only', () => Navigator.pop(c, fresh)),
      SereneDialogAction('Add all', () => Navigator.pop(c, trackIds), kind: SereneDialogActionKind.secondary),
    ],
  );
  return choice;
}

Future<T?> _ask<T>(
  BuildContext context, {
  required String title,
  required String subtitle,
  required List<SereneDialogAction> Function(BuildContext) actions,
}) => showSereneDialog<T>(
  context,
  builder: (c) => SereneDialogScaffold(title: title, subtitle: subtitle, actions: actions(c)),
);

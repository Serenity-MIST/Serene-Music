/// Blocking an artist (the core calls it hiding). Blocked artists are never
/// played; they show up in Your data > Hidden, where they can be unhidden.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show EntityType;
import '../../../../design/design.dart';
import '../../browse/providers.dart' show hiddenTrackIdsProvider;
import '../extras_data.dart';

/// Whether an artist is blocked right now.
final artistBlockedProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(extrasDataProvider).isHidden(EntityType.artist, id),
);

/// Asks before blocking. True only if the person confirmed.
Future<bool> confirmBlockArtist(BuildContext context, {required String name}) async {
  final ok = await showSereneSheet<bool>(
    context,
    builder: (c) => SereneDialogScaffold(
      title: 'Block $name?',
      centered: false,
      subtitle:
          "Serene won't play their songs, and they stay out of search and "
          'mixes. You can unblock them here or in Your data, under Hidden.',
      actions: [
        SereneDialogAction('Block', () => Navigator.pop(c, true)),
        SereneDialogAction('Cancel', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
      ],
    ),
  );
  return ok == true;
}

/// Blocks (after a confirm) or unblocks. Returns the new blocked state, or
/// null if cancelled or it failed (a toast says so).
Future<bool?> setArtistBlocked(
  BuildContext context,
  WidgetRef ref, {
  required String id,
  required String name,
  required bool block,
}) async {
  final all = ProviderScope.containerOf(context, listen: false);
  void fresh() {
    all.invalidate(artistBlockedProvider(id));
    all.invalidate(hiddenTrackIdsProvider);
  }

  final data = ref.read(extrasDataProvider);
  try {
    if (block) {
      if (!await confirmBlockArtist(context, name: name)) return null;
      await data.hide(EntityType.artist, id);
    } else {
      await data.unhide(EntityType.artist, id);
    }
  } catch (_) {
    if (context.mounted) {
      SereneHaptics.reject();
      showSereneMessage(context, block ? "Couldn't block $name." : "Couldn't unblock $name.");
    }
    return null;
  }
  fresh();
  if (context.mounted) {
    if (block) {
      showSereneMessage(
        context,
        '$name is blocked',
        action: 'Undo',
        onAction: () async {
          try {
            await data.unhide(EntityType.artist, id);
            fresh();
          } catch (_) {
            if (context.mounted) showSereneMessage(context, "Couldn't unblock $name.");
          }
        },
      );
    } else {
      showSereneMessage(context, '$name is unblocked');
    }
  }
  return block;
}

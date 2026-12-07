/// Blocking an artist (the core calls it hiding). Blocked artists are never
/// played; they show up in Your data > Hidden, where they can be unhidden.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show EntityType;
import '../../../../design/design.dart';
import '../../browse/actions.dart' show showToast;
import '../extras_data.dart';

/// Whether an artist is blocked right now.
final artistBlockedProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(extrasDataProvider).isHidden(EntityType.artist, id),
);

/// Asks before blocking. True only if the person confirmed.
Future<bool> confirmBlockArtist(BuildContext context, {required String name}) async {
  final ok = await showSereneSheet<bool>(
    context,
    builder: (c) => SheetScaffold(
      title: 'Block $name?',
      subtitle:
          "Serene won't play their songs, and they stay out of search and "
          'mixes. You can unblock them here or in Your data, under Hidden.',
      child: Row(
        children: [
          Expanded(
            child: SecondaryButton(
              label: 'Cancel',
              expand: true,
              onPressed: () => Navigator.pop(c, false),
            ),
          ),
          SizedBox(width: dp(24)),
          Expanded(
            child: PrimaryButton(
              label: 'Block',
              expand: true,
              onPressed: () => Navigator.pop(c, true),
            ),
          ),
        ],
      ),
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
      showToast(context, block ? "Couldn't block $name." : "Couldn't unblock $name.");
    }
    return null;
  }
  ref.invalidate(artistBlockedProvider(id));
  if (context.mounted) {
    showToast(context, block ? '$name is blocked' : '$name is unblocked');
  }
  return block;
}

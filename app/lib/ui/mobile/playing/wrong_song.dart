import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show Track, WrongSong;
import 'package:serene_music/design/design.dart';

import 'playing_backend.dart';
import 'source_sheet.dart';

/// "Wrong song": the upload [track] plays from is never used for it again. The
/// next best one takes over, or the person chooses. [context] must outlive the
/// menu it was tapped in.
Future<void> markWrongSong(BuildContext context, Track track) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final backend = container.read(playingBackendProvider);
  void say(String text, {WrongSong? undo}) {
    if (!context.mounted) return;
    showSereneMessage(
      context,
      text,
      action: undo == null ? null : 'Undo',
      onAction: undo == null
          ? null
          : () async {
              try {
                await backend.undoWrongSong(undo);
                say('Undone');
              } catch (_) {
                say("Couldn't undo that.");
              }
            },
    );
  }

  say('Looking for another upload');
  final WrongSong done;
  try {
    done = await backend.wrongSong(track.id);
  } catch (_) {
    return say("Couldn't look for another upload.");
  }
  if (done.pluginId.isEmpty) return say('No source has this song.');
  if (done.hasNext) return say("That upload won't be used again", undo: done);
  final others = await backend.candidates(track.id).catchError((Object _) => const <Never>[]);
  if (others.isEmpty) return say('No other upload found', undo: done);
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  await showSereneSheet<void>(
    context,
    builder: (_) => SourceSheet(
      track: track,
      title: 'Which one is it?',
      onPicked: () => say('Using that one from now on'),
    ),
  );
}
